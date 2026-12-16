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
  const state = { prefs:new Map(), files: new Map(), active: 0, max: 0, opens: 0, urls: [], short: false, saves: 0,
    location: 'file://' + base, reply: () => Uint8Array.from(png).buffer };
  const fileIo = {
    OpenMode: { CREATE: fs.constants.O_CREAT, READ_ONLY: fs.constants.O_RDONLY,
      WRITE_ONLY: fs.constants.O_WRONLY, READ_WRITE: fs.constants.O_RDWR, NOFOLLOW: fs.constants.O_NOFOLLOW },
    async access(p) { return fs.existsSync(p); },
    mkdir: p => fsp.mkdir(p),
    listFile: async (p, options) => {
      assert.equal(options.recursion, false);
      if (state.badDirectory===p) throw Error('folder unavailable');
      return (await fsp.readdir(p)).slice(0, options.listNum);
    },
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
            return [state.pickLocation ? await state.pickLocation() : state.location];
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
    'data/local/BundledIconCache': { BundledIconCache: { installedBundle:async()=>state.iconKey??'assets-'+sha.padEnd(64,'a') } },
    'data/remote/GameDataUpdater': { GameDataUpdater: {
      idleAt:id=>!state.updating && id===(state.operation??0), updateStatus:()=>({id:state.operation??0,settled:!state.updating}),
    } },
    'data/remote/HarmonySnapshotIo': { HarmonySnapshotIo: class {
      acquire(){if(state.writeLock)throw Error('locked');state.writeLock=true;return {};}
      release(){state.writeLock=false;}
    } },
    'service/MediaCacheService': { MediaCacheService: {generation:()=>state.generation??0,
      isCurrent:version=>version===(state.generation??0)&&!state.clearing} },
    'data/prefs/PreferencesStore': { PreferencesStore: {
      getBool: (key,fallback)=>state.prefs.get(key)??fallback,
      getNumber: (key,fallback)=>state.prefs.get(key)??fallback,
      setBool: (key,value)=>{if(state.prefError)throw Error('no store');state.prefs.set(key,value);},
      saveLocalChoice: async (key,value)=>{
        if (state.prefError) throw Error('no store');
        if (state.flushChoice && !await state.flushChoice(key,value)) return false;
        state.prefs.set(key,value);return true;
      }
    } },
    'common/AppContext': { AppContextProvider:{ getFilesDir:()=>privateBase, getCacheDir:()=>path.join(temp,'cache'), getAppContext:()=>context, getResourceManager:()=>manager } },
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
  const { LibraryManifest: Manifest, LibraryAction: Action, LibraryPack: Pack } = load('model/LibraryManifest');
  const { JsonDocument } = load('data/local/JsonDocument');
  const library = Library.getInstance();
  const image = (id = 0, current = () => true, allow = true) => library.image('AvatarIcon','Avatar_'+id,current,allow);
  const file = (id = 0, area = Area.CACHE) => path.join(base,area,'AvatarIcon','Avatar_'+id+'-'+digest(png).slice(0,16)+'.png');
  const { ExchangeDestination } = load('service/ExchangeDestination');
  return { state, base, privateBase, index, ExchangeDestination, load, Workspace, Area, Manifest, Pack, Action, Library, JsonDocument, library, image, file };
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
  const run=h.library.manage(h.Action.DOWNLOAD);
  await entered.promise;h.library.stop();release.resolve();await run;
  assert.equal(status.phase,'stopped');assert.equal(status.busy,false);assert.ok(status.savedCount<12);
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(status.savedCount,12);assert.equal(status.phase,'done');assert.ok(h.state.max<=4);
  const sent=h.state.urls.length;await h.library.manage(h.Action.DOWNLOAD);assert.equal(h.state.urls.length,sent);
  const neighbor=path.join(path.dirname(h.file()),'mine.png');
  await fsp.writeFile(neighbor,'untouched');await fsp.writeFile(h.file(),Buffer.alloc(png.length));
  await h.library.manage(h.Action.CLEAR_CACHE);
  assert.equal(status.phase,'partial');assert.equal(status.failed,1);assert.ok(fs.existsSync(h.file()));
  await fsp.writeFile(h.file(),png);await h.library.manage(h.Action.CLEAR_CACHE);assert.equal(status.cacheCount,0);
  assert.equal(fs.existsSync(h.file()),false);assert.equal(await fsp.readFile(neighbor,'utf8'),'untouched');
  assert.deepEqual(await fsp.readFile(h.file(0,h.Area.DATA)),png);
  assert.equal(await h.image(),'file://'+h.file(0,h.Area.DATA));
  assert.equal(status.savedCount,12);assert.equal(h.state.opens+h.state.files.size,0);unsubscribe();
});

function addArt(h) {
  const first=h.index.images[0];
  h.index.images.push({...first,path:'icons/NameCardPic/Cards.png'},
    {path:'icons/GachaAvatarIcon/Portrait.png',size:png.length,sha256:digest(png)});
}

test('directory errors cannot erase the bundled catalog or authorize unverified fallbacks',async t=>{
  const h=await harness(t);addArt(h);
  await h.library.start();assert.equal(await h.library.selectOnDemand(false),true);
  let status;h.library.subscribe(s=>{status=s;});
  h.state.badDirectory=path.join(h.base,h.Area.CACHE,'AvatarIcon');
  await fsp.mkdir(h.state.badDirectory);
  await h.library.start(true);
  assert.equal(status.phase,'unavailable');assert.equal(status.total,0);
  assert.equal(await h.library.isListed('GachaAvatarIcon','Portrait'),true);
  assert.equal(await h.library.isListed('AvatarIcon','Unlisted'),false);
  assert.equal(await h.library.image('GachaAvatarIcon','Portrait',()=>true),'');
  const version=h.index.revision;h.index.revision='0'.repeat(40);h.state.badDirectory='';
  await h.library.start(true);
  assert.equal(await h.library.isListed('GachaAvatarIcon','Portrait'),undefined,'catalog unavailable cannot certify an unlisted resource');
  h.index.revision=version;await h.library.start(true);
  assert.equal(status.phase,'ready');assert.equal(status.onDemand,false);
  assert.equal(await h.image(),'');assert.deepEqual(h.state.urls,[]);
});

test('first use retries a failed catalog in place without a transfer or a system usage read',async t=>{
  const h=await harness(t);
  const guide=fs.readFileSync(path.join(root,'components/FirstUseGuide.ets'),'utf8');
  const step=guide.slice(guide.indexOf('struct SetupImages'),guide.indexOf('export struct FirstUseGuide'));
  assert.match(step,/this\.library\.attach\(false\)/);
  assert.match(step,/if \(this\.library\.status\.phase === 'unavailable'\)[\s\S]*common_retry[\s\S]*this\.library\.retryUnavailable\(\)/);
  const model=new (h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel)();
  let stats=0;
  h.state.stats=()=>{stats++;return {appSize:10,dataSize:5,cacheSize:2};};
  h.index.revision='0'.repeat(40);
  model.attach(false);await h.library.start();
  assert.equal(model.status.phase,'unavailable');
  const before=model.status.revision,opens=h.state.saves;
  model.detach();model.retryUnavailable();model.attach(false);await h.library.start();
  assert.equal(model.status.revision,before);
  assert.equal(h.state.saves,opens,'a stale callback or a remount must not force a new picker');
  h.index.revision=sha;
  model.retryUnavailable();model.retryUnavailable();await h.library.start();
  assert.equal(model.status.phase,'ready');
  assert.equal(model.status.total,1);
  assert.equal(model.status.revision,before+1);
  model.retryUnavailable();await h.library.start();
  assert.equal(h.state.saves,opens+1);
  assert.equal(stats,0);
  assert.deepEqual(h.state.urls,[]);
  console.log('first-use download retry', {reopens:h.state.saves-opens,usageReads:stats,downloads:h.state.urls.length});
  model.detach();
});

