// Production query and parser with only the locale, logging and metadata-reader boundaries stubbed.
const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const source = path.resolve(__dirname, '../entry/src/main/ets');
const metadata = path.resolve(__dirname, '../entry/src/main/resources/rawfile/metadata');
const constellationPath = 'character/constellations.json';
const locales = ['zh-Hans', 'zh-Hant', 'en', 'de', 'es', 'fr', 'id', 'it', 'ja', 'ko', 'pt', 'ru', 'th', 'tr', 'vi'];

function harness(beforeRead) {
  let locale = 'zh-Hans';
  const reads = [];
  const modules = new Map();
  const boundaries = {
    '@kit.ArkTS': { util: { TextDecoder: { create: encoding => ({ decodeToString: bytes => bytes.toString(encoding) }) } } },
    'common/AppContext': { AppContextProvider: { getResourceManager: () => ({
      async getRawFileContent(name) {
        assert.equal(name, constellationPath);
        reads.push(name);
        if (beforeRead) await beforeRead(name);
        return fs.readFileSync(path.resolve(metadata, '..', name));
      },
    }) } },
    'service/WikiMetaService': { WikiMetaService: { cleanText: value => value.replace(/<[^>]+>/g, '') } },
    'common/Logger': { Logger: { warn() {} } },
    'service/AppLocaleService': { AppLocaleService: { current: () => locale } },
    'service/GameDataService': { GameDataService: { async readMetadataFile(name) {
      reads.push(name);
      if (beforeRead) await beforeRead(name);
      return fs.readFileSync(path.join(metadata, name), 'utf8');
    } } },
  };
  function load(name) {
    if (boundaries[name]) return boundaries[name];
    if (modules.has(name)) return modules.get(name);
    const filename = path.join(source, name + '.ets');
    const result = ts.transpileModule(fs.readFileSync(filename, 'utf8').replace(/^@Observed\s*$/gm, ''), { reportDiagnostics: true,
      compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS } });
    assert.equal(result.diagnostics.length, 0, name);
    const mod = { exports: {} };
    vm.runInThisContext(`(function(require,module,exports){${result.outputText}\n})`, { filename })(
      specifier => load(specifier.startsWith('@kit.') ? specifier :
        path.posix.normalize(path.posix.join(path.posix.dirname(name), specifier))), mod, mod.exports);
    modules.set(name, mod.exports);
    return mod.exports;
  }
  return { reads, setLocale: value => { locale = value; },
    constellations: () => new (load('viewmodel/CharacterConstellationViewModel').CharacterConstellationViewModel)(),
    catalog: () => load('model/CharacterConstellationCatalog').CharacterConstellationCatalog,
    view: () => new (load('viewmodel/CharacterSkillViewModel').CharacterSkillViewModel)(),
    model: load('model/AvatarWikiSkill'), service: load('service/AvatarSkillParameterService').AvatarSkillParameterService };
}

test('all 15 shipped languages preserve ordered skill identities and actual level ranges', () => {
  const { model: { AvatarWikiSkillCatalog: catalog } } = harness();
  let expected;
  for (const locale of locales) {
    const rows = catalog.parse(fs.readFileSync(path.join(metadata, catalog.fileName(locale)), 'utf8'), locale);
    assert.equal(Object.keys(rows).length, 122);
    const ids = Object.entries(rows).map(([id, skills]) => [id, skills.map(skill => [skill.id, skill.kind, skill.levels])]);
    assert.equal(Object.values(rows).flat().length, 783);
    if (expected === undefined) expected = ids;
    assert.deepEqual(ids, expected, locale);
  }
});

