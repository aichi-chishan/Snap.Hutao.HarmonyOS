const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const loadDocument=require('./helpers/json-document.cjs');
const source=fs.readFileSync('entry/src/main/ets/pages/CultivationPage.ets','utf8').replaceAll('\r\n','\n');
const modelSource=fs.readFileSync('entry/src/main/ets/viewmodel/CultivationViewModel.ets','utf8').replaceAll('\r\n','\n');
function modelMethods(first,last){
  const start=modelSource.indexOf('  '+first+'('),end=modelSource.indexOf('  '+last+'(',start);
  assert.ok(start>=0&&end>start,first);
  return 'class CultivationViewModel {\n'+modelSource.slice(start,end)+'\n}\nmodelType=CultivationViewModel;\n';
}
function harness() {
  const review=fs.readFileSync('entry/src/main/ets/components/InventoryReviewDialog.ets','utf8');
  const code=modelMethods('private static materialOrder','private static filterValues')+
    review.slice(review.indexOf('export class InventoryReviewDialog')).replace('export class','class')+'\nclass Page {\n'+source.slice(source.indexOf('  private acceptReview('),source.indexOf('  @Builder\n  draftSheet()'))+
    source.slice(source.indexOf('  private ownsInventoryRead('),source.indexOf('  private finishPlanAction('))+'\n} result=Page;';
  const compiled=ts.transpileModule(code,{reportDiagnostics:true,compilerOptions:{target:ts.ScriptTarget.ES2022}});
  assert.equal(compiled.diagnostics.length,0);
  const text=' '.repeat(530000)+'{"materials":[{"itemId":104003,"count":17}]}';
  const data=Buffer.from(text);
  const state={text,opens:0,reads:0,closes:0,offset:0,commits:[],messages:[],toasts:[]};
  const picker={DocumentSelectOptions:class{},DocumentViewPicker:class{
    async select(opts){assert.equal(opts.maxSelectNumber,1);return ['fixture'];}
  }};
  const JsonDocument=loadDocument({
    OpenMode:{READ_ONLY:1},async open(){state.opens++;return {fd:5};},async close(){state.closes++;},
    async stat(){return {size:data.length};},async read(fd,bytes,{length}){
      new Uint8Array(bytes).set(data.subarray(state.offset,state.offset+length));state.offset+=length;
      state.reads++;state.onRead?.();return state.short?length-1:length;
    },
  });
  const env={result:undefined,modelType:undefined,picker,JsonDocument,$r:id=>({id}),UiSurface:{dialogMaterial(){}}};
  vm.runInNewContext(compiled.outputText,env);
  const page=Object.assign(new env.result(),{
    vm:Object.assign(new env.modelType(),{currentProjectId:3,inventoryRevision:1,inventoryRows:[],async importInventoryText(project,text,confirm,current){
      const accepted=await confirm({project:'Test',origin:'UIIF v1.0 · UID 100000001',added:2,changed:1,unchanged:0,kept:3,zero:1,skipped:4});
      if(!accepted||!current())return '';
      this.inventoryRevision++;state.commits.push([project,text]);return 'merged';
    }}),
    attached:true,review:0,incompleteFirst:false,inventorySource:{notifyDataReload(rows){state.visible=[...rows];}},
    getUIContext:()=>({
      getHostContext:()=>({resourceManager:{getStringSync:id=>id}}),
      getPromptAction:()=>({async showDialog(opts){state.preview=opts.message;state.onReview?.();return {index:state.cancel?0:1};}})
    }),
    finishPlanAction(message){state.messages.push(message);},toast(message){state.toasts.push(message);},
  });
  page.openMaterialSheet(true);return {state,page};
}
test('stock uses a native title outside the scrolling page and avoids the wide anchor popup',()=>{
  const sheet=source.slice(source.indexOf('.bindSheet($$this.showInventory'),source.indexOf('  inventoryMaterialRow('));
  assert.ok(sheet.includes('preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM'));
  assert.ok(sheet.includes('title: { title: this.editInventory ?'));
  assert.ok(sheet.includes('app.string.stock_title'));assert.ok(sheet.includes('app.string.ui_cultivation_material_statistics'));
  assert.doesNotMatch(source,/Text\(this\.editInventory \? \$r\('app.string.stock_title'/);
});
test('inventory import retains its review through all reads and commits once',async()=>{
  const {page,state}=harness();await page.importInventoryFile();
  assert.equal(state.reads,3);assert.equal(state.closes,1);
  assert.deepEqual(state.commits,[[3,state.text]]);assert.deepEqual(state.messages,['merged']);
});
test('the gap sheet uses the actual material filter for credited EXP, query changes and a replacement project',()=>{
  const {page,state}=harness();
  const ids=()=>state.visible.map(row=>row.itemId);
  const covered={itemId:104003,name:'Purple',planned:1,current:0,shortfall:0,availableToday:false,
    experience:{credit:20000,missing:0}};
  const partial={...covered,shortfall:1,experience:{credit:15000,missing:5000}};
  const spare={itemId:104002,name:'Blue',planned:0,current:4,shortfall:0,availableToday:false};
  const needed={itemId:104301,name:'Talent',planned:2,current:1,shortfall:1,availableToday:true};
  page.vm.inventoryRows=[needed,spare,covered];
  page.openMaterialSheet(false);const sheet=page.inventorySheetId;
  assert.deepEqual(ids(),[104003,104301]);
  page.changeGapFilter(false,true);assert.deepEqual(ids(),[104301,104003]);
  page.changeGapFilter(true,true);assert.deepEqual(ids(),[104301]);
  page.changeMaterialQuery(sheet,'Purple');assert.equal(page.allCovered,false);assert.deepEqual(ids(),[]);
  page.vm.inventoryRows=[needed,spare,partial];page.refreshMaterials();
  assert.deepEqual(ids(),[104003]);assert.equal(state.visible[0].experience.missing,5000);
  page.changeMaterialQuery(sheet,'');assert.deepEqual(ids(),[104301,104003]);
  page.vm.inventoryRows=[covered,spare];page.refreshMaterials();
  assert.deepEqual(ids(),[]);assert.equal(page.allCovered,true);
  page.changeGapFilter(true,false);assert.deepEqual(ids(),[104003]);assert.equal(page.allCovered,false);
  page.changeGapFilter(true,true);page.changeMaterialQuery(sheet,'previous');
  page.vm.currentProjectId=4;page.vm.inventoryRows=[partial];page.refreshMaterials();
  assert.equal(page.missingOnly,false);assert.equal(page.materialQuery,'');assert.deepEqual(ids(),[104003]);
  page.changeGapFilter(true,true);page.vm.inventoryRows=[];page.refreshMaterials();
  assert.equal(page.allCovered,false,'a project without material requirements is not a completed list');
  page.vm.inventoryRows=[covered,spare];page.openMaterialSheet(true);
  page.changeGapFilter(true,true);page.changeMaterialQuery(sheet,'previous');
  assert.equal(page.missingOnly,false);assert.equal(page.materialQuery,'');assert.deepEqual(ids(),[104002,104003]);
  assert.equal(state.commits.length,0);assert.equal(state.opens,0);
});
test('an interrupted inventory read cannot write after leaving or reopening the same sheet',async()=>{
  for(const reason of ['switch','reopen','close','leave','short']){
    const {page,state}=harness();state.onRead=()=>{
      if(reason==='switch')page.vm.currentProjectId=4;
      if(reason==='reopen')page.openMaterialSheet(true);
      if(reason==='close')page.showInventory=false;
      if(reason==='leave')page.attached=false;
      if(reason==='short')state.short=true;
    };
    await page.importInventoryFile();
    assert.equal(state.closes,1);assert.equal(state.reads,1);assert.equal(state.commits.length,0);
    assert.equal(state.toasts.length,Number(reason==='short'),reason);
  }
});
test('a review of inventory quantities is single-use and cannot survive a changed sheet or revision',async()=>{
  for(const mode of ['cancel','reopen','revision','repeat']){
    const {page,state}=harness();state.onReview=()=>{
      if(mode==='cancel')state.cancel=true;
      if(mode==='reopen')page.openMaterialSheet(true);
      if(mode==='revision')page.vm.inventoryRevision++;
    };
    const pending=page.importInventoryFile();await page.importInventoryFile();await pending;
    assert.equal(state.opens,1);assert.equal(page.inventoryReading,false);
    assert.match(state.preview,/stock_new · 2/);assert.match(state.preview,/stock_skipped · 4/);
    assert.ok(state.preview.includes('UID 100000001'));
    assert.equal(state.commits.length,Number(mode==='repeat'));
  }
});

function repairPage() {
  const handlers=['private repairMessage','private confirmRepair','private chooseRepair','private finishRepair',
    'private async checkExperience','private syncMaterialClock','private refreshSavedPlan','private flushPlanRefresh',
    'private loadSavedPlan','private syncPlanRows','private preferencesRestored','aboutToDisappear','accountChanged',
    'aboutToAppear','loadData','private refreshTargetRows','private clearInventoryEdit',
    'private cancelAccountReload','private scheduleAccountReload','private stockChanged','private async flushStockRefresh',
    'private localeChanged'];
  const body=handlers.map(signature=>{
    const start=source.indexOf('  '+signature+'(');assert.ok(start!==-1,signature);
    return source.slice(start,source.indexOf('\n  }',start)+4);
  }).join('\n');
  const compiled=ts.transpileModule(modelMethods('watchRoster','invalidate')+'class ReviewPage {\n'+body+'\n}\nresult=ReviewPage;',
    {compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const state={previews:[],messages:[],writes:0,loads:0,attempts:0,restores:0,rosters:[],ready:0,
    stockChecks:0,displayUpdates:0,cancelledDrafts:0,targetUpdates:0,
    switching:false,listeners:new Set(),timers:new Map(),nextTimer:6};
  const users={
    isSessionTransitionPending:()=>state.switching,
    addSessionRevisionListener(listener){state.listeners.add(listener);return ()=>state.listeners.delete(listener);},
  };
  const env={result:undefined,modelType:undefined,$r:id=>({id}),UserService:{getInstance:()=>users},
    setTimeout(callback,delay){assert.equal(delay,0);state.timers.set(++state.nextTimer,callback);return state.nextTimer;},
    clearTimeout(id){state.timers.delete(id);}};
  vm.runInNewContext(compiled.outputText,env);
  const model=Object.assign(new env.modelType(),{currentProjectId:4,canCheckExperience:true,planEntries:[{id:3}],
    targets:[],invalidate(){},clearCandidates(){this.targets=[];},filteredTargets(){return this.targets;},
    async load(uid){state.rosters.push(uid);},
    hasNewStock(){state.stockChecks++;return false;},async refreshDisplay(){state.displayUpdates++;},
    planDataVersion:1,planRevision:0,refreshMaterialRotation(){return false;},nextMaterialChange(){return 0;},
    restorePlanPreferences(){state.restores++;},
    async loadPlan(){if(!this.planBusy){state.loads++;this.planDataVersion=page.cultivationDataVersion;}},
    async repairLegacyExperience(id,confirm,current,describe){
      assert.equal(id,4);state.attempts++;this.planBusy=true;
      try{
        if(state.noMatch)return describe(0);
        const preview={projectName:'Current',rows:[{entryId:3}],resetCount:1};
        state.previews.push(preview);
        if(await confirm(preview)&&current()){state.writes++;state.onCommit?.();return describe(1);}
        return '';
      }finally{this.planBusy=false;}
    }});
  const page=Object.assign(new env.result(),{vm:model,attached:true,routeVisible:true,foreground:true,review:0,
    cultivationDataVersion:1,accountReload:-1,accountRequest:0,rosterWatch:0,pendingAccountReload:false,planRowsRevision:0,
    planSource:{notifyDataReload(rows){state.plans=[...rows];}},findFocus:{cancel(){}},
    inventorySource:{notifyDataReload(rows){state.materials=[...rows];}},
    draftVm:{cancel(){state.cancelledDrafts++;}},materialClock:{cancel(){},schedule(){}},
    targetSource:{notifyDataReload(rows){state.targets=[...rows];state.targetUpdates++;}},
    finishPlanAction(message){state.messages.push(message);},planReady(){state.ready++;},refreshPlanVocabulary(){},
    toast(message){assert.fail(message);},
    getUIContext:()=>({getHostContext:()=>({resourceManager:{getStringSync:(id,n)=>[id,n].join('/')}})})});
  const transition=pending=>{state.switching=pending;for(const listener of [...state.listeners])listener();};
  const flush=async()=>{for(const [id,callback] of [...state.timers])if(state.timers.delete(id))callback();await Promise.resolve();};
  return {page,state,model,transition,flush};
}
test('session transitions revoke candidate rows and the previous review, then coalesce the committed owner reload',async()=>{
  const {page,model,state,transition,flush}=repairPage();
  Object.assign(page,{currentUid:'100000001',isLoggedIn:true,currentUserId:1});
  model.targets=[{avatarId:10000046}];
  page.aboutToAppear();await flush();
  assert.equal(state.listeners.size,1);assert.equal(page.targetCount,1);assert.equal(state.loads,1);
  const pending=page.checkExperience();page.chooseRepair(state.previews[0],true);
  page.showInventory=true;page.showDraft=true;page.showResin=true;
  transition(true);await pending;await flush();
  assert.equal(page.targetCount,0);assert.deepEqual(state.targets,[]);
  assert.equal(page.showInventory,false);assert.equal(page.showDraft,false);assert.equal(page.showResin,false);
  assert.equal(page.resolveRepair,undefined);assert.equal(state.writes,0);assert.deepEqual(state.messages,[]);
  page.currentUserId=2;page.accountChanged();
  assert.equal(state.timers.size,0,'published fields must not start reads during a pending transition');
  transition(false);page.accountChanged();
  assert.equal(state.timers.size,1);assert.equal(state.loads,1);await flush();
  assert.equal(state.loads,2);assert.deepEqual(state.rosters,['100000001','100000001']);
  page.finishRepair();assert.equal(state.writes,0,'a same-UID switch cannot revive an old approval');
  page.accountChanged();assert.equal(state.timers.size,1);
  transition(true);assert.equal(state.timers.size,0);
  page.isLoggedIn=false;page.currentUserId=0;page.currentUid='';transition(false);await flush();
  assert.deepEqual(state.rosters,['100000001','100000001','']);
  page.accountChanged();assert.equal(state.timers.size,1);
  page.aboutToDisappear();assert.equal(state.listeners.size,0);assert.equal(state.timers.size,0);
  transition(true);transition(false);await flush();
  assert.equal(state.loads,3);assert.equal(page.targetCount,0);
});
test('cross-level review stays offline, one explicit confirmation after dismissal writes only once',async()=>{
  const {page,state}=repairPage();const pending=page.checkExperience();
  await page.checkExperience();assert.equal(state.attempts,1);assert.equal(page.showRepair,true);
  assert.equal(page.repairSummary,state.previews[0]);assert.equal(state.writes,0);
  page.chooseRepair(state.previews[0],true);page.chooseRepair(state.previews[0],false);
  assert.equal(state.writes,0,'wait for the native sheet to finish closing');
  page.finishRepair();page.finishRepair();await pending;
  assert.equal(state.writes,1);assert.equal(page.checkingExperience,false);
  assert.deepEqual(state.messages,['app.string.cultivate_repair_added/1']);
  const retry=page.checkExperience();page.chooseRepair(state.previews[0],true);
  assert.equal(page.showRepair,true,'previous body cannot accept another session');
  page.chooseRepair(state.previews[1],false);page.finishRepair();await retry;assert.equal(state.writes,1);
  state.noMatch=true;await page.checkExperience();assert.equal(page.showRepair,false);
  assert.equal(state.messages[1],'app.string.cultivate_repair_none/');
});
test('dismissing or replacing a project invalidates the panel and an external change refreshes after the lock releases',async()=>{
  for(const reason of ['swipe','route','background','restore','detach','replacement','project']){
    const {page,state,model}=repairPage();const pending=page.checkExperience();
    if(reason!=='swipe')page.chooseRepair(state.previews[0],true);
    if(reason==='route'){page.routeVisible=false;page.syncMaterialClock();}
    if(reason==='background'){page.foreground=false;page.syncMaterialClock();}
    if(reason==='restore')page.preferencesRestored();
    if(reason==='detach')page.aboutToDisappear();
    if(reason==='replacement'){page.cultivationDataVersion++;page.refreshSavedPlan();}
    if(reason==='project')model.currentProjectId=9;
    page.finishRepair();await pending;assert.equal(state.writes,0,reason);
    assert.equal(state.messages.length,0);assert.equal(page.showRepair,false);assert.equal(page.resolveRepair,undefined);
    if(reason==='replacement')assert.equal(state.loads,1);
    assert.equal(state.restores,Number(reason==='restore'));
  }
  assert.match(source,/\.bindSheet\(\$\$this\.showRepair,[\s\S]*?SheetType\.CENTER : SheetType\.BOTTOM/);
  const panel=fs.readFileSync('entry/src/main/ets/components/CultivationRepairPanel.ets','utf8');
  assert.match(panel,/LazyForEach\(this\.rows/);assert.match(panel,/UiSurface\.scrollEdge/);
  assert.match(panel,/this\.decide\(this\.summary, true\)/);assert.match(panel,/this\.decide\(this\.summary, false\)/);
});

test('external updates during a failed repair wait for both an unlocked plan and a visible page', async () => {
  for (const cause of ['visible', 'route', 'background', 'earlyResume', 'detach', 'restore']) {
    const {page, state, model} = repairPage();
    model.repairLegacyExperience = async () => {
      model.planBusy = true;
      if (cause === 'route' || cause === 'earlyResume') page.routeVisible = false;
      if (cause === 'background') page.foreground = false;
      page.syncMaterialClock();
      page.cultivationDataVersion++; page.refreshSavedPlan();
      page.cultivationDataVersion++; page.refreshSavedPlan();
      if (cause === 'earlyResume') { page.routeVisible = true; page.syncMaterialClock(); }
      if (cause === 'detach') page.aboutToDisappear();
      if (cause === 'restore') page.preferencesRestored();
      assert.equal(state.loads, 0, cause);
      model.planBusy = false;
      // A failed comparison returns a nonempty error message through writePlan.
      return 'stale snapshot';
    };
    await page.checkExperience();
    if (cause === 'detach' || cause === 'restore') {
      assert.equal(state.loads, 0, cause);
      assert.equal(page.pendingPlanRefresh, false, cause);
      continue;
    }
    if (!page.routeVisible || !page.foreground) {
      assert.equal(state.loads, 0, cause);
      page.routeVisible = true; page.foreground = true;
      page.syncMaterialClock();
    }
    page.syncPlanRows(); page.syncMaterialClock();
    assert.equal(state.loads, 1, cause);
    assert.equal(model.planDataVersion, 3, cause);
    assert.equal(page.pendingPlanRefresh, false, cause);
  }
});

test('a repair commit consumes its own notification, but a newer external version is read once', async () => {
  for (const newer of [false, true]) {
    const {page, state, model} = repairPage();
    state.onCommit = () => {
      page.cultivationDataVersion++; page.refreshSavedPlan();
      const readVersion = page.cultivationDataVersion;
      if (newer) { page.cultivationDataVersion++; page.refreshSavedPlan(); }
      model.planDataVersion = readVersion;
      page.syncPlanRows();
      assert.equal(state.loads, 0, 'the write still owns the lock');
    };
    const pending = page.checkExperience();
    page.chooseRepair(state.previews[0], true); page.finishRepair();
    await pending;
    page.syncPlanRows(); page.refreshSavedPlan();
    assert.equal(state.writes, 1);
    assert.equal(state.loads, Number(newer));
    assert.equal(model.planDataVersion, page.cultivationDataVersion);
  }
});

test('the preference and cultivation notifications from one restore share the scheduled plan read',async()=>{
  const {page,state,model,flush}=repairPage();
  page.preferencesRestored();
  page.cultivationDataVersion++;page.refreshSavedPlan();page.syncPlanRows();
  assert.equal(page.accountReload,7);assert.equal(state.loads,0);
  await flush();assert.equal(page.accountReload,-1);
  assert.equal(state.loads,1);assert.equal(page.pendingPlanRefresh,false);
  assert.equal(model.planDataVersion,page.cultivationDataVersion);
});

test('hidden account changes immediately revoke editor state and combine roster, project, stock and locale refreshes',async()=>{
  for(const hidden of ['routeVisible','foreground']){
    const {page,model,state,transition,flush}=repairPage();
    Object.assign(page,{currentUid:'100000001',isLoggedIn:true,currentUserId:1});
    model.targets=[{avatarId:10000046}];page.aboutToAppear();await flush();
    assert.equal(state.loads,1);assert.equal(page.targetCount,1);
    Object.assign(page,{showInventory:true,inventoryCountText:'43',inventoryReading:true,materialRowCount:2,
      showDraft:true,showCreateProject:true,projectName:'old draft',matchingGoals:1});
    page[hidden]=false;page.syncMaterialClock();transition(true);
    assert.equal(page.pendingAccountReload,true);assert.equal(page.targetCount,0);
    assert.equal(page.matchingGoals,0);assert.equal(page.materialRowCount,0);
    assert.deepEqual([state.targets,state.plans,state.materials],[[],[],[]]);
    assert.equal(page.inventoryCountText,'');assert.equal(page.inventoryReading,false);
    assert.equal(page.showDraft,false);assert.equal(page.showCreateProject,false);assert.equal(page.projectName,'');
    assert.equal(state.cancelledDrafts,1);
    for(const id of [2,3]){
      page.currentUserId=id;page.accountChanged();page.currentUid='10000000'+id;page.accountChanged();
      transition(false);
      for(let i=0;i<3;i++){
        page.cultivationDataVersion++;page.refreshSavedPlan();page.stockChanged();page.localeChanged();
        page.syncMaterialClock();page.syncPlanRows();
      }
      assert.equal(state.timers.size,0);await flush();
      assert.equal(state.loads,1);assert.deepEqual(state.rosters,['100000001']);
      if(id===2)transition(true);
    }
    page[hidden]=true;page.syncMaterialClock();page.syncMaterialClock();page.syncPlanRows();
    assert.equal(state.timers.size,1);page.refreshSavedPlan();page.stockChanged();page.localeChanged();
    await flush();page.syncMaterialClock();page.syncPlanRows();await flush();
    assert.equal(state.loads,2);assert.deepEqual(state.rosters,['100000001','100000003']);
    assert.equal(state.ready,2);assert.equal(state.stockChecks,0);assert.equal(state.displayUpdates,0);
    assert.equal(model.planDataVersion,page.cultivationDataVersion);
    assert.equal(page.pendingAccountReload,false);assert.equal(page.pendingPlanRefresh,false);
    assert.equal(page.pendingStockRefresh,false);assert.equal(state.timers.size,0);page.aboutToDisappear();
  }
});

test('a hidden first mount waits for both visibility and the committed session',async()=>{
  const {page,state,transition,flush}=repairPage();
  Object.assign(page,{isLoggedIn:true,currentUserId:1,currentUid:'100000001',routeVisible:false,foreground:false});
  page.aboutToAppear();await flush();assert.equal(state.loads,0);assert.deepEqual(state.rosters,[]);
  page.routeVisible=true;page.syncMaterialClock();assert.equal(state.timers.size,0);
  transition(true);page.foreground=true;page.syncMaterialClock();page.loadData();await flush();
  assert.equal(state.timers.size,0);assert.equal(state.loads,0);assert.deepEqual(state.rosters,[]);
  page.currentUserId=2;page.currentUid='500000002';transition(false);
  page.preferencesRestored();page.refreshSavedPlan();page.stockChanged();
  assert.equal(state.timers.size,1);await flush();
  assert.equal(state.loads,1);assert.deepEqual(state.rosters,['500000002']);assert.equal(state.stockChecks,0);
  page.aboutToDisappear();
});

test('cancelled timers and listeners cannot cross hiding, a subsequent switch or remount',async()=>{
  const {page,state,flush}=repairPage();
  Object.assign(page,{isLoggedIn:true,currentUserId:1,currentUid:'100000001'});
  page.aboutToAppear();await flush();const oldListener=[...state.listeners][0];
  page.accountChanged();const hidden=[...state.timers.values()][0];
  page.foreground=false;page.syncMaterialClock();assert.equal(state.timers.size,0);
  hidden();assert.equal(state.loads,1);assert.equal(page.pendingAccountReload,true);
  page.foreground=true;page.syncMaterialClock();const superseded=[...state.timers.values()][0];
  page.currentUid='100000002';page.accountChanged();const latest=page.accountReload;
  hidden();superseded();assert.equal(page.accountReload,latest);assert.equal(state.timers.size,1);
  await flush();assert.deepEqual(state.rosters,['100000001','100000002']);
  page.accountChanged();const detached=[...state.timers.values()][0];page.aboutToDisappear();
  assert.equal(state.listeners.size,0);assert.equal(state.timers.size,0);assert.equal(page.pendingAccountReload,false);
  page.currentUid='100000003';page.aboutToAppear();await flush();
  detached();oldListener();await flush();
  assert.equal(state.listeners.size,1);assert.equal(state.timers.size,0);
  assert.deepEqual(state.rosters,['100000001','100000002','100000003']);assert.equal(state.loads,3);
  page.aboutToDisappear();
});

test('deferred roster callbacks and plan completion cannot republish for a new account',async()=>{
  const {page,model,state,transition,flush}=repairPage();
  let release,publish;
  const gate=new Promise(done=>{release=done;});
  model.load=async(uid,local)=>{publish=local;await gate;};
  model.loadPlan=async()=>{await gate;};
  Object.assign(page,{isLoggedIn:true,currentUserId:1,currentUid:'100000001'});
  page.aboutToAppear();page.routeVisible=false;page.syncMaterialClock();transition(true);
  const updates=state.targetUpdates;
  publish();release();await flush();await flush();
  assert.equal(state.targetUpdates,updates);assert.equal(state.ready,0);
  assert.equal(state.timers.size,0);assert.equal(page.targetCount,0);page.aboutToDisappear();
});
