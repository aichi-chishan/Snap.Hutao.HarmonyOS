const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const strings = new Map(['game_update','ui_labels'].flatMap(file=>
  JSON.parse(fs.readFileSync('entry/src/main/resources/base/element/'+file+'.json','utf8')).string)
  .map(row=>['app.string.'+row.name,row.value]));
const resource = (name,...args) => (strings.get(name)??name).replace(/%[ds]/g,()=>String(args.shift()));
const incompatible = message=>message==='missing roster';
const source = fs.readFileSync('entry/src/main/ets/pages/SettingPage.ets', 'utf8');
function method(name) {
  const match = new RegExp('^  (?:(?:private|async)\\s+)*' + name + '\\([^\\n]*', 'm').exec(source); assert(match, name);
  const start = match.index; let at = source.indexOf('{', start), depth = 0, quote = '', line = false, block = false;
  for (let i = at; i < source.length; i++) {
    const c = source[i], n = source[i + 1];
    if (line) { if (c === '\n') line = false; continue; }
    if (block) { if (c === '*' && n === '/') { block = false; i++; } continue; }
    if (quote) { if (c === '\\') { i++; continue; } if (c === quote) quote = ''; continue; }
    if (c === '/' && n === '/') { line = true; i++; continue; }
    if (c === '/' && n === '*') { block = true; i++; continue; }
    if (c === '"' || c === "'" || c === '`') { quote = c; continue; }
    if (c === '{') depth++;
    if (c === '}' && --depth === 0) return source.slice(start, i + 1);
  }
  throw Error(name);
}
const names = ['attachDataUpdates', 'applyDataUpdateStatus', 'dataActionBlocked', 'refreshDataState', 'checkDataUpdate',
  'updateGameData', 'cancelGameData', 'applyDataUrl', 'changeSavedData', 'aboutToDisappear','onPageHide',
  'setContentWidth', 'openAddressEditor', 'ownsAddressEditor', 'changeAddressDraft', 'cancelAddressEditor',
  'addressDismissal', 'saveAddressEditor', 'addressTitle'];