test('a single original can serve detail and offline owners, even if either owner leaves',async t=>{
  for (const first of ['detail','batch']) {
    for (const leave of ['none','detail','batch','both']) {
      const h=await harness(t),enter=gate(),release=gate();
      let viewing=true,status;
      await h.library.start();
      h.library.subscribe(s=>{status=s;});
      h.state.reply=async()=>{enter.resolve();await release.promise;return Uint8Array.from(png).buffer;};
      const show=()=>h.image(0,()=>viewing);
      const download=()=>h.library.manage(h.Action.DOWNLOAD);
      const initial=first==='detail'?show():download();
      await enter.promise;
      const joined=first==='detail'?download():show();
      await new Promise(resolve=>setImmediate(resolve));
      if(leave==='detail'||leave==='both')viewing=false;
      const keep=leave!=='batch'&&leave!=='both';
      if(!keep)h.library.stop();
      release.resolve();
      const replies=await Promise.all([initial,joined]);
      const displayed=replies[first==='detail'?0:1];
      assert.equal(h.state.urls.length,1,first+' / '+leave);
      assert.equal(displayed,viewing?'file://'+h.file(0,keep?h.Area.DATA:h.Area.CACHE):'');
      assert.equal(status.phase,keep?'done':'stopped');
      assert.equal(fs.existsSync(h.file(0,h.Area.DATA)),keep);
      assert.equal(fs.existsSync(h.file(0,h.Area.CACHE)),!keep&&viewing);
      assert.equal(status.networkBytes,keep||viewing?0:png.length);
      assert.equal(h.state.opens+h.state.files.size,0);
    }
  }
});

test('a batch joining a cache write promotes the verified file locally without another transfer', async t=>{
  const h=await harness(t),enter=gate(),release=gate();
  await h.library.start();
  h.state.beforeMove=async dest=>{if(dest===h.file()){enter.resolve();await release.promise;}};
  const displayed=h.image();await enter.promise;
  const batch=h.library.manage(h.Action.DOWNLOAD);
  release.resolve();await batch;
  assert.equal(await displayed,'file://'+h.file());
  assert.deepEqual(await fsp.readFile(h.file(0,h.Area.DATA)),png);
  assert.equal(h.state.urls.length,1);assert.equal(h.state.opens+h.state.files.size,0);
});

test('opt-out during a committed cache move suppresses the result but keeps verified artwork available offline',async t=>{
  for(const replaced of [false,true]){
    const h=await harness(t);let state;h.library.subscribe(s=>{state=s;});
    await h.library.start();
    h.state.beforeMove=()=>h.library.selectOnDemand(false);
    if(replaced){
      const directory=await h.Workspace.open(),save=directory.save.bind(directory);
      directory.save=async(...args)=>{
        const dest=await save(...args);
        await fsp.writeFile(dest,Buffer.alloc(png.length));
        return dest;
      };
    }
    assert.equal(await h.image(),'','the cancelled viewer cannot receive a URI');
    assert.equal(state.onDemand,false);
    assert.deepEqual([state.cacheCount,state.cacheBytes,state.blockedCount,state.networkBytes],
      replaced?[0,0,1,png.length]:[1,png.length,0,0]);
    assert.equal(await h.image(),replaced?'':'file://'+h.file());
    assert.deepEqual(await fsp.readFile(h.file()),replaced?Buffer.alloc(png.length):png);
    assert.equal(h.state.urls.length,1);assert.equal(h.state.opens+h.state.files.size,0);
  }
});

test('pause inside an offline move accounts for the file once and serves any remaining viewer without a cache copy',async t=>{
  for(const viewing of [false,true]){
    const h=await harness(t),entered=gate(),release=gate();let state;
    h.library.subscribe(s=>{state=s;});await h.library.start();
    const target=h.file(0,h.Area.DATA);
    h.state.beforeMove=async dest=>{if(dest===target){entered.resolve();await release.promise;}};
    const batch=h.library.manage(h.Action.DOWNLOAD);await entered.promise;
    const detail=viewing?h.image():undefined;
    await new Promise(done=>setImmediate(done));
    h.library.stop();release.resolve();await batch;
    if(viewing)assert.equal(await detail,'file://'+target);
    assert.deepEqual([state.phase,state.savedCount,state.savedBytes,state.cacheCount,state.networkBytes],
      ['stopped',1,png.length,0,0]);
    assert.equal(await h.image(0,()=>true,false),'file://'+target);
    assert.equal(fs.existsSync(h.file()),false);
    await h.library.manage(h.Action.DOWNLOAD);
    assert.deepEqual([state.phase,state.savedCount,state.networkBytes,h.state.urls.length],['done',1,0,1]);
    assert.equal(h.state.opens+h.state.files.size,0);
  }
});

test('a stale move cannot change a newer cache generation or a newly selected directory during readback',async t=>{
  for(const mode of ['clear','switch']){
    const h=await harness(t,2);let state;h.library.subscribe(s=>{state=s;});
    await h.image(0);
    let moved=false,switched=false;
    h.state.beforeMove=async()=>{
      if(mode==='clear')await h.library.manage(h.Action.CLEAR_CACHE);
      else await h.library.selectOnDemand(false);
      moved=true;
    };
    const source=h.load('data/remote/LibraryImageSource').LibraryImageSource,read=source.stored;
    source.stored=async(...args)=>{
      const bytes=await read(...args);
      if(mode==='switch'&&moved&&!switched){
        switched=true;h.state.fail=true;await h.library.start(true);
      }
      return bytes;
    };
    assert.equal(await h.image(1),'');
    assert.equal(switched,mode==='switch');
    assert.deepEqual([state.shared,state.cacheCount,state.networkBytes],[mode==='clear',0,2*png.length]);
    assert.equal(await h.image(1,()=>true,false),'');
    assert.deepEqual(await fsp.readFile(h.file(1)),png,'no rollback deletion of a committed move');
    h.state.fail=false;await h.library.start(true);
    assert.equal(await h.image(1,()=>true,false),'file://'+h.file(1));
    assert.equal(h.state.urls.length,2);assert.equal(h.state.opens+h.state.files.size,0);
  }
});

test('a choice is acknowledged only after persistence and opt-out blocks outstanding transfers immediately',async t=>{
  const h=await harness(t,2);addArt(h);await h.library.start();
  const enter=gate(),result=gate(),flush=gate();
  let status;h.library.subscribe(s=>{status=s;});
  h.state.reply=async()=>{enter.resolve();await result.promise;return Uint8Array.from(png).buffer;};
  h.state.flushChoice=async()=>flush.promise;
  const transfer=h.image();await enter.promise;
  const disabling=h.library.selectOnDemand(false);
  assert.equal(status.saving,true);assert.equal(status.onDemand,false);
  assert.equal(await h.library.selectOnDemand(true),false);
  assert.equal(await h.library.selectPack(h.Pack.ART),false);
  await h.library.manage(h.Action.DOWNLOAD);await h.library.start(true);
  assert.equal(await h.image(1),'');
  result.resolve();assert.equal(await transfer,'');assert.equal(h.state.urls.length,1);
  flush.resolve(false);assert.equal(await disabling,false);
  assert.equal(status.onDemand,true);assert.equal(status.saving,false);
  assert.equal(await h.library.selectPack(h.Pack.ART),false);assert.equal(status.pack,h.Pack.ALL);
  assert.equal(h.state.prefs.size,0);
  h.state.flushChoice=async()=>true;
  assert.equal(await h.library.selectPack(h.Pack.ART),true);await h.library.start(true);
  assert.equal(status.pack,h.Pack.ART);assert.equal(status.saving,false);
});

