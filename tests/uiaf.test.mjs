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
const slicesUrl = await etsUrl('model/InterchangeJson.ets');
const modelUrl = await etsUrl('model/AchievementData.ets', {'./InterchangeJson':slicesUrl});
const { AchievementCompletion, AchievementRecord, UiafCodec, UiafImportStrategy, UiafChanges } = await import(modelUrl);

const db = new DatabaseSync(':memory:');
db.exec(`CREATE TABLE achievement_entries (id INTEGER PRIMARY KEY AUTOINCREMENT, archive_id INTEGER, ach_id INTEGER, current INTEGER, status INTEGER, timestamp INTEGER)`);
db.exec(`CREATE TABLE achievement_archives (id INTEGER PRIMARY KEY, name TEXT, is_selected INTEGER, created_at INTEGER)`);
db.exec('CREATE INDEX idx_achievement_entries_archive ON achievement_entries(archive_id)');
const dbSource=await readFile(new URL('data/db/RelationalStoreHelper.ets',root),'utf8');
const indexSql=dbSource.match(/CREATE INDEX IF NOT EXISTS idx_achievement_entries_lookup ON achievement_entries \([^)]+\)/);
assert.ok(indexSql);db.exec(indexSql[0]);
let queries=0,closedStreams=0,lastScan='',entryRowsRead=0,lastLookup;
const appStorage = new Map();
globalThis.AppStorage = { get: key => appStorage.get(key), setOrCreate: (key, value) => appStorage.set(key, value) };
let batchCalls = 0, batchRows = 0, deletedRows = 0;
let failAtBatch = 0;
let transactionCount = 0;
let writeTail=Promise.resolve(), writeHook;
const txStats={commit:0,rollback:0,open:0,close:0,batches:[]};
class Predicates {
  constructor(table) { this.table = table; this.fields = []; this.values = []; }
  equalTo(field, value) { this.fields.push(`${field} = ?`); this.values.push(value); return this; }
  and() { return this; }
  orderByAsc(field) { this.order = ` ORDER BY ${field}`; return this; }
  orderByDesc(field) { this.order = ` ORDER BY ${field} DESC`; return this; }
  limitAs(size) { this.limit = ` LIMIT ${size}`; return this; }
  where() { return this.fields.length ? ` WHERE ${this.fields.join(' AND ')}` : ''; }
}
function insert(values, table = 'achievement_entries') {
  const keys = Object.keys(values);
  return db.prepare(`INSERT INTO ${table} (${keys.join(',')}) VALUES (${keys.map(() => '?').join(',')})`).run(...Object.values(values));
}
const store = {
  // A single SQLite writer mirrors the independent IMMEDIATE transactions used on device.
  async createTransaction(options) {
    assert.equal(options.transactionType,1);
    const prior=writeTail,done=Promise.withResolvers();
    writeTail=done.promise;
    await prior;
    transactionCount++;batchCalls=0;
    db.exec('BEGIN IMMEDIATE');
    await writeHook?.('begin');
    return {
      async query(pred,columns){
        const rs=store.querySync(pred);
        txStats.open++;
        let closed=false;
        rs.close=()=>{assert.equal(closed,false);closed=true;txStats.close++;};
        if(pred.table==='achievement_entries')assert.deepEqual(columns,['id','ach_id','current','status','timestamp']);
        await writeHook?.(pred.table);
        return rs;
      },
      async delete(pred){
        const count=store.deleteSync(pred);
        await writeHook?.('delete');
        return count;
      },
      async batchInsert(table,rows){
        assert.equal(table,'achievement_entries');
        assert.ok(rows.length>0&&rows.length<=500);
        assert.ok(rows.every(row=>('id' in row)===('id' in rows[0])),'do not mix explicit IDs and new rows');
        txStats.batches.push(rows.length);
        const count=store.batchInsertSync(table,rows);
        return (await writeHook?.('write'))??count;
      },
      async commit(){
        await writeHook?.('commit');
        store.commit();txStats.commit++;done.resolve();
      },
      async rollback(){store.rollBack();txStats.rollback++;done.resolve();},
    };
  },
  async querySql(sql,values=[]) {
    queries++;lastScan=sql;
    const result=db.prepare(sql);result.setReturnArrays(true);
    const columns=result.columns().map(column=>column.name);
    const rows=result.all(...values);let index=-1,closed=false;
    return {goToNextRow(){assert.equal(closed,false);return ++index<rows.length;},
      getColumnIndex:name=>columns.indexOf(name),isColumnNull:i=>rows[index][i]===null,
      getLong:i=>rows[index][i],close(){assert.equal(closed,false);closed=true;closedStreams++;}};
  },
  querySync(pred) {
    queries++;
    const statement=`SELECT * FROM ${pred.table}${pred.where()}${pred.order ?? ''}${pred.limit ?? ''}`;
    if(pred.table==='achievement_entries' && pred.limit)lastLookup={statement,values:pred.values.slice()};
    const rows=db.prepare(statement).all(...pred.values);
    if(pred.table==='achievement_entries')entryRowsRead+=rows.length;
    let index=-1;
    return { goToNextRow:()=>++index<rows.length,getColumnIndex:name=>name,
      getLong:name=>rows[index][name],getString:name=>rows[index][name],close(){} };
  },
  beginTransaction() { transactionCount++; batchCalls = 0; db.exec('BEGIN'); },
  commit() { db.exec('COMMIT'); },
  rollBack() { db.exec('ROLLBACK'); },
  deleteSync(pred) {
    const changed=Number(db.prepare(`DELETE FROM ${pred.table}${pred.where()}`).run(...pred.values).changes);
    if(pred.table==='achievement_entries')deletedRows+=changed;
    return changed;
  },
  batchInsertSync(table, values) {
    batchCalls++;
    if (batchCalls === failAtBatch) throw new Error('injected disk failure');
    for(const value of values){
      batchRows++;
      const columns=Object.keys(value);
      db.prepare(`INSERT OR REPLACE INTO ${table} (${columns.join(',')}) VALUES (${columns.map(()=>'?').join(',')})`).run(...Object.values(value));
    }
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
const restoreUrl = await etsUrl('data/db/DatabaseRestoreState.ets');
const { DatabaseRestoreState: restore } = await import(restoreUrl);
const repoUrl = await etsUrl('data/repo/AchievementRepo.ets', {
  '@kit.ArkData': moduleUrl('export const relationalStore = {RdbPredicates:globalThis.__uiafTest.Predicates,TransactionType:{IMMEDIATE:1}};'),
  '../db/DatabaseRestoreState': restoreUrl,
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
    readJson: async name => name==='AchievementGoal.json'?[{Id:1,Name:'test',Order:1}]:
      [1,2,3].map(id=>({Id:id,Goal:1,Title:'test',Description:'',Order:id,Reward:5})) };`),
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
  writeHook=undefined;txStats.batches=[];
  db.exec('DELETE FROM achievement_entries;DELETE FROM achievement_archives');failAtBatch=0;
  if(seed)db.exec("INSERT INTO achievement_archives VALUES(7,'fixture',1,100)");
}

await test('a delayed empty archive list cannot announce a new install after restore',async()=>{
  clearDb(false);
  const query=helper.query,gate=Promise.withResolvers();
  try {
    helper.query=async pred=>{const rows=await query(pred);await gate.promise;return rows;};
    const reading=AchievementRepo.getAllArchives();
    restore.begin();clearDb();restore.finish(true);gate.resolve();
    await assert.rejects(reading,/已变更/);
  } finally {helper.query=query;}
  assert.equal((await AchievementRepo.getAllArchives()).length,1);
});
await test('duplicate UIAF keys, duplicate lists and precision-losing numeric tokens never start replacement',async()=>{
  clearDb();const start=transactionCount;
  const original=json([item(11,2,17,110)]);
  const invalid=[
    original.replace('"id":11','"id":91,"\\u0069d":11'),
    original.replace('"current":17','"current":17,"current":0'),
    original.replace('"list":','"list":[],"list":'),
    original.replace('"uiaf_version":','"uiaf_version":"v1.0","uiaf_version":'),
    original.replace('"current":17','"current":17.000000000000001'),
    original.replace('"timestamp":110','"timestamp":1.10e2'),
  ];
  for(const text of invalid){
    assert.notEqual(text,original);const result=await AchievementService.importUiaf(7,text,UiafImportStrategy.Overwrite);
    assert.equal(result.ok,false);
  }
  assert.equal(transactionCount,start);
});

function prepareBulkImport(){
  clearDb();
  db.exec("INSERT INTO achievement_archives VALUES (8,'other',0,110)");
  for(const [archive_id,ach_id,current] of [[7,1,18],[7,1,31],[7,2,42],[7,9000,5],[8,1,96]]){
    insert({archive_id,ach_id,status:1,current,timestamp:0});
  }
  return parse(Array.from({length:2049},(_,i)=>item(i+1,i%2?3:2,i+211,1700000000+i)));
}
const physicalRows=()=>db.prepare('SELECT * FROM achievement_entries ORDER BY id').all();
await test('2049 input rows use one commit and preserve each strategy, selected owner and historical duplicates',async()=>{
  for(const strategy of [UiafImportStrategy.Lazy,UiafImportStrategy.Aggressive,UiafImportStrategy.Overwrite]){
    const rows=prepareBulkImport(),[owner]=await AchievementRepo.getAllArchives();
    const prior=await AchievementRepo.getRecords(7,owner),before=physicalRows(),events=[];
    const starts=transactionCount,commits=txStats.commit,rollbacks=txStats.rollback;
    const version=appStorage.get('achievementDataVersion')??0;
    const result=await AchievementService.commitUiaf(7,rows,strategy,owner,prior,new Set([1,2,3]),()=>true,stage=>{
      events.push([stage.processed,stage.total,stage.committing]);
      assert.equal(txStats.commit,commits,'do not publish a receipt before COMMIT');
      assert.equal(appStorage.get('achievementDataVersion')??0,version);
    });
    assert.deepEqual(events,[0,500,1000,1500,2000,2049,2049].map((n,i)=>[n,2049,i===6]));
    assert.equal(transactionCount,starts+1);assert.equal(txStats.commit,commits+1);assert.equal(txStats.rollback,rollbacks);
    assert.equal(appStorage.get('achievementDataVersion'),version+1);
    assert.equal(txStats.open,txStats.close);
    const after=physicalRows(),expected=UiafCodec.merge(prior,rows,strategy);
    assert.deepEqual([...await AchievementRepo.getRecords(7)].sort((a,b)=>a[0]-b[0]),expected.map(row=>[row.achId,row]));
    assert.deepEqual(after.find(row=>row.archive_id===8),before.find(row=>row.archive_id===8));
    assert.equal(result.added,2047);
    assert.equal(result.updated,strategy===UiafImportStrategy.Lazy?0:2);
    assert.equal(result.removed,strategy===UiafImportStrategy.Overwrite?1:0);
    assert.equal(result.visibleDone,strategy===UiafImportStrategy.Lazy?1:3);
    const duplicate=after.filter(row=>row.archive_id===7 && row.ach_id===1);
    if(strategy===UiafImportStrategy.Overwrite){
      assert.equal(duplicate.length,1);assert.equal(duplicate[0].current,211);
    }else{
      assert.equal(duplicate.length,2);
      assert.deepEqual(duplicate[0],before[0]);
      assert.equal(duplicate[1].id,before[1].id);
      assert.equal(duplicate[1].current,strategy===UiafImportStrategy.Lazy?31:211);
    }
  }
});
await test('cancellation before commit, owner loss and failed UIAF writes roll back every batch',async()=>{
  for(const stage of ['begin','achievement_archives','achievement_entries','delete','write','first progress',
    'last progress','restore','new database','missing row','late conflict','batch failure','commit failure']){
    const rows=prepareBulkImport(),[owner]=await AchievementRepo.getAllArchives();
    const previous=await AchievementRepo.getRecords(7,owner);
    const strategy=stage==='late conflict'?UiafImportStrategy.Aggressive:UiafImportStrategy.Overwrite;
    if(stage==='late conflict')insert({archive_id:7,ach_id:2001,status:2,current:61,timestamp:1});
    const before=physicalRows(),version=appStorage.get('achievementDataVersion');
    const starts=transactionCount,commits=txStats.commit,rollbacks=txStats.rollback;
    let active=true;
    if(stage==='batch failure')failAtBatch=3;
    writeHook=phase=>{
      if(phase===stage)active=false;
      if(phase==='commit' && stage==='commit failure')throw Error('commit failed');
      if(phase!=='write'||batchCalls!==2)return;
      if(stage==='missing row')return 499;
      if(stage==='restore')restore.begin();
      if(stage==='new database'){restore.begin();restore.finish(true);}
    };
    try {
      await assert.rejects(AchievementService.commitUiaf(7,rows,strategy,owner,previous,new Set([1,2,3]),()=>active,
        progress=>{
          if(stage==='first progress'&&progress.processed===500)active=false;
          if(stage==='last progress'&&!progress.committing&&progress.processed===2049)active=false;
        }),/取消|已变更|还原|不完整|进度已变化|disk failure|commit failed/,stage);
    } finally {
      writeHook=undefined;failAtBatch=0;
      if(stage==='restore')restore.finish(false);
    }
    assert.deepEqual(physicalRows(),before,stage);
    assert.equal(transactionCount,starts+1,stage);
    assert.equal(txStats.commit,commits,stage);assert.equal(txStats.rollback,rollbacks+1,stage);
    assert.equal(txStats.open,txStats.close,stage);assert.equal(appStorage.get('achievementDataVersion'),version,stage);
    if(stage==='late conflict')assert.ok(txStats.batches.length>0,'a conflict in the fifth input chunk reverses earlier batches');
  }
});
await test('UIAF validates cross-batch duplicates and rejects a selection change before the first write',async()=>{
  const rows=prepareBulkImport(),[owner]=await AchievementRepo.getAllArchives();
  const before=physicalRows(),previous=await AchievementRepo.getRecords(7,owner),starts=transactionCount;
  await assert.rejects(AchievementService.commitUiaf(7,[...rows,rows[0]],UiafImportStrategy.Overwrite,owner,previous),/重复/);
  assert.equal(transactionCount,starts);
  db.exec('UPDATE achievement_archives SET is_selected=1-is_selected');
  await assert.rejects(AchievementService.commitUiaf(7,rows,UiafImportStrategy.Overwrite,owner,previous),/已变更/);
  assert.equal(txStats.batches.length,0);assert.deepEqual(physicalRows(),before);
  assert.equal(txStats.open,txStats.close);
});
await test('review counts match actual changes and preserve the identities of unrelated achievement records',async()=>{
  clearDb();
  const original=Array.from({length:2000},(_,i)=>item(i+1,3,i+1,1700000000+i));
  await AchievementService.importUiaf(7,json(original));batchRows=deletedRows=0;
  const row=id=>db.prepare('SELECT * FROM achievement_entries WHERE ach_id=? ORDER BY id DESC LIMIT 1').get(id);
  const keep=row(1),edited=row(77);
  const preview=await AchievementRepo.getRecords(7);
  const incoming=parse([item(77,1,9,0),item(2001,2,0,100)]);
  const update=new UiafChanges();update.describe(preview,incoming,UiafImportStrategy.Aggressive);
  assert.deepEqual([update.added,update.updated,update.removed,update.regressed,update.mergedDone,update.mergedTotal],
    [1,1,0,1,2000,2001]);
  incoming[0].id=keep.id;incoming[1].id=keep.id;
  const actual=await AchievementService.commitUiaf(7,incoming,UiafImportStrategy.Aggressive,undefined,preview);
  for(const key of ['added','updated','removed','regressed','mergedDone','mergedTotal'])assert.equal(actual[key],update[key]);
  assert.equal(batchRows,2);assert.equal(deletedRows,0);assert.deepEqual(row(1),keep);assert.equal(row(77).id,edited.id);
  assert.equal(row(77).status,1);assert.equal(row(2001).status,2);
  const revision=appStorage.get('achievementDataVersion');
  await AchievementService.importUiaf(7,json([item(1,0,0)]),UiafImportStrategy.Lazy);
  assert.equal(batchRows,2);assert.equal(deletedRows,0);assert.equal(appStorage.get('achievementDataVersion'),revision);
  await AchievementService.importUiaf(7,json([item(3001,1,7)]),UiafImportStrategy.Lazy);
  assert.equal(batchRows,3);assert.equal(deletedRows,0);assert.deepEqual(row(1),keep);
  assert.equal(row(3001).current,7);
});

await test('stale reviewed merges reject changes only in their write set and a failed second batch restores the first',async()=>{
  clearDb();await AchievementRepo.replaceRecords(7,parse([item(2,2,5),item(3,1,2)]));
  const before=await AchievementRepo.getRecords(7);
  const incoming=parse([item(2,3,9),item(4,1,2)]);
  await AchievementService.setCompleted(7,3,true);
  await assert.rejects(AchievementService.commitUiaf(7,incoming,UiafImportStrategy.Overwrite,undefined,before),/进度已变化/);
  const successful=await AchievementService.commitUiaf(7,incoming,UiafImportStrategy.Aggressive,undefined,before);
  assert.equal(successful.ok,true);assert.equal((await AchievementRepo.getRecords(7)).get(3).status,3);
  await assert.rejects(AchievementService.commitUiaf(7,incoming,UiafImportStrategy.Aggressive,undefined,before),/进度已变化/);
  const fresh=await AchievementRepo.getRecords(7);
  const changes=parse([item(2,0,4),item(66,1,0)]);
  failAtBatch=2;
  try {await assert.rejects(AchievementService.commitUiaf(7,changes,UiafImportStrategy.Aggressive,undefined,fresh),/disk failure/);}
  finally{failAtBatch=0;}
  assert.deepEqual(await AchievementRepo.getRecords(7),fresh);
  await AchievementService.importUiaf(7,json([item(66,1,1)]));
  await assert.rejects(AchievementService.commitUiaf(7,changes,UiafImportStrategy.Aggressive,undefined,fresh),/进度已变化/);
  await assert.rejects(AchievementService.commitUiaf(7,changes,UiafImportStrategy.Overwrite,undefined,fresh),/进度已变化/);
  await assert.rejects(AchievementService.commitUiaf(7,changes,UiafImportStrategy.Lazy,undefined,fresh),/进度已变化/);
  const all=await AchievementRepo.getRecords(7);
  const summary=new UiafChanges();summary.describe(all,[],UiafImportStrategy.Overwrite);
  assert.equal(summary.removed,4);assert.equal(summary.mergedTotal,0);
  const wrong=parse([item(1)]);wrong[0].archiveId=8;
  await assert.rejects(AchievementService.commitUiaf(7,wrong,UiafImportStrategy.Lazy),/归属/);
});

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
await test('project known completions without dropping unknown records on any UIAF import path',async()=>{
  for(const strategy of [0,1,2]){
    clearDb();
    const initial=[item(1,2),item(2,1),item(3,3),item(9999,2)];
    const incoming=[item(1,0),item(2,2),item(8888,3)];
    await AchievementRepo.replaceRecords(7,parse(initial));
    const expected=UiafCodec.merge(records(initial),parse(incoming),strategy);
    const result=await AchievementService.importUiaf(7,json(incoming),strategy);
    const page=await AchievementService.getOverallStats(7);
    assert.equal(result.visibleDone,page.done);assert.equal(result.visibleTotal,page.total);
    assert.equal(result.visibleDone,strategy===2?1:2);
    assert.equal(result.unknownCount,1);
    assert.equal(result.mergedDone,expected.filter(row=>row.status>=2).length);
    assert.ok(result.message.includes('已完成 '+page.done+' 项'));
    const persisted=JSON.parse(await AchievementService.exportUiaf(7)).list;
    assert.deepEqual(persisted.map(row=>row.id),expected.map(row=>row.achId));
    assert.equal(persisted.find(row=>row.id===8888).status,3);
  }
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
await test('busy restore rejects all achievement writes before SQLite, rollback keeps the reviewed absence valid',async()=>{
  clearDb();
  const version=()=>appStorage.get('achievementDataVersion')??0;
  const [owner]=await AchievementService.getArchives();
  const reviewed=await AchievementRepo.getRecords(7,owner);
  const previous=new AchievementCompletion(version(),undefined,owner.restoreVersion);
  const incoming=parse([item(42,1,19)]);
  const operations=[
    ()=>AchievementService.createArchive('new'),
    ()=>AchievementService.selectArchive(7,owner),
    ()=>AchievementService.deleteArchive(7,owner),
    ()=>AchievementService.setCompleted(7,42,true,owner,previous),
    ()=>AchievementRepo.replaceRecords(7,incoming),
    ()=>AchievementService.commitUiaf(7,incoming,UiafImportStrategy.Overwrite,owner,reviewed,new Set([42])),
    ()=>AchievementRepo.createWithRecords('new',incoming),
  ];
  const start=transactionCount, reads=queries, before=version();
  restore.begin();
  try {
    for(const run of operations)await assert.rejects(run(),error=>error.restoring===true);
    assert.equal(transactionCount,start);assert.equal(queries,reads);assert.equal(version(),before);
  } finally { restore.finish(false); }
  const saved=await AchievementService.setCompleted(7,42,true,owner,previous);
  assert.equal(saved.record.status,3);assert.equal(saved.restoreVersion,owner.restoreVersion);
  assert.equal(transactionCount,start+1);assert.equal(version(),before+1);
  console.log('HOST_ACHIEVEMENT_RESTORE_BUSY',JSON.stringify({refused:operations.length,
    busyTransactions:transactionCount-start-1,acceptedAfterRollback:version()-before}));
});
await test('identical headers and target values cannot revive a stale UIAF review or delayed toggle',async()=>{
  clearDb();
  const [owner]=await AchievementService.getArchives();
  const empty=await AchievementRepo.getRecords(7,owner);
  const incoming=parse([item(42,1,19)]);
  const originalQuery=helper.query, originalKnown=AchievementService.knownAchievementIds;
  const gate=Promise.withResolvers();
  const start=transactionCount, before=appStorage.get('achievementDataVersion');
  try {
    helper.query=async pred=>{const rows=await originalQuery(pred);await gate.promise;return rows;};
    AchievementService.knownAchievementIds=async()=>{await gate.promise;return new Set([42]);};
    const listing=AchievementRepo.getAllArchives();
    const toggling=AchievementService.toggle(7,42);
    const importing=AchievementService.commitUiaf(7,incoming,UiafImportStrategy.Lazy);
    restore.begin();
    clearDb(); // Same ID, name, timestamp and selection. Even the absence of achievement 42 is unchanged.
    restore.finish(true);
    gate.resolve();
    const [delayed]=await listing;
    assert.equal(delayed.restoreVersion,owner.restoreVersion);
    await assert.rejects(toggling,/已变更/);await assert.rejects(importing,/已变更/);
    await assert.rejects(AchievementService.setCompleted(7,42,true,delayed),/已变更/);
    await assert.rejects(AchievementService.deleteArchive(7,owner),/已变更/);
    await assert.rejects(AchievementService.selectArchive(7,owner),/已变更/);
    await assert.rejects(AchievementService.commitUiaf(7,incoming,UiafImportStrategy.Lazy,undefined,empty),/已变更/);
    assert.equal(transactionCount,start);assert.equal(appStorage.get('achievementDataVersion'),before);
    assert.equal(db.prepare('SELECT COUNT(*) AS n FROM achievement_entries').get().n,0);
  } finally { helper.query=originalQuery;AchievementService.knownAchievementIds=originalKnown; }
  const [fresh]=await AchievementService.getArchives();
  assert.equal(fresh.restoreVersion,owner.restoreVersion+1);
  const saved=await AchievementService.setCompleted(7,42,true,fresh);
  assert.equal(saved.record.status,3);assert.equal(transactionCount,start+1);
  restore.begin();restore.finish(true);
  await assert.rejects(AchievementService.setCompleted(7,42,false,undefined,saved),/已变更/);
  assert.equal(transactionCount,start+1,'an earlier committed result also belongs to its original database');
});
await test('a new archive rolls back if restore wins while waiting for the transaction or a batch',async()=>{
  const original=store.createTransaction;
  try {
    for(const stage of ['begin','batch']){
      clearDb();
      const entered=Promise.withResolvers(),release=Promise.withResolvers();
      const pause=async step=>{if(step===stage){entered.resolve();await release.promise;}};
      let commits=0,rollbacks=0;
      store.createTransaction=async()=>{
        await pause('begin');store.beginTransaction();
        return {query:async pred=>store.querySync(pred),
          insert:async(table,row)=>store.insertSync(table,row),
          batchInsert:async(table,batch)=>{const count=store.batchInsertSync(table,batch);await pause('batch');return count;},
          commit:async()=>{commits++;store.commit();},rollback:async()=>{rollbacks++;store.rollBack();}};
      };
      const pending=AchievementRepo.createWithRecords('pending',parse([item(17,1,5)]));
      await entered.promise;
      restore.begin();
      if(stage==='begin')restore.finish(true);
      release.resolve();
      try {await assert.rejects(pending,/还原|已变更/);}
      finally {if(stage==='batch')restore.finish(false);}
      assert.equal(commits,0);assert.equal(rollbacks,1);
      assert.equal(db.prepare('SELECT COUNT(*) AS n FROM achievement_archives').get().n,1);
      assert.equal(db.prepare('SELECT COUNT(*) AS n FROM achievement_entries').get().n,0);
    }
  } finally {store.createTransaction=original;}
});
await test('reviewed completion returns the committed row with a bounded read and preserves earlier physical duplicates',async()=>{
  clearDb();
  db.exec(`WITH RECURSIVE ids(id) AS (VALUES(1) UNION ALL SELECT id+1 FROM ids WHERE id<2000)
    INSERT INTO achievement_entries(archive_id,ach_id,current,status,timestamp) SELECT 7,id,12,1,0 FROM ids`);
  insert({archive_id:7,ach_id:1001,current:37,status:1,timestamp:253402271999});
  const [archive]=await AchievementService.getArchives();
  const version=()=>appStorage.get('achievementDataVersion')??0;
  const reviewed=new AchievementCompletion(version(),(await AchievementService.getRecords(7,archive)).get(1001));
  const physical=()=>db.prepare('SELECT * FROM achievement_entries WHERE archive_id=7 AND ach_id=1001 ORDER BY id').all();
  const rows=physical(), start=queries, rowStart=entryRowsRead, initial=version(), transactions=transactionCount;
  const completion=await AchievementService.setCompleted(7,1001,true,archive,reviewed);
  assert.equal(completion.version,initial+1);
  assert.equal(completion.record.current,37);assert.equal(completion.record.status,3);
  assert.ok(completion.record.timestamp>0);assert.equal(completion.record.timestamp,physical()[1].timestamp);
  assert.deepEqual(physical()[0],rows[0]);assert.equal(physical()[1].id,rows[1].id);
  assert.equal(reviewed.record.timestamp,253402271999,'the original UIAF sentinel remains part of the old snapshot');
  const undone=await AchievementService.setCompleted(7,1001,false,archive,completion);
  assert.equal(undone.version,initial+2);assert.equal(undone.record.status,0);
  assert.equal(undone.record.current,37);assert.equal(undone.record.timestamp,0);
  assert.equal(queries-start,6);assert.equal(entryRowsRead-rowStart,4);
  assert.equal(transactionCount-transactions,2);
  assert.deepEqual(lastLookup.values,[7,1001]);
  const plan=db.prepare('EXPLAIN QUERY PLAN '+lastLookup.statement).all(...lastLookup.values).map(row=>row.detail);
  assert.ok(plan.some(line=>/SEARCH achievement_entries USING INDEX idx_achievement_entries_lookup \(archive_id=\? AND ach_id=\?\)/.test(line)),plan);
  assert.ok(plan.every(line=>!/TEMP B-TREE|SCAN achievement_entries/.test(line)),plan);
  console.log('HOST_ACHIEVEMENT_INDEX',JSON.stringify(plan));
  console.log('HOST_ACHIEVEMENT_SQL',JSON.stringify({goals:2000,taps:2,queries:queries-start,
    entryRowsRead:entryRowsRead-rowStart,transactions:transactionCount-transactions,publications:version()-initial}));
  const missing=new AchievementCompletion(version());
  const created=await AchievementService.setCompleted(7,3001,true,archive,missing);
  assert.equal(created.record.current,0);assert.equal(created.record.status,3);assert.equal(created.record.achId,3001);
  assert.equal(created.record.archiveId,7);
  const count=transactionCount;
  await assert.rejects(AchievementService.setCompleted(7,1001,true,archive,undone),/变更/);
  assert.equal(transactionCount,count,'a newer published version refuses a stale write before starting SQLite');
});
await test('concurrent progress, absent rows, changed owners and write faults never publish a stale completion',async()=>{
  clearDb();
  const [owner]=await AchievementService.getArchives();
  const version=()=>appStorage.get('achievementDataVersion')??0;
  const initial=version();
  const absent=new AchievementCompletion(initial);
  insert({archive_id:7,ach_id:42,current:31,status:1,timestamp:0});
  const snapshot=()=>db.prepare('SELECT * FROM achievement_entries ORDER BY id').all();
  const capture=async()=>new AchievementCompletion(version(),(await AchievementService.getRecords(7,owner)).get(42));
  const refuse=async(expected,error)=>{
    const before=snapshot();
    await assert.rejects(AchievementService.setCompleted(7,42,true,owner,expected),error);
    assert.deepEqual(snapshot(),before);assert.equal(version(),initial);
  };
  await refuse(absent,/变化/);
  for(const change of ['current=61','timestamp=23','status=2']){
    const prior=await capture();
    db.exec('UPDATE achievement_entries SET '+change+' WHERE ach_id=42');
    await refuse(prior,/变化/);
  }
  db.exec('UPDATE achievement_entries SET status=1 WHERE ach_id=42');
  const previous=await capture();
  db.exec('UPDATE achievement_archives SET is_selected=0 WHERE id=7');
  await refuse(previous,/变更/);
  db.exec('UPDATE achievement_archives SET is_selected=1 WHERE id=7');
  db.exec("CREATE TRIGGER failed_toggle BEFORE UPDATE ON achievement_entries BEGIN SELECT RAISE(ABORT,'disk failure'); END");
  await refuse(previous,/disk failure/);db.exec('DROP TRIGGER failed_toggle');
  db.exec('CREATE TRIGGER corrupt_toggle AFTER UPDATE OF status ON achievement_entries BEGIN UPDATE achievement_entries SET current=0 WHERE id=NEW.id; END');
  await refuse(previous,/完整写入/);db.exec('DROP TRIGGER corrupt_toggle');
  db.exec('DELETE FROM achievement_entries WHERE ach_id=42');
  await refuse(previous,/变化/);
  assert.equal(snapshot().length,0);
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
await test('checked UIAF reads use one parent snapshot, distinguish empty from stale and preserve last duplicate wins',async()=>{
  clearDb();
  const [archive]=await AchievementService.getArchives();
  const before=queries, released=closedStreams, writes=transactionCount;
  assert.deepEqual(JSON.parse(await AchievementService.exportUiaf(7,archive)).list,[]);
  assert.equal(queries-before,1);assert.equal(closedStreams-released,1);
  assert.ok(db.prepare('EXPLAIN QUERY PLAN '+lastScan).all(7,'fixture',100).some(row=>row.detail.includes('idx_achievement_entries_archive')));
  for(const value of [item(1,1,2),item(1,3,8,222),item(2,0,0,0)]){
    insert({archive_id:7,ach_id:value.id,current:value.current,status:value.status,timestamp:value.timestamp});
  }
  const checked=await AchievementService.getRecords(7,archive);
  assert.equal(checked.size,2);assert.equal(checked.get(1).current,8);
  assert.deepEqual(JSON.parse(await AchievementService.exportUiaf(7,archive)).list,[item(1,3,8,222),item(2,0,0,0)]);
  await assert.rejects(AchievementService.exportUiaf(8,archive),/已变更/);
  db.prepare('UPDATE achievement_archives SET name=? WHERE id=?').run("restored 'slot' ?",7);
  await assert.rejects(AchievementService.getRecords(7,archive),/已变更/);
  await assert.rejects(AchievementService.exportUiaf(7,archive),/已变更/);
  const [renamed]=await AchievementService.getArchives();
  assert.equal((await AchievementService.getRecords(7,renamed)).size,2);
  db.exec('UPDATE achievement_archives SET created_at=created_at+1');
  await assert.rejects(AchievementService.exportUiaf(7,renamed),/已变更/);
  db.exec('DELETE FROM achievement_archives');
  await assert.rejects(AchievementService.exportUiaf(7,renamed),/已变更/);
  assert.equal(closedStreams-released,8);assert.equal(transactionCount,writes);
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
