const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const flush = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no; }); return { promise, resolve, reject }; };

function fixture() {
  const storage = new Map(), contents = [], warnings = [], timers = new Map();
  const retryListeners = new Map();
  const prefs = { ready: true, mode:'system' };
  let timerId = 0;
  const kit = {
    deviceInfo:{deviceType:'tablet'},UIAbility: class {}, ConfigurationConstant: { ColorMode: { COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1, COLOR_MODE_NOT_SET: -1 } },
    bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 }, getBundleInfoForSelfSync: () => ({ versionName: 'test' }) },
    window: { AvoidAreaType: { TYPE_SYSTEM: 0, TYPE_NAVIGATION_INDICATOR: 1, TYPE_KEYBOARD: 2 }, PixelUnit: { PX: 0, VP: 1 } },
    hilog: { info() {}, warn(...args) { warnings.push(args); }, error() {} },
    ComponentContent: class {
      disposed = 0;
      constructor() { contents.push(this); }
      dispose() { this.disposed++; }
    },
  };
  const globals = {
    $r: key => key,
    AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) },
    wrapBuilder: builder => builder,
    setTimeout: callback => { const id = ++timerId; timers.set(id, callback); return id; },
    clearTimeout: id => timers.delete(id),
  };
  function load(name, resolve) {
    const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', name + '.ets'), 'utf8');
    const compiled = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
    const module = { exports: {} };
    vm.runInNewContext(`(function(require, module, exports) { ${compiled.outputText}\n})`, globals)(resolve, module, module.exports);
    return module.exports;
  }
  const { RiskVerifyService } = load('service/RiskVerifyService', id => {
    if (id.endsWith('/PreferencesStore')) return { PreferencesStore: { getString: () => '' } };
    if (id.endsWith('/Logger')) return { Logger: { ...kit.hilog, flush: async () => {} } };
    if (id.endsWith('/AigisSession')) return { AigisSession: { parse: JSON.parse,
      buildAigisHeader: (sessionId, challenge, validate) => JSON.stringify({ sessionId, challenge, validate }) } };
    return {};
  });
  const activation=load('common/AchievementImportLink',()=>{throw Error('unexpected dependency');});
  const { default: EntryAbility } = load('entryability/EntryAbility', id => {
    if (id.endsWith('/AchievementImportLink')) return activation;
    if (id.endsWith('/UiSurface')) return { UiSurface: { dialogMaterial() {} } };
    if (id.startsWith('@kit.')) return kit;
    if (id.endsWith('/Logger')) return { Logger: { ...kit.hilog, flush: async () => {} } };
    if (id.endsWith('/PreferencesStore')) return { PreferencesStore: {
      isReady: () => prefs.ready,
      getThemeMode: () => { assert.ok(prefs.ready, 'unavailable preferences must not be read'); return prefs.mode; },
      getReduceMotionEnabled: () => false,
    } };
    if (id.endsWith('/DownloadLibraryService')) return { DownloadLibraryService: { getInstance: () => ({ stop() {} }) } };
    if (id.endsWith('/Motion')) return { Motion: { setReducedMotion() {} } };
    if (id.endsWith('/AppLocaleService')) return { AppLocaleService: { initialize() {}, onConfigurationUpdate() {} } };
    if (id.endsWith('/DailyNoteService')) return { DailyNoteService: { getInstance: () => ({ setForeground() {} }) } };
    if (id.endsWith('/AutoSignInService')) return { AutoSignInService: { getInstance: () => ({ setForeground() {} }) } };
    if (id.endsWith('/RiskVerifyModal')) return { buildRiskVerifyOverlay() {} };
    if (id.endsWith('/RiskVerifyService')) return { RiskVerifyService };
    return {};
  });
  EntryAbility.initializeRuntime = async () => {};
  EntryAbility.startDeferredServices = () => {};
  const ability = new EntryAbility();
  ability.context = { config: { colorMode: 1 }, getApplicationContext: () => ({ setColorMode() {} }), eventHub: {
    on(event, listener) { if (!retryListeners.has(event)) retryListeners.set(event, new Set()); retryListeners.get(event).add(listener); },
    off(event, listener) { assert.ok(listener); retryListeners.get(event)?.delete(listener); },
    emit(event) { for (const listener of retryListeners.get(event) ?? []) listener(); },
  } };
  return { EntryAbility, ability, kit, storage, contents, warnings, risk: RiskVerifyService.getInstance(), timers, retryListeners, prefs };
}