test('scope totals and estimates count a cache promotion once, persist selection and isolate cleanup', async t=>{
  const h=await harness(t,3);addArt(h);
  let state;
  h.library.subscribe(s=>{state=s;});
  await h.library.start();
  const {ALL,ICONS,ART}=h.Pack;
  const view = new (h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel)();
  view.attach(false);
  assert.deepEqual([state.pack,state.total,state.icons.total,state.art.total],[ALL,5,3,2]);
  assert.equal(state.networkBytes,5*png.length);
  const initial=state;
  assert.equal(await h.library.isListed('NameCardPic','Cards'),true);
  assert.equal(await h.library.isListed('NameCardPic','Other'),false);
  await h.image(1);
  assert.equal(state.networkBytes,4*png.length);
  assert.equal(initial.icons.networkBytes,3*png.length,'published snapshots are independent');
  const before=view.status.revision;
  assert.equal(await view.selectPack(ICONS),true);
  assert.equal(await view.manage(h.Action.DOWNLOAD,before),false,'changing range cancels previous review');
  assert.equal(view.selected().networkBytes,2*png.length);
  assert.equal(await view.manage(h.Action.DOWNLOAD,state.revision),true);
  assert.equal(h.state.urls.length,3);
  assert.deepEqual([state.savedCount,state.cacheCount,state.art.savedCount],[3,1,0]);
  assert.equal(state.networkBytes,2*png.length);
  assert.equal(view.selected().savedBytes,3*png.length);
  assert.equal(await view.manage(h.Action.CLEAR_CACHE,state.revision),true);
  assert.equal(state.networkBytes,2*png.length,'removing a duplicate leaves offline bytes available');
  assert.equal(state.cacheCount,0);
  assert.equal(await view.selectPack(ART),true);
  await h.library.start(true);
  assert.equal(state.pack,ART);
  assert.equal(view.selected().networkBytes,2*png.length);
  assert.equal(await view.manage(h.Action.DOWNLOAD,state.revision),true);
  assert.equal(state.planned,2);
  assert.equal(state.savedCount,5);assert.equal(state.networkBytes,0);
  assert.equal(h.state.urls.length,5);
  assert.equal(await view.selectPack(77),false);
  assert.equal(await view.selectPack(ALL),true);
  assert.equal(view.selected().total,5);
  h.state.prefError=true;
  assert.equal(await view.selectPack(ICONS),false);
  assert.equal(await view.selectOnDemand(false),false);
  assert.equal(view.status.pack,ALL);
  view.detach();
  assert.equal(await view.selectPack(ART),false);
  assert.equal(await view.manage(h.Action.DOWNLOAD,state.revision),false);
  assert.equal(h.state.opens+h.state.files.size,0);
});

test('offline verify checks saved files in the selected range only, even on a changed or vanished file',async t=>{
  const h=await harness(t,4);addArt(h);
  let state;
  h.library.subscribe(s=>{state=s;});
  await h.library.start();
  await h.image();
  await h.library.manage(h.Action.DOWNLOAD);
  const count=h.state.urls.length;
  // Keep a valid cached copy and a corrupt offline original. Verification must never copy or replace either.
  const target=h.file(0,h.Area.DATA),gap=h.file(1,h.Area.DATA);
  await fsp.writeFile(target,Buffer.alloc(png.length));
  await fsp.unlink(gap);
  assert.equal(await h.library.selectPack(h.Pack.ICONS),true);
  await h.library.manage(h.Action.VERIFY);
  assert.equal(state.phase,'partial');assert.equal(state.planned,4);assert.equal(state.failed,2);
  assert.equal(state.icons.savedCount,2);assert.equal(state.art.savedCount,2);
  assert.equal(state.icons.networkBytes,png.length);
  assert.equal(h.state.urls.length,count);
  assert.equal(fs.existsSync(gap),false);
  assert.deepEqual(await fsp.readFile(target),Buffer.alloc(png.length));
  assert.deepEqual(await fsp.readFile(h.file()),png);
  await h.library.manage(h.Action.VERIFY);
  assert.equal(state.planned,2);assert.equal(state.phase,'done');
  assert.equal(h.state.urls.length,count);assert.equal(h.state.opens+h.state.files.size,0);
});

test('opt-out blocks implicit fetch and late publication, allows local reads and confirmed offline downloads',async t=>{
  const h=await harness(t,4);addArt(h);
  let state;
  h.library.subscribe(s=>{state=s;});
  const entered=gate(),finish=gate();
  await h.image(0);
  h.state.reply=async()=>{entered.resolve();await finish.promise;return Uint8Array.from(png).buffer;};
  const request=h.image(1);await entered.promise;
  assert.equal(await h.library.selectOnDemand(false),true);
  assert.equal(await h.image(2),'');
  finish.resolve();assert.equal(await request,'');assert.equal(fs.existsSync(h.file(1)),false);
  assert.equal(await h.image(0),'file://'+h.file(0));
  await h.library.start(true);
  assert.equal(state.onDemand,false);
  assert.equal(await h.image(3),'');assert.equal(h.state.urls.length,2);
  assert.equal(h.ExchangeDestination.enabled(),false);
  assert.equal(await h.library.selectPack(h.Pack.ICONS),true);
  const first=gate(),allow=gate();
  h.state.reply=async()=>{first.resolve();await allow.promise;return Uint8Array.from(png).buffer;};
  const run=h.library.manage(h.Action.DOWNLOAD);await first.promise;
  assert.equal(await h.library.selectPack(h.Pack.ART),false);
  assert.equal(await h.library.selectOnDemand(true),false);
  await h.library.manage(h.Action.CLEAR_CACHE);
  allow.resolve();await run;
  assert.equal(state.savedCount,4);assert.equal(h.state.urls.length,5);
  assert.equal(await h.image(1),'file://'+h.file(1,h.Area.DATA));
  assert.equal(await h.library.image('NameCardPic','Cards',()=>true),'');
  assert.equal(await h.library.selectOnDemand(true),true);
  assert.ok(await h.library.image('NameCardPic','Cards',()=>true));
  assert.equal(h.state.urls.length,6);
  assert.equal(h.state.opens+h.state.files.size,0);
});

test('offline removal is scoped to the confirmed group and keeps the cache, exports and unrelated files',async t=>{
  const h=await harness(t,3);addArt(h);await h.image();
  await h.library.manage(h.Action.DOWNLOAD);
  const doc=await h.JsonDocument.prepare('{"list":[]}',512);
  await h.Library.exportFile('UIAF',doc,()=>true);
  const exports=await fsp.readdir(path.join(h.base,h.Area.EXPORT));
  const userFile=path.join(path.dirname(h.file(0,h.Area.DATA)),'my-picture.png');
  await fsp.writeFile(userFile,png);
  const Model=h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel;
  const view=new Model();view.attach(false);assert.equal(await view.selectPack(h.Pack.ICONS),true);
  const count=h.state.urls.length;
  const review=async ok=>view.removeOffline(()=>true,async(total,size)=>{
    assert.deepEqual([total,size],[3,3*png.length]);
    assert.deepEqual(await fsp.readFile(h.file(1,h.Area.DATA)),png,'review never deletes');
    return ok;
  });
  assert.equal(await view.manage(h.Action.REMOVE_OFFLINE,view.status.revision),false);
  await h.library.manage(h.Action.REMOVE_OFFLINE);
  assert.equal(await review(false),true);
  assert.equal(view.status.savedCount,5);
  assert.equal(await review(true),true);
  assert.deepEqual([view.status.phase,view.status.processed,view.status.failed],['done',3,0]);
  assert.equal(view.status.icons.savedCount,0);assert.equal(view.status.art.savedCount,2);
  assert.equal(view.status.networkBytes,2*png.length);
  assert.equal(view.status.cacheCount,1);
  assert.equal(fs.existsSync(h.file(1,h.Area.DATA)),false);
  assert.deepEqual(await fsp.readFile(h.file()),png);
  assert.deepEqual(await fsp.readFile(userFile),png);
  assert.deepEqual(await fsp.readdir(path.join(h.base,h.Area.EXPORT)),exports);
  assert.equal(h.state.urls.length,count);
  assert.equal(await view.manage(h.Action.DOWNLOAD,view.status.revision),true);
  assert.equal(h.state.urls.length,count+2);assert.equal(view.status.savedCount,5);
  assert.equal(h.state.opens+h.state.files.size,0);view.detach();
});

