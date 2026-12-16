// In-memory preference and form boundaries. No device, account, or network is involved.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const { resources } = require('./helpers/daily-note-labels.cjs');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
const plain = value => JSON.parse(JSON.stringify(value));
const turn = () => new Promise(resolve => setImmediate(resolve));
const defer = () => {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
};
const artDefaults = { artVisibility: 68, blurRadius: 0, artScale: 100 };
const defaults = { primary: 'expedition', secondary: 'coin', showNickname: true, showExtras: true, ...artDefaults };
const custom = { primary: 'weekly', secondary: 'transformer', showNickname: false, showExtras: false, ...artDefaults };
const metrics = ['expedition', 'coin', 'weekly', 'transformer', 'none'];

function fixture() {
  const state = { store: new Map(), disk: new Map(), gates: [], writes: [], flushes: 0, calls: [],
    pictures: 0, selected: '', selectedReads: 0, images: [], backgroundCalls: [], published: true, locale: 'zh_Hans' };
  const store = {
    hasSync: key => state.store.has(key),
    getSync: (key, fallback) => state.store.has(key) ? state.store.get(key) : fallback,
    getAllSync: () => Object.fromEntries(state.store),
    putSync(key, value) { state.writes.push([key, value]); state.store.set(key, value); },
    deleteSync(key) { state.store.delete(key); },
    async flush() {
      state.flushes++;
      const gate = state.gates.shift();
      if (gate) await gate.promise;
      state.disk = new Map(state.store);
    }
  };
  const notes = {
    async setCardOptions(options) {
      state.calls.push(plain(options));
      if (state.saveGate) await state.saveGate.promise;
      await load('service/DailyCardOptionsService').DailyCardOptionsService.save(options);
      return state.published;
    },
    async setCardBackground(picture) {
      state.backgroundCalls.push(picture);
      state.selected = picture;
      return state.published;
    }
  };
  const modules = {
    'common/Logger': { Logger: { warn() {} } },
    'model/CharacterArchive': {}, 'model/UIIFCodec': {}, 'model/BackpackData': {},
    'service/DailyNoteService': { DailyNoteService: { getInstance: () => notes } },
    'service/DailyCardBackgroundService': { DailyCardBackgroundService: {
      async choices() {
        state.pictures++;
        if (state.pictureGate) await state.pictureGate.promise;
        return [{ avatarId: 10000046, name: '胡桃', picture: 'sample', search: '胡桃 hutao 10000046' }];
      },
      current: async () => { state.selectedReads++; return state.selected; }
    } },
    '@kit.AbilityKit': {}, '@kit.FormKit': {}, '@kit.ArkData': {},
  };
  const load = name => {
    if (modules[name]) return modules[name];
    let source = read(name);
    if (name === 'components/DailyCardBackgroundPicker' || name === 'components/DailyCardContentSettings') {
      source = source.slice(0, source.indexOf('  @Builder')).replace('@Component\nexport struct', 'export class') + '}';
    }
    const out = ts.transpileModule(source, { reportDiagnostics: true, compilerOptions: {
      target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, experimentalDecorators: true
    } });
    assert.equal(out.diagnostics.length, 0, name);
    const exports = modules[name] = {};
    vm.runInNewContext(out.outputText, { exports,
      require: key => load(key.startsWith('.') ? path.posix.join(path.posix.dirname(name), key) : key),
      Error, Observed: target => target, State() {}, Prop() {}, ObjectLink() {}, StorageProp: () => () => {}, Watch: () => () => {},
      $rawfile: path => { state.images.push(path); return { path }; },
      $r: key => resources(state.locale)(key)
    }, { filename: name + '.ets' });
    return exports;
  };
  const prefs = load('data/prefs/PreferencesStore').PreferencesStore;
  prefs.prefs = store;
  return { state, store, prefs, key: prefs.KEY_DAILY_CARD_OPTIONS, load,
    ...load('service/DailyCardOptionsService'), ...load('viewmodel/DailyCardOptionsViewModel') };
}

