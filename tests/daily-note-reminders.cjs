// Only the OS, database, preferences and clock are simulated. No notification leaves this process.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const test=require('node:test');
const vm=require('node:vm');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const base=path.resolve(__dirname,'../entry/src/main/ets');
const uid='100000001',other='500000002';
const capture=Date.UTC(2026,11,14,7,20,30);
const compiled=new Map();
function deferred(){let resolve;const promise=new Promise(done=>{resolve=done;});return {promise,resolve};}

function fixture(){
  const state={enabled:true,supported:true,permission:true,journal:'',now:capture,issued:[],cancelled:[],reads:[],
    tracked:new Map([[1,[uid,other]],[11,[uid]]]),records:new Map(),valid:new Map(),storage:new Map(),next:10};
  const agent={
    ReminderType:{REMINDER_TYPE_TIMER:1},
    getAllValidReminders:async()=>[...state.valid].map(([reminderId,reminderReq])=>({reminderId,reminderReq})),
    async cancelReminder(id){
      state.cancelled.push(id);
      if(id===state.failCancel)throw Error('cancel');
      state.valid.delete(id);
    },
    async publishReminder(req){
      state.issued.push(req);
      const id=++state.next;
      if(state.issueHook)await state.issueHook(req,id);
      if(state.failPublish===id)throw Object.assign(Error('limit'),{code:1700002});
      state.valid.set(id,req);return id;
    }
  };
  const modules={
    '@kit.BackgroundTasksKit':{reminderAgentManager:agent},
    '@kit.NotificationKit':{notificationManager:{isNotificationEnabled:async()=>state.permission,SlotType:{SERVICE_INFORMATION:1}}},
    'data/prefs/PreferencesStore':{PreferencesStore:{
      getBool:()=>state.enabled,setBool:(_key,value)=>{state.enabled=value;},
      getTrackedUids:owner=>state.tracked.get(owner)??[],getBackupJournal:()=>state.journal}},
    'data/repo/DailyNoteRepo':{DailyNoteRepo:{get:async(owner,role)=>{
      const key=owner+':'+role;state.reads.push(key);if(state.readHook)await state.readHook();
      return state.records.get(key);
    }}}
  };
  class Clock extends Date { static now(){return state.now;} }
  function load(name){
    if(modules[name])return modules[name];
    if(!compiled.has(name)){
      const output=ts.transpileModule(fs.readFileSync(path.join(base,name+'.ets'),'utf8'),{compilerOptions:{
        module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
      assert.equal(output.diagnostics.length,0,name);
      compiled.set(name,new vm.Script(output.outputText,{filename:name+'.ets'}));
    }
    const exports={};modules[name]=exports;
    compiled.get(name).runInNewContext({exports,Date:Clock,canIUse:()=>state.supported,
      AppStorage:{setOrCreate:(key,value)=>state.storage.set(key,value)},
      require:id=>load(id.startsWith('.')?path.posix.normalize(path.posix.join(path.posix.dirname(name),id)):id)});
    return exports;
  }
  const {DailyNote}=load('model/DailyNote');
  const Plan=load('model/DailyNoteReminderPlan').DailyNoteReminderPlan;
  const S=load('service/DailyNoteReminderService').DailyNoteReminderService;
  function seed(owner=1,role=uid,flags=31){
    const note=DailyNote.fromJson({current_resin:195,max_resin:200,resin_recovery_time:2400,
      current_home_coin:1200,max_home_coin:2400,home_coin_recovery_time:'7200',
      current_expedition_num:1,expeditions:[{status:'Ongoing',remained_time:'1800'}],
      transformer:{obtained:true,recovery_time:{Hour:2}}});
    note.refreshTime=capture;
    const record={note,notifyFlags:flags,resinNotifyThreshold:199,homeCoinNotifyThreshold:1800};
    state.records.set(owner+':'+role,record);return record;
  }
  function groups(){return [...state.valid.values()].map(req=>req.groupId).sort();}
  function blockIssue(){
    const entered=deferred(),done=deferred();
    state.issueHook=async()=>{state.issueHook=undefined;entered.resolve();await done.promise;};
    return {entered:entered.promise,finish:done.resolve};
  }
  return {state,seed,groups,blockIssue,S,Plan};
}

test('confirmed and scheduled IDs are stable, separate across accounts, and bounded signed integers',async()=>{
  const {state,seed,S,Plan,groups}=fixture();
  const ids=new Set();
  for(const owner of [1,11])for(const kind of [0,1,2,3,4])for(const estimated of [true,false]){
    const id=Plan.notificationId(owner,uid,kind,estimated);
    assert.ok(id>0&&id<=2147483647);assert.equal(id,Plan.notificationId(owner,uid,kind,estimated));ids.add(id);
  }
  assert.equal(ids.size,20);
  for(const [owner,role] of [[1,uid],[11,uid],[1,other]]){seed(owner,role);await S.sync(owner,role);}
  assert.equal(state.valid.size,12);assert.equal(new Set(state.issued.map(r=>r.notificationId)).size,12);
  assert.deepEqual(state.issued.slice(0,4).map(r=>r.triggerTimeInSeconds),[1920,1800,7200,3600]);
  state.valid.set(90,{groupId:'other-app-feature'});
  await S.cancelUid(1,uid);assert.equal(state.valid.size,9);
  await S.cancelUser(1);assert.equal(state.valid.size,5);
  assert.ok(groups().some(g=>g.startsWith('daily-note:11:')));
  await S.setEnabled(false);assert.deepEqual(groups(),['other-app-feature']);
});

for(const change of ['off','untrack','delete','guard','restore']){
  test('late final publication cannot outlive '+change,async()=>{
    const {state,seed,S,blockIssue}=fixture();seed(1,uid,1);
    let current=true;
    const gate=blockIssue(),pending=S.sync(1,uid,{isActive:async()=>current});
    await gate.entered;
    let cleanup;
    if(change==='off'){cleanup=S.setEnabled(false);await S.setEnabled(true);}
    if(change==='untrack'){state.tracked.set(1,[]);cleanup=S.cancelUid(1,uid);}
    if(change==='delete')cleanup=S.cancelUser(1);
    if(change==='guard')current=false;
    if(change==='restore')state.journal='rollback';
    gate.finish();await Promise.all([pending,cleanup]);
    assert.equal(state.valid.size,0);assert.deepEqual(state.cancelled,[11]);assert.equal(S.pending.size,0);
  });
}

test('rapid changes collapse queued writes per owner, reload the latest thresholds and preserve unrelated roles',async()=>{
  const {state,seed,S,blockIssue,groups}=fixture();const record=seed();seed(11,uid,8);
  const gate=blockIssue(),first=S.sync(1,uid);await gate.entered;
  const second=S.sync(1,uid),third=S.sync(1,uid),separate=S.sync(11,uid);
  record.notifyFlags=1;record.resinNotifyThreshold=197;state.now+=12150;
  gate.finish();await Promise.all([first,second,third,separate]);
  assert.deepEqual(state.reads,['1:'+uid,'1:'+uid,'11:'+uid]);
  assert.deepEqual(groups(),['daily-note:11:'+uid+':3','daily-note:1:'+uid+':0'].sort());
  assert.equal([...state.valid.values()].find(r=>r.groupId.endsWith(':0')).triggerTimeInSeconds,948);
  assert.equal(S.pending.size,0);
});

test('failure on a later publication rolls back only this batch and the queue accepts a retry',async()=>{
  const {state,S,seed,groups}=fixture();seed();state.valid.set(5,{groupId:'other'});
  state.failPublish=13;
  await assert.rejects(S.sync(1,uid),/上限/);
  assert.deepEqual(groups(),['other']);assert.deepEqual(state.cancelled,[11,12]);assert.equal(S.pending.size,0);
  await S.sync(1,uid);assert.equal(state.valid.size,5);
  state.failCancel=14;
  await assert.rejects(S.cancelUser(1),/1 条/);
  assert.equal(state.valid.size,2,'one cancellation failure must not skip remaining slots');
  state.failCancel=undefined;await S.cancelUser(1);assert.deepEqual(groups(),['other']);
});

test('expiration during publication skips elapsed plans and preserves the original capture deadline',async()=>{
  const {state,S,seed}=fixture();seed();
  state.issueHook=async()=>{state.now=capture+1801000;};
  await S.sync(1,uid);
  assert.deepEqual(state.issued.map(r=>r.triggerTimeInSeconds),[1920,5399,1799]);
  state.permission=false;await assert.rejects(S.sync(1,uid),/授权/);assert.equal(state.valid.size,0);
  state.records.get('1:'+uid).notifyFlags=0;await S.sync(1,uid);assert.equal(state.valid.size,0);
  state.supported=false;await assert.rejects(S.setEnabled(true),/不支持/);
  await S.setEnabled(false);await S.sync(1,uid);assert.equal(state.valid.size,0);
});

test('no stale cache is republished after an ownership change or a missing record',async()=>{
  const {state,S,seed}=fixture();seed();
  state.readHook=async()=>state.tracked.set(1,[]);
  await S.sync(1,uid);assert.equal(state.issued.length,0);
  await S.sync(1,uid);assert.equal(state.reads.length,1);
  state.readHook=undefined;state.tracked.set(1,[uid]);state.records.clear();
  state.valid.set(3,{groupId:'daily-note:1:'+uid+':0'});
  await S.sync(1,uid);assert.equal(state.valid.size,0);assert.equal(state.issued.length,0);
});

test('the exact target survives a fractional wait and a missing anchor never starts a new timer',async()=>{
  const {state,seed,S}=fixture();const record=seed(1,uid,3);
  state.now=capture+850;
  state.issueHook=async()=>{state.now+=500;};
  await S.sync(1,uid);
  assert.deepEqual(state.issued.map(r=>r.triggerTimeInSeconds),[1920,1799]);
  record.note.refreshTime=0;await S.sync(1,uid);assert.equal(state.valid.size,0);
});
