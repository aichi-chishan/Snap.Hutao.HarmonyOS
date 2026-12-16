// First use shares the real state machines and language policy with Settings. No platform or network I/O.
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const sourceRoot = path.resolve(__dirname, '../entry/src/main/ets');
const read = id => fs.readFileSync(path.join(sourceRoot, id+'.ets'), 'utf8').replaceAll('\r\n','\n');
const compiled = new Map();
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((ok, fail) => { resolve = ok; reject = fail; });
  return {promise, resolve, reject};
};

function fixture(launch = 1) {
  const state = { launch, writes: [], locale:'system', store:new Map(), disk:new Map(), flushes:0, gates:[] };
  // Only the native storage handle is doubled. putSync changes memory immediately, flush can still fail.
  const handle = {
    hasSync(key) { return state.store.has(key); },
    getSync(key, fallback) {
      if (state.unavailable) throw Error('unavailable');
      if (key==='app.launch_times') return state.launch;
      return state.store.get(key) ?? fallback;
    },
    putSync(key, value) {
      if (state.readonly) throw Error('read only');
      state.writes.push([key,value]);state.store.set(key,value);
    },
    deleteSync(key) { state.store.delete(key); },
    async flush() {
      state.flushes++;
      const gate=state.gates.shift();
      if (gate) await gate.promise;
      state.disk=new Map(state.store);
    }
  };
  const modules = {
    Logger: { Logger: { warn() {} } }, BackupSnapshot: {},
    AppLocaleService: { AppLocaleService: {
      preference: () => state.locale, restartRequired:()=>state.restart===true,
      select: locale => { if (state.readonly) return false;state.locale=locale;return true; }
    }},
    CommonOutcome: {}, CommonOutcomeText: {}
  };
  function load(id) {
    const key=path.posix.basename(id);
    if (modules[key]) return modules[key];
    if (!compiled.has(id)) {
      let source=read(id);
      if (key==='FirstUseGuide') {
        const start=source.indexOf('export struct FirstUseGuide');
        source=source.slice(0,source.indexOf('/**'))+source.slice(start,source.indexOf('  @Builder', start))+'}\n';
        source=source.replace('export struct','export class').replace(/^import lazy .*$/gm,'')
          .replace(/@(State|Prop)\s+|@(StorageProp|Watch)\('[^']+'\)\s+/g,'');
      }
      const output=ts.transpileModule(source.replace(/^@Observed\s*$/gm,''),{
        reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}
      });
      assert.equal(output.diagnostics.length,0,id);compiled.set(id,output.outputText);
    }
    const exports = {};
    const resolve = name=> name.endsWith('/UiSurface') || name.startsWith('@kit.') ? {} :
      load(path.posix.normalize(path.posix.join(path.posix.dirname(id),name)));
    vm.runInThisContext('(function(require,exports){'+compiled.get(id)+'\n})',{filename:id})(resolve,exports);
    modules[key]=exports;
    return exports;
  }
  const {PreferencesStore:prefs}=load('data/prefs/PreferencesStore');
  prefs.prefs=handle;
  const {FirstUseViewModel: Setup,SetupStage: Stage}=load('viewmodel/FirstUseViewModel');
  return {Setup,Stage,state,load,prefs};
}

test('only a first launch offers setup, and rendering it does not write any preference',async()=>{
  for (const launches of [0,1,2,120]) {
    const {Setup,Stage,state}=fixture(launches);
    const model=new Setup();model.attach();
    assert.equal(model.step,launches===1?Stage.WELCOME:Stage.HIDDEN);
    assert.equal(state.writes.length,0);
    if (launches!==1) assert.equal(await model.advance(),false);
    state.unavailable=true;model.attach();assert.equal(model.step,Stage.HIDDEN);
  }
  const {Setup,Stage,state}=fixture();const model=new Setup();model.attach();
  assert.equal(await model.finish(),true);model.attach();assert.equal(model.step,Stage.HIDDEN);
  assert.deepEqual(state.writes,[['setup.local.stage.v1',Stage.HIDDEN]]);
});

test('only a started guide resumes after relaunch and finishing is final for old and new views',async()=>{
  const {Setup,Stage,state}=fixture();
  const first=new Setup();first.attach();
  assert.equal(await first.advance(),true);assert.equal(first.step,Stage.APPEARANCE);
  assert.equal(await first.back(),false);
  const stale=new Setup();stale.attach();
  assert.equal(await first.advance(),true);assert.equal(first.step,Stage.IMAGES);
  assert.equal(await stale.finish(),false);assert.equal(stale.step,Stage.IMAGES);
  stale.detach();assert.equal(await stale.back(),false);
  first.detach();state.launch++;
  const resumed=new Setup();resumed.attach();assert.equal(resumed.step,Stage.IMAGES);
  assert.equal(await resumed.back(),true);assert.equal(resumed.step,Stage.APPEARANCE);
  await resumed.advance();await resumed.advance();assert.equal(resumed.step,Stage.IMPORT);
  await resumed.back();assert.equal(resumed.step,Stage.IMAGES);
  await resumed.advance();assert.equal(await resumed.advance(),true);
  assert.equal(resumed.step,Stage.HIDDEN);assert.equal(await resumed.advance(),false);
  stale.attach();assert.equal(stale.step,Stage.HIDDEN);
  assert.ok(state.writes.every(([key])=>key==='setup.local.stage.v1'));
});

