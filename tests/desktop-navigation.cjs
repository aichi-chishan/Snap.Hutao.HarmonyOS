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
  const start = ['  private ','  private async ','  private static ','  '].map(prefix=>source.indexOf(prefix + name + '('))
    .find(position=>position>=0)??-1;
  const end = source.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 4);
}
const source = read('common/DesktopNavigation') + '\nexport class Index {\n' +
  shell.match(/private static readonly WIDE_VP: number = \d+;/)[0] + '\n' +
  shell.match(/private phoneGeneration: number = \d+;/)[0] + '\n' +
  ['phoneTabToIndex','indexToPhoneTab','compactPage','syncPhoneTabForCurrentPage','phoneSelection','acceptPhoneTab','switchPhoneTab','returnFromEmbeddedPage',
    'openPage','onBackPress','updateShellWidth','onPaneKey','onHomeKey'].map(name => method(shell, name)).join('\n') +
  '\n}\nexport class DailyNotePage {\n' + notes.match(/private static readonly BAR_REFRESH: number = \d+;/)[0] +
  '\n' + method(notes, 'onNoteKey') + '\n}';
const compiled = ts.transpileModule(source, { compilerOptions: {
  target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS,
}, reportDiagnostics: true });
assert.equal(compiled.diagnostics.length, 0);
const result = {};
vm.runInNewContext(compiled.outputText, { exports: result, KeyType: { Down: 0 },
  UiSurface:{dialogMaterial:()=>undefined},$r:name=>name,
  require: name => { assert.equal(name, '@kit.InputKit'); return { KeyCode: key }; } });
const { DesktopNavigation: nav, EmbeddedBack, Index, DailyNotePage } = result;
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
  const note = Object.assign(new DailyNotePage(), { active: true, pageVisible: true, foreground: true, isLoggedIn: true, currentUid: '100000001',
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
    { foreground: false }, { pageVisible: false }, { showAttendance: true },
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
  assert.equal((shell.match(/this\.updateShellWidth\(Number\(area.width\)\)/g) || []).length, 1);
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
  for(const [index,visible,wide]of [[1,true,true],[0,true,true],[9,false,true],[10,false,false],[3,true,false]]){
    page.currentIndex=index;page.homeRouteVisible=visible;page.isWide=wide;
    const e=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(e,false);assert.equal(e.stopped(),0);
  }
  assert.deepEqual(Array.from(page.wikiFindRequests),[2,2,2]);
  for(const [index,name] of ['Avatar','Weapon','Monster'].entries()){
    assert.ok(shell.includes('Wiki'+name+'Page({ embedMode: true, embeddedBack: this.embeddedBack, findRequest: this.wikiFindRequests['+index+'] })'));
  }
});
test('Ctrl+F targets the current achievements pane and leaves other tabs and modified chords untouched',()=>{
  const page=Object.assign(new Index(),{isWide:true,homeRouteVisible:true,currentIndex:2,achievementFindRequest:0,wikiFindRequests:[0,0,0]});
  for(const content of [true,false]){
    const e=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(e,content);assert.equal(e.stopped(),1);
    const chord=event(key.KEYCODE_F,['Ctrl','Shift']);page.onPaneKey(chord,content);assert.equal(chord.stopped(),0);
  }
  for(const wide of [true,false]){
    page.homeRouteVisible=false;page.isWide=wide;
    const e=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(e,false);assert.equal(e.stopped(),0);
  }
  assert.equal(page.achievementFindRequest,2);
  page.homeRouteVisible=true;
  const retained=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(retained,false);
  assert.equal(retained.stopped(),1,'the still-mounted compact page owns its search field');
  assert.equal(page.achievementFindRequest,3);
  page.currentIndex=1;
  const ordinary=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(ordinary,true);
  assert.equal(ordinary.stopped(),0);assert.equal(page.achievementFindRequest,3);
  assert.deepEqual(page.wikiFindRequests,[0,0,0]);
  assert.ok(shell.includes('AchievementPage({ embedMode: true, embeddedBack: this.embeddedBack, findRequest: this.achievementFindRequest })'));
});
test('Ctrl+F routes from either pane only to the current character or cultivation search', () => {
  const owner = Object.assign(new Index(), { isWide: true, homeRouteVisible: true, characterFindRequest: 0,
    cultivationFindRequest: 0, achievementFindRequest: 0, backpackFindRequest: 0 });
  for (const index of [4, 5]) {
    owner.currentIndex = index;
    for (const wide of [true, false]) {
      owner.isWide = wide;
      for (const pane of [true, false]) {
        const press = event(key.KEYCODE_F, ['Ctrl']); owner.onPaneKey(press, pane); assert.equal(press.stopped(), 1);
        const other = event(key.KEYCODE_F, ['Ctrl', 'Shift']); owner.onPaneKey(other, pane); assert.equal(other.stopped(), 0);
      }
    }
    owner.homeRouteVisible = false;
    const hidden = event(key.KEYCODE_F, ['Ctrl']); owner.onPaneKey(hidden, true); assert.equal(hidden.stopped(), 0);
    owner.homeRouteVisible = true;
  }
  assert.deepEqual([owner.characterFindRequest, owner.cultivationFindRequest, owner.achievementFindRequest, owner.backpackFindRequest],
    [4, 4, 0, 0]);
  for (const name of ['character', 'cultivation']) assert.ok(shell.includes('findRequest: this.' + name + 'FindRequest'));
});

