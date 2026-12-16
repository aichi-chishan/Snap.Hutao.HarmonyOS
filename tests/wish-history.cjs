// Production offline rules/VM and page lifecycle; doubles are only metadata, navigation and ArkUI.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const os = require('node:os');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const pageSource = fs.readFileSync(path.join(root, 'pages/WishHistoryPage.ets'), 'utf8');
const DAY = 86400000;
const NOW = Date.parse('2026-08-20T12:00:00+08:00');
const plain = value => JSON.parse(JSON.stringify(value));
const deferred = () => { let resolve, reject; const promise = new Promise((a,b) => { resolve=a;reject=b; });return { promise,resolve,reject }; };
const flush = async () => { for(let i=0;i<50;i++)await Promise.resolve(); };
const labels=new Map();
function localized(resource,language='zh_Hans'){
  if(typeof resource==='string')return resource;
  if(!labels.has(language)){
    const names=new Map();
    for(const file of ['ui_labels','gacha_summary_strings']){
      const data=JSON.parse(fs.readFileSync(path.join(root,'../resources',language,'element',file+'.json'),'utf8'));
      for(const entry of data.string)names.set('app.string.'+entry.name,entry.value);
    }
    labels.set(language,names);
  }
  const value=labels.get(language).get(resource.name);
  assert.equal(typeof value,'string',language+' '+resource.name);
  let next=0;
  return value.replace(/%(?:(\d+)\$)?[sd]/g,(_token,index)=>{
    const arg=resource.args[index?Number(index)-1:next++];
    assert.notEqual(arg,undefined,resource.name);return String(arg);
  });
}
function harness() {
  const modules=new Map();
  const state={events:[],avatars:[],weapons:[],reads:[],routes:[],bannerRequests:[],timers:new Map(),cleared:[],nextTimer:0,now:NOW,delays:[]};
  const metadata={
    GachaEventMeta:class {},WikiAvatarMeta:class {},WikiWeaponMeta:class {},
    WikiMetaService:{getGachaEvents:async()=>{state.reads.push('events');return state.events;},
      getAvatars:async()=>{state.reads.push('avatars');return state.avatars;},
      getWeapons:async()=>{state.reads.push('weapons');return state.weapons;}}
  };
  const globals={Observed:v=>v,Entry:v=>v,Component:v=>v,Prop:()=>{},State:()=>{},StorageProp:()=>()=>{},Watch:()=>()=>{},KeyType:{Down:0},
    $r:(name,...args)=>({name,args}),
    Date:class extends Date {static now(){return state.now;}},
    setTimeout:(callback,delay)=>{const id=++state.nextTimer;state.delays.push(delay);state.timers.set(id,callback);return id;},
    clearTimeout:id=>{state.cleared.push(id);state.timers.delete(id);}};
  function load(name) {
    if(modules.has(name))return modules.get(name);
    if(name==='service/WikiMetaService')return metadata;
    if(name==='service/CachedImageService')return {CachedImageService:{fetchToCache:async url=>{state.bannerRequests.push(url);return '';}}};
    if(name==='common/UiSurface')return {UiSurface:{dialogMaterial:()=>undefined},CardSurfaceModifier:class {},SelectMaterialModifier:class {}};
    if(name==='@kit.ArkUI')return {router:{pushUrl:async args=>{state.routes.push(args);}}};
    if(name==='@kit.InputKit')return {KeyCode:{KEYCODE_ESCAPE:2070}};
    if(name.startsWith('components/') && name!=='components/SimpleDataSource')return {};
    let text=fs.readFileSync(path.join(root,name+'.ets'),'utf8');
    if(name==='pages/WishHistoryPage')text=text.slice(0,text.indexOf('  @Builder'))+'}';
    text=text.replace('export struct WishHistoryPage','export class WishHistoryPage');
    const result=ts.transpileModule(text,{reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
    assert.equal(result.diagnostics.length,0,name);
    const m={exports:{}};vm.runInNewContext(`(function(require,module,exports){${result.outputText}\n})`,globals)(id=>load(id.startsWith('@')?id:path.posix.normalize(path.posix.join(path.posix.dirname(name),id))),m,m.exports);
    modules.set(name,m.exports);return m.exports;
  }
  const model=load('model/WishHistory');
  const service=load('service/WishHistoryService').WishHistoryService;
  const Model=load('viewmodel/WishHistoryViewModel').WishHistoryViewModel;
  const label=load('common/FeaturedWishLabel').FeaturedWishLabel;
  const Back=load('common/DesktopNavigation').EmbeddedBack;
  function page(){
    const result=Object.assign(new (load('pages/WishHistoryPage').WishHistoryPage)(),{
      getUIContext:()=>({getRouter:()=>load('@kit.ArkUI').router})
    });
    for(const source of [result.source,result.historySource]){
      source.reloads=0;source.updated=[];
      source.registerDataChangeListener({onDataReloaded(){source.reloads++;},onDataChange(index){source.updated.push(index);}});
    }
    return result;
  }
  return {state,model,service,Model,label,page,Back};
}
function event(extra={}) { return {name:'测试祈愿',version:'6.0',order:1,type:301,from:NOW-20*DAY,to:NOW-10*DAY,banner:'https://example.com/banner.png',upOrange:[10000022],upPurple:[],...extra}; }
function meta(id,name='已知物品') { return {id,name,icon:`icon_${id}`}; }
const textLabel=harness().label;
const countdown=(item,now)=>localized(textLabel.countdown(item,now));
function strictTypes() {
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'hutao-wish-history-'));
  const names=['model/WishHistory','service/WishHistoryService','viewmodel/WishHistoryViewModel'];
  for(const name of names){const file=path.join(dir,name+'.ts');fs.mkdirSync(path.dirname(file),{recursive:true});fs.writeFileSync(file,fs.readFileSync(path.join(root,name+'.ets'),'utf8'));}
  fs.writeFileSync(path.join(dir,'service/WikiMetaService.ts'),`export class GachaEventMeta {name='';version='';order=0;type=0;from=0;to=0;banner='';upOrange:number[]=[];upPurple:number[]=[];}\nexport class WikiAvatarMeta {id=0;name='';canonicalName='';icon='';}\nexport class WikiWeaponMeta {id=0;name='';canonicalName='';icon='';}\nexport class WikiMetaService {static async getGachaEvents():Promise<GachaEventMeta[]>{return [];}static async getAvatars(withTexts?:boolean):Promise<WikiAvatarMeta[]>{return [];}static async getWeapons():Promise<WikiWeaponMeta[]>{return [];}}`);
  fs.writeFileSync(path.join(dir,'globals.d.ts'),'declare function Observed<T extends new (...args: never[]) => object>(value:T):T;');
  const program=ts.createProgram([...names.map(name=>path.join(dir,name+'.ts')),path.join(dir,'globals.d.ts')],{strict:true,noEmit:true,target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,experimentalDecorators:true,skipLibCheck:true});
  const errors=ts.getPreEmitDiagnostics(program).filter(d=>d.category===ts.DiagnosticCategory.Error);
  assert.equal(errors.length,0,ts.formatDiagnosticsWithColorAndContext(errors,{getCurrentDirectory:()=>dir,getCanonicalFileName:x=>x,getNewLine:()=> '\n'}));
}
(async()=>{
  await test('featured items can be searched by localized or canonical name',()=>{
    const {service:S,model}=harness();
    const avatar={...meta(10000022,'Featured'),canonicalName:'活动角色'};
    const items=S.build([event()],[avatar],[],NOW).items;
    assert.equal(S.filter(items,model.WishHistoryCategory.FiveStarAvatar,'featured')[0].id,10000022);
    assert.equal(S.filter(items,model.WishHistoryCategory.FiveStarAvatar,'活动角色')[0].name,'Featured');
  });
  await test('pinned Windows exclusions and all four rarity/kind groups',()=>{
    const {service:S}=harness();
    const excludedA=[10000003,10000016,10000041,10000042,10000035,10000069,10000079,10000109,10000006,10000021,10000015,10000062];
    const excludedW=[11501,11502,12501,12502,13502,13505,14501,14502,15501,15502,15515,15518];
    const r=S.build([event({upOrange:[...excludedA,...excludedW,10000022,11509],upPurple:[...excludedA,10000014,11401]})],[],[],NOW);
    assert.deepEqual(plain(r.items.map(x=>[x.id,x.category])),[[11401,3],[11509,2],[10000014,1],[10000022,0]]);
    assert.equal(r.unknownItemCount,4);
    assert.equal(S.build([event({upOrange:[],upPurple:[11501]})],[],[],NOW).items.length,1,'weapon exclusion applies to orange list only, matching Windows');
  });
  await test('future, invalid, reversed and unsupported IDs do not fabricate histories',()=>{
    const {service:S}=harness();
    const invalid=[event({from:0}),event({from:NaN}),event({to:Infinity}),event({to:NOW-30*DAY}),event({from:NOW,to:NOW}),event({to:8640000000000001})];
    const r=S.build([...invalid,event({from:NOW+1,to:NOW+DAY}),event({upOrange:[0,NaN,Infinity,5,999999,10000022.5,10000022,19999999,99999]})],[],[],NOW);
    assert.equal(r.ignoredInvalidEvents,6);assert.equal(r.ignoredFutureEvents,1);assert.equal(r.ignoredItemIds,6);
    assert.equal(r.items.length,3);assert.equal(r.items.find(x=>x.id===19999999).name,'#19999999');assert.equal(r.items.find(x=>x.id===99999).name,'#99999');
    for(const now of [0,NaN,Infinity,-1])assert.throws(()=>S.build([],[],[],now),/当前时间/);
  });
  await test('date boundaries use event END and explicitly distinguish ended from current',()=>{
    const {service:S}=harness();const from=NOW,to=NOW+3*DAY;
    assert.equal(S.build([event({from,to})],[],[],from-1).items.length,0);
    const item=S.build([event({from,to})],[],[],from).items[0];assert.equal(item.lastTime,to);
    assert.equal(S.ongoing(item,from),true);assert.equal(countdown(item,from),'正在 UP · 剩余 3 天');
    assert.equal(countdown(item,to-1),'正在 UP · 剩余不足 1 天');assert.equal(S.ongoing(item,to),false);
    assert.equal(countdown(item,to),'上次 UP 结束不足 1 天');assert.equal(countdown(item,to+DAY),'距上次 UP 结束 1 天');
    assert.equal(S.dateText(Date.parse('2026-08-19T16:00:00Z')),'2026-08-20');assert.equal(S.dateText(NaN),'--');
  });
  await test('nested pools keep start order but count elapsed days and sort by the latest end',()=>{
    const {service:S}=harness();
    const end=NOW+5*DAY;
    const long=event({from:NOW-20*DAY,to:end});
    const short=event({from:NOW-10*DAY,to:NOW-DAY+1234,type:400});
    const other=event({from:NOW-15*DAY,to:NOW-1000,upOrange:[10000029]});
    const events=[short,other,long];
    const items=S.build(events,[],[],NOW).items;
    assert.deepEqual(plain(items.map(x=>x.id)),[10000029,10000022]);
    const item=items[1];
    assert.deepEqual(plain(item.histories.map(h=>h.from)),[short.from,long.from]);
    assert.equal(item.lastTime,end);assert.equal(S.ongoing(item,NOW),true);
    assert.equal(countdown(item,NOW),'正在 UP · 剩余 5 天');
    assert.equal(S.nextLabelChange([item],end-1),end);
    assert.equal(S.ongoing(item,end),false);
    assert.equal(countdown(item,end),'上次 UP 结束不足 1 天');
    assert.equal(S.nextLabelChange([item],end),end+DAY);
    assert.equal(countdown(item,end+DAY-1),'上次 UP 结束不足 1 天');
    assert.equal(countdown(item,end+DAY),'距上次 UP 结束 1 天');
    assert.deepEqual(plain(S.build(events,[],[],end).items),plain(items));
    assert.equal(S.dateText(8640000000000000),'--');
  });
  await test('back-to-back pools switch at the shared boundary without counting the future period early',()=>{
    const {service:S}=harness();
    const first=event({from:NOW-DAY,to:NOW}),second=event({from:NOW,to:NOW+DAY});
    const before=S.build([first,second],[],[],NOW-1);
    assert.equal(before.nextStart,NOW);assert.equal(before.items[0].lastTime,NOW);
    assert.equal(S.nextLabelChange(before.items,NOW-1),NOW);
    const after=S.build([first,second],[],[],NOW),item=after.items[0];
    assert.equal(after.nextStart,0);assert.equal(item.histories.length,2);
    assert.equal(item.lastTime,NOW+DAY);assert.equal(S.ongoing(item,NOW),true);
    assert.equal(countdown(item,NOW),'正在 UP · 剩余 1 天');
    assert.equal(S.nextLabelChange(after.items,NOW),NOW+1);
    assert.equal(countdown(item,NOW-1),'正在 UP · 剩余不足 1 天');
  });
  await test('dual simultaneous pools count once but preserve every distinct pool detail',()=>{
    const {service:S}=harness();const a=event({name:'一池',type:301,upPurple:[10000014,10000014]});const b=event({name:'二池',type:400,upPurple:[10000014]});
    const older=event({from:NOW-50*DAY,to:NOW-40*DAY,upPurple:[10000014]});
    const r=S.build([older,b,a,a],[],[],NOW);const item=r.items.find(x=>x.id===10000014);
    assert.equal(item.histories.length,2);assert.equal(item.histories[0].pools.length,2);
    assert.deepEqual(plain(item.histories[0].pools.map(x=>x.type)),[301,400]);assert.equal(item.lastTime,a.to);
    assert(item.histories[0].pools.every(x=>x.banner==='https://example.com/banner.png'),'banner propagates to every pool detail');
    const different=S.build([a,event({...a,to:a.to+1})],[],[],NOW);assert.equal(different.items.find(x=>x.id===10000014).histories.length,2);
  });
  await test('oldest-last-UP ordering and ties are stable and input arrays are untouched',()=>{
    const {service:S}=harness();const source=[event({upOrange:[10000046,10000022]}),event({from:NOW-50*DAY,to:NOW-40*DAY,upOrange:[10000029]})];
    const before=JSON.stringify(source);const one=S.build(source,[],[],NOW);const two=S.build(source.slice().reverse(),[],[],NOW);
    assert.deepEqual(plain(one.items.map(x=>x.id)),[10000029,10000022,10000046]);assert.deepEqual(plain(one),plain(two));assert.equal(JSON.stringify(source),before);
  });
  await test('names/icons, unknown IDs, category/search and pool labels remain explicit',()=>{
    const {service:S}=harness();const r=S.build([event({upOrange:[10000022,10000029,11509],upPurple:[11401]})],[meta(10000022,'Venti'),meta(10000029,'')],[meta(11509,'雾切之回光')],NOW);
    assert.equal(r.items.find(x=>x.id===10000022).icon,'icon_10000022');assert.equal(r.items.find(x=>x.id===10000029).name,'#10000029');
    assert.equal(S.filter(r.items,0,' vEnTi ')[0].id,10000022);assert.equal(S.filter(r.items,0,'#10000029')[0].id,10000029);
    assert.equal(S.filter(r.items,2,'雾切')[0].id,11509);assert.equal(S.filter(r.items,0,'雾切').length,0);
    assert.equal(localized(textLabel.poolType(500)),'集录祈愿');
    assert.equal(localized(textLabel.poolType(999)),'祈愿类型 999');
    assert.match(localized(textLabel.period({version:'',order:3})),/版本未知.*第 3 期/);
  });
  await test('real bundled metadata uses the production read path and independent occurrence oracle',async()=>{
    const {state,service:S}=harness();const directory=path.resolve('entry/src/main/resources/rawfile/metadata');
    const raw=JSON.parse(fs.readFileSync(path.join(directory,'GachaEvent.json'),'utf8'));
    state.events=raw.map(x=>event({name:x.Name,version:x.Version,order:x.Order,type:x.Type,from:Date.parse(x.From),to:Date.parse(x.To),upOrange:x.UpOrangeList,upPurple:x.UpPurpleList}));
    state.avatars=JSON.parse(fs.readFileSync(path.join(directory,'avatar_meta.json'),'utf8'));state.weapons=JSON.parse(fs.readFileSync(path.join(directory,'weapon_meta.json'),'utf8'));
    const result=await S.load(NOW);assert.deepEqual(state.reads,['events','avatars','weapons']);assert.equal(result.sourceEventCount,raw.length);
    assert(result.items.length>180);assert(result.items.some(x=>x.name==='温迪'));assert(result.items.some(x=>S.ongoing(x,NOW)));
    for(const item of result.items){
      const started=state.events.filter(e=>e.from<=NOW && (e.upOrange.includes(item.id)||e.upPurple.includes(item.id)));
      const expected=new Set(started.map(e=>`${e.from}_${e.to}`));
      assert.equal(item.histories.length,expected.size,`independent dedup: ${item.id}`);
      assert.equal(item.lastTime,Math.max(...started.map(e=>e.to)));
      assert.equal(item.histories[0].from,Math.max(...started.map(e=>e.from)));
      assert(item.histories.every(x=>x.from<=NOW));
    }
    assert(result.items.some(x=>x.histories.some(h=>h.pools.length===2)),'dual pools represented');
    const globalPoolCount=result.items.reduce((n,x)=>n+x.histories.reduce((m,h)=>m+h.pools.length,0),0);assert(globalPoolCount>result.items.reduce((n,x)=>n+x.histories.length,0));
  });
  await test('view-model ignores late older loads and keeps a newer request loading',async()=>{
    const {service:S,Model,model}=harness();const pending=[];S.load=()=>{const gate=deferred();pending.push(gate);return gate.promise;};
    const target=new Model();assert.equal(await target.load(),false);target.activate();const a=target.load(),b=target.load();
    const old=new model.WishHistorySnapshot();old.metadataAvailable=true;old.asOf=1;pending[0].resolve(old);assert.equal(await a,false);assert.equal(target.loading,true);
    const fresh=new model.WishHistorySnapshot();fresh.metadataAvailable=true;fresh.asOf=2;pending[1].resolve(fresh);assert.equal(await b,true);assert.equal(target.snapshot.asOf,2);assert.equal(target.loading,false);
    const c=target.load(),d=target.load();pending[3].resolve(fresh);await d;pending[2].reject(Error('late failure'));assert.equal(await c,false);assert.equal(target.retryNeeded,false);assert.equal(target.snapshot.asOf,2);
  });
  await test('detach/remount fences result and finalizer, filter changes apply to the arriving snapshot',async()=>{
    const {service:S,Model}=harness();const first=deferred(),second=deferred();let calls=0;S.load=()=>++calls===1?first.promise:second.promise;
    const target=new Model();target.activate();const a=target.load();target.invalidate();target.activate();const b=target.load();
    first.resolve(S.build([event()],[],[],NOW));assert.equal(await a,false);assert.equal(target.loading,true);
    target.setFilter(1,'#10000014');second.resolve(S.build([event({upPurple:[10000014]})],[],[],NOW));assert.equal(await b,true);
    assert.equal(target.items.length,1);assert.equal(target.items[0].id,10000014);target.select(10000014);assert.equal(target.selected().id,10000014);target.setFilter(0,'');assert.equal(target.selected(),undefined);
    target.invalidate();assert.equal(await target.load(),false);
  });
  await test('empty metadata, rejected reads and retry have distinct honest states',async()=>{
    const {service:S,Model}=harness();const target=new Model();target.activate();await target.load(NOW);assert.equal(target.loaded,true);assert.equal(target.snapshot.metadataAvailable,false);assert.equal(target.retryNeeded,true);
    S.load=async()=>{throw Error('private IO detail');};await target.load(NOW);assert.equal(target.retryNeeded,true);assert(!JSON.stringify(target).includes('private'));assert.equal(target.items.length,0);assert.equal(target.loading,false);
    S.load=async()=>S.build([event({from:NOW+1,to:NOW+DAY})],[],[],NOW);await target.load(NOW);assert.equal(target.retryNeeded,false);assert.equal(target.snapshot.ignoredFutureEvents,1);assert.equal(target.items.length,0);
  });
  await test('active and past labels, period, grouping, filters and original pool names use real Simplified Chinese and English resources',()=>{
    const {service:S,label:L}=harness(),item=S.build([event({to:NOW+2*DAY})],[],[],NOW).items[0];
    const key=(resource,locale='en')=>localized(resource,locale);
    assert.equal(key(L.countdown(item,NOW)),'Featured · 2 days left');
    assert.equal(key(L.countdown(item,NOW+DAY)),'Featured · 1 day left');
    assert.equal(key(L.countdown(item,item.lastTime-1)),'Featured · Less than a day left');
    assert.equal(key(L.countdown(item,item.lastTime)),'Ended less than a day ago');
    assert.equal(key(L.countdown(item,item.lastTime+DAY)),'Ended 1 day ago');
    assert.equal(key(L.countdown(item,item.lastTime+2*DAY)),'Ended 2 days ago');
    assert.equal(key(L.countdown(item,NaN)),'Period unknown');
    assert.equal(key(L.count(1)),'Featured once');assert.equal(key(L.count(3)),'Featured 3 times');
    assert.equal(key(L.period({version:'6.2',order:1})),'6.2 · First half');
    assert.equal(key(L.period({version:'6.2',order:2}),'zh_Hans'),'6.2 下半');
    assert.equal(key(L.period({version:'6.2',order:3})),'6.2 · Phase 3');
    assert.equal(key(L.poolType(400)),'Character Event Wish-2');assert.notEqual(key(L.poolType(301)),key(L.poolType(400)));
    assert.notEqual(key(L.poolType(400),'zh_Hans'),key(L.poolType(301),'zh_Hans'));
    const overlap=S.build([event({from:NOW-DAY,to:NOW+1,version:'short'}),event({from:NOW-5*DAY,to:NOW+DAY,version:'long'})],[],[],NOW).items[0];
    assert.equal(overlap.histories[0].pools[0].version,'short','history stays in opening order');
    assert.equal(overlap.histories[overlap.lastPeriod].pools[0].version,'long','the label and closing date belong to one period');
    for(const lang of ['zh_Hans','en']){
      const table=labels.get(lang);
      for(const name of ['featured_search','featured_no_match','featured_empty','featured_simultaneous','featured_unavailable','featured_prompt']){
        const value=table.get('app.string.'+name);
        assert.ok(value);assert.equal(/[\u4e00-\u9fff]/u.test(value),lang==='zh_Hans');
      }
    }
  });
  await test('a failed opening, unavailable metadata and a language read keep the last good history without a retry loop',async()=>{
    const {service:S,state,page}=harness(),target=page();
    const first=[event({from:NOW-DAY,to:NOW+2*DAY+64}),event({from:NOW+10,to:NOW+3*DAY})];
    let calls=0;
    S.load=async now=>{calls++;return S.build(first,[meta(10000022,'Venti')],[],now);};
    target.aboutToAppear();await flush();target.filter(0,'Ven');target.select(target.vm.items[0]);
    const item=target.selected,initial=target.vm.snapshot,rows=target.historySource.reloads;
    S.load=async()=>{calls++;throw Error('private path');};
    state.now=NOW+10;target.tick(state.now);await flush();
    assert.equal(target.vm.retryNeeded,true);assert.equal(target.vm.snapshot,initial);
    assert.equal(target.vm.keyword,'Ven');assert.equal(target.selected,item);assert.equal(item.histories.length,1);
    assert.equal(target.vm.nextDisplayChange(),NOW+65);assert.equal(target.historySource.reloads,rows);
    assert.ok([...state.delays].every(delay=>delay>1));assert.equal(calls,2);
    for(let i=0;i<1200;i++)target.tick(NOW+10+i);
    assert.equal(calls,2);assert.equal(target.historySource.reloads,rows);
    target.localeVersion=1;target.onLocaleChanged();await flush();assert.equal(calls,3);
    assert.equal(target.appliedLocaleVersion,0);assert.equal(target.selected,item);assert.equal(target.vm.retryNeeded,true);
    S.load=async now=>{calls++;return S.build([],[],[],now);};
    await target.reload();assert.equal(target.selected,item);assert.equal(target.vm.snapshot,initial);
    S.load=async now=>S.build([event({from:now+DAY,to:now+DAY*2})],[],[],now);
    await target.reload();assert.equal(target.vm.items.length,0);assert.equal(target.selected,undefined);
    assert.equal(target.vm.retryNeeded,false);assert.equal(target.appliedLocaleVersion,1);
    assert.equal(target.vm.keyword,'Ven');assert.equal(target.vm.nextDisplayChange(),state.now+DAY);
    target.aboutToDisappear();assert.equal(state.timers.size,0);
  });
  await test('on clock rollback a failed read cannot expose a banner whose opening is now in the future',async()=>{
    const {service:S,state,page}=harness(),target=page();
    state.events=[event({from:NOW,to:NOW+DAY})];target.aboutToAppear();await flush();
    target.select(target.vm.items[0]);assert.ok(target.selected);
    S.load=async()=>{throw Error('unavailable');};await target.reload(false,NOW-1);
    assert.equal(target.selected,undefined);assert.equal(target.vm.retryNeeded,true);
    assert.equal(target.vm.items.length,0);assert.equal(target.vm.nextDisplayChange(),0);
    target.aboutToDisappear();
  });
  await test('page timers, repeated attachment and stale detached callbacks are owned',async()=>{
    const {service:S,state,page}=harness();const pending=[];S.load=()=>{const gate=deferred();pending.push(gate);return gate.promise;};const target=page();
    target.aboutToAppear();target.onPageShow();assert.equal(pending.length,1);
    assert.equal(state.timers.size,0,'no timer until the first completed read');
    target.onPageHide();assert.equal(state.timers.size,0);target.onPageShow();assert.equal(pending.length,2);const before=target.source.reloads;
    pending[0].resolve(S.build([event()],[],[],NOW));await flush();assert.equal(target.source.reloads,before);assert.equal(target.vm.loading,true);
    pending[1].resolve(S.build([event(),event({from:NOW+1000,to:NOW+DAY})],[],[],NOW));await flush();
    assert.equal(target.source.reloads,before+1);assert.equal(state.timers.size,1);assert.equal(state.delays.at(-1),1000);
    target.tick(NOW+999);assert.equal(pending.length,2);
    target.tick(NOW+1000);assert.equal(pending.length,3);
    target.aboutToDisappear();pending[2].reject(Error('late'));await flush();assert.equal(target.source.reloads,before+1);assert.equal(state.timers.size,0);
  });
  await test('clock ticks skip metadata and history rerenders until an actual event, including future start and rollback',async()=>{
    const {service:S,state,page}=harness();const target=page();
    const source=[
      event({from:NOW-DAY,to:NOW+DAY+1000}),
      event({from:NOW+3*DAY,to:NOW+5*DAY}),
      event({from:NOW+4*DAY,to:NOW+6*DAY}),
      event({from:NOW+10,to:NOW+5}), // Invalid interval cannot schedule a reload.
    ];
    let calls=0;
    S.load=async now=>S.build(source,[meta(10000022)],[],++calls===1?NOW:now);
    target.aboutToAppear();await flush();target.select(target.vm.items[0]);
    const rows=target.source.reloads,history=target.historySource.reloads;
    assert.equal(target.vm.snapshot.nextStart,NOW+3*DAY);
    for(let i=0;i<=1000;i++)target.tick(NOW+i);
    assert.equal(calls,1);assert.equal(target.source.reloads,rows);
    assert.match(countdown(target.selected,target.vm.displayTime),/剩余 1 天/);
    target.tick(NOW+1001);assert.equal(target.source.reloads,rows+1);
    assert.match(countdown(target.selected,target.vm.displayTime),/剩余不足 1 天/);
    target.tick(NOW+DAY+1000);assert.match(countdown(target.selected,target.vm.displayTime),/结束不足 1 天/);
    target.tick(NOW+2*DAY+1000);assert.match(countdown(target.selected,target.vm.displayTime),/结束 1 天/);
    target.tick(NOW+1000);assert.match(countdown(target.selected,target.vm.displayTime),/剩余 1 天/);
    assert.equal(target.historySource.reloads,history);assert.equal(calls,1);
    target.tick(NOW+3*DAY);await flush();assert.equal(calls,2);assert.equal(target.selected.histories.length,2);
    assert.equal(target.vm.snapshot.nextStart,NOW+4*DAY);
    target.tick(NOW-1);await flush();assert.equal(calls,3);assert.equal(target.selected.histories.length,1);
    target.aboutToDisappear();target.tick(NOW+4*DAY);assert.equal(calls,3);assert.equal(state.timers.size,0);
  });
  await test('next visible label boundary agrees with full recomputation for overlaps and repeated items',async()=>{
    const {service:S}=harness();
    const events=[event({from:NOW-2*DAY,to:NOW+2*DAY}),event({from:NOW-DAY,to:NOW+10})];
    const rows=S.build(events,[],[],NOW).items;
    assert.equal(S.nextLabelChange(rows,NOW),NOW+1);
    assert.equal(S.nextLabelChange(rows,NOW+1),NOW+DAY+1);
    assert.equal(S.nextLabelChange(rows,NOW+DAY+1),NOW+2*DAY);
    const many=Array.from({length:2048},(_,i)=>event({from:NOW-(i+2)*DAY,to:NOW-(i+1)*DAY}));
    const item=S.build([...many,...many].reverse(),[],[],NOW).items[0];
    assert.equal(item.histories.length,2048);
    assert.ok(item.histories.every(row=>row.pools.length===1));
    assert.equal(item.lastTime,NOW-DAY);
    let reads=0;
    item.histories=new Proxy(item.histories,{get(rows,key){
      if(typeof key==='string' && /^\d+$/.test(key))reads++;
      return Reflect.get(rows,key);
    }});
    assert.equal(countdown(item,item.lastTime-1),'正在 UP · 剩余不足 1 天');
    assert.equal(S.ongoing(item,NOW),false);
    assert.equal(S.nextLabelChange([item],NOW),NOW+DAY);
    assert.ok(reads<=3,'current labels must not rescan all past occurrences');
  });
  await test('hidden tabs and the background release alarms and resume the previous selection without repeating metadata work',async()=>{
    const {service:S,state,page}=harness();const target=page();
    let loads=0;
    S.load=async now=>{loads++;return S.build([event({from:NOW-DAY,to:NOW+DAY+3000})],[meta(10000022)],[],now);};
    target.routeVisible=false;target.aboutToAppear();await flush();assert.equal(loads,0);
    target.routeVisible=true;target.onRouteVisibility();await flush();
    assert.equal(loads,1);assert.equal(state.timers.size,1);assert.equal(state.delays.at(-1),3001);
    target.select(target.vm.items[0]);const prior=target.selected;const stale=[...state.timers.values()][0];
    target.routeVisible=false;target.onRouteVisibility();assert.equal(state.timers.size,0);
    state.now=NOW+4000;stale();assert.equal(state.timers.size,0);
    target.routeVisible=true;target.onRouteVisibility();await flush();assert.equal(target.selected,prior);
    assert.equal(loads,1);assert.equal(target.vm.displayTime,state.now);
    target.foreground=false;target.onRouteVisibility();assert.equal(state.timers.size,0);
    target.foreground=true;target.onRouteVisibility();await flush();assert.equal(loads,1);assert.equal(state.timers.size,1);
    target.aboutToDisappear();target.onRouteVisibility();assert.equal(state.timers.size,0);
    assert.doesNotMatch(pageSource,/setInterval\(/);
  });
  await test('compact list and detail preserve search on Back, rebind only selection marks and respect window ownership',async()=>{
    const {page,state,Back}=harness();
    state.events=[event({upOrange:[10000022,10000029]})];
    state.avatars=[meta(10000022,'Venti'),meta(10000029,'Vera')];
    const host=new Back(),target=page();target.embeddedBack=host;target.backIndex=1;
    target.aboutToAppear();await flush();target.filter(0,'Ve');
    const original=target.source.getItems(),reloads=target.source.reloads;
    target.select(original[0]);assert.equal(target.selected.id,10000022);
    const details=target.historySource.reloads;
    target.select(original[0]);assert.equal(target.historySource.reloads,details);
    assert.equal(target.source.reloads,reloads);assert.deepEqual(target.source.updated,[0]);
    target.isWide=true;assert.equal(host.consume(1),false,'a two-pane view does not consume Back');
    target.select(original[1]);assert.deepEqual(target.source.updated,[0,0,1]);
    target.isWide=false;assert.equal(host.consume(18),false);assert.equal(host.consume(1),true);
    assert.equal(target.selected,undefined);assert.equal(host.consume(1),false);
    assert.equal(target.vm.keyword,'Ve');assert.equal(target.source.getItems(),original);assert.equal(target.source.reloads,reloads);
    assert.deepEqual(target.source.updated,[0,0,1,1]);
    target.select(original[1]);let stops=0;
    const escape={type:0,keyCode:2070,metaKey:0,getModifierKeyState:()=>false,stopPropagation(){stops++;}};
    target.onDetailKey(escape);target.onDetailKey(escape);assert.equal(stops,1);
    assert.equal(target.vm.keyword,'Ve');assert.equal(target.selected,undefined);
    target.select(original[0]);target.foreground=false;target.onRouteVisibility();assert.equal(host.consume(1),false);
    const newer=page();newer.embeddedBack=host;newer.backIndex=1;newer.aboutToAppear();await flush();
    newer.select(newer.vm.items[0]);target.aboutToDisappear();assert.equal(host.consume(1),true);
    newer.aboutToDisappear();assert.equal(host.consume(1),false);
    assert.match(pageSource,/this\.itemList\(\)[\s\S]*?\.visibility\(this\.isWide \|\| this\.selected === undefined/);
  });
  await test('late and duplicate wiki taps cannot navigate to a new selection or invalidate another window',async()=>{
    const {page,state}=harness(),target=page(),first=deferred(),second=deferred(),routes=[],toasts=[];
    state.events=[event({upOrange:[10000022,10000029]})];
    state.avatars=[meta(10000022,'Venti'),meta(10000029,'Vera')];
    target.getUIContext=()=>({getRouter:()=>({pushUrl(options){
      routes.push(options.params.itemId);return routes.length===1?first.promise:second.promise;
    }}),getPromptAction:()=>({showToast:options=>toasts.push(options.message.name)})});
    target.aboutToAppear();await flush();
    const old=target.vm.items[0];target.select(old);const click=target.wikiAction();
    click();click();assert.deepEqual(routes,[10000022]);
    target.select(target.vm.items[1]);click();assert.deepEqual(routes,[10000022]);
    const next=target.wikiAction();next();assert.deepEqual(routes,[10000022,10000029]);
    first.reject(Error('obsolete'));await flush();assert.equal(target.openingWiki,true);assert.deepEqual(toasts,[]);
    next();assert.equal(routes.length,2);
    second.reject(Error('private'));await flush();assert.equal(target.openingWiki,false);
    assert.deepEqual(toasts,['app.string.featured_wiki_error']);
    await target.reload();next();target.select(old);assert.equal(target.selected.id,10000029);
    assert.equal(routes.length,2);
    target.aboutToDisappear();target.wikiAction()();assert.equal(routes.length,2);
  });
  await test('page Wiki navigation carries only verified known item identity',async()=>{
    const {service:S,state,page}=harness();const target=page();S.load=async()=>S.build([event({upOrange:[10000022,10000029,11509]})],[meta(10000022)],[meta(11509)],NOW);
    target.aboutToAppear();await flush();target.select(target.vm.items.find(x=>x.id===10000022));await target.openWiki();assert.deepEqual(plain(state.routes[0]),{url:'pages/WikiAvatarPage',params:{itemId:10000022}});
    target.select(target.vm.items.find(x=>x.id===10000029));await target.openWiki();assert.equal(state.routes.length,1);
    target.filter(2,'');target.select(target.vm.items[0]);await target.openWiki();assert.equal(state.routes[1].url,'pages/WikiWeaponPage');assert.equal(state.routes[1].params.itemId,11509);
    target.aboutToDisappear();await target.openWiki();assert.equal(state.routes.length,2);
  });
  await test('locale reload preserves the selected item and filters without fetching banners',async()=>{
    const {service:S,state,page}=harness();const target=page();let name='Venti';
    S.load=async()=>S.build([event()],[{...meta(10000022,name),canonicalName:'温迪'}],[],NOW);
    target.aboutToAppear();await flush();target.filter(0,'Venti');target.select(target.vm.items[0]);await flush();
    assert.equal(target.selected.id,10000022);const requests=state.bannerRequests.length;assert.equal(requests,0);
    const row=target.selected.histories[0],key=target.historyKey(row);
    target.vm.snapshot.asOf+=60000;assert.equal(target.historyKey(row),key,'minute changes keep the banner mounted');
    assert.notEqual(target.historyKey({...row,pools:[{...row.pools[0],banner:'https://example.test/changed'}]}),key);
    assert.equal(target.cacheOnly,false);assert.ok(pageSource.includes('WishBannerImage({ url: pool.banner'));
    assert.doesNotMatch(pageSource,/preloadBanners|bannerPaths|CachedImageService|file:\/\//);
    name='ウェンティ';target.localeVersion=1;target.onLocaleChanged();await flush();
    assert.equal(target.vm.keyword,'Venti');assert.equal(target.vm.category,0);assert.equal(target.vm.items.length,0);
    assert.equal(target.selected.id,10000022);assert.equal(target.selected.name,'ウェンティ');
    assert.equal(target.appliedLocaleVersion,1);assert.equal(state.bannerRequests.length,requests);assert.equal(target.cacheOnly,true);
    target.aboutToDisappear();
  });
  await test('pure production model/service/VM pass strict TypeScript with typed metadata boundary',strictTypes);
  await test('page structure keeps API 26 lazy responsive/offline controls',()=>{
    assert.match(pageSource,/Number\(area\.width\) >= 840/);assert.equal((pageSource.match(/LazyForEach\(/g)||[]).length,2);
    assert.doesNotMatch(pageSource,/isLoggedIn|currentUid|GachaRepo|HutaoCloud|\.fontColor\(Color\.|#[0-9a-fA-F]{6}/);
    assert.match(pageSource,/remoteFallback: false/);assert.match(pageSource,/\.height\(44\)/);assert.match(pageSource,/\.hoverEffect\(HoverEffect.Highlight\)/);
    assert.doesNotMatch(pageSource,/ignoredText|metadataText|ignoredInvalidEvents|sourceEventCount|ignoredItemIds|startedEventCount|unknownItemCount/);
    assert.match(pageSource,/item\.known/);
    assert.match(pageSource,/\.accessibilityGroup\(true\)\.accessibilitySelected/);
    assert.doesNotMatch(pageSource,/['"`][^'"`\n]*[\u4e00-\u9fff]/u,'the view uses localized UI text');
    for(const name of ['WishHistoryService','WishHistoryViewModel'])assert.doesNotMatch(fs.readFileSync(path.join(root,name.includes('ViewModel')?'viewmodel':'service',name+'.ets'),'utf8'),/UserService|GachaRepo|HutaoCloud|http\.create/);
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
