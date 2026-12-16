// Production ArkTS resolver, parser, exporter and calculator with mocked network/OS only.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const fixtures = JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures/character-skill-reference.json'), 'utf8'));
const preferences = new Map();
const fixtureUser = { hasCookie: () => true, roles: [{ gameUid:'100000049', region:'cn_gf01' }] };
const wiki = {
  getAvatars: async () => [],
  iconOfAvatar: () => '', cleanText: value => value, nameOfWeapon: id => `weapon ${id}`,
  avatarOf: id => id === 10000062 ? { quality: 105 } : undefined,
  weaponOf: id => id === 15501 ? { weaponType: 12 } : undefined,
  getWeapons: async () => [{ id: 11501, rankLevel: 5 }, { id: 11101, rankLevel: 1 }],
};
const mocks = {
  GameDataService: {},
  LocalizedGameDataService: {current: () => 'zh-Hans', names: async () => new Map()},
  ItemReferenceService: {},
  ApiClient: {}, ApiResponse: class {}, HoyolabClient: {}, DsSigner: {},
  AppLocaleService: { current: () => 'zh-Hans' },
  CharacterConstellationService: {
    load: async () => JSON.parse(fs.readFileSync(path.resolve(root, '../resources/rawfile/character/constellations.json'), 'utf8')).avatars,
  },
  RiskVerifier: {}, RiskControlError: class extends Error {},
  UserService: { getInstance: () => ({ getCurrentUser: () => fixtureUser, sessionRevision: () => 1, isSessionTransitionPending: () => false }) },
  Constants: { RegionUtil: { regionOfUid: () => 'cn_gf01' }, AppConstants: {} },
  HoyolabEndpoints: { gameRecordUrl: path => path }, Logger: { info() {}, warn() {} },
  PreferencesStore: { getString: (key, value) => preferences.get(key) ?? value,
    setString: (key, value) => preferences.set(key, value) },
  WikiMetaService: wiki, RiskUiHelper: {},
};
const cache = new Map();
function load(relative) {
  const file = path.resolve(root, relative.endsWith('.ets') ? relative : relative + '.ets');
  if (cache.has(file)) return cache.get(file).exports;
  const compiled = ts.transpileModule(fs.readFileSync(file, 'utf8').replace(/^@Observed\s*$/gm, ''), {
    fileName: file.replace(/\.ets$/, '.ts'), compilerOptions: {
      module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022,
    }, reportDiagnostics: true,
  });
  assert.equal(compiled.diagnostics.length, 0, file);
  const module = { exports: {} }; cache.set(file, module);
  const requireLocal = name => {
    const key = path.basename(name);
    if (key === 'Constants') return mocks.Constants;
    if (key === 'RiskVerifier') return { RiskVerifier: mocks.RiskVerifier, RiskControlError: mocks.RiskControlError };
    if (mocks[key]) return { [key]: mocks[key] };
    return load(path.resolve(path.dirname(file), name));
  };
  vm.runInThisContext('(function(require,module,exports){' + compiled.outputText + '\n})', { filename: file })(requireLocal, module, module.exports);
  return module.exports;
}
const { CharacterService } = load('service/CharacterService');
const { SkillLevelService: skills } = load('service/SkillLevelService');
const { AvatarSkillCatalog } = load('model/AvatarSkillReference');
const { PromoteState } = load('model/PromoteState');
const { CharacterExportLabels, CharacterExportService } = load('service/CharacterExportService');
const { ReliquaryScore } = load('common/ReliquaryScore');
const { CharacterListItem } = load('model/CharacterData');
const { CharacterViewModel, CharacterSortKind } = load('viewmodel/CharacterViewModel');
const { CharacterFilterKind, CharacterFilterToken } = load('viewmodel/CharacterFilter');
const { CalculateService, CalAvatarDelta } = load('service/CalculateService');
const service = CharacterService.getInstance();
const parse = raw => service.parseDetail(raw);

test('character rows distinguish an explicit C0 from absent and invalid constellation data', () => {
  const count = raw => service.parseListItem({ id: 10000002, actived_constellation_num: raw }).activedConstellationNum;
  for (const value of [undefined, null, '', ' ', false, -1, 7, 2.5]) assert.equal(count(value), -1);
  for (const value of [0, '0', 2, '6']) assert.equal(count(value), Number(value));
});
const reference = id => fixtures.avatars.find(avatar => avatar.id === id);
function character(id, count, levels) {
  const ref = reference(id);
  return parse({ base: { id, name: ref.name, level: 80, actived_constellation_num: count },
    skills: ref.skills.map((skill, index) => ({ skill_id: skill.id, skill_type: 1, level: levels[index] })),
    constellations: ref.talents.map((talent, index) => ({ id: talent.id, is_actived: index < count })),
    weapon: { id: 11501, level: 80, rarity: 5, affix_level: 1, promote_level: 6 },
  });
}

