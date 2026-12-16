// Exercise the real component lifecycle, model and shared alarm with a deterministic wall clock.
// Only the ArkUI DSL, database and network are stubbed. No timers are installed on the host.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const {resources}=require('./helpers/daily-note-labels.cjs');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file+'.ets'), 'utf8').replaceAll('\r\n','\n');
const anchor = Date.UTC(2026,11,14,7,52,42,123);
const source = read('pages/DailyNotePage');
function setup() {
  let now = anchor, serial = 0;
  const timers = new Map();
  const io = { reads:0, refreshes:0, reloads:0 };
  class FakeDate extends Date { static now(){ return now; } }
  const env = {
    Date: FakeDate,
    setTimeout(callback, delay) {
      assert.ok(delay >= 0); timers.set(++serial,{callback,at:now+delay}); return serial;
    },
    clearTimeout(id) { timers.delete(id); },
    Prop(){},State(){},Watch:()=>()=>{},StorageProp:()=>()=>{},StorageLink:()=>()=>{},
    $r:resources()
  };
  class Notes {
    cards = [];
    watchSession(){ return ()=>{}; }
    sessionPending(){ return false; }
    hasNotes(){ return this.cards.some(row=>row.note); }
    async reloadFromCache(){ io.reads++; this.onCardsChanged?.(this.cards); }
    async refresh(){ io.refreshes++; return true; }
    invalidate(){ this.cards=[]; this.onCardsChanged?.(this.cards); }
    syncAutoRefresh(){}
  }
  const modules = {
    SimpleDataSource:{ SimpleDataSource:class { notifyDataReload(){ io.reloads++; } } },
    DailyNoteViewModel:{ DailyNoteViewModel:Notes },
    DailyNoteReminderService:{ DailyNoteReminderService:{isEnabled:()=>false} },
    DailyNoteService:{ DailyNoteService:{webhookUrl:()=>''} },
    PreferencesStore:{ PreferencesStore:{getAutoRefreshEnabled:()=>false,getRefreshIntervalMinutes:()=>30} },
    NotificationHelper:{ NotificationHelper:{isEnabled:()=>false} }
  };
  function load(name, body = read(name)) {
    const out=ts.transpileModule(body,{compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true
    },reportDiagnostics:true});
    assert.equal(out.diagnostics.length,0,name);
    const exports={};
    vm.runInNewContext(out.outputText,{...env,exports,require:id=>modules[id.split('/').at(-1)]??{}});
    modules[name.split('/').at(-1)]=exports;
    return exports;
  }
  function component(name, code) {
    const start=code.indexOf('\n  @Builder');
    assert.ok(start>0);
    return code.slice(0,start).replace('@Component\n','').replace('export struct '+name,'export class '+name);
  }
  function methods(from,to) {
    const i=source.indexOf(from),j=source.indexOf(to,i);
    assert.ok(i>=0 && j>i);return source.slice(i,j);
  }
  load('common/DateUtil');
  load('viewmodel/AnnouncementClock');
  const {DailyNote}=load('model/DailyNote');
  load('components/DailyNoteLabels');
  const {DailyNotePage}=load('pages/DailyNotePage',component('DailyNotePage',source)+
    methods('  private openAttendance(', '  @Builder\n  attendanceSheet()')+
    methods('  private makeRow(', '  /** shimmer 行：')+
    methods('  private refreshTimeText(', '  private onCardRemove(')+'\n}');
  const {HomeDailyNoteCard}=load('components/HomeDailyNoteCard',
    component('HomeDailyNoteCard',read('components/HomeDailyNoteCard'))+'\n}');
  const sheetText=read('components/DailyNoteAttendanceSheet');
  const {DailyNoteAttendanceSheet}=load('components/DailyNoteAttendanceSheet',
    component('DailyNoteAttendanceSheet',sheetText)+'\n}');
  const view=read('viewmodel/DailyNoteViewModel');
  const lookup=view.slice(view.indexOf('  attendanceCard('),view.indexOf('  private publishCards('));
  const {Selector}=load('test/Selector','export class Selector {\n'+lookup+'\n}');
  const card=new HomeDailyNoteCard(),page=new DailyNotePage(),sheet=new DailyNoteAttendanceSheet();
  page.vm.attendanceCard=Selector.prototype.attendanceCard;
  Object.assign(page,{ownerId:1,currentUid:'100000001',isLoggedIn:true});
  const row=(id,data)=>{
    const note=DailyNote.fromJson(data);note.refreshTime=anchor;
    return {userId:id,uid:page.currentUid,tracked:true,note,notifyFlags:31,resinThreshold:120,homeCoinThreshold:1800,
      archonProgress:-1,archonTotal:0};
  };
  function at(){
    assert.ok(timers.size<=1,'all card owners must share a single timer');
    return timers.values().next().value?.at??0;
  }
  function tick(offset) {
    now=anchor+offset;
    for(const [key,timer] of [...timers]) if(timer.at<=now && timers.delete(key))timer.callback();
  }
  return {card,page,sheet,io,row,at,tick,timers,Card:HomeDailyNoteCard};
}