test('a stale offline review cannot act across refresh, range switch, detach or background cancellation',async t=>{
  for(const change of ['refresh','scope','detach','hidden','busy']){
    const h=await harness(t,2);addArt(h);await h.library.manage(h.Action.DOWNLOAD);
    const Model=h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel;
    const page=new Model();page.attach(false);let visible=true;
    const reviewed=await page.removeOffline(()=>visible,async count=>{
      assert.equal(count,4);
      if(change==='refresh')await h.library.start(true);
      else if(change==='scope')await page.selectPack(h.Pack.ART);
      else if(change==='detach'){page.detach();page.attach(false);}
      else if(change==='hidden')visible=false;
      else await h.library.manage(h.Action.VERIFY);
      return true;
    });
    assert.equal(reviewed,false,change);assert.equal(page.status.savedCount,4);
    assert.deepEqual(await fsp.readFile(h.file(0,h.Area.DATA)),png);
    assert.equal(h.state.files.size,0);page.detach();
  }
});

test('offline cleanup leaves a link, corrupt image and same-content replacement untouched',async t=>{
  const h=await harness(t,5);await h.library.manage(h.Action.DOWNLOAD);
  const get=n=>h.file(n,h.Area.DATA);
  const own=path.join(path.dirname(get(0)),'private.png');await fsp.writeFile(own,png);
  await fsp.unlink(get(0));await fsp.symlink(own,get(0));
  await fsp.writeFile(get(1),Buffer.alloc(png.length));
  await fsp.writeFile(get(2),'short');
  let status;h.library.subscribe(value=>status=value);
  const accepted=await h.library.removeOffline(status.revision,()=>true,async(count,bytes)=>{
    assert.equal(count,3);assert.equal(bytes,3*png.length);
    await fsp.rename(get(3),get(3)+'.old');await fsp.writeFile(get(3),png);
    return true;
  });
  assert.equal(accepted,true);
  assert.equal(status.phase,'partial');assert.equal(status.failed,4);
  assert.equal((await fsp.lstat(get(0))).isSymbolicLink(),true);
  assert.deepEqual(await fsp.readFile(get(1)),Buffer.alloc(png.length));
  assert.equal(await fsp.readFile(get(2),'utf8'),'short');
  assert.deepEqual(await fsp.readFile(get(3)),png);assert.deepEqual(await fsp.readFile(own),png);
  assert.equal(fs.existsSync(get(4)),false);assert.equal(h.state.opens+h.state.files.size,0);
});

test('exchange opt-in is device local and never redirects a full backup', async t => {
  const h=await harness(t);
  const dest=h.ExchangeDestination,doc=await h.JsonDocument.prepare('{"list":[]}',512);
  assert.equal(dest.enabled(),false);assert.equal(await dest.initialFolder(),'');
  assert.equal(await dest.save('UIGF',doc,()=>true),'');
  assert.equal(h.state.saves,0);
  assert.equal(await dest.select(true),true);
  assert.equal(await dest.initialFolder(),'file://'+path.join(h.base,h.Area.EXPORT));
  await assert.rejects(dest.save('backup',doc,()=>true));
  assert.equal(await dest.save('UIAF',doc,()=>false),'');
  for (const kind of ['UIGF','UIAF','UIIF']) {
    const name=await dest.save(kind,doc,()=>true);
    assert.ok(name.startsWith(kind+'_'));assert.match(name,/^[A-Z]+_\d+\.json$/);
    assert.equal(await fsp.readFile(path.join(h.base,h.Area.EXPORT,name),'utf8'),'{"list":[]}');
  }
  assert.deepEqual((await fsp.readdir(path.join(h.base,h.Area.EXPORT))).map(file=>file.slice(0,4)).sort(),['UIAF','UIGF','UIIF']);
  assert.equal(await dest.select(false),true);assert.equal(await dest.initialFolder(),'');
  assert.equal(await dest.save('UIIF',doc,()=>true),'');
  const settings = fs.readFileSync(path.join(root,'pages/SettingPage.ets'),'utf8');
  assert.doesNotMatch(settings.slice(settings.indexOf('  async exportBackup()'),settings.indexOf('  private async confirmRestoreBackup')),
    /ExchangeDestination|DownloadLibraryService|exportDocument/);
});

test('export choices wait for a durable write and all visible panels roll back together',async t=>{
  const h=await harness(t),key='storage.download.exchange.v1',dest=h.ExchangeDestination;
  const View=h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel;
  const first=new View(),second=new View();
  await h.library.start();first.attach(false);
  const doc=await h.JsonDocument.prepare('{"list":[]}',512);
  const gate1=gate();
  h.state.flushChoice=async(k,v)=>{assert.equal(k,key);assert.equal(v,true);return gate1.promise;};
  const changing=first.chooseExport(true);second.attach(false);
  assert.equal(first.exportSaving,true);assert.equal(second.exportSaving,true);
  assert.equal(second.exportEnabled,true);assert.equal(dest.enabled(),false);
  assert.equal(second.exportFolder(),'');assert.equal(await second.chooseExport(false),false);
  assert.equal(await dest.save('UIAF',doc,()=>true),'');
  gate1.resolve(false);assert.equal(await changing,false);
  assert.equal(first.exportSaving,false);assert.equal(second.exportEnabled,false);
  assert.equal((await fsp.readdir(path.join(h.base,h.Area.EXPORT))).length,0);
  h.state.flushChoice=undefined;
  assert.equal(await second.chooseExport(true),true);
  assert.equal(first.exportFolder(),'Download/hutao/导出');assert.equal(first.exportEnabled,true);
  const result=await dest.save('UIGF',doc,()=>true);
  assert.equal(second.latestExport(),first.exportFolder()+'/'+result);
  assert.equal(first.latestExport(),second.latestExport());assert.ok(!first.latestExport().includes(h.base));
  const gate2=gate();h.state.flushChoice=async()=>gate2.promise;
  const disabling=first.chooseExport(false);assert.equal(dest.enabled(),false);assert.equal(second.latestExport(),'');
  first.detach();gate2.resolve(false);assert.equal(await disabling,false);
  assert.equal(second.exportEnabled,true);assert.ok(second.latestExport().endsWith(result));
  h.state.flushChoice=undefined;
  assert.equal(await second.chooseExport(false),true);
  assert.equal(await second.chooseExport(true),true);assert.equal(second.latestExport(),'','no old receipt on re-enable');
  second.status.shared=false;second.status.path='/private/never-show';assert.equal(second.exportFolder(),'');
  assert.equal(await second.chooseExport(false),true);assert.equal(await second.chooseExport(true),false);
  second.detach();assert.equal(await second.chooseExport(true),false);
});

test('changing the export location off and on invalidates both the old picker hint and a staged document',async t=>{
  const h=await harness(t),dest=h.ExchangeDestination;
  await dest.select(true);const directory=await h.Workspace.open();
  const entered=gate(),ready=gate(),released=gate();
  directory.exportFolderUri=async()=>{entered.resolve();return released.promise;};
  const hint=dest.initialFolder();await entered.promise;
  const doc=await h.JsonDocument.prepare('{"list":[]}',512);
  const save=dest.save('UIIF',{write:async(path,current)=>{
    await doc.write(path,current);ready.resolve();await released.promise;
  }},()=>true);
  await ready.promise;await dest.select(false);await dest.select(true);
  released.resolve('file://stale');assert.equal(await hint,'');assert.equal(await save,'');
  assert.deepEqual(await fsp.readdir(path.join(h.base,h.Area.EXPORT)),[]);
  const paths=await Promise.all([dest.save('UIIF',doc,()=>true),dest.save('UIIF',doc,()=>true)]);
  assert.equal(new Set(paths).size,2);assert.ok(paths.every(name=>name.startsWith('UIIF_')));
  assert.deepEqual((await fsp.readdir(path.join(h.base,h.Area.EXPORT))).sort(),paths.sort());
});

async function secondVolume(h) {
  // Different physical roots intentionally share the entire display path, including the app folder.
  const folder = path.join(path.dirname(h.privateBase), 'volume-b', 'Download', 'hutao');
  await fsp.mkdir(folder, { recursive: true });
  return folder;
}

