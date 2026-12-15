// Exercise the production UIIF, display, language and filtering paths with packaged data.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const raw = path.resolve(root, '../resources/rawfile');
const ids = [101273, 101274, 112158, 112159, 112160, 113093];
const document = values => JSON.stringify({ info: { uiif_version: 'v1.0' },
  list: values.map(itemId => ({ itemId, material: { count: 3 } })) });

function harness() {
  const state = { locale: 'en', reads: [], failed: false };
  const read = async name => {
    state.reads.push(name);
    if (state.failed && name === 'metadata/material_meta.json') throw Error('transient');
    return fs.readFileSync(path.join(raw, name));
  };
  const mocks = {
    '@kit.ArkTS': { util: { TextDecoder: { create: () => ({ decodeToString: bytes => bytes.toString('utf8') }) } } },
    'common/AppContext': { AppContextProvider: { getResourceManager: () => ({ getRawFileContent: read }) } },
    'common/Logger': { Logger: { info() {}, warn() {} } },
    'data/local/BundledText': { BundledText: { read } },
    'data/repo/BackpackRepo': { BackpackRepo: { getItems: async () => state.items } },
    'data/repo/CultivationRepo': {}, 'data/repo/InventoryRepo': {},
    'service/InventoryService': {}, 'service/UiifImportJob': {}, 'service/UiifExportJob': {},
    'service/BaseValueService': { Curve3: class {} },
    'service/AppLocaleService': { AppLocaleService: { current: () => state.locale } },
    'service/GameDataService': { GameDataService: {
      readMetadataFile: async name => (await read('metadata/' + name)).toString('utf8'),
      readLanguageFiles: async name => [(await read('metadata/' + name)).toString('utf8')],
    } },
  };
  const modules = new Map();
  function load(name) {
    if (mocks[name]) return mocks[name];
    if (modules.has(name)) return modules.get(name).exports;
    const filename = path.join(root, name + '.ets');
    const result = ts.transpileModule(fs.readFileSync(filename, 'utf8'), { reportDiagnostics: true,
      compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS } });
    assert.equal(result.diagnostics.length, 0, name);
    const mod = { exports: {} };
    modules.set(name, mod);
    vm.runInThisContext('(function(require,module,exports){' + result.outputText + '\n})', { filename })(
      key => load(key.startsWith('@kit.') ? key : path.posix.join(path.posix.dirname(name), key)), mod, mod.exports);
    return mod.exports;
  }
  return { state, service: load('service/BackpackService').BackpackService, codec: load('model/UIIFCodec').UIIFCodec,
    catalog: load('model/BackpackCatalog').BackpackCatalog, ...load('model/BackpackData') };
}

test('7.2 materials participate in UIIF classification, Windows kind lookup and localized filtering', async () => {
  const { state, service, codec, catalog, BackpackCategory: category,
    BackpackFilter, BackpackFilterChoice, BackpackFilterKind } = harness();
  const unknown = 4294967295;
  const lookup = await service.itemKindLookup();
  for (const id of ids) assert.equal(lookup.get(id), 'material');
  assert.equal(lookup.get(unknown), '');
  const text = document([...ids, unknown]);
  const parsed = await service.prepareImport(text);
  const categories = [category.Material, category.Material, category.UpgradeItem, category.UpgradeItem,
    category.UpgradeItem, category.UpgradeItem, category.Unknown];
  assert.deepEqual(parsed.items.map(row => row.category), categories);
  state.items = codec.parse(document([104003, unknown])).items;
  await service.getItems(1);
  assert.ok(!state.reads.includes('metadata/material_meta.json'), 'unrelated bags do not need the supplement');

  // Older snapshots persisted Unknown. Merely displaying them must leave all original item JSON untouched.
  state.items = codec.parse(text).items;
  const original = state.items.map(row => row.rawJson);
  const english = await service.getItems(1);
  assert.deepEqual(english.map(row => row.category), categories);
  assert.deepEqual(english.slice(0, 6).map(row => row.name), ['Fairy Wormwood', 'Kristallfold', 'Snowborn Heartshard',
    'Snowborn Mirrorheart', 'Snowborn Heart of Ignorance', 'Shattered Stability Anchor']);
  assert.deepEqual(english.slice(0, 6).map(row => row.icon), ids.map(id => 'UI_ItemIcon_' + id));
  assert.deepEqual(english.slice(0, 6).map(row => row.rarity), [0, 0, 2, 3, 4, 4]);
  assert.equal(english[6].icon, '');
  assert.equal(english[6].canonicalName, '');
  assert.deepEqual(english.map(row => row.rawJson), original);
  assert.equal(state.reads.filter(name => name === 'metadata/material_meta.json').length, 1);
  assert.ok(!state.reads.some(name => name.startsWith('backpack/materials/')));
  const filter = new BackpackFilter();
  filter.category = category.UpgradeItem;
  filter.choices = [new BackpackFilterChoice(BackpackFilterKind.Rarity, 4, '')];
  assert.deepEqual(catalog.filter(english, filter).map(row => row.itemId), [112160, 113093]);
  for (const keyword of ['稳定锚', 'stability anchor']) {
    filter.keyword = keyword;
    assert.deepEqual(catalog.filter(english, filter).map(row => row.itemId), [113093]);
  }
  const detail = await service.describe(english[5]);
  assert.equal(detail.type, 'Character Level-Up Material');
  assert.match(detail.description, /anchor/i);

  state.locale = 'zh-Hans';
  state.items = codec.parse(text).items;
  state.items[2].category = category.PreciousItem;
  const chinese = await service.getItems(1);
  assert.deepEqual(chinese.slice(0, 6).map(row => row.name), english.slice(0, 6).map(row => row.canonicalName));
  assert.equal(chinese[2].category, category.PreciousItem, 'preserve a manual category');
  assert.equal(chinese[5].name, '破碎的稳定锚');
  assert.equal(chinese[6].category, category.Unknown);
  assert.deepEqual(chinese.map(row => row.rawJson), original);
  assert.equal(state.reads.filter(name => name === 'backpack/reference.json').length, 1);
});

test('a missing material table leaves localized labels available and a later single-item refresh can recover', async () => {
  const { state, service, codec, BackpackCategory: category } = harness();
  state.items = codec.parse(document([112158])).items;
  state.failed = true;
  const [item] = await service.getItems(1);
  assert.equal(item.name, 'Snowborn Heartshard');
  assert.equal(item.category, category.UpgradeItem);
  assert.equal(item.icon, '');
  state.failed = false;
  await service.displayChange(item);
  assert.equal(item.icon, 'UI_ItemIcon_112158');
  assert.equal(item.canonicalName, '雪结片心');
  assert.equal(item.rarity, 2);
});