function windowStage({ scale = 3, failRemove = false, failAdd = false, rejectLimits = false } = {}) {
  const layout = deferred(), listeners = new Map(), calls = [], removed = [];
  let alive = true;
  const overlay = {
    addComponentContent(content) { if (failAdd) throw Error('mount failed'); calls.push(['add', content]); },
    removeComponentContent(content) { assert.ok(alive, 'overlay removal must precede native window destruction'); removed.push(content); if (failRemove) throw Error('window gone'); },
  };
  const window = {
    on(name, handler) { if (!listeners.has(name)) listeners.set(name, new Set()); listeners.get(name).add(handler); },
    off(name, handler) { assert.ok(alive, 'off must precede native window destruction'); assert.ok(handler, 'teardown must keep unrelated subscriptions'); listeners.get(name)?.delete(handler); },
    getUIContext: () => ({ vp2px: value => value * scale, px2vp: value => value / scale, getOverlayManager: () => overlay }),
    setWindowLimits(limits) { calls.push(['limits', limits]); return rejectLimits ? Promise.reject(Error('unsupported')) : Promise.resolve(limits); },
    setWindowDecorHeight() {}, setWindowDecorVisible() {},
    getTitleButtonRect: () => ({ right: 25, width: 240 }),
    setWindowLayoutFullScreen: () => layout.promise,
    setWindowSystemBarProperties(options) { calls.push(['bars',options]); return Promise.resolve(); },
    setWindowBackgroundColor(color) { calls.push(['backdrop',color]); },
    getWindowAvoidArea: type => ({ topRect: { height: type === 0 ? 90 : 0 }, bottomRect: { height: type === 1 ? 60 : 0 } }),
  };
  const stage = { getMainWindowSync: () => window, loadContent(page) {
    calls.push(['load', page]);
    const pending = deferred();
    stage.loaded = error => error.code ? pending.reject(error) : pending.resolve();
    return pending.promise;
  } };
  return { stage, window, layout, listeners, calls, removed, destroy() { alive = false; }, setScale(value) { scale = value; } };
}

test('fixed keyboard top tracks window height and density, tolerates unsupported APIs and resets on destroy', async()=>{
  const {ability,storage}=fixture(),win=windowStage({scale:2.25});
  let height=756,windowHeight=1600;
  const read=win.window.getWindowAvoidArea;
  win.window.getWindowProperties=()=>({windowRect:{height:windowHeight,width:2560}});
  win.window.getWindowAvoidArea=type=>{
    if(type!==2)return read(type);
    if(height<0)throw Error('no keyboard API');
    return {bottomRect:{height}};
  };
  ability.onWindowStageCreate(win.stage);await flush();win.stage.loaded({code:0});win.layout.resolve();await flush();
  const listener=[...win.listeners.get('avoidAreaChange')][0];
  assert.equal(storage.get('keyboardTopVp'),844/2.25);
  windowHeight=1480;win.setScale(2);listener({type:2});assert.equal(storage.get('keyboardTopVp'),362);
  height=0;listener({type:2});assert.equal(storage.get('keyboardTopVp'),0);
  height=-1;listener({type:2});assert.equal(storage.get('topAvoidVp'),45);assert.equal(storage.get('keyboardTopVp'),0);
  height=540;listener({type:2});assert.equal(storage.get('keyboardTopVp'),470);
  ability.onWindowStageWillDestroy(win.stage);listener({type:2});assert.equal(storage.get('keyboardTopVp'),0);
  win.destroy();ability.onWindowStageDestroy();ability.onDestroy();
});

test('window geometry uses current UI density and releases only owned listeners and overlay', async () => {
  const { ability, storage, contents } = fixture(); const win = windowStage();
  const foreign = () => {};
  win.window.on('avoidAreaChange', foreign);
  ability.onWindowStageCreate(win.stage); await flush(); win.stage.loaded({ code: 0 }); await flush();
  assert.equal(storage.get('titleBtnWidthVp'), 265, 'title button values are already vp and must not be capped');
  const limits = win.calls.find(call => call[0] === 'limits')[1];
  assert.equal(limits.minWidth, 360); assert.equal(limits.pixelUnit, 1, 'native VP limits follow density changes');
  assert.equal(win.calls.some(call => call[0] === 'backdrop'), false, 'backdrop waits for fullscreen layout');
  win.layout.resolve(); await flush();
  assert.equal(storage.get('topAvoidVp'), 30); assert.equal(storage.get('bottomAvoidVp'), 20);
  win.setScale(2);
  for (const listener of win.listeners.get('avoidAreaChange')) listener({});
  assert.equal(storage.get('topAvoidVp'), 45); assert.equal(storage.get('bottomAvoidVp'), 30);
  const oldListener = [...win.listeners.get('windowTitleButtonRectChange')][0];
  ability.onWindowStageWillDestroy(win.stage);
  assert.equal(contents[0].disposed, 1, 'native resources are released while the window is still alive');
  win.destroy(); ability.onWindowStageDestroy(); ability.onDestroy();
  assert.equal(win.listeners.get('avoidAreaChange').size, 1); assert.ok(win.listeners.get('avoidAreaChange').has(foreign));
  assert.equal(win.listeners.get('windowTitleButtonRectChange').size, 0);
  assert.equal(contents[0].disposed, 1); assert.equal(win.removed.length, 1);
  oldListener({ right: 5, width: 180 }); assert.equal(storage.get('titleBtnWidthVp'), 0);
  assert.equal(ability.mainWindow, undefined); assert.equal(ability.windowStage, undefined);
});

