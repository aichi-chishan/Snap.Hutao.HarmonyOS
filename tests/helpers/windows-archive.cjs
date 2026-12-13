// The Windows source and Harmony destination never share a SQLite connection.
const assert = require('node:assert/strict');
const { DatabaseSync } = require('node:sqlite');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../../ci/node_modules/typescript');
const { harness } = require('./uigf-harness.cjs');
const root = path.resolve(__dirname, '../../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file + '.ets'), 'utf8');
const uri = 'file://docs/storage/Users/currentUser/Download/Userdata.db';
const guid = n => '2C41E155-A3B6-4A5F-A1AD-' + String(n).padStart(12, '0');
const cursor = '9123456789012345678';
const uid = '100000001';
const date = '2026-10-31 21:03:01.7654321-04:00';
const ids = [...read('data/db/WindowsSchema').matchAll(/^    '(\d{14}_\w+)',/gm)].map(m=>m[1]);
assert.equal(ids.length, 48);
assert.equal(createHash('sha256').update(ids.join('\n')).digest('hex'),
  'b45a3c52df5fa45281240df21ce36008bb916bbba8c03b3570cab2a222488619', 'ae39e13 migration history');
const outputs = new Map();
function make() {
  const h = harness();
  const source = new DatabaseSync(':memory:');
  const state = { handles: 0, closed: 0, opened: 0, storesClosed: 0, queries: [], sets: 0, setsClosed: 0,
    version: '', tables: [], mtime: 10, size: 8192, pageSize: 4096, change: 2, magic: 'SQLite format 3\x00',
    realMetadata: true, observed: new Map(), active: 0, file: uri };
  source.exec(`
    CREATE TABLE __EFMigrationsHistory(MigrationId TEXT PRIMARY KEY,ProductVersion TEXT);
    CREATE TABLE gacha_archives(InnerId TEXT PRIMARY KEY,Uid TEXT NOT NULL,IsSelected INTEGER DEFAULT 0);
    CREATE TABLE gacha_items(InnerId TEXT PRIMARY KEY,ArchiveId TEXT,GachaType INTEGER,QueryType INTEGER,
      Id INTEGER,ItemId INTEGER,Time TEXT);
    CREATE TABLE beyond_gacha_items(InnerId TEXT PRIMARY KEY,ArchiveId TEXT,GachaType INTEGER,QueryType INTEGER,
      Id INTEGER,ItemId INTEGER,Time TEXT,ScheduleId INTEGER,IsUp INTEGER);
    CREATE TABLE achievement_archives(InnerId TEXT PRIMARY KEY,Name TEXT NOT NULL,IsSelected INTEGER DEFAULT 0);
    CREATE TABLE achievements(InnerId TEXT PRIMARY KEY,ArchiveId TEXT,Id INTEGER,Current INTEGER,Status INTEGER,Time TEXT);
    CREATE TABLE users(DoNotRead TEXT);
    INSERT INTO users VALUES ('unrelated private fixture');
  `);
  const migration = source.prepare('INSERT INTO __EFMigrationsHistory VALUES (?, ?)');
  for (const id of ids) migration.run(id, '11.0.0');
  h.db.exec(`
    CREATE TABLE achievement_archives(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT,is_selected INTEGER,created_at INTEGER);
    CREATE TABLE achievement_entries(id INTEGER PRIMARY KEY AUTOINCREMENT,archive_id INTEGER,ach_id INTEGER,
      current INTEGER,status INTEGER,timestamp INTEGER);`);
  const sdk = {
    '@kit.CoreFileKit': {
      fileUri: { FileUri: class { constructor(value) { this.path = decodeURIComponent(new URL(value).pathname); } } },
      fileIo: {
        OpenMode: { READ_ONLY: 13 },
        open: async (value, mode) => { assert.equal(value, state.file); assert.equal(mode, 13); return {fd: ++state.handles}; },
        stat: async () => ({ino: 2n, size: state.size, mtime: state.mtime, isFile: () => true}),
        read: async (_fd, bytes) => {
          new Uint8Array(bytes).set(Buffer.from(state.magic));
          const view = new DataView(bytes);
          view.setUint16(16, state.pageSize); view.setUint32(24, state.change);
          return state.shortRead ? 40 : bytes.byteLength;
        },
        close: async file => { assert.ok(!file.closed); file.closed = true; state.closed++; }
      },
    },
    '@kit.ArkData': {relationalStore: {SecurityLevel: {S3: 3}, getRdbStore: async (context, config) => {
      assert.equal(context, state);
      assert.deepEqual({...config}, {name:'Userdata.db', rootDir:'/storage/Users/currentUser/Download',
        isReadOnly:true, encrypt:false, allowRebuild:false, securityLevel:3});
      if (state.cannotOpen) throw Error('private source path');
      state.opened++; state.active++; assert.equal(state.active, 1);
      let closed = false;
      return {
        async querySql(sql, values = []) {
          assert.ok(!closed); assert.match(sql, /^SELECT /);
          assert.doesNotMatch(sql, /\b(?:users|game_accounts|settings|daily_notes|object_cache|cookie|token|attach|update|insert|delete|pragma)\b|SELECT\s+\*/i);
          state.queries.push(sql);
          if (state.onQuery) await state.onQuery(sql);
          const query = source.prepare(sql);
          query.setReturnArrays(true);
          const records = query.all(...values);
          let position = -1, released = false; state.sets++;
          return {
            goToNextRow() { assert.ok(!released); return ++position < records.length; },
            getString(i) { return String(records[position][i] ?? ''); },
            getLong(i) { return Number(records[position][i] ?? 0); },
            close() { assert.ok(!released); released = true; state.setsClosed++; },
          };
        },
        async close() { assert.ok(!closed); closed = true; state.storesClosed++; state.active--; },
      };
    }}},
    'common/AppContext': {AppContextProvider:{getAppContext:()=>state}},
    'service/GameDataService': {GameDataService:{
      getInstance: () => ({remoteVersion: () => state.version}),
      readMetadataFile: async name => {
        state.tables.push(name);
        if (state.failMeta) throw Error('private metadata path');
        return fs.readFileSync(path.resolve(root,'../resources/rawfile/metadata',name),'utf8');
      }
    }},
  };
  const cache = new Map();
  function load(name) {
    if (sdk[name]) return sdk[name];
    if (cache.has(name)) return cache.get(name);
    if (!name.includes('Windows')) return h.load(name);
    if (!outputs.has(name)) {
      const out = ts.transpileModule(read(name), {reportDiagnostics:true,compilerOptions:{
        module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
      assert.equal(out.diagnostics.length,0,name); outputs.set(name,out.outputText);
    }
    const exports = {}; cache.set(name,exports);
    vm.runInNewContext(outputs.get(name), { exports, Error, Date, setTimeout, Observed: c=>c,
      AppStorage:{get:key=>state.observed.get(key),setOrCreate:(key,value)=>state.observed.set(key,value)},
      require: id => load(id.startsWith('@')?id:path.posix.normalize(path.posix.join(path.posix.dirname(name),id))) });
    return exports;
  }
  const api = load('model/WindowsArchive');
  const model = new (load('viewmodel/WindowsImportViewModel').WindowsImportViewModel)();
  model.activate();
  const resources = () => {
    assert.equal(state.handles,state.closed); assert.equal(state.opened,state.storesClosed);
    assert.equal(state.sets,state.setsClosed); assert.equal(h.state.resultSets,h.state.closedSets);
    assert.equal(state.active,0);
  };
  function addWish(id=cursor, type=400, item=10000003, time=date, archive=guid(1)) {
    source.prepare('INSERT INTO gacha_items VALUES (?,?,?,?,?,?,?)').run(guid(100+source.prepare(
      'SELECT COUNT(*) AS n FROM gacha_items').get().n), archive, type, type===400?301:type, BigInt(id), item, time);
  }
  function seed() {
    const wishes = source.prepare('INSERT INTO gacha_archives VALUES (?,?,?)');
    wishes.run(guid(1),uid,1);wishes.run(guid(2),'',0);wishes.run(guid(3),'700000001',0);
    wishes.run(guid(4),'1500000001',0);
    addWish();addWish();addWish('12',302,11501);addWish('13',301,10000003,date,guid(3));
    source.prepare('INSERT INTO beyond_gacha_items VALUES (?,?,?,?,?,?,?,?,?)').run(
      guid(12),guid(1),20022,2000,BigInt(cursor),250001,date,9931,1);
    source.prepare('INSERT INTO beyond_gacha_items VALUES (?,?,?,?,?,?,?,?,?)').run(
      guid(13),guid(4),1000,1000,BigInt(cursor),250001,date,0,0);
    source.prepare('INSERT INTO achievement_archives VALUES (?,?,?)').run(guid(6),'原档',1);
    const put=source.prepare('INSERT INTO achievements VALUES (?,?,?,?,?,?)');
    put.run(guid(10),guid(6),89999,30,1,'0001-01-01 00:00:00+00:00');
    put.run(guid(11),guid(6),89998,4294967295,2,date);
    put.run(guid(14),guid(6),89997,0,3,'1970-01-01 00:00:00+00:00');
  }
  const choose=()=>model.choose(async()=>uri);
  return { ...h, ...api, I:api.WindowsImportIssue, K:api.WindowsArchiveKind, source, w:state, model, choose,
    load, resources, addWish, seed, close:()=>{resources();source.close();h.db.close();} };
}
module.exports={make,uid,guid,uri,cursor,date,ids,read};
