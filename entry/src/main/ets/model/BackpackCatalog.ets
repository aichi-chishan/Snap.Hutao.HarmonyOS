import { BackpackCategory, BackpackFilter, BackpackFilterChoice, BackpackFilterKind, BackpackItem, BackpackSortRule } from './BackpackData';

/** Pinned Windows category rules; unmatched IDs remain explicitly unclassified. */
export class BackpackCatalog {
  static readonly CATEGORY_NAMES: string[] = ['武器', '圣遗物', '养成道具', '食物', '材料', '小道具', '任务', '贵重道具', '摆设', '未分类'];
  static readonly RELIC_SLOTS: string[] = ['全部部位', '生之花', '死之羽', '时之沙', '空之杯', '理之冠'];
  static readonly WEAPON_TYPES: number[] = [0, 1, 11, 13, 10, 12];
  static readonly SORT_LABELS: Record<string, string> = {
    'id': '物品 ID', 'name': '名称', 'rarity': '品质', 'count': '数量', 'level': '等级',
    'refinement': '精炼', 'weaponType': '武器类型', 'lock': '锁定状态', 'score': '评分',
    'equipType': '圣遗物部位', 'set': '套装', 'mark': '标记状态',
  };

  static sortKeys(category: number): string[] {
    if (category === BackpackCategory.Weapon) { return ['rarity', 'level', 'refinement', 'weaponType', 'name', 'lock', 'count', 'id']; }
    if (category === BackpackCategory.Reliquary) { return ['score', 'level', 'rarity', 'equipType', 'set', 'lock', 'mark', 'id']; }
    return ['rarity', 'name', 'count', 'id'];
  }

  /** MaterialType from Snap.Metadata fb3e269 (7.2), absent in the older backpack reference.
   * The compact material table already contains the names, icons and ranks, but omits this field. */
  static supplementalMaterialType(itemId: number): number | undefined {
    switch (itemId) {
      case 101273:
      case 101274:
        return 4;
      case 112158:
      case 112159:
      case 112160:
      case 113093:
        return 14;
      default:
        return undefined;
    }
  }

  static category(itemId: number, referenceType: number | undefined): BackpackCategory {
    const materialType: number | undefined = referenceType ?? BackpackCatalog.supplementalMaterialType(itemId);
    if ((itemId >= 201 && itemId <= 207) || (itemId >= 141001 && itemId <= 200000) || itemId === 220007) {
      return BackpackCategory.PreciousItem;
    }
    if (itemId >= 108000 && itemId <= 108999) { return BackpackCategory.Food; }
    if (materialType !== undefined && ((itemId >= 101001 && itemId <= 101500) || (itemId >= 130001 && itemId <= 141000))) {
      return BackpackCategory.Material;
    }
    if (itemId >= 220000 && itemId <= 221000) { return BackpackCategory.Gadget; }
    if (materialType === undefined) { return BackpackCategory.Unknown; }
    if ([14, 11, 20, 6, 7, 13, 72, 73].includes(materialType)) { return BackpackCategory.UpgradeItem; }
    if ([2, 49, 64, 41, 46].includes(materialType)) { return BackpackCategory.Quest; }
    if ([5, 8, 10, 12, 22, 24, 36, 47].includes(materialType)) { return BackpackCategory.PreciousItem; }
    if ([1, 37].includes(materialType)) { return BackpackCategory.Food; }
    if ([21, 33, 32, 18, 36, 53, 28].includes(materialType)) { return BackpackCategory.Gadget; }
    return BackpackCategory.Material;
  }

  static filter(items: BackpackItem[], filter: BackpackFilter, searchIndex?: Map<BackpackItem, string>): BackpackItem[] {
    return BackpackCatalog.order(BackpackCatalog.match(items, filter, searchIndex), filter);
  }

  static match(items: BackpackItem[], filter: BackpackFilter, searchIndex?: Map<BackpackItem, string>): BackpackItem[] {
    const names: string[] = [];
    const instances: Set<string> = new Set<string>();
    const guids: Set<string> = new Set<string>();
    const draft: BackpackFilterChoice | undefined = filter.draftChoice;
    for (const name of BackpackFilter.withName(filter.names, draft ? '' : filter.keyword)) {
      const term: string = name.toLowerCase();
      // Never coerce uint64 IDs through Number or let a complete local:1 select local:10.
      if (/^(local|manual|guid):[0-9]+$/.test(term)) { instances.add(term); }
      else if (/^[0-9]{11,}$/.test(term)) { guids.add(term); }
      else { names.push(term); }
    }
    const unrestricted: boolean = names.length === 0 && instances.size === 0 && guids.size === 0;
    const choices: Map<BackpackFilterKind, Set<number>> = new Map<BackpackFilterKind, Set<number>>();
    for (const choice of draft ? filter.choices.concat([draft]) : filter.choices) {
      const values: Set<number> = choices.get(choice.kind) ?? new Set<number>();
      values.add(choice.code);
      choices.set(choice.kind, values);
    }
    const result: BackpackItem[] = items.filter((item: BackpackItem): boolean => {
      return (filter.category < 0 || filter.category === item.category) && (!filter.lockedOnly || item.isLocked === true)
        && BackpackCatalog.matchesChoices(item, choices)
        && (unrestricted || instances.has(item.instanceId) || guids.has(item.guid) ||
          (names.length > 0 && BackpackCatalog.matchesName(item, names, searchIndex)));
    });
    return result;
  }

