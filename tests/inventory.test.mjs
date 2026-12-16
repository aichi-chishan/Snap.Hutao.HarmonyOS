// Run with Node.js 24+: node tests/inventory.test.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';
const root = new URL('../entry/src/main/ets/', import.meta.url);
const url = code => `data:text/javascript;base64,${Buffer.from(code).toString('base64')}`;
async function ets(path, imports={}) {
  const source=(await readFile(new URL(path,root),'utf8')).replace(/from\s+'([^']+)'/g,(match,name)=>{
    assert.ok(imports[name],`Unmocked dependency: ${name}`); return `from '${imports[name]}'`;
  });
  return url(stripTypeScriptTypes(source,{mode:'transform'}));
}
const db = new DatabaseSync(':memory:');
db.exec('CREATE TABLE cultivate_inventory (project_id INTEGER, item_id INTEGER, count INTEGER, PRIMARY KEY(project_id,item_id))');
db.exec("CREATE TABLE cultivate_projects (id INTEGER PRIMARY KEY,name TEXT,created_at INTEGER,server_timezone_offset INTEGER);"+
  "INSERT INTO cultivate_projects VALUES (1,'A',11,8),(2,'B',22,1)");
let failInsert=false;
let writes=0,batches=0,shortBatch=0;
class Pred {
  constructor(table){this.table=table;this.fields=[];this.values=[];}
  equalTo(key,value){this.fields.push(`${key}=?`);this.values.push(value);return this;}
  and(){return this;}
  where(){return ` WHERE ${this.fields.join(' AND ')}`;}
}
const store={
  beginTransaction(){writes++;db.exec('BEGIN');}, commit(){db.exec('COMMIT');}, rollBack(){db.exec('ROLLBACK');},
  deleteSync(pred){return db.prepare(`DELETE FROM ${pred.table}${pred.where()}`).run(...pred.values).changes;},
  insertSync(table, values){if(failInsert)throw new Error('simulated storage failure');return db.prepare(`INSERT INTO ${table} (${Object.keys(values).join(',')}) VALUES (${Object.keys(values).map(()=>'?')})`).run(...Object.values(values)).lastInsertRowid;},
  updateSync(values,pred){return Number(db.prepare(`UPDATE ${pred.table} SET ${Object.keys(values).map(k=>`${k}=?`).join(',')}${pred.where()}`).run(...Object.values(values),...pred.values).changes);},
  batchInsertSync(table,values){
    if(failInsert)throw new Error('simulated storage failure');
    assert.equal(table,'cultivate_inventory');assert.ok(values.length<=500);
    const stmt=db.prepare('INSERT OR REPLACE INTO cultivate_inventory(project_id,item_id,count) VALUES(?,?,?)');
    for(const row of values)stmt.run(row.project_id,row.item_id,row.count);
    return ++batches===shortBatch?values.length-1:values.length;
  },
  querySync(pred){
    const rows=db.prepare(`SELECT * FROM ${pred.table}${pred.where()}`).all(...pred.values);
    let index=-1;
    return {goToFirstRow:()=>rows.length>0,goToNextRow:()=>++index<rows.length,getColumnIndex:name=>name,
      getLong:name=>rows[index][name],close(){}};
  },
};
const helper={getStore:()=>store,async query(pred){
  const rows=db.prepare(`SELECT * FROM ${pred.table}${pred.where()}`).all(...pred.values);let i=-1;
  return {goToNextRow:()=>++i<rows.length,getColumnIndex:name=>name,getLong:name=>rows[i][name],close(){}};
}};
globalThis.__inventoryTest={helper,Pred};
const restoreUrl=await ets('data/db/DatabaseRestoreState.ets');
const {DatabaseRestoreState}=await import(restoreUrl);
const repoUrl=await ets('data/repo/InventoryRepo.ets',{
  '@kit.ArkData':url('export const relationalStore={RdbPredicates:globalThis.__inventoryTest.Pred};'),
  '../db/DatabaseRestoreState':restoreUrl,
  '../db/RelationalStoreHelper':url('export const RelationalStoreHelper=globalThis.__inventoryTest.helper;'),
});
const modelUrl=await ets('model/Calculate.ets');
const scoreUrl=await ets('model/BackpackScore.ets',{'./ReliquaryAffixReference':await ets('model/ReliquaryAffixReference.ets')});
const bagUrl=await ets('model/BackpackData.ets',{'./BackpackScore':scoreUrl});
const uiifUrl=await ets('model/UIIFCodec.ets',{'./BackpackData':bagUrl,'./InterchangeJson':await ets('model/InterchangeJson.ets')});
const fileUrl=await ets('model/InventoryFile.ets',{'./UIIFCodec':uiifUrl,'./BackpackData':bagUrl});
const {InventoryFileCodec}=await import(fileUrl);
const {InventoryRepo,InventorySnapshot}=await import(repoUrl);
const {CalBatchResult}=await import(modelUrl);
const signals = new Map();
globalThis.AppStorage = {get:key=>signals.get(key), setOrCreate:(key,value)=>signals.set(key,value)};
const {InventoryService}=await import(await ets('service/InventoryService.ets',{
  '../common/Logger':url('export const Logger={warn(){}};'), '../data/db/DatabaseRestoreState':restoreUrl,
  '../data/repo/InventoryRepo':repoUrl,'../model/Calculate':modelUrl,'../model/InventoryFile':fileUrl,
}));
const lightweight=materials=>JSON.stringify({materials});
const uiif=list=>JSON.stringify({info:{uiif_version:'v1.0'},list});
const batch=(items,has=true)=>CalBatchResult.fromJson({has_user_info:has,overall_consume:items});
await test('material JSON and UIIF preserve explicit zero and ignore non-material equipment',()=>{
  assert.deepEqual([...InventoryService.parseInventory(lightweight([{itemId:1,count:20},{itemId:2,count:0}]))],[[1,20],[2,0]]);
  assert.deepEqual([...InventoryService.parseInventory(uiif([{itemId:1,material:{count:25}},{itemId:100,equip:{weapon:{}}}]))],[[1,25]]);
});
await test('malformed, duplicate and fractional inventory files are rejected before writes',()=>{
  const invalid=['null','[]','{}',lightweight([{itemId:1,count:-1}]),lightweight([{itemId:1,count:'10'}]),
    lightweight([{itemId:1,count:1},{itemId:1,count:2}]),lightweight([{itemId:1,count:1.2}]),uiif([{itemId:1,material:{}}]),
    JSON.stringify({info:{uiif_version:'v2.0'},list:[]})];
  invalid.forEach(text=>assert.throws(()=>InventoryService.parseInventory(text)));
});
await test('project inventories stay isolated and import merges by default',async()=>{
  await InventoryRepo.setCount(1,10,100);await InventoryRepo.setCount(2,10,200);
  await InventoryService.importInventory(1,lightweight([{itemId:20,count:0}]));
  assert.equal(InventoryService.stockVersion(1),1);
  assert.equal(InventoryService.stockVersion(2),0);
  assert.equal(signals.get('inventoryDataVersion'),1);
  assert.equal(signals.has('cultivationDataVersion'),false);
  assert.deepEqual([...await InventoryRepo.getInventory(1)],[[10,100],[20,0]]);
  assert.deepEqual([...await InventoryRepo.getInventory(2)],[[10,200]]);
});
await test('valid calculator surplus uses signed lack_num and keeps absent materials',async()=>{
  const result=batch([{id:'10',num:'50',lack_num:'-20'},{id:30,num:10,lack_num:10}]);
  assert.equal(result.overallConsume[0].hasInventoryData,true);
  assert.equal(await InventoryService.syncFromCalculator(1,result),2);
  assert.equal(InventoryService.stockVersion(1),2);
  const saved=await InventoryRepo.getInventory(1);
  assert.equal(saved.get(10),70);assert.equal(saved.get(20),0);assert.equal(saved.get(30),0);
});
await test('missing or invalid calculator fields and unauthenticated results never erase inventory',async()=>{
  const before=[...await InventoryRepo.getInventory(1)];const beforeWrites=writes;
  const invalid=[batch([{id:10,num:50}]),batch([{id:10,num:50,lack_num:null}]),
    batch([{id:10,num:50,lack_num:''}]),batch([{id:10,num:50,lack_num:false}]),
    batch([{id:10,num:50,lack_num:51}]),batch([{id:10,num:50,lack_num:0}],false),batch([])];
  for(const result of invalid)await assert.rejects(InventoryService.syncFromCalculator(1,result));
  assert.equal(signals.get('inventoryDataVersion'),2);
  assert.equal(writes,beforeWrites);assert.deepEqual([...await InventoryRepo.getInventory(1)],before);
});
await test('replacement validates before deletion and database failures roll back',async()=>{
  const before=[...await InventoryRepo.getInventory(1)];
  await assert.rejects(InventoryRepo.replaceInventory(1,new Map([[100,-1]])));
  assert.deepEqual([...await InventoryRepo.getInventory(1)],before);
  failInsert=true;
  await assert.rejects(InventoryRepo.replaceInventory(1,new Map([[100,10]])),/storage failure/);
  await assert.rejects(InventoryService.importInventory(1,lightweight([{itemId:100,count:10}]),true),/storage failure/);
  assert.equal(InventoryService.stockVersion(1),2,'a rolled back replacement cannot publish an update');
  failInsert=false;
  assert.deepEqual([...await InventoryRepo.getInventory(1)],before);
  await InventoryService.clear(1);
  assert.equal(InventoryService.stockVersion(1),3);
  assert.equal(signals.get('inventoryDataVersion'),3);
  assert.equal((await InventoryRepo.getInventory(1)).size,0);
  assert.equal((await InventoryRepo.getInventory(2)).get(10),200);
});
await test('a partial merge rolls back and deleted projects cannot regain inventory',async()=>{
  const before=[...await InventoryRepo.getInventory(2)];
  failInsert=true;
  await assert.rejects(InventoryRepo.mergeInventory(2,new Map([[10,10],[100,10]])),/storage failure/);
  failInsert=false;
  assert.deepEqual([...await InventoryRepo.getInventory(2)],before);
  await assert.rejects(InventoryRepo.setCount(999,10,1),/项目已删除/);
  await assert.rejects(InventoryRepo.replaceInventory(999,new Map([[10,1]])),/项目已删除/);
  assert.equal((await InventoryRepo.getInventory(999)).size,0);
});
await test('reviewed merges preserve other edits but distinguish absent, changed and explicitly zero counts',async()=>{
  const before=await InventoryRepo.getInventory(1);
  const empty=new InventorySnapshot(1,'A',11,8,before);
  await InventoryRepo.setCount(1,42,0);
  await assert.rejects(InventoryRepo.setCount(1,42,15,empty),/库存已更改/);
  await assert.rejects(InventoryRepo.clear(1,empty),/库存已更改/);
  await InventoryRepo.setCount(1,10,3,empty);
  const shown=new InventorySnapshot(1,'A',11,8,await InventoryRepo.getInventory(1));
  assert.deepEqual([...shown.counts],[[10,3],[42,0]]);
  await InventoryRepo.setCount(1,42,5);
  await assert.rejects(InventoryRepo.mergeInventory(1,new Map([[10,4],[42,10]]),shown),/库存已更改/);
  assert.equal((await InventoryRepo.getInventory(1)).get(10),3);
  await InventoryRepo.setCount(1,10,4,shown);
  assert.equal((await InventoryRepo.getInventory(1)).get(42),5);
  db.exec('DELETE FROM cultivate_inventory WHERE project_id=1 AND item_id=42');
  await assert.rejects(InventoryRepo.setCount(1,42,9,shown),/库存已更改/);
  const latest=new InventorySnapshot(1,'A',11,8,await InventoryRepo.getInventory(1));
  for(const field of ['name','created_at','server_timezone_offset']){
    const old=db.prepare('SELECT '+field+' AS val FROM cultivate_projects WHERE id=1').get().val;
    db.prepare('UPDATE cultivate_projects SET '+field+'=? WHERE id=1').run(33);
    await assert.rejects(InventoryRepo.clear(1,latest),/项目已删除或变更/);
    await assert.rejects(InventoryRepo.setCount(1,10,6,latest),/项目已删除或变更/);
    db.prepare('UPDATE cultivate_projects SET '+field+'=? WHERE id=1').run(old);
  }
  await InventoryRepo.clear(1,latest);
  assert.equal((await InventoryRepo.getInventory(1)).size,0);
});
await test('bulk merges update supplied keys in 500-row groups and roll back a short second batch',async()=>{
  const incoming=new Map(Array.from({length:1201},(_,i)=>[i+1,i+50]));
  await InventoryRepo.setCount(1,1,0);await InventoryRepo.setCount(1,5000,0);
  batches=0;shortBatch=2;
  await assert.rejects(InventoryRepo.mergeInventory(1,incoming),/不完整/);
  assert.deepEqual([...await InventoryRepo.getInventory(1)],[[1,0],[5000,0]]);
  batches=0;shortBatch=0;
  await InventoryRepo.mergeInventory(1,incoming);assert.equal(batches,3);
  const result=await InventoryRepo.getInventory(1);assert.equal(result.size,1202);
  assert.equal(result.get(1),50);assert.equal(result.get(5000),0);
});
await test('materials-only reader accepts UIIF numeric strings and rejects ambiguous shapes and duplicate decoded keys',()=>{
  const file='{"info":{"uiif_version":"v1.0","uid":"100000001"},"list":['+
    '{"itemId":"104003","guid":18446744073709551615,"material":{"count":"0"}},'+
    '{"itemId":11501,"equip":{"weapon":{}}},{"itemId":361101,"furniture":{}}]}';
  assert.deepEqual([...InventoryService.parseInventory(file)],[[104003,0]]);
  const invalid=[
    '{"materials":[{"itemId":1,"count":3,"co\\u0075nt":4}]}',
    '{"materials":[{"itemId":1,"count":3}],"materials":[]}',
    '{"materials":[{"itemId":1,"count":1.000000000000000001}]}',
    '{"materials":[{"itemId":1,"count":1e0}]}',
    lightweight([{itemId:1,count:1,material:{count:7}}]),
    lightweight([{itemId:1,count:4294967296}]),lightweight([]),
    uiif([{itemId:1,equip:{},material:{count:3}}]),
    uiif([{itemId:1,furniture:{},material:{count:3}}]),
    uiif([{itemId:1,equip:{weapon:{}}}]),
    uiif([{itemId:2,guid:'7',material:{count:3}},{itemId:3,guid:'7',material:{count:0}}]),
    file.replace('{"info"','{"uid":"100000002","info"'),
    file.replace('{"info"','{"materials":[],"info"'),
    file.replace('"count":"0"','"count":1,"count":0'),
    file.replace('{"weapon":{}}','[]')
  ];
  for(const text of invalid)assert.throws(()=>InventoryService.parseInventory(text));
  assert.throws(()=>InventoryFileCodec.read(lightweight(Array.from({length:50001},(_,index)=>({itemId:index+1,count:1})))),/50000/);
  let checked=0;
  assert.throws(()=>InventoryFileCodec.read(lightweight(Array.from({length:1000},(_,index)=>({itemId:index+1,count:1}))),
    ()=>{if(++checked===3)throw Error('cancel');}),/cancel/);
});
await test('a preview cannot substitute rows or overwrite changes made after review',async()=>{
  await InventoryRepo.replaceInventory(1,new Map([[1,50],[2,51],[5000,0]]));
  const original=await InventoryRepo.getInventory(1);
  const snapshot=new InventorySnapshot(1,'A',11,8,original);
  const file=InventoryFileCodec.read(lightweight([{itemId:1,count:77},{itemId:2,count:51},{itemId:6000,count:0}]));
  for(const pairs of [[1],[1,2,1,2],[0,5],[3,'1'],[4294967296,0],[-1,2],[3,NaN]]){
    assert.throws(()=>InventoryFileCodec.counts({...file,pairs}));
  }
  const prior=writes;
  let summary;
  assert.equal(await InventoryService.mergeReviewed(file,snapshot,async data=>{summary={...data};return false;},()=>true),0);
  assert.deepEqual(summary,{project:'A',origin:'JSON',added:1,changed:1,unchanged:1,kept:1,zero:1,skipped:0});
  let active=true;
  assert.equal(await InventoryService.mergeReviewed(file,snapshot,async()=>{active=false;return true;},()=>active),0);
  assert.equal(writes,prior);
  await assert.rejects(InventoryService.mergeReviewed(file,snapshot,async()=>{
    await InventoryRepo.setCount(1,1,123);return true;
  },()=>true),/库存已更改/);
  assert.equal((await InventoryRepo.getInventory(1)).has(6000),false);
  const latest=new InventorySnapshot(1,'A',11,8,await InventoryRepo.getInventory(1));
  assert.equal(await InventoryService.mergeReviewed(file,latest,async preview=>{
    preview.added=55;file.pairs[1]=111;return true;
  },()=>true),3);
  const committed=await InventoryRepo.getInventory(1);
  assert.equal(committed.get(1),77);assert.equal(committed.get(6000),0);assert.equal(committed.get(5000),0);
});
await test('a partially cleared inventory rolls back every deletion and never adds the incoming batch',async()=>{
  await InventoryRepo.replaceInventory(1,new Map([[7,11],[8,10]]));
  const before=await InventoryRepo.getInventory(1);
  const expected=new InventorySnapshot(1,'A',11,8,new Map(before));
  db.exec('CREATE TRIGGER keep_one BEFORE DELETE ON cultivate_inventory WHEN OLD.project_id=1 AND OLD.item_id=7 BEGIN SELECT RAISE(IGNORE); END;');
  try{
    await assert.rejects(InventoryRepo.replaceInventory(1,new Map([[9,1]]),expected),/完整清空/);
    await assert.rejects(InventoryRepo.clear(1),/完整清空/);
    assert.deepEqual(await InventoryRepo.getInventory(1),before);
  }finally{db.exec('DROP TRIGGER keep_one');}
});
await test('inventory refuses writes during a restore and retries a reviewed snapshot only after rollback',async()=>{
  await InventoryRepo.replaceInventory(1,new Map([[202,0],[104003,12]]));
  const version=DatabaseRestoreState.version();
  const before=await InventoryRepo.getInventory(1,version);
  const reviewed=new InventorySnapshot(1,'A',11,8,before,version);
  const prior=writes;
  DatabaseRestoreState.begin();
  try {
    await assert.rejects(InventoryRepo.getInventory(1),/正在还原/);
    await assert.rejects(InventoryRepo.setCount(1,104003,44,reviewed),/正在还原/);
    await assert.rejects(InventoryRepo.mergeInventory(1,new Map([[113003,6]])),/正在还原/);
    await assert.rejects(InventoryRepo.clear(1,reviewed),/正在还原/);
    assert.throws(()=>InventoryRepo.writeCountsInTransaction(store,1,new Map([[202,500]]),true,reviewed),/正在还原/);
    assert.equal(writes,prior);
  } finally { DatabaseRestoreState.finish(false); }
  assert.deepEqual(await InventoryRepo.getInventory(1),before);
  await InventoryRepo.setCount(1,104003,44,reviewed);
  assert.equal((await InventoryRepo.getInventory(1)).get(104003),44);
});