test('late initialization, content and fullscreen callbacks cannot revive old windows', async () => {
  const { EntryAbility, ability, contents } = fixture(); const init = deferred();
  EntryAbility.initializeRuntime = () => init.promise;
  const old = windowStage(), current = windowStage();
  ability.onWindowStageCreate(old.stage); ability.onWindowStageWillDestroy(old.stage);
  old.destroy(); ability.onWindowStageDestroy(); ability.onWindowStageCreate(current.stage);
  init.resolve(); await flush();
  assert.equal(old.calls.length, 0); assert.equal(current.calls[0][0], 'load');
  current.stage.loaded({ code: 0 }); await flush();
  ability.onWindowStageWillDestroy(current.stage); current.destroy(); ability.onWindowStageDestroy();
  current.layout.resolve(); await flush();
  assert.equal(current.calls.some(call => call[0] === 'backdrop'), false);
  current.stage.loaded({ code: 0 }); assert.equal(contents.length, 1);
  assert.equal(contents[0].disposed, 1);
});

test('overlay removal and mount failures still dispose content; window limit rejection is handled', async () => {
  for (const options of [{ failRemove: true, rejectLimits: true }, { failAdd: true }]) {
    const { ability, contents, warnings } = fixture(); const win = windowStage(options);
    ability.onWindowStageCreate(win.stage); await flush(); win.stage.loaded({ code: 0 }); await flush();
    ability.onWindowStageWillDestroy(win.stage); win.destroy(); ability.onWindowStageDestroy();
    assert.equal(contents[0].disposed, 1);
    assert.equal(ability.riskVerifyContent, undefined); assert.equal(ability.overlayManager, undefined);
    if (options.rejectLimits) assert.ok(warnings.some(args => String(args[2]).includes('setWindowLimits')));
  }
});

test('closing a window resolves pending verification and clears its timer before rebuilding', async () => {
  const { ability, risk, storage, timers } = fixture(); const old = windowStage();
  ability.onWindowStageCreate(old.stage); await flush(); old.stage.loaded({ code: 0 }); await flush();
  const pending = risk.verifyGtFull('gt', 'old-challenge'); await flush();
  const oldSequence = risk.snapshot().seq;
  assert.equal(risk.hasPending(), true); assert.equal(timers.size, 1);
  ability.onWindowStageWillDestroy(old.stage);
  assert.equal(risk.hasPending(), false); assert.equal(risk.snapshot(), undefined);
  assert.equal(storage.get('riskVerifyShow'), false); assert.equal(timers.size, 0);
  assert.equal((await pending).validate, '');
  old.destroy(); ability.onWindowStageDestroy();

  const replacement = windowStage();
  ability.onWindowStageCreate(replacement.stage); await flush(); replacement.stage.loaded({ code: 0 }); await flush();
  const next = risk.verifyGt('gt', 'new-challenge'); const newSequence = risk.snapshot().seq;
  ability.onWindowStageWillDestroy(old.stage);
  risk.submitValidate('late-result', 'old-challenge', oldSequence);
  assert.equal(risk.hasPending(), true, 'old window teardown and old Web callbacks keep the new request pending');
  risk.submitValidate('accepted', 'new-challenge', newSequence);
  assert.equal(await next, 'accepted'); assert.equal(timers.size, 0);
  ability.onWindowStageWillDestroy(replacement.stage); replacement.destroy(); ability.onWindowStageDestroy();
});

test('early window teardown cancels aigis even before an overlay exists; repeated cleanup is harmless', async () => {
  const { ability, risk, timers } = fixture(); const first = windowStage();
  ability.onWindowStageCreate(first.stage); await flush();
  const pending = risk.verifyAigis(JSON.stringify({ sessionId: 'session', gt: 'gt', challenge: 'challenge' }));
  await flush(); assert.equal(risk.hasPending(), true);
  ability.onWindowStageWillDestroy(first.stage); assert.equal(await pending, ''); assert.equal(timers.size, 0);
  first.destroy(); ability.onWindowStageDestroy();

  const next = risk.verifyGt('gt', 'next'); const nextSequence = risk.snapshot().seq;
  ability.onWindowStageDestroy();
  assert.equal(risk.hasPending(), true, 'a repeated cleanup without an owned window does not cancel a new request');
  const replacement = windowStage(); ability.onWindowStageCreate(replacement.stage); await flush();
  assert.equal(risk.hasPending(), true, 'initial cleanup for a new stage does not cancel its initial request');
  risk.submitValidate('accepted', '', nextSequence); assert.equal(await next, 'accepted');
  ability.onWindowStageWillDestroy(replacement.stage); replacement.destroy(); ability.onWindowStageDestroy();
});

