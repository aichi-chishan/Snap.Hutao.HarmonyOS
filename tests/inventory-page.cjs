const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const loadDocument=require('./helpers/json-document.cjs');
const source=fs.readFileSync('entry/src/main/ets/pages/CultivationPage.ets','utf8').replaceAll('\r\n','\n');
function harness() {
  const code='class Page {\n'+source.slice(source.indexOf('  private acceptReview('),source.indexOf('  @Builder\n  draftSheet()'))+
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
  const env={result:undefined,picker,JsonDocument};
  vm.runInNewContext(compiled.outputText,env);
  const page=Object.assign(new env.result(),{
    vm:{currentProjectId:3,async importInventoryText(project,text){state.commits.push([project,text]);return 'merged';}},
    attached:true,review:0,refreshMaterials(){},getUIContext:()=>({getHostContext:()=>({})}),
    finishPlanAction(message){state.messages.push(message);},toast(message){state.toasts.push(message);},
  });
  page.openMaterialSheet(true);return {state,page};
}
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