test('roster tiles reuse skill projections, distinguish C0, unknown, equipment changes and unsupported depots', () => {
  const model = new CharacterViewModel();
  const row = service.parseListItem({id:10000002,name:'神里绫华',fetter:9,level:80,actived_constellation_num:0,
    weapon:{id:11502,level:80,affix_level:2}});
  const weaponOf=wiki.weaponOf,resolve=skills.resolve;
  let names=0,resolutions=0,language='原名';
  wiki.weaponOf=id=>{names++;return {name:language+id,icon:'icon_'+id};};
  skills.resolve=detail=>{resolutions++;return resolve(detail);};
  try {
    const before=model.gridSummary(row,1);
    assert.equal(before.constellation,'0');assert.equal(before.friendship,'9');
    assert.equal(before.weaponId,11502);assert.equal(before.weaponLevel,'80');
    assert.deepEqual([before.normal,before.skill,before.burst],['—','—','—']);
    assert.equal(resolutions,0);
    const detail=character(row.id,3,[6,9,11]);
    detail.fetter=10;detail.skills.reverse();
    model.detailMap=new Map([[row.id,detail]]);
    const first=model.gridSummary(row,1);
    assert.equal(first.constellation,'3');assert.equal(first.friendship,'10');
    assert.deepEqual([first.normal,first.skill,first.burst],['6','9','11']);
    assert.deepEqual([first.weaponId,first.weaponLevel,first.refinement],[11501,'80','1']);
    assert.notEqual(before.key,first.key);
    model.detailMap=new Map([...model.detailMap,[10000046,character(10000046,1,[7,8,8])]]);
    for(let index=0;index<500;index++)assert.equal(model.gridSummary(row,1),first);
    assert.equal(resolutions,1);assert.equal(names,2);
    assert.equal('detail' in first || 'skills' in first || 'reliquaries' in first,false);
    const changed=character(row.id,3,[6,9,11]);changed.weapon.id=11502;
    model.detailMap=new Map([[row.id,changed]]);
    const swapped=model.gridSummary(row,1);
    assert.notEqual(swapped.key,first.key);assert.equal(swapped.weaponLevel,first.weaponLevel);
    assert.equal(swapped.weaponIcon,'icon_11502');assert.equal(swapped.weaponName,'原名11502');
    language='translated';assert.equal(model.gridSummary(row,2).weaponName,'translated11502');
    const conflict=character(row.id,3,[6,9,11]);conflict.constellations[0].isActived=false;
    model.detailMap=new Map([[row.id,conflict]]);
    assert.equal(model.gridSummary(row,2).constellation,'?');
    model.detailMap=new Map([[row.id,parse({base:{id:row.id},weapon:null})]]);
    const empty=model.gridSummary(row,2);
    assert.equal(empty.unequipped,true);assert.equal(empty.weaponId,0);
    const traveler=service.parseListItem({id:10000005});
    model.detailMap=new Map([[traveler.id,parse({base:{id:traveler.id,skill_depot_id:504},
      skills:detail.skills.map(skill=>({skill_id:skill.skillId,level:skill.level}))})]]);
    const unknown=model.gridSummary(traveler,2);
    assert.equal(unknown.constellation,'?');assert.equal(unknown.unequipped,false);
    assert.equal(unknown.friendship,'—');assert.equal(unknown.weaponId,0);
    assert.deepEqual([unknown.normal,unknown.skill,unknown.burst],['—','—','—']);
  } finally {wiki.weaponOf=weaponOf;skills.resolve=resolve;}
});

test('constellation projection is shared only within one account, archive, detail and locale snapshot', async () => {
  const { CharacterConstellationViewModel } = load('viewmodel/CharacterConstellationViewModel');
  const view = new CharacterConstellationViewModel();
  const detail = character(10000022, 2, [8, 8, 8]);
  const metadata = [{ i: 'UI_Talent_S_Venti_01', n: '弦发的苍风', d: 'base' }];
  const rows = (owner = '100000001:0:', snapshot = detail, revision = 1, locale = 1, meta = metadata) =>
    view.rows(snapshot, meta, revision, locale, owner);
  const before = rows();
  assert.equal(rows(), before);
  await view.load();
  const loaded = rows();
  assert.notEqual(loaded, before);
  assert.equal(rows(), loaded);
  assert.match(loaded[0].specialDescription, /飓风箭/);
  assert.notEqual(rows('100000002:0:'), loaded);
  const archived = rows('100000002:7:100000001');
  assert.equal(rows('100000002:7:100000001'), archived);
  assert.notEqual(rows('100000002:8:100000001'), archived);
  const live = rows();
  assert.notEqual(rows(undefined, character(10000022, 2, [8, 8, 8])), live);
  const refreshed = rows();
  assert.notEqual(rows(undefined, detail, 2), refreshed);
  const current = rows();
  const translated = rows(undefined, detail, 1, 2);
  assert.notEqual(translated, current);
  assert.equal(translated[0].localeRevision, 2);
  assert.notEqual(rows(undefined, detail, 1, 2, metadata.slice()), translated);
  const cached = rows();
  view.releaseRows();
  assert.notEqual(rows(), cached);
  const detached = rows();
  view.invalidate();
  assert.notEqual(rows(), detached);
});

