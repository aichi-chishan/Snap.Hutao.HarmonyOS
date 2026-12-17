// Execute page-owned view/dispatch handlers. Native layout is checked by the shared HAP/device pass.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const source = fs.readFileSync('entry/src/main/ets/pages/CharacterPage.ets', 'utf8').replace(/\r\n/g, '\n');

function method(name) {
  const start = source.search(new RegExp('  private (?:async )?' + name + '\\('));
  assert(start >= 0, name);
  let depth = 0;
  for (let i = source.indexOf('{', start); i < source.length; i++) {
    if (source[i] === '{') depth++;
    else if (source[i] === '}' && --depth === 0) return source.slice(start, i + 1);
  }
  throw Error('Unclosed handler: ' + name);
}

// Run the page's actual MenuItem enablement and click callbacks without the native Menu container.
function menuMethod(name) {
  const start = source.indexOf('  ' + name + '(');
  const menu = source.indexOf('    Menu() {', start);
  const end = source.indexOf('\n    }', menu);
  assert.ok(start >= 0 && menu > start && end > menu, name);
  return source.slice(start, menu) + source.slice(menu + '    Menu() {'.length, end) + '\n  }';
}

function buttonMethod(name) {
  const start = source.indexOf('  ' + name + '() {');
  const end = source.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + '\n  }'.length);
}
function propertyLabelMethods() {
  const start = source.indexOf('  static relicPropLabel(');
  const end = source.indexOf('  @Builder', start);
  assert.ok(start >= 0 && end > start);
  return '\n' + method('propertyText') + '\n' + source.slice(start, end);
}
function rosterRuntime(state) {
  const source = ['components/SimpleDataSource', 'components/WikiCatalogPosition', 'common/DesktopNavigation'].map(name =>
    fs.readFileSync('entry/src/main/ets/' + name + '.ets', 'utf8')).join('\n');
  const output = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022,
  }, reportDiagnostics: true });
  assert.equal(output.diagnostics.length, 0);
  const exports = {};
  vm.runInNewContext(output.outputText, { exports, ScrollAlign: { CENTER: 'center' },
    Scroller: class { scrollToIndex(index) { state.positions.push([this, index]); } },
    setTimeout: callback => { state.pending.push(callback); return state.pending.length; },
    clearTimeout: () => {}, KeyType: { Down: 0 },
    require: id => {
      if (id === '@kit.InputKit') return { KeyCode: { KEYCODE_F: 2022 } };
      assert.equal(id, '@kit.ArkUI'); return { FrameCallback: class {} };
    } });
  return exports;
}

function harness() {
  const calls = [], preferences = new Map();
  const state = { frames: [], positions: [], pending: [], focus: [], networkGate: undefined, clipboard: [], exportLabels: [], messages: [], menu: new Map() };
  function control(label) {
    const item = {
      available: true,
      enabled(value) { this.available = value; return this; },
      onClick(action) { this.action = action; return this; },
      attributeModifier() { return this; }, fontSize() { return this; }, height() { return this; },
    };
    state.menu.set(label, item);
    return item;
  }
  class CharacterModel {
    constructor() { this.items = []; this.detailMap = new Map(); this.selectedId = 0; this.scoreLoads = 0; }
    activate(onUpdated) { this.onUpdated = onUpdated; }
    dispose() { this.onUpdated = undefined; }
    async load() {
      this.selectedId = this.selectedId || this.items[0]?.id || 0;
      this.onUpdated?.();
      if (state.networkGate) {
        await state.networkGate.promise;
        this.items = this.items.map(item => ({ ...item, level: 90 }));
        this.onUpdated?.();
      }
    }
    filteredItems(tokens, sort) {
      const visible = this.items.filter(item => !tokens.length || tokens.some(token => item.name.includes(token.value)));
      return sort === 1 ? visible.sort((left, right) => right.level - left.level) : visible;
    }
    async select(uid, id) { calls.push(['select', uid, id]); this.selectedId = id; }
    detailOfSelected() { return this.items.find(item => item.id === this.selectedId); }
    beginTextExport(current) {
      const archive = this.archiveId, roster = this.items, snapshot = this.detailMap;
      return {
        current: () => current() && this.archiveId === archive && this.items === roster && this.detailMap === snapshot,
        async text(details, label) {
          if (state.exportGate) await state.exportGate.promise;
          return details.map(detail => {
            state.exportLabels.push([label('2', false), label('2', true)]);
            return detail.name;
          }).join('\n\n');
        },
      };
    }
    loadScoreOptions() { this.scoreLoads++; return true; }
    scoreWeights() { return undefined; }
  }
  class DraftModel {
    busy = false;
    cancel() {}
    characters(uid, items, weaponOnly) { calls.push(['single', uid, items, weaponOnly]); return Promise.resolve(); }
    characterAndWeapon(uid, item) { calls.push(['combined', uid, item]); return Promise.resolve(); }
    batchCharacters(uid, items) { calls.push(['batch', uid, items]); return Promise.resolve(); }
    archived(uid, items, details, target, batch) { calls.push(['archive', uid, items, details, target, batch]); return Promise.resolve(); }
  }
  const roster = rosterRuntime(state);
  const dependencies = {
    SimpleDataSource: roster,
    DesktopNavigation: roster,
    WikiCatalogPosition: roster,
    CharacterViewModel: { CharacterViewModel: CharacterModel, CharacterSortKind: { Default: 0, Level: 1 } },
    CharacterRelicViewModel: { CharacterRelicViewModel: class {
      show(items, revision) { calls.push(['relics', items, revision]); }
      release() { state.relicReleases = (state.relicReleases || 0) + 1; }
    } },
    CharacterConstellationViewModel: {
      CharacterConstellationViewModel: class {
        invalidate() { this.detached = true; }
        releaseRows() { state.constellations = undefined; }
        rows(_detail, _metadata, _revision, _locale, owner) {
          state.constellationOwner = owner;
          return state.constellations || [];
        }
      },
      CharacterNameCardConstellation: class {},
    },
    CharacterExportService: { CharacterExportLabels: class {} },
    '@kit.BasicServicesKit': { pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain', createData: (_type, text) => text,
      getSystemPasteboard: () => ({ setData: async text => { state.clipboard.push(text); } }) } },
    CultivationDraftViewModel: { CultivationDraftViewModel: DraftModel },
    BackpackScore: { BackpackScoreEdit: class {} },
    PreferencesStore: { PreferencesStore: { setNumber: (key, value) => preferences.set(key, value),
      getNumber: (key, fallback) => preferences.get(key) ?? fallback } },
    Logger: { Logger: { info() {}, warn() {} } },
    RiskUiHelper: { RiskUiHelper: { hasPendingChallenge: () => false } },
    WikiMetaService: { WikiMetaService: { avatarOf: () => undefined, ensureIconMaps: async () => {} } },
    LocalizedGameDataService: { LocalizedGameDataService: { names: async () => new Map() } },
    SkillLevelService: { SkillLevelService: {} },
    UiSurface: { UiSurface: { dialogMaterial: () => undefined }, AppButtonModifier: class {} },
  };
  const text = source.slice(0, source.indexOf('  @Builder'))
    .replace(/@Component\s*export struct CharacterPage/, 'export class CharacterPage') +
    ['addCurrentToPlan', 'openCharacterDraft', 'addCurrentWithWeapon', 'openBatchCharacterDraft',
      'exportDetailText', 'exportAllText', 'exportLabels', 'copyCharacters'].map(method).join('\n') + propertyLabelMethods() +
    ['exportMenu', 'cultivationMenu', 'rosterActions'].map(menuMethod).join('\n') +
    buttonMethod('planSelectionActions') + '\n}';
  const output = ts.transpileModule(text, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true
  }, reportDiagnostics: true });
  assert.equal(output.diagnostics.filter(entry => entry.category === ts.DiagnosticCategory.Error).length, 0);
  const module = { exports: {} };
  const decorator = () => () => {};
  vm.runInNewContext(`(function(require,module,exports){${output.outputText}\n})`, {
    State() {}, Prop() {}, StorageProp: decorator, StorageLink: decorator, Watch: decorator,
    Scroller: class { scrollEdge() {} }, Edge: { Top: 0 },
    $r: key => key, ButtonType: { Normal: 0 },
    MenuItem: ({ content }) => control(content), Button: label => control(label),
  })(id => {
    const key = id.slice(id.lastIndexOf('/') + 1);
    if (dependencies[key]) return dependencies[key];
    throw Error('Unexpected runtime dependency: ' + id);
  }, module, module.exports);
  const page = new module.exports.CharacterPage();
  page.getUIContext = () => ({ getHostContext: () => undefined, postFrameCallback: frame => state.frames.push(frame),
    getFocusController: () => ({ requestFocus: id => state.focus.push(id) }) });
  page.attached = true; page.currentUid = '100000001';
  page.toast = message => state.messages.push(message);
  page.vm.items = [{ id: 10000021, name: 'Alpha', level: 60, reliquaries: [] },
    { id: 10000046, name: 'Beta', level: 80, reliquaries: [] }];
  return { page, calls, preferences, state };
}
const flush = async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); };
function deferred() { let resolve; const promise = new Promise(yes => { resolve = yes; }); return { promise, resolve }; }

