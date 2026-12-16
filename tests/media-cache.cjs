// Executes the production cache service against asynchronous file-I/O boundaries.
// No files are deleted on the host. Native signatures: API 26 file.fs.d.ts.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/service/MediaCacheService.ets'), 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  reportDiagnostics: true,
});
assert.equal(compiled.diagnostics.filter(d => d.category === ts.DiagnosticCategory.Error).length, 0);

function harness(now = Date.now) {
  const media = require('./helpers/media-cache-state.cjs')();
  const entries = new Map();
  const removed = [];
  const errors = new Map();
  const logs = [];
  const versions = [];
  const missing = () => Object.assign(new Error('Missing'), { code: 13900002 });
  function entry(at) { if (errors.has(at)) throw errors.get(at); if (!entries.has(at)) throw missing(); return entries.get(at); }
  const fileIo = {
    async lstat(at) {
      const item = entry(at);
      return { size: item.bytes, isFile: () => item.type === 'file',
        isDirectory: () => item.type === 'dir', isSymbolicLink: () => item.type === 'link' };
    },
    async listFile(at, options) {
      assert.equal(options.recursion, false);
      assert.equal(entry(at).type, 'dir');
      return [...entries.keys()].filter(k => k.startsWith(at + '/') && !k.slice(at.length + 1).includes('/'))
        .map(k => k.slice(at.length + 1));
    },
    async unlink(at) { assert.equal(entry(at).type, 'file'); entries.delete(at); removed.push(at); },
  };
  const module = { exports: {} };
  const mocks = {
    '@kit.CoreFileKit': { fileIo },
    '@kit.BasicServicesKit': {},
    '@kit.ArkTS': {},
    '@kit.CryptoArchitectureKit': {},
    '@kit.RemoteCommunicationKit': {},
    '../common/AppContext': { AppContextProvider: { getCacheDir: () => '/sandbox/cache' } },
    '../common/Logger': { Logger: { warn: (...args) => logs.push(args) } },
    '../data/local/MediaCacheState': media,
  };
  vm.runInNewContext(compiled.outputText, { module, exports: module.exports, Date: { now },
    AppStorage: { setOrCreate: (key, value) => { assert.equal(key, 'mediaCacheVersion'); versions.push(value); } },
    require: id => { assert.ok(id in mocks, id); return mocks[id]; } });
  function add(at, type = 'file', bytes = 10) { entries.set(at, { type, bytes }); }
  return { service: module.exports.MediaCacheService, entries, errors, removed, logs, versions, add, media, fileIo };
}

test('clears ordinary files and nested icon files, preserving directories and non-cache user data', async () => {
  const h = harness();
  for (const root of ['wallpaper', 'remoteimg', 'remote', 'rawicons']) {
    h.add('/sandbox/cache/' + root, 'dir');
    h.add('/sandbox/cache/' + root + '/image.png');
  }
  h.add('/sandbox/cache/remote/AvatarIcon', 'dir');
  h.add('/sandbox/cache/remote/AvatarIcon/portrait.png', 'file', 25);
  h.add('/sandbox/cache/not-allowlisted', 'dir');
  h.add('/sandbox/cache/not-allowlisted/keep.png', 'file', 1000);
  h.add('/sandbox/files/background-video/movie.mp4', 'file', 9000);
  h.add('/sandbox/files/Userdata.db', 'file', 9000);
  assert.equal(await h.service.size(), 65);
  assert.equal(await h.service.clear(), true);
  assert.equal(h.removed.length, 5);
  assert.equal(await h.service.size(), 0);
  assert.ok(h.entries.has('/sandbox/cache/remote/AvatarIcon'));
  assert.ok(h.entries.has('/sandbox/cache/not-allowlisted/keep.png'));
  assert.ok(h.entries.has('/sandbox/files/background-video/movie.mp4'));
  assert.ok(h.entries.has('/sandbox/files/Userdata.db'));
});

test('does not follow linked roots or linked children', async () => {
  const h = harness();
  h.add('/sandbox/cache/wallpaper', 'link');
  h.add('/sandbox/cache/wallpaper/other-user.png', 'file', 500);
  h.add('/sandbox/cache/remote', 'dir');
  h.add('/sandbox/cache/remote/linked', 'link');
  h.add('/sandbox/cache/remote/linked/other-user.png', 'file', 500);
  h.add('/sandbox/cache/remote/cache.png', 'file', 12);
  assert.equal(await h.service.size(), 12);
  assert.equal(await h.service.clear(), true);
  assert.deepEqual(h.removed, ['/sandbox/cache/remote/cache.png']);
  assert.ok(h.entries.has('/sandbox/cache/wallpaper/other-user.png'));
  assert.ok(h.entries.has('/sandbox/cache/remote/linked/other-user.png'));
});

