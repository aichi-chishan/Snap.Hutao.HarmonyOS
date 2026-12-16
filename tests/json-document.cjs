const assert = require('node:assert/strict');
const test = require('node:test');
const load = require('./helpers/json-document.cjs');
const current = () => true;
const CHUNK = 256 * 1024;
function fixture(text = 'unchanged') {
  const state = { bytes: Buffer.from(text), opened: 0, closed: 0, writes: 0, reads: 0, synced: 0,
    cursor: 0, stats: 0, truncations: 0, allocations: [], chunks: [] };
  const io = {
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2 },
    async open(uri, mode) {
      assert.equal(uri, 'fixture');assert.ok([1,2].includes(mode));
      state.opened++;state.cursor=0;state.onOpen?.();return {fd:7};
    },
    async stat(fd) {
      assert.equal(fd,7);state.stats++;
      return { size: state.size ?? state.bytes.length, mtime: state.changeTime ? state.stats : 9 };
    },
    async read(fd, buffer, opts) {
      assert.equal(fd,7);assert.equal(opts.offset,undefined);state.reads++;
      const piece = state.bytes.subarray(state.cursor,state.cursor+opts.length);
      new Uint8Array(buffer).set(piece);state.cursor+=piece.length;
      state.onRead?.();return state.shortRead ? piece.length-1 : piece.length;
    },
    async truncate(fd, length) {
      assert.equal(length,0);state.truncations++;
      if(state.noTruncate)throw Error('unavailable');
      state.bytes=Buffer.alloc(0);state.cursor=0;
    },
    async write(fd, buffer) {
      state.writes++;state.onWrite?.();
      const part = Buffer.from(buffer);state.chunks.push(part.length);
      if(state.throwWrite)throw Error('no space');
      if(state.shortWrite)return part.length-1;
      state.bytes=Buffer.concat([state.bytes,part]);return part.length;
    },
    async fsync() {state.synced++;if(state.noSync)throw Error('no sync');},
    async close(file) {assert.equal(file.fd,7);state.closed++;if(state.noClose)throw Error('no close');},
  };
  // Encoder can legally return a typed view offset into a larger backing buffer.
  const Doc = load(io, state.allocations, part => {
    const bytes=Buffer.from(part);
    const view=new Uint8Array(bytes.length+10);view.set(bytes,5);
    return view.subarray(5,5+bytes.length);
  });
  return {state,Doc,io};
}

test('split UTF-8 characters, UTF-16 surrogate boundaries and typed-array offsets survive a bounded round trip', async()=>{
  for (const split of [1,2,3]) {
    const text='x'.repeat(CHUNK-split)+'🌸胡桃'+'y'.repeat(CHUNK)+'終';
    const {state,Doc}=fixture('\uFEFF'+text);
    assert.equal(await Doc.read('fixture',state.bytes.length,current),text);
    assert.deepEqual(state.allocations,[CHUNK]);assert.equal(state.reads,3);
    const output='a'.repeat(CHUNK/2-1)+'🌸胡桃'+text;
    const doc=await Doc.prepare(output,Buffer.byteLength(output));
    await doc.write('fixture',current);
    assert.equal(state.bytes.toString('utf8'),output);
    assert.equal(state.synced,1);assert.ok(state.chunks.length>=4);
    assert.equal(state.opened,state.closed);
    state.bytes=Buffer.from(text);assert.equal(await Doc.read('fixture',state.bytes.length,current),text);
  }
});
test('reject over-budget documents before allocation or destination access',async()=>{
  const {Doc,state}=fixture('胡桃');
  await assert.rejects(Doc.prepare('胡桃',5));await assert.rejects(Doc.prepare('',10));
  assert.equal(state.opened,0);
  for(const size of [0,-1,2.5,NaN,Infinity,11]){
    state.size=size;await assert.rejects(Doc.read('fixture',10,current));
  }
  assert.deepEqual(state.allocations,[]);assert.equal(state.reads,0);assert.equal(state.opened,state.closed);
});
test('invalid final sequences, modified files and lost page ownership never reach the parser',async()=>{
  for(const fault of ['utf8','shortRead','changeTime','lost','noClose']){
    const {Doc,state}=fixture('x'.repeat(CHUNK+9));
    state[fault]=true;
    if(fault==='utf8')state.bytes[state.bytes.length-1]=0xF0;
    await assert.rejects(Doc.read('fixture',CHUNK*2,()=>fault!=='lost'||state.reads===0));
    assert.equal(state.closed,1);if(fault==='lost')assert.equal(state.reads,1);
  }
});
test('a stale picker never truncates an existing file, and leaving mid-write still produces a complete document',async()=>{
  const {Doc,state}=fixture();const text='胡'.repeat(CHUNK);const doc=await Doc.prepare(text,3*CHUNK);
  await assert.rejects(doc.write('fixture',()=>false));assert.equal(state.opened,0);
  let owner=true;state.onOpen=()=>{owner=false;};
  await assert.rejects(doc.write('fixture',()=>owner));
  assert.equal(state.truncations,0);assert.equal(state.bytes.toString(),'unchanged');
  state.onOpen=undefined;state.onWrite=()=>{owner=false;};owner=true;
  await doc.write('fixture',()=>owner);
  assert.equal(state.writes,2);assert.equal(state.opened,state.closed);assert.equal(state.bytes.toString(),text);
});
test('short, failed or unflushed output cannot report success',async()=>{
  for(const fault of ['shortWrite','throwWrite','noSync','size','noTruncate','noClose']){
    const {Doc,state}=fixture();state[fault]=fault==='size'?11:true;
    const doc=await Doc.prepare('{"x":123}',100);
    await assert.rejects(doc.write('fixture',current));
    assert.equal(state.closed,1);
    if(fault==='noTruncate')assert.equal(state.bytes.toString(),'unchanged');
    else if(fault!=='noClose')assert.equal(state.bytes.length,0);
  }
});

test('a canceled export stops during UTF-8 sizing before opening the provider',async()=>{
  const {io,state}=fixture();let encoded=0;
  const Doc=load(io,state.allocations,text=>{encoded++;return new TextEncoder().encode(text);});
  const text='x'.repeat(6*CHUNK);
  await assert.rejects(Doc.prepare(text,text.length,()=>false),/取消/);
  assert.equal(encoded,0);
  await assert.rejects(Doc.prepare(text,text.length,()=>encoded<8),/取消/);
  assert.equal(encoded,8);assert.equal(state.opened,0);assert.equal(state.truncations,0);
  assert.equal(state.bytes.toString(),'unchanged');
});
