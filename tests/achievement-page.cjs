// Production AchievementPage handlers and UIAF models; only native UI/files and service I/O are doubles.
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),test=require('node:test');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const root=path.resolve(__dirname,'../entry/src/main/ets');
const source=fs.readFileSync(path.join(root,'pages/AchievementPage.ets'),'utf8').replace(/\r\n/g,'\n');
const plain=value=>JSON.parse(JSON.stringify(value));
const deferred=()=>{let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b;});return {promise,resolve,reject};};
const turn=()=>new Promise(resolve=>setImmediate(resolve));
const strings=new Map();
const base=path.join(root,'../resources/base/element');
for(const name of fs.readdirSync(base).filter(name=>name.endsWith('.json'))){
  const file=JSON.parse(fs.readFileSync(path.join(base,name),'utf8').replace(/^\uFEFF/,''));
  for(const row of file.string??[])strings.set('app.string.'+row.name,row.value);
}
function format(resource){
  if(typeof resource==='string')return resource;
  assert.ok(strings.has(resource.id),resource.id);
  return strings.get(resource.id).replace(/%(\d+)\$[sd]/g,(_,pos)=>String(resource.args[Number(pos)-1]));
}
function harness(preferences=new Map()){
  const state={archives:[{id:11,name:'主档案',isSelected:true},{id:22,name:'备用',isSelected:false}],records:new Map(),groups:[],
    calls:[],toasts:[],dialogs:[],scrolls:[],focus:[],reviews:[],strategy:0,opens:[],closes:0,writes:[],allocations:[],selects:[],saves:[],timers:new Map(),timerId:0,
    input:'',clipboard:'',clipboardReads:0,copies:[],links:[],choice:1,readCount:0,scrollTargets:[],
    groupReads:0,rowUpdates:[],listUpdates:0,published:0,restoreVersion:0,restoring:false,toolScrolls:[]};
  const modules=new Map();
  const pool={Task:class{
    constructor(run,...args){this.run=run;this.args=args;}
    static isCanceled(){return false;}
  },async execute(task){
    state.workerCalls=(state.workerCalls||0)+1;
    if(state.workerGate)await state.workerGate.promise;
    return state.workerOutput??task.run(...task.args);
  },cancel(){state.cancelled=(state.cancelled||0)+1;}};
  const logicModule=file=>{
    if(modules.has(file))return modules.get(file);
    const raw=fs.readFileSync(path.join(root,file+'.ets'),'utf8').replace(/^@Concurrent\s*$/gm,'');
    const compiled=ts.transpileModule(raw,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
    assert.equal(compiled.diagnostics.length,0,file);const exports={};
    vm.runInNewContext(compiled.outputText,{exports,Float64Array,ArrayBuffer,setTimeout,clearTimeout,Error,KeyType:{Down:0},require:id=>{
      if(id==='@kit.InputKit')return {KeyCode:{KEYCODE_ESCAPE:2070,KEYCODE_F:2022}};
      if(id==='@kit.ArkTS')return {taskpool:pool};
      if(id.endsWith('/AchievementService'))return {AchievementService:service};
      if(id.endsWith('/PreferencesStore'))return {PreferencesStore:{
        isReady:()=>!state.prefsUnavailable,
        getString(key,fallback){if(state.prefsError)throw Error('read');return preferences.get(key)??fallback;},
        setString(key,value){if(state.prefsError)throw Error('write');preferences.set(key,value);},
      }};
      if(id.endsWith('/Logger'))return {Logger:{warn(){}}};
      assert.ok(id.startsWith('.'));return logicModule(path.posix.normalize(path.posix.join(path.posix.dirname(file),id)));
    }});
    modules.set(file,exports);return exports;
  };
  const model=logicModule('model/AchievementData');
  const service={
    isArchiveVersionCurrent:version=>!state.restoring&&version===state.restoreVersion,
    guideUrl(name,hoyolab){return {name,hoyolab};},
    async getArchives(){const snapshot=state.archives.map(archive=>({...archive,restoreVersion:state.restoreVersion}));if(state.archiveGate)await state.archiveGate.promise;return snapshot;},
    async getRecords(id,expected){
      assert.equal(expected.id,id);state.expectedRead=expected;state.calls.push(['read',id]);const snapshot=new Map(state.records.get(id)??[]);if(state.recordGate){const gate=state.recordGate;state.recordGate=undefined;await gate.promise;}return snapshot;},
    async knownAchievementIds(){return new Set(state.groups.flatMap(group=>group.entries.map(row=>row.id)));},
    async getCategoryStats(id,records){state.groupReads++;return state.groups.map(category=>{const stats=new model.AchievementStats();for(const entry of category.entries){stats.total++;stats.primogemsTotal+=entry.reward;if(model.AchievementRecord.isDone(records.get(entry.id))){stats.done++;stats.primogemsEarned+=entry.reward;}}return {category,stats};});},
    async selectArchive(id){state.calls.push(['select',id]);if(state.selectionGate)await state.selectionGate.promise;state.archives=state.archives.map(archive=>({...archive,isSelected:archive.id===id}));},
    async createArchive(name){state.calls.push(['create',name]);if(state.archives.some(archive=>archive.name===name))throw Error('已存在同名档案');const id=Math.max(0,...state.archives.map(archive=>archive.id))+1;state.archives.push({id,name,isSelected:false});await service.selectArchive(id);},
    async deleteArchive(id){state.calls.push(['delete',id]);state.archives=state.archives.filter(archive=>archive.id!==id);state.records.delete(id);if(state.archives.length)state.archives[0].isSelected=true;},
    async setCompleted(id,achId,done,expected,reviewed){
      state.calls.push(['complete',id,achId,done]);
      if(state.completionGate)await state.completionGate.promise;
      if(state.restoring||expected.restoreVersion!==state.restoreVersion||reviewed.restoreVersion!==state.restoreVersion){
        throw new model.AchievementRestoreConflict(state.restoring);
      }
      if(state.writeError)throw Error('fixture write failure');
      const records=new Map(state.records.get(id)??[]),prior=records.get(achId);
      const owner=state.archives.find(item=>item.id===id);
      if(reviewed.version!==page.dataVersion||expected.id!==id||!owner||owner.isSelected!==expected.isSelected||
        !model.UiafChanges.equal(prior,reviewed.record))throw Error('changed');
      const saved=Object.assign(new model.AchievementRecord(),{
        archiveId:id,achId,current:prior?.current??0,status:done?3:0,timestamp:done?(state.time??1700000100):0,
      });
      records.set(achId,saved);state.records.set(id,records);
      const result=new model.AchievementCompletion(page.dataVersion+1,saved);
      state.published++;
      if(!state.delayNotification){page.dataVersion=result.version;page.onArchivesChanged();}
      state.afterCompletion?.(result);
      return result;
    },
    async commitUiaf(id,incoming,strategy,archive,reviewed,known,current,report){
      if(state.restoring||archive.restoreVersion!==state.restoreVersion)throw new model.AchievementRestoreConflict(state.restoring);
      assert.equal(archive.id,id);assert.ok(reviewed);assert.equal(known.size,5);
      if(state.writeFlow)await state.writeFlow(current,report);
      if(current&&!current())throw Error('cancelled');
      state.calls.push(['import',id,strategy,state.closes]);
      const rows=model.UiafCodec.merge(state.records.get(id)??new Map(),incoming,strategy);
      state.records.set(id,new Map(rows.map(record=>[record.achId,record])));
      const counts=new model.UiafChanges();counts.describe(reviewed,incoming,strategy,known);
      return Object.assign(counts,{ok:true,message:'导入完成'});
    },
    async exportUiaf(id,expected){
      assert.equal(expected.id,id);state.expectedExport=expected;state.calls.push(['export',id]);return state.exportText??model.UiafCodec.export([...(state.records.get(id)??new Map()).values()],'page-host',1700000000);},
  };
  const picker={DocumentSelectOptions:class{},DocumentSaveOptions:class{},DocumentViewPicker:class{
    async select(options){state.selects.push(options);return state.selectGate?state.selectGate.promise:['/picked.json'];}
    async save(options){state.saves.push(options);return state.saveGate?state.saveGate.promise:['/export.json'];}
  }};
  const fileIo={OpenMode:{READ_ONLY:1,READ_WRITE:2},async open(uri,mode){state.opens.push([uri,mode]);return {fd:1};},
    async stat(){if(state.exportBytes!==undefined)return {size:state.exportBytes};
      state.readCount++;return {size:state.readCount>1&&state.afterSize!==undefined?state.afterSize:state.statSize??Buffer.byteLength(state.input)};},
    async read(fd,buffer){new Uint8Array(buffer).set(state.bytes??Buffer.from(state.input));return state.shortRead?buffer.byteLength-1:buffer.byteLength;},
    async truncate(){state.exportBytes=0;},async fsync(){},
    async write(fd,buffer){assert.ok(buffer instanceof ArrayBuffer);const bytes=Buffer.from(buffer);state.exportBytes+=bytes.byteLength;
      state.writes.push(bytes.toString('utf8'));return state.shortWrite?bytes.byteLength-1:bytes.byteLength;},async close(){state.closes++;}};
  let logic=source.slice(0,source.indexOf('  build() {'))+'\n}';
  logic=logic.replace(/^@Component\n/m,'').replace('export struct AchievementPage','export class AchievementPage');
  const compiled=ts.transpileModule(logic,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);const module={exports:{}};
  vm.runInNewContext(`(function(require,module,exports){${compiled.outputText}\n})`,{
    ScrollAlign:{CENTER:'center'},
    Scroller:class{
      scrollToIndex(index,smooth,align){state.scrolls.push(index);state.scrollTargets.push([this,index,smooth,align]);}
      scrollTo(options){state.toolScrolls.push([this,options.yOffset,options.animation]);}
    },
    PasteButtonOnClickResult:{SUCCESS:0,TEMPORARY_AUTHORIZATION_FAILED:1},State(){},Prop(){},StorageProp:()=>()=>{},Watch:()=>()=>{},$r:(id,...args)=>({id,args}),Error,Date,
    setTimeout(fn){const id=++state.timerId;state.timers.set(id,fn);return id;},clearTimeout(id){state.timers.delete(id);},
    ArrayBuffer:class extends ArrayBuffer{constructor(size){state.allocations.push(size);super(size);}},
  })(id=>{
    if(id.endsWith('/AchievementData'))return model;
    if(id.endsWith('/DesktopNavigation'))return logicModule('common/DesktopNavigation');
    if(id.endsWith('/AchievementListViewModel'))return logicModule('viewmodel/AchievementListViewModel');
    if(id.endsWith('/AchievementLayoutService'))return logicModule('service/AchievementLayoutService');
    if(id.endsWith('/AchievementImportViewModel'))return logicModule('viewmodel/AchievementImportViewModel');
    if(id.endsWith('/AchievementService'))return {AchievementService:service};
    if(id.endsWith('/SimpleDataSource')){
      const {SimpleDataSource}=logicModule('components/SimpleDataSource');
      return {SimpleDataSource:class extends SimpleDataSource{
        constructor(rows){super(rows);this.registerDataChangeListener({
          onDataChange:index=>state.rowUpdates.push(index),onDataReloaded:()=>state.listUpdates++,
        });}
        get rows(){return this.getItems();}
      }};
    }
    if(id.endsWith('/UiSurface'))return {UiSurface:{dialogMaterial:()=>undefined}};
    if(id==='@kit.CoreFileKit')return {fileIo,picker};
    if(id.endsWith('/ExchangeDestination'))return {ExchangeDestination:{enabled:()=>false,save:async(format,doc,current)=>{assert.equal(format,'UIAF');assert.ok(current());return false;}}};
    if(id.endsWith('/JsonDocument'))return {JsonDocument:require('./helpers/json-document.cjs')(fileIo,state.allocations)};
    if(id==='@kit.BasicServicesKit')return {pasteboard:{
      MIMETYPE_TEXT_PLAIN:'text/plain',createData:(mime,text)=>({mime,text}),
      getSystemPasteboard:()=>({
        getData:async()=>{state.clipboardReads++;if(state.clipboardGate)await state.clipboardGate.promise;return {getPrimaryText:()=>state.clipboard};},
        setData:async data=>{state.copies.push(data);if(state.copyGate)await state.copyGate.promise;},
      })}};
    throw Error('Unexpected runtime dependency '+id);
  },module,module.exports);
  const page=new module.exports.AchievementPage();page.attached=true;
  const selectMode=page.selectUiafStrategy.bind(page);
  page.selectUiafStrategy=review=>{
    assert.equal(state.closes,state.opens.length,'review holds no file descriptor');
    state.reviews.push(review);
    const promise=selectMode(review);
    if(!state.manualReview){page.dismissUiafReview(state.strategy);page.finishUiafReview();}
    return promise;
  };
  page.getUIContext=()=>({getFocusController:()=>({requestFocus:id=>state.focus.push(id)}),getHostContext:()=>({
    resourceManager:{getStringSync:id=>format({id,args:[]})},
    openLink:async link=>{state.links.push(link);if(state.linkGate)await state.linkGate.promise;},
  }),getPromptAction:()=>({showToast:options=>state.toasts.push(format(options.message)),showDialog:async options=>{state.dialogs.push(options);return state.dialogGate?state.dialogGate.promise:{index:state.choice};}})});
  const entry=(id,name,desc,ver,order,daily=false)=>Object.assign(new model.AchievementEntry(),{id,name,canonicalName:name,desc,ver,order,reward:5,isDailyQuest:daily});
  state.groups=[Object.assign(new model.AchievementCategory(),{id:1,name:'第一类',entries:[entry(101,'动物园大亨','捕捉30只动物','1.0',1),entry(102,'动物园大亨','捕捉300只动物','1.0',2)]}),
    Object.assign(new model.AchievementCategory(),{id:2,name:'第二类',entries:[entry(201,'「你好，朋友！」','完成每日委托','2.0',3,true),entry(202,'Adventure','Visit Mondstadt','3.3',4)]}),
    Object.assign(new model.AchievementCategory(),{id:3,name:'第三类',entries:[entry(301,'终点','完成挑战','7.2',5)]})];
  const record=(archiveId,achId,status,timestamp=1700000000,current=0)=>Object.assign(new model.AchievementRecord(),{archiveId,achId,status,timestamp,current});
  state.records.set(11,new Map([[101,record(11,101,3,1700000000)],[102,record(11,102,1,0,31)],[301,record(11,301,2,1700000002)]]));
  return {page,state,model,service,record,EmbeddedBack:logicModule('common/DesktopNavigation').EmbeddedBack,
    flushSearch(){for(const callback of state.timers.values())callback();state.timers.clear();}};
}
const uiaf=rows=>JSON.stringify({info:{uiaf_version:'v1.1'},list:rows});
(async()=>{
  await test('failed archive list, record and metadata reads are recoverable without presenting a new archive',async()=>{
    for(const fault of ['headers','records','groups','empty']){
      const h=harness(),{page,service,state}=h;
      const method=fault==='headers'?'getArchives':fault==='records'?'getRecords':'getCategoryStats';
      const read=service[method];
      service[method]=async()=>{if(fault==='empty')return [];throw Error('temporary storage failure');};
      await page.reload();
      assert.equal(page.readFailed,true,fault);assert.equal(page.loading,false);
      assert.equal(page.currentArchiveId,-1);assert.equal(page.listVm,undefined);
      assert.equal(page.entrySource.rows.length,0);
      assert.equal(page.pageActions().find(action=>action.value.id==='app.string.ach_add_archive').enabled,false);
      page.newName='unavailable';await page.createArchive();
      assert.equal(state.calls.some(call=>call[0]==='create'),false);
      assert.deepEqual(state.toasts,[]);
      service[method]=read;
      const retry=page.retryRead();
      retry();retry();await turn();
      assert.equal(page.readFailed,false);assert.equal(page.currentArchiveId,11);
      assert.equal(page.loading,false);assert.equal(page.stats.total,5);
      const sequence=page.archiveSequence;
      retry();assert.equal(page.archiveSequence,sequence);
    }
    assert.match(source,/else if \(this\.readFailed && this\.currentArchiveId < 0\)[\s\S]*?else if \(this\.currentArchiveId < 0\)/);
    assert.match(source,/\.onClick\(this\.retryRead\(\)\)/);
    assert.match(source,/\.select\(row\.completed\)\.enabled\(!this\.busy && !this\.readFailed\)/);
  });
  await test('a failed refresh retains only the current archive read-only, including old menus and direct calls',async()=>{
    for(const fault of ['getArchives','getRecords','getCategoryStats']){
      const {page,state,service}=harness();await page.reload();
      const snapshot=page.listVm,entry=page.entrySource.rows[0],stats=page.stats;
      const select=page.archiveSelection(),menu=page.pageActions(),actions=page.achievementActions(entry);
      const read=service[fault];
      service[fault]=async()=>{throw Error('busy');};
      await page.reload();
      assert.equal(page.readFailed,true,fault);assert.equal(page.listVm,snapshot);
      assert.equal(page.stats,stats);assert.equal(page.entrySource.rows[0],entry);
      const before=state.calls.length;
      select(1,'备用');
      for(const action of [...menu,...actions,...page.pageActions(),...page.importActions()])action.action();
      await page.setCompletion(entry,!entry.completed);
      page.newName='no changes';await page.createArchive();
      await page.switchArchive(22);await page.deleteCurrentArchive();await page.exportUiaf();
      page.offerClipboardImport();await page.importUiafFromClipboard(0);await page.importUiaf();
      assert.equal(state.calls.length,before);assert.equal(page.currentArchiveId,11);
      assert.equal(state.selects.length+state.saves.length+state.dialogs.length+state.copies.length+state.links.length,0);
      assert.equal(state.clipboardReads,0);assert.equal(state.published,0);
      service[fault]=read;page.retryRead()();await turn();
      assert.equal(page.readFailed,false);assert.notEqual(page.listVm,snapshot);
      await page.setCompletion(entry,!entry.completed);
      assert.equal(state.published,0,'a recovered list does not own the previous checkbox');
      const fresh=page.entrySource.rows[0];await page.setCompletion(fresh,!fresh.completed);
      assert.equal(state.published,1);
    }
  });
  await test('a failed switch, replacement or restore cannot display another archive or authorize stale writes',async()=>{
    for(const fault of ['switch','renamed','recreated','restored','changed headers','during read']){
      const {page,state,service}=harness();
      state.archives[0].createdAt=70;await page.reload();
      const row=page.entrySource.rows[0],headers=service.getArchives,records=service.getRecords;
      if(fault==='renamed')state.archives[0].name='renamed';
      if(fault==='recreated')state.archives[0].createdAt++;
      if(fault==='restored')state.restoreVersion++;
      if(fault==='changed headers'){page.dataVersion++;service.getArchives=async()=>{throw Error('busy');};}
      if(fault==='during read'){
        const gate=state.recordGate=deferred();
        const pending=page.reload();await turn();state.restoreVersion++;gate.resolve();await pending;
      }else{
        service.getRecords=async()=>{throw Error('busy');};
        if(fault==='switch')await page.switchArchive(22);else await page.reload();
      }
      assert.equal(page.readFailed,true,fault);
      assert.equal(page.currentArchiveId,-1);assert.equal(page.stats.total,0);
      assert.equal(page.entrySource.rows.length,0);assert.equal(page.categoryRows.length,0);
      assert.equal(page.listVm,undefined);assert.equal(page.busy,false);
      await page.setCompletion(row,!row.completed);assert.equal(state.published,0);
      service.getArchives=headers;service.getRecords=records;page.retryRead()();await turn();
      assert.equal(page.readFailed,false);assert.equal(page.currentArchiveId,fault==='switch'?22:11);
      assert.equal(page.appliedRestoreVersion,state.restoreVersion);
    }
  });
  await test('a late error or obsolete retry cannot cover a newer read or another attachment',async()=>{
    const {page,state}=harness();await page.reload();
    const gate=state.recordGate=deferred(),older=page.reload();await turn();
    state.archives=[{id:22,name:'备用',isSelected:true}];await page.reload();
    gate.reject(Error('stale'));await older;
    assert.equal(page.currentArchiveId,22);assert.equal(page.readFailed,false);
    const fault=state.archiveGate=deferred(),load=page.reload();
    fault.reject(Error('temporary'));await load;state.archiveGate=undefined;
    assert.equal(page.readFailed,true);
    const action=page.retryRead();page.aboutToDisappear();page.aboutToAppear();await turn();
    const sequence=page.archiveSequence;action();assert.equal(page.archiveSequence,sequence);
    assert.equal(page.currentArchiveId,22);assert.equal(page.readFailed,false);
  });
  await test('link activation reveals only the system paste control for a current ready archive',async()=>{
    const {page,state}=harness();page.pasteRequest=1;
    page.aboutToAppear();await turn();
    assert.equal(page.pasteArchiveId,11);assert.equal(state.clipboardReads,0);
    assert.equal(state.reviews.length+state.writes.length,0);
    page.onBackPress();assert.equal(page.pasteArchiveId,-1);
    page.busy=true;page.pasteRequest++;page.onPasteRequest();assert.equal(page.pasteArchiveId,-1);
    page.busy=false;page.onPasteRequest();assert.equal(page.pasteArchiveId,11);
    await page.switchArchive(22);assert.equal(page.pasteArchiveId,-1);
    state.restoreVersion++;page.onPasteRequest();assert.equal(page.pasteArchiveId,-1);
    page.aboutToDisappear();page.onPasteRequest();assert.equal(state.clipboardReads,0);
    for(const scenario of ['empty','ordinary','embedded','replaced','hidden']){
      const h=harness();
      if(scenario==='empty')h.state.archives=[];
      if(scenario==='embedded')h.page.embedMode=true;
      if(scenario!=='ordinary')h.page.pasteRequest=1;
      h.page.aboutToAppear();
      if(scenario==='replaced')h.page.dataVersion++;
      if(scenario==='hidden')h.page.pasteRequest=0;
      await turn();assert.equal(h.page.pasteArchiveId,-1,scenario);
      assert.equal(h.state.clipboardReads,0);assert.equal(h.state.writes.length,0);
      h.page.aboutToDisappear();
    }
  });
  await test('the row and More menu share ID and guide actions, independent of completion and local text selection',async()=>{
    const h=harness(),{page,state}=h;
    state.groups[0].entries[1].name='Zoo Tycoon';
    await page.reload();
    const row=page.entrySource.rows.find(item=>item.entry.id===102);
    const actions=page.achievementActions(row);
    assert.deepEqual(Array.from(actions,item=>item.value.id),
      ['app.string.ui_copy_id','app.string.ach_guide_mys','app.string.ach_guide_hoyo']);
    assert.deepEqual(Array.from(actions[0].value.args),['102']);
    const calls=plain(state.calls),stats=plain(page.stats);
    for(const item of actions)item.action();
    await turn();
    assert.deepEqual(state.copies,[{mime:'text/plain',text:'102'}]);
    assert.deepEqual(state.links,[{name:'动物园大亨',hoyolab:false},{name:'Zoo Tycoon',hoyolab:true}]);
    assert.deepEqual(state.toasts,[strings.get('app.string.ach_id_copied')]);
    assert.equal(state.clipboardReads,0);
    assert.deepEqual(state.calls,calls);assert.deepEqual(plain(page.stats),stats);assert.equal(row.completed,false);
    const view=source.slice(source.indexOf('  achievementRow(row:'),source.indexOf('\n@Entry'));
    assert.match(view,/Text\(row\.entry\.name\)\.copyOption\(CopyOptions\.LocalDevice\)/);
    assert.match(view,/Text\(row\.entry\.ver\)\.copyOption\(CopyOptions\.LocalDevice\)/);
    assert.equal((view.match(/\.copyOption\(/g)??[]).length,2);
    assert.doesNotMatch(view,/\.onClick\(|ResponseType\.LongPress/);
    assert.match(view,/\.bindMenu\([\s\S]*?this\.achievementMenu\(row\)/);
    assert.match(view,/\.bindContextMenu\([\s\S]*?this\.achievementMenu\(row\); \}, ResponseType\.RightClick/);
    assert.equal((view.match(/systemMaterial: UiSurface\.dialogMaterial/g)??[]).length,2);
  });
  await test('hidden, replaced and detached achievement rows cannot redirect a captured menu to another stage or archive',async()=>{
    const h=harness(),{page,state}=h;await page.reload();
    const first=page.entrySource.rows[0];
    const act=menu=>{for(const item of menu)item.action();};
    const previous=page.achievementActions(first);
    assert.equal(first.entry.id,102);
    page.search('101');h.flushSearch();
    assert.equal(page.entrySource.rows[0].entry.id,101);
    assert.equal(first.entry.name,page.entrySource.rows[0].entry.name);
    act(previous);
    const active=page.achievementActions(page.entrySource.rows[0]);
    for(const prop of ['busy','loading','pendingReload','gridMode']){page[prop]=true;act(active);page[prop]=false;}
    await page.switchArchive(22);act(active);
    await page.switchArchive(11);act(active);act(previous);
    const beforeReload=page.achievementActions(page.entrySource.rows[0]);
    await page.refreshData();act(beforeReload);
    const fresh=page.achievementActions(page.entrySource.rows[0]);
    fresh[0].action();await turn();
    assert.deepEqual(state.copies,[{mime:'text/plain',text:'101'}]);
    page.aboutToDisappear();act(fresh);await turn();
    assert.equal(state.copies.length,1);assert.equal(state.links.length,0);
    assert.equal(state.calls.some(call=>call[0]==='complete'),false);
  });
  await test('late copy feedback and failed guide launches stay with the archive that opened the menu',async()=>{
    const {page,state}=harness();await page.reload();
    const actions=page.achievementActions(page.entrySource.rows[0]);
    state.copyGate=deferred();state.linkGate=deferred();
    actions[0].action();actions[1].action();
    await page.switchArchive(22);
    state.copyGate.resolve();state.linkGate.reject(Error('stale link'));await turn();
    assert.equal(state.copies.length,1);assert.equal(state.links.length,1);
    assert.deepEqual(state.toasts,[]);
  });
  await test('default unfinished sorting applies to categories and rows while completion stays global and each stage stays independent',async()=>{
    const h=harness(),{page,state}=h;await page.reload();
    assert.equal(page.uncompletedFirst,true);assert.deepEqual(Array.from(page.categoryRows,group=>group.category.id),[2,1,3]);
    assert.deepEqual(Array.from(page.entrySource.rows,row=>row.entry.id),[102,201,202,301,101]);assert.equal(page.stats.done,2);assert.equal(page.stats.total,5);
    assert.equal(page.constructor.completionText(page.stats),'2/5 - 40.00%');
    const stage=page.entrySource.rows.find(row=>row.entry.id===102);assert.equal(stage.progress,31);
    await page.setCompletion(stage,true);assert.deepEqual(state.calls.filter(call=>call[0]==='complete'),[['complete',11,102,true]]);
    assert.equal(page.stats.done,3);assert.equal(state.records.get(11).get(101).timestamp,1700000000);
    page.toggleSort();assert.deepEqual(Array.from(page.categoryRows,group=>group.category.id),[1,2,3]);
    assert.deepEqual(Array.from(page.entrySource.rows,row=>row.entry.id),[101,102,201,202,301]);
  });
  await test('2000 achievements reuse the catalog and all untouched rows across mark, undo and priority moves',async()=>{
    const {page,state,model,record}=harness();
    const records=new Map();state.groups=[];
    for(let group=0;group<40;group++){
      const category=Object.assign(new model.AchievementCategory(),{id:group+1,name:'group '+group});
      for(let slot=0;slot<50;slot++){
        const n=group*50+slot+1,id=10000+n;
        category.entries.push(Object.assign(new model.AchievementEntry(),{
          id,order:n,name:'goal '+n,ver:'6.1',reward:5*(1+n%4),isDailyQuest:n%7===0,
        }));
        records.set(id,record(11,id,n%4===0?3:1,n%4===0?1700000000+n:0,n));
      }
      state.groups.push(category);
    }
    state.records.set(11,records);state.time=1741234567;
    await page.reload();page.toggleSort();
    const snapshot=page.listVm, revision=page.listRevision, stats=page.stats;
    const readCount=()=>state.calls.filter(call=>call[0]==='read').length;
    const reads=readCount(),groups=state.groupReads,resets=state.listUpdates;
    let filters=0,rebuilt=0;
    const filter=snapshot.filter.bind(snapshot);
    snapshot.filter=input=>{filters++;return filter(input);};
    assert.equal(page.entrySource.rows.length,2000);assert.equal(stats.done,500);
    const compare=async(row,done)=>{
      const original=new Map(page.entrySource.rows.map(item=>[item.entry.id,item]));
      const oldGroups=new Map(page.categoryRows.map(item=>[item.category.id,item]));
      const oldStats=page.stats;
      const expected=(done?1:-1)*row.entry.reward;
      await page.setCompletion(row,done);
      assert.equal(page.listVm,snapshot);assert.equal(page.listRevision,revision);
      const next=page.entrySource.rows.find(item=>item.entry.id===row.entry.id);
      const fresh=page.entrySource.rows.filter(item=>original.get(item.entry.id)!==item);
      rebuilt+=fresh.length;assert.equal(fresh.length,1);assert.equal(fresh[0],next);
      assert.equal(next.completed,done);assert.equal(row.completed,!done);
      assert.equal(next.record.current,row.record.current);assert.equal(next.timestamp,done?state.time:0);
      assert.equal(next.record.status,done?3:0);assert.equal(next.revision,row.revision+1);
      assert.equal(page.stats.total,oldStats.total);
      assert.equal(page.stats.done,oldStats.done+(done?1:-1));
      assert.equal(page.stats.primogemsEarned,oldStats.primogemsEarned+expected);
      assert.equal(page.stats.primogemsTotal,oldStats.primogemsTotal);
      const touched=page.categoryRows.filter(item=>oldGroups.get(item.category.id)!==item);
      assert.equal(touched.length,1);assert.equal(touched[0].category.id,row.categoryId);
      const old=oldGroups.get(row.categoryId).stats;
      assert.equal(touched[0].stats.done,old.done+(done?1:-1));
      assert.equal(touched[0].stats.primogemsEarned,old.primogemsEarned+expected);
      return next;
    };
    const original=page.entrySource.rows[6],menu=page.achievementActions(original);
    const marked=await compare(original,true);
    for(const item of menu)item.action();
    await page.setCompletion(original,true);
    assert.equal(state.copies.length+state.links.length,0);
    const undone=await compare(marked,false);
    assert.equal(undone.progressText(),'');assert.equal(undone.record.current,7);
    assert.deepEqual(plain(page.stats),plain(stats));
    assert.deepEqual(state.rowUpdates,[6,6]);assert.equal(state.listUpdates,resets);assert.equal(filters,0);
    page.toggleSort();
    const priorityStart=state.listUpdates, first=page.entrySource.rows[0];
    const moved=await compare(first,true);
    assert.equal(page.entrySource.rows[1499],moved,'the new completion is first among completed items');
    assert.equal(state.listUpdates,priorityStart+1);
    assert.equal(page.categoryRows.findIndex(group=>group.category.id===first.categoryId),19,
      'the changed group follows the remaining 19 less-complete groups and leads the tied groups');
    assert.equal(readCount(),reads);assert.equal(state.groupReads,groups);
    assert.equal(state.published,3);assert.equal(filters,1,'only the explicit sort change runs the list filter');
    assert.equal(state.calls.filter(call=>call[0]==='complete').length,3);
    console.log('HOST_ACHIEVEMENT_PATCH',JSON.stringify({goals:2000,taps:3,archiveReads:readCount()-reads,
      catalogReads:state.groupReads-groups,rowsRebuilt:rebuilt,rowNotifications:state.rowUpdates.length,
      structuralNotifications:state.listUpdates-priorityStart,publications:state.published}));
    page.toggleSort();
    assert.equal(page.entrySource.rows[0],moved);assert.equal(page.entrySource.rows[6],undone);
  });
  await test('the first tap after switching archives uses the committed selection token and leaves the first archive intact',async()=>{
    const {page,state}=harness();await page.reload();
    const first=page.entrySource.rows[0];await page.switchArchive(22);
    await page.setCompletion(first,true);
    const next=page.entrySource.rows.find(row=>row.entry.id===first.entry.id);
    await page.setCompletion(next,true);
    assert.equal(state.published,1);
    assert.equal(state.records.get(22).get(102).status,3);
    assert.equal(state.records.get(11).get(102).current,31);
    assert.equal(state.records.get(11).get(102).status,1);
    assert.equal(state.groupReads,2);
    assert.deepEqual(Array.from(page.archives,archive=>archive.isSelected),[false,true]);
  });
  await test('a completion keeps daily and text filters, and removing a status match updates visible categories',async()=>{
    const h=harness(),{page,state}=h;await page.reload();
    const old=page.entrySource.rows[0];
    page.toggleDaily();page.search('你好朋友');h.flushSearch();
    assert.deepEqual(Array.from(page.entrySource.rows,row=>row.entry.id),[201]);
    await page.setCompletion(old,true);assert.equal(state.published,0,'a filtered-out callback is stale');
    const before=state.listUpdates;
    await page.setCompletion(page.entrySource.rows[0],true);
    assert.equal(page.keyword,'你好朋友');assert.equal(page.dailyQuestOnly,true);
    assert.equal(page.visibleCount,1);assert.equal(page.entrySource.rows[0].completed,true);
    assert.equal(page.categoryRows[0].stats.done,1);assert.equal(page.stats.done,3);
    assert.equal(state.listUpdates,before);assert.deepEqual(state.rowUpdates,[0]);
    page.statusFilter=1;page.rebuildEntries();
    await page.setCompletion(page.entrySource.rows[0],false);
    assert.equal(page.visibleCount,0);assert.equal(page.entrySource.rows.length,0);
    assert.equal(page.categoryRows.length,0);assert.equal(page.stats.done,2);
    page.clearFilters();assert.equal(page.entrySource.rows.length,5);
    assert.equal(state.groupReads,1);assert.equal(state.published,2);
  });
  await test('a busy restore reverts the checkbox without rereading transitional rows and a rollback permits retry',async()=>{
    const {page,state}=harness();await page.reload();
    const row=()=>page.entrySource.rows.find(item=>item.entry.id===102);
    const snapshot=page.listVm,initial=state.listUpdates,revision=page.listRevision;
    state.restoring=true;
    await page.setCompletion(row(),true);await turn();
    assert.equal(page.busy,false);assert.equal(page.pendingReload,false);
    assert.equal(page.listVm,snapshot);assert.equal(page.listRevision,revision+1);
    assert.equal(row().completed,false);assert.equal(row().progress,31);
    assert.equal(state.listUpdates,initial+1);
    assert.equal(state.groupReads,1);assert.equal(state.rowUpdates.length,0);
    assert.equal(state.published,0);assert.equal(page.stats.done,2);
    assert.deepEqual(state.toasts,[strings.get('app.string.ach_restore_wait')]);
    state.restoring=false;
    await page.setCompletion(row(),true);
    assert.equal(row().completed,true);assert.equal(page.stats.done,3);
    assert.equal(state.groupReads,1);assert.equal(state.published,1);
    console.log('HOST_ACHIEVEMENT_RESTORE_UI',JSON.stringify({archiveReads:state.calls.filter(c=>c[0]==='read').length,
      attempts:state.calls.filter(c=>c[0]==='complete').length,publications:state.published,reverted:1}));
  });
  await test('reused archive headers reject the previous checkbox or UIAF review before any change notification',async()=>{
    for(const action of ['check','new-header','import']){
      const {page,state,record}=harness();state.archives[0].createdAt=100;await page.reload();
      const old=page.entrySource.rows.find(item=>item.entry.id===102);
      let pending;
      if(action==='new-header'){
        state.restoreVersion++;
        page.archives[0].restoreVersion=state.restoreVersion;
        pending=page.setCompletion(old,true);
      }else if(action==='check'){
        state.completionGate=deferred();pending=page.setCompletion(old,true);
      }else{
        state.manualReview=true;state.input=uiaf([{id:202,status:3,current:1,timestamp:155}]);
        pending=page.importUiaf();await turn();assert.equal(page.showUiafReview,true);
      }
      if(action!=='new-header')state.restoreVersion++;
      state.records.get(11).set(101,record(11,101,1,0,17));
      if(action==='check')state.completionGate.resolve();
      if(action==='import'){page.dismissUiafReview(0);page.finishUiafReview();}
      await pending;await turn();
      assert.equal(page.busy,false);assert.equal(page.importing,false);assert.equal(page.pendingReload,false);
      assert.equal(state.published,0);assert.equal(state.groupReads,2);
      assert.equal(state.calls.filter(c=>c[0]==='import').length,0);
      assert.equal(state.expectedRead.restoreVersion,1);assert.equal(page.stats.done,1);
      assert.equal(state.records.get(11).get(102).current,31);
      assert.equal(state.records.get(11).get(102).status,1);
      assert.equal(state.records.get(11).has(202),false);
      assert.deepEqual(state.toasts,[strings.get('app.string.ach_archive_changed')]);
      await page.setCompletion(old,true);assert.equal(state.published,0);
      await page.setCompletion(page.entrySource.rows.find(item=>item.entry.id===102),true);
      assert.equal(state.published,1);assert.equal(page.stats.done,2);
    }
  });
  await test('failed checks and overlapping archive versions reload once without applying a guessed checkbox',async()=>{
    for(const cause of ['write','progress','during','after','late']){
      const h=harness(),{page,state,record}=h;await page.reload();
      const old=page.entrySource.rows[0],before=page.stats,initial=page.listVm;
      if(cause==='write')state.writeError=true;
      if(cause==='progress')state.records.get(11).set(102,record(11,102,1,0,99));
      if(cause==='during')state.completionGate=deferred();
      if(cause==='after')state.afterCompletion=()=>{
        state.records.get(11).set(102,record(11,102,1,0,88));
        page.dataVersion++;page.onArchivesChanged();
      };
      if(cause==='late')state.delayNotification=true;
      const pending=page.setCompletion(old,true);
      if(cause==='during'){
        await page.switchArchive(22);assert.equal(page.currentArchiveId,11);
        state.archives=[{id:22,name:'other',isSelected:true}];
        page.dataVersion++;page.onArchivesChanged();state.completionGate.resolve();
      }
      await pending;await turn();
      if(cause==='late'){page.dataVersion++;page.onArchivesChanged();await turn();}
      assert.equal(page.pendingReload,false,cause);assert.equal(page.busy,false,cause);
      assert.equal(before.done,2,cause);
      assert.equal(state.published,Number(cause==='late'||cause==='after'),cause);
      assert.equal(state.groupReads,cause==='late'?1:2,cause);
      assert.equal(state.calls.filter(call=>call[0]==='read').length,cause==='late'?1:2,cause);
      assert.equal(page.listVm===initial,cause==='late',cause);
      if(cause==='during'){assert.equal(page.currentArchiveId,22);assert.equal(page.stats.done,0);}
      else {
        const value=page.entrySource.rows.find(row=>row.entry.id===102);
        assert.equal(value.completed,cause==='late',cause);
        if(cause==='progress'||cause==='after')assert.equal(value.progress,cause==='progress'?99:88,cause);
      }
      await page.setCompletion(old,true);
      assert.equal(state.calls.filter(call=>call[0]==='complete').length,1,cause);
    }
  });
  await test('achievement progress is a read-only display of unfinished records and known multi-step targets',async()=>{
    const h=harness(),{page,state,record}=h;
    const entry=state.groups[0].entries[1];entry.targetProgress=300;
    await page.reload();
    const current=()=>page.entrySource.rows.find(row=>row.entry.id===102);
    assert.equal(current().progressText(),'31 / 300');
    for(const [status,count,expected] of [[1,0,'0 / 300'],[1,300,'300 / 300'],[1,301,'301'],[0,8,''],[-1,4294967295,''],[2,300,''],[3,300,'']]){
      const saved=record(11,102,status,0,count);state.records.get(11).set(102,saved);
      await page.refreshData();
      assert.equal(current().progressText(),expected);
      assert.equal(current().completed,status>=2);
      assert.equal(saved.current,count);
      assert.equal(saved.status,status);
    }
    entry.targetProgress=0;state.records.get(11).set(102,record(11,102,1,0,5));await page.refreshData();
    assert.equal(current().progressText(),'5');
    state.records.get(11).delete(102);await page.refreshData();
    assert.equal(current().progressText(),'');
    assert.equal(state.calls.filter(call=>call[0]==='complete').length,0);
  });
  await test('search supports names, punctuation, description, version and exact ID and limits categories to matching goals',async()=>{
    const h=harness(),{page}=h;await page.reload();
    for(const [query,ids,categories]of [['动物园',[102,101],[1]],['捕捉300',[102],[1]],['你好朋友',[201],[2]],['adventure',[202],[2]],
      ['1.0',[102,101],[1]],['101',[101],[1]],['10',[],[]],['unknown',[],[]]]){
      page.search(query);h.flushSearch();assert.deepEqual(Array.from(page.entrySource.rows,row=>row.entry.id),ids,query);
      assert.deepEqual(Array.from(page.categoryRows,group=>group.category.id),categories,query);assert.equal(page.stats.total,5);
    }
    page.chooseCategory(1);assert.equal(page.keyword,'');assert.equal(page.visibleCount,2);
    page.search('no match');page.search('7.2');assert.equal(h.state.timers.size,1);h.flushSearch();assert.equal(page.categoryFilter,-1);assert.equal(page.visibleCount,1);
    page.statusFilter=2;page.search('');h.flushSearch();assert.deepEqual(Array.from(page.categoryRows,group=>group.category.id),[2,1]);
    page.dailyQuestOnly=true;page.rebuildEntries();assert.deepEqual(Array.from(page.entrySource.rows,row=>row.entry.id),[201]);
  });
  await test('the bundled catalog reuses rows, sort order and normalized descriptions until the snapshot changes',async()=>{
    const h=harness(),{page,state,model}=h;
    const file=path.resolve(root,'../resources/rawfile/metadata/Achievement.json');
    const entries=JSON.parse(fs.readFileSync(file,'utf8').replace(/^\uFEFF/,''));
    assert.ok(entries.length>1000);
    const groups=new Map();let descriptions=0,orders=0;
    for(const src of entries){
      if(!groups.has(src.Goal))groups.set(src.Goal,Object.assign(new model.AchievementCategory(),{id:src.Goal,name:String(src.Goal)}));
      const entry=Object.assign(new model.AchievementEntry(),{id:src.Id,name:src.Title,ver:src.Version,canonicalName:src.Title});
      Object.defineProperty(entry,'desc',{get(){descriptions++;return src.Description??'';}});
      Object.defineProperty(entry,'order',{get(){orders++;return src.Order||0;}});
      groups.get(src.Goal).entries.push(entry);
    }
    state.groups=[...groups.values()];await page.reload();
    const initial=page.entrySource.rows,orderReads=orders;
    assert.equal(initial.length,entries.length);assert.equal(descriptions,0);assert.ok(orderReads>0);
    const selected=initial[initial.length-1];
    page.search(String(selected.entry.id));h.flushSearch();
    assert.equal(page.entrySource.rows[0],selected);assert.equal(descriptions,0);assert.equal(orders,orderReads);
    page.search('nonexistent-first');h.flushSearch();
    assert.equal(descriptions,entries.length);
    for(const query of ['another-query','神','宝箱','a','朋友','5.0','66','']){
      page.search(query);h.flushSearch();
    }
    assert.equal(descriptions,entries.length);assert.equal(orders,orderReads);
    assert.equal(page.entrySource.rows,initial);
    page.toggleSort();assert.ok(orders>orderReads);const both=orders;
    page.toggleSort();page.toggleSort();assert.equal(orders,both);
    assert.equal(state.calls.filter(call=>call[0]==='read').length,1);
    await page.refreshData();await page.setCompletion(selected,true);
    assert.equal(state.calls.filter(call=>call[0]==='complete').length,0,'a stale checkbox cannot change a refreshed archive');
  });
  await test('IME preedit, submit, Ctrl+F, Escape and detach keep searches scoped to the mounted archive',async()=>{
    const h=harness(),{page,state}=h;await page.reload();
    page.entriesVisible=true;
    let stopped=0;
    const key=(keyCode,ctrl=false)=>({type:0,keyCode,metaKey:0,
      getModifierKeyState:keys=>keys[0]==='Ctrl'&&ctrl,stopPropagation:()=>{stopped++;}});
    page.search('ni',{value:'ni'});page.submitSearch();
    assert.equal(page.keyword,'');assert.equal(page.visibleCount,5);assert.equal(state.timers.size,0);
    assert.equal(page.onSearchKey(key(2070)),false);assert.equal(stopped,0);
    page.search('你好,朋友',{value:''});assert.equal(state.timers.size,1);
    page.submitSearch();assert.equal(state.timers.size,0);
    assert.equal(page.visibleCount,1);assert.equal(page.entrySource.rows[0].entry.id,201);
    assert.equal(page.onSearchKey(key(2070)),true);assert.equal(page.keyword,'');assert.equal(page.visibleCount,5);
    assert.equal(page.onSearchKey(key(2070)),false);
    assert.equal(page.onSearchKey(key(2022,true)),true);
    await new Promise(resolve=>setTimeout(resolve,10));assert.deepEqual(state.focus,['achievement-search']);
    page.embedMode=true;assert.equal(page.onSearchKey(key(2022,true)),false);
    page.busy=true;page.onFindRequested();page.busy=false;page.onFindRequested();
    page.search('Adventure');page.aboutToDisappear();assert.equal(state.timers.size,0);
    await new Promise(resolve=>setTimeout(resolve,10));assert.deepEqual(state.focus,['achievement-search']);
    assert.equal(stopped,2);assert.ok(state.scrolls.length>0);
  });
  await test('selected empty categories remain reachable, completion sentinels sort last and archive switches hide old rows',async()=>{
    const h=harness(),{page,state}=h;state.records.get(11).get(101).timestamp=-62135596800;await page.reload();
    assert.equal(page.entrySource.rows.at(-1).timestamp,0);
    page.statusFilter=2;page.chooseCategory(1);assert.equal(page.visibleCount,1);
    await page.setCompletion(page.entrySource.rows[0],true);
    assert.equal(page.visibleCount,0);assert.ok(page.categoryRows.some(group=>group.category.id===1));
    page.clearFilters();assert.equal(page.visibleCount,5);assert.equal(page.categoryFilter,-1);
    const gate=state.recordGate=deferred();const switching=page.switchArchive(22);await turn();
    assert.equal(page.entrySource.rows.length,0);assert.equal(page.stats.total,0);
    gate.resolve();await switching;assert.equal(page.entrySource.rows.length,5);assert.equal(page.stats.done,0);
    page.search('not present');h.flushSearch();assert.equal(page.visibleCount,0);
    page.search('');assert.equal(page.visibleCount,5);assert.equal(state.timers.size,0);
  });
  await test('component widths switch list split and category grid density in both directions and opening a grid category reveals its list',async()=>{
    const {page}=harness();await page.reload();
    for(const [width,wide,columns]of [[320,false,1],[600,false,2],[839.9,false,3],[840,true,3],[1200,true,5],[360,false,1]]){
      page.onContentAreaChange(width);assert.equal(page.isWide,wide);assert.equal(page.categoryColumns,columns);assert.equal(page.contentWidth,width);
    }
    page.gridMode=true;page.openCategory(2);assert.equal(page.gridMode,false);assert.equal(page.categoryFilter,2);assert.equal(page.visibleCount,2);
    page.onContentAreaChange(NaN);assert.equal(page.contentWidth,360);
  });
  await test('short achievement windows keep a bounded tools region and a separate results viewport above the keyboard',async()=>{
    const {page,state}=harness();await page.reload();
    assert.equal(page.toolsLimit(),undefined);
    page.topAvoidVp=24;page.bottomAvoidVp=16;
    page.onContentAreaChange(640);page.updateViewport(0,300);
    assert.equal(page.compactTools(),true);assert.equal(page.usableHeight(),260);
    assert.equal(page.scrollToolbar(),false);
    assert.equal(page.toolsLimit(),99);
    assert.equal(page.usableHeight()-68-page.toolsLimit(),93);
    const list=page.entrySource.rows;
    page.toggleFilters();page.toolsLaidOut();
    page.rememberTool('filters',104);
    assert.deepEqual(state.toolScrolls.at(-1),[page.toolsScroller,104,false]);
    page.toggleCreate();page.newName='Draft 1';page.rememberTool('create',104);
    page.focusTool('create',true);
    page.keyboardTopVp=195;page.onKeyboardChanged();
    assert.equal(page.bottomInset(),105);assert.equal(page.usableHeight(),171);
    assert.equal(page.toolsLimit(),53);
    assert.deepEqual(state.toolScrolls.at(-1),[page.toolsScroller,104,false]);
    page.updateViewport(0,195);
    assert.equal(page.bottomInset(),0,'a resized window must not subtract the keyboard twice');
    assert.equal(page.toolsLimit(),53);
    page.embedMode=true;page.updateViewport(40,260);
    assert.equal(page.bottomInset(),105);assert.equal(page.usableHeight(),147);
    assert.equal(page.scrollToolbar(),true);assert.equal(page.toolsLimit(),72);
    page.rememberTool('create',164);
    assert.deepEqual(state.toolScrolls.at(-1),[page.toolsScroller,164,false]);
    page.keyboardTopVp=144;page.onKeyboardChanged();
    assert.equal(page.usableHeight(),96);assert.equal(page.toolsLimit(),45);
    assert.ok(page.usableHeight()-8-page.toolsLimit()>0,'a narrow keyboard viewport still has results');
    page.rememberTool('search',52);page.focusTool('search',true);page.focusTool('create',false);
    page.keyboardTopVp=0;page.onKeyboardChanged();
    assert.equal(page.scrollToolbar(),false);
    assert.deepEqual(state.toolScrolls.at(-1),[page.toolsScroller,52,false]);
    assert.equal(page.bottomInset(),0);
    page.focusTool('search',false);
    page.updateViewport(0,0);page.updateViewport(NaN,900);
    assert.equal(page.contentTop,40);assert.equal(page.contentHeight,260);
    page.updateViewport(0,790);page.onContentAreaChange(390);
    assert.equal(page.compactTools(),false);assert.equal(page.toolsVisible(),true);assert.equal(page.denseToolbar(),false);
    assert.equal(page.newName,'Draft 1');assert.equal(page.entrySource.rows,list);
    assert.equal(state.groupReads,1);
  });
  await test('folding, widening and restoring achievement tools preserve drafts, filters and paste ownership',async()=>{
    const h=harness(),{page,state}=h;await page.reload();page.onContentAreaChange(320);page.updateViewport(0,300);
    assert.equal(page.denseToolbar(),true);
    page.search('完成');h.flushSearch();page.toggleFilters();page.toggleCreate();page.newName='unfinished';
    page.offerClipboardImport();const oldPaste=page.pasteSelection();
    const snapshot=page.listVm;
    page.toggleTools();assert.equal(page.toolsVisible(),false);
    oldPaste({},0);await page.importUiafFromClipboard(0);assert.equal(state.clipboardReads,0);
    page.toggleTools();assert.equal(page.toolsVisible(),true);oldPaste({},0);
    assert.equal(state.clipboardReads,0,'an outgoing system paste callback cannot reactivate after unfolding');
    page.toolsLaidOut();page.rememberTool('paste',52);
    assert.deepEqual(state.toolScrolls.at(-1),[page.toolsScroller,52,false]);
    for(const w of [839,840,1300,640,320]){
      page.onContentAreaChange(w);
      assert.equal(page.isWide,w>=840);assert.equal(page.newName,'unfinished');
      assert.equal(page.keyword,'完成');assert.equal(page.showFilters,true);assert.equal(page.showCreate,true);
      assert.equal(page.pasteArchiveId,11);assert.equal(page.visibleCount,2);assert.equal(page.listVm,snapshot);
    }
    const esc={type:0,keyCode:2070,metaKey:0,getModifierKeyState:()=>false,stopPropagation(){}};
    assert.equal(page.onSearchKey(esc),true);assert.equal(page.pasteArchiveId,-1);
    assert.equal(page.onBackPress(),true);assert.equal(page.showCreate,false);
    assert.equal(page.onBackPress(),true);assert.equal(page.showFilters,false);
    assert.equal(page.onBackPress(),true);assert.equal(page.keyword,'');assert.equal(page.onBackPress(),false);
    page.toggleTools();page.onFindRequested();
    assert.equal(page.toolsVisible(),true);
    await new Promise(resolve=>setTimeout(resolve,10));
    assert.deepEqual(state.focus,['achievement-search']);
    assert.equal(state.clipboardReads,0);assert.equal(state.groupReads,1);
    assert.match(source,/Scroll\(this\.toolsScroller\)[\s\S]*?maxHeight: this\.toolsLimit\(\)/);
    assert.match(source,/@StorageProp\('keyboardTopVp'\) @Watch\('onKeyboardChanged'\)/);
    assert.match(source,/\.padding\(\{ bottom: this\.bottomInset\(\) \}\)/);
    assert.match(source,/@StorageProp\('reduceMotion'\) private reduceMotion/);
    assert.match(source,/transition: Motion\.wishCover\(this\.reduceMotion\)/);
  });
  await test('opening a matching category keeps exact ID, text or version and returns to the matching grid',async()=>{
    for (const [query,category,expected] of [['102',1,[102]],['捕捉300',1,[102]],['3.3',2,[202]],['你好朋友',2,[201]]]){
      const h=harness(),{page,state}=h;
      await page.reload();page.setLayout(true,true);page.search(query);h.flushSearch();
      const row=page.entrySource.rows[0];
      page.openCategory(category);
      assert.equal(page.keyword,query);assert.equal(page.categoryFilter,category);assert.equal(page.gridMode,false);
      assert.deepEqual(Array.from(page.entrySource.rows,item=>item.entry.id),expected);assert.equal(page.entrySource.rows[0],row);
      assert.equal(page.onBackPress(),true);assert.equal(page.keyword,query);assert.equal(page.categoryFilter,-1);
      assert.equal(page.gridMode,true);assert.equal(page.visibleCount,1);assert.equal(page.categoryRows.length,1);
      page.categoryVisibility(page.groupsScroller,true);
      assert.deepEqual(state.scrollTargets.at(-1),[page.groupsScroller,0,false,'center']);
      assert.equal(page.onBackPress(),true);assert.equal(page.keyword,'');assert.equal(page.visibleCount,5);
      assert.equal(page.onBackPress(),false);assert.equal(state.groupReads,1);
    }
  });
  await test('category drill-down applies pending text before opening and restores the full filtered count after resizing',async()=>{
    const h=harness(),{page,state}=h;await page.reload();
    page.onContentAreaChange(320);page.setLayout(true,true);
    page.search('完成');page.openCategory(1);
    assert.equal(page.gridMode,true);assert.equal(state.timers.size,0);assert.equal(page.visibleCount,2);
    assert.deepEqual(Array.from(page.categoryRows,group=>group.category.id),[2,3]);
    page.openCategory(3);page.onContentAreaChange(1180);
    assert.equal(page.keyword,'完成');assert.equal(page.visibleCount,1);assert.equal(page.entrySource.rows[0].entry.id,301);
    page.onContentAreaChange(390);page.setLayout(true,true);
    assert.equal(page.visibleCount,2);assert.equal(page.categoryFilter,-1);assert.equal(page.keyword,'完成');
    page.categoryVisibility(page.groupsScroller,true);
    assert.deepEqual(state.scrollTargets.at(-1),[page.groupsScroller,1,false,'center']);
    page.statusFilter=2;page.toggleDaily();page.openCategory(2);
    assert.equal(page.dailyQuestOnly,true);assert.equal(page.statusFilter,2);assert.equal(page.visibleCount,1);
    page.clearFilters();assert.equal(page.categoryFilter,-1);assert.equal(page.keyword,'');
    assert.equal(page.dailyQuestOnly,false);assert.equal(page.statusFilter,0);assert.equal(page.visibleCount,5);
    assert.equal(page.onBackPress(),true);assert.equal(page.gridMode,true);assert.equal(page.onBackPress(),false);
    assert.equal(state.groupReads,1);
  });
  await test('a final keyword/status hit leaves the selected category and zero count reachable only in details',async()=>{
    const h=harness(),{page,state}=h;state.records.get(11).delete(301);
    await page.reload();page.onContentAreaChange(920);page.setLayout(true,true);
    page.statusFilter=2;page.search('完成');h.flushSearch();
    assert.equal(page.visibleCount,2);
    page.openCategory(2);page.categoryVisibility(page.panelScroller,true);
    assert.equal(page.visibleCount,1);
    await page.setCompletion(page.entrySource.rows[0],true);
    assert.equal(page.categoryFilter,2);assert.equal(page.keyword,'完成');assert.equal(page.statusFilter,2);
    assert.equal(page.visibleCount,0);assert.equal(page.entrySource.rows.length,0);
    assert.deepEqual(Array.from(page.categoryRows,row=>row.category.id),[3,2]);
    assert.deepEqual(state.scrollTargets.at(-1),[page.panelScroller,2,false,'center']);
    page.onContentAreaChange(359);page.categoryVisibility(page.chipsScroller,true);
    assert.deepEqual(state.scrollTargets.at(-1),[page.chipsScroller,2,false,'center']);
    assert.equal(page.onBackPress(),true);
    assert.equal(page.gridMode,true);assert.equal(page.visibleCount,1);
    assert.deepEqual(Array.from(page.categoryRows,row=>row.category.id),[3]);
    assert.equal(state.groupReads,1);assert.equal(state.published,1);
  });
  await test('only changed category positions scroll, and daily filters preserve an explicit selection across layouts',async()=>{
    const {page,state}=harness();await page.reload();
    page.onContentAreaChange(890);page.chooseCategory(1);page.categoryVisibility(page.panelScroller,true);
    assert.deepEqual(state.scrollTargets.at(-1),[page.panelScroller,2,false,'center']);
    page.toggleSort();
    assert.deepEqual(state.scrollTargets.at(-1),[page.panelScroller,1,false,'center']);
    const count=state.scrolls.length;
    page.toggleDaily();
    assert.equal(page.categoryFilter,1);assert.equal(page.visibleCount,0);
    assert.deepEqual(Array.from(page.categoryRows,item=>item.category.id),[1,2]);
    assert.equal(state.scrolls.length,count,'the selected position did not move');
    page.setLayout(true,true);
    assert.deepEqual(Array.from(page.categoryRows,item=>item.category.id),[2]);
    assert.equal(page.visibleCount,1,'grid counts actual matches');
    page.setLayout(false,true);
    assert.equal(page.categoryFilter,1);assert.equal(page.visibleCount,0);
    page.onContentAreaChange(330);page.categoryVisibility(page.chipsScroller,true);page.toggleDaily();
    assert.equal(page.categoryFilter,1);assert.equal(page.visibleCount,2);
    page.toggleSort();assert.deepEqual(state.scrollTargets.at(-1),[page.chipsScroller,2,false,'center']);
    page.clearFilters();const unselected=state.scrolls.length;
    await page.setCompletion(page.entrySource.rows[0],true);
    assert.equal(state.scrolls.length,unselected,'an unrelated update must not scroll the category strip');
    assert.equal(state.groupReads,1);
  });
  await test('embedded Back and Escape dismiss only the current layer and never change the saved view',async()=>{
    const prefs=new Map(),h=harness(prefs),{page,EmbeddedBack}=h;
    const back=page.embeddedBack=new EmbeddedBack();page.embedMode=true;page.aboutToAppear();await turn();
    page.setLayout(true,true);page.search('201');h.flushSearch();page.openCategory(2);
    page.showCreate=true;page.offerClipboardImport();
    assert.equal(back.consume(1),false);assert.equal(back.consume(2),true);
    assert.equal(page.pasteArchiveId,-1);assert.equal(page.showCreate,true);assert.equal(page.gridMode,false);
    assert.equal(back.consume(2),true);assert.equal(page.showCreate,false);assert.equal(page.gridMode,false);
    let stopped=0;
    const escape={type:0,keyCode:2070,metaKey:0,getModifierKeyState:()=>false,stopPropagation:()=>{stopped++;}};
    page.composing=true;assert.equal(page.onSearchKey(escape),false);page.composing=false;
    assert.equal(page.onSearchKey(escape),true);assert.equal(page.gridMode,true);assert.equal(page.keyword,'201');
    assert.equal(back.consume(2),true);assert.equal(page.keyword,'');assert.equal(page.onSearchKey(escape),false);
    assert.equal(stopped,1);assert.equal(back.consume(2),false);
    assert.equal(prefs.get('Control.PanelSelector.AchievementPage.AchievementGoals'),'Grid');
    page.openCategory(1);await page.switchArchive(22);
    assert.equal(page.gridMode,true);assert.equal(page.categoryFilter,-1);assert.equal(back.consume(2),false);
    page.openCategory(1);page.aboutToDisappear();assert.equal(back.consume(2),false);
  });
  await test('same-archive grid import refreshes rewards even when the number of completed stages does not change',async()=>{
    const {page,state,model,record}=harness();
    const bundled=name=>JSON.parse(fs.readFileSync(path.resolve(root,'../resources/rawfile/metadata',name),'utf8').replace(/^\uFEFF/,''));
    const entries=bundled('Achievement.json').filter(item=>item.Id===80100||item.Id===80101);
    const goal=bundled('AchievementGoal.json').find(item=>item.Id===26);
    assert.deepEqual(entries.map(row=>[row.Id,row.Goal,row.FinishReward.Count]),[[80100,26,10],[80101,26,20]]);
    state.groups[0]=Object.assign(new model.AchievementCategory(),{id:goal.Id,name:goal.Name,icon:goal.Icon,
      entries:entries.map(row=>Object.assign(new model.AchievementEntry(),{
        id:row.Id,name:row.Title,desc:row.Description,order:row.Order,reward:row.FinishReward.Count
      }))});
    state.records.set(11,new Map([[80100,record(11,80100,3)]]));
    await page.reload();page.setLayout(true,true);
    const category=()=>page.categoryRows.find(group=>group.category.id===26);
    const before=category(),beforeKey=page.constructor.categoryKey(before);
    assert.equal(before.stats.primogemsEarned,10);assert.equal(before.stats.primogemsTotal,30);
    state.strategy=2;state.input=uiaf([{id:80101,current:16,status:3,timestamp:1700000004}]);
    await page.importUiaf();
    const after=category();assert.equal(after.stats.done,before.stats.done);assert.equal(after.stats.total,before.stats.total);
    assert.equal(page.gridMode,true);assert.equal(after.stats.primogemsEarned,20);
    assert.notEqual(page.constructor.categoryKey(after),beforeKey);
    assert.equal(page.constructor.progressColor(after.stats).id,'app.color.app_primary');
    await page.setCompletion(page.entrySource.rows.find(row=>row.entry.id===80100),true);
    assert.equal(page.constructor.progressColor(category().stats).id,'app.color.success');
    assert.equal(page.constructor.progressColor(new model.AchievementStats()).id,'app.color.app_primary');
  });
  await test('the explicit view preference survives category drill-down, archive changes and page recreation',async()=>{
    const key='Control.PanelSelector.AchievementPage.AchievementGoals',preferences=new Map();
    const first=harness(preferences);first.page.aboutToAppear();await turn();
    assert.equal(first.page.gridMode,false);first.page.setLayout(true,true);
    assert.equal(preferences.get(key),'Grid');await first.page.switchArchive(22);
    assert.equal(first.page.gridMode,true);first.page.openCategory(2);assert.equal(first.page.gridMode,false);
    assert.equal(preferences.get(key),'Grid');first.page.aboutToDisappear();
    first.page.setLayout(false,true);assert.equal(preferences.get(key),'Grid');
    const second=harness(preferences);second.page.aboutToAppear();await turn();
    assert.equal(second.page.gridMode,true);second.page.openCategory(1);second.page.setLayout(false,true);
    assert.equal(preferences.get(key),'List');second.page.aboutToDisappear();
    for(const failure of ['prefsUnavailable','prefsError']){
      preferences.set(key,'Grid');const h=harness(preferences);h.state[failure]=true;
      h.page.aboutToAppear();await turn();assert.equal(h.page.gridMode,false);
      h.page.setLayout(true,true);assert.equal(h.page.gridMode,true);h.page.setLayout(false,true);
      assert.equal(preferences.get(key),'Grid');h.page.aboutToDisappear();
    }
  });
  await test('only the mounted category viewport centers the selected ID, with the All item offset on desktop and phone',async()=>{
    const {page,state}=harness();await page.reload();page.onContentAreaChange(1000);
    page.setLayout(true,true);page.categoryVisibility(page.groupsScroller,true);
    page.openCategory(1);page.categoryVisibility(page.groupsScroller,true);
    assert.equal(state.scrolls.length,0,'no scroll before the destination is visible');
    page.categoryVisibility(page.panelScroller,true);
    assert.deepEqual(state.scrollTargets.at(-1),[page.panelScroller,2,false,'center']);
    page.onContentAreaChange(360);page.categoryVisibility(page.chipsScroller,true);
    assert.deepEqual(state.scrollTargets.at(-1),[page.chipsScroller,2,false,'center']);
    page.categoryVisibility(page.panelScroller,false);page.setLayout(true,true);
    assert.equal(state.scrolls.length,2);page.categoryVisibility(page.groupsScroller,true);
    assert.deepEqual(state.scrollTargets.at(-1),[page.groupsScroller,1,false,'center']);
    page.categoryVisibility(page.chipsScroller,true);page.categoryVisibility(page.groupsScroller,false);
    page.centerCategory();page.toggleSort();assert.equal(state.scrolls.length,3);
    page.keyword='7.2';page.rebuildEntries();page.categoryVisibility(page.groupsScroller,true);
    assert.equal(state.scrolls.length,3,'filtered category absent');
    page.keyword='';page.rebuildEntries();page.loading=true;page.centerCategory();
    page.loading=false;page.loadedArchive=22;page.centerCategory();page.loadedArchive=11;
    page.aboutToDisappear();page.categoryVisibility(page.groupsScroller,true);assert.equal(state.scrolls.length,3);
  });
  await test('create and select use existing archive actions, reject duplicates and stale row controls cannot write into another archive',async()=>{
    const {page,state}=harness();await page.reload();const stale=page.entrySource.rows[0];
    await page.switchArchive(22);await page.setCompletion(stale,true);assert.equal(state.calls.filter(call=>call[0]==='complete').length,0);
    page.newName=' 新存档 ';await page.createArchive();assert.equal(page.currentName(),'新存档');assert.equal(page.showCreate,false);assert.equal(page.newName,'');
    const id=page.currentArchiveId;page.newName='新存档';await page.createArchive();assert.equal(page.currentArchiveId,id);assert.match(state.toasts.at(-1),/同名/);
    const before=state.calls.length;await page.switchArchive(999);assert.equal(state.calls.length,before);
    state.archives=[];await page.reload();assert.equal(page.currentArchiveId,-1);assert.equal(page.entrySource.rows.length,0);assert.equal(page.categoryRows.length,0);
    assert.equal(page.pageActions().find(action=>action.value.id==='app.string.ach_add_archive').enabled,true);
    assert.equal(page.pageActions().find(action=>action.value.id==='app.string.ach_import_file').enabled,false);
  });
  await test('old picker and menu callbacks cannot follow changed headers, a restored ID, or a round trip',async()=>{
    for (const change of ['reorder','removed','restore','pre-notify','reused-header','renamed','switch-back','detached','notification']){
      const {page,state}=harness();state.archives[0].createdAt=44;state.archives[1].createdAt=55;
      await page.reload();
      const choose=page.archiveSelection(),actions=page.pageActions().concat(page.importActions());
      const directExport=page.archiveAction(()=>page.exportUiaf());
      if(change==='reorder'){
        state.archives.splice(1,0,{id:17,name:'备用',isSelected:false});await page.reload();
      } else if(change==='removed'){
        state.archives=[{id:17,name:'新选中',isSelected:true},state.archives[1]];await page.reload();
      } else if(change==='restore'){
        state.restoreVersion++;await page.reload();
      } else if(change==='pre-notify'){
        state.restoreVersion++;
      } else if(change==='reused-header'){
        state.restoreVersion++;page.archives[0].restoreVersion=state.restoreVersion;
      } else if(change==='renamed'){
        page.archives[0].name='replacement';
      } else if(change==='switch-back'){
        await page.switchArchive(22);await page.switchArchive(11);
      } else if(change==='detached'){
        page.aboutToDisappear();page.aboutToAppear();await turn();
      } else { page.dataVersion++; }
      const before=plain(state.calls);
      choose(1,'备用');directExport();
      for(const action of actions){action.action();await turn();}
      assert.deepEqual(state.calls,before,change);
      assert.equal(page.pasteArchiveId,-1);assert.equal(page.showCreate,false);assert.equal(page.showFilters,false);
      assert.equal(page.dailyQuestOnly,false);assert.equal(page.uncompletedFirst,true);
      assert.equal(state.saves.length+state.selects.length+state.dialogs.length+state.clipboardReads,0);
    }
  });
  await test('restoring blocks controls before delivery, rollback restores them and a committed replacement invalidates old paste',async()=>{
    const {page,state}=harness();await page.reload();
    const choose=page.archiveSelection(),openPaste=page.importActions()[0].action;
    state.restoring=true;openPaste();choose(1,'备用');assert.equal(page.pasteArchiveId,-1);
    assert.equal(page.currentArchiveId,11);
    state.restoring=false;openPaste();assert.equal(page.pasteArchiveId,11);
    const oldPaste=page.pasteSelection();
    state.restoreVersion++;oldPaste({},0);assert.equal(state.clipboardReads,0);
    await page.reload();page.offerClipboardImport();oldPaste({},0);assert.equal(state.clipboardReads,0);
    page.pasteSelection()({},0);await turn();assert.equal(state.clipboardReads,1);
    page.archiveSelection()(1,'备用');await turn();assert.equal(page.currentArchiveId,22);
    assert.equal(state.expectedRead.restoreVersion,1);
    const gate=state.saveGate=deferred(),pending=page.exportUiaf();await turn();
    state.restoreVersion++;gate.resolve(['/ignored.json']);await pending;
    assert.equal(state.writes.length,0);assert.equal(state.opens.length,0);
  });
  await test('current picker accepts a matching label and ID once, reusing the option list on large archives',async()=>{
    const {page,state}=harness();
    for(let id=23;id<=1044;id++)state.archives.push({id,name:'档案'+id,isSelected:false});
    await page.reload();const choices=page.archiveOptions,choose=page.archiveSelection(),last=choices.length-1;
    assert.equal(choices.length,1024);
    for(const index of [-1,NaN,1.5,choices.length])choose(index,'备用');
    choose(1,'旧名称');page.loading=true;choose(1,'备用');page.loading=false;
    assert.equal(page.currentArchiveId,11);assert.equal(state.calls.length,1);
    choose(last,choices[last].value);choose(1,'备用');await turn();
    assert.equal(page.currentArchiveId,1044);assert.equal(page.archiveOptions,choices);
    assert.deepEqual(state.calls,[['read',11],['select',1044],['read',1044]]);
    page.importActions().find(a=>a.value.id==='app.string.ach_import_clipboard').action();
    assert.equal(page.pasteArchiveId,1044);assert.equal(state.clipboardReads,0);
    assert.match(source,/Select\(this\.archiveOptions\)[\s\S]*?\.onSelect\(this\.archiveSelection\(\)\)/);
  });
  await test('delete confirmation names and removes only its captured archive, and cancellation or leaving cannot delete',async()=>{
    for(const decision of ['delete','cancel','leave']){
      const {page,state}=harness();await page.reload();const gate=deferred();state.dialogGate=gate;
      const pending=page.deleteCurrentArchive();await turn();assert.match(state.dialogs[0].message,/主档案/);
      if(decision==='leave')page.aboutToDisappear();gate.resolve({index:decision==='cancel'?0:1});await pending;
      assert.deepEqual(state.calls.filter(call=>call[0]==='delete'),decision==='delete'?[['delete',11]]:[]);
      if(decision==='delete')assert.equal(page.currentArchiveId,22);assert.equal(page.busy,false);
    }
  });
  await test('only a successful system paste for the still selected archive can read UIAF content',async()=>{
    const {page,state}=harness();await page.reload();
    const paste=()=>page.pageActions().find(action=>action.value.id==='app.string.ach_import_clipboard').action();
    await page.importUiafFromClipboard(0);assert.equal(state.clipboardReads,0);
    paste();assert.equal(state.clipboardReads,0);assert.equal(page.pasteArchiveId,11);
    const previous=page.pasteSelection();
    previous({},1);await turn();assert.equal(state.clipboardReads,0);
    await page.switchArchive(22);await page.importUiafFromClipboard(0);assert.equal(state.clipboardReads,0);
    paste();previous({},0);await turn();assert.equal(state.clipboardReads,0,'old approval cannot transfer to another archive');
    const current=page.pasteSelection();
    current({},0);await turn();assert.equal(state.clipboardReads,1);
    current({},0);await turn();assert.equal(state.clipboardReads,1,'one authorization permits a single read');
    assert.equal(state.reviews.length,0);assert.equal(page.busy,false);
    assert.match(source,/PasteButton\(\)[\s\S]*?\.onClick\(this\.pasteSelection\(\)\)/);
  });
  await test('file and clipboard imports keep all three UIAF strategies and close the input before overwrite confirmation',async()=>{
    for(const strategy of [0,1,2]){
      const {page,state}=harness();await page.reload();state.strategy=strategy;
      state.input=uiaf([{id:101,current:7,status:1,timestamp:0},{id:999,current:4,status:2,timestamp:1700000001}]);
      await page.importUiaf();assert.equal(state.closes,1);assert.equal(state.records.get(11).get(101).status,strategy===0?3:1);
      assert.equal(state.records.get(11).has(301),strategy!==2);assert.equal(state.records.get(11).get(999).current,4);
      assert.deepEqual(state.calls.find(call=>call[0]==='import'),['import',11,strategy,1]);
      assert.equal(state.dialogs.length,strategy===0?0:1);assert.equal(page.busy,false);
      assert.equal(state.toasts.at(-1),'已完成 '+(2-strategy)+' 项 · 新增 1 · 更新 '+(strategy?1:0)+' · 移除 '+(strategy===2?2:0));
      if(strategy!==0){
        const text=state.dialogs[0].message;
        for(const pair of ['文件记录 · 2','新增 · 1','更新 · 1','从已完成变为未完成 · 1',
          '移除 · '+(strategy===2?2:0),'导入后完成数 · '+(strategy===2?'0/5':'1/5')])assert.ok(text.includes(pair),pair);
      }
      state.clipboard=uiaf([{id:102,current:300,status:3,timestamp:1700000002}]);state.strategy=1;page.offerClipboardImport();await page.importUiafFromClipboard(0);
      assert.equal(state.records.get(11).get(102).status,3);assert.equal(page.stats.done,3-strategy);
    }
    const {page,state}=harness();await page.reload();state.strategy=2;state.choice=0;state.input=uiaf([]);
    await page.importUiaf();assert.equal(state.calls.filter(call=>call[0]==='import').length,0);assert.equal(state.records.get(11).size,3);
  });
  await test('all modes are compared once before any write, and dismissing, detaching or switching archives cancels the review',async()=>{
    for(const operation of ['cancel','swipe','leave','change-archive','leave-after-choice','approve','double-click']){
      const {page,state}=harness();await page.reload();state.manualReview=true;
      state.input=JSON.stringify({info:{uiaf_version:'v1.1',export_app:'  Test\u202ELab\n',export_app_version:'a'.repeat(111),
        export_timestamp:'1700000000'},list:[{id:101,current:2,status:1,timestamp:0},{id:999,current:0,status:2,timestamp:1700000000}]});
      const work=page.importUiaf();await turn();
      assert.equal(page.showUiafReview,true);assert.equal(page.busy,true);assert.equal(state.reviews.length,1);
      assert.equal(state.closes,1);assert.equal(state.calls.filter(call=>call[0]==='import').length,0);
      const preview=state.reviews[0];
      assert.equal(preview.source.app,'Test Lab');assert.equal(preview.source.exportedAt,1700000000);
      assert.equal(preview.source.appVersion.length,80);assert.equal(preview.archiveName,'主档案');
      for(const [strategy,expected] of [[0,[1,0,0,0,3,2]],[1,[1,1,0,1,2,1]],[2,[1,1,2,1,1,0]]]){
        const counts=preview.forStrategy(strategy);
        assert.deepEqual([counts.added,counts.updated,counts.removed,counts.regressed,counts.mergedDone,counts.visibleDone],expected);
        assert.equal(counts.visibleTotal,5);assert.equal(counts.unknownCount,1);
      }
      assert.equal(state.workerCalls,1);assert.equal(state.calls.filter(call=>call[0]==='read').length,2);
      if(operation==='leave')page.aboutToDisappear();
      if(operation==='change-archive')page.currentArchiveId=22;
      if(operation!=='swipe')page.dismissUiafReview(operation==='cancel'?undefined:0);
      if(operation==='double-click')page.dismissUiafReview(2);
      if(operation==='leave-after-choice')page.aboutToDisappear();
      assert.equal(state.calls.filter(call=>call[0]==='import').length,0);
      page.finishUiafReview();page.finishUiafReview();await work;
      assert.equal(page.showUiafReview,false);assert.equal(page.busy,false);assert.equal(page.importing,false);
      const writes=state.calls.filter(call=>call[0]==='import');
      assert.deepEqual(writes,operation==='approve'||operation==='double-click'?[['import',11,0,1]]:[]);
      assert.equal(state.dialogs.length,0);
    }
  });
  await test('invalid files and an interrupted worker cannot open destructive confirmation or commit',async()=>{
    for(const fault of ['duplicate','fraction','partial','bad-value','bad-source','leave','change-archive']){
      const {page,state}=harness();await page.reload();state.strategy=2;
      state.input=uiaf([{id:1,current:7,status:1,timestamp:0}]);
      if(fault==='duplicate')state.input=state.input.replace('"list":','"list":[],"list":');
      if(fault==='fraction')state.input=state.input.replace('"current":7','"current":7.000000000000000001');
      if(['partial','bad-value','bad-source'].includes(fault)){
        state.workerOutput={source:{version:'v1.1',app:'',appVersion:''},
          rows:new Float64Array(fault==='partial'?[1]:[1,1,2,fault==='bad-value'?7:1,0]).buffer};
        if(fault==='bad-source')state.workerOutput.source.app='x'.repeat(161);
      }
      if(fault==='leave'||fault==='change-archive')state.workerGate=deferred();
      const pending=page.importUiaf();await turn();
      if(fault==='leave'){page.aboutToDisappear();assert.equal(state.cancelled,1);}
      if(fault==='change-archive')page.currentArchiveId=22;
      state.workerGate?.resolve();await pending;
      assert.equal(state.workerCalls,1);assert.equal(state.dialogs.length,0);assert.equal(state.reviews.length,0);
      assert.equal(state.calls.filter(row=>row[0]==='import').length,0);assert.equal(state.records.get(11).size,3);
    }
  });
  await test('UIAF cancellation stays modal through rollback and late callbacks cannot stop the next write',async()=>{
    const {page,state,model}=harness();await page.reload();
    state.input=uiaf([{id:201,status:3,current:1,timestamp:110}]);
    const begin=async()=>{
      const shown=deferred(),gate=deferred();
      state.writeFlow=async(current,report)=>{
        report(new model.UiafWriteProgress(0,1));
        shown.resolve({current,report});await gate.promise;
      };
      const done=page.importUiaf(),signals=await shown.promise;
      return {...signals,done,gate};
    };
    const actions=[];
    for(const route of ['button','back','escape','modal']){
      const writing=await begin();
      assert.equal(page.writeProgress.processed,0);assert.equal(page.busy,true);
      assert.equal(page.importing,true);assert.equal(page.stoppingWrite,false);
      for(const old of actions)old();
      assert.equal(writing.current(),true);
      const cancel=page.writeAction(page.writeTicket),dismiss=page.dismissWrite(page.writeTicket);
      actions.push(cancel,dismiss);
      if(route==='button')cancel();
      if(route==='back')assert.equal(page.onBackPress(),true);
      if(route==='escape'){
        let stopped=false;
        assert.equal(page.onSearchKey({type:0,keyCode:2070,metaKey:0,getModifierKeyState:()=>false,
          stopPropagation(){stopped=true;}}),true);
        assert.equal(stopped,true);
      }
      if(route==='modal')dismiss({dismiss:()=>assert.fail('do not dismiss before rollback')});
      assert.equal(writing.current(),false);
      writing.report(new model.UiafWriteProgress(1,1,true));
      assert.equal(page.stoppingWrite,true);assert.equal(page.writeProgress.committing,false);
      writing.gate.resolve();await writing.done;
      assert.equal(page.busy,false);assert.equal(page.writeProgress,undefined);assert.equal(page.importing,false);
      assert.equal(state.records.get(11).has(201),false);assert.deepEqual(state.toasts,[]);
    }
    const last=await begin();
    last.report(new model.UiafWriteProgress(1,1,true));
    page.writeAction(page.writeTicket)();assert.equal(page.onBackPress(),true);
    assert.equal(page.stoppingWrite,false);assert.equal(last.current(),true);
    last.gate.resolve();await last.done;
    assert.equal(state.calls.filter(call=>call[0]==='import').length,1);
    assert.equal(state.records.get(11).get(201).status,3);
    assert.equal(page.writeProgress,undefined);assert.equal(page.busy,false);
    assert.match(source,/\.bindContentCover\(this\.writeProgress !== undefined, this\.writeDialog\(\)/);
    assert.match(source,/\.onClick\(this\.writeAction\(this\.writeTicket\)\)/);
  });
  await test('UIAF loses ownership mid-write on a new selection or detach without publishing success',async()=>{
    for(const cause of ['selection','detach']){
      const {page,state,model}=harness();await page.reload();
      state.input=uiaf([{id:201,status:3,current:1,timestamp:110}]);
      const gate=deferred(),shown=deferred();
      state.writeFlow=async(current,report)=>{
        report(new model.UiafWriteProgress(0,1));shown.resolve(current);await gate.promise;
      };
      const task=page.importUiaf(),current=await shown.promise;
      if(cause==='selection'){
        state.archives=[{id:22,name:'备用',isSelected:true}];page.dataVersion++;page.onArchivesChanged();
      }else page.aboutToDisappear();
      assert.equal(current(),false);gate.resolve();await task;await turn();
      assert.equal(state.records.get(11).has(201),false);assert.deepEqual(state.toasts,[]);
      if(cause==='selection'){assert.equal(page.currentArchiveId,22);assert.equal(page.writeProgress,undefined);}
    }
  });
  await test('multi-chunk imports preserve the entire integer and timestamp ranges and ignore late dialog approvals',async()=>{
    const {page,state}=harness();await page.reload();
    state.input=uiaf(Array.from({length:2049},(_,index)=>({id:4294967295-index,current:4294967295,status:-1,timestamp:-62135596800})));
    await page.importUiaf();
    assert.equal(state.records.get(11).size,2052);
    const first=state.records.get(11).get(4294967295);assert.equal(first.current,4294967295);assert.equal(first.timestamp,-62135596800);
    state.strategy=1;state.input=uiaf([{id:101,current:1,status:0,timestamp:0}]);
    const gate=state.dialogGate=deferred();const pending=page.importUiaf();await turn();
    assert.equal(state.dialogs.length,1);page.aboutToDisappear();gate.resolve({index:1});await pending;
    assert.equal(state.records.get(11).get(101).status,3);
  });
  await test('bounded file reads reject size, partial data, changing size and malformed UTF8 before import',async()=>{
    for(const fault of ['empty','huge','fraction','short','changed','utf8']){
      const {page,state}=harness();await page.reload();state.input=uiaf([]);
      if(fault==='empty')state.statSize=0;if(fault==='huge')state.statSize=32*1024*1024+1;if(fault==='fraction')state.statSize=1.5;
      if(fault==='short')state.shortRead=true;if(fault==='changed')state.afterSize=1;if(fault==='utf8'){state.bytes=Buffer.from([0xff]);state.input='x';}
      await page.importUiaf();assert.equal(state.calls.filter(call=>call[0]==='import').length,0);assert.equal(state.closes,1);assert.equal(page.busy,false);
      if(['empty','huge','fraction'].includes(fault))assert.equal(state.allocations.length,0);assert.match(state.toasts.at(-1),/导入失败/);
    }
  });
  await test('file pickers, clipboard and overwrite confirmations cannot complete against a departed page',async()=>{
    for(const operation of ['file','clipboard','overwrite']){
      const {page,state}=harness();await page.reload();const gate=deferred();state.input=uiaf([]);state.clipboard=state.input;
      if(operation==='file')state.selectGate=gate;if(operation==='clipboard')state.clipboardGate=gate;
      if(operation==='overwrite'){state.strategy=2;state.dialogGate=gate;}
      if(operation==='clipboard')page.offerClipboardImport();
      const pending=operation==='clipboard'?page.importUiafFromClipboard(0):page.importUiaf();await turn();page.aboutToDisappear();
      gate.resolve(operation==='file'?['/picked.json']:{index:1});await pending;
      assert.equal(state.calls.filter(call=>call[0]==='import').length,0);assert.equal(page.busy,false);
      if(operation==='file')assert.equal(state.opens.length,0);
    }
  });
  await test('export owns one archive, checks UTF8 writes and picker cancellation, and holds the busy guard',async()=>{
    for(const outcome of ['write','cancel','short','leave']){
      const {page,state}=harness();await page.reload();state.exportText='{"name":"胡桃🔥"}';const gate=deferred();state.saveGate=gate;
      const pending=page.exportUiaf();await turn();await page.exportUiaf();await page.switchArchive(22);
      assert.deepEqual(state.calls.filter(call=>call[0]==='export'),[['export',11]]);assert.equal(state.saves.length,1);
      assert.equal(state.saves[0].newFileNames[0],'主档案.json');assert.equal(page.currentArchiveId,11);
      if(outcome==='leave')page.aboutToDisappear();if(outcome==='short')state.shortWrite=true;
      gate.resolve(outcome==='cancel'?[]:['/export.json']);await pending;
      assert.equal(state.opens.length,outcome==='write'||outcome==='short'?1:0);assert.equal(state.closes,state.opens.length);
      assert.equal(page.busy,false);if(outcome==='write'){assert.equal(state.writes[0],state.exportText);assert.match(state.toasts.at(-1),/导出成功/);}
      if(outcome==='short'){assert.match(state.toasts.at(-1),/写入不完整/);assert.ok(state.toasts.every(message=>!message.includes('导出成功')));}
    }
  });
  await test('restoring an archive invalidates old save, open, delete, paste and review callbacks even if its ID is reused',async()=>{
    for(const action of ['save','select','delete','paste','review']){
      const {page,state}=harness();state.archives[0].createdAt=777;await page.reload();
      const gate=deferred();state.input=state.clipboard=uiaf([{id:201,status:3,current:1,timestamp:110}]);
      let pending;
      if(action==='save'){state.saveGate=gate;pending=page.exportUiaf();}
      if(action==='select'){state.selectGate=gate;pending=page.importUiaf();}
      if(action==='delete'){state.dialogGate=gate;pending=page.deleteCurrentArchive();}
      if(action==='paste'){state.clipboardGate=gate;page.offerClipboardImport();pending=page.importUiafFromClipboard(0);}
      if(action==='review'){state.manualReview=true;pending=page.importUiaf();}
      await turn();assert.equal(page.busy,true,action);
      if(action==='save'){assert.equal(state.expectedExport.name,'主档案');assert.equal(state.expectedExport.createdAt,777);}
      if(action==='review'){assert.equal(page.showUiafReview,true);assert.equal(state.expectedRead.name,'主档案');}
      state.archives[0]={id:11,name:'重建',isSelected:true,createdAt:888};
      state.records.set(11,new Map());page.dataVersion++;page.onArchivesChanged();
      assert.equal(page.showUiafReview,false);gate.resolve(action==='delete'?{index:1}:['/old.json']);
      await pending;await turn();
      assert.equal(page.busy,false);assert.equal(page.currentName(),'重建');assert.equal(page.stats.done,0);
      assert.equal(state.expectedRead.createdAt,888);assert.equal(state.writes.length,0);
      assert.equal(state.opens.length,action==='review'?1:0);
      assert.ok(state.calls.every(call=>!['delete','import'].includes(call[0])));
    }
  });
  await test('external notifications replace idle lists, local commits consume their own refresh and stale callbacks stay inert',async()=>{
    const {page,state,service}=harness();await page.reload();
    const old=page.entrySource.rows[0];
    let headers=0;const load=service.getArchives;service.getArchives=async()=>{headers++;return load();};
    await page.setCompletion(old,!old.completed);await turn();
    assert.equal(headers,0);assert.equal(state.calls.filter(call=>call[0]==='read').length,1);
    assert.equal(state.published,1);
    assert.equal(page.pendingReload,false);assert.equal(page.busy,false);
    state.archives=[{id:22,name:'备用',isSelected:true}];page.dataVersion++;page.onArchivesChanged();await turn();
    assert.equal(headers,1);assert.equal(page.currentArchiveId,22);assert.equal(page.stats.done,0);
    await page.setCompletion(old,!old.completed);assert.equal(state.calls.filter(call=>call[0]==='complete').length,1);
    page.aboutToDisappear();page.dataVersion++;page.onArchivesChanged();await turn();assert.equal(headers,1);
  });
  await test('late archive reload and completion cannot replace a newer page attachment or mutate stale view state',async()=>{
    const {page,state}=harness();await page.reload();const gate=deferred();state.archiveGate=gate;
    const old=page.reload();state.archiveGate=undefined;state.archives=[{id:22,name:'备用',isSelected:true}];await page.reload();
    gate.resolve();await old;assert.equal(page.currentArchiveId,22);
    const other=harness();await other.page.reload();const completion=deferred();other.state.completionGate=completion;
    const saving=other.page.setCompletion(other.page.entrySource.rows[0],true);await turn();other.page.aboutToDisappear();
    const before=other.page.stats.done;completion.resolve();await saving;assert.equal(other.page.stats.done,before);
  });
  await test('the previous attachment cannot release a new picker or apply an unreviewed archive identity',async()=>{
    const {page,state,service}=harness();await page.reload();
    const old=deferred(),fresh=deferred();state.selectGate=old;
    const previous=page.importUiaf();await turn();page.aboutToDisappear();page.aboutToAppear();await turn();
    state.selectGate=fresh;const next=page.importUiaf();await turn();assert.equal(page.busy,true);
    old.resolve([]);await previous;assert.equal(page.busy,true);
    fresh.resolve([]);await next;assert.equal(page.busy,false);
    const gate=deferred();state.dialogGate=gate;let captured;
    service.deleteArchive=async(id,expected)=>{captured=expected;};
    const pending=page.deleteCurrentArchive();await turn();page.archives[0].name='replacement';
    gate.resolve({index:1});await pending;
    assert.equal(captured.id,11);assert.equal(captured.name,'主档案');
  });
  await test('native layout binds both views, all archive actions, split viewport and themed category/reward icons',()=>{
    assert.match(source,/\.bindSheet\(\$\$this\.showUiafReview/);
    assert.match(source,/onDisappear: \(\): void => \{ this\.finishUiafReview\(\); \}/);
    const visibleSource=source.split('\n').filter(line=>!/^\s*(?:\/\/|\/\*|\*)/.test(line)).join('\n');
    assert.doesNotMatch(visibleSource,/[\u4e00-\u9fff]/,'achievement page UI comes from locale resources');
    assert.match(source,/PageToolbar\(\{ embedMode: this\.embedMode/);assert.match(source,/else if \(this\.gridMode\) \{\s*this\.categoryGrid\(\)/);
    assert.match(source,/if \(this\.isWide\) \{ this\.categoryPanel\(\) \}\s*this\.entryList\(\)/);
    assert.match(source,/\.onAreaChange\([\s\S]*?this\.onContentAreaChange\(Number\(area\.width\)\)/);
    assert.match(source,/\.onClick\(\(\) => this\.openCategory\(entry\.category\.id\)\)/);
    assert.match(source,/Grid\(this\.groupsScroller\)[\s\S]*?AchievementPage\.categoryKey\(entry\)/);
    assert.match(source,/\.listDirection\(Axis\.Horizontal\)/);
    for(const field of ['panelScroller','chipsScroller','groupsScroller']){
      assert.ok(source.includes('this.categoryVisibility(this.'+field+', visible)'));
    }
    assert.match(source,/Checkbox\([\s\S]*?\.onChange\(\(done: boolean\) => this\.setCompletion\(row, done\)\)/);
    assert.doesNotMatch(source,/slot === 0 \? '列表' : '网格'/);assert.doesNotMatch(source,/\.select\(row\.completed\)\.width\(44\)/);
    assert.match(source,/MetaIcon\(\{ category: 'AchievementIcon'/);assert.match(source,/MetaIcon\(\{ category: 'ItemIcon', name: 'UI_ItemIcon_201'/);
    assert.doesNotMatch(source,/#[0-9A-Fa-f]{6,8}\b/);assert.doesNotMatch(source,/this\.statsCard\(\)|PageHeader\(/);
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
