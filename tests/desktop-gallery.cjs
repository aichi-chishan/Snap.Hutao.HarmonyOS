// Gallery tests use synthetic instances and public game art. No form manager or database is touched.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const main = path.join(__dirname, '../entry/src/main');
const source = name => fs.readFileSync(path.join(main, 'ets', name + '.ets'), 'utf8').replaceAll('\r\n', '\n');

function compile(code, context = {}) {
  const output = ts.transpileModule(code, { reportDiagnostics: true, compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true
  } });
  assert.deepEqual(output.diagnostics, []);
  const exports = {};
  vm.runInNewContext(output.outputText, { exports, Date, Observed: type => type, ...context });
  return exports;
}

function deferred() {
  let resolve, reject;
  const promise = new Promise((ok, fail) => { resolve = ok; reject = fail; });
  return { promise, resolve, reject };
}

const model = compile(source('model/DecorCard'));
const { DecorArt, DecorInstance } = model;
const kinds = ['NameCardGallery', 'CharacterPortrait', 'ScenicClock', 'CharacterBirthday'];
function card(n, kind = kinds[0], binding = n) {
  const item = DecorInstance.initial(kind, n % 2 === 1 ? 2 : 3);
  item.formId = 'sample-' + n;
  item.binding = binding;
  return item;
}

function fixture() {
  const arts = kinds.map(kind => DecorArt.preset(kind));
  arts[0].name = 'Hu Tao';
  arts[1].name = 'Ganyu';
  arts[2].birth = '2/30';
  const items = [card(1), card(2), card(3, kinds[3])];
  const calls = [];
  const service = {
    choices: async () => arts,
    instances: async () => items,
    save: async (...args) => { calls.push(args); return true; }
  };
  const lib = compile(source('viewmodel/DesktopGalleryViewModel'), {
    require: file => file.endsWith('/DecorCard') ? model : { DecorCardService: service }
  });
  return { arts, items, calls, service, state: new lib.DesktopGalleryViewModel(), ...lib };
}

function pageFixture() {
  const kit = fixture();
  const text = source('pages/DesktopGalleryPage');
  const code = text.slice(text.indexOf('@Entry'), text.indexOf('  @Builder'))
    .replace('@Entry\n@Component\nstruct', 'export class') + '\n}';
  const requests = [];
  const forms = { openFormManager: want => requests.push(want) };
  const { SimpleDataSource } = compile(source('components/SimpleDataSource'));
  const { DesktopGalleryPage } = compile(code, {
    ...model, ...kit, SimpleDataSource, Scroller: class { scrollToIndex() {} },
    StorageProp: () => () => {}, Watch: () => () => {}, State() {},
    setTimeout: () => 1, clearTimeout() {},
    formProvider: forms,
    formInfo: {
      FormParam: { NAME_KEY: 'name', MODULE_NAME_KEY: 'module', DIMENSION_KEY: 'dimension' },
      FormDimension: { Dimension_2_2: 2, Dimension_2_4: 3 }
    },
    bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 }, getBundleInfoForSelfSync: () => ({ name: 'bundle' }) }
  });
  return { ...kit, page: new DesktopGalleryPage(), requests, forms };
}

test('only the four decorative forms in two sizes can open the manager, without a game or form identity', () => {
  const { page, requests, forms } = pageFixture();
  page.openManager(kinds[0]);
  assert.equal(requests.length, 0);
  page.onPageShow();
  for (const kind of kinds) {
    for (const wide of [false, true]) {
      page.setSize(kind, wide);
      page.openManager(kind);
      assert.deepEqual(JSON.parse(JSON.stringify(requests.at(-1))), {
        bundleName: 'bundle', abilityName: 'DecorFormExtensionAbility',
        parameters: { name: kind, module: 'entry', dimension: wide ? 3 : 2 }
      });
    }
  }
  page.openManager('DailyNoteCard');
  assert.equal(requests.length, 8);
  forms.openFormManager = () => { throw Error('unsupported'); };
  page.openManager(kinds[3]);
  assert.equal(page.managerUnavailable, kinds[3]);
  page.onPageHide();
  page.openManager(kinds[1]);
  assert.equal(page.managerUnavailable, kinds[3]);
});

