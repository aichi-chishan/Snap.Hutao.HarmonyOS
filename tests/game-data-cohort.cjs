// Production ETS under host filesystem/HTTP/taskpool boundaries. No native scheduling claim.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const vm = require('node:vm');
const crypto = require('node:crypto');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const sourceRoot = path.join(root, 'entry/src/main/ets');
const remoteRoot = path.join(sourceRoot, 'data/remote');
const sha = bytes => crypto.createHash('sha256').update(bytes).digest('hex');
const encode = text => Uint8Array.from(Buffer.from(text));
const compiled = new Map();
function loader(boundaries = {}) {
  const modules = new Map();
  function load(file) {
    file = path.resolve(file);
    if (modules.has(file)) return modules.get(file).exports;
    const name = path.basename(file, '.ets');
    if (boundaries[name]) return boundaries[name];
    if (!compiled.has(file)) compiled.set(file, ts.transpileModule(fs.readFileSync(file, 'utf8').replaceAll('@Concurrent\n', '').replaceAll('@Observed\n', ''), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }
    }).outputText);
    const module = { exports: {} }; modules.set(file, module);
    const code = compiled.get(file);
    vm.runInThisContext(`(function(require,module,exports){${code}\n})`, { filename: file })(specifier => {
      if (boundaries[specifier]) return boundaries[specifier];
      assert.ok(specifier.startsWith('.'), 'unmocked platform import: ' + specifier);
      return load(path.resolve(path.dirname(file), specifier) + '.ets');
    }, module, module.exports);
    return module.exports;
  }
  return name => load(path.join(remoteRoot, name + '.ets'));
}
const pure = loader();
const { GameDataManifestPolicy: P, ItemType } = pure('GameDataManifestPolicy');
const { GameDataSnapshotStore: Store } = pure('GameDataSnapshotStore');
const raw = new Map(P.METADATA.map(name => ['metadata/' + name, fs.readFileSync(path.join(root, 'entry/src/main/resources/rawfile/metadata', name))]));
raw.set('icons/Test/sample.png', fs.readFileSync(path.join(root, 'entry/src/main/resources/rawfile/icons/NameCardIcon/UI_NameCardIcon_Eula.png')));
const A = 'a'.repeat(40), B = 'b'.repeat(40), C = 'c'.repeat(40);
function manifest(revision = A, version = 'one', schema = 1, files = raw) {
  return { schema, channel: 'hutao-cn', channelVersion: version,
    ...(schema === 2 ? { upstreamSha: 'e'.repeat(40) } : {}),
    items: [...files].map(([name, bytes]) => ({ type: name.startsWith('metadata/') ? 'text' : 'icon', path: name,
      url: `${P.RAW_ROOT}main/${name}`, version: 1, ...(schema === 2 ? { size: bytes.length, sha256: sha(bytes) } : {}) })) };
}
function parsed(revision = A, version = 'one', schema = 1, files = raw) {
  return P.parse(JSON.stringify(manifest(revision, version, schema, files)), P.source(P.RAW_ROOT + 'main/manifest-hutao.json'), revision);
}
class MemoryIo {
  files = new Map(); dirs = new Set(); fail = ''; after = false; writes = [];
  encode = encode; decode = bytes => new TextDecoder('utf-8', { fatal: true }).decode(bytes); sha256 = sha;
  read(file, limit) { const bytes = this.files.get(file); if (!bytes || bytes.length > limit) throw new Error('missing/oversize'); return bytes.slice(); }
  write(file, bytes) { if (this.fail === 'write:' + file) throw new Error('fault'); this.files.set(file, bytes.slice()); this.writes.push(file); }
  mkdir(file) { this.dirs.add(file); }
  exists(file) { return this.files.has(file) || this.dirs.has(file) || [...this.files.keys()].some(key => key.startsWith(file + '/')); }
  rename(from, to) {
    if (this.fail === 'rename:' + to && !this.after) throw new Error('fault');
    if (this.files.has(from)) { this.files.set(to, this.files.get(from)); this.files.delete(from); }
    else for (const [name, bytes] of [...this.files]) if (name.startsWith(from + '/')) { this.files.set(to + name.slice(from.length), bytes); this.files.delete(name); }
    if (this.fail === 'rename:' + to && this.after) throw new Error('fault');
  }
}
function initialize(io) { const store = new Store('/data', io); store.adoptSelection(new Store('/data', io).prepare('selection'), true); return store; }
function stage(store, io, revision = A, version = 'one') {
  const id = revision + '-1791190000000-00000001', value = parsed(revision, version), directory = store.begin(id);
  for (const item of value.items) { const bytes = raw.get(item.path); item.size = bytes.length; item.sha256 = sha(bytes); io.write(directory + '/' + item.path, bytes); }
  io.write(directory + '/complete.json', encode(JSON.stringify(value)));
  return { id, value, prepared: new Store('/data', io).prepare('stage', id) };
}
function install(store, io, revision = A, version = 'one') { const s = stage(store, io, revision, version); store.publish(s.id, s.value, s.prepared, () => {}); return s; }
let count = 0;
async function test(name, fn) { await fn(); console.log('PASS ' + (++count) + ': ' + name); }

