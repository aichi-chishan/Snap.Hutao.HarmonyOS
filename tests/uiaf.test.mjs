// Run with Node.js 24+: node --test tests/uiaf.test.mjs
// Executes the production ArkTS model/service/repository after stripping types.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';

const root = new URL('../entry/src/main/ets/', import.meta.url);
const moduleUrl = code => `data:text/javascript;base64,${Buffer.from(code).toString('base64')}`;
async function etsUrl(path, imports = {}) {
  let code = await readFile(new URL(path, root), 'utf8');
  code = code.replace(/from\s+'([^']+)'/g, (match, name) => {
    assert.ok(imports[name], `Unmocked platform import: ${name}`);
    return `from '${imports[name]}'`;
  });
  return moduleUrl(stripTypeScriptTypes(code, { mode: 'transform' }));
}
const modelUrl = await etsUrl('model/AchievementData.ets');
const { AchievementRecord, UiafCodec, UiafImportStrategy } = await import(modelUrl);

const db = new DatabaseSync(':memory:');
db.exec(`CREATE TABLE achievement_entries (id INTEGER PRIMARY KEY AUTOINCREMENT, archive_id INTEGER, ach_id INTEGER, current INTEGER, status INTEGER, timestamp INTEGER)`);
db.exec(`CREATE TABLE achievement_archives (id INTEGER PRIMARY KEY, name TEXT, is_selected INTEGER, created_at INTEGER)`);
db.exec('CREATE INDEX idx_achievement_entries_archive ON achievement_entries(archive_id)');
let queries=0,closedStreams=0,lastScan='';
const appStorage = new Map();
globalThis.AppStorage = { get: key => appStorage.get(key), setOrCreate: (key, value) => appStorage.set(key, value) };
let batchCalls = 0;
let failAtBatch = 0;
let transactionCount = 0;
class Predicates {
  constructor(table) { this.table = table; this.fields = []; this.values = []; }
  equalTo(field, value) { this.fields.push(`${field} = ?`); this.values.push(value); return this; }
  and() { return this; }
  orderByAsc(field) { this.order = ` ORDER BY ${field}`; return this; }
  limitAs(size) { this.limit = ` LIMIT ${size}`; return this; }
  where() { return this.fields.length ? ` WHERE ${this.fields.join(' AND ')}` : ''; }
}
function insert(values, table = 'achievement_entries') {
  const keys = Object.keys(values);
  return db.prepare(`INSERT INTO ${table} (${keys.join(',')}) VALUES (${keys.map(() => '?').join(',')})`).run(...Object.values(values));
}
const store = {
  async querySql(sql) {
    queries++;lastScan=sql;
    const result=db.prepare(sql);result.setReturnArrays(true);
    const rows=result.all();let index=-1,closed=false;
    return {goToNextRow(){assert.equal(closed,false);return ++index<rows.length;},
      getLong:i=>rows[index][i],close(){assert.equal(closed,false);closed=true;closedStreams++;}};
  },
  querySync(pred) {
    queries++;
    const rows=db.prepare(`SELECT * FROM ${pred.table}${pred.where()}${pred.order ?? ''}${pred.limit ?? ''}`).all(...pred.values);
    let index=-1;
    return { goToNextRow:()=>++index<rows.length,getColumnIndex:name=>name,
      getLong:name=>rows[index][name],getString:name=>rows[index][name],close(){} };
  },
  beginTransaction() { transactionCount++; batchCalls = 0; db.exec('BEGIN'); },
  commit() { db.exec('COMMIT'); },
  rollBack() { db.exec('ROLLBACK'); },
  deleteSync(pred) { return Number(db.prepare(`DELETE FROM ${pred.table}${pred.where()}`).run(...pred.values).changes); },
  batchInsertSync(table, values) {
    batchCalls++;
    if (batchCalls === failAtBatch) throw new Error('injected disk failure');
    values.forEach(value => insert(value, table));
    return values.length;
  },
  insertSync(table, values) { return Number(insert(values,table).lastInsertRowid); },
  updateSync(values, pred) {
    return Number(db.prepare(`UPDATE ${pred.table} SET ${Object.keys(values).map(key => `${key}=?`).join(',')}${pred.where()}`)
      .run(...Object.values(values), ...pred.values).changes);
  },
};
const helper = {
  getStore: () => store,
  async insert(table, values) { return Number(insert(values, table).lastInsertRowid); },
  async update(_, values, pred) { return store.updateSync(values, pred); },
  async delete(_, pred) { return store.deleteSync(pred); },
  async query(pred) { return store.querySync(pred); },
};
globalThis.__uiafTest = { helper, Predicates };
const loggerUrl = moduleUrl('export const Logger = {info(){},warn(){}};');
const repoUrl = await etsUrl('data/repo/AchievementRepo.ets', {
  '@kit.ArkData': moduleUrl('export const relationalStore = {RdbPredicates:globalThis.__uiafTest.Predicates};'),
  '../db/RelationalStoreHelper': moduleUrl('export const RelationalStoreHelper=globalThis.__uiafTest.helper;'),
  '../../model/AchievementData': modelUrl,
  '../../common/Logger': loggerUrl,
});
const { AchievementRepo } = await import(repoUrl);
const serviceUrl = await etsUrl('service/AchievementService.ets', {
  '@kit.ArkTS': moduleUrl('export const util={};'),
  '../common/AppContext': moduleUrl('export const AppContextProvider={};'),
  '../data/repo/AchievementRepo': repoUrl,
  './WikiMetaService': moduleUrl('export const WikiMetaService={cleanText:text=>text};'),
  './LocalizedGameDataService': moduleUrl(`export const LocalizedGameDataService={
    current:()=> 'zh-Hans',
    readMetadataFile: async name => JSON.stringify(name==='AchievementGoal.json'?[{Id:1,Name:'test',Order:1}]:
      [1,2,3].map(id=>({Id:id,Goal:1,Title:'test',Description:'',Order:id,Reward:5}))) };`),
  '../model/AchievementData': modelUrl,
  '../common/Logger': loggerUrl,
  './GameDataService': moduleUrl(`export const GameDataDomain={}; export const GameDataService={
    getInstance:()=>({remoteVersion:()=>'',readText:async()=>'{}'}),
    readMetadataFile: async name => JSON.stringify(name==='AchievementGoal.json'?[{Id:1,Name:'test',Order:1}]:
      [1,2,3].map(id=>({Id:id,Goal:1,Title:'test',Description:'',Order:id,Reward:5}))) };`),
  '../common/Constants': moduleUrl('export const AppConstants={APP_VERSION:"test"};'),
});
const { AchievementService } = await import(serviceUrl);
const item = (id, status = 1, current = 30, timestamp = 0) => ({ id, status, current, timestamp });
const json = list => JSON.stringify({ info: { export_app: 'fixture', uiaf_version: 'v1.1' }, list });
const parse = list => UiafCodec.parse(json(list), 7);
const records = list => new Map(parse(list).map(record => [record.achId, record]));
function clearDb(seed=true) {
  db.exec('DELETE FROM achievement_entries;DELETE FROM achievement_archives');failAtBatch=0;
  if(seed)db.exec("INSERT INTO achievement_archives VALUES(7,'fixture',1,100)");
}