test('late daily-note swipes cannot change the displayed role or its wake-up after reorder or remount',()=>{
  const {card,row,at,io}=setup();
  const first=row(1,{current_resin:190,max_resin:200,resin_recovery_time:60});
  const second=row(2,{current_resin:197,max_resin:200,resin_recovery_time:15});
  assert.equal(first.uid,second.uid,'equal UIDs across archives must still have distinct owners');
  card.entries=[first,second];card.loaded=true;card.aboutToAppear();card.updateViewport(true);
  const old=card.changePage(card.pagerRevision);
  old(1);assert.equal(card.currentEntry(),second);assert.equal(at(),anchor+15000);
  card.entries=[second,first];card.onEntriesChanged();
  old(1);assert.equal(card.pageIndex,0);assert.equal(card.currentEntry(),second);assert.equal(at(),anchor+15000);
  const current=card.changePage(card.pagerRevision);
  for(const index of [-1,0.5,2,NaN])current(index);
  card.updateViewport(false);current(1);assert.equal(card.pageIndex,0);assert.equal(at(),0);
  card.updateViewport(true);current(1);assert.equal(card.currentEntry(),first);assert.equal(at(),anchor+60000);
  card.aboutToDisappear();current(0);assert.equal(at(),0);
  card.aboutToAppear();card.updateViewport(true);current(0);
  assert.equal(card.currentEntry(),first);assert.equal(at(),anchor+60000);
  card.entries=[];card.onEntriesChanged();assert.equal(at(),0);
  assert.equal(io.reads+io.refreshes+io.reloads,0);
  card.aboutToDisappear();
});

test('visible note cards share one wake-up and projected text never changes completion, network or cache',async()=>{
  const {card,page,io,row,at,tick,Card}=setup();
  const primary=row(1,{current_resin:198,max_resin:200,resin_recovery_time:30,
    expeditions:[{status:'Ongoing',remained_time:'60'}]});
  const second=row(2,{transformer:{obtained:true,recovery_time:{Second:2}}});
  const entries=[primary,second];
  page.vm.cards=entries;page.aboutToAppear();await Promise.resolve();
  assert.equal(at(),anchor+1000);
  page.onCardRange(0,1);
  card.entries=entries;card.loaded=true;card.aboutToAppear();card.updateViewport(true);card.selectPage(1);
  assert.equal(at(),anchor+1000);
  tick(1000);
  assert.equal(page.displayNow,anchor+1000);assert.equal(card.displayNow,page.displayNow);
  assert.equal(primary.note.expeditions[0].finishText(anchor,page.displayNow),'不足 1 分');
  assert.equal(page.cardRows(second)[5].sub,'1 秒后可再次使用');
  assert.equal(at(),anchor+2000);
  tick(2000);
  assert.match(Card.value(second,4,card.displayNow),/预计/);
  assert.equal(Card.hasDot(second,4),false);assert.equal(second.note.transformer.isReady(),false);
  assert.equal(at(),anchor+30000);
  tick(30000);assert.match(page.cardRows(primary)[1].sub,/预计/);
  assert.equal(page.cardRows(primary)[5].showProgress,false);
  assert.equal(at(),anchor+60000);tick(60000);
  assert.match(primary.note.expeditions[0].finishText(anchor,page.displayNow),/预计/);
  assert.equal(primary.note.finishedExpeditionCount(),0);
  assert.equal(at(),anchor+7200001);
  tick(7200000);assert.equal(page.refreshTimeStale(primary),false);
  tick(7200001);assert.equal(page.refreshTimeStale(primary),true);
  card.canRefresh=true;
  assert.equal(card.refreshTimeText(),resources()('app.string.note_refresh_check'));assert.equal(at(),0);
  assert.deepEqual(io,{reads:1,refreshes:0,reloads:1});
  card.aboutToDisappear();page.aboutToDisappear();
});