function deferred() { let resolve; const promise = new Promise(done => { resolve = done; }); return { promise, resolve }; }
function outcome(promise) { return promise.then(value => ({ value }), error => ({ error })); }
async function until(check) {
  const deadline = Date.now() + 10000;
  while (!check()) { if (Date.now() > deadline) throw new Error('condition timed out'); await new Promise(done => setTimeout(done, 2)); }
}
const pause = () => new Promise(done => setTimeout(done, 15));
const pointerBytes = env => { const file = path.join(env.directory, 'gamedata/cohort-v1/active.json'); return fs.existsSync(file) ? fs.readFileSync(file) : undefined; };
const isItemUrl = url => url.includes('/metadata/') || url.includes('/icons/');
const rosterPath = 'metadata/avatar_meta.json';
const isParallelItem = url => isItemUrl(url) && !url.endsWith('/' + rosterPath);
const isRosterTask = task => task.args[1] === 'file' && JSON.parse(task.args[3]).path === rosterPath;
const sandboxes = [], readerHandles = new Set();
// Windows forbids file symlinks without elevation; directory junctions need none and lstat
// still reports them as symlinks, which is the property these cases must exercise.
const hasFileSymlinks = (() => {
  const probe = fs.mkdtempSync(path.join(os.tmpdir(), 'hutao-symlink-probe-'));
  try {
    fs.symlinkSync(path.join(probe, 'a'), path.join(probe, 'b'), 'file');
    return true;
  } catch (error) {
    if (error.code === 'EPERM' || error.code === 'EACCES') return false;
    throw error;
  } finally {
    fs.rmSync(probe, { recursive: true, force: true });
  }
})();
function linkDirectory(target, at) {
  try { fs.symlinkSync(target, at, process.platform === 'win32' ? 'junction' : 'dir'); return true; }
  catch (error) { if (error.code === 'EPERM' || error.code === 'EACCES') return false; throw error; }
}
function environment() {
  // The production adapter receives POSIX-style sandbox paths; on Windows the temp root uses '\\',
  // which its guard (correctly) rejects. Normalize into '/'-space so the adapter sees the same shape
  // as on Linux, while host fs calls below keep working.
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'hutao-cohort-')).replaceAll('\\', '/'); sandboxes.push(directory);
  const state = { directory, prefs: new Map(), revision: A, version: 'one', schema: 1, files: new Map(raw), requests: [], bundledMetadata: new Map(),
    free: 10 * 1024 ** 3, failUrl: '', requestGate: null, requestHook: null, workerFailure: '', workerGate: null,
    workerHook: null, workerResultHook: null, late: null, ioHook: null, uriCalls: [],
    requestBarrier: null, hashGate: null, workerBarrier: null, afterRename: null, itemLatency: 0, abortSupported: false, destroyThrows: false,
    activeHTTP: 0, peakHTTP: 0, activeItems: 0, peakItems: 0, abortCalls: [], writeCalls: [] };
  const handles = new Map(), locks = new Map(); let executing;
  const fileIo = {
    OpenMode: { READ_ONLY: 0, READ_WRITE: 2, CREATE: fs.constants.O_CREAT, TRUNC: fs.constants.O_TRUNC, NOFOLLOW: fs.constants.O_NOFOLLOW },
    openSync(file, flags) {
      state.ioHook?.('open', file);
      const fd = fs.openSync(file, flags), handle = { fd, file, locked: false,
        tryLock(exclusive = false) {
          const owners = locks.get(file) ?? new Set();
          if (owners.size && (exclusive || Array.from(owners).some(item => item.exclusive))) {
            throw Object.assign(new Error('busy'), { code: 13900034 });
          }
          this.exclusive = exclusive; this.locked = true;
          owners.add(this); locks.set(file, owners);
          if (!exclusive) readerHandles.add(this);
        } };
      handles.set(fd, handle); return handle;
    },
    closeSync(handle) {
      const owners = locks.get(handle.file);
      if (owners && handle.locked) {
        owners.delete(handle); if (!owners.size) locks.delete(handle.file);
      }
      readerHandles.delete(handle);
      handles.delete(handle.fd); fs.closeSync(handle.fd);
      if (handle.locked && handle.exclusive && state.closeWriterError) throw Error('writer close fault');
    },
    async lstat(file) { return fs.promises.lstat(file); },
    async unlink(file) { await state.beforeUnlink?.(file); await fs.promises.unlink(file); },
    async listFile(file, options) { return (await fs.promises.readdir(file)).slice(0, options.listNum); },
    lstatSync(file) { return fs.lstatSync(file); }, statSync(file) { return typeof file === 'number' ? fs.fstatSync(file) : fs.statSync(file); },
    readSync(fd, bytes) { state.ioHook?.('read', handles.get(fd).file); return fs.readSync(fd, Buffer.from(bytes), 0, bytes.byteLength, null); },
    writeSync(fd, bytes) { state.writeCalls.push(handles.get(fd).file); const result = state.ioHook?.('write', handles.get(fd).file); if (typeof result === 'number') return result; return fs.writeSync(fd, Buffer.from(bytes)); },
    fsyncSync(fd) { state.ioHook?.('fsync', handles.get(fd).file); fs.fsyncSync(fd); },
    mkdirSync(file) { state.ioHook?.('mkdir', file); fs.mkdirSync(file); },
    renameSync(from, to) { state.ioHook?.('rename', to); fs.renameSync(from, to); state.afterRename?.(to); },
    listFileSync(file, options) {
      state.scanHook?.(file, executing?.args[1]);
      return fs.readdirSync(file, { recursive: options.recursion }).slice(0, options.listNum);
    },
  };
  const taskpool = {
    Task: class { constructor(fn, ...args) { this.fn = fn; this.args = args; } static isCanceled() { return executing?.cancelled === true; } },
    cancel(task) {
      state.cancelCalls = (state.cancelCalls ?? 0) + 1;
      if (state.cancelThrows) throw Error('cancellation unavailable');
      task.cancelled = true;
    },
    async execute(task, configs) {
      assert.ok(configs.timeout > 0 && configs.timeout <= 60000);
      state.workerHook?.(task);
      if (state.workerGate) await state.workerGate;
      if (state.workerBarrier) await state.workerBarrier(task);
      if (state.workerFailure === task.args[1]) { state.late = task; throw new Error('worker timed out'); }
      executing = task; let result; try { result = structuredClone(task.fn(...task.args)); } finally { executing = undefined; }
      return state.workerResultHook ? state.workerResultHook(result, task) : result;
    }
  };
  const http = { RequestMethod: { GET: 1 }, HttpDataType: { ARRAY_BUFFER: 1 }, ResponseCode: { OK: 200 }, createHttp() {
    let url = '', active = false, destroyed = false, rejectPending;
    const client = {
      destroy() {
        if (active) state.abortCalls.push(url);
        if (state.destroyThrows) throw new Error('destroy unavailable');
        destroyed = true;
        if (active && state.abortSupported) rejectPending?.(new Error('native request aborted'));
      },
      async request(requestUrl, options) {
        url = requestUrl; active = true;
        const isItem = url.includes('/metadata/') || url.includes('/icons/');
        state.activeHTTP++; state.peakHTTP = Math.max(state.peakHTTP, state.activeHTTP);
        if (isItem) { state.activeItems++; state.peakItems = Math.max(state.peakItems, state.activeItems); }
        const itemPath = isItem ? url.slice(P.RAW_ROOT.length + 41) : '';
        state.observeOptions?.(url,options);state.requests.push(url); assert.equal(options.maxRedirects, 0); assert.equal(options.usingCache, false); assert.ok(options.maxLimit <= P.maxFileBytes(itemPath));
        try {
          return await new Promise((resolve, reject) => {
            rejectPending = reject;
            (async () => {
              state.requestHook?.(url);
              if (state.requestGate) await state.requestGate;
              if (state.requestBarrier) await state.requestBarrier(url, client);
              if (isItem && state.itemLatency) await new Promise(done => setTimeout(done, state.itemLatency));
              if (destroyed && state.abortSupported) throw new Error('native request aborted');
              if (state.failUrl && url.endsWith(state.failUrl)) return { responseCode: 500, result: new ArrayBuffer(0) };
              let bytes;
              if(url.includes('/contents/manifest-hutao.json?ref=')){
                assert.equal(url,'https://api.github.com/repos/aichi-chishan/snap-hutao-data/contents/manifest-hutao.json?ref='+state.revision);
                assert.equal(options.header.Accept,'application/vnd.github.raw+json');
                assert.equal(options.maxLimit,P.MAX_MANIFEST_BYTES);assert.equal(options.maxRedirects,0);
                assert.deepEqual(Object.keys(options.header).sort(),['Accept','User-Agent']);
                bytes=state.fallbackBytes??encode(JSON.stringify(manifest(state.revision,state.version,state.schema,state.files)));
              } else if (url.startsWith('https://api.github.com/repos/')) bytes = encode(JSON.stringify([{ sha: state.revision }]));
              else if (url === `${P.RAW_ROOT}${state.revision}/manifest-hutao.json`) bytes = encode('\uFEFF' + JSON.stringify(manifest(state.revision, state.version, state.schema, state.files)));
              else { const prefix = P.RAW_ROOT + state.revision + '/'; assert.ok(url.startsWith(prefix), 'unpinned URL: ' + url); bytes = state.files.get(url.slice(prefix.length)); assert.ok(bytes, url); }
              return { responseCode: 200, result: Uint8Array.from(bytes).buffer };
            })().then(resolve, reject);
          });
        } finally {
          active = false; rejectPending = undefined; state.activeHTTP--;
          if (isItem) state.activeItems--;
        }
      }
    };
    return client;
  } };
  const boundaries = {
    '@kit.CoreFileKit': { fileIo, fileUri: { getUriFromPath(file) { state.uriCalls.push(file); return 'file://bundle/' + encodeURIComponent(file); } }, statfs: { getFreeSizeSync: () => state.free } },
    '@kit.ArkTS': { taskpool, util: { TextEncoder: class { encodeInto(text) { return encode(text); } }, TextDecoder: { create: (_, options) => ({ decodeToString: bytes => new TextDecoder('utf-8', options).decode(bytes) }) } } },
    '@kit.BasicServicesKit': {},
    '@kit.NetworkKit': { http },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd() { const hash = crypto.createHash('sha256'); return { updateSync(blob) { hash.update(blob.data); }, digestSync() { return { data: hash.digest() }; }, async update(blob) { if (state.hashGate) await state.hashGate; hash.update(blob.data); }, async digest() { return { data: hash.digest() }; } }; } } },
    AppContext: { AppContextProvider: { getFilesDir: () => directory, getCacheDir: () => directory + '/cache', getResourceManager: () => ({ async getRawFileContent(name) { return Uint8Array.from(state.bundledMetadata.get(name) ?? fs.readFileSync(path.join(root, 'entry/src/main/resources/rawfile', name))); } }) } },
    PreferencesStore: { PreferencesStore: { getString: (key, fallback) => state.prefs.get(key) ?? fallback,
      setString: (key, value) => state.prefs.set(key, value), getGameDataLastCheckTime: () => state.lastCheck ?? 0,
      setGameDataLastCheckTime: time => { state.lastCheck = time; } } },
    BundledIconCache: { BundledIconCache: { installedBundle: async () => 'assets-' + 'd'.repeat(64) } },
    MediaCacheService: { MediaCacheService: { generation: () => 1, isCurrent: value => value === 1 } },
    Logger: { Logger: { info() {}, warn() {} } },
  };
  state.endProcess = U => { if (U.sessionPin) { fileIo.closeSync(U.sessionPin); U.sessionPin = undefined; } };
  state.runtime = () => loader(boundaries);
  state.updater = async () => { const U = state.runtime()('GameDataUpdater').GameDataUpdater; await U.initializeSnapshot(); return U; };
  return state;
}
(async () => {
  await test('trusted v1 BOM and v2 manifests pin every item to one immutable commit', () => {
    const source = P.source(P.RAW_ROOT + 'main/manifest-hutao.json');
    const value = P.parse('\uFEFF' + JSON.stringify(manifest()), source, A);
    assert.equal(value.items.length, 18); assert.ok(value.items.every(item => item.url.startsWith(P.RAW_ROOT + A + '/')));
    assert.equal(parsed(A, 'two', 2).items[0].sha256.length, 64);
    assert.equal(P.parse(JSON.stringify(manifest()), P.source(P.RAW_ROOT + A + '/manifest-hutao.json'), A).sourceRevision, A);
  });
  await test('untrusted source protocols, hosts, credentials, ports and URL suffixes fail closed', () => {
    for (const url of ['http://raw.githubusercontent.com/aichi-chishan/snap-hutao-data/main/manifest-hutao.json',
      'https://evil@raw.githubusercontent.com/aichi-chishan/snap-hutao-data/main/manifest-hutao.json',
      P.RAW_ROOT.replace('.com/', '.com.evil/') + 'main/manifest-hutao.json',
      P.RAW_ROOT + 'main/manifest-hutao.json?x=1', P.RAW_ROOT + '../manifest-hutao.json',
      P.RAW_ROOT + 'main\n/manifest-hutao.json', P.RAW_ROOT + 'main/manifest-other.json']) assert.throws(() => P.source(url), url);
    assert.equal(P.isRevision(A + '\n'), false); assert.equal(P.validId(A + '-1-00000001\n'), false);
  });
  await test('traversal, unknown types, duplicates, case collisions and foreign item URLs are rejected', () => {
    for (const mutate of [m => { m.items[0].path = '../outside'; }, m => { m.items[0].type = 'executable'; },
      m => m.items.push(m.items[0]), m => { m.items[0].url = 'https://example.com/data'; },
      m => { m.items[0].url = P.RAW_ROOT + B + '/' + m.items[0].path; },
      m => { m.items.push({ ...m.items.at(-1), path: 'icons/Test/Sample.png', url: P.RAW_ROOT + 'main/icons/Test/Sample.png' }); }]) {
      const m = manifest(); mutate(m); assert.throws(() => P.parse(JSON.stringify(m), P.source(P.RAW_ROOT + 'main/manifest-hutao.json'), A));
    }
    for (const file of ['icons/Test/../x.png', 'icons/Test/%2e.png', 'icons/Test/x.png\n', 'icons/Test/x.png?y', '/icons/Test/x.png']) assert.throws(() => P.validatePath(file, 'icon'));
  });
  await test('full required metadata and valid paired publisher hashes/sizes are mandatory', () => {
    for (const mutate of [m => m.items.shift(), m => { m.items[0].size = 10; }, m => { m.items[0].sha256 = 'a'.repeat(64); },
      m => { m.schema = 2; }, m => { m.channel = 'other'; }, m => { m.channelVersion = 'bad\n'; },
      m => { m.items[0].size = P.MAX_FILE_BYTES + 1; m.items[0].sha256 = 'a'.repeat(64); }]) {
      const m = manifest(); mutate(m); assert.throws(() => P.parse(JSON.stringify(m), P.source(P.RAW_ROOT + 'main/manifest-hutao.json'), A));
    }
    assert.throws(() => P.parse('null', P.source(P.RAW_ROOT + 'main/manifest-hutao.json'), A));
  });
  await test('bundled graph validates while broken identities, skill text and references are rejected', () => {
    const texts = new Map([...raw].filter(([file]) => file.startsWith('metadata/')).map(([file, bytes]) => [file, bytes.toString()]));
    P.validateModels(texts);
    for (const [name, mutate] of [['avatar_meta.json', x => { x.find(row => row.skills.length > 0).skills[0].d = 3; }],
      ['Achievement.json', x => { x[0].Goal = 999999; }], ['TowerSchedule.json', x => { x[0].FloorIds = [999999]; }],
      ['GachaEvent.json', x => { x[0].UpOrangeList = [999999]; }], ['WeaponCurve.json', x => { x[0].Curves[0].Value = 'bad'; }]]) {
      const copy = new Map(texts), data = JSON.parse(copy.get('metadata/' + name)); mutate(data);
      copy.set('metadata/' + name, JSON.stringify(data)); assert.throws(() => P.validateModels(copy), name);
    }
  });
  await test('PNG validation requires valid structure, CRCs, pixels and terminal IEND', () => {
    const item = parsed().items.at(-1), valid = Uint8Array.from(raw.get(item.path));
    P.validateBytes(item, valid, sha(valid));
    const headerOnly = new Uint8Array(24); headerOnly.set([137, 80, 78, 71, 13, 10, 26, 10]);
    const corrupt = valid.slice(); corrupt[30] ^= 1;
    for (const bytes of [headerOnly, valid.slice(0, -1), corrupt, Buffer.concat([valid, Buffer.from('extra')]), Buffer.from('<html>nginx 404</html>')]) assert.throws(() => P.validateBytes(item, bytes, sha(bytes)));
  });
  await test('publisher size/hash checks never accept actual mismatches', () => {
    const item = parsed(A, 'one', 2).items[0], bytes = raw.get(item.path);
    assert.throws(() => P.validateBytes(item, bytes.slice(1), sha(bytes.slice(1))));
    assert.throws(() => P.validateBytes(item, bytes, '0'.repeat(64)));
    assert.throws(() => P.validateBytes(item, new Uint8Array(0), sha(new Uint8Array(0))));
  });
  await test('publication preserves process pins and only a restarted selection sees the complete new cohort', () => {
    const io = new MemoryIo(), first = initialize(io); install(first, io);
    assert.equal(first.current(), undefined); assert.equal(first.pendingState(), 'remote');
    const reader = initialize(io), pinned = reader.current(); install(reader, io, B, 'two');
    assert.equal(reader.current(), pinned); assert.equal(reader.pendingVersion(), 'two');
    assert.equal(initialize(io).current().manifest.channelVersion, 'two');
  });
  await test('partial staged metadata never replaces a previously verified selection', () => {
    const io = new MemoryIo(), first = initialize(io); const old = install(first, io);
    const reader = initialize(io), staged = stage(reader, io, B, 'two');
    io.files.delete('/data/staging/' + staged.id + '/metadata/weapon_meta.json');
    assert.throws(() => new Store('/data', io).prepare('stage', staged.id)); assert.equal(initialize(io).current().id, old.id);
  });
  await test('all publication write/rename fault positions recover old or complete new without mixed files', () => {
    for (const operation of ['rename:/data/snapshots/' + B + '-1791190000000-00000001', 'write:/data/active.previous.json.next',
      'rename:/data/active.previous.json', 'write:/data/active.json.next', 'rename:/data/active.json']) {
      for (const after of [false, true]) {
        const io = new MemoryIo(), initial = initialize(io), old = install(initial, io), reader = initialize(io), s = stage(reader, io, B, 'two');
        io.fail = operation; io.after = after;
        assert.throws(() => reader.publish(s.id, s.value, s.prepared, () => {})); io.fail = '';
        const selected = initialize(io).current(); assert.ok([old.id, s.id].includes(selected.id));
        assert.equal(selected.metadata.size, 17); assert.ok(io.files.has('/data/snapshots/' + old.id + '/complete.json'));
      }
    }
  });
  await test('bad current bytes or complete receipt fall back to verified previous', () => {
    for (const file of ['metadata/avatar_meta.json', 'complete.json']) {
      const io = new MemoryIo(), first = initialize(io), old = install(first, io), reader = initialize(io), newer = install(reader, io, B, 'two');
      io.files.set('/data/snapshots/' + newer.id + '/' + file, encode('corrupt'));
      assert.equal(initialize(io).current().id, old.id);
    }
  });
  await test('corrupt pointers, orphan directories and unknown legacy files cannot self-activate', () => {
    const io = new MemoryIo(), reader = initialize(io), orphan = stage(reader, io);
    io.rename('/data/staging/' + orphan.id, '/data/snapshots/' + orphan.id);
    io.files.set('/data/legacy.json', encode('legacy')); assert.equal(initialize(io).current(), undefined);
    io.files.set('/data/active.json', encode('{bad')); assert.equal(initialize(io).current(), undefined);
    assert.equal(io.decode(io.files.get('/data/legacy.json')), 'legacy');
  });
  await test('reset tombstone dominates an old backup even when the second reset write fails', () => {
    const io = new MemoryIo(), first = initialize(io), old = install(first, io), reader = initialize(io);
    io.fail = 'write:/data/active.previous.json.next'; assert.throws(() => reader.reset()); io.fail = '';
    assert.equal(initialize(io).current(), undefined); assert.equal(reader.current().id, old.id);
    assert.equal(reader.pendingState(), 'bundled');
    assert.ok(io.files.has('/data/snapshots/' + old.id + '/complete.json'));
  });
  await test('rollback is verified, leaves current readers pinned and reports future bundled resets distinctly', () => {
    const io = new MemoryIo(), first = initialize(io), old = install(first, io), writer = initialize(io); install(writer, io, B, 'two');
    const reader = initialize(io); assert.equal(reader.canRollback(), true);
    const result = new Store('/data', io).prepare('rollback', reader.rollbackId()); assert.equal(reader.rollback(result), true);
    assert.equal(reader.current().manifest.channelVersion, 'two'); assert.equal(initialize(io).current().id, old.id);
    reader.reset(); assert.equal(reader.pendingState(), 'bundled'); assert.equal(reader.pendingVersion(), '');
  });
  await test('stale and malformed worker results are never admitted', () => {
    const io = new MemoryIo(), first = initialize(io); install(first, io); const result = new Store('/data', io).prepare('selection');
    const altered = result.slice(); altered[1] = '/other'; assert.throws(() => new Store('/data', io).adoptSelection(altered, true));
    const writer = initialize(io); writer.reset(); assert.throws(() => new Store('/data', io).adoptSelection(result, true));
    const current = initialize(io), s = stage(current, io, B, 'two'); const bad = s.prepared.slice(); bad.pop();
    assert.throws(() => current.publish(s.id, s.value, bad, () => {})); assert.equal(initialize(io).current(), undefined);
  });
  await test('final publication fence can stop after full validation without replacing live pointer', () => {
    const io = new MemoryIo(), first = initialize(io), old = install(first, io), reader = initialize(io), s = stage(reader, io, B, 'two');
    let checks = 0; assert.throws(() => reader.publish(s.id, s.value, s.prepared, () => { if (++checks === 3) throw new Error('source changed'); }));
    assert.equal(initialize(io).current().id, old.id);
  });
  await test('production updater stages full v1, preserves legacy files and uses native URI conversion after restart', async () => {
    const env = environment(); const legacy = path.join(env.directory, 'gamedata/metadata/metadata/avatar_meta.json');
    fs.mkdirSync(path.dirname(legacy), { recursive: true }); fs.writeFileSync(legacy, 'unverified legacy'); env.prefs.set('gamedata_manifest_version', 'fake-old');
    const U = await env.updater(); assert.equal(U.localVersion(), ''); const progress = [];
    const result = await U.update(p => progress.push(p.done)); assert.equal(result.items.length, 18); assert.equal(progress.at(-1), 18);
    assert.equal(U.localVersion(), ''); assert.equal(U.pendingVersion(), 'one'); assert.equal(fs.readFileSync(legacy, 'utf8'), 'unverified legacy');
    const next = await env.updater(); assert.equal(next.localVersion(), 'one');
    assert.equal(next.readMetadata('avatar_meta.json'), next.readMetadata('metadata/avatar_meta.json'));
    assert.ok(next.readImage('icons/Test/sample.png').startsWith('file://bundle/')); assert.equal(env.uriCalls.length, 1);
    assert.equal(next.readImage('icons/Test/missing.png'), ''); assert.equal(next.isItemLocal({ type: 'icon', path: 'icons/Test/missing.png' }), false);
    await assert.rejects(next.ensureItem({ type: 'icon', path: 'icons/Test/missing.png' }), /完整/);
  });
  await test('default branch resolves again on each operation and never fetches moving-branch payloads', async () => {
    const env = environment(), U = await env.updater(); await U.update(); env.revision = B; env.version = 'two';
    await U.update(); assert.equal(U.pendingVersion(), 'two'); assert.equal((await env.updater()).localVersion(), 'two');
    assert.equal(env.requests.filter(url => url.startsWith('https://api.github.com/')).length, 2);
    assert.equal(env.requests.filter(url => url.startsWith(P.RAW_ROOT + 'main/')).length, 0);
  });
  await test('same-source published hashes reuse a verified cohort in bounded batches and keep independent rollback files', async () => {
    const env = environment(), U = await env.updater();
    const sample = raw.get('icons/Test/sample.png'), language = 'metadata/locale_en.json';
    const localized = title => encode(JSON.stringify({ schema: 1, locale: 'en',
      files: { 'Achievement.json': [{ Id: 1, Title: title }] } }));
    env.schema = 2;
    for (let i = 1; i <= 65; i++) env.files.set('icons/Test/copy_' + i + '.png', sample);
    env.files.set(language, localized('Alpha'));
    await U.update();
    const old = JSON.parse(pointerBytes(env)).current;
    assert.equal(U.localVersion(), '', 'a staged update does not replace the process pin');
    const folder = id => path.join(env.directory, 'gamedata/cohort-v1/snapshots', id);
    assert.equal(JSON.parse(fs.readFileSync(path.join(folder(old), 'complete.json'))).selectedSource, U.defaultManifestUrl());
    const start = env.requests.length, tasks = [], progress = [];
    env.workerHook = task => tasks.push(task.args);
    env.revision = B; env.version = 'two';
    env.files.set(language, localized('Bravo')); // Same size, different digest.
    env.files.set('icons/Test/new.png', sample); // Same bytes, different path.
    env.files = new Map([...env.files].reverse());
    const publications = [];
    const unsubscribe = U.subscribeUpdate(value=>publications.push(value));
    const result = await U.update(() => progress.push(U.updateStatus()));
    unsubscribe();
    const requests = env.requests.slice(start).filter(isItemUrl);
    assert.deepEqual(requests.sort(), [P.RAW_ROOT + B + '/icons/Test/new.png', P.RAW_ROOT + B + '/' + language]);
    assert.deepEqual(tasks.slice(0, 3).map(args => args[1]), ['usage', 'reuse', 'file']);
    assert.equal(tasks[0][2], JSON.parse(pointerBytes(env)).current, 'space check belongs to this update');
    assert.deepEqual(JSON.parse(tasks[1][3]).map(item => item.path), [rosterPath]);
    assert.equal(JSON.parse(tasks[2][3]).path, rosterPath, 'roster coverage still finishes before artwork');
    const batches = tasks.filter(args => args[1] === 'reuse');
    const checks = tasks.filter(args => args[1] === 'verifyIcons');
    assert.ok(batches.every(args => args[2] === old));
    assert.ok(checks.length >= 3 && checks.length < 10, 'one readback job per bounded group, not per image');
    assert.equal(checks.reduce((n, args) => n + JSON.parse(args[3]).length, 0), 66);
    for (const args of [...batches, ...checks]) {
      const batch = JSON.parse(args[3]);
      assert.ok(batch.length > 0 && batch.length <= P.REUSE_BATCH_COUNT);
      assert.ok(batch.length === 1 || batch.reduce((n, item) => n + item.size, 0) <= P.REUSE_BATCH_BYTES);
    }
    const next = JSON.parse(pointerBytes(env));
    assert.equal(next.previous, old); assert.ok(checks.every(args => args[2] === next.current));
    const published = JSON.parse(fs.readFileSync(path.join(folder(next.current), 'complete.json')));
    assert.deepEqual(published.items.map(item => item.path), [...env.files.keys()]);
    assert.ok(published.items.every(item => item.url === P.RAW_ROOT + B + '/' + item.path));
    assert.equal(result.items.length, env.files.size);
    assert.equal(progress.at(-1).done, env.files.size);
    assert.equal(progress.at(-1).bytes, [...env.files.values()].reduce((sum, bytes) => sum + bytes.length, 0));
    const status=U.updateStatus();
    assert.equal(status.reusedFiles,env.files.size-requests.length);
    assert.equal(status.reusedBytes,status.bytes-sample.length-localized('Bravo').length);
    assert.equal(publications.at(-1).reusedBytes,status.reusedBytes);
    assert.equal(publications.at(-1).reusedFiles,status.reusedFiles);
    assert.ok(publications.length<progress.length,'readback batches publish one UI snapshot for multiple files');
    assert.equal(new Set(progress.map(p=>p.done)).size,env.files.size+1,'explicit callbacks still see every completion');
    for(const p of publications) {
      assert.ok(p.reusedFiles<=p.done && p.reusedBytes<=p.bytes);
    }
    status.reusedFiles=-1;status.reusedBytes=-1;
    assert.ok(U.updateStatus().reusedFiles>0&&U.updateStatus().reusedBytes>0);
    for (let i = 1; i < progress.length; i++) {
      assert.ok(progress[i].activeFiles >= 0 && progress[i].activeFiles <= U.MAX_PARALLEL);
      assert.ok(progress[i].done >= progress[i - 1].done && progress[i].done <= progress[i].total);
    }
    for (const relative of [rosterPath, 'icons/Test/sample.png', language]) {
      const original = path.join(folder(old), relative), copy = path.join(folder(next.current), relative);
      assert.notEqual(fs.statSync(original).ino, fs.statSync(copy).ino, 'snapshots do not share writable inodes');
      assert.equal(sha(fs.readFileSync(copy)), sha(env.files.get(relative)));
    }
    const restarted = await env.updater();
    assert.equal(await restarted.readLanguageMetadata(language), Buffer.from(localized('Bravo')).toString());
    assert.equal(await restarted.rollback(), true);
    assert.equal(restarted.localVersion(), 'two');
    const rolledBack = await env.updater();
    assert.equal(rolledBack.localVersion(), 'one');
    assert.equal(await rolledBack.readLanguageMetadata(language), Buffer.from(localized('Alpha')).toString());
    console.log('HOST_COHORT_REUSE ' + JSON.stringify({ files: env.files.size, payloadRequests: requests.length,
      verifiedBytes: progress.at(-1).bytes, reusedFiles: progress.at(-1).reusedFiles, reusedBytes: progress.at(-1).reusedBytes,
      payloadBytes: sample.length + localized('Bravo').length, iconReadbackJobs: checks.length }));
  });
  await test('reuse requires the same selected source, new publisher digests and an active local receipt', async () => {
    const defaultUrl = P.RAW_ROOT + 'main/manifest-hutao.json';
    const forged = { ...manifest(A, 'forged', 2), selectedSource: defaultUrl };
    assert.equal(P.parse(JSON.stringify(forged), P.source(defaultUrl), A).selectedSource, undefined);
    for (const reason of ['source', 'noPublisherHash', 'legacyReceipt', 'reset']) {
      const env = environment(), initial = await env.updater();
      env.schema = 2;
      await initial.update();
      if (reason === 'legacyReceipt') {
        const id = JSON.parse(pointerBytes(env)).current;
        const file = path.join(env.directory, 'gamedata/cohort-v1/snapshots', id, 'complete.json');
        const value = JSON.parse(fs.readFileSync(file));
        delete value.selectedSource;
        fs.writeFileSync(file, JSON.stringify(value));
      }
      const U = await env.updater();
      assert.equal(U.localVersion(), 'one', reason);
      if (reason === 'source') U.setManifestUrl(P.RAW_ROOT + 'other/manifest-hutao.json');
      if (reason === 'noPublisherHash') env.schema = 1;
      if (reason === 'reset') U.clearAll();
      env.revision = B; env.version = 'two';
      const start = env.requests.length, jobs = [];
      env.workerHook = task => jobs.push(task.args[1]);
      await U.update();
      assert.equal(jobs.includes('reuse'), false, reason);
      assert.equal(env.requests.slice(start).filter(isItemUrl).length, env.files.size, reason);
      assert.equal((await env.updater()).localVersion(), 'two', reason);
    }
  });
  await test('corrupt, unreadable or incorrectly returned candidates refetch only affected paths', async () => {
    const env = environment(), U = await env.updater();
    const sample = raw.get('icons/Test/sample.png');
    env.schema = 2;
    const paths = ['corrupt', 'unreadable', 'short', 'intact'].map(name => 'icons/Test/' + name + '.png');
    for (const file of paths) env.files.set(file, sample);
    await U.update();
    const id = JSON.parse(pointerBytes(env)).current;
    const original = env.directory + '/gamedata/cohort-v1/snapshots/' + id + '/';
    const modified = Buffer.from(sample); modified[modified.length - 1] ^= 1;
    fs.writeFileSync(original + paths[0], modified);
    env.ioHook = (event, file) => { if (event === 'read' && file === original + paths[1]) throw Error('read failed'); };
    env.workerResultHook = (result, task) => {
      if (task.args[1] === 'reuse') {
        const index = JSON.parse(task.args[3]).findIndex(item => item.path === paths[2]);
        if (index >= 0) result[index] = new ArrayBuffer(1);
      }
      return result;
    };
    env.revision = B; env.version = 'two';
    const before = env.requests.length;
    await U.update();
    assert.deepEqual(env.requests.slice(before).filter(isItemUrl).sort(), paths.slice(0, 3).map(file => P.RAW_ROOT + B + '/' + file).sort());
    assert.deepEqual(fs.readFileSync(original + paths[0]), modified, 'the previous snapshot is never repaired in place');
    env.ioHook = null; env.workerResultHook = null;
    assert.equal((await env.updater()).localVersion(), 'two');
  });
  await test('a failed reuse reader falls back to HTTP, while bad staged readback cannot publish or fall back', async () => {
    const env = environment(), U = await env.updater();
    env.schema = 2; await U.update();
    const before = pointerBytes(env), first = env.requests.length;
    env.revision = B; env.version = 'two'; env.workerFailure = 'reuse'; env.failUrl = rosterPath;
    await assert.rejects(U.update(), /HTTP 500/);
    assert.deepEqual(env.requests.slice(first).filter(isItemUrl), [P.RAW_ROOT + B + '/' + rosterPath]);
    assert.deepEqual(pointerBytes(env), before);
    const late = env.late, writes = env.writeCalls.length;
    late.fn(...late.args);
    assert.equal(env.writeCalls.length, writes, 'late lookup is read only');
    env.workerFailure = ''; env.failUrl = '';
    const second = env.requests.length;
    env.workerResultHook = (result, task) => {
      if (task.args[1] === 'verifyIcons') result[2] = C + '-1-00000001';
      return result;
    };
    await assert.rejects(U.update(), /收据/);
    assert.equal(env.requests.slice(second).filter(isItemUrl).length, 0);
    assert.deepEqual(pointerBytes(env), before);
    assert.equal((await env.updater()).localVersion(), 'one');
  });
  await test('reusable artwork remains opt-in and cancelled reads hold writer admission without sending fallback requests', async () => {
    for (const phase of ['reuse', 'verifyIcons']) {
      const env = environment(), U = await env.updater();
      env.schema = 2; await U.update();
      const before = pointerBytes(env), first = env.requests.length, initialWrites = env.writeCalls.length;
      env.revision = B; env.version = 'two';
      await U.update(undefined, true);
      assert.equal(U.updateStatus().state, 'available');
      assert.equal(env.writeCalls.length, initialWrites);
      const gate = deferred();
      let waiting = false;
      env.workerBarrier = task => {
        if (task.args[1] === phase) { waiting = true; return gate.promise; }
      };
      const running = outcome(U.update());
      await until(() => waiting);
      const stop = U.cancelUpdate();
      assert.equal(U.updateStatus().settled, false);
      await assert.rejects(U.update(), /重复/);
      const writes = env.writeCalls.length;
      gate.resolve();
      assert.match((await running).error.message, /取消/);
      assert.equal((await stop).state, 'cancelled');
      assert.equal(U.updateStatus().activeFiles, 0);
      assert.equal(env.writeCalls.length, writes);
      assert.equal(env.requests.slice(first).filter(isItemUrl).length, 0);
      assert.deepEqual(pointerBytes(env), before);
    }
  });
  await test('compact automatic reuse after restart still checks free space and fences a restored source before fallback', async () => {
    const env = environment();
    env.files.delete('icons/Test/sample.png');
    env.schema = 2;
    await (await env.updater()).update();
    const U = await env.updater(), before = pointerBytes(env), start = env.requests.length;
    env.revision = B; env.version = 'two';
    env.free = 16 * 1024 ** 2 + P.MAX_MANIFEST_BYTES + 16 * 1024 + 128 * 1024;
    await assert.rejects(U.update(undefined, true), /空间不足/);
    assert.deepEqual(pointerBytes(env), before);
    env.free = 10 * 1024 ** 3;
    env.workerResultHook = (result, task) => {
      if (task.args[1] === 'reuse') {
        env.prefs.set('gamedata_manifest_url', P.RAW_ROOT + 'other/manifest-hutao.json');
        return [];
      }
      return result;
    };
    await assert.rejects(U.update(undefined, true), /数据源/);
    assert.deepEqual(pointerBytes(env), before);
    env.workerResultHook = null;
    env.prefs.delete('gamedata_manifest_url');
    await U.update(undefined, true);
    assert.equal(env.requests.slice(start).filter(isItemUrl).length, 0);
    assert.equal(U.updateStatus().done, P.METADATA.length);
    assert.equal(U.localVersion(), 'one');
    assert.equal(U.pendingVersion(), 'two');
    assert.equal((await env.updater()).localVersion(), 'two');
  });
  await test('explicit trusted commit source needs no branch lookup and still accepts v1 main URL hints', async () => {
    const env = environment(), U = await env.updater(); U.setManifestUrl(P.RAW_ROOT + A + '/manifest-hutao.json'); await U.update();
    assert.equal(env.requests.some(url => url.startsWith('https://api.github.com/')), false);
    assert.equal((await env.updater()).localVersion(), 'one');
  });
  await test('partial HTTP failure preserves disk/current version and whole cached metadata', async () => {
    const env = environment(), U = await env.updater(); await U.update(); const reader = await env.updater(), before = reader.readMetadata('avatar_meta.json');
    env.revision = B; env.version = 'two'; env.files.set('metadata/avatar_meta.json', Buffer.concat([raw.get('metadata/avatar_meta.json'), Buffer.from('\n')]));
    env.failUrl = 'metadata/weapon_meta.json'; await assert.rejects(reader.update(), /HTTP 500/);
    assert.equal(reader.readMetadata('avatar_meta.json'), before); assert.equal(reader.localVersion(), 'one');
    assert.equal((await env.updater()).localVersion(), 'one');
  });
  await test('malformed JSON and producer HTML masquerading as PNG fail before publication', async () => {
    for (const file of ['metadata/avatar_meta.json', 'icons/Test/sample.png']) {
      const env = environment(), U = await env.updater(); env.files.set(file, Buffer.from('<html>404</html>'));
      await assert.rejects(U.update()); assert.equal((await env.updater()).localVersion(), '');
    }
  });
  await test('short writes and fsync failures preserve the old cohort and never publish the failed one', async () => {
    for (const failure of ['short', 'fsync']) {
      const env = environment(), U = await env.updater(); await U.update(); env.revision = B; env.version = 'two';
      env.ioHook = (operation, file) => { if (file.includes('/staging/') && file.endsWith('/metadata/avatar_meta.json')) {
        if (failure === 'short' && operation === 'write') return 1;
        if (failure === 'fsync' && operation === 'fsync') throw new Error('sync failed');
      } };
      await assert.rejects(U.update()); env.ioHook = null; assert.equal((await env.updater()).localVersion(), 'one');
    }
  });
  await test('unused version cleanup requires confirmation, preserves process pins and keeps the rollback pair readable', async () => {
    const env = environment(), load = env.runtime(), U = load('GameDataUpdater').GameDataUpdater;
    const { StorageCleanupViewModel: Model } = load('../../viewmodel/StorageCleanupViewModel');
    const model = new Model();
    await U.initializeSnapshot(); await U.update();
    const first = JSON.parse(pointerBytes(env)).current;
    const readers = [await env.updater(), await env.updater()];
    for (const reader of readers) assert.equal(reader.localVersion(), 'one');
    env.revision = B; env.version = 'two'; await U.update();
    env.revision = C; env.version = 'three'; await U.update();
    const base = path.join(env.directory, 'gamedata/cohort-v1');
    const inactive = path.join(base, 'snapshots', first);
    const pointers = pointerBytes(env), pair = JSON.parse(pointers);
    const liveImage = path.join(inactive, 'icons/Test/sample.png');
    assert.equal(await model.inspect(true), 0); assert.equal(model.status, 'empty');
    env.endProcess(readers[0]);
    assert.equal(await model.inspect(true), 0);
    assert.ok(fs.existsSync(liveImage));
    env.endProcess(readers[1]);
    const token = await model.inspect(true);
    assert.ok(token > 0); assert.deepEqual(model.result.versions, ['one']);
    assert.equal(model.result.count, raw.size + 1);
    const bytes = [...raw.values()].reduce((n, value) => n + value.length, 0) +
      fs.statSync(path.join(inactive, 'complete.json')).size;
    assert.equal(model.result.bytes(), bytes);
    assert.equal(await model.decide(token, false), false); assert.ok(fs.existsSync(liveImage));
    const fresh = await model.inspect(true); assert.ok(fresh > token);
    assert.equal(await model.decide(token, true), false);
    assert.equal(await model.decide(fresh, true), true);
    assert.equal(await model.decide(fresh, true), false); assert.equal(model.result.bytes(), bytes);
    assert.equal(model.result.skipped, 0); assert.equal(model.result.count, raw.size + 1);
    assert.equal(fs.existsSync(inactive), false);
    assert.equal(fs.existsSync(path.join(base, 'staging', first, 'complete.json')), false);
    assert.deepEqual(pointerBytes(env), pointers);
    for (const id of [pair.current, pair.previous]) assert.ok(fs.existsSync(path.join(base, 'snapshots', id, 'complete.json')));
    const restarted = await env.updater(); assert.equal(restarted.localVersion(), 'three');
    assert.equal(await restarted.rollback(), true);
    assert.equal((await env.updater()).localVersion(), 'two');
    console.log('HOST_VERSION_CLEANUP', JSON.stringify({ files: model.result.count, bytes, readers: 2, retained: 2 }));
  });

  await test('a process keeps its initial version even after two publishes and a reset, including freshly acquired shared pins', async () => {
    const env = environment(), writer = await env.updater(); await writer.update();
    const load = env.runtime(), U = load('GameDataUpdater').GameDataUpdater;
    const { StorageCleanupService: Service } = load('../../service/StorageCleanupService');
    const service = new Service();
    await U.initializeSnapshot(); assert.equal(U.localVersion(), 'one');
    env.revision = B; env.version = 'two'; await U.update();
    env.revision = C; env.version = 'three'; await U.update();
    assert.equal((await service.inspect(true)).count, 0);
    U.clearAll();
    const plan = await service.inspect(true); assert.deepEqual(plan.versions.sort(), ['three', 'two']);
    const protect = new (load('HarmonySnapshotIo').HarmonySnapshotIo)(env.directory);
    const base = path.join(env.directory, 'gamedata/cohort-v1/snapshots');
    const newPin = fs.readdirSync(base).find(name => name.startsWith(B));
    const pin = protect.pin(newPin, false);
    const result = await service.confirm();
    assert.equal(result.count, raw.size + 1); assert.equal(result.skipped, raw.size + 1);
    assert.equal(fs.readdirSync(base).length, 2); assert.equal(U.localVersion(), 'one');
    assert.ok(fs.existsSync(path.join(base, newPin, 'complete.json')));
    protect.release(pin);
    assert.deepEqual((await service.inspect(true)).versions, ['two']);
    service.discard();
  });

  await test('unknown, altered, linked, or already staged versions stay outside the confirmed cleanup', async () => {
    const env = environment(), load = env.runtime(), U = load('GameDataUpdater').GameDataUpdater;
    const { StorageCleanupService: Service } = load('../../service/StorageCleanupService');
    await U.initializeSnapshot(); await U.update(); const id = JSON.parse(pointerBytes(env)).current;
    const base = path.join(env.directory, 'gamedata/cohort-v1');
    const folder = path.join(base, 'snapshots', id), icon = path.join(folder, 'icons/Test/sample.png');
    const service = new Service();
    U.clearAll();
    const extra = path.join(folder, 'keep.txt');
    fs.writeFileSync(extra, 'unrecognized');
    assert.equal((await service.inspect(true)).count, 0);
    assert.equal(fs.readFileSync(extra, 'utf8'), 'unrecognized');
    fs.renameSync(extra, path.join(env.directory, 'keep.txt'));
    const link = path.join(folder, 'unexpected');
    if (linkDirectory(env.directory, link)) {
      assert.equal((await service.inspect(true)).count, 0);
      fs.renameSync(link, path.join(env.directory, 'unrelated-link'));
    }
    assert.ok((await service.inspect(true)).count > 0);
    const original = fs.readFileSync(icon);
    fs.renameSync(icon, path.join(env.directory, 'original.png')); fs.writeFileSync(icon, original);
    const changed = await service.confirm();
    assert.equal(changed.count, 0, 'same bytes with a new file identity are not the reviewed object');
    assert.ok(fs.existsSync(icon)); assert.ok(changed.skipped > 0);
    fs.writeFileSync(icon, Buffer.alloc(original.length, 2));
    assert.equal((await service.inspect(true)).count, 0);
    fs.writeFileSync(icon, original);
    assert.ok((await service.inspect(true)).count > 0);
    const collision = path.join(base, 'staging', id);
    fs.mkdirSync(collision, { recursive: true }); fs.writeFileSync(path.join(collision, 'mine.txt'), 'retain');
    assert.equal((await service.confirm()).count, 0);
    assert.equal((await service.inspect(true)).count, 0);
    assert.ok(fs.existsSync(icon));
    assert.equal(fs.readFileSync(path.join(collision, 'mine.txt'), 'utf8'), 'retain');
  });

  await test('stale selections, uncommitted pointers and stale worker results cannot retire a snapshot', async () => {
    const env = environment(), load = env.runtime(), U = load('GameDataUpdater').GameDataUpdater;
    const { StorageCleanupService: Service } = load('../../service/StorageCleanupService');
    const service = new Service(); await U.initializeSnapshot(); await U.update();
    const id = JSON.parse(pointerBytes(env)).current, base = path.join(env.directory, 'gamedata/cohort-v1');
    const keep = path.join(base, 'snapshots', id, 'complete.json');
    U.clearAll(); assert.ok((await service.inspect(true)).count > 0);
    const next = path.join(base, 'active.json.next');
    fs.writeFileSync(next, '{}');
    assert.equal((await service.confirm()).count, 0); assert.ok(fs.existsSync(keep));
    await assert.rejects(service.inspect(true)); fs.renameSync(next, path.join(env.directory, 'old-next'));
    assert.ok((await service.inspect(true)).count > 0);
    env.workerResultHook = (records, task) => {
      if (task.args[1] === 'retiredFiles') records[8] = 'metadata/other.json';
      return records;
    };
    assert.equal((await service.confirm()).count, 0); assert.ok(fs.existsSync(keep));
    env.workerResultHook = null;
    const gate = deferred(); let waiting = false;
    env.workerBarrier = task => {
      if (task.args[1] === 'retired') { waiting = true; return gate.promise; }
    };
    const scan = outcome(service.inspect(true)); await until(() => waiting);
    service.discard(); gate.resolve(); assert.ok((await scan).error);
    assert.equal(env.cancelCalls, 1); await assert.rejects(service.confirm()); assert.ok(fs.existsSync(keep));
    env.workerBarrier = null; assert.ok((await service.inspect(true)).count > 0);
    const other = await env.updater(); env.revision = B; env.version = 'two'; await other.update();
    await assert.rejects(service.confirm()); assert.ok(fs.existsSync(keep)); assert.equal(other.pendingVersion(), 'two');
    await assert.rejects(service.inspect(true));
  });

  await test('interrupted cleanup stays in staging for a new review, and only the reviewed files can be removed', async () => {
    const env = environment(), load = env.runtime(), U = load('GameDataUpdater').GameDataUpdater;
    const { StorageCleanupService: Service } = load('../../service/StorageCleanupService');
    const service = new Service(); await U.initializeSnapshot(); await U.update();
    const id = JSON.parse(pointerBytes(env)).current; U.clearAll();
    const base = path.join(env.directory, 'gamedata/cohort-v1');
    const stage = path.join(base, 'staging', id);
    const approved = await service.inspect(true);
    let removed = 0;
    env.beforeUnlink = file => {
      assert.ok(file.startsWith(stage.replaceAll('\\', '/') + '/'));
      if (++removed === 2) service.discard();
    };
    const done = await service.confirm();
    assert.equal(done.count, 2); assert.equal(removed, 2);
    assert.equal(fs.existsSync(path.join(base, 'snapshots', id)), false);
    assert.ok(fs.existsSync(path.join(stage, 'complete.json')));
    env.beforeUnlink = null;
    const unlisted = path.join(stage, 'keep.txt'); fs.writeFileSync(unlisted, 'keep');
    const next = await service.inspect();
    assert.equal(next.count, approved.count - 2);
    assert.equal((await service.confirm()).count, next.count);
    assert.equal(fs.readFileSync(unlisted, 'utf8'), 'keep');
    assert.equal(fs.existsSync(path.join(stage, 'complete.json')), false);
  });

  await test('workspace usage is read-only in the verification worker and is not scanned for unchanged revisions', async () => {
    const env = environment(), U = await env.updater(), modes = [];
    const folder = path.join(env.directory, 'gamedata/cohort-v1/staging/kept');
    fs.mkdirSync(folder, { recursive: true });
    for (let i = 0; i < 129; i++) fs.writeFileSync(path.join(folder, i + '.bin'), Buffer.alloc(17));
    let reported = -1;
    env.workerResultHook = (result, task) => {
      if (task.args[1] === 'usage') { modes.push(task.args[1]); reported = Number(result[3]); }
      return result;
    };
    env.scanHook = (_path, mode) => assert.equal(mode, 'usage', 'directory traversal belongs to TaskPool');
    await U.update();
    assert.deepEqual(modes, ['usage']); assert.equal(reported, 129 * 17);
    await U.update(); assert.deepEqual(modes, ['usage']);
    assert.equal(fs.readdirSync(folder).length, 129);
  });
  await test('cancelling a space scan stops admission before staging and holds the writer lock through settlement', async () => {
    for (const canCancel of [true, false]) {
      const env = environment(), U = await env.updater(), other = await env.updater(), gate = deferred();
      env.cancelThrows = !canCancel;
      let waiting = false;
      env.workerBarrier = task => {
        if (task.args[1] === 'usage') { waiting = true; return gate.promise; }
      };
      const running = outcome(U.update()); await until(() => waiting);
      const id = U.updateStatus().id, cancel = U.cancelUpdate(id);
      assert.equal(U.updateStatus().state, 'cancelling'); assert.equal(env.cancelCalls, 1);
      await assert.rejects(other.update(), /另一任务/);
      env.workerBarrier = null; gate.resolve();
      assert.match((await running).error.message, /取消/);
      assert.equal((await cancel).state, 'cancelled');
      assert.equal(env.requests.filter(isItemUrl).length, 0);
      assert.equal(fs.existsSync(path.join(env.directory, 'gamedata/cohort-v1/staging')), false);
      assert.equal(pointerBytes(env), undefined);
      await other.update(); assert.equal(other.updateStatus().state, 'completed');
    }
  });
  await test('a read-only space scan rejects a late, malformed or unbound receipt without touching staged files', async () => {
    const env = environment(), U = await env.updater();
    for (const fault of ['root', 'id', 'mode', 'negative', 'whitespace', 'unsafe', 'missing', 'wrongType']) {
      env.workerResultHook = (result, task) => {
        if (task.args[1] !== 'usage') return result;
        if (fault === 'root') result[1] += '-other';
        if (fault === 'id') result[2] += '0';
        if (fault === 'mode') result[0] = 'stage';
        if (fault === 'negative') result[3] = '-1';
        if (fault === 'whitespace') result[3] = ' ';
        if (fault === 'unsafe') result[3] = '9007199254740992';
        if (fault === 'missing') result.pop();
        if (fault === 'wrongType') result[3] = 0;
        return result;
      };
      await assert.rejects(U.update(), /扫描收据/);
    }
    env.workerResultHook = null; env.workerFailure = 'usage';
    await assert.rejects(U.update(), /timed out/); const late = env.late;
    assert.equal(env.requests.filter(isItemUrl).length, 0);
    assert.equal(env.writeCalls.length, 0); assert.equal(pointerBytes(env), undefined);
    env.workerFailure = ''; await U.update();
    const pointer = pointerBytes(env), writes = env.writeCalls.length;
    late.fn(...late.args);
    assert.deepEqual(pointerBytes(env), pointer); assert.equal(env.writeCalls.length, writes);
  });
  await test('low free space and retained abandoned staging count against admission without deletion', async () => {
    const env = environment(), U = await env.updater(); env.free = 1; await assert.rejects(U.update(), /空间不足/);
    assert.equal(env.requests.filter(url => url.includes('/metadata/')).length, 0);
    env.free = 10 * 1024 ** 3;
    const large = path.join(env.directory, 'gamedata/cohort-v1/staging/retained.bin'); fs.mkdirSync(path.dirname(large), { recursive: true });
    const fd = fs.openSync(large, 'w'); fs.ftruncateSync(fd, 3 * P.MAX_SNAPSHOT_BYTES); fs.closeSync(fd);
    await assert.rejects(U.update(), /空间不足/); assert.equal(fs.statSync(large).size, 3 * P.MAX_SNAPSHOT_BYTES);
  });
  await test('duplicate update, source/reset reentrancy and another runtime writer are fenced', async () => {
    const env = environment(), U = await env.updater(), other = await env.updater();
    let release; env.requestGate = new Promise(resolve => { release = resolve; }); const running = U.update();
    while (env.requests.length === 0) await new Promise(resolve => setTimeout(resolve, 1));
    await assert.rejects(U.update(), /重复/); assert.throws(() => U.clearAll(), /正在更新/); assert.throws(() => U.setManifestUrl(P.RAW_ROOT + B + '/manifest-hutao.json'), /正在更新/);
    await assert.rejects(other.update(), /另一任务/); env.requestGate = null; release(); await running;
    env.revision = B; env.version = 'two'; let checked = false;
    const callbackErrors = [];
    await U.update(() => { if (!checked) {
      checked = true;
      for (const action of [() => U.clearAll(), () => U.setManifestUrl(P.RAW_ROOT + 'main/manifest-hutao.json')]) {
        try { action(); callbackErrors.push(undefined); } catch (error) { callbackErrors.push(error); }
      }
    } });
    assert.equal(checked, true); assert.equal(callbackErrors.length, 2);
    for (const error of callbackErrors) assert.match(error?.message ?? '', /正在更新/);
  });
  await test('startup worker failure pins bundled data and disallows mutation rather than adopting late results', async () => {
    const env = environment(); env.workerFailure = 'selection'; const U = await env.updater(), late = env.late;
    assert.equal(U.localVersion(), ''); assert.equal(U.snapshotState(), 'unavailable');
    await assert.rejects(U.update(), /重启/); assert.throws(() => U.clearAll(), /重启/);
    env.workerFailure = ''; late.fn(...late.args); assert.equal(U.localVersion(), '');
    assert.equal((await env.updater()).snapshotState(), 'bundled');
  });
  await test('final-worker timeout leaves inert staging; a later read-only worker cannot publish over a new update', async () => {
    const env = environment(), U = await env.updater(); env.workerFailure = 'stage'; await assert.rejects(U.update(), /timed out/);
    const late = env.late; assert.equal(U.localVersion(), ''); env.workerFailure = ''; env.revision = B; env.version = 'two';
    await U.update(); const active = fs.readFileSync(path.join(env.directory, 'gamedata/cohort-v1/active.json'));
    late.fn(...late.args); assert.deepEqual(fs.readFileSync(path.join(env.directory, 'gamedata/cohort-v1/active.json')), active);
    assert.equal((await env.updater()).localVersion(), 'two');
  });
  await test('a source change through restored preferences or before final commit fences publication', async () => {
    for (const when of ['download', 'validated']) {
      const env = environment(), U = await env.updater();
      const change = () => env.prefs.set('gamedata_manifest_url', P.RAW_ROOT + B + '/manifest-hutao.json');
      if (when === 'download') env.requestHook = url => { if (url.endsWith('/metadata/avatar_meta.json')) change(); };
      else env.workerResultHook = (result, task) => { if (task.args[1] === 'stage') change(); return result; };
      await assert.rejects(U.update(), /数据源/); assert.equal((await env.updater()).localVersion(), '');
    }
  });
  await test('symlink pointer temporary files and staging ancestors never clobber unrelated sandbox bytes', async () => {
    const env = environment(), U = await env.updater(); const outside = path.join(env.directory, 'keep.txt'); fs.writeFileSync(outside, 'keep');
    if (hasFileSymlinks) {
      const next = path.join(env.directory, 'gamedata/cohort-v1/active.json.next');
      env.workerResultHook = (result, task) => { if (task.args[1] === 'stage') fs.symlinkSync(outside, next, 'file'); return result; };
      await assert.rejects(U.update()); assert.equal(fs.readFileSync(outside, 'utf8'), 'keep'); assert.equal(U.localVersion(), '');
      fs.unlinkSync(next); env.workerResultHook = null;
    }
    const staging = path.join(env.directory, 'gamedata/cohort-v1/staging');
    // The rejected update above creates this staging directory; when the host forbade file
    // symlinks that update was skipped, so materialize the same shape explicitly.
    fs.mkdirSync(staging, { recursive: true });
    fs.renameSync(staging, staging + '-retained');
    assert.ok(linkDirectory(env.directory, staging), 'directory junction/symlink must be creatable');
    await assert.rejects(U.update(), /不安全/); assert.equal(fs.readFileSync(outside, 'utf8'), 'keep');
  });
  await test('reset and rollback are next-launch choices and all existing files remain present', async () => {
    const env = environment(), U = await env.updater(); await U.update(); env.revision = B; env.version = 'two'; await U.update();
    const reader = await env.updater(); assert.equal(reader.canRollback(), true); assert.equal(await reader.rollback(), true);
    assert.equal(reader.localVersion(), 'two'); assert.equal((await env.updater()).localVersion(), 'one');
    reader.clearAll(); assert.equal(reader.pendingState(), 'bundled'); assert.equal(reader.localVersion(), 'two');
    assert.equal((await env.updater()).localVersion(), '');
    assert.equal(fs.readdirSync(path.join(env.directory, 'gamedata/cohort-v1/snapshots')).length, 2);
  });
  await test('selection receipts reject a different runtime commit and stale confirmations after reconfiguration',async()=>{
    const env=environment(),first=await env.updater(),other=await env.updater();
    await first.update();
    const stale=first.selectionReview();
    env.revision=B;env.version='two';await other.update();
    const selected=pointerBytes(env);
    assert.throws(()=>first.clearAll(stale),/重新确认/);
    await assert.rejects(first.rollback(stale),/重新确认/);
    assert.deepEqual(pointerBytes(env),selected,'neither stale approval may rewrite the new pointers');
    const present=first.selectionReview();
    const events=[];const release=first.subscribeUpdate(state=>events.push(state));
    const oldId=first.updateStatus().id;
    first.setManifestUrl(P.RAW_ROOT+'branch/manifest-hutao.json');
    const changed=events.at(-1);
    assert.ok(changed.settled&&changed.id>oldId);
    assert.equal(changed.done+changed.total+changed.reusedBytes+changed.reusedFiles,0);
    assert.equal(first.idleAt(oldId),false);
    assert.throws(()=>first.clearAll(present),/重新确认/);
    assert.equal(await first.rollback(first.selectionReview()),true);
    assert.equal(first.pendingVersion(),'one');
    const rolled=events.at(-1);assert.ok(rolled.id>changed.id);assert.equal(rolled.state,'pending');
    first.clearAll(first.selectionReview());
    assert.ok(events.at(-1).id>rolled.id);
    assert.equal(first.pendingState(),'none','both process and next launch now use bundled data');
    release();
  });
  await test('an error closing the rollback writer never leaves the updater permanently busy',async()=>{
    const env=environment(),U=await env.updater();await U.update();
    env.revision=B;env.version='two';await U.update();
    const review=U.selectionReview(),oldId=U.updateStatus().id;
    env.closeWriterError=true;
    await assert.rejects(U.rollback(review),/writer close fault/);
    env.closeWriterError=false;
    assert.ok(U.updateStatus().id>oldId,'the pointer was published even though its writer reported a close error');
    assert.equal(U.idleAt(U.updateStatus().id),true);
    assert.equal((await env.updater()).localVersion(),'one');
    assert.equal(await U.rollback(U.selectionReview()),true);
    assert.equal((await env.updater()).localVersion(),'two');
  });
  await test('GameDataService coalesces startup, preserves raw fallback and rejects unsafe metadata names', async () => {
    const env = environment(), load = env.runtime();
    const service = load('../../service/GameDataService').GameDataService;
    const a = service.initializeSnapshot(), b = service.initializeSnapshot(); assert.equal(a, b); await a;
    assert.equal(await service.readMetadataFile('avatar_meta.json'), raw.get('metadata/avatar_meta.json').toString());
    await assert.rejects(service.readMetadataFile('../other.json'), /未知|不安全/);
    assert.equal(service.getInstance().remoteVersion(), '');
  });
  await test('automatic compact metadata updates coalesce startup triggers and honor successful checks', async () => {
    const env = environment(); env.files.delete('icons/Test/sample.png');
    const factory = () => env.runtime()('../../service/GameDataService').GameDataService.getInstance();
    const first = factory();
    const results = await Promise.all([first.autoCheckAndUpdate(), first.autoCheckAndUpdate()]);
    assert.deepEqual(results.sort(), [false,true]);
    assert.equal(env.requests.filter(url => url.endsWith('manifest-hutao.json')).length, 1);
    assert.equal(env.requests.filter(url => url.startsWith('https://api.github.com/')).length, 1);
    assert.equal(first.remoteVersion(), '');
    assert.equal(first.pendingVersion(), 'one');
    const before = env.requests.length;
    assert.ok(env.lastCheck > 0);
    assert.equal(await factory().autoCheckAndUpdate(), false);
    assert.equal(env.requests.length,before);
    env.lastCheck = Date.now() - 86400001;
    const next = factory();
    assert.equal(await next.autoCheckAndUpdate(),false);
    assert.equal(next.remoteVersion(),'one');
    assert.equal(env.requests.length,before+2,'unchanged revision needs only a branch lookup and manifest');
    assert.ok(env.lastCheck > Date.now() - 60000);
  });
  await test('legacy artwork is opt-in: cold start reads exactly the branch and manifest, manual requests still verify every item',async()=>{
    const env=environment(),load=env.runtime(),facade=load('../../service/GameDataService').GameDataService;
    env.files = new Map([...raw].reverse()); // An image is first in the publisher's order.
    const svc=facade.getInstance();
    assert.equal(await svc.autoCheckAndUpdate(),false);
    assert.equal(facade.updateStatus().state,'available');
    assert.equal(facade.updateStatus().automatic,true);assert.equal(facade.updateStatus().total,raw.size);
    assert.equal(facade.updateStatus().done,0);assert.equal(env.requests.length,2);
    assert.equal(env.requests.filter(isItemUrl).length,0);
    assert.equal(env.writeCalls.some(p=>p.includes('/staging/')),false);
    assert.ok(env.lastCheck>0);assert.equal(svc.pendingState(),'none');
    await svc.updateAll();
    assert.equal(facade.updateStatus().state,'completed');assert.equal(facade.updateStatus().automatic,false);
    assert.equal(env.requests.filter(isItemUrl).length,raw.size);assert.equal(svc.pendingState(),'remote');
    const payloads = env.requests.filter(isItemUrl);
    assert.equal(payloads[0], P.RAW_ROOT + A + '/' + rosterPath);
    assert.equal(new Set(payloads).size, raw.size);
    assert.equal(env.writeCalls.filter(file => file.endsWith('/' + rosterPath)).length, 1);
    const saved = JSON.parse(pointerBytes(env)).current;
    const receipt = JSON.parse(fs.readFileSync(path.join(env.directory, 'gamedata/cohort-v1/snapshots', saved, 'complete.json')));
    assert.deepEqual(receipt.items.map(item => item.path), [...env.files.keys()]);
    assert.equal(receipt.items.find(item => item.path === rosterPath).sha256, sha(raw.get(rosterPath)));
    const large=parsed(A,'two',2);
    large.items=large.items.filter(i=>i.type==='text');
    assert.equal(P.needsManualDownload(large),false);
    large.items.push({type:'text',size:0,path:'metadata/locale_en.json'});
    assert.equal(P.needsManualDownload(large),true);
    large.items.at(-1).size=16*1024*1024;
    assert.equal(P.needsManualDownload(large),true);
  });
  await test('reject incoming older rosters without dropping an existing snapshot or assuming traveler skill IDs',async()=>{
    const env=environment(),U=await env.updater();
    await U.update();const before=pointerBytes(env);
    const key='metadata/avatar_meta.json',data=JSON.parse(raw.get(key).toString());
    P.validateAvatarCoverage(JSON.stringify(data));
    for (let i = 0; i < 8; i++) env.files.set('icons/Test/before_' + i + '.png', raw.get('icons/Test/sample.png'));
    env.files = new Map([...env.files].reverse());
    for (const [id, revision, schema] of [[10000007, B, 1], [10000136, C, 2]]) {
      const stale=data.filter(a=>a.id!==id);env.revision=revision;env.schema=schema;
      env.files.set(key,Buffer.from(JSON.stringify(stale)));
      const start = env.requests.length;
      await assert.rejects(U.update(),/资源包缺少/);
      assert.deepEqual(env.requests.slice(start).filter(isItemUrl), [P.RAW_ROOT + revision + '/' + key]);
      assert.equal(U.updateStatus().state, 'failed'); assert.equal(U.updateStatus().activeFiles, 0);
      assert.equal(U.updateStatus().done, 0); assert.equal(U.updateStatus().bytes, 0);
      assert.deepEqual(pointerBytes(env),before);
    }
    assert.equal((await env.updater()).localVersion(), 'one');
  });
  await test('verified missing roles suppress only matching offers across restarts, and manual retry still verifies', async () => {
    const env = environment(), U = await env.updater();
    env.files.set(rosterPath, encode('[{"id":10000005},{"id":10000007}]'));
    await assert.rejects(U.update(), /资源包缺少/);
    const load = env.runtime(), api = load('../../service/GameDataService').GameDataService;
    const service = api.getInstance(), next = load('GameDataUpdater').GameDataUpdater;
    const start = env.requests.length, writes = env.writeCalls.length;
    assert.equal(await service.autoCheckAndUpdate(), false);
    assert.equal(api.updateStatus().state, 'incompatible');
    assert.equal(api.updateStatus().done, 0); assert.equal(api.updateStatus().settled, true);
    assert.equal(api.isIncompatibleError(api.updateStatus().error), true);
    assert.equal(env.requests.length, start + 2); assert.ok(env.lastCheck > 0);
    await assert.rejects(service.checkUpdateAvailable(), error => api.isIncompatibleError(error.message));
    assert.equal(env.requests.slice(start).filter(isItemUrl).length, 0);
    assert.equal(env.writeCalls.length, writes); assert.equal(pointerBytes(env), undefined);
    const changed = env.runtime();
    changed('../../model/AvatarSkillReference').AvatarSkillCatalog.profiles.shift();
    assert.equal(await changed('../../service/GameDataService').GameDataService.getInstance().checkUpdateAvailable(), true,
      'a retired role requirement cannot keep suppressing the offer');
    await assert.rejects(service.updateAll(), error => api.isIncompatibleError(error.message));
    assert.equal(api.updateStatus().state, 'failed');
    assert.deepEqual(env.requests.slice(start).filter(isItemUrl), [P.RAW_ROOT + A + '/' + rosterPath]);
    next.setManifestUrl(P.RAW_ROOT + A + '/manifest-hutao.json');
    assert.equal(await service.checkUpdateAvailable(), true, 'a different source remains unclassified');
    next.setManifestUrl(next.defaultManifestUrl());
    env.schema = 2;
    assert.equal(await service.checkUpdateAvailable(), true, 'a changed file descriptor must be checked again');
    env.schema = 1; env.revision = B; env.files.set(rosterPath, raw.get(rosterPath));
    assert.equal(await service.checkUpdateAvailable(), true, 'the same channel version at a new commit can be compatible');
    await service.updateAll();
    assert.equal(await service.checkUpdateAvailable(), false);
    assert.equal((await env.updater()).localVersion(), 'one');
  });
  await test('digest failures and corrupted validation receipts never classify or publish an update', async () => {
    for (const fault of ['sha256', 'stale receipt', 'bad id', 'bad json']) {
      const env = environment(), U = await env.updater(); env.schema = 2;
      env.files.set(rosterPath, encode(fault === 'bad json' ? '{' : '[{"id":10000005}]'));
      if (fault === 'sha256') {
        env.requestHook = url => { if (url.endsWith('/' + rosterPath)) env.files.set(rosterPath, encode('[{"id":10000007}]')); };
      }
      env.workerResultHook = (result, task) => {
        if (isRosterTask(task) && fault === 'stale receipt') result[2] = B + '-1-00000001';
        if (isRosterTask(task) && fault === 'bad id') result[6] = '99';
        return result;
      };
      await assert.rejects(U.update(), /校验失败|收据/);
      assert.deepEqual(env.requests.filter(isItemUrl), [P.RAW_ROOT + A + '/' + rosterPath]);
      assert.equal(env.prefs.size, 0); assert.equal(pointerBytes(env), undefined);
      assert.equal(U.knownIncompatible(await U.fetchManifest()), false);
    }
  });
  await test('failure to store or read coverage hints cannot bypass validation or hide an unclassified offer', async () => {
    const env = environment(), U = await env.updater();
    env.files.set(rosterPath, encode('[{"id":10000005}]'));
    const prefs = env.prefs;
    env.prefs = { get: () => undefined, set: () => { throw new Error('write failed'); } };
    await assert.rejects(U.update(), /资源包缺少/);
    env.prefs = prefs;
    assert.equal(U.knownIncompatible(await U.fetchManifest()), false);
    await assert.rejects(U.update(), /资源包缺少/);
    const candidate = await U.fetchManifest();
    assert.equal(U.knownIncompatible(candidate), true);
    env.prefs = { get: key => { if (key !== 'gamedata_manifest_url') throw new Error('read failed'); } };
    assert.equal(U.knownIncompatible(candidate), false);
    assert.equal(env.requests.filter(isParallelItem).length, 0); assert.equal(pointerBytes(env), undefined);
  });
  await test('only transport failures can retry the small manifest through Contents at the exact resolved commit',async()=>{
    for(const code of [2300006,2300007,2300028]){
      const env=environment(),api=env.runtime()('../../service/GameDataService').GameDataService;
      env.requestHook=url=>{if(url.endsWith('/manifest-hutao.json'))throw Object.assign(Error('transport'),{code});};
      env.observeOptions=(_url,options)=>{assert.equal(options.connectTimeout,4500);assert.equal(options.readTimeout,10000);};
      await api.getInstance().autoCheckAndUpdate();
      assert.equal(api.updateStatus().state,'available');assert.equal(env.requests.length,3);
      assert.equal(env.requests.filter(url=>url.includes('/commits?')).length,1);
      assert.ok(env.requests.at(-1).endsWith('?ref='+A));assert.equal(env.activeHTTP,0);
    }
    const env=environment(),U=await env.updater();
    env.requestHook=url=>{if(url.endsWith('/manifest-hutao.json'))throw Object.assign(Error('untrusted'),{code:2300060});};
    await assert.rejects(U.fetchManifest(),/untrusted/);assert.equal(env.requests.length,2);
    env.requestHook=url=>{if(url.endsWith('/manifest-hutao.json'))throw Object.assign(Error('transport'),{code:2300028});};
    env.fallbackBytes=encode('{"items":[]}');
    await assert.rejects(U.fetchManifest());assert.equal(env.requests.length,5);assert.equal(env.activeHTTP,0);
    env.requestHook=url=>{
      if(!url.endsWith('/manifest-hutao.json'))return;
      U.cancelUpdate();throw Object.assign(Error('late timeout'),{code:2300028});
    };
    const count=env.requests.length;
    await assert.rejects(U.update(),/取消/);
    assert.equal(env.requests.length,count+2,'cancel cannot start another request');
    assert.equal(env.activeHTTP,0);assert.equal(pointerBytes(env),undefined);
  });
  await test('a failed automatic check stays retryable, and only explicit retry can publish the next snapshot',async()=>{
    const env=environment(), load=env.runtime();
    const facade=load('../../service/GameDataService').GameDataService, svc=facade.getInstance();
    env.failUrl='manifest-hutao.json';
    assert.equal(await svc.autoCheckAndUpdate(),false);
    assert.equal(facade.updateStatus().state,'failed');
    assert.equal(env.lastCheck,undefined);
    assert.equal(svc.pendingState(),'none');
    const before=env.requests.length;
    env.failUrl='';
    assert.equal(await svc.autoCheckAndUpdate(),false,'no automatic retry loop in the same process');
    assert.equal(env.requests.length,before);
    assert.equal(await svc.updateAll(),'one');
    assert.equal(facade.updateStatus().state,'completed');
    assert.equal(svc.pendingState(),'remote');
    assert.equal(svc.remoteVersion(),'');
  });
  await test('manual reset takes precedence over the deferred automatic check',async()=>{
    const env=environment(), updater=await env.updater();
    await updater.update();
    const facade=env.runtime()('../../service/GameDataService').GameDataService;
    await facade.initializeSnapshot();
    facade.clearRemote();
    const before=env.requests.length;
    env.lastCheck=0;
    assert.equal(await facade.getInstance().autoCheckAndUpdate(),false);
    assert.equal(facade.getInstance().pendingState(),'bundled');
    assert.equal(env.requests.length,before);
  });
  await test('optional metadata loads through GameDataService with the bundled or an older remote snapshot', async () => {
    const env = environment();
    const names = ['avatar_associations.json', 'BeyondItem.json', 'Chapter.json', 'HardChallengeSchedule.json',
      'ProfilePicture.json', 'avatar_skill_en.json'];
    const optional = names.map(name => fs.readFileSync(path.join(root, 'entry/src/main/resources/rawfile/metadata', name), 'utf8'));
    const bundled = env.runtime()('../../service/GameDataService').GameDataService;
    for (let index = 0; index < names.length; index++) {
      assert.equal(await bundled.readMetadataFile(names[index]), optional[index]);
    }
    assert.deepEqual(Array.from(await bundled.readLanguageFiles('avatar_skill_en.json')),[optional.at(-1)],
      'the plain source tree still supplies skill parameters without packed variants');
    const updater = await env.updater();
    await updater.update(); // The existing manifest contains only its required files.
    const remote = env.runtime()('../../service/GameDataService').GameDataService;
    await remote.initializeSnapshot();
    assert.equal(remote.getInstance().remoteVersion(), 'one');
    for (let index = 0; index < names.length; index++) {
      assert.equal(await remote.readMetadataFile(names[index]), optional[index]);
    }
    const withOptional = new Map(raw);
    names.forEach((name, index) => withOptional.set('metadata/' + name, Buffer.from(optional[index])));
    assert.equal(parsed(A, 'with-optional', 2, withOptional).items.length, raw.size + names.length);
    assert.ok(!P.METADATA.includes('Chapter.json'));
    const metadata = new Map([...withOptional].map(([name, bytes]) => [name, bytes.toString()]));
    P.validateModels(metadata);
    const [chapter] = JSON.parse(metadata.get('metadata/Chapter.json'));
    metadata.set('metadata/Chapter.json', JSON.stringify([chapter, chapter]));
    assert.throws(() => P.validateModels(metadata), /ID 重复/);
  });
  await test('avatar skill catalogs are optional, verified on demand, and reject mismatched locale or level rows', async () => {
    const env = environment(), updater = await env.updater(), name = 'avatar_skill_en.json', relative = `metadata/${name}`;
    const bundled = fs.readFileSync(path.join(root, 'entry/src/main/resources/rawfile', relative), 'utf8');
    const document = JSON.parse(bundled);
    document.avatars = { 10000136: document.avatars[10000136] };
    document.avatars[10000136][0].name = 'Verified update';
    const published = JSON.stringify(document);
    env.files.set(relative, encode(published));
    for (const locale of ['zh-Hans', 'zh-Hant', 'en', 'de', 'es', 'fr', 'id', 'it', 'ja', 'ko', 'pt', 'ru', 'th', 'tr', 'vi']) {
      const item = `metadata/avatar_skill_${locale}.json`;
      P.validatePath(item, ItemType.Text);
      assert.equal(P.maxFileBytes(item), P.MAX_FILE_BYTES);
    }
    for (const invalid of ['metadata/avatar_skill_EN.json', 'metadata/avatar_skill_xx.json', 'metadata/nested/avatar_skill_en.json']) {
      assert.throws(() => P.validatePath(invalid, ItemType.Text));
    }
    env.workerResultHook = (result, task) => {
      if (task.args[1] === 'stage' || (task.args[1] === 'selection' && result[4])) {
        assert.equal(result.length, 6 + 2 * P.METADATA.length);
        assert.ok(!result.slice(6).includes(relative));
      }
      return result;
    };
    await updater.update();
    const load = env.runtime(), pinned = load('GameDataUpdater').GameDataUpdater;
    const service = load('../../service/GameDataService').GameDataService;
    await service.initializeSnapshot();
    assert.equal(pinned.readMetadata(relative), '');
    assert.equal(await service.readMetadataFile(name), published);
    assert.throws(() => P.validateLanguageText('metadata/avatar_skill_ja.json', published), /Invalid avatar skill catalog/);
    document.avatars[10000136][0].parameterSeries[0].values = [];
    const before = pointerBytes(env);
    env.revision = B;
    env.version = 'two';
    env.files.set(relative, encode(JSON.stringify(document)));
    await assert.rejects(updater.update(), /avatar_skill_en.json.*校验失败/);
    assert.deepEqual(pointerBytes(env), before);
  });
  await test('profile pictures join an optional cohort and preserve original circle icon identities', async () => {
    const env = environment();
    const names = ['avatar_associations.json', 'BeyondItem.json', 'HardChallengeSchedule.json', 'ProfilePicture.json'];
    for (const name of names) {
      env.files.set('metadata/' + name, fs.readFileSync(path.join(root, 'entry/src/main/resources/rawfile/metadata', name)));
    }
    const pictures = JSON.parse(env.files.get('metadata/ProfilePicture.json').toString());
    assert.equal(pictures.find(row => row.Id === 1).Icon, 'UI_AvatarIcon_PlayerBoy_Circle');
    assert.equal(pictures.find(row => row.Id === 900004).Icon, '', 'custom profile placeholder stays unmapped');
    pictures[0].Icon = 'UI_AvatarIcon_Remote_Circle';
    env.files.set('metadata/ProfilePicture.json', encode(JSON.stringify(pictures)));
    const updater = await env.updater(); await updater.update();
    const service = env.runtime()('../../service/GameDataService').GameDataService;
    await service.initializeSnapshot();
    assert.equal(service.getInstance().remoteVersion(), 'one');
    assert.equal(await service.readMetadataFile('ProfilePicture.json'), JSON.stringify(pictures));
    assert.equal(P.METADATA.length, 17);
    assert.ok(!P.METADATA.includes('ProfilePicture.json'));
    const metadata = new Map([...env.files].filter(([name]) => name.startsWith('metadata/')).map(([name, bytes]) => [name, bytes.toString()]));
    metadata.set('metadata/ProfilePicture.json', JSON.stringify([pictures[0], pictures[0]]));
    assert.throws(() => P.validateModels(metadata), /ID 重复/);
  });
  await test('language catalogs use a path-specific limit and stay out of the verified snapshot text cache', async () => {
    const env = environment(), U = await env.updater(), localePath = 'metadata/locale_th.json';
    for (const locale of ['zh-Hans', 'zh-Hant', 'en', 'de', 'es', 'fr', 'id', 'it', 'ja', 'ko', 'pt', 'ru', 'th', 'tr', 'vi']) {
      assert.equal(P.maxFileBytes(`metadata/locale_${locale}.json`), 16 * 1024 ** 2);
      P.validatePath(`metadata/locale_${locale}.json`, ItemType.Text);
    }
    for (const invalid of ['metadata/locale_TH.json', 'metadata/locale_xx.json', 'metadata/locale_en.json/', 'metadata/nested/locale_en.json']) {
      assert.equal(P.maxFileBytes(invalid), P.MAX_FILE_BYTES);
      assert.throws(() => P.validatePath(invalid, ItemType.Text));
    }
    const text = JSON.stringify({ schema: 1, locale: 'th', sourceLocale: 'TH', upstreamRevision: A,
      files: { 'Achievement.json': [{ Id: 1, Description: 'ก'.repeat(3 * 1024 ** 2) }] } });
    env.files.set(localePath, Buffer.from('\uFEFF' + text));
    env.files.set('metadata/locale_en.json', encode(JSON.stringify({ schema: 1, locale: 'en', sourceLocale: 'EN', upstreamRevision: A, files: {} })));
    env.files.set('metadata/BeyondItem.json', encode('[{"Id":123,"Name":"远端物品"}]'));
    const value = manifest(A, 'large-language', 2, env.files);
    assert.ok(parsed(A, 'large-language', 2, env.files).items.find(item => item.path === localePath).size > P.MAX_FILE_BYTES);
    value.items.find(item => item.path === localePath).size = P.maxFileBytes(localePath) + 1;
    assert.throws(() => P.parse(JSON.stringify(value), P.source(P.RAW_ROOT + 'main/manifest-hutao.json'), A), /文件大小/);
    env.workerResultHook = (result, task) => {
      if (task.args[1] === 'stage' || (task.args[1] === 'selection' && result[4])) {
        assert.equal(result.length, 6 + 2 * (P.METADATA.length + 1));
        assert.ok(result.slice(6).includes('metadata/BeyondItem.json'));
        assert.ok(!result.slice(6).some(entry => entry.startsWith('metadata/locale_')));
      }
      return result;
    };
    await U.update(); // v1 has no per-file sizes until the updater writes its receipt.
    const load = env.runtime(), pinned = load('GameDataUpdater').GameDataUpdater;
    const service = load('../../service/GameDataService').GameDataService;
    await service.initializeSnapshot();
    assert.equal(service.getInstance().remoteVersion(), 'one');
    assert.equal(pinned.readMetadata(localePath), '');
    assert.equal(await service.readMetadataFile('BeyondItem.json'), '[{"Id":123,"Name":"远端物品"}]');
    assert.equal(await service.readMetadataFile('locale_th.json'), text);
    const current = pointerBytes(env);
    env.revision = B;
    env.files.set('metadata/locale_en.json', env.files.get(localePath));
    await assert.rejects(U.update(), /locale_en.json.*校验失败/);
    assert.deepEqual(pointerBytes(env), current);
  });
  await test('language reads use one pinned receipt across reset and fall back after a digest mismatch', async () => {
    const env = environment(), U = await env.updater(), en = 'metadata/locale_en.json', ja = 'metadata/locale_ja.json';
    const catalog = (locale, name) => JSON.stringify({ schema: 1, locale, sourceLocale: locale.toUpperCase(), upstreamRevision: A,
      files: { 'Achievement.json': [{ Id: 1, Title: name }] } });
    const remote = catalog('en', 'Remote'), bundled = catalog('en', 'Bundled'), fallback = catalog('ja', '日本語');
    env.files.set(en, encode(remote)); env.bundledMetadata.set(en, encode(bundled)); env.bundledMetadata.set(ja, encode(fallback));
    await U.update();
    const id = JSON.parse(pointerBytes(env)).current;
    const load = env.runtime(), pinned = load('GameDataUpdater').GameDataUpdater;
    const service = load('../../service/GameDataService').GameDataService;
    await service.initializeSnapshot();
    const gate = deferred(), reads = []; let waiting = false;
    const file = `${env.directory}/gamedata/cohort-v1/snapshots/${id}/${en}`;
    env.workerBarrier = task => {
      assert.equal(task.args[1], 'language');
      assert.equal(task.args[2], id);
      assert.equal(JSON.parse(task.args[3]).sha256, sha(encode(remote)));
      waiting = true;
      return gate.promise;
    };
    assert.equal(await service.readMetadataFile('locale_ja.json'), fallback);
    const reading = service.readMetadataFile('locale_en.json');
    await until(() => waiting);
    pinned.clearAll();
    env.ioHook = (event, name) => { if (event === 'read') reads.push(name); };
    gate.resolve();
    assert.equal(await reading, remote);
    assert.deepEqual(reads, [file]);
    fs.writeFileSync(file, encode(catalog('en', 'Alter!'))); // Same size, different digest.
    assert.equal(await service.readMetadataFile('locale_en.json'), bundled);
    assert.equal(pinned.localVersion(), 'one');
    assert.equal(pinned.pendingState(), 'bundled');
  });
  await test('whole-cohort graph failure after all downloads leaves previous snapshot and version intact', async () => {
    const env = environment(), U = await env.updater(); await U.update(); env.revision = B; env.version = 'two';
    const achievements = JSON.parse(raw.get('metadata/Achievement.json')); achievements[0].Goal = 999999;
    env.files.set('metadata/Achievement.json', Buffer.from(JSON.stringify(achievements)));
    await assert.rejects(U.update(), /目标/); assert.equal((await env.updater()).localVersion(), 'one');
    assert.equal(U.pendingVersion(), 'one');
  });
  await test('prepared output identity corruption and UTF-8 corruption fail closed', async () => {
    const env = environment(), U = await env.updater();
    env.workerResultHook = (result, task) => { if (task.args[1] === 'stage') result[4] = B + '-1-00000001'; return result; };
    await assert.rejects(U.update(), /失效/); assert.equal(U.localVersion(), '');
    env.workerResultHook = null; env.files.set('metadata/avatar_meta.json', Buffer.from([0xFF, 0xFE, 0xFF]));
    await assert.rejects(U.update()); assert.equal((await env.updater()).localVersion(), '');
  });
  await test('per-file worker receipts are invocation-bound and late timed-out file workers cannot publish', async () => {
    const env = environment(), U = await env.updater(); env.workerFailure = 'file';
    await assert.rejects(U.update(), /timed out/); const late = env.late; env.workerFailure = '';
    env.revision = B; env.version = 'two'; await U.update();
    const active = fs.readFileSync(path.join(env.directory, 'gamedata/cohort-v1/active.json'));
    late.fn(...late.args); assert.deepEqual(fs.readFileSync(path.join(env.directory, 'gamedata/cohort-v1/active.json')), active);
    env.revision = C; env.version = 'three';
    env.workerResultHook = (result, task) => { if (task.args[1] === 'file') result[2] = A + '-1-00000001'; return result; };
    await assert.rejects(U.update(), /收据/); env.workerResultHook = null;
    assert.equal((await env.updater()).localVersion(), 'two');
  });
  await test('four lanes overlap bounded requests, tolerate out-of-order completion and report verified monotonic progress', async () => {
    const env = environment(), U = await env.updater(); env.itemLatency = 20;
    env.requestBarrier = url => url.endsWith('/metadata/Achievement.json') ? new Promise(done => setTimeout(done, 60)) : undefined;
    const completed = [], states = [], progress = []; let last = 0;
    await U.update(p => { states.push(U.updateStatus()); progress.push({ ...p }); });
    for (let index = 0; index < progress.length; index++) {
      const p = progress[index], state = states[index];
      assert.ok(state.activeFiles >= 0 && state.activeFiles <= 4);
      assert.ok(p.done >= last);
      if (p.done > last) { completed.push(p.current); last = p.done; }
    }
    assert.equal(env.peakItems, 4); assert.ok(env.peakHTTP <= 4);
    assert.equal(completed[0], rosterPath);
    assert.notEqual(completed[1], 'metadata/Achievement.json'); assert.equal(new Set(completed).size, 18);
    assert.ok(states.some(state => state.state === 'validating'));
    const status = U.updateStatus(); assert.equal(status.state, 'completed'); assert.equal(status.activeFiles, 0);
    assert.equal(status.done, 18); assert.equal(status.settled, true); assert.equal(status.canCancel, false);
    assert.equal(status.bytes, [...raw.values()].reduce((sum, bytes) => sum + bytes.length, 0));
  });
  await test('cancel before network and during branch/manifest waits is truthful and retains admission until settlement', async () => {
    const early = environment(), E = await early.updater(); let requested = false, cancelling;
    const initial = outcome(E.update(() => { if (!requested) { requested = true; cancelling = E.cancelUpdate(); } }));
    assert.match((await initial).error.message, /取消/); assert.equal((await cancelling).state, 'cancelled'); assert.equal(early.requests.length, 0);
    for (const phase of ['branch', 'manifest']) {
      const env = environment(), U = await env.updater(), other = await env.updater(), gate = deferred();
      env.requestBarrier = url => (phase === 'branch' ? url.startsWith('https://api.github.com/') : url.endsWith('/manifest-hutao.json')) ? gate.promise : undefined;
      const running = outcome(U.update());
      await until(() => env.activeHTTP === 1 && env.requests.some(url => phase === 'branch' ? url.startsWith('https://api.github.com/') : url.endsWith('/manifest-hutao.json')));
      const stop = U.cancelUpdate(); let settled = false; stop.then(() => { settled = true; });
      await pause(); assert.equal(settled, false); assert.equal(U.updateStatus().state, 'cancelling'); assert.equal(U.updateStatus().settled, false);
      await assert.rejects(U.update(), /重复/); await assert.rejects(other.update(), /另一任务/);
      assert.ok(env.abortCalls.length > 0); env.requestBarrier = null; gate.resolve();
      assert.match((await running).error.message, /取消/); const result = await stop;
      assert.equal(result.state, 'cancelled'); assert.equal(result.settled, true); assert.equal(env.activeHTTP, 0);
      assert.equal(env.requests.filter(isItemUrl).length, 0); assert.equal(pointerBytes(env), undefined);
    }
  });
  await test('cancelling during roster download, hash or verification drains only that file and never admits artwork', async () => {
    for (const phase of ['download', 'hash', 'worker']) {
      const env = environment(), U = await env.updater(), other = await env.updater(), gate = deferred();
      let waiting = false;
      env.files.set(rosterPath, encode('[{"id":10000005}]'));
      if (phase === 'download') env.requestBarrier = url => url.endsWith('/' + rosterPath) ? gate.promise : undefined;
      if (phase === 'hash') env.hashGate = gate.promise;
      if (phase === 'worker') env.workerBarrier = task => {
        if (isRosterTask(task)) { waiting = true; return gate.promise; }
      };
      const running = outcome(U.update());
      await until(() => phase === 'download' ? env.activeItems === 1 : phase === 'worker' ? waiting :
        U.updateStatus().activeFiles === 1 && env.requests.some(isItemUrl) && env.activeHTTP === 0);
      const id = U.updateStatus().id, stop = U.cancelUpdate(id);
      assert.equal(U.updateStatus().state, 'cancelling'); assert.equal(U.updateStatus().settled, false);
      await assert.rejects(other.update(), /另一任务/);
      gate.resolve(); assert.match((await running).error.message, /取消/);
      const terminal = await stop;
      assert.equal(terminal.id, id); assert.equal(terminal.state, 'cancelled'); assert.equal(terminal.activeFiles, 0);
      assert.deepEqual(env.requests.filter(isItemUrl), [P.RAW_ROOT + A + '/' + rosterPath]);
      assert.equal(env.prefs.size, 0); assert.equal(pointerBytes(env), undefined);
    }
  });
  await test('reentrant cancellation at the first verified item fences all four download lanes', async () => {
    const env = environment(), U = await env.updater(); let stop, requested = false;
    await assert.rejects(U.update(progress => {
      if (!requested && progress.done === 1) { requested = true; stop = U.cancelUpdate(); }
    }), /取消/);
    assert.equal((await stop).state, 'cancelled');
    assert.deepEqual(env.requests.filter(isItemUrl), [P.RAW_ROOT + A + '/' + rosterPath]);
    assert.equal(pointerBytes(env), undefined);
  });
  await test('cancel drains four outstanding HTTP promises before allowing a replacement update', async () => {
    const env = environment(), U = await env.updater(); await U.update(); const before = pointerBytes(env);
    env.revision = B; env.version = 'two'; const gate = deferred(); env.requestBarrier = url => isParallelItem(url) ? gate.promise : undefined;
    const running = outcome(U.update()); await until(() => env.activeItems === 4);
    const beforeStop = env.requests.filter(isItemUrl).length, id = U.updateStatus().id;
    const stop = U.cancelUpdate(), repeated = U.cancelUpdate(); let settled = false; stop.then(() => { settled = true; });
    await pause(); assert.equal(settled, false); assert.equal(U.updateStatus().activeFiles, 4); assert.equal(U.updateStatus().canCancel, false);
    assert.equal(env.requests.filter(isItemUrl).length, beforeStop); await assert.rejects(U.update(), /重复/);
    env.requestBarrier = null; gate.resolve(); assert.match((await running).error.message, /取消/);
    for (const result of [await stop, await repeated]) { assert.equal(result.id, id); assert.equal(result.state, 'cancelled'); assert.equal(result.activeFiles, 0); }
    assert.deepEqual(pointerBytes(env), before); env.revision = C; env.version = 'three'; await U.update();
    assert.equal((await env.updater()).localVersion(), 'three'); assert.notEqual(U.updateStatus().id, id);
  });
  await test('native destroy can settle supported aborts, while late transport callbacks remain unable to write', async () => {
    const env = environment(), U = await env.updater(), gate = deferred(); env.abortSupported = true;
    env.requestBarrier = url => isParallelItem(url) ? gate.promise : undefined;
    const running = outcome(U.update()); await until(() => env.activeItems === 4);
    const stop = await U.cancelUpdate(); assert.equal(stop.state, 'cancelled'); assert.equal(env.activeItems, 0);
    assert.match((await running).error.message, /取消/); const writes = env.writeCalls.length;
    env.requestBarrier = null; gate.resolve(); await pause(); assert.equal(env.writeCalls.length, writes); assert.equal(pointerBytes(env), undefined);
    env.revision = B; env.version = 'two'; await U.update(); assert.equal((await env.updater()).localVersion(), 'two');
  });
  await test('cancel waits for asynchronous native hashes and prevents subsequent staging writes', async () => {
    const env = environment(), U = await env.updater(), gate = deferred();
    env.requestHook = url => { if (isParallelItem(url)) env.hashGate = gate.promise; };
    const running = outcome(U.update()); await until(() => U.updateStatus().activeFiles === 4 && env.activeHTTP === 0 && env.requests.filter(isParallelItem).length === 4);
    const stop = U.cancelUpdate(); let settled = false; stop.then(() => { settled = true; }); const writes = env.writeCalls.length;
    await pause(); assert.equal(settled, false); await assert.rejects(U.update(), /重复/);
    env.hashGate = null; gate.resolve(); assert.match((await running).error.message, /取消/); assert.equal((await stop).state, 'cancelled');
    assert.equal(env.writeCalls.length, writes); assert.equal(pointerBytes(env), undefined);
  });
  await test('cancel during file or final read-only verification drains the awaited workers without publishing', async () => {
    for (const phase of ['file', 'stage']) {
      const env = environment(), U = await env.updater(), gate = deferred(); let waiting = 0;
      env.workerBarrier = task => { if (task.args[1] === phase && !isRosterTask(task)) { waiting++; return gate.promise; } };
      const running = outcome(U.update()); await until(() => waiting === (phase === 'file' ? 4 : 1));
      const stop = U.cancelUpdate(); let settled = false; stop.then(() => { settled = true; }); await pause();
      assert.equal(settled, false); assert.equal(U.updateStatus().state, 'cancelling'); assert.equal(U.updateStatus().settled, false);
      assert.throws(() => U.setManifestUrl(P.RAW_ROOT + B + '/manifest-hutao.json'), /正在更新/);
      env.workerBarrier = null; gate.resolve(); assert.match((await running).error.message, /取消/);
      assert.equal((await stop).state, 'cancelled'); assert.equal(pointerBytes(env), undefined);
    }
  });
  await test('first parallel failure stops admission and drains other requests even when native destroy throws', async () => {
    const env = environment(), U = await env.updater(), gate = deferred(); env.destroyThrows = true;
    env.failUrl = 'metadata/Achievement.json';
    env.requestBarrier = url => isParallelItem(url) && !url.endsWith(env.failUrl) ? gate.promise : undefined;
    const running = outcome(U.update()); await until(() => U.updateStatus().state === 'failed' && env.activeItems > 0);
    const started = env.requests.filter(isParallelItem).length; assert.ok(started <= 4);
    const stop = U.cancelUpdate(); let settled = false; stop.then(() => { settled = true; }); await pause();
    assert.equal(settled, false); assert.equal(U.updateStatus().canCancel, false); assert.equal(U.updateStatus().settled, false);
    assert.equal(env.requests.filter(isParallelItem).length, started); await assert.rejects(U.update(), /重复/);
    env.requestBarrier = null; gate.resolve(); assert.match((await running).error.message, /HTTP 500/);
    const result = await stop; assert.equal(result.state, 'failed'); assert.match(result.error, /HTTP 500/);
    assert.equal(result.activeFiles, 0); assert.equal(env.activeHTTP, 0); assert.equal(pointerBytes(env), undefined);
  });
  await test('cancel reentrancy at final file and final-validation phase cannot publish incomplete work', async () => {
    for (const phase of ['last-file', 'validating']) {
      const env = environment(), U = await env.updater(); let requested = false, stop;
      const running = outcome(U.update(p => {
        if (!requested && ((phase === 'last-file' && p.total > 0 && p.done === p.total) || (phase === 'validating' && U.updateStatus().state === 'validating'))) {
          requested = true; stop = U.cancelUpdate();
        }
      }));
      assert.match((await running).error.message, /取消/); assert.equal((await stop).state, 'cancelled');
      assert.equal(pointerBytes(env), undefined); assert.equal(U.updateStatus().done, 18);
    }
  });
  await test('an already-published pointer wins cancellation, including an ambiguous post-rename native error', async () => {
    for (const afterError of [false, true]) {
      const env = environment(), U = await env.updater(); let stop;
      env.afterRename = to => { if (to.endsWith('/active.json')) { stop = U.cancelUpdate(); if (afterError) throw new Error('post-rename error'); } };
      const result = await U.update(); assert.equal(result.channelVersion, 'one'); const cancelled = await stop;
      assert.equal(cancelled.state, 'completed'); assert.equal(cancelled.canCancel, false); assert.equal(cancelled.settled, true);
      assert.equal(U.pendingVersion(), 'one'); env.afterRename = null; assert.equal((await env.updater()).localVersion(), 'one');
    }
  });
  await test('shared snapshot and workspace reservations reduce spare lanes instead of multiplying byte budgets', async () => {
    for (const limit of ['snapshot', 'workspace']) {
      const env = environment(), load = env.runtime(), U = load('GameDataUpdater').GameDataUpdater, policy = load('GameDataManifestPolicy').GameDataManifestPolicy;
      policy.MAX_SNAPSHOT_BYTES = (limit === 'snapshot' ? 16 : 20) * 1024 ** 2;
      await U.initializeSnapshot(); env.itemLatency = 15;
      if (limit === 'workspace') {
        const file = path.join(env.directory, 'gamedata/cohort-v1/staging/retained.bin'); fs.mkdirSync(path.dirname(file), { recursive: true });
        const fd = fs.openSync(file, 'w'); fs.ftruncateSync(fd, 40 * 1024 ** 2); fs.closeSync(fd);
      }
      await U.update(); assert.ok(env.peakItems <= (limit === 'snapshot' ? 2 : 1));
      assert.equal(U.updateStatus().state, 'completed'); assert.equal(U.updateStatus().bytes, [...raw.values()].reduce((sum, value) => sum + value.length, 0));
    }
  });
  await test('status snapshots are copies and old cancellation completion remains bound to its original invocation', async () => {
    const env = environment(), U = await env.updater(), gate = deferred(); env.requestBarrier = url => isParallelItem(url) ? gate.promise : undefined;
    let replacement, started = false;
    const running = outcome(U.update(() => {
      const state = U.updateStatus();
      if (!started && state.state === 'cancelled' && state.settled) {
        started = true; env.requestBarrier = null; env.revision = B; env.version = 'two'; replacement = U.update();
      }
    }));
    await until(() => env.activeItems === 4); const copy = U.updateStatus(), original = copy.id;
    copy.state = 'completed'; copy.done = 999; copy.settled = true;
    assert.equal(U.updateStatus().state, 'downloading'); assert.equal(U.updateStatus().done, 1);
    const stop = U.cancelUpdate(); gate.resolve(); assert.match((await running).error.message, /取消/);
    const result = await stop; assert.equal(result.id, original); assert.equal(result.state, 'cancelled');
    await replacement; assert.notEqual(U.updateStatus().id, original); assert.equal(U.updateStatus().state, 'completed');
  });
  await test('a stale cancel identifier cannot stop a replacement invocation', async () => {
    const env = environment(), U = await env.updater(); await U.update(); const oldId = U.updateStatus().id;
    env.revision = B; env.version = 'two'; const gate = deferred(); env.requestBarrier = url => isParallelItem(url) ? gate.promise : undefined;
    const running = outcome(U.update()); await until(() => env.activeItems === 4); const currentId = U.updateStatus().id;
    const stale = await U.cancelUpdate(oldId); assert.equal(stale.id, currentId); assert.equal(stale.state, 'downloading');
    assert.equal(U.updateStatus().canCancel, true); const stop = U.cancelUpdate(currentId);
    env.requestBarrier = null; gate.resolve(); assert.match((await running).error.message, /取消/); assert.equal((await stop).id, currentId);
  });
  await test('page-lifecycle subscribers immediately catch up, receive terminal drain state and detach without cancelling', async () => {
    const env = environment(), U = await env.updater(), gate = deferred(), first = [], reopened = [];
    const unsubscribe = U.subscribeUpdate(status => { first.push({ ...status }); status.state = 'tampered'; status.id = -1; });
    assert.equal(first[0].state, 'idle'); assert.equal(U.updateStatus().state, 'idle');
    env.requestBarrier = url => isParallelItem(url) ? gate.promise : undefined;
    const running = outcome(U.update()); await until(() => env.activeItems === 4);
    unsubscribe(); unsubscribe(); const stoppedCount = first.length;
    const detach = U.subscribeUpdate(status => reopened.push({ ...status }));
    assert.equal(reopened[0].state, 'downloading'); assert.equal(reopened[0].activeFiles, 4);
    const stop = U.cancelUpdate(reopened[0].id); assert.equal(reopened.at(-1).state, 'cancelling');
    assert.equal(reopened.at(-1).settled, false); env.requestBarrier = null; gate.resolve();
    assert.match((await running).error.message, /取消/); await stop;
    assert.equal(reopened.at(-1).state, 'cancelled'); assert.equal(reopened.at(-1).settled, true);
    assert.equal(first.length, stoppedCount); detach();
    env.revision = B; await U.update(); assert.equal(reopened.at(-1).state, 'cancelled');
  });
  await test('subscriber exceptions and reentrant registration or cancellation cannot leak stale outer states', async () => {
    const env = environment(), U = await env.updater(), gate = deferred(), observed = [], added = [];
    env.requestBarrier = url => isParallelItem(url) ? gate.promise : undefined;
    let registered = false, removeAdded, requested = false, stop;
    const removes = [U.subscribeUpdate(() => { throw new Error('page listener error'); })];
    removes.push(U.subscribeUpdate(status => {
      if (!registered && status.state === 'preparing') {
        registered = true; removeAdded = U.subscribeUpdate(value => added.push({ ...value }));
      }
      if (!requested && status.state === 'downloading' && status.activeFiles === 4) {
        requested = true; stop = U.cancelUpdate(status.id);
      }
    }));
    removes.push(U.subscribeUpdate(status => observed.push({ ...status })));
    const running = outcome(U.update()); await until(() => requested);
    assert.equal(added.filter(status => status.state === 'preparing').length, 1);
    const cancelAt = observed.findIndex(status => status.state === 'cancelling'); assert.ok(cancelAt >= 0);
    assert.ok(observed.slice(cancelAt).every(status => status.state !== 'downloading'));
    env.requestBarrier = null; gate.resolve(); assert.match((await running).error.message, /取消/); await stop;
    assert.equal(observed.at(-1).state, 'cancelled'); removes.forEach(remove => remove()); removeAdded();
  });
  await test('subscription count is bounded and each duplicate callback registration has independent ownership', async () => {
    const env = environment(), U = await env.updater(), remove = []; let events = 0;
    const listener = () => { events++; };
    for (let index = 0; index < 16; index++) remove.push(U.subscribeUpdate(listener));
    assert.equal(events, 16); assert.throws(() => U.subscribeUpdate(listener), /订阅过多/);
    remove[0](); remove[0](); const replacement = U.subscribeUpdate(listener);
    assert.equal(events, 17); remove.slice(1).forEach(stop => stop()); replacement();
    const empty = U.subscribeUpdate(() => {}); empty(); await U.update(); assert.equal(events, 17);
  });
  // Independent reviewer fault probes, preserved here using the shared portable harness.
 await test('independent: staging I/O failure drains already-awaiting file workers before releasing writer ownership', async () => {
  const env=environment(),U=await env.updater(),other=await env.updater(),gate=deferred();let waiting=0,failed=false;
  env.workerBarrier=task=>{if(task.args[1]==='file'&&!isRosterTask(task)){waiting++;return gate.promise;}};
  env.ioHook=(event,file)=>{if(event==='write'&&file.includes('/metadata/')&&waiting>=2&&!failed){failed=true;throw new Error('independent staged-write fault');}};
  let terminal=false;const running=outcome(U.update());running.then(()=>terminal=true);
  await until(()=>failed&&U.updateStatus().state==='failed');
  const before=env.writeCalls.length;await pause();assert.equal(terminal,false);assert.equal(U.updateStatus().settled,false);
  assert.ok(U.updateStatus().activeFiles>=2);await assert.rejects(other.update(),/另一任务/);
  const cancel=U.cancelUpdate(U.updateStatus().id);let cancelled=false;cancel.then(()=>cancelled=true);await pause();assert.equal(cancelled,false);
  assert.equal(env.writeCalls.length,before);gate.resolve();assert.match((await running).error.message,/staged-write fault/);
  const settled=await cancel;assert.equal(settled.state,'failed');assert.equal(settled.settled,true);assert.equal(settled.activeFiles,0);
  assert.equal(pointerBytes(env),undefined);
 });
 await test('independent: unreadable post-rename pointer reports unknown commit then restart recovers verified published cohort', async()=>{
  const env=environment(),U=await env.updater();let triggered=false;
  env.afterRename=to=>{if(to.endsWith('/active.json')){triggered=true;env.ioHook=(event,file)=>{if(event==='open'&&file.endsWith('/active.json'))throw Object.assign(new Error('independent pointer read denied'),{code:'EACCES'});};throw new Error('independent ambiguous rename');}};
  await assert.rejects(U.update(),/提交结果未确认/);assert.equal(triggered,true);assert.equal(U.updateStatus().state,'failed');assert.equal(U.updateStatus().settled,true);
  assert.equal(JSON.parse(pointerBytes(env)).current.startsWith(A),true);
  env.ioHook=null;env.afterRename=null;const restarted=await env.updater();assert.equal(restarted.localVersion(),'one');
  const itemsBefore=env.requests.filter(isItemUrl).length;await U.update();assert.equal(env.requests.filter(isItemUrl).length,itemsBefore);
  assert.equal(U.updateStatus().state,'completed');
 });
 await test('independent: cancellation during staging directory publication never switches the active pointer', async()=>{
  const env=environment(),U=await env.updater();await U.update();const before=pointerBytes(env);env.revision=B;env.version='two';let cancel;
  env.afterRename=to=>{if(to.includes('/snapshots/'))cancel=U.cancelUpdate(U.updateStatus().id);};
  await assert.rejects(U.update(),/取消/);assert.equal((await cancel).state,'cancelled');assert.deepEqual(pointerBytes(env),before);
  env.afterRename=null;assert.equal((await env.updater()).localVersion(),'one');
 });
 await test('independent: captured progress invariants are checked outside intentionally swallowed observer callbacks',async()=>{
  const env=environment(),U=await env.updater(),progress=[];env.itemLatency=10;
  await U.update(value=>progress.push({progress:{...value},status:U.updateStatus()}));
  assert.ok(progress.length>18);
  for(let i=0;i<progress.length;i++){
   assert.ok(progress[i].status.activeFiles>=0&&progress[i].status.activeFiles<=4);
   if(i)assert.ok(progress[i].progress.done>=progress[i-1].progress.done);
   assert.ok(progress[i].progress.done<=progress[i].progress.total);
  }
  assert.equal(progress.at(-1).status.state,'completed');assert.equal(progress.at(-1).status.activeFiles,0);
 });
  await test('mock-latency benchmark reports serial versus four-lane overlap without a device-speed claim', async () => {
    const samples = [];
    for (const lanes of [1, 4]) {
      const env = environment(), U = await env.updater(); U.MAX_PARALLEL = lanes; env.itemLatency = 25;
      for (let index = 0; index < 16; index++) env.files.set(`icons/Test/extra_${index}.png`, raw.get('icons/Test/sample.png'));
      const start = performance.now(); await U.update(); const elapsedMs = Math.round(performance.now() - start);
      assert.ok(env.peakItems <= lanes); assert.equal(U.updateStatus().done, 34);
      samples.push({ lanes, mockDelayMsPerItem: 25, files: 34, elapsedMs, peakItemRequests: env.peakItems });
    }
    console.log('HOST_MOCK_LATENCY_BENCHMARK ' + JSON.stringify(samples));
  });
  console.log(`game-data-cohort: PASS ${count} production policy/store/updater tests (host boundaries only)`);
})().catch(error => { console.error(error); process.exitCode = 1; }).finally(() => {
  for (const handle of readerHandles) fs.closeSync(handle.fd);
  for (const directory of sandboxes) fs.rmSync(directory, { recursive: true, force: true }); // exclusively this test's mkdtemp roots
});