test('the chosen instance owns its picker, including delayed search, selection and back events', async () => {
  const { page, items, arts, calls } = pageFixture();
  page.onPageShow();
  const state = page.vm;
  await state.reload();
  const list = state.revision;
  state.edit(list, items[0]);
  const edit = state.revision;
  page.openPicker(edit);
  const first = state.revision;
  page.search(first, ' GANyu ');
  assert.deepEqual(page.source.getItems(), [arts[1]]);
  assert.equal(page.onBackPress(), true);
  assert.equal(state.target, items[0]);
  assert.equal(page.onBackPress(), true);
  assert.equal(page.onBackPress(), false);
  state.edit(list, items[1]);
  assert.equal(state.target, undefined);
  state.edit(state.revision, items[1]);
  const second = state.revision;
  state.adjust(edit, true, 155);
  state.rotate(edit, true);
  await state.save(edit);
  assert.equal(state.artScale, 100);
  assert.equal(state.daily, false);
  assert.equal(calls.length, 0);
  page.openPicker(second);
  const picker = state.revision;
  page.search(picker, 'no such character');
  assert.equal(page.count, 0);
  page.openPicker(edit);
  page.search(first, 'Hu Tao');
  state.choose(first, arts[1]);
  assert.equal(state.query, 'no such character');
  assert.equal(page.count, 0);
  assert.equal(state.picking, true);
  page.search(picker, String(arts[1].avatarId));
  assert.equal(page.count, 1);
  state.choose(picker, arts[1]);
  assert.equal(state.target, items[1]);
  assert.equal(state.art, arts[1]);
  assert.equal(state.picking, false);
  assert.equal(calls.length, 0);
  assert.equal(items[0].art.avatarId, arts[0].avatarId);
});

test('birthdays require a valid date and never enter the daily rotation', async () => {
  const { state, items, arts, calls } = fixture();
  await state.activate();
  state.edit(state.revision, items[2]);
  state.rotate(state.revision, true);
  assert.equal(state.daily, false);
  state.openPicker(state.revision);
  assert.deepEqual(state.search(state.revision, 'Kazuha'), []);
  state.choose(state.revision, arts[2]);
  assert.equal(state.picking, true);
  assert.equal(state.changed(), false);
  assert.deepEqual(state.search(state.revision, 'Hutao'), [arts[0]]);
  state.choose(state.revision, arts[0]);
  assert.equal(state.preview(new Date(2026, 9, 1)), arts[0]);
  await state.save(state.revision);
  assert.deepEqual(calls, [[items[2], arts[0], false, 100, 0]]);
});

test('live integer adjustments and daily preview stay local until one explicit save', async () => {
  const { state, items, arts, calls, service, GalleryResult } = fixture();
  await state.activate();
  state.edit(state.revision, items[1]);
  const ticket = state.revision;
  assert.equal(state.ordinal(), 2);
  assert.equal(state.art.name, 'Hu Tao');
  state.adjust(ticket, true, 166);
  state.adjust(ticket, false, 30);
  state.adjust(ticket, false, NaN);
  assert.deepEqual([state.artScale, state.blurRadius], [160, 24]);
  state.adjust(ticket, true, 77);
  state.adjust(ticket, false, -5);
  assert.equal(state.changed(), false);
  state.adjust(ticket, true, 118.7);
  state.adjust(ticket, false, 4.1);
  state.defaults(ticket);
  assert.equal(state.changed(), false);
  state.adjust(ticket, true, 128.7);
  state.adjust(ticket, false, 7.1);
  state.rotate(ticket, true);
  for (let day = 1; day <= 6; day++) {
    const now = new Date(2026, 10, day);
    const expected = DecorArt.forDay(arts[0], now);
    assert.equal(state.preview(now), arts.find(art => art.avatarId === expected.avatarId));
  }
  assert.equal(items[1].artScale, 100);
  assert.equal(calls.length, 0);
  const gate = deferred();
  service.save = (...args) => { calls.push(args); return gate.promise; };
  const saving = state.save(ticket);
  await state.save(ticket);
  state.adjust(ticket, true, 140);
  state.back(ticket);
  assert.deepEqual(calls, [[items[1], arts[0], true, 129, 7]]);
  assert.equal(state.target, items[1]);
  gate.resolve(false);
  await saving;
  assert.equal(state.result, GalleryResult.Pending);
  assert.equal(state.changed(), false);
  assert.equal(items[1].artScale, 129);
  assert.equal(items[0].artScale, 100);
  state.defaults(ticket);
  assert.equal(state.daily, true);
  service.save = async () => { throw Error('write failed'); };
  await state.save(ticket);
  assert.equal(state.result, GalleryResult.Failed);
  assert.equal(state.canSave(), true);
  assert.equal(items[1].artScale, 129);
  service.save = async () => true;
  await state.save(ticket);
  assert.equal(state.result, GalleryResult.Updated);
  assert.equal(state.changed(), false);
});