test('in-flight skill reads share the captured locale without replacing a newer locale cache', async () => {
  let entered;
  let release;
  const started = new Promise(resolve => { entered = resolve; });
  const gate = new Promise(resolve => { release = resolve; });
  let blockEnglish = true;
  const h = harness(async name => {
    if (name === 'avatar_skill_en.json' && blockEnglish) {
      blockEnglish = false;
      entered();
      await gate;
    }
  });
  h.setLocale('en');
  const first = h.service.forAvatar(10000002);
  const duplicate = h.service.forAvatar(10000002);
  await started;
  assert.deepEqual(h.reads, ['avatar_skill_en.json']);
  let japanese;
  try {
    h.setLocale('ja');
    japanese = await h.service.forAvatar(10000002);
    assert.equal(japanese[0].name, '神里流・傾き');
  } finally {
    release();
  }
  const [english, shared] = await Promise.all([first, duplicate]);
  assert.equal(english[0].name, 'Kamisato Art: Kabuki');
  assert.equal(english, shared);
  assert.equal(await h.service.forAvatar(10000002), japanese);
  assert.deepEqual(h.reads, ['avatar_skill_en.json', 'avatar_skill_ja.json']);
  h.setLocale('en');
  assert.equal((await h.service.forAvatar(10000002))[0].name, 'Kamisato Art: Kabuki');
  assert.deepEqual(h.reads, ['avatar_skill_en.json', 'avatar_skill_ja.json', 'avatar_skill_en.json']);
});

test('Mitya defaults to level 10 and matches the Windows screenshot and pinned source values', async () => {
  const { service, reads } = harness();
  const [skills, ayaka] = await Promise.all([service.forAvatar(10000136), service.forAvatar(10000002)]);
  assert.deepEqual(reads, ['avatar_skill_zh-Hans.json']);
  assert.deepEqual(skills.map(skill => skill.name), ['链式反应', '律定·变量侦测', '解析·递变之理',
    '基准承压测验', '超限易爆试剂', '星耀祝礼·极密协议', '能源活性催化']);
  const normal = skills[0];
  assert.equal(normal.defaultLevel, 10);
  assert.deepEqual(normal.levels, Array.from({ length: 15 }, (_, index) => index + 1));
  for (const [level, expected] of [[1, '58.8%'], [10, '105.8%'], [15, '139.6%']]) {
    assert.equal(service.rows(normal, level)[0].label, '一段伤害');
    assert.equal(service.rows(normal, level)[0].value, expected);
  }
  assert.deepEqual(service.rows(normal, 16), []);
  assert.equal(ayaka[2].name, '神里流·霰步');
  assert.deepEqual(ayaka[2].levels, [1]);
  assert.equal(service.rows(ayaka[2], 1)[1].value, '每秒15.0点');
  assert.equal(ayaka[4].name, '天罪国罪镇词');
  assert.deepEqual(ayaka[4].levels, []);
  assert.deepEqual(service.rows(ayaka[4], 1), []);
  assert.deepEqual(await service.forAvatar(10000005), []);
});

test('special skills retain their source order and only special-exclusive rows are marked', async () => {
  const { service, model: { AvatarWikiSkillKind: kind } } = harness();
  const venti = await service.forAvatar(10000022);
  assert.deepEqual(venti.map(skill => skill.kind), [kind.Skill, kind.Skill, kind.Energy,
    kind.Special, kind.Inherent, kind.Inherent, kind.Inherent]);
  assert.equal(venti[3].name, '魔女的前夜礼·颂时风若');
  assert.deepEqual(venti[3].levels, []);
  assert.ok(venti[0].specialDescription.length > 0);
  const rows = service.rows(venti[0], 10);
  assert.equal(rows[0].value, '40.3%+40.3%');
  assert.equal(rows[0].isSpecial, false);
  assert.deepEqual(rows.filter(row => row.isSpecial).map(row => [row.label, row.value]),
    [['飓风箭伤害', '250.0%普通攻击伤害']]);
});

test('the current locale selects original labels, percent placement, decimal separators and literal units', async () => {
  const { service, setLocale, reads } = harness();
  for (const [locale, name, healing] of [
    ['en', 'Kamisato Art: Kabuki', '19.01% ATK+148'],
    ['fr', 'École Kamisato : Sveltesse', '19,01 % ATQ + 148 PV'],
    ['ja', '神里流・傾き', '攻撃力19.01%+148'],
    ['tr', 'Kamisato Sanatı: Kabuki', '%19,01 Saldırı+148'],
    ['de', 'Kamisato-Stil – Naname', '19,01 % ANG + 148'],
  ]) {
    setLocale(locale);
    const ayaka = await service.forAvatar(10000002);
    assert.equal(ayaka[0].name, name);
    const qiqi = await service.forAvatar(10000035);
    assert.equal(service.rows(qiqi[1], 10)[1].value, healing);
    if (locale === 'de') assert.equal(service.rows(ayaka[2], 1)[1].value, '15,0 Punkte pro\u00a0s');
  }
  assert.deepEqual(reads, ['en', 'fr', 'ja', 'tr', 'de'].map(locale => `avatar_skill_${locale}.json`));
});

