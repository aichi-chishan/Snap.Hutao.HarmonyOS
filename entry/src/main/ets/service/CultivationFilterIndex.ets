import { CultivationFilterKind, CultivationFilterToken } from '../model/CultivationFilterToken';

/** A fixed vocabulary, independent of the number of saved projects and goals. */
export class CultivationFilterIndex {
  private readonly words: Map<CultivationFilterToken, string[]> = new Map<CultivationFilterToken, string[]>();
  private static readonly ELEMENTS: Record<string, string> = {
    '火': 'Pyro', '水': 'Hydro', '雷': 'Electro', '草': 'Dendro', '冰': 'Cryo', '风': 'Anemo', '岩': 'Geo'
  };
  private static readonly WEAPONS: Record<string, string[]> = {
    '1': ['单手剑', 'Sword'], '11': ['双手剑', 'Claymore'], '13': ['长柄武器', 'Polearm'],
    '10': ['法器', 'Catalyst'], '12': ['弓', 'Bow']
  };

  constructor(display: (token: CultivationFilterToken) => string) {
    for (const kind of [CultivationFilterKind.Target, CultivationFilterKind.Element,
      CultivationFilterKind.Quality, CultivationFilterKind.Weapon]) {
      for (const value of CultivationFilterToken.options(kind)) {
        const token: CultivationFilterToken = new CultivationFilterToken(kind, value);
        const aliases: string[] = CultivationFilterIndex.aliases(token);
        aliases.push(display(token));
        this.words.set(token, aliases.map((word: string): string => CultivationFilterIndex.normalize(word)));
      }
    }
  }

  private static aliases(token: CultivationFilterToken): string[] {
    switch (token.kind) {
      case CultivationFilterKind.Target:
        return token.value === '1' ? ['角色', 'Role', 'Character'] : ['武器', 'Weapon'];
      case CultivationFilterKind.Element:
        return [token.value, CultivationFilterIndex.ELEMENTS[token.value] ?? ''];
      case CultivationFilterKind.Weapon:
        return CultivationFilterIndex.WEAPONS[token.value]?.slice() ?? [];
      case CultivationFilterKind.Quality:
        if (token.value === '105') { return ['限定五星', 'Event Exclusive']; }
        return [['一星', '二星', '三星', '四星', '五星'][Number(token.value) - 1] ?? '', `${token.value}星`, `${token.value}★`,
          `${token.value} star`, `${token.value} stars`];
      default: return [];
    }
  }

  private static normalize(word: string): string {
    return word.trim().toLowerCase().replace(/([1-5])-star/g, '$1 star').replace(/\s+/g, ' ');
  }

  suggest(text: string, selected: CultivationFilterToken[]): CultivationFilterToken[] {
    const query: string = CultivationFilterIndex.normalize(text);
    if (query.length === 0 || selected.length >= CultivationFilterToken.LIMIT) { return []; }
    const used: Set<string> = new Set<string>(selected.map((token: CultivationFilterToken): string => token.key()));
    const exact: CultivationFilterToken[] = [];
    const partial: CultivationFilterToken[] = [];
    this.words.forEach((words: string[], token: CultivationFilterToken): void => {
      if (used.has(token.key())) { return; }
      if (words.includes(query)) { exact.push(token); }
      else if (words.some((word: string): boolean => word.includes(query))) { partial.push(token); }
    });
    return exact.concat(partial).slice(0, 8);
  }
}
