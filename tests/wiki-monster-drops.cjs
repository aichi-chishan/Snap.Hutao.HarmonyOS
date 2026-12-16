// Exercise the actual Wiki page projection, metadata joins and resources without a device.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const read = file => fs.readFileSync(path.join(root, file), 'utf8').replaceAll('\r\n', '\n');
const metadata = file => read('resources/rawfile/metadata/' + file);
const page = read('ets/pages/WikiMonsterPage.ets');
const display = read('ets/components/WikiDisplay.ets');

function harness() {
  let locale = 'zh-Hans';
  const mocks = {
    'service/AppLocaleService': { AppLocaleService: { current: () => locale } },
    'service/GameDataService': { GameDataService: {
      readMetadataFile: async file => metadata(file), readLanguageFiles: async file => [metadata(file)],
    } },
    'common/Logger': { Logger: { info() {}, warn() {} } },
  };
  function load(name) {
    if (mocks[name]) return mocks[name];
    const out = ts.transpileModule(read('ets/' + name + '.ets'), { reportDiagnostics: true, compilerOptions: {
      target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS,
    } });
    assert.equal(out.diagnostics.length, 0, name);
    const mod = { exports: {} };
    mocks[name] = mod.exports;
    vm.runInThisContext('(function(require,module,exports){' + out.outputText + '\n})')(
      key => load(path.posix.join(path.posix.dirname(name), key)), mod, mod.exports);
    return mod.exports;
  }
  const { WikiMetaService: wiki, WikiDetailStyle: style } = load('service/WikiMetaService');
  const logic = display.slice(0, display.indexOf('@Builder')) + '\nexport class Drops {\n' +
    page.slice(page.indexOf('  matName('), page.indexOf('  filtered()')) + '\n}';
  const code = ts.transpileModule(logic, { reportDiagnostics: true,
    compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS } });
  assert.equal(code.diagnostics.length, 0);
  const env = { exports: {}, WikiMetaService: wiki, $r: name => name };
  vm.runInNewContext(code.outputText, env);
  const card = new env.exports.Drops();
  return { wiki, style, card, async select(language) {
    locale = language;
    card.materials = await wiki.getMonsterDrops();
  } };
}