test('invalid progress and failed writes never force a task or skip an active step',async()=>{
  const {Setup,Stage,state}=fixture();const model=new Setup();
  state.readonly=true;model.attach();assert.equal(await model.advance(),false);assert.equal(model.step,Stage.WELCOME);
  assert.equal(state.store.size,0);
  for (const invalid of [-9,4,2.3,'2',NaN,Infinity]) {
    state.store.set('setup.local.stage.v1',invalid);model.attach();assert.equal(model.step,Stage.HIDDEN);
  }
});

test('setup commits once, rolls a failed first write back to absence and retries the same action',async()=>{
  const {Setup,Stage,state}=fixture(),model=new Setup(),gate=deferred();
  const key='setup.local.stage.v1';
  model.attach();state.gates.push(gate);
  const moving=model.advance();
  assert.equal(model.saving,true);assert.equal(model.step,Stage.WELCOME);
  assert.equal(state.store.get(key),Stage.APPEARANCE);assert.equal(state.disk.has(key),false);
  assert.equal(await model.advance(),false);assert.equal(await model.finish(),false);
  assert.equal(state.writes.length,1);
  gate.reject(Error('flush rejected'));
  assert.equal(await moving,false);assert.equal(model.saving,false);assert.equal(model.failed,true);
  assert.equal(model.step,Stage.WELCOME);assert.equal(state.store.has(key),false);assert.equal(state.disk.has(key),false);
  assert.equal(state.flushes,2);
  assert.equal(await model.retry(),true);assert.equal(model.failed,false);assert.equal(model.step,Stage.APPEARANCE);
  assert.equal(state.disk.get(key),Stage.APPEARANCE);assert.equal(await model.retry(),false);
  const skip=deferred();state.gates.push(skip);
  const finishing=model.finish();skip.reject(Error('cannot finish'));
  assert.equal(await finishing,false);assert.equal(model.step,Stage.APPEARANCE);
  assert.equal(await model.retry(),true);assert.equal(model.step,Stage.HIDDEN);assert.equal(state.disk.get(key),Stage.HIDDEN);
});

test('detached setup never publishes a late result, and re-entry waits for the committed stage',async()=>{
  const {Setup,Stage,state}=fixture(),first=new Setup(),next=new Setup(),gate=deferred();
  first.attach();state.gates.push(gate);
  const moving=first.advance();first.detach();next.attach();
  assert.equal(next.step,Stage.WELCOME);assert.equal(next.saving,true);
  assert.equal(await next.advance(),false);
  gate.resolve();assert.equal(await moving,false);
  assert.equal(first.step,Stage.WELCOME);assert.equal(first.saving,false);
  assert.equal(next.step,Stage.APPEARANCE);assert.equal(next.saving,false);
  const reject=deferred();state.gates.push(reject);
  const failed=next.advance();next.detach();next.attach();
  assert.equal(next.saving,true);assert.equal(next.step,Stage.APPEARANCE);
  reject.reject(Error('late rejection'));assert.equal(await failed,false);
  assert.equal(next.step,Stage.APPEARANCE);assert.equal(next.saving,false);assert.equal(next.failed,false);
  assert.equal(await next.advance(),true);assert.equal(next.step,Stage.IMAGES);
  assert.equal(state.disk.get('setup.local.stage.v1'),Stage.IMAGES);
});

test('two visible cards cannot both change the stored stage before one commit completes',async()=>{
  const {Setup,Stage,state}=fixture(),first=new Setup(),second=new Setup(),gate=deferred();
  first.attach();second.attach();state.gates.push(gate);
  const advancing=first.advance(),skipping=second.finish();
  assert.equal(state.writes.length,1);assert.equal(second.saving,true);
  gate.resolve();assert.equal(await advancing,true);assert.equal(await skipping,false);
  assert.equal(first.step,Stage.APPEARANCE);assert.equal(second.step,Stage.APPEARANCE);
  assert.equal(second.failed,false);assert.equal(state.writes.length,1);
});

