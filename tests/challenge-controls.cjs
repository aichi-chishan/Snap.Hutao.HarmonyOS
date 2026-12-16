// Run the real menu factories and row binding outside the device. Native popup timing still needs a device.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const base = path.resolve(__dirname, '../entry/src/main');
const source = name => fs.readFileSync(path.join(base, 'ets', name + '.ets'), 'utf8').replaceAll('\r\n', '\n');

function compile(code, mocks = {}) {
  const result = ts.transpileModule(code, {reportDiagnostics:true, compilerOptions:{
    target:ts.ScriptTarget.ES2022, module:ts.ModuleKind.CommonJS, experimentalDecorators:true
  }});
  assert.equal(result.diagnostics.length, 0);
  const exports = {};
  vm.runInNewContext(result.outputText, {exports, ...mocks});
  return exports;
}
const data = compile(source('components/SimpleDataSource'));
const rows = compile(source('components/ChallengePeriodRows'), {require:() => data});
const rail = source('components/ChallengePeriodRail');

function component(name, props, text = rail) {
  const start = text.indexOf('export struct ' + name + ' {');
  const stop = text.indexOf('\n  build()', start);
  assert.ok(start >= 0 && stop > start, name);
  const watched = new Map();
  const types = compile(text.slice(start, stop).replace('export struct ', 'export class ') + '\n}', {
    ...rows, Prop(){}, State(){}, ObjectLink(){}, StorageProp:() => () => {},
    Watch:fn => (_, prop) => { watched.set(prop, fn); },
    Scroller:class { scrollToIndex(){} }, ScrollAlign:{ START:0 }, $r:id => id
  });
  const instance = Object.assign(new types[name](), props);
  instance.aboutToAppear();
  return {instance, update(key, value) {
    if (instance[key] === value) return;
    instance[key] = value;
    if (watched.has(key)) instance[watched.get(key)]();
  }};
}

test('a dismissed toolbar cannot act on a later window, archive, season, tab or refresh', () => {
  const calls = [];
  const {instance:bar, update} = component('ChallengePeriodActions', {
    refreshEnabled:true, detailOpen:true, selectedId:3,
    onRefresh:() => calls.push('refresh'), onInsights:() => calls.push('insights'), onSwitchTab:() => calls.push('tab')
  });
  const useMenu = menu => menu.forEach(item => item.action());
  const current = bar.actions();
  useMenu(current);
  assert.deepEqual(calls.splice(0), ['insights', 'refresh', 'tab']);
  for (const [key, value] of Object.entries({sourceRevision:2, recordVersion:3, selectedId:1, statistics:true,
    routeVisible:false, refreshEnabled:false, detailOpen:false, imported:true, split:true})) {
    const old = bar.actions(), before = bar[key];
    update(key, value);
    useMenu(old);
    if (key === 'imported') assert.equal(bar.actions().length, 1);
    update(key, before);
    useMenu(old);
    assert.deepEqual(calls, [], key);
  }
  const old = bar.actions();
  bar.aboutToDisappear(); useMenu(old);
  bar.aboutToAppear(); useMenu(old);
  bar.actions()[1].action();
  assert.deepEqual(calls, ['refresh']);
});

test('archive choices, exit and retry expire on hide, source replacement, refresh and detach', () => {
  const calls = [], options = {revision:1, rows:[{uid:'demo',count:4}], select:item => item};
  const {instance:picker, update} = component('ChallengeArchivePicker', {options,
    onSelect:entry => calls.push(entry.uid)}, source('components/ChallengeArchivePicker'));
  function actions() {
    const old = picker.menu()[0].action, retry = picker.action(() => calls.push('retry'));
    return () => { old(); retry(); };
  }
  let stale = actions();
  update('routeVisible', false); stale(); update('routeVisible', true); stale();
  stale = actions(); update('selectedUid', 'other'); update('selectedUid', ''); stale();
  stale = actions(); update('sourceRevision', 5); stale();
  stale = actions(); options.revision++; stale();
  assert.deepEqual(calls, []);
  const latest = actions(); latest(); picker.aboutToDisappear(); latest();
  assert.deepEqual(calls, ['demo', 'retry']);
});

