const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const loadDocument=require('./helpers/json-document.cjs');
const source=fs.readFileSync('entry/src/main/ets/pages/CultivationPage.ets','utf8').replaceAll('\r\n','\n');
function harness() {
  const review=fs.readFileSync('entry/src/main/ets/components/InventoryReviewDialog.ets','utf8');
  const code=review.slice(review.indexOf('export class InventoryReviewDialog')).replace('export class','class')+'\nclass Page {\n'+source.slice(source.indexOf('  private acceptReview('),source.indexOf('  @Builder\n  draftSheet()'))+
    source.slice(source.indexOf('  private ownsInventoryRead('),source.indexOf('  private refreshMaterials()'))+'\n} result=Page;';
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
  const env={result:undefined,picker,JsonDocument,$r:id=>({id}),UiSurface:{dialogMaterial(){}}};
  vm.runInNewContext(compiled.outputText,env);
  const page=Object.assign(new env.result(),{
    vm:{currentProjectId:3,inventoryRevision:1,async importInventoryText(project,text,confirm,current){
      const accepted=await confirm({project:'Test',origin:'UIIF v1.0 · UID 100000001',added:2,changed:1,unchanged:0,kept:3,zero:1,skipped:4});
      if(!accepted||!current())return '';
      this.inventoryRevision++;state.commits.push([project,text]);return 'merged';
    }},
    attached:true,review:0,refreshMaterials(){},getUIContext:()=>({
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
    'private loadSavedPlan','private syncPlanRows','private preferencesRestored','aboutToDisappear','accountChanged'];
  const body=handlers.map(signature=>{
    const start=source.indexOf('  '+signature+'(');assert.ok(start!==-1,signature);
    return source.slice(start,source.indexOf('\n  }',start)+4);
  }).join('\n');
  const compiled=ts.transpileModule('class ReviewPage {\n'+body+'\n}\nresult=ReviewPage;',
    {compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const env={result:undefined,$r:id=>({id}),setTimeout(){return 7;},clearTimeout(){}};
  vm.runInNewContext(compiled.outputText,env);
  const state={previews:[],messages:[],writes:0,loads:0,attempts:0,restores:0};
  const model={currentProjectId:4,canCheckExperience:true,planEntries:[{id:3}],invalidate(){},clearCandidates(){},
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
    }};
  const page=Object.assign(new env.result(),{vm:model,attached:true,routeVisible:true,foreground:true,review:0,
    cultivationDataVersion:1,accountReload:-1,planRowsRevision:0,planSource:{notifyDataReload(){}},findFocus:{cancel(){}},
    draftVm:{cancel(){}},materialClock:{cancel(){},schedule(){}},
    finishPlanAction(message){state.messages.push(message);},planReady(){},refreshTargetRows(){},
    toast(message){assert.fail(message);},
    getUIContext:()=>({getHostContext:()=>({resourceManager:{getStringSync:(id,n)=>[id,n].join('/')}})})});
  return {page,state,model};
}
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
  const {page,state,model}=repairPage();
  page.preferencesRestored();
  page.cultivationDataVersion++;page.refreshSavedPlan();page.syncPlanRows();
  assert.equal(page.accountReload,7);assert.equal(state.loads,0);
  page.accountReload=-1;page.loadSavedPlan();await Promise.resolve();
  assert.equal(state.loads,1);assert.equal(page.pendingPlanRefresh,false);
  assert.equal(model.planDataVersion,page.cultivationDataVersion);
});
