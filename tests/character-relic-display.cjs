// Character and backpack displays read the same bundled item IDs and slot metadata.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname,'../entry/src/main/ets');
const raw = path.resolve(root,'../resources/rawfile');
const reference = 'backpack/reference.json', filters = 'backpack/filters.json';
function harness() {
  const state = { locale:'zh-Hans', reads:[], localized:[], fail:'', items:[] };
  const read = async file => {
    state.reads.push(file);
    if (state.fail === file) throw Error('temporary read failure');
    if (state.gate?.file === file) {
      const gate=state.gate;
      state.gate=undefined;gate.entered.resolve();await gate.release.promise;
    }
    return fs.readFileSync(path.join(raw,file));
  };
  let english;
  state.diagnostics=[];
  const mocks = {
    'common/Logger':{Logger:{warn:(tag,message)=>state.diagnostics.push([tag,message])}},
    '@kit.ArkTS':{ util:{ TextDecoder:{ create:()=>({decodeToString:bytes=>bytes.toString('utf8')}) } } },
    'common/AppContext':{ AppContextProvider:{ getResourceManager:()=>({getRawFileContent:read}) } },
    'data/repo/BackpackRepo':{ BackpackRepo:{ getItems:async()=>state.items } },
    'data/repo/InventoryRepo':{},'data/repo/CultivationRepo':{},'service/InventoryService':{},
    'service/UiifImportJob':{},'service/UiifExportJob':{},'service/UIIFService':{},
    'service/BaseValueService':{},'service/WikiMetaService':{WikiMetaService:{
      getAvatars:async includeText=>{assert.equal(includeText,false);return [];},
      avatarOf:id=>id===10000002?{id,name:'Kamisato Ayaka',canonicalName:'神里绫华'}:undefined,
    }},
    'service/BackpackDetailService':{BackpackDetailService:{fillMainStats:async()=>{}}},
    'service/LocalizedGameDataService':{LocalizedGameDataService:{
      current:()=>state.locale,
      names:async(file,locale)=>{
        state.localized.push([file,locale]);
        if (locale!=='en')return new Map();
        english??=load('model/GameTextCatalog').GameTextCatalog.parse(
          fs.readFileSync(path.join(raw,'metadata/locale_en.json'),'utf8'),'en');
        return english.names(file);
      }
    }},
  };
  const cache=new Map();
  function load(name) {
    if (mocks[name])return mocks[name];
    if (cache.has(name))return cache.get(name);
    const output=ts.transpileModule(fs.readFileSync(path.join(root,name+'.ets'),'utf8'),{
      reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}
    });
    assert.equal(output.diagnostics.length,0,name);
    const exports={};cache.set(name,exports);
    vm.runInNewContext(output.outputText,{exports,Observed:klass=>klass,
      require:key=>load(key.startsWith('@kit.')?key:path.posix.join(path.posix.dirname(name),key))});
    return exports;
  }
  const {CharacterRelicDisplay,CharacterRelicViewModel}=load('viewmodel/CharacterRelicViewModel');
  const {Reliquary}=load('model/CharacterData');
  return {state,load,view:new CharacterRelicViewModel(),icon:CharacterRelicDisplay.iconName,
    relic:fields=>Object.assign(new Reliquary(),{id:75544,level:20},fields)};
}

test('English exports use verified catalog identities, keep custom names and preserve contradictory records',async()=>{
  const {load,state,relic}=harness();state.locale='en';
  const {CharacterExportLabels,CharacterExportService}=load('service/CharacterExportService');
  const {CharacterDetail}=load('model/CharacterData');
  const group={id:93543,setId:2150191,pos:1,rarity:5,name:'羁缠之花',setName:'追忆之注连'};
  const character=(id,name,reliquaries)=>Object.assign(new CharacterDetail(),{id,name,reliquaries});
  const rows=[character(10000002,'神里绫华',[relic(group),relic({id:75544,pos:1})]),
    character(10000002,'Custom name',[relic({...group,id:88543})]),
    character(19999999,'Unlisted',[relic({id:99999,setId:99999,setName:'Other set'})])];
  const saved=JSON.stringify(rows);
  const operation=new CharacterExportService(()=>true,()=>undefined);
  const text=await operation.text(rows,type=>type,new CharacterExportLabels());
  assert.ok(text.includes('// Kamisato Ayaka ['));
  assert.ok(text.includes("Shimenawa's Reminiscence")&&text.includes("Gladiator's Finale"));
  assert.equal(text.split("Shimenawa's Reminiscence").length,2);
  assert.ok(text.includes('// Custom name [')&&text.includes('追忆之注连'));
  assert.ok(text.includes('// Unlisted [')&&text.includes('Other set'));
  assert.equal(JSON.stringify(rows),saved);
  assert.deepEqual(state.reads,[reference,filters]);
  assert.equal(state.localized.length,2);
});

