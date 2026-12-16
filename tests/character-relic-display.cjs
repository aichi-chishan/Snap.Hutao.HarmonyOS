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
  const mocks = {
    '@kit.ArkTS':{ util:{ TextDecoder:{ create:()=>({decodeToString:bytes=>bytes.toString('utf8')}) } } },
    'common/AppContext':{ AppContextProvider:{ getResourceManager:()=>({getRawFileContent:read}) } },
    'data/repo/BackpackRepo':{ BackpackRepo:{ getItems:async()=>state.items } },
    'data/repo/InventoryRepo':{},'data/repo/CultivationRepo':{},'service/InventoryService':{},
    'service/UiifImportJob':{},'service/UiifExportJob':{},'service/UIIFService':{},
    'service/BaseValueService':{},'service/WikiMetaService':{},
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