test('a transient catalog failure is shared once but retry restores the language without restarting',async()=>{
  let attempts=0;
  const h=harness(async()=>{if(++attempts===1)throw Error('transient read');});
  const outcomes=await Promise.allSettled([h.service.forAvatar(10000002),h.service.forAvatar(10000035)]);
  assert.deepEqual(outcomes.map(r=>r.status),['rejected','rejected']);
  assert.equal(attempts,1);
  assert.equal((await h.service.forAvatar(10000002))[2].name,'神里流·霰步');
  assert.ok((await h.service.forAvatar(10000035)).length>0);assert.equal(attempts,2);
  assert.throws(()=>h.model.AvatarWikiSkillCatalog.parse('{"schema":1,"locale":"en","avatars":{}}','en'),/Invalid/);
});

test('a late failure for the previous language cannot evict a successful newer one',async()=>{
  let release;const wait=new Promise(resolve=>{release=resolve;});
  const h=harness(async name=>{if(name==='avatar_skill_en.json'){await wait;throw Error('stale');}});
  h.setLocale('en');const stale=assert.rejects(h.service.forAvatar(10000002),/暂不可用/);
  h.setLocale('ja');const active=await h.service.forAvatar(10000002);
  release();await stale;assert.equal(await h.service.forAvatar(10000002),active);
  assert.equal(h.reads.length,2);
});

test('name-card talents use the displayed level once, keep special rows and reject unverified identities', async () => {
  const h = harness();
  const view = h.view();
  await view.load(10000022, 10221, 2231, 'Skill_A_02', 10);
  assert.equal(view.name, '神代射术');
  assert.ok(view.specialDescription.length > 0);
  assert.doesNotMatch(view.description + view.specialDescription, /<color/);
  assert.equal(view.rows[0].value, '40.3%+40.3%');
  assert.deepEqual(view.rows.filter(row => row.isSpecial).map(row => row.label), ['飓风箭伤害']);

  const burst = [10000002, 10019, 239, 'Skill_E_Ayaka'];
  const skill = (await h.service.forAvatar(10000002)).find(row => row.id === 10019);
  await view.load(...burst, 11);
  assert.equal(view.name, '神里流·霜灭');
  assert.equal(view.specialDescription, '');
  assert.deepEqual(view.rows, h.service.rows(skill, 11));
  for (const wrong of [8, 10, 14]) assert.notDeepEqual(view.rows, h.service.rows(skill, wrong));
  for (const invalid of [0, -1, 1.5, NaN, 16]) {
    await view.load(...burst, invalid);
    assert.equal(view.name, skill.name);
    assert.equal(view.rows.length, 0);
    assert.equal(view.failed, false);
  }
  for (const [index, replacement] of [[0, 10000005], [0, NaN], [1, 10018], [2, 232], [3, 'Skill_A_01']]) {
    const other = [...burst];
    other[index] = replacement;
    await view.load(...other, 11);
    assert.equal(view.name, '');
    assert.equal(view.rows.length, 0);
    assert.equal(view.loading, false);
  }
  assert.equal(h.reads.length, 1);
});

