const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8').replaceAll('\r\n', '\n');
const shell = read('pages/Index');
const notes = read('pages/DailyNotePage');
const key = { KEYCODE_F: 2022, KEYCODE_R: 2034, KEYCODE_F5: 2094, KEYCODE_F6: 2095, KEYCODE_ESCAPE: 2070 };
function method(source, name) {
  const start = source.indexOf('  private ' + name + '(');
  const end = source.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 4);
}
const source = read('common/DesktopNavigation') + '\nexport class Index {\n' +
  shell.match(/private static readonly WIDE_VP: number = \d+;/)[0] + '\n' +
  ['updateShellWidth', 'onPaneKey', 'onHomeKey'].map(name => method(shell, name)).join('\n') +
  '\n}\nexport class DailyNotePage {\n' + notes.match(/private static readonly BAR_REFRESH: number = \d+;/)[0] +
  '\n' + method(notes, 'onNoteKey') + '\n}';
const compiled = ts.transpileModule(source, { compilerOptions: {
  target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS,
}, reportDiagnostics: true });
assert.equal(compiled.diagnostics.length, 0);
const result = {};
vm.runInNewContext(compiled.outputText, { exports: result, KeyType: { Down: 0 },
  require: name => { assert.equal(name, '@kit.InputKit'); return { KeyCode: key }; } });
const { DesktopNavigation: nav, Index, DailyNotePage } = result;
function event(keyCode, modifiers = [], extra = {}) {
  let stops = 0;
  return { type: 0, keyCode, metaKey: 0, getModifierKeyState: flags => flags.every(flag => modifiers.includes(flag)),
    stopPropagation: () => { stops++; }, stopped: () => stops, ...extra };
}