test('complete relic icons retain the slot suffix, with no reference read for a complete character',async()=>{
  const {view,relic,icon,state}=harness();
  const stem='UI_RelicIcon_15001_4';
  for (const input of [stem,stem+'.png','/icons/'+stem+'.png','https://example.invalid/'+stem+'.PNG?size=32#v']) {
    assert.equal(icon(input),stem);
  }
  for (const bad of ['','UI_RelicIcon_15001','UI_RelicIcon_15001_9','UI_RelicIcon_15001_4.exe','../bad.png']) {
    assert.equal(icon(bad),'');
  }
  await view.show([],0);assert.equal(state.localized.length,0);
  const full=relic({icon:stem,rarity:5,pos:1,name:'Snapshot flower',setId:15001,setName:'Snapshot set'});
  const rows=[full];
  await view.show(rows,0);await view.show(rows,0);
  assert.equal(view.rows[0].icon,stem);assert.equal(view.rows[0].setName,'Snapshot set');
  assert.equal(state.localized.length,2);assert.deepEqual(state.reads,[]);
  assert.ok(fs.existsSync(path.join(raw,'icons/RelicIcon',stem+'.png')));
});

test('ID-only details and the backpack share one pair of reads and keep the raw score inputs',async()=>{
  const {view,relic,state,load}=harness();
  const item=relic({subProperties:[{propertyType:'20',value:'3.1%',times:0}]});
  const original=JSON.stringify(item);
  const {BackpackItem}=load('model/BackpackData');
  state.items=[Object.assign(new BackpackItem(),{kind:'reliquary',itemId:item.id})];
  const bag=load('service/BackpackService').BackpackService;
  const [items]=await Promise.all([bag.getItems(7),view.show([item],0)]);
  const row=view.rows[0];
  assert.deepEqual([row.name,row.icon,row.rarity,row.slot,row.setId,row.setName],
    ['角斗士的留恋','UI_RelicIcon_15001_4',5,1,15001,'角斗士的终幕礼']);
  assert.equal(row.relic,item);assert.equal(row.icon,items[0].icon);assert.equal(row.setId,items[0].setId);
  state.locale='en';await view.show([item],1);
  assert.equal(view.rows[0].name,"Gladiator's Nostalgia");assert.equal(view.rows[0].setName,"Gladiator's Finale");
  assert.notEqual(row.key,view.rows[0].key);
  assert.equal(JSON.stringify(item),original);
  assert.deepEqual(state.reads,[reference,filters]);
  state.locale='zh-Hans';
  await view.show([relic({id:4294967295}),relic({setId:9999,setName:'Other'}),relic({rarity:4})],2);
  assert.equal(view.rows[0].icon,'');assert.equal(view.rows[0].rarity,0);
  assert.equal(view.rows[1].setName,'Other');assert.equal(view.rows[1].icon,'');
  assert.equal(view.rows[2].rarity,4);assert.equal(view.rows[2].setId,0);
  assert.deepEqual(state.diagnostics,[['CharacterRelics','missing=3 knownIds=2 usableSlots=0']]);
});

test('a failed table retries without losing the snapshot or reading the successful table twice',async()=>{
  for (const file of [reference,filters]){
    const {view,relic,state}=harness();
    const items=[relic({name:'recorded'})];
    state.fail=file;await view.show(items,0);
    assert.equal(view.rows[0].name,'recorded');assert.equal(view.rows[0].icon,'');
    state.fail='';await view.show(items,0);
    assert.equal(view.rows[0].name,'recorded');assert.equal(view.rows[0].icon,'UI_RelicIcon_15001_4');
    assert.equal(state.reads.filter(name=>name===file).length,2);
    assert.equal(state.reads.filter(name=>name!==file).length,1);
  }
});