  /** Sort only owned arrays. Equal pieces retain their source order, including local:2 before local:10. */
  static order(result: BackpackItem[], filter: BackpackFilter): BackpackItem[] {
    const legacy: boolean = filter.sortRules.length === 0;
    const sort: string = filter.sort === 'score-ascending' ? 'score' : filter.sort;
    const rules: BackpackSortRule[] = legacy && sort !== 'default'
      ? [new BackpackSortRule(sort, filter.sort !== 'score-ascending' && sort !== 'name' && sort !== 'id')] : filter.sortRules;
    result.sort((left: BackpackItem, right: BackpackItem): number => {
      for (const rule of rules) {
        const difference: number = BackpackCatalog.compare(left, right, rule);
        if (difference !== 0) { return difference; }
      }
      if (legacy && sort === 'score' && left.level !== right.level) { return right.level - left.level; }
      if (sort === 'default' || !legacy) {
        const difference: number = BackpackCatalog.categoryOrder(left, right, filter.category);
        if (difference !== 0 || filter.category === BackpackCategory.Reliquary) { return difference; }
      }
      return left.itemId - right.itemId;
    });
    return result;
  }

  /** Build once for each visible item in this display generation, never in the UIIF document. */
  private static matchesName(item: BackpackItem, names: string[], searchIndex?: Map<BackpackItem, string>): boolean {
    let text: string | undefined = searchIndex?.get(item);
    if (text === undefined) {
      text = [item.name, item.setName, item.canonicalName, item.canonicalSetName, String(item.itemId),
        item.guid, item.instanceId, item.equippedName, item.canonicalEquippedName].join('\u0000').toLowerCase();
      searchIndex?.set(item, text);
    }
    for (const name of names) {
      if (text.includes(name)) { return true; }
    }
    return false;
  }

  /** Windows ApplyDefaultSort。跨分类总览仍按 ID，显式排序优先于分类默认顺序。 */
  private static categoryOrder(left: BackpackItem, right: BackpackItem, category: number): number {
    if (category < 0) { return 0; }
    if (category === BackpackCategory.Reliquary) {
      return right.level - left.level ||
        (left.relicOrder ?? Number.MAX_SAFE_INTEGER) - (right.relicOrder ?? Number.MAX_SAFE_INTEGER);
    }
    if (category === BackpackCategory.Weapon) {
      return right.rarity - left.rarity || right.level - left.level;
    }
    return right.rarity - left.rarity;
  }

  /** Windows combines selections within the same filter with OR and across filters with AND. */
  private static matchesChoices(item: BackpackItem, choices: Map<BackpackFilterKind, Set<number>>): boolean {
    for (const kind of choices.keys()) {
      if (choices.get(kind)?.has(BackpackCatalog.filterValue(item, kind)) !== true) { return false; }
    }
    return true;
  }

  private static statusValue(actual: boolean | undefined): number {
    return actual === undefined ? 2 : Number(actual);
  }

  private static filterValue(item: BackpackItem, kind: BackpackFilterKind): number {
    switch (kind) {
      case BackpackFilterKind.Rarity: return item.rarity;
      case BackpackFilterKind.WeaponType: return item.weaponType;
      case BackpackFilterKind.EquipType: return item.equipType;
      case BackpackFilterKind.Set: return item.setId;
      case BackpackFilterKind.FoodType: return item.foodType;
      case BackpackFilterKind.FoodQuality: return item.foodQuality;
      case BackpackFilterKind.Lock: return BackpackCatalog.statusValue(item.isLocked);
      case BackpackFilterKind.Mark: return BackpackCatalog.statusValue(item.isMarked);
      case BackpackFilterKind.Owner: return item.equippedAvatarId ?? -1;
      case BackpackFilterKind.Equipped:
        return item.equippedAvatarId === undefined ? 2 : Number(item.equippedAvatarId > 0);
      case BackpackFilterKind.Purchased:
        return item.purchasedAppendPropIds === undefined ? 2 : Number(item.purchasedAppendPropIds.length > 0);
      default: return -1;
    }
  }

