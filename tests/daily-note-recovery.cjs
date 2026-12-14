// Use a fixed clock for the real daily-note parser, projected UI values and reminder calculations.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const base = path.resolve(__dirname, '../entry/src/main/ets');
const anchor = Date.UTC(2026, 11, 13, 18, 40);
let now = anchor;
class Clock extends Date { static now() { return now; } }
const modules = new Map();
function load(name) {
  if (modules.has(name)) return modules.get(name);
  const code = ts.transpileModule(fs.readFileSync(path.join(base,name+'.ets'),'utf8'), {
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(code.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(code.outputText,{exports,Date:Clock,
    require:id=>load(path.posix.normalize(path.posix.join(path.posix.dirname(name),id)))});
  modules.set(name,exports);
  return exports;
}
const {DailyNote}=load('model/DailyNote');
const Plan=load('model/DailyNoteReminderPlan').DailyNoteReminderPlan;
const pad=n=>String(n).padStart(2,'0');
function timeAt(sec) {
  const t=new Date(anchor+sec*1000);
  return pad(t.getMonth()+1)+'.'+pad(t.getDate())+' '+pad(t.getHours())+':'+pad(t.getMinutes());
}
const formatters=[
  sec=>sec, sec=>String(sec), sec=>String(anchor/1000+sec),
  sec=>String(anchor+1000*sec),sec=>new Date(anchor+1000*sec).toISOString()
];
function noteFrom(format) {
  const note=DailyNote.fromJson({
    current_resin:195,max_resin:200,resin_recovery_time:format(2400),
    current_home_coin:1200,max_home_coin:2400,home_coin_recovery_time:format(7200),
    expeditions:[{status:'Ongoing',remained_time:format(1800)},{status:'Finished',remained_time:0}]
  });
  note.refreshTime=anchor;
  return note;
}

test('API seconds and legacy epoch or ISO fields share the same target and subtract elapsed time once',()=>{
  now=anchor+600*1000;
  for(const format of formatters){
    const note=noteFrom(format);
    assert.equal(note.resinRecoverySeconds(),2400);assert.equal(note.homeCoinRecoverySeconds(),7200);
    assert.equal(note.resinRecoveryTargetText(),'将于 '+timeAt(2400)+' 全部恢复');
    assert.equal(note.resinRecoveryText(),'回满 '+timeAt(2400));
    assert.equal(note.homeCoinRecoveryTargetText(),'将于 '+timeAt(7200)+' 达到存储上限');
    assert.equal(note.expeditions[0].finishText(note.refreshTime),'0 时 20 分');
    assert.equal(note.expeditions[0].passedSecond(note.refreshTime),72000-1200);
    assert.deepEqual(Array.from(Plan.build(note,31,199,1800),r=>[r.kind,r.seconds]),[[0,1320],[1,1200],[4,3000]]);
    note.resinRecoverySecond=0;
    assert.equal(note.resinRecoverySeconds(),2400,'legacy column without numeric mirror');
  }
});

test('old snapshots show an estimate without forging full values or rearming elapsed reminders',()=>{
  now=anchor+9000*1000;
  for(const format of formatters){
    const note=noteFrom(format);
    assert.match(note.resinRecoveryTargetText(),/预计/);assert.match(note.homeCoinRecoveryTargetText(),/预计/);
    assert.equal(note.currentResin,195);assert.equal(note.currentHomeCoin,1200);
    assert.equal(note.expeditions[0].isFinished(),false);assert.match(note.expeditions[0].finishText(anchor),/预计/);
    assert.equal(note.finishedExpeditionCount(),1);
    assert.equal(Plan.build(note,31,199,1800).length,0);
    note.currentResin=200;note.currentHomeCoin=2400;
    assert.equal(note.resinRecoveryTargetText(),'原粹树脂已完全恢复');
    assert.equal(note.homeCoinRecoveryTargetText(),'洞天宝钱已达存储上限');
  }
});

test('missing or invalid duration is not completion and a fixed card time does not drift',()=>{
  now=anchor;
  for(const field of [undefined,'',0,'not-a-time','-1','Infinity','9999999999999999999999']){
    const note=noteFrom(()=>field);
    assert.equal(note.resinRecoveryTargetText(),'--');assert.equal(note.homeCoinRecoveryTargetText(),'--');
    assert.equal(note.expeditions[0].finishText(anchor),'--');assert.equal(note.expeditions[0].passedSecond(anchor),0);
    assert.equal(Plan.build(note,31,199,1800).length,0);
  }
  const note=noteFrom(formatters[0]),before=note.resinRecoveryText();
  now+=1741000;assert.equal(note.resinRecoveryText(),before);assert.equal(note.expeditions[0].finishText(anchor),'不足 1 分');
  note.expeditions[0].status='Finished';assert.equal(note.expeditions[0].finishText(anchor),'已完成');
  assert.equal(note.expeditions[0].passedSecond(anchor),72000);
});

test('cooldowns use the original anchor across day, minute, last second and expiry boundaries',()=>{
  for (const fields of [{Day:1,Hour:1,Minute:1,Second:2},{day:1,hour:'1',minute:1,second:'2'}]) {
    const note=DailyNote.fromJson({transformer:{obtained:true,recovery_time:fields}});
    note.refreshTime=anchor;now=anchor;
    const raw=note.rawJson, duration=90062;
    assert.equal(note.transformerMainText(),'冷却中');
    assert.equal(note.transformerSubText(),'1 天 1 时 1 分后可再次使用');
    assert.equal(note.hasTransformerProgress(),true);
    assert.equal(note.transformerElapsedSecond(),604800-duration);
    assert.equal(note.nextDisplayChange(now,true),anchor+3000);
    now=anchor+(duration-60)*1000;
    assert.equal(note.transformerSubText(),'1 分后可再次使用');
    assert.equal(note.nextDisplayChange(now,false),now+1000);
    now+=1501;
    assert.equal(note.transformerSubText(),'59 秒后可再次使用');
    assert.equal(note.nextDisplayChange(now,true),now+499);
    assert.equal(note.transformerElapsedSecond(),604800-59);
    assert.deepEqual(Array.from(Plan.build(note,8,120,1800),r=>[r.kind,r.seconds]),[[3,59]]);
    now=anchor+duration*1000;
    assert.equal(note.transformerElapsedSecond(),604800);
    assert.match(note.transformerMainText(),/预计/);assert.match(note.transformerSubText(),/刷新/);
    assert.equal(note.transformer.isReady(),false);
    assert.equal(note.nextDisplayChange(now,true),0);
    assert.equal(note.rawJson,raw);assert.equal(Plan.build(note,8,120,1800).length,0);
    note.transformer.reached=true;
    assert.equal(note.transformerMainText(),'可使用');assert.equal(note.transformerSubText(),'已准备完成');
    assert.equal(note.transformerElapsedSecond(),604800);
  }
});

test('unknown or invalid cooldowns never create full progress or schedule a reminder',()=>{
  now=anchor;
  for (const recovery_time of [null,{}, {Day:8},{Day:-1,Hour:30},{Minute:2.5},{Hour:4,Second:'broken'}]) {
    const note=DailyNote.fromJson({transformer:{obtained:true,recovery_time}});
    note.refreshTime=anchor;
    assert.equal(note.hasTransformerProgress(),false);
    assert.equal(note.transformerElapsedSecond(),0);
    assert.match(note.transformerSubText(),/刷新/);
    assert.equal(Plan.build(note,8,120,1800).length,0);
    assert.equal(note.nextDisplayChange(now,true),anchor+7200001);
  }
  const missing=DailyNote.fromJson({transformer:{obtained:false,recovery_time:{reached:true,Day:2}}});
  assert.equal(missing.transformerMainText(),'尚未获得');assert.equal(missing.transformer.isReady(),false);
  assert.equal(missing.hasTransformerProgress(),false);assert.equal(missing.transformerElapsedSecond(),0);
  assert.equal(DailyNote.fromJson({transformer:{recovery_time:{Day:7}}}).hasTransformerProgress(),true);
});

test('only visible transitions wake up the note view and the old snapshot flag flips after two hours',()=>{
  const {DateUtil}=load('common/DateUtil');
  const note=noteFrom(formatters[0]);
  assert.equal(note.nextDisplayChange(anchor,true),anchor+1000);
  assert.equal(note.nextDisplayChange(anchor,false),anchor+2400000);
  assert.equal(note.nextDisplayChange(anchor+1000,true),anchor+61000);
  assert.equal(note.nextDisplayChange(anchor+1741000,true),anchor+1800000);
  assert.equal(note.nextDisplayChange(anchor+1800000,true),anchor+2400000);
  assert.equal(note.nextDisplayChange(anchor+2400000,true),anchor+7200000);
  assert.equal(note.nextDisplayChange(anchor+7200000,true),anchor+7200001);
  assert.equal(DateUtil.isNoteStale(anchor,anchor+7200000),false);
  assert.equal(DateUtil.isNoteStale(anchor,anchor+7200001),true);
  assert.equal(note.nextDisplayChange(anchor+7200001,true),0);
  note.expeditions[0].status='Finished';note.currentResin=200;note.maxHomeCoin=0;
  assert.equal(note.nextDisplayChange(anchor,true),anchor+7200001);
  note.refreshTime=0;assert.equal(note.nextDisplayChange(anchor,true),0);
});

test('partial snapshots cannot fabricate completion and both commission views resolve the same fields',()=>{
  const nested=DailyNote.fromJson({daily_task:{finished_task_num:4,total_task_num:4,is_extra_task_reward_received:true}});
  assert.equal(nested.formattedTask(),'4/4');assert.equal(nested.dailyTask.isAllFinished(),true);
  assert.equal(nested.isExtraTaskRewardReceived,true);
  const mixed=DailyNote.fromJson({finished_task_num:0,total_task_num:4,is_extra_task_reward_received:false,
    daily_task:{finished_task_num:4,is_extra_task_reward_received:true}});
  assert.equal(mixed.formattedTask(),'0/4');assert.equal(mixed.dailyTask.isAllFinished(),false);
  assert.equal(mixed.dailyTask.isExtraTaskRewardReceived,false);
  const missing=DailyNote.fromJson({expeditions:[null,{status:'Finished'}],archon_quest_progress:{list:[null]}});
  assert.equal(missing.archonQuestFinished(),false);assert.equal(missing.allExpeditionsFinished(),false);
  assert.equal(missing.finishedExpeditionCount(),1);assert.match(missing.extraTaskRewardDescription(),/暂无/);
  const partial=DailyNote.fromJson({current_expedition_num:2,expeditions:[{status:'Finished'}]});
  assert.equal(partial.allExpeditionsFinished(),false);
  partial.expeditions[0].status='Ongoing';partial.expeditions[0].remainedTime='300';
  assert.equal(Plan.build(partial,2,120,1800).length,0);
});

test('Windows daily task wire names and six attendance statuses survive a stored snapshot',()=>{
  const canonical=['Invalid','TakenAward','WaitTaken','Unfinished','FinishedNonReward','Forbid'];
  const daily_task={total_num:4,finished_num:3,is_extra_task_reward_received:false,
    attendance_visible:true,stored_attendance:'14.875',stored_attendance_refresh_countdown:'86400',
    attendance_rewards:canonical.map((status,i)=>({status:'AttendanceRewardStatus'+status,progress:400*i}))};
  const note=DailyNote.fromJson({daily_task});
  for(const item of [note,DailyNote.fromStoredJson(note.rawJson)]){
    assert.equal(item.formattedTask(),'3/4');
    assert.equal(item.dailyTask.isAllFinished(),false);
    assert.equal(item.dailyTask.attendanceVisible,true);
    assert.equal(item.dailyTask.storedAttendance,14.875);
    assert.equal(item.dailyTask.remainingResetSeconds(anchor,anchor+1234),86399);
    assert.deepEqual(Array.from(item.dailyTask.attendanceRewards,r=>[r.status,r.progress]),
      [[0,0],[1,400],[2,800],[3,1200],[4,1600],[5,2000]]);
  }
  const missing=DailyNote.fromJson({daily_task:{stored_attendance:true,stored_attendance_refresh_countdown:'abc',
    attendance_rewards:[null,{status:9,progress:2000},{status:2,progress:9999},{status:'WaitTaken',progress:0.5}]}});
  assert.equal(missing.dailyTask.attendanceVisible,false);assert.equal(missing.dailyTask.storedAttendance,-1);
  assert.equal(missing.dailyTask.remainingResetSeconds(anchor,anchor),-1);
  assert.deepEqual(Array.from(missing.dailyTask.attendanceRewards,r=>[r.status,r.progress]),
    [[-1,-1],[-1,2000],[2,-1],[2,-1]]);
  assert.equal(DailyNote.fromJson({finished_task_num:0,total_task_num:4,daily_task}).formattedTask(),'0/4');
});

test('an unspecified encounter reset at the uint32 time limit stays hidden even after restoring a cached note',()=>{
  const delta=0xFFFFFFFF-Math.floor(anchor/1000);
  for(const seconds of [delta-4,delta,delta+8,0xFFFFFFFF,8640000000000]){
    const note=DailyNote.fromJson({daily_task:{attendance_visible:true,stored_attendance:'16.75',
      stored_attendance_refresh_countdown:String(seconds),attendance_rewards:[{status:'TakenAward',progress:2000}]}});
    for(const item of [note,DailyNote.fromStoredJson(note.rawJson)]){
      assert.equal(item.dailyTask.remainingResetSeconds(anchor,anchor+864000000),-1);
      assert.equal(item.dailyTask.storedAttendance,16.75);
      assert.equal(item.dailyTask.attendanceRewards[0].progress,2000);
    }
  }
  const next=DailyNote.fromJson({daily_task:{attendance_visible:true,stored_attendance_refresh_countdown:86400*240}});
  assert.equal(next.dailyTask.remainingResetSeconds(anchor,anchor+60000),86400*240-60);
});