test('device-local choice failures restore exact booleans and numbers without replacing a newer owner',async()=>{
  const {prefs,state}=fixture(),demand='storage.library.on_demand.v1',pack='storage.library.pack.v1';
  const destination='storage.download.exchange.v1';
  assert.equal(await prefs.saveLocalChoice(destination,1),false);
  assert.equal(await prefs.saveLocalChoice('other.setting',1),false);
  assert.equal(await prefs.saveLocalChoice(demand,1),false);
  assert.equal(await prefs.saveLocalChoice(pack,true),false);
  assert.equal(state.writes.length,0);
  for (const [key,prior,attempt] of [[demand,false,true],[pack,0,2],[destination,true,false],[destination,false,true]]) {
    state.store.set(key,prior);
    const gate=deferred();state.gates.push(gate);
    const saving=prefs.saveLocalChoice(key,attempt);
    assert.equal(state.store.get(key),attempt);gate.reject(Error('disk full'));
    assert.equal(await saving,false);assert.equal(state.store.get(key),prior);assert.equal(state.disk.get(key),prior);
  }
  const gate=deferred();state.gates.push(gate);
  const replaced=prefs.saveLocalChoice(pack,1);
  state.store.set(pack,2);gate.reject(Error('old writer'));
  assert.equal(await replaced,false);assert.equal(state.store.get(pack),2);
  const removed=deferred();state.gates.push(removed);
  const lost=prefs.saveLocalChoice(demand,true);state.store.delete(demand);
  removed.reject(Error('removed'));assert.equal(await lost,false);assert.equal(state.store.has(demand),false);
});

test('queued writes use the last committed value and failed rollback flushes still return false',async()=>{
  const {prefs,state}=fixture(),key='storage.library.pack.v1',first=deferred(),second=deferred();
  state.store.set(key,0);state.gates.push(first,undefined,second);
  const earlier=prefs.saveLocalChoice(key,1),later=prefs.saveLocalChoice(key,2);
  assert.equal(state.flushes,1);assert.equal(state.store.get(key),1);
  first.reject(Error('failed first'));assert.equal(await earlier,false);
  assert.equal(state.store.get(key),2);assert.equal(state.disk.get(key),0);
  second.reject(Error('failed second'));assert.equal(await later,false);
  assert.equal(state.store.get(key),0);assert.equal(state.disk.get(key),0);
  const rejected=deferred(),rollback=deferred();state.gates.push(rejected,rollback);
  const save=prefs.saveLocalChoice(key,2);
  rejected.reject(Error('write'));await new Promise(resolve=>setImmediate(resolve));
  assert.equal(state.store.get(key),0);rollback.reject(Error('rollback'));
  assert.equal(await save,false);assert.equal(state.store.get(key),0);
  assert.equal(await prefs.saveLocalChoice(key,1),true);assert.equal(state.disk.get(key),1);
});

test('both home layouts mount the same optional card and cancel hidden import surfaces',async()=>{
  const {Stage,load}=fixture();
  const Card=load('components/FirstUseGuide').FirstUseGuide;
  const card=new Card();card.aboutToAppear();assert.equal(card.vm.step,Stage.HIDDEN);
  card.active=true;card.activeChanged();assert.equal(card.vm.step,Stage.WELCOME);
  for (const width of [320,720,839,840,1024,1520]) {
    card.resize(width);assert.equal(card.wide,width>=840);
    assert.equal(card.transferWidth,width>=840?Math.min(1040,width):0);
  }
  card.resize(NaN);assert.equal(card.transferWidth,1040);
  await card.vm.advance();await card.vm.advance();await card.vm.advance();
  card.showImport=true;card.active=false;card.activeChanged();
  assert.equal(card.showImport,false);assert.equal(await card.vm.finish(),false);
  card.active=true;card.activeChanged();assert.equal(card.vm.step,Stage.IMPORT);
  card.aboutToDisappear();assert.equal(await card.vm.finish(),false);
  const home=read('pages/Index'),view=read('components/FirstUseGuide');
  assert.equal((home.match(/FirstUseGuide\(\{ active: this\.homeRouteVisible/g)||[]).length,2);
  for(const name of ['AppLanguageChoice','MaterialChoice','WindowsImportPanel']){
    assert.ok(view.includes(name+'('));assert.ok(read('pages/SettingPage').includes(name+'('));
  }
  assert.match(view,/LibraryDownloadControls\(\{ vm: this\.library, active: true \}\)/);
  assert.match(view,/\.enabled\(!this\.showImport && !this\.vm\.saving\)/);
  assert.match(view,/this\.vm\.retry\(\)/);assert.match(view,/app\.string\.ui_save_failed/);
  assert.doesNotMatch(view,/\.manage\(|\.confirm\(|\.select\(|\.exportFile\(|\.setBool\(/);
});

test('language control shares all supported options and leaves the current choice on failure',()=>{
  const {load,state}=fixture();
  const Choice=load('viewmodel/LanguageChoiceViewModel').LanguageChoiceViewModel;
  const options=new Choice();options.sync();assert.equal(options.selected,0);
  assert.equal(options.languages.length,16);assert.equal(options.languages[0],'');
  assert.ok(options.languages.slice(1).every(name=>name.length>0));
  assert.equal(options.select(1),true);assert.equal(state.locale,'zh-Hans');assert.equal(options.selected,1);
  assert.equal(options.select(16),false);
  state.readonly=true;assert.equal(options.select(0),false);assert.equal(options.selected,1);
  state.readonly=false;state.restart=true;assert.equal(options.select(0),true);
  assert.equal(options.selected,0);assert.equal(options.restartRequired,true);
});