  private static compare(left: BackpackItem, right: BackpackItem, rule: BackpackSortRule): number {
    if (rule.key === 'name' || rule.key === 'set') {
      const a: string = rule.key === 'name' ? left.name : left.setName;
      const b: string = rule.key === 'name' ? right.name : right.setName;
      if ((a.length === 0) !== (b.length === 0)) { return a.length === 0 ? 1 : -1; }
      // Windows string.CompareOrdinal compares UTF-16 code units independently of the device locale.
      const order: number = a === b ? 0 : (a < b ? -1 : 1);
      return rule.descending ? -order : order;
    }
    const a: number | undefined = BackpackCatalog.sortValue(left, rule.key);
    const b: number | undefined = BackpackCatalog.sortValue(right, rule.key);
    if (a === undefined) { return b === undefined ? 0 : 1; }
    if (b === undefined) { return -1; }
    return rule.descending ? b - a : a - b;
  }

  private static sortValue(item: BackpackItem, key: string): number | undefined {
    switch (key) {
      case 'score': return item.score.available ? item.score.value : undefined;
      case 'level': return item.level;
      case 'count': return item.count;
      case 'rarity': return item.rarity > 0 ? item.rarity : undefined;
      case 'refinement': return BackpackCatalog.weaponRank(item);
      case 'weaponType': return item.weaponType > 0 ? item.weaponType : undefined;
      case 'equipType': return item.equipType > 0 ? item.equipType : undefined;
      case 'lock': return item.isLocked === undefined ? undefined : Number(item.isLocked);
      case 'mark': return item.isMarked === undefined ? undefined : Number(item.isMarked);
      default: return item.itemId;
    }
  }

  /** UIIF affix indices and Windows archive refinement indices are both zero based. */
  static weaponRank(item: BackpackItem): number | undefined {
    let rank: number = 0;
    for (const index of item.affixMap.values()) { rank = Math.max(rank, index + 1); }
    return rank > 0 ? rank : (item.refinementRank !== undefined ? item.refinementRank + 1 : undefined);
  }

  static detail(item: BackpackItem): string {
    if (item.kind === 'weapon') {
      const ranks: string[] = [];
      item.affixMap.forEach((index: number, id: number) => ranks.push(`${id} → ${index + 1} 阶`));
      if (ranks.length === 0 && item.refinementRank !== undefined) { ranks.push(`${item.refinementRank + 1} 阶`); }
      return `Lv.${item.level} · 突破 ${item.promoteLevel} · 精炼 ${ranks.length > 0 ? ranks.join('、') : '未提供'}`;
    }
    if (item.kind === 'reliquary') {
      const main: string = item.mainStat || `主词条 #${item.mainPropId}`;
      return `+${item.level - 1} · ${main} · ${item.appendPropIds.length} 条副词条记录`;
    }
    return `数量 ${item.count}`;
  }
}

/** Cache only default category orders and one active custom order. Never retain query-specific lists. */
export class BackpackOrderIndex {
  private source: BackpackItem[] = [];
  private readonly groups: Map<number, BackpackItem[]> = new Map<number, BackpackItem[]>();
  private readonly defaults: Map<number, BackpackItem[]> = new Map<number, BackpackItem[]>();
  private customKey: string = '';
  private custom: BackpackItem[] = [];

  reset(rows: BackpackItem[]): number[] {
    this.source = rows;
    this.groups.clear();
    this.defaults.clear();
    this.customKey = '';
    this.custom = [];
    const sizes: number[] = [rows.length];
    for (let id: number = 0; id < BackpackCatalog.CATEGORY_NAMES.length; id++) { sizes.push(0); }
    for (const item of rows) {
      let group: BackpackItem[] | undefined = this.groups.get(item.category);
      if (group === undefined) {
        group = [];
        this.groups.set(item.category, group);
      }
      group.push(item);
      sizes[item.category + 1]++;
    }
    return sizes;
  }

  matches(filter: BackpackFilter, searchIndex: Map<BackpackItem, string>): BackpackItem[] {
    const category: number = filter.category;
    const choices: BackpackItem[] = category < 0 ? this.source : this.groups.get(category) ?? [];
    if (filter.sortRules.length === 0 && filter.sort === 'default') {
      let ordered: BackpackItem[] | undefined = this.defaults.get(category);
      if (ordered === undefined) {
        ordered = BackpackCatalog.order(choices.slice(), filter);
        this.defaults.set(category, ordered);
      }
      return BackpackCatalog.match(ordered, filter, searchIndex);
    }
    const key: string = category + ':' + filter.sort + ':' +
      filter.sortRules.map((rule: BackpackSortRule): string => rule.key + (rule.descending ? '-' : '+')).join(',');
    if (key !== this.customKey) {
      this.custom = BackpackCatalog.order(choices.slice(), filter);
      this.customKey = key;
    }
    return BackpackCatalog.match(this.custom, filter, searchIndex);
  }
}