test('missing caches succeed, but unreadable roots and files report partial failure and allow retry', async () => {
  const h = harness();
  assert.equal(await h.service.clear(), true);
  h.errors.set('/sandbox/cache/wallpaper', Object.assign(new Error('Denied'), { code: 13900012 }));
  h.add('/sandbox/cache/remoteimg', 'dir');
  h.add('/sandbox/cache/remoteimg/busy.png');
  h.add('/sandbox/cache/remoteimg/ready.png');
  h.errors.set('/sandbox/cache/remoteimg/busy.png', Object.assign(new Error('Busy'), { code: 13900014 }));
  assert.equal(await h.service.clear(), false);
  assert.deepEqual(h.versions, [1, 2]);
  assert.deepEqual(h.removed, ['/sandbox/cache/remoteimg/ready.png']);
  assert.equal(h.logs.length, 2);
  h.errors.clear();
  assert.equal(await h.service.clear(), true);
  assert.equal(await h.service.size(), 0);
});

function deferred() {
  let resolve, reject;
  const promise = new Promise((done, fail) => { resolve = done; reject = fail; });
  return { promise, resolve, reject };
}
const flush = () => new Promise(resolve => setImmediate(resolve));

// Run the actual visibility, invalidation and cleanup methods. Simulate ArkUI property propagation.
const readUi = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8');
const settings = readUi('pages/SettingPage'), panelSource = readUi('components/DownloadLibraryPanel');
function between(file, from, to) {
  const start = file.indexOf(from), end = file.indexOf(to, start);
  assert.ok(start >= 0 && end > start, from);
  return file.slice(start, end);
}
const uiSource = 'export class Page {\n' +
  between(settings, '@State private storageVisible:', '  private loadPreferences(') +
  between(settings, '  onPageShow():', '  private attachDataUpdates(') +
  between(settings, '  private storageVisibility(', '  async checkDataUpdate(') +
  '}\nexport class Panel {\n' + between(panelSource, '  aboutToAppear():', '  private async chooseExport(') + '}';
const ui = ts.transpileModule(uiSource.replace(/@State\s+|@(StorageProp|Watch)\('[^']+'\)\s+/g, ''), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
});
assert.equal(ui.diagnostics.length, 0);
function screens(h, removeDuplicates) {
  const exports = {}, instances = [];
  const state = { version: 0, scans: 0, cancelled: 0 };
  const AppStorage = {
    get(key) { assert.equal(key, 'storageUsageVersion'); return state.version; },
    setOrCreate(key, value) {
      assert.equal(key, 'storageUsageVersion');
      assert.equal(value, state.version + 1);
      state.version = value;
      // Even a notification already queued for a torn-down page must be harmless.
      for (const { page, panel } of instances) { page.onStorageUsageChanged(); panel.onUsageInvalidated(); }
    },
  };
  const measure = h.service.measure.bind(h.service);
  h.service.measure = async current => {
    state.scans++;
    const result = await measure(current);
    if (result.cancelled) state.cancelled++;
    return result;
  };
  vm.runInNewContext(ui.outputText, { exports, AppStorage, MediaCacheService: h.service,
    BundledIconCleanup: { removeDuplicates }, $r: name => name });
  function open() {
    const page = new exports.Page(), panel = new exports.Panel();
    const summary = { reads: 0, toasts: [] };
    Object.assign(page, {
      dataGeneration: 0, routeVisible: true, gachaSource: { notifyDataReload() {} }, gachaVisibility() {},
      loadAppVersion() {}, loadPreferences() {}, refreshUserCard() {}, toast: name => summary.toasts.push(name),
      attachDataUpdates() { this.dataGeneration++; this.dataViewActive = true; },
    });
    Object.assign(panel, { visit: 0, usageVisible: false, active: true, vm: {
      attach(visible) { this.setUsageVisible(visible); }, detach() {},
      setUsageVisible(visible) { if (visible) this.measure(); }, measure() { summary.reads++; },
    } });
    function visible(value) {
      page.storageVisibility(value);
      const visible = page.storageMeasurementsVisible();
      if (panel.usageVisible !== visible) { panel.usageVisible = visible; panel.onUsageVisibilityChanged(); }
    }
    function close() { page.aboutToDisappear(); panel.aboutToDisappear(); }
    page.aboutToAppear(); panel.aboutToAppear();
    const instance = { page, panel, summary, visible, close };
    instances.push(instance);
    return instance;
  }
  return { open, state };
}

