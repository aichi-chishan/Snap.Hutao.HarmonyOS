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

function fixture(launch = 1) {
  const state = { launch, writes: [], locale:'system', store:new Map() };
  const prefs = {
    getLaunchTimes: () => state.launch,
    getNumber(key, fallback) {
      if (state.unavailable) throw Error('unavailable');
      return state.store.get(key) ?? fallback;
    },
    setNumber(key, value) {
      if (state.readonly) throw Error('read only');
      state.writes.push([key,value]);state.store.set(key,value);
    }
  };
  const modules = {
    PreferencesStore: { PreferencesStore: prefs },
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
    const resolve = name=> name.endsWith('/UiSurface') ? {} :
      load(path.posix.normalize(path.posix.join(path.posix.dirname(id),name)));
    vm.runInThisContext('(function(require,exports){'+compiled.get(id)+'\n})',{filename:id})(resolve,exports);
    modules[key]=exports;
    return exports;
  }
  const {FirstUseViewModel: Setup,SetupStage: Stage}=load('viewmodel/FirstUseViewModel');
  return {Setup,Stage,state,load};
}

test('only a first launch offers setup, and rendering it does not write any preference',()=>{
  for (const launches of [0,1,2,120]) {
    const {Setup,Stage,state}=fixture(launches);
    const model=new Setup();model.attach();
    assert.equal(model.step,launches===1?Stage.WELCOME:Stage.HIDDEN);
    assert.equal(state.writes.length,0);
    if (launches!==1) assert.equal(model.advance(),false);
    state.unavailable=true;model.attach();assert.equal(model.step,Stage.HIDDEN);
  }
  const {Setup,Stage,state}=fixture();const model=new Setup();model.attach();
  assert.equal(model.finish(),true);model.attach();assert.equal(model.step,Stage.HIDDEN);
  assert.deepEqual(state.writes,[['setup.local.stage.v1',Stage.HIDDEN]]);
});

test('only a started guide resumes after relaunch and finishing is final for old and new views',()=>{
  const {Setup,Stage,state}=fixture();
  const first=new Setup();first.attach();
  assert.equal(first.advance(),true);assert.equal(first.step,Stage.APPEARANCE);
  assert.equal(first.back(),false);
  const stale=new Setup();stale.attach();
  assert.equal(first.advance(),true);assert.equal(first.step,Stage.IMAGES);
  assert.equal(stale.finish(),false);assert.equal(stale.step,Stage.IMAGES);
  stale.detach();assert.equal(stale.back(),false);
  first.detach();state.launch++;
  const resumed=new Setup();resumed.attach();assert.equal(resumed.step,Stage.IMAGES);
  assert.equal(resumed.back(),true);assert.equal(resumed.step,Stage.APPEARANCE);
  resumed.advance();resumed.advance();assert.equal(resumed.step,Stage.IMPORT);
  resumed.back();assert.equal(resumed.step,Stage.IMAGES);
  resumed.advance();assert.equal(resumed.advance(),true);
  assert.equal(resumed.step,Stage.HIDDEN);assert.equal(resumed.advance(),false);
  stale.attach();assert.equal(stale.step,Stage.HIDDEN);
  assert.ok(state.writes.every(([key])=>key==='setup.local.stage.v1'));
});

test('invalid progress and failed writes never force a task or skip an active step',()=>{
  const {Setup,Stage,state}=fixture();const model=new Setup();
  state.readonly=true;model.attach();assert.equal(model.advance(),false);assert.equal(model.step,Stage.WELCOME);
  assert.equal(state.store.size,0);
  for (const invalid of [-9,4,2.3,'2',NaN,Infinity]) {
    state.store.set('setup.local.stage.v1',invalid);model.attach();assert.equal(model.step,Stage.HIDDEN);
  }
});

test('both home layouts mount the same optional card and cancel hidden import surfaces',()=>{
  const {Stage,load}=fixture();
  const Card=load('components/FirstUseGuide').FirstUseGuide;
  const card=new Card();card.aboutToAppear();assert.equal(card.vm.step,Stage.HIDDEN);
  card.active=true;card.activeChanged();assert.equal(card.vm.step,Stage.WELCOME);
  for (const width of [320,720,839,840,1024,1520]) {
    card.resize(width);assert.equal(card.wide,width>=840);
    assert.equal(card.transferWidth,width>=840?Math.min(1040,width):0);
  }
  card.resize(NaN);assert.equal(card.transferWidth,1040);
  card.vm.advance();card.vm.advance();card.vm.advance();
  card.showImport=true;card.active=false;card.activeChanged();
  assert.equal(card.showImport,false);assert.equal(card.vm.finish(),false);
  card.active=true;card.activeChanged();assert.equal(card.vm.step,Stage.IMPORT);
  card.aboutToDisappear();assert.equal(card.vm.finish(),false);
  const home=read('pages/Index'),view=read('components/FirstUseGuide');
  assert.equal((home.match(/FirstUseGuide\(\{ active: this\.homeRouteVisible/g)||[]).length,2);
  for(const name of ['AppLanguageChoice','MaterialChoice','WindowsImportPanel']){
    assert.ok(view.includes(name+'('));assert.ok(read('pages/SettingPage').includes(name+'('));
  }
  assert.match(view,/LibraryDownloadControls\(\{ vm: this\.library, active: true \}\)/);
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
