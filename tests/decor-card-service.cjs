// Separate module graphs stand in for the UI and the form host. Only their private SQLite store is shared.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { DatabaseSync } = require('node:sqlite');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const main = path.resolve(__dirname, '../entry/src/main');
const raw = name => path.join(main, 'resources/rawfile', name);
const roster = JSON.parse(fs.readFileSync(raw('metadata/avatar_meta.json'), 'utf8'));
const pictures = fs.readdirSync(raw('icons/NameCardPic'));
const icons = fs.readdirSync(raw('icons/AvatarIcon'));
const read = file => fs.readFileSync(path.join(main, 'ets', file + '.ets'), 'utf8');
const scripts = new Map();
const tick = () => new Promise(resolve => setImmediate(resolve));
const keys = ['formDimension','picture','icon','characterName','characterTitle','birth','daysLeft','artScale','blurRadius'].sort();
const kinds = ['NameCardGallery','CharacterPortrait','ScenicClock','CharacterBirthday'];
const defaults = [10000046,10000037,10000047,10000089];
const form = (formId,formName,dimension=2) => ({
  formId,formName,dimension,moduleName:'entry',abilityName:'DecorFormExtensionAbility'
});
function payload(data) {
  assert.deepEqual(Object.keys(data).sort(),keys);
  assert.ok(Object.values(data).every(item=>typeof item==='string'));
  assert.ok(pictures.includes(data.picture+'.png'));
  assert.ok(icons.includes(data.icon+'.png'));
}
function fixture(t) {
  const db=new DatabaseSync(':memory:');
  t.after(()=>db.close());
  const state={now:new Date(2028,1,28,12),roster,reads:[],opens:[],catalogReads:0,closed:0,queries:0,
    forms:kinds.map((kind,i)=>form('form-'+i,kind,i%2?3:2)),writes:[],display:new Map()};
  class Clock extends Date {
    constructor(...args){if(args.length)super(...args);else super(state.now.getTime());}
    static now(){return state.now.getTime();}
  }
  class Predicates {
    fields=[];args=[];
    constructor(name){assert.equal(name,'decor_cards');}
    equalTo(name,value){this.fields.push(name+'=?');this.args.push(value);return this;}
  }
  const database={
    async executeSql(sql,args=[]){db.prepare(sql).run(...args);},
    async querySql(sql,args=[]){
      state.queries++;
      const row=db.prepare(sql).get(...args);
      return {goToFirstRow:()=>!!row,getColumnIndex:name=>name,getString:name=>row[name],
        getLong:name=>Number(row[name]),close(){state.closed++;}};
    },
    async update(values,pred){
      if(state.failSave)throw Error('mock write failure');
      return db.prepare('UPDATE decor_cards SET settings=? WHERE '+pred.fields.join(' AND '))
        .run(values.settings,...pred.args).changes;
    },
  };
  const formProvider={
    async getPublishedRunningFormInfos(){return state.forms.map(row=>({...row}));},
    async getPublishedRunningFormInfoById(id){
      const row=state.forms.find(item=>item.formId===id);
      if(!row)throw Error('absent '+id);
      return {...row};
    },
    async updateForm(id,data){
      if(state.failPublish)throw Error('offline host '+id);
      const gate=state.hold;
      if(gate){state.hold=undefined;gate.enter.resolve();await gate.exit.promise;}
      state.writes.push({id,data});
      state.display.set(id,{...state.display.get(id),...data});
    }
  };
  const runtime=mode=>{
    const context={databaseDir:'/data/storage/el2/database/entry',resourceManager:{
      async getRawFileList(folder){
        state.reads.push([mode,folder]);
        if(state.failAssets)throw Error('temporary index failure');
        if(folder==='icons/AvatarIcon')return icons.map(name=>folder+'/'+name);
        assert.equal(folder,'icons/NameCardPic');return pictures;
      },
    }};
    const modules={
      '@kit.FormKit':{FormExtensionAbility:class{},formProvider,
        formInfo:{FormParam:{NAME_KEY:'name',DIMENSION_KEY:'size',IDENTITY_KEY:'id'}},
        formBindingData:{createFormBindingData:data=>({...data})}},
      '@kit.ArkData':{relationalStore:{SecurityLevel:{S1:1},RdbPredicates:Predicates,
        async getRdbStore(ctx,config){
          assert.equal(ctx,context);assert.equal(config.securityLevel,1);
          state.opens.push([mode,ctx.databaseDir+'/rdb/'+config.customDir+'/'+config.name]);
          if(state.failOpen)throw Error('database busy');
          return database;
        }}},
    };
    if(mode==='ui'){
      modules['common/AppContext']={AppContextProvider:{getAppContext:()=>context}};
      modules['service/WikiMetaService']={WikiMetaService:{async getAvatars(full){
        assert.equal(full,false);state.catalogReads++;return state.roster;
      }}};
    }
    function load(name){
      if(modules[name])return modules[name];
      assert.ok(['model/DecorCard','data/local/DecorCardStore','service/DecorCardService',
        'widgets/DecorFormExtensionAbility'].includes(name),'unexpected application dependency '+name);
      if(!scripts.has(name)){
        const output=ts.transpileModule(read(name),{reportDiagnostics:true,
          compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
        assert.equal(output.diagnostics.length,0);
        scripts.set(name,new vm.Script(output.outputText,{filename:name}));
      }
      const exports=modules[name]={};
      scripts.get(name).runInNewContext({exports,Date:Clock,require:key=>
        load(key.startsWith('.')?path.posix.join(path.posix.dirname(name),key):key)});
      return exports;
    }
    if(mode==='ui')return {...load('model/DecorCard'),service:load('service/DecorCardService').DecorCardService};
    const Extension=load('widgets/DecorFormExtensionAbility').default;
    const extension=new Extension();extension.context=context;
    const store=load('data/local/DecorCardStore').DecorCardStore;
    return {extension,async settle(){
      await Promise.all(store.pending.values());await tick();assert.equal(store.pending.size,0);
    }};
  };
  return {state,db,runtime,...runtime('ui'),...runtime('form')};
}

test('four bundled presets render synchronously, never loading the application or sending private fields',async t=>{
  const {state,extension,settle}=fixture(t);
  for(const [i,kind] of kinds.entries()){
    const info=state.forms[i],expected=roster.find(row=>row.id===defaults[i]);
    const initial=extension.onAddForm({parameters:{id:info.formId,name:kind,size:String(info.dimension),uid:'untrusted'}});
    payload(initial);
    assert.equal(initial.characterName,expected.name);assert.equal(initial.characterTitle,expected.title);
    assert.equal(initial.picture,expected.nameCardPic);assert.equal(initial.icon,expected.icon);
    assert.equal(initial.formDimension,String(info.dimension));
    assert.equal(initial.birth,expected.birth.split('/').map(v=>v.padStart(2,'0')).join('.'));
    assert.equal(initial.artScale,'100');assert.equal(initial.blurRadius,'0');
  }
  assert.equal(state.opens.length,0);await settle();
  assert.equal(state.writes.length,4);assert.equal(state.catalogReads,0);assert.equal(state.reads.length,0);
  const before=state.writes.length;
  extension.onAddForm({parameters:{id:'form-0',name:'DailyNoteCard',size:2}});
  extension.onUpdateForm('form-0',{name:'ScenicClock'});
  extension.onUpdateForm('missing');extension.onUpdateForm('../invalid');
  await settle();assert.equal(state.writes.length,before);
});

test('only installed pairs can be selected and each valid form owns one durable selection',async t=>{
  const {state,service,db,extension,settle}=fixture(t);
  const base=roster.find(row=>row.id===10000046);
  state.roster=[...roster,{...base,id:10111111,icon:'UI_AvatarIcon_NotBundled'},
    {...base,id:10111112,nameCardPic:'UI_NameCardPic_Unknown_P'},{...base,id:10111113,icon:'../unsafe'},
    {...base,id:10111114,nameCardPic:'file:///invalid.png'},base];
  const choices=await service.choices();
  assert.ok(choices.length>100);assert.equal(choices.length,new Set(choices.map(a=>a.avatarId)).size);
  assert.ok(choices.every(art=>icons.includes(art.icon+'.png')&&pictures.includes(art.picture+'.png')));
  assert.ok(!choices.some(art=>art.avatarId>=10111111));
  state.forms.push(form('extra','NameCardGallery',3),form('daily','DailyNoteCard'),
    {...form('other','CharacterPortrait'),abilityName:'OtherExtension'},form('unknown-size','ScenicClock',8),state.forms[0]);
  const installed=await service.instances();assert.equal(installed.length,5);
  const target=installed[0],choice=choices.find(item=>item.avatarId===10000032);
  const modified={...choice,name:'not from catalog',title:'test',birth:'1/1'};
  assert.equal(await service.save(target,modified,false,160,24),true);
  const first=state.display.get(target.formId);
  payload(first);assert.equal(first.characterName,choice.name);assert.equal(first.characterTitle,choice.title);
  assert.equal(first.birth,'02.29');assert.equal(first.artScale,'160');assert.equal(first.blurRadius,'24');
  assert.equal(state.display.has('extra'),false);
  const again=await service.instances();assert.equal(again[0].binding,target.binding);
  assert.equal(again[4].art.avatarId,10000046);assert.equal(again[0].art.avatarId,10000032);
  const saved=db.prepare('SELECT settings FROM decor_cards WHERE form_id=?').get(target.formId).settings;
  assert.deepEqual(Object.keys(JSON.parse(saved)).sort(),['art','artScale','blurRadius','daily']);
  const reads=state.catalogReads;
  state.forms[0].dimension=3;extension.onUpdateForm(target.formId);await settle();
  assert.equal(state.catalogReads,reads);assert.equal(state.display.get(target.formId).formDimension,'3');
  assert.equal(state.display.get(target.formId).characterName,choice.name);
  assert.deepEqual(state.opens.map(row=>row[0]),['ui','form']);
  assert.equal(new Set(state.opens.map(row=>row[1])).size,1);
  assert.equal(state.opens[0][1],'/data/storage/el2/database/entry/rdb/hutao_decor/decor_cards.db');
  assert.equal(state.closed,state.queries);
});

test('calendar days roll at local midnight; a February 29 birthday waits for a real leap day',async t=>{
  const {service,state,DecorArt,extension,settle}=fixture(t);
  for(const invalid of ['', '2/30','04/31','1/0','13/1','2.29','a/1','-1/3','1/1/2020']){
    assert.equal(DecorArt.birthLabel(invalid),'');
    assert.equal(DecorArt.daysLeft(invalid),'');
  }
  assert.equal(DecorArt.birthLabel('2/9'),'02.09');
  assert.equal(DecorArt.daysLeft('2/29',new Date(2028,1,28,23,59)), '1');
  assert.equal(DecorArt.daysLeft('2/29',new Date(2028,1,29,23,59)), '0');
  assert.equal(DecorArt.daysLeft('2/29',new Date(2097,0,1)), String(7*365+59));
  assert.equal(DecorArt.daysLeft('1/1',new Date(2026,11,31,23,59)), '1');
  assert.equal(DecorArt.daysLeft('3/9',new Date(2026,2,7,23)), '2');
  assert.equal(DecorArt.daysLeft('11/2',new Date(2026,9,31,0)), '2');
  state.roster=roster.map(row=>defaults.includes(row.id)?{...row,name:'Name '+row.id,title:'Title '+row.id}:row);
  const art=(await service.choices()).find(row=>row.avatarId===10000032);
  const entries=await service.instances();
  const birthday=entries[3];
  assert.equal(await service.save(birthday,art,true),true);
  assert.equal((await service.instances())[3].daily,false);
  assert.equal(state.display.get(birthday.formId).daysLeft,'1');
  state.now=new Date(2028,1,29);extension.onUpdateForm(birthday.formId);await settle();
  assert.equal(state.display.get(birthday.formId).daysLeft,'0');
  assert.equal(state.display.get(birthday.formId).characterName,art.name);
  const gallery=entries[0];
  assert.equal(await service.save(gallery,art,true,130,12),true);
  const unique=new Set();
  for(let day=0;day<5;day++){
    state.now=new Date(2028,1,28+day,23,59);
    extension.onUpdateForm(gallery.formId);await settle();
    const pushed=state.display.get(gallery.formId);payload(pushed);
    const morning=DecorArt.forDay(art,new Date(2028,1,28+day));
    assert.equal(pushed.picture,morning.picture);assert.equal(pushed.artScale,'130');assert.equal(pushed.blurRadius,'12');
    const localized=state.roster.find(row=>row.id===morning.avatarId);
    assert.equal(pushed.characterName,localized.name);assert.equal(pushed.characterTitle,localized.title);
    unique.add(pushed.picture);
  }
  assert.equal(unique.size,5);assert.ok(unique.has(art.picture));
  assert.equal((await service.instances())[0].art.avatarId,art.avatarId);
});

test('invalid edits are rejected before changing the record; optional old fields and damaged paths degrade safely',async t=>{
  const {service,state,db}=fixture(t);
  const target=(await service.instances())[1],art=(await service.choices()).find(row=>row.avatarId===10000002);
  const raw=()=>db.prepare('SELECT settings FROM decor_cards WHERE form_id=?').get(target.formId).settings;
  const replace=value=>db.prepare('UPDATE decor_cards SET settings=? WHERE form_id=?').run(value,target.formId);
  const legacy=JSON.stringify({art,daily:false});replace(legacy);
  const loaded=(await service.instances())[1];
  assert.equal(loaded.art.avatarId,art.avatarId);assert.equal(loaded.artScale,100);assert.equal(loaded.blurRadius,0);
  for(const [scale,blur] of [[99,0],[161,0],[120.5,0],[100,-1],[100,25],[100,2.5],[NaN,0],[100,Infinity],['120',0]]){
    await assert.rejects(service.save(target,art,false,scale,blur));
  }
  await assert.rejects(service.save(target,{...art,picture:'../bad'},false));
  await assert.rejects(service.save(target,{...art,icon:'UI_AvatarIcon_Hutao'},false));
  await assert.rejects(service.save({...target,formId:'form-0'},art,false));
  state.failSave=true;await assert.rejects(service.save(target,art,false));state.failSave=false;
  assert.equal(raw(),legacy);assert.equal(state.writes.length,0);
  replace(JSON.stringify({art,daily:'true',artScale:-1,blurRadius:31}));
  const damaged=(await service.instances())[1];
  assert.equal(damaged.daily,false);assert.equal(damaged.artScale,100);assert.equal(damaged.blurRadius,0);
  for(const invalid of ['{bad',JSON.stringify({art:{...art,picture:'../bad'}}),JSON.stringify({art:{...art,icon:'file:///bad'}})]){
    replace(invalid);
    assert.equal((await service.instances())[1].art.avatarId,defaults[1]);
    assert.equal(raw(),invalid,'reading a failed selection does not overwrite it');
  }
});

test('lookup and database startup retry; publication failure still preserves a valid saved selection',async t=>{
  const {service,state,extension,settle}=fixture(t);
  state.failOpen=true;await assert.rejects(service.instances());state.failOpen=false;
  const [target]=await service.instances();
  state.failAssets=true;await assert.rejects(service.choices());state.failAssets=false;
  const art=(await service.choices()).find(row=>row.avatarId===10000002);
  state.failPublish=true;assert.equal(await service.save(target,art,false,115,9),false);
  assert.equal(state.display.has(target.formId),false);assert.equal((await service.instances())[0].art.avatarId,art.avatarId);
  state.failPublish=false;extension.onUpdateForm(target.formId);await settle();
  assert.equal(state.display.get(target.formId).picture,art.picture);
  assert.equal(state.display.get(target.formId).blurRadius,'9');
});

function holdNextWrite(state) {
  const gate={enter:Promise.withResolvers(),exit:Promise.withResolvers()};
  state.hold=gate;
  return gate;
}

test('queued saves retain invocation order, separate cards stay independent and a late form cannot overwrite a newer edit',async t=>{
  const {service,state,extension,settle}=fixture(t);
  const [gallery,portrait]=await service.instances();
  const choices=await service.choices(),a=choices.find(row=>row.avatarId===10000002),b=choices.find(row=>row.avatarId===10000032);
  const first=holdNextWrite(state);
  const older=service.save(gallery,a,false);
  await first.enter.promise;
  const edit={...b},newer=service.save(gallery,edit,false,110,2);
  edit.avatarId=a.avatarId;
  assert.equal(await service.save(portrait,a,false,130,3),true);
  assert.equal(state.display.get(portrait.formId).picture,a.picture);
  first.exit.resolve();assert.equal(await older,true);assert.equal(await newer,true);
  assert.equal(state.display.get(gallery.formId).picture,b.picture);
  const delayed=holdNextWrite(state);
  extension.onUpdateForm(gallery.formId);await delayed.enter.promise;
  assert.equal(await service.save(gallery,a,false,145,18),true);
  state.forms[0].dimension=3;
  delayed.exit.resolve();await settle();
  assert.equal(state.display.get(gallery.formId).picture,a.picture);
  assert.equal(state.display.get(gallery.formId).artScale,'145');
  assert.equal(state.display.get(gallery.formId).formDimension,'3');
  assert.equal(state.display.get(portrait.formId).artScale,'130');
});

test('removing and recreating an identical form ID discards its pending work and rejects stale editor bindings',async t=>{
  const {service,state,extension,settle,db}=fixture(t);
  const [first,other]=await service.instances();
  const choice=(await service.choices()).find(row=>row.avatarId===10000002);
  await service.save(first,choice,false,140,5);await service.save(other,choice,false);
  const before=state.writes.length;
  extension.onUpdateForm(first.formId);
  extension.onRemoveForm(first.formId);
  const initial=extension.onAddForm({parameters:{id:first.formId,name:first.kind,size:2}});
  assert.equal(initial.characterName,'胡桃');await settle();
  assert.equal(state.writes.length,before+1);
  assert.equal(state.display.get(first.formId).characterName,'胡桃');
  assert.equal(db.prepare('SELECT count(*) AS n FROM decor_cards WHERE form_id=?').get(first.formId).n,0);
  const [newFirst,untouched]=await service.instances();
  assert.notEqual(first.binding,newFirst.binding);assert.equal(newFirst.artScale,100);
  assert.equal(untouched.binding,other.binding);assert.equal(untouched.art.avatarId,choice.avatarId);
  await assert.rejects(service.save(first,choice,false),error=>!error.message.includes(first.formId));
  assert.equal(await service.save(newFirst,choice,false),true);
  state.forms.shift();
  await assert.rejects(service.save(newFirst,choice,false),error=>!error.message.includes(newFirst.formId));
});
