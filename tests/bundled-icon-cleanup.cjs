// All candidate paths and mutations are in memory. Only the production ArkTS and one packaged PNG are read.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const avatar = fs.readFileSync(path.join(root, 'resources/rawfile/icons/AvatarIcon/UI_AvatarIcon_Hutao.png'));
const cache = '/cache/remote/AvatarIcon/';
const missing = () => Object.assign(new Error('not found'), { code: 13900002 });

function compile(file) {
  const source = fs.readFileSync(path.join(root, 'ets', file + '.ets'), 'utf8');
  const result = ts.transpileModule(source, { reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
  assert.equal(result.diagnostics.length, 0);
  return result.outputText;
}
const iconCode = compile('data/remote/StandardIconService');
const cleanupCode = compile('service/BundledIconCleanup');

function harness() {
  const entries = new Map(), packaged = new Map(), open = new Map(), removed = [], reads = [];
  const state = { running: true, generation: 3, limit: 65536, root: '/cache' };
  let serial = 0;
  function add(name, bytes = avatar, type = 'file') {
    const stat = { size: bytes.length, ino: BigInt(++serial), mtime: 42, ctime: 43,
      isFile: () => type === 'file', isSymbolicLink: () => type === 'link', isDirectory: () => type === 'dir' };
    entries.set(name, { stat, bytes });
  }
  for (const dir of ['/cache', '/cache/remote', '/cache/remote/AvatarIcon']) add(dir, [], 'dir');
  function candidate(name, bytes = avatar, original = avatar) {
    packaged.set(name, original);
    add(cache + name, bytes);
  }
  const io = {
    OpenMode: { READ_ONLY:1, NOFOLLOW:16 },
    async lstat(name) { if (!entries.has(name)) throw missing(); return entries.get(name).stat; },
    async listFile(dir, options) {
      assert.equal(options.recursion, false);
      return [...entries.keys()].filter(name => path.posix.dirname(name) === dir).map(name => path.posix.basename(name));
    },
    async open(name, mode) {
      assert.equal(mode, 17);const fd = ++serial;
      open.set(fd, { ...entries.get(name), name, offset:0 });return {fd};
    },
    async stat(fd) { return open.get(fd).stat; },
    async read(fd, buffer, {length}) {
      const file = open.get(fd);
      assert.ok(length <= 65536 && length <= buffer.byteLength);
      const count = Math.min(length, file.bytes.length - file.offset, state.limit);
      new Uint8Array(buffer).set(file.bytes.subarray(file.offset, file.offset + count));
      file.offset += count;reads.push([file.name, count]);
      if (state.duringRead) await state.duringRead(file.name);
      return count;
    },
    async close(file) { assert.ok(open.delete(file.fd)); },
    unlinkSync(name) { assert.equal(open.size,0);assert.ok(entries.delete(name));removed.push(name); },
  };
  const resources = {
    async getRawFileList(name) { assert.equal(name,'icons/AvatarIcon');return [...packaged.keys()]; },
    async getRawFileContent(name) { return packaged.get(path.posix.basename(name)); },
  };
  const media = { generation: () => state.generation, isCurrent: g => g === state.generation };
  const deps = {
    CachedImageProbe:require('./helpers/cached-image-probe.cjs')(),
    '@kit.CoreFileKit':{fileIo:io}, '@kit.NetworkKit':{}, '@kit.BasicServicesKit':{},
    AppContext:{AppContextProvider:{getCacheDir:()=>state.root,getResourceManager:()=>resources}},
    Logger:{Logger:{warn(){}}},
    MediaCacheService: { MediaCacheService: media },
    MediaCacheState: { MediaCacheState: media },
  };
  function load(code) {
    const exports={};
    vm.runInNewContext(code,{exports, require:id=>deps[id.startsWith('@')?id:path.basename(id)]});
    return exports;
  }
  deps.StandardIconService = load(iconCode);
  const {BundledIconCleanup} = load(cleanupCode);
  const run = () => BundledIconCleanup.removeDuplicates(() => state.running);
  const { StandardIconService: icons } = deps.StandardIconService;
  const markPending = name => icons.pending.set(`${media.generation()}:${name}`, Promise.resolve(name));
  return { add, candidate, open, removed, reads, entries, state, icons, markPending, run };
}

test('only byte-identical CDN icons with a bundled counterpart are removed, even across partial reads', async () => {
  const h=harness();
  h.state.limit=4093;
  const changed=Buffer.from(avatar);changed[changed.length-1]^=1;
  h.candidate('UI_AvatarIcon_Hutao.png');
  h.candidate('old.png',changed);
  h.candidate('different-size.png',avatar.subarray(1));
  h.candidate('large.png');h.entries.get(cache+'large.png').stat.size=h.icons.MAX_BYTES+1;
  h.candidate('link.png');h.add(cache+'link.png',avatar,'link');
  h.candidate('blank.png',Buffer.alloc(0),Buffer.alloc(0));
  for(const name of ['unbundled.png','image.part','subdirectory/inner.png','unsafe.name.png'])h.add(cache+name);
  h.add('/cache/remote/Linked',[],'link');h.add('/cache/remote/Linked/keep.png');
  for(const dir of ['rawicons','wallpaper','remoteimg','../files/background-video'])h.add('/cache/'+dir+'/keep.png');
  const result=await h.run();
  assert.deepEqual(h.removed,[cache+'UI_AvatarIcon_Hutao.png']);
  assert.equal(result.bytes,avatar.length);assert.equal(result.removed,1);assert.equal(result.errors,0);
  assert.equal(result.cancelled,false);assert.equal(h.open.size,0);
  assert.deepEqual([...new Set(h.reads.map(([name])=>name))],[cache+'UI_AvatarIcon_Hutao.png',cache+'old.png']);
  const again=await h.run();assert.equal(again.removed,0);
});

test('replacement, invalidation, short reads, cancellation and in-flight downloads never delete an unverified icon',async()=>{
  for (const scenario of ['replace','mtime','permission','link','cancel','clear','pending','short','readError']) {
    const h=harness();h.candidate('match.png');
    h.state.duringRead=name=>{
      h.state.duringRead=undefined;
      if(scenario==='replace') h.add(name, Buffer.alloc(avatar.length));
      if(scenario==='mtime') h.entries.get(name).stat={...h.entries.get(name).stat,mtimeNs:123n};
      if(scenario==='permission') h.add('/cache/remote',[],'link');
      if(scenario==='link') h.add(name,avatar,'link');
      if(scenario==='cancel') h.state.running=false;
      if(scenario==='clear') h.state.generation++;
      if(scenario==='pending') h.markPending(name);
      if(scenario==='short') h.state.limit=0;
      if(scenario==='readError') throw Error('cannot read');
    };
    const result=await h.run();
    assert.equal(h.open.size,0,scenario);assert.equal(result.removed,0,scenario);assert.deepEqual(h.removed,[],scenario);
    assert.equal(result.cancelled,['cancel','clear'].includes(scenario),scenario);
    if(scenario==='readError')assert.equal(result.errors,1);
  }
});

test('unsafe roots and active downloads are skipped, cleanup lock releases after completion',async()=>{
  const h=harness(); h.candidate('match.png');
  h.state.root='';assert.equal(h.icons.localPath('AvatarIcon','match'),'');assert.equal((await h.run()).cancelled,true);
  h.state.root='/cache';h.markPending(cache+'match.png');
  assert.equal((await h.run()).removed,0);assert.equal(h.reads.length,0);
  h.icons.pending.clear();
  const inspecting=h.run();await assert.rejects(h.run(),/比对/);
  assert.equal((await inspecting).removed,1);
  h.add('/cache/remote',[],'link');h.candidate('keep.png');assert.equal((await h.run()).removed,0);
  assert.equal(h.entries.has(cache+'keep.png'),true);
  const ui=fs.readFileSync(path.join(root,'ets/pages/SettingPage.ets'),'utf8');
  assert.ok(ui.includes('this.clearMediaCache(true)'));assert.ok(ui.includes('this.cancelIconCheck = true'));
});