test('storage scans stop after the pending read on scroll, background, route hide or detach', async () => {
  const h = harness(() => 10), { open, state } = screens(h);
  const root = '/sandbox/cache/wallpaper';
  h.add(root, 'dir');
  for (let i = 0; i < 10000; i++) h.add(root + '/image-' + i, 'file', 2);
  let reads = 0, extra = 0;
  const lstat = h.fileIo.lstat, list = h.fileIo.listFile;
  h.fileIo.listFile = async (...args) => { reads++; return list(...args); };
  for (const reason of ['scroll', 'background', 'route', 'detach']) {
    const before = reads, entered = deferred(), release = deferred(), screen = open();
    const { page } = screen;
    h.fileIo.lstat = async at => {
      reads++;
      if (at === root + '/image-31') { entered.resolve(); await release.promise; }
      return lstat(at);
    };
    screen.visible(false); await flush();
    assert.equal(reads, before, 'entering settings must not enumerate any cache');
    screen.visible(true); screen.visible(true);
    await entered.promise;
    if (reason === 'scroll') screen.visible(false);
    if (reason === 'background') { page.storageForeground = false; page.refreshMediaCacheSize(); }
    if (reason === 'route') page.onPageHide();
    if (reason === 'detach') screen.close();
    const pending = reads;
    release.resolve(); await flush();
    extra += reads - pending;
    assert.equal(reads, pending, reason);
    assert.equal(page.mediaCacheSize, '');
    assert.equal(screen.summary.reads, 1);
    if (reason !== 'detach') screen.close();
  }
  assert.equal(state.scans, 4); assert.equal(state.cancelled, 4);
  assert.equal(reads, 4 * (2 + 32));
  const cancelledReads = reads;
  const screen = open(); screen.visible(true); await flush();
  assert.equal(screen.page.mediaCacheSize, '19.5 KB');
  assert.equal(screen.page.mediaCachePartial, false);
  assert.equal(reads - cancelledReads, 10005);
  console.log('media cache visibility', { files: 10000, hiddenReads: 0, cancelled: state.cancelled,
    cancelledReads, extraAfterCancel: extra, completeReads: reads - cancelledReads });
});

test('an earlier visit cannot replace a new scan after returning to the same storage viewport', async () => {
  const h = harness(), { open, state } = screens(h), screen = open();
  const dir = '/sandbox/cache/remoteimg', file = dir + '/old.png';
  h.add(dir, 'dir'); h.add(file, 'file', 75);
  const entered = deferred(), release = deferred(), lstat = h.fileIo.lstat;
  h.fileIo.lstat = async at => {
    const previous = await lstat(at);
    if (at === file) { entered.resolve(); await release.promise; }
    return previous;
  };
  screen.visible(true); await entered.promise;
  screen.page.onPageHide();
  h.fileIo.lstat = lstat; h.add(file, 'file', 5);
  screen.page.onPageShow(); await flush();
  assert.equal(screen.page.mediaCacheSize, '5 B');
  release.resolve(); await flush();
  assert.equal(screen.page.mediaCacheSize, '5 B');
  assert.equal(state.scans, 2); assert.equal(state.cancelled, 1);
});