test('an older system picker finishing last cannot reclaim the export location', async t => {
  const h = await harness(t), dest = h.ExchangeDestination;
  const entered = gate(), release = gate(), other = await secondVolume(h);
  await dest.select(true);
  const doc = await h.JsonDocument.prepare('{"list":[]}', 512);
  h.state.pickLocation = () => {
    h.state.pickLocation = undefined;
    entered.resolve();
    return release.promise;
  };
  const hint = dest.initialFolder(), saving = dest.save('UIGF', doc, () => true);
  await entered.promise;
  h.state.location = 'file://' + other;
  await h.library.start(true);
  const current = await h.Workspace.open();
  const committed = await dest.save('UIIF', doc, () => true);
  assert.ok(committed);
  release.resolve('file://' + h.base);
  assert.equal(await hint, '');
  assert.equal(await saving, '');
  assert.ok(h.Workspace.isCurrent(current));
  assert.equal(await dest.initialFolder(), 'file://' + path.join(other, h.Area.EXPORT));
  assert.deepEqual(await fsp.readdir(path.join(other, h.Area.EXPORT)), [committed]);
  assert.deepEqual(await fsp.readdir(path.join(h.base, h.Area.EXPORT)), []);
});

for (const mode of ['same display name', 'private fallback']) {
  test(`refresh to a ${mode} cancels an old picker hint and staged export without changing opt-in`, async t => {
    const h = await harness(t), dest = h.ExchangeDestination;
    await h.library.start();
    assert.equal(await dest.select(true), true);
    const old = await h.Workspace.open(), other = await secondVolume(h);
    const entered = gate(), staged = gate(), release = gate();
    old.exportFolderUri = async () => { entered.resolve(); await release.promise; return 'file://old-volume'; };
    const hint = dest.initialFolder();
    await entered.promise;
    const doc = await h.JsonDocument.prepare('{"list":[]}', 512);
    const saving = dest.save('UIAF', { async write(file, current) {
      await doc.write(file, current);
      staged.resolve();
      await release.promise;
    } }, () => true);
    await staged.promise;
    h.state.location = 'file://' + other;
    h.state.fail = mode === 'private fallback';
    const refreshing = h.library.start(true);
    assert.equal(h.Workspace.isCurrent(old), false, 'invalidate immediately, before reloading the index');
    await refreshing;
    assert.equal(dest.enabled(), true);
    release.resolve();
    assert.equal(await hint, '');
    assert.equal(await saving, '');
    assert.deepEqual(await fsp.readdir(path.join(h.base, h.Area.EXPORT)), []);
    if (h.state.fail) {
      assert.equal(await dest.initialFolder(), '');
      assert.equal(await dest.save('UIAF', doc, () => true), '');
      assert.equal(fs.existsSync(path.join(h.privateBase, 'Hutao', h.Area.EXPORT)), false);
    } else {
      assert.equal(await dest.initialFolder(), 'file://' + path.join(other, h.Area.EXPORT));
      assert.deepEqual(await fsp.readdir(path.join(other, h.Area.EXPORT)), []);
    }
    assert.equal(h.state.files.size, 0);
  });
}

test('a receipt survives an ordinary refresh but never follows a same-named folder or a replacement', async t => {
  const h = await harness(t), dest = h.ExchangeDestination;
  const View = h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel;
  const view = new View(), seen = [];
  await h.library.start();
  view.attach(false);
  assert.equal(await view.chooseExport(true), true);
  const unsubscribe = dest.subscribe((enabled, saving, receipt) => seen.push([enabled, saving, receipt]));
  const doc = await h.JsonDocument.prepare('{"list":[]}', 512);
  const first = await dest.save('UIGF', doc, () => true);
  const folder = 'Download/hutao/导出';
  assert.ok(first);
  assert.equal(view.latestExport(), folder + '/' + first);
  const refresh = h.library.start(true);
  assert.equal(view.latestExport(), '');
  await refresh;
  assert.equal(view.latestExport(), folder + '/' + first);
  assert.deepEqual(seen.at(-1), [true, false, view.latestExport()]);

  const other = await secondVolume(h);
  h.state.location = 'file://' + other;
  await h.library.start(true);
  assert.equal(view.exportFolder(), folder);
  assert.equal(view.latestExport(), '');
  assert.deepEqual(seen.at(-1), [true, false, '']);
  view.detach();
  view.attach(false);
  assert.equal(view.latestExport(), '');
  const second = await dest.save('UIIF', doc, () => true);
  assert.ok(second);
  assert.equal(view.latestExport(), folder + '/' + second);
  await fsp.rename(path.join(other, h.Area.EXPORT), path.join(other, 'previous-export'));
  await h.library.start(true);
  assert.equal(view.latestExport(), '');
  assert.ok(fs.existsSync(path.join(other, 'previous-export', second)));
  assert.ok(fs.existsSync(path.join(h.base, h.Area.EXPORT, first)));
  assert.ok(seen.every(([, , receipt]) => !receipt || /^Download\/hutao\/导出\/[A-Z]+_\d+\.json$/.test(receipt)));
  unsubscribe();
  const count = seen.length;
  await h.library.start(true);
  assert.equal(seen.length, count);
  view.detach();
});

