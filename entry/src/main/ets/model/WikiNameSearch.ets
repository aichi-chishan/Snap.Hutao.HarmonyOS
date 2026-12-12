/** 选择候选项时按武器 id 或怪物 describeId 精确匹配，键盘提交仍按自由文本匹配。 */
export class WikiNameToken {
  readonly id: number;
  readonly label: string;
  readonly icon: string;
  readonly hint: string;
  readonly key: string;
  readonly searchText: string;

  constructor(label: string, id: number = 0, icon: string = '', canonicalName: string = '', title: string = '') {
    this.label = label;
    this.id = id;
    this.icon = icon;
    this.hint = id > 0 ? `#${id}${title.length > 0 ? ' · ' + title : ''}` : '';
    this.key = id > 0 ? `id:${id}` : `text:${label.toLowerCase()}`;
    this.searchText = `${label}\n${canonicalName}\n${this.hint}`.toLowerCase();
  }
}

export class WikiNameIndex {
  private readonly items: Map<number, WikiNameToken> = new Map<number, WikiNameToken>();

  add(item: WikiNameToken): void {
    if (item.id > 0) { this.items.set(item.id, item); }
  }

  relabel(tokens: WikiNameToken[]): WikiNameToken[] {
    return tokens.map((token: WikiNameToken): WikiNameToken => this.items.get(token.id) ?? token);
  }

  /** 同组取并集。候选项只取当前输入命中的可见条目，不重复推荐已选 ID。 */
  query(selected: WikiNameToken[], draft: string): WikiNameQuery {
    return new WikiNameQuery(this.items, selected, draft);
  }
}

export class WikiNameQuery {
  private readonly items: Map<number, WikiNameToken>;
  private readonly selected: Set<number> = new Set<number>();
  private readonly terms: string[] = [];
  private readonly draft: string;
  readonly suggestions: WikiNameToken[] = [];

  constructor(items: Map<number, WikiNameToken>, selected: WikiNameToken[], draft: string) {
    this.items = items;
    this.draft = draft.trim().toLowerCase();
    for (const token of selected) {
      if (token.id > 0) { this.selected.add(token.id); }
      else { this.terms.push(token.label.toLowerCase()); }
    }
  }

  matches(id: number): boolean {
    if (this.selected.has(id)) { return true; }
    if (this.draft.length === 0 && this.terms.length === 0) { return this.selected.size === 0; }
    const item: WikiNameToken | undefined = this.items.get(id);
    if (item === undefined) { return false; }
    if (this.draft.length > 0 && item.searchText.includes(this.draft)) {
      if (this.suggestions.length < 8) { this.suggestions.push(item); }
      return true;
    }
    return this.terms.some((term: string): boolean => item.searchText.includes(term));
  }
}