test('a delayed catalog cannot publish into a same-ID replacement, another locale or a closed pane',async()=>{
  for (const scenario of ['replacement','locale','close']){
    const {state,view,relic}=harness();
    const gate={file:reference,entered:Promise.withResolvers(),release:Promise.withResolvers()};
    state.gate=gate;
    const old=view.show([relic({name:'old'})],0);
    await gate.entered.promise;
    if(scenario==='close')view.release();
    else {
      if(scenario==='locale')state.locale='en';
      await view.show([relic({name:'new',setId:15001,setName:'known',rarity:5,pos:1,icon:'UI_RelicIcon_15001_4'})],1);
    }
    gate.release.resolve();await old;
    if(scenario==='close')assert.equal(view.rows.length,0);
    else assert.equal(view.rows[0].name,scenario==='locale'?"Gladiator's Nostalgia":'new');
    assert.deepEqual(state.reads,[reference],'superseded work should not start a filter-table read');
  }
});

test('missing and unmapped IDs recover all ten Shimenawa and Crimson Witch icons from verified set positions',async()=>{
  const {view,relic,state}=harness();
  const sets=[
    [15019,'追忆之注连',['羁缠之花','思忆之矢','朝露之时','祈望之心','无常之面']],
    [15006,'炽烈的炎之魔女',['魔女的炎之花','魔女常燃之羽','魔女破灭之时','魔女的心之火','焦灼的魔女帽']],
  ];
  const suffixes=[4,2,5,1,3], positions=['生之花','死之羽','时之沙','空之杯','理之冠'];
  const items=[], expected=[];
  for (const [id,setName,names] of sets) {
    for (const [index,name] of names.entries()) {
      const icon='UI_RelicIcon_'+id+'_'+suffixes[index];
      assert.ok(fs.existsSync(path.join(raw,'icons/RelicIcon',icon+'.png')));
      items.push(relic({id:index%2?4294967295:0, setId:index%2?0:id, setName, name,
        icon:index%2?'https://example.invalid/opaque.webp':'',rarity:5,pos:index+1,posName:positions[index],
        subProperties:[{propertyType:'20',value:'3.1%',times:0}]}));
      expected.push([icon,id,index+1,5,name]);
    }
  }
  const original=JSON.stringify(items);
  await view.show(items,0);
  assert.deepEqual(Array.from(view.rows,row=>[row.icon,row.setId,row.slot,row.rarity,row.name]),expected);
  for(const [index,item] of items.entries())assert.equal(view.rows[index].relic,item);
  assert.equal(JSON.stringify(items),original);assert.deepEqual(state.reads,[reference,filters]);
  await view.show([relic({id:0,setId:15019,posName:'时之沙'}),relic({id:0,setName:'炽烈的炎之魔女',pos:1})],0);
  assert.deepEqual(Array.from(view.rows,row=>[row.relic.id,row.rarity,row.icon]),
    [[0,0,'UI_RelicIcon_15019_5'],[0,0,'UI_RelicIcon_15006_4']]);
  assert.deepEqual(state.reads,[reference,filters]);
});

test('a complete icon wins and a contradictory ID, item name, rarity, slot or set never authorizes a guessed icon',async()=>{
  const {view,relic,state}=harness();
  const base={id:0,setId:15019,setName:'追忆之注连',name:'羁缠之花',pos:1,rarity:5};
  const rejected=[
    {id:88543}, // The historical parser fixture uses a Petra flower with a different set.
    {id:93543,setId:15006,setName:'炽烈的炎之魔女',name:'魔女的炎之花'},
    {id:93543,name:'魔女的炎之花'}, {id:93543,setId:0,setName:'炽烈的炎之魔女'},
    {id:93543,pos:2}, {id:93543,rarity:4}, {name:'思忆之矢'}, {name:'羁缠'},
    {setName:'炽烈的炎之魔女'}, {setId:99999}, {setId:0,setName:'追忆'}, {setId:0,setName:''},
    {pos:0}, {pos:7}, {posName:'空之杯'}, {rarity:3}, {rarity:6},
    {setId:15013,setName:'祭冰之人',name:'',pos:1,rarity:0}, // This set has a circlet only.
  ].map(fields=>relic({...base,...fields}));
  const existing=relic({...base,icon:'https://example.invalid/UI_RelicIcon_15019_4.png?v=1'});
  const known=relic({...base,id:93543});
  await view.show([...rejected,existing,known],0);
  for(const [i,item] of rejected.entries())assert.equal(view.rows[i].icon,'',JSON.stringify(item));
  assert.equal(view.rows.at(-2).icon,'UI_RelicIcon_15019_4');assert.equal(view.rows.at(-1).icon,'UI_RelicIcon_15019_4');
  state.locale='en';await view.show([rejected[0],relic({...base,id:93543,name:"Witch's Flower of Blaze"})],1);
  assert.equal(view.rows[0].icon,'');assert.equal(view.rows[0].name,'羁缠之花');
  assert.equal(view.rows[0].setName,'追忆之注连');
  assert.equal(view.rows[1].icon,'');assert.equal(view.rows[1].name,"Witch's Flower of Blaze");
});

