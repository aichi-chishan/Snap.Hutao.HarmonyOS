// Execute the production Wiki route/lifecycle/load methods with metadata and ArkUI boundaries doubled.
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const test=require('node:test');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const deferred=()=>{let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b;});return{promise,resolve,reject};};
const flush=async()=>{for(let i=0;i<50;i++)await Promise.resolve();};
const pureModules=new Map();
const filterKeyCodes={KEYCODE_DEL:2055,KEYCODE_FORWARD_DEL:2071,KEYCODE_DPAD_LEFT:2014,KEYCODE_DPAD_RIGHT:2015};
const filterFocusCode=ts.transpileModule(fs.readFileSync('entry/src/main/ets/components/WikiFilterFocus.ets','utf8'),{
  reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
assert.equal(filterFocusCode.diagnostics.length,0);
const weaponSourceCode=ts.transpileModule(fs.readFileSync('entry/src/main/ets/components/WikiWeaponCatalogSource.ets','utf8'),{
  reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
assert.equal(weaponSourceCode.diagnostics.length,0);
const weaponCatalog={};
vm.runInNewContext(weaponSourceCode.outputText,{exports:weaponCatalog,DataOperationType:{RELOAD:'reload',ADD:'add',DELETE:'delete'}});
function filterKey(page,code,options={}) {
  let stops=0;
  const event={type:0,keyCode:code,metaKey:0,getModifierKeyState:()=>false,stopPropagation(){stops++;},...options};
  const consumed=page.beforeInputKey(event);
  assert.equal(stops,Number(consumed),'only a consumed pre-IME event may stop propagation');
  return consumed;
}
const display = {};
const labelSource = fs.readFileSync('entry/src/main/ets/components/WikiDisplay.ets','utf8').split('export interface WikiResultOptions')[0];
vm.runInNewContext(ts.transpileModule(labelSource,{compilerOptions:{
  module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText,
  {exports:display,$r:key=>({id:key.split('.').at(-1)})});
const labelTables = new Map();
function wikiLabel(locale, id) {
  if (!labelTables.has(locale)) {
    const table = new Map(), folder = locale.replace('-', '_');
    for (const file of ['wiki_catalog_labels','character_and_record_labels','ui_labels']) {
      const rows = JSON.parse(fs.readFileSync(`entry/src/main/resources/${folder}/element/${file}.json`, 'utf8')).string;
      for (const entry of rows) table.set(entry.name, entry.value);
    }
    labelTables.set(locale, table);
  }
  return labelTables.get(locale).get(id);
}
function loadPure(file) {
  file=path.resolve(file);if(pureModules.has(file))return pureModules.get(file);
  const source=fs.readFileSync(file,'utf8');
  const code=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
  const mod={exports:{}};vm.runInThisContext(`(function(require,module,exports){${code}\n})`,{filename:file})(id=>{
    assert.ok(id.startsWith('.'),`unexpected native dependency in filter/guide model: ${id}`);
    return loadPure(path.resolve(path.dirname(file),id)+'.ets');
  },mod,mod.exports);pureModules.set(file,mod.exports);return mod.exports;
}
const detailOutput=ts.transpileModule(fs.readFileSync('entry/src/main/ets/components/WikiDetailLoad.ets','utf8'),{
  reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
assert.equal(detailOutput.diagnostics.length,0);
const detailModule={};
class DetailFrame {}
vm.runInNewContext(detailOutput.outputText,{exports:detailModule,
  require:name=>{assert.equal(name,'@kit.ArkUI');return {FrameCallback:DetailFrame};}});
function harness(kind,realDetails=false) {
  const source=fs.readFileSync(`entry/src/main/ets/pages/Wiki${kind}Page.ets`,'utf8').replaceAll('\r\n','\n');
  const imports=Array.from(source.matchAll(/^import[\s\S]*?;\n/gm),m=>m[0]).join('');
  const first=source.indexOf(`export struct Wiki${kind}Page`),last=source.indexOf('  @Builder',first);
  const filteredAt=source.indexOf('  filtered()');
  const extra=kind==='Monster'?source.slice(filteredAt,source.indexOf('  build()',filteredAt)):
    kind==='Avatar'?source.slice(source.indexOf('  calcAvatarBase()'),source.indexOf('  static qualityColor'))+
      source.slice(source.indexOf('  private alternateCostume('),source.indexOf('  private costumeChipLabel(')):'';
  const body=source.slice(first,last).replace(`export struct Wiki${kind}Page`,`export class Wiki${kind}Page`)+extra+'}';
  const ids=kind==='Avatar'?[10000022,10000046]:kind==='Weapon'?[11509,13509]:[10701,10702];
  const items=ids.map((id,index)=>({id,describeId:id,name:`item_${id}`,canonicalName:`item_${id}`,title:'',rankLevel:5-index,quality:5-index,
    nameCardPic:`card_${id}`,growCurves:[],promoteId:1,vision:index===0?'火':'水',weapon:1,begin:'2020-01-01',sort:10-index,
    weaponType:1,body:index+1,association:index+1,secondaryProperty:index===0?20:22}));
  const state={params:{itemId:ids[1]},paramsReads:0,paramsError:false,items,itemsReads:0,materialsReads:0,itemsGates:[],materialGates:[],cancelled:0,selected:[],nameGates:[],attacks:[],skills:[],skillGates:[],preloads:[],scrolls:[],locale:'zh-Hans'};
  const metadata={getAvatars:async()=>readItems(),getWeapons:async()=>readItems(),getMonsters:async()=>readItems(),getMaterials:async()=>{state.materialsReads++;return state.materialGates.length?state.materialGates.shift().promise:new Map();},
    getMonsterDrops:async()=>metadata.getMaterials(),
    getNameCardByPic:async pic=>{const gate=deferred();state.nameGates.push({...gate,pic});return gate.promise;},
    qualityName:quality=>['','一星','二星','三星','四星','五星'][quality]||'',elementName:value=>value,
    WEAPON_TYPES:['单手剑','双手剑','长柄武器','法器','弓'],
    weaponTypeName:type=>({1:'单手剑',11:'双手剑',13:'长柄武器',10:'法器',12:'弓'}[type]||''),
    BODY_TYPES:['少年','少女'],associationName:value=>['','蒙德','璃月'][value]};
  const readItems=()=>{state.itemsReads++;return state.itemsGates.length?state.itemsGates.shift().promise:state.items;};
  const commands=ts.transpileModule(fs.readFileSync('entry/src/main/ets/common/DesktopNavigation.ets','utf8'),
    {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  const navigation={},timers=new Map();let serial=0;
  vm.runInNewContext(commands.outputText,{exports:navigation,KeyType:{Down:0},
    require:()=>({KeyCode:{KEYCODE_F:2022,KEYCODE_ESCAPE:2070}}),
    setTimeout:callback=>{timers.set(++serial,callback);return serial;},clearTimeout:id=>timers.delete(id)});
  state.frames=[];state.centers=[];state.detailFrames=[];state.pictures=[];state.skillReads=[];
  class CatalogScroller {
    scrollToIndex(index,smooth,alignment){state.centers.push([this,index,smooth,alignment]);}
  }
  const filterFocus={};
  vm.runInNewContext(filterFocusCode.outputText,{exports:filterFocus,Observed:cls=>cls,KeyType:{Down:0},
    Scroller:CatalogScroller,ScrollAlign:{CENTER:'center'},
    require:id=>{assert.equal(id,'@kit.InputKit');return {KeyCode:filterKeyCodes};}});
  const positionOutput=ts.transpileModule(fs.readFileSync('entry/src/main/ets/components/WikiCatalogPosition.ets','utf8'),{
    reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  assert.equal(positionOutput.diagnostics.length,0);
  const position={};
  vm.runInNewContext(positionOutput.outputText,{exports:position,Scroller:CatalogScroller,ScrollAlign:{CENTER:'center'},
    require:name=>{assert.equal(name,'@kit.ArkUI');return {FrameCallback:class{}};}});
  const mocks={
    '../components/WikiCatalogPosition':position,
    '../components/WikiDetailLoad':detailModule,
    '../components/WikiWeaponCatalogSource':weaponCatalog,
    '../components/WikiFilterFocus':filterFocus,
    '../common/DesktopNavigation':navigation,
    '../common/Motion':{Motion:{springSoft:()=>{state.springs=(state.springs??0)+1;return 'soft';}}},
    '../data/local/BundledIconCache':{BundledIconCache:{resolve:async(category,icon,owner)=>{
      state.preloads.push({category,icon,owner});return '';
    }}},
    '../model/WikiNameSearch':loadPure('entry/src/main/ets/model/WikiNameSearch.ets'),
    '../model/WikiWeaponFilter':loadPure('entry/src/main/ets/model/WikiWeaponFilter.ets'),
    '../components/WikiDisplay':display,
    '../model/CharacterData':{CharacterDetail:class {}},
    '@kit.ArkUI':{router:{getParams:()=>{state.paramsReads++;if(state.paramsError)throw Error('route unavailable');return state.params;},back:()=>{}}},
    '../viewmodel/CultivationDraftViewModel':{CultivationDraftViewModel:class {cancel(){state.cancelled++;}}},
    '../service/WikiMetaService':{WikiMetaService:metadata},
    '../model/WikiTerm':loadPure('entry/src/main/ets/model/WikiTerm.ets'),
    '../service/WikiTermService':{WikiTermService:{create:(avatarId,locale,skills,talents)=>({avatarId,locale,skills,talents})}},
    '../service/DownloadLibraryService': { DownloadLibraryService: { getInstance: () => ({ image: async () => '' }) } },
    '../service/AppNameCardService':{AppNameCardService:{resolve:async pic=>{
      state.pictures.push(pic);return state.pictureGate?.promise??(state.noPicture?'':pic);
    }}},
    '../service/AppLocaleService':{AppLocaleService:{current:()=>state.locale}},
    '../service/WikiAvatarFilter':loadPure('entry/src/main/ets/service/WikiAvatarFilter.ets'),
    '../service/WikiAvatarGuide':loadPure('entry/src/main/ets/service/WikiAvatarGuide.ets'),
    '../service/AvatarSkillParameterService':{AvatarSkillParameterService:{
      forAvatar:async id=>{state.skillReads.push(id);return state.skillGates.length?state.skillGates.shift().promise:state.skills;},
      rows:(skill,level)=>skill.levels.includes(level)?[{label:'Damage',value:String(level),isSpecial:false}]:[],
    }},
    '../common/UiSurface':{UiSurface:{dialogMaterial:()=>undefined},CardSurfaceModifier:class {},ControlMaterialModifier:class {}},
    '../data/prefs/PreferencesStore':{PreferencesStore:{getBool:(_key,fallback)=>fallback,setBool(){}}},
    '../components/SimpleDataSource':{SimpleDataSource:class {constructor(items){this.items=items;this.reloads=0;}getItems(){return this.items;}getData(index){return this.items[index];}notifyDataReload(items){this.items=items;this.reloads++;}}},
    '../service/BaseValueService':{AvatarGrowInfo:class {},BaseValueService:{avatarMaxLevel:()=>100,weaponMaxLevel:()=>90,
      weaponBaseValues:queueStat, avatarBaseValues:queueStat, monsterBaseValues:queueStat,
      fightPropName:prop=>({3:'生命值',6:'攻击力',9:'防御力',20:'暴击率',22:'暴击伤害',23:'元素充能效率',28:'元素精通',30:'物理伤害加成'}[prop]||'')}},
  };
  function queueStat(...args){const gate=deferred();state.attacks.push({...gate,args});return gate.promise;}
  const output=ts.transpileModule(imports+body,{reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});assert.equal(output.diagnostics.length,0);
  const m={exports:{}};vm.runInNewContext(`(function(require,module,exports){${output.outputText}\n})`,{$r:id=>id,State:()=>{},Prop:()=>{},StorageProp:()=>()=>{},Watch:()=>()=>{},Reusable:()=>()=>{},Component:()=>()=>{},Entry:()=>()=>{},Scroller:class{scrollTo(options){state.scrolls.push(options);}}})(id=>{assert(mocks[id],`Unexpected dependency ${id}`);return mocks[id];},m,m.exports);
  const page=new m.exports[`Wiki${kind}Page`]();
  if(kind==='Weapon'){
    page.listSource.reloads=0;
    page.listSource.registerDataChangeListener({onDatasetChange(){page.listSource.reloads++;}});
  }
  const getRouter=()=>mocks['@kit.ArkUI'].router;
  page.getUIContext=()=>({getRouter,postFrameCallback:frame=>(frame instanceof DetailFrame?state.detailFrames:state.frames).push(frame),
    getHostContext:()=>({resourceManager:{getStringSync:id=>wikiLabel(state.locale,id)}})});
  // Derived base-value/art work is independent from loading/selecting the routed metadata item.
  if(!realDetails){
    page[`on${kind}Selected`]=()=>state.selected.push(page.selectedId);
    if(kind==='Avatar'){page.calcAvatarBase=()=>{};}
  }
  return{page,state,ids,source,timers};
}

function detailHarness(kind){
  const host=harness(kind,true),{page,state}=host;
  state.params={};
  for(const item of state.items){
    item.growCurves=[{t:4,v:item.id}];
    item.hpBase=10;item.attackBase=4;item.defenseBase=3;item.talents=[];
  }
  const frame=()=>{for(const callback of state.detailFrames.splice(0))callback.onIdle(200);};
  const reads=()=>[state.attacks.length,state.skillReads.length,state.nameGates.length,state.pictures.length];
  const base=()=>kind==='Weapon'?page.curAttack:page.curHp;
  const finish=(index,value)=>state.attacks[index].resolve({hp:value,attack:value,atk:4,def:3,secondary:'',bonusType:0});
  const owner=index=>{
    const input=state.attacks[index].args[0];
    return (kind==='Avatar'?input.growCurves:input)[0].v;
  };
  const filter=item=>{
    if(kind==='Avatar'){page.editFilterText(item.name);page.commitFilterText();}
    else{page.setKeyword(item.name);page.commitKeyword();}
  };
  return {...host,frame,reads,base,finish,owner,filter};
}

(async()=>{
  for (const kind of ['Avatar','Weapon','Monster']) {
    await test(kind+': a compact catalog and its filters do no detail work, including a canceled first frame',async()=>{
      const {page,state,frame,reads,base,finish,owner,filter,source}=detailHarness(kind);
      const [first,second]=state.items;
      page.aboutToAppear();await flush();
      filter(first);assert.equal(page.selectedId,first.id);page.clearFilters();filter(second);
      assert.equal(page.selectedId,second.id);assert.equal(page.showDetail,false);
      assert.equal(state.detailFrames.length,0);assert.deepEqual(reads(),[0,0,0,0]);
      page.select(second);assert.equal(page.onBackPress(),true);frame();
      assert.deepEqual(reads(),[0,0,0,0],'the user went back before the detail frame');
      page.updateWidth(840);page.updateWidth(839);frame();
      assert.equal(page.selectedId,second.id);assert.deepEqual(reads(),[0,0,0,0]);
      page.updateWidth(840);frame();assert.equal(owner(0),second.id);
      const once=kind==='Avatar'?[1,1,1,1]:[1,0,0,0];
      assert.deepEqual(reads(),once);page.updateWidth(839);
      finish(0,222);
      if(kind==='Avatar')state.nameGates[0].resolve({name:'second',description:'ready'});
      await flush();assert.notEqual(base(),222,'hidden data waits for this selection to become visible again');
      if(kind==='Avatar'){assert.equal(page.ncName,'');assert.equal(page.ncPicture,'');}
      page.select(second);frame();await flush();assert.equal(base(),222);
      if(kind==='Avatar'){assert.equal(page.ncName,'second');assert.equal(page.ncPicture,second.nameCardPic);}
      page.updateWidth(850);page.select(second);page.updateWidth(400);frame();
      assert.equal(page.showDetail,true);assert.deepEqual(reads(),once);
      page.onBackPress();page.select(second);frame();assert.deepEqual(reads(),once);
      assert.match(source,/detailPanel\(\) \{\s*if \(this\.current !== undefined && \(this\.isWide \|\| this\.showDetail\)\)/);
      assert.doesNotMatch(source,/\.visibility\(this\.isWide \|\| this\.showDetail \?/);
      page.aboutToDisappear();
    });
    await test(kind+': quick changes share the last detail frame, and old work cannot cross an A-B-A switch',async()=>{
      const {page,state,frame,reads,finish,base,owner}=detailHarness(kind);
      const [first,second]=state.items;
      page.updateWidth(1000);page.aboutToAppear();await flush();
      assert.equal(page.selectedId,first.id);
      page.select(second);page.select(first);page.select(second);
      assert.equal(state.detailFrames.length,1);assert.deepEqual(reads(),[0,0,0,0]);
      const skill=deferred(),picture=deferred();state.skillGates.push(skill);state.pictureGate=picture;
      frame();assert.equal(owner(0),second.id);
      if(kind==='Avatar'){
        assert.deepEqual(state.skillReads,[second.id]);assert.equal(state.nameGates[0].pic,second.nameCardPic);
        assert.deepEqual(state.pictures,[second.nameCardPic]);
      }
      page.select(first);page.select(second);state.pictureGate=undefined;
      state.skills=[{id:201,levels:[1],defaultLevel:1}];
      finish(0,111);picture.resolve('old');skill.resolve([{id:999,levels:[1],defaultLevel:1}]);
      if(kind==='Avatar')state.nameGates[0].resolve({name:'old',description:'old'});
      await flush();assert.notEqual(base(),111);
      if(kind==='Avatar'){assert.equal(page.ncName,'');assert.equal(page.ncPicture,'');assert.equal(page.selectedSkillId,0);}
      frame();assert.equal(owner(1),second.id);finish(1,222);
      if(kind==='Avatar')state.nameGates[1].resolve({name:'new',description:'current'});
      await flush();assert.equal(base(),222);
      if(kind==='Avatar'){assert.equal(page.ncName,'new');assert.equal(page.ncPicture,second.nameCardPic);assert.equal(page.selectedSkillId,201);}
      page.select(first);const before=reads();page.aboutToDisappear();frame();
      assert.deepEqual(reads(),before,'a detached frame cannot start any work');
    });
    await test(kind+': locale refresh while hidden drops prior completions, and foreground resumes only the chosen row',async()=>{
      const {page,state,frame,reads,finish,base,owner}=detailHarness(kind);
      const [first,second]=state.items;
      page.isWide=true;page.aboutToAppear();await flush();frame();
      assert.equal(owner(0),first.id);
      page.updateWidth(839);finish(0,333);await flush();
      state.locale='en';page.localeVersion=1;await page.load(true);
      const before=reads();page.foreground=false;page.syncDetail();page.select(first);frame();
      assert.notEqual(base(),333);assert.deepEqual(reads(),before);
      page.setPageVisible(false);page.foreground=true;page.syncDetail();page.select(second);frame();
      assert.deepEqual(reads(),before,'a covered route waits even when the app returns to foreground');
      page.setPageVisible(true);frame();
      assert.equal(owner(1),second.id);page.onBackPress();
      state.attacks[1].reject(Error('stale level'));await flush();page.select(first);frame();
      assert.equal(page.baseLoadFailed,false);assert.equal(owner(2),first.id);
      page.aboutToDisappear();finish(2,444);await flush();assert.notEqual(base(),444);
    });
    if(kind!=='Monster')await test(kind+': an exact deep link arms detail, a missing ID never requests an unrelated asset',async()=>{
      const {page,state,ids,frame,owner,reads}=detailHarness(kind);
      state.params={itemId:ids[1]};page.aboutToAppear();await flush();frame();
      assert.equal(owner(0),ids[1]);assert.equal(page.showDetail,true);
      const before=reads();page.aboutToDisappear();
      state.params={itemId:ids[1]+1};page.isWide=true;page.aboutToAppear();await flush();frame();
      assert.equal(page.current,undefined);assert.deepEqual(reads(),before);
    });
    await test(kind+': visible list and grid restore the selected identity once after layout, never a stale index',async()=>{
      const {page,state,source}=harness(kind);
      state.params={};page.isWide=true;page.aboutToAppear();await flush();
      const owner=page.catalogPosition;
      const rows=page.listSource.getItems();
      assert.equal(rows.length,2);
      const [first,second]=rows;
      const flushLayout=()=>{for(const frame of state.frames.splice(0))frame.onIdle(200);};
      page.select(second);
      page.catalogVisible(false,true);
      page.catalogVisible(false,true);
      assert.equal(state.frames.length,1,'coalesce duplicate visibility events');
      flushLayout();assert.deepEqual(state.centers,[[owner.list,1,false,'center']]);
      page.catalogVisible(false,true);flushLayout();
      assert.equal(state.centers.length,1,'scrolling the mounted list does not reset it');
      page.gridMode=true;page.catalogVisible(true,true);page.catalogVisible(false,false);
      page.listSource.notifyDataReload([second,first]);
      flushLayout();assert.deepEqual(state.centers.at(-1),[owner.grid,0,false,'center']);
      page.gridMode=false;page.catalogVisible(false,true);
      page.gridMode=true;page.catalogVisible(true,true);
      page.catalogVisible(false,false);page.catalogVisible(false,true);
      flushLayout();assert.equal(state.centers.length,3);
      assert.deepEqual(state.centers.at(-1),[owner.grid,0,false,'center']);
      page.listSource.notifyDataReload([first]);
      owner.reveal(page.getUIContext());flushLayout();assert.equal(state.centers.length,3,'filtered selection is absent');
      page.listSource.notifyDataReload([first,second]);
      owner.reveal(page.getUIContext());page.isWide=false;page.showDetail=true;flushLayout();
      assert.equal(state.centers.length,3,'detail covers the compact catalog');
      page.catalogVisible(true,false);page.onBackPress();page.catalogVisible(true,true);flushLayout();
      assert.deepEqual(state.centers.at(-1),[owner.grid,1,false,'center']);
      assert.equal(state.centers.length,4);
      owner.reveal(page.getUIContext());page.aboutToDisappear();flushLayout();
      assert.equal(state.centers.length,4,'detached frame must not reposition a new page');
      assert.match(source,/Grid\(this\.catalogPosition\.grid\)/);
      assert.match(source,/List\(\{ space: \d+, scroller: this\.catalogPosition\.list \}\)/);
      assert.equal((source.match(/this\.catalogVisible\((?:true|false), shown\)/g)||[]).length,2);
    });
  }
  await test('catalog labels localize without changing canonical filters or resistance order',()=>{
    const read=file=>fs.readFileSync('entry/src/main/ets/'+file+'.ets','utf8').replaceAll('\r\n','\n');
    const helper=read('components/WikiDisplay');
    const js=ts.transpileModule(helper.slice(0,helper.indexOf('@Builder')),{compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
    const env={exports:{},$r:name=>name.split('.').at(-1)};vm.runInNewContext(js,env);
    const {WikiLabel}=env.exports;
    const elements=['火','水','草','雷','冰','岩','风','物理'];
    const resistance=elements.map(s=>WikiLabel.display(s+(s==='物理'?'':'元素')+'抗性'));
    assert.deepEqual(resistance,['fire','water','grass','elec','ice','rock','wind','physical'].map(k=>'ui_stat_res_'+k));
    const words=['单手剑','双手剑','长柄武器','法器','弓'];
    assert.deepEqual(words.map(WikiLabel.display),['wiki_one_hand','wiki_claymore','wiki_pole','wiki_catalyst','wiki_bow']);
    assert.equal(WikiLabel.display('暴击伤害'),'ui_stat_c_dmg');
    assert.equal(WikiLabel.display('unknown #5'),'unknown #5');
    const filter=read('components/WikiFilterGroup');
    assert.ok(filter.includes('WikiLabel.display(option)'));assert.ok(filter.includes('this.toggle(option)'));
    assert.ok(helper.includes("app.string.wiki_results"));
    for(const kind of ['Avatar','Monster','Weapon']){
      const s=read('pages/Wiki'+kind+'Page');assert.ok(s.includes('WikiResults({ count: this.visibleCount, wide: this.isWide })'));
    }
    const locales=['base','zh_Hans','zh_Hant','en','de','es','fr','id','it','ja','ko','pt','ru','th','tr','vi'];
    for(const lang of locales){
      const list=JSON.parse(fs.readFileSync('entry/src/main/resources/'+lang+'/element/wiki_catalog_labels.json','utf8')).string;
      assert.equal(list.filter(label=>label.name==='wiki_back_to_top').length,1,lang);
      for(const {name,value} of list){
        assert.ok(value.trim(),lang+' '+name);
        if(!['base','zh_Hans','zh_Hant','ja','ko'].includes(lang)){
          assert.doesNotMatch(value,/[\u3400-\u9fff]/,lang+' '+name);
        }
      }
    }
  });
  await test('catalog and material ranks share localized visible and spoken labels and high-contrast text colors',()=>{
    const read=file=>fs.readFileSync('entry/src/main/'+file,'utf8').replaceAll('\r\n','\n');
    const source=read('ets/components/WikiItemQuality.ets'),meta=read('ets/service/WikiMetaService.ets');
    const at=meta.indexOf('  static qualityName(');
    assert.ok(at>=0);
    const code='class WikiMetaService {\n'+meta.slice(at,meta.indexOf('\n  }',at)+4)+'\n}\n'+
      source.slice(source.indexOf('export class WikiItemQuality'),source.indexOf('@Builder'));
    const out=ts.transpileModule(code,{reportDiagnostics:true,compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
    assert.equal(out.diagnostics.length,0);
    const exports={};
    vm.runInNewContext(out.outputText,{exports,WikiLabel:display.WikiLabel,$r:key=>key});
    const quality=exports.WikiItemQuality;
    const materials=JSON.parse(read('resources/rawfile/metadata/material_meta.json'));
    const sword=JSON.parse(read('resources/rawfile/metadata/weapon_meta.json')).find(item=>item.id===11501);
    const ranks=sword.cultivationItems.map(id=>materials[id].r);
    assert.deepEqual(ranks,[5,4,3]);
    for(const [locale,expected] of [['zh-Hans',['一星','二星','三星','四星','五星','限定五星']],
      ['en',['1 Star','2 Stars','3 Stars','4 Stars','5 Stars','Event Exclusive']]]){
      const ui={getHostContext:()=>({resourceManager:{getStringSync:id=>wikiLabel(locale,id)}})};
      for(const [index,rank] of [1,2,3,4,5,105].entries()){
        assert.equal(quality.known(rank),true);
        assert.equal(wikiLabel(locale,quality.label(rank).id),expected[index]);
        assert.equal(quality.spoken(rank,ui),expected[index]);
      }
      assert.deepEqual(ranks.map(rank=>quality.spoken(rank,ui)),[expected[4],expected[3],expected[2]]);
      for(const missing of [0,-1,1.5,6,NaN,undefined]){
        assert.equal(quality.known(missing),false);assert.equal(quality.spoken(missing,ui),'');
      }
    }
    assert.equal(quality.spoken(5,{getHostContext(){throw Error('detached');}}),'');
    const rgb=hex=>hex.slice(-6).match(/../g).map(c=>parseInt(c,16));
    const over=(hex,bg)=>rgb(hex).map((v,i)=>bg[i]+(v-bg[i])*parseInt(hex.slice(1,3),16)/255);
    const lum=channels=>channels.map(v=>v/255).map(v=>v<=0.04045?v/12.92:((v+0.055)/1.055)**2.4)
      .reduce((sum,v,i)=>sum+v*[0.2126,0.7152,0.0722][i],0);
    for(const theme of ['base','dark']){
      const colors=Object.fromEntries(JSON.parse(read('resources/'+theme+'/element/color.json')).color.map(x=>[x.name,x.value]));
      const backdrop=Array(3).fill(theme==='base'?100:165);
      for(const surface of ['card_surface','card_glass']){
        const card=over(colors[surface],backdrop);
        for(const background of [card,over(colors.app_primary_bg,card),over(colors.card_inner_tint,card)]){
          for(const rank of [1,2,3,4,5,105]){
            const ink=quality.ink(rank).split('.').at(-1);
            const a=lum(rgb(colors[ink])),b=lum(background);
            assert.ok((Math.max(a,b)+0.05)/(Math.min(a,b)+0.05)>=4.5,[theme,surface,ink].join(' '));
          }
        }
      }
    }
    const tile=read('ets/components/WikiCatalogCells.ets');
    assert.ok(source.includes('if (WikiItemQuality.known($$.quality))'));
    assert.doesNotMatch(tile,/if \(WikiItemQuality\.known\(this\.quality\)/);
    assert.ok(tile.includes('.visibility(WikiItemQuality.known(this.quality) ? Visibility.Visible : Visibility.None)'));
    for(const [component,owner,context] of [[source,'$$','$$.context'],[tile,'this','this.getUIContext()']]){
      assert.ok(component.includes('Text(WikiItemQuality.label('+owner+'.quality))'));
      assert.ok(component.includes('accessibilityDescription(WikiItemQuality.spoken('+owner+'.quality, '+context+'))'));
    }
    assert.match(source,/export function wikiMaterialLabel\(\$\$: WikiMaterialLabelOptions\)/);
    assert.doesNotMatch(source.slice(source.indexOf('@Builder')),/this\.|@Component|@State/);
    for(const [kind,rank] of [['Avatar','a.quality'],['Weapon','w.rankLevel']]){
      const page=read('ets/pages/Wiki'+kind+'Page.ets');
      assert.ok(page.includes('quality: '+rank));
      assert.match(page,/wikiMaterialLabel\(\{ label: this\.matName\(id\), quality: this\.materials\.get\(id\)\?\.r \?\? 0, context: this\.getUIContext\(\) \}\)/);
    }
  });
  await test('shared catalog tiles and rows release old image requests and invoke the rebound selection only',()=>{
    const source=fs.readFileSync('entry/src/main/ets/components/WikiCatalogCells.ets','utf8').replaceAll('\r\n','\n');
    // Keep the context-menu binding and its actual action. Only the rendered button bodies are doubled.
    const code=source.replaceAll('@Reusable\n@Component\nexport struct','export class')
      .replace('@Builder\nfunction wikiPlanMenu','function wikiPlanMenu').replace('  Menu() {','  Menu(); {')
      .replace(/  @Builder\n  private (tileButton|rowButton)\(\) \{[\s\S]*?\n  \}\n/g,'  $1() {}\n')
      .replace(/Stack\(\) \{ this\.(tileButton|rowButton)\(\) \}/g,'Stack()')
      .replace(/  build\(\) \{\n    Column\([\s\S]*?\n  \}\n\}/g,'}');
    const out=ts.transpileModule(code,{reportDiagnostics:true,compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
    assert.equal(out.diagnostics.length,0);const exports={};
    class Source {
      constructor(publish,previewOnly){this.publish=publish;this.previewOnly=previewOnly;this.pending=[];}
      attach(category,icon,size,circular,remote){
        const token=this.token=(this.token||0)+1;this.publish([]);
        this.pending.push({category,icon,size,circular,remote,resolve:()=>{if(token===this.token)this.publish([icon]);}});
      }
      detach(){this.token++;}
      change(category,icon,remote){this.attach(category,icon,36,false,remote);}
      resize(size,circular){this.size=size;this.circular=circular;}
    }
    const menus=[],actions=[];
    vm.runInNewContext(out.outputText,{exports,require:()=>({MetaIconSource:Source,UiSurface:{dialogMaterial:()=>17}}),
      State(){},Prop(){},Watch:()=>()=>{},StorageProp:()=>()=>{},$r:id=>id,HoverEffect:{Highlight:1},
      Stack:()=>({width(){return this;},bindContextMenuWithResponse(show,options){
        assert.equal(options.systemMaterial,17);menus.push(show);
      }}),
      Menu(){},MenuItem:({content})=>({hoverEffect(){return this;},onClick(action){
        assert.equal(content,'app.string.ui_add_to_plan');actions.push(action);
      }})});
    const text=new exports.WikiTextRow();
    text.aboutToReuse({heading:'Same',bodyText:'previous row'});
    text.aboutToReuse({heading:'Same',bodyText:'new voice line'});
    assert.deepEqual([text.heading,text.bodyText],['Same','new voice line']);
    text.aboutToReuse({heading:'Other',bodyText:''});
    assert.deepEqual([text.heading,text.bodyText],['Other','']);
    for(const Component of [exports.WikiCatalogTile,exports.WikiCatalogRow]){
      const cell=new Component(),calls=[];
      assert.equal(cell.source.previewOnly,true,'catalog recycling must not start full-size image downloads');
      const plans=[];
      Object.assign(cell,{label:'old',category:'AvatarIcon',icon:'first',iconSize:56,selected:true,quality:105,
        onChoose:()=>calls.push(1),onPlan:()=>plans.push(1)});
      cell.aboutToAppear();const stale=cell.chooseAt(cell.binding);
      cell.build();menus.at(-1)();const stalePlan=actions.at(-1);
      stalePlan();assert.deepEqual(plans,[1]);assert.deepEqual(calls,[]);
      cell.aboutToRecycle();stale();stalePlan();
      assert.deepEqual(calls,[]);
      cell.aboutToReuse({label:'new',category:'MonsterIcon',icon:'second',iconSize:40,selected:false,onChoose:()=>calls.push(2)});
      if(Component===exports.WikiCatalogTile)assert.equal(cell.quality,0,'a recycled monster never inherits exclusive rank');
      const count=menus.length;cell.build();assert.equal(menus.length,count,'no plan action for a monster');
      stalePlan();assert.deepEqual(plans,[1]);
      const [old,current]=cell.source.pending;
      assert.equal(current.category,'MonsterIcon');assert.equal(current.size,40);assert.equal(current.remote,false);
      current.resolve();old.resolve();assert.deepEqual(cell.frames,['second']);
      const choose=cell.chooseAt(cell.binding);stale();assert.deepEqual(calls,[]);
      assert.equal(cell.selected,false);assert.equal(cell.label,'new');choose();assert.deepEqual(calls,[2]);
      cell.iconSize=44;cell.resizeIcon();assert.equal(cell.source.size,44);
      assert.equal(cell.source.pending.length,2,'resizing a bound image does not trigger another file read');
      cell.icon='third';cell.changeIcon();cell.aboutToDisappear();cell.source.pending.at(-1).resolve();
      choose();assert.deepEqual(calls,[2]);
      assert.deepEqual(cell.frames,[]);
      cell.aboutToReuse({label:'sword',category:'EquipIcon',icon:'blade',iconSize:48,selected:false,quality:4,
        onChoose:()=>calls.push(3),onPlan:()=>plans.push(3)});
      if(Component===exports.WikiCatalogTile)assert.equal(cell.quality,4);
      cell.build();menus.at(-1)();const plan=actions.at(-1);
      stalePlan();plan();assert.deepEqual(plans,[1,3]);assert.deepEqual(calls,[2]);
      cell.aboutToDisappear();plan();assert.deepEqual(plans,[1,3],'closed menu is inert');
    }
    assert.equal((source.match(/\.accessibilitySelected\(this\.selected\)/g)||[]).length,2);
    assert.equal((source.match(/\.bindTips\(this\.label,/g)||[]).length,2);
    assert.equal((source.match(/\.onClick\(this\.chooseAt\(this\.binding\)\)/g)||[]).length,2);
    for(const kind of ['Avatar','Weapon','Monster']){
      const page=fs.readFileSync('entry/src/main/ets/pages/Wiki'+kind+'Page.ets','utf8');
      assert.match(page,/WikiCatalogTile\(\{/);assert.match(page,/WikiCatalogRow\(\{/);
      if(kind==='Avatar')assert.ok(page.includes('icon: a.sideIcon || a.icon'));
      if(kind==='Monster')assert.ok(page.includes('selected: this.selectedId === m.describeId'));
    }
  });
  await test('character detail never publishes an unavailable card or late art from an earlier selection',async()=>{
    const source=fs.readFileSync('entry/src/main/ets/components/CharacterNameCard.ets','utf8').replaceAll('\r\n','\n');
    const body=source.slice(0,source.indexOf('  private displayHeight('))
      .replace('@Component\nexport struct CharacterNameCard','export class CharacterNameCard')+'}';
    const code=ts.transpileModule(body,{reportDiagnostics:true,compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
    assert.equal(code.diagnostics.length,0);
    const pending=[],exports={};
    vm.runInNewContext(code.outputText,{exports,State:()=>{},Prop:()=>{},Watch:()=>()=>{},StorageProp:()=>()=>{},
      require:()=>({AppNameCardService:{resolve:name=>{const gate=deferred();pending.push({name,...gate});return gate.promise;}}})});
    const card=new exports.CharacterNameCard();
    card.data.nameCardPic='first';card.aboutToAppear();
    card.data.nameCardPic='missing';const changed=card.syncPicture();
    pending[1].resolve('');await changed;pending[0].resolve('first');await flush();assert.equal(card.picture,'');
    card.data.nameCardPic='next';const next=card.syncPicture();pending[2].resolve('next');await next;
    assert.equal(card.picture,'next');await card.syncPicture();assert.equal(pending.length,3);
    card.data.nameCardPic='late';const late=card.syncPicture();card.aboutToDisappear();pending[3].resolve('late');await late;
    assert.equal(card.picture,'');assert.doesNotMatch(source,/NameCardPic\/\$\{this\.data\.nameCardPic/);
  });
  await test('avatar card accepts the latest request only and preserves its text when art is unavailable',async()=>{
    const {page,state,source}=harness('Avatar');page.aboutToAppear();await flush();
    const first=page.loadNameCardInfo();await flush();
    page.current=state.items[0];const other=page.loadNameCardInfo();await flush();
    page.current=state.items[1];state.noPicture=true;const latest=page.loadNameCardInfo();
    state.nameGates[2].resolve({name:'current',description:'available without art'});await latest;
    state.nameGates[0].resolve({name:'old',description:'old'});state.nameGates[1].resolve({name:'other'});await Promise.all([first,other]);
    assert.equal(page.ncName,'current');assert.equal(page.ncDesc,'available without art');assert.equal(page.ncPicture,'');
    state.noPicture=false;const retry=page.loadNameCardInfo();state.nameGates[3].reject(Error('metadata'));await retry;
    assert.equal(page.ncPicture,state.items[1].nameCardPic);assert.equal(page.ncName,'');
    assert.doesNotMatch(source,/icons\/NameCardPic\/\$\{this\.current/);
    assert.match(source,/Image\(frame\.source\)[\s\S]*?\.copyOption\(CopyOptions\.LocalDevice\)/);
  });
  await test('Avatar: long bundled card descriptions stay complete before artwork resolves, including on a narrow page',async()=>{
    const {page,state,source}=harness('Avatar');
    page.aboutToAppear();await flush();
    const read=name=>JSON.parse(fs.readFileSync('entry/src/main/resources/rawfile/metadata/'+name,'utf8'));
    const cards=read('NameCard.json'),english=read('locale_en.json').files['NameCard.json'];
    for(const [id,suffix,width] of [[10000065,'Shinobu',320],[10000089,'Furina',840]]){
      page.updateWidth(width);assert.equal(page.isWide,width>=840);
      const icon='UI_NameCardIcon_'+suffix;
      const base=cards.find(row=>row.Icon===icon);
      page.current={...page.current,id,nameCardIcon:icon,nameCardPic:base.Picture.replace(/_Alpha$/,'_P')};
      page.selectedId=id;
      for(const entry of [base,english.find(row=>row.Icon===icon)]){
        assert.ok(entry.Description.length>60);
        const picture=state.pictureGate=deferred();
        const reading=page.loadNameCardInfo();
        state.nameGates.at(-1).resolve({name:entry.Name,description:entry.Description});
        await flush();
        assert.equal(page.ncPicture,'');assert.equal(page.ncName,entry.Name);
        assert.equal(page.ncDesc,entry.Description,'the text is independent of the picture promise');
        picture.reject(Error('art missing'));await reading;
        assert.equal(page.ncDesc,entry.Description);assert.equal(page.ncPicture,'');
      }
    }
    const delayed=state.pictureGate=deferred();
    const old=page.loadNameCardInfo();
    const oldText=state.nameGates.at(-1);
    state.pictureGate=undefined;
    const newest=page.loadNameCardInfo();
    state.nameGates.at(-1).resolve({name:'最新',description:'complete'});
    await newest;
    delayed.resolve('previous picture');oldText.resolve({name:'previous',description:'old'});await old;
    assert.equal(page.ncPicture,page.current.nameCardPic);assert.equal(page.ncDesc,'complete');
    const card=source.slice(source.indexOf('  nameCardBlock()'),source.indexOf('  strategyBlock()'));
    const copy=card.slice(card.indexOf('Text(this.ncName.length'));
    assert.match(copy,/Text\(this\.ncDesc\)\.fontSize\(14\)/);
    assert.equal((copy.match(/\.wordBreak\(WordBreak\.BREAK_WORD\)/g)||[]).length,2);
    assert.doesNotMatch(copy,/\.maxLines\(|TextOverflow|\.height\(|\.opacity\(|image_foreground/);
    assert.match(copy,/CardSurfaceModifier/);
  });

  await test('Avatar: back to top follows only the outer viewport and preserves details, filters and nested text lists',async()=>{
    const {page,state,source}=harness('Avatar');
    state.items=state.items.map(item=>({...item,fetters:[{t:'Voice',c:'line'}],stories:[{t:'Story',c:'text'}]}));
    page.aboutToAppear();await flush();page.toggleTexts(true);page.toggleTexts(false);
    const current=page.current,stories=page.storySource.getItems(),voices=page.voiceSource.getItems();
    const tokens=page.filterTokens,reads=state.itemsReads;
    let y=0,visible=false,changes=0;
    page.detailScroller.currentOffset=()=>({yOffset:y});
    Object.defineProperty(page,'showDetailTop',{get:()=>visible,set:next=>{visible=next;changes++;}});
    const move=offset=>{y=offset;page.syncDetailTop();};
    page.resizeTextPanels(400);
    for(const offset of [-20,NaN,0,399,400])move(offset);
    assert.equal(changes,0);
    for(let offset=401;offset<1000;offset++)move(offset);
    assert.equal(visible,true);assert.equal(changes,1,'only the threshold crossing changes observable state');
    const go=page.detailTopAction(page.topBinding);
    page.showFilters=true;go();page.showFilters=false;
    page.showPlanSheet=true;go();page.showPlanSheet=false;
    assert.equal(state.scrolls.length,0);
    go();assert.equal(state.scrolls[0].animation.curve,'soft');assert.equal(state.scrolls[0].yOffset,0);
    move(400);assert.equal(visible,false);move(405);go();
    assert.equal(state.scrolls.length,1,'an older button cannot act again after remount');
    page.resizeTextPanels(0);page.resizeTextPanels(NaN);assert.equal(visible,true);
    page.resizeTextPanels(500);assert.equal(visible,false);
    page.resizeTextPanels(300);assert.equal(visible,true);
    page.reduceMotion=true;page.detailTopAction(page.topBinding)();
    assert.equal(state.scrolls[1].animation,false);assert.equal(state.springs,1);assert.equal(visible,false);
    assert.equal(page.current,current);assert.equal(page.filterTokens,tokens);
    assert.equal(page.storySource.getItems(),stories);assert.equal(page.voiceSource.getItems(),voices);
    assert.ok(page.storiesOpen&&page.voicesOpen&&page.showDetail);assert.equal(state.itemsReads,reads);
    move(900);const beforeBack=page.detailTopAction(page.topBinding);
    assert.equal(page.onBackPress(),true);assert.equal(visible,false);beforeBack();
    assert.equal(state.scrolls.length,2);page.select(current);assert.equal(visible,true);
    const previous=page.detailTopAction(page.topBinding);
    page.select(state.items[0]);assert.equal(visible,false);assert.equal(state.scrolls.length,3);
    move(901);previous();assert.equal(state.scrolls.length,3);
    page.updateWidth(840);assert.equal(page.onBackPress(),false);
    page.showDetail=false;page.updateWidth(839);assert.equal(visible,false);
    page.updateWidth(840);assert.equal(visible,true);
    const stale=page.detailTopAction(page.topBinding);page.aboutToDisappear();stale();
    assert.equal(visible,false);assert.equal(state.scrolls.length,3);
    const pane=source.slice(source.indexOf('  detailPanel()'),source.indexOf('  private alternateCostume('));
    assert.match(pane,/Scroll\(this\.detailScroller\)[\s\S]+onDidScroll\(\(\): void => this\.syncDetailTop\(\)\)/);
    assert.match(pane,/wiki_back_to_top[\s\S]*\.onClick\(this\.detailTopAction\(this\.topBinding\)\)/);
    assert.match(pane,/UiSurface\.scrollEdge\(false, this\.surfaceMode, this\.surfaceLevel\)/);
  });
  for(const kind of ['Avatar','Weapon']) {
    await test(`${kind}: known route selects the exact item on narrow and wide pages`,async()=>{
      for(const wide of [false,true]){const {page,state,ids}=harness(kind);page.isWide=wide;page.aboutToAppear();await flush();assert.equal(page.selectedId,ids[1]);assert.equal(page.current.id,ids[1]);assert.equal(page.loading,false);assert.equal(page.routeMessage,'');assert.deepEqual(state.selected,[ids[1]]);assert.equal(state.paramsReads,1);assert.equal(page.listSource.items.length,2);}
    });
    await test(`${kind}: missing route preserves normal defaults; invalid/unknown never shows unrelated detail`,async()=>{
      const {page,state,ids}=harness(kind);page.isWide=true;state.params={};page.aboutToAppear();await flush();assert.equal(page.selectedId,ids[0]);
      for(const value of [ids[1]+1000,0,-1,NaN,1.5,String(ids[1]),null]){state.params={itemId:value};page.aboutToAppear();await flush();assert.equal(page.selectedId,0,String(value));assert.equal(page.current,undefined);assert.equal(page.routeMessage,'app.string.wiki_missing_item');assert.equal(page.listSource.items.length,2);}
      state.paramsError=true;page.aboutToAppear();await flush();assert.equal(page.current,undefined);assert.equal(page.selectedId,0);
    });
    await test(`${kind}: embedded pages never read global route params`,async()=>{
      for(const wide of [false,true]){const {page,state,ids}=harness(kind);page.embedMode=true;page.isWide=wide;state.paramsError=true;page.aboutToAppear();await flush();assert.equal(state.paramsReads,0);assert.equal(page.selectedId,wide?ids[0]:0);assert.equal(page.routeMessage,'');}
    });
    await test(`${kind}: stale metadata load cannot override a newer routed selection`,async()=>{
      const {page,state,ids}=harness(kind);const old=deferred();state.params={itemId:ids[0]};state.itemsGates.push(old);page.aboutToAppear();
      state.params={itemId:ids[1]};page.aboutToAppear();await flush();assert.equal(page.selectedId,ids[1]);assert.equal(state.materialsReads,1);const reloads=page.listSource.reloads;
      old.resolve([state.items[0]]);await flush();assert.equal(page.selectedId,ids[1]);assert.equal(page.current.id,ids[1]);assert.equal(page.listSource.reloads,reloads);assert.equal(state.materialsReads,1);
    });
    await test(`${kind}: detached metadata/material completions never publish, reject, or finish a newer load`,async()=>{
      for(const stage of ['items','materials'])for(const rejects of [false,true]){
        const {page,state,ids}=harness(kind);const old=deferred(),newer=deferred();
        if(stage==='items')state.itemsGates.push(old);else state.materialGates.push(old);
        page.aboutToAppear();await flush();page.aboutToDisappear();assert.equal(state.cancelled,1);const reloads=page.listSource.reloads;
        state.params={itemId:ids[0]};state.itemsGates.push(newer);page.aboutToAppear();
        if(rejects)old.reject(Error('stale read'));else old.resolve(stage==='items'?state.items:new Map());await flush();
        assert.equal(page.loading,true);assert.equal(page.listSource.reloads,reloads);assert.equal(page.current,undefined);
        newer.resolve(state.items);await flush();assert.equal(page.selectedId,ids[0]);assert.equal(page.loading,false);assert.equal(page.routeMessage,'');
      }
    });
    await test(`${kind}: active read failure settles honestly, selection clears unknown-route notice`,async()=>{
      const {page,state}=harness(kind);const gate=deferred();state.itemsGates.push(gate);page.aboutToAppear();gate.reject(Error('internal detail'));await flush();assert.equal(page.loading,false);assert.equal(page.current,undefined);assert.equal(page.routeMessage,'app.string.wiki_data_error');assert(!page.routeMessage.includes('internal'));
      state.params={itemId:0};page.aboutToAppear();await flush();page.select(state.items[1]);assert.equal(page.routeMessage,'');assert.equal(page.current,state.items[1]);page.aboutToDisappear();page.select(state.items[0]);assert.equal(page.current,state.items[1]);
    });
    await test(`${kind}: late secondary detail reads are fenced after detach`,async()=>{
      const {page,state}=harness(kind);page.aboutToAppear();await flush();
      if(kind==='Avatar'){
        const pending=page.loadNameCardInfo();page.aboutToDisappear();state.nameGates[0].resolve({name:'stale name',description:'stale detail'});await pending;assert.equal(page.ncName,'');assert.equal(page.ncDesc,'');
      }else{
        const pending=page.calcWeaponBase();page.aboutToDisappear();state.attacks[0].resolve({attack:999,secondary:'stale'});await pending;
        assert.notEqual(page.curAttack,999);assert.notEqual(page.curSecondary,'stale');
      }
    });
    await test(`${kind}: cultivation editor and only explicit route consumers remain wired`,()=>{
      const {source}=harness(kind);assert.match(source,/CultivationDraftEditor/);assert.match(source,/this\.draftVm\.cancel\(\)/);assert.match(source,/WishHistoryWikiParams/);assert.match(source,/if \(this\.embedMode\) \{ return; \}/);assert.match(source,/if \(!this\.ownsLoad\(sequence\)\) \{ return; \}/);
    });
    await test(`${kind}: multiselect keeps group intersections and a narrow back retains its selection`,async()=>{
      const {page,state,ids}=harness(kind);state.params={};page.aboutToAppear();await flush();
      if(kind==='Avatar') {
        for(const label of ['四星','五星','单手剑']){page.editFilterText(label);page.commitFilterText();}
      } else {page.qualities=['四星','五星'];page.weaponTypes=['单手剑'];page.applyFilter();}
      assert.equal(page.listSource.items.length,2);
      if(kind==='Avatar'){page.editFilterText('璃月');page.commitFilterText();}else{page.properties=['暴击伤害'];}
      page.applyFilter();assert.deepEqual(Array.from(page.listSource.items,item=>item.id),[ids[1]]);
      assert.equal(page.selectedId,ids[1]);assert.equal(page.showDetail,false);
      if(kind==='Avatar'){assert.deepEqual(Array.from(page.splashSource.items,item=>item.id),[ids[1]]);assert.equal(page.curIdx,0);}
      page.select(state.items[1]);assert.equal(page.showDetail,true);assert.equal(page.onBackPress(),true);
      assert.equal(page.showDetail,false);assert.equal(page.selectedId,ids[1]);
      page.keyword='DOES NOT EXIST';if(kind==='Avatar'){page.commitFilterText();}else{page.applyFilter();}
      assert.equal(page.current,undefined);assert.equal(page.visibleCount,0);
    });
  }
  for(const kind of ['Avatar','Weapon','Monster']) {
    await test(`${kind}: failed curve loads can retry and old failures cannot clobber another level`,async()=>{
      const {page,state}=harness(kind);
      page.active=true;
      page.current={...state.items[0],growCurves:[{t:4,v:1}]};
      page.showDetail=true;page.loading=false;page.syncDetail();
      const calculate=()=>Object.getPrototypeOf(page)[`calc${kind}Base`].call(page);
      const stat=()=>kind==='Weapon'?page.curAttack:page.curHp;
      const failed=calculate();
      state.attacks[0].reject(Error('offline'));
      await failed;await flush();
      assert.equal(page.baseLoadFailed,true);
      const old=calculate();
      page.curLevel=20;
      const current=calculate();
      state.attacks[2].resolve({hp:123,atk:25,def:45,attack:123,secondary:'',bonusType:0});
      await current;await flush();
      state.attacks[1].reject(Error('obsolete'));
      await old;await flush();
      assert.equal(page.baseLoadFailed,false);
      assert.equal(stat(),123);
      const detached=calculate();
      page.aboutToDisappear();
      state.attacks[3].reject(Error('detached'));
      await detached;await flush();
      assert.equal(page.baseLoadFailed,false);
      assert.equal(stat(),123);
    });
    await test(`${kind}: changing identity resets detail scroll but locale reload retains its position`, async()=>{
      const {page,state}=harness(kind);page.aboutToAppear();await flush();
      page.select(state.items[0]);state.scrolls=[];
      page.select(state.items[1]);assert.equal(state.scrolls.length,1);
      assert.equal(state.scrolls[0].yOffset,0);assert.equal(state.scrolls[0].animation,false);
      page.select(state.items[1]);assert.equal(state.scrolls.length,1);
      page.localeVersion=1;page.onLocaleChanged();await flush();assert.equal(state.scrolls.length,1);
    });
    await test(`${kind}: locale reload keeps the selected identity and Chinese search, ignoring older translations`, async()=>{
      const {page,state,ids}=harness(kind);
      page.aboutToAppear();await flush();
      page.keyword=state.items[0].canonicalName;
      if(kind==='Avatar'){page.commitFilterText();}else{page.applyFilter();}
      page.select(state.items[0]);page.curLevel=80;
      const old=deferred();state.itemsGates.push(old);page.localeVersion=1;page.onLocaleChanged();
      const first=state.items.map(item=>({...item,name:`English ${item.id}`}));
      state.locale='ja';state.items=state.items.map(item=>({...item,name:`日本語 ${item.id}`}));
      page.localeVersion=2;page.onLocaleChanged();await flush();
      assert.equal(page.selectedId,ids[0]);assert.equal(page.current.name,`日本語 ${ids[0]}`);
      if(kind==='Avatar'){assert.equal(page.keyword,'');assert.equal(page.filterTokens[0].value,String(ids[0]));assert.equal(page.filterTokens[0].label,`日本語 ${ids[0]}`);}
      else{assert.equal(page.keyword,`item_${ids[0]}`);}
      assert.equal(page.curLevel,80);assert.equal(page.showDetail,true);
      assert.equal(page.listSource.items.length,1);assert.equal(page.appliedLocaleVersion,2);
      old.resolve(first);await flush();assert.equal(page.current.name,`日本語 ${ids[0]}`);
    });
  }
  await test('Avatar: skill selection uses stable IDs, available levels and source defaults', async()=>{
    const {page,state}=harness('Avatar');page.aboutToAppear();await flush();
    state.skills=[
      {id:101,name:'Normal',levels:[1,5,10],defaultLevel:10},
      {id:102,name:'Passive',levels:[1],defaultLevel:1},
      {id:103,name:'Description',levels:[],defaultLevel:0},
    ];
    await page.loadSkills();assert.equal(page.selectedSkillId,101);assert.equal(page.selectedSkillLevel,10);
    assert.deepEqual(Array.from(page.skillLevelOptions(),option=>option.value),['Lv. 1','Lv. 5','Lv. 10']);
    page.selectSkillLevel(1);assert.equal(page.selectedSkillLevel,5);assert.equal(page.skillParameterRows()[0].value,'5');
    state.skills=state.skills.map(skill=>({...skill,name:'Translated '+skill.name}));
    await page.loadSkills(true);assert.equal(page.selectedSkillId,101);assert.equal(page.selectedSkillLevel,5);
    assert.equal(page.selectedSkill().name,'Translated Normal');
    page.selectSkill(102);assert.equal(page.selectedSkillLevel,1);assert.equal(page.skillLevelOptions().length,1);
    page.selectSkill(103);assert.equal(page.selectedSkillLevel,0);assert.equal(page.skillParameterRows().length,0);
    page.selectSkillLevel(100);assert.equal(page.selectedSkillLevel,0);
  });
  await test('Avatar: type to suggest, commit five chips, remove one and clear the roster filter', async()=>{
    const {page,state}=harness('Avatar');state.params={};page.isWide=true;page.aboutToAppear();await flush();
    page.editFilterText('五星');assert.equal(page.visibleCount,2);assert.equal(page.filterTokens.length,0);
    assert.equal(page.showFilters,true);assert.ok(page.suggestionSource.items.some(item=>item.label==='五星'));
    page.commitFilterText();assert.equal(page.filterTokens.length,1);assert.equal(page.visibleCount,1);
    const drafts=[];
    Object.defineProperty(page,'keyword',{get:()=>drafts.at(-1)??'',set:value=>drafts.push(value)});
    page.editFilterText('火 单手剑 蒙德');
    assert.deepEqual(drafts,['蒙德'],'publish only the remaining draft');
    page.commitFilterText();assert.equal(page.filterTokens.length,4);
    page.editFilterText('五星');page.commitFilterText();assert.equal(page.filterTokens.length,4);
    page.editFilterText('少男');page.addFilter(page.suggestionSource.items.find(item=>item.label==='少男'));
    assert.equal(page.filterTokens.length,5);assert.equal(page.showFilters,false);
    page.addFilter(page.filterCatalog.find(item=>item.label==='璃月'));assert.equal(page.filterTokens.length,5);
    page.removeFilter(page.filterTokens[0]);page.showSuggestions();assert.equal(page.filterTokens.length,4);
    assert.ok(page.suggestionSource.items.some(item=>item.label==='五星'));assert.equal(page.onBackPress(),true);
    page.clearFilters();assert.equal(page.filterTokens.length,0);assert.equal(page.visibleCount,2);
    state.items[0].name='Hu Tao';await page.load(true);page.editFilterText('Hu T');
    assert.equal(page.filterTokens.length,0);assert.equal(page.suggestionSource.items.length,1);
    page.addFilter(page.suggestionSource.items[0]);assert.equal(page.filterTokens[0].label,'Hu Tao');
    assert.equal(page.visibleCount,1);
  });
  await test('Avatar: typing, editing and pasting adjacent phrases keeps one index per language and the exact selection',async()=>{
    const {page,state}=harness('Avatar');
    state.params={};state.locale='en';page.isWide=true;
    state.items=[
      {...state.items[0],id:10000066,name:'Kamisato Ayato',canonicalName:'神里绫人',vision:'水',association:5},
      {...state.items[1],id:10000002,name:'Kamisato Ayaka',canonicalName:'神里绫华',vision:'冰',association:5,quality:5},
    ];
    page.aboutToAppear();await flush();
    const index=page.filterIndex,loads=page.listSource.reloads;
    const type=text=>{for(const ch of text)page.changeQuery(page.keyword+ch,{value:''});};
    const labels=()=>Array.from(page.filterTokens,token=>token.label);
    const suggestions=()=>Array.from(page.suggestionSource.items,token=>token.label);
    type('Kamisato Ayak');
    assert.deepEqual(suggestions(),['Kamisato Ayaka']);
    assert.equal(filterKey(page,filterKeyCodes.KEYCODE_DEL),false);
    page.changeQuery(page.keyword.slice(0,-1),{value:''});
    assert.deepEqual(suggestions(),['Kamisato Ayato','Kamisato Ayaka']);
    type('ka  ');
    assert.equal(page.listSource.reloads,loads);assert.deepEqual(labels(),[]);
    type('Sword');
    assert.equal(page.filterIndex,index);assert.equal(page.keyword,'Sword');
    assert.deepEqual(labels(),['Kamisato Ayaka']);assert.equal(page.listSource.reloads,loads+1);
    assert.equal(page.visibleCount,1);assert.equal(page.selectedId,10000002);
    page.commitFilterText();
    assert.deepEqual(labels(),['Kamisato Ayaka','Sword']);assert.equal(page.keyword,'');
    page.clearFilters();
    const before=page.listSource.reloads;
    page.changeQuery('5 Stars\tKamisato Ayaka   Sword',{value:''});
    assert.deepEqual(labels(),['5 Stars','Kamisato Ayaka']);
    assert.equal(page.keyword,'Sword');assert.equal(page.listSource.reloads,before+1);
    page.commitFilterText();
    const after=page.listSource.reloads;
    page.changeQuery('Kamisato Ayaka   5 Stars',{value:''});page.commitFilterText();
    assert.equal(page.listSource.reloads,after,'duplicate phrases do not rebuild the filtered roster');
    assert.equal(page.filterIndex,index);
    state.locale='zh-Hans';state.items=state.items.map(entry=>({...entry,name:entry.canonicalName}));
    await page.load(true);
    assert.notEqual(page.filterIndex,index);
    assert.deepEqual(labels(),['五星','神里绫华','单手剑']);
    assert.equal(page.visibleCount,1);assert.equal(page.selectedId,10000002);
    page.clearFilters();page.changeQuery('五星',{value:''});
    const pending=page.listSource.reloads;
    page.changeQuery('五星 单手剑 神里绫华',{value:'shen'});page.commitFilterText();
    assert.equal(page.listSource.reloads,pending);assert.equal(page.keyword,'五星');assert.deepEqual(labels(),[]);
    page.changeQuery('五星 单手剑 神里绫华',{value:''});
    assert.equal(page.listSource.reloads,pending+1);assert.equal(page.keyword,'神里绫华');
    page.commitFilterText();assert.deepEqual(labels(),['五星','单手剑','神里绫华']);
    assert.equal(page.visibleCount,1);assert.equal(state.itemsReads,2);
  });
  await test('Avatar: a new selection starts at its actual maximum level with promotion off', async()=>{
    const {page}=harness('Avatar');page.aboutToAppear();await flush();
    page.loadNameCardInfo=()=>{};page.loadSkills=()=>{};
    page.curLevel=1;page.curPromoted=true;
    Object.getPrototypeOf(page).onAvatarSelected.call(page);
    assert.equal(page.curLevel,100);assert.equal(page.curPromoted,false);
    page.avatarMaxLevel=()=>70;
    Object.getPrototypeOf(page).onAvatarSelected.call(page);
    assert.equal(page.curLevel,70);
  });
  await test('Avatar: guide actions open the selected character’s public guide and explain a missing entry', async()=>{
    const {page,state}=harness('Avatar');const seed=state.items[0];
    state.items=[{...seed,id:10000136,name:'米提亚',canonicalName:'米提亚'},
      {...seed,id:10000002,name:'神里绫华',canonicalName:'神里绫华'}];
    const links=[],notices=[];
    page.getUIContext=()=>({getRouter:()=>({getParams:()=>state.params}),getHostContext:()=>({openLink:async url=>links.push(url)}),
      getPromptAction:()=>({showToast:options=>notices.push(options.message)})});
    state.params={itemId:10000136};page.aboutToAppear();await flush();
    await page.openStrategy('mys');assert.match(links[0],/\/channel\/map\/39\/535\?/);
    await page.openStrategy('bili');assert.equal(decodeURIComponent(new URL(links[1]).pathname),'/ys/米提亚/攻略');
    await page.openStrategy('hoyolab');assert.equal(links.length,2);assert.equal(notices.length,1);
    page.select(state.items[1]);await page.openStrategy('hoyolab');
    assert.equal(links[2],'https://www.hoyolab.com/guidelist?game_id=2&guide_id=188');
    page.aboutToDisappear();await page.openStrategy('mys');assert.equal(links.length,3);
  });
  for(const kind of ['Avatar','Weapon','Monster']) {
    await test(kind+': five chips stay keyboard-editable and a deletion reloads the catalog exactly once',async()=>{
      const {page,source,ids,state,timers}=harness(kind);
      const {KEYCODE_DEL:back,KEYCODE_FORWARD_DEL:del,KEYCODE_DPAD_LEFT:left,KEYCODE_DPAD_RIGHT:right}=filterKeyCodes;
      state.params={};page.isWide=true;
      if (kind==='Monster') state.items=state.items.map(item=>({...item,id:0,name:'Twins',canonicalName:'同名'}));
      page.aboutToAppear();await flush();
      const keys=()=>kind==='Avatar'?Array.from(page.filterTokens,t=>t.key()):
        [...(page.activeFacets??[]),...page.nameTokens].map(t=>t.key);
      const add=value=>{
        page.changeQuery(value,{value:''});
        if(kind==='Avatar')page.commitFilterText();else page.commitKeyword();
      };
      if (kind==='Avatar') ['五星','四星','单手剑','火','水'].forEach(add);
      else if (kind==='Weapon') ['五星','四星','单手剑','item_'+ids[0],'item_'+ids[1]].forEach(add);
      else {
        ['missing-a','missing-b','missing-c'].forEach(add);
        for (const id of ids) { page.setKeyword('Twins');page.pickName(id); }
        assert.deepEqual(keys().slice(-2),ids.map(id=>'id:'+id),'duplicate monster names use describeId');
      }
      const full=keys();assert.equal(full.length,5);assert.equal(page.keyword,'');
      page.changeQuery('sixth',{value:''});assert.equal(page.keyword,'');assert.deepEqual(keys(),full);
      const context=page.getUIContext(),focused=[];
      page.getUIContext=()=>({...context,getFocusController:()=>({requestFocus:id=>focused.push(id)})});
      page.onFindRequested();for(const run of timers.values())run();timers.clear();
      assert.deepEqual(focused,['wiki-'+kind.toLowerCase()+'-search']);
      assert.match(source,/\.maxLength\(WikiFilterFocus\.inputLength\(/);
      assert.match(source,/\.onTextSelectionChange\(/);
      const start=page.listSource.reloads;
      for(const key of [left,right,del])assert.equal(filterKey(page,key),false,'no arrow navigation before selection');
      assert.equal(filterKey(page,back),true);assert.equal(page.filterFocus.selected,full[4]);
      assert.deepEqual(state.centers.at(-1),[page.filterFocus.scroller,4,false,'center']);
      assert.equal(filterKey(page,left),true);assert.equal(page.filterFocus.selected,full[3]);
      assert.equal(filterKey(page,right),true);assert.equal(page.filterFocus.selected,full[4]);
      assert.equal(filterKey(page,right),true);assert.equal(page.filterFocus.selected,'','return to native input');
      assert.equal(filterKey(page,back),true);assert.equal(filterKey(page,left),true);
      assert.deepEqual(keys(),full);assert.equal(page.listSource.reloads,start);
      assert.equal(filterKey(page,del),true);assert.equal(page.filterFocus.selected,'');
      assert.deepEqual(keys(),full.filter((_,index)=>index!==3));
      assert.equal(page.listSource.reloads,start+1);
      if(kind==='Monster')assert.deepEqual(Array.from(page.listSource.items,m=>m.describeId),[ids[1]]);
      assert.equal(filterKey(page,back),true);
      for(let i=0;i<4;i++)assert.equal(filterKey(page,left),true);
      assert.equal(page.filterFocus.selected,full[0],'stop at the first token');
      assert.equal(filterKey(page,back),true);assert.equal(page.listSource.reloads,start+2);
      assert.deepEqual(keys(),[full[1],full[2],full[4]]);
      if(kind==='Weapon')assert.deepEqual(Array.from(page.qualities),['五星'],'remove the displayed facet, not a name');
      assert.equal(state.itemsReads,1);
    });
    await test(kind+': input selections, IME, modifiers, plain text and blur retain native key behavior',async()=>{
      const {page,state}=harness(kind);
      const {KEYCODE_DEL:back,KEYCODE_FORWARD_DEL:del,KEYCODE_DPAD_LEFT:left,KEYCODE_DPAD_RIGHT:right}=filterKeyCodes;
      state.params={};page.isWide=true;page.aboutToAppear();await flush();
      page.changeQuery('item',{value:''});
      if(kind==='Avatar')page.commitFilterText();else page.commitKeyword();
      const size=()=>kind==='Avatar'?page.filterTokens.length:page.nameTokens.length;
      assert.equal(size(),1);
      const before=page.listSource.reloads;
      for (const modifier of ['Ctrl','Shift','Alt']) {
        assert.equal(filterKey(page,back,{getModifierKeyState:keys=>keys.includes(modifier)}),false);
      }
      assert.equal(filterKey(page,back,{type:1}),false);
      assert.equal(filterKey(page,back,{metaKey:1}),false);
      assert.equal(filterKey(page,back,{getModifierKeyState:undefined}),false);
      assert.equal(filterKey(page,back,{getModifierKeyState(){throw Error('unavailable');}}),false);
      assert.equal(page.filterFocus.selected,'');
      page.filterFocus.textSelection(0,2);
      assert.equal(filterKey(page,back),false,'selection change may precede the native change callback');
      page.filterFocus.textSelection(0,0);
      assert.equal(filterKey(page,back),true);assert.ok(page.filterFocus.selected);
      assert.equal(filterKey(page,2020),false);
      page.changeQuery('候选',{value:'候选'});assert.equal(page.filterFocus.selected,'');
      for (const key of [back,del,left,right,2070])assert.equal(filterKey(page,key),false);
      assert.equal(page.listSource.reloads,before);
      page.changeQuery('abc',{value:''});page.filterFocus.textSelection(0,2);
      for (const key of [back,del,left,right,2020])assert.equal(filterKey(page,key),false);
      page.filterFocus.textSelection(1,1);
      for (const key of [back,del,left,right])assert.equal(filterKey(page,key),false);
      page.changeQuery('',{value:''});page.filterFocus.textSelection(0,0);
      assert.equal(filterKey(page,back),true);
      assert.equal(filterKey(page,2070),true);assert.equal(page.filterFocus.selected,'');assert.equal(size(),1);
      assert.equal(filterKey(page,back),true);
      page.filterFocus.reset();assert.equal(filterKey(page,del),false);
      assert.equal(filterKey(page,back),true);page.clearFilters();
      assert.equal(page.filterFocus.selected,'');assert.equal(filterKey(page,back),false);
      page.aboutToDisappear();assert.equal(filterKey(page,back),false);
    });
    await test(kind+': input intercepts Escape before the keyboard only for an active draft or visible suggestions',async()=>{
      const {page,source}=harness(kind);page.aboutToAppear();await flush();page.isWide=true;
      const escape=()=>({type:0,keyCode:2070,metaKey:0,getModifierKeyState:()=>false,stopPropagation(){this.stops=(this.stops??0)+1;}});
      const first=escape();page.changeQuery('item',{value:'shi'});
      assert.equal(page.beforeInputKey(first),false);assert.equal(first.stops,undefined);
      page.onWikiKey(first);assert.equal(first.stops,undefined);assert.equal(page.keyword,'');
      page.changeQuery('item',{value:''});assert.equal(page.keyword,'item');
      const modified={...escape(),getModifierKeyState:keys=>keys.includes('Shift')};
      assert.equal(page.beforeInputKey(modified),false);
      const next=escape();assert.equal(page.beforeInputKey(next),true);assert.equal(next.stops,1);
      if(kind==='Avatar'){
        assert.equal(page.showFilters,false);assert.equal(page.keyword,'item');
        assert.equal(page.beforeInputKey(escape()),true);
      }
      assert.equal(page.keyword,'');assert.equal(page.beforeInputKey(escape()),false);
      assert.ok(source.includes('.onKeyPreIme((event: KeyEvent): boolean => this.beforeInputKey(event))'));
    });
    await test(kind+': find waits for the input, ignores sheets and releases pending focus on detach',async()=>{
      const {page,state,source,timers,ids}=harness(kind),focus=[];
      page.getUIContext=()=>({getRouter:()=>({getParams:()=>state.params}),getFocusController:()=>({requestFocus:key=>focus.push(key)})});
      const evt=(code,ctrl=false)=>({type:0,keyCode:code,metaKey:0,getModifierKeyState:keys=>ctrl&&keys[0]==='Ctrl',
        stopPropagation(){this.stopped=true;}});
      page.aboutToAppear();await flush();
      // Monster has no wish-history route parameter and starts on its list.
      if(kind==='Monster'){assert.equal(page.showDetail,false);page.select(state.items[1]);}
      assert.equal(page.showDetail,true);
      const find=evt(2022,true);page.onWikiKey(find);
      assert.equal(find.stopped,true);assert.equal(page.showDetail,false);assert.equal(focus.length,0);
      const obsolete=[...timers.values()][0];page.onWikiKey(evt(2022,true));obsolete();
      assert.equal(focus.length,0);assert.equal(timers.size,1);
      const current=[...timers.values()][0];timers.clear();current();
      assert.deepEqual(focus,['wiki-'+kind.toLowerCase()+'-search']);assert.ok(source.includes(".id('"+focus[0]+"')"));
      assert.equal(page.selectedId,ids[1]);
      if(kind==='Avatar'){
        page.editFilterText('五星');const event=evt(2070);page.onWikiKey(event);
        assert.equal(event.stopped,true);assert.equal(page.showFilters,false);assert.equal(page.keyword,'五星');
        page.onWikiKey(evt(2070));assert.equal(page.keyword,'');
      }else{
        page.setKeyword('item');page.commitKeyword();page.setKeyword('draft');page.onWikiKey(evt(2070));
        assert.equal(page.nameTokens.length,1);assert.equal(page.keyword,'');
      }
      const escape=evt(2070);page.onWikiKey(escape);assert.equal(escape.stopped,undefined);
      if(kind!=='Monster'){
        page.showPlanSheet=true;page.onFindRequested();assert.equal(timers.size,0);page.showPlanSheet=false;
      }
      if(kind==='Weapon'){
        page.showFilters=true;page.onFindRequested();assert.equal(timers.size,0);page.showFilters=false;
      }
      page.embedMode=true;page.onWikiKey(evt(2022,true));assert.equal(timers.size,0);
      page.onFindRequested();const late=[...timers.values()][0];assert.ok(late);
      page.aboutToDisappear();assert.equal(timers.size,0);late();assert.equal(focus.length,1);
    });
  }
  await test('Avatar: a full tile stays above the keyboard without double-subtracting a resized viewport',()=>{
    const {page}=harness('Avatar');page.suggestionCount=10;page.gridMode=true;
    page.contentBottom=1600/2.25;page.suggestionTop=321/2.25;
    assert.equal(page.suggestionHeight(),176);
    page.keyboardTopVp=844/2.25;
    assert.equal(page.suggestionHeight(),44);
    assert.ok(page.suggestionHeight()+138+44<=page.keyboardTopVp-page.suggestionTop);
    page.contentBottom=844/2.25;assert.equal(page.suggestionHeight(),44);
    page.gridMode=false;assert.equal(page.suggestionHeight(),132);
    page.suggestionTop+=100;assert.equal(page.suggestionHeight(),44);
    page.keyboardTopVp=0;page.contentBottom=800;assert.equal(page.suggestionHeight(),176);
    page.suggestionCount=2;assert.equal(page.suggestionHeight(),88);
    page.suggestionCount=0;assert.equal(page.suggestionHeight(),0);
  });
  await test('horizontal avatar swipes anchor artwork through asynchronous reflow until the reader moves',async()=>{
    const {page,state,ids,source}=harness('Avatar');
    page.isWide=true;page.aboutToAppear();await flush();
    const revision=page.splashRevision;
    page.detailScroller.currentOffset=()=>({yOffset:1750});
    page.resizeTextPanels(520);
    page.placeSplash(true,1800,revision);page.placeSplash(false,64,revision);
    assert.equal(state.scrolls.length,0);
    page.finishSwipe(revision,0);
    assert.equal(page.selectedId,ids[0]);assert.equal(state.scrolls.length,0,'the pager never jumps to the profile');
    page.placeSplash(true,1660,revision);
    page.placeSplash(false,112,revision);
    page.placeSplash(true,1860,revision);
    assert.deepEqual(state.scrolls.map(o=>o.yOffset),[1610,1658,1858]);
    assert.ok(state.scrolls.every(o=>o.animation===false));
    page.placeSplash(false,112,revision);page.placeSplash(true,NaN,revision);
    page.placeSplash(false,72,revision-1);assert.equal(state.scrolls.length,3);
    page.pinnedSplashRevision=-1;page.placeSplash(true,1801,revision);assert.equal(state.scrolls.length,3);
    assert.match(source,/source !== ScrollSource.SCROLLER\) \{ this.pinnedSplashRevision = -1/);
    page.finishSwipe(revision,1);page.resizeTextPanels(400);
    page.placeSplash(true,1700,revision);assert.equal(state.scrolls.length,3);
    page.finishSwipe(revision,0);page.select(state.items[1]);
    assert.equal(state.scrolls.length,4);assert.equal(state.scrolls[3].yOffset,0,'a roster tap still opens the profile');
    page.placeSplash(true,1600,revision);page.placeSplash(true,1500,page.splashRevision);
    assert.equal(state.scrolls.length,4);
    const fresh=page.splashRevision;page.finishSwipe(fresh,0);page.aboutToDisappear();
    page.placeSplash(true,2000,fresh);assert.equal(state.scrolls.length,4);
  });
  await test('Avatar: default and alternate outfit captions follow the selection even without a picture',async()=>{
    const {page,state,source}=harness('Avatar');
    const base={id:204600,isDefault:true,name:'折梅留芳',description:'堂主工作时的日常装束。',frontIcon:''};
    const skin={id:204601,isDefault:false,name:'宿雪桃红',description:'素色连衣裙。',frontIcon:''};
    state.items[0].costumes=[{...base,id:202200,name:'另一套',description:'仅有默认款'}];
    state.items[1].costumes=[base,skin];
    page.onAvatarSelected=Object.getPrototypeOf(page).onAvatarSelected;
    page.aboutToAppear();await flush();
    const caption=()=>[page.costumeNameOf(),page.costumeDescOf(),page.alternateCostume()];
    assert.deepEqual(caption(),[base.name,base.description,false]);
    page.chooseCostume(1,skin.id);
    assert.equal(page.current.costumes[page.costumeIdx].frontIcon,'');
    assert.deepEqual(caption(),[skin.name,skin.description,true]);
    state.locale='en';
    state.items[1]={...state.items[1],costumes:[{...base,name:'Plum Blossom Bouquet'},
      {...skin,name:'Cherries Snow-Laden',description:'A special gift from Xiangling.'}]};
    await page.load(true);
    assert.deepEqual(caption(),['Cherries Snow-Laden','A special gift from Xiangling.',true]);
    page.select(state.items[0]);
    assert.deepEqual(caption(),['另一套','仅有默认款',false]);
    page.current={...state.items[0],costumes:[]};
    assert.deepEqual(caption(),['','',false]);
    const card=source.slice(source.indexOf('  splashCard()'),source.indexOf('  baseValueCard()'));
    assert.match(card,/SplashArtView\(\{ icon: '', costumeFrontIcon: this\.current!\.costumes\[this\.costumeIdx\]\?\.frontIcon \?\? ''/);
    assert.match(card,/Swiper\(\)[\s\S]*Text\(this\.costumeNameOf\(\)\)[\s\S]*Text\(this\.costumeDescOf\(\)\)/);
  });
  await test('Avatar: native swipes are constant-time and old pagers cannot change a new selection',async()=>{
    const {page,state,ids,source}=harness('Avatar');
    state.items[0].costumes=[{id:11,isDefault:true},{id:22,frontIcon:'costume'}];
    page.aboutToAppear();await flush();
    const first=page.splashRevision;
    assert.equal(page.curIdx,1);assert.equal(page.splashCount,2);
    const before=page.splashSource;
    const scan=before.getItems;
    before.getItems=()=>{throw Error('a swipe must not search the list again');};
    for(const invalid of [-1,2,0.5,NaN,Infinity])page.finishSwipe(first,invalid);
    assert.equal(page.selectedId,ids[1]);page.finishSwipe(first,0);
    assert.equal(page.selectedId,ids[0]);assert.equal(page.curIdx,0);
    assert.equal(page.splashRevision,first);assert.equal(page.splashSource,before);
    before.getItems=scan;
    page.select(state.items[1]);page.finishSwipe(first,0);
    assert.equal(page.selectedId,ids[1]);assert.equal(page.curIdx,1);
    const selected=page.splashRevision;
    page.applyFilter();assert.notEqual(page.splashSource,before);
    page.finishSwipe(selected,0);assert.equal(page.selectedId,ids[1]);
    const filtered=page.splashRevision;page.finishSwipe(filtered,0);
    page.chooseCostume(1,99);assert.equal(page.costumeIdx,0);
    page.chooseCostume(1,22);page.finishSwipe(filtered,1);
    assert.equal(page.selectedId,ids[0]);assert.equal(page.costumeIdx,1);
    const previous=page.splashRevision;
    state.items[0]={...state.items[0],costumes:[{id:11},{id:33},{id:22}]};
    await page.load(true);assert.equal(page.costumeIdx,2);
    page.finishSwipe(previous,1);assert.equal(page.selectedId,ids[0]);
    page.chooseCostume(0,11);const mounted=page.splashRevision;
    page.onBackPress();page.finishSwipe(mounted,1);assert.equal(page.showDetail,false);
    page.select(state.items[0]);page.finishSwipe(mounted,1);assert.equal(page.selectedId,ids[0]);
    page.aboutToDisappear();page.finishSwipe(page.splashRevision,1);assert.equal(page.selectedId,ids[0]);
    assert.ok(source.includes('ForEach([this.splashRevision]'));
    assert.ok(source.includes('this.finishSwipe(revision, idx)'));
  });
  await test('Avatar: Wiki excludes virtual travelers and sorts a copy by release date then source sort', async()=>{
    const {page,state}=harness('Avatar');const seed=state.items[0];
    const boy={...seed,id:10000005,name:'Traveler',begin:'',sort:1};
    const girl={...boy,id:10000007};
    const older={...seed,id:10000140,name:'Vodyanitsa',begin:'2026-09-22',sort:122};
    const mitya={...seed,id:10000136,name:'Mitya',begin:'2026-11-03',sort:124};
    const valeriy={...seed,id:10000137,name:'Valeriy',begin:'2026-11-03',sort:123};
    state.items=[boy,girl,older,valeriy,mitya];state.params={};page.isWide=true;
    page.aboutToAppear();await flush();
    assert.deepEqual(Array.from(page.avatars,row=>row.id),[10000136,10000137,10000140]);
    assert.equal(page.selectedId,10000136);
    assert.deepEqual(state.items.map(row=>row.id),[10000005,10000007,10000140,10000137,10000136]);
    assert.equal(page.splashSource.items.length,3);
    state.params={itemId:10000007};page.aboutToAppear();await flush();
    assert.equal(page.current,undefined);assert.equal(page.routeMessage,'app.string.wiki_missing_item');
  });
  await test('Avatar: seven or eight skill tabs fit a tablet while narrow strips retain touch width and scrolling', ()=>{
    const {page}=harness('Avatar');
    for(const count of [7,8]){
      page.skillItems=Array.from({length:count},(_,index)=>({id:index+1}));page.skillStripWidth=650;
      const width=page.skillTabWidth();assert.ok(width>=64);assert.ok(count*width+(count-1)*4<=650);
    }
    page.updateSkillWidth(320.48);assert.equal(page.skillTabWidth(),64);
    for(const width of [NaN,0,-1,Infinity])page.updateSkillWidth(width);
    assert.equal(page.skillStripWidth,320);
    assert.ok(page.skillItems.length*page.skillTabWidth()+(page.skillItems.length-1)*4>320);
  });
  await test('Avatar: an interrupted swipe can only warm its own offline icon and stale owners are released',async()=>{
    const {page,state,source}=harness('Avatar');
    state.items[0].icon='UI_AvatarIcon_Venti';
    page.aboutToAppear();await flush();
    const revision=page.splashRevision;
    page.preloadSwipe(revision,1,0);assert.equal(state.preloads.length,1);
    assert.equal(state.preloads[0].owner(),true);
    assert.equal(state.preloads[0].category,'AvatarIcon');assert.equal(state.preloads[0].icon,state.items[0].icon);
    assert.equal(page.curIdx,1,'preloading must not select the target');
    page.reduceMotion=true;assert.equal(state.preloads[0].owner(),false);
    page.preloadSwipe(revision,1,0);page.reduceMotion=false;
    page.preloadSwipe(revision,0,1);page.preloadSwipe(revision,1,-1);page.preloadSwipe(revision,1,2);
    assert.equal(state.preloads.length,1);
    page.preloadSwipe(revision,1,0);assert.equal(state.preloads.length,2);
    page.applyFilter();assert.equal(state.preloads[1].owner(),false);
    page.preloadSwipe(revision,1,0);assert.equal(state.preloads.length,2);
    page.preloadSwipe(page.splashRevision,1,0);assert.equal(state.preloads.length,3);
    page.aboutToDisappear();assert.equal(state.preloads[2].owner(),false);
    assert.match(source,/onAnimationStart\(.*this\.preloadSwipe/);
    assert.doesNotMatch(source,/icon: token\.kind .*WikiMetaService\.avatarOf/);
  });
  await test('Avatar: a failed skill table offers a scoped retry without replacing unrelated character details',async()=>{
    const {page,state}=harness('Avatar');page.aboutToAppear();await flush();
    const owner=page.current;
    owner.talents=[{n:'Current constellation',d:'Current effect'}];
    page.contentLocale='en';
    const gate=deferred();state.skillGates.push(gate);const read=page.loadSkills();
    gate.reject(Error('transient'));await read;
    assert.equal(page.skillLoadFailed,true);assert.equal(page.skillsLoading,false);
    assert.equal(page.current,owner);
    assert.equal(page.termSource.avatarId,owner.id);assert.equal(page.termSource.locale,'en');
    assert.deepEqual(Array.from(page.termSource.skills),[]);assert.equal(page.termSource.talents,owner.talents);
    state.skills=[{id:101,levels:[1,10],defaultLevel:10}];await page.loadSkills(true);
    assert.equal(page.skillLoadFailed,false);assert.equal(page.selectedSkillId,101);
    const stale=deferred();state.skillGates.push(stale);const previous=page.loadSkills();
    await page.loadSkills();stale.reject(Error('late'));await previous;
    assert.equal(page.selectedSkillId,101);assert.equal(page.skillLoadFailed,false);
    assert.equal(page.termSource.skills[0].id,101);assert.equal(page.termSource.talents,owner.talents);
  });
  await test('Avatar: late skill reads cannot overwrite another character or a detached page', async()=>{
    const {page,state}=harness('Avatar');page.aboutToAppear();await flush();
    const old=deferred();state.skillGates.push(old);const oldRead=page.loadSkills();
    page.current=state.items[0];page.selectedId=state.items[0].id;
    state.skills=[{id:201,name:'New character',levels:[1,10],defaultLevel:10}];
    await page.loadSkills();old.resolve([{id:101,name:'Old character',levels:[1],defaultLevel:1}]);await oldRead;
    assert.equal(page.selectedSkillId,201);assert.equal(page.selectedSkillLevel,10);
    const detached=deferred();state.skillGates.push(detached);const pending=page.loadSkills();
    page.aboutToDisappear();detached.resolve(state.skills);await pending;
    assert.equal(page.skillItems.length,0);assert.equal(page.selectedSkillId,0);
  });
  await test('revisiting an unchanged catalog reuses sorting and name tokens without sharing page state',async()=>{
    for(const kind of ['Monster','Weapon']){
      const {page,state}=harness(kind);state.params={};page.isWide=true;
      const key=kind==='Monster'?'monsters':'weapons';
      page.aboutToAppear();await flush();
      const catalog=state.items, first=page.nameIndex, rows=page[key];
      const initial=first.uniqueName(rows[0].name);
      assert.ok(initial);
      page.aboutToDisappear();page.aboutToAppear();await flush();
      assert.equal(page.nameIndex,first);assert.notEqual(page[key],rows);assert.notEqual(page[key],catalog);
      assert.equal(page.nameIndex.uniqueName(rows[0].name),initial);
      const search=first.query([],rows[0].name);assert.equal(search.matches(initial.id),true);
      assert.equal(first.query([],rows[1].name).suggestions.length,0);
      rows.reverse();assert.deepEqual(Array.from(page[key],item=>item.id),Array.from(catalog,item=>item.id));
      const oldLabel=catalog[0].name;
      state.items=catalog.map(item=>({...item,name:'new_'+item.id}));
      await page.load(true);
      const fresh=page.nameIndex;assert.notEqual(fresh,first);
      assert.equal(fresh.uniqueName(oldLabel)?.label,state.items[0].name,'canonical names point to a fresh label');
      assert.equal(first.uniqueName(oldLabel)?.label,oldLabel);
      assert.ok(fresh.uniqueName(state.items[0].name));
      state.items[0].name='renamed';await page.load(true);
      assert.notEqual(page.nameIndex,fresh);
      assert.equal(page.nameIndex.uniqueName('renamed')?.id,initial.id);
      assert.equal(page.nameIndex.uniqueName('new_'+state.items[0].id),undefined);
      page.localeVersion++;state.items[0].name='localized';
      await page.load(true);assert.notEqual(page.nameIndex,fresh);
      assert.equal(page.nameIndex.uniqueName('localized').id,initial.id);
      page.aboutToDisappear();
    }
    const {WikiNameCache,WikiNameToken}=loadPure('entry/src/main/ets/model/WikiNameSearch.ets');
    const cache=new WikiNameCache(),items=Array.from({length:253},(_,i)=>({id:253-i}));
    let sorts=0,tokens=0;
    const load=version=>cache.get(items,version,(a,b)=>{sorts++;return a.id-b.id;},item=>{
      tokens++;return new WikiNameToken(String(item.id),item.id);
    });
    const first=load(0),comparisons=sorts;
    assert.ok(comparisons>0);assert.equal(first.copyRows()[0].id,1);assert.equal(items[0].id,253);
    for(let i=0;i<7;i++)assert.equal(load(0),first);
    assert.equal(sorts,comparisons);assert.equal(tokens,253);
    assert.notEqual(load(1),first);assert.equal(tokens,506);
  });

  await test('Monster: only a committed unique whole name becomes a stable ID, and free text stays an OR alternative',async()=>{
    const {page,state}=harness('Monster');
    const data=JSON.parse(fs.readFileSync('entry/src/main/resources/rawfile/metadata/monster_meta.json','utf8'));
    state.items=data.filter(row=>row.describeId===101||row.describeId===102).map(row=>({...row,canonicalName:row.name}));
    state.params={};page.isWide=true;page.aboutToAppear();await flush();
    const ids=()=>Array.from(page.listSource.items,row=>row.describeId);
    page.changeQuery(' 草史莱姆 ',{value:''});
    assert.deepEqual(ids(),[101,102],'live search remains a substring preview');
    const before=page.listSource.reloads;
    page.changeQuery('草史莱姆草',{value:'草'});page.commitKeyword();page.pickName(102);
    assert.equal(page.nameTokens.length,0);assert.equal(page.listSource.reloads,before);
    page.changeQuery(' 草史莱姆 ',{value:''});page.commitKeyword();
    assert.deepEqual(ids(),[101]);assert.equal(page.nameTokens[0].key,'id:101');
    page.setKeyword('草史莱姆');page.commitKeyword();assert.equal(page.nameTokens.length,1);
    page.setKeyword('大型');page.commitKeyword();
    assert.equal(page.nameTokens[1].key,'text:大型');assert.deepEqual(ids(),[101,102]);
    page.removeName('text:大型');
    state.items=state.items.map(item=>({...item,name:item.describeId===101?'Dendro Slime':'Large Dendro Slime'}));
    await page.load(true);
    assert.equal(page.nameTokens[0].label,'Dendro Slime');assert.deepEqual(ids(),[101]);
    for(const input of ['DENDRO SLIME','草史莱姆']){
      page.clearFilters();page.setKeyword(input);page.commitKeyword();
      assert.deepEqual(ids(),[101]);assert.equal(page.nameTokens[0].id,101);
    }
    page.clearFilters();page.setKeyword('Dendro Slime');page.aboutToDisappear();page.commitKeyword();
    assert.equal(page.nameTokens.length,0);
  });
  await test('Monster: inspect all names beyond the first eight suggestions and never auto-pick a duplicate',async()=>{
    const {page,state}=harness('Monster');
    state.params={};page.isWide=true;
    state.items=Array.from({length:11},(_,index)=>({...state.items[0],id:0,describeId:101+index,
      name:index===0||index===10?'Twin':'Twin '+index,canonicalName:'名称'+index,title:'Title '+index}));
    page.aboutToAppear();await flush();
    page.setKeyword('Twin');assert.equal(page.suggestions.length,8);page.commitKeyword();
    assert.equal(page.nameTokens[0].id,0);assert.equal(page.visibleCount,11);
    page.clearFilters();page.setKeyword('Title 10');page.pickName(111);
    assert.equal(page.nameTokens[0].id,111);assert.equal(page.visibleCount,1);
    page.clearFilters();page.setKeyword('名称0');page.commitKeyword();assert.equal(page.nameTokens[0].id,101);
    page.clearFilters();page.setKeyword('Title 10');page.commitKeyword();
    assert.equal(page.nameTokens[0].id,0,'a title match is not an identity');
    state.items[10].name='Twin 10';await page.load(true);
    page.clearFilters();page.setKeyword('Twin');page.commitKeyword();
    assert.equal(page.nameTokens[0].id,101,'rebuilding the localized index clears previous ambiguity');
  });
  for(const kind of ['Weapon','Monster']) {
    await test(`${kind}: suggested names select exact IDs, persist across languages and reject stale clicks`, async () => {
      const {page,state,ids}=harness(kind);
      state.params={};
      state.items=state.items.map((item,index)=>({...item,name:'Twin',canonicalName:'同名',
        id:kind==='Monster'?0:item.id,title:'Title '+index}));
      page.aboutToAppear();await flush();
      page.setKeyword('同名');
      assert.deepEqual(Array.from(page.suggestions, item=>item.id),ids);
      page.pickName(ids[1]);
      assert.equal(page.keyword,'');
      assert.equal(page.visibleCount,1);
      assert.equal(page.selectedId,ids[1]);
      assert.equal(page.nameTokens[0].id,ids[1]);
      page.pickName(ids[0]);
      assert.equal(page.nameTokens.length,1);
      state.items=state.items.map((item,index)=>({...item,name:'別名'+index}));
      await page.load(true);
      assert.equal(page.nameTokens[0].label,'別名1');
      assert.equal(page.visibleCount,1);
      assert.equal(page.selectedId,ids[1]);
      page.setKeyword(kind==='Monster'?'title 0':'別名');
      assert.deepEqual(Array.from(page.suggestions,item=>item.id),[ids[0]]);
      page.pickName(ids[0]);
      assert.equal(page.visibleCount,2);
      page.removeName(page.nameTokens[0].key);
      assert.equal(page.visibleCount,1);
      assert.equal(page.selectedId,ids[0]);
      page.setKeyword('#'+ids[1]);
      assert.deepEqual(Array.from(page.suggestions,item=>item.id),[ids[1]]);
      page.setKeyword('同名');
      page.aboutToDisappear();page.pickName(ids[1]);
      assert.equal(page.nameTokens.length,1);
    });
    await test(`${kind}: suggestions stay bounded and respect the active facets and five-token budget`,async()=>{
      const {page,state}=harness(kind);state.params={};
      state.items=Array.from({length:24},(_,i)=>({...state.items[0],id:101+i,describeId:101+i,name:'item '+i,
        rankLevel:i%2===0?4:5}));
      page.aboutToAppear();await flush();
      if(kind==='Weapon')page.updateFilterGroup(0,['四星']);
      page.setKeyword('ITEM');
      assert.equal(page.suggestions.length,8);
      assert.equal(page.visibleCount,kind==='Weapon'?12:24);
      if(kind==='Weapon')assert.ok(page.suggestions.every(t=>t.id%2===1));
      for(let n=0;n<(kind==='Weapon'?4:5);n++){
        page.setKeyword('item');
        page.pickName(page.suggestions[0].id);
      }
      page.setKeyword('item');
      assert.equal(page.suggestions.length,0);
      assert.equal(page.keyword,'');
      assert.equal(page.visibleCount,kind==='Weapon'?4:5);
    });
    await test(`${kind}: empty or failed metadata can be retried without an endless spinner`,async()=>{
      const {page,state}=harness(kind);state.params={};
      const gate=deferred();state.itemsGates.push(gate);
      page.aboutToAppear();gate.reject(Error('read failed'));await flush();
      assert.equal(page.loading,false);
      assert.equal(page.visibleCount,0);
      const empty=deferred();state.itemsGates.push(empty);empty.resolve([]);
      await page.load();
      assert.equal(page.loading,false);
      assert.equal(page.visibleCount,0);
      await page.load();assert.equal(page.visibleCount,2);
    });
    await test(`${kind}: source sort is explicit and never mutates cached metadata`,async()=>{
      const {page,state}=harness(kind);state.params={};page.isWide=true;
      state.items=[{...state.items[0],id:3,describeId:3,sort:10},{...state.items[0],id:1,describeId:1,sort:30},
        {...state.items[0],id:2,describeId:2,sort:20}];
      page.aboutToAppear();await flush();
      assert.deepEqual(Array.from(page.listSource.items,item=>item.id),[1,2,3]);assert.equal(page.selectedId,1);
      assert.deepEqual(state.items.map(item=>item.id),[3,1,2]);
    });
    await test(`${kind}: selection starts at its source maximum and locale refresh retains the chosen level`,async()=>{
      const {page,state}=harness(kind);page.aboutToAppear();await flush();page.select(state.items[0]);
      page[kind==='Weapon'?'calcWeaponBase':'calcMonsterBase']=()=>{};
      page.curLevel=1;page.curPromoted=true;
      Object.getPrototypeOf(page)[`on${kind}Selected`].call(page);
      assert.equal(page.curLevel,kind==='Weapon'?90:110);
      if(kind==='Weapon')assert.equal(page.curPromoted,false);
      page.curLevel=50;page.localeVersion=1;page.onLocaleChanged();await flush();assert.equal(page.curLevel,50);
      if(kind==='Weapon'){
        page.maxLevel=()=>70;Object.getPrototypeOf(page).onWeaponSelected.call(page);assert.equal(page.curLevel,70);
      }
    });
    await test(`${kind}: five local name tokens use OR, preserve filters, reject a sixth, and clear both draft and chips`,async()=>{
      const {page,state,ids}=harness(kind);state.params={};page.aboutToAppear();await flush();
      for(const id of ids){page.setKeyword(`ITEM_${id}`);page.commitKeyword();}
      assert.equal(page.nameTokens.length,2);assert.equal(page.listSource.items.length,2);
      page.setKeyword('not present');page.commitKeyword();assert.equal(page.listSource.items.length,2);
      page.setKeyword('fourth');page.commitKeyword();page.setKeyword('fifth');page.commitKeyword();
      page.setKeyword('sixth');page.commitKeyword();assert.equal(page.nameTokens.length,5);assert.equal(page.keyword,'');
      page.clearFilters();assert.equal(page.nameTokens.length,0);assert.equal(page.keyword,'');assert.equal(page.listSource.items.length,2);
      page.setKeyword(`item_${ids[0]}`);page.commitKeyword();page.setKeyword(`item_${ids[0]}`);page.commitKeyword();
      assert.equal(page.nameTokens.length,1);
      if(kind==='Weapon'){
        page.setKeyword(`item_${ids[1]}`);page.commitKeyword();
        page.updateFilterGroup(0,['四星','五星']);assert.equal(page.listSource.items.length,2);
        page.updateFilterGroup(1,['单手剑']);page.updateFilterGroup(2,['暴击伤害']);assert.equal(page.properties.length,0);
        page.updateFilterGroup(0,['四星']);
        page.updateFilterGroup(2,['暴击伤害']);assert.deepEqual(Array.from(page.listSource.items,item=>item.id),[ids[1]]);
        page.updateFilterGroup(2,['暴击伤害','暴击率']);assert.equal(page.properties.length,1);
        page.clearFilters();assert.equal(page.filterCount(),0);
      }
    });
  }
  for (const kind of ['Avatar','Weapon']) {
    await test(kind+': planning another catalog item keeps the selected detail, search and scroll position',async()=>{
      const {page,state,ids,source}=harness(kind);
      state.params={};page.isWide=true;page.aboutToAppear();await flush();
      if (kind==='Avatar') { page.editFilterText('单手剑');page.commitFilterText(); }
      else { page.updateFilterGroup(1,['单手剑']); }
      page.select(state.items[0]);
      const before=page.current,items=page.listSource.items,reloads=page.listSource.reloads;
      const selection=state.selected.length,scrolls=state.scrolls.length,reads=state.itemsReads,preloads=state.preloads.length;
      const plans=[],ready=deferred();
      page.draftVm.offline=async(type,id)=>{plans.push([type,id]);await ready.promise;};
      const opening=page.addToPlan(ids[1],true);
      assert.equal(page.showPlanSheet,true);
      await page.addToPlan(ids[0],true);
      assert.deepEqual(plans,[[kind.toLowerCase(),ids[1]]],'duplicate activation cannot replace a draft');
      ready.resolve();await opening;
      page.showPlanSheet=false;page.draftVm.cancel();
      assert.equal(page.current,before);assert.equal(page.selectedId,ids[0]);
      assert.equal(page.listSource.items,items);assert.equal(page.listSource.reloads,reloads);
      assert.equal(kind==='Avatar'?page.filterTokens.length:page.filterCount(),1);
      assert.deepEqual([state.selected.length,state.scrolls.length,state.itemsReads,state.preloads.length],
        [selection,scrolls,reads,preloads]);
      page.isWide=false;
      await page.addToPlan(ids[1],true);assert.equal(plans.length,1,'compact detail covers the catalog');
      page.onBackPress();assert.equal(page.showDetail,false);
      await page.addToPlan(ids[1],true);assert.equal(plans.length,2);assert.equal(page.showDetail,false);
      page.showPlanSheet=false;page.draftVm.cancel();
      page.listSource.notifyDataReload([items[0]]);
      await page.addToPlan(ids[1],true);assert.equal(plans.length,2,'a filtered-out target is no longer available');
      page.confirmAddPlan();assert.deepEqual(plans[2],[kind.toLowerCase(),ids[0]]);
      page.aboutToDisappear();assert.equal(page.showPlanSheet,false);
      await page.addToPlan(ids[0],true);assert.equal(plans.length,3);
      assert.equal((source.match(/onPlan: \(\): void => \{ this\.addToPlan\([aw]\.id, true\); \}/g)??[]).length,2);
    });
  }
  await test('Weapon: the tablet grid-to-list sequence preserves keys and applies single edge edits to the bundled catalog',async()=>{
    const {page,state}=harness('Weapon');
    state.params={};page.isWide=true;
    const raw=JSON.parse(fs.readFileSync('entry/src/main/resources/rawfile/metadata/weapon_meta.json','utf8'));
    state.items=raw.map(row=>({...row,canonicalName:row.name,secondaryProperty:row.growCurves?.[1]?.t??0}));
    const ordered=state.items.slice().sort((left,right)=>right.sort-left.sort);
    const source=page.listSource,owner=page.catalogPosition,events=[];
    const listener={onDatasetChange(operations){
      assert.equal(operations.length,1);
      const change=operations[0];
      events.push([change.type,change.index,change.count,source.totalCount()]);
    }};
    source.registerDataChangeListener(listener);source.registerDataChangeListener(listener);
    const layout=()=>{for(const frame of state.frames.splice(0))frame.onIdle(200);};
    const expectRows=expected=>{
      const ids=Array.from(source.getItems(),item=>item.id);
      assert.deepEqual(ids,expected.map(item=>item.id));
      assert.equal(new Set(ids).size,ids.length);
      assert.equal(page.visibleCount,ids.length);
    };
    const switchMode=grid=>{
      page.setGridMode(grid);page.catalogVisible(grid,true);page.catalogVisible(!grid,false);layout();
    };
    page.aboutToAppear();await flush();page.catalogVisible(false,true);layout();
    expectRows(ordered);assert.deepEqual(events,[['reload',undefined,undefined,253]]);
    switchMode(true);page.select(source.getData(1));switchMode(false);
    assert.deepEqual(state.centers.at(-1),[owner.list,1,false,'center']);
    const chosen=page.current;
    assert.equal(chosen.id,15515);assert.equal(events.length,1,'changing layouts does not reload the data');
    state.centers=[];events.length=0;
    owner.list.getItemRect=index=>({width:200,height:index<13?44:0});
    page.updateFilterGroup(0,['五星']);layout();
    expectRows(ordered.filter(item=>item.rankLevel===5));
    assert.equal(source.getData(10).id,15502);assert.equal(source.getData(12).id,14525);
    assert.equal(page.current,chosen);assert.equal(page.selectedId,15515);
    assert.deepEqual(events,[['delete',76,177,76]]);assert.equal(state.centers.length,0);
    page.updateFilterGroup(0,['五星']);page.select(chosen);layout();
    assert.equal(events.length,1);assert.equal(state.centers.length,0);

    page.updateFilterGroup(1,['单手剑']);layout();
    expectRows(ordered.filter(item=>item.rankLevel===5&&item.weaponType===1));
    assert.deepEqual(events.at(-1),['delete',0,57,19]);assert.equal(page.selectedId,11522);
    assert.deepEqual(state.centers.at(-1),[owner.list,0,false,'center']);
    page.updateFilterGroup(0,[]);layout();
    expectRows(ordered.filter(item=>item.weaponType===1));
    assert.deepEqual(events.at(-1),['add',19,40,59]);assert.equal(state.centers.length,1);
    page.updateFilterGroup(1,[]);layout();
    expectRows(ordered);
    assert.deepEqual(events.at(-1),['reload',undefined,undefined,253]);
    assert.equal(events.length,4);assert.equal(page.selectedId,11522);
    assert.deepEqual(state.centers.at(-1),[owner.list,57,false,'center']);
    assert.equal(state.itemsReads,1);assert.equal(state.materialsReads,1);
    source.unregisterDataChangeListener(listener);
    state.locale='en';page.localeVersion++;await page.load(true);layout();
    assert.equal(events.length,4);assert.equal(source.reloads,6,'language changes always use a fresh snapshot');
    assert.equal(page.appliedLocaleVersion,1);assert.equal(page.selectedId,11522);
    page.aboutToDisappear();
  });

  await test('the first catalog row needs no idle scroll when already laid out at the leading edge',async()=>{
    const {page,state}=harness('Weapon');state.params={};page.isWide=true;
    page.aboutToAppear();await flush();
    const owner=page.catalogPosition;
    const layout=()=>{for(const frame of state.frames.splice(0))frame.onIdle(200);};
    owner.list.getItemRect=index=>({y:0,x:0,width:190,height:index===0?44:0});
    page.catalogVisible(false,true);layout();assert.deepEqual(state.centers,[]);
    for(const rect of [{y:-2,width:190,height:44},{y:0,width:0,height:0},{y:5,width:190,height:44}]){
      owner.list.getItemRect=()=>rect;owner.reveal(page.getUIContext());layout();
      assert.deepEqual(state.centers.splice(0),[[owner.list,0,false,'center']]);
    }
    owner.list.getItemRect=()=>({y:0,width:190,height:44});
    page.select(page.listSource.getData(1));owner.reveal(page.getUIContext());layout();
    assert.deepEqual(state.centers,[[owner.list,1,false,'center']]);
    page.aboutToDisappear();
  });

  await test('Weapon: only a visible unchanged item in the active layout can skip recentering',async()=>{
    const {page,state}=harness('Weapon');state.params={};page.isWide=true;
    page.aboutToAppear();await flush();
    const owner=page.catalogPosition;
    const layout=()=>{for(const frame of state.frames.splice(0))frame.onIdle(200);};
    page.catalogVisible(true,false);page.setGridMode(true);page.catalogVisible(true,true);layout();
    state.centers=[];
    owner.list.getItemRect=()=>({width:300,height:44});
    owner.grid.getItemRect=()=>({width:0,height:0});
    page.updateFilterGroup(0,['五星']);layout();
    assert.deepEqual(state.centers,[[owner.grid,0,false,'center']]);
    owner.grid.getItemRect=()=>({width:100,height:84});
    page.clearFilters();layout();assert.equal(state.centers.length,1);
    owner.grid.getItemRect=()=>{throw Error('controller detached');};
    page.clearFilters();layout();assert.equal(state.centers.length,2);
    assert.equal(page.listSource.reloads,3,'repeated clear can reveal an item without reloading identical rows');
    page.aboutToDisappear();
  });

  await test('Weapon: Chinese and English facets match the catalog and the sheet, including mixed multiword input',async()=>{
    const {page,state}=harness('Weapon');
    state.params={};page.isWide=true;
    const raw=JSON.parse(fs.readFileSync('entry/src/main/resources/rawfile/metadata/weapon_meta.json','utf8'));
    state.items=raw.map(row=>({...row,canonicalName:row.name,secondaryProperty:row.growCurves?.[1]?.t??0}));
    const expected=state.items.filter(item=>item.rankLevel===5&&item.weaponType===13&&item.secondaryProperty===22)
      .sort((a,b)=>b.sort-a.sort).map(item=>item.id);
    assert.ok(expected.includes(13501),'the bundled Staff of Homa is a five-star CRIT DMG polearm');
    page.aboutToAppear();await flush();
    const ids=()=>Array.from(page.listSource.items,item=>item.id);
    const index=page.facetIndex;
    for(const query of ['五星 长柄武器 暴击伤害','5 Stars Polearm CRIT DMG','5-star，长柄武器、Crit Damage']) {
      page.clearFilters();page.setKeyword(query);
      assert.equal(page.filterCount(),0);assert.equal(page.draftSlots,3);
      assert.deepEqual(ids(),expected,'preview uses every group without committing tokens');
      const before=page.listSource.reloads;
      page.commitKeyword();
      assert.equal(page.listSource.reloads,before,'committing an identical preview leaves its rows mounted');
      assert.equal(page.filterCount(),3);assert.equal(page.nameTokens.length,0);assert.equal(page.keyword,'');
      assert.deepEqual(Array.from(page.activeFacets,item=>item.label),['五星','长柄武器','暴击伤害']);
      assert.deepEqual(ids(),expected);
    }
    page.clearFilters();
    page.updateFilterGroup(0,['五星']);page.updateFilterGroup(1,['长柄武器']);page.updateFilterGroup(2,['暴击伤害']);
    assert.deepEqual(ids(),expected);
    page.setKeyword('CRIT DMG');page.commitKeyword();assert.equal(page.filterCount(),3);
    assert.equal(state.itemsReads,1);assert.equal(state.materialsReads,1);assert.equal(page.facetIndex,index);
    state.locale='en';page.localeVersion++;await page.load(true);
    assert.deepEqual(Array.from(page.activeFacets,item=>item.label),['5 Stars','Polearm','CRIT DMG']);
    assert.deepEqual(ids(),expected);assert.notEqual(page.facetIndex,index);
    page.setKeyword('#13501');page.pickName(13501);assert.deepEqual(ids(),[13501]);
    page.clearFilters();assert.equal(page.activeFacets.length,0);assert.equal(page.visibleCount,state.items.length);
  });

  await test('Weapon: localized suggestions toggle the same groups, skip duplicates and reject stale choices',async()=>{
    const {page,state,ids}=harness('Weapon');state.locale='en';state.params={};
    page.aboutToAppear();await flush();
    page.setKeyword('暴击');
    assert.deepEqual(Array.from(page.facetSuggestions,item=>item.label),['CRIT Rate','CRIT DMG']);
    const rate=page.facetSuggestions[0].key,damage=page.facetSuggestions[1].key;
    page.toggleFacet(rate,true);
    assert.deepEqual(Array.from(page.properties),['暴击率']);
    assert.deepEqual(Array.from(page.listSource.items,item=>item.id),[ids[0]]);
    page.toggleFacet(damage,true);assert.equal(page.filterCount(),1,'stale suggestion');
    page.setKeyword('crit');
    assert.deepEqual(Array.from(page.facetSuggestions,item=>item.key),[damage]);
    page.toggleFacet(damage,true);assert.equal(page.visibleCount,2,'OR within a single group');
    page.toggleFacet(rate,false);assert.deepEqual(Array.from(page.properties),['暴击伤害']);
    page.setKeyword('4 stars');page.commitKeyword();assert.deepEqual(Array.from(page.qualities),['四星']);
    assert.deepEqual(Array.from(page.listSource.items,item=>item.id),[ids[1]]);
    page.updateFilterGroup(2,[]);assert.deepEqual(Array.from(page.activeFacets,item=>item.label),['4 Stars']);
    page.setKeyword('swor');const sword=page.facetSuggestions[0].key;
    page.aboutToDisappear();page.toggleFacet(sword,true);assert.equal(page.filterCount(),1);
  });

  await test('Weapon: IME edits, full English names, duplicate aliases and the five-token limit remain independent',async()=>{
    const {page,state,ids}=harness('Weapon');state.params={};
    state.items[0].name='Sword of Descension';
    page.aboutToAppear();await flush();
    const before=page.listSource.reloads;
    page.changeQuery('五星',{value:'五星'});page.commitKeyword();
    assert.equal(page.filterCount(),0);assert.equal(page.listSource.reloads,before);
    page.changeQuery('Sword of Descension',{value:''});page.commitKeyword();
    assert.equal(page.nameTokens[0].label,'Sword of Descension');assert.equal(page.weaponTypes.length,0);
    assert.deepEqual(Array.from(page.listSource.items,item=>item.id),[ids[0]]);
    page.setKeyword('五星 5 Stars 5★');page.commitKeyword();assert.equal(page.filterCount(),2);
    page.setKeyword('四星 Sword CRIT Rate CRIT DMG');page.commitKeyword();
    assert.equal(page.filterCount(),2,'do not silently accept part of a phrase over budget');
    assert.equal(page.draftSlots,4);
    page.setKeyword('Sword CRIT Rate CRIT DMG');page.commitKeyword();assert.equal(page.filterCount(),5);
    assert.equal(page.keyword,'');page.setKeyword('Bow');page.commitKeyword();assert.equal(page.filterCount(),5);
    page.toggleFacet('2:暴击率',false);
    page.setKeyword('CRIT Rate');page.updateFilterGroup(2,['暴击率','暴击伤害']);
    assert.equal(page.filterCount(),5);assert.equal(page.keyword,'','the sheet consumes the matching last draft');
    page.clearFilters();assert.equal(page.filterCount(),0);assert.equal(page.draftSlots,0);
  });

  await test('Monster: resistance display keeps fractional precision and follows the Windows two-column reading order',()=>{
    const {page,state}=harness('Monster');page.current={...state.items[0],subHurts:[.1,.125,.1,.1,.7,.2,.4,-.1]};
    assert.equal(page.resistanceText(1),'12.5%');assert.equal(page.resistanceText(7),'-10.0%');
    const order=Array.from(page.constructor.RESIST_ORDER);
    assert.deepEqual(order.map(index=>page.resistanceText(index)),['10.0%','12.5%','10.0%','10.0%','40.0%','70.0%','20.0%','-10.0%']);
  });
  await test('Avatar: lazy voice and story sections have independent state, rebind on locale and release on selection',async()=>{
    const {page,state,source}=harness('Avatar');
    const enable=(row,n)=>({...row,
      fetters:[{t:'same',c:n+'-1'},{t:'same',c:n+'-2'}],
      stories:[{t:'story',c:n+'-story'}]});
    state.items=state.items.map((row,i)=>enable(row,'cn'+i));
    page.isWide=true;page.aboutToAppear();await flush();
    assert.equal(page.selectedId,state.items[1].id);
    assert.equal(page.textOpen(false),false);
    assert.equal(page.textOpen(true),false);
    assert.equal(page.textSource(false).getItems().length,0);
    page.toggleTexts(false);
    assert.equal(page.textSource(false).getData(1).c,'cn1-2');
    assert.equal(page.textOpen(true),false);
    page.toggleTexts(true);page.toggleTexts(false);
    assert.equal(page.textSource(true).getData(0).c,'cn1-story');
    assert.equal(page.textSource(false).getItems().length,0);
    const reloads=page.textSource(true).reloads;
    state.locale='en';page.localeVersion=2;
    state.items=state.items.map((row,i)=>enable(row,'en'+i));await page.load(true);
    assert.equal(page.textOpen(true),true);
    assert.equal(page.textSource(true).getData(0).c,'en1-story');
    assert.equal(page.textSource(true).reloads,reloads+1);
    assert.equal(page.textOpen(false),false);
    page.select(state.items[0]);
    assert.equal(page.textOpen(true),false);
    assert.equal(page.textSource(true).getItems().length,0);
    page.toggleTexts(false);page.toggleTexts(true);
    assert.equal(page.textSource(false).getData(0).c,'en0-1');
    state.items[0].stories=[];await page.load(true);
    assert.equal(page.textOpen(true),false);
    assert.equal(page.textOpen(false),true);
    page.toggleTexts(true);
    assert.equal(page.textOpen(true),false);
    for (const [height,expected] of [[0,320],[300,195],[2600,400],[NaN,400],[120,120]]) {
      page.resizeTextPanels(height);assert.equal(page.textPanelHeight,expected);
    }
    page.aboutToDisappear();page.toggleTexts(true);page.toggleTexts(false);
    for(const mode of [false,true]){
      assert.equal(page.textOpen(mode),false);
      assert.equal(page.textSource(mode).getItems().length,0);
    }
    const panel=source.slice(source.indexOf('  textsCard(stories:'),source.indexOf('  nameCardBlock()'));
    assert.match(panel,/if \(this\.textOpen\(stories\)\)[\s\S]*?List\([\s\S]*?LazyForEach\(this\.textSource\(stories\)/);
    assert.match(panel,/WikiTextRow\(\{ heading: entry\.t, bodyText: entry\.c \}\)\.reuseId/);
    assert.match(panel,/maxHeight: this\.textPanelHeight/);
    assert.match(panel,/scrollForward: NestedScrollMode\.SELF_FIRST, scrollBackward: NestedScrollMode\.SELF_FIRST/);
    assert.match(panel,/\.fadingEdge\(true, UiSurface\.scrollEdge\(/);
    assert.match(panel,/this\.selectedId\}.*this\.appliedLocaleVersion\}.*stories\}.*idx\}/);
    assert.doesNotMatch(panel,/\.maxLines\(|TextOverflow/);
  });

  await test('Avatar: no lore request on entry, an expansion shares one fetch and an error never discards core profiles',async()=>{
    const {page,state,source}=harness('Avatar');
    state.items=state.items.map(a=>({...a,textsDeferred:true,fetters:[],stories:[]}));
    const complete=state.items.map(a=>({...a,textsDeferred:false,
      fetters:[{t:'Voice',c:'line-'+a.id}],stories:[{t:'Story',c:'story-'+a.id}]}));
    page.isWide=true;page.aboutToAppear();await flush();
    const current=page.current;
    assert.equal(state.itemsReads,1);assert.equal(page.deferredTexts,true);
    assert.match(methodBody('load'),/WikiMetaService\.getAvatars\(false\)/);
    function methodBody(name){
      const at=source.indexOf('  async '+name+'(');
      return source.slice(at,source.indexOf('\n  }',at));
    }
    const fail=deferred();state.itemsGates.push(fail);
    page.toggleTexts(false);page.toggleTexts(true);
    assert.equal(state.itemsReads,2);
    assert.equal(page.readingTexts,true);assert.equal(page.textSource(true).getItems().length,0);
    fail.reject(Error('unavailable text frame'));await flush();
    assert.equal(page.textReadFailed,true);assert.equal(page.current,current);
    assert.equal(page.readingTexts,false);assert.equal(page.avatars.length,2);
    const reload=deferred();state.itemsGates.push(reload);
    const pending=page.loadTextRows();page.toggleTexts(true);
    assert.equal(page.storiesOpen,false);
    reload.resolve(complete);await pending;await flush();
    assert.equal(page.deferredTexts,false);assert.equal(page.textReadFailed,false);
    assert.equal(page.textSource(false).getData(0).c,'line-'+current.id);
    assert.equal(page.textSource(true).getItems().length,0);
    page.toggleTexts(true);
    assert.equal(page.textSource(true).getData(0).c,'story-'+current.id);
    assert.equal(state.itemsReads,3);
    page.aboutToDisappear();
  });

  await test('Avatar: actor change, locale replacement and detach invalidate pending story reads',async()=>{
    const {page,state}=harness('Avatar');
    state.items=state.items.map(a=>({...a,textsDeferred:true,fetters:[],stories:[]}));
    page.isWide=true;page.aboutToAppear();await flush();
    const deferredStories=()=>{
      const request=deferred();state.itemsGates.push(request);page.toggleTexts(true);return request;
    };
    const rows=prefix=>state.items.map(a=>({...a,textsDeferred:false,stories:[{t:prefix,c:prefix+a.id}]}));
    const archive=deferredStories();page.select(state.items[0]);
    const pending=deferredStories();archive.resolve(rows('old-actor'));await flush();
    assert.equal(page.readingTexts,true);assert.equal(page.deferredTexts,true);
    state.locale='en';page.localeVersion=2;
    const compact=deferred(),active=deferred();state.itemsGates.push(compact,active);
    const changing=page.load(true);compact.resolve(state.items);await changing;await flush();
    assert.equal(page.storiesOpen,true);assert.equal(page.readingTexts,true);
    pending.resolve(rows('old-language'));await flush();
    assert.equal(page.textSource(true).getItems().length,0);
    active.resolve(rows('active-language'));await flush();
    assert.equal(page.textSource(true).getData(0).t,'active-language');
    page.select(state.items[1]);
    const old=deferredStories();page.aboutToDisappear();
    old.resolve(rows('late'));await flush();
    assert.equal(page.storiesOpen,false);
    assert.equal(page.textSource(true).getItems().length,0);
  });

  await test('Weapon: secondary stat shows its actual property name and value separately',()=>{
    const {page,state}=harness('Weapon');page.current={...state.items[0],secondaryProperty:22};page.curSecondary='暴击伤害 88.2%';
    assert.equal(page.secondaryLabel(),'暴击伤害');assert.equal(page.secondaryValue(),'88.2%');
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