test('cold, malformed and unsupported preferences are read safely without creating records', async () => {
  const { state, store, prefs, key, DailyCardOptionsService: service } = fixture();
  prefs.prefs = undefined;
  assert.deepEqual(plain(service.current()), defaults);
  await assert.rejects(service.save(custom));
  prefs.prefs = store;
  for (const raw of [undefined, false, 7, 'null', '[]', '{}', '{', 'x'.repeat(1025)]) {
    state.store.set(key, raw);
    assert.deepEqual(plain(service.current()), defaults);
  }
  state.store.set(key, JSON.stringify({ primary: 'unknown', secondary: 'weekly', showNickname: false, showExtras: 'false' }));
  assert.deepEqual(plain(service.current()), { ...defaults, secondary: 'weekly', showNickname: false });
  state.store.set(key, JSON.stringify({ ...custom, secondary: 'weekly' }));
  assert.deepEqual(plain(service.current()), { ...custom, secondary: 'none' });
  for (const malformed of [null, {}, { ...custom, primary: 'prototype' }, { ...custom, secondary: 'weekly' },
    { ...custom, showExtras: 0 }, { ...custom, showNickname: 'false' }]) {
    await assert.rejects(service.save(malformed));
  }
  assert.equal(state.writes.length, 0);
});

test('one seven-field device-local key survives portable restores and excludes incidental identifiers', async () => {
  const { state, prefs, key, load, DailyCardOptionsService: service } = fixture();
  const validator = load('model/BackupSnapshot').BackupSnapshotValidator;
  assert.equal(validator.portableKey(key), false);
  const input = { ...custom, uid: '100000001', formId: 'other', nickname: 'private' };
  const saving = service.save(input);input.primary = 'none';await saving;
  assert.equal(state.writes.length, 1);
  assert.equal(state.disk.size, 1);
  assert.deepEqual(JSON.parse(state.disk.get(key)), custom);
  const returned = service.current();returned.showNickname = true;
  assert.deepEqual(plain(service.current()), custom);
  assert.deepEqual(plain(prefs.exportPortable()), {});
  await prefs.replacePortable({ 'theme.mode': 'dark' });
  assert.deepEqual(plain(service.current()), custom);
  assert.deepEqual(plain(prefs.exportPortable()), { 'theme.mode': 'dark' });
  await service.save({ ...custom, primary: 'none', secondary: 'none' });
  assert.equal(service.current().secondary, 'none');
});

test('the existing v1 key keeps old choices and bounds finite numbers without coercing corrupt fields', async () => {
  const { state, key, DailyCardOptionsService: service } = fixture();
  const legacy = { primary: 'weekly', secondary: 'transformer', showNickname: false, showExtras: false };
  state.store.set(key, JSON.stringify(legacy));
  assert.deepEqual(plain(service.current()), custom);
  assert.equal(state.writes.length, 0);
  for (const invalid of [null, '12', true, [], {}]) {
    state.store.set(key, JSON.stringify({ ...legacy, artVisibility: invalid, blurRadius: invalid, artScale: invalid }));
    assert.deepEqual(plain(service.current()), custom);
  }
  for (const [values, expected] of [
    [[-5, -1, 75], [0, 0, 100]], [[105, 80, 200], [100, 24, 160]], [[60.3, 5.8, 118.5], [60, 6, 119]]
  ]) {
    const [artVisibility, blurRadius, artScale] = values;
    state.store.set(key, JSON.stringify({ ...legacy, artVisibility, blurRadius, artScale }));
    const result = service.current();
    assert.deepEqual([result.artVisibility, result.blurRadius, result.artScale], expected);
    assert.equal(result.showNickname, false);
  }
  await service.save(legacy);
  assert.deepEqual(JSON.parse(state.disk.get(key)), custom);
  await service.save({ ...legacy, artVisibility: Infinity, blurRadius: NaN, artScale: -Infinity });
  assert.deepEqual(JSON.parse(state.disk.get(key)), custom);
});