test('published set effect IDs map to catalog set IDs without changing character or scoring inputs',async()=>{
  const {view,relic,state}=harness();
  const data=JSON.parse(fs.readFileSync(path.join(raw,filters),'utf8'));
  const known=new Set(Object.values(data.reliquaries).map(x=>x.setId));
  assert.equal(Object.keys(data.relicSetAliases).length,190);
  assert.equal(new Set(Object.values(data.relicSetAliases)).size,65);
  for(const [id,set] of Object.entries(data.relicSetAliases)){
    assert.ok(!known.has(Number(id))&&known.has(set));
  }
  const group={id:93543,name:'羁缠之花',setName:'追忆之注连',rarity:5,pos:1,posName:'生之花',
    icon:'https://example.invalid/opaque.png',subProperties:[{propertyType:'20',value:'3.1%',times:0}]};
  const batch=[215019,2150190,2150191].map(setId=>relic({...group,setId}));
  batch.push(relic({id:0,name:'魔女破灭之时',pos:3,rarity:5,setName:'炽烈的炎之魔女',setId:2150061}));
  const rawSnapshot=JSON.stringify(batch);
  await view.show(batch,0);
  assert.deepEqual(Array.from(view.rows,row=>[row.setId,row.icon]),[
    [15019,'UI_RelicIcon_15019_4'],[15019,'UI_RelicIcon_15019_4'],[15019,'UI_RelicIcon_15019_4'],
    [15006,'UI_RelicIcon_15006_5']
  ]);
  assert.deepEqual(state.diagnostics,[]);
  state.locale='en';await view.show(batch,1);
  assert.equal(view.rows[0].setName,"Shimenawa's Reminiscence");assert.equal(view.rows[0].name,'Entangling Bloom');
  assert.equal(JSON.stringify(batch),rawSnapshot);
  const incompatible=[{setId:2150061},{setId:2150192},{setId:2150191,pos:2},
    {setId:215019,rarity:4},{setId:2150191,name:'魔女的炎之花'},{setId:2150190,setName:'炽烈的炎之魔女'}];
  await view.show(incompatible.map(fields=>relic({...group,...fields})),2);
  assert.ok(view.rows.every(row=>!row.icon));
  assert.equal(data.relicSetAliases['2150091'],undefined,'a one-piece relic has only the effects listed in metadata');
});

test('a complete image with an effect number localizes with only the set table',async()=>{
  const {view,relic,state}=harness();state.locale='en';
  const original=relic({id:93543,setId:215019,name:'羁缠之花',setName:'追忆之注连',rarity:5,pos:1,
    icon:'UI_RelicIcon_15019_4'});
  await view.show([original],1);
  assert.deepEqual(state.reads,[filters]);assert.equal(original.setId,215019);
  assert.equal(view.rows[0].setName,"Shimenawa's Reminiscence");assert.equal(view.rows[0].icon,original.icon);
});

test('the metadata generator retains only explicit set aliases and rejects collisions',()=>{
  const script=fs.readFileSync(path.resolve(__dirname,'../scripts/generate-backpack-filter-reference.cjs'),'utf8');
  function generate(sets) {
    let data;
    vm.runInNewContext(script,{process:{argv:['node','generator','fixture']},__dirname,
      require:key=>{
        if(key==='node:path')return path;
        assert.equal(key,'node:fs');
        return {readFileSync:file=>JSON.stringify(path.basename(file)==='ReliquarySet.json'?sets:[]),
          writeFileSync:(_dest,text)=>{data=JSON.parse(text);}};
      }});
    return data.relicSetAliases;
  }
  const set={SetId:15019,EquipAffixId:215019,EquipAffixIds:[2150190,2150191]};
  assert.deepEqual(generate([set,{SetId:15000,EquipAffixId:0,EquipAffixIds:[]}]),
    {215019:15019,2150190:15019,2150191:15019});
  assert.throws(()=>generate([set,{...set,SetId:15006}]),/conflicting/);
  assert.throws(()=>generate([{...set,EquipAffixIds:[15019]}]),/conflicting/);
  assert.throws(()=>generate([set,set]),/Duplicate/);
});

