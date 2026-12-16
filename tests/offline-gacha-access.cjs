// Production page methods, view-model, UIGF service and models; only platform/network/repository boundaries are doubles.
// No account, network, native ArkUI/SQLite or SDK execution. Offline access does not certify old UIGF transaction semantics.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const pageSource = fs.readFileSync(path.join(root, 'pages/GachaLogPage.ets'), 'utf8');
const wishLabels = new Map();
function wishText(locale, resource, args) {
  if(!wishLabels.has(locale)){
    const table=JSON.parse(fs.readFileSync(path.join(root,'../resources',locale,'element/gacha_summary_strings.json'),'utf8'));
    wishLabels.set(locale,new Map(table.string.map(row=>[row.name,row.value])));
  }
  const pattern=wishLabels.get(locale).get(resource.split('.').at(-1));assert.ok(pattern,resource);
  let index=0;
  const result=pattern.replace(/%[sd]/g,()=>String(args[index++]));
  assert.equal(index,args.length,resource);return result;
}
const A = '100000001', B = '700000002', C = '600000003';
const deferred = () => { let resolve, reject; const promise = new Promise((a,b) => { resolve=a;reject=b; });return { promise,resolve,reject }; };
const flush = async () => { for(let index=0;index<200;index++)await Promise.resolve(); };
test('a recycled settings row binds the new UID, count, busy state and deletion callback together',()=>{
  const source=fs.readFileSync(path.join(root,'components/GachaArchiveSettingRow.ets'),'utf8');
  const start=source.indexOf('export struct GachaArchiveSettingRow');
  const code=source.slice(start,source.indexOf('  build() {',start)).replace('export struct','export class')+'}';
  const compiled=ts.transpileModule(code,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,
    experimentalDecorators:true},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const exports={},actions=[];
  vm.runInNewContext(compiled.outputText,{exports,Prop(){},StorageProp:()=>()=>{},GachaArchiveRowInfo:class{}});
  const cell=new exports.GachaArchiveSettingRow();
  cell.aboutToReuse({archive:{uid:A,count:1},blocked:false,removeArchive:row=>actions.push([1,row.uid])});
  cell.requestRemoval();
  cell.aboutToReuse({archive:{uid:B,count:42},blocked:true,removeArchive:row=>actions.push([2,row.uid])});
  cell.requestRemoval();cell.blocked=false;cell.requestRemoval();
  assert.equal(cell.archive.count,42);
  assert.deepEqual(actions,[[1,A],[2,B]]);
  assert.ok(source.includes('this.archive.uid')&&source.includes('this.archive.count'));
});
test('settings ignores duplicate, cancelled, hidden and superseded deletion confirmations',async()=>{
  const source=fs.readFileSync(path.join(root,'pages/SettingPage.ets'),'utf8');
  const methods=source.slice(source.indexOf('  async loadGachaRows('),source.indexOf('  toast(msg: ResourceStr)'));
  const hide=source.match(/  onPageHide\(\): void \{[^}]*\}/)[0];
  const compiled=ts.transpileModule(`class Page { ${methods} ${hide} } result = Page;`,
    {reportDiagnostics:true,compilerOptions:{target:ts.ScriptTarget.ES2022}});
  assert.equal(compiled.diagnostics.length,0);
  const dialogs=[],writes=[],rows=[{id:1,uid:A,count:3}];
  let reads=0, hold;
  const service={listRows:async()=>{reads++;return hold?.promise??rows.slice();},deleteReviewed:(targets,all)=>writes.push([targets[0].uid,all])};
  const scope={result:undefined,UiSurface:{dialogMaterial(){}},$r:key=>key,GachaArchiveManageService:{getInstance:()=>service}};
  vm.runInNewContext(compiled.outputText,scope);
  const page=Object.assign(new scope.result(),{dataViewActive:true,backgroundControlsActive:true,gachaRead:0,gachaReview:0,
    gachaSource:{notifyDataReload(items){this.items=items;},getItems(){return this.items;}},
    toast(){}, getUIContext:()=>({getPromptAction:()=>({showDialog(){const gate=deferred();dialogs.push(gate);return gate.promise;}})})});
  assert.doesNotMatch(source.slice(source.indexOf('  aboutToAppear()'),source.indexOf('  private loadPreferences(')), /this\.loadGachaRows\(/);
  assert.match(source,/LazyForEach\(this\.gachaSource/);
  page.gachaVisibility(false);page.invalidateGachaRows();await flush();assert.equal(reads,0);
  page.gachaVisibility(true);page.gachaVisibility(true);await flush();assert.equal(reads,1);
  assert.deepEqual(page.gachaSource.items,rows);
  page.gachaVisibility(false);page.gachaVisibility(true);await flush();assert.equal(reads,1);
  const previous=hold=deferred();
  page.invalidateGachaRows();assert.equal(reads,2);assert.equal(page.gachaReading,true);
  page.gachaVisibility(false);page.invalidateGachaRows();
  previous.resolve([{id:9,uid:B}]);hold=undefined;await flush();assert.equal(page.gachaLoaded,false);
  page.gachaVisibility(true);await flush();assert.equal(reads,3);
  assert.deepEqual(page.gachaSource.items,rows);
  await page.confirmGachaRemoval({id:1,uid:A,count:9});assert.equal(dialogs.length,0);
  const cancelled=page.confirmGachaRemoval();
  await page.confirmGachaRemoval();assert.equal(dialogs.length,1);
  dialogs[0].resolve({index:0});await cancelled;
  const hidden=page.confirmGachaRemoval(rows[0]);page.onPageHide();page.backgroundControlsActive=true;
  dialogs[1].resolve({index:1});await hidden;
  const stale=page.confirmGachaRemoval();await page.loadGachaRows();
  dialogs[2].resolve({index:1});await stale;
  assert.equal(writes.length,0);
  const valid=page.confirmGachaRemoval(rows[0]);dialogs[3].resolve({index:1});await valid;
  assert.deepEqual(writes,[[A,false]]);
  const old=rows[0];
  rows[0]={...old,restoreVersion:2};
  page.invalidateGachaRows();await flush();
  await page.confirmGachaRemoval(old);assert.equal(dialogs.length,4);
  const fresh=page.confirmGachaRemoval(rows[0]);dialogs[4].resolve({index:1});await fresh;
  assert.deepEqual(writes,[[A,false],[A,false]]);
  assert.ok(source.includes("@StorageProp('restoredPreferencesVersion') @Watch('invalidateGachaRows')"));
  assert.ok(source.includes('gr_${row.restoreVersion}_${row.id}'));
});
const plain = value => JSON.parse(JSON.stringify(value));
function method(name) {
  const expression = new RegExp('^  (?:private )?(?:static )?(?:async )?' + name + '\\([^\\n]*\\)(?:: [^{\\n]+)? \\{', 'm');
  const found = expression.exec(pageSource); assert.ok(found, name);
  const first = pageSource.indexOf('{',found.index); let depth=0, quote='', comment='';
  for(let i=first;i<pageSource.length;i++) {
    const c=pageSource[i], next=pageSource[i+1];
    if(comment==='line'){if(c==='\n')comment='';continue;}
    if(comment==='block'){if(c==='*'&&next==='/'){comment='';i++;}continue;}
    if(quote){if(c==='\\')i++;else if(c===quote)quote='';continue;}
    if(c==='/'&&next==='/'){comment='line';i++;continue;}
    if(c==='/'&&next==='*'){comment='block';i++;continue;}
    if(c==='\''||c==='"'||c==='`'){quote=c;continue;}
    if(c==='{')depth++;
    if(c==='}'&&--depth===0)return pageSource.slice(found.index,i+1);
  }
  throw Error('Unbalanced method '+name);
}
function harness(initial=[{id:1,uid:A,isSelected:false},{id:2,uid:B,isSelected:true}]) {
  const state={parseCalls:0,importCalls:0,archives:initial.map(row=>({...row})),rows:[],created:[],selected:[],deleted:[],refreshCalls:[],urlCalls:[],changes:[],cancelled:0,
    reads:0,detailReads:[],opens:0,closes:0,writes:[],writeLengths:[],allocations:[],statCalls:0,closeError:false,statSize:undefined,afterSize:undefined,shortRead:false,shortWrite:false,pickerCalls:0,text:'',nextArchives:undefined,nextArchiveItems:undefined,nextItems:undefined,nextSelect:undefined,nextRefresh:undefined,nextUrl:undefined,nextPicker:undefined,nextHistory:undefined};
  const sdk=require('./helpers/uigf-sdk-double.cjs')(state);
  state.historyReads=[];
  state.cancelledArchiveReads=0;
  const modules=new Map();
  const repo={
    async getAllArchives(){state.reads++;if(state.nextArchives){const gate=state.nextArchives;state.nextArchives=undefined;return gate.promise;}return state.archives.map(row=>({...row}));},
    async selectArchive(id){state.selected.push(id);if(state.nextSelect){const gate=state.nextSelect;state.nextSelect=undefined;await gate.promise;}state.archives.forEach(row=>row.isSelected=row.id===id);},
    async getOrCreateArchive(uid){assert.match(uid,/^[1-9][0-9]{8,9}$/);state.created.push(uid);let row=state.archives.find(value=>value.uid===uid);if(!row){row={id:state.archives.length+1,uid,isSelected:false};state.archives.push(row);}return {...row};},
    async getItems(id,pool){state.detailReads.push(['history',id,pool]);if(state.nextItems){const gate=state.nextItems;state.nextItems=undefined;return gate.promise;}return state.rows.filter(row=>row.archiveId===id && row.gachaType===pool);},
    async getItemsByType(id,pool){state.detailReads.push(['pool',id,pool]);return state.rows.filter(row=>row.archiveId===id && row.gachaType===pool);},
    async getItemsByArchive(id,check){
      state.detailReads.push(['archive',id]);
      const gate=state.nextArchiveItems;state.nextArchiveItems=undefined;
      const rows=gate?await gate.promise:state.rows.filter(row=>row.archiveId===id);
      try{check?.();}catch(error){state.cancelledArchiveReads++;throw error;}
      return rows;
    },
    async getAllGachaIds(id){return state.rows.filter(row=>row.archiveId===id).map(row=>row.gachaId);},
    async insertItems(items){state.rows.push(...items);return items.length;},
    async verifyExport(rows,check){
      check();
      if(rows.some(row=>!state.archives.some(a=>a.id===row.id&&a.uid===row.uid)))throw Error('祈愿归档已变更，请重新确认');
    },
    async reviewImports(pending,check){
      check();
      const { GachaImportImpact }=load('model/GachaArchive');
      const result=new Map();
      for(const [uid,entries] of pending){
        const group=state.archives.find(a=>a.uid===uid);
        const review=new GachaImportImpact(uid,group?.id??0,entries.length);
        review.earlier=entries.length;result.set(uid,review);
      }
      return result;
    },
    async importArchives(pending){state.importCalls++;let inserted=0;for(const [uid,items] of pending){const archive=await this.getOrCreateArchive(uid);const key=item=>`${[1000,2000].includes(item.gachaType)?'b':'s'}:${item.gachaId}`;const known=new Set((await this.getItemsByArchive(archive.id)).map(key));for(const item of items){const value=key(item);if(known.has(value))continue;known.add(value);state.rows.push(Object.assign(Object.create(Object.getPrototypeOf(item)),item,{archiveId:archive.id}));inserted++;}}return inserted;},
    async deleteArchive(id){state.deleted.push(id);state.archives=state.archives.filter(row=>row.id!==id);state.rows=state.rows.filter(row=>row.archiveId!==id);}
  };
  const network={
    cancelRefresh(control){control.cancelled=true;state.cancelled++;},
    async refreshByStoken(uid,progress,full,onlyTypes,control){state.refreshCalls.push({uid,progress,full,onlyTypes,control});if(state.nextRefresh){const gate=state.nextRefresh;state.nextRefresh=undefined;return gate.promise;}return {ok:true,uid,message:'refreshed',fetchedCount:0};},
    async importByUrl(url,uid,progress,full,onlyTypes,control){state.urlCalls.push({url,uid,progress,full,onlyTypes,control});if(state.nextUrl){const gate=state.nextUrl;state.nextUrl=undefined;return gate.promise;}return {ok:true,uid:C,message:'imported',fetchedCount:0};}
  };
  const globals={...sdk.globals,Error,Date,$r:(resource,...args)=>resource==='app.string.uigf_export_failed'?'导出失败 · '+args[0]:
      /^app\.string\.wish_(?:import_error|stat_|delete_)/.test(resource)?wishText(state.wishLocale??'zh_Hans',resource,args):resource,JSON:{parse:(...args)=>{state.parseCalls++;return JSON.parse(...args);},stringify:JSON.stringify},AppStorage:{setOrCreate:(key,value)=>state.changes.push([key,value])},Observed:value=>value};
  const metadata={ensureIconMaps:async()=>{},ensureBeyondItemMaps:async()=>{},getGachaEvents:async()=>[],getAvatars:async()=>[],getWeapons:async()=>[]};
  const preferences={KEY_GACHA_UNOBTAINED:'gacha.unobtained_visible',KEY_GACHA_EMPTY_HISTORY:'gacha.empty_history_visible',getBool:(_key,fallback)=>fallback};
  function load(name){
    if(modules.has(name))return modules.get(name);
    const compiled=ts.transpileModule(fs.readFileSync(path.join(root,name+'.ets'),'utf8').replace(/^@Concurrent\s*$/gm,''),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
    assert.equal(compiled.diagnostics.length,0,name);
    const module={exports:{}};
    vm.runInNewContext(`(function(require,module,exports){${compiled.outputText}\n})`,globals,{filename:name+'.ets'})(id=>{
      if(id==='@kit.ArkTS')return sdk.arkTS;
      if(id==='@kit.CoreFileKit')return sdk.files;
      if(id.endsWith('/GachaRepo'))return {GachaRepo:repo};
      if(id.endsWith('/GachaLogService'))return {GachaLogService:{getInstance:()=>network},RefreshResult:class{}};
      if(id.endsWith('/WikiMetaService'))return {WikiMetaService:metadata};
      // Synthetic item IDs in these UI fixtures have deliberately arbitrary ranks.
      if(id.endsWith('/WishRankService'))return {WishRankService:{read:async()=>undefined}};
      if(id.endsWith('/GameDataService'))return {GameDataService:{getInstance:()=>({remoteVersion:()=>''})}};
      if(id.endsWith('/LocalizedGameDataService'))return {LocalizedGameDataService:{names:async()=>new Map()}};
      if(id.endsWith('/PreferencesStore'))return {PreferencesStore:preferences};
      if(id.endsWith('/Logger'))return {Logger:{info(){},warn(){}}};
      if(id.endsWith('/Constants'))return {AppConstants:{APP_VERSION:'offline-host'}};
      assert.ok(id.startsWith('.'),id);
      return load(path.posix.normalize(path.posix.join(path.posix.dirname(name),id)));
    },module,module.exports);
    modules.set(name,module.exports);return module.exports;
  }
  const {GachaLogViewModel:Model}=load('viewmodel/GachaLogViewModel');
  const {UigfService}=load('service/UigfService');
  const {GachaType}=load('model/GachaType');
  const {GachaPoolRules}=load('model/GachaPoolRules');
  const {FiveStarDetail}=load('model/GachaStatistics');
  const {GachaStatisticsService}=load('service/GachaStatisticsService');
  const model=new Model();
  const names=['aboutToAppear','aboutToDisappear','onLoginStateChanged','onUidChanged','resetLocalView','invalidatePoolSelection','reloadData','archiveOptions','currentArchiveIndex','chooseLocalArchive','removeLocalArchive','refreshAccount','retryPool','submitUrlImport','uigfImport','uigfExport','confirmUigfImport','prepareUigfExport','changeUigfSelection','loadHistoryWishes'];
  names.push('onRouteVisibility','failArchiveRead','displayVisible','onLocaleChanged','resumeLocale','loadDisplayMetadata','publishArchive',
    'itemType','cleanName','displayItemName','itemIcon','displayItemType','chooseExportVersion');
  names.push('retireRefresh','onRefreshOwnerChanged','runRefresh','finishRefresh','refreshAction','dismissRefresh','syncProgress',
    'showRefreshResult','dismissRefreshResult');
  names.push('archiveControlOwner','archiveSelection');
  names.push('closeUrlInput','editUrl','importFromClipboard');
  names.push('onRestored','onArchiveDataChanged','onDisplaySettingsChanged','onArchiveRequested','onTransferPanelChanged','cancelUigfReview','dismissUigfSheet');
  names.push('toggleBeyondMode','selectPool','syncHistorySource');
  names.push('statShowUnitOf','statValueOf','statMiniTextOf','cardOfType','guaranteeDescOf','guaranteeOf','sinceOf');
  names.push('summaryColumns','summaryHeight','cellData','isPoolListView','syncPoolCards','cardKey','averageText','countText','pullColor','poolHasUp');
  names.push('showsCombined','visibleSummaryItems','summaryPullCount','summaryThreshold','summaryItemKey','showsRatio','setRatio','archiveActions',
    'onPoolAreaChange','widePoolCardWidth');
  const dataClasses=['GachaItemIcon','PoolCardData'].map(name=>{
    const start=pageSource.indexOf(`class ${name}`);
    return pageSource.slice(start,pageSource.indexOf('\n}',start)+2);
  });
  const breakpoints=pageSource.match(/^const (?:POOL_SINGLE_COLUMN_VP|POOL_MIN_CARD_WIDTH|POOL_COMPACT_CARD_WIDTH|POOL_CARD_GAP|POOL_VIEW_INSET): number = \d+;$/gm);
  const compiled=ts.transpileModule(`${breakpoints.join('\n')}\n${dataClasses.join('\n')}\nclass GachaLogPage {\n${names.map(method).join('\n')}\n}\nexport { GachaLogPage as Page };`,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0,'page methods');
  const pageModule={exports:{}};
  const {LazyProjection}=load('components/SimpleDataSource');
  const cellSource=fs.readFileSync(path.join(root,'components/GachaSummaryCell.ets'),'utf8');
  const start=cellSource.indexOf('export class GachaSummaryCellData');
  const cellCode=ts.transpileModule(cellSource.slice(start,cellSource.indexOf('@Reusable',start)),{
    compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS}}).outputText;
  const exports={};vm.runInNewContext(cellCode,{exports});
  const {GachaSummaryCellData}=exports;
  const {WishPreviewItem,WishRefreshFrame}=load('model/RefreshProgress');
  state.dismissals=[];
  const UIGF_EXPORT_OPTIONS=load('service/UigfCodec').UigfCodec.VERSIONS.slice().reverse().map(value=>({value}));
  vm.runInNewContext(`(function(module,exports){${compiled.outputText}\n})`,{...globals,
    PasteButtonOnClickResult:{SUCCESS:0,TEMPORARY_AUTHORIZATION_FAILED:1},
    pasteboard:{getSystemPasteboard:()=>({getData:async()=>{
      state.clipReads=(state.clipReads??0)+1;
      if(state.clipGate)await state.clipGate.promise;
      if(state.clipError)throw Error('clipboard contains private information');
      return {getPrimaryText:()=>state.clipboard};
    }})},
    WishPreviewItem,WishRefreshFrame,
    setTimeout(fn,ms){if(ms===850){state.dismissals.push(fn);return 900000+state.dismissals.length;}return globals.setTimeout(fn,ms);},
    clearTimeout(id){if(typeof id==='number' && id>=900000)return;globals.clearTimeout(id);},
    LazyProjection,GachaSummaryCellData,UigfService,UIGF_EXPORT_OPTIONS,GachaType,GachaPoolRules,FiveStarDetail,WikiMetaService:metadata,PreferencesStore:preferences,UiSurface:{dialogMaterial:()=>undefined},
    Logger:{warn(){},info(){}},GACHA_TAG:'host',UIGF_MAX_BYTES:32*1024*1024,ArrayBuffer:class extends ArrayBuffer{constructor(size){state.allocations.push(size);super(size);}},GachaHistoryService:{getInstance:()=>({
      buildHistory:async(id,empty,snapshot,current)=>{
        state.historyReads.push([id,snapshot?.allItems?.length]);
        if(state.realHistory){
          const service=load('service/GachaHistoryService').GachaHistoryService.getInstance();
          state.historyPromise=service.buildHistory(id,empty,snapshot,current);
          return state.historyPromise;
        }
        return state.nextHistory ? state.nextHistory.promise : [];
      }
    })},
    picker:{DocumentSelectOptions:class{},DocumentSaveOptions:class{},DocumentViewPicker:class{
      async select(options){state.folderHint=options.defaultFilePathUri;state.pickerCalls++;return state.nextPicker ? state.nextPicker.promise : ['/fixture.json'];}
      async save(){state.pickerCalls++;return state.nextPicker ? state.nextPicker.promise : ['/export.json'];}
    }},
    ExchangeDestination:{enabled:()=>state.chooseFolder===true,initialFolder:async()=>state.folderGate.promise,save:async(format,document,current)=>{assert.equal(format,'UIGF');assert.ok(current());return false;}},
    JsonDocument:require('./helpers/json-document.cjs')({
      OpenMode:{READ_WRITE:2}, async open(){state.opens++;return {fd:1};},
      async stat(){return {size:state.exportBytes};},async truncate(){state.exportBytes=0;},async fsync(){},
      async close(){state.closes++;if(state.closeError)throw Error('close failed');},
      async write(fd,bytes){assert.ok(bytes instanceof ArrayBuffer);state.writeLengths.push(bytes.byteLength);
        state.exportBytes+=bytes.byteLength;state.writes.push(Buffer.from(bytes).toString('utf8'));
        return state.shortWrite?bytes.byteLength-1:bytes.byteLength;},
    },state.allocations)
  })(pageModule,pageModule.exports);
  function page(){const target=new pageModule.exports.Page(),toasts=[];Object.assign(target,{pageActive:true,pageEpoch:1,dataVersion:0,historyGeneration:0,historyLoading:false,historyLoadedFor:-1,
    routeVisible:true,foreground:true,initialReadPending:false,archiveLoading:false,localePending:false,metadataRunning:false,
    allowHistoryBanner:true,loadFailed:false,historyError:'',
    vm:model,isLoggedIn:false,currentUid:A,requestedArchiveUid:'',onArchiveOpened(){},pivotIndex:0,initialized:false,showImportPreview:false,showExportOptions:false,urlInput:'',showUrlInput:false,urlRead:0,readingUrl:false,
    historyWishes:[],poolCards:[],poolViewList:[],avatarRows:{update(){}},weaponRows:{update(){}},historySource:{notifyDataReload(){}},
    poolSelectionRequest:0,poolItemsLoading:false,poolItemsFailed:false,
    metadataSequence:0,localeVersion:0,appliedLocaleVersion:0,bannerPreloads:0,beyondMode:false,areaWidth:0,areaHeight:0,showCombinedAvatarPulls:false,ratioPools:[],
    refreshTicket:0,refreshTimer:-1,refreshLocale:-1,progressFrame:new WishRefreshFrame(),refreshVisible:false,
    toast:message=>toasts.push(message),loadPoolViewModes(){},syncs:0,syncAll(){this.syncs++;},
    preloadHistoryBanners(){this.bannerPreloads++;}});return {target,toasts};}
  return {state,repo,metadata,model,Model,page,GachaPoolRules,GachaStatisticsService};
}
function pulls(ranks,pool){
  return ranks.map((rankType,index)=>({archiveId:2,gachaType:pool,gachaId:String(index+1),
    itemId:index===2?10000023:10000022,name:`Pull ${index+1}`,itemType:'',time:'2026-10-05 10:00:00',rankType}));
}
const uigfFile=uid=>JSON.stringify({info:{version:'v4.2'},hk4e:[{uid,timezone:8,list:[{id:'1844674407370955161',gacha_type:400,uigf_gacha_type:301,item_id:10000001,rank_type:5,time:'2026-10-05 10:00:00',name:'试验🔥',item_type:'角色',count:1}]}]});
function strictModelTypes() {
  // In-memory TypeScript host: validates the production VM/model graph, not HarmonyOS SDK declarations.
  const virtualRoot='/offline-gacha-types',files=new Map();
  const put=(name,text)=>files.set(virtualRoot+'/'+name+'.ts',text);
  for(const name of ['viewmodel/GachaLogViewModel','service/GachaCollectionService','service/GachaStatisticsService','service/GachaEventIndex','model/GachaArchive','model/GachaItem','model/GachaType','model/GachaPoolRules','model/GachaStatistics','model/RefreshProgress','model/UigfImportPreparation','model/InterchangeJson','model/UigfError'])put(name,fs.readFileSync(path.join(root,name+'.ets'),'utf8'));
  put('service/GachaItemIdentityService',`import {GachaItem} from '../model/GachaItem';export class GachaItemIdentityService{
    static displayType(item:GachaItem):string{return item.itemType;}
    static async forDisplay(items:GachaItem[]):Promise<GachaItem[]>{return items;}}`);
  put('common/Logger',`export class Logger{static info(tag:string,message:string):void{} static warn(tag:string,message:string):void{}}`);
  put('service/UigfService',`import {GachaArchive,GachaExportProgress,GachaImportImpact,GachaImportProgress} from '../model/GachaArchive';import {UigfImportPreparation} from '../model/UigfImportPreparation';export class UigfImportResult{reviewChanged=false;ok=false;uid='';message='';inserted=0;archiveCount=0;}
    export class UigfService{static getInstance():UigfService{return new UigfService();}static timezoneOfUid(uid:string):number{return 8;}static normalizeTime(value:string,from:number,to:number):string{return value;}
      async buildExportJson(uids:string[],version:string,reviewed:GachaArchive[],current:()=>boolean,progress:(status:GachaExportProgress)=>void):Promise<string>{return '';}
      prepareImport(text:string):UigfImportPreparation{return new UigfImportPreparation('v4.2',new Map());}async reviewImport(prepared:UigfImportPreparation,check:()=>void):Promise<Map<string,GachaImportImpact>>{return new Map();}async importPrepared(prepared:UigfImportPreparation,selected?:string[],checkCurrent?:()=>void,fillGaps?:boolean,reviews?:Map<string,GachaImportImpact>,progress?:(status:GachaImportProgress)=>void):Promise<UigfImportResult>{return new UigfImportResult();}}`);
  put('service/UigfImportJob',`import {UigfImportPreparation} from '../model/UigfImportPreparation';export class UigfImportJob{cancel():void{}async prepare(source:string,isFile:boolean,checkCurrent:()=>void):Promise<UigfImportPreparation>{throw Error();}}`);
  put('service/WikiMetaService',`export class GachaEventMeta{type=0;from=0;to=0;upOrange:number[]=[];upPurple:number[]=[];}
    export class WikiAvatarMeta{id=0;name='';canonicalName='';icon='';quality=0;vision='';}export class WikiWeaponMeta{id=0;name='';canonicalName='';icon='';rankLevel=0;weaponType=0;}
    export class WikiMetaService{static async getGachaEvents():Promise<GachaEventMeta[]>{return [];}static async getAvatars(withTexts?:boolean):Promise<WikiAvatarMeta[]>{return [];}static async getWeapons():Promise<WikiWeaponMeta[]>{return [];}}`);
  put('data/prefs/PreferencesStore',`export class PreferencesStore{static KEY_GACHA_UNOBTAINED='gacha.unobtained_visible';static getBool(key:string,fallback:boolean):boolean{return fallback;}}`);
  put('service/GachaLogService',`import {RefreshControl, RefreshProgress} from '../model/RefreshProgress';export class RefreshResult{ok=false;uid='';message='';fetchedCount=0;}
    export class GachaLogService{static getInstance():GachaLogService{return new GachaLogService();}cancelRefresh(control:RefreshControl):void{control.cancelled=true;}
      async refreshByStoken(uid:string,progress:(value:RefreshProgress)=>void,full:boolean,onlyTypes?:number[],control?:RefreshControl):Promise<RefreshResult>{return new RefreshResult();}
      async importByUrl(url:string,uid:string,progress:(value:RefreshProgress)=>void,full:boolean,onlyTypes?:number[],control?:RefreshControl):Promise<RefreshResult>{return new RefreshResult();}}`);
  put('data/repo/GachaRepo',`import {GachaArchive} from '../../model/GachaArchive';import {GachaItem} from '../../model/GachaItem';export class GachaRepo{
    static async getAllArchives():Promise<GachaArchive[]>{return [];}static async selectArchive(id:number,uid:string,version?:number):Promise<void>{}
    static requireVersion(expected?:number):number{return expected??0;}
    static async getItems(id:number,pool:number,limit:number,offset:number,owner?:GachaArchive,check?:()=>void):Promise<GachaItem[]>{return [];}
    static async getItemsByType(id:number,pool:number):Promise<GachaItem[]>{return [];}static async getItemsByArchive(id:number,check?:()=>void,stamp?:GachaArchive,uid?:string,version?:number):Promise<GachaItem[]>{return [];}static async deleteArchive(id:number,uid:string,version?:number):Promise<void>{}}`);
  put('globals',`declare function Observed(target:Function):void;declare namespace AppStorage{function setOrCreate<T>(key:string,value:T):void;}`);
  const options={strict:true,noEmit:true,target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,experimentalDecorators:true,skipLibCheck:true};
  const host=ts.createCompilerHost(options),base={fileExists:host.fileExists,readFile:host.readFile,getSourceFile:host.getSourceFile,directoryExists:host.directoryExists};
  host.fileExists=file=>files.has(file)||base.fileExists(file);
  host.readFile=file=>files.get(file)??base.readFile(file);
  host.getSourceFile=(file,version,...rest)=>files.has(file)?ts.createSourceFile(file,files.get(file),version,true):base.getSourceFile(file,version,...rest);
  host.directoryExists=directory=>[...files.keys()].some(file=>file.startsWith(directory+'/'))||base.directoryExists(directory);
  const diagnostics=ts.getPreEmitDiagnostics(ts.createProgram([...files.keys()],options,host));
  assert.equal(diagnostics.length,0,diagnostics.map(value=>ts.flattenDiagnosticMessageText(value.messageText,'\n')).join('\n'));
}
(async()=>{
  await test('offline load honors persisted selection, reports its UID, and never creates an archive',async()=>{
    const {state,model}=harness();await model.load('');assert.equal(model.currentArchiveId,2);assert.equal(model.currentUid,B);assert.equal(model.stats.uid,B);assert.equal(model.gameAccountUid,'');assert.equal(model.loaded,true);assert.equal(state.created.length,0);
    await model.load(A);assert.equal(model.currentUid,B);assert.equal(model.gameAccountUid,A);
    await model.load('');assert.equal(model.currentUid,B);assert.equal(model.gameAccountUid,'');assert.equal(state.created.length,0);
  });
  await test('a restored archive follows the viewed UID, never a recycled local row number', async () => {
    const { state, model, page } = harness();
    const { target } = page();
    state.rows = pulls([3, 5], 301);
    await model.load('');
    assert.equal(model.currentUid, B);
    const stale = model.historySnapshot;
    state.archives = [
      { id: 2, uid: C, isSelected: false },
      { id: 5, uid: A, isSelected: true },
      { id: 7, uid: B, isSelected: false },
    ];
    state.rows = [
      ...pulls([3], 301).map(item => ({ ...item, name: 'C' })),
      ...pulls([4, 5, 3], 301).map(item => ({ ...item, archiveId: 7, name: 'B' })),
    ];
    await model.load('');
    assert.equal(target.currentArchiveIndex(), 2);
    assert.deepEqual([model.currentArchiveId, model.currentUid, model.stats.uid, model.stats.totalPulls], [7, B, B, 3]);
    assert.deepEqual(plain(model.items.map(item => item.name)), ['B', 'B', 'B']);
    await model.load('', C);
    assert.equal(target.currentArchiveIndex(), 0, 'an explicit Home request still wins');
    assert.deepEqual([model.currentArchiveId, model.stats.uid, model.stats.totalPulls], [2, C, 1]);
    model.historySnapshot = stale;
    state.detailReads = [];
    await model.selectPool(301);
    assert.deepEqual(state.detailReads, [['history', 2, 301]], 'old history for row 2 belonged to another UID');
    assert.deepEqual(plain(model.items.map(item => item.name)), ['C']);
    state.archives = [{ id: 2, uid: B, isSelected: false }, { id: 5, uid: A, isSelected: true }];
    await model.load('');
    assert.equal(model.currentUid, A, 'when the viewed UID disappears the persisted selection is used');
    assert.equal(target.currentArchiveIndex(), 1);
    assert.deepEqual(state.selected, []); assert.deepEqual(state.created, []);
  });

  await test('Beyond switches immediately without reading hidden history, and a failed pool read retries in place', async () => {
    const { state, model, page } = harness();
    const { target, toasts } = page();
    state.rows = [...pulls([3, 5], 301), ...pulls([4], 302), ...pulls([1, 3, 4], 1000), ...pulls([5], 20022)];
    await model.load('');
    const stats = model.stats;
    let visible = [];
    target.historySource.notifyDataReload = rows => { visible = Array.from(rows, item => item.gachaType); };
    target.syncPoolCards(); target.syncHistorySource();
    const cards = () => Array.from(target.poolCards, card => [card.gachaType, card.totalCount]);
    assert.deepEqual(cards(), [[301, 2], [302, 1]]);
    assert.deepEqual(visible, [301, 301]);
    // A large archive may have exhausted its shared detail budget. The per-pool totals remain complete.
    model.historySnapshot = undefined;
    state.detailReads = [];
    target.toggleBeyondMode();
    assert.deepEqual(cards(), [[1000, 3], [2000, 1]]);
    assert.equal(model.currentPoolType, 1000); assert.deepEqual(visible, []);
    await target.selectPool(301);
    assert.equal(model.currentPoolType, 1000, 'ignore a stale click from the previous layout');
    await target.selectPool(2000);
    assert.equal(target.poolCards[1].isCurrent, true);
    assert.deepEqual(state.detailReads, []);

    const failed = deferred();
    state.nextItems = failed;
    target.toggleBeyondMode();
    assert.deepEqual(cards(), [[301, 2], [302, 1]]);
    assert.equal(target.poolItemsLoading, true); assert.deepEqual(visible, []);
    failed.reject(Error('private database detail')); await flush();
    assert.equal(target.poolItemsLoading, false); assert.equal(target.poolItemsFailed, true);
    assert.deepEqual(cards(), [[301, 2], [302, 1]]); assert.deepEqual(visible, []);
    assert.deepEqual(toasts, []);
    await target.selectPool(model.currentPoolType);
    assert.equal(target.poolItemsFailed, false); assert.deepEqual(visible, [301, 301]);
    assert.deepEqual(state.detailReads, [['history', 2, 301], ['history', 2, 301]]);
    assert.equal(model.stats, stats);
    assert.match(method('recentSection'), /this\.poolItemsFailed[\s\S]*?common_error[\s\S]*?this\.selectPool\(this\.vm\.currentPoolType\)/);
  });

  await test('obsolete pool reads cannot replace cards, clear a newer loading state or show a stale error', async () => {
    const { state, model, page } = harness();
    const { target } = page();
    state.rows = [...pulls([5], 301), ...pulls([4], 302), ...pulls([4], 1000)];
    await model.load('');
    model.historySnapshot = undefined;
    const late = deferred(), latest = deferred();
    state.nextItems = late;
    const previous = target.selectPool(302);
    target.toggleBeyondMode();
    assert.equal(target.poolCards[0].gachaType, 1000);
    state.nextItems = latest;
    target.toggleBeyondMode();
    late.reject(Error('obsolete')); await previous;
    assert.equal(target.poolItemsLoading, true); assert.equal(target.poolItemsFailed, false);
    latest.resolve(pulls([5], 301)); await flush();
    assert.equal(target.poolItemsLoading, false); assert.equal(target.poolItemsFailed, false);
    assert.equal(model.items[0].gachaType, 301);
    const delayed = deferred();
    state.nextItems = delayed;
    const pending = target.selectPool(302);
    target.toggleBeyondMode();
    delayed.resolve(pulls([4], 302)); await pending;
    assert.equal(model.items.length, 0);
    assert.equal(target.poolCards[0].gachaType, 1000);
    assert.equal(target.poolItemsLoading, false); assert.equal(target.poolItemsFailed, false);
    const beforeLocale = deferred();
    state.nextItems = beforeLocale;
    target.toggleBeyondMode();
    assert.equal(target.poolItemsLoading, true);
    await target.loadDisplayMetadata(true);
    assert.equal(model.items[0].gachaType, 301);
    assert.equal(target.poolItemsLoading, false, 'the new statistics already delivered this pool');
    beforeLocale.reject(Error('prior locale')); await flush();
    assert.equal(target.poolItemsLoading, false); assert.equal(target.poolItemsFailed, false);
  });
  await test('empty and invalid existing archives remain read-only even with a valid logged-in UID',async()=>{
    const {state,model}=harness([{id:1,uid:'',isSelected:true},{id:2,uid:'invalid',isSelected:false}]);
    for(const uid of ['',A,'bad']){await model.load(uid);assert.equal(model.currentArchiveId,0);assert.equal(model.currentUid,'');assert.equal(model.archives.length,0);assert.equal(model.items.length,0);assert.equal(model.stats.archiveId,0);}
    assert.equal(state.created.length,0);
  });
  await test('explicit archive selection persists locally across fresh models without changing the network UID',async()=>{
    const {state,model,Model}=harness();await model.load(A);await model.selectArchive(1);assert.equal(model.currentUid,A);assert.equal(model.gameAccountUid,A);assert.deepEqual(state.selected,[1]);
    await model.selectArchive(2);assert.equal(model.currentUid,B);assert.equal(model.gameAccountUid,A);
    const restarted=new Model();await restarted.load('');assert.equal(restarted.currentUid,B);assert.equal(state.created.length,0);
    await assert.rejects(model.selectArchive(999),/不存在/);
  });
  await test('automatic refresh uses only authenticated account UID, never selected offline archive',async()=>{
    const {state,model}=harness();await model.load('');assert.equal(await model.refresh(),false);assert.equal(state.refreshCalls.length,0);
    await model.load(A);assert.equal(model.currentUid,B);assert.equal(await model.refresh(),true);assert.equal(state.refreshCalls[0].uid,A);assert.equal(model.currentUid,B);assert.equal(state.created.length,0);
  });
  await test('page refresh and link import select their current mode while a failed-pool retry stays single-pool',async()=>{
    const {state,model,page}=harness();
    await model.load(A);
    const {target}=page();
    target.isLoggedIn=true;
    for(const beyond of [false,true]){
      target.beyondMode=beyond;
      model.fullRefresh=beyond;
      await target.refreshAccount();
      model.fullRefresh=!beyond;
      assert.equal(target.resultWasFull,beyond);
      target.urlInput='https://fixture.invalid/?authkey=fixture';
      await target.submitUrlImport();
    }
    await target.retryPool(2000);
    assert.equal(target.resultWasFull,false);
    assert.deepEqual(plain(state.refreshCalls.map(call=>call.onlyTypes)),[[100,200,301,302,500],[1000,2000],[2000]]);
    assert.deepEqual(plain(state.urlCalls.map(call=>call.onlyTypes)),[[100,200,301,302,500],[1000,2000]]);
  });
  await test('modal progress replaces every page in order, projects repeated art once and never reveals a raw failure',async()=>{
    const {state,model,metadata,page}=harness();await model.load(A);
    const {target,toasts}=page();target.isLoggedIn=true;target.pivotIndex=3;
    const prior=target.poolCards=[{gachaType:301}],reads=state.reads;
    const fetched=deferred();state.nextRefresh=fetched;
    let lookups=0;
    Object.assign(metadata,{
      iconOfBeyondId:id=>id===250013?'beyond':'',
      iconOfAvatar:id=>{lookups++;return id===10000042?'avatar':'';},
      iconOfWeapon:id=>id===11401?'sword':'',
      displayNameOfItem:(_id,name)=>name
    });
    model.onProgressChanged=()=>target.syncProgress();
    const request=target.refreshAccount();
    assert.equal(target.refreshVisible,true);assert.equal(target.progressFrame.stage,'loading');
    const ticket=target.refreshTicket;
    const report=(pool,number,ids)=>{
      const frame=new model.progress.constructor();
      frame.running=true;frame.currentPoolType=pool;frame.pageNumber=number;
      frame.uid='hidden-role';frame.reportText='unfiltered server text';
      frame.recentItems=ids.map((itemId,index)=>({itemId,recordId:String(9007199254740993n+BigInt(index)),
        name:itemId===10000042?'Keqing':'Sword',itemType:itemId===10000042?'角色':'武器',rank:4,count:1}));
      state.refreshCalls[0].progress(frame);
    };
    report(301,1,[10000042,11401,11401]);
    const shown=target.progressFrame;
    assert.deepEqual(Array.from(shown.items,item=>item.icon),['avatar','sword','sword']);
    assert.equal(lookups,2,'a repeated weapon uses the same icon lookup');
    assert.equal(new Set(shown.items.map(item=>item.key)).size,3);
    assert.doesNotMatch(JSON.stringify(shown),/hidden-role|unfiltered/);
    target.syncProgress();assert.equal(target.progressFrame,shown);
    const corrected=new model.progress.constructor();
    Object.assign(corrected,model.progress,{recentItems:model.progress.recentItems.map((item,i)=>
      i===1?{...item,rank:5,count:2}:item)});
    state.refreshCalls[0].progress(corrected);
    assert.notEqual(target.progressFrame.items[1].key,shown.items[1].key,'a count or rank correction redraws that tile');
    assert.equal(target.progressFrame.items[0].key,shown.items[0].key);
    report(301,2,[11401,11401]);
    assert.equal(target.progressFrame.items.length,2);
    assert.notEqual(shown.items[1].key,target.progressFrame.items[1].key);
    report(302,0,[]);assert.equal(target.progressFrame.items.length,0);
    report(2000,1,[250013]);assert.equal(target.progressFrame.items[0].category,'BeyondItemIcon');
    report(302,1,[11401]);
    model.progress.error='raw private upstream body';
    model.progress.running=false;model.progress.fetchedCount=0;
    fetched.resolve({ok:false,uid:A,message:model.progress.error,fetchedCount:0});await request;
    assert.equal(state.reads,reads);assert.equal(target.poolCards,prior);
    assert.equal(target.progressFrame.stage,'failure');assert.equal(target.progressFrame.items.length,0);
    assert.equal(target.refreshVisible,true);
    assert.equal(target.showRefreshResult(),false);
    assert.doesNotMatch(JSON.stringify(target.progressFrame),/private|upstream|hidden-role/);
    assert.equal(toasts.length,0);
    state.nextRefresh=deferred();const next=state.nextRefresh;
    target.refreshAction('retry',ticket);
    assert.deepEqual(plain(state.refreshCalls[1].onlyTypes),[302]);
    target.refreshAction('cancel',ticket);assert.equal(state.cancelled,0);
    next.resolve({ok:true,uid:A,message:'done',fetchedCount:0});await flush();
    assert.equal(target.progressFrame.stage,'success');
    assert.equal(state.dismissals.length,1);
    const close=state.dismissals[0];
    state.nextRefresh=deferred();const latest=state.nextRefresh;
    const later=target.refreshAccount();close();
    assert.equal(target.progressFrame.stage,'loading');assert.equal(target.refreshVisible,true);
    const back=target.dismissRefresh(target.refreshTicket);
    back({dismiss(){throw Error('wait for cancellation');}});back({dismiss(){throw Error('duplicate');}});
    assert.equal(state.cancelled,1);assert.equal(target.progressFrame.stage,'stopping');
    assert.equal(state.refreshCalls[2].control.cancelled,true);
    latest.resolve({ok:false,uid:A,message:'cancelled',fetchedCount:0});await later;
    assert.equal(target.progressFrame.stage,'cancelled');
    state.dismissals.at(-1)();assert.equal(target.refreshVisible,false);
  });
  await test('a manual link failure only reopens input, and a stale modal cannot follow a new owner',async()=>{
    const {state,model,page}=harness();await model.load(A);
    const {target}=page();target.isLoggedIn=true;model.onProgressChanged=()=>target.syncProgress();
    target.showUrlInput=true;target.urlInput='fixture only';
    const gate=state.nextUrl=deferred(),run=target.submitUrlImport(),ticket=target.refreshTicket;
    assert.equal(target.urlInput,'');assert.equal(target.showUrlInput,false);
    gate.resolve({ok:false,uid:'',message:'fixture only',fetchedCount:0});await run;
    assert.equal(target.progressFrame.manual,true);
    target.refreshAction('retry',ticket);
    assert.equal(target.showUrlInput,true);assert.equal(target.urlInput,'');
    assert.equal(state.refreshCalls.length,0);
    const old=state.nextRefresh=deferred(),refresh=target.refreshAccount();
    const close=target.dismissRefresh(target.refreshTicket);
    target.onRefreshOwnerChanged();
    assert.equal(target.refreshVisible,false);assert.equal(state.cancelled,1);
    state.refreshCalls[0].progress({running:true,reportText:'retired'});
    old.resolve({ok:false,uid:A,message:'late',fetchedCount:0});await refresh;
    close({dismiss(){throw Error('unrelated overlay');}});
    assert.equal(target.refreshVisible,false);assert.equal(target.progressFrame.items.length,0);
  });
  await test('manual URL import has independent auth/response UID and cannot become the automatic-refresh account',async()=>{
    const {state,model}=harness();await model.load('');state.archives.push({id:3,uid:C,isSelected:false});
    assert.equal(await model.importByUrl('https://fixture.invalid/?authkey=fixture'),true);assert.equal(state.urlCalls[0].uid,'');assert.equal(model.currentUid,C);assert.equal(model.gameAccountUid,'');assert.equal(await model.refresh(),false);
    await model.load(A);assert.equal(model.currentUid,C);assert.equal(await model.refresh(),true);assert.equal(state.refreshCalls[0].uid,A);
  });
  await test('late loads and stale item/stat reads cannot overwrite a newer archive context',async()=>{
    const {state,model}=harness();const old=deferred();state.nextArchives=old;const pending=model.load(A);await model.load('');old.resolve([{id:9,uid:C,isSelected:true}]);await pending;
    assert.equal(model.currentUid,B);assert.equal(model.gameAccountUid,'');
    model.invalidateRequests();
    const items=deferred();state.nextItems=items;const late=model.reloadItems();assert.equal(state.nextItems,undefined);
    await model.selectArchive(1);items.resolve([{name:'stale'}]);await late;assert.equal(model.currentUid,A);assert.equal(model.items.length,0);
    const stats=deferred();state.nextArchiveItems=stats;
    const oldStats=model.reloadStats();await model.selectArchive(2);
    stats.resolve(pulls([3,4,5],301).map(item=>({...item,archiveId:1})));
    await oldStats;assert.equal(model.stats.uid,B);assert.equal(model.stats.totalPulls,0);assert.equal(model.items.length,0);
  });
  await test('a Home card opens its visible archive once, without selecting it in storage or changing credentials',async()=>{
    const {state,model,page}=harness();const {target,toasts}=page();
    const opened=[];
    target.onArchiveOpened=uid=>{opened.push(uid);target.requestedArchiveUid='';};
    target.isLoggedIn=true;target.currentUid=A;target.requestedArchiveUid=A;
    target.aboutToAppear();await flush();
    assert.equal(model.currentUid,A);assert.equal(model.gameAccountUid,A);
    target.beyondMode=true;target.pivotIndex=3;target.requestedArchiveUid=B;
    target.onArchiveRequested();await flush();
    assert.equal(model.currentUid,B);assert.equal(model.gameAccountUid,A);
    assert.equal(target.beyondMode,false);assert.equal(target.pivotIndex,0);
    assert.deepEqual(opened,[A,B]);assert.deepEqual(state.selected,[]);assert.deepEqual(state.created,[]);
    target.showImportPreview=true;target.requestedArchiveUid=A;
    target.onArchiveRequested();await flush();
    assert.equal(model.currentUid,B);assert.equal(target.showImportPreview,true);
    assert.equal(toasts.at(-1),'app.string.wish_archive_busy');
  });
  await test('refresh reloads one fresh archive snapshot and a late pool read cannot overwrite it',async()=>{
    const {state,model}=harness();
    state.rows=pulls([3],301).map(item=>({...item,archiveId:1}));
    await model.load(A,A);
    assert.deepEqual(state.detailReads,[['archive',1]]);
    const previousStats=model.stats;
    state.detailReads=[];
    await model.selectPool(302);
    assert.deepEqual(state.detailReads,[],'even an empty pool is cached');
    model.invalidateRequests();
    const poolRead=deferred();state.nextItems=poolRead;
    const oldSelection=model.selectPool(302);
    assert.equal(model.stats,previousStats);
    const refresh=deferred();state.nextRefresh=refresh;
    const pending=model.refresh();
    state.rows.push({...pulls([5],302)[0],archiveId:1,gachaId:'2',name:'新入库的武器'});
    refresh.resolve({ok:true,uid:A,message:'refreshed',fetchedCount:1});
    assert.equal(await pending,true);
    assert.deepEqual(state.detailReads,[['history',1,302],['archive',1]]);
    assert.equal(model.stats.totalPulls,2);
    assert.deepEqual(plain(model.items.map(item=>item.name)),['新入库的武器']);
    poolRead.resolve([{...state.rows[1],name:'延迟的旧查询'}]);
    await oldSelection;
    assert.deepEqual(plain(model.items.map(item=>item.name)),['新入库的武器']);
  });
  await test('invalidation requests cancellation, blocks a replacement network job, and ignores old progress/result',async()=>{
    const {state,model}=harness();await model.load(A);const gate=deferred();state.nextRefresh=gate;const pending=model.refresh();
    const owned={reportText:'old live progress'};state.refreshCalls[0].progress(owned);await model.load('');const before=model.progress;owned.reportText='mutated after cancellation';assert.notEqual(model.progress.reportText,owned.reportText);assert.equal(state.cancelled,1);assert.equal(model.isRefreshing,true);assert.equal(await model.refresh(),false);
    state.refreshCalls[0].progress({reportText:'stale progress'});assert.equal(model.progress,before);
    gate.resolve({ok:true,uid:A,message:'late',fetchedCount:1});assert.equal(await pending,false);assert.equal(model.currentUid,B);assert.notEqual(model.message,'late');assert.equal(model.isRefreshing,false);assert.equal(state.changes.length,1,'a real committed change still notifies other views');
  });
  await test('deletion chooses another local archive and never recreates the logged-in or empty UID',async()=>{
    const {state,model}=harness();await model.load(A);await model.deleteCurrentArchive();assert.equal(model.currentUid,A);await model.deleteCurrentArchive();assert.equal(model.currentUid,'');assert.equal(model.currentArchiveId,0);assert.equal(model.gameAccountUid,A);await model.load(A);assert.equal(state.created.length,0);assert.deepEqual(state.deleted,[2,1]);
  });
  await test('a pending wish picker and menu still belong to the archive list that opened them',async()=>{
    for(const change of ['reorder','remove','restore','same headers','active uid','mode','revision','busy','hide','leave']){
      const {state,model,page}=harness();await model.load('');
      const {target}=page();
      const pick=target.archiveSelection(),menu=target.archiveActions();
      let dialogs=0;
      target.getUIContext=()=>({getPromptAction:()=>({showDialog:async()=>{dialogs++;return {index:0};}})});
      const full=model.fullRefresh;
      if(change==='reorder')model.archives=model.archives.slice().reverse();
      if(change==='remove')model.archives=model.archives.slice(1);
      if(change==='restore')target.restoreVersion=1;
      if(change==='same headers')model.archives=model.archives.map(row=>({...row,restoreVersion:2}));
      if(change==='active uid')model.currentUid=C;
      if(change==='mode')target.beyondMode=true;
      if(change==='revision')target.dataVersion++;
      if(change==='busy')model.isTransferring=true;
      if(change==='hide')target.routeVisible=false;
      if(change==='leave')target.aboutToDisappear();
      pick(0,A);
      for(const item of menu) item.action();
      await flush();
      assert.deepEqual(state.selected,[],change);
      assert.equal(dialogs,0,change);assert.equal(state.pickerCalls,0,change);
      assert.equal(target.showUrlInput,false,change);assert.equal(target.showExportOptions,false,change);
      assert.equal(target.pivotIndex,0,change);assert.equal(model.fullRefresh,full,change);
    }
    assert.match(method('archivePicker'),/\.onSelect\(this\.archiveSelection\(\)\)/);
  });
  await test('native selection verifies both index and UID and ignores duplicate taps on the current row',async()=>{
    const {state,model,page}=harness();await model.load('');
    const {target}=page();
    const pick=target.archiveSelection(),menu=target.archiveActions();
    for(const index of [-1,0.5,2,NaN])pick(index,A);
    pick(0,B);pick(1,B);pick(0,undefined);
    assert.deepEqual(state.selected,[]);
    pick(0,A);pick(0,A);await flush();
    assert.deepEqual(state.selected,[1]);assert.equal(model.currentUid,A);
    const showExport=actions=>actions.find(item=>item.value==='app.string.uigf_export').action();
    showExport(menu);assert.equal(target.showExportOptions,false);
    showExport(target.archiveActions());assert.equal(target.showExportOptions,true);
    assert.deepEqual(plain(model.exportUids),[A,B]);
  });
  await test('changing the data or hiding the page while the native confirmation is open prevents deletion',async()=>{
    for(const change of ['revision','hide','restore']){
      const {state,model,page}=harness();await model.load('');
      const {target}=page(),gate=deferred();
      target.getUIContext=()=>({getPromptAction:()=>({showDialog:()=>gate.promise})});
      const pending=target.removeLocalArchive();
      if(change==='revision')target.dataVersion++;
      if(change==='restore')target.restoreVersion=2;
      if(change==='hide')target.routeVisible=false;
      gate.resolve({index:1});await pending;
      assert.deepEqual(state.deleted,[],change);
    }
  });
  await test('the page deletes only the archive named by its confirmation',async()=>{
    const {state,model,page}=harness();await model.load(A);const {target}=page();
    const gate=deferred();let choice=gate.promise;let lastTitle='';
    target.getUIContext=()=>({getPromptAction:()=>({showDialog:options=>{lastTitle=options.title;return choice;}})});
    const pending=target.removeLocalArchive();assert.match(lastTitle,new RegExp(B));
    assert.equal(lastTitle,'删除归档 '+B);
    await target.chooseLocalArchive(1);gate.resolve({index:1});await pending;
    assert.deepEqual(state.deleted,[]);
    state.wishLocale='en';
    choice=Promise.resolve({index:0});await target.removeLocalArchive();assert.deepEqual(state.deleted,[]);
    assert.equal(lastTitle,'Delete archive '+A);
    const replacement=deferred();choice=replacement.promise;
    const stale=target.removeLocalArchive();model.currentUid=C;
    replacement.resolve({index:1});await stale;assert.deepEqual(state.deleted,[]);
    model.currentUid=A;
    const sameHeader=deferred();choice=sameHeader.promise;
    model.archives.find(a=>a.id===1).restoreVersion=1;
    const previous=target.removeLocalArchive();
    model.archives=model.archives.map(a=>({...a,restoreVersion:2}));
    sameHeader.resolve({index:1});await previous;
    assert.deepEqual(state.deleted,[],'same UID and ID after restore still require a new review');
    choice=Promise.resolve({index:1});await target.removeLocalArchive();
    assert.deepEqual(state.deleted,[1]);assert.equal(model.currentUid,B);
  });
  await test('page logout/empty-UID watchers still load offline data and unmount fences late UI callbacks',async()=>{
    const {state,model,page}=harness();const {target,toasts}=page();target.reloadData();await flush();assert.equal(model.currentUid,B);assert.equal(model.gameAccountUid,'');
    target.isLoggedIn=true;target.onLoginStateChanged();await flush();assert.equal(model.gameAccountUid,A);
    target.currentUid='';target.onUidChanged();await flush();assert.equal(model.gameAccountUid,'');assert.equal(model.currentUid,B);
    const gate=deferred();state.nextArchives=gate;target.reloadData();target.aboutToDisappear();const syncs=target.syncs;gate.resolve([{id:3,uid:C,isSelected:true}]);await flush();assert.equal(target.syncs,syncs);assert.equal(toasts.length,0);
  });
  await test('offline UIGF import/export use the production service and imported UID never gains login authority',async()=>{
    const {state,model,page}=harness([]);const {target}=page();state.text=uigfFile(C);target.reloadData();await flush();
    await target.uigfImport();assert.equal(state.created.length,0);assert.equal(state.parseCalls,1);assert.equal(target.showImportPreview,true);await target.confirmUigfImport();assert.equal(state.parseCalls,1,'confirmation does not parse the original file again');assert.equal(model.currentUid,C);assert.equal(model.gameAccountUid,'');assert.deepEqual(state.created,[C]);assert.equal(state.rows[0].gachaId,'1844674407370955161');assert.equal(model.isTransferring,false);
    target.prepareUigfExport();await target.uigfExport();assert.equal(state.writes.length,1);const exported=JSON.parse(state.writes[0]);assert.equal(String(exported.hk4e[0].uid),C);assert.equal(exported.hk4e[0].list[0].id,'1844674407370955161');assert.equal(state.opens,state.closes);assert.equal(state.writeLengths[0],Buffer.byteLength(state.writes[0]));assert.ok(state.writeLengths[0]>state.writes[0].length,'UTF-8 bytes, not string length, are checked');
    await target.refreshAccount();assert.equal(state.refreshCalls.length,0);
  });
  await test('an opt-in import offers the export folder but never opens a picker for a departed page',async()=>{
    for (const detach of [true,false]){
      const {state,model,page}=harness();const {target}=page();
      state.chooseFolder=true;state.folderGate=deferred();state.nextPicker=deferred();
      state.nextPicker.resolve([]);const request=target.uigfImport();await flush();
      assert.equal(state.pickerCalls,0);
      if(detach)target.aboutToDisappear();
      state.folderGate.resolve('file://docs/Download/app/Exports');await request;
      assert.equal(state.pickerCalls,detach?0:1);
      if(!detach)assert.equal(state.folderHint,'file://docs/Download/app/Exports');
      assert.equal(model.isTransferring,false);assert.equal(state.opens,0);
    }
  });
  await test('file-picker cancellation/unmount and duplicate commands cannot start unintended reads or imports',async()=>{
    const {state,model,page}=harness();const {target,toasts}=page();const gate=deferred();state.nextPicker=gate;state.text=uigfFile(C);
    const pending=target.uigfImport();await target.uigfImport();assert.equal(state.pickerCalls,1);await assert.rejects(model.selectArchive(1),/等待/);
    target.aboutToDisappear();gate.resolve(['/fixture.json']);await pending;assert.equal(state.opens,0);assert.equal(state.created.length,0);assert.equal(toasts.length,0);assert.equal(model.isTransferring,false);
  });
  await test('canceling a pending UIGF export never touches a destination and keeps the UID and format for retry',async()=>{
    for(const settings of [false,true]){
      const {state,model,page}=harness();await model.load('');const {target,toasts}=page();target.transferOnly=settings;
      target.prepareUigfExport();target.changeUigfSelection(A,false,false);target.chooseExportVersion(1);
      const gate=state.nextArchiveItems=deferred();const pending=target.uigfExport();await flush();
      const reads=state.detailReads.length;
      assert.equal(model.canCancelExport(),true);assert.equal(model.exportStatus.archive,1);assert.equal(model.exportStatus.archives,1);
      target.cancelUigfReview();target.cancelUigfReview();assert.equal(model.canCancelExport(),false);
      assert.equal(model.stoppingExport,true);assert.equal(model.isTransferring,true);
      await target.uigfExport();assert.equal(state.detailReads.length,reads,'a draining read retains the busy guard');
      gate.resolve([]);await pending;
      assert.equal(model.exportStatus,undefined);assert.equal(model.stoppingExport,false);assert.equal(model.isTransferring,false);
      assert.equal(target.showExportOptions,true);assert.deepEqual(Array.from(model.exportUids),[B]);
      assert.equal(model.exportVersion,'v4.1');assert.deepEqual(toasts,['app.string.uigf_export_stopped']);
      assert.equal(state.pickerCalls,0);assert.equal(state.opens,0);assert.equal(state.writes.length,0);
      await target.uigfExport();assert.equal(state.writes.length,1);
      assert.equal(JSON.parse(state.writes[0]).info.version,'v4.1');assert.equal(target.showExportOptions,false);
    }
  });
  await test('the destination boundary blocks late cancellation and a changed local archive invalidates an open picker',async()=>{
    for(const changed of [false,true]){
      const {state,model,page}=harness();await model.load('');const {target,toasts}=page();
      target.prepareUigfExport();const gate=state.nextPicker=deferred();const pending=target.uigfExport();await flush();
      assert.equal(state.pickerCalls,1);assert.equal(model.canCancelExport(),false);target.cancelUigfReview();
      assert.equal(model.stoppingExport,false);assert.equal(model.isTransferring,true);
      if(changed){target.dataVersion++;state.archives=[{id:2,uid:C,isSelected:true}];}
      gate.resolve(['/export.json']);await pending;await flush();
      assert.equal(state.writes.length,changed?0:1);assert.equal(model.isTransferring,false);
      assert.equal(model.exportStatus,undefined);assert.equal(target.showExportOptions,false);
      assert.equal(toasts[0],changed?'app.string.uigf_local_change':'app.string.uigf_export_saved');
      if(changed){assert.equal(state.opens,0);assert.equal(model.currentUid,C);assert.equal(model.exportUids.length,0);}
    }
  });
  await test('reloading archive headers closes old export controls and a restore disarms an import even with matching UIDs',async()=>{
    const {state,model,page}=harness();await model.load('');const {target,toasts}=page();
    for(const reset of ['onArchiveDataChanged','onDisplaySettingsChanged','onRestored']){
      target.prepareUigfExport();assert.equal(model.exportUids.length,2);target[reset]();await flush();
      assert.equal(target.showExportOptions,false);assert.equal(model.exportUids.length,0);
      await target.uigfExport();assert.equal(state.pickerCalls,0);
    }
    state.text=uigfFile(A);await target.uigfImport();assert.equal(target.showImportPreview,true);
    target.onRestored();await flush();assert.equal(target.showImportPreview,false);
    assert.equal(model.importUids.length,0);await target.confirmUigfImport();assert.equal(state.importCalls,0);
    assert.equal(toasts.filter(label=>label==='app.string.uigf_local_change').length,4);
  });
  await test('an export picker completing after unmount never opens or writes the destination',async()=>{
    const {state,model,page}=harness();await model.load('');const {target}=page();const gate=deferred();state.nextPicker=gate;
    target.prepareUigfExport();const pending=target.uigfExport();await flush();assert.equal(state.pickerCalls,1);target.aboutToDisappear();gate.resolve(['/export.json']);await pending;
    assert.equal(state.opens,0);assert.equal(state.writes.length,0);assert.equal(model.isTransferring,false);
  });
  await test('oversized, empty and malformed stat sizes fail before allocation and close the input',async()=>{
    for(const size of [0,-1,1.5,Infinity,32*1024*1024+1]){
      const {state,model,page}=harness([]);const {target,toasts}=page();state.text=uigfFile(C);state.statSize=size;
      await target.uigfImport();assert.equal(state.allocations.length,0);assert.equal(state.opens,1);assert.equal(state.closes,1);assert.equal(state.created.length,0);assert.equal(model.isTransferring,false);assert.match(toasts[0],/32 MiB/);
    }
  });
  await test('short or size-changing reads fail before any UIGF database writes',async()=>{
    for(const mode of ['short','changed']){
      const {state,model,page}=harness([]);const {target,toasts}=page();state.text=uigfFile(C);
      if(mode==='short')state.shortRead=true;else state.afterSize=Buffer.byteLength(state.text)+1;
      await target.uigfImport();assert.equal(state.created.length,0);assert.equal(state.opens,state.closes);assert.equal(model.isTransferring,false);assert.match(toasts[0],mode==='short'?/读取不完整/:/大小发生变化/);
    }
  });
  await test('a short UTF-8 export is reported as failure, never success, and closes the output',async()=>{
    const {state,model,page}=harness();await model.load('');const {target,toasts}=page();state.shortWrite=true;
    target.prepareUigfExport();await target.uigfExport();assert.equal(state.writes.length,1);assert.equal(state.opens,state.closes);assert.equal(model.isTransferring,false);assert.match(toasts[0],/写入不完整/);assert.ok(toasts.every(value=>!value.includes('导出成功')));
  });
  await test('failed local loads keep the one-shot archive request, hide stale actions, and recover without signing in',async()=>{
    const {state,page,model}=harness();const {target,toasts}=page();const opened=[];
    target.onArchiveOpened=uid=>{opened.push(uid);target.requestedArchiveUid='';};
    target.reloadData();await flush();assert.equal(model.currentUid,B);
    const failed=deferred();state.nextArchives=failed;target.requestedArchiveUid=A;target.onArchiveRequested();
    assert.equal(target.initialized,false);failed.reject(Error('private DB filename'));await flush();
    assert.equal(target.loadFailed,true);assert.equal(target.initialized,false);
    assert.equal(target.requestedArchiveUid,A);assert.equal(toasts.length,0);assert.deepEqual(opened,[]);
    target.reloadData();await flush();
    assert.equal(target.initialized,true);assert.equal(target.loadFailed,false);assert.equal(model.currentUid,A);
    assert.deepEqual(opened,[A]);assert.equal(model.gameAccountUid,'');assert.equal(state.created.length,0);
    const stale=deferred();state.nextArchives=stale;target.reloadData();target.reloadData();await flush();
    stale.reject(Error('old read'));await flush();assert.equal(target.loadFailed,false);assert.equal(target.initialized,true);
    const section=method('gachaContent');
    assert.match(section,/if \(this\.loadFailed\)[\s\S]*?common_error[\s\S]*?this\.reloadData\(\)/);
    assert.match(section,/\.enabled\(this\.initialized && !this\.loadFailed\)/);
  });
  await test('a failed switch cannot display old cards, and retry reads the desired archive without selecting twice',async()=>{
    for (const failure of ['headers','records','pool']){
      const {state,model,page,repo,GachaStatisticsService:stats}=harness(),{target,toasts}=page();
      state.rows=[...pulls([3,5],301),...pulls([4],301).map(row=>({...row,archiveId:1}))];
      target.reloadData();await flush();assert.equal(model.stats.totalPulls,2);
      const host=failure==='pool'?stats:repo;
      const methodName={headers:'getAllArchives',records:'getItemsByArchive',pool:'buildIndexedPool'}[failure];
      const original=host[methodName];
      host[methodName]=()=>{host[methodName]=original;throw Error('private storage state');};
      const selection=target.chooseLocalArchive(1);
      assert.equal(target.archiveLoading,true);assert.equal(target.initialized,false);
      await selection;
      assert.equal(target.loadFailed,true,failure);assert.equal(target.archiveLoading,false);
      assert.equal(model.loaded,false);assert.equal(model.currentArchiveId,0);assert.equal(model.stats.archiveId,0);
      assert.equal(model.items.length,0);assert.equal(model.archives.length,0);assert.equal(target.poolCards.length,0);
      assert.equal(target.initialized,false);assert.equal(model.savedPendingRead,false);
      assert.equal(toasts.length,0);
      state.archives.forEach(row=>row.isSelected=row.uid===B);
      target.reloadData();await flush();assert.equal(model.currentUid,A);
      assert.equal(model.stats.totalPulls,1);assert.equal(model.loaded,true);
      assert.equal(target.initialized,true);assert.equal(target.loadFailed,false);
      assert.deepEqual(state.selected,[1]);assert.equal(state.changes.length,0);
    }
  });
  await test('a committed deletion with a failed reload clears the deleted archive and retries the local read only',async()=>{
    const {state,repo,model,page}=harness(),{target,toasts}=page();
    state.rows=pulls([5],301);target.reloadData();await flush();
    const read=repo.getAllArchives;
    repo.getAllArchives=async()=>{repo.getAllArchives=read;throw Error('cannot read');};
    target.getUIContext=()=>({getPromptAction:()=>({showDialog:async()=>({index:1})})});
    await target.removeLocalArchive();
    assert.deepEqual(state.deleted,[2]);assert.equal(model.savedPendingRead,true);
    assert.equal(target.loadFailed,true);assert.equal(target.initialized,false);
    assert.equal(toasts.length,0);assert.equal(model.items.length,0);assert.equal(model.stats.archiveId,0);
    target.reloadData();await flush();
    assert.equal(model.currentUid,A);assert.equal(model.savedPendingRead,false);
    assert.equal(target.initialized,true);assert.deepEqual(state.deleted,[2]);assert.deepEqual(state.created,[]);
  });
  await test('both UIGF entry points retire a committed review before offering a local read retry',async()=>{
    for(const settings of [true,false]){
      const {state,model,page,repo}=harness(),{target,toasts}=page();target.transferOnly=settings;
      state.text=uigfFile(C);target.reloadData();await flush();
      await target.uigfImport();assert.equal(target.showImportPreview,true);
      const read=repo.getAllArchives;
      repo.getAllArchives=async()=>{repo.getAllArchives=read;throw Error('read failed');};
      await target.confirmUigfImport();assert.equal(state.importCalls,1);assert.equal(state.rows.length,1);
      assert.equal(target.showImportPreview,false);assert.equal(target.loadFailed,true);
      assert.equal(model.savedPendingRead,true);assert.equal(model.importPreview.archiveCount,0);
      assert.deepEqual(toasts,[]);await target.confirmUigfImport();
      target.reloadData();await flush();
      assert.equal(model.currentUid,C);assert.equal(model.savedPendingRead,false);assert.equal(state.importCalls,1);
      assert.equal(model.stats.totalPulls,settings?0:1);assert.equal(state.pickerCalls,1);
    }
    for(const block of ['gachaContent','transferLanding']){
      assert.match(method(block),/wish_saved_reload[\s\S]*?common_retry[\s\S]*?this\.reloadData\(\)/);
    }
  });
  await test('saved wishes followed by a failed view reload are not reported as a failed fetch',async()=>{
    const {state,model,page,repo}=harness(),{target}=page();target.isLoggedIn=true;
    target.reloadData();await flush();
    const read=repo.getItemsByArchive;
    repo.getItemsByArchive=async()=>{repo.getItemsByArchive=read;throw Error('read failed');};
    await target.refreshAccount();
    assert.equal(target.progressFrame.stage,'success');assert.equal(model.savedPendingRead,true);
    assert.equal(target.loadFailed,true);
    target.refreshAction('retry',target.progressFrame.ticket);await target.refreshAccount();
    target.reloadData();await flush();
    assert.equal(target.initialized,true);assert.equal(model.savedPendingRead,false);
    assert.equal(state.refreshCalls.length,1);assert.equal(state.urlCalls.length,0);
    assert.equal(model.currentUid,B);assert.equal(model.gameAccountUid,A);
  });
  await test('one schedule indexes all pools for a read but another archive gets a fresh schedule',async()=>{
    const {state,model,GachaStatisticsService:stats}=harness();
    const original=stats.buildIndexedPool,schedules=[];
    stats.buildIndexedPool=(items,type,index)=>{schedules.push(index);return original(items,type,index);};
    state.rows=[...pulls([3,5],301),...pulls([4,5],302),...pulls([3],1000)];
    await model.load('');assert.ok(schedules.length>=5);
    assert.equal(new Set(schedules).size,1);const first=schedules[0];schedules.length=0;
    await model.selectArchive(1);
    assert.equal(new Set(schedules).size,1);assert.notEqual(schedules[0],first);
  });
  await test('failed period metadata can be retried in place without pinning an empty history',async()=>{
    const {state,model,page}=harness();await model.load('');const {target}=page();
    const failed=deferred();state.nextHistory=failed;
    const pending=target.loadHistoryWishes();failed.reject(Error('unavailable'));await pending;
    assert.equal(target.historyLoadedFor,-1);assert.ok(target.historyError);assert.equal(target.historyLoading,false);
    const retry=deferred();state.nextHistory=retry;const next=target.loadHistoryWishes();retry.resolve([{name:'recovered'}]);await next;
    assert.equal(target.historyLoadedFor,model.currentArchiveId);assert.equal(target.historyError,'');
    assert.equal(target.historyWishes[0].name,'recovered');
  });
  await test('history completion is archive/epoch owned after local selection or disposal',async()=>{
    const {state,model,page}=harness();await model.load('');const {target}=page();const gate=deferred();state.nextHistory=gate;const pending=target.loadHistoryWishes();
    target.pageEpoch++;target.resetLocalView();await model.selectArchive(1);gate.resolve([{name:'old archive'}]);await pending;assert.equal(target.historyWishes.length,0);assert.equal(target.historyLoadedFor,-1);assert.equal(target.historyLoading,false);
  });
  await test('the locale watcher refreshes the selected archive and period without fetching banners or wishes',async()=>{
    const {state,metadata,model,page}=harness();await model.load(A);const {target}=page();target.pivotIndex=1;
    const older=deferred(),newer=deferred();const reads=[older,newer];metadata.ensureIconMaps=()=>reads.shift().promise;
    state.nextHistory=deferred();state.nextHistory.resolve([{name:'Localized period'}]);
    target.localeVersion=1;target.onLocaleChanged();target.localeVersion=2;target.onLocaleChanged();
    newer.resolve();await flush();older.resolve();await flush();
    assert.equal(target.appliedLocaleVersion,2);assert.equal(target.syncs,1);
    assert.equal(model.currentArchiveId,2);assert.equal(model.gameAccountUid,A);
    assert.equal(target.pivotIndex,1);assert.equal(target.historyWishes[0].name,'Localized period');
    assert.equal(target.bannerPreloads,0);assert.deepEqual(state.refreshCalls,[]);assert.deepEqual(state.urlCalls,[]);
  });
  await test('a hidden mount waits for both foreground and route visibility, then uses only the latest language',async()=>{
    const {state,model,page,metadata}=harness();const {target}=page();
    const locales=[];metadata.ensureIconMaps=async()=>{locales.push(target.localeVersion);};
    state.rows=pulls([5],301);
    target.routeVisible=false;target.aboutToAppear();
    for(const version of [1,2]){target.localeVersion=version;target.onLocaleChanged();await flush();}
    target.foreground=false;target.routeVisible=true;target.onRouteVisibility();await flush();
    assert.equal(state.reads,0);assert.deepEqual(state.detailReads,[]);assert.deepEqual(locales,[]);
    target.foreground=true;target.onRouteVisibility();target.onRouteVisibility();await flush();
    assert.equal(state.reads,1);assert.deepEqual(state.detailReads,[['archive',2]]);
    assert.deepEqual(locales,[2]);assert.equal(model.stats.uid,B);assert.equal(target.appliedLocaleVersion,2);
    target.pivotIndex=1;target.historySelection='picked';
    const prior=state.nextHistory=deferred();const previous=target.loadHistoryWishes();
    target.routeVisible=false;target.onRouteVisibility();
    prior.resolve([{name:'stale'}]);await previous;
    assert.equal(target.historyWishes.length,0);assert.equal(target.allowHistoryBanner,false);
    for(const version of [3,4]){target.localeVersion=version;target.onLocaleChanged();await flush();}
    assert.deepEqual(locales,[2]);assert.equal(state.historyReads.length,1);
    metadata.getAvatars=async()=>[{id:10000022,name:'Localized',canonicalName:'Original',quality:5,icon:'',vision:''}];
    state.nextHistory=deferred();state.nextHistory.resolve([{name:'Localized period'}]);
    target.routeVisible=true;target.onRouteVisibility();target.onRouteVisibility();await flush();
    assert.deepEqual(locales,[2,4]);assert.equal(target.appliedLocaleVersion,4);
    assert.equal(model.stats.avatars[0].name,'Localized');
    assert.deepEqual(state.detailReads,[['archive',2]],'the complete current snapshot does not need a second read');
    assert.deepEqual(state.historyReads,[[2,1],[2,1]]);
    assert.equal(target.historySelection,'picked');assert.equal(target.historyWishes[0].name,'Localized period');
    assert.equal(target.allowHistoryBanner,false);
    target.foreground=false;target.onRouteVisibility();target.foreground=true;target.onRouteVisibility();await flush();
    assert.equal(state.historyReads.length,2);assert.deepEqual(locales,[2,4]);
    assert.match(pageSource,/else if \(this\.routeVisible && this\.foreground\) \{\s*GachaPeriodBrowser\(/);
    assert.equal(state.refreshCalls.length+state.urlCalls.length,0);
    target.aboutToDisappear();
  });
  await test('a 100001-row locale refresh shares one read with visible periods without enlarging the pool cache',async()=>{
    const {state,model,page,metadata}=harness();const {target}=page();
    const sample={...pulls([3],200)[0],itemType:'Weapon',itemId:11301};
    state.rows=Array.from({length:100000},(_,index)=>({...sample,gachaId:String(index+1)}));
    state.rows.push({...pulls([5],301)[0],gachaId:'100001'});
    metadata.getGachaEvents=async()=>[{type:301,name:'Period',from:Date.UTC(2026,9,4),to:Date.UTC(2026,9,6),
      upOrange:[10000022],upPurple:[],banner:'',version:'v'}];
    await model.load('');assert.equal(model.historySnapshot.allItems,undefined);
    state.realHistory=true;state.detailReads=[];target.pivotIndex=1;
    target.routeVisible=false;target.onRouteVisibility();
    for(const version of [1,2,3]){target.localeVersion=version;target.onLocaleChanged();await flush();}
    assert.deepEqual(state.detailReads,[]);assert.deepEqual(state.historyReads,[]);
    target.routeVisible=true;target.onRouteVisibility();target.onRouteVisibility();await flush();
    assert.ok(state.historyPromise);await state.historyPromise;await flush();
    assert.deepEqual(state.detailReads,[['archive',2]]);assert.deepEqual(state.historyReads,[[2,100001]]);
    assert.equal(target.historyWishes.length,1);assert.equal(target.historyWishes[0].orangeUps[0].count,1);
    assert.equal(target.allowHistoryBanner,false);assert.equal(target.appliedLocaleVersion,3);
    assert.equal(model.stats.totalPulls,100001);assert.equal(model.historySnapshot.allItems,undefined);
    assert.equal(model.historySnapshot.itemsFor(301).length,1);assert.equal(model.historySnapshot.itemsFor(200),undefined);
    await target.selectPool(200);assert.equal(model.items.length,100000);
    assert.deepEqual(state.detailReads,[['archive',2],['history',2,200]]);
    target.aboutToDisappear();
  });
  await test('backgrounding a language read cancels its checkpoint but preserves a pending manual pool selection',async()=>{
    const {state,model,page}=harness();const {target}=page();
    state.rows=[...pulls([5],301),...pulls([4],302)];
    await model.load('');model.historySnapshot=undefined;
    const detail=state.nextItems=deferred();const selected=target.selectPool(302);
    const prior=state.nextArchiveItems=deferred();
    target.localeVersion=1;target.onLocaleChanged();await flush();assert.equal(state.nextArchiveItems,undefined);
    target.foreground=false;target.onRouteVisibility();
    detail.resolve(pulls([4],302));await selected;
    assert.equal(model.items[0].gachaType,302);assert.equal(target.poolItemsLoading,false);
    prior.resolve([]);await flush();
    assert.equal(state.cancelledArchiveReads,1);assert.equal(target.loadFailed,false);
    assert.equal(model.stats.totalPulls,2);assert.equal(target.appliedLocaleVersion,0);
    target.foreground=true;target.onRouteVisibility();await flush();
    assert.equal(target.appliedLocaleVersion,1);assert.equal(model.items[0].gachaType,302);
    assert.equal(model.currentPoolType,302);assert.equal(target.poolItemsFailed,false);
    target.aboutToDisappear();
  });
  await test('a foreground archive read already in progress can finish hidden without publishing a period or starting a second read',async()=>{
    const {state,model,page,metadata}=harness();const {target}=page();
    const gate=state.nextArchiveItems=deferred();const locales=[];
    metadata.ensureIconMaps=async()=>{locales.push(target.localeVersion);};
    target.pivotIndex=1;target.aboutToAppear();await flush();
    assert.equal(target.archiveLoading,true);assert.deepEqual(state.detailReads,[['archive',2]]);
    target.routeVisible=false;target.onRouteVisibility();target.localeVersion=1;target.onLocaleChanged();
    gate.resolve(pulls([5],301));await flush();
    assert.equal(model.stats.totalPulls,1);assert.equal(target.initialized,true);
    assert.equal(target.appliedLocaleVersion,0);assert.equal(target.localePending,true);
    assert.deepEqual(state.historyReads,[]);assert.deepEqual(locales,[0]);
    target.routeVisible=true;target.onRouteVisibility();await flush();
    assert.equal(target.appliedLocaleVersion,1);assert.equal(target.localePending,false);
    assert.deepEqual(locales,[0,1]);assert.deepEqual(state.detailReads,[['archive',2]]);
    assert.deepEqual(state.historyReads,[[2,1]]);assert.equal(target.allowHistoryBanner,false);
    target.aboutToDisappear();
  });
  await test('a locale change waits for the selected or imported archive, preserving the accepted operation',async()=>{
    for(const importing of [false,true]){
      const {state,model,page,metadata}=harness();const {target}=page();
      state.rows=pulls([5],301);await model.load('');target.pivotIndex=1;
      if(importing){state.text=uigfFile(C);await target.uigfImport();assert.equal(target.showImportPreview,true);}
      const gate=deferred();
      if(importing)state.nextArchiveItems=gate;else state.nextSelect=gate;
      const seen=[];metadata.ensureIconMaps=async()=>{seen.push(model.currentUid);};
      const pending=importing?target.confirmUigfImport():target.chooseLocalArchive(1);
      await flush();assert.equal(model.isTransferring,true);
      target.routeVisible=false;target.onRouteVisibility();target.localeVersion=3;target.onLocaleChanged();
      target.routeVisible=true;target.onRouteVisibility();await flush();
      assert.deepEqual(seen,[]);assert.equal(state.historyReads.length,0);
      gate.resolve([]);await pending;await flush();
      const expected=importing?C:A;
      assert.deepEqual(seen,[expected]);assert.equal(model.stats.uid,expected);assert.equal(model.currentUid,expected);
      assert.equal(target.appliedLocaleVersion,3);assert.equal(target.allowHistoryBanner,false);
      assert.deepEqual(state.historyReads,[[model.currentArchiveId,importing?1:0]]);
      assert.equal(state.importCalls,importing?1:0);assert.deepEqual(state.selected,importing?[]:[1]);
      assert.equal(model.gameAccountUid,'');assert.equal(model.isTransferring,false);
      target.aboutToDisappear();
    }
  });
  await test('old prayer rows keep their original fields while translated display resolves IDs and name aliases',async()=>{
    const {state,metadata,model,page}=harness();const {target}=page();
    Object.assign(metadata,{
      displayNameOfItem:(id,name,type)=>id===11509?'Mistplitter Reforged':type==='武器'&&name==='雾切之回光'?'Mistplitter Reforged':name,
      iconOfAvatar:()=>'',iconOfWeapon:id=>id===11509?'sword':'',iconOfBeyondId:id=>id===900001?'beyond':'',
      iconOfAvatarName:()=>'',iconOfWeaponName:name=>name==='雾切之回光'?'sword':'',iconOfBeyondName:()=>'',
    });
    const record={archiveId:2,gachaType:302,itemId:11509,gachaId:'1',name:'★ 雾切之回光 ',itemType:'Weapon',time:'2026-10-05 10:00:00',rankType:5};
    state.rows.push(record);await model.load('');
    assert.equal(model.stats.pools.find(pool=>pool.gachaType===302).fiveDetails[0].itemId,11509);
    assert.equal(target.displayItemName(record.itemId,record.name,''),'Mistplitter Reforged');
    assert.equal(target.displayItemName(0,record.name,'Weapon'),'Mistplitter Reforged');
    assert.deepEqual(plain(target.itemIcon(record.itemId,'outdated','Character')),{category:'EquipIcon',name:'sword'});
    assert.deepEqual(plain(target.itemIcon(900001,'outdated','')),{category:'BeyondItemIcon',name:'beyond'});
    assert.equal(target.displayItemType({...record,itemId:0,itemType:''}),'武器');
    assert.equal(record.name,'★ 雾切之回光 ');assert.equal(record.itemType,'Weapon');
  });
  await test('completed gold, purple and featured spans retain full precision and render two decimal places',async()=>{
    const {state,metadata,model,page}=harness();const {target}=page();
    state.rows=pulls([3,4,5,3,4,3,5,3,3,3,5,3],301);
    metadata.getGachaEvents=async()=>[{type:301,from:Date.parse('2026-10-05T00:00:00Z'),to:Date.parse('2026-10-06T00:00:00Z'),upOrange:[10000022]}];
    await model.load('');target.syncPoolCards();
    const pool=model.stats.pools.find(value=>value.gachaType===301), card=target.poolCards[0];
    assert.equal(pool.averageOrangePull,11/3);assert.equal(pool.averagePurplePull,2.5);assert.equal(pool.averageUpOrangePull,5.5);
    assert.deepEqual(plain(pool.summaryItems.map(item=>[item.gachaId,item.lastPull])),[['11',4],['7',4],['3',3]]);
    assert.deepEqual(plain(pool.fiveDetails.map(item=>item.totalCyclePull)),[4,7,0]);
    assert.equal(card.avgOrange,11/3);assert.equal(card.avgUpOrange,5.5);
    assert.equal(target.constructor.averageText(card.avgOrange),'3.67');
    metadata.getGachaEvents=async()=>[];await model.reloadStats();target.syncPoolCards();
    assert.equal(target.poolCards[0].avgUpOrange,0);
    assert.equal(target.constructor.averageText(target.poolCards[0].avgUpOrange),'0.00');
    assert.equal(target.statValueOf(target.poolCards[0],1),'—','a zero sentinel is not a measured average');
    assert.equal(target.statShowUnitOf(301,1),false);
    assert.equal(target.poolCards[0].hasUnverifiedUp,true);
    assert.equal(target.statShowUnitOf(301,0),true);
  });
  await test('a first known off-banner five-star is highlighted before any UP and remains so after a 400 guarantee',async()=>{
    const {state,metadata,model,page}=harness(),{target}=page();
    const event=(type,upOrange)=>({type,upOrange,upPurple:[],from:Date.parse('2026-04-25T18:00:00+08:00'),to:Date.parse('2026-05-19T14:59:00+08:00')});
    Object.assign(metadata,{
      getGachaEvents:async()=>[event(301,[10000119]),event(400,[10000122]),event(302,[14520,14521])],
      iconOfBeyondId:()=>'',iconOfAvatar:id=>id>=10000000?'avatar':'',iconOfWeapon:()=>'weapon',
      displayNameOfItem:(_id,name)=>name,
    });
    const first={...pulls([5],301)[0],itemId:10000003,time:'2026-04-26 12:00:00'};
    state.rows=[first,{...first,gachaId:'2',gachaType:302,itemId:11501}];
    await model.load('');target.syncPoolCards();
    const flags=(card,index)=>{const cell=card.source.getData(index);return [cell.lost,cell.up,cell.guarantee];};
    for(const card of target.poolCards){
      assert.equal(card.hasUpMark,false);
      assert.deepEqual(flags(card,0),[true,false,false]);
    }
    assert.equal(target.poolCards.length,2);
    target.showCombinedAvatarPulls=true;target.syncPoolCards();
    assert.deepEqual(flags(target.poolCards[0],0),[true,false,false]);
    state.rows.push({...first,gachaId:'3',gachaType:400,itemId:10000122});
    await model.reloadStats();target.showCombinedAvatarPulls=false;target.syncPoolCards();
    assert.deepEqual(flags(target.poolCards[0],0),[false,true,true]);
    assert.deepEqual(flags(target.poolCards[0],1),[true,false,false]);
    assert.deepEqual(flags(target.poolCards[1],0),[true,false,false]);
  });
  await test('an unknown period, identity or UP list cannot imply a loss or guarantee in the same pool',()=>{
    const {GachaStatisticsService:stats}=harness();
    const event=(day,upOrange,type=301)=>({type,upOrange,
      from:Date.parse('2026-10-'+day+'T00:00:00+08:00'),to:Date.parse('2026-10-'+day+'T23:59:59+08:00')});
    const rows=pulls([5,5,5],301).map((row,index)=>({...row,time:'2026-10-0'+(index+4)+' 12:00:00',itemId:10000022}));
    for(const [middle,ids] of [[10000003,undefined],[10000003,[]],[10000003,[0]],[10000003,[11501]],
      [0,[10000022]],[999,[10000022]],[11301,[10000022]]]){
      const periods=[event('04',[10000022]),event('06',[10000022])];
      if(ids!==undefined)periods.push(event('05',ids));
      const pool=stats.buildPool([rows[0],{...rows[1],itemId:middle},rows[2]],301,periods,8);
      assert.equal(pool.hasUpMark,true);
      assert.deepEqual(plain(pool.fiveDetails.map(row=>[row.upKnown,row.isUp,row.isGuarantee])),
        [[true,true,false],[false,false,false],[true,true,false]]);
    }
    for(const type of [100,200,500,1000,20011]){
      const source=[{...rows[1],gachaType:type,itemId:10000003},{...rows[2],gachaType:type}];
      const pool=stats.buildPool(source,type,[event('05',[10000022],type),event('06',[10000022],type)],8);
      assert.equal(pool.fiveDetails[1].upKnown,false);
      assert.equal(pool.fiveDetails[0].isGuarantee,false);
    }
  });
  await test('Beyond featured pulls require a matching original pool, complete six-digit list and exact time window',()=>{
    const {GachaStatisticsService:stats}=harness();
    const event=(type,ids)=>({type,upOrange:ids,from:Date.parse('2026-10-05T09:59:59+08:00'),
      to:Date.parse('2026-10-05T10:00:00+08:00')});
    for(const type of [2000,20011,20012,20021,20022]){
      const records=pulls([5,4,5],type).map((it,i)=>({...it,itemId:[250001,250002,250446][i]}));
      const result=stats.buildPool(records,2000,[event(type,[250446])],8);
      assert.deepEqual(plain(result.fiveDetails.map(v=>[v.upKnown,v.isUp,v.isGuarantee])),[[true,true,true],[true,false,false]]);
      assert.equal(result.averageUpOrangePull,3);
      for(const other of [[],[event(type===2000?20011:2000,[250446])],[event(type,[250446,10000002])],
        [event(type,[250446,0])],[event(type,[250446.5])],[event(type,[])]]){
        const unknown=stats.buildPool(records,2000,other,8);
        assert.ok(!unknown.hasUpMark&&unknown.hasUnverifiedUp);
        assert.ok(unknown.fiveDetails.every(row=>!row.isUp&&!row.upKnown&&!row.isGuarantee));
      }
      const late=stats.buildPool(records.map(row=>({...row,time:'2026-10-05 10:00:01'})),2000,[event(type,[250446])],8);
      assert.ok(late.hasUnverifiedUp&&!late.hasUpMark);
    }
  });
  await test('an unknown five-star breaks the featured cycle, without discarding normal counts or the next known cycle',()=>{
    const {GachaStatisticsService:stats,page}=harness(),{target}=page();
    const records=pulls([3,5,3,3,5,4,5],301);
    records[1].itemId=0;
    const event={type:301,upOrange:[10000022],from:Date.parse('2026-10-05T00:00:00+08:00'),
      to:Date.parse('2026-10-05T23:59:59+08:00')};
    const pool=stats.buildPool(records,301,[event],8);
    assert.equal(pool.fiveStarCount,3);assert.equal(pool.averageOrangePull,7/3);
    assert.equal(pool.averageUpOrangePull,2);assert.ok(pool.hasUpMark&&pool.hasUnverifiedUp);
    assert.deepEqual(plain(pool.fiveDetails.map(p=>p.totalCyclePull)),[2,0,0]);
    const incomplete=pool.fiveDetails[1];assert.ok(incomplete.isUp&&!incomplete.isGuarantee);
    target.showCombinedAvatarPulls=true;
    assert.equal(target.summaryPullCount(301,incomplete),0);assert.equal(target.summaryThreshold(301,incomplete),0);
    target.showCombinedAvatarPulls=false;
    assert.equal(target.summaryPullCount(301,incomplete),3);assert.equal(target.summaryThreshold(301,incomplete),90);
    const four=stats.buildPool(pulls([4,3,3,3,4,3,3],1000),1000,[],8);
    assert.deepEqual([four.minPurplePull,four.maxPurplePull,four.averagePurplePull],[1,4,2.5]);
    assert.equal(four.hasUnverifiedUp,false);
  });
  await test('overview date ranges use valid local calendar extrema without reordering or rescanning the archive',()=>{
    const {GachaStatisticsService:stats}=harness();
    for(const type of [100,200,301,400,302,500,1000,20011,20022]){
      const times=['2026-04-28 04:00:00','2026-05-02T23:30:00-05:00','2026-02-29 00:00:00','broken',
        '2026-04-25','2027-01-01 99:00:00','2026-04-26 10:00:00'];
      const rows=pulls([3,5,3,4,5,3,4],type).map((row,i)=>Object.freeze({...row,time:times[i]}));
      let scans=0;
      const input=new Proxy(Object.freeze(rows),{get(list,key){
        if(key===Symbol.iterator)scans++;
        return Reflect.get(list,key);
      }});
      const pool=stats.buildPool(input,type,[],8);
      assert.equal(scans,1);assert.equal(pool.totalCount,times.length);
      assert.deepEqual([pool.startDate,pool.endDate],['2026.04.25','2026.05.02']);
      assert.deepEqual(plain(pool.fiveDetails.map(row=>[row.gachaId,row.lastPull])),[['5',3],['2',2]]);
      assert.equal(pool.sinceLastFive,2);
    }
    const invalid=stats.buildPool(pulls([3,4],301).map((row,index)=>({...row,time:index?'bad':'2026-13-01'})),301,[],8);
    assert.deepEqual([invalid.totalCount,invalid.startDate,invalid.endDate],[2,'','']);
  });
  await test('archive dates follow Gregorian leap rules and retain the written day across ISO offsets',()=>{
    const {GachaStatisticsService:stats}=harness();
    const row=pulls([3],200)[0];
    const range=time=>{
      const pool=stats.buildPool([{...row,time}],200,[],8);
      return [pool.startDate,pool.endDate];
    };
    for(const time of ['0001-01-01','2000-02-29','2024-02-29 12:34:56','2400-02-29T18:15Z',
      '2026-01-01T00:30:00+14:00','2026-12-31T23:59:59.123-0530','2026-04-30T23:59:59Z']){
      const day=time.slice(0,10).replaceAll('-','.');
      assert.deepEqual(range(time),[day,day],time);
    }
    for(const time of ['0000-01-01','1900-02-29','2100-02-29','2025-02-29','2026-04-31','2026-11-31',
      '2026-00-01','2026-01-00','2026-01-32','2026/01/01','202x-01-02','2026-01-01T',
      '2026-01-01 24:00:00','2026-01-01T13:60:00','2026-01-01T13:59:60Z',
      '2026-01-01T13:00:00+14:30','2026-01-01T23:59:59-0560','2026-01-01T12:00:00Zjunk']){
      assert.deepEqual(range(time),['',''],time);
    }
  });
  await test('permanent Beyond summary tracks four and three stars separately from lower ranks',async()=>{
    const {state,model,page,GachaPoolRules:rules}=harness();const {target}=page();
    state.rows=pulls([1,3,2,4,2,3,3,4,2],1000);
    await model.load('');model.currentPoolType=2000;model.items=[];target.beyondMode=true;target.syncPoolCards();
    const pool=model.stats.pools.find(value=>value.gachaType===1000), card=target.poolCards[0];
    assert.equal(rules.fiveStarThreshold(1000),0);assert.equal(rules.fourStarThreshold(1000),90);assert.equal(rules.threeStarThreshold(1000),10);
    assert.deepEqual([pool.fiveStarCount,pool.fourStarCount,pool.threeStarCount,pool.otherStarCount],[0,2,3,4]);
    assert.deepEqual(plain(card.summaryItems.map(item=>[item.gachaId,item.rankType,item.lastPull])),[['8',4,4],['7',3,1],['6',3,4],['4',4,4],['2',3,2]]);
    assert.equal(card.avgPurple,4);assert.equal(card.threeCount,3);assert.equal(card.otherCount,4);
    assert.equal(target.statValueOf(card,0),'4.00');assert.equal(target.statShowUnitOf(1000,0),true);
    assert.equal(target.statMiniTextOf(card,0),'最长 4★ · 4');
    assert.equal(target.statMiniTextOf(card,1),'最短 4★ · 4');
    assert.equal(target.guaranteeDescOf(card,2),'2 / 10，已获得 3 个');
    state.wishLocale='en';
    assert.equal(target.statMiniTextOf(card,0),'Max 4★ · 4');
    assert.equal(target.guaranteeDescOf(card,2),'2 of 10 wishes, 3 obtained');
    assert.equal(card.isCurrent,false);
    assert.equal(card.sinceLastFour,1);assert.equal(card.sinceLastThree,2);
    assert.equal(target.constructor.countText(card.threeCount,card.totalCount),'3 [33.33%]');
    assert.equal(target.constructor.pullColor(3),'app.color.three_star');assert.equal(target.constructor.pullColor(4),'app.color.four_star');
  });
  await test('Beyond event variants retain five and four star summary items in reverse pull order',()=>{
    const {GachaStatisticsService:stats,GachaPoolRules:rules,page}=harness();const {target}=page();
    const rows=pulls([3,4,5,1,4,3],20011);rows[4].gachaType=20022;
    const pool=stats.buildPool(rows,2000,[],8);
    assert.deepEqual(plain(pool.summaryItems.map(item=>[item.gachaId,item.rankType,item.lastPull])),[['5',4,3],['3',5,3],['2',4,2]]);
    assert.deepEqual([pool.averageOrangePull,pool.averagePurplePull,pool.averageUpOrangePull],[3,2.5,0]);
    assert.equal(pool.threeStarCount,2);assert.equal(pool.otherStarCount,1);
    assert.equal(rules.fiveStarThreshold(20011),90);assert.equal(rules.fourStarThreshold(20022),10);assert.equal(rules.threeStarThreshold(2000),0);
    assert.equal(target.constructor.poolHasUp(2000),true);
  });
  await test('Beyond summary cells use the threshold of the displayed rarity across event variants',async()=>{
    const {state,metadata,model,page}=harness(),{target}=page();
    metadata.iconOfBeyondId=()=> 'UI_ItemIcon_250001';
    metadata.displayNameOfItem=(_id,name)=>name;
    const standard=pulls([2,3,2,4],1000);
    const event=pulls([...Array(9).fill(3),4,5],20011);
    event[9].gachaType=20022;
    state.rows=standard.concat(event).map((item,index)=>({...item,gachaId:String(index+1),itemId:250001+index}));
    await model.load('');target.beyondMode=true;target.poolViewList=[2000];target.syncPoolCards();
    const cells=card=>Array.from({length:card.source.totalCount()},(_,index)=>{
      const cell=card.source.getData(index);
      return [cell.rank,cell.count,cell.threshold];
    });
    assert.deepEqual(cells(target.poolCards[0]),[[4,4,90],[3,2,10]]);
    assert.deepEqual(cells(target.poolCards[1]),[[5,11,90],[4,10,10]]);
    assert.equal(target.summaryThreshold(1000,{rankType:5}),0);
    assert.equal(target.summaryThreshold(2000,{rankType:2}),0);
  });
  await test('local pity counts include recorded pulls even with no same-rarity drop or past the finite threshold',async()=>{
    const {state,model,page,GachaStatisticsService:stats}=harness();const {target}=page();
    state.rows=pulls([2,2,2],1000);target.beyondMode=true;
    await model.load('');target.syncPoolCards();
    assert.equal(target.poolCards[0].sinceLastFour,3);assert.equal(target.poolCards[0].sinceLastThree,3);
    const trailing=stats.buildPool(pulls([3,...new Array(12).fill(2)],1000),1000,[],8);
    assert.equal(trailing.sinceLastThree,12);
    const empty=stats.buildPool([],301,[],8);
    assert.deepEqual([empty.sinceLastFive,empty.sinceLastFour,empty.sinceLastThree],[0,0,0]);
    const standard=stats.buildPool(pulls([3,4,3],301),301,[],8);
    assert.deepEqual([standard.sinceLastFive,standard.sinceLastFour],[3,1]);
    // 槽位化后：垫数经 sinceOf 按槽位 0/1/2 读 card.sinceLastFive/Four/Three，标签走 guaranteeLabelOf
    assert.match(pageSource,/sinceLastFive/);assert.match(pageSource,/sinceLastFour/);assert.match(pageSource,/sinceLastThree/);
    assert.match(pageSource,/private sinceOf\(card: PoolCardData/);
    assert.match(pageSource,/this\.guaranteeBar\(card\.gachaType, 0\)/);
    assert.match(pageSource,/this\.guaranteeBar\(card\.gachaType, 1\)/);
    assert.match(pageSource,/this\.guaranteeBar\(card\.gachaType, 2\)/);
    assert.doesNotMatch(pageSource,/PityKnown|垫数未知/);
  });
  await test('combined avatar view uses full UP cycles, keeps the newest unresolved loss, and leaves other pools alone',async()=>{
    const {state,metadata,model,page}=harness();const {target}=page();
    state.rows=pulls([3,4,5,3,4,3,5,3,3,3,5,3,5,4,5],301);
    state.rows[12].itemId=10000023;state.rows[14].itemId=10000023;
    metadata.getGachaEvents=async()=>[{type:301,from:Date.parse('2026-10-05T00:00:00Z'),to:Date.parse('2026-10-06T00:00:00Z'),upOrange:[10000022]}];
    await model.load('');target.syncPoolCards();const card=target.poolCards[0];
    const rows=()=>plain(target.visibleSummaryItems(card).map(pull=>[pull.gachaId,target.summaryPullCount(301,pull),target.summaryThreshold(301,pull)]));
    assert.deepEqual(rows(),[['15',2,90],['13',2,90],['11',4,90],['7',4,90],['3',3,90]]);
    const before=target.summaryItemKey(301,card.summaryItems[2]);
    target.showCombinedAvatarPulls=true;
    assert.deepEqual(rows(),[['15',2,90],['11',4,180],['7',7,180]]);
    assert.notEqual(target.summaryItemKey(301,card.summaryItems[2]),before);
    const weapon={...card,gachaType:302};
    assert.equal(target.visibleSummaryItems(weapon),card.summaryItems);
    assert.equal(target.summaryPullCount(302,card.summaryItems[3]),4);
    assert.equal(target.summaryThreshold(302,card.summaryItems[3]),80);
    target.showCombinedAvatarPulls=false;
    assert.equal(target.visibleSummaryItems(card).length,5);
    assert.match(pageSource,/if \(card\.gachaType === GachaType\.AVATAR_EVENT\) \{\s*Toggle\(\{ type: ToggleType\.Button/);
  });
  await test('overview follows the Windows card order independently of query order and the selected archive',async()=>{
    const {state,model,page}=harness();
    const queryOrder=[100,200,301,302,500,1000,2000];
    state.rows=queryOrder.flatMap((type,index)=>pulls(new Array(index+1).fill(3),type));
    await model.load('');
    const archiveId=model.currentArchiveId;
    const {target}=page();
    target.syncPoolCards();
    assert.deepEqual(plain(target.poolCards.map(card=>card.gachaType)),[301,302,200,500,100]);
    target.beyondMode=true;
    target.syncPoolCards();
    assert.deepEqual(plain(target.poolCards.map(card=>card.gachaType)),[1000,2000]);
    assert.deepEqual(plain(model.stats.pools.map(pool=>pool.gachaType)),queryOrder);
    assert.equal(model.currentArchiveId,archiveId);
  });
  await test('recycled wish cells rebind the tooltip, count, layout and themed color to the current item',()=>{
    const source=fs.readFileSync(path.join(root,'components/GachaSummaryCell.ets'),'utf8').replaceAll('\r\n','\n');
    const start=source.indexOf('export class GachaSummaryCellData');
    const code=source.slice(start,source.indexOf('  @Builder',start)).replace('@Reusable\n@Component\nexport struct','export class')+'}';
    const compiled=ts.transpileModule(code,{reportDiagnostics:true,compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
    assert.equal(compiled.diagnostics.length,0);
    const icons=[];
    class MetaIconSource {attach(...args){icons.push(args);}detach(){icons.push('released');}}
    const output={};vm.runInNewContext(compiled.outputText,{exports:output,MetaIconSource,State(){},Prop(){},Watch:()=>()=>{},
      StorageProp:()=>()=>{},$r:id=>({id})});
    const cell=new output.GachaSummaryCell();
    let locale='zh_Hans';
    const palette={'app.color.success':0xff112233,'app.color.danger':0xff335577,
      'app.color.success_text':0xff556677,'app.color.danger_text':0xff778899};
    cell.getUIContext=()=>({getHostContext:()=>({resourceManager:{
      getColorSync:id=>palette[id],getStringSync:(id,...args)=>wishText(locale,id,args)}})});
    cell.aboutToReuse({item:{key:'same',list:true,name:'甲',category:'AvatarIcon',iconName:'first',time:'2026-10-05',count:0,threshold:90}});
    assert.equal(cell.displayedCount(),'—');assert.equal(cell.summaryHint,'甲 · 2026-10-05 · —');
    assert.equal(cell.progressColor(false),palette['app.color.success']);
    assert.equal(cell.progressColor(false,true),palette['app.color.success_text']);
    cell.aboutToRecycle();
    cell.aboutToReuse({item:{key:'same',list:false,name:'乙',category:'EquipIcon',iconName:'second',time:'2026-11-05',
      count:190,threshold:180,up:true,guarantee:true}});
    assert.deepEqual(icons,[['AvatarIcon','first',40,false,true],'released',['EquipIcon','second',40,false,true]]);
    assert.equal(cell.displayedCount(),'190');assert.equal(cell.item.list,false);
    assert.equal(cell.summaryHint,'乙 · 2026-11-05 · 190 抽 · 保底 · UP');
    assert.equal(cell.progressColor(true,true),palette['app.color.danger_text']);
    assert.equal(cell.progressColor(true),palette['app.color.danger']);palette['app.color.danger']=0xff123456;
    assert.equal(cell.progressColor(false),0xff123456);
    locale='en';cell.updateHint();
    assert.equal(cell.summaryHint,'乙 · 2026-11-05 · Wishes · 190 · Guaranteed · UP');
    for(const list of [true,false]){
      cell.item={...cell.item,list,time:'',count:27,up:true,guarantee:false,lost:false};cell.syncItem();
      assert.equal(cell.summaryHint,'乙 · Wishes · 27 · UP');
      cell.item={...cell.item,up:false,lost:true};cell.syncItem();
      assert.equal(cell.summaryHint,'乙 · Wishes · 27 · Not featured');
      locale='zh_Hans';cell.updateHint();assert.equal(cell.summaryHint,'乙 · 27 抽 · 非 UP');
      cell.item={...cell.item,lost:false};cell.syncItem();assert.equal(cell.summaryHint,'乙 · 27 抽');
      locale='en';
    }
    assert.equal(icons.length,3,'status, layout and locale updates reuse the same image');
    for(const dir of fs.readdirSync(path.join(root,'../resources'))){
      if(!fs.existsSync(path.join(root,'../resources',dir,'element/gacha_summary_strings.json')))continue;
      const off=wishText(dir,'gacha_off_banner',[]);
      assert.ok(off.trim());assert.notEqual(off,wishText(dir,'gacha_guaranteed',[]));
    }
    assert.match(source,/\.accessibilityText\(this\.summaryHint\)\s*\.bindTips\(this\.summaryHint,/);
    assert.match(source,/if \(this\.item\.list\) \{ this\.row\(\) \}\s*else \{ this\.tile\(\) \}/);
    assert.match(source,/if \(this\.item\.threshold > 0\) \{\s*Progress\(/);
    assert.equal((source.match(/InlineMetaIcon\(/g)??[]).length,1);assert.doesNotMatch(source,/\.visibility\(/);
  });

  await test('a reused wish icon falls back to one Unicode character, including failed decodes and same-ID replacements',async()=>{
    const component=name=>fs.readFileSync(path.join(root,'components',name+'.ets'),'utf8').replaceAll('\r\n','\n');
    const source=component('GachaSummaryCell'),meta=component('MetaIcon');
    // Execute the production icon branch and MetaIconSource. Only the native Stack and image I/O are doubled.
    const resolver=meta.slice(meta.indexOf('const META_TAG'),meta.indexOf('export interface InlineIconOptions'));
    const life=source.slice(source.indexOf('export class GachaSummaryCellData'),source.indexOf('  @Builder'))
      .replace('@Reusable\n@Component\nexport struct','export class');
    const icon=source.slice(source.indexOf('  icon() {'),source.indexOf('  @Builder\n  row()'))
      .replace('Stack() {','Stack(() => {').replace('}.width(40).height(40).borderRadius','}).width(40).height(40).borderRadius');
    const code=ts.transpileModule(resolver+life+icon+'}',{reportDiagnostics:true,compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
    assert.equal(code.diagnostics.length,0);
    const output={},reads=[],draws=[],failed=[],chain={};
    for(const method of ['width','height','backgroundColor','opacity','fontSize','fontWeight','fontColor','textAlign',
      'borderRadius','clip'])chain[method]=()=>chain;
    vm.runInNewContext(code.outputText,{exports:output,State(){},Prop(){},Watch:()=>()=>{},StorageProp:()=>()=>{},
      $r:id=>({id}),TextAlign:{Center:0},FontWeight:{Bold:1},Stack:paint=>{paint();return chain;},Column:()=>chain,
      Text:text=>{draws.push(text);return chain;},InlineMetaIcon:opts=>{draws.push(opts.frames[0].source);},
      GameDataService:{getInstance:()=>({readIcon:()=>''})},MediaCacheState:{generation:()=>1,isCurrent:n=>n===1},
      BundledIconCache:{resolve:(category,name,wanted)=>{const gate=deferred();reads.push({category,name,wanted,...gate});return gate.promise;}},
      fileUri:{getUriFromPath:file=>'file://'+file},CachedImageProbe:{report:path=>failed.push(path)},
      Logger:{warn:()=>{}},DownloadLibraryService:{getInstance:()=>({isListed:async()=>true,image:async()=>''})}});
    const cell=new output.GachaSummaryCell();
    cell.getUIContext=()=>({getHostContext:()=>undefined});
    const draw=()=>{draws.length=0;cell.icon();assert.equal(draws.length,1);return draws[0];};
    const entry=(name,iconName)=>Object.assign(new output.GachaSummaryCellData(),
      {key:'same',category:'AvatarIcon',name,iconName,rank:5,count:8});
    cell.item=entry('甲','old');cell.aboutToAppear();assert.equal(draw(),'甲');
    cell.item=entry('  𠮷光','new');cell.syncItem();assert.equal(draw(),'𠮷');
    assert.equal(reads[0].wanted(),false);
    reads[1].resolve('/new.png');await flush();assert.equal(draw(),'file:///new.png');
    reads[0].resolve('/old.png');await flush();assert.equal(draw(),'file:///new.png');
    const previous=cell.frames[0];cell.source.onImageError(previous);await flush();
    assert.equal(draw(),'𠮷');assert.deepEqual(failed,['file:///new.png']);
    cell.aboutToRecycle();cell.aboutToReuse({item:entry('🌙夜','new')});
    assert.equal(draw(),'🌙');reads[2].resolve('/new.png');await flush();
    cell.source.onImageError(previous);assert.equal(draw(),'file:///new.png');
    cell.item=entry('乙','missing');cell.syncItem();assert.equal(draw(),'乙');
    reads[3].resolve('');await flush();assert.equal(draw(),'乙');
    cell.item=entry('🌟星','');cell.syncItem();assert.equal(draw(),'🌟');
    for(const name of ['','   ','\ud83d','\ude00']){
      cell.item=entry(name,'');cell.syncItem();assert.equal(draw(),'★');
    }
    assert.equal(reads.length,4);
    cell.aboutToDisappear();
  });

  await test('100,006 summary rows stay lazy during pool switches and keep short keys on equal-count replacement',async()=>{
    const {model,page,metadata,state}=harness(),{target}=page();
    const size=100006;
    const item=index=>({gachaId:String(size-index),itemId:250001,name:'物品',rankType:3,lastPull:4,time:'2026-01-01 00:00:00',itemType:''});
    let reads=0;
    const virtual=new Proxy(new Array(size),{get(array,key){
      if(['some','filter','map','join','slice','sort','reverse'].includes(key)||key===Symbol.iterator)throw Error('eager summary scan');
      if(typeof key==='string' && /^\d+$/.test(key)){reads++;return item(Number(key));}
      return Reflect.get(array,key);
    }});
    target.beyondMode=true;target.onPoolAreaChange(375,720);target.summaryInnerWidth=282;
    const source={gachaType:1000,totalCount:size,threeStarCount:size,summaryItems:virtual,fiveDetails:virtual,
      hasUpMark:false,combinedItems:[],typeName:'fixture'};
    model.stats={archiveId:2,revision:10,pools:[source]};model.currentPoolType=1000;target.syncPoolCards();
    const card=target.poolCards[0],key=card.key;
    assert.equal(card.source.totalCount(),size);assert.equal(reads,0);assert.ok(key.length<64);
    assert.equal(target.summaryColumns(),6);assert.equal(target.summaryHeight(card,true),348);
    assert.equal(target.summaryHeight(card,false),336);
    target.summaryInnerWidth=90;assert.equal(target.summaryColumns(),1);
    target.summaryInnerWidth=91;assert.equal(target.summaryColumns(),2);
    for(let i=0;i<60;i++){model.currentPoolType=i%2===0?2000:1000;target.syncPoolCards();}
    assert.equal(reads,0);assert.equal(target.poolCards[0].key,key);
    metadata.iconOfBeyondId=()=> 'UI_ItemIcon_250001';metadata.displayNameOfItem=()=> '末条';
    assert.match(card.source.getData(size-1).key,/^1_/);assert.equal(reads,1);
    model.stats={archiveId:2,revision:11,pools:[source]};target.syncPoolCards();assert.notEqual(target.poolCards[0].key,key);
    const next=target.poolCards[0].key;model.stats.archiveId=4;target.syncPoolCards();assert.notEqual(target.poolCards[0].key,next);
    assert.equal(reads,1);
    let images=0,names=0;
    metadata.iconOfBeyondId=()=>{images++;return 'UI_ItemIcon_250001';};
    metadata.displayNameOfItem=()=>{names++;return '新标题';};
    const cell=card.source.getData(0);
    assert.equal(images,1);assert.equal(names,1);assert.equal(cell.name,'新标题');assert.equal(cell.category,'BeyondItemIcon');
    assert.equal(cell.iconName,'UI_ItemIcon_250001');assert.equal(cell.count,4);assert.equal(cell.time,'2026-01-01 00:00:00');
    const gridKey=target.poolCards[0].key;target.poolViewList=[1000];target.syncPoolCards();
    assert.notEqual(target.poolCards[0].key,gridKey);assert.equal(target.poolCards[0].source.getData(0).list,true);
    assert.equal(state.detailReads.length,0);
  });
  await test('statistics publications reset a combined avatar source without conflating mode, language and equal totals',async()=>{
    const {model,page,state,metadata}=harness(),{target}=page();
    state.rows=pulls([5,3,5,4,5],301);
    metadata.getGachaEvents=async()=>[{type:301,from:Date.parse('2026-10-05T00:00:00Z'),to:Date.parse('2026-10-06T00:00:00Z'),upOrange:[10000022]}];
    await model.load('');target.syncPoolCards();
    const original=target.poolCards[0];assert.equal(original.source.totalCount(),3);
    target.showCombinedAvatarPulls=true;target.syncPoolCards();const combined=target.poolCards[0];
    assert.equal(combined.source.totalCount(),2);assert.notEqual(combined.key,original.key);
    const unchanged=combined.key;metadata.getGachaEvents=async()=>[];await model.reloadStats();target.syncPoolCards();
    const current=target.poolCards[0];assert.equal(current.totalCount,original.totalCount);
    assert.notEqual(current.key,unchanged);assert.equal(current.source.totalCount(),1);assert.equal(current.hasUpMark,false);
    target.appliedLocaleVersion++;target.syncPoolCards();assert.notEqual(target.poolCards[0].key,current.key);
    assert.equal(target.summaryHeight(current,true),40);assert.equal(target.summaryHeight(current,false),64);
  });
  await test('wide overview fits complete cards down to the compact tablet threshold and preserves desktop scroll below it',()=>{
    const {page}=harness();const {target}=page();
    target.poolCards=[301,302,200,500].map(gachaType=>({gachaType}));
    target.onPoolAreaChange(839.9,650);
    assert.equal(target.isWide,false);
    for(const [width,cardWidth] of [[840,302],[900,302],[1167,302],[1168,272],[1200,280],[1288,302],[1368,322]]){
      target.onPoolAreaChange(width,650);
      assert.equal(target.isWide,true);
      assert.equal(target.widePoolCardWidth(),cardWidth);
    }
    target.poolCards=target.poolCards.slice(0,3);
    for(const width of [880,900,929.78,930,969.99]){
      target.onPoolAreaChange(width,650);
      const card=target.widePoolCardWidth();
      assert.ok(card>=272 && card*3+2*16+2*16<=width);
      assert.ok(width-(card*3+64)<3,'no partially clipped third pool on MatePad');
    }
    target.onPoolAreaChange(970,480);
    for(const width of [0,-10,NaN,Infinity])target.onPoolAreaChange(width,0);
    assert.equal(target.areaWidth,970);assert.equal(target.areaHeight,480);assert.equal(target.isWide,true);
    target.onPoolAreaChange(970,NaN);assert.equal(target.areaHeight,480);
    assert.equal(target.widePoolCardWidth(),302);
    target.onPoolAreaChange(1000,480);
    assert.equal(target.widePoolCardWidth(),312);
    assert.equal(target.areaHeight,480);
    const overview=method('poolCardsArea');
    assert.match(overview,/else if \(this\.isWide\) \{\s*Scroll\(\) \{\s*Row\(\{ space: POOL_CARD_GAP \}\) \{\s*ForEach\(this\.poolCards/);
    assert.match(overview,/\.scrollable\(ScrollDirection\.Horizontal\)/);
    assert.match(overview,/else \{\s*Column\(\{ space: 10 \}\) \{\s*ForEach\(this\.poolCards/);
    assert.doesNotMatch(pageSource,/POOL_FOUR_COLUMN_VP|MAX_POOL_COLUMNS|poolRows\(|poolColumnsFor\(|gapSlots\(/);
  });
  await test('overview counters and statistics use content-sized rows inside the page scroll',()=>{
    const card=pageSource.slice(pageSource.indexOf('  poolCard(card: PoolCardData)'),pageSource.indexOf('  poolCardsArea()'));
    assert.doesNotMatch(card,/\b(?:Grid|GridItem)\(/);
    assert.match(card,/Row\(\{ space: 5 \}\) \{\s*if \(card\.gachaType !== GachaType\.UGC_STANDARD\) \{\s*this\.guaranteeBar/);
    assert.match(card,/if \(!this\.showsRatio\(card\.gachaType\)\) \{\s*Row\(\{ space: 4 \}\)/);
    assert.match(card,/\.layoutWeight\(1\)\s*\.height\(64\)/);
    assert.match(card,/if \(this\.isWide\) \{\s*Column\(\) \{ this\.summaryArea\(card\) \}[\s\S]*?\.layoutWeight\(1\)[\s\S]*?else \{\s*this\.summaryArea\(card\)/);
    assert.doesNotMatch(card,/Scroll\(\)/,'each summary now owns its vertical scrolling viewport');
    const viewport=method('summaryViewport');
    assert.match(viewport,/LazyForEach\(card\.source/);assert.match(viewport,/GachaSummaryCell\(/);
    assert.match(viewport,/NestedScrollMode\.SELF_FIRST/);assert.match(viewport,/this\.summaryHeight\(card, card\.list/);
    assert.match(viewport,/\.lanes\(card\.list \? 1 : this\.summaryColumns\(\)/);
    assert.match(viewport,/\.reuseId\(cell\.list \? cell\.rowLayout : cell\.tileLayout/);
    assert.doesNotMatch(viewport,/\bForEach\(/);
    const grid=fs.readFileSync(path.join(root,'components/WishRefreshDialog.ets'),'utf8');
    assert.match(pageSource,/\$\{item\.rank\}:\$\{item\.count\}/);
    assert.match(grid,/\(item: WishPreviewItem\): string => item\.key/);
    assert.match(pageSource,/\.bindContentCover\(this\.refreshVisible/);
    assert.doesNotMatch(pageSource,/\.progressPanel\(\)|showProgressDetailDialog|recentItems\.slice\(-40\)/);
    assert.match(pageSource,/\$\{o\.failed\}_\$\{o\.errorText\}/);
    assert.match(card,/\.height\(this\.isWide \? LayoutPolicy\.matchParent : LayoutPolicy\.wrapContent\)/);
  });
  await test('the fifth pivot mounts the offline featured history in its own viewport',()=>{
    assert.match(pageSource,/if \(!this\.beyondMode && this\.pivotIndex === 4[^\{]*\{\s*Column\(\) \{\s*WishHistoryPage\(\{ embedMode: true, showHeader: false, routeVisible: this\.routeVisible,\s*embeddedBack: this\.embeddedBack, backIndex: 1 \}\)\s*\}\.width\('100%'\)\.layoutWeight\(1\)\s*\} else \{\s*Scroll\(\)/);
    assert.match(pageSource,/this\.pivotIndex === 4 && !this\.vm\.isPreparingImport && !this\.vm\.isRefreshing/);
    assert.match(pageSource,/this\.pivotIndex === 5\) \{\s*this\.distributionPanel\(\)/);
    assert.doesNotMatch(pageSource,/countdownSection/);
    const routes=JSON.parse(fs.readFileSync(path.join(root,'../resources/base/profile/main_pages.json'),'utf8'));
    assert.ok(routes.src.includes('pages/WishHistoryPage'));
  });
  await test('production view-model and model graph pass strict host types with explicit service/platform doubles',strictModelTypes);
  await test('legacy UIGF exports need one explicit UID and repeated selection or account changes never expand it',async()=>{
    const {page,model,state}=harness();await model.load('');const {target}=page();
    target.prepareUigfExport();assert.deepEqual(Array.from(model.exportUids),[A,B]);
    target.chooseExportVersion(3);assert.equal(model.exportVersion,'v3.0');assert.deepEqual(Array.from(model.exportUids),[]);
    target.changeUigfSelection(C,true,false);assert.equal(model.exportUids.length,0);
    target.changeUigfSelection(A,true,false);target.changeUigfSelection(B,true,false);
    assert.deepEqual(Array.from(model.exportUids),[B]);
    target.chooseExportVersion(6);assert.equal(model.exportVersion,'v2.2');assert.deepEqual(Array.from(model.exportUids),[B]);
    model.isTransferring=true;target.chooseExportVersion(0);target.changeUigfSelection(B,false,false);
    assert.equal(model.exportVersion,'v2.2');assert.deepEqual(Array.from(model.exportUids),[B]);
    model.isTransferring=false;target.chooseExportVersion(0);assert.deepEqual(Array.from(model.exportUids),[B]);
    model.setAllUids(false,true);assert.deepEqual(Array.from(model.exportUids),[A,B]);
    model.setAllUids(false,false);assert.equal(model.exportUids.length,0);
    assert.equal(state.pickerCalls,0);assert.equal(state.importCalls,0);
  });
  await test('wish toolbar and Settings share one review, busy dismissals wait and native close releases the preparation',async()=>{
    for(const settings of [false,true]){
      const {model,page,state}=harness();await model.load('');const {target}=page();target.transferOnly=settings;
      state.text=uigfFile(A);await target.uigfImport();target.onTransferPanelChanged();
      assert.equal(target.showImportPreview,true);assert.equal(target.showUigfSheet,!settings);
      const retained=model.preparedImport;let dismissed=0;const close={dismiss(){dismissed++;}};
      model.isTransferring=true;target.dismissUigfSheet(close);assert.equal(dismissed,0);assert.equal(model.preparedImport,retained);
      model.isTransferring=false;
      if(settings)target.cancelUigfReview();else target.dismissUigfSheet(close);
      target.onTransferPanelChanged();
      assert.equal(dismissed,settings?0:1);assert.equal(target.showUigfSheet,false);assert.equal(target.showImportPreview,false);
      assert.equal(model.preparedImport,undefined);assert.equal(retained.archives.size,0);
      target.prepareUigfExport();target.onTransferPanelChanged();assert.equal(target.showUigfSheet,!settings);
      target.cancelUigfReview();target.onTransferPanelChanged();
      assert.equal(model.exportUids.length,0);assert.equal(target.showExportOptions,false);
      assert.equal(state.importCalls,0);assert.equal(state.writes.length,0);
    }
  });
  await test('Settings uses the same offline UIGF review and versioned export without loading pool details',async()=>{
    const settings=fs.readFileSync(path.join(root,'pages/SettingPage.ets'),'utf8');
    assert.match(settings,/GachaLogPage\(\{ transferOnly: true \}\)/);
    assert.match(settings,/\.bindSheet\(\$\$this\.showUigfTransfer/);
    const {state,model,page,metadata}=harness([]);
    const {target}=page();target.transferOnly=true;
    metadata.ensureIconMaps=async()=>assert.fail('file panel cannot preload icon metadata');
    model.reloadStats=async()=>assert.fail('file panel cannot rebuild pool statistics');
    target.aboutToAppear();await flush();
    assert.equal(target.initialized,true);assert.deepEqual(state.detailReads,[]);
    target.onLocaleChanged();await flush();
    state.text=uigfFile(C);
    await target.uigfImport();assert.equal(target.showImportPreview,true);
    assert.equal(state.created.length,0);
    await target.confirmUigfImport();
    assert.deepEqual(state.created,[C]);assert.equal(target.showImportPreview,false);
    assert.equal(model.archives[0].uid,C);
    target.prepareUigfExport();
    target.chooseExportVersion(1);assert.equal(model.exportVersion,'v4.1');
    for(const bad of [-1,0.5,7,NaN])target.chooseExportVersion(bad);
    assert.equal(model.exportVersion,'v4.1');
    target.chooseExportVersion(0);await target.uigfExport();
    assert.equal(String(JSON.parse(state.writes[0]).hk4e[0].uid),C);
    assert.equal(state.refreshCalls.length+state.urlCalls.length,0);
    assert.equal(target.syncs,0);
    target.aboutToDisappear();
  });
  await test('page UID checkboxes require confirmation and selected v4.2 export includes only checked archives',async()=>{
    const {state,model,page}=harness([]);const {target}=page();const source=JSON.parse(uigfFile(A));source.hk4e.push(JSON.parse(uigfFile(B)).hk4e[0]);state.text=JSON.stringify(source);
    await target.uigfImport();assert.equal(state.created.length,0);assert.equal(state.opens,state.closes,'preview does not retain an open input handle');target.changeUigfSelection(A,false,true);
    await target.confirmUigfImport();assert.deepEqual(state.archives.map(row=>row.uid),[B]);assert.equal(state.parseCalls,1);assert.equal(model.gameAccountUid,'');
    state.text=uigfFile(A);state.statCalls=0;await target.uigfImport();await target.confirmUigfImport();target.prepareUigfExport();target.changeUigfSelection(A,false,false);await target.uigfExport();
    assert.deepEqual(JSON.parse(state.writes[0]).hk4e.map(row=>String(row.uid)),[B]);assert.equal(state.parseCalls,2);
  });
  await test('cancel, a changed account and a canceled replacement picker cannot leave an old preview armed',async()=>{
    const {state,model,page}=harness([]);const {target}=page();state.text=uigfFile(C);await target.uigfImport();model.clearImport();target.showImportPreview=false;await target.confirmUigfImport();assert.equal(state.created.length,0);
    state.statCalls=0;await target.uigfImport();target.isLoggedIn=true;target.currentUid=A;target.onLoginStateChanged();await flush();assert.equal(target.showImportPreview,false);await target.confirmUigfImport();assert.equal(state.created.length,0);
    state.statCalls=0;await target.uigfImport();const gate=deferred();state.nextPicker=gate;const pending=target.uigfImport();gate.resolve([]);await pending;assert.equal(model.importPreview.archiveCount,0);assert.equal(target.showImportPreview,false);await target.confirmUigfImport();assert.equal(state.created.length,0);
  });
  await test('an input close failure clears its prepared confirmation instead of leaving a failed import armed',async()=>{
    const {state,model,page}=harness([]);const {target,toasts}=page();state.text=uigfFile(C);state.closeError=true;await target.uigfImport();
    assert.equal(state.created.length,0);assert.equal(model.importPreview.archiveCount,0);assert.equal(target.showImportPreview,false);assert.equal(model.isTransferring,false);assert.match(toasts[0],/无法读取或后台解析失败/);
  });
  await test('page exposes local controls without a login branch and binds refresh to the separate account',()=>{
    assert.doesNotMatch(pageSource,/loginGuide\(/);
    const rootView=method('build');
    assert.match(rootView,/if \(this\.transferOnly\)\s*\{\s*this\.transferContent\(\)\s*\} else \{\s*this\.gachaContent\(\)/);
    assert.doesNotMatch(rootView + method('transferContent'),/if \(!this\.isLoggedIn\)/);
    const build=method('gachaContent');assert.match(build,/PageToolbar\(\{ leading: \(\): void => this\.toolbarLeading\(\), trailing:/);
    assert.match(build,/PageToolbar\(\{ leading: \(\): void => this\.compactToolbar\(\)/);
    assert.doesNotMatch(build,/if \(!this\.isLoggedIn\)|localArchiveControls/);
    assert.match(method('toolbarActions'),/\.enabled\(this\.isLoggedIn && this\.vm\.gameAccountUid\.length > 0/);
    const picker=method('archivePicker');
    assert.match(picker,/Select\(this\.archiveOptions\(\)\)/);
    assert.match(picker,/\.font\(\{ size: 13 \}\)\.borderRadius\(6\)/);
    assert.match(picker,/\.value\(this\.vm\.currentUid\)/);
    assert.match(picker,/\.accessibilityDescription\(this\.vm\.currentUid\)/);
    assert.match(method('uigfImport'),/await this\.vm\.prepareImportFile\(uris\[0\]\)/);
    assert.match(fs.readFileSync(path.join(root,'viewmodel/GachaLogViewModel.ets'),'utf8'),/this\.reloadCommitted\(result\.uid, includeStats\)/);
    assert.doesNotMatch(fs.readFileSync(path.join(root,'viewmodel/GachaLogViewModel.ets'),'utf8'),/getOrCreateArchive/);
  });
  await test('a system paste only fills the current wish draft and never submits it',async()=>{
    const {state,page}=harness();const {target,toasts}=page();
    const value='https://example.invalid/?authkey=sample';
    state.clipboard=value;
    await target.importFromClipboard(0);assert.equal(state.clipReads,undefined);
    target.archiveActions().find(item=>item.value==='app.string.wish_url_menu').action();
    assert.equal(target.showUrlInput,true);assert.equal(state.clipReads,undefined);
    await target.importFromClipboard(1);assert.equal(state.clipReads,undefined);
    assert.equal(toasts.at(-1),'app.string.paste_denied');
    await target.importFromClipboard(0);assert.equal(target.urlInput,value);assert.equal(state.clipReads,1);
    assert.equal(state.urlCalls.length,0);assert.equal(toasts.join('').includes('sample'),false);
    for(const text of ['https://example.invalid/?authkey=','other text','http://example.invalid/?authkey=sample']){
      state.clipboard=text;await target.importFromClipboard(0);assert.equal(target.urlInput,value);
      assert.equal(toasts.at(-1),'app.string.wish_url_invalid');
    }
    state.clipError=true;await target.importFromClipboard(0);assert.equal(toasts.at(-1),'app.string.ui_read_failed');
    target.closeUrlInput();assert.equal(target.urlInput,'');assert.equal(target.showUrlInput,false);
    assert.match(pageSource,/PasteButton\(\)[\s\S]+?this\.importFromClipboard\(result\)/);
    assert.match(pageSource,/\.type\(InputType\.Password\).*enableAutoFill\(false\)/);
    assert.doesNotMatch(fs.readFileSync(path.join(root,'../module.json5'),'utf8'),/ohos\.permission\.READ_PASTEBOARD/);
  });
  await test('late paste cannot cross manual edits, cancellation, user changes, archive changes or detach',async()=>{
    for(const operation of ['edit','close','logout','archive','detach']){
      const {state,page}=harness(),{target}=page();
      target.showUrlInput=true;state.clipGate=deferred();state.clipboard='https://example.invalid/?authkey=sample';
      const read=target.importFromClipboard(0);await target.importFromClipboard(0);
      assert.equal(state.clipReads,1);assert.equal(target.readingUrl,true);
      if(operation==='edit')target.editUrl('typed manually');
      if(operation==='close'){target.closeUrlInput();target.showUrlInput=true;}
      if(operation==='logout')target.onLoginStateChanged();
      if(operation==='archive')await target.chooseLocalArchive(1);
      if(operation==='detach')target.aboutToDisappear();
      state.clipGate.resolve();await read;
      assert.equal(target.urlInput,operation==='edit'?'typed manually':'');
      assert.equal(target.readingUrl,false);assert.equal(state.urlCalls.length,0);
    }
  });
  await test('toolbar menu keeps offline import and export enabled and ratio tabs are per-pool',async()=>{
    const {model,page}=harness();
    await model.load('');
    const {target}=page();
    assert.equal(target.isLoggedIn,false);
    const menu=target.archiveActions();
    assert.equal(menu.find(action=>action.value==='app.string.uigf_import').enabled,true);
    assert.equal(menu.find(action=>action.value==='app.string.uigf_export').enabled,true);
    target.setRatio(301,true);
    assert.equal(target.showsRatio(301),true);
    assert.equal(target.showsRatio(302),false);
    target.setRatio(302,true);
    target.setRatio(301,false);
    assert.deepEqual(plain(target.ratioPools),[302]);
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