test('sliding only updates the draft and cached preview, with bounded opacity and independent defaults', async () => {
  const { state, load, key, DailyCardOptionsViewModel: Model, DailyCardArtControl: Control } = fixture();
  const Controls = load('components/DailyCardContentSettings').DailyCardContentSettings;
  const panel = new Controls(), model = panel.vm = new Model();
  model.activate();panel.aboutToAppear();
  assert.equal(state.images.length, 0, 'the content tab does not load a picture');
  panel.artwork = true;panel.aboutToAppear();
  assert.deepEqual(state.images, ['icons/NameCardPic/UI_NameCardPic_Hutao_P.png']);
  assert.ok(fs.existsSync(path.resolve(root, '../resources/rawfile', state.images[0])));
  const image = panel.artSource;
  for (const [amount, opacity] of [[0, 1], [68, 0.32], [100, 0]]) {
    model.adjust(Control.Visibility, amount);
    assert.ok(Math.abs(model.overlayOpacity() - opacity) < 1e-9);
  }
  for (let step = 0; step <= 160; step++) {
    model.adjust(Control.Visibility, step);model.adjust(Control.Blur, step);model.adjust(Control.Scale, step);
    panel.syncPicture();
  }
  assert.equal(panel.artSource, image);assert.equal(state.images.length, 1);
  assert.equal(panel.artNumber(Control.Visibility), '100%');assert.equal(panel.artNumber(Control.Blur), '24');
  assert.equal(panel.artNumber(Control.Scale), '160%');
  model.adjust(Control.Visibility, NaN);model.adjust(Control.Blur, Infinity);model.adjust(45, 9);
  assert.deepEqual(plain(model.draft), { ...defaults, artVisibility: 100, blurRadius: 24, artScale: 160 });
  model.choose(true, 'weekly');model.toggle(true, false);model.defaults(true);
  assert.deepEqual(plain(model.draft), { ...defaults, primary: 'weekly', showNickname: false });
  model.adjust(Control.Scale, 123.6);model.defaults(false);
  assert.deepEqual(plain(model.draft), { ...defaults, artScale: 124 });
  assert.equal(state.images.length, 1);assert.equal(state.writes.length, 0);assert.equal(state.calls.length, 0);
  await model.save();await model.save();
  assert.equal(state.calls.length, 1);assert.equal(state.flushes, 1);
  assert.deepEqual(JSON.parse(state.disk.get(key)), { ...defaults, artScale: 124 });
  model.dispose();model.activate();assert.equal(model.draft.artScale, 124);
  model.defaults(true);assert.equal(model.draft.artScale, 100);assert.equal(state.flushes, 1);
  panel.picture = '../untrusted';panel.syncPicture();assert.equal(state.images.length, 1);
  panel.picture = 'UI_NameCardPic_Fixture_P';panel.syncPicture();panel.syncPicture();
  assert.equal(state.images.length, 2);assert.equal(state.images[1], 'icons/NameCardPic/UI_NameCardPic_Fixture_P.png');
});

test('background preview retains the chosen image across searches and locale reloads, and gallery navigation carries no payload', async () => {
  const { state, load } = fixture();
  const Picker = load('components/DailyCardBackgroundPicker').DailyCardBackgroundPicker;
  const picker = new Picker(), links = [];
  picker.getUIContext = () => ({ getRouter: () => ({ pushUrl: async request => { links.push(plain(request)); } }) });
  state.selected = 'UI_NameCardPic_Fixture_P';
  picker.aboutToAppear();picker.changeTab(true);await turn();
  assert.equal(picker.vm.pictureReady, true);assert.equal(picker.vm.selected, state.selected);
  picker.vm.query = 'no match';picker.updateList();assert.equal(picker.count, 0);
  picker.localeVersion++;await picker.reload();picker.changeTab(false);picker.changeTab(true);await turn();
  assert.equal(state.selectedReads, 1);assert.equal(picker.vm.selected, state.selected);
  assert.equal(state.calls.length + state.writes.length + state.backgroundCalls.length, 0);
  await picker.chooseBackground('');assert.equal(picker.vm.selected, '');
  assert.deepEqual(state.backgroundCalls, ['']);
  picker.changeTab(false);await Promise.all([picker.openGallery(), picker.openGallery()]);
  assert.deepEqual(links, [{ url: 'pages/DesktopGalleryPage' }]);
  picker.aboutToDisappear();await picker.openGallery();assert.equal(links.length, 1);
});