test('pinned catalog preserves all 122 source identities, group IDs and constellation rules', () => {
  assert.equal(fixtures.commit, 'fb3e2692579495c6b181403da01fde1e5b8f9193');
  assert.equal(AvatarSkillCatalog.profiles.length, 122);
  for (const ref of fixtures.avatars) {
    assert.match(ref.sha, /^[a-f0-9]{40}$/);
    const profile = AvatarSkillCatalog.profiles.find(value => value.avatarId === ref.id);
    assert.deepEqual(profile.skills.map(value => [value.skillId, value.groupId, value.kind]),
      ref.skills.map(value => [value.id, value.group, value.kind]));
    assert.deepEqual(profile.constellations.map(value => [value.id, value.extraLevel]),
      ref.talents.map(value => [value.id, value.level]));
    assert.equal(profile.normalAttackExtra, ref.bonus);
  }
});
test('the committed source fixture regenerates the exact reference and covers every shipped combat skill',()=>{
  const build=require('node:child_process').spawnSync(process.platform==='win32'?'python':'python3',
    ['-B','scripts/generate-character-skill-reference.py','--check-generated'],{
      cwd:path.resolve(__dirname,'..'),encoding:'utf8'});
  assert.equal(build.status,0,build.stderr);
  const dir=path.join(root,'../resources/rawfile/metadata');
  const files=fs.readdirSync(dir).filter(name=>/^avatar_skill_.+\.json$/.test(name));
  assert.equal(files.length,15);
  const bundled=new Map(JSON.parse(fs.readFileSync(path.join(dir,'avatar_meta.json'),'utf8')).map(a=>[a.id,a]));
  for(const file of files){
    const {avatars}=JSON.parse(fs.readFileSync(path.join(dir,file),'utf8'));
    assert.deepEqual(Object.keys(avatars).map(Number),fixtures.avatars.map(a=>a.id),file);
    for(const actor of fixtures.avatars){
      const current=avatars[String(actor.id)];
      for(const ref of actor.skills){
        const match=current.filter(skill=>skill.id===ref.id&&skill.groupId===ref.group&&skill.icon===ref.icon);
        assert.equal(match.length,1,file+' '+actor.id+' '+ref.kind);
        assert.ok(match[0].levels.length>1);
      }
    }
  }
  for(const [id,extra] of [[10000136,[3,3,0]],[10000137,[3,3,0]],[10000140,[0,3,3]],[10000143,[0,3,3]]]){
    const atThree=id===10000137?[3,0,0]:[0,3,0];
    const third=skills.resolve(character(id,3,atThree.map(level=>level+8)));
    assert.deepEqual(third.map(row=>row.extraLevel),atThree);
    assert.deepEqual(third.map(row=>row.baseLevel),[8,8,8]);
    const actor=character(id,5,extra.map(level=>level+8));
    const resolved=skills.resolve(actor);
    assert.deepEqual(resolved.map(row=>row.baseLevel),[8,8,8]);
    assert.deepEqual(resolved.map(row=>row.extraLevel),extra);
    for(const row of resolved){
      const meta=bundled.get(id).skills.find(s=>s.i===row.icon && s.n===row.name);
      assert.ok(meta,id+' '+row.name);
      assert.equal(skills.forMetaSkill(actor,meta).skillId,row.skillId);
    }
  }
});
test('reordered combat skills and extra sprint do not change identity or base/extra split', () => {
  const detail = character(10000002, 3, [6, 9, 11]);
  detail.skills = [detail.skills[2], { skillId: 10013, level: 1, skillType: 1 }, detail.skills[0], detail.skills[1]];
  detail.constellations.reverse();
  assert.deepEqual(skills.resolve(detail).map(value => [value.skillId, value.baseLevel, value.extraLevel, value.displayLevel]),
    [[10024, 6, 0, 6], [10018, 9, 0, 9], [10019, 8, 3, 11]]);
  assert.equal(skills.forMetaSkill(detail, { n: '神里流·霜灭', i: 'Skill_E_Ayaka', k: 'Q' }).skillId, 10019);
  const translated = { n: 'Kamisato Art: Soumetsu', canonicalName: '神里流·霜灭', i: 'Skill_E_Ayaka', k: 'Q' };
  assert.equal(skills.forMetaSkill(detail, translated).skillId, 10019);
  assert.equal(skills.kindOfMetaSkill(detail, translated), 'Q');
  assert.equal(skills.forMetaSkill(detail, { ...translated, canonicalName: 'unrelated' }), undefined);
  assert.equal(skills.forMetaSkill(detail, { n: 'unrelated', i: 'Skill_E_Ayaka', k: 'Q' }), undefined);
});
test('old compact jump ordering cannot shift Ororon/Citlali A/E identity', () => {
  const metadata = JSON.parse(fs.readFileSync(path.join(root, '../resources/rawfile/metadata/avatar_meta.json'), 'utf8'));
  for (const id of [10000105, 10000107]) {
    const detail = character(id, 0, [6, 9, 8]);
    const rows = metadata.find(avatar => avatar.id === id).skills;
    assert.equal(skills.kindOfMetaSkill(detail, rows[0]), 'X');
    assert.equal(skills.forMetaSkill(detail, rows[0]), undefined);
    assert.equal(skills.kindOfMetaSkill(detail, rows[1]), 'A');
    assert.equal(skills.forMetaSkill(detail, rows[1]).baseLevel, 6);
    assert.equal(skills.kindOfMetaSkill(detail, rows[2]), 'E');
    assert.equal(skills.forMetaSkill(detail, rows[2]).baseLevel, 9);
  }
});
test('C3/C5 normal-attack, skill, burst variants and Tartaglia passive follow metadata', () => {
  for (const [id, count, levels, expected] of [
    [10000002, 5, [6, 12, 11], [0, 3, 3]],
    [10000033, 3, [7, 12, 8], [1, 3, 0]],
    [10000033, 5, [7, 12, 11], [1, 3, 3]],
    [10000087, 3, [9, 9, 8], [3, 0, 0]],
    [10000087, 5, [9, 9, 11], [3, 0, 3]],
    [10000084, 5, [9, 9, 11], [3, 0, 3]],
  ]) {
    const result = skills.resolve(character(id, count, levels));
    assert.deepEqual(result.map(value => value.extraLevel), expected);
    assert.deepEqual(result.map(value => value.baseLevel), [6, 9, 8]);
  }
});
test('unknown IDs, traveler variants, duplicate talents and conflicting activation stay unknown', () => {
  for (const id of [10000005, 10000007, 19999999]) {
    assert.deepEqual(skills.referenceSkills(id), []);
    assert.deepEqual(skills.resolve(parse({ base: { id, skill_depot_id: 504 }, skills: [{ skill_id: 1, level: 9 }] })), []);
  }
  assert.deepEqual(skills.referenceSkills(10000002, 999), []);
  assert.deepEqual(skills.resolve(parse({ base: { id: 10000002, skill_depot_id: 'invalid' } })), []);
  assert.equal(skills.resolve(parse({ base: { id: 10000002 }, skills: [{ skill_id: 10024, level: true }] }))[0].displayLevel, -1);
  const detail = character(10000002, 3, [6, 9, 11]);
  detail.skills.push(detail.skills[0]);
  assert.equal(skills.resolve(detail)[0].displayLevel, -1);
  detail.constellations[2].isActived = false;
  assert.equal(skills.resolve(detail)[2].baseLevel, -1);
  detail.constellations[2].id = 999;
  assert.equal(skills.resolve(detail)[2].extraLevel, -1);
  const unknown = parse({ base: { id: 10000002 }, skills: [{ skill_id: 10019, level: 11 }] });
  assert.equal(skills.resolve(unknown)[2].displayLevel, 11);
  assert.equal(skills.resolve(unknown)[2].baseLevel, -1);
  assert.match(skills.formatSkill(skills.resolve(unknown)[2]), /基础\/加成未知/);
});
test('weapon ascension parsing preserves absence, strict boundaries and low-rarity caps', () => {
  for (const raw of [undefined, null, '', ' ', false, -1, 7, 'NaN', 1.5]) assert.equal(PromoteState.parse(raw), -1);
  for (const [level, promotes] of [[20, [0, 1]], [40, [1, 2]], [50, [2, 3]], [60, [3, 4]], [70, [4, 5]], [80, [5, 6]], [90, [6]]]) {
    for (const promote of promotes) assert.equal(parse({ base: { id: 1 }, weapon: { id: 1, level, rarity: 5, promote_level: promote } }).weapon.promoteLevel, promote);
    assert.equal(parse({ base: { id: 1 }, weapon: { id: 1, level, rarity: 5 } }).weapon.promoteLevel, -1);
  }
  assert.equal(PromoteState.validWeapon(70, 4, 1), true);
  assert.equal(PromoteState.validWeapon(70, 5, 1), false);
  assert.equal(PromoteState.validWeapon(81, 5, 5), false);
  assert.equal(PromoteState.validWeapon(1, 1, 5), false);
  assert.equal(parse({ base: { id: 1 } }).weapon.equipmentState, 'unknown');
  assert.equal(parse({ base: { id: 1 }, weapon: null }).weapon.equipmentState, 'unequipped');
});
test('equipped weapon details preserve recorded fields, use the exact local ascension and never guess a refinement', async () => {
  const metadata = path.resolve(root, '../resources/rawfile/metadata');
  const catalog = JSON.parse(fs.readFileSync(path.join(metadata, 'weapon_meta.json'), 'utf8'));
  const weapon = (overrides = {}) => parse({ base: { id: 10000002 }, weapon: {
    id: 11501, level: 80, rarity: 5, promote_level: 5, affix_level: 1, ...overrides,
  } }).weapon;
  const original = { getWeapons: wiki.getWeapons, weaponOf: wiki.weaponOf };
  const reads = [];
  mocks.GameDataService.readMetadataFile = async file => {
    reads.push(file); return fs.readFileSync(path.join(metadata, file), 'utf8');
  };
  wiki.getWeapons = async () => catalog;
  wiki.weaponOf = id => {
    const entry = catalog.find(row => row.id === id);
    return entry && { ...entry, secondaryProperty: entry.growCurves[1]?.t || 0 };
  };
  try {
    const { CharacterWeaponViewModel } = load('viewmodel/CharacterWeaponViewModel');
    const model = new CharacterWeaponViewModel();
    const recorded = weapon({ main_property: { property_type: 4, value: '777' },
      sub_property: { property_type: 'FIGHT_PROP_PHYSICAL_ADD_HURT', value: '0.0%' } });
    const before = JSON.stringify(recorded);
    await model.load(recorded);
    assert.equal(model.display.mainValue, '777');assert.equal(model.display.subValue, '0.0%');
    assert.equal(model.display.mainCalculated || model.display.subCalculated, false);
    assert.equal(JSON.stringify(recorded), before);
    const falcon = wiki.weaponOf(11501);
    assert.equal(model.display.affixText, falcon.affixDesc[0]);
    for (const overrides of [{promote_level:undefined}, {promote_level:4}, {level:91}, {rarity:4}]) {
      await model.load(weapon(overrides));
      assert.equal(model.display.mainValue, '');assert.equal(model.display.subValue, '');
    }
    assert.deepEqual(reads, [], 'complete or unverifiable snapshots do not request either curve table');
    for (const [stage, expected] of [[5,'590'], [6,'621']]) {
      await model.load(weapon({ promote_level:stage, affix_level:5 }));
      assert.equal(model.display.ascension,stage);assert.equal(model.display.mainValue,expected);
      assert.equal(model.display.subType,'30');assert.equal(model.display.subValue,'+37.7%');
      assert.ok(model.display.mainCalculated && model.display.subCalculated);
      assert.equal(model.display.affixText,falcon.affixDesc[4]);
    }
    await model.load(weapon({affix_level:0, main_property:{property_type:4,value:'001'}}));
    assert.equal(model.display.mainValue,'001');assert.equal(model.display.mainCalculated,false);
    assert.equal(model.display.subValue,'+37.7%');assert.equal(model.display.affixText,'');
    await model.load(weapon({sub_property:{property_type:'FIGHT_PROP_PHYSICAL_ADD_HURT',value:''}}));
    assert.equal(model.display.subValue,'+37.7%');assert.equal(model.display.subCalculated,true);
    await model.load(weapon({sub_property:{property_type:'FIGHT_PROP_ATTACK_PERCENT',value:''}}));
    assert.equal(model.display.subValue,'');assert.equal(model.display.subCalculated,false);
    await model.load(weapon({id:11101,rarity:1,level:70,promote_level:4,affix_level:0}));
    assert.ok(Number(model.display.mainValue)>0);assert.equal(model.display.subValue,'');
    assert.equal(model.display.affixText,'');assert.equal(model.display.refinement,0);
    assert.deepEqual(reads,['WeaponCurve.json','WeaponPromote.json']);
    const gate=Promise.withResolvers();
    wiki.getWeapons=()=>gate.promise;
    const stale=model.load(weapon());
    wiki.getWeapons=async()=>catalog;
    await model.load(weapon({id:99999,name:'snapshot only',main_property:{value:'123'}}));
    gate.resolve(catalog);await stale;
    assert.equal(model.display.name,'snapshot only');assert.equal(model.display.mainValue,'123');
    assert.equal(model.display.affixText,'');assert.equal(model.loading,false);
    const leaving=model.load(weapon());model.invalidate();await leaving;
    assert.equal(model.display.id,0);assert.equal(model.loading,false);
    wiki.getWeapons=async()=>{throw Error('metadata unavailable');};
    await model.load(recorded);assert.equal(model.display.mainValue,'777');assert.equal(model.display.subValue,'0.0%');
  } finally { Object.assign(wiki, original);delete mocks.GameDataService.readMetadataFile; }
});
test('clipboard projections use exact weapon curves only for absent values and keep the raw snapshot intact', async () => {
  const metadata = path.resolve(root, '../resources/rawfile/metadata');
  const falcon = JSON.parse(fs.readFileSync(path.join(metadata, 'weapon_meta.json'), 'utf8')).find(row => row.id === 11501);
  const saved = { getWeapons: wiki.getWeapons, weaponOf: wiki.weaponOf };
  const original = mocks.GameDataService.readMetadataFile;
  mocks.GameDataService.readMetadataFile = async file => fs.readFileSync(path.join(metadata, file), 'utf8');
  let loads = 0;
  wiki.getWeapons = async () => { loads++; return [falcon]; };
  wiki.weaponOf = id => id === falcon.id ? { ...falcon, secondaryProperty: 30 } : undefined;
  const projection = (name, override) => parse({base:{id:10000002,name},weapon:{
    id:11501,level:20,promote_level:0,rarity:5,affix_level:1,...override,
  }});
  const sample = [
    projection('before', {}), projection('after', {promote_level:1,
      sub_property:{property_type:'FIGHT_PROP_PHYSICAL_ADD_HURT',value:''}}),
    projection('known', { main_property:{property_type:4,value:'001'}, sub_property:{property_type:30,value:'0.0%'} }),
    projection('mixed', {main_property:{value:'777'}}),
    projection('unknown', {promote_level:undefined, affix_level:undefined}),
    projection('mismatch', {rarity:3}), projection('other', {id:99999}),
    projection('types', {main_property:{property_type:3}, sub_property:{property_type:23}}),
    projection('symbols', {main_property:{property_type:3}, sub_property:{property_type:'FIGHT_PROP_ATTACK_PERCENT'}}),
  ];
  const before = JSON.stringify(sample);
  const labels = Object.assign(new CharacterExportLabels(), {calculated:'local curve',main:'Main',unknownLevel:'?',friendship:'Friendship'});
  const model = new CharacterViewModel();
  model.selectedId = sample[0].id;
  const calls = [];
  try {
    const text = await model.beginTextExport(() => true).text(sample, (type,relic) => {
      calls.push([type,relic]); return type;
    }, labels);
    const rows = text.split('\n\n// =====================\n');
    assert.equal(loads,1,'a batch should request metadata once');
    assert.equal(rows.length,sample.length);
    assert.match(rows[0],/before .*Friendship/);
    assert.match(rows[0],/\[4: 133\] · local curve/);
    assert.match(rows[1],/\[4: 164\] · local curve/);
    assert.match(rows[1],/\[30: \+15\.9%\] · local curve/);
    assert.match(rows[2],/\[4: 001\]\n\/\/ \[30: 0\.0%\]/);
    assert.doesNotMatch(rows[2],/local curve/);
    assert.match(rows[3],/\[Main: 777\]\n\/\/ \[30: \+15\.9%\] · local curve/);
    assert.match(rows[4],/❖\?, 突破未知/);
    for (const row of rows.slice(4)) assert.doesNotMatch(row,/local curve|\/\/ \[\d+:/);
    assert.deepEqual(calls,[['4',false],['30',false]]);
    assert.equal(JSON.stringify(sample),before);
    wiki.getWeapons=async()=>{throw Error('missing table');};
    const fallback=await model.beginTextExport(()=>true).text([sample[3]],type=>type,labels);
    assert.match(fallback,/\[Main: 777\]/);assert.doesNotMatch(fallback,/local curve/);
    const block=Promise.withResolvers();
    wiki.getWeapons=()=>block.promise;
    const old=model.beginTextExport(()=>true).text(sample,type=>type,labels);
    model.detailMap=new Map(model.detailMap);block.resolve([falcon]);
    assert.equal(await old,'','a refreshed snapshot invalidates the entire export');
  } finally {
    Object.assign(wiki,saved);mocks.GameDataService.readMetadataFile=original;
  }
});
test('text export labels base plus bonus, exact promotion and unknown equipment without inventing stats', () => {
  const detail = character(10000002, 3, [6, 9, 11]);
  let text = CharacterExportService.buildExportText(detail, type => type);
  assert.match(text, /A Lv\.6, E Lv\.9, Q Lv\.8\+3/);
  assert.match(text, /突破6/);
  assert.doesNotMatch(text, /Lv\.14/);
  detail.weapon.promoteLevel = -1;
  assert.match(CharacterExportService.buildExportText(detail, type => type), /突破未知/);
  text = CharacterExportService.buildExportText(parse({ base: { id: 10000005 }, weapon: null }), type => type);
  assert.match(text, /C\?/); assert.match(text, /天赋映射未知/); assert.match(text, /武器：未装备/);
  assert.match(CharacterExportService.buildExportText(parse({ base: { id: 10000005 } }), type => type), /装备信息未知/);
});
test('character stats and exported text preserve separate game-record values, signs and final-only snapshots', () => {
  const detail = parse({ base: { id: 10000002 }, selected_properties: [
    { property_type: 2000, base: ' 12000 ', add: '3456', final: '15456' },
    { property_type: 'FIGHT_PROP_CUR_ATTACK', base: 800, add: '+700', final: '1500' },
    { property_type: 2002, base: '800', add: '-24', final: '776' },
    { property_type: 20, base: '5.0%', add: '7.8%', final: '12.8%' },
    { property_type: 22, base: '50.0%', add: ' ' },
    { property_type: 28, base: 0, add: 0 },
    { property_type: 81, final: '15.0%' },
    { property_type: 23, final: '151.8%', add: '51.8%' },
    { property_type: 80, base: null, add: false },
  ] });
  const expected = [
    ['12000', ' + 3456'], ['800', ' + 700'], ['800', ' - 24'], ['5.0%', ' + 7.8%'],
    ['50.0%', ''], ['0', ' + 0'], ['15.0%', ''], ['151.8%', ''], ['—', ''],
  ];
  assert.deepEqual(detail.selectedProperties.map(p => [p.displayValue, p.displayAddition]), expected);
  const text = CharacterExportService.buildExportText(detail, (type, relic) => {
    assert.equal(relic, false);
    return type;
  });
  assert.deepEqual(text.split('\n').filter(line => line.startsWith('// [')),
    expected.map(([base, add], i) => `// [${detail.selectedProperties[i].propertyType}: ${base}${add}]`));
  assert.equal(detail.selectedProperties[0].final, '15456', 'the raw final remains available');
});
test('artifact exports match card labels and include the initial roll exactly once without adding extra signs', () => {
  const detail = parse({ base: { id: 10000002 }, weapon: { id: 11501, main_property: { property_type: 4, value: '674' } },
    relics: [{ id: 88543, pos: 1, level: 20, rarity: 5, main_property: { property_type: 2, value: '4780' },
      sub_property_list: [
        { property_type: 20, value: '+11.7%', times: '2' },
        { property_type: 5, value: '19', times: 0 },
        { property_type: 22, value: '7.8%' },
      ] }] });
  const text = CharacterExportService.buildExportText(detail, (type, relic) => (relic ? 'relic-' : 'stat-') + type);
  assert.ok(text.includes('// [stat-4: 674]'));
  assert.ok(text.includes('// 🌷 relic-2: 4780 [☆5 +20'));
  assert.ok(text.includes('// [relic-20: +11.7% ❸][relic-5: 19 ❶][relic-22: 7.8%]\n'));
  assert.deepEqual(detail.reliquaries[0].subProperties.map(p => p.rollCount), [3, 1, 0]);
  for (const times of [5, null, false, ' ', -1, 1.5, 6, 65535]) {
    const sample = parse({ base: { id: 10000002 }, relics: [
      { sub_property_list: [{ property_type: 20, value: '18.7%', times }] },
    ] });
    const sub = sample.reliquaries[0].subProperties[0];
    assert.equal(sub.rollCount, times === 5 ? 6 : 0);
    const exported = CharacterExportService.buildExportText(sample, type => type);
    assert.ok(exported.includes(times === 5 ? '// [20: 18.7% ❻]' : '// [20: 18.7%]'));
  }
});
test('character scoring sums unrounded relics and the export uses the selected weights', () => {
  const sub_property_list = [{ property_type: 28, value: '1' }, { property_type: 20, value: '3.1%' }];
  const detail = parse({ base: { id: 10000002 }, relics: [{ id: 1, sub_property_list }, { id: 2, sub_property_list }] });
  const weights = [0, 0, 0, 0, .2, 0, 0];
  assert.equal(ReliquaryScore.totalForCharacter(detail, weights).toFixed(1), '0.1');
  assert.match(CharacterExportService.buildExportText(detail, type => type, weights), /评分: 0\.1 分/);
  assert.match(CharacterExportService.buildExportText(detail, type => type), /评分: 6\.2 分/);
});
test('recommended scoring reads the special energy of Mavuika and Skirk', () => {
  const relics = [{ sub_property_list: [{ property_type: 'FIGHT_PROP_CHARGE_EFFICIENCY', value: '5.2%' }] }];
  for (const id of [10000106, 10000114]) {
    const detail = parse({ base: { id }, relics });
    assert.equal(ReliquaryScore.totalForCharacter(detail), 0);
  }
  const detail = parse({ base: { id: 10000002 }, relics });
  assert.ok(ReliquaryScore.totalForCharacter(detail) > 0);
});
test('detail fetch and cache retain all recommendation slots, relic set ID and raw roll counts', async () => {
  const uid = '100000049';
  const id = 10000049;
  const raw = {
    base: { id, name: '宵宫' },
    selected_properties: [{ property_type: 2001, base: '800', add: '700', final: '1500' }],
    recommend_relic_property: {
      recommend_properties: {
        sand_main_property_list: [6, 'FIGHT_PROP_ELEMENT_MASTERY'],
        goblet_main_property_list: [40],
        circlet_main_property_list: ['FIGHT_PROP_CRITICAL_HURT'],
        sub_property_list: [20, 'FIGHT_PROP_CRITICAL_HURT', 6],
      },
      special_energy_type: 'NONE',
    },
    relics: [{
      id: 88543, pos: 1, set: { id: '15019', name: '追忆之注连' },
      sub_property_list: [
        { property_type: 20, value: '11.7%', times: 2 },
        { property_type: 5, value: '19', times: 0 },
      ],
    }],
  };
  const fixturesService = new CharacterService();
  fixturesService.postJson = async () => ({ success: true, retcode: 0, data: { list: [raw] } });
  const [fresh] = await fixturesService.fetchDetail(uid, [id]);
  const [cached] = new CharacterService().getCachedDetails(uid);
  for (const detail of [fresh, cached]) {
    assert.deepEqual(detail.recommend.sandMainProperties, ['6', 'FIGHT_PROP_ELEMENT_MASTERY']);
    assert.deepEqual(detail.recommend.gobletMainProperties, ['40']);
    assert.deepEqual(detail.recommend.circletMainProperties, ['FIGHT_PROP_CRITICAL_HURT']);
    assert.deepEqual(detail.recommend.subProperties, ['20', 'FIGHT_PROP_CRITICAL_HURT', '6']);
    assert.equal(detail.recommend.energyType, 'NONE');
    assert.equal(detail.reliquaries[0].setId, 15019);
    assert.equal(detail.reliquaries[0].setName, '追忆之注连');
    assert.deepEqual(detail.reliquaries[0].subProperties.map(property => property.times), [2, 0]);
    const exported = CharacterExportService.buildExportText(detail, type => type);
    assert.ok(exported.includes('// [2001: 800 + 700]'));
    assert.ok(exported.includes('// [20: 11.7% ❸][5: 19 ❶]'));
  }
  preferences.set('character.details.100000048', JSON.stringify([{
    base: { id: 10000048 }, relics: [{ id: 88543, set: { name: '追忆之注连' } }],
  }]));
  const [legacy] = fixturesService.getCachedDetails('100000048');
  assert.deepEqual(legacy.recommend.sandMainProperties, []);
  assert.deepEqual(legacy.recommend.gobletMainProperties, []);
  assert.deepEqual(legacy.recommend.circletMainProperties, []);
  assert.equal(legacy.reliquaries[0].setId, 0);
  assert.equal(legacy.reliquaries[0].setName, '追忆之注连');
});
test('character tokens parse only Windows presets, suggest in Windows order and exclude committed selections', () => {
  const all = CharacterFilterToken.suggestions('', []);
  assert.equal(CharacterFilterToken.LIMIT, 5);
  assert.deepEqual(all.map(token => [token.kind, token.value, token.label]), [
    [CharacterFilterKind.Quality, '4', '四星'], [CharacterFilterKind.Quality, '5', '五星'],
    [CharacterFilterKind.Quality, '105', '限定五星'],
    [CharacterFilterKind.Weapon, '1', '单手剑'], [CharacterFilterKind.Weapon, '10', '法器'],
    [CharacterFilterKind.Weapon, '11', '双手剑'], [CharacterFilterKind.Weapon, '12', '弓'],
    [CharacterFilterKind.Weapon, '13', '长柄武器'],
    [CharacterFilterKind.Element, 'Pyro', '火'], [CharacterFilterKind.Element, 'Hydro', '水'],
    [CharacterFilterKind.Element, 'Dendro', '草'], [CharacterFilterKind.Element, 'Electro', '雷'],
    [CharacterFilterKind.Element, 'Anemo', '风'], [CharacterFilterKind.Element, 'Cryo', '冰'],
    [CharacterFilterKind.Element, 'Geo', '岩'],
  ]);
  for (const token of all) {
    const parsed = CharacterFilterToken.fromText(`  ${token.label}\t`);
    assert.deepEqual(parsed, token);
  }
  assert.deepEqual(CharacterFilterToken.suggestions(' 星 ', [new CharacterFilterToken(CharacterFilterKind.Quality, '5', 'translated label')])
    .map(token => token.value), ['4', '105']);
  assert.deepEqual(CharacterFilterToken.suggestions('剑', []).map(token => token.value), ['1', '11']);
  assert.deepEqual(CharacterFilterToken.suggestions('Kamisato', []), []);
  assert.equal(CharacterFilterToken.fromText(' \t\n '), undefined);
  for (const text of ['三星', '5星', 'Pyro', 'ayAKA', '元素精通']) {
    const parsed = CharacterFilterToken.fromText(text);
    assert.deepEqual([parsed.kind, parsed.value, parsed.label], [CharacterFilterKind.Name, text, text]);
  }
  const fresh = CharacterFilterToken.suggestions('', []);
  fresh.shift();
  assert.equal(CharacterFilterToken.suggestions('', [])[0].label, '四星');
});
test('character list combines committed name tokens with OR and separate filter groups with AND', () => {
  const model = new CharacterViewModel();
  const amber = Object.assign(new CharacterListItem(), { id: 10000021, name: 'Amber', element: 'Pyro', level: 80, rarity: 4 });
  const aloy = Object.assign(new CharacterListItem(), { id: 10000062, name: 'Aloy', element: 'Cryo', level: 70, rarity: 5, weaponType: 12 });
  const barbara = Object.assign(new CharacterListItem(), { id: 10000014, name: 'Barbara', element: 'Hydro', level: 80, rarity: 4, weaponType: 10 });
  amber.weapon.id = 15501;
  model.items = [amber, aloy, barbara];
  const tokens = labels => labels.map(label => CharacterFilterToken.fromText(label));
  assert.deepEqual(model.filteredItems(tokens(['a', '火', '水', '弓', '法器', '四星']), CharacterSortKind.Default), [amber, barbara]);
  assert.deepEqual(model.filteredItems(tokens(['AL', '弓', '限定五星']), CharacterSortKind.Default), [aloy]);
  assert.deepEqual(model.filteredItems(tokens(['Amber', 'BARBA']), CharacterSortKind.Default), [amber, barbara]);
  assert.deepEqual(model.filteredItems(tokens(['Amber', 'BARBA', '水']), CharacterSortKind.Default), [barbara]);
  assert.deepEqual(model.filteredItems(tokens(['a', '五星']), CharacterSortKind.Default), []);
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Default), [aloy, amber, barbara]);
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Level), [barbara, amber, aloy]);
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Quality), [aloy, barbara, amber]);
  assert.deepEqual(model.items, [amber, aloy, barbara]);

  model.detailMap.set(amber.id, parse({ base: { id: amber.id }, selected_properties: [
    { property_type: '2000', base: '5000', add: '8000', final: '5000' },
    { property_type: 'FIGHT_PROP_CUR_ATTACK', base: '600', add: '900' },
  ], constellations: [{ is_actived: true }, { is_actived: false }, { is_actived: true }] }));
  model.detailMap.set(barbara.id, parse({ base: { id: barbara.id }, selected_properties: [
    { property_type: 'FIGHT_PROP_MAX_HP', base: '7000', add: '5000' },
    { property_type: '2001', base: '600', add: '1000' },
  ], constellations: [{ is_actived: true }, { is_actived: true }] }));
  assert.deepEqual(model.filteredItems([], CharacterSortKind.MaxHp), [amber, barbara, aloy]);
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Attack), [barbara, amber, aloy]);
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Constellations), [barbara, amber, aloy]);
  model.detailMap.get(amber.id).constellations.reverse();
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Constellations), [barbara, amber, aloy]);
});
test('character name tokens match localized display and canonical names while raw-only mode uses server names', () => {
  const model = new CharacterViewModel();
  const ayaka = Object.assign(new CharacterListItem(), { id: 10000002, name: '神里绫华', element: 'Cryo', rarity: 5 });
  const barbara = Object.assign(new CharacterListItem(), { id: 10000014, name: '芭芭拉', element: 'Hydro', rarity: 4 });
  model.items = [ayaka, barbara];
  const avatarOf = wiki.avatarOf;
  wiki.avatarOf = id => id === ayaka.id ? { name: 'Kamisato Ayaka', canonicalName: '绫华', quality: 5 }
    : id === barbara.id ? { name: 'Barbara', canonicalName: '芭芭拉', quality: 4 } : undefined;
  try {
    const typed = ['ayAKA', 'BARBA'].map(text => CharacterFilterToken.fromText(text));
    assert.deepEqual(model.filteredItems(typed, CharacterSortKind.Default), [ayaka, barbara]);
    assert.deepEqual(model.filteredItems(typed, CharacterSortKind.Default, false), []);
    assert.deepEqual(model.filteredItems([CharacterFilterToken.fromText('绫华')], CharacterSortKind.Default), [ayaka]);
    assert.deepEqual(model.filteredItems([CharacterFilterToken.fromText('神里')], CharacterSortKind.Default, false), [ayaka]);
  } finally { wiki.avatarOf = avatarOf; }
});
test('roster projection looks up metadata at most once per role and invalidates by list, details, filters and language',()=>{
  const model=new CharacterViewModel(),size=120;
  const avatar=wiki.avatarOf,weapon=wiki.weaponOf;
  let avatars=0,weapons=0,label='old';
  try {
    wiki.avatarOf=id=>{avatars++;return {quality:4,name:label+id,canonicalName:'角色'+id};};
    wiki.weaponOf=id=>{weapons++;return {weaponType:id%5};};
    model.items=Array.from({length:size},(_,index)=>{
      const role=Object.assign(new CharacterListItem(),{id:10000001+index,name:'row'+index,rarity:4,level:90});
      role.weapon.id=11000+index;return role;
    });
    const full=model.filteredItems([],CharacterSortKind.Default,true,1);
    assert.equal(full.length,size);assert.equal(avatars,size);assert.equal(weapons,size);
    for(let i=0;i<10;i++)assert.equal(model.filteredItems([],CharacterSortKind.Default,true,1),full);
    assert.equal(avatars,size);assert.equal(weapons,size);
    const filter=[CharacterFilterToken.fromText('old')];
    assert.equal(model.filteredItems(filter,CharacterSortKind.Default,true,1).length,size);
    label='new';assert.equal(model.filteredItems(filter,CharacterSortKind.Default,true,2).length,0);
    filter[0]=CharacterFilterToken.fromText('new');
    const names=model.filteredItems(filter,CharacterSortKind.Default,true,2);assert.equal(names.length,size);
    model.items=model.items.slice(0,2);assert.equal(model.filteredItems(filter,CharacterSortKind.Default,true,2).length,2);
    assert.equal(model.filteredItems([],CharacterSortKind.Attack,true,2)[0].id,10000002);
    model.detailMap=new Map([[10000001,parse({base:{id:10000001},selected_properties:[{property_type:'2001',final:'1100'}]})]]);
    assert.equal(model.filteredItems([],CharacterSortKind.Attack,true,2)[0].id,10000001);
    assert.equal(model.filteredItems(filter,CharacterSortKind.Default,false,2).length,0);
  } finally {wiki.avatarOf=avatar;wiki.weaponOf=weapon;}
});

