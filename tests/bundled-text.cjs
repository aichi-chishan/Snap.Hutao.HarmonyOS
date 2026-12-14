// Execute the production resource reader against a real zlib stream and a counted native-kit boundary.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const native = require('node:zlib');
const { spawnSync } = require('node:child_process');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.join(__dirname, '../entry/src/main');
const code = ts.transpileModule(fs.readFileSync(path.join(root,'ets/data/local/BundledText.ets'),'utf8'),{
  reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
assert.equal(code.diagnostics.length,0);
const pack=raw=>{
  const header=Buffer.alloc(4);header.writeUInt32LE(raw.byteLength);
  return Uint8Array.from(Buffer.concat([header,native.deflateSync(raw)]));
};
function harness() {
  const files=new Map(), reads=[], scans=[];
  const state={code:0,fail:false,created:0};
  const zlib={ReturnStatus:{OK:0},async createZip(){
    state.created++;
    return {async uncompress2(output,source,length) {
      assert.equal(length,source.byteLength);
      const result=native.inflateSync(Buffer.from(source),{info:true,maxOutputLength:output.byteLength});
      new Uint8Array(output).set(result.buffer);
      return {status:state.code,destLength:result.buffer.byteLength,sourceLength:result.engine.bytesWritten};
    }};
  }};
  const manager={
    async getRawFileList(dir) {
      scans.push(dir);if(state.fail)throw Error('temporary listing failure');
      return [...files.keys()].filter(key=>key.startsWith(dir+'/')).map(key=>dir==='metadata'?key:path.posix.basename(key));
    },
    async getRawFileContent(name) {
      reads.push(name);if(!files.has(name))throw Error('missing');return files.get(name);
    }
  };
  const exports={};
  vm.runInNewContext(code.outputText,{exports,require:id=>id==='@kit.BasicServicesKit'?{zlib}:
    {AppContextProvider:{getResourceManager:()=>manager}}});
  return {reader:exports.BundledText,state,files,reads,scans};
}

test('the CI packer and ArkTS reader agree for a full game language, combat talents and a backpack language',async()=>{
  const h=harness();
  const originals = new Map();
  for(const file of ['metadata/locale_th.json','metadata/avatar_skill_ja.json','backpack/materials/zh-Hans.json']){
    const raw=fs.readFileSync(path.join(root,'resources/rawfile',file));
    const args=['-B','-c','import sys; from ci.bundled_text import pack, verify; raw=sys.stdin.buffer.read(); frame=pack(raw); verify(frame,raw); sys.stdout.buffer.write(frame)'];
    const result=spawnSync('python3',args,{cwd:path.join(__dirname,'..'),input:raw,maxBuffer:20*1024*1024});
    if(result.error?.code==='ENOENT') { h.files.set(file+'.z',pack(raw)); }
    else { assert.equal(result.status,0,result.stderr?.toString());h.files.set(file+'.z',Uint8Array.from(result.stdout)); }
    originals.set(file, raw);
  }
  // A HAP directory is immutable. Install both metadata frames before populating its cached index.
  for(const [file, raw] of originals){
    const decoded=await h.reader.read(file);
    assert.ok(Buffer.from(decoded).equals(raw));
    assert.ok(h.files.get(file+'.z').byteLength<raw.length);
  }
  assert.equal(h.state.created,3);
  assert.deepEqual(h.scans,['metadata','backpack/materials']);
  assert.deepEqual(h.reads,['metadata/locale_th.json.z','metadata/avatar_skill_ja.json.z','backpack/materials/zh-Hans.json.z']);
});

test('plain and packed files coexist, concurrent directory probes coalesce, offsets and retry are honored',async()=>{
  const h=harness(),raw=Buffer.from('{"text":"中文・雪"}');
  const frame=pack(raw),padded=new Uint8Array(frame.length+17);
  padded.set(frame,9);
  h.files.set('metadata/locale_en.json.z',padded.subarray(9,9+frame.length));
  h.files.set('metadata/locale_ja.json',raw);
  const pair=await Promise.all(['en','ja'].map(l=>h.reader.read('metadata/locale_'+l+'.json')));
  assert.ok(pair.every(v=>Buffer.from(v).equals(raw)));assert.equal(h.scans.length,1);
  assert.equal(h.state.created,1);
  h.files.set('metadata/locale_de.json.z',frame);
  assert.ok(Buffer.from(await h.reader.read('metadata/locale_de.json')).equals(raw),
    'a stale directory result cannot hide an accessible packed file');
  assert.equal(h.scans.length,1);
  const other=harness();other.state.fail=true;other.files.set('metadata/locale_en.json.z',frame);
  assert.ok(Buffer.from(await other.reader.read('metadata/locale_en.json')).equals(raw));
  other.state.fail=false;await other.reader.read('metadata/locale_en.json');
  assert.equal(other.scans.length,2);
  for(const path of ['metadata/../locale_en.json','backpack/materials/../ja.json','https://example.test/a','metadata/locale_en.json.z']){
    await assert.rejects(h.reader.read(path),/Unknown/);
  }
});

test('bad lengths, checksum, trailing bytes, partial streams and native failures never yield partial language data',async()=>{
  const h=harness(),frame=pack(Buffer.from('abc'));
  for(const length of [0,2,4,h.reader.MAX_BYTES+1,0xffffffff]){
    const bad=frame.slice();new DataView(bad.buffer).setUint32(0,length,true);
    await assert.rejects(h.reader.unpack(bad));
  }
  const corrupt=frame.slice();corrupt[6]^=1;
  for(const bad of [new Uint8Array(4),frame.subarray(0,frame.length-1),corrupt,Uint8Array.from([...frame,1])]){
    await assert.rejects(h.reader.unpack(bad));
  }
  h.state.code=-3;await assert.rejects(h.reader.unpack(frame),/Incomplete/);
  const workflow=fs.readFileSync(path.join(__dirname,'../.github/workflows/ci.yml'),'utf8');
  assert.match(workflow,/ci\/bundled_text\.py[\s\S]*cd "\$RUNNER_TEMP\/packed-project"[\s\S]*hvigorw assembleHap[\s\S]*ci\/check-hap\.py .+ --packed/);
});

test('preview cache identity tracks path and bytes and never depends on a build SHA or installation date',()=>{
  const code=[
    'from hashlib import sha256',
    'from ci.managed_assets import update_cache_hash',
    'def key(path, data):',
    '    digest=sha256()',
    '    update_cache_hash(digest,path,data)',
    '    return digest.hexdigest()',
    'assert key("A.png",b"abc") != key("B.png",b"abc")',
    'assert key("A.png",b"abc") != key("A.png",b"def")',
    'assert key("A.png",b"abc") == key("A.png",b"abc")'
  ].join('\n');
  const check=spawnSync(process.platform==='win32'?'python':'python3',['-B','-c',code],{cwd:path.join(__dirname,'..')});
  assert.equal(check.status,0,check.stderr?.toString());
});