test('cultivation search cycles between mounted fields and keeps input composition, filters and selection independent', () => {
  const source = read('pages/CultivationPage');
  const text = 'export class Page {\n' + ['canFind', 'requestFind', 'onPlanKey', 'changeSearch', 'escapeSearch']
    .map(name => method(source, name)).join('\n') + '\n}';
  const built = ts.transpileModule(text, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
    reportDiagnostics: true });
  assert.equal(built.diagnostics.length, 0);
  const exports = {}; vm.runInNewContext(built.outputText, { exports, DesktopNavigation: nav, CultivationFilterToken: { LIMIT: 5 } });
  const focuses = [], queries = [];
  let pending;
  const page = Object.assign(new exports.Page(), { attached: true, foreground: true, routeVisible: true, composingSearch: false,
    planFieldFocused: false, planTokens: [], planSearch: 'old', targetQuery: '', selectedOnly: true,
    vm: { planEntries: [1], selectedCount: 3, loading: false },
    findFocus: { request(cb) { pending = cb; }, cancel() { pending = undefined; } },
    getUIContext: () => ({ getFocusController: () => ({ requestFocus: name => focuses.push(name) }) }),
    refreshTargetRows() { queries.push(this.targetQuery); } });
  const find = () => { page.onPlanKey(event(key.KEYCODE_F, ['Ctrl'])); pending?.(); pending = undefined; };
  find(); page.planFieldFocused = true; find();
  page.planFieldFocused = false; page.planTokens = [1, 2, 3, 4, 5]; find();
  page.planTokens = [1]; page.vm.planEntries = []; find();
  assert.deepEqual(focuses, ['cultivation-plan', 'cultivation-candidates', 'cultivation-candidates', 'cultivation-candidates']);
  page.changeSearch(false, 'shen', { value: 'shen' }); find();
  assert.equal(page.escapeSearch(false, event(key.KEYCODE_ESCAPE)), false);
  assert.equal(page.targetQuery, ''); assert.deepEqual(queries, []);
  page.changeSearch(false, '神里'); assert.equal(page.escapeSearch(false, event(key.KEYCODE_ESCAPE)), true);
  assert.deepEqual(queries, ['神里', '']); assert.equal(page.planSearch, 'old');
  assert.equal(page.escapeSearch(true, event(key.KEYCODE_ESCAPE)), true);
  assert.equal(page.planSearch, ''); assert.equal(page.planTokens.length, 1);
  assert.equal(page.selectedOnly, true); assert.equal(page.vm.selectedCount, 3);
  for (const modal of ['showInventory', 'showCreateProject', 'showDraft']) {
    page.requestFind(); page[modal] = true; pending(); pending = undefined; find(); page[modal] = false;
  }
  assert.equal(focuses.length, 4);
  assert.ok(source.includes(".id('cultivation-plan')") && source.includes(".id('cultivation-candidates')"));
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
  assert.ok(shell.includes('BackpackPage({ embedMode: true, routeVisible: this.homeRouteVisible, findRequest: this.backpackFindRequest })'));
});
test('unmapped sidebar destinations retain one subtree across the 720 vp boundary, including the launch context',()=>{
  for(const index of [2,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18]){
    const page=Object.assign(new Index(),{shellWidth:960,isWide:true,currentIndex:index,phoneTab:1,
      launchNoteUid:index===14?'fixture':'',homeRouteVisible:true,embeddedBack:new EmbeddedBack()});
    for(const width of [719,0,320,719.9,720,1280,720,718,720]){
      page.updateShellWidth(width);
      assert.equal(page.isWide||page.compactPage(),true,index+' at '+width);
      assert.equal(page.currentIndex,index);assert.equal(page.phoneTab,1);
      assert.equal(page.launchNoteUid,index===14?'fixture':'');
      page.acceptPhoneTab(0);assert.equal(page.currentIndex,index,'old tab change ignored');
    }
  }
  assert.match(shell,/if \(this\.isWide \|\| this\.compactPage\(\)\) \{\s*this\.wideShell\(\)/);
  assert.match(shell,/if \(this\.isWide\) \{ this\.sideNav\(\) \}[\s\S]*?this\.wideContent\(\)/);
  assert.match(shell,/HdsTabs\(\{ controller: this\.controller, index: this\.phoneTab \}\)/);
  assert.match(shell,/\.padding\(\{ bottom: this\.isWide \? 0 : this\.bottomAvoidVp \}\)/);
});
test('mapped tabs supply their initial index before mount and stale events never switch desktop content',()=>{
  for(const [index,tab]of [[0,0],[1,1],[3,2]]){
    const page=Object.assign(new Index(),{currentIndex:index,isWide:true,phoneTab:3,shellWidth:900,launchNoteUid:'stale'});
    page.updateShellWidth(600);assert.equal(page.phoneTab,tab);assert.equal(page.compactPage(),false);
    assert.equal(page.launchNoteUid,'');
    page.acceptPhoneTab(3);assert.equal(page.currentIndex,index);
    for(const invalid of [-1,4,0.2,NaN])page.acceptPhoneTab(invalid);
    assert.equal(page.phoneTab,3);page.acceptPhoneTab(2);assert.equal(page.currentIndex,3);
    page.updateShellWidth(900);page.acceptPhoneTab(1);assert.equal(page.currentIndex,3);
  }
});
test('phone selection reflects the new tab at transition start and ignores the old shell after resizing twice',()=>{
  const page=Object.assign(new Index(),{currentIndex:0,isWide:false,phoneTab:0,shellWidth:410,homeRouteVisible:true});
  const first=page.phoneSelection();
  for(const [tab,canonical] of [[2,3],[3,3],[0,0],[3,0],[1,1],[2,3]]) {
    first(tab);
    assert.equal(page.phoneTab,tab);
    assert.equal(page.currentIndex,canonical);
  }
  page.updateShellWidth(650);
  first(1);assert.equal(page.phoneTab,1,'resizing inside one layout keeps its listener');
  page.updateShellWidth(920);
  first(2);assert.equal(page.currentIndex,1);
  page.updateShellWidth(414);
  const next=page.phoneSelection();
  next(2);first(0);first(3);
  assert.equal(page.currentIndex,3);assert.equal(page.phoneTab,2);
  page.homeRouteVisible=false;
  next(0);assert.equal(page.phoneTab,2);
  page.homeRouteVisible=true;
  next(3);assert.equal(page.phoneTab,3);assert.equal(page.currentIndex,3);
  const phone=shell.slice(shell.indexOf('  phoneShell() {'),shell.indexOf('  wideShell() {'));
  assert.match(phone,/\.onSelected\(this\.phoneSelection\(\)\)/);
  assert.doesNotMatch(phone,/\.onChange\(|\.scrollable\(false\)/);
  const tab=shell.slice(shell.indexOf('  bottomTab(index:'),shell.indexOf('  dashboardCard('));
  for(const attr of ['backgroundColor','fontColor','fontWeight','accessibilitySelected']) {
    assert.ok(tab.includes('.'+attr+'(this.phoneTab === index'),attr);
  }
  assert.doesNotMatch(tab,/this\.currentIndex/);
});
test('programmatic tab selection commits its target once, even when the controller echoes the change',()=>{
  const page=Object.assign(new Index(),{currentIndex:0,isWide:false,phoneTab:0,homeRouteVisible:true});
  const selected=page.phoneSelection();
  const changes=[];
  let reloads=0;
  page.controller={changeIndex(tab){changes.push(tab);selected(tab);}};
  page.reloadHome=()=>{reloads++;};
  page.switchPhoneTab(1,'first');
  assert.equal(page.requestedArchiveUid,'first');
  page.switchPhoneTab(1,'second');
  for (const invalid of [4,-1,.5,NaN]) page.switchPhoneTab(invalid);
  assert.equal(page.requestedArchiveUid,'second');
  assert.deepEqual(changes,[1]);
  page.switchPhoneTab(2);
  assert.equal(page.requestedArchiveUid,'');assert.equal(page.currentIndex,3);
  page.switchPhoneTab(0);
  assert.deepEqual(changes,[1,2,0]);assert.equal(reloads,1);
});
test('the visible wish tab hands Back to its own narrow banner history without leaving the tab',()=>{
  for(const [index,isWide] of [[1,false],[1,true],[18,true]]){
    const back=new EmbeddedBack();
    const page=Object.assign(new Index(),{currentIndex:index,isWide,phoneTab:1,homeRouteVisible:true,embeddedBack:back});
    let seen=0,other=0;
    back.attach(index===1?18:1,()=>{other++;return true;});
    back.attach(index,()=>++seen===1);
    page.homeRouteVisible=false;assert.equal(page.onBackPress(),false);assert.equal(seen,0);
    page.homeRouteVisible=true;assert.equal(page.onBackPress(),true);
    assert.equal(page.currentIndex,index);assert.equal(page.phoneTab,1);assert.equal(page.onBackPress(),false);
    assert.equal(seen,2);assert.equal(other,0);
  }
  assert.match(shell,/GachaLogPage\(\{ requestedArchiveUid: this\.requestedArchiveUid, embeddedBack: this\.embeddedBack/);
  assert.match(shell,/WishHistoryPage\(\{ embedMode: true, embeddedBack: this\.embeddedBack, routeVisible: this\.homeRouteVisible/);
});
test('compact Back first closes a child detail and then goes home, with callback ownership across remounts',()=>{
  const back=new EmbeddedBack();let old=0,fresh=0,other=0,home=0;
  const page=Object.assign(new Index(),{currentIndex:9,isWide:false,phoneTab:2,homeRouteVisible:true,embeddedBack:back,
    wikiFindRequests:[0,0,0],switchTo(index){assert.equal(index,0);home++;this.currentIndex=index;}});
  const oldDetach=back.attach(9,()=>{old++;return true;});
  back.attach(10,()=>{other++;return true;});
  const release=back.attach(9,()=>++fresh===1);oldDetach();
  const find=event(key.KEYCODE_F,['Ctrl']);page.onPaneKey(find,false);
  assert.equal(find.stopped(),1);assert.deepEqual(Array.from(page.wikiFindRequests),[1,0,0]);
  const pane=event(key.KEYCODE_F6);page.onPaneKey(pane,true);assert.equal(pane.stopped(),0);
  assert.equal(page.onBackPress(),true);assert.equal(home,0);assert.equal(page.currentIndex,9);
  assert.equal(page.onBackPress(),true);assert.equal(home,1);assert.equal(page.phoneTab,0);
  assert.equal(page.onBackPress(),false);assert.equal(old+other,0);assert.equal(fresh,2);
  release();assert.equal(back.consume(9),false);back.clear();assert.equal(back.consume(10),false);
  for(const [name,index]of [['Achievement',2],['Character',4],['SpiralAbyss',6],['RoleCombat',7],['HardChallenge',8],
    ['WikiAvatar',9],['WikiWeapon',10],['WikiMonster',11]]){
    const pageSource=read('pages/'+name+'Page');
    assert.ok(pageSource.includes('this.embeddedBack?.attach('+index+', (): boolean => this.onBackPress())'),name);
    assert.ok(pageSource.includes('this.releaseEmbeddedBack = undefined;'));
    assert.ok(shell.includes(name+'Page({ embedMode: true, embeddedBack: this.embeddedBack'));
  }
});
test('the persistent outer Stack handles touch focus, wallpaper continuity and width changes',()=>{
  const body=shell.slice(shell.indexOf('  build() {'),shell.indexOf('  phoneShell() {'));
  assert.equal((shell.match(/WallpaperLayer\(/g)||[]).length,1);
  assert.ok(body.indexOf('WallpaperLayer(')>=0&&body.indexOf('WallpaperLayer(')<body.indexOf('if (this.isWide'));
  assert.ok(body.indexOf('this.updateShellWidth')>body.indexOf('this.phoneShell()'));
  assert.doesNotMatch(body,/\.padding\(/);
  assert.equal((body.match(/this\.onPaneKey\(event, false\)/g)||[]).length,1);
  assert.ok(body.lastIndexOf('this.onPaneKey(event, false)')>body.indexOf('this.updateShellWidth'));
  assert.equal((shell.match(/this\.onPaneKey\(event, false\)/g)||[]).length,1);
});

test('shell routing belongs to the invoking window and releases double-click protection after a failure',async()=>{
  const visits=[],errors=[];
  const windowPage=(owner,action)=>Object.assign(new Index(),{
    homeRouteVisible:true,openingRoute:false,getUIContext:()=>({
      getRouter:()=>({pushUrl:async route=>{visits.push([owner,route.url,route.params?.id]);await action();}}),
      getPromptAction:()=>({showToast:notice=>errors.push([owner,notice.message])})
    })
  });
  let resume;
  const wait=new Promise(resolve=>{resume=resolve;});
  const a=windowPage(1,()=>wait),b=windowPage(2,()=>{throw Error('window unavailable');});
  const first=a.openPage('pages/AnnouncementDetailPage',{id:42});
  await a.openPage('pages/UserPage');await b.openPage('pages/HelpPage');
  assert.deepEqual(visits,[[1,'pages/AnnouncementDetailPage',42],[2,'pages/HelpPage',undefined]]);
  assert.deepEqual(errors,[[2,'app.string.ui_open_failed']]);assert.equal(b.openingRoute,false);
  b.homeRouteVisible=false;await b.openPage('pages/LoginPage');assert.equal(visits.length,2);
  resume();await first;assert.equal(a.openingRoute,false);
  await a.openPage('pages/UserPage');assert.equal(visits.length,3);
});