test('Wiki detail text keeps localized quotes, marked refinement values and unmarked conditions distinct', async () => {
  const { wiki, style, select } = harness();
  for (const language of ['zh-Hans', 'en']) {
    await select(language);
    const boss = (await wiki.getMonsters()).find(item => item.describeId === 21005);
    const quote = wiki.detailParts(boss.description, boss.descriptionMarkup);
    assert.equal(quote.map(part => part.text).join(''), boss.description);
    assert.deepEqual(quote.map(part => part.style), [style.Plain, style.Italic, style.Plain]);
    assert.match(quote[1].text, language === 'en' ? /nature of the 'Abyss'/ : /『深渊』之本质/);
    assert.match(quote[2].text, /^\n—/);

    const weapon = (await wiki.getWeapons()).find(item => item.id === 13501);
    for (const [rank, values] of [[0, ['20%', '0.8%', '1%']], [4, ['40%', '1.6%', '1.8%']]]) {
      const parts = wiki.detailParts(weapon.affixDesc[rank], weapon.affixMarkup[rank]);
      assert.equal(parts.map(part => part.text).join(''), weapon.affixDesc[rank]);
      assert.deepEqual(parts.filter(part => part.style === style.Emphasis).map(part => part.text), values);
      assert.ok(parts.some(part => part.style === style.Plain && part.text.includes('50%')));
      if (language === 'en') assert.equal(parts[0].text, 'HP increased by ');
    }
    const tao = (await wiki.getAvatars(false)).find(item => item.id === 10000046);
    assert.deepEqual(tao.costumes.slice(0, 2).map(item => [item.id, item.name, item.isDefault]),
      [[204600, language === 'en' ? 'Plum Blossom Bouquet' : '折梅留芳', true],
        [204601, language === 'en' ? 'Cherries Snow-Laden' : '宿雪桃红', false]]);
    assert.match(tao.costumes[0].description, language === 'en' ? /daily work clothes/ : /日常装束/);
  }
  const weaponPage = read('ets/pages/WikiWeaponPage.ets');
  assert.match(weaponPage, /WikiDetailText\(\{ plainText: this\.current!\.affixDesc\[this\.refinementIndex\][\s\S]*?markupText: this\.current!\.affixMarkup\[this\.refinementIndex\]/);
  assert.match(page, /WikiDetailText\(\{ plainText: this\.current!\.description, markupText: this\.current!\.descriptionMarkup/);
});

test('Unsupported, damaged or excessive Wiki markup falls back to the complete cleaned paragraph', () => {
  const { wiki, style } = harness();
  for (const raw of [
    'Unmarked 50%', 'Incomplete <i>quote', '<color=#12345678>12%</color>',
    '<i>outer <color=#99FFFFFF>nested</color></i>', '<i>start</i><b>end</b>',
    '<color=#99FFFFFF>10%</color>'.repeat(150), '<i>' + 'X'.repeat(8193) + '</i>',
  ]) {
    const clean = wiki.cleanText(raw);
    const parts = wiki.detailParts(clean, raw);
    assert.equal(parts.length, 1);
    assert.equal(parts[0].style, style.Plain);
    assert.equal(parts[0].text, clean);
  }
  const spaced = 'ATK +<color=#99FFFFFF>12{NON_BREAK_SPACE}%</color> for 3 s';
  const parts = wiki.detailParts(wiki.cleanText(spaced), wiki.detailMarkup(spaced));
  assert.equal(parts[1].text, '12\u00a0%');
  assert.equal(parts[1].style, style.Emphasis);
});

test('Electro Hypostasis keeps distinct relic ranks despite identical names and icons in both languages', async () => {
  const { card, wiki, select } = harness();
  const boss = (await wiki.getMonsters()).find(item => item.describeId === 401);
  for (const id of [400089, 400088, 400033, 400032, 113002]) assert.ok(boss.drops.includes(id));
  for (const [language, relic, material, gold, purple] of [
    ['zh-Hans', '角斗士的终幕礼', '雷光棱镜', '五星', '四星'],
    ['en', "Gladiator's Finale", 'Lightning Prism', '5 Stars', '4 Stars'],
  ]) {
    await select(language);
    const labels = new Map(JSON.parse(read('resources/' + language.replace('-', '_') + '/element/ui_labels.json'))
      .string.map(label => ['app.string.' + label.name, label.value]));
    for (const id of [400089, 400088]) {
      assert.equal(card.matName(id), relic);
      assert.equal(card.matIcon(id), 'UI_RelicIcon_15001_4');
      assert.equal(card.matCategory(id), 'RelicIcon');
    }
    assert.equal(labels.get(card.dropQuality(400089)), gold);
    assert.equal(labels.get(card.dropQuality(400088)), purple);
    assert.equal(card.dropQualityColor(400089), 'app.color.five_star_text');
    assert.equal(card.dropQualityColor(400088), 'app.color.four_star_text');
    assert.equal(card.matName(400033), card.matName(400032));
    assert.deepEqual([card.dropRank(400033), card.dropRank(400032)], [4, 3]);
    assert.equal(card.matName(113002), material);
    assert.equal(card.matCategory(113002), 'ItemIcon');
    assert.equal(labels.get(card.dropQuality(113002)), purple);
    const original=card.dropQuality.bind(card);
    card.getUIContext=()=>({getHostContext:()=>({resourceManager:{getStringSync:id=>labels.get(id)}})});
    card.dropQuality=id=>({id:original(id)});
    assert.equal(card.spokenQuality(400089),gold);
    assert.equal(card.spokenQuality(400088),purple);
    card.getUIContext=()=>{throw Error('window closed')};
    assert.equal(card.spokenQuality(400089),'');
    card.dropQuality=original;
  }
});

test('unknown ranks and missing drops never invent a rarity, while the numeric identity remains readable', () => {
  const { card } = harness();
  card.materials = new Map();
  assert.equal(card.matName(999999), '999999');
  assert.equal(card.matIcon(999999), '');
  assert.equal(card.dropQuality(999999), '');
  for (const r of [0, -1, 1.5, 6, NaN, undefined]) {
    card.materials.set(999999, { n: 'Unknown rank', i: 'UI_ItemIcon_999999', r });
    assert.equal(card.matName(999999), 'Unknown rank');
    assert.equal(card.dropRank(999999), 0);
    assert.equal(card.spokenQuality(999999), '');
    assert.equal(card.dropQuality(999999), '');
  }
  card.materials.set(999999, { n: '', i: 'UI_ItemIcon_999999', r: 2 });
  assert.equal(card.matName(999999), '999999');
  assert.equal(card.matIcon(999999), 'UI_ItemIcon_999999');
  assert.equal(card.dropQuality(999999), 'app.string.ui_model_intrinsic_item_quality_green');
  const ui = page.slice(page.indexOf('  dropsCard()'), page.indexOf('  monStat('));
  assert.match(ui, /if \(this\.dropRank\(id\) > 0\)[\s\S]*Text\(this\.dropQuality\(id\)\)/);
  assert.match(ui, /accessibilityText\(this\.matName\(id\)\)\.accessibilityDescription\(this\.spokenQuality\(id\)\)/);
  assert.match(ui, /drop_\$\{id\}_\$\{index\}_\$\{this\.dropRank\(id\)\}_\$\{this\.appliedLocaleVersion\}/);
});
