const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const source = fs.readFileSync('entry/src/main/ets/pages/SettingPage.ets','utf8').replaceAll('\r\n','\n');
const methods = source.slice(source.indexOf('  private canStartBackup()'),source.indexOf('  /** 保存极验自定义组合接口'));
const hide = source.match(/  onPageHide\(\): void \{[^}]*\}/)[0];
const {outputText,diagnostics} = ts.transpileModule('class Page {\n'+methods+hide+'\n} result=Page;',{
  reportDiagnostics:true, compilerOptions:{target:ts.ScriptTarget.ES2022}});
assert.equal(diagnostics.length,0);
const deferred = () => {let resolve;const promise=new Promise(r=>{resolve=r;});return {promise,resolve};};
const turn=()=>new Promise(resolve=>setImmediate(resolve));
function harness() {
  const state={session:1,previews:[],selected:0,saved:0,writes:0,reads:0,commits:0,toasts:[],reloads:0,exports:0};
  const picker={DocumentSaveOptions:class{},DocumentSelectOptions:class{},DocumentViewPicker:class {
    async save(){state.saved++;return state.pick?.promise??['out'];}
    async select(opts){assert.equal(opts.maxSelectNumber,1);state.selected++;return state.pick?.promise??['in'];}
  }};
  const limit=128*1024*1024;
  const JsonDocument={
    async read(uri,maximum,current){assert.equal(uri,'in');assert.equal(maximum,limit);assert.ok(current());
      state.reads++;if(state.badFile)throw Error('private filename');return 'private data';},
    async prepare(text,maximum){assert.equal(text,'fixture credential');assert.equal(maximum,limit);
      return {async write(uri,current){assert.equal(uri,'out');assert.ok(current());state.writes++;if(state.diskError)throw Error('private filename');}};
    },
  };
  const service={
    async buildBackupJson(){state.exports++;return 'fixture credential';},
    async restoreFromText(text,confirm,current){
      assert.equal(text,'private data');assert.ok(current());
      if(!await confirm({version:2,exportedAt:1700000000,accounts:2,wishes:300,achievements:25,
        projects:0,challenges:8,backpackItems:0,characterArchives:-1})||!current())return {cancelled:true};
      state.session++;state.commits++;return {ok:true,needsRecovery:state.pending};
    },
  };
  const env={result:undefined,picker,JsonDocument,UiSurface:{dialogMaterial(){}},$r:id=>({id}),
    UserService:{getInstance:()=>({sessionRevision:()=>state.session,isSessionTransitionPending:()=>Boolean(state.transition)})},
    BackupService:{getInstance:()=>service,MAX_FILE_BYTES:limit}};
  vm.runInNewContext(outputText,env);
  const page=Object.assign(new env.result(),{
    getHostContext:()=>({resourceManager:{getStringSync:id=>id}}),
    getUIContext:()=>({getPromptAction:()=>({showDialog:async opts=>{
      state.previews.push(opts);return state.confirm?.promise??{index:1};
    }})}),
    toast:message=>state.toasts.push(message.id),loadPreferences(){state.reloads++;},applyTheme(){},refreshUserCard(){},invalidateGachaRows(){},
    dataGeneration:5,backupPrompt:0,gachaReview:0,dataViewActive:true,backgroundControlsActive:true,backupBusy:false,
  });
  return {page,state};
}
test('a validated backup is reviewed once and only the owning page and account can approve it',async()=>{
  for(const kind of ['ok','cancel','detach','hidden','account','recovery']){
    const {page,state}=harness();state.confirm=deferred();state.pending=kind==='recovery';
    const pending=page.restoreBackup();await turn();await page.restoreBackup();await page.exportBackup();
    assert.equal(state.selected,1);assert.equal(state.exports,0);assert.equal(state.reads,1);
    assert.equal(state.commits,0);assert.equal(state.previews.length,1);
    const message=state.previews[0].message;
    assert.match(message,/ui_section_wish · 300/);assert.match(message,/ui_nav_backpack · 0/);
    assert.match(message,/roster_archives · app.string.backup_kept/);assert.doesNotMatch(message,/private data|credential/);
    if(kind==='detach')page.dataGeneration++;
    if(kind==='hidden'){page.onPageHide();page.backgroundControlsActive=true;}
    if(kind==='account')state.session++;
    state.confirm.resolve({index:kind==='cancel'?0:1});await pending;
    const applied=kind==='ok'||kind==='recovery';assert.equal(state.commits,Number(applied));
    assert.equal(state.reloads,Number(kind==='ok'));
    assert.deepEqual(state.toasts,applied?['app.string.'+(state.pending?'backup_recovery':'backup_restored')]:[]);
    if(kind!=='detach')assert.equal(page.backupBusy,false);
  }
});
test('a picker cannot transfer a previous session and raw provider errors never become toasts',async()=>{
  for(const kind of ['restoreBackup','exportBackup']){
    for(const fault of ['account','detach','failure','cancel','transition']){
      const {state,page}=harness();state.pick=deferred();state.transition=fault==='transition';
      const operation=page[kind]();await turn();
      if(fault==='account')state.session++;
      if(fault==='detach')page.dataViewActive=false;
      if(fault==='failure')state.badFile=state.diskError=true;
      state.pick.resolve(fault==='cancel'?[]:[kind==='restoreBackup'?'in':'out']);await operation;
      assert.equal(state.previews.length,0);assert.equal(state.commits,0);
      assert.equal(state.reads+state.writes,Number(fault==='failure'));
      assert.equal(state.toasts.length,Number(fault==='failure'));
      assert.ok(state.toasts.every(id=>id?.endsWith('_failed')));assert.ok(!state.transition||!state.exports);
    }
  }
  const {page,state}=harness();await page.exportBackup();assert.equal(state.writes,1);
  assert.deepEqual(state.toasts,['app.string.backup_saved']);assert.equal(page.backupBusy,false);
});
