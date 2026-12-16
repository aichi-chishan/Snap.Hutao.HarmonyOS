// The launcher merges fields. Exercise production form writers and a deliberately out-of-order platform.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const source = file => fs.readFileSync(path.join(__dirname,'../entry/src/main/ets',file+'.ets'),'utf8').replaceAll('\r\n','\n');
const deferred = () => { let resolve; const promise = new Promise(done=>{ resolve=done; }); return {promise,resolve}; };
const slots = Array.from(source('widgets/pages/DailyNoteCard').matchAll(/@Local (entry[1-5]_\w+):/g), m => m[1]);

function compile(text, mocks) {
  const code=ts.transpileModule(text,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true
  }});
  assert.deepEqual(code.diagnostics,[]);
  const exports={};
  vm.runInNewContext(code.outputText,{exports,...mocks});
  return exports;
}
function snapshot(empty=false) {
  const data={nickname:empty?'':'Primary',nicknameSource:empty?'':'role',resin:empty?'--':'60',maxResin:empty?'--':'200',
    entryCount:empty?'0':'6',extraPage:'2',taskState:empty?'unknown':'claimable',tipText:''};
  for(const key of slots)data[key]=empty?'':'secondary';
  return data;
}
function fixture() {
  const writes=[],host=new Map(), settings={primary:'weekly',secondary:'coin',showNickname:true,showExtras:true,artScale:110,artVisibility:78,blurRadius:4};
  const state={data:snapshot(),reads:0,lookups:0,forms:[{formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'wide',dimension:3},{formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'small',dimension:2}]};
  const platform={
    async getPublishedRunningFormInfos(){state.lookups++;return state.forms;},
    async updateForm(id,data){
      writes.push({id,data});
      if(state.wait)await state.wait(id,data);
      host.set(id,{...host.get(id),...data});
    }
  };
  const text=source('service/DailyNoteService');
  const start=text.indexOf('class DailyNoteCardTarget {'),header=text.indexOf('  private timer:',start);
  const publish=text.indexOf('  async publishCard(',header), end=text.indexOf('  async evalAndNotify(',publish);
  assert.ok(start>=0 && start<header && header<publish && publish<end);
  const {DailyNoteService}=compile(text.slice(start,header)+text.slice(publish,end)+'\n}',{
    formProvider:platform,formBindingData:{createFormBindingData:data=>data},
    FormSnapshot:{MAX_ENTRIES:6},Logger:{warn(){}},
    DailyCardOptionsService:{current:()=>({...settings}),save:async next=>{Object.assign(settings,next);}}
  });
  const service=new DailyNoteService();
  service.cardDataForCurrentOwner=async()=>{ state.reads++;return {...state.data}; };
  return {service,state,writes,host,settings,platform};
}
function noExtras(row) {
  assert.equal(slots.length,60);
  for(const key of slots)assert.equal(row[key],'',key);
  assert.equal(row.extraPage,'0');
}
test('account snapshots can only reach the registered daily-note form and extension',async()=>{
  const {service,state,host,writes}=fixture();
  const types=['NameCardGallery','CharacterPortrait','ScenicClock','CharacterBirthday'];
  state.forms.push(...types.map(kind=>({formId:kind,formName:kind,dimension:3,abilityName:'DecorFormExtensionAbility'})));
  state.forms.push({formName:'DailyNoteCard',formId:'wrong',dimension:3,abilityName:'DecorFormExtensionAbility'},
    {formName:'ScenicClock',formId:'other',dimension:2,abilityName:'DailyNoteFormExtensionAbility'},
    {formId:'missing',dimension:2});
  await service.pushAllCards(undefined,true);
  for(const id of [...types,'missing','wrong','other'])await service.publishCard(id);
  assert.deepEqual([...host.keys()].sort(),['small','wide']);assert.equal(writes.length,2);
  assert.equal(host.get('wide').artScale,'110');assert.equal(host.get('small').artVisibility,'78');
  assert.equal(host.get('wide').blurRadius,'4');
  state.forms=state.forms.slice(2);
  const before=state.reads;await service.pushAllCards(undefined,true);
  assert.equal(state.reads,before,'a desktop with only art never needs a daily snapshot');
});