const code = ts.transpileModule('export class Page {\n' + names.map(method).join('\n') + '\n}', {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
}); assert.equal(code.diagnostics.length, 0);
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b; }); return { promise, resolve, reject }; };
const idle = () => ({ id: 0, state: 'idle', done: 0, total: 0, current: '', bytes: 0, reusedFiles: 0, reusedBytes: 0, activeFiles: 0, error: '', canCancel: false, settled: true });
function harness() {
  const check = deferred(), update = deferred(), dialog = deferred(), rollback = deferred(), cancel = deferred();
  const state = { active: 'v1', pending: 'none', next: 'v2', canRollback: true, checks: 0, updates: 0, resets: 0,
    rollbacks: 0, dialogs: 0, source: 'trusted', cancellations: [], status: idle(), listeners: new Set() };
  const emit = values => { state.status = { ...state.status, ...values }; for (const listener of [...state.listeners]) listener({ ...state.status }); };
  const svc = { remoteVersion: () => state.active, pendingState: () => state.pending, pendingVersion: () => state.next,
    canRollback: () => state.canRollback, checkUpdateAvailable: () => { state.checks++; return check.promise; },
    updateAll: () => { state.updates++; if (state.admissionError) return Promise.reject(Error('another writer owns admission')); emit({ ...idle(), id: state.status.id + 1, state: 'preparing', settled: false, canCancel: true }); return update.promise; } };
  const G = { getInstance: () => svc, isIncompatibleError: incompatible, updateStatus: () => ({ ...state.status }),
    selectionReview: () => [state.status.id,state.source,state.next,state.pending].join('|'),
    subscribeUpdate: listener => { state.listeners.add(listener); listener({ ...state.status }); return () => state.listeners.delete(listener); },
    cancelUpdate: id => { state.cancellations.push(id); if (id !== state.status.id || state.status.settled) return Promise.resolve({ ...state.status });
      emit({ state: 'cancelling', canCancel: false }); return cancel.promise; },
    clearRemote: () => { state.resets++; state.pending = 'bundled'; }, rollbackRemote: () => { state.rollbacks++; return rollback.promise; } };
  const U = { setManifestUrl: url => { if (url !== 'trusted-new') throw Error('untrusted source'); state.source = url; }, manifestUrl: () => state.source };
  const m = { exports: {} }; vm.runInNewContext(`(function(exports){${code.outputText}\n})`, { GameDataService: G, GameDataUpdater: U,
    RiskVerifyService: { getCustomCompositeUrl: () => 'stored-label' }, UiSurface: { dialogMaterial: () => undefined }, $r: resource })(m.exports);
  const toasts = [], writes = [];
  const page = new m.exports.Page();
  Object.assign(page, { gachaSource: { notifyDataReload() {} }, dataViewActive: false, dataGeneration: 0, dataReview: 0, dataOperationId: 0, dataCheckPending: false, dataUpdatePending: false,
    dataConfirmationPending: false, dataCancelPending: false, dataBusy: false, dataChecking: false, dataVersion: 'v1', dataPending: '',
    dataHasUpdate: '', dataDone: 0, dataTotal: 0, dataUrl: 'trusted', dataCanCancel: false, dataCancelling: false, dataPhase: '',
    urlInput: '', showAddressEditor: false, addressRevision: 0, addressDraft: '', toast: t => toasts.push(t),
    getUIContext: () => ({ getPromptAction: () => ({ showDialog: () => { state.dialogs++; return dialog.promise; } }) }) });
  // Detect @State writes after disappearance, including late Promise/finally callbacks.
  const stateNames = [...source.matchAll(/@State\s+(\w+):/g)].map(match => match[1]);
  for (const name of stateNames) {
    let value = page[name]; Object.defineProperty(page, name, { get: () => value, set: next => { if (!page.dataViewActive) writes.push(name); value = next; }, configurable: true });
  }
  page.attachDataUpdates();
  return { page, state, toasts, writes, emit, check, update, dialog, rollback, cancel,
    finish: (kind = 'completed') => { state.pending = kind === 'completed' ? 'remote' : state.pending;
      emit({ state: kind, settled: true, canCancel: false, activeFiles: 0 });
      if (kind === 'completed') update.resolve('v2'); else update.reject(Error(kind));
      cancel.resolve({ ...state.status }); } };
}
function editorHarness() {
  const h = harness();
  h.confirmed = [];
  Object.assign(h.page, {
    routeVisible: true, backgroundControlsActive: true, geetestInput: 'stored-label',
    applyGeetestUrl() { h.confirmed.push(this.geetestInput); this.showAddressEditor = false; },
  });
  return h;
}
let count = 0;
async function test(name, run) { await run(); console.log(`PASS ${++count}: ${name}`); }
(async () => {
  await test('Home exposes one retry after a drained failure and ignores stale callbacks after detach', async () => {
    const file=fs.readFileSync('entry/src/main/ets/components/HomeGameDataNotice.ets','utf8');
    const text=file.slice(0,file.indexOf('  build() {')).replace('@Component','')
      .replace('export struct HomeGameDataNotice','export class HomeGameDataNotice')+'}';
    const result=ts.transpileModule(text,{reportDiagnostics:true,compilerOptions:{
      target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,experimentalDecorators:true}});
    assert.equal(result.diagnostics.length,0);
    let status=idle(), next='none', listener, retries=0;
    const cancellations=[], exports={}, gate=deferred();
    const emit=changes=>{status={...status,...changes};listener?.(status);};
    const updater={
      isIncompatibleError: incompatible,
      subscribeUpdate(fn){listener=fn;fn(status);return ()=>{listener=undefined;};},
      updateStatus:()=>status,
      cancelUpdate:async id=>{cancellations.push(id);emit({state:'cancelling',canCancel:false});},
      getInstance:()=>({pendingState:()=>next,updateAll:async()=>{
        retries++;emit({state:'preparing',id:status.id+1,settled:false,canCancel:true});return gate.promise;
      }}),
    };
    vm.runInNewContext(result.outputText,{exports,$r: resource,State(){},StorageLink:()=>()=>{},StorageProp:()=>()=>{},
      require:()=>({GameDataService:updater})});
    const notice=new exports.HomeGameDataNotice();
    notice.aboutToAppear();
    assert.equal(notice.message,'');
    emit({state:'available',id:1,total:3771,settled:true});
    assert.equal(notice.optionalFiles,3771);assert.equal(notice.canRetry,false);
    emit({state:'incompatible',id:1,settled:true,error:'missing roster'});
    assert.equal(notice.message,'');assert.equal(notice.optionalFiles,0);assert.equal(notice.canRetry,false);
    emit({state:'failed',id:1,settled:true,error:'missing roster'});
    assert.match(notice.message,/缺少已支持的角色/);
    assert.equal(notice.canRetry,false);await notice.retry();assert.equal(retries,0);
    emit({state:'failed',settled:false,id:1,error:'private path'});
    await notice.retry();assert.equal(retries,0);
    emit({settled:true});assert.equal(notice.canRetry,true);
    assert.doesNotMatch(notice.message,/private path/);
    const pending=notice.retry();await notice.retry();
    assert.equal(retries,1);assert.equal(notice.operation,2);
    emit({state:'downloading',done:500,total:1000});assert.match(notice.message,/50%/);
    await notice.cancel();await notice.cancel();assert.deepEqual(cancellations,[2]);
    emit({state:'cancelled',settled:true});gate.reject(Error('cancelled'));await pending;
    assert.equal(notice.message,'');
    next='bundled';emit({state:'failed',id:3});await notice.retry();assert.equal(retries,1);
    next='remote';emit({state:'completed',id:4});assert.match(notice.message,/下次启动/);
    const stale=listener;notice.aboutToDisappear();assert.equal(listener,undefined);
    stale({...status,state:'failed',id:5});assert.equal(notice.operation,4);
    const index=fs.readFileSync('entry/src/main/ets/pages/Index.ets','utf8');
    assert.equal((index.match(/HomeGameDataNotice\(\)/g)??[]).length,2);
  });
  await test('a stale check cannot overwrite a concurrent update or a source change', async()=>{
    for(const change of ['source','operation']) {
      const h=harness(),pending=h.page.checkDataUpdate();
      if(change==='source') h.page.dataUrl='another-verified-source';
      else h.emit({id:1,state:'downloading',done:2,total:8,activeFiles:4,settled:false});
      h.check.resolve(true);await pending;
      assert.equal(h.page.dataHasUpdate,'');
      assert.equal(h.page.dataChecking,false);
      if(change==='operation') assert.match(h.page.dataPhase,/4.*2\/8/);
    }
  });
  await test('a confirmed missing roster has a localized explanation and a new transfer clears that notice',async()=>{
    const h=harness();h.emit({id:1,state:'incompatible',settled:true,total:3771,error:'missing roster'});
    assert.equal(h.page.manualDataFiles,0);assert.match(h.page.dataHasUpdate,/缺少已支持的角色/);
    const check=h.page.checkDataUpdate();h.check.reject(Error('missing roster'));await check;
    assert.match(h.page.dataHasUpdate,/缺少已支持的角色/);
    h.emit({id:2,state:'preparing',settled:false,error:''});assert.equal(h.page.dataHasUpdate,'');
    h.emit({id:2,state:'failed',settled:true,error:'missing roster'});
    assert.match(h.page.dataHasUpdate,/已保留当前数据/);
    h.emit({id:3,state:'available',settled:true,total:4});assert.equal(h.page.manualDataFiles,4);
    assert.equal(h.page.dataHasUpdate,'');
  });
  await test('duplicate actions stay blocked and whole-update success is restart-only', async () => {
    const h = harness(), pending = h.page.updateGameData(); await h.page.updateGameData(); await h.page.checkDataUpdate();
    assert.equal(h.state.updates, 1); assert.equal(h.state.checks, 0);
    h.emit({ state: 'downloading', done: 2, total: 9, activeFiles: 4 }); assert.equal(h.page.dataDone, 2); assert.match(h.page.dataPhase, /4.*2\/9/);
    h.finish(); await pending; assert.equal(h.page.dataVersion, 'v1'); assert.match(h.page.dataPending, /v2/);
    assert.match(h.page.dataPending, /重启/); assert.equal(h.page.dataHasUpdate, '', 'do not repeat pending version twice'); assert.equal(h.page.dataBusy, false);
  });
  await test('verified local bytes are visible on re-entry, remain operation-owned and reset with a new download',()=>{
    const h=harness();
    h.emit({id:11,state:'downloading',settled:false,done:35,total:80,bytes:65000,reusedFiles:32,reusedBytes:64000});
    assert.equal(h.page.dataReusedFiles,32);assert.equal(h.page.dataReusedBytes,64000);
    h.page.aboutToDisappear();h.emit({done:60,reusedFiles:50,reusedBytes:66000,bytes:68000});
    assert.equal(h.page.dataReusedFiles,32);h.page.attachDataUpdates();
    assert.equal(h.page.dataReusedFiles,50);assert.equal(h.page.dataReusedBytes,66000);
    h.emit({...idle(),id:12,state:'preparing',settled:false});
    h.page.applyDataUpdateStatus({...idle(),id:11,state:'completed',reusedFiles:80,reusedBytes:90000});
    assert.equal(h.page.dataReusedFiles,0);assert.equal(h.page.dataReusedBytes,0);
    assert.match(source,/Progress\(\{ value: this\.dataDone, total: this\.dataTotal/);
    assert.match(source,/pack_reuse', this\.dataReusedFiles, MediaCacheService\.formatSize\(this\.dataReusedBytes\)/);
  });
  await test('a pre-admission rejection cannot be overwritten by an older completed status', async () => {
    const h = harness(); h.emit({ id: 3, state: 'completed', settled: true }); h.state.admissionError = true;
    await h.page.updateGameData(); assert.match(h.page.dataHasUpdate, /更新未完成.*another writer/); assert.equal(h.page.dataBusy, false);
  });
  await test('detach removes observer and late update completion never writes torn-down State', async () => {
    const h = harness(), pending = h.page.updateGameData(); h.page.aboutToDisappear();
    assert.equal(h.state.listeners.size, 0); h.emit({ done: 8, total: 9 }); h.finish(); await pending;
    assert.equal(h.toasts.length, 0); assert.deepEqual(h.writes, []); assert.equal(h.page.dataUpdatePending, false);
  });
  await test('reopening catches up to active work and receives terminal state without the original callback', async () => {
    const h = harness(), pending = h.page.updateGameData(); h.page.aboutToDisappear(); h.emit({ state: 'downloading', done: 5, total: 9, activeFiles: 3 });
    h.page.attachDataUpdates(); assert.equal(h.page.dataBusy, true); assert.equal(h.page.dataDone, 5); assert.equal(h.state.listeners.size, 1);
    h.page.attachDataUpdates(); assert.equal(h.state.listeners.size, 1); h.finish(); await pending;
    assert.equal(h.page.dataBusy, false); assert.match(h.page.dataPending, /已完成/); assert.equal(h.toasts.length, 0);
  });
  await test('a check finishing after detach neither publishes text nor writes State', async () => {
    const h = harness(), pending = h.page.checkDataUpdate(); await h.page.checkDataUpdate(); assert.equal(h.state.checks, 1);
    h.page.aboutToDisappear(); h.check.resolve(true); await pending; assert.equal(h.page.dataHasUpdate, ''); assert.deepEqual(h.writes, []);
  });
  await test('one root sheet keeps the input and wrapping actions reachable above the long help', () => {
    const layout = method('build'), sheet = method('addressSheet'), form = method('addressForm');
    assert.equal((layout.match(/\.bindSheet\(\$\$this\.showAddressEditor/g) || []).length,1);
    assert.doesNotMatch(layout,/if \(this\.show(?:Url|Geetest|Address)Edit/);
    assert.match(layout,/\.onAreaChange\([\s\S]*\.bindSheet\(\$\$this\.showAddressEditor/);
    assert.match(layout,/preferType: this\.showGroupIndex \? SheetType\.CENTER : SheetType\.BOTTOM/);
    assert.match(layout,/keyboardAvoidMode: SheetKeyboardAvoidMode\.TRANSLATE_AND_RESIZE/);
    assert.match(layout,/onWillDismiss: this\.addressDismissal\(this\.addressRevision\)/);
    assert.match(layout,/enableOutsideInteractive: false/);
    for(const token of ['dialogMaterial','overlayBlur','overlayTint']) assert.ok(layout.includes('UiSurface.'+token+'('));
    assert.match(sheet,/Scroll\(\)[\s\S]*ForEach\(\[this\.addressRevision\][\s\S]*this\.addressForm\(ticket\)/);
    assert.match(sheet,/\.height\('100%'\).*\.scrollBar\(BarState\.Auto\)/);
    assert.match(form,/TextInput\([\s\S]*FlexWrap\.Wrap[\s\S]*cancelAddressEditor\(ticket\)[\s\S]*saveAddressEditor\(ticket\)[\s\S]*this\.verificationHelp\(\)/);
    assert.equal((form.match(/minHeight: 44/g)||[]).length,3);
    assert.doesNotMatch(form,/\.onSubmit\(|\.height\(\d+\)/);
    assert.equal((method('verificationHelp').match(/\.wordBreak\(WordBreak\.BREAK_ALL\)/g)||[]).length,2);
    for(const [group,type] of [['storage',false],['verification',true]]){
      assert.ok(method(group+'SettingsGroup').includes('this.openAddressEditor('+type+')'));
    }
  });
  await test('resizing preserves each draft, while back, closing, cancellation and old events never save', () => {
    const h=editorHarness(),p=h.page;
    let dismissals=0;
    for (const verification of [false,true]) {
      p.openAddressEditor(verification);
      const ticket=p.addressRevision, initial=verification?'stored-label':'trusted';
      assert.equal(p.addressDraft,initial);
      const title=p.addressTitle(), close=p.addressDismissal(ticket);
      p.changeAddressDraft(ticket,'draft');
      for(const width of [320,719,720,839,840,1024,384]){
        p.setContentWidth(width);
        assert.equal(p.showGroupIndex,width>=840);assert.equal(p.addressDraft,'draft');
        assert.equal(p.addressRevision,ticket);assert.equal(p.addressTitle(),title);
      }
      p.openAddressEditor(!verification);
      assert.equal(p.editingVerification,verification);
      close({dismiss(){dismissals++;}});
      assert.equal(p.showAddressEditor,false);assert.equal(p.addressDraft,'');
      assert.equal(p.geetestInput,'stored-label');assert.equal(h.state.source,'trusted');
      p.openAddressEditor(verification);assert.equal(p.addressDraft,initial);
      p.changeAddressDraft(ticket,'late');p.saveAddressEditor(ticket);p.cancelAddressEditor(ticket);
      close({dismiss(){dismissals++;}});
      assert.equal(p.showAddressEditor,true);assert.equal(p.addressDraft,initial);
      p.cancelAddressEditor(p.addressRevision);assert.equal(p.showAddressEditor,false);
    }
    assert.equal(dismissals,4);assert.deepEqual(h.confirmed,[]);assert.deepEqual(h.toasts,[]);
  });
  await test('the save button delegates once to the selected existing handler and keeps rejected changes editable', () => {
    const h=editorHarness(),p=h.page;
    p.openAddressEditor(false);const ticket=p.addressRevision;
    p.changeAddressDraft(ticket,'invalid');p.saveAddressEditor(ticket);
    assert.equal(p.showAddressEditor,true);assert.equal(p.addressDraft,'invalid');assert.equal(h.state.source,'trusted');
    p.changeAddressDraft(ticket,'trusted-new');
    h.emit({id:1,state:'preparing',settled:false});p.saveAddressEditor(ticket);
    assert.equal(h.state.source,'trusted');assert.equal(p.showAddressEditor,true);
    h.emit({...idle(),id:1});p.saveAddressEditor(ticket);p.saveAddressEditor(ticket);
    assert.equal(h.state.source,'trusted-new');assert.equal(p.showAddressEditor,false);assert.equal(h.toasts.length,2);
    assert.deepEqual(h.confirmed,[]);
    p.openAddressEditor(true);const next=p.addressRevision;
    p.changeAddressDraft(next,'edited-label');assert.equal(p.geetestInput,'stored-label');
    p.saveAddressEditor(next);p.saveAddressEditor(next);
    assert.deepEqual(h.confirmed,['edited-label']);assert.equal(p.showAddressEditor,false);
    assert.equal(h.state.source,'trusted-new');
    for(const hide of ['onPageHide','aboutToDisappear']){
      const old=editorHarness(),page=old.page;
      page.openAddressEditor(true);const stale=page.addressRevision;
      page.changeAddressDraft(stale,'late');page[hide]();
      page.saveAddressEditor(stale);assert.equal(page.showAddressEditor,false);
      assert.equal(page.addressDraft,'');assert.deepEqual(old.confirmed,[]);
      assert.equal(page.geetestInput,'stored-label');
    }
  });
  await test('source validation errors stay visible and an active external updater blocks edits', async () => {
    const h = harness(); h.page.urlInput = 'http://bad'; h.page.applyDataUrl(); assert.equal(h.state.source, 'trusted'); assert.match(h.toasts[0], /未更改/);
    h.page.urlInput = 'trusted-new'; h.page.applyDataUrl(); assert.equal(h.page.dataUrl, 'trusted-new');
    h.emit({ id: 1, state: 'preparing', settled: false, canCancel: true }); h.page.urlInput = 'blocked'; h.page.applyDataUrl(); assert.equal(h.state.source, 'trusted-new');
  });
  await test('reset confirmation is duplicate-safe and detached confirmation does not act', async () => {
    const h = harness(), pending = h.page.changeSavedData(false); await h.page.changeSavedData(false); assert.equal(h.state.dialogs, 1);
    h.page.aboutToDisappear(); h.dialog.resolve({ index: 1 }); await pending; assert.equal(h.state.resets, 0); assert.deepEqual(h.writes, []);
  });
  await test('declined reset is inert, confirmed reset remains next-launch only', async () => {
    for (const index of [0, 1]) {
      const h = harness(), pending = h.page.changeSavedData(false); h.dialog.resolve({ index }); await pending;
      assert.equal(h.state.resets, index); assert.equal(h.page.dataVersion, 'v1'); assert.equal(h.page.dataConfirmationPending, false);
      if (index) assert.match(h.page.dataPending, /内置.*重启/);
    }
  });
  await test('rollback without a verified candidate reports unavailable and releases page busy state', async () => {
    const h = harness(), pending = h.page.changeSavedData(true); h.dialog.resolve({ index: 1 }); await new Promise(setImmediate); h.rollback.resolve(false); await pending;
    assert.match(h.toasts[0], /没有可用/); assert.equal(h.page.dataBusy, false);
  });
  await test('an updater starting while a reset dialog is open prevents the reset call', async () => {
    const h = harness(), pending = h.page.changeSavedData(false); h.emit({ id: 1, state: 'preparing', settled: false });
    h.dialog.resolve({ index: 1 }); await pending; assert.equal(h.state.resets, 0); assert.equal(h.page.dataBusy, true);
  });
  await test('old rollback and reset approvals expire after a hidden page, new source, pointer change or completed update',async()=>{
    for(const rollback of [false,true])for(const reason of ['updated','hidden','source','pointer']){
      const h=harness(),pending=h.page.changeSavedData(rollback);
      if(reason==='updated'){
        h.emit({...idle(),id:9,state:'downloading',settled:false});
        h.emit({...idle(),id:9,state:'completed',settled:true});
      } else if(reason==='source')h.state.source='trusted-new';
      else if(reason==='pointer')h.state.next='v3';
      else h.page.onPageHide();
      h.dialog.resolve({index:1});h.rollback.resolve(true);await pending;
      assert.deepEqual([h.state.resets,h.state.rollbacks],[0,0],reason);
      assert.equal(h.page.dataConfirmationPending,false);
    }
  });
  await test('repeated cancel is ID-bound and busy stays true until all work settles', async () => {
    const h = harness(), running = h.page.updateGameData(); h.emit({ state: 'downloading', done: 3, total: 9, activeFiles: 4 });
    const stop = h.page.cancelGameData(); await h.page.cancelGameData(); assert.equal(h.state.dialogs, 1);
    h.dialog.resolve({ index: 1 }); await new Promise(setImmediate); assert.deepEqual(h.state.cancellations, [1]);
    assert.equal(h.page.dataBusy, true); assert.equal(h.page.dataCanCancel, false); assert.match(h.page.dataPhase, /等待/);
    h.finish('cancelled'); await running; await stop; assert.equal(h.page.dataBusy, false); assert.match(h.page.dataHasUpdate, /已取消/);
    assert.ok(h.toasts.some(text => text === '本次更新已取消'));
  });
  await test('failed and cancelled-but-unsettled observations retain busy admission', async () => {
    for (const state of ['failed', 'cancelled']) {
      const h = harness(); h.emit({ id: 1, state, settled: false, error: 'fault' });
      await h.page.updateGameData(); await h.page.checkDataUpdate(); assert.equal(h.page.dataBusy, true); assert.equal(h.state.updates + h.state.checks, 0);
      h.emit({ settled: true }); assert.equal(h.page.dataBusy, false);
    }
  });
  await test('ambiguous publication failure preserves the restart-verification warning without claiming rollback', () => {
    const h = harness(); h.emit({ id: 1, state: 'failed', settled: true, error: '更新提交结果未确认，请重启后核验' });
    assert.match(h.page.dataHasUpdate, /结果未确认.*重启/); assert.ok(!h.page.dataHasUpdate.includes('未切换'));
    assert.equal(h.page.dataBusy, false);
  });
  await test('publication winning the cancel dialog reports completion truthfully', async () => {
    const h = harness(), running = h.page.updateGameData(), stop = h.page.cancelGameData(); h.finish(); await running;
    h.dialog.resolve({ index: 1 }); await stop; assert.deepEqual(h.state.cancellations, [1]);
    assert.match(h.toasts.at(-1), /不会撤销/); assert.match(h.page.dataPending, /已完成/);
  });
  await test('a stale cancel confirmation cannot affect or clear a newer invocation', async () => {
    const h = harness(), running = h.page.updateGameData(), stop = h.page.cancelGameData(); h.finish(); await running;
    h.emit({ ...idle(), id: 2, state: 'downloading', settled: false, canCancel: true, total: 8 });
    h.dialog.resolve({ index: 1 }); await stop; assert.deepEqual(h.state.cancellations, [1]);
    assert.equal(h.page.dataOperationId, 2); assert.equal(h.page.dataBusy, true); assert.equal(h.page.dataCanCancel, true);
    assert.ok(!h.toasts.includes('本次更新已取消'));
  });
  await test('old update completion cannot replace a newer invocation status', async () => {
    const h = harness(), running = h.page.updateGameData(); h.emit({ ...idle(), id: 2, state: 'downloading', settled: false, canCancel: true, done: 2, total: 8 });
    h.update.reject(Error('old request')); await running; assert.equal(h.page.dataBusy, true); assert.equal(h.page.dataDone, 2); assert.equal(h.toasts.length, 0);
    h.page.applyDataUpdateStatus({ ...idle(), id: 1, state: 'completed' }); assert.equal(h.page.dataOperationId, 2); assert.equal(h.page.dataBusy, true);
  });
  await test('cancel drain completion after disappearance has no State writes or toast', async () => {
    const h = harness(), running = h.page.updateGameData(), stop = h.page.cancelGameData(); h.dialog.resolve({ index: 1 }); await new Promise(setImmediate);
    h.page.aboutToDisappear(); h.finish('cancelled'); await running; await stop;
    assert.equal(h.state.listeners.size, 0); assert.deepEqual(h.writes, []); assert.equal(h.toasts.length, 0);
  });
  await test('cancel dialog after detach never issues cancellation', async () => {
    const h = harness(), running = h.page.updateGameData(), stop = h.page.cancelGameData(); h.page.aboutToDisappear();
    h.dialog.resolve({ index: 1 }); await stop; assert.deepEqual(h.state.cancellations, []); h.finish(); await running; assert.deepEqual(h.writes, []);
  });
  await test('deferred pack updates stay optional until the user chooses a normal update',async()=>{
    const h=harness();h.emit({state:'available',settled:true,total:3771,id:1});
    assert.equal(h.page.manualDataFiles,3771);assert.equal(h.page.dataBusy,false);assert.equal(h.state.updates,0);
    const pending=h.page.updateGameData();assert.equal(h.page.manualDataFiles,0);assert.equal(h.state.updates,1);
    h.finish();await pending;assert.equal(h.page.manualDataFiles,0);
  });
  await test('bootstrap ordering and UI phase/cancel affordances remain connected', () => {
    const bootstrap = fs.readFileSync('entry/src/main/ets/entryability/EntryAbility.ets', 'utf8');
    const recovery = bootstrap.indexOf('await BackupService.getInstance().recoverInterruptedRestore()');
    const pin = bootstrap.indexOf('GameDataService.initializeSnapshot()');
    const prepareEnd = bootstrap.indexOf('private static startDeferredServices()');
    assert(recovery >= 0 && recovery < pin && pin < prepareEnd);
    const loadIndex = bootstrap.indexOf("await windowStage.loadContent('pages/Index')");
    const deferredStart = bootstrap.indexOf('EntryAbility.startDeferredServices();', loadIndex);
    assert(loadIndex >= 0 && deferredStart > loadIndex, 'network maintenance starts after the local runtime and Index load');
    assert.match(method('aboutToAppear'), /this\.attachDataUpdates\(\)/);
    assert.match(source, /Button\(this\.dataCancelling \? \$r\('app\.string\.ui_settings_cancelling'\) : \$r\('app\.string\.ui_settings_cancel_update'\), \{ type: ButtonType\.Normal \}\)/);
    assert.match(source, /Text\(this\.dataPhase\)/);
    assert(!source.includes('直连失败自动回退 ghfast/ghproxy'));
  });
  console.log(`game-data-page-integration: PASS ${count} production method cases (host UI boundary mocks)`);
})().catch(error => { console.error(error); process.exitCode = 1; });