test('queued writes hide provisional state and restore either the prior value or an absent key on failure', async () => {
  const { state, key, DailyCardOptionsService: service } = fixture();
  const first = defer(), second = defer();
  state.gates.push(first, undefined, second);
  const pending = service.save(custom);
  const latest = service.save({ ...custom, secondary: 'none' });
  assert.equal(state.writes.length, 1);
  assert.deepEqual(plain(service.current()), defaults);
  first.reject(Error('disk full'));await assert.rejects(pending);await turn();
  assert.equal(state.disk.has(key), false);
  assert.deepEqual(plain(service.current()), defaults);
  second.resolve();await latest;
  const saved = { ...custom, secondary: 'none' };
  assert.deepEqual(plain(service.current()), saved);
  const failed = defer();state.gates.push(failed);
  const write = service.save(defaults);assert.deepEqual(plain(service.current()), saved);
  failed.reject(Error('disk full'));await assert.rejects(write);
  assert.deepEqual(JSON.parse(state.disk.get(key)), saved);
  const replaced = defer();state.gates.push(replaced);
  const previous = service.save(defaults);state.store.set(key, JSON.stringify(custom));
  replaced.reject(Error('newer owner'));await assert.rejects(previous);
  assert.deepEqual(plain(service.current()), custom);
});

test('choosing either occupied metric swaps slots, while Hide may be selected twice', async () => {
  const { state, DailyCardOptionsViewModel: Model } = fixture();
  const model = new Model();model.activate();
  model.choose(true, 'coin');
  assert.deepEqual(plain(model.draft), { ...defaults, primary: 'coin', secondary: 'expedition' });
  model.choose(false, 'coin');assert.deepEqual(plain(model.draft), defaults);
  for (const first of metrics) {
    for (const second of metrics) {
      model.defaults();model.choose(true, first);
      const prior = model.draft.secondary;
      model.choose(false, second);
      assert.equal(model.metric(false), second);
      assert.equal(model.metric(true), first === second && first !== 'none' ? prior : first);
    }
  }
  model.choose(true, 'invalid');assert.equal(model.metric(true), 'none');
  model.defaults();assert.equal(model.changed(), false);
  await model.save();assert.deepEqual(state.calls, []);assert.equal(state.writes.length, 0);
});

test('one Save publishes once, protects the draft on failure and distinguishes delayed delivery', async () => {
  const { state, DailyCardOptionsViewModel: Model, DailyCardSaveResult: Result, DailyCardOptionsService: service } = fixture();
  const model = new Model();model.activate();
  model.choose(true, 'weekly');model.choose(false, 'transformer');model.toggle(true, false);model.toggle(false, false);
  assert.deepEqual(plain(model.draft), custom);
  const disk = defer();state.gates.push(disk);
  const failed = model.save();model.defaults();await model.save();model.choose(true, 'coin');model.toggle(false, true);
  assert.equal(state.calls.length, 1);assert.equal(model.saving, true);
  disk.reject(Error('failed'));await failed;
  assert.equal(model.result, Result.Failed);assert.equal(model.changed(), true);
  assert.deepEqual(plain(model.draft), custom);assert.deepEqual(plain(service.current()), defaults);
  state.published = false;await model.save();
  assert.equal(model.result, Result.RefreshNeeded);assert.equal(model.changed(), false);
  assert.deepEqual(plain(service.current()), custom);
  state.published = true;model.defaults();await model.save();
  assert.equal(model.result, Result.Updated);assert.deepEqual(plain(service.current()), defaults);
  model.dispose();model.choose(true, 'weekly');await model.save();assert.equal(state.calls.length, 3);
});

test('content opens before backgrounds, retains its draft across tabs and ignores a late callback after dismissal', async () => {
  const { state, load, DailyCardSaveResult: Result } = fixture();
  const Picker = load('components/DailyCardBackgroundPicker').DailyCardBackgroundPicker;
  const picker = new Picker();picker.aboutToAppear();
  assert.equal(picker.backgroundTab, false);assert.equal(state.pictures, 0);
  picker.localeVersion++;await picker.reload();assert.equal(state.pictures, 0);
  picker.options.choose(true, 'weekly');picker.changeTab(true);await turn();
  assert.equal(state.pictures, 1);assert.equal(picker.count, 1);
  await picker.chooseBackground('sample');await picker.chooseBackground('');
  assert.deepEqual(state.backgroundCalls, ['sample', '']);
  picker.changeTab(false);picker.changeTab(true);await turn();
  assert.equal(state.pictures, 1);
  picker.changeTab(false);assert.equal(picker.options.draft.primary, 'weekly');
  state.saveGate = defer();const pending = picker.options.save();picker.changeTab(true);
  assert.equal(picker.backgroundTab, false);
  picker.aboutToDisappear();picker.aboutToAppear();picker.options.choose(true, 'transformer');
  state.saveGate.resolve();await pending;
  assert.equal(picker.options.draft.primary, 'transformer');assert.equal(picker.options.result, Result.Idle);
  assert.equal(picker.options.saving, false);assert.equal(picker.count, 0);
  picker.aboutToDisappear();
});

