/** A selected item keeps its weapon ID or monster describeId across locale changes. */
export class WikiNameToken {
  readonly id: number;
  readonly label: string;
  readonly canonicalName: string;
  readonly icon: string;
  readonly hint: string;
  readonly key: string;
  readonly searchText: string;

  constructor(label: string, id: number = 0, icon: string = '', canonicalName: string = '', title: string = '') {
    this.label = label;
    this.canonicalName = canonicalName;
    this.id = id;
    this.icon = icon;
    this.hint = id > 0 ? `#${id}${title.length > 0 ? ' · ' + title : ''}` : '';
    this.key = id > 0 ? `id:${id}` : `text:${label.toLowerCase()}`;
    this.searchText = `${label}\n${canonicalName}\n${this.hint}`.toLowerCase();
  }
}

export class WikiNameIndex {
  private readonly items: Map<number, WikiNameToken> = new Map<number, WikiNameToken>();
  private names: Map<string, number> | undefined = undefined;

  add(item: WikiNameToken): void {
    if (item.id > 0) { this.items.set(item.id, item); this.names = undefined; }
  }

  /** Only a unique full display or canonical name is an identity. Suggestions are capped and may omit a duplicate. */
  uniqueName(input: string): WikiNameToken | undefined {
    const text: string = input.trim().toLowerCase();
    if (!text) { return undefined; }
    if (this.names === undefined) {
      const names: Map<string, number> = new Map<string, number>();
      for (const item of this.items.values()) {
        for (const name of [item.label, item.canonicalName]) {
          const key: string = name.trim().toLowerCase();
          if (!key) { continue; }
          const existing: number | undefined = names.get(key);
          names.set(key, existing === undefined || existing === item.id ? item.id : 0);
        }
      }
      this.names = names;
    }
    return this.items.get(this.names.get(text) ?? 0);
  }

  relabel(tokens: WikiNameToken[]): WikiNameToken[] {
    return tokens.map((token: WikiNameToken): WikiNameToken => this.items.get(token.id) ?? token);
  }

  /** 同组取并集。候选项只取当前输入命中的可见条目，不重复推荐已选 ID。 */
  query(selected: WikiNameToken[], draft: string): WikiNameQuery {
    return new WikiNameQuery(this.items, selected, draft);
  }
}

/** Sorted catalog metadata has no page, filter, selection or query state. */
export class WikiNameSnapshot<T> {
  readonly version: number;
  readonly names: WikiNameIndex = new WikiNameIndex();
  private readonly rows: T[];

  constructor(source: T[], version: number, order: (a: T, b: T) => number, project: (item: T) => WikiNameToken) {
    this.version = version;
    this.rows = source.slice().sort(order);
    for (const item of this.rows) { this.names.add(project(item)); }
  }

  /** ArkUI observes a page-local array. The underlying catalog rows are immutable for one metadata revision. */
  copyRows(): T[] { return this.rows.slice(); }
}

/** Key on the actual locale-specific catalog. Weak keys let an unloaded catalog retire with its index. */
export class WikiNameCache<T> {
  private readonly snapshots: WeakMap<T[], WikiNameSnapshot<T>> = new WeakMap<T[], WikiNameSnapshot<T>>();

  /** An explicit metadata refresh can update names in place without changing the array or UI version. */
  invalidate(source: T[]): void { this.snapshots.delete(source); }

  get(source: T[], version: number, order: (a: T, b: T) => number, project: (item: T) => WikiNameToken): WikiNameSnapshot<T> {
    const previous: WikiNameSnapshot<T> | undefined = this.snapshots.get(source);
    if (previous !== undefined && previous.version === version) { return previous; }
    const result: WikiNameSnapshot<T> = new WikiNameSnapshot<T>(source, version, order, project);
    this.snapshots.set(source, result);
    return result;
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
