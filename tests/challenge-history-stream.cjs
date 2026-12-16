// Run the production challenge history reader with a stepping SQLite cursor.
// The timer and the ownership change are controlled so the test does not depend on wall time.
const assert = require('node:assert/strict');
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { DatabaseSync } = require('node:sqlite');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const uid = '100000001', region = 'cn_gf01';
const compiled = new Map();

function fixture() {
  const db = new DatabaseSync(':memory:');
  db.exec('CREATE TABLE challenge_records (kind TEXT,uid TEXT,region TEXT,schedule_id INTEGER,start_time INTEGER,end_time INTEGER,record_time INTEGER,raw_json TEXT,total_star INTEGER,PRIMARY KEY(kind,uid,region,schedule_id))');
  const insert = db.prepare('INSERT INTO challenge_records VALUES (?,?,?,?,?,?,?,?,?)');
  const put = (kind,id,raw,stamp=0,role=uid,server=region) =>
    insert.run(kind,role,server,id,id*1000,id*1000+800,stamp,raw,30);
  const state = { reads:0, queries:0, columns:0, opened:0, closed:0, turns:0, now:0, current:true, stopAt:0 };
  class Predicates {
    constructor(table){ this.table=table;this.conditions=[];this.args=[]; }
    equalTo(key,n){ this.conditions.push(key+'=?');this.args.push(n);return this; }
    orderByDesc(key){ this.order=key;return this; }
  }
  const helper = {
    async query(pred,fields) {
      state.queries++;
      assert.equal(pred.table,'challenge_records');
      assert.equal(pred.order,'schedule_id');
      assert.ok(fields.includes('raw_json')&&!fields.includes('uid')&&!fields.includes('region'));
      const sql='SELECT '+fields.join(',')+' FROM '+pred.table+' WHERE '+pred.conditions.join(' AND ')+' ORDER BY '+pred.order+' DESC';
      const rows=db.prepare(sql).iterate(...pred.args);
      let row;
      state.opened++;
      return {
        getColumnIndex(name){state.columns++;assert.ok(fields.includes(name));return fields.indexOf(name);},
        goToNextRow(){const step=rows.next();row=step.value;return !step.done;},
        getLong(i){ return row[fields[i]]; },
        getString(i){ state.reads++;return row[fields[i]]; },
        close(){state.closed++;rows.return?.();}
      };
    }
  };
  const modules = new Map(Object.entries({
    '@kit.ArkData':{relationalStore:{RdbPredicates:Predicates}},
    'data/db/RelationalStoreHelper':{RelationalStoreHelper:helper},
    'common/Constants':{RegionUtil:{isCnUid:value=>value===uid,regionOfUid:()=>region}},
    'common/ServerTime':{ServerTime:{offsetHours:()=>8}},
    'service/ChallengeSession':{ChallengeSession:class {}}
  }));
  const timer=callback=>{ state.turns++; if(state.turns===state.stopAt)state.current=false; setImmediate(callback); };
  function load(name) {
    if(modules.has(name))return modules.get(name);
    if(!compiled.has(name)){
      const code=fs.readFileSync(path.join(root,name+'.ets'),'utf8');
      const output=ts.transpileModule(code,{reportDiagnostics:true,compilerOptions:{
        module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
      assert.equal(output.diagnostics.length,0,name);
      compiled.set(name,output.outputText);
    }
    const exports={};modules.set(name,exports);
    vm.runInNewContext(compiled.get(name),{exports,Date:{now:()=>state.now},setTimeout:timer,
      require:key=>load(key.startsWith('@')?key:path.posix.join(path.posix.dirname(name),key))});
    return exports;
  }
  const service=load('service/ChallengeArchiveService').ChallengeArchiveService;
  const repo=load('data/repo/ChallengeArchiveRepo').ChallengeArchiveRepo;
  const Archive=load('model/ChallengeArchive').ChallengeArchive;
  return {db,put,state,service,repo,Archive,current:()=>state.current};
}

for (const kind of ['abyss','role_combat','hard_challenge']) {
  test(kind+' streams exactly one payload per period and leaves only summaries',async()=>{
    const {db,put,state,current,service,Archive}=fixture();
    try {
      db.exec('BEGIN');
      for(let id=1;id<=2048;id++)put(kind,id,JSON.stringify({id,body:'x'.repeat(128)}));
      put(kind,2049,'{broken');
      put(kind,2050,'{}',1); // synchronized records are never in imported mode
      put(kind,2051,'{}',0,'100000002');
      put(kind,2052,'{}',0,uid,'cn_qd01');
      put('elsewhere',2053,'{}');
      db.exec('COMMIT');
      let projected=0,errors=0;
      const result=await service.periods(kind,new Archive(kind,uid,region,2049),current,(period,data)=>{
        projected++;
        if(data.id!==period.scheduleId||state.reads!==projected+1)errors++;
        period.summary='S'+data.id;
      });
      assert.equal(projected,2048);assert.equal(errors,0);
      assert.equal(state.queries,1);assert.equal(state.reads,2049);
      assert.equal(state.columns,kind==='abyss'?6:5);
      assert.equal(state.opened,1);assert.equal(state.closed,1);
      assert.equal(state.turns,Math.floor(2048/24));
      assert.equal(result.length,2049);assert.equal(result[0].hasRecord,false);
      assert.equal(result[1].summary,'S2048');assert.equal(result.at(-1).summary,'S1');
      assert.equal(result[1].totalStar,kind==='abyss'?30:0);
      assert.equal(result.at(-1).recordTime,0);
      assert.ok(result.every(item=>!('rawJson' in item)&&!('body' in item)));
      assert.equal(db.prepare('SELECT COUNT(*) AS n FROM challenge_records').get().n,2053);
    } finally {db.close();}
  });
}

test('changing the history owner discards partial output before the next read',async()=>{
  for(const stop of ['rows','size','time']){
    const {db,put,state,current,service}=fixture();
    try{
      const text=JSON.stringify({text:stop==='size'?'X'.repeat(131072):'X'});
      for(let i=1;i<=80;i++)put('abyss',i,text,5);
      state.stopAt=1;
      const output=await service.periods('abyss',{uid,region},current,()=>{if(stop==='time')state.now+=10;});
      assert.equal(output.length,0);
      assert.equal(state.reads,stop==='rows'?24:1);
      assert.equal(state.turns,1);assert.equal(state.closed,1);
      await service.periods('abyss',{uid,region},current,()=>{});
      assert.equal(state.queries,1,'a stale page does not even open a second cursor');
    }finally{db.close();}
  }
});

test('empty histories, invalid identifiers and visitor errors release the cursor',async()=>{
  const {db,put,repo,state,current}=fixture();
  try{
    const visit=()=>repo.visitPeriods('role_combat',uid,region,false,current,()=>{throw Error('fixture failure');});
    assert.equal(await visit(),true);assert.equal(state.columns,0);
    put('role_combat',0,'{}');
    assert.equal(await visit(),true);assert.equal(state.reads,0);
    put('role_combat',1,'{}');
    await assert.rejects(visit(),/fixture failure/);
    assert.equal(state.opened,3);assert.equal(state.closed,3);
  }finally{db.close();}
});

test('chart readers stop at the twelfth valid point and never fetch battle columns',async()=>{
  const {db,put,repo,state,current}=fixture();
  try{
    for(let i=1;i<=2048;i++)put('role_combat',i,'{}',i);
    let seen=0,accepted=0;
    const completed=await repo.visitMetrics('role_combat',uid,region,(id,start,raw)=>{
      seen++;assert.equal(id,2049-seen);assert.equal(start,id*1000);assert.equal(raw,'{}');
      if(id%3===0)accepted++;
      return accepted<12;
    },current);
    assert.equal(completed,true);assert.equal(accepted,12);
    assert.equal(seen,36);assert.equal(state.reads,36);assert.equal(state.columns,3);
    assert.equal(state.queries,1);assert.equal(state.closed,1);assert.equal(state.turns,1);
    state.stopAt=2;
    assert.equal(await repo.visitMetrics('role_combat',uid,region,()=>true,current),false);
    assert.equal(state.reads,60);assert.equal(state.columns,6);assert.equal(state.closed,2);
  }finally{db.close();}
});