test('default sorting uses ascending element and weapon type, then descending friendship without an ID tiebreak', () => {
  const model = new CharacterViewModel();
  const row = (id, element, weaponType, fetter, level = 80, rarity = 4) =>
    Object.assign(new CharacterListItem(), { id, name: String(id), element, weaponType, fetter, level, rarity });
  const fireBow = row(21, 'Pyro', 12, 10);
  const water = row(14, 'Hydro', 1, 10);
  const fireSword = row(41, 'Pyro', 1, 1);
  const fireSwordFriend = row(31, 'Pyro', 1, 10);
  const stableA = row(11, 'Pyro', 1, 10);
  const stableB = row(51, 'Pyro', 1, 10);
  const lower = row(61, 'Pyro', 1, 10, 70);
  const fiveStar = row(71, 'Geo', 13, 0, 1, 5);
  model.items = [water, fireBow, fireSword, fireSwordFriend, stableA, stableB, lower, fiveStar];
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Default),
    [fiveStar, fireSwordFriend, stableA, stableB, fireSword, fireBow, water, lower]);
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Level),
    [water, stableB, fireSword, fireSwordFriend, fireBow, stableA, lower, fiveStar]);
  model.items = [lower, fiveStar];
  assert.deepEqual(model.filteredItems([], CharacterSortKind.Quality), [fiveStar, lower]);
});
test('calculator supplements exact weapon ascension from fresh UID/avatar/weapon/level and commits atomically', async () => {
  const calculator = CalculateService.getInstance();
  const delta = new CalAvatarDelta(); delta.avatarId = 10000002;
  const raw = { skill_list: [{ id: 10019, group_id: 239, level_current: 8 }, { id: 10024, group_id: 231, level_current: 6 }, { id: 10018, group_id: 232, level_current: 9 }],
    weapon: { id: 11501, level_current: 80, max_level: 90 } };
  calculator.requestCalculator = async () => structuredClone(raw);
  let calls = 0;
  service.fetchDetail = async (uid, ids) => {
    calls++; assert.equal(uid, '100000001'); assert.deepEqual(ids, [10000002]);
    return [character(10000002, 3, [6, 9, 11])];
  };
  await calculator.fillSyncedDetails('100000001', delta, 10, 90);
  assert.equal(calls, 1); assert.equal(delta.weapon.weaponPromoteLevel, 6);
  assert.deepEqual(delta.skills.map(value => value.id), [239, 231, 232]);
  const before = JSON.stringify(delta);
  service.fetchDetail = async () => { const changed = character(10000002, 3, [6, 9, 11]); changed.weapon.id = 11502; return [changed]; };
  await assert.rejects(calculator.fillSyncedDetails('100000001', delta, 10, 90), /突破状态未知或装备已变化/);
  assert.equal(JSON.stringify(delta), before);
  service.fetchDetail = async () => { const stale = character(10000002, 3, [6, 9, 11]); stale.weapon.level = 90; return [stale]; };
  await assert.rejects(calculator.fillSyncedDetails('100000001', delta, 10, 90), /突破状态未知/);
  raw.weapon.promote_level = 5;
  service.fetchDetail = async () => { throw Error('must not fetch when exact calculator state exists'); };
  await calculator.fillSyncedDetails('100000001', delta, 10, 90);
  assert.equal(delta.weapon.weaponPromoteLevel, 5);
  const firstGroup = raw.skill_list[0].group_id;
  delete raw.skill_list[0].group_id;
  await assert.rejects(calculator.fillSyncedDetails('100000001', delta, 10, 90), /技能标识不完整/);
  raw.skill_list[0].group_id = firstGroup;
  raw.skill_list.pop();
  await assert.rejects(calculator.fillSyncedDetails('100000001', delta, 10, 90), /准确天赋等级/);
});
