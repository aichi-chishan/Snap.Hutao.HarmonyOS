// Exercise the production Download picker, layout, I/O and request ownership on an isolated CI filesystem.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const fsp = require('node:fs/promises');
const path = require('node:path');
const os = require('node:os');
const vm = require('node:vm');
const crypto = require('node:crypto');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.join(__dirname, '../entry/src/main/ets');
const chunks = new Map();
const digest = bytes => crypto.createHash('sha256').update(bytes).digest('hex');
const sha = '3'.repeat(40);
const preview = 'a'.repeat(64);
const png = fs.readFileSync(path.join(root, '../resources/rawfile/icons/NameCardIcon/UI_NameCardIcon_Eula.png'));
const gate = () => { let resolve; const promise = new Promise(done => { resolve = done; }); return { resolve, promise }; };

async function harness(t, count = 1) {
  const temp = await fsp.mkdtemp(path.join(os.tmpdir(), 'ht-download-'));
  t.after(async () => { await fsp.rm(temp, { recursive: true, force: true }); });
  const base = path.join(temp, 'Download', 'hutao');
  const privateBase = path.join(temp, 'private');
  await fsp.mkdir(base, { recursive: true });
  await fsp.mkdir(privateBase);
  const images = Array.from({length:count}, (_, i) => ({
    path: 'icons/AvatarIcon/Avatar_' + i + '.png', size: png.length, sha256: digest(png), preview,
  }));
  const index = { revision: sha, schema: 1, images };
  const state = { files: new Map(), active: 0, max: 0, opens: 0, urls: [], short: false, saves: 0,
    location: 'file://' + base, reply: () => Uint8Array.from(png).buffer };
  const fileIo = {
    OpenMode: { CREATE: fs.constants.O_CREAT, READ_ONLY: fs.constants.O_RDONLY,
      WRITE_ONLY: fs.constants.O_WRONLY, READ_WRITE: fs.constants.O_RDWR, NOFOLLOW: fs.constants.O_NOFOLLOW },
    async access(p) { return fs.existsSync(p); },
    mkdir: p => fsp.mkdir(p),
    listFile: async (p, options) => { assert.equal(options.recursion, false); return (await fsp.readdir(p)).slice(0, options.listNum); },
    mkdtemp: p => fsp.mkdtemp(p.slice(0,-6)),
    rmdir: p => fsp.rmdir(p), unlink: p => fsp.unlink(p),
    async lstat(p) {
      const info = await fsp.lstat(p, { bigint: true });
      // Stage API 26 reports numeric seconds plus optional bigint nanoseconds. Node's Date objects compare by identity.
      return { size: Number(info.size), ino: Number(info.ino), ctime: Number(info.ctimeMs)/1000, mtime: Number(info.mtimeMs)/1000,
        ctimeNs: info.ctimeNs, mtimeNs: info.mtimeNs, isFile:()=>info.isFile(), isDirectory:()=>info.isDirectory(),
        isSymbolicLink:()=>info.isSymbolicLink() };
    },
    async open(p, flags) { const file = await fsp.open(p, flags); state.files.set(file.fd, file); return file; },
    async stat(fd) { return state.files.get(fd).stat(); },
    async close(file) { state.files.delete(file.fd); await file.close(); },
    async read(fd, buffer) { return (await state.files.get(fd).read(new Uint8Array(buffer))).bytesRead; },
    async write(fd, buffer) { return (await state.files.get(fd).write(new Uint8Array(buffer,0,buffer.byteLength-(state.short?1:0)))).bytesWritten; },
    async truncate(fd, size) { await state.files.get(fd).truncate(size); },
    async fsync(fd) { await state.files.get(fd).sync(); },
    async moveFile(src, dest, mode) {
      assert.equal(mode, 1);
      if (state.beforeMove) await state.beforeMove(dest);
      await fsp.link(src, dest); await fsp.unlink(src);
    },
  };
  const manager = { async getRawFileContent(file) {
    if (file === 'build-revision.txt') return Buffer.from(sha + '\n');
    assert.equal(file, 'managed-assets.json');
    return Buffer.from(JSON.stringify(index));
  } };
  const context = {};
  const kit = {
    '@kit.CoreFileKit': { fileIo, storageStatistics: { getCurrentBundleStats: async () => state.stats?.() },
      picker: { DocumentPickerMode: { DOWNLOAD: 1 }, DocumentSaveOptions: class {},
        DocumentViewPicker: class {
          constructor(c) { assert.equal(c, context); }
          async save(opts) {
            assert.deepEqual(Object.keys(opts), ['pickerMode']); assert.equal(opts.pickerMode, 1);
            state.saves++; if (state.fail) throw Error('blocked');
            return [state.location];
          }
        } },
      fileUri: { FileUri: class { constructor(uri) { this.path = uri.substring('file://'.length); } },
        getUriFromPath: p => 'file://' + p } },
    '@kit.ArkTS': { util: {
      TextDecoder: { create: () => ({decodeToString: bytes => Buffer.from(bytes).toString()}) },
      TextEncoder: { create: () => ({encodeInto: text => Uint8Array.from(Buffer.from(text))}) },
    } },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd(name) {
      assert.equal(name, 'SHA256'); const hash = crypto.createHash('sha256');
      return { async update(blob) { hash.update(blob.data); }, async digest() { return {data:hash.digest()}; } };
    } } },
    '@kit.NetworkKit': { http: { RequestMethod: {GET:'GET'}, HttpDataType: {ARRAY_BUFFER:1}, ResponseCode: {OK:200},
      createHttp() {
        state.opens++; return {
          async request(url, opts) {
            assert.equal(opts.method, 'GET'); assert.equal(opts.maxRedirects, 0); assert.equal(opts.usingCache,false);
            assert.equal(opts.header,undefined); assert.ok(opts.maxLimit<=8*1024*1024);
            state.urls.push(url); state.active++; state.max=Math.max(state.max,state.active);
            try { return { responseCode:200, result:await state.reply(url) }; }
            finally { state.active--; }
          },
          destroy() { state.opens--; },
        };
      } } },
    'data/prefs/PreferencesStore': { PreferencesStore: {
      getBool: (_,fallback)=>state.optIn??fallback, setBool: (_,value)=>{state.optIn=value;}
    } },
    'common/AppContext': { AppContextProvider:{ getFilesDir:()=>privateBase, getAppContext:()=>context, getResourceManager:()=>manager } },
  };
  const modules = new Map();
  function load(name) {
    if (kit[name]) return kit[name];
    if (modules.has(name)) return modules.get(name);
    const file = path.join(root,name+'.ets');
    if (!chunks.has(file)) {
      const r = ts.transpileModule(fs.readFileSync(file,'utf8').replace(/^@Observed\s*$/gm,''),{reportDiagnostics:true,
        compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
      assert.equal(r.diagnostics.length,0); chunks.set(file,r.outputText);
    }
    const exports = {}; modules.set(name,exports);
    vm.runInThisContext('(function(require,exports){'+chunks.get(file)+'\n})',{filename:file})(
      id => load(id.startsWith('.') ? path.posix.normalize(path.posix.join(path.posix.dirname(name),id)) : id), exports);
    return exports;
  }
  const { DownloadLibraryService: Library } = load('service/DownloadLibraryService');
  const { DownloadWorkspace: Workspace, DownloadArea: Area } = load('data/local/DownloadWorkspace');
  const { LibraryManifest: Manifest } = load('model/LibraryManifest');
  const { JsonDocument } = load('data/local/JsonDocument');
  const library = Library.getInstance();
  const image = (id = 0, current = () => true, allow = true) => library.image('AvatarIcon','Avatar_'+id,current,allow);
  const file = (id = 0, area = Area.CACHE) => path.join(base,area,'AvatarIcon','Avatar_'+id+'-'+digest(png).slice(0,16)+'.png');
  const { ExchangeDestination } = load('service/ExchangeDestination');
  return { state, base, privateBase, index, ExchangeDestination, load, Workspace, Area, Manifest, Library, JsonDocument, library, image, file };
}

test('one system-owned folder, three distinct areas and no persistent writes outside it', async t => {
  const h=await harness(t);
  const [a,b] = await Promise.all([h.Workspace.open(),h.Workspace.open()]);
  assert.equal(a,b);assert.equal(a.displayPath,'Download/hutao');assert.equal(a.shared,true);assert.equal(h.state.saves,1);
  assert.deepEqual((await fsp.readdir(h.base)).sort(),['数据','缓存','导出'].sort());
  assert.deepEqual(await fsp.readdir(h.privateBase),[]);
  await assert.rejects(a.filePath(h.Area.DATA,'..','valid.json'));
  await assert.rejects(a.filePath(h.Area.DATA,'','../user.json'));
  await assert.rejects(a.filePath('..','','valid.json'));
  const doc=await h.JsonDocument.prepare('{"name":"测试"}',512);
  await assert.rejects(a.exportDocument('backup.json',doc,()=>true));
  await assert.rejects(h.Library.exportFile('UIAF',doc,()=>false));
  await h.Library.exportFile('UIAF',doc,()=>true);
  const dir=path.join(h.base,h.Area.EXPORT),files=await fsp.readdir(dir);
  assert.equal(files.length,1);assert.match(files[0],/^UIAF_\d+\.json$/);
  assert.equal(await fsp.readFile(path.join(dir,files[0]),'utf8'),'{"name":"测试"}');
  assert.equal(h.state.files.size,0);
});

test('selection failure, a shared root and a removed download directory never expose private files',async t=>{
  const h=await harness(t);
  const uri=h.state.location;
  h.state.fail=true;const local=await h.Workspace.open();assert.equal(local.shared,false);
  await assert.rejects(h.Library.exportFile('UIGF',await h.JsonDocument.prepare('{}',128),()=>true));
  assert.deepEqual(await fsp.readdir(h.base),[]);
  h.state.fail=false;h.state.location=uri.slice(0,-6);
  assert.equal((await h.Workspace.open(true)).shared,false,'never accept the root of Download');
  h.state.location=uri;
  const target=await h.Workspace.open(true);assert.ok(target.shared);
  await fsp.rename(path.join(h.base,h.Area.CACHE),path.join(h.base,'ownedByUser'));
  await fsp.symlink(h.privateBase,path.join(h.base,h.Area.CACHE),'dir');
  await assert.rejects(target.save(h.Area.CACHE,'AvatarIcon','abc.png',png,()=>true));
  assert.equal((await h.Workspace.open(true)).shared,false);
  assert.deepEqual(await fsp.readdir(h.privateBase),['Hutao']);
});

test('the packaged catalog pins the commit and prevents unbounded or ambiguous image references',async t=>{
  const h=await harness(t),parse=index=>h.Manifest.parse(JSON.stringify(index),sha);
  assert.equal(parse(h.index).images.size,1);
  assert.throws(()=>parse({...h.index,revision:'b'.repeat(40)}));
  assert.throws(()=>parse({...h.index,images:[...h.index.images,...h.index.images]}));
  for (const change of [{path:'icons/AvatarIcon/../name.png'},{path:'icons/../image.png'},{size:0},
    {size:8*1024*1024+1},{size:1.25},{path:'https://example.invalid/a.png'},{sha256:sha},{preview:'missing'}]) {
    assert.throws(()=>parse({...h.index,images:[{...h.index.images[0],...change}]}));
  }
});

test('large images coalesce, reject the wrong digest, use the exact revision and survive app relaunch',async t=>{
  const h=await harness(t),entered=gate(),release=gate();
  h.state.reply=async url=>{
    if(url.startsWith('https://static.')) { entered.resolve();await release.promise;return new Uint8Array(png.length).buffer; }
    assert.ok(url.endsWith('/'+sha+'/entry/src/main/resources/rawfile/icons/AvatarIcon/Avatar_0.png'));
    return Uint8Array.from(png).buffer;
  };
  const first=h.image();const second=h.image();await entered.promise;
  assert.equal(h.state.urls.length,1);release.resolve();
  const expected='file://'+h.file();
  assert.deepEqual(await Promise.all([first,second]),[expected,expected]);
  assert.equal(h.state.urls.length,2);assert.deepEqual(await fsp.readFile(h.file()),png);
  await h.library.start(true);
  assert.equal(await h.image(0,()=>true,false),expected);
  assert.equal(h.state.urls.length,2);assert.equal(h.state.opens,0);
  await fsp.writeFile(h.file(),Buffer.alloc(png.length));
  assert.equal(await h.image(0,()=>true,false),'');
  assert.equal(h.state.files.size,0);
});

test('a short write, destination collision and stale navigation never publish a partial image',async t=>{
  const h=await harness(t,3);
  h.state.short=true;assert.equal(await h.image(0),'');assert.equal(fs.existsSync(h.file(0)),false);
  h.state.short=false;h.state.beforeMove=file=>fsp.writeFile(file,'kept');
  assert.equal(await h.image(1),'');assert.equal(await fsp.readFile(h.file(1),'utf8'),'kept');
  h.state.beforeMove=undefined;let active=true;const entered=gate(),release=gate();
  h.state.reply=async()=>{entered.resolve();await release.promise;return Uint8Array.from(png).buffer;};
  const stale=h.image(2,()=>active);
  await entered.promise;active=false;release.resolve();assert.equal(await stale,'');
  assert.equal(fs.existsSync(h.file(2)),false);
  assert.equal(h.state.opens+h.state.files.size,0);
  assert.deepEqual(await fsp.readdir(path.dirname(h.file())),[path.basename(h.file(1))]);
});

test('partial pack cancellation, resume, verification and cache cleanup respect user-owned neighbors',async t=>{
  const h=await harness(t,12),entered=gate(),release=gate();let status;
  const unsubscribe=h.library.subscribe(snapshot=>{status=snapshot;});
  await h.library.start();
  assert.equal(status.total,12);assert.equal(status.phase,'ready');
  assert.equal(await h.image(),'file://'+h.file());
  h.state.reply=async()=>{entered.resolve();await release.promise;return Uint8Array.from(png).buffer;};
  const run=h.library.manage(false);
  await entered.promise;h.library.stop();release.resolve();await run;
  assert.equal(status.phase,'stopped');assert.equal(status.busy,false);assert.ok(status.savedCount<12);
  await h.library.manage(false);
  assert.equal(status.savedCount,12);assert.equal(status.phase,'done');assert.ok(h.state.max<=4);
  const sent=h.state.urls.length;await h.library.manage(false);assert.equal(h.state.urls.length,sent);
  const neighbor=path.join(path.dirname(h.file()),'mine.png');
  await fsp.writeFile(neighbor,'untouched');await fsp.writeFile(h.file(),Buffer.alloc(png.length));
  await h.library.manage(true);
  assert.equal(status.phase,'partial');assert.equal(status.failed,1);assert.ok(fs.existsSync(h.file()));
  await fsp.writeFile(h.file(),png);await h.library.manage(true);assert.equal(status.cacheCount,0);
  assert.equal(fs.existsSync(h.file()),false);assert.equal(await fsp.readFile(neighbor,'utf8'),'untouched');
  assert.deepEqual(await fsp.readFile(h.file(0,h.Area.DATA)),png);
  assert.equal(await h.image(),'file://'+h.file(0,h.Area.DATA));
  assert.equal(status.savedCount,12);assert.equal(h.state.opens+h.state.files.size,0);unsubscribe();
});

test('exchange opt-in is device local and never redirects a full backup', async t => {
  const h=await harness(t);
  const dest=h.ExchangeDestination,doc=await h.JsonDocument.prepare('{"list":[]}',512);
  assert.equal(dest.enabled(),false);assert.equal(await dest.initialFolder(),'');
  assert.equal(await dest.save('UIGF',doc,()=>true),false);
  assert.equal(h.state.saves,0);
  assert.equal(dest.select(true),true);
  assert.equal(await dest.initialFolder(),'file://'+path.join(h.base,h.Area.EXPORT));
  await assert.rejects(dest.save('backup',doc,()=>true));
  assert.equal(await dest.save('UIAF',doc,()=>false),false);
  for (const kind of ['UIGF','UIAF','UIIF']) assert.equal(await dest.save(kind,doc,()=>true),true);
  assert.deepEqual((await fsp.readdir(path.join(h.base,h.Area.EXPORT))).map(file=>file.slice(0,4)).sort(),['UIAF','UIGF','UIIF']);
  assert.equal(dest.select(false),true);assert.equal(await dest.initialFolder(),'');
  assert.equal(await dest.save('UIIF',doc,()=>true),false);
  const settings = fs.readFileSync(path.join(root,'pages/SettingPage.ets'),'utf8');
  assert.doesNotMatch(settings.slice(settings.indexOf('  async exportBackup()'),settings.indexOf('  private async confirmRestoreBackup')),
    /ExchangeDestination|DownloadLibraryService|exportDocument/);
});

test('cache cleanup notices a same-size replacement after digest verification',async t=>{
  const h=await harness(t);
  await h.image();
  const directory=await h.Workspace.open(),target=h.file();
  const replaced=await directory.removeCache('AvatarIcon',path.basename(target),png.length,async bytes=>{
    assert.equal(digest(bytes),digest(png));
    await fsp.rename(target,target+'.preserved');
    await fsp.writeFile(target,Buffer.alloc(png.length));
    return true;
  },()=>true);
  assert.equal(replaced,false);
  assert.deepEqual(await fsp.readFile(target),Buffer.alloc(png.length));
  assert.deepEqual(await fsp.readFile(target+'.preserved'),png);
});

test('system usage counts app plus data only; slow or unsupported stats do not corrupt a later screen',async t=>{
  const h = await harness(t);
  const Usage = h.load('service/ApplicationStorageUsage').ApplicationStorageUsage;
  const View = h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel;
  for(const malformed of [{appSize:-1,cacheSize:0,dataSize:5},{appSize:3,dataSize:5,cacheSize:6},
    {appSize:Infinity,dataSize:7,cacheSize:1},{appSize:1,dataSize:NaN,cacheSize:0}]){
    h.state.stats=()=>malformed;
    assert.equal(await Usage.read(),undefined);
  }
  h.state.stats=()=>{throw Error('unsupported')};
  assert.equal(await Usage.read(),undefined);
  const old=gate(),latest=gate();
  const view=new View();
  h.state.stats=()=>old.promise;
  view.attach();
  h.state.stats=()=>({appSize:150,dataSize:60,cacheSize:20});
  await view.measure();
  assert.equal(view.usage.total,210);assert.equal(view.usage.data-view.usage.cache,40);
  old.resolve({appSize:500,dataSize:0,cacheSize:0});
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(view.usage.total,210,'old measurement cannot replace the current usage');
  const pending=view.usage;
  h.state.stats=()=>latest.promise;const detached=view.measure();view.detach();
  latest.resolve({appSize:20,dataSize:2,cacheSize:1});await detached;
  assert.equal(view.usage,pending);
  assert.equal(view.size(2**30),'1.00 GiB');
  await h.library.start();
});