test('a move accepted by the system returns a name once without replacing the new folder receipt', async t => {
  const h = await harness(t), dest = h.ExchangeDestination;
  const View = h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel;
  const view = new View(), entered = gate(), release = gate();
  await h.library.start();
  view.attach(false);
  assert.equal(await view.chooseExport(true), true);
  const other = await secondVolume(h);
  const doc = await h.JsonDocument.prepare('{"list":[]}', 512);
  h.state.beforeMove = async () => {
    h.state.beforeMove = undefined;
    entered.resolve();
    await release.promise;
  };
  const first = dest.save('UIGF', doc, () => true);
  await entered.promise;
  h.state.location = 'file://' + other;
  await h.library.start(true);
  const second = await dest.save('UIAF', doc, () => true);
  assert.ok(second);
  release.resolve();
  const committed = await first;
  assert.match(committed, /^UIGF_\d+\.json$/, 'an empty result would incorrectly start a second save picker');
  assert.deepEqual(await fsp.readdir(path.join(h.base, h.Area.EXPORT)), [committed]);
  assert.deepEqual(await fsp.readdir(path.join(other, h.Area.EXPORT)), [second]);
  assert.equal(view.latestExport(), 'Download/hutao/导出/' + second);
  assert.equal(h.state.files.size, 0);
  view.detach();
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

test('storage visibility controls system usage without detaching the download observer',async t=>{
  const h=await harness(t);
  const view=new (h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel)();
  const first=gate();
  let reads=0;
  h.state.stats=()=>++reads===1?first.promise:{appSize:10,dataSize:12,cacheSize:3};
  view.attach(false);await h.library.start();
  await view.measure();assert.equal(reads,0);
  view.setUsageVisible(true);view.setUsageVisible(false);
  first.resolve({appSize:30,dataSize:10,cacheSize:8});
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(view.usage,undefined);
  view.refresh();await h.library.start();
  assert.equal(view.status.phase,'ready');assert.equal(reads,1);
  view.setUsageVisible(true);
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(reads,2);assert.equal(view.usage.total,22);
  view.detach();await view.measure();assert.equal(reads,2);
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

async function maintenance(t) {
  const h=await harness(t);
  const cache=path.resolve(h.privateBase,'../cache/rawicons');
  const cohort=path.join(h.privateBase,'gamedata/cohort-v1');
  const staging=path.join(cohort,'staging',sha+'-1234567890123-01234567');
  const key='assets-'+sha.padEnd(64,'a');
  h.state.iconKey=key;
  async function write(base,relative,data='file'){
    const file=path.join(base,relative);
    await fsp.mkdir(path.dirname(file),{recursive:true});
    await fsp.writeFile(file,data);return file;
  }
  const files=[
    await write(cache,'2000201-1234567890123/AvatarIcon/old.png'),
    await write(cache,'AvatarIcon/other.png'),
    await write(cache,'assets-'+'b'.repeat(64)+'/Skill/old.png'),
    await write(staging,'metadata/AvatarCurve.json'),
    await write(staging,'icons/ItemIcon/test.png'),
    await write(staging,'complete.json'),
  ];
  const keep=[
    await write(cache,key+'/AvatarIcon/current.png'),
    await write(cache,'AvatarIcon/mine.txt'),
    await write(cache,'unknown/AvatarIcon/x.png'),
    await write(cache,'run-9999/AvatarIcon/y.png'),
    await write(cache,'2000201-1234567890123/Unknown/skip.png'),
    await write(staging,'metadata/personal.json'),
    await write(staging,'mine.txt'),
    await write(cohort,'active.json'),await write(cohort,'active.previous.json'),
    await write(cohort,'staging/invalid-id/metadata/AvatarCurve.json'),
    await write(cohort,'snapshots/'+sha+'-1234567890123-01234567/icons/ItemIcon/test.png'),
    await write(h.base,'数据/AvatarIcon/still.png'),await write(h.base,'导出/mine.json'),
    await write(h.privateBase,'app-data/User.db'),
  ];
  await fsp.symlink(keep[0],path.join(cache,'AvatarIcon/linked.png'));
  await fsp.symlink(path.join(h.base,'数据/AvatarIcon'),path.join(cache,'Skill'),'dir');
  const Service=h.load('service/StorageCleanupService').StorageCleanupService;
  const View=h.load('viewmodel/StorageCleanupViewModel').StorageCleanupViewModel;
  return {...h,Service,View,cache,cohort,staging,files,keep,write};
}

test('cleanup is inspect-only until confirmed, with explicit version, path and snapshot boundaries',async t=>{
  const h=await maintenance(t),service=new h.Service();
  const summary=await service.inspect();
  assert.equal(summary.iconBytes,12);assert.equal(summary.stageBytes,12);assert.equal(summary.count,6);
  for (const file of [...h.files,...h.keep])assert.equal(await fsp.readFile(file,'utf8'),'file');
  const extra=await h.write(h.cache,'AvatarIcon/new.png','later');
  const result=await service.confirm();
  assert.equal(result.count,6);assert.equal(result.bytes(),24);assert.equal(h.state.writeLock,false);
  assert.equal(await fsp.readFile(extra,'utf8'),'later');
  assert.ok(h.files.every(file=>!fs.existsSync(file)));
  assert.ok(h.keep.every(file=>fs.existsSync(file)));
  assert.ok((await fsp.lstat(path.join(h.cache,'AvatarIcon/linked.png'))).isSymbolicLink());
  await assert.rejects(service.confirm());
});

test('a stale cleanup plan cannot follow directory replacements, a new writer, new install or a cache sweep',async t=>{
  const h=await maintenance(t),service=new h.Service();
  for(const mode of ['writer','cache','changed','install','discard']){
    const key=h.state.iconKey;
    await service.inspect();
    if(mode==='writer')h.state.writeLock=true;
    if(mode==='cache')h.state.generation=(h.state.generation??0)+1;
    if(mode==='changed')h.state.operation=(h.state.operation??0)+1;
    if(mode==='install')h.state.iconKey='assets-'+'b'.repeat(64);
    if(mode==='discard')service.discard();
    await assert.rejects(service.confirm(),undefined,mode);
    h.state.writeLock=false;h.state.iconKey=key;
    assert.ok(h.files.every(file=>fs.existsSync(file)));
  }
  h.state.updating=true;await assert.rejects(service.inspect());h.state.updating=false;
  await service.inspect();
  await fsp.rename(h.files[0],h.files[0]+'.prior');await fsp.writeFile(h.files[0],'mine');
  const outer=path.join(h.cache,'AvatarIcon');
  await fsp.rename(outer,outer+'.prior');
  h.keep=h.keep.map(file=>file.startsWith(outer+path.sep)?file.replace(outer,outer+'.prior'):file);
  const foreign=await h.write(h.base,'数据/Other/other.png','mine');
  await fsp.symlink(path.dirname(foreign),outer,'dir');
  const result=await service.confirm();
  assert.equal(result.count,4);assert.equal(result.skipped,2);
  assert.equal(await fsp.readFile(h.files[0],'utf8'),'mine');
  assert.equal(await fsp.readFile(foreign,'utf8'),'mine');
  assert.ok(h.keep.every(file=>fs.existsSync(file)));
});

test('cancelled or detached storage dialogs never act on a later review',async t=>{
  const h=await maintenance(t),vm=new h.View();
  const cancel=await vm.inspect();assert.ok(cancel>0);assert.equal(await vm.decide(cancel,false),false);
  assert.ok(h.files.every(file=>fs.existsSync(file)));
  const stale=await vm.inspect();vm.abandon();const active=await vm.inspect();
  assert.equal(await vm.decide(stale,true),false);assert.ok(vm.reviewing);
  assert.equal(await vm.decide(active,true),true);assert.equal(vm.status,'done');assert.equal(vm.result.count,6);
  assert.equal(await vm.decide(active,true),false);
  const empty=await vm.inspect();assert.equal(empty,0);assert.equal(vm.status,'empty');
  assert.ok(h.keep.every(file=>fs.existsSync(file)));
});

test('pause, refresh and on-demand opt-out release unshared requests without waiting for a stalled server',async t=>{
  for (const action of ['pause','refresh','optOut']) {
    const h=await harness(t);await h.library.start();
    const entered=gate(),late=gate();let status;
    h.library.subscribe(value=>{status=value;});
    h.state.reply=async()=>{entered.resolve();await late.promise;return Uint8Array.from(png).buffer;};
    const started=action==='pause'?h.library.manage(h.Action.DOWNLOAD):h.image();
    await entered.promise;
    if(action==='pause'){h.library.stop();h.library.stop();}
    if(action==='refresh')await h.library.start(true);
    if(action==='optOut')await h.library.selectOnDemand(false);
    // A pending native callback must not own an HTTP slot or hold up the page after cancellation.
    let timer;
    try {
      await Promise.race([started,new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error(action+' blocked')),2000);})]);
      assert.equal(h.state.opens,0,action);
      assert.equal(status.busy,false);
      assert.equal(status.phase,action==='pause'?'stopped':'ready');
      assert.equal(h.state.urls.length,1);
    } finally { clearTimeout(timer);late.resolve(); }
    await new Promise(done=>setImmediate(done));
    assert.equal(h.state.opens,0,'late callback did not destroy a second time');
    assert.equal(h.state.urls.length,1,'the pinned second URL cannot start after cancellation');
    assert.equal(fs.existsSync(h.file()),false);
    assert.equal(fs.existsSync(h.file(0,h.Area.DATA)),false);
    if(action==='optOut')await h.library.selectOnDemand(true);
    assert.equal(await h.image(),'file://'+h.file());
  }
});