test('missing entries are empty, unreadable entries and exhausted budgets remain visibly incomplete', async () => {
  let now = 0;
  const h = harness(() => now), { page, visible } = screens(h).open();
  const dir = '/sandbox/cache/wallpaper', file = dir + '/slow.png';
  visible(true); await flush();
  assert.equal(page.mediaCacheSize, '0 B'); assert.equal(page.mediaCachePartial, false);
  const denied = Object.assign(Error('denied'), { code: 13900012 });
  h.errors.set('/sandbox/cache/remote', denied);
  page.refreshMediaCacheSize(); await flush();
  assert.equal(page.mediaCachePartial, true);
  assert.equal(page.mediaCacheSize, '', 'do not present an unreadable cache as empty');
  h.add(dir, 'dir'); h.add(dir + '/known.png', 'file', 5); h.add(file, 'file', 6);
  h.errors.set(file, denied);
  page.refreshMediaCacheSize(); await flush();
  assert.equal(page.mediaCacheSize, '5 B'); assert.equal(page.mediaCachePartial, true);
  h.errors.clear();
  const lstat = h.fileIo.lstat;
  let reads = 0;
  h.fileIo.lstat = async at => { reads++; if (at === file) now += 5000; return lstat(at); };
  page.refreshMediaCacheSize(); await flush();
  assert.equal(reads, 3, 'the next root is not read past the five-second budget');
  assert.equal(page.mediaCacheSize, '5 B'); assert.equal(page.mediaCachePartial, true);
  h.fileIo.lstat = lstat;
  page.refreshMediaCacheSize(); await flush();
  assert.equal(page.mediaCacheSize, '11 B'); assert.equal(page.mediaCachePartial, false);
});

test('both cleanup actions refresh every visible summary, even when the initiating page is gone', async () => {
  const h = harness(), gate = deferred(), root = '/sandbox/cache/remote', icon = root + '/dup.png';
  h.add(root, 'dir'); h.add(icon, 'file', 3); h.add(root + '/keep.png', 'file', 10);
  let active;
  const { open, state } = screens(h, async current => {
    active = current;
    h.entries.delete(icon);
    await gate.promise;
    return { removed: 1, bytes: 3, errors: 0, cancelled: !current() };
  });
  const first = open(), other = open(), hidden = open();
  first.visible(true); other.visible(true); await flush();
  assert.equal(first.page.mediaCacheSize, '13 B');
  const cleanup = first.page.clearMediaCache(true);
  assert.equal(active(), true);
  first.visible(false);
  assert.equal(active(), true, 'scrolling away only cancels measurements');
  first.close();
  assert.equal(active(), false);
  const snapshot = [first.page.mediaCacheBusy, first.page.checkingIcons, first.page.iconCleanupSummary];
  gate.resolve(); await cleanup; await flush();
  assert.deepEqual([first.page.mediaCacheBusy, first.page.checkingIcons, first.page.iconCleanupSummary], snapshot);
  assert.equal(other.page.mediaCacheSize, '10 B');
  assert.deepEqual(h.versions, [], 'deduplication must not invalidate other image consumers');
  assert.equal(other.summary.reads, 2);
  assert.equal(hidden.summary.reads, 0);
  await other.page.clearMediaCache(); await flush();
  assert.equal(state.version, 2);
  assert.deepEqual(h.versions, [1]);
  assert.equal(other.page.mediaCacheBusy, false);
  assert.equal(other.page.mediaCacheSize, '0 B');
  assert.equal(other.summary.reads, 3);
  assert.equal(first.summary.reads, 1);
  assert.equal(hidden.summary.reads, 0);
  assert.equal(state.scans, 4, 'two initial scans and one scan per notification on the remaining visible page');
  console.log('settings cleanup refresh', { events: state.version, visibleReads: other.summary.reads,
    offscreenReads: hidden.summary.reads, detachedExtraReads: first.summary.reads - 1 });
  hidden.visible(true); await flush();
  assert.equal(hidden.summary.reads, 1);
  assert.equal(hidden.page.mediaCacheSize, '0 B');
});

test('partial cleanup, failed comparison and an old route completion do not strand busy controls', async () => {
  const h = harness(), { open, state } = screens(h, async () => { throw Error('comparison unavailable'); });
  const view = open(), { page, summary } = view;
  h.errors.set('/sandbox/cache/wallpaper', Object.assign(Error('unreadable'), { code: 13900012 }));
  view.visible(true); await flush();
  await page.clearMediaCache(); await flush();
  assert.equal(page.mediaCacheBusy, false);
  assert.equal(page.mediaCachePartial, true);
  assert.deepEqual(summary.toasts, ['app.string.storage_cache_clear_partial']);
  await page.clearMediaCache(true); await flush();
  assert.equal(page.checkingIcons, false);
  assert.equal(page.mediaCacheBusy, false);
  assert.equal(summary.toasts.at(-1), 'app.string.storage_cache_clear_failed');
  h.errors.clear();
  const wait = deferred();
  h.service.clear = () => wait.promise;
  const old = page.clearMediaCache();
  page.onPageHide(); page.onPageShow();
  wait.resolve(true); await old; await flush();
  assert.equal(summary.toasts.length, 2, 'no success message for a previous visit');
  assert.equal(page.mediaCacheSize, '0 B');
  assert.equal(page.mediaCacheBusy, false);
  assert.equal(state.version, 3);
});