test('a superseded or detached talent never publishes a late locale result, retry loads the same skill', async () => {
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  let fail = true;
  const h = harness(async name => {
    if (name === 'avatar_skill_en.json') await gate;
    if (name === 'avatar_skill_ja.json' && fail) { fail = false; throw Error('transient'); }
  });
  const view = h.view();
  const detached = h.view();
  h.setLocale('en');
  const old = view.load(10000022, 10221, 2231, 'Skill_A_02', 10);
  const lost = detached.load(10000002, 10024, 231, 'Skill_A_01', 6);
  assert.ok(view.loading && detached.loading);
  detached.invalidate();
  const request = [10000002, 10024, 231, 'Skill_A_01', 6];
  h.setLocale('ja');
  await view.load(...request);
  assert.equal(view.failed, true);
  assert.equal(view.loading, false);
  assert.deepEqual(view.rows, []);
  await view.load(...request);
  const current = view.rows;
  assert.ok(current.length > 0);
  release();
  await Promise.all([old, lost]);
  assert.equal(view.name, '神里流・傾き');
  assert.equal(view.rows, current);
  assert.equal(view.failed, false);
  assert.equal(view.loading, false);
  assert.equal(detached.loading, false);
  assert.equal(detached.name, '');
  assert.equal(detached.rows.length, 0);
  assert.equal(h.reads.length, 3);
});

test('the pinned constellation supplement agrees with all 732 identities and the 15 shipped languages', () => {
  const catalog = harness().catalog();
  const text = fs.readFileSync(path.resolve(metadata, '..', constellationPath), 'utf8').replaceAll('\r\n', '\n');
  const fixture = require('./fixtures/character-skill-reference.json');
  assert.equal(catalog.REVISION, fixture.commit);
  assert.equal(createHash('sha256').update(text).digest('hex'),
    'b064254714d04f51139563aedfe166c3afde6b7555b9ebda2d8bf52a1e695b42');
  const avatars = catalog.parse(text);
  assert.equal(Object.keys(avatars).length, 122);
  const all = Object.values(avatars).flat();
  assert.equal(all.length, 732);
  assert.equal(all.filter(entry => entry.special).length, 41);
  assert.equal(Object.values(avatars).filter(rows => rows.some(row => row.special)).length, 14);
  const compact = JSON.parse(fs.readFileSync(path.join(metadata, 'avatar_meta.json'), 'utf8'));
  for (const ref of fixture.avatars) {
    const entries = avatars[ref.id];
    assert.deepEqual(entries.map(value => value.id), ref.talents.map(value => value.id));
    const base = compact.find(avatar => avatar.id === ref.id).talents;
    for (const entry of entries) assert.ok(base.some(meta => meta.n === entry.name && meta.i === entry.icon));
  }
  for (const locale of locales) {
    const data = JSON.parse(fs.readFileSync(path.join(metadata, 'locale_' + locale + '.json'), 'utf8'));
    const localized = new Map(data.files['avatar_meta.json'].map(row => [row.id, row.talents]));
    for (const ref of fixture.avatars) {
      const entries = avatars[ref.id];
      assert.deepEqual(entries.map(t => [t.id, t.icon]), localized.get(ref.id).map(t => [t.id, t.i]), locale);
      for (const entry of entries) if (entry.special) assert.ok(entry.special[locale].trim(), locale);
    }
  }
  for (const locale of ['base', ...locales]) {
    const file = path.resolve(metadata, '../..', locale.replace('-', '_'), 'element/character_details.json');
    const labels = JSON.parse(fs.readFileSync(file, 'utf8')).string;
    assert.deepEqual(labels.map(label => label.name),
      ['locked', 'missing', 'rank', 'unknown', 'unlocked'].map(key => 'character_constellation_' + key));
    assert.ok(labels.every(label => label.value.trim()));
    assert.match(labels[2].value, /%d/);
  }
  for (const mutate of [
    doc => { doc.upstreamRevision = 'other'; },
    doc => { delete doc.avatars[10000002]; },
    doc => { doc.avatars[10000022].reverse(); },
    doc => { doc.avatars[10000022][0].icon = 'other'; },
    doc => { delete doc.avatars[10000022][0].special.en; },
  ]) {
    const doc = JSON.parse(text);
    mutate(doc);
    assert.throws(() => catalog.parse(JSON.stringify(doc)), /Invalid/);
  }
});

function ventiDetail() {
  return { id: 10000022, skillDepotId: 0, activedConstellationNum: 2, constellations: [
    { id: 222, pos: 6, activationKnown: true, isActived: true, name: '', icon: '', effect: '' },
    { id: 221, pos: 0, activationKnown: true, isActived: true, name: '弦发的苍风', icon: '', effect: '<i>record</i>' },
  ] };
}