test('offline conflicts neither transfer bytes nor stop later originals, and refresh rechecks repaired files',async t=>{
  const h=await harness(t,13);let state;h.library.subscribe(s=>{state=s;});
  await h.library.start();
  const pathFor=i=>h.file(i,h.Area.DATA);
  await fsp.mkdir(path.dirname(pathFor(0)),{recursive:true});
  const invalid=Buffer.alloc(png.length,11);
  for(let i=0;i<10;i++)await fsp.writeFile(pathFor(i),i===0?'mine':invalid);
  const other=path.join(h.base,'mine');
  await fsp.writeFile(other,png);
  await fsp.symlink(other,pathFor(10));
  await h.library.start(true);
  assert.equal(state.savedCount,11,'a clean startup estimates by name');
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(state.phase,'partial');
  assert.deepEqual([state.blockedCount,state.savedCount,state.processed,state.failed],[11,2,13,11]);
  assert.equal(h.state.urls.length,2);
  assert.match(state.blockedExample,/^数据\/AvatarIcon\/Avatar_\d+-[0-9a-f]{16}\.png$/);
  for(const path of [pathFor(1),pathFor(9)])assert.deepEqual(await fsp.readFile(path),invalid);
  assert.equal(await fsp.readFile(pathFor(0),'utf8'),'mine');
  assert.ok((await fsp.lstat(pathFor(10))).isSymbolicLink());
  assert.deepEqual(await fsp.readFile(other),png);
  const prior=state;
  await h.library.start(true);
  assert.deepEqual([state.blockedCount,state.savedCount],[11,2]);
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(h.state.urls.length,2,'a collision cannot trigger a new transfer on retry');
  assert.equal(state.processed,13,'a run of name conflicts does not trip the network failure threshold');
  await fsp.writeFile(pathFor(1),png);
  await fsp.rename(pathFor(0),path.join(h.base,'moved'));
  await h.library.start(true);
  assert.deepEqual([state.blockedCount,state.savedCount],[9,3]);
  assert.equal(prior.blockedCount,11);
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(h.state.urls.length,3);
  assert.deepEqual([state.blockedCount,state.savedCount],[9,4]);
  assert.equal(await fsp.readFile(path.join(h.base,'moved'),'utf8'),'mine');
  assert.deepEqual(await fsp.readFile(pathFor(0)),png);
  assert.equal(h.state.opens+h.state.files.size,0);
});

test('a cache collision cannot waste transfers or prevent a separate offline copy',async t=>{
  const h=await harness(t);let state;h.library.subscribe(s=>{state=s;});
  await h.library.start();
  await fsp.mkdir(path.dirname(h.file()),{recursive:true});
  await fsp.writeFile(h.file(),'personal file');
  assert.equal(await h.image(),'');
  assert.equal(h.state.urls.length,0);
  assert.equal(state.blockedCount,1);
  assert.ok(state.blockedExample.startsWith('缓存/AvatarIcon/'));
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(state.phase,'done');assert.equal(state.savedCount,1);
  assert.deepEqual(await fsp.readFile(h.file(0,h.Area.DATA)),png);
  assert.equal(await fsp.readFile(h.file(),'utf8'),'personal file');
  assert.equal(h.state.urls.length,1);
  await fsp.unlink(h.file());
  await h.library.start(true);
  assert.equal(state.blockedCount,0);assert.equal(state.blockedExample,'');
});

test('resuming a large offline group starts with missing items and still hashes every old original',async t=>{
  const h=await harness(t,8);let state;h.library.subscribe(s=>{state=s;});
  await h.library.start();
  const p=i=>h.file(i,h.Area.DATA);
  await fsp.mkdir(path.dirname(p(0)),{recursive:true});
  for(let i=0;i<5;i++)await fsp.writeFile(p(i),png);
  await h.library.start(true);
  const source=h.load('data/remote/LibraryImageSource').LibraryImageSource;
  const before=source.stored,checked=[];
  source.stored=async(...args)=>{
    if(args[1]===h.Area.DATA)checked.push(args[2].name);
    return before(...args);
  };
  await h.library.manage(h.Action.DOWNLOAD);
  assert.deepEqual(checked.slice(0,3),['Avatar_5','Avatar_6','Avatar_7']);
  assert.equal(new Set(checked).size,8);
  assert.deepEqual([state.savedCount,state.processed,state.failed,h.state.urls.length],[8,8,0,3]);
});

test('network backoff still checks saved originals and keeps the next retry available',async t=>{
  const h=await harness(t,18);let state;h.library.subscribe(s=>{state=s;});
  const good=h.file(16,h.Area.DATA),bad=h.file(17,h.Area.DATA);
  await fsp.mkdir(path.dirname(good),{recursive:true});
  await fsp.writeFile(good,png);await fsp.writeFile(bad,Buffer.alloc(png.length));
  await h.library.start();
  h.state.reply=()=>{throw Error('offline');};
  await h.library.manage(h.Action.DOWNLOAD);
  assert.deepEqual([state.phase,state.planned,state.processed,state.failed],['partial',18,10,9]);
  assert.deepEqual([state.savedCount,state.blockedCount,state.networkBytes],[1,1,17*png.length]);
  assert.ok(h.state.urls.length>=16&&h.state.urls.length<=20,'eight failures plus at most two in flight');
  assert.ok(h.state.urls.every(url=>!url.endsWith('/Avatar_16.png')&&!url.endsWith('/Avatar_17.png')));
  assert.deepEqual(await fsp.readFile(bad),Buffer.alloc(png.length));
  const attempts=h.state.urls.length;
  await fsp.rename(bad,bad+'.kept');
  h.state.reply=()=>Uint8Array.from(png).buffer;
  await h.library.manage(h.Action.DOWNLOAD);
  assert.deepEqual([state.phase,state.savedCount,state.blockedCount,state.networkBytes],['done',18,0,0]);
  assert.equal(h.state.urls.length-attempts,17);
  assert.deepEqual(await fsp.readFile(bad+'.kept'),Buffer.alloc(png.length));
  assert.equal(h.state.opens+h.state.files.size,0);
});

test('stale cache entries cannot starve a valid local copy after backoff, and pause still stops disk work',async t=>{
  const h=await harness(t,13);let state;h.library.subscribe(s=>{state=s;});
  await fsp.mkdir(path.dirname(h.file()),{recursive:true});
  for(let i=0;i<12;i++)await fsp.writeFile(h.file(i),Buffer.alloc(png.length));
  await fsp.writeFile(h.file(12),png);
  await h.library.start();
  h.state.reply=()=>{throw Error('offline');};
  const source=h.load('data/remote/LibraryImageSource').LibraryImageSource;
  const read=source.stored;
  source.stored=async(...args)=>{
    if(args[1]===h.Area.CACHE&&args[2].name==='Avatar_12')h.library.stop();
    return read(...args);
  };
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(state.phase,'stopped');assert.equal(state.savedCount,0);
  assert.equal(fs.existsSync(h.file(12,h.Area.DATA)),false);
  assert.ok(h.state.urls.length<=20);
  source.stored=read;
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(state.phase,'partial');assert.equal(state.savedCount,1);
  assert.deepEqual(await fsp.readFile(h.file(12,h.Area.DATA)),png);
  assert.deepEqual(await fsp.readFile(h.file(0)),Buffer.alloc(png.length));
  assert.ok(h.state.urls.every(url=>!url.endsWith('/Avatar_12.png')));
  assert.equal(h.state.opens+h.state.files.size,0);
});

async function temporaryLibrary(t,count=1,withArt=false) {
  const h=await harness(t,count);
  if(withArt)addArt(h);
  h.state.fail=true;
  const view=new (h.load('viewmodel/DownloadLibraryViewModel').DownloadLibraryViewModel)();
  view.attach(false);await h.library.start();
  assert.equal(view.status.shared,false);
  const original=(i,area=h.Area.DATA)=>path.join(h.privateBase,'Hutao',area,'AvatarIcon',path.basename(h.file(i,area)));
  const reopen=async()=>{
    h.state.fail=false;await h.library.start(true);
    assert.equal(view.status.shared,true);
    h.state.reply=()=>{throw Error('migration must not fetch');};
  };
  return {h,view,original,reopen};
}

