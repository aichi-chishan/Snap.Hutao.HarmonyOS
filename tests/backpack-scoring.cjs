// F08: execute production scoring/settings/VM, mocking only storage and archive I/O boundaries.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const preferences = new Map();
const scoreEvents = [];
let onScore, flushScores;
const storage = {
  get: key => key === 'backpackScoreVersion' ? scoreEvents.length : undefined,
  setOrCreate(key, version) {
    assert.equal(key, 'backpackScoreVersion');
    assert.equal(version, scoreEvents.length + 1);
    scoreEvents.push(new Map(preferences));
    onScore?.(version);
  }
};
const archives = [{ id: 1, name: 'first', uid: '100000001', isSelected: true }, { id: 2, name: 'second', uid: '100000002' }];
let items = [];
const mocks = {
  PreferencesStore: { getString: (key, fallback) => preferences.get(key) ?? fallback,
    getNumber: (key, fallback) => preferences.get(key) ?? fallback,
    setString: (key, value) => preferences.set(key, value),
    async saveImportedScores(values) {
      const before = new Map(preferences);
      for (const [key,value] of Object.entries(values)) preferences.set(key,value);
      try { await flushScores?.(); } catch (error) {
        preferences.clear();
        for (const [key,value] of before) preferences.set(key,value);
        throw error;
      }
    } },
  BackpackService: { currentArchive: () => true, getArchives: async () => archives, getProjects: async () => [], getItems: async () => items },
};
const cache = new Map();
function load(relative) {
  const file = path.resolve(root, relative.endsWith('.ets') ? relative : relative + '.ets');
  if (cache.has(file)) return cache.get(file).exports;
  const source = fs.readFileSync(file, 'utf8').replace(/^@Observed\s*$/gm, '');
  const compiled = ts.transpileModule(source, { fileName: file.replace(/\.ets$/, '.ts'), reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
  assert.equal(compiled.diagnostics.length, 0, file);
  const module = { exports: {} }; cache.set(file, module);
  const requireLocal = name => mocks[path.basename(name)] ? { [path.basename(name)]: mocks[path.basename(name)] } : load(path.resolve(path.dirname(file), name));
  vm.runInThisContext('(function(require,module,exports,AppStorage){' + compiled.outputText + '\n})', { filename: file })(requireLocal, module, module.exports, storage);
  return module.exports;
}
const { BackpackScoreProfile: Profile, BackpackScoring: Scoring, BackpackStatState: State } = load('model/BackpackScore');
const { BackpackScoreService: Settings } = load('service/BackpackScoreService');
const { BackpackItem, BackpackFilter } = load('model/BackpackData');
const { BackpackCatalog } = load('model/BackpackCatalog');
const { ReliquaryAffixReference } = load('model/ReliquaryAffixReference');
const { BackpackViewModel } = load('viewmodel/BackpackViewModel');
const backpackPage = fs.readFileSync(path.join(root, 'pages/BackpackPage.ets'), 'utf8').replaceAll('\r\n', '\n');
const editorSource = fs.readFileSync(path.join(root, 'components/ReliquaryScoreEditor.ets'), 'utf8');
function scoreStrings(locale, file = 'backpack_score_labels') {
  const resource = path.resolve(root, '../resources', locale, 'element', file + '.json');
  return JSON.parse(fs.readFileSync(resource, 'utf8').replace(/^\uFEFF/, '')).string;
}

// Use the real labels, profile picker, slider and staged-deletion handlers with resource lookup as the UI double.
function scoreSurface() {
  const strings = new Map();
  const locale = tag => {
    strings.clear();
    for (const file of ['ui_labels', 'character_and_record_labels', 'backpack_equipment', 'backpack_score_labels']) {
      for (const item of scoreStrings(tag, file)) strings.set('app.string.' + item.name, item.value);
    }
  };
  locale('en');
  const $r = (id, arg) => {
    assert.ok(strings.has(id), id);
    return strings.get(id).replace(/%[sd]/g, () => String(arg));
  };
  function compile(text, context) {
    const output = ts.transpileModule(text, { reportDiagnostics: true,
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true } });
    assert.equal(output.diagnostics.length, 0);
    const exports = {};
    vm.runInNewContext(output.outputText, { exports, $r, BackpackScoreProfile: Profile, ...context });
    return exports;
  }
  const { BackpackLabels: labels } = compile(fs.readFileSync(path.join(root, 'components/BackpackLabels.ets'), 'utf8'), {
    require: name => name.endsWith('/WikiDisplay') ? { WikiLabel: { display: text => text } } :
      name.endsWith('/BackpackScore') ? load('model/BackpackScore') : load('model/BackpackData'),
  });
  const editor = editorSource.slice(editorSource.indexOf('export struct ReliquaryScoreEditor'),
    editorSource.indexOf('  @Builder')).replace('export struct', 'export class') + '\n}';
  const { ReliquaryScoreEditor: Editor } = compile(editor, {
    BackpackLabels: labels, StorageProp: () => () => {}, Watch: () => () => {}, Prop() {}, State() {},
  });
  const start = backpackPage.indexOf('  private async saveScore(');
  const save = backpackPage.slice(start, backpackPage.indexOf('\n  }', start) + 4);
  const { Page } = compile('export class Page {\n' + save + '\n}', {});
  return { labels, Editor, Page, locale };
}

const close = (actual, expected) => assert.ok(Math.abs(actual - expected) < 1e-10, `${actual} != ${expected}`);
function relic(instance, ids) {
  const item = new BackpackItem(); item.archiveId = 1; item.instanceId = instance;
  item.itemId = 75543; item.kind = 'reliquary'; item.category = 1; item.name = 'same relic';
  item.appendPropIds = ids; item.rawJson = JSON.stringify({ appendPropIdList: ids, exact: '18446744073709551615' });
  item.score = Scoring.calculate(ids, Profile.create(0)); return item;
}

test('all five Windows presets retain exact weights, including crit in EM', () => {
  for (const [preset, expected] of [
    [0, [1, 1, .2, .2, .2, 0, 0]], [1, [1, 1, 1, 0, 0, 0, 0]],
    [2, [1, 1, 0, 0, 0, 1, 0]], [3, [1, 1, 0, 0, 0, 0, 1]], [4, [1, 1, 0, 0, 1, 0, 0]],
  ]) assert.deepEqual(Profile.create(preset).weights, expected);
  assert.equal(ReliquaryAffixReference.rows.length, 350);
  assert.equal(new Set(ReliquaryAffixReference.rows.map(row => row[0])).size, 350);
});
test('decimal percentages normalize once, repeated IDs add rolls, flat values have zero weight', () => {
  const ids = [501202, 501202, 501222, 501062, 501232, 501242, 501021];
  const result = Scoring.calculate(ids, Profile.create(0));
  assert.equal(result.available, true);
  close(result.value, 6.22 * 2 + 6.22 + 4.66 * 1.33 * .2 + 5.18 * 1.1979 * .2 + 18.65 * .33 * .2);
  assert.equal(result.stats[0].property, 20); close(result.stats[0].rawValue, .0622); assert.equal(result.stats[0].rolls, 2);
  assert.match(Scoring.statLabel(result.stats[0]), /6\.2%.*强化 1 次/);
  const copy = [...ids]; Scoring.calculate(ids, Profile.create(1)); assert.deepEqual(ids, copy);
  const zero = Profile.create(5); zero.weights = [0, 0, 0, 0, 0, 0, 0];
  const emptyScore = Scoring.calculate(ids, zero); assert.equal(emptyScore.available, true); assert.equal(emptyScore.value, 0);
  assert.match(Scoring.label(emptyScore), /^0\.0 分/);
});
test('equipment cards merge rolls before rounding and keep inactive, critical and weighted stats distinct', () => {
  const ids = [501202, 501202, 501061, 501051, 501051, 501242];
  const attack = Profile.create(1), mastery = Profile.create(4);
  const scored = Scoring.calculate(ids, attack, [501201, 501222, 501223]);
  const display = stat => [stat.property, Scoring.statAmount(stat), stat.rolls, stat.state];
  assert.deepEqual(scored.stats.map(display), [
    [20, '6.2%', 2, State.Crit], [6, '4.1%', 1, State.Effective],
    [5, '27', 2, State.Ineffective], [28, '19', 1, State.Ineffective],
  ]);
  assert.deepEqual(scored.inactive.map(display), [[22, '6.2%', 0, State.Inactive]]);
  close(scored.value, 6.22 * 2 + 4.08 * 1.33);
  const alternative = Scoring.calculate(ids, mastery);
  assert.equal(alternative.stats[1].state, State.Ineffective);
  assert.equal(alternative.stats[3].state, State.Effective);
  close(alternative.value, 6.22 * 2 + 18.65 * .33);
  const special = Scoring.calculate([991001, 987001, 979001, 989001, 992001], attack);
  assert.deepEqual(special.stats.map(Scoring.statAmount), ['80.0%', '80.0%', '80.0%', '50.0%', '80.0%']);
  assert.equal(special.value, 0);
  assert.equal(special.stats.every(stat => stat.state === State.Ineffective), true);
  const partial = Scoring.calculate([501202, 99999999], attack);
  assert.equal(partial.available, false);
  assert.equal(partial.stats[0].state, State.Crit, 'a missing affix leaves its known neighbours readable');
});
test('every scaling preset uses the expected coefficient and unknown affixes never masquerade as zero', () => {
  close(Scoring.calculate([501064], Profile.create(1)).value, 5.83 * 1.33);
  close(Scoring.calculate([501034], Profile.create(2)).value, 5.83 * 1.33);
  close(Scoring.calculate([501094], Profile.create(3)).value, 7.29 * 1.06);
  close(Scoring.calculate([501244], Profile.create(4)).value, 23.31 * .33);
  const missing = Scoring.calculate([501202, 99999999], Profile.create(0));
  assert.equal(missing.available, false); assert.deepEqual(missing.unknownIds, [99999999]);
  assert.equal(missing.stats.length, 1); assert.match(Scoring.label(missing), /评分不可用/);
  assert.equal(Scoring.calculate([], Profile.create(0)).available, false);
  for (const bad of [NaN, Infinity, -1, 1.1]) {
    const profile = Profile.create(0); profile.weights[0] = bad; assert.throws(() => Scoring.calculate([501202], profile));
  }
});
test('local profile save/clone/reload/delete enforces one active choice and safe fallback', async () => {
  preferences.clear();
  assert.equal((await Settings.save(Profile.create(0), 0)).profiles.length, 0);
  assert.equal(preferences.size, 0);
  const profile = Profile.create(2); profile.name = 'HP build';
  let state = await Settings.save(profile, 0);
  assert.equal(state.profiles.length, 1); assert.ok(state.activeId.length > 0);
  const id = state.activeId; assert.equal(Settings.active(Settings.load()).name, 'HP build');
  const draft = Settings.active(state); draft.weights[0] = .3;
  assert.equal(Settings.active(Settings.load()).weights[0], 1);
  state = await Settings.save(draft, state.revision); assert.equal(state.activeId, id); assert.equal(state.profiles.length, 1);
  await assert.rejects(Settings.save(draft, 0), /已改变/);
  state = await Settings.save(Profile.create(4), state.revision); assert.equal(state.profiles.length, 2);
  assert.equal(Profile.displayName(Settings.active(state)), '精通流');
  state = await Settings.save(Profile.create(0), state.revision, [state.activeId]); assert.equal(state.activeId, '');
  assert.deepEqual(Settings.active(Settings.load()).weights, Profile.create(0).weights);
  assert.equal(state.profiles[0].id, id);
});
test('character options bind by preset or saved configuration ID and fall back after deletion', async () => {
  preferences.clear();
  let state = await Settings.save(Profile.create(1), 0);
  const attackId = state.activeId;
  const option = id => Settings.characterOption(id, state, Settings.characterOptions(state));
  assert.deepEqual(Settings.characterOptions(state).map(o => o.label),
    ['米游社推荐属性', '通用', '攻双暴', '生双暴', '防双暴', '精通流', '攻双暴']);
  assert.equal(option(10000001).key, 'recommend');
  await Settings.setCharacterOption(10000001, 'preset:2');
  assert.deepEqual(option(10000001).profile.weights, Profile.create(2).weights);
  preferences.set('relic.score.algorithm.10000002', 2);
  assert.equal(option(10000002).key, `saved:${attackId}`);
  state = await Settings.save(Profile.create(4), state.revision);
  assert.equal(option(10000002).key, `saved:${attackId}`);
  state = await Settings.save(Profile.create(0), state.revision, [attackId]);
  assert.equal(option(10000002).key, 'recommend');
  assert.equal(option(10000001).key, 'preset:2');
  assert.equal(Profile.displayName(Settings.active(state)), '精通流');
});
// Use the actual picker, storage watcher, per-character VM and copy operation; only native presentation
// and the unrelated weapon/skill/name catalogs are replaced here.
function characterWindow(avatarId) {
  const source = name => fs.readFileSync(path.join(root,name+'.ets'),'utf8').replaceAll('\r\n','\n');
  const methods = (file, names) => names.map(name => {
    const text = source(file), start = text.search(new RegExp('^  (?:private )?(?:async )?'+name+'\\(', 'm'));
    const end = text.indexOf('\n  }', start);
    assert.ok(start>=0 && end>start, name);
    return text.slice(start,end+4);
  }).join('\n');
  const scores = load('model/BackpackScore'), relics = load('common/ReliquaryScore');
  const ports = {
    WikiMetaService:{getAvatars:async()=>[],avatarOf:()=>undefined},
    SkillLevelLabels:class {},SkillLevelService:{formatDetail:()=>''},
    CharacterRelicNames:class { async load() {} label(){return 'fixture';} },
    CharacterWeaponService:class { async resolve(){return {id:0};} },
    ...scores,...relics
  };
  const code = source('service/CharacterExportService') + '\nexport class Model {\n' +
    methods('viewmodel/CharacterViewModel',['beginTextExport','loadScoreOptions','selectScoreOption','scoreWeights','beginScoreEdit','saveScore']) +
    '\n}\nexport class Page {\n' + methods('pages/CharacterPage',
      ['scorePickerKey','setScoreOption','onScoresChanged','relicScoreOf','totalRelicScore']) + '\n}';
  const compiled = ts.transpileModule(code, {reportDiagnostics:true, compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  assert.equal(compiled.diagnostics.length,0);
  const exports = {};
  vm.runInNewContext(compiled.outputText, {exports,require:()=>ports,...ports,BackpackScoreService:Settings,$r:id=>id});
  const model = Object.assign(new exports.Model(),{active:true,archiveId:1,selectedId:avatarId,
    scoreSettings:Settings.load(),scoreOptions:[],scoreOptionIndex:0});
  model.loadScoreOptions(avatarId);
  const detail = {id:avatarId,name:'fixture',weapon:{},selectedProperties:[],recommend:{energyType:'',subProperties:[]},
    reliquaries:[{pos:1,rarity:5,level:20,mainProperty:{propertyType:'2',value:'10'},
      subProperties:[{propertyType:'6',value:'5.83%'}]}]};
  const page = Object.assign(new exports.Page(),{vm:model,attached:true,routeVisible:true,selectedId:avatarId,
    currentDetail:detail,detailRevision:1,restoreVersion:0,scorePickerRetry:0,scoreVersion:scoreEvents.length,
    errors:[],toast(message){this.errors.push(message);}});
  page.copy = () => {
    const version=page.scoreVersion;
    return model.beginTextExport(()=>version===page.scoreVersion).text([detail],name=>name,new exports.CharacterExportLabels());
  };
  return page;
}

test('two score windows publish one durable edit, refresh display and export together, and reject old menu positions', async () => {
  preferences.clear(); scoreEvents.length=0;
  const avatar=10000001, other=10000002;
  const first=characterWindow(avatar), second=characterWindow(avatar);
  items=[relic('score-window',[501064])];
  const bag=new BackpackViewModel(); await bag.load(1);
  const initial=bag.itemKey(bag.allItems[0]);
  let recalculations=0;
  onScore=version=>{
    for (const page of [first,second]) { page.scoreVersion=version;page.onScoresChanged(); }
    if (bag.refreshScores()) recalculations++;
  };
  try {
    const edit=first.vm.beginScoreEdit(avatar), oldMenu=second.scorePickerKey();
    let release;
    flushScores=()=>new Promise(resolve=>{release=resolve;});
    const applying=first.vm.saveScore(avatar,edit,Profile.create(1),[]);
    assert.ok(preferences.has(Settings.KEY),'putSync has run');
    assert.equal(Settings.load().revision,0,'pending values are not a committed snapshot');
    assert.equal(Settings.read(Settings.characterKey(avatar)),'');
    assert.equal(scoreEvents.length,0);assert.equal(bag.itemKey(bag.allItems[0]),initial);
    await assert.rejects(Settings.save(Profile.create(2),0),/正在保存/);
    release(); await applying; flushScores=undefined;
    const id=Settings.load().activeId;
    assert.equal(scoreEvents.length,1); assert.equal(recalculations,1);
    assert.equal(scoreEvents[0].get(Settings.characterKey(avatar)),'saved:'+id);
    assert.equal(JSON.parse(scoreEvents[0].get(Settings.KEY)).activeId,id);
    close(second.totalRelicScore(),5.83*1.33);close(bag.allItems[0].score.value,second.totalRelicScore());
    assert.match(await second.copy(),/评分: 7\.8 分/);
    await second.setScoreOption(oldMenu,3);
    assert.equal(scoreEvents.length,1,'the old menu cannot switch the new list');
    const key=bag.itemKey(bag.allItems[0]);
    const exportBefore=second.vm.beginTextExport(()=>true);
    await first.setScoreOption(first.scorePickerKey(),3);
    assert.equal(exportBefore.current(),false);
    assert.equal(second.totalRelicScore(),0);assert.match(await second.copy(),/评分: 0\.0 分/);
    assert.equal(bag.itemKey(bag.allItems[0]),key);assert.equal(recalculations,1);
    const menu=second.scorePickerKey();
    second.selectedId=second.vm.selectedId=second.currentDetail.id=other; second.detailRevision++;
    second.vm.loadScoreOptions(other);
    await second.setScoreOption(menu,1);
    assert.equal(preferences.has(Settings.characterKey(other)),false);
    second.showScoreSheet=true;
    await first.setScoreOption(first.scorePickerKey(),6);
    assert.equal(second.showScoreSheet,true,'a different character choice must not cancel this draft');
    const before=new Map(preferences), version=scoreEvents.length;
    flushScores=async()=>{throw Error('disk full');};
    await assert.rejects(first.vm.saveScore(avatar,first.vm.beginScoreEdit(avatar),Profile.create(4),[]),/disk full/);
    await first.setScoreOption(first.scorePickerKey(),2);
    assert.equal(first.errors.length,1);assert.equal(first.scorePickerRetry,1);
    assert.deepEqual(preferences,before);assert.equal(scoreEvents.length,version);assert.equal(recalculations,1);
    assert.match(await first.copy(),/评分: 7\.8 分/);
    flushScores=undefined;
    const edited=bag.beginScoreEdit(); edited.profile.weights[2]=0.5;
    await bag.saveScore(edited,edited.profile);
    assert.equal(recalculations,2);assert.equal(second.showScoreSheet,false);
    close(first.totalRelicScore(),5.83*1.33*.5);assert.match(await first.copy(),/评分: 3\.9 分/);
    const lastKey=bag.itemKey(bag.allItems[0]),unchanged=bag.beginScoreEdit();
    await bag.saveScore(unchanged,unchanged.profile);
    assert.equal(bag.itemKey(bag.allItems[0]),lastKey);assert.equal(scoreEvents.length,version+1);
    await bag.saveScore(bag.beginScoreEdit(),Profile.create(0),[id]);
    assert.equal(first.vm.scoreOptions[first.vm.scoreOptionIndex].key,'recommend');
    assert.equal(recalculations,3);assert.equal(scoreEvents.length,version+2);
    assert.equal(Settings.load().profiles.length,0);
  } finally { onScore=undefined;flushScores=undefined;preferences.clear(); }
});

test('corrupt or unsupported settings remain unchanged and disable writes', async () => {
  for (const raw of ['{bad', '{"version":2,"revision":0,"activeId":"","profiles":[]}',
    '{"version":1,"revision":0,"activeId":"missing","profiles":[]}']) {
    preferences.set(Settings.KEY, raw);
    const state = Settings.load(); assert.match(state.warning, /损坏或版本不支持/);
    assert.deepEqual(Settings.active(state).weights, Profile.create(0).weights);
    await assert.rejects(Settings.save(Profile.create(0), state.revision), /原设置未覆盖/);
    assert.equal(preferences.get(Settings.KEY), raw);
  }
  preferences.clear();
});
test('score ordering uses full precision and breaks ties by relic level, with missing scores last', () => {
  const high = relic('high', [501202, 501222]);
  const low = relic('low', [501202]);
  const twin = relic('twin', [501202]);
  twin.level = 21;
  const unknown = relic('unknown', [999]);
  const zero = relic('zero', [501021]); zero.isLocked = true;
  const all = [unknown, twin, zero, high, low];
  const before = all.map(item => item.rawJson);
  const filter = new BackpackFilter(); filter.sort = 'score';
  assert.deepEqual(BackpackCatalog.filter(all, filter).map(item => item.instanceId), ['high', 'twin', 'low', 'zero', 'unknown']);
  filter.sort = 'score-ascending';
  assert.deepEqual(BackpackCatalog.filter(all, filter).map(item => item.instanceId), ['zero', 'twin', 'low', 'high', 'unknown']);
  filter.lockedOnly = true; assert.deepEqual(BackpackCatalog.filter(all, filter).map(item => item.instanceId), ['zero']);
  filter.lockedOnly = false; filter.keyword = 'twin'; assert.equal(BackpackCatalog.filter(all, filter)[0].instanceId, 'twin');
  assert.deepEqual(all.map(item => item.rawJson), before);
});
test('editor writes are bound to archive/generation; cancel and stale saves cannot change presets or UIIF', async () => {
  preferences.clear(); items = [relic('one', [501202, 501064])];
  const model = new BackpackViewModel(); await model.load(1);
  let edit = model.beginScoreEdit(); edit.profile.name = 'unsaved';
  assert.equal(preferences.size, 0); // Closing the editor never calls save.
  const before = items[0].rawJson;
  model.currentId = 2;
  await assert.rejects(model.saveScore(edit, Profile.create(1)), /档案或页面已改变/); assert.equal(preferences.size, 0);
  await model.load(1); edit = model.beginScoreEdit(); await model.load(1);
  await assert.rejects(model.saveScore(edit, Profile.create(1)), /档案或页面已改变/);
  const oldKey = model.itemKey(model.allItems[0]);
  edit = model.beginScoreEdit(); await model.saveScore(edit, Profile.create(1));
  const newKey = model.itemKey(model.allItems[0]);
  assert.notEqual(newKey, oldKey, 'the lazy row must bind the newly accepted score');
  close(model.allItems[0].score.value, 3.11 * 2 + 5.83 * 1.33);
  assert.equal(model.allItems[0].rawJson, before);
  await assert.rejects(model.saveScore(edit, Profile.create(2)), /已改变/);
  assert.equal(model.itemKey(model.allItems[0]), newKey, 'a rejected edit leaves the displayed row unchanged');
  edit = model.beginScoreEdit(); model.invalidate();
  await assert.rejects(model.saveScore(edit, Profile.create(0), [model.scoreSettings.activeId]), /档案或页面已改变/);
});
test('scoring labels distinguish anonymous presets from literal user names without altering serialized profiles', () => {
  const { labels, locale } = scoreSurface();
  const names = ['General', 'ATK-Dual Crit', 'HP-Dual Crit', 'DEF-Dual Crit', 'EM Build', 'Custom'];
  for (let i = 0; i < names.length; i++) {
    const profile = Profile.create(i), original = JSON.stringify(profile);
    const result = Scoring.calculate([501202], profile);
    assert.equal(result.displayPreset, i);
    assert.equal(result.profileName, Profile.PRESETS[i]);
    assert.equal(labels.profileName(profile), names[i]); assert.equal(labels.scoreName(result), names[i]);
    assert.equal(labels.scoreSummary(result), 'Score 6.2');
    assert.equal(JSON.stringify(profile), original);
    profile.name = Profile.PRESETS[i];
    assert.equal(labels.profileName(profile), profile.name);
    const named = Scoring.calculate([501202], profile);
    assert.equal(named.displayPreset, -1); assert.equal(labels.scoreName(named), profile.name);
  }
  assert.match(labels.scoreSummary(Scoring.calculate([], Profile.create(0))), /No substat records/);
  assert.match(labels.scoreSummary(Scoring.calculate([501202, 999999], Profile.create(0))), /Unknown.*999999/);
  const ids = [20, 22, 3, 2, 5, 8, 501201, 501201];
  assert.deepEqual(Array.from(labels.definedProperties(ids), id =>
    labels.subStat(id) + (labels.percentWeight(id) ? '%' : '')),
    ['CRIT Rate', 'CRIT DMG', 'HP%', 'HP', 'ATK', 'DEF', '#501201']);
  assert.equal(ids.length, 8);
  assert.equal(labels.subStatResource(501201),undefined);
  for(const field of Profile.PROPERTIES) assert.equal(labels.subStatResource(field),labels.subStat(field));
  const weapon = new BackpackItem();
  assert.equal(labels.refinements(weapon), 'Not provided');
  weapon.affixMap.set(41, 0); weapon.affixMap.set(42, 3);
  assert.equal(labels.refinements(weapon), '#41 → 1, #42 → 4');
  locale('zh_Hans');
  const result = Scoring.calculate([501202], Profile.create(1));
  assert.equal(labels.scoreSummary(result), '6.2 分'); assert.equal(labels.scoreName(result), '攻双暴');
});

test('the editor binds saved profiles by ID, keeps renamed text across languages and rejects obsolete callbacks', async () => {
  preferences.clear();
  const { Editor, locale } = scoreSurface();
  const first = await Settings.save(Profile.create(1), 0);
  const second = Profile.create(2); second.name = '通用';
  const settings = await Settings.save(second, first.revision);
  const editor = new Editor();
  editor.savedProfiles = settings.profiles;
  editor.initialProfile = settings.profiles.find(row => row.id === first.activeId);
  editor.aboutToAppear();
  const before = preferences.get(Settings.KEY), original = JSON.stringify(settings);
  assert.equal(editor.selectedIndex, 5, 'the saved copy wins over the matching built-in preset');
  assert.equal(editor.nameText, ''); assert.equal(editor.nameHint(), 'ATK-Dual Crit');
  assert.equal(editor.profileOptions[6].value, '通用');
  const oldRename = editor.renameAt(editor.draftRevision), oldWeight = editor.weightAt(2, editor.draftRevision);
  const oldDelete = editor.deleteAt(editor.draftRevision), oldPick = editor.selectAt(editor.draftRevision);
  oldRename('ATK-Dual Crit'); assert.equal(editor.draft.name, 'ATK-Dual Crit');
  locale('zh_Hans'); editor.refreshOptions();
  assert.equal(editor.profileOptions[1].value, '攻双暴'); assert.equal(editor.nameText, 'ATK-Dual Crit');
  oldPick(6); oldRename('late'); oldWeight(.3); oldDelete(); oldPick(1);
  assert.equal(editor.selectedIndex, 6); assert.equal(editor.draft.id, settings.activeId);
  assert.equal(editor.nameText, '通用'); assert.equal(editor.draft.weights[2], 0);
  assert.equal(editor.deletedIds.length, 0);
  editor.selectProfile(3);
  assert.equal(editor.draft.id, settings.activeId); assert.equal(editor.nameText, '');
  assert.deepEqual(editor.draft.weights, Profile.create(3).weights);
  editor.rename('My custom profile'); editor.setWeight(4, .71);
  assert.equal(editor.draft.preset, Profile.CUSTOM_PRESET); assert.equal(editor.draft.weights[4], .7);
  for (const bad of [-1, 7, NaN, 2.5]) { editor.setWeight(bad, .3); editor.selectProfile(bad); }
  for (const bad of [Infinity, NaN, -.1, 1.1]) editor.setWeight(4, bad);
  assert.equal(editor.draft.weights[4], .7); assert.equal(editor.draft.name, 'My custom profile');
  assert.equal(JSON.stringify(settings), original);
  assert.equal(preferences.get(Settings.KEY), before);
  let pending;
  editor.onConfirm = (draft, removed) => { pending = Settings.save(draft, settings.revision, removed); };
  editor.confirm(); await pending;
  const saved = Settings.load();
  assert.equal(saved.profiles.length, 2); assert.equal(saved.activeId, settings.activeId);
  assert.equal(Settings.active(saved).name, 'My custom profile');
  assert.equal(Settings.active(saved).weights[4], .7);
  assert.deepEqual(Object.keys(Settings.active(saved)).sort(), ['algorithm', 'id', 'name', 'preset', 'weights']);
});

test('new, cancel, delete and transient General remain staged until acceptance and report the actual active choice', async () => {
  preferences.clear();
  const { Editor, Page } = scoreSurface();
  const settings = await Settings.save(Profile.create(2), 0), before = preferences.get(Settings.KEY);
  const editor = new Editor();
  editor.savedProfiles = settings.profiles; editor.initialProfile = Settings.active(settings);
  editor.aboutToAppear();
  editor.stageDelete(); editor.stageDelete();
  assert.deepEqual(Array.from(editor.deletedIds), [settings.activeId]);
  assert.equal(editor.profiles.length, 0); assert.equal(settings.profiles.length, 1);
  editor.onCancel(); editor.aboutToDisappear();
  assert.equal(preferences.get(Settings.KEY), before);
  editor.aboutToAppear();
  assert.equal(editor.deletedIds.length, 0); assert.equal(editor.selectedIndex, 5);
  editor.addProfile(); editor.selectProfile(0);
  assert.equal(editor.creatingProfile, true); assert.equal(Profile.isTransientDefault(editor.draft), true);
  const notices = [];
  const page = Object.assign(new Page(), { vm: { scoreSettings: settings, async saveScore(edit, profile, deleted) {
    this.scoreSettings = await Settings.save(profile, edit.revision, deleted);
    return this.scoreSettings.revision !== edit.revision;
  } }, scoreEdit: settings, showSheet: true, sheetMode: 'score', available: () => true,
    refreshScoreRows() {}, toast: message => notices.push(message) });
  let pending;
  editor.onConfirm = (draft, deleted) => { pending = page.saveScore(draft, deleted); };
  editor.confirm(); await pending; assert.equal(preferences.get(Settings.KEY), before);
  assert.match(notices[0], /previous profile/);
  editor.aboutToAppear(); editor.stageDelete(); page.showSheet = true; editor.confirm(); await pending;
  assert.equal(Settings.load().profiles.length, 0); assert.equal(Settings.load().activeId, '');
  assert.equal(notices[1], 'Scoring profile applied');
  editor.warning = 'unsupported'; editor.onConfirm = () => assert.fail('cannot overwrite damaged settings');
  editor.addProfile(); editor.confirm();
});

test('all scoring locales use the same keys, placeholders and numeric stat resources', () => {
  const locales = ['base', ...Array.from(load('model/LocalePolicy').LocalePolicy.locales(), tag => tag.replace('-', '_'))];
  const base = scoreStrings('base');
  assert.equal(locales.length, 16);
  const signature = rows => rows.map(row => [row.name, row.value.match(/%[sd]/g) ?? []]);
  const labels = fs.readFileSync(path.join(root, 'components/BackpackLabels.ets'), 'utf8');
  const code = labels + editorSource + backpackPage;
  for (const item of base) assert.ok(code.includes('app.string.' + item.name), item.name);
  for (const tag of locales) {
    const rows = scoreStrings(tag);
    assert.deepEqual(signature(rows), signature(base), tag);
    assert.equal(new Set(rows.map(row => row.name)).size, rows.length);
    assert.ok(rows.every(row => row.value.trim().length > 0));
    if (!tag.startsWith('zh') && tag !== 'base') assert.ok(rows.every(row => !/\p{Script=Han}/u.test(row.value)), tag);
  }
  const details = backpackPage.slice(backpackPage.indexOf('  details() {'), backpackPage.indexOf('  sheetContent() {'));
  assert.doesNotMatch(details, /\p{Script=Han}|BackpackCatalog\.detail\(|purchasedStatNames\(/u);
  assert.doesNotMatch(editorSource, /\p{Script=Han}|BackpackScoreProfile\.(PRESETS|LABELS)/u);
  assert.match(editorSource, /BackpackLabels\.subStat\(BackpackScoreProfile\.PROPERTIES\[index\]\)/);
  assert.match(editorSource, /@Watch\('refreshOptions'\)/);
});

test('both pages use the scoring editor and the backpack refreshes score-aware list keys', () => {
  const source = fs.readFileSync(path.join(root, 'pages/BackpackPage.ets'), 'utf8');
  const character = fs.readFileSync(path.join(root, 'pages/CharacterPage.ets'), 'utf8');
  const editor = fs.readFileSync(path.join(root, 'components/ReliquaryScoreEditor.ets'), 'utf8');
  assert.match(source, /Button\(\$r\('app\.string\.ui_character_configure_score'\)/);
  assert.match(source, /\.onClick\(\(\) => this\.openScore\(\)\)/);
  assert.match(source, /ReliquaryScoreEditor\(/); assert.match(character, /ReliquaryScoreEditor\(/);
  assert.match(editor, /Slider\(\{ value: this\.draft\.weights\[index\], min: 0, max: 1, step: 0\.1 \}\)/);
  assert.match(source, /LazyForEach\(this\.source,[\s\S]*?this\.vm\.itemKey\(item\)/);
  assert.match(source, /BackpackLabels\.scoreSummary\(item\.score\)/);
  assert.match(source, /BackpackLabels\.scoreName\(item\.score\)/);
  assert.match(source, /await this\.vm\.saveScore\(edit, profile, deletedIds\)/);
});