await test('identical stock and project rows after commit cannot adopt a pending inventory review or read',async()=>{
  const version=DatabaseRestoreState.version();
  const before=await InventoryRepo.getInventory(1);
  const reviewed=new InventorySnapshot(1,'A',11,8,before,version);
  const file=InventoryFileCodec.read(lightweight([{itemId:104003,count:51}]));
  const prior=writes;
  await assert.rejects(InventoryService.mergeReviewed(file,reviewed,async()=>{
    DatabaseRestoreState.begin();
    DatabaseRestoreState.finish(true);
    return true;
  },()=>true),/备份已还原/);
  await assert.rejects(InventoryRepo.setCount(1,202,900,reviewed),/备份已还原/);
  await assert.rejects(InventoryRepo.setCount(1,113003,1,reviewed),/备份已还原/);
  await assert.rejects(InventoryRepo.clear(1,reviewed),/备份已还原/);
  assert.throws(()=>InventoryRepo.writeCountsInTransaction(store,1,new Map([[202,500]]),true,reviewed),/备份已还原/);
  await assert.rejects(InventoryRepo.getInventory(1,version),/备份已还原/);
  const reading=InventoryRepo.getInventory(1);
  DatabaseRestoreState.begin();DatabaseRestoreState.finish(true);
  await assert.rejects(reading,/备份已还原/);
  assert.equal(writes,prior);
  assert.deepEqual(await InventoryRepo.getInventory(1),before);
  const current=new InventorySnapshot(1,'A',11,8,await InventoryRepo.getInventory(1));
  await InventoryRepo.setCount(1,104003,51,current);
  assert.equal((await InventoryRepo.getInventory(1)).get(104003),51);
});
db.close();