test('metadata mismatch diagnostics disclose only counts of verified fields',async()=>{
  const {view,relic,state}=harness();
  await view.show([relic({id:93543,rarity:5,pos:1,name:'羁缠之花',setName:'追忆之注连',setId:99999,
    icon:'https://example.invalid/opaque.png'})],0);
  assert.equal(view.rows[0].icon,'');
  assert.deepEqual(state.diagnostics,[
    ['CharacterRelics','missing=1 knownIds=1 usableSlots=1']
  ]);
});

test('slot lookup reuses its filter index across heroes, resolves localized labels, and rejects duplicate keys',async()=>{
  const {view,relic,state,load}=harness();
  const service=load('service/ItemReferenceService').ItemReferenceService;
  const metadata=await service.getFilterMetadata();
  let scans=0;
  metadata.reliquaries=new Proxy(metadata.reliquaries,{ownKeys(target){scans++;return Reflect.ownKeys(target);}});
  const flower=relic({id:0,setId:15019,pos:1,rarity:5,name:'羁缠之花'});
  await view.show([flower],0);
  assert.equal(view.rows[0].icon,'UI_RelicIcon_15019_4');assert.equal(scans,1);
  state.locale='en';
  const byName=relic({id:0,setName:"Shimenawa's Reminiscence",posName:'Plume of Death',name:'Shaft of Remembrance'});
  const witch=relic({id:0,setName:'Crimson Witch of Flames',pos:1,name:"Witch's Flower of Blaze"});
  await view.show([flower,byName,witch,relic({id:0,setId:15006,pos:5,name:'Entangling Bloom'})],1);
  assert.deepEqual(Array.from(view.rows,row=>row.icon),
    ['UI_RelicIcon_15019_4','UI_RelicIcon_15019_2','UI_RelicIcon_15006_4','']);
  assert.equal(view.rows[0].name,'Entangling Bloom');assert.equal(view.rows[0].setName,"Shimenawa's Reminiscence");
  assert.equal(scans,1);assert.deepEqual(state.reads,[filters,reference]);
  const duplicate={reliquaries:{...metadata.reliquaries}};
  duplicate.reliquaries.UI_RelicIcon_15019_2={...duplicate.reliquaries.UI_RelicIcon_15019_2,equipType:1};
  duplicate.reliquaries.UI_RelicIcon_15006_1={...duplicate.reliquaries.UI_RelicIcon_15006_1,setName:'追忆之注连'};
  assert.equal(service.relicCandidates(duplicate,15019,'',1).length,0);
  assert.equal(service.relicCandidates(duplicate,0,'追忆之注连',3).length,0);
  assert.ok(service.relicCandidates(duplicate,15019,'',3).length>0);
  const ambiguous=new Map([[15019,'duplicate'],[15006,'duplicate']]);
  assert.equal(service.relicCandidates(metadata,0,'duplicate',1,ambiguous).length,0);
});

test('an ID-less slot lookup retries a failed filter read and drops late results from hidden or replaced panes',async()=>{
  const retry=harness();
  const rows=[retry.relic({id:0,setName:'追忆之注连',pos:1})];
  retry.state.fail=filters;await retry.view.show(rows,0);assert.equal(retry.view.rows[0].icon,'');
  retry.state.fail='';await retry.view.show(rows,0);assert.equal(retry.view.rows[0].icon,'UI_RelicIcon_15019_4');
  assert.deepEqual(retry.state.reads,[reference,filters,filters]);
  for(const close of [false,true]){
    const {view,relic,state}=harness();
    const gate={file:filters,entered:Promise.withResolvers(),release:Promise.withResolvers()};
    state.gate=gate;
    const old=view.show([relic({id:0,setId:15019,pos:1})],0);
    await gate.entered.promise;
    if(close)view.release();
    else await view.show([relic({id:0,setId:15006,pos:4,icon:'UI_RelicIcon_15006_1'})],0);
    gate.release.resolve();await old;
    if(close)assert.equal(view.rows.length,0);
    else assert.equal(view.rows[0].icon,'UI_RelicIcon_15006_1');
  }
});
