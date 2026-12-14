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