test('refresh retains usable data and draft, then reconciles by binding rather than index or reused ID', async () => {
  const { state, items, arts, calls, service, GalleryResult } = fixture();
  await state.activate();
  state.edit(state.revision, items[1]);
  state.adjust(state.revision, true, 117);
  service.instances = async () => { throw Error('unavailable'); };
  service.choices = async () => { throw Error('unavailable'); };
  await state.reload();
  assert.equal(state.instancesFailed, true);
  assert.equal(state.choicesFailed, true);
  assert.equal(state.target, items[1]);
  assert.equal(state.instances.length, 3);
  assert.equal(state.choices, arts);
  assert.equal(state.artScale, 117);
  assert.equal(state.canSave(), false);
  await state.save(state.revision);
  assert.equal(calls.length, 0);
  const reloaded = card(2);
  const translated = arts.map(art => Object.assign(new DecorArt(), art, { name: art.name + '!' }));
  service.instances = async () => [reloaded, card(1)];
  service.choices = async () => translated;
  await state.reload();
  assert.equal(state.ordinal(), 1);
  assert.equal(state.target, reloaded);
  assert.equal(state.art, translated[0]);
  assert.equal(state.artScale, 117);
  assert.equal(state.canSave(), true);
  const appliedElsewhere = card(2);
  appliedElsewhere.artScale = 136;
  service.instances = async () => [appliedElsewhere];
  await state.reload();
  assert.equal(state.artScale, 136);
  assert.equal(state.result, GalleryResult.Changed);
  const old = state.revision;
  state.adjust(old, false, 19);
  const replacement = card(2, kinds[0], 72);
  service.instances = async () => [replacement];
  await state.reload();
  assert.equal(state.result, GalleryResult.Removed);
  assert.equal(state.target, undefined);
  state.edit(state.revision, replacement);
  state.adjust(old, true, 150);
  await state.save(old);
  assert.equal(state.artScale, 100);
  assert.equal(state.blurRadius, 0);
  assert.equal(calls.length, 0);
  service.instances = async () => [];
  await state.reload();
  assert.equal(state.instances.length, 0);
  assert.equal(state.target, undefined);
});

test('an old query cannot replace a newer foreground result or restore a hidden page', async () => {
  const { state, items, arts, service } = fixture();
  const delayed = deferred(), delayedRoster = deferred();
  service.instances = () => delayed.promise;
  service.choices = () => delayedRoster.promise;
  const opening = state.activate();
  state.suspend();
  service.instances = async () => [items[2]];
  service.choices = async () => [arts[3]];
  await state.activate();
  delayed.resolve(items);
  delayedRoster.reject(Error('late'));
  await opening;
  assert.deepEqual(state.instances, [items[2]]);
  assert.deepEqual(state.choices, [arts[3]]);
  assert.equal(state.choicesFailed, false);
  const late = deferred();
  service.instances = () => late.promise;
  const loading = state.reload();
  state.suspend();
  late.resolve([]);
  await loading;
  assert.deepEqual(state.instances, [items[2]]);
  assert.equal(state.loading, false);
});