test('equal-level replacements refresh the visible roster, context-menu weapon, source UID and selection markers',()=>{
  const {page}=harness();
  const row={...page.vm.items[0],fetter:8,rarity:5,icon:'icon-a',element:'Cryo',
    weapon:{id:11501,level:70,type:1,rarity:5,affixLevel:2}};
  const key=page.rosterKey(row);
  for(const changes of [{name:'renamed'},{icon:'other'},{element:'Pyro'},{weapon:{...row.weapon,id:11502}},
    {weapon:{...row.weapon,level:80}},{weapon:{...row.weapon,affixLevel:4}}]){
    assert.notEqual(page.rosterKey({...row,...changes}),key);
  }
  page.selectingForPlan=true;assert.notEqual(page.rosterKey(row),key);page.selectingForPlan=false;
  page.vm.archiveId=10;assert.notEqual(page.rosterKey(row),key);
  const archived=page.rosterKey(row);page.vm.archiveId=11;assert.notEqual(page.rosterKey(row),archived);
  assert.match(source,/this\.detailRevision\+\+/);assert.doesNotMatch(source,/JSON\.stringify\(relic\.subProperties\)/);
});

test('Ctrl+F reveals the compact roster without changing the selected character or stealing focus from a sheet', () => {
  const { page, state } = harness();
  const run = () => { for (const callback of state.pending.splice(0)) callback(); };
  let handled = 0;
  const event = { keyCode: 2022, type: 0, metaKey: 0,
    getModifierKeyState: flags => flags.includes('Ctrl'), stopPropagation: () => handled++ };
  page.showMobileDetail = true; page.selectedId = 10000046;
  page.onCharacterKey(event); run(); assert.equal(handled, 0);
  page.vm.archiveId = 4; page.onCharacterKey(event);
  assert.equal(handled, 1); assert.equal(page.showMobileDetail, false);
  run(); assert.deepEqual(state.focus, [page.filterId]); assert.equal(page.selectedId, 10000046);
  page.embedMode = true; page.onCharacterKey(event); run(); assert.equal(handled, 1);
  for (const field of ['showSkillSheet','showArchives','showScoreSheet','showPlanSheet']) {
    page.requestFind(); page[field] = true; run(); page.requestFind(); run(); page[field] = false;
  }
  page.requestFind(); page.aboutToDisappear(); run(); assert.equal(state.focus.length, 1);
  assert.equal(source.match(/CharacterFilterBox\(\{ tokens: this\.charTokens, inputId: this\.filterId/g).length, 2);
});

test('virtual roster shares rows across views, restores selection and discards replaced callbacks', async () => {
  const { page, state, calls } = harness();
  const a = page.vm.items[0], b = page.vm.items[1];
  let changes = 0;
  page.rosterSource.registerDataChangeListener({ onDataReloaded: () => changes++ });
  page.onCharacterUpdated(); page.onCharacterUpdated();
  assert.equal(changes, 1, 'unchanged detail notifications must not reload the roster');
  assert.equal(page.rosterCount, 2);
  assert.equal(page.rosterSource.getData(1), b);
  page.selectedId = b.id; page.rosterVisible(false, true);
  page.selectView(true); page.rosterVisible(true, true);
  for (const frame of state.frames.splice(0)) frame.onIdle(1);
  assert.deepEqual(state.positions, [[page.rosterPosition.grid, 1]]);
  page.measureRoster(310); assert.equal(page.rosterColumns, '1fr 1fr');
  page.measureRoster(320); assert.equal(page.rosterColumns, '1fr 1fr 1fr');
  page.measureRoster(610); page.measureRoster(0); assert.equal(page.rosterColumns, '1fr 1fr 1fr 1fr');
  assert.equal(state.frames.length, 1, 'several measurements queue only one reveal');
  page.rosterActions(a);
  const oldAction = state.menu.get('app.string.ui_character_add_both_to_plan');
  page.vm.items = [{ ...b, level: 85 }, { ...a, level: 70 }];
  page.vm.selectedId = b.id; page.onCharacterUpdated();
  assert.equal(page.rosterSource.getData(0).level, 85);
  const count = calls.length;
  oldAction.action(); page.activateRosterItem(a);
  assert.equal(calls.length, count); assert.equal(page.showPlanSheet, false);
  page.charTokens = [{ value: 'Alpha' }]; page.keepFilteredSelection();
  assert.equal(page.rosterCount, 1); assert.equal(page.rosterSource.getData(0).id, a.id);
  page.aboutToDisappear();
  for (const frame of state.frames.splice(0)) frame.onIdle(1);
  assert.equal(state.positions.length, 1, 'detached grid cannot scroll');
  const roster = source.slice(source.indexOf('  characterRow('), source.indexOf('  propertiesPanel('));
  assert.equal(roster.match(/LazyForEach\(this\.rosterSource/g).length, 2);
  assert.equal(roster.match(/previewOnly: true, remoteFallback: true, passive: true/g).length, 2);
  assert.doesNotMatch(roster, /ForEach\(this\.filteredItems/);
});

test('selection and multi-select update only changed roster keys, including filtered and immutable snapshots',()=>{
  const {page}=harness();
  const [a,b]=page.vm.items;
  const rows=Object.freeze([...page.vm.items,...Array.from({length:120},(_,i)=>({id:10000100+i}))]);
  const changed=[];let reloads=0;
  page.rosterSource.registerDataChangeListener({
    onDataReloaded:()=>reloads++,onDataChange:index=>changed.push(index)
  });
  page.selectedId=a.id;page.publishRoster(rows);
  page.selectedId=b.id;page.refreshRosterMarks();page.refreshRosterMarks();
  assert.deepEqual(changed.splice(0),[0,1]);assert.equal(reloads,1);
  page.selectingForPlan=true;page.refreshRosterMarks();assert.equal(reloads,2);
  page.planSelectedIds=[b.id,rows[70].id];page.refreshRosterMarks();
  assert.deepEqual(changed.splice(0),[1,70]);
  page.planSelectedIds=[rows[70].id,a.id];page.refreshRosterMarks();
  assert.deepEqual(changed.splice(0),[0,1]);assert.equal(reloads,2);
  page.publishRoster([b]);page.planSelectedIds=[];page.refreshRosterMarks();
  assert.deepEqual(changed,[],'hidden selections have no visible position to invalidate');
  page.selectedId=a.id;page.refreshRosterMarks();assert.deepEqual(changed.splice(0),[0]);
  page.selectingForPlan=false;page.refreshRosterMarks();assert.equal(reloads,4);
  page.aboutToDisappear();page.selectedId=b.id;page.refreshRosterMarks();
  assert.deepEqual(changed,[]);assert.equal(reloads,4);
});

test('late detail maps update only changed grid positions and toggling layout does not request a detail',()=>{
  const {page,calls}=harness();
  const [alpha,beta]=page.vm.items;
  for (const item of page.vm.items) item.weapon={id:11501,level:80,affixLevel:1};
  let projections=0;
  page.vm.gridSummary=item=>{projections++;return {key:page.vm.detailMap.get(item.id)?.key || 'pending'};};
  const changed=[];
  let reloads=0;
  page.rosterSource.registerDataChangeListener({
    onDataReloaded(){reloads++;},onDataChange(index){changed.push(index);},
  });
  page.publishRoster(page.vm.items);
  page.rosterKey(alpha);assert.equal(projections,0,'list mode has no grid projection');
  page.selectView(true);
  const oldAlpha=page.rosterKey(alpha),oldBeta=page.rosterKey(beta);
  const arrived={key:'C3/E11'};
  page.vm.detailMap=new Map([[beta.id,arrived]]);
  page.publishRoster(page.vm.items.slice());
  assert.deepEqual(changed,[1]);assert.equal(reloads,1);
  assert.notEqual(page.rosterKey(beta),oldBeta);assert.equal(page.rosterKey(alpha),oldAlpha);
  page.vm.detailMap=new Map([[beta.id,arrived]]);page.publishRoster(page.vm.items);
  assert.deepEqual(changed,[1],'a copied map alone is not a new row');
  page.selectView(false);page.vm.detailMap=new Map([[alpha.id,{key:'weapon'}],[beta.id,arrived]]);
  page.publishRoster(page.vm.items);assert.deepEqual(changed,[1]);
  page.selectView(true);assert.notEqual(page.rosterKey(alpha),oldAlpha);
  assert.equal(calls.length,0);
  for (const [width,columns,compact] of [[212,1,false],[272,2,false],[320,3,true],[442,3,false],[600,4,false]]) {
    page.measureRoster(width);assert.equal(page.rosterColumns.split(' ').length,columns);
    assert.equal(page.compactGrid,compact);
  }
  const tile=source.slice(source.indexOf('  private gridWeapon('),source.indexOf('  planSelectionActions('));
  assert.ok(tile.includes('previewOnly: true, remoteFallback: false, passive: true'));
  assert.doesNotMatch(tile,/loadDetail\(|fetchDetail|SkillLevelService\.resolve|NameCardImage\(/);
});

test('page subscribes before loading and publishes cached detail without waiting for network completion', async () => {
  const h = harness(); h.state.networkGate = deferred();
  h.page.aboutToAppear();
  assert.equal(h.page.currentDetail.level, 60, 'cached detail reaches the page immediately');
  assert.equal(h.page.vm.scoreLoads, 1);
  h.state.networkGate.resolve(); await flush();
  assert.equal(h.page.currentDetail.level, 90, 'the successful background result replaces visible detail');
  assert.equal(h.page.vm.scoreLoads, 1, 'same-role refresh does not reparse score settings per batch');
});

test('page detachment releases the progress callback and ignores a retained callback after a late response', async () => {
  const h = harness(); h.state.networkGate = deferred();
  h.page.aboutToAppear();
  const callback = h.page.vm.onUpdated;
  const previous = h.page.currentDetail;
  h.page.aboutToDisappear(); h.state.networkGate.resolve(); await flush();
  callback();
  assert.equal(h.page.vm.onUpdated, undefined);
  assert.equal(h.page.currentDetail, previous);
});

test('view mode starts as list and changes only its dedicated Windows layout preference', () => {
  const h = harness(); assert.equal(h.page.showGrid, false);
  h.page.selectView(true); assert.equal(h.page.showGrid, true);
  assert.equal(h.preferences.get('Control.PanelSelector.AvatarPropertyPage.Summary.Avatars'), 1);
  h.page.selectView(false); assert.equal(h.preferences.size, 1);
  assert.equal(h.preferences.get('Control.PanelSelector.AvatarPropertyPage.Summary.Avatars'), 0);
});

test('filtering selects a visible character without opening phone detail; multi-selection preserves inspection state', async () => {
  const h = harness(); h.page.selectedId = 10000021;
  h.page.currentDetail = h.page.vm.items[0]; h.page.charTokens = [{ kind: 0, value: 'Beta', label: 'Beta' }];
  h.page.keepFilteredSelection(); await flush();
  assert.equal(h.page.selectedId, 10000046); assert.equal(h.page.currentDetail.name, 'Beta');
  assert.equal(h.page.showMobileDetail, false);
  h.page.selectingForPlan = true; h.page.activateRosterItem(h.page.vm.items[0]);
  assert.equal(h.page.planSelectedIds.length, 1); assert.equal(h.page.selectedId, 10000046);
  h.page.selectingForPlan = false; h.page.activateRosterItem(h.page.vm.items[0]); await flush();
  assert.equal(h.page.showMobileDetail, true); assert.equal(h.page.onBackPress(), true);
  assert.equal(h.page.showMobileDetail, false); assert.equal(h.page.onBackPress(), false);
});

test('single, weapon-only, combined and common-target actions dispatch distinct existing draft APIs', async () => {
  const h = harness(); h.page.selectedId = 10000021;
  h.page.addCurrentToPlan(); h.page.addCurrentToPlan(true); h.page.addCurrentWithWeapon();
  h.page.openBatchCharacterDraft(h.page.vm.items); await flush();
  assert.deepEqual(h.calls.map(call => call[0]), ['single', 'single', 'combined', 'batch']);
  assert.equal(h.calls[0][3], false); assert.equal(h.calls[1][3], true);
  assert.equal(h.calls[2][2].id, 10000021);
  assert.notEqual(h.calls[3][2], h.page.vm.items); assert.equal(h.calls[3][2].length, 2);
  assert.equal(h.page.showPlanSheet, true);
  h.page.draftVm.busy = true; h.page.addCurrentWithWeapon(); h.page.openBatchCharacterDraft(h.page.vm.items);
  assert.equal(h.calls.length, 4, 'an in-progress draft is not replaced by a repeat action');
});

test('changing the sort persists the Windows preference and selects the first visible result', async () => {
  const h = harness();
  h.page.charTokens = [{ kind: 0, value: 'a', label: 'a' }];
  h.page.selectSort(1);
  await flush();
  assert.equal(h.preferences.get('Snap::Hutao::AvatarProperty::SortDescriptionKind'), 1);
  assert.equal(h.page.selectedId, h.page.vm.items[1].id);
  assert.equal(h.page.showMobileDetail, false);
  h.page.charSort = 0;
  h.page.aboutToAppear();
  assert.equal(h.page.charSort, 1);
});

test('the clipboard menu exports the current role or the complete sorted filter result', async () => {
  const h = harness();
  const [alpha, beta] = h.page.vm.items;
  const another = { id: 10000048, name: 'Alpha Prime', level: 90 };
  h.page.vm.items.push(another);
  for (const item of [alpha, beta, another]) { h.page.vm.detailMap.set(item.id, item); }
  h.page.currentDetail = alpha;
  h.page.selectedId = h.page.vm.selectedId = alpha.id;
  h.page.charTokens = [{ kind: 0, value: 'Alpha', label: 'Alpha' }];
  h.page.charSort = 1;
  h.page.exportMenu();
  assert.deepEqual(h.state.clipboard, [], 'opening the menu must wait for an explicit export choice');
  assert.equal(h.state.menu.get('app.string.ui_character_export_to_text').available, true);
  await h.state.menu.get('app.string.ui_character_export_to_text').action();
  await h.state.menu.get('app.string.ui_character_export_all_to_text').action();
  assert.deepEqual(h.state.clipboard, ['Alpha', 'Alpha Prime\n\nAlpha']);
  assert.deepEqual(h.state.exportLabels, Array.from({ length: 3 }, () => ['app.string.ui_stat_max_hp', 'app.string.ui_stat_hp']));
  h.page.vm.detailMap.delete(another.id);
  await h.state.menu.get('app.string.ui_character_export_all_to_text').action();
  assert.equal(h.state.clipboard.length, 2, 'incomplete visible details must not replace the previous clipboard');
  assert.equal(h.state.messages.at(-1), 'app.string.character_export_incomplete');
});

test('replaced clipboard requests never publish stale details or overwrite a later choice', async () => {
  for (const change of [
    p => p.localeVersion++, p => p.restoreVersion++, p => p.scoreVersion++, p => p.currentUid = '100000002',
    p => p.vm.archiveId = 5, p => p.vm.detailMap = new Map(p.vm.detailMap), p => p.aboutToDisappear(),
    p => { p.routeVisible=false; p.onRouteVisibility(); p.routeVisible=true; },
  ]) {
    const {page,state}=harness();
    const alpha=page.vm.items[0];
    page.selectedId=page.vm.selectedId=alpha.id;page.currentDetail=alpha;
    state.exportGate=deferred();
    const old=page.exportDetailText();change(page);state.exportGate.resolve();await old;
    assert.deepEqual(state.clipboard,[]);assert.deepEqual(state.messages,[]);
  }
  const {page,state}=harness();
  const [alpha,beta]=page.vm.items;
  for(const item of page.vm.items)page.vm.detailMap.set(item.id,item);
  page.currentDetail=alpha;page.selectedId=page.vm.selectedId=alpha.id;
  state.exportGate=deferred();
  const filtered=page.exportAllText();page.charSort=1;state.exportGate.resolve();await filtered;
  assert.deepEqual(state.clipboard,[]);
  const gate=state.exportGate=deferred();
  const old=page.exportAllText();state.exportGate=undefined;
  page.currentDetail=beta;page.selectedId=page.vm.selectedId=beta.id;
  await page.exportDetailText();gate.resolve();await old;
  assert.deepEqual(state.clipboard,['Beta']);
});

test('a later request cancels an older clipboard write even when the new choice fails preflight',async()=>{
  const {page,state}=harness();
  const [alpha]=page.vm.items;
  page.vm.detailMap.set(alpha.id,alpha);
  page.selectedId=page.vm.selectedId=alpha.id;page.currentDetail=alpha;
  const gate=state.exportGate=deferred();
  const pending=page.exportDetailText();
  await page.exportAllText();
  assert.deepEqual(state.messages,['app.string.character_export_incomplete']);
  gate.resolve();await pending;
  assert.deepEqual(state.clipboard,[]);
  assert.deepEqual(state.messages,['app.string.character_export_incomplete']);
});

test('clipboard labels use the current language, including the calculation source and unknown states',()=>{
  const root='entry/src/main/resources/';
  const locales=fs.readdirSync(root).filter(dir=>fs.existsSync(root+dir+'/element/character_details.json'));
  const logic='class CharacterPage {\n'+method('exportLabels')+'\n}\nresult=CharacterPage;';
  const output=ts.transpileModule(logic,{compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(output.diagnostics.length,0);
  const context={result:undefined,CharacterExportLabels:class {},$r:id=>({id:id.slice('app.string.'.length)})};
  vm.runInNewContext(output.outputText,context);
  const page=new context.result();
  const tags=[...new Set(Array.from(source.matchAll(/app\.string\.(character_export_[a-z_]+)/g),m=>m[1]))].sort();
  for(const dir of locales){
    const rows=JSON.parse(fs.readFileSync(root+dir+'/element/character_export.json','utf8')).string;
    assert.deepEqual(rows.map(row=>row.name).sort(),tags,dir);
    for(const {name,value} of rows){
      assert.ok(value.trim(),dir);
      assert.deepEqual(value.match(/%[sd]/g)||[],name.endsWith('_copied')?['%d']:name.endsWith('_score')?['%s']:[],dir);
    }
  }
  for(const dir of ['zh_Hans','en']){
    const folder=root+dir+'/element/';
    const files=['character_and_record_labels','ui_labels','character_skill','character_weapon',
      'backpack_equipment','backpack_browser','wiki_catalog_labels','character_export'];
    const dictionary=Object.fromEntries(files.flatMap(name=>JSON.parse(fs.readFileSync(folder+name+'.json','utf8')).string)
      .map(row=>[row.name,row.value]));
    page.getUIContext=()=>({getHostContext:()=>({resourceManager:{getStringSync:(id,n)=>dictionary[id].replace(/%[sd]/,n)}})});
    const labels=page.exportLabels();
    assert.equal(labels.calculated,dir==='en'?'Calculated from local growth data':'按本地成长曲线计算');
    assert.match(labels.ascension(0),/0/);assert.equal(labels.ascension(-1),dictionary.character_weapon_unknown_ascension);
    assert.equal(labels.score('1.2'),dir==='en'?'Score 1.2':'评分 1.2 分');
  }
});

test('reading an offline archive routes every cultivation action to that snapshot without reusing the live UID',()=>{
  const h=harness();const page=h.page;page.vm.archiveId=55;page.vm.archiveUid='500000002';
  page.selectedId=page.vm.items[0].id;page.addCurrentToPlan();page.addCurrentToPlan(true);
  page.addCurrentWithWeapon();page.openBatchCharacterDraft(page.vm.items);
  assert.ok(h.calls.every(call=>call[0]==='archive' && call[1]==='500000002' && call[3]===page.vm.detailMap));
  assert.deepEqual(h.calls.map(c=>[c[4],c[5]]),[['avatar',false],['weapon',false],['both',false],['both',true]]);
  assert.match(source,/uid: this\.vm\.archiveId \? '' : this\.currentUid/);
});

test('the cultivation menu offers the current pair, a manual selection, and the full roster', async () => {
  const h = harness();
  h.page.charTokens = [{ kind: 0, value: 'Beta', label: 'Beta' }];
  h.page.selectedId = h.page.vm.items[1].id;
  h.page.cultivationMenu();
  h.state.menu.get('app.string.ui_character_calculate_current').action();
  assert.equal(h.calls[0][0], 'combined');
  assert.equal(h.calls[0][2].id, h.page.selectedId);
  h.state.menu.get('app.string.ui_character_calculate_part').action();
  assert.equal(h.page.selectingForPlan, true);
  assert.equal(h.page.planSelectedIds.length, 0);
  h.state.menu.get('app.string.ui_character_calculate_all').action();
  assert.deepEqual(Array.from(h.calls.at(-1)[2], item => item.id), h.page.vm.items.map(item => item.id));
});

test('confirming a partial plan opens one editable draft for exactly the checked roles; cancel opens none', () => {
  const h = harness();
  const [a, b] = h.page.vm.items;
  const c = { id: 10000048, name: 'Gamma', level: 70 };
  h.page.vm.items.push(c);
  h.page.selectedId = b.id;
  h.page.cultivationMenu();
  const partial = h.state.menu.get('app.string.ui_character_calculate_part');
  partial.action();
  h.page.planSelectionActions();
  assert.equal(h.state.menu.get('app.string.ui_character_plan_selected').available, false);
  h.page.activateRosterItem(a);
  h.page.activateRosterItem(c);
  h.page.charTokens = [{ kind: 0, value: 'Gamma', label: 'Gamma' }];
  h.page.planSelectionActions();
  const confirm = h.state.menu.get('app.string.ui_character_plan_selected');
  assert.equal(confirm.available, true);
  confirm.action();
  assert.equal(h.calls.length, 1);
  assert.deepEqual(h.calls[0].slice(0, 2), ['batch', '100000001']);
  assert.deepEqual(Array.from(h.calls[0][2], item => item.id), [a.id, c.id]);
  assert.equal(h.page.selectedId, b.id, 'planning selection is independent of inspecting a role');
  assert.equal(h.page.showPlanSheet, true);
  assert.equal(h.page.selectingForPlan, false);
  confirm.action();
  assert.equal(h.calls.length, 1, 'the consumed selection cannot be dispatched twice');
  h.page.showPlanSheet = false;
  partial.action();
  h.page.activateRosterItem(b);
  h.page.planSelectionActions();
  h.state.menu.get('app.string.common_cancel').action();
  assert.equal(h.calls.length, 1);
  assert.equal(h.page.planSelectedIds.length, 0);
  assert.equal(h.page.showPlanSheet, false);
});

test('the row menu prepares the clicked role, its weapon or both, independently of the inspected role', () => {
  const h = harness();
  const [inspected, clicked] = h.page.vm.items;
  h.page.selectedId = inspected.id;
  h.page.rosterActions(clicked);
  h.state.menu.get('app.string.ui_character_add_avatar_to_plan').action();
  h.state.menu.get('app.string.ui_character_add_weapon_to_plan').action();
  h.state.menu.get('app.string.ui_character_add_both_to_plan').action();
  assert.deepEqual(h.calls.map(call => call[0]), ['single', 'single', 'combined']);
  assert.deepEqual(h.calls.slice(0, 2).map(call => [call[2][0].id, call[3]]),
    [[clicked.id, false], [clicked.id, true]]);
  assert.equal(h.calls[2][2].id, clicked.id);
  assert.equal(h.page.selectedId, inspected.id);
  assert.equal(h.page.showPlanSheet, true);
});

test('property rows, export text, score presets and sorting share native labels without translating a user profile',()=>{
  const logic=source.slice(source.indexOf('const SORT_LABELS:'),source.indexOf('\n@Component\nexport struct CharacterPage',source.indexOf('const SORT_LABELS:')))+
    '\nclass CharacterPage {\n'+method('scoreLabel')+'\n'+method('recommendation')+propertyLabelMethods()+
    '}\nresult=CharacterPage;labels=SORT_LABELS;';
  const output=ts.transpileModule(logic,{compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(output.diagnostics.length,0);
  const context={result:undefined,labels:undefined,$r:id=>({id:id.slice('app.string.'.length)})};
  vm.runInNewContext(output.outputText,context);
  const Component=context.result, page=new Component();
  const strings=locale=>Object.fromEntries(JSON.parse(fs.readFileSync('entry/src/main/resources/'+locale+
    '/element/character_and_record_labels.json','utf8')).string.map(({name,value})=>[name,value]));
  let dictionary=strings('en');
  page.getUIContext=()=>({getHostContext:()=>({resourceManager:{getStringSync:id=>dictionary[id]}})});
  assert.equal(page.propertyText('20'),'CRIT Rate');
  assert.equal(page.propertyText('FIGHT_PROP_CRITICAL_HURT'),'CRIT DMG');
  assert.equal(page.propertyText('2000'),'Max HP');
  assert.equal(page.propertyText('81'),'Shield Strength');
  assert.equal(page.propertyText('FIGHT_PROP_SHIELD_COST_MINUS_RATIO'),'Shield Strength');
  page.currentDetail={recommend:{subProperties:['2','FIGHT_PROP_HP','20']}};
  assert.equal(page.recommendation(3),'HP · CRIT Rate');
  assert.equal(Component.relicPropLabel('2').id,'ui_stat_hp');
  assert.equal(Component.propLabel('2').id,'ui_stat_max_hp');
  assert.equal(page.propertyText('unlisted-property'),'unlisted-property');
  assert.equal(page.scoreLabel({key:'custom:123',label:'My score 评分'}),'My score 评分');
  assert.equal(page.scoreLabel({key:'recommend',label:'stored'}).id,'ui_character_score_algorithm_hoyolab_recommend');
  assert.equal(context.labels.length,9);
  assert.deepEqual(Array.from(context.labels.slice(-4),label=>label.id),['ui_stat_max_hp','ui_stat_atk','ui_stat_def','ui_stat_em']);
  dictionary=strings('zh_Hans');assert.equal(page.propertyText('20'),'暴击率');
  assert.equal(page.propertyText('81'),'护盾强效');
  assert.equal(page.propertyText('FIGHT_PROP_CRITICAL_HURT'),'暴击伤害');
});

test('name card joins combat slots by identity once and keeps untranslated IDs separate from presentation', () => {
  const card = fs.readFileSync('entry/src/main/ets/components/CharacterNameCard.ets', 'utf8');
  const classes = card.slice(card.indexOf('export class CharacterNameCardSkill'), card.indexOf('@Component'));
  const text = classes + '\nexport class Model {\n' + method('nameCardData') + '\n}';
  const out = ts.transpileModule(text, { reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
  assert.equal(out.diagnostics.length, 0);
  let calls = 0;
  const known = [
    { kind: 'Q', skillId: 10019, groupId: 239, name: '神里流·霜灭', icon: 'Skill_E_Ayaka', displayLevel: 11 },
    { kind: 'A', skillId: 10024, groupId: 231, name: '神里流·倾', icon: 'Skill_A_01', displayLevel: 6 },
    { kind: 'E', skillId: 10018, groupId: 232, name: '神里流·冰华', icon: 'Skill_S_Ayaka_01', displayLevel: -1 },
  ];
  const context = { exports: {}, SkillLevelService: { resolve(detail) { calls++; return detail.id === 10000002 ? known : []; },
    formatSkill: row => row.kind === 'Q' ? 'Lv.8+3' : 'Lv.' + row.displayLevel },
    WikiMetaService: { iconOfAvatar: () => '', iconOfWeapon: () => '', cleanText: t => t.replace(/<[^>]+>/g, '') } };
  vm.runInNewContext(out.outputText, context);
  const page = new context.exports.Model();
  Object.assign(page, { currentDetail: { id: 10000002, weapon: {}, reliquaries: [], constellations: [] },
    detailRevision: 7, localeVersion: 2, avatarName: () => '', currentNameCardPic: () => '', currentWeaponName: () => '',
    constellationRows: () => [{ id: 21, pos: 1, known: true, active: true }],
    currentSkills: () => [
      { k: 'Q', n: 'Wrong', i: 'Skill_E_Ayaka', d: 'unrelated' },
      { k: 'X', canonicalName: '神里流·霜灭', n: 'Soumetsu', i: 'Skill_E_Ayaka', d: '<i>storm</i>' },
    ] });
  const data = page.nameCardData();
  assert.equal(calls, 1);
  assert.deepEqual(data.constellations, page.constellationRows());
  assert.deepEqual(Array.from(data.skills, s => [s.id, s.groupId, s.displayLevel]),
    [[10024, 231, 6], [10018, 232, -1], [10019, 239, 11]]);
  assert.ok(data.skills.every(s => s.avatarId === 10000002 && s.detailRevision === 7 && s.localeRevision === 2));
  const q = data.skills[2];
  assert.equal(q.name, 'Soumetsu');
  assert.equal(q.levelText, 'Lv.8+3');
  assert.equal(q.description, 'storm');
  page.currentDetail.id = 10000005;
  assert.ok(page.nameCardData().skills.every(s => s.id === 0 && s.groupId === 0 && s.displayLevel === -1));
  assert.equal(data.scoreValue,-1);assert.equal(data.scoreText,'');
  let totals=0;
  page.currentDetail.reliquaries=[{}];
  page.totalRelicScore=()=>{totals++;return 51.49;};
  const scored=page.nameCardData();
  assert.equal(totals,1);assert.equal(scored.scoreValue,51.49);assert.equal(scored.scoreText,'51.5 分');
  page.totalRelicScore=()=>0;
  const zero=page.nameCardData();
  assert.equal(zero.scoreValue,0);assert.equal(zero.scoreText,'0.0 分');
  page.currentDetail.level=80;page.currentDetail.weapon.promoteLevel=6;
  for(const stage of [undefined,-1,0,5,6,7,2.5]){
    page.currentDetail.promoteLevel=stage;
    assert.equal(page.nameCardData().promoteLevel,[0,5,6].includes(stage)?stage:-1);
  }
});

test('the name card keeps the explicit stage in compact layouts and bounds its six decorative marks',()=>{
  const card=fs.readFileSync('entry/src/main/ets/components/CharacterNameCard.ets','utf8').replaceAll('\r\n','\n');
  const start=card.indexOf('  private ascensionMarks(');
  const block=card.slice(start,card.indexOf('\n  }',start)+4);
  const compiled=ts.transpileModule('export class Card {\n'+block+'\n}',{reportDiagnostics:true,
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  assert.ok(start>0);assert.equal(compiled.diagnostics.length,0);
  const exports={};vm.runInNewContext(compiled.outputText,{exports});
  const panel=new exports.Card();
  panel.data={promoteLevel:5};
  for(const [compact,threshold] of [[true,300],[false,440]]){
    panel.compact=compact;panel.measuredWidth=threshold-1;
    assert.equal(panel.ascensionMarks(),'');
    panel.measuredWidth=threshold;
    for(const stage of [-1,0,5,6,7]){
      panel.data.promoteLevel=stage;
      assert.equal(panel.ascensionMarks(),stage<0||stage>6?'':'◆'.repeat(stage)+'◇'.repeat(6-stage));
    }
  }
  assert.match(card,/this\.avatarAscension\(\)/);
  assert.match(card,/bag_equipment_ascension', this\.data\.promoteLevel/);
  assert.match(card,/character_weapon_unknown_ascension/);
});

test('relic catalogs are requested only by visible character details, never a phone list or hidden route',()=>{
  const {page,state,calls}=harness();
  const relics=[{id:75544}];
  page.currentDetail={id:1,reliquaries:relics};page.selectedId=1;
  page.detailChanged();assert.equal(calls.length,0);
  page.showMobileDetail=true;page.refreshRelics();
  assert.deepEqual(calls,[['relics',relics,0]]);
  page.showMobileDetail=false;page.refreshRelics();
  page.isWide=true;page.refreshRelics();
  assert.equal(calls.length,2);
  page.selectedId=2;page.refreshRelics();assert.equal(calls.length,2);
  page.routeVisible=false;page.selectedId=1;page.onRouteVisibility();
  assert.equal(calls.length,2);assert.ok(state.relicReleases>=4);
  page.routeVisible=true;page.localeVersion=3;page.onRouteVisibility();
  assert.deepEqual(calls.at(-1),['relics',relics,3]);
  page.aboutToDisappear();page.refreshRelics();assert.equal(calls.length,3);
  assert.doesNotMatch(source,/LocalizedGameDataService\.names\('Reliquary/);
  assert.match(source,/ForEach\(this\.relicVm\.rows,[\s\S]{0,320}display\.key/);
});

test('the weapon action belongs to the visible name card, including same-ID replacements and locale changes', async () => {
  const text = fs.readFileSync('entry/src/main/ets/components/CharacterNameCard.ets','utf8').replaceAll('\r\n','\n');
  const start = text.indexOf('  private weaponAction(');
  const method = text.slice(start,text.indexOf('\n  }',start)+4);
  const compiled = ts.transpileModule('export class Card {\n'+method+'\n}',{reportDiagnostics:true,
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  assert.ok(start>0);assert.equal(compiled.diagnostics.length,0);
  const exports={};vm.runInNewContext(compiled.outputText,{exports});
  const {page}=harness(),avatarId=page.vm.items[0].id,weaponId=11501;
  const weapon={id:weaponId,equipmentState:'equipped',level:80};
  page.vm.items[0].weapon=weapon;page.vm.selectedId=avatarId;
  page.syncDetail();page.showMobileDetail=true;
  const args=()=>[avatarId,weaponId,page.detailRevision,page.localeVersion];
  const card=Object.assign(new exports.Card(),{active:true,onWeapon:(...fields)=>page.openWeaponSheet(...fields),
    data:{avatarId,weaponId,detailRevision:page.detailRevision,localeRevision:page.localeVersion}});
  const tap=card.weaponAction(...args());
  for (const field of ['showScoreSheet','showPlanSheet','showArchives']) {
    page[field]=true;tap();assert.equal(page.showSkillSheet,false);page[field]=false;
  }
  card.data.weaponId++;tap();assert.equal(page.selectedWeapon,undefined);card.data.weaponId=weaponId;
  tap();assert.equal(page.selectedWeapon,weapon);assert.equal(page.showSkillSheet,true);
  assert.equal(page.onBackPress(),true);assert.equal(page.showMobileDetail,true);assert.equal(page.selectedWeapon,undefined);
  tap();page.vm.items[0]={...page.vm.items[0],weapon:{...weapon,level:90}};page.syncDetail();
  tap();assert.equal(page.showSkillSheet,false);assert.equal(page.selectedWeapon,undefined);
  card.data.detailRevision=page.detailRevision;
  const fresh=card.weaponAction(...args());
  tap();assert.equal(page.showSkillSheet,false);fresh();assert.equal(page.selectedWeapon.level,90);
  page.localeVersion++;page.onLocaleChanged();fresh();assert.equal(page.selectedWeapon,undefined);
  page.currentDetail.weapon.equipmentState='unknown';page.openWeaponSheet(...args());
  assert.equal(page.showSkillSheet,false);page.currentDetail.weapon.equipmentState='equipped';
  page.routeVisible=false;page.onRouteVisibility();page.openWeaponSheet(...args());
  assert.equal(page.selectedWeapon,undefined);
  page.routeVisible=true;page.openWeaponSheet(...args());page.aboutToDisappear();
  assert.equal(page.selectedWeapon,undefined);await flush();
  assert.match(text,/\.onClick\(this\.weaponAction\(this\.data\.avatarId, this\.data\.weaponId,/);
  assert.match(source,/CharacterWeaponSheet\(\{ weapon: this\.selectedWeapon/);
});

test('weapon detail labels cover every bundled locale and the sheet only uses local previews',()=>{
  const ui=fs.readFileSync('entry/src/main/ets/components/CharacterWeaponSheet.ets','utf8');
  const card=fs.readFileSync('entry/src/main/ets/components/CharacterNameCard.ets','utf8');
  const labels=[...new Set(Array.from((ui+card+source).matchAll(/app\.string\.(character_weapon_[a-z_]+)/g),m=>m[1]))].sort();
  assert.equal(labels.length,5);
  const root='entry/src/main/resources/';
  const locales=fs.readdirSync(root).filter(dir=>fs.existsSync(root+dir+'/element/character_details.json'));
  assert.ok(locales.length>=16);
  for(const dir of locales){
    const rows=JSON.parse(fs.readFileSync(root+dir+'/element/character_weapon.json','utf8')).string;
    assert.deepEqual(rows.map(row=>row.name).sort(),labels,dir);
    assert.ok(rows.every(row=>row.value.trim()),dir);
  }
  assert.match(ui,/remoteFallback: false, previewOnly: true, passive: true/);
  assert.match(ui,/UiSurface\.scrollEdge\(false, this\.mode, this\.level\)/);
});

test('talent sheet owns back before phone detail and releases the previous snapshot, page and locale', async () => {
  const { page } = harness();
  const skill = { avatarId: 10000021, detailRevision: 4, localeRevision: 2 };
  Object.assign(page, { currentDetail: page.vm.items[0], selectedId: skill.avatarId, routeVisible: true,
    detailRevision: 4, localeVersion: 2, showMobileDetail: true, isWide: false });
  for (const other of [{ avatarId: 10000046 }, { detailRevision: 3 }, { localeRevision: 1 }]) {
    page.openSkillSheet({ ...skill, ...other });
    assert.equal(page.showSkillSheet, false);
  }
  for (const key of ['showArchives', 'showPlanSheet', 'showScoreSheet']) {
    page[key] = true;
    page.openSkillSheet(skill);
    assert.equal(page.showSkillSheet, false);
    page[key] = false;
  }
  page.openSkillSheet(skill);
  assert.equal(page.selectedSkill, skill);
  assert.equal(page.onBackPress(), true);
  assert.equal(page.showMobileDetail, true);
  assert.equal(page.selectedSkill, undefined);
  assert.equal(page.onBackPress(), true);
  assert.equal(page.showMobileDetail, false);
  page.openSkillSheet(skill);
  page.routeVisible = false; page.onRouteVisibility();
  page.openSkillSheet(skill);
  assert.equal(page.showSkillSheet, false);
  page.routeVisible = true;
  page.openSkillSheet(skill);
  page.vm.selectedId = skill.avatarId;
  page.vm.items[0] = { ...page.vm.items[0], level: 90 };
  page.syncDetail();
  assert.equal(page.selectedSkill, undefined);
  page.openSkillSheet(skill);
  assert.equal(page.showSkillSheet, false);
  const updated = { ...skill, detailRevision: page.detailRevision };
  page.openSkillSheet(updated);
  assert.equal(page.showSkillSheet, true);
  page.localeVersion++;
  page.onLocaleChanged();
  page.openSkillSheet(updated);
  assert.equal(page.showSkillSheet, false);
  page.aboutToDisappear();
  page.openSkillSheet({ ...updated, localeRevision: page.localeVersion });
  assert.equal(page.selectedSkill, undefined);
  await flush();
});

test('constellations share the talent sheet and follow only the currently displayed snapshot', async () => {
  const { page, state } = harness();
  page.aboutToAppear();
  page.showMobileDetail = true;
  const entry = { avatarId: page.selectedId, detailRevision: page.detailRevision,
    localeRevision: page.localeVersion, id: 211, pos: 1, name: 'Original' };
  for (const other of [{ avatarId: 10000046 }, { detailRevision: -1 }, { localeRevision: -1 }]) {
    page.openConstellationSheet({ ...entry, ...other });
    assert.equal(page.showSkillSheet, false);
  }
  page.openConstellationSheet(entry);
  assert.equal(page.showSkillSheet, true);
  assert.equal(page.currentConstellation(), entry);
  state.constellations = [{ ...entry, id: 212, pos: 2 }, { ...entry, name: 'Localized', specialDescription: 'Effect' }];
  assert.equal(page.currentConstellation(), state.constellations[1], 'late metadata updates the selected ID only');
  const previousOwner = state.constellationOwner;
  page.openSkillSheet(entry);
  assert.equal(page.selectedSkill, undefined, 'a second sheet cannot replace an active constellation');
  assert.equal(page.onBackPress(), true);
  assert.equal(page.showMobileDetail, true);
  assert.equal(page.selectedConstellation, undefined);

  page.openConstellationSheet(entry);
  page.vm.items[0] = { ...page.vm.items[0], level: 90 };
  page.syncDetail();
  page.openConstellationSheet(entry);
  assert.equal(page.showSkillSheet, false, 'the same avatar with new data invalidates old handlers');
  const replacement = { ...entry, detailRevision: page.detailRevision };
  page.openConstellationSheet(replacement);
  assert.equal(page.selectedConstellation, replacement);
  page.currentUid = '500000003';
  page.accountChanged();
  assert.equal(state.constellations, undefined);
  page.constellationRows();
  assert.notEqual(state.constellationOwner, previousOwner);
  page.openConstellationSheet(replacement);
  assert.equal(page.selectedConstellation, undefined, 'same avatar on a different account');
  const current = { ...replacement, detailRevision: page.detailRevision };
  page.openConstellationSheet(current);
  assert.equal(page.showSkillSheet, true);
  page.localeVersion++;
  page.onLocaleChanged();
  page.openConstellationSheet(current);
  assert.equal(page.showSkillSheet, false);
  const translated = { ...current, localeRevision: page.localeVersion };
  page.openConstellationSheet(translated);
  assert.equal(page.showSkillSheet, true);
  page.routeVisible = false;
  page.onRouteVisibility();
  page.openConstellationSheet(translated);
  assert.equal(page.selectedConstellation, undefined);
  page.aboutToDisappear();
  assert.equal(page.constellationVm.detached, true);
  await flush();
});

test('the measured constellation heading stacks long status text on narrow cards and sheets', () => {
  const ui = fs.readFileSync('entry/src/main/ets/components/CharacterConstellationDetails.ets', 'utf8');
  const logic = ui.slice(ui.indexOf('  private resizeHeader('), ui.indexOf('  @Builder'));
  const result = ts.transpileModule('class Header {\n' + logic + '\n} result = Header;', {
    reportDiagnostics: true, compilerOptions: { target: ts.ScriptTarget.ES2022 },
  });
  assert.equal(result.diagnostics.length, 0);
  const env = { result: undefined };
  vm.runInNewContext(result.outputText, env);
  const header = new env.result();
  for (const [width, stack] of [[320, true], [479.5, true], [480, false], [560, false],
    [0, false], [NaN, false], [375, true], [Infinity, true]]) {
    header.resizeHeader(width);
    assert.equal(header.stackStatus, stack, String(width));
  }
  assert.match(ui, /this\.resizeHeader\(Number\(area\.width\)\)/);
  assert.match(ui, /if \(this\.stackStatus\) \{ this\.statusLabel\(\) \}[\s\S]+if \(!this\.stackStatus\)/);
});

test('guest character entry keeps local snapshots reachable and never refreshes a stale account UID',async()=>{
  const {page}=harness(), loads=[];
  page.vm.load=async uid=>{loads.push(uid);};page.isLoggedIn=false;page.currentUid='100000002';
  page.reload();assert.deepEqual(loads,['']);
  page.browseArchives();assert.equal(page.showArchives,true);
  page.routeVisible=false;page.onRouteVisibility();assert.equal(page.showArchives,false);
  page.browseArchives();assert.equal(page.showArchives,false);
  page.routeVisible=true;page.isLoggedIn=true;page.vm.archiveId=44;page.loginChanged();
  assert.deepEqual(loads,[''],'an open snapshot remains offline');
  page.showScoreSheet=true;page.currentDetail=page.vm.items[0];const count=page.vm.scoreLoads;
  page.onScoresChanged();assert.equal(page.showScoreSheet,false);assert.equal(page.vm.scoreLoads,count+1);
  page.isLoggedIn=false;page.showArchives=true;page.onRestored();
  assert.equal(page.showArchives,false);assert.equal(page.currentDetail,undefined);assert.deepEqual(loads,['','']);
  const guide=fs.readFileSync('entry/src/main/ets/components/CharacterOfflineGuide.ets','utf8');
  assert.match(guide,/WindowsImportPanel\(\)/);assert.match(guide,/this\.onBrowse\(\)/);
  assert.match(guide,/\.fadingEdge\(true, UiSurface\.scrollEdge/);
  assert.match(guide,/width >= 840/);assert.doesNotMatch(guide,/CharacterService|fetchList\(|\.save\(/);
  assert.match(source,/width: this\.isWide \? Math\.min\(960, this\.contentWidth - 32\)/);
});
