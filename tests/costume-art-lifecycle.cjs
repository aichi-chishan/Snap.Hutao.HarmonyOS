// Production splash methods and asynchronous bundled cache. Native decoding is simulated via its error callback.
const loadCache = require('./helpers/bundled-icon-cache.cjs');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const filename = path.resolve(__dirname, '../entry/src/main/ets/pages/WikiAvatarPage.ets');
const original = fs.readFileSync(filename, 'utf8').replaceAll('\r\n', '\n');
const splash = original.slice(0, original.indexOf('\n@Component\nexport struct WikiAvatarPage'));
const methods = (splash.slice(0, splash.indexOf('  build() {')) + '}')
  .replace('@Reusable\n@Component\n', '').replace('export struct SplashArtView', 'export class SplashArtView');
const compiled = ts.transpileModule(methods, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true },
  reportDiagnostics: true,
});
assert.equal(compiled.diagnostics.filter(d => d.category === ts.DiagnosticCategory.Error).length, 0);
const deferred = () => { let resolve, reject; const promise = new Promise((r, j) => { resolve = r; reject = j; }); return { promise, resolve, reject }; };
const flush = () => new Promise(resolve => setImmediate(resolve));
const sourceOf = art => art.frames[0]?.source ?? '';
const raw = () => new Uint8Array([137, 80, 78, 71]);
const uri = value => `file://fixture/${encodeURIComponent(value)}`;
const fullPath = name => `/sandbox/cache/rawicons/7-100/GachaAvatarImg/UI_Gacha_AvatarImg_${name}.png`;
function harness() {
  const local = [], remote = [], writes = [], mkdirs = [], uriCalls = [];
  const state = { cacheDir: '/sandbox/cache', shortWrite: false, snapshots:new Map(), requests:[], originalReads:0 };
  const media=require('./helpers/media-cache-state.cjs')();
  state.media=media.MediaCacheState;
  const files = new Map(), handles = new Map(), dirs = new Set(['/', '/sandbox', '/sandbox/cache']);
  let nextFd = 1;
  const fileIo = {
    OpenMode: { WRITE_ONLY: 1, CREATE: 2, NOFOLLOW: 4 },
    access: async file => files.has(file) || dirs.has(file),
    mkdir: async (dir, recursive) => {
      assert.equal(recursive, true);
      mkdirs.push(dir);
      if (dirs.has(dir)) throw Error('already exists');
      dirs.add(dir);
    },
    stat: async dir => ({ isDirectory: () => dirs.has(dir) }),
    open: async file => {
      assert.ok(dirs.has(path.posix.dirname(file)), `missing cache directory: ${file}`);
      const fd = nextFd++; handles.set(fd, file); return { fd };
    },
    write: async (fd, bytes) => { const file = handles.get(fd); assert.ok(file); files.set(file, new Uint8Array(bytes)); writes.push(file); return state.shortWrite ? 1 : bytes.byteLength; },
    close: async file => handles.delete(file.fd),
    mkdtemp: async prefix => { const dir=prefix.replace('XXXXXX',String(nextFd++));dirs.add(dir);return dir; },
    rename: async (from,to) => { assert.ok(files.has(from));files.set(to,files.get(from));files.delete(from); },
    rmdir: async dir => { for(const file of files.keys())if(file.startsWith(dir+'/'))files.delete(file);dirs.delete(dir); },
  };
  const mocks = {
    '../data/local/MediaCacheState':media,
    '../service/GameDataService':{GameDataService:{getInstance:()=>({readIcon(category,name){
      const key=category+'/'+name;state.requests.push(key);return state.snapshots.get(key)??'';
    }})}},
    '../data/local/CachedImageProbe': require('./helpers/cached-image-probe.cjs')(
      file => files.get(file), bytes => bytes[0] === 137),
    '@kit.CoreFileKit': { fileIo, fileUri: { getUriFromPath: value => { uriCalls.push(value); return uri(value); } } },
    '../common/AppContext': { AppContextProvider: {
      getCacheDir: () => state.cacheDir,
      getResourceManager: () => ({
        getRawFileList: state.list,
        getRawFileContent: name => { const d = deferred(); local.push({ name, ...d }); return d.promise; },
      }),
    } },
    '../service/DownloadLibraryService': { DownloadLibraryService: { getInstance: () => ({ image: async () => { state.originalReads++;return state.original ?? ''; }, isListed: async () => state.indexGate?state.indexGate.promise:state.indexUnavailable ? undefined : !!state.listed }) } },
    '../data/remote/StandardIconService': { StandardIconService: {
      ensure: (category, name) => { const d = deferred(); remote.push({ category, name, ...d }); return d.promise; },
    } },
  };
  mocks['../service/WikiMetaService'] = { WikiMetaService: {
    costumeArtName: icon => icon.replace('UI_AvatarIcon_', 'UI_Costume_'),
  } };
  const cache = loadCache({
    MediaCacheState:media,
    CachedImageProbe: mocks['../data/local/CachedImageProbe'],
    '@kit.CoreFileKit': mocks['@kit.CoreFileKit'],
    '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 },
      getBundleInfoForSelf: async () => ({ versionCode: 7, updateTime: 100 }) } },
    AppContext: mocks['../common/AppContext'], Logger: { Logger: { warn() {} } },
  });
  mocks['../data/local/BundledIconCache'] = cache;
  const module = { exports: {} };
  vm.runInNewContext(`(function(require,module,exports){${compiled.outputText}\n})`, {
    Prop: () => {}, Watch: () => () => {}, State: () => {}, StorageProp: () => () => {},
  })(id => { assert.ok(Object.hasOwn(mocks, id), `Unexpected production dependency: ${id}`); return mocks[id]; }, module, module.exports);
  const art = new module.exports.SplashArtView();
  return { art, cache: cache.BundledIconCache, local, remote, files, writes, mkdirs, handles, state, uriCalls,
    probe: mocks['../data/local/CachedImageProbe'].CachedImageProbe };
}
function show(art) { art.aboutToAppear();art.setInView(true); }
(async () => {
  assert.match(splash, /@Prop @Watch\('onIconChanged'\) icon/);
  assert.doesNotMatch(splash, /Logger\.info/, 'do not log individual image names for every recycled component');
  // Release HAPs omit artwork folders. One shared directory read avoids repeated missing rawfile requests.
  {
    const h = harness(), list = deferred(), requests = [];
    h.state.list = dir => { requests.push(dir); return list.promise; };
    const jobs = ['GachaAvatarImg', 'Costume', 'GachaAvatarIcon'].map(c => h.cache.resolve(c, 'Missing', () => true));
    await flush(); assert.deepEqual(requests, ['icons']); assert.equal(h.local.length, 0);
    list.resolve(['AvatarIcon', 'icons/ItemIcon/', 'RelicIcon']);
    assert.deepEqual(await Promise.all(jobs), ['', '', '']); assert.equal(h.local.length, 0);
    h.art.icon = 'UI_AvatarIcon_A'; h.state.listed = true; h.state.original = 'file:///verified/portrait.png';
    show(h.art); await flush(); assert.equal(h.remote.length, 1); assert.equal(h.remote[0].category, 'GachaAvatarImg');
    h.remote[0].resolve(''); await flush();
    assert.equal(sourceOf(h.art), h.state.original); assert.equal(h.state.originalReads, 1);
    assert.equal(h.local.length, 0); assert.deepEqual(requests, ['icons']);
  }
  // Incomplete, unavailable or unfamiliar listings cannot suppress a real local image.
  for (const listing of [[], ['ItemIcon'], ['AvatarIcon', 'ItemIcon', 'icons/GachaAvatarImg/'],
    ['AvatarIcon', 'ItemIcon', 'icons/GachaAvatarImg/a.png'], null]) {
    const h = harness();
    h.state.list = async () => { if (!listing) throw Error('unavailable'); return listing; };
    h.art.icon = 'UI_AvatarIcon_Fallback'; show(h.art); await flush();
    assert.equal(h.local.length, 1); h.local[0].resolve(raw()); await flush();
    assert.equal(sourceOf(h.art), uri(fullPath('Fallback'))); assert.equal(h.remote.length, 0);
  }
  {
    const h = harness(), gate = deferred();
    h.state.list = () => gate.promise;
    h.art.icon = 'UI_AvatarIcon_Before'; show(h.art); await flush();
    await h.state.media.beginClear(); h.state.media.endClear();
    h.state.list = async () => ['AvatarIcon', 'ItemIcon', 'GachaAvatarImg'];
    h.art.icon = 'UI_AvatarIcon_After'; h.art.onIconChanged(); await flush();
    assert.equal(h.local.length, 1); assert.match(h.local[0].name, /After\.png$/);
    gate.resolve(['AvatarIcon', 'ItemIcon']); await flush(); assert.equal(h.remote.length, 0);
    h.local[0].resolve(raw()); await flush(); assert.equal(sourceOf(h.art), uri(fullPath('After')));
  }
  // Landing badges and their detail popup share proof of a missing item. Successful previews need no directory read.
  {
    const h=harness(), calls=[], anchor=['UI_ItemIcon_201.png','icons/ItemIcon/UI_ItemIcon_202.png'];
    h.state.list=async dir=>{calls.push(dir);return anchor;};
    const get=id=>h.cache.resolve('ItemIcon','UI_ItemIcon_'+id,()=>true);
    let request=get(201);await flush();h.local[0].resolve(raw());assert.ok(await request);
    assert.deepEqual(calls,[]);
    request=get(107021);await flush();h.local[1].reject(Error('not packaged'));assert.equal(await request,'');
    assert.equal(await get(107021),'');assert.equal(await get(999999),'');
    assert.equal(h.local.length,2);assert.deepEqual(calls,['icons/ItemIcon']);
    request=get(202);await flush();h.local[2].reject(Error('temporary'));assert.equal(await request,'');
    request=get(202);await flush();h.local[3].resolve(raw());assert.ok(await request);
    assert.deepEqual(calls,['icons/ItemIcon']);
    await h.state.media.beginClear();h.state.media.endClear();
    request=get(107021);await flush();h.local.at(-1).resolve(raw());assert.ok(await request);
    assert.equal(h.local.length,5);assert.deepEqual(calls,['icons/ItemIcon']);
  }
  for(const listing of [[],['UI_ItemIcon_201.png'],['UI_ItemIcon_201.png','UI_ItemIcon_202.png','other/folder.png'],null]){
    const h=harness();
    h.state.list=async()=>{if(!listing)throw Error('unavailable');return listing;};
    const get=()=>h.cache.resolve('ItemIcon','UI_ItemIcon_107021',()=>true);
    const miss=get();await flush();h.local[0].reject(Error('temporary'));assert.equal(await miss,'');
    const retry=get();await flush();h.local[1].resolve(raw());assert.ok(await retry);
  }
  // A short write never replaces a previously complete image and cleans its owned staging directory.
  {
    const h=harness();const dest=fullPath('Existing');h.files.set(dest,raw());h.state.shortWrite=true;
    await assert.rejects(h.cache.writeCache(dest,new Uint8Array([1,2,3]),()=>true),/Incomplete/);
    assert.deepEqual(h.files.get(dest),raw());assert.ok([...h.files.keys()].every(p=>!p.includes('.stage-')));assert.equal(h.handles.size,0);
  }
  // A verified snapshot wins over rawfile, managed originals and network. Decoding it never damages a shared file.
  for(const costume of [false,true]){
    const h=harness();h.art.icon='UI_AvatarIcon_A';
    if(costume)h.art.costumeFrontIcon='UI_AvatarIcon_ASkin';
    const path=costume?'Costume/UI_Costume_ASkin':'GachaAvatarImg/UI_Gacha_AvatarImg_A';
    h.state.snapshots.set(path,'file:///snapshot/current.png');show(h.art);await flush();
    assert.equal(sourceOf(h.art),'file:///snapshot/current.png');
    assert.deepEqual(h.state.requests,[path]);assert.equal(h.local.length+h.remote.length,0);
    const update=h.art.frames[0];h.art.onImageError(update);h.art.onImageError(update);await flush();
    assert.equal(h.local.length,1);assert.equal(h.local[0].name,'icons/'+path+'.png');
    h.local[0].resolve(raw());await flush();const cached=sourceOf(h.art);assert.match(cached,/rawicons/);
    h.art.onImageError(update);assert.equal(sourceOf(h.art),cached);assert.equal(h.remote.length,0);
  }
  {
    const h=harness();h.art.icon='UI_AvatarIcon_P';h.state.listed=true;
    h.state.snapshots.set('GachaAvatarIcon/UI_Gacha_AvatarIcon_P','file:///snapshot/portrait.png');
    show(h.art);await flush();h.local[0].reject(Error('no landscape'));await flush();
    assert.equal(sourceOf(h.art),'file:///snapshot/portrait.png');assert.equal(h.remote.length,0);
    h.art.onImageError(h.art.frames[0]);await flush();h.state.original='file:///verified/portrait.png';
    h.local[1].reject(Error('index only'));await flush();
    assert.equal(sourceOf(h.art),h.state.original);assert.equal(h.state.originalReads,1);
    assert.equal(h.remote.length,0);assert.equal(h.art.resolvingArt,false);
  }
  for(const stage of ['local','network','catalog']){
    const h=harness();h.art.icon='UI_AvatarIcon_P';show(h.art);await flush();
    const clear=async()=>{await h.state.media.beginClear();h.state.media.endClear();};
    if(stage==='local')await clear();
    h.local[0].reject(Error('not bundled'));await flush();
    if(stage!=='local'){
      if(stage==='network')await clear();
      h.remote[0].resolve('');await flush();
      if(stage==='catalog'){
        h.state.indexGate=deferred();h.local[1].reject(Error('no portrait'));await flush();await clear();
        h.state.indexGate.resolve(false);await flush();
      }
    }
    assert.equal(h.remote.length,stage==='local'?0:1);
    assert.equal(h.local.length,stage==='catalog'?2:1);assert.equal(h.state.originalReads,0);
    assert.equal(sourceOf(h.art),'');assert.equal(h.art.resolvingArt,false);
  }
  // Cached Swiper neighbors and recycled components remain dormant until visible.
  {
    const h=harness(),art=h.art;
    art.icon='UI_AvatarIcon_Pending';art.aboutToAppear();await flush();
    assert.equal(h.local.length,0);assert.equal(h.remote.length,0);
    art.setInView(true);art.setInView(true);await flush();
    assert.equal(h.local.length,1);
    art.setInView(false);h.local[0].reject(Error('scroll away'));await flush();
    assert.equal(h.remote.length,0,'a hidden local miss cannot fall through to the network');
    art.foreground=false;art.syncArt();art.setInView(true);await flush();
    assert.equal(h.local.length,1);
    art.foreground=true;art.syncArt();await flush();
    assert.equal(h.local.length,2);
    h.local[1].resolve(raw());await flush();
    const visible=sourceOf(art);assert.ok(visible);
    art.setInView(false);art.setInView(true);await flush();assert.equal(sourceOf(art),visible);
    assert.equal(h.local.length,2);
    art.aboutToRecycle();art.aboutToReuse({icon:'UI_AvatarIcon_Reused'});await flush();
    assert.equal(sourceOf(art),'');assert.equal(h.local.length,2);
    art.setInView(true);await flush();
    assert.equal(h.local.length,3);h.local[2].reject(Error('not in bundle'));await flush();
    assert.equal(h.remote.length,1);
    art.foreground=false;art.syncArt();h.remote[0].resolve('');await flush();
    assert.equal(h.local.length,3,'no hidden portrait fallback');
    art.aboutToDisappear();art.setInView(true);await flush();assert.equal(h.local.length,3);
  }
  assert.match(splash,/\.onVisibleAreaChange\(\[0\],[^\n]+setInView\(shown\)/);
  // Cached content needs no raw resource read or network request.
  {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Cached'; h.files.set(fullPath('Cached'), raw());
    h.art.onIconChanged(); await flush(); assert.equal(h.local.length, 0); assert.equal(sourceOf(h.art), '');
    show(h.art); await flush(); assert.equal(sourceOf(h.art), uri(fullPath('Cached')));
    assert.equal(h.local.length, 0); assert.equal(h.remote.length, 0);
  }
  // A recycled costume must not tint or replace a default portrait, even after a late request succeeds.
  {
    const h = harness();h.art.icon = 'UI_AvatarIcon_One';h.art.costumeFrontIcon = 'UI_AvatarIcon_Skin';
    show(h.art);await flush();assert.match(h.local[0].name,/Costume\/UI_Costume_Skin/);
    h.art.aboutToRecycle();h.art.aboutToReuse({icon:'UI_AvatarIcon_Two'});h.art.setInView(true);await flush();
    assert.equal(h.art.costumeFrontIcon,'');assert.equal(h.local.length,2);
    h.local[1].resolve(raw());await flush();assert.equal(sourceOf(h.art),uri(fullPath('Two')));
    h.local[0].resolve(raw());await flush();assert.equal(h.writes.length,1);
    assert.equal(sourceOf(h.art),uri(fullPath('Two')));assert.equal(h.remote.length,0);
    const previous=h.art.frames[0];h.art.aboutToRecycle();
    h.art.aboutToReuse({icon:'UI_AvatarIcon_Three',costumeFrontIcon:'UI_AvatarIcon_NextSkin'});h.art.setInView(true);
    assert.equal(sourceOf(h.art),'');h.art.onImageError(previous);await flush();
    assert.equal(h.local.length,3);assert.match(h.local[2].name,/Costume\/UI_Costume_NextSkin/);
    h.local[2].resolve(raw());await flush();assert.ok(sourceOf(h.art).includes('NextSkin'));
  }
  // First offline read creates absolute parent directories and publishes only after writing.
  {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Offline'; show(h.art); await flush();
    assert.equal(h.local[0].name, 'icons/GachaAvatarImg/UI_Gacha_AvatarImg_Offline.png');
    h.local[0].resolve(raw()); await flush();
    assert.equal(sourceOf(h.art), uri(fullPath('Offline'))); assert.equal(h.writes.length,1);assert.ok(h.writes[0].includes('.stage-'));assert.ok(h.files.has(fullPath('Offline')));
    assert.ok(h.mkdirs.length > 0); assert.ok(h.mkdirs.every(dir => dir.startsWith('/')), 'directory fallback preserves leading slash');
    assert.equal(h.handles.size, 0); assert.equal(h.remote.length, 0);
  }
  // Replacement clears immediately; superseded local success/failure cannot write or start CDN work.
  for (const oldFails of [false, true]) {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Old'; show(h.art); await flush(); h.art.frames = [{ source: 'file:///previous' }];
    h.art.icon = 'UI_AvatarIcon_New'; h.art.onIconChanged(); assert.equal(sourceOf(h.art), ''); await flush();
    if (oldFails) h.local[0].reject(Error('old missing')); else h.local[0].resolve(raw());
    await flush(); assert.equal(h.writes.length, 0); assert.equal(h.remote.length, 0); assert.equal(sourceOf(h.art), '');
    h.local[1].resolve(raw()); await flush(); assert.equal(sourceOf(h.art), uri(fullPath('New')));
  }
  // A superseded primary CDN miss cannot enqueue the old portrait fallback.
  for (const oldPath of ['', '/downloaded/old.png']) {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Old'; show(h.art); await flush();
    h.local[0].reject(Error('missing')); await flush(); assert.equal(h.remote.length, 1);
    h.art.icon = 'UI_AvatarIcon_New'; h.art.onIconChanged(); await flush();
    h.remote[0].resolve(oldPath); await flush(); assert.equal(h.local.length, 2); assert.equal(sourceOf(h.art), '');
    h.local[1].resolve(raw()); await flush(); assert.equal(sourceOf(h.art), uri(fullPath('New')));
  }
  // Detached local completions do no cache work; detached prop notifications do no I/O; remount retries.
  for (const lateFails of [false, true]) {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Remount'; show(h.art); await flush(); h.art.aboutToDisappear();
    h.art.onIconChanged(); await flush(); assert.equal(h.local.length, 1);
    if (lateFails) h.local[0].reject(Error('late missing')); else h.local[0].resolve(raw());
    await flush(); assert.equal(h.remote.length, 0); assert.equal(h.writes.length, 0); assert.equal(sourceOf(h.art), '');
    show(h.art); await flush(); assert.equal(h.local.length, 2); h.local[1].resolve(raw()); await flush();
    assert.equal(sourceOf(h.art), uri(fullPath('Remount')));
  }
  // Closing during network work cannot publish or enqueue a later local fallback.
  {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Close'; show(h.art); await flush(); h.local[0].reject(Error('missing')); await flush();
    h.art.aboutToDisappear(); h.remote[0].resolve(''); await flush();
    assert.equal(h.local.length, 1); assert.equal(sourceOf(h.art), '');
  }
  // Primary miss falls back to the packaged portrait, then to portrait CDN when needed.
  for (const portraitLocal of [false, true]) {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Fallback'; show(h.art); await flush();
    h.local[0].reject(Error('no full art')); await flush(); h.remote[0].resolve(''); await flush();
    assert.equal(h.local[1].name, 'icons/GachaAvatarIcon/UI_Gacha_AvatarIcon_Fallback.png');
    if (portraitLocal) {
      h.local[1].resolve(raw()); await flush(); assert.equal(sourceOf(h.art), uri('/sandbox/cache/rawicons/7-100/GachaAvatarIcon/UI_Gacha_AvatarIcon_Fallback.png'));
      assert.equal(h.remote.length, 1);
    } else {
      h.local[1].reject(Error('no portrait')); await flush(); assert.equal(h.remote[1].category, 'GachaAvatarIcon');
      h.remote[1].resolve('/downloaded/portrait.png'); await flush(); assert.equal(sourceOf(h.art), uri('/downloaded/portrait.png'));
    }
  }
  // Listed originals never fall through to a second, unverified CDN request on failure or opt-out.
  for (const original of ['', 'file:///verified/portrait.png']) {
    const h = harness(); h.state.listed=true; h.state.original=original;
    h.art.icon = 'UI_AvatarIcon_Managed'; show(h.art); await flush();
    h.local[0].reject(Error('missing primary')); await flush(); h.remote[0].resolve(''); await flush();
    h.local[1].reject(Error('index only')); await flush();
    assert.equal(h.remote.length,1); assert.equal(sourceOf(h.art),original);
  }
  {
    const h=harness(); h.state.indexUnavailable=true;
    h.art.icon='UI_AvatarIcon_NoIndex';show(h.art);await flush();
    h.local[0].reject(Error('missing primary'));await flush();h.remote[0].resolve('');await flush();
    h.local[1].reject(Error('missing preview'));await flush();
    assert.equal(sourceOf(h.art),'');assert.equal(h.remote.length,1,'uncertain catalog never authorizes a generic portrait');
  }
  // Unexpected adapter errors settle at a placeholder and the next mount remains retryable.
  {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Retry'; show(h.art); await flush();
    h.local[0].reject(Error('cache')); await flush(); h.remote[0].reject(Error('network')); await flush();
    h.local[1].reject(Error('fallback cache')); await flush(); h.remote[1].reject(Error('fallback network')); await flush();
    assert.equal(sourceOf(h.art), ''); h.art.aboutToDisappear(); show(h.art); await flush(); h.local[2].resolve(raw()); await flush();
    assert.equal(sourceOf(h.art), uri(fullPath('Retry')));
  }
  // Typed-array views must write only their own range, independent of backing-buffer layout.
  {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Subview'; show(h.art); await flush();
    const backing = new Uint8Array([99, 98, 137, 80, 78, 71, 97]);
    h.local[0].resolve(backing.subarray(2, 6)); await flush();
    assert.deepEqual(Array.from(h.files.get(fullPath('Subview'))), [137, 80, 78, 71]);
    assert.equal(sourceOf(h.art), uri(fullPath('Subview')));
  }
  // Cache, newly written rawfile and CDN sources all use the native URI converter.
  {
    const h = harness(); h.state.cacheDir = '/sandbox/cache #example'; h.art.icon = 'UI_AvatarIcon_Uri';
    const destination = `${h.state.cacheDir}/rawicons/7-100/GachaAvatarImg/UI_Gacha_AvatarImg_Uri.png`;
    show(h.art); await flush(); h.local[0].resolve(raw()); await flush();
    assert.equal(sourceOf(h.art), uri(destination)); assert.deepEqual(h.uriCalls, [destination]);
    h.art.aboutToDisappear(); show(h.art); await flush();
    assert.equal(h.local.length, 1); assert.deepEqual(h.uriCalls, [destination, destination]);
    h.art.icon = 'UI_AvatarIcon_UriRemote'; h.art.onIconChanged(); await flush();
    h.local[1].reject(Error('not bundled')); await flush(); h.remote[0].resolve('/downloaded/icon #2.png'); await flush();
    assert.equal(sourceOf(h.art), uri('/downloaded/icon #2.png')); assert.equal(h.uriCalls.at(-1), '/downloaded/icon #2.png');
  }
  // Untrusted icon metadata cannot become a rawfile/cache traversal or CDN request.
  for (const icon of ['', 'UI_AvatarIcon_', '../UI_AvatarIcon_A', 'UI_AvatarIcon_../../other', 'UI_AvatarIcon_A/B']) {
    const h = harness(); h.art.icon = icon; show(h.art); await flush();
    assert.equal(h.local.length, 0, icon); assert.equal(h.remote.length, 0, icon); assert.equal(sourceOf(h.art), '');
  }
  // Consumers share work but own their display callbacks independently.
  {
    const h = harness(), other = new h.art.constructor();
    h.art.icon = other.icon = 'UI_AvatarIcon_Shared';
    show(h.art); show(other); await flush();
    assert.equal(h.local.length, 1);
    h.art.aboutToDisappear();
    h.local[0].resolve(raw()); await flush();
    assert.equal(h.writes.length, 1);
    assert.equal(sourceOf(h.art), '');
    assert.equal(sourceOf(other), uri(fullPath('Shared')));
  }
  // A corruption report never deletes a path. The next owner restores it only from a checked full replacement.
  {
    const h=harness(),dest=fullPath('Damaged'),name='UI_Gacha_AvatarImg_Damaged';
    const resolve=()=>h.cache.resolve('GachaAvatarImg',name,()=>true);
    h.files.set(dest,new Uint8Array([0,1,2,3]));
    h.art.icon='UI_AvatarIcon_Damaged';show(h.art);await flush();
    const frame=h.art.frames[0];assert.ok(frame);
    h.art.onImageError(frame);h.art.aboutToDisappear();await flush();
    assert.equal(h.probe.suspect(dest),true);assert.equal(h.files.get(dest)[0],0);
    const bad=resolve();await flush();h.local.at(-1).resolve(new Uint8Array([1,2,3,4]));
    assert.equal(await bad,'');assert.equal(h.writes.length,0);assert.equal(h.files.get(dest)[0],0);
    const before=h.local.length,one=resolve(),two=resolve();await flush();
    assert.equal(h.local.length,before+1);h.local.at(-1).resolve(new Uint8Array([3,137,80,78,71,2]).subarray(1,5));
    assert.equal(await one,dest);assert.equal(await two,dest);assert.equal(h.writes.length,1);
    assert.equal(h.probe.suspect(dest),false);assert.deepEqual(h.files.get(dest),raw());
    h.probe.report(uri(dest));assert.equal(await resolve(),dest);assert.equal(h.writes.length,1,'good file is left alone');
  }
  // Native decoding may reject a full-size file even when the path exists.
  {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_Recover';
    h.files.set(fullPath('Recover'), raw());
    show(h.art); await flush();
    const previous = h.art.frames[0];
    h.art.onImageError(previous); h.art.onImageError(previous); await flush();
    assert.equal(h.local.length, 1);
    assert.equal(h.local[0].name, 'icons/GachaAvatarIcon/UI_Gacha_AvatarIcon_Recover.png');
    h.local[0].resolve(raw()); await flush();
    const portrait = h.art.frames[0];
    assert.match(portrait.source, /GachaAvatarIcon/);
    h.art.onImageError(previous);
    assert.equal(sourceOf(h.art), portrait.source);
    h.art.onImageError(portrait); await flush();
    assert.equal(sourceOf(h.art), '');
    assert.equal(h.local.length, 1, 'the fallback must not recurse');
    assert.ok(h.files.has(fullPath('Recover')), 'decode failures never remove a shared path');
  }
  {
    const h = harness(); h.art.icon = 'UI_AvatarIcon_A';
    show(h.art); await flush(); h.local[0].resolve(raw()); await flush();
    const old = h.art.frames[0];
    h.art.costumeFrontIcon = 'UI_AvatarIcon_ACostumeB'; h.art.onIconChanged(); await flush();
    assert.equal(h.local[1].name, 'icons/Costume/UI_Costume_ACostumeB.png');
    h.local[1].resolve(raw()); await flush();
    const costume = h.art.frames[0];
    h.art.onImageError(old); assert.equal(sourceOf(h.art), costume.source);
    h.art.onImageError(costume); await flush();
    assert.equal(sourceOf(h.art), '');
    assert.equal(h.local.length, 2, 'a costume must not fall back to default art');
  }
  assert.doesNotMatch(splash, /fileIo\.\w+Sync\(/);
  assert.match(splash, /\.onError\(\(\) => \{ this\.onImageError\(frame\); \}\)/);
  console.log('costume-art-lifecycle: PASS (versioned asynchronous cache, shared reads, stale frames, costume and portrait fallback)');
})().catch(error => { console.error(error); process.exitCode = 1; });