test('changing the visible role, range or route cancels stale callbacks and recomputes directly on return',async()=>{
  const {card,page,io,row,at,tick,timers}=setup();
  const entries=[row(1,{transformer:{obtained:true,recovery_time:{Second:15}}}),
    row(2,{current_resin:190,max_resin:200,resin_recovery_time:90})];
  card.entries=entries;card.loaded=true;card.aboutToAppear();
  assert.equal(at(),0);card.updateViewport(true);assert.equal(at(),anchor+1000);
  const stale=timers.values().next().value.callback;
  card.selectPage(1);assert.equal(at(),anchor+90000);
  card.updateViewport(false);assert.equal(at(),0);
  tick(20000);stale();assert.equal(at(),0);assert.equal(card.displayNow,anchor);
  card.updateViewport(true);assert.equal(card.displayNow,anchor+20000);
  card.active=false;card.syncNoteClock();assert.equal(at(),0);
  card.aboutToDisappear();
  const third=row(3,{transformer:{obtained:true,recovery_time:{Minute:2}}});
  page.vm.cards=entries.concat(third);page.aboutToAppear();await Promise.resolve();
  page.onCardRange(1,1);assert.equal(at(),anchor+90000);
  page.onCardRange(-1,0);assert.equal(at(),anchor+90000);
  page.onCardRange(1,2);assert.equal(at(),anchor+61000);
  for(const field of ['foreground','active','pageVisible','isLoggedIn']){
    page[field]=false;page.onVisibilityChanged();assert.equal(at(),0);
    page[field]=true;page.onVisibilityChanged();assert.equal(at(),anchor+61000);
  }
  page.pageVisible=false;page.onVisibilityChanged();tick(130000);
  page.pageVisible=true;page.onVisibilityChanged();
  assert.match(page.cardRows(third)[5].main,/预计/);
  assert.equal(at(),anchor+7200001);
  page.vm.invalidate();assert.equal(at(),0);
  page.vm.cards=entries;page.vm.onCardsChanged(entries);
  assert.equal(at(),anchor+7200001);
  page.aboutToDisappear();assert.equal(at(),0);
  assert.equal(io.refreshes,0);assert.equal(io.reads,1);
});