test('failed initialization shows only the error page; retry is single flight and enters Index after success', async () => {
  const { EntryAbility, ability, storage, contents, retryListeners } = fixture();
  const win = windowStage(); const retry = deferred(); let attempts = 0;
  EntryAbility.initializeRuntime = async () => { if (++attempts === 1) throw Error('database unavailable'); await retry.promise; };
  ability.onWindowStageCreate(win.stage); await flush();
  assert.deepEqual(win.calls, [['load', 'pages/StartupErrorPage']]);
  assert.equal(contents.length, 0); assert.equal(storage.get('startupRetrying'), true);
  win.stage.loaded({ code: 0 }); await flush(); assert.equal(storage.get('startupRetrying'), false);
  assert.equal(retryListeners.get('hutao.startup.retry').size, 1);

  ability.context.eventHub.emit('hutao.startup.retry'); ability.context.eventHub.emit('hutao.startup.retry');
  assert.equal(attempts, 2); assert.equal(storage.get('startupRetrying'), true);
  assert.equal(win.calls.length, 1, 'no normal page is mounted while retry is pending');
  retry.resolve(); await flush(); assert.deepEqual(win.calls.at(-1), ['load', 'pages/Index']);
  assert.equal(contents.length, 0, 'overlay waits for successful Index content loading');
  win.stage.loaded({ code: 0 }); await flush();
  assert.equal(contents.length, 1); assert.equal(storage.get('startupRetrying'), false);
  assert.equal(retryListeners.get('hutao.startup.retry').size, 0);
  ability.context.eventHub.emit('hutao.startup.retry'); assert.equal(attempts, 2);
  ability.onWindowStageWillDestroy(win.stage);
});

test('failed retries keep one retry handler and a destroyed window cannot publish late failure', async () => {
  const { EntryAbility, ability, storage, retryListeners } = fixture(); const win = windowStage();
  const late = deferred(); let attempts = 0;
  EntryAbility.initializeRuntime = async () => { if (++attempts < 3) throw Error('still unavailable'); await late.promise; };
  ability.onWindowStageCreate(win.stage); await flush(); win.stage.loaded({ code: 0 }); await flush();
  ability.context.eventHub.emit('hutao.startup.retry'); await flush();
  assert.equal(win.calls.length, 1, 'a failed core retry keeps the existing error UI and its retry button');
  assert.equal(retryListeners.get('hutao.startup.retry').size, 1);
  const oldListener = [...retryListeners.get('hutao.startup.retry')][0];
  ability.context.eventHub.emit('hutao.startup.retry'); assert.equal(attempts, 3);
  ability.onWindowStageWillDestroy(win.stage); win.destroy(); ability.onWindowStageDestroy();
  storage.set('startupRetrying', 'new-window-state');
  late.reject(Error('old attempt failed')); await flush();
  assert.equal(storage.get('startupRetrying'), 'new-window-state');
  assert.equal(win.calls.length, 1); assert.equal(retryListeners.get('hutao.startup.retry').size, 0);
  oldListener(); assert.equal(attempts, 3, 'a stale retry handler cannot restart a destroyed stage');
});

test('configuration changes before preferences are ready keep system appearance without reading the store', () => {
  const { ability, storage, prefs } = fixture(); prefs.ready = false;
  ability.onConfigurationUpdate({ colorMode: 0 });
  assert.equal(storage.get('isDarkMode'), true);
});

test('failed Index content loading restores the error page after the old content was replaced', async () => {
  const { EntryAbility, ability, contents, storage } = fixture(); const win = windowStage(); let attempts = 0;
  EntryAbility.initializeRuntime = async () => { if (++attempts === 1) throw Error('initial failure'); };
  ability.onWindowStageCreate(win.stage); await flush(); win.stage.loaded({ code: 0 }); await flush();
  ability.context.eventHub.emit('hutao.startup.retry'); await flush();
  assert.deepEqual(win.calls.at(-1), ['load', 'pages/Index']);
  win.stage.loaded({ code: 1300002 }); await flush();
  assert.deepEqual(win.calls.at(-1), ['load', 'pages/StartupErrorPage']);
  win.stage.loaded({ code: 0 }); await flush();
  assert.equal(ability.startupErrorLoaded, true); assert.equal(storage.get('startupRetrying'), false);
  assert.equal(contents.length, 0);
  ability.onWindowStageWillDestroy(win.stage);
});

test('startup error route and localized strings are included in the application', () => {
  const resources = path.join(__dirname, '../entry/src/main/resources');
  const pages = JSON.parse(fs.readFileSync(path.join(resources, 'base/profile/main_pages.json'), 'utf8')).src;
  assert.equal(pages.filter(route => route === 'pages/StartupErrorPage').length, 1);
  const keys = ['ui_startup_failed_title', 'ui_startup_failed_body'];
  const locales = fs.readdirSync(resources).filter(locale => fs.existsSync(path.join(resources, locale, 'element/ui_labels.json')));
  for (const locale of locales) {
    const strings = JSON.parse(fs.readFileSync(path.join(resources, locale, 'element/startup_strings.json'), 'utf8')).string;
    for (const key of keys) {
      const entries = strings.filter(entry => entry.name === key);
      assert.equal(entries.length, 1, `${locale}: ${key}`);
      assert.ok(entries[0].value.trim().length > 0, `${locale}: ${key} must be visible`);
    }
  }
});