test('the storage viewport, both observers and the retry controls are connected to translated labels', () => {
  assert.match(settings, /onVisibleAreaChange\(\[0\].*this\.storageVisibility\(visible\)/);
  assert.match(settings, /usageVisible: this\.storageMeasurementsVisible\(\)/);
  assert.match(settings, /@StorageProp\('appForeground'\) @Watch\('refreshMediaCacheSize'\)/);
  assert.match(settings, /@StorageProp\('storageUsageVersion'\) @Watch\('onStorageUsageChanged'\)/);
  assert.match(panelSource, /@StorageProp\('storageUsageVersion'\) @Watch\('onUsageInvalidated'\)/);
  assert.match(settings, /storage_cache_retry[\s\S]*?this\.refreshMediaCacheSize\(\)/);
  const labels = locale => JSON.parse(fs.readFileSync(path.join(__dirname, '../entry/src/main/resources',
    locale, 'element/storage_scan_labels.json'), 'utf8')).string;
  const base = labels('base');
  for (const locale of ['zh_Hans','zh_Hant','en','de','es','fr','id','it','ja','ko','pt','ru','th','tr','vi']) {
    const rows = labels(locale);
    assert.deepEqual(rows.map(row => row.name), base.map(row => row.name), locale);
    assert.ok(rows.every(row => row.value.trim().length > 0));
    assert.match(rows.find(row => row.name === 'storage_cache_partial').value, /%s/);
  }
});

// Run both sides of the race against the same generation and in-memory file tree.
function previews(readIconSet) {
  const h = harness();
  const reads = [], writes = [], renames = [];
  const open = new Set();
  const root = '/sandbox/cache/rawicons';
  const bundle = root + '/7-100';
  const directory = bundle + '/AvatarIcon';
  const destination = directory + '/Test.png';
  let serial = 0;
  Object.assign(h.fileIo, {
    OpenMode: { WRITE_ONLY: 1, CREATE: 2, NOFOLLOW: 4 },
    async access(file) { return h.entries.has(file); },
    async mkdir(at, recursive) {
      assert.equal(at, directory);
      assert.equal(recursive, true);
      for (const dir of [root, bundle, directory]) h.add(dir, 'dir');
    },
    async mkdtemp(prefix) {
      const dir = prefix.replace('XXXXXX', String(++serial));
      h.add(dir, 'dir');
      return dir;
    },
    async open(file) { open.add(file); return { fd: file }; },
    async write(fd, bytes) {
      assert.ok(open.has(fd));
      writes.push(Buffer.from(bytes));
      h.add(fd, 'file', bytes.byteLength);
      return bytes.byteLength;
    },
    async close(file) { assert.ok(open.delete(file.fd)); },
    async rename(from, to) {
      assert.ok(!open.has(from));
      assert.ok(h.entries.has(from));
      h.entries.set(to, h.entries.get(from));
      h.entries.delete(from);
      renames.push(to);
    },
    async rmdir(dir) {
      assert.ok(dir.startsWith(directory + '/') && dir.includes('.stage-'));
      h.entries.delete(dir + '/image.png');
      h.entries.delete(dir);
    },
  });
  const { BundledIconCache } = require('./helpers/bundled-icon-cache.cjs')({
    readIconSet,
    MediaCacheState: h.media,
    CachedImageProbe: require('./helpers/cached-image-probe.cjs')(),
    '@kit.CoreFileKit': { fileIo: h.fileIo },
    '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 },
      getBundleInfoForSelf: async () => ({ versionCode: 7, updateTime: 100 }) } },
    AppContext: { AppContextProvider: {
      getCacheDir: () => '/sandbox/cache',
      getResourceManager: () => ({
        getRawFileContent(name) {
          const task = deferred();
          reads.push({ name, ...task });
          return task.promise;
        },
      }),
    } },
    Logger: { Logger: { warn: (...args) => h.logs.push(args) } },
  });
  const resolve = (name = 'Test') => BundledIconCache.resolve('AvatarIcon', name, () => true);
  return { ...h, destination, open, reads, writes, renames, resolve };
}