test('preloaded phone tabs may fill only their own empty tracked role once when first shown',async()=>{
  const {page,io,row}=setup();
  page.active=false;page.vm.cards=[{userId:1,uid:page.currentUid,tracked:true}];
  page.aboutToAppear();await new Promise(resolve=>setImmediate(resolve));assert.equal(io.refreshes,0);
  page.active=true;page.onVisibilityChanged();page.onVisibilityChanged();
  assert.equal(io.refreshes,1);
  for(const entry of [row(1,{}),{userId:2,uid:page.currentUid,tracked:true},{userId:1,uid:page.currentUid,tracked:false}]){
    page.vm.cards=[entry];await page.readCache(page.viewer,true);assert.equal(io.refreshes,1);
  }
  const old=page.viewer;page.aboutToDisappear();
  await page.readCache(old,true);assert.equal(io.refreshes,1);
  assert.match(source,/DailyNoteLabels\.expedition\(item\.source, item\.captured, this\.displayNow\)/);
  assert.match(source,/item\.source\.passedSecond\(item\.captured, this\.displayNow\)/);
  assert.match(source,/\.onScrollIndex\(/);
  assert.match(read('pages/Index'),/pageVisible: this\.homeRouteVisible/);
});

test('CN 04:00 retires the old commission count and only Monday also retires weekly discounts',()=>{
  const {page,row,Card,io}=setup();
  const text=resources();
  for(const day of [12,13]){
    // December 13 at 20:00 UTC is Monday, December 14 at 04:00 in China.
    const reset=Date.UTC(2026,11,day,20);
    const current=row(1,{finished_task_num:4,total_task_num:4,is_extra_task_reward_received:false,
      resin_discount_num_limit:3,remain_resin_discount_num:2});
    const note=current.note;
    note.refreshTime=reset-1000;
    const original=note.rawJson;
    page.displayNow=reset-1;
    assert.equal(note.nextDisplayChange(reset-1,true),reset);
    assert.equal(note.nextDisplayChange(reset-1,false),reset);
    assert.equal(Card.value(current,2,reset-1),'4/4');assert.equal(Card.hasDot(current,2,reset-1),true);
    assert.equal(page.cardRows(current)[3].sub,text('app.string.note_task_unclaimed'));
    page.displayNow=reset;
    const rows=page.cardRows(current);
    assert.equal(rows[3].main,'—');assert.equal(rows[3].sub,text('app.string.widget_refresh'));
    assert.equal(rows[3].showProgress,false);assert.equal(Card.hasDot(current,2,reset),false);
    assert.equal(Card.value(current,2,reset),'—');
    assert.equal(rows[4].main,day===13?'—':'1/3');assert.equal(rows[4].showProgress,day!==13);
    assert.equal(Card.value(current,3,reset),rows[4].main);
    assert.equal(note.rawJson,original);assert.equal(note.formattedTask(),'4/4');
    assert.equal(note.cardFields().taskState,'claimable','persisted facts are not changed by the clock');
    const claimed=row(1,{daily_task:{finished_num:4,total_num:4,is_extra_task_reward_received:true}});
    claimed.note.refreshTime=reset-1;
    assert.equal(claimed.note.commissionState(reset-1),'claimed');
    assert.equal(claimed.note.commissionState(reset),'reset');
    assert.equal(page.cardRows(claimed)[3].showProgress,false);
  }
  assert.equal(io.reads+io.refreshes+io.reloads,0);
});

test('encounter points follow the tapped owner across refresh and close when hidden, removed or detached',()=>{
  const {page,row,io}=setup();
  function entry(id,amount,visible=true){
    return row(id,{daily_task:{finished_num:2,total_num:4,attendance_visible:visible,stored_attendance:amount}});
  }
  const a=entry(1,1.25),b=entry(2,7.5),hidden=entry(1,8,false);
  page.vm.cards=[a,b];page.aboutToAppear();
  const daily=page.cardRows(b)[3];
  assert.equal(daily.main,'2/4');assert.equal(daily.attendanceOwner,2);
  assert.equal(page.cardRows(hidden)[3].attendanceOwner,0);
  page.openAttendance(daily.attendanceOwner,daily.attendanceUid);
  assert.equal(page.showAttendance,true);assert.equal(page.attendanceEntry.note.dailyTask.storedAttendance,7.5);
  page.vm.cards=[entry(2,9.25),a];page.vm.onCardsChanged(page.vm.cards);
  assert.equal(page.attendanceEntry.note.dailyTask.storedAttendance,9.25);
  page.vm.cards=[a];page.vm.onCardsChanged(page.vm.cards);
  assert.equal(page.showAttendance,false);assert.equal(page.attendanceEntry,undefined);
  page.openAttendance(2,a.uid);assert.equal(page.showAttendance,false);
  page.openAttendance(1,a.uid);assert.equal(page.showAttendance,true);
  page.vm.cards=[hidden];page.vm.onCardsChanged(page.vm.cards);
  assert.equal(page.attendanceEntry,undefined);assert.equal(page.showAttendance,false);
  page.vm.cards=[a];page.openAttendance(1,a.uid);page.aboutToDisappear();
  assert.equal(page.attendanceEntry,undefined);assert.equal(io.refreshes,0);
  page.openAttendance(1,a.uid);assert.equal(page.showAttendance,false);
});

test('encounter sheet ticks independently, preserves fractional points and cancels on hide, expiry and teardown',()=>{
  const {sheet,row,tick,at,io}=setup();
  const note=row(1,{daily_task:{attendance_visible:true,stored_attendance:15.125,
    stored_attendance_refresh_countdown:90061,attendance_rewards:[{status:'AttendanceRewardStatusWaitTaken',progress:2000}]}}).note;
  Object.assign(sheet,{active:true,task:note.dailyTask,captured:anchor});
  sheet.aboutToAppear();
  assert.equal(sheet.countdownText(),'1.01:01:01');assert.equal(at(),anchor+1000);
  assert.equal(sheet.statusText(note.dailyTask.attendanceRewards[0].status),'等待领取');
  tick(1700);assert.equal(sheet.countdownText(),'1.01:01:00');assert.equal(at(),anchor+2000);
  sheet.active=false;sheet.syncCountdown();assert.equal(at(),0);
  tick(90060499);sheet.active=true;sheet.syncCountdown();
  assert.equal(sheet.countdownText(),'00:00:01');assert.equal(at(),anchor+90061000);
  tick(90061000);assert.equal(sheet.remaining,0);assert.equal(at(),0);
  assert.equal(sheet.task.storedAttendance,15.125);
  assert.equal(sheet.task.attendanceRewards[0].status,2);
  sheet.captured=anchor+90061000;sheet.syncCountdown();assert.ok(at()>0);
  sheet.aboutToDisappear();assert.equal(at(),0);assert.equal(io.refreshes,0);
});

test('no-reset snapshots cancel the previous sheet clock without dropping point or reward details',()=>{
  const {sheet,row,at}=setup();
  const status=seconds=>row(1,{daily_task:{attendance_visible:true,stored_attendance:'7.125',
    stored_attendance_refresh_countdown:seconds,attendance_rewards:[{status:'TakenAward',progress:2000}]}}).note.dailyTask;
  Object.assign(sheet,{task:status(86400),captured:anchor,active:true});sheet.aboutToAppear();assert.ok(at()>0);
  sheet.task=status(0xFFFFFFFF-Math.floor(anchor/1000)-3);sheet.syncCountdown();
  assert.equal(sheet.remaining,-1);assert.equal(at(),0);
  assert.equal(sheet.task.storedAttendance,7.125);assert.equal(sheet.task.attendanceRewards.length,1);
  sheet.aboutToDisappear();
});