test('a queued period tap has to belong to the same bound item, even when the ID is reused', () => {
  const cell = rail.split('struct ChallengePeriodCell {')[1].split('build() {')[1].split('@Component')[0];
  assert.match(cell, /visibility\(this\.period\.summary\.length > 0 \? Visibility\.Visible : Visibility\.None\)/);
  assert.match(cell, /visibility\(this\.dateRange\.length > 0 \? Visibility\.Visible : Visibility\.None\)/);
  const picks = [], first = { scheduleId:3, name:'same', summary:'1' };
  const {instance:list, update} = component('ChallengePeriodRail', {
    periods:[first], selectedId:3, onSelect:id => picks.push(id)
  });
  const choosePeriod = period => {
    const original = list.sourceRevision;
    return () => list.rows.onChoose?.(period, original);
  };
  const old = choosePeriod(first), key = list.rows.key(first);
  old(); update('routeVisible', false); old(); update('routeVisible', true);
  const changed = {...first,summary:'2'};
  update('periods', [changed]); old();
  const previous = choosePeriod(changed);
  previous(); update('sourceRevision', 1); previous();
  update('periods', [{...first}]); old();
  assert.notEqual(list.rows.key(first), key);
  const latest=choosePeriod(list.rows.getData(0));
  latest();list.aboutToDisappear();latest();
  assert.equal(list.rows.onChoose,undefined);
  assert.deepEqual(picks, [3,3,3]);
});

test('identical floor numbers in a replacement record or archived UID do not revive the earlier button', () => {
  const code = source('pages/SpiralAbyssPage');
  const body = code.slice(code.indexOf('  private floorAction('), code.indexOf('  @Builder\n  floorTabs()'));
  const {Page} = compile('export class Page {\n' + body + '\n}');
  const selected = [];
  const viewModel = () => ({recordVersion:1,loading:false,selectFloor:value => selected.push(value)});
  const page = Object.assign(new Page(), {attached:true,routeVisible:true,vm:viewModel(),sourceRevision:2,pendingPeriodId:0});
  const choose = page.floorAction(12);
  choose();
  page.pendingPeriodId=1; choose(); page.pendingPeriodId=0;
  page.vm.loading=true; choose(); page.vm.loading=false;
  page.routeVisible=false; choose(); page.routeVisible=true;
  page.vm.recordVersion++; choose();
  const old = page.floorAction(12);
  page.vm=viewModel(); page.sourceRevision++; choose(); old();
  page.floorAction(11)();
  page.attached=false; page.floorAction(10)();
  assert.deepEqual(selected,[12,11]);
  assert.match(code, /onClick\(this\.floorAction\(floor\.index\)\)/);
});

test('all three responsive period pages pass ownership and localized labels to shared controls', () => {
  for (const name of ['SpiralAbyssPage','RoleCombatPage','HardChallengePage']) {
    const page = source('pages/' + name);
    for (const child of ['ChallengePeriodRail','ChallengeArchivePicker','ChallengePeriodActions']) {
      const binding = page.split(child + '({')[1].split('})')[0];
      assert.match(binding, /sourceRevision: this\.sourceRevision/);
      assert.match(binding, /routeVisible: this\.routeVisible/);
    }
    assert.match(page, /private changeSource\([\s\S]+?this\.sourceRevision\+\+/);
    assert.match(page, /recordVersion: this\.vm\.recordVersion, selectedId: this\.shownPeriodId\(\)/);
    assert.match(page, /accessibilityText\(\$r\('app\.string\.challenge_back_to_seasons'\)\)/);
  }
  assert.match(rail, /accessibilityText\(\$r\('app\.string\.challenge_actions'\)\)/);
  for (const locale of ['zh_Hans','en']) {
    const labels = JSON.parse(fs.readFileSync(path.join(base,'resources',locale,'element/challenge_details.json'))).string;
    for (const id of ['challenge_actions','challenge_back_to_seasons']) {
      const text = labels.find(item => item.name === id).value;
      assert.ok(text.length > 1);
      assert.equal(/\p{Script=Han}/u.test(text), locale === 'zh_Hans');
    }
  }
});
