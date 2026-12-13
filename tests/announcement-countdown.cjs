const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const read = name => fs.readFileSync(path.join(__dirname,'../entry/src/main/ets',name+'.ets'),'utf8').replaceAll('\r\n','\n');
function load(name,scope={}) {
  let source=read(name);
  if(name.endsWith('AnnouncementTile')){
    source=source.slice(0,source.indexOf('  build() {')).replace('@Reusable\n@Component\nexport struct','export class')+'}';
  }
  const out=ts.transpileModule(source,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
  assert.equal(out.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(out.outputText,{exports, ...scope});
  return exports;
}
const models=load('model/Announcement');
const {Announcement,AnnouncementType,AnnouncementCountdown:Countdown,AnnouncementUnit:Unit}=models;
const minute=60000,hour=60*minute,day=24*hour,base=Date.UTC(2026,11,13,8);
test('naive announcement times use their response offset, while zoned ISO and Unix times remain absolute',()=>{
  for(const offset of [8,0,1,-5])assert.equal(Announcement.parseTime('2026-12-13 08:00:00',offset),base-offset*hour);
  for(const raw of ['2026-12-13T08:00:00Z','2026-12-13 16:00:00+08:00','2026-12-13 03:00:00-0500',
    base,base/1000,String(base),String(base/1000)])assert.equal(Announcement.parseTime(raw,-5),base);
  assert.equal(Announcement.parseTime('2026-12-13 16:00:00.1234567',8),base+123);
  for(const invalid of ['2026-02-29 00:00:00','2026-04-31 08:00:00','2026-12-13 24:01:00',
    '2026-12-13T08:00:00+14:30',NaN,Infinity,1e40,null,{},'','yesterday'])assert.equal(Announcement.parseTime(invalid),0);
});
test('activity labels switch on the exact start, end, urgency, day and sub-hour boundaries',()=>{
  const item=Object.assign(new Announcement(),{type:AnnouncementType.ACTIVITY,startTime:base,endTime:base+20*day});
  for(const [left,unit,amount] of [[day+1,Unit.Days,1],[day,Unit.Hours,24],[hour,Unit.Hours,1],
    [hour-1,Unit.Minutes,59],[minute,Unit.Minutes,1],[minute-1,Unit.Soon,0],[1,Unit.Soon,0]]){
    const badge=Countdown.at(item,base-left);
    assert.equal(badge.unit,unit);assert.equal(badge.amount,amount);assert.equal(badge.pending,true);
    assert.ok(badge.nextAt>base-left&&badge.nextAt<=base);
  }
  const started=Countdown.at(item,base);
  assert.equal(started.pending,false);assert.equal(started.urgent,false);
  assert.equal(Countdown.at(item,base+10*day-1).nextAt,base+10*day);
  assert.equal(Countdown.at(item,base+10*day).urgent,true);
  assert.equal(Countdown.at(item,item.endTime).unit,Unit.None);
  assert.equal(Countdown.at(item,item.endTime).nextAt,0);
  item.endTime=base+731*day;
  assert.equal(Countdown.at(item,base).unit,Unit.None);
  assert.equal(Countdown.at(item,base).nextAt,base+day);
  item.endTime=base-1;
  assert.equal(Countdown.at(item,base-minute).unit,Unit.None);
  item.type=2;assert.equal(Countdown.at(item,base).nextAt,0);
});
test('visible tiles share one native timer and release it on hide, background, recycle or detachment',()=>{
  let now=base,serial=0;
  const pending=new Map();
  const native={Date:class extends Date {static now(){return now;}},
    setTimeout:(fn,ms)=>{pending.set(++serial,{fn,ms});return serial;},clearTimeout:key=>pending.delete(key)};
  const clock=load('viewmodel/AnnouncementClock',native);
  const {AnnouncementTile}=load('components/AnnouncementTile',{...native,$r:(key,val)=>[key,val],
    require:id=>id.endsWith('AnnouncementClock')?clock:id.endsWith('/Announcement')?models:{},
    State(){},Prop(){},Watch:()=>()=>{},StorageProp:()=>()=>{}});
  const execute=()=>{assert.equal(pending.size,1);const [id,alarm]=[...pending][0];pending.delete(id);now+=alarm.ms;alarm.fn();};
  const tiles=Array.from({length:50},(_,i)=>{
    const tile=new AnnouncementTile();
    tile.item=Object.assign(new Announcement(),{id:i,type:1,startTime:base+900, endTime:base+12*minute+900});
    tile.aboutToAppear();return tile;
  });
  assert.equal(pending.size,0);
  for(const tile of tiles)tile.setInView(true);
  assert.equal(pending.size,1);const stale=[...pending.values()][0];
  for(const tile of tiles){tile.foreground=false;tile.updateBadge();}
  assert.equal(pending.size,0);
  stale.fn();assert.equal(pending.size,0);
  const tile=tiles[0];tile.foreground=true;tile.updateBadge();
  assert.deepEqual(tile.badgeText(),['app.string.announcement_starts_soon',undefined]);
  execute();assert.equal(now,base+900);
  assert.deepEqual(tile.badgeText(),['app.string.announcement_ends_minutes',12]);
  tile.active=false;tile.updateBadge();assert.equal(pending.size,0);
  tile.active=true;tile.updateBadge();assert.equal(pending.size,1);
  tile.aboutToRecycle();assert.equal(pending.size,0);
  tile.aboutToReuse({item:Object.assign(new Announcement(),{id:99,type:1,startTime:0,endTime:now+100}),
    active:true,showType:true,onOpen:()=>{}});
  tile.setInView(true);assert.equal(tile.item.id,99);assert.equal(tile.showType,true);
  assert.deepEqual(tile.badgeText(),['app.string.announcement_ends_soon',undefined]);
  execute();assert.equal(tile.badge.unit,Unit.None);assert.equal(pending.size,0);
  const other=tiles[1];other.foreground=true;other.updateBadge();
  other.setInView(false);assert.equal(pending.size,0);
  other.setInView(true);assert.equal(pending.size,1);
  other.aboutToDisappear();assert.equal(pending.size,0);
});
