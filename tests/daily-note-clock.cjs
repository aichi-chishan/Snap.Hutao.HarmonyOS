// Exercise the real component lifecycle, model and shared alarm with a deterministic wall clock.
// Only the ArkUI DSL, database and network are stubbed. No timers are installed on the host.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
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
    $r:key=>key
  };
  class Notes {
    cards = [];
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
  const {DailyNotePage}=load('pages/DailyNotePage',component('DailyNotePage',source)+
    methods('  private makeRow(', '  /** shimmer 行：')+
    methods('  private refreshTimeText(', '  private onCardRemove(')+'\n}');
  const {HomeDailyNoteCard}=load('components/HomeDailyNoteCard',
    component('HomeDailyNoteCard',read('components/HomeDailyNoteCard'))+'\n}');
  const card=new HomeDailyNoteCard(),page=new DailyNotePage();
  Object.assign(page,{ownerId:1,currentUid:'100000001',isLoggedIn:true});
  const row=(id,data)=>{
    const note=DailyNote.fromJson(data);note.refreshTime=anchor;
    return {userId:id,uid:page.currentUid,tracked:true,note,archonProgress:-1,archonTotal:0};
  };
  function at(){
    assert.ok(timers.size<=1,'all card owners must share a single timer');
    return timers.values().next().value?.at??0;
  }
  function tick(offset) {
    now=anchor+offset;
    for(const [key,timer] of [...timers]) if(timer.at<=now && timers.delete(key))timer.callback();
  }
  return {card,page,io,row,at,tick,timers,Card:HomeDailyNoteCard};
}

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
  assert.match(card.displayedRefreshTime(),/已过期/);assert.equal(at(),0);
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
  assert.match(source,/item\.source\.finishText\(item\.captured, this\.displayNow\)/);
  assert.match(source,/item\.source\.passedSecond\(item\.captured, this\.displayNow\)/);
  assert.match(source,/\.onScrollIndex\(/);
  assert.match(read('pages/Index'),/pageVisible: this\.homeRouteVisible/);
});
