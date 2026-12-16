// Usage: node scripts/generate-backpack-filter-reference.cjs <Snap.Metadata/Genshin/CHS>
const { readFileSync, writeFileSync } = require('node:fs');
const { join, resolve } = require('node:path');

const root = process.argv[2];
if (!root) throw new Error('Pass the Snap.Metadata Genshin/CHS directory');
const read = (name) => JSON.parse(readFileSync(join(root, `${name}.json`), 'utf8').replace(/^\uFEFF/, ''));

const sets = read('ReliquarySet');
const setNames = new Map(sets.map(set => [set.SetId, set.Name]));
if (setNames.size !== sets.length) { throw new Error('Duplicate relic set ID'); }
// Game record snapshots can use EquipAffixId or an extended EquipAffixIds entry for set.id.
// Index only identifiers declared in the metadata. A one-piece set has no four-piece effect.
const relicSetAliases = {};
for (const set of sets) {
  if (!Number.isSafeInteger(set.SetId) || set.SetId <= 0 || !Array.isArray(set.EquipAffixIds)) {
    throw new Error('Invalid relic set metadata');
  }
  for (const id of [set.EquipAffixId, ...set.EquipAffixIds]) {
    if (id === 0) continue;
    if (!Number.isSafeInteger(id) || id < 0 || setNames.has(id) ||
        (Object.hasOwn(relicSetAliases, id) && relicSetAliases[id] !== set.SetId)) {
      throw new Error('Invalid or conflicting relic set alias');
    }
    relicSetAliases[id] = set.SetId;
  }
}
const reliquaries = {};
const relicOrder = {};
for (const item of read('Reliquary')) {
  const previous = reliquaries[item.Icon];
  if (previous && (previous.equipType !== item.EquipType || previous.setId !== item.SetId)) {
    throw new Error(`Conflicting relic metadata: ${item.Icon}`);
  }
  reliquaries[item.Icon] = { equipType: item.EquipType, setId: item.SetId, setName: setNames.get(item.SetId) ?? '' };
  // Different rarities share icons. SortOrder belongs to the set and rarity pair.
  const key = `${item.SetId}:${item.RankLevel}`;
  if (!Number.isSafeInteger(item.SortOrder) || item.SortOrder < 0 ||
      (Object.hasOwn(relicOrder, key) && relicOrder[key] !== item.SortOrder)) {
    throw new Error(`Invalid or conflicting relic sort order: ${key}`);
  }
  relicOrder[key] = item.SortOrder;
}

const food = {};
for (const recipe of read('CookRecipe')) {
  for (const [quality, item] of recipe.QualityOutput.entries()) {
    // BackpackViewModel.cs uses the first recipe output for each material ID.
    food[item.Id] ??= { type: recipe.FoodType, quality };
  }
}

const output = resolve(__dirname, '../entry/src/main/resources/rawfile/backpack/filters.json');
writeFileSync(output, `${JSON.stringify({ reliquaries, food, relicOrder, relicSetAliases })}\n`);
