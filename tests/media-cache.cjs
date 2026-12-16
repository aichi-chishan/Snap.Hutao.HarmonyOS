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

function harness() {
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
  vm.runInNewContext(compiled.outputText, { module, exports: module.exports,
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