await test('completion depends on status, including completed records with unknown progress', () => {
  const values = parse([item(1, 1, 30), item(2, 2, 0), item(3, 3, 0), item(4, 0, 90)]);
  assert.deepEqual(values.map(AchievementRecord.isDone), [false, true, true, false]);
  assert.equal(AchievementRecord.isDone(undefined), false);
});
await test('UIAF exact round trip retains all statuses, unknown IDs, progress, and second timestamps', () => {
  const values = [item(4000000000, 1, 4294967295, 253402271999), item(1, -1, 0, -62135596800),
    item(2, 2, 30, 1700000000), item(3, 3, 0, 0)];
  const exported = JSON.parse(UiafCodec.export(parse(values), '1.2.3', 1800000000));
  assert.equal(exported.info.uiaf_version, 'v1.1');
  assert.deepEqual(exported.list, values.toSorted((a,b) => a.id-b.id));
  assert.deepEqual(UiafCodec.parse(JSON.stringify(exported), 7), parse(values).sort((a,b) => a.achId-b.achId));
});
await test('Windows-compatible UIAF allows absent or nullable export metadata and decimal integer strings', () => {
  const list = [{ id: '4294967295', status: -1, current: '42', timestamp: '-62135596800' }];
  for (const exportInfo of [{}, { export_app: null, export_app_version: null, export_timestamp: null },
    { export_timestamp: '1800000000' }]) {
    const text = JSON.stringify({ info: { uiaf_version: 'v1.1', ...exportInfo }, list });
    const [record] = UiafCodec.parse(text, 7);
    assert.deepEqual([record.achId, record.status, record.current, record.timestamp],
      [4294967295, -1, 42, -62135596800]);
    assert.equal(AchievementRecord.isDone(record), false);
  }
});
await test('reject malformed roots, missing fields, unsupported versions, duplicate IDs and invalid numbers', () => {
  const invalid = ['{', 'null', '[]', '{}', json({}), json([null]), json([[]]),
    JSON.stringify({info:{export_app:'fixture',uiaf_version:'v1.0'},list:[]}),
    JSON.stringify({info:{export_app:1,uiaf_version:'v1.1'},list:[]}), json([item(1), item(1)]),
    ...[{id:0},{id:'1e0'},{current:-1},{current:0.5},{status:-2},{status:4},{timestamp:1700000000000}]
      .map(patch => json([{...item(1),...patch}])),
    ...['id','current','status','timestamp'].map(field => {const value=item(1);delete value[field];return json([value]);})];
  invalid.forEach(text => assert.throws(() => UiafCodec.parse(text,7), undefined, text));
  assert.deepEqual(parse([]), []);
});
await test('Lazy, Aggressive and Overwrite preserve the upstream conflict semantics', () => {
  const existing = records([item(1,3,99,100), item(2,1,4,0)]);
  const incoming = parse([item(1,1,3,0), item(3,2,0,200)]);
  const lazy = UiafCodec.merge(existing, incoming);
  assert.deepEqual(lazy.map(r => [r.achId,r.status,r.current,r.timestamp]), [[1,3,99,100],[2,1,4,0],[3,2,0,200]]);
  const aggressive = UiafCodec.merge(existing, incoming, UiafImportStrategy.Aggressive);
  assert.deepEqual(aggressive.map(r => [r.achId,r.status,r.current]), [[1,1,3],[2,1,4],[3,2,0]]);
  const overwrite = UiafCodec.merge(existing, incoming, UiafImportStrategy.Overwrite);
  assert.deepEqual(overwrite.map(r => r.achId), [1,3]);
  assert.deepEqual(UiafCodec.merge(existing, [], UiafImportStrategy.Overwrite), []);
  assert.equal(existing.get(1).current, 99);
});
await test('service import/export and repository retain unfinished progress, stats count only completed', async () => {
  clearDb();
  const values = [item(1,1,30),item(2,2,0,100),item(3,3,100,200)];
  const result = await AchievementService.importUiaf(7,json(values));
  assert.equal(result.ok,true); assert.equal(result.mergedDone,2); assert.equal(result.mergedTotal,3);
  assert.deepEqual(JSON.parse(await AchievementService.exportUiaf(7)).list,values);
  const stats = await AchievementService.getOverallStats(7);
  assert.equal(stats.done,2); assert.equal(stats.total,3); assert.equal(stats.primogemsEarned,10);
  assert.equal((await AchievementService.getCategoryStats(7))[0].stats.done,2);
});
await test('invalid import never starts a database write and leaves the archive intact', async () => {
  clearDb(); await AchievementRepo.replaceRecords(7,parse([item(1,3,40,100)]));
  const before=transactionCount;
  const result=await AchievementService.importUiaf(7,json([item(2),{...item(3),status:8}]));
  assert.equal(result.ok,false); assert.equal(transactionCount,before);
  assert.equal((await AchievementRepo.getRecords(7)).get(1).current,40);
});
await test('failed second insertion chunk rolls back deletion and all earlier chunks', async () => {
  clearDb(); await AchievementRepo.replaceRecords(7,parse([item(999,3,40,100)]));
  failAtBatch=2;
  await assert.rejects(AchievementRepo.replaceRecords(7,parse(Array.from({length:501},(_,i)=>item(i+1)))),/disk failure/);
  failAtBatch=0;
  const saved=await AchievementRepo.getRecords(7);
  assert.equal(saved.size,1); assert.equal(saved.get(999).current,40);
});
await test('manual checking and unchecking preserves known progress', async () => {
  clearDb(); await AchievementRepo.replaceRecords(7,parse([item(1,1,30,0)]));
  assert.equal(await AchievementService.toggle(7,1),true);
  let saved=(await AchievementRepo.getRecords(7)).get(1);
  assert.equal(saved.current,30); assert.equal(saved.status,3);
  await AchievementRepo.setRecord(7,1,false,0);
  saved=(await AchievementRepo.getRecords(7)).get(1);
  assert.equal(saved.current,30); assert.equal(saved.status,0); assert.equal(saved.timestamp,0);
});
await test('archive selection and writes publish dashboard changes even when completion count stays the same', async () => {
  clearDb(false);
  const revision = () => appStorage.get('achievementDataVersion') ?? 0;
  const initial = revision();
  assert.deepEqual(await AchievementService.getArchives(), []);
  await AchievementService.createArchive('first');
  await AchievementService.createArchive('second');
  const [first, second] = await AchievementService.getArchives();
  assert.equal(second.isSelected, true);
  await AchievementService.selectArchive(first.id);
  assert.equal((await AchievementService.getArchives())[0].isSelected, true);
  await AchievementService.importUiaf(first.id, json([item(1, 3)]), UiafImportStrategy.Overwrite);
  await AchievementService.importUiaf(first.id, json([item(2, 3)]), UiafImportStrategy.Overwrite);
  const records = await AchievementService.getRecords(first.id);
  assert.equal(AchievementRecord.isDone(records.get(1)), false);
  assert.equal(AchievementRecord.isDone(records.get(2)), true);
  await AchievementService.setCompleted(first.id, 1, true);
  assert.equal(revision(), initial + 6);
  await AchievementService.deleteArchive(first.id);
  assert.equal((await AchievementService.getArchives())[0].isSelected, true);
  await AchievementService.deleteArchive(second.id);
  assert.deepEqual(await AchievementService.getArchives(), []);
  assert.equal(revision(), initial + 8);
});
await test('archive writes reject stale IDs and are atomic across row replacement, selection and deletion failures', async () => {
  clearDb(false);
  await AchievementService.createArchive('one');
  await AchievementService.createArchive('two');
  await AchievementService.createArchive('three');
  const [first, second, third] = await AchievementService.getArchives();
  await AchievementService.setCompleted(second.id, 12, true);
  const version = () => appStorage.get('achievementDataVersion');
  const snapshot = () => [
    db.prepare('SELECT * FROM achievement_archives ORDER BY id').all(),
    db.prepare('SELECT * FROM achievement_entries ORDER BY id').all(),version(),
  ];
  const original = snapshot();
  await assert.rejects(AchievementService.createArchive('  two '), /同名/);
  await assert.rejects(AchievementService.selectArchive(777), /已变更/);
  await assert.rejects(AchievementService.deleteArchive(777), /已变更/);
  await assert.rejects(AchievementRepo.setRecord(777, 12, true, 300), /已变更/);
  await assert.rejects(AchievementRepo.replaceRecords(777, parse([item(1)])), /已变更/);
  assert.deepEqual(snapshot(),original);

  db.exec(`CREATE TRIGGER fail_select BEFORE UPDATE OF is_selected ON achievement_archives
    WHEN NEW.is_selected=1 BEGIN SELECT RAISE(ABORT,'injected selection failure'); END`);
  await assert.rejects(AchievementService.selectArchive(first.id), /selection failure/);
  await assert.rejects(AchievementService.createArchive('four'), /selection failure/);
  await assert.rejects(AchievementService.deleteArchive(third.id), /selection failure/);
  assert.deepEqual(snapshot(),original);
  db.exec('DROP TRIGGER fail_select');
  db.exec(`CREATE TRIGGER fail_delete BEFORE DELETE ON achievement_archives
    BEGIN SELECT RAISE(ABORT,'injected parent deletion failure'); END`);
  await assert.rejects(AchievementService.deleteArchive(second.id), /parent deletion failure/);
  assert.deepEqual(snapshot(),original);
  db.exec('DROP TRIGGER fail_delete');

  db.prepare('UPDATE achievement_archives SET created_at=created_at+1 WHERE id=?').run(second.id);
  const replaced=snapshot();
  await assert.rejects(AchievementService.selectArchive(second.id,second), /已变更/);
  await assert.rejects(AchievementService.deleteArchive(second.id,second), /已变更/);
  await assert.rejects(AchievementService.setCompleted(second.id,3,true,second), /已变更/);
  await assert.rejects(AchievementService.importUiaf(second.id,json([item(3)]),UiafImportStrategy.Overwrite,second), /已变更/);
  assert.deepEqual(snapshot(),replaced);
  await AchievementService.deleteArchive(second.id);
  assert.equal((await AchievementService.getArchives()).find(x=>x.isSelected).id,third.id,'deleting an inactive archive preserves selection');
  assert.equal((await AchievementRepo.getRecords(second.id)).size,0);
  await AchievementService.deleteArchive(third.id,third);
  assert.equal((await AchievementService.getArchives()).find(x=>x.isSelected).id,first.id);
});
await test('concurrent UIAF merges cannot overwrite each other or two matching archive names',async()=>{
  clearDb();
  const before=transactionCount;
  const copies=await Promise.all([AchievementService.importUiaf(7,json([item(2,3,10)])),
    AchievementService.importUiaf(7,json([item(3,2,8)]))]);
  assert.ok(copies.every(result=>result.ok));assert.equal(transactionCount,before+2);
  assert.equal((await AchievementRepo.getRecords(7)).size,2);
  const created=await Promise.allSettled([AchievementService.createArchive('same'),AchievementService.createArchive('same')]);
  assert.deepEqual(created.map(r=>r.status),['fulfilled','rejected']);
  assert.equal((await AchievementService.getArchives()).filter(a=>a.name==='same').length,1);
});
await test('home reads 100 archives in two queries, matches detail status and keeps only two recent known entries',async()=>{
  clearDb(false);
  const archive=db.prepare('INSERT INTO achievement_archives VALUES(?,?,?,?)');
  const add=db.prepare('INSERT INTO achievement_entries(archive_id,ach_id,current,status,timestamp) VALUES (?,?,0,?,?)');
  db.exec('BEGIN');
  for(let id=1;id<=100;id++){
    archive.run(id,'entry '+id,id===3?1:0,id);
    if(id===99) continue;
    for(let k=0;k<100;k++)add.run(id,k+10,3,10000+k);
    add.run(id,3,3,253402300799);add.run(id,2,2,100);add.run(id,1,3,100);
    if(id===1)add.run(id,1,0,0);
  }
  db.exec('COMMIT');
  const before=queries, released=closedStreams;
  const pages=await AchievementService.getArchiveSummaries();
  assert.equal(queries-before,2);assert.equal(closedStreams-released,1);
  assert.equal(pages.length,100);assert.equal(pages[2].archive.isSelected,true);
  assert.equal(pages[0].stats.done,2);assert.equal(pages[0].stats.primogemsEarned,10);
  assert.deepEqual(pages[0].recent.map(row=>[row.entry.id,row.timestamp]),[[2,100],[3,0]]);
  assert.deepEqual(pages[1].recent.map(row=>[row.entry.id,row.timestamp]),[[1,100],[2,100]]);
  assert.equal(pages[98].stats.total,3);assert.equal(pages[98].stats.done,0);
  assert.equal(pages[98].recent.length,0);assert.equal(pages[99].stats.done,3);
  for(const page of [pages[0],pages[1],pages[98],pages[99]]){
    const detail=await AchievementService.getOverallStats(page.archive.id);
    assert.deepEqual(page.stats,detail);
  }
  assert.ok(db.prepare('EXPLAIN QUERY PLAN '+lastScan).all().every(row=>!row.detail.includes('TEMP B-TREE')));
  const visits=[];
  await AchievementRepo.visitCompletions(()=>visits.length<2,(id)=>visits.push(id));
  assert.deepEqual(visits,[1,2]);assert.equal(closedStreams-released,2);
  await assert.rejects(AchievementRepo.visitCompletions(()=>true,()=>{throw Error('render discarded');}),/discarded/);
  assert.equal(closedStreams-released,3);
});