test('an offline retry prioritizes cache and private copies even at the end of a large group',async t=>{
  const {h,view,original,reopen}=await temporaryLibrary(t,24);
  await fsp.mkdir(path.dirname(original(21)),{recursive:true});
  await fsp.writeFile(original(21),png); // Only the private DATA copy exists.
  await h.image(22); // Only the private CACHE copy exists.
  await fsp.mkdir(path.dirname(h.file(23)),{recursive:true});
  await fsp.writeFile(h.file(23),png);
  await reopen();
  assert.deepEqual([view.status.privateCount,view.status.cacheCount,view.status.networkBytes],[2,1,21*png.length]);
  const source=h.load('data/remote/LibraryImageSource').LibraryImageSource;
  const read=source.stored,checked=[];
  source.stored=async(...args)=>{
    if(args[0].shared&&args[1]===h.Area.DATA)checked.push(args[2].name);
    return read(...args);
  };
  const before=h.state.urls.length;
  await h.library.manage(h.Action.DOWNLOAD);
  assert.deepEqual(checked.slice(0,3),['Avatar_21','Avatar_22','Avatar_23']);
  assert.deepEqual([view.status.phase,view.status.planned,view.status.savedCount],['partial',24,3]);
  assert.equal(view.status.processed,view.status.failed+3);
  assert.deepEqual([view.status.privateCount,view.status.cacheCount,view.status.networkBytes],[2,1,21*png.length]);
  assert.ok(h.state.urls.slice(before).every(url=>!/[\/]Avatar_2[123]\.png$/.test(url)));
  for(const id of [21,22,23])assert.deepEqual(await fsp.readFile(h.file(id,h.Area.DATA)),png);
  for(const file of [original(21),original(22,h.Area.CACHE),h.file(23)])assert.deepEqual(await fsp.readFile(file),png);
  assert.equal(h.state.opens+h.state.files.size,0);
});

test('a recovered public folder reads private art offline until explicit scoped migration confirms a verified copy',async t=>{
  const {h,view,original,reopen}=await temporaryLibrary(t,2,true);
  await h.image(0);await h.library.manage(h.Action.DOWNLOAD);
  const requests=h.state.urls.length;
  assert.equal(view.status.savedCount,4);assert.equal(view.status.cacheCount,1);
  assert.equal(view.status.privateCount,0);
  assert.equal(await view.movePrivate(()=>true,()=>assert.fail('no accessible public folder')),false);
  const unrelated=path.join(h.privateBase,'Hutao',h.Area.DATA,'notes.json');
  await fsp.writeFile(unrelated,'private');
  await reopen();
  assert.deepEqual([view.status.privateCount,view.status.icons.privateCount,view.status.art.privateCount],[5,3,2]);
  assert.deepEqual([view.status.privateBytes,view.status.networkBytes,view.status.savedCount,view.status.cacheCount],
    [png.length*5,0,0,0]);
  await view.selectOnDemand(false);
  assert.equal(await h.image(0),'file://'+original(0));
  assert.equal(fs.existsSync(h.file(0)),false,'passive browsing cannot publish private content');
  assert.equal(await view.selectPack(h.Pack.ICONS),true);
  assert.equal(await view.manage(h.Action.MOVE_PRIVATE,view.status.revision),false);
  await h.library.manage(h.Action.MOVE_PRIVATE);
  assert.equal(view.status.privateCount,5);
  const review=async accept=>view.movePrivate(()=>true,async(count,bytes)=>{
    assert.equal(count,3);assert.equal(bytes,3*png.length);
    assert.equal(fs.existsSync(h.file(0,h.Area.DATA)),false);
    assert.deepEqual(await fsp.readFile(original(0)),png);
    return accept;
  });
  assert.equal(await review(false),true);assert.equal(view.status.privateCount,5);
  assert.equal(await review(true),true);
  assert.equal(view.status.phase,'done');
  assert.equal(view.status.action,h.Action.MOVE_PRIVATE);
  assert.deepEqual([view.status.savedCount,view.status.cacheCount,view.status.privateCount,view.status.privateBytes],[2,1,2,png.length*2]);
  assert.equal(view.status.icons.privateCount,0);
  assert.equal(view.status.networkBytes,0,'migrating a second copy never subtracts network bytes twice');
  for(const [i,area]of [[0,h.Area.DATA],[0,h.Area.CACHE],[1,h.Area.DATA]]){
    assert.equal(fs.existsSync(original(i,area)),false);
    assert.deepEqual(await fsp.readFile(h.file(i,area)),png);
  }
  await view.selectPack(h.Pack.ART);assert.equal(await view.movePrivate(()=>true,async()=>true),true);
  assert.equal(view.status.privateCount,0);assert.equal(view.status.savedCount,4);
  await h.library.start(true);
  assert.equal(view.status.privateCount,0);assert.equal(view.status.networkBytes,0);
  assert.equal(await fsp.readFile(unrelated,'utf8'),'private');
  assert.equal(h.state.urls.length,requests);assert.equal(h.state.opens+h.state.files.size,0);
});

test('a confirmed offline pack reuses the private cache without implicitly removing it',async t=>{
  const {h,view,original,reopen}=await temporaryLibrary(t);
  await h.image();await reopen();
  await h.library.manage(h.Action.DOWNLOAD);
  assert.equal(view.status.savedCount,1);assert.equal(view.status.privateCount,1);
  assert.deepEqual(await fsp.readFile(h.file(0,h.Area.DATA)),png);
  assert.deepEqual(await fsp.readFile(original(0,h.Area.CACHE)),png);
  assert.equal(h.state.urls.length,1);
  await view.movePrivate(()=>true,async()=>true);
  assert.equal(view.status.cacheCount,1);assert.equal(view.status.privateCount,0);
  assert.equal(view.status.networkBytes,0);
});

test('migration preserves source on cancellation, reattachment, collision, bad readback or replacement',async t=>{
  for(const reason of ['stale','short','change','public','replaced','broken','pause','detach']){
    const {h,view,original,reopen}=await temporaryLibrary(t);
    await h.library.manage(h.Action.DOWNLOAD);await reopen();
    const target=h.file(0,h.Area.DATA);
    if(reason==='short')h.state.short=true;
    if(reason==='public'){await fsp.mkdir(path.dirname(target),{recursive:true});await fsp.writeFile(target,'mine');}
    if(reason==='broken')await fsp.writeFile(original(0),Buffer.alloc(png.length,1));
    if(reason==='pause')h.state.beforeMove=()=>view.stop();
    if(reason==='detach')h.state.beforeMove=()=>view.detach();
    if(reason==='change'){
      const dir=h.library.directory,save=dir.save.bind(dir);
      dir.save=async(...args)=>{
        const saved=await save(...args);
        await fsp.writeFile(saved,Buffer.alloc(png.length,2));return saved;
      };
    }
    const reviewed=await view.movePrivate(()=>true,async()=>{
      if(reason==='stale')await h.library.start(true);
      if(reason==='replaced'){
        await fsp.rename(original(0),original(0)+'.kept');await fsp.writeFile(original(0),png);
      }
      return true;
    });
    assert.equal(reviewed,reason!=='stale',reason);
    assert.deepEqual(await fsp.readFile(original(0)),reason==='broken'?Buffer.alloc(png.length,1):png,reason);
    if(reason==='public')assert.equal(await fsp.readFile(target,'utf8'),'mine');
    else if(reason==='change')assert.deepEqual(await fsp.readFile(target),Buffer.alloc(png.length,2));
    else if(reason==='pause'||reason==='detach'){
      if(reason==='detach')view.attach(false);
      assert.deepEqual([view.status.phase,view.status.savedCount,view.status.privateCount,view.status.networkBytes],
        ['stopped',1,1,0],reason);
      assert.deepEqual(await fsp.readFile(target),png);
    }else assert.equal(fs.existsSync(target),false,reason);
    assert.equal(h.state.urls.length,1,reason);
    assert.equal(h.state.opens+h.state.files.size,0);
  }
});

test('unknown files and links are never eligible for a public transfer, even if a sibling has the right hash',async t=>{
  const {h,view,original,reopen}=await temporaryLibrary(t,2);
  await h.library.manage(h.Action.DOWNLOAD);
  const neighbor=path.join(h.privateBase,'unrelated.png');
  await fsp.rename(original(1),neighbor);await fsp.symlink(neighbor,original(1));
  await reopen();
  assert.equal(await view.movePrivate(()=>true,async(count)=>{assert.equal(count,1);return true;}),true);
  assert.equal(fs.existsSync(h.file(1,h.Area.DATA)),false);
  assert.ok((await fsp.lstat(original(1))).isSymbolicLink());
  assert.deepEqual(await fsp.readFile(neighbor),png);
  assert.equal(h.state.urls.length,2);
});