test('constellation slots use verified IDs and counts, never response order, position or a borrowed depot', async () => {
  const h = harness();
  const view = h.constellations();
  assert.deepEqual(h.reads, []);
  const detail = ventiDetail();
  const metadata = [
    { i: 'UI_Talent_S_Venti_01', canonicalName: 'other', n: 'Wrong', d: 'unrelated' },
    { i: 'other', canonicalName: '弦发的苍风', n: 'Wrong', d: 'unrelated' },
    { i: 'UI_Talent_S_Venti_01', canonicalName: '弦发的苍风', n: 'Splitting Gales', d: '<i>base</i>' },
  ];
  const before = structuredClone(detail);
  assert.equal(view.rows(detail, metadata, 3, 1)[0].description, 'record');
  await view.load();
  h.setLocale('en');
  const rows = view.rows(detail, metadata, 3, 1);
  assert.deepEqual(rows.map(entry => entry.id), [221, 222, 223, 224, 225, 226]);
  assert.deepEqual(rows.map(entry => entry.pos), [1, 2, 3, 4, 5, 6]);
  assert.deepEqual(rows.map(entry => entry.active), [true, true, false, false, false, false]);
  assert.ok(rows.every(row => row.known && row.avatarId === detail.id && row.detailRevision === 3 && row.localeRevision === 1));
  assert.equal(rows[0].name, 'Splitting Gales');
  assert.equal(rows[0].description, 'base');
  assert.match(rows[0].specialDescription, /20%/);
  assert.doesNotMatch(rows[0].specialDescription, /<color/);
  assert.equal(rows[2].specialDescription, '');
  assert.equal(view.rows(detail, metadata.slice(0, 2), 3, 1)[0].specialDescription, '');
  h.setLocale('zh-Hans');
  assert.match(view.rows(detail, metadata, 3, 2)[0].specialDescription, /飓风箭/);
  assert.deepEqual(h.reads, [constellationPath]);
  assert.deepEqual(detail, before);

  const missing = { ...detail, constellations: [], activedConstellationNum: -1 };
  assert.ok(view.rows(missing, metadata, 3, 1).every(row => !row.known && !row.active));
  const aloy = view.rows({ ...missing, id: 10000062 }, [], 3, 1);
  assert.deepEqual(aloy.map(entry => entry.id), [621, 622, 623, 624, 625, 626]);
  assert.equal(new Set(aloy.map(entry => entry.icon)).size, 1);
  for (const changed of [
    { activedConstellationNum: 1 },
    { constellations: [...detail.constellations, detail.constellations[0]] },
    { constellations: [{ ...detail.constellations[0], id: 999 }] },
  ]) {
    assert.ok(view.rows({ ...detail, ...changed }, metadata, 4, 1).every(row => !row.known && !row.active));
  }
  for (const variant of [{ id: 10000005 }, { id: 10000007 }, { skillDepotId: 99 }]) {
    const cell = { ...detail.constellations[1], pos: 4 };
    const unknown = { ...detail, ...variant, constellations: [cell] };
    const direct = view.rows(unknown, metadata, 3, 1);
    assert.deepEqual(direct.map(row => [row.pos, row.description, row.specialDescription]), [[4, 'record', '']]);
    assert.deepEqual(view.rows({ ...unknown, constellations: [cell, cell] }, metadata, 3, 1), []);
  }
});

test('constellation data loads on demand, retries after failure and never publishes to a detached view', async () => {
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  let first = true;
  const h = harness(async () => {
    if (first) { first = false; throw Error('transient'); }
    await gate;
  });
  const view = h.constellations();
  const detached = h.constellations();
  await view.load();
  assert.ok(view.failed && !view.loading && !view.ready());
  assert.equal(view.rows(ventiDetail(), [], 3, 1)[0].description, 'record');
  const retry = view.load();
  const stale = detached.load();
  assert.ok(view.loading && detached.loading);
  detached.invalidate();
  release();
  await Promise.all([retry, stale]);
  assert.ok(view.ready() && !view.failed && !view.loading);
  assert.ok(!detached.ready() && !detached.failed && !detached.loading);
  await view.load();
  assert.deepEqual(h.reads, [constellationPath, constellationPath]);
});
