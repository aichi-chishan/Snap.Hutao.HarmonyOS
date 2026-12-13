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