test('every locale exposes the same options, fixed content, hidden nickname behavior and both system dimensions', () => {
  const { state, load, DailyCardOptionsViewModel: Model, DailyCardSaveResult: Result } = fixture();
  const Controls = load('components/DailyCardContentSettings').DailyCardContentSettings;
  const controls = new Controls();controls.vm = new Model();controls.vm.activate();
  const picker = read('components/DailyCardBackgroundPicker'), content = read('components/DailyCardContentSettings');
  const labels = locale => JSON.parse(fs.readFileSync(path.join(root, '../resources', locale, 'element/widget_options.json'), 'utf8')).string;
  const baseline = labels('base').map(item => item.name).sort();
  for (const locale of ['base','zh_Hans','zh_Hant','en','de','es','fr','id','it','ja','ko','pt','ru','th','tr','vi']) {
    state.locale = locale;
    assert.deepEqual(labels(locale).map(item => item.name).sort(), baseline, locale);
    assert.equal(new Set(metrics.map(metric => controls.metricName(metric))).size, metrics.length);
    for (const status of [Result.Updated, Result.RefreshNeeded, Result.Failed]) {
      controls.vm.result = status;assert.ok(controls.feedback().trim());
    }
    for (const match of (picker + content).matchAll(/\$r\('(app\.string\.[^']+)'\)/g)) {
      assert.ok(resources(locale)(match[1]).trim());
    }
  }
  assert.match(resources('zh_Hans')('app.string.widget_options_scope'), /原粹树脂.*每日委托/);
  assert.match(resources('zh_Hans')('app.string.widget_options_numbered'), /序号/);
  assert.equal(resources('zh_Hans')('app.string.widget_options_no_background'), '恢复默认插画');
  assert.equal(resources('en')('app.string.widget_options_no_background'), 'Restore default artwork');
  assert.match(resources('zh_Hans')('app.string.widget_options_second'), /2×4 单角色/);
  assert.match(resources('zh_Hans')('app.string.widget_options_swap'), /紧凑卡和多角色宽卡只显示第一项/);
  assert.match(resources('en')('app.string.widget_options_second'), /Single-character 2×4 only/);
  assert.match(resources('en')('app.string.widget_options_swap'), /wide widgets with multiple characters show only the first extra/);
  assert.match(picker, /this\.managerButton\(false\)[\s\S]*this\.managerButton\(true\)/);
  assert.match(picker, /List\([\s\S]*LazyForEach/);assert.match(picker, /Scroll\(\)/);
  assert.match(content, /FlexWrap\.Wrap/);assert.match(content, /ControlMaterialModifier/);
  assert.deepEqual([...content.matchAll(/this\.artSlider\(DailyCardArtControl\.(\w+)\)/g)].map(match => match[1]),
    ['Visibility', 'Blur', 'Scale']);
  assert.match(content, /Slider\(\{[^}]*step: 1/);
  const preview = content.slice(content.indexOf('  preview() {'), content.indexOf('  artSlider('));
  assert.match(preview, /Image\(this\.artSource\)[\s\S]*\.scale\([\s\S]*\.blur\(this\.vm\.draft\.blurRadius\)/);
  const overlay = preview.slice(preview.indexOf('app.color.widget_overlay'));
  assert.match(overlay, /opacity\(this\.vm\.overlayOpacity\(\)\)[\s\S]*app\.color\.widget_panel/);
  assert.doesNotMatch(overlay, /\.(?:blur|scale)\(/);
  assert.match(picker, /List\(\{ space: 4 \}\)[\s\S]*artwork: true[\s\S]*this\.controls\(\)/);
  assert.match(read('pages/DailyNotePage'), /\.bindSheet\(\$\$this\.showCardBackground, this\.desktopCardSheet\(\)/);
});