test('foreground refresh waits for the previous write and never mutates its replacement', async () => {
  const { state, items, calls, service, GalleryResult } = fixture();
  await state.activate();
  state.edit(state.revision, items[1]);
  state.adjust(state.revision, false, 12);
  const gate = deferred();
  service.save = (...args) => { calls.push(args); return gate.promise; };
  const save = state.save(state.revision);
  state.suspend();
  let reads = 0;
  const replacement = card(2, kinds[0], 80);
  service.instances = async () => { reads++; return [replacement]; };
  const loading = state.activate();
  assert.equal(reads, 0);
  gate.resolve(true);
  await Promise.all([save, loading]);
  assert.equal(reads, 1);
  assert.equal(calls.length, 1);
  assert.equal(state.result, GalleryResult.Removed);
  assert.equal(state.saving, false);
  assert.equal(state.target, undefined);
  assert.equal(replacement.blurRadius, 0);
});

test('empty roster has a working retry and never substitutes unrelated art', async () => {
  const { state, items, service, arts } = fixture();
  service.choices = async () => [];
  await state.activate();
  assert.equal(state.choicesFailed, true);
  state.edit(state.revision, items[1]);
  state.openPicker(state.revision);
  assert.equal(state.picking, false);
  assert.equal(state.art, items[1].art);
  state.adjust(state.revision, true, 124);
  assert.equal(state.canSave(), false);
  service.choices = async () => arts;
  await state.reload();
  assert.equal(state.choicesFailed, false);
  assert.equal(state.canSave(), true);
  assert.equal(state.artScale, 124);
});

test('gallery uses local artwork, independent preview effects and localized controls without internal IDs', () => {
  const page = source('pages/DesktopGalleryPage');
  const preview = source('components/DesktopGalleryPreview');
  assert.match(page, /@Entry\n@Component\nstruct DesktopGalleryPage/);
  assert.match(page, /getRouter\(\)\.back\(\)/);
  assert.match(page, /Number\(area\.width\) >= 840/);
  assert.match(page, /LazyForEach\(this\.source/);
  assert.match(page, /Slider\(\{[\s\S]*?step: 1/);
  assert.match(page, /this\.slider\(ticket, true\)[\s\S]*this\.slider\(ticket, false\)/);
  assert.match(page, /desktop_gallery_help/);
  assert.doesNotMatch(page + preview, /\bformId\b|\.binding\b|https?:\/\//);
  assert.match(preview, /icons\/NameCardPic\//);
  assert.match(preview, /icons\/AvatarIcon\//);
  assert.match(preview, /Image\(this\.picture\)[\s\S]*?ImageFit\.Cover[\s\S]*?\.scale\([\s\S]*?\.blur\(this\.blurRadius\)\s*\}\s*if \(this\.kind !== 'NameCardGallery'\)/);
  assert.equal((preview.match(/\.blur\(/g) || []).length, 1);
  assert.match(preview, /TextClock\(\)\.format\('HH:mm'\)/);
  assert.match(preview, /DecorArt\.daysLeft/);
  const read = locale => JSON.parse(fs.readFileSync(
    path.join(main, 'resources', locale, 'element/desktop_gallery.json'), 'utf8')).string;
  const keys = read('base').map(item => item.name);
  assert.equal(keys.length, new Set(keys).size);
  const used = Array.from((page + preview).matchAll(/app\.string\.(desktop_gallery_\w+)/g), m => m[1]);
  for (const name of used) assert.ok(keys.includes(name), name);
  for (const locale of 'base zh_Hans zh_Hant en de es fr id it ja ko pt ru th tr vi'.split(' ')) {
    const rows = read(locale);
    assert.deepEqual(rows.map(row => row.name), keys, locale);
    for (const item of rows) {
      assert.ok(item.value.trim(), locale + ' ' + item.name);
      if (item.name === 'desktop_gallery_days') assert.match(item.value, /%s/);
      if (item.name === 'desktop_gallery_number') assert.match(item.value, /%d/);
    }
  }
});
