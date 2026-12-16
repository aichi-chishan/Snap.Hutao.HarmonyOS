/** A facet keeps the canonical key already used by the weapon filter sheet across locale changes. */
export class WikiWeaponFacet {
  readonly group: number;
  readonly value: string;
  readonly label: string;
  readonly key: string;

  constructor(group: number, value: string, label: string) {
    this.group = group;
    this.value = value;
    this.label = label;
    this.key = `${group}:${value}`;
  }
}

/** Search aliases only. The visible label always comes from the same resources as the filter sheet. */
export class WikiWeaponFilter {
  static readonly LIMIT: number = 5;
  static readonly QUALITIES: string[] = ['一星', '二星', '三星', '四星', '五星'];
  private static readonly ALIASES: Record<string, string[]> = {
    '单手剑': ['Sword'], '双手剑': ['Claymore'], '长柄武器': ['Polearm'], '弓': ['Bow'], '法器': ['Catalyst'],
    '攻击力': ['ATK', 'ATK%'], '防御力': ['DEF', 'DEF%'], '生命值': ['HP', 'HP%'],
    '暴击率': ['CRIT Rate'], '暴击伤害': ['CRIT DMG', 'CRIT Damage', '暴伤'],
    '元素充能效率': ['Energy Recharge', '充能'], '元素精通': ['Elemental Mastery', '精通'],
    '物理伤害加成': ['Physical DMG Bonus', 'Physical Damage Bonus']
  };
  private readonly terms: Map<string, WikiWeaponFacet> = new Map<string, WikiWeaponFacet>();
  readonly items: WikiWeaponFacet[] = [];
  private maxWords: number = 1;

  constructor(groups: string[][] = [], display?: (value: string) => string) {
    for (let group: number = 0; group < groups.length; group++) {
      for (const value of groups[group]) {
        const facet: WikiWeaponFacet = new WikiWeaponFacet(group, value, display?.(value) ?? value);
        this.items.push(facet);
        this.register(facet, value);
        this.register(facet, facet.label);
        if (group === 0) {
          const rank: number = WikiWeaponFilter.QUALITIES.indexOf(value) + 1;
          this.register(facet, `${rank}星`);
          this.register(facet, `${rank}★`);
          this.register(facet, `${rank} star`);
          this.register(facet, `${rank} stars`);
        }
        for (const alias of WikiWeaponFilter.ALIASES[value] ?? []) { this.register(facet, alias); }
      }
    }
  }

  private static normalize(text: string): string {
    return text.trim().toLowerCase().replace(/([1-5])-star/g, '$1 star').replace(/[\s,，、]+/g, ' ').trim();
  }

  private register(facet: WikiWeaponFacet, label: string): void {
    const key: string = WikiWeaponFilter.normalize(label);
    if (!key) { return; }
    this.terms.set(key, facet);
    this.maxWords = Math.max(this.maxWords, key.split(' ').length);
  }

  /** Only consume an entire recognized phrase. A weapon such as "Sword of Descension" remains one name. */
  parse(text: string): WikiWeaponFacet[] {
    const key: string = WikiWeaponFilter.normalize(text);
    if (!key) { return []; }
    const exact: WikiWeaponFacet | undefined = this.terms.get(key);
    if (exact !== undefined) { return [exact]; }
    if (!key.includes(' ')) { return []; }
    const words: string[] = key.split(' ');
    const result: WikiWeaponFacet[] = [];
    let start: number = 0;
    while (start < words.length) {
      let end: number = Math.min(words.length, start + this.maxWords);
      let match: WikiWeaponFacet | undefined = undefined;
      while (end > start) {
        match = this.terms.get(words.slice(start, end).join(' '));
        if (match !== undefined) { break; }
        end--;
      }
      if (match === undefined) { return []; }
      if (!result.includes(match)) { result.push(match); }
      start = end;
    }
    return result;
  }

  suggest(text: string, chosen: WikiWeaponFacet[]): WikiWeaponFacet[] {
    const key: string = WikiWeaponFilter.normalize(text);
    const result: WikiWeaponFacet[] = [];
    if (!key) { return result; }
    const exact: WikiWeaponFacet | undefined = this.terms.get(key);
    if (exact !== undefined && !chosen.includes(exact)) { result.push(exact); }
    for (const term of this.terms.keys()) {
      if (!term.includes(key)) { continue; }
      const item: WikiWeaponFacet | undefined = this.terms.get(term);
      if (item !== undefined && !chosen.includes(item) && !result.includes(item)) { result.push(item); }
      if (result.length === 8) { break; }
    }
    return result;
  }
}