test('wide shell keeps controls below the system bar and shared tabs apply the top inset exactly once', () => {
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/Index.ets'), 'utf8').replaceAll('\r\n', '\n');
  const section = (name, next) => {
    const begin = source.indexOf(`  ${name}() {`);
    const end = source.indexOf(`  ${next}() {`, begin + 1);
    assert.ok(begin >= 0 && end > begin);
    return source.slice(begin, end);
  };
  const root = section('build', 'phoneShell');
  const shell = section('wideShell', 'topBar');
  // The inset belongs to the foreground Column, outside the fixed-height toolbar;
  // the wallpaper remains the first Stack sibling and continues behind the system bar.
  const contentPadding = shell.match(/Column\(\) \{\s*\/\/[^\n]*\n\s*this\.topBar\(\)[\s\S]*?\n {6}\}\n {6}\.width\('100%'\)\n {6}\.height\('100%'\)\s*(?:\/\/[^\n]*\n\s*)?\.padding\((\{[^}]*\})\)/);
  assert.ok(contentPadding, 'the complete foreground Column must consume the dynamic system top inset');
  assert.match(root,/Stack\([\s\S]+WallpaperLayer\([\s\S]+if \(this\.isWide \|\| this\.compactPage\(\)\)/);
  assert.doesNotMatch(root,/\.padding\(/,'root wallpaper keeps the full viewport');
  assert.equal((shell.match(/\.padding\(\{ top:/g)??[]).length,1);
  assert.match(shell,/\.padding\(\{ bottom: this\.isWide \? 0 : this\.bottomAvoidVp \}\)/);
  const toolbar = section('topBar','sideNav');
  assert.match(toolbar,/\.height\(this\.isWide \? 40 : 44\)/);
  assert.match(toolbar,/\.height\(this\.isWide \? 36 : 44\)/,'the compact back control has a full 44 vp target');
  assert.match(toolbar,/\.visibility\(this\.isWide \? Visibility\.Visible : Visibility\.None\)/);
  const evaluate = (expression, state) => Function(`return (${expression});`).call(state);
  const tabPaddings = [section('gachaTab', 'noteTab'), section('noteTab', 'mineTab')]
    .map(tab => { const match = tab.match(/\.padding\((\{[^}]*\})\)/); assert.ok(match); return match[1]; });
  for (const inset of [0, 24, 40, 48]) {
    const wide = { topAvoidVp: inset, isWide: true };
    const phone = { topAvoidVp: inset, isWide: false };
    assert.equal(evaluate(contentPadding[1], wide).top, inset);
    for (const padding of tabPaddings) {
      assert.equal(evaluate(contentPadding[1], wide).top + evaluate(padding, wide).top, inset);
      assert.equal(evaluate(padding, phone).top, inset, 'phone tabs keep their existing inset');
    }
  }
});

test('color state ignores partial configuration events and superseded system reads',async()=>{
  const {EntryAbility,ability,prefs,timers,storage}=fixture(),win=windowStage();
  let system=0,reads=0;
  const app={setColorMode(){},resourceManager:{getConfigurationSync:()=>{reads++;return {colorMode:system};}}};
  ability.context.config.colorMode=0;
  ability.onWindowStageCreate(win.stage);await flush();win.stage.loaded({code:0});await flush();
  assert.equal(storage.get('isDarkMode'),true,'cold dark state precedes the first frame');
  win.layout.resolve();await flush();
  assert.equal(EntryAbility.appearanceWindows.size,1);
  assert.deepEqual(win.calls.find(call=>call[0]==='backdrop'),['backdrop','#FF141418']);
  assert.equal(win.calls.find(call=>call[0]==='bars')[1].statusBarContentColor,'#FFFFFF');
  ability.onConfigurationUpdate({language:'en'});ability.onConfigurationUpdate({colorMode:-1});
  assert.equal(storage.get('isDarkMode'),true);
  EntryAbility.changeTheme(app,'system');assert.equal(reads,1);
  const stale=[...timers.values()][0];
  prefs.mode='light';EntryAbility.changeTheme(app,'light');
  assert.equal(timers.size,0);stale();assert.equal(reads,1);
  assert.equal(storage.get('isDarkMode'),false);
  ability.onConfigurationUpdate({colorMode:0});assert.equal(storage.get('isDarkMode'),false);
  prefs.mode='system';EntryAbility.changeTheme(app,'system');
  assert.equal(storage.get('isDarkMode'),true);const delayed=[...timers.values()][0];
  ability.onConfigurationUpdate({colorMode:1});delayed();
  assert.equal(storage.get('isDarkMode'),false);assert.equal(timers.size,0);
  assert.deepEqual(win.calls.filter(c=>c[0]==='backdrop').at(-1),['backdrop','#FFF2F0EC']);
  system=1;EntryAbility.changeTheme(app,'system');
  const destroyed=[...timers.values()][0];system=0;
  ability.onWindowStageWillDestroy(win.stage);win.destroy();
  assert.equal(EntryAbility.appearanceWindows.size,0);assert.equal(timers.size,0);
  destroyed();assert.equal(storage.get('isDarkMode'),false);
});

test('appearance updates target only live main windows even when the bar API throws',async()=>{
  const {EntryAbility,ability,kit,storage}=fixture();
  const second=new EntryAbility();second.context=ability.context;
  const a=windowStage(),b=windowStage();
  a.window.setWindowSystemBarProperties=()=>{throw Error('unsupported');};
  a.window.getWindowProperties=()=>({windowRect:{width:2400,height:1600}});
  ability.onWindowStageCreate(a.stage);second.onWindowStageCreate(b.stage);await flush();
  for(const w of [a,b]){w.stage.loaded({code:0});w.layout.resolve();}
  await flush();assert.equal(EntryAbility.appearanceWindows.size,2);
  assert.equal(storage.get('windowWidthVp'),800);assert.ok(a.calls.some(c=>c[0]==='backdrop'));
  const count=w=>w.calls.filter(c=>c[0]==='backdrop').length;
  const before=[count(a),count(b)];ability.onConfigurationUpdate({colorMode:0});
  second.onConfigurationUpdate({colorMode:0});
  assert.deepEqual([count(a),count(b)],[before[0]+1,before[1]+1],'each window repainted once');
  ability.onWindowStageWillDestroy(a.stage);a.destroy();
  const bars=b.calls.filter(c=>c[0]==='bars').length;
  kit.deviceInfo.deviceType='2in1';second.onConfigurationUpdate({colorMode:1});
  assert.equal(b.calls.filter(c=>c[0]==='bars').length,bars);
  assert.deepEqual([count(a),count(b)],[before[0]+1,before[1]+2]);
  second.onWindowStageWillDestroy(b.stage);assert.equal(EntryAbility.appearanceWindows.size,0);
});

test('a late valid system read still corrects an early color before the next OS configuration event',()=>{
  const {EntryAbility,timers,storage}=fixture();
  let color=1;
  EntryAbility.changeTheme({setColorMode(){},resourceManager:{getConfigurationSync:()=>({colorMode:color})}},'system');
  assert.equal(storage.get('isDarkMode'),false);
  color=0;[...timers.values()][0]();assert.equal(storage.get('isDarkMode'),true);
});

test('the achievement link only opens the local paste offer and waits for its own ready foreground window',async()=>{
  const action='ohos.want.action.viewData', uri='hutao://achievement/import';
  const config=fs.readFileSync(path.resolve(__dirname,'../entry/src/main/module.json5'),'utf8');
  const manifest=JSON.parse(config.replace(/^\s*\/\/.*$/gm,'').replace(/,\s*([}\]])/g,'$1'));
  const entry=manifest.module.abilities.find(a=>a.name==='EntryAbility');
  const route=entry.skills.find(skill=>skill.actions.includes(action));
  assert.deepEqual(route.uris,[{scheme:'hutao',host:'achievement',path:'import'}]);
  assert.deepEqual(route.entities,['entity.system.browsable']);
  assert.equal(entry.skills.filter(skill=>skill.actions.includes('ohos.want.action.home')).length,1);
  const want={action,uri,parameters:{url:'pages/LoginPage',offerUiafPaste:false}};
  for(const foregroundFirst of [true,false]){
    const {ability}=fixture(),win=windowStage(),opened=[];
    let top='Index',notices=0;
    const gate=deferred();
    const ui=win.window.getUIContext();
    ui.getRouter=()=>({getState:()=>({name:top}),pushUrl:async options=>{opened.push(options);await gate.promise;}});
    win.window.getUIContext=()=>ui;
    ability.context.eventHub.on('hutao.achievement.offerPaste',()=>notices++);
    ability.onCreate(want,{});
    if(foregroundFirst)ability.onForeground();
    ability.onWindowStageCreate(win.stage);await flush();assert.equal(opened.length,0);
    win.stage.loaded({code:0});await flush();
    if(!foregroundFirst){assert.equal(opened.length,0);ability.onForeground();}
    assert.deepEqual(JSON.parse(JSON.stringify(opened)),[
      {url:'pages/AchievementPage',params:{offerUiafPaste:true},recoverable:false}
    ]);
    ability.onNewWant(want,{});ability.onForeground();assert.equal(opened.length,1);
    gate.resolve();await flush();top='AchievementPage';
    ability.onNewWant(want,{});assert.equal(notices,1);assert.equal(opened.length,1);
    ability.onBackground();
    ability.onNewWant(want,{});assert.equal(notices,1);
    ability.onForeground();assert.equal(notices,2);
    ability.onWindowStageWillDestroy(win.stage);ability.onDestroy();
    assert.equal(ability.pendingAchievementPaste,false);
  }
});

test('unknown actions, extra data and other paths do not open an import or forward an external address',async()=>{
  const {ability}=fixture(),win=windowStage();
  const action='ohos.want.action.viewData',uri='hutao://achievement/import';
  let opened=0;
  const ui=win.window.getUIContext();
  ui.getRouter=()=>({getState:()=>({name:'Index'}),pushUrl:async()=>{opened++;}});
  win.window.getUIContext=()=>ui;
  ability.onCreate({action:'ohos.want.action.home'},{});
  ability.onWindowStageCreate(win.stage);await flush();win.stage.loaded({code:0});await flush();ability.onForeground();
  for(const bad of [undefined,'',uri+'/',uri+'?id=1',uri+'#data','hutao://achievement/export',
    'hutao://other/import','other://achievement/import','hutao://achievement:80/import','hutao://achievement/%69mport']){
    ability.onNewWant({action,uri:bad},{});
  }
  ability.onNewWant({action:'ohos.want.action.home',uri},{});
  await flush();assert.equal(opened,0);
  ability.onNewWant({action,uri},{});await flush();assert.equal(opened,1);
  ability.onForeground();assert.equal(opened,1);
  ability.onWindowStageWillDestroy(win.stage);ability.onDestroy();
});

const cardWant = { parameters: { params: '{"targetPage":"dailyNote"}', 'ohos.extra.param.key.form_identity': 'test-form' } };
const noteRoute = { url: 'pages/DailyNotePage', recoverable: false };

function routedWindow() {
  const win=windowStage(),ui=win.window.getUIContext();
  const nav={ top:'Index', opened:[], notices:[], gate:undefined };
  ui.getRouter=()=>({
    getState:()=>({name:nav.top}),
    pushUrl:async options=>{
      nav.opened.push(JSON.parse(JSON.stringify(options)));
      if(nav.gate)await nav.gate.promise;
      nav.top=options.url.split('/').at(-1);
    },
  });
  ui.getPromptAction=()=>({showToast:options=>nav.notices.push(options.message)});
  win.window.getUIContext=()=>ui;
  return {...win,nav};
}

test('a desktop note waits for the foreground and the loaded window, coalescing pending and top-page taps',async()=>{
  for(const foregroundFirst of [false,true]){
    const {ability}=fixture(),win=routedWindow(),{nav}=win;
    nav.gate=deferred();
    ability.onCreate(cardWant,{});
    if(foregroundFirst)ability.onForeground();
    ability.onWindowStageCreate(win.stage);await flush();
    assert.equal(nav.opened.length,0);
    win.stage.loaded({code:0});await flush();
    if(!foregroundFirst){assert.equal(nav.opened.length,0);ability.onForeground();}
    assert.deepEqual(nav.opened,[noteRoute]);
    ability.onNewWant(cardWant,{});ability.onForeground();assert.equal(nav.opened.length,1);
    nav.gate.resolve();await flush();
    for(const top of ['DailyNotePage','pages/DailyNotePage']){
      nav.top=top;ability.onNewWant(cardWant,{});await flush();
    }
    assert.equal(nav.opened.length,1);
    nav.top='CharacterPage';
    ability.onBackground();ability.onNewWant(cardWant,{});ability.onNewWant(cardWant,{});
    assert.equal(nav.opened.length,1);
    ability.onForeground();await flush();assert.deepEqual(nav.opened,[noteRoute,noteRoute]);
    nav.top='SettingPage';
    ability.onNewWant({parameters:{params:'  { "targetPage" : "dailyNote" }\n'}},{});await flush();
    assert.deepEqual(nav.opened,[noteRoute,noteRoute,noteRoute]);
    ability.onWindowStageWillDestroy(win.stage);ability.onDestroy();
    assert.equal(ability.pendingCardPage,'');
  }
});

test('decoration cards can only open the fixed gallery and cannot pass a form or role selector',async()=>{
  const {ability}=fixture(),win=routedWindow(),{nav}=win;
  const want={parameters:{params:JSON.stringify({targetPage:'desktopGallery'})}};
  ability.onCreate(want,{});ability.onWindowStageCreate(win.stage);await flush();
  win.stage.loaded({code:0});ability.onForeground();await flush();
  const destination={url:'pages/DesktopGalleryPage',recoverable:false};
  assert.deepEqual(nav.opened,[destination]);
  ability.onNewWant(want,{});await flush();
  nav.top='Index';
  for(const param of [{targetPage:'desktopGallery',id:'sample'}, {targetPage:'pages/DesktopGalleryPage'},
    {targetPage:'desktopGallery',uid:'demo'}]){
    ability.onNewWant({parameters:{params:JSON.stringify(param)}},{});
  }
  await flush();assert.deepEqual(nav.opened,[destination]);
  ability.onNewWant(cardWant,{});await flush();assert.deepEqual(nav.opened,[destination,noteRoute]);
  ability.onWindowStageWillDestroy(win.stage);ability.onDestroy();
});

test('a widget cannot select an arbitrary route, carry a business parameter or combine navigation with a URI',async()=>{
  const {ability}=fixture(),win=routedWindow(),{nav}=win;
  ability.onCreate(cardWant,{});
  ability.onNewWant({parameters:{params:'{}'}},{});
  ability.onWindowStageCreate(win.stage);await flush();win.stage.loaded({code:0});await flush();ability.onForeground();
  const invalid=[undefined,null,{},['dailyNote'],{targetPage:'dailyNote'},42,'','{','null','[]',
    '{"targetPage":"DailyNote"}','{"targetPage":"pages/DailyNotePage"}','{"targetPage":"pages/LoginPage"}',
    '{"targetPage":"dailyNote","uid":"100000001"}','{"targetPage":"dailyNote","params":{}}',
    '{"targetPage":"ignored","targetPage":"dailyNote"}','{"targetPage":"dailyNote","offerUiafPaste":true}',
    '{"targetPage":"dailyNote"}suffix',' '.repeat(256)+cardWant.parameters.params];
  for(const params of invalid)ability.onNewWant({parameters:{params}},{});
  for(const want of [{}, {parameters:{targetPage:'dailyNote'}}, {parameters:{...cardWant.parameters,uid:'100000001'}},
    {parameters:{...cardWant.parameters,url:'pages/LoginPage'}},{...cardWant,uri:'hutao://unknown'},
    {...cardWant,uri:'hutao://achievement/import'},{...cardWant,action:'ohos.want.action.viewData'},
    {...cardWant,action:'ohos.want.action.home'},{...cardWant,type:'text/plain'}])ability.onNewWant(want,{});
  await flush();assert.deepEqual(nav.opened,[]);
  ability.onBackground();ability.onNewWant(cardWant,{});ability.onBackground();ability.onForeground();
  assert.equal(nav.opened.length,0,'a superseded or backgrounded intent is not replayed');
  ability.onWindowStageWillDestroy(win.stage);ability.onDestroy();
});

test('the fixed achievement and note destinations use the latest waiting intent and serialize pushes',async()=>{
  const {ability}=fixture(),win=routedWindow(),{nav}=win;
  const paste={...cardWant,action:'ohos.want.action.viewData',uri:'hutao://achievement/import'};
  const offer={url:'pages/AchievementPage',params:{offerUiafPaste:true},recoverable:false};
  ability.onCreate(cardWant,{});ability.onNewWant(paste,{});
  nav.gate=deferred();
  ability.onWindowStageCreate(win.stage);await flush();win.stage.loaded({code:0});await flush();ability.onForeground();
  assert.deepEqual(nav.opened,[offer],'the existing URI decision is independent of unrelated parameters');
  ability.onNewWant(cardWant,{});ability.onNewWant(cardWant,{});
  assert.equal(nav.opened.length,1);
  nav.gate.resolve();await flush();assert.deepEqual(nav.opened,[offer,noteRoute]);
  nav.top='Index';nav.gate=deferred();
  ability.onNewWant(cardWant,{});ability.onNewWant(paste,{});
  assert.equal(nav.opened.length,3);
  nav.gate.resolve();await flush();assert.deepEqual(nav.opened,[offer,noteRoute,noteRoute,offer]);
  ability.onWindowStageWillDestroy(win.stage);ability.onDestroy();
});

test('a replaced stage cannot drain pending work, unlock a new window or report a stale route error',async()=>{
  const {ability}=fixture(),old=routedWindow(),fresh=routedWindow();
  old.nav.gate=deferred();
  ability.onCreate(cardWant,{});ability.onForeground();ability.onWindowStageCreate(old.stage);await flush();
  old.stage.loaded({code:0});await flush();assert.equal(old.nav.opened.length,1);
  ability.onNewWant({action:'ohos.want.action.viewData',uri:'hutao://achievement/import'},{});
  ability.onWindowStageWillDestroy(old.stage);old.destroy();ability.onWindowStageDestroy();
  ability.onWindowStageCreate(fresh.stage);await flush();fresh.stage.loaded({code:0});await flush();
  assert.equal(fresh.nav.opened.length,0);
  fresh.nav.gate=deferred();ability.onNewWant(cardWant,{});
  old.nav.gate.reject(Error('old window'));await flush();
  assert.deepEqual(old.nav.notices,[]);assert.deepEqual(fresh.nav.notices,[]);
  ability.onNewWant(cardWant,{});assert.equal(fresh.nav.opened.length,1);
  fresh.nav.gate.resolve();await flush();
  fresh.nav.top='Index';fresh.nav.gate=deferred();
  ability.onNewWant(cardWant,{});fresh.nav.gate.reject(Error('unavailable'));await flush();
  assert.deepEqual(fresh.nav.notices,['app.string.ui_open_failed']);
  fresh.nav.gate=undefined;ability.onNewWant(cardWant,{});await flush();
  assert.deepEqual(fresh.nav.opened,[noteRoute,noteRoute,noteRoute]);
  ability.onWindowStageWillDestroy(fresh.stage);ability.onDestroy();
});
