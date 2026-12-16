import { BackpackCategory, BackpackFilterChoice, BackpackFilterKind } from './BackpackData';

/** Only the current category's finite filter vocabulary is searched. Do not rescan items on each keypress. */
export class BackpackFilterIndex {
  readonly category: number;
  private readonly exact: Map<string, BackpackFilterChoice | undefined> =
    new Map<string, BackpackFilterChoice | undefined>();
  private readonly words: Map<BackpackFilterChoice, string[]> = new Map<BackpackFilterChoice, string[]>();

  constructor(category: number, choices: BackpackFilterChoice[], display: (choice: BackpackFilterChoice) => string) {
    this.category = category;
    for (const choice of choices) {
      const names: string[] = [choice.label, display(choice)];
      if (choice.kind === BackpackFilterKind.Rarity) {
        names.push(`${choice.code}星`, `${choice.code}★`, `${choice.code} stars`, `${choice.code} star`);
      }
      const known: string[] = BackpackFilterIndex.ALIASES[choice.label] ?? [];
      const aliases: string[] = Array.isArray(known) ? known : [];
      const words: string[] = [];
      for (const raw of names.concat(aliases)) {
        const term: string = BackpackFilterIndex.key(raw);
        if (term.length === 0 || words.includes(term)) { continue; }
        words.push(term);
        if (!this.exact.has(term)) { this.exact.set(term, choice); }
        else if (this.exact.get(term) !== choice) { this.exact.set(term, undefined); }
      }
      if (words.length > 0) { this.words.set(choice, words); }
    }
  }

  private static readonly ALIASES: Record<string, string[]> = {
    '已锁定': ['Locked'], '未锁定': ['Unlocked'], '锁定未知': ['Lock state unknown'],
    '已标记': ['Marked'], '未标记': ['Unmarked'], '标记未知': ['Mark state unknown'],
    '已装备': ['Equipped', '已穿戴'], '未装备': ['Unequipped', '未穿戴'], '装备状态未知': ['Equipment unknown'],
    '已购定向词条': ['Purchased affixes'], '未购定向词条': ['No purchased affixes'],
    '单手剑': ['Sword'], '双手剑': ['Claymore'], '法器': ['Catalyst'], '弓': ['Bow'], '长柄武器': ['Polearm'],
    '生之花': ['Flower of Life'], '死之羽': ['Plume of Death'], '时之沙': ['Sands of Eon'],
    '空之杯': ['Goblet of Eonothem'], '理之冠': ['Circlet of Logos'],
  };

  static kinds(category: number): BackpackFilterKind[] {
    const kinds: BackpackFilterKind[] = [BackpackFilterKind.Rarity];
    if (category === BackpackCategory.Weapon) { kinds.push(BackpackFilterKind.WeaponType); }
    if (category === BackpackCategory.Reliquary) {
      kinds.push(BackpackFilterKind.EquipType, BackpackFilterKind.Set, BackpackFilterKind.Mark, BackpackFilterKind.Purchased);
    }
    if (category === BackpackCategory.Weapon || category === BackpackCategory.Reliquary) {
      kinds.push(BackpackFilterKind.Equipped);
    }
    if (category < 0 || category === BackpackCategory.Weapon || category === BackpackCategory.Reliquary) {
      kinds.push(BackpackFilterKind.Lock, BackpackFilterKind.Owner);
    }
    if (category === BackpackCategory.Food) { kinds.push(BackpackFilterKind.FoodType, BackpackFilterKind.FoodQuality); }
    return kinds;
  }

  static key(text: string): string {
    const value: string = text.trim().toLowerCase().replace(/\s+/g, ' ').replace(/([1-5])-star/g, '$1 star');
    // Do not steal numeric item IDs, uint64 GUIDs, or the application's explicit instance syntax.
    return /^(?:(?:guid|manual|local):)?\d+$/.test(value) ? '' : value;
  }

  match(text: string): BackpackFilterChoice | undefined {
    return this.exact.get(BackpackFilterIndex.key(text));
  }

  suggest(text: string, selected: BackpackFilterChoice[]): BackpackFilterChoice[] {
    const term: string = BackpackFilterIndex.key(text);
    if (!term) { return []; }
    const exact: BackpackFilterChoice | undefined = this.exact.get(term);
    const hits: BackpackFilterChoice[] = [];
    for (const candidate of this.words.keys()) {
      if (selected.some((row: BackpackFilterChoice): boolean =>
        row.kind === candidate.kind && row.code === candidate.code)) { continue; }
      const words: string[] = this.words.get(candidate) ?? [];
      if (candidate === exact) { hits.unshift(candidate); }
      else if (hits.length < 8 && words.some((word: string): boolean => word.includes(term))) { hits.push(candidate); }
    }
    return hits.slice(0, 8);
  }
}