test('recreated form size is checked, failed size lookup erases every secondary field',async()=>{
  const {service,host,state,platform}=fixture();
  await service.publishCard('wide');
  assert.equal(host.get('wide').entry5_resin,'secondary');
  assert.equal(host.get('wide').formDimension,'3');
  await service.publishCard('wide','',undefined,2);
  assert.equal(state.lookups,1,'explicit valid dimension needs no discovery');
  assert.equal(host.get('wide').formDimension,'2');
  noExtras(host.get('wide'));
  await service.publishCard('wide','',undefined,3);
  state.forms=[];
  await service.publishCard('wide','',undefined,99);
  noExtras(host.get('wide'));assert.equal(host.get('wide').formDimension,'2');
  platform.getPublishedRunningFormInfos=async()=>{throw Error('extension restarted');};
  await service.publishCard('wide');noExtras(host.get('wide'));
  assert.equal(service.deliveries.size,0);
});

test('display choices redact the wire payload, share both projections, and preserve failed-save semantics',async()=>{
  const {service,host,state,settings}=fixture();
  await service.pushAllCards(undefined,true);
  assert.equal(state.reads,2);
  assert.equal(host.get('wide').entry1_nickname,'secondary');
  assert.equal(host.get('wide').primaryDetail,'weekly');
  noExtras(host.get('small'));
  assert.equal(await service.setCardOptions({...settings,showNickname:false}),true);
  const wide=host.get('wide');
  assert.equal(wide.showNickname,'0');assert.equal(wide.nickname,'');
  assert.equal(wide.nicknameSource,'');
  for(let i=1;i<=5;i++)assert.equal(wide['entry'+i+'_nickname'],'');
  assert.equal(wide.entry2_resin,'secondary','name redaction is separate from role visibility');
  assert.equal(host.get('small').nickname,'');
  assert.equal(await service.setCardOptions({...settings,showExtras:false,primary:'transformer'}),true);
  noExtras(host.get('wide'));assert.equal(host.get('wide').entryCount,'1');
  assert.equal(state.reads,6);assert.equal(state.lookups,3);
  state.wait=async id=>{if(id==='small')throw Error('host unavailable');};
  assert.equal(await service.setCardOptions({...settings,primary:'none'}),false);
  assert.equal(settings.primary,'none');assert.equal(host.get('wide').primaryDetail,'none');
  assert.equal(service.deliveries.size,0);
});

test('a late correction never overwrites newer privacy choices, a clear, or a resize',async()=>{
  for(const event of ['private','clear','resize']){
    const {service,host,settings,state,writes}=fixture();
    const entered=deferred(),resume=deferred();
    let calls=0;
    state.wait=async(id,data)=>{
      if(id!=='wide')return;
      if(++calls===1){state.data.resin='80';return;}
      if(calls===2){assert.equal(data.resin,'80');entered.resolve();await resume.promise;}
    };
    const first=service.publishCard('wide','loading',undefined,3);
    await entered.promise;
    if(event==='clear'){state.data=snapshot(true);await service.pushAllCards(undefined,true);}
    else if(event==='private')await service.setCardOptions({...settings,showNickname:false,showExtras:false});
    else {state.forms[0].dimension=2;await service.pushAllCards(undefined,true);}
    assert.ok(host.has('small'),'another form completes while the previous update is pending');
    const current=host.get('wide');noExtras(current);
    resume.resolve();await first;
    assert.deepEqual(host.get('wide'),current,event);
    assert.equal(host.get('wide').tipText,'');
    assert.equal(writes.filter(write=>write.id==='wide').length,4);
    assert.equal(service.deliveries.size,0);
  }
});

test('a size change during the last launcher write repaints locally and error text never leaves the extension',async()=>{
  const text=source('widgets/DailyNoteFormExtensionAbility');
  const calls=[],entered=deferred(),resume=deferred();let reads=0;
  const daily={publishCard:async(id,tip,guard,size,live)=>{
    calls.push([id,tip,size]);assert.equal(live(),true);
    if(calls.length===2){entered.resolve();await resume.promise;}
  }};
  const app=compile(text,{
    require:name=>{
      if(name==='@kit.FormKit')return {FormExtensionAbility:class{},formInfo:{FormParam:{DIMENSION_KEY:'size'}}};
      if(name.endsWith('/DailyNoteService'))return {DailyNoteService:{getInstance:()=>daily}};
      if(name.endsWith('/BackgroundTaskService'))return {BackgroundTaskService:{refreshWidget:async()=>{
        reads++;return {status:'retry',message:'do not send private upstream text'};}}};
      return {};
    }
  });
  const ability=new app.default();ability.ensureRuntime=async()=>{};
  ability.dimensions.set('card',3);
  const request=ability.refreshCard('card');
  await entered.promise;ability.onUpdateForm('card',{size:2});resume.resolve();await request;
  assert.equal(reads,1);
  assert.deepEqual(calls,[['card','loading',3],['card','failed',3],['card','failed',2]]);
  assert.equal(ability.refreshing.size,0);assert.equal(ability.generations.size,0);
});
