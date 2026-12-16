// Execute the Wiki card's selection and lifetime handlers against the bundled 7.2 data.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const read = name => fs.readFileSync(path.join(root, 'ets', name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
const data = name => JSON.parse(fs.readFileSync(path.join(root, 'resources/rawfile', name), 'utf8'));
const references = data('character/constellations.json').avatars;
const avatars = new Map(data('metadata/avatar_meta.json').map(avatar => [avatar.id, avatar.talents]));
const english = new Map(data('metadata/locale_en.json').files['avatar_meta.json'].map(row => [row.id, row.talents]));
const component = read('components/WikiAvatarConstellations');
const flush = () => new Promise(resolve => setImmediate(resolve));
const cleanText = value => value.replace(/<[^>]+>/g, '');

function load(source, mocks) {
  const out = ts.transpileModule(source, { reportDiagnostics: true, compilerOptions: {
    target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
  } });
  assert.equal(out.diagnostics.length, 0);
  const exports = {};
  vm.runInNewContext(out.outputText, { exports, Observed: target => target, State() {}, Prop() {},
    StorageProp: () => () => {}, Watch: () => () => {},
    require: key => { assert.ok(mocks[key], key); return mocks[key]; } });
  return exports;
}

function harness() {
  const state = { reads: 0 };
  const model = load(read('viewmodel/WikiAvatarConstellationViewModel'), {
    '../service/WikiMetaService': { WikiMetaService: { cleanText } },
    '../service/CharacterConstellationService': { CharacterConstellationService: { async load() {
      state.reads++;
      if (state.gate) await state.gate;
      return references;
    } } },
  });
  const logic = component.slice(0, component.indexOf('  build()'))
    .replace('@Component\nexport struct WikiAvatarConstellations', 'export class WikiAvatarConstellations') + '}';
  const { WikiAvatarConstellations } = load(logic, { '../viewmodel/WikiAvatarConstellationViewModel': model,
    '../model/WikiTerm': { WikiTermSource: class {} } });
  const card = new WikiAvatarConstellations();
  function show(id, locale = 'zh-Hans') {
    if (card.avatarId !== id) { card.avatarId = id; card.resetSelection(); }
    card.locale = locale;
    card.talents = avatars.get(id).map((base, index) => {
      const display = locale === 'en' ? english.get(id)[index] : base;
      return { n: display.n, d: cleanText(display.d), i: base.i, canonicalName: base.n };
    });
    card.reconcileTalents();
  }
  return { state, card, show };
}

test('Wiki constellations display the full normal and special text without account state', async () => {
  const { state, card, show } = harness();
  show(10000022);
  card.aboutToAppear();
  card.reveal(false);
  assert.equal(state.reads, 0);
  assert.match(card.currentTalent().d, /33%/);
  assert.equal(card.currentSpecial(), '');
  card.reveal(true);
  card.reveal(true);
  await flush();
  assert.equal(state.reads, 1);
  assert.match(card.currentSpecial(), /飓风箭.*20%.*0\.25/);
  assert.doesNotMatch(card.currentSpecial(), /<color/);
  let special = 0;
  for (const [id, rows] of Object.entries(references)) {
    show(Number(id));
    for (const [index, row] of rows.entries()) {
      card.selectTalent(index, card.talents[index]);
      assert.equal(card.currentTalent().d, cleanText(avatars.get(Number(id))[index].d));
      assert.equal(card.currentSpecial(), cleanText(row.special?.['zh-Hans'] || ''));
      if (card.currentSpecial()) special++;
    }
  }
  assert.equal(special, 41);
  assert.equal(state.reads, 1);
  const body = component.slice(component.indexOf('Text(this.currentTalent()?.d'));
  assert.match(body, /Text\(this\.currentSpecial\(\)\)/);
  assert.doesNotMatch(body, /maxLines|TextOverflow|isActived|activationKnown/);
  assert.match(read('pages/WikiAvatarPage'), /WikiAvatarConstellations\(\{ avatarId: this\.current\.id, locale: this\.contentLocale/);
  assert.match(component, /@Watch\('resetSelection'\) avatarId/);
});

test('late data follows the selected avatar and current language, preserving rank only for the same avatar', async () => {
  const { state, card, show } = harness();
  let release;
  state.gate = new Promise(resolve => { release = resolve; });
  card.aboutToAppear();
  show(10000022);
  card.reveal(true);
  const old = card.talents[5];
  card.selectTalent(5, old);
  show(10000029);
  assert.equal(card.selectedIndex, 0);
  card.selectTalent(5, old);
  assert.equal(card.selectedIndex, 0, 'stale tab event');
  card.selectTalent(3, card.talents[3]);
  show(10000029, 'en');
  assert.equal(card.selectedIndex, 3);
  release();
  await flush();
  assert.equal(card.currentSpecial(), cleanText(references[10000029][3].special.en));
  assert.equal(card.currentTalent().n, english.get(10000029)[3].n);
  card.talents[3].canonicalName = 'unknown';
  assert.equal(card.currentSpecial(), '');
  show(10000029);
  card.talents[3].i = 'other';
  assert.equal(card.currentSpecial(), '');
  card.talents = card.talents.slice(0, 2);
  card.reconcileTalents();
  assert.equal(card.selectedIndex, 0);
});

test('a failed catalog can retry and a detached Wiki card ignores the pending result', async () => {
  const { state, card, show } = harness();
  show(10000022);
  card.aboutToAppear();
  let fail;
  state.gate = new Promise((_, reject) => { fail = reject; });
  card.reveal(true);
  fail(Error('offline'));
  await flush();
  assert.ok(card.vm.failed);
  assert.match(card.currentTalent().d, /33%/);
  card.reveal(true);
  assert.equal(state.reads, 1);
  let release;
  state.gate = new Promise(resolve => { release = resolve; });
  const retry = card.vm.load();
  card.aboutToDisappear();
  card.selectTalent(2, card.talents[2]);
  release();
  await retry;
  assert.equal(card.selectedIndex, 0);
  assert.equal(card.currentSpecial(), '');
  assert.ok(!card.vm.failed && !card.vm.loading);
  card.aboutToAppear();
  card.reveal(true);
  await flush();
  assert.match(card.currentSpecial(), /飓风箭/);
  assert.equal(state.reads, 3);
});