test('sidebar direction links follow the actual rendered order including the fixed footer and leave Tab native', () => {
  const side = shell.slice(shell.indexOf('  sideNav() {'), shell.indexOf('  navItemHome('));
  const order = [...side.matchAll(/this\.navItem(?:Home)?\((\d+)|SidebarAccountSwitcher\(/g)]
    .map(match => match[1] === undefined ? 12 : Number(match[1]));
  assert.equal(order.length, 17);
  assert.equal(new Set(order.map(nav.id)).size, order.length);
  for (const [i, index] of order.entries()) {
    const expected = {};
    if (i > 0) expected.up = nav.id(order[i - 1]);
    if (i + 1 < order.length) expected.down = nav.id(order[i + 1]);
    assert.deepEqual({ ...nav.movement(index) }, expected);
  }
  assert.deepEqual({ ...nav.movement(18) }, {});
  for (const hidden of [15, 18, -1, 100]) assert.equal(nav.id(hidden), nav.id(0));
  const button = shell.slice(shell.indexOf('  navItem(index:'), shell.indexOf('  private static isEmoji('));
  assert.match(button, /Button\(\{.*ButtonType\.Normal/);
  assert.match(button, /\.id\(DesktopNavigation.id\(index\)\)\s*\.nextFocus\(DesktopNavigation.movement\(index\)\)/);
  assert.match(button, /\.accessibilityText\(label\)\.accessibilitySelected\(this.currentIndex === index\)/);
  assert.equal((button.match(/this\.switchTo\(index\)/g) || []).length, 1);
  assert.doesNotMatch(button, /onKeyEvent|keyboardShortcut/);
  assert.match(read('components/SidebarAccountSwitcher'), /\.id\(DesktopNavigation.id\(12\)\)\.nextFocus\(DesktopNavigation.movement\(12\)\)/);
});

test('switching focus only consumes F6 in the wide shell, without navigating or fighting an overlay', () => {
  const targets = [];
  const page = Object.assign(new Index(), { isWide: true, currentIndex: 17,
    getUIContext: () => ({ getFocusController: () => ({ requestFocus: id => targets.push(id) }) }) });
  for (const content of [false, true]) {
    const e = event(key.KEYCODE_F6);
    page.onPaneKey(e, content); assert.equal(e.stopped(), 1);
  }
  assert.deepEqual(targets, [nav.CONTENT, nav.id(17)]);
  page.currentIndex = 0; page.showHomeCodes = true;
  page.onPaneKey(event(key.KEYCODE_F6), true);
  const escape = event(key.KEYCODE_ESCAPE);
  page.onPaneKey(escape, true);
  assert.equal(escape.stopped(), 1); assert.equal(page.showHomeCodes, false);
  page.isWide = false; page.onPaneKey(event(key.KEYCODE_F6), true);
  page.isWide = true; page.getUIContext = () => { throw Error('destroyed'); };
  const late = event(key.KEYCODE_F6); page.onPaneKey(late, false);
  assert.equal(late.stopped(), 0); assert.equal(targets.length, 2);
});

test('only unmodified F5 or Ctrl+R keydown refresh visible, idle pages', () => {
  let loads = 0;
  const page = Object.assign(new Index(), { isWide: true, currentIndex: 0, phoneTab: 0, reloadHome: () => loads++ });
  const note = Object.assign(new DailyNotePage(), { active: true, isLoggedIn: true, currentUid: '100000001',
    vm: { loaded: true }, onBarAction: slot => { assert.equal(slot, DailyNotePage.BAR_REFRESH); loads++; } });
  for (const e of [
    event(key.KEYCODE_R), event(key.KEYCODE_R, ['Ctrl', 'Shift']), event(key.KEYCODE_F5, ['Alt']),
    event(key.KEYCODE_F5, ['Ctrl']), event(key.KEYCODE_F5, [], { metaKey: 1 }),
    event(key.KEYCODE_F5, [], { getModifierKeyState: undefined }), event(key.KEYCODE_F5, [], { type: 1 }),
    event(key.KEYCODE_F5, [], { getModifierKeyState() { throw Error('unsupported'); } }), event(0),
  ]) {
    page.onPaneKey(e, true); note.onNoteKey(e);
    assert.equal(e.stopped(), 0); assert.equal(loads, 0);
  }
  const f5 = () => event(key.KEYCODE_F5);
  for (const flag of ['homeReloading', 'homeSigning', 'showHomeCodes']) {
    page[flag] = true; page.onHomeKey(f5()); page[flag] = false;
  }
  page.currentIndex = 3; page.onHomeKey(f5());
  page.currentIndex = 0; page.onPaneKey(f5(), false);
  page.isWide = false; page.phoneTab = 3; page.onHomeKey(f5());
  for (const changes of [{ active: false }, { currentUid: '' }, { isLoggedIn: false }, { showNoteSettings: true },
    { showCardBackground: true }, { showUidSettings: true }, { vm: { loaded: false } },
    { vm: { loaded: true, trackedBusy: true } }, { vm: { loaded: true, isRefreshing: true } }]) {
    Object.assign(new DailyNotePage(), note, changes).onNoteKey(f5());
  }
  assert.equal(loads, 0);
  page.phoneTab = 0;
  for (const e of [f5(), event(key.KEYCODE_R, ['Ctrl'])]) {
    page.onHomeKey(e); note.onNoteKey(e); assert.equal(e.stopped(), 2);
  }
  assert.equal(loads, 4);
  assert.match(shell, /DailyNotePage\(\{ active: this\.isWide \? this\.currentIndex === 3 : this\.phoneTab === 2/);
  assert.match(notes, /\.onKeyEvent\(\(event: KeyEvent\): void => this\.onNoteKey\(event\)\)/);
});

test('manual expansion survives a resize within compact width and a transient zero width', () => {
  const syncs = [];
  const page = Object.assign(new Index(), { isWide: false, sidebarFold: false, shellWidth: 0,
    syncPhoneTabForCurrentPage() { syncs.push(this.isWide); } });
  for (const w of [0, NaN, -1, 719, 720]) page.updateShellWidth(w);
  assert.equal(page.sidebarFold, true);
  page.sidebarFold = false;
  for (const w of [720, 800, 0, 839.9, 840]) page.updateShellWidth(w);
  assert.equal(page.sidebarFold, false);
  page.updateShellWidth(839); assert.equal(page.sidebarFold, true);
  page.sidebarFold = false; page.updateShellWidth(719); page.updateShellWidth(1200);
  assert.equal(page.sidebarFold, false); assert.deepEqual(syncs, [true, false, true]);
  assert.equal((shell.match(/this\.updateShellWidth\(Number\(area.width\)\)/g) || []).length, 2);
});
test('Ctrl+F reaches only the selected visible embedded catalog from either pane',()=>{
  const page=Object.assign(new Index(),{isWide:true,homeRouteVisible:true,wikiFindRequests:[0,0,0]});
  for(const index of [9,10,11]){
    page.currentIndex=index;
    for(const content of [false,true]){
      const e=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(e,content);
      assert.equal(e.stopped(),1);assert.equal(page.currentIndex,index);
    }
  }
  assert.deepEqual(Array.from(page.wikiFindRequests),[2,2,2]);
  for(const e of [event(key.KEYCODE_F),event(key.KEYCODE_F,['Alt','Ctrl']),event(key.KEYCODE_F,['Ctrl','Shift']),
    event(key.KEYCODE_F,['Ctrl'],{type:1}),event(key.KEYCODE_F,['Ctrl'],{metaKey:1})]){
    page.onPaneKey(e,true);assert.equal(e.stopped(),0);
  }
  for(const [index,visible,wide]of [[1,true,true],[0,true,true],[9,false,true],[10,true,false]]){
    page.currentIndex=index;page.homeRouteVisible=visible;page.isWide=wide;
    const e=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(e,false);assert.equal(e.stopped(),0);
  }
  assert.deepEqual(Array.from(page.wikiFindRequests),[2,2,2]);
  for(const [index,name] of ['Avatar','Weapon','Monster'].entries()){
    assert.ok(shell.includes('Wiki'+name+'Page({ embedMode: true, findRequest: this.wikiFindRequests['+index+'] })'));
  }
});
test('Ctrl+F targets the current achievements pane and leaves other tabs and modified chords untouched',()=>{
  const page=Object.assign(new Index(),{isWide:true,homeRouteVisible:true,currentIndex:2,achievementFindRequest:0,wikiFindRequests:[0,0,0]});
  for(const content of [true,false]){
    const e=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(e,content);assert.equal(e.stopped(),1);
    const chord=event(key.KEYCODE_F,['Ctrl','Shift']);page.onPaneKey(chord,content);assert.equal(chord.stopped(),0);
  }
  for(const [visible,wide]of [[false,true],[true,false]]){
    page.homeRouteVisible=visible;page.isWide=wide;
    const e=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(e,false);assert.equal(e.stopped(),0);
  }
  assert.equal(page.achievementFindRequest,2);
  assert.deepEqual(page.wikiFindRequests,[0,0,0]);
  assert.ok(shell.includes('AchievementPage({ embedMode: true, findRequest: this.achievementFindRequest })'));
});
test('Ctrl+F is scoped to the mounted backpack tab and never triggers another page search',()=>{
  const page=Object.assign(new Index(),{isWide:true,homeRouteVisible:true,currentIndex:17,
    backpackFindRequest:0,achievementFindRequest:0,wikiFindRequests:[0,0,0]});
  for(const pane of [false,true]){
    const press=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(press,pane);
    assert.equal(press.stopped(),1);
    const chord=event(key.KEYCODE_F,['Ctrl','Alt']);page.onPaneKey(chord,pane);assert.equal(chord.stopped(),0);
  }
  page.homeRouteVisible=false;
  const hidden=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(hidden,false);assert.equal(hidden.stopped(),0);
  assert.equal(page.backpackFindRequest,2);assert.equal(page.achievementFindRequest,0);
  assert.deepEqual(page.wikiFindRequests,[0,0,0]);
  assert.ok(shell.includes('BackpackPage({ embedMode: true, findRequest: this.backpackFindRequest })'));
});
test('the wide outer Stack handles focus left there after touch navigation',()=>{
  const body=shell.slice(shell.indexOf('  wideShell() {'),shell.indexOf('  shellBackdrop() {'));
  assert.equal((body.match(/this\.onPaneKey\(event, false\)/g)||[]).length,1);
  assert.ok(body.lastIndexOf('this.onPaneKey(event, false)')>body.indexOf('this.updateShellWidth'));
  assert.equal((shell.match(/this\.onPaneKey\(event, false\)/g)||[]).length,1);
});