test('an unfinished package identity lookup cannot stall a fresh request or replace the settled identity', async () => {
  const markers = [];
  const h = previews(() => {
    const marker = deferred();
    markers.push(marker);
    return marker.promise;
  });
  const stale = h.resolve();
  await flush();
  assert.equal(markers.length, 1);
  assert.equal(await h.service.clear(), true);
  const fresh = h.resolve();
  await flush();
  assert.equal(markers.length, 2);
  markers[1].reject(Error('unstaged project'));
  await flush();
  assert.equal(h.reads.length, 1);
  h.reads[0].resolve(Uint8Array.of(1));
  assert.equal(await fresh, h.destination);
  markers[0].resolve(Buffer.from('a'.repeat(64)));
  await assert.rejects(stale, h.media.MediaCacheClearedError);
  assert.equal(await h.service.clear(), true);
  const again = h.resolve();
  await flush();
  assert.equal(markers.length, 2, 'completed package identity survives a cache clear');
  assert.equal(h.reads.length, 2);
  h.reads[1].resolve(Uint8Array.of(2));
  assert.equal(await again, h.destination);
});

for (const miss of [true, false]) {
  test(`clear cancels a late package ${miss ? 'miss' : 'hit'} without blocking fresh preview reads`, async () => {
    const h = previews();
    const stale = [h.resolve(), h.resolve()];
    await flush();
    assert.equal(h.reads.length, 1);
    assert.equal(h.reads[0].name, 'icons/AvatarIcon/Test.png');
    assert.equal(await h.service.clear(), true);
    assert.deepEqual(h.versions, [1]);

    const fresh = h.resolve();
    await flush();
    assert.equal(h.reads.length, 2);
    if (miss) h.reads[0].reject(Error('missing rawfile'));
    else h.reads[0].resolve(Uint8Array.of(1));
    await Promise.all(stale.map(task => assert.rejects(task, h.media.MediaCacheClearedError)));
    assert.equal(h.writes.length, 0);
    assert.equal(h.entries.size, 0);
    const joined = h.resolve();
    await flush();
    assert.equal(h.reads.length, 2);
    h.reads[1].resolve(Uint8Array.of(2));
    assert.deepEqual(await Promise.all([fresh, joined]), [h.destination, h.destination]);
    assert.deepEqual(h.writes, [Buffer.from([2])]);
    assert.deepEqual(h.renames, [h.destination]);
    assert.equal(await h.service.clear(), true);
    const ordinaryMiss = h.resolve();
    await flush();
    h.reads[2].reject(Error('no preview'));
    assert.equal(await ordinaryMiss, '', 'a current miss still allows fallback');
  });
}

for (const stage of ['write', 'rename', 'failed rename']) {
  test(`clear drains an already submitted preview ${stage} before sweeping any root`, async () => {
    const h = previews();
    const entered = deferred(), gate = deferred();
    const method = stage === 'write' ? 'write' : 'rename';
    const original = h.fileIo[method];
    h.fileIo[method] = async (...args) => {
      entered.resolve();
      await gate.promise;
      if (stage === 'failed rename') throw Error('rename failed');
      return original(...args);
    };
    h.add('/sandbox/cache/wallpaper', 'dir');
    const wallpaper = '/sandbox/cache/wallpaper/first.png';
    h.add(wallpaper);
    const stale = h.resolve();
    await flush();
    h.reads[0].resolve(Uint8Array.of(3));
    await entered.promise;

    const first = h.service.clear(), second = h.service.clear();
    assert.equal(h.service.generation(), 1);
    assert.equal(h.service.isCurrent(0), false);
    assert.equal(h.service.isCurrent(1), false);
    await assert.rejects(h.resolve(), h.media.MediaCacheClearedError);
    await flush();
    assert.equal(h.reads.length, 1);
    assert.deepEqual(h.removed, []);
    assert.deepEqual(h.versions, []);

    const cancelled = assert.rejects(stale, h.media.MediaCacheClearedError);
    gate.resolve();
    await cancelled;
    assert.deepEqual(await Promise.all([first, second]), [true, true]);
    assert.deepEqual(h.versions, [1]);
    assert.equal(h.service.isCurrent(1), true);
    assert.equal(h.open.size, 0);
    assert.deepEqual(h.renames, stage === 'rename' ? [h.destination] : []);
    assert.deepEqual(h.removed, stage === 'rename' ? [wallpaper, h.destination] : [wallpaper]);
    assert.equal(await h.service.size(), 0);
    assert.ok(![...h.entries.keys()].some(file => file.includes('.stage-')));
  });
}
