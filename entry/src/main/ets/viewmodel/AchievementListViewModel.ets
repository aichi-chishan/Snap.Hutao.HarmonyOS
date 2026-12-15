import { AchievementEntry, AchievementRecord, AchievementStats, CategoryStats } from '../model/AchievementData';

/** Each stage has its own ID, status and archive. Filtered lists only copy references to these snapshots. */
export class AchievementRow {
  archiveId: number;
  categoryId: number;
  categoryName: string;
  entry: AchievementEntry;
  completed: boolean;
  timestamp: number;
  progress: number;
  private searchText: string | undefined = undefined;

  constructor(archiveId: number, group: CategoryStats, entry: AchievementEntry, record?: AchievementRecord) {
    this.archiveId = archiveId;
    this.categoryId = group.category.id;
    this.categoryName = group.category.name;
    this.entry = entry;
    this.completed = AchievementRecord.isDone(record);
    const time: number = record?.timestamp ?? 0;
    this.timestamp = this.completed && time > 0 && time < 253402271999 ? time : 0;
    this.progress = record?.status === 1 ? record.current : -1;
  }

  /** Never infer completion from an imported count, even when it reaches or exceeds the target. */
  progressText(): string {
    if (this.progress < 0) { return ''; }
    if (this.entry.targetProgress > 1 && this.progress <= this.entry.targetProgress) {
      return `${this.progress} / ${this.entry.targetProgress}`;
    }
    return String(this.progress);
  }

  matchesText(query: string, simplified: string): boolean {
    if (this.searchText === undefined) {
      const raw: string = [this.entry.name, this.entry.canonicalName, this.entry.desc].join('\u0000').toLowerCase();
      const plain: string = raw.replace(/\p{P}/gu, '');
      this.searchText = raw === plain ? raw : raw + '\u0000' + plain;
    }
    return this.searchText.includes(query) ||
      (simplified.length > 0 && query !== simplified && this.searchText.includes(simplified));
  }
}

export class AchievementResults {
  categories: CategoryStats[] = [];
  rows: AchievementRow[] = [];
}

export class AchievementFilters {
  query: string = '';
  category: number = -1;
  status: number = 0;
  daily: boolean = false;
  unfinishedFirst: boolean = true;
}

/** Immutable until the archive, records or metadata locale change. Sort each order at most once per snapshot. */
export class AchievementListViewModel {
  readonly stats: AchievementStats = new AchievementStats();
  readonly dailyCount: number;
  private readonly categories: CategoryStats[];
  private readonly rows: AchievementRow[] = [];
  private readonly byId: Map<number, AchievementRow> = new Map();
  private ordered: AchievementRow[] | undefined = undefined;
  private unfinished: AchievementRow[] | undefined = undefined;
  private priorityCategories: CategoryStats[] | undefined = undefined;

  constructor(archiveId: number, groups: CategoryStats[], records: Map<number, AchievementRecord>) {
    this.categories = groups;
    let daily: number = 0;
    for (const group of groups) {
      this.stats.total += group.stats.total;
      this.stats.done += group.stats.done;
      this.stats.primogemsTotal += group.stats.primogemsTotal;
      this.stats.primogemsEarned += group.stats.primogemsEarned;
      for (const entry of group.category.entries) {
        const row: AchievementRow = new AchievementRow(archiveId, group, entry, records.get(entry.id));
        this.rows.push(row);
        this.byId.set(entry.id, row);
        if (entry.isDailyQuest) { daily++; }
      }
    }
    this.dailyCount = daily;
  }

  contains(row: AchievementRow): boolean {
    return this.byId.get(row.entry.id) === row;
  }

  hasCategory(id: number): boolean {
    return this.categories.some((item: CategoryStats): boolean => item.category.id === id);
  }

  private sortedCategories(priority: boolean): CategoryStats[] {
    if (!priority) { return this.categories; }
    if (!this.priorityCategories) {
      this.priorityCategories = this.categories.slice().sort((left: CategoryStats, right: CategoryStats): number =>
        left.stats.done / Math.max(1, left.stats.total) - right.stats.done / Math.max(1, right.stats.total));
    }
    return this.priorityCategories;
  }

  private sortedRows(priority: boolean): AchievementRow[] {
    if (!priority) {
      if (!this.ordered) {
        this.ordered = this.rows.slice().sort((a: AchievementRow, b: AchievementRow): number => a.entry.order - b.entry.order);
      }
      return this.ordered;
    }
    if (!this.unfinished) {
      this.unfinished = this.rows.slice().sort((a: AchievementRow, b: AchievementRow): number =>
        Number(a.completed) - Number(b.completed) || b.timestamp - a.timestamp || a.entry.order - b.entry.order);
    }
    return this.unfinished;
  }

  filter(filters: AchievementFilters): AchievementResults {
    const result: AchievementResults = new AchievementResults();
    const query: string = filters.query.trim().toLowerCase();
    if (query.includes('\u0000')) { return result; }
    const exactId: boolean = /^\d+$/.test(query);
    const version: boolean = /^\d+\.\d+$/.test(query);
    const byText: boolean = query.length > 0 && !exactId && !version;
    const simplified: string = byText ? query.replace(/\p{P}/gu, '') : '';
    const groups: CategoryStats[] = this.sortedCategories(filters.unfinishedFirst);
    const allGroups: boolean = query.length === 0 && filters.status === 0 && !filters.daily;
    if (allGroups) { result.categories = groups; }
    const selected: Set<number> = new Set<number>();
    let candidates: AchievementRow[];
    if (exactId) {
      const row: AchievementRow | undefined = this.byId.get(Number(query));
      if (!row) { return result; }
      candidates = [row];
    } else {
      candidates = this.sortedRows(filters.unfinishedFirst);
    }
    if (allGroups && filters.category < 0) {
      result.rows = candidates;
      return result;
    }
    for (const row of candidates) {
      if ((filters.status === 1 && !row.completed) || (filters.status === 2 && row.completed) ||
        (filters.daily && !row.entry.isDailyQuest)) { continue; }
      if (version && row.entry.ver !== query) { continue; }
      if (byText && !row.matchesText(query, simplified)) { continue; }
      if (!allGroups) { selected.add(row.categoryId); }
      if (filters.category < 0 || row.categoryId === filters.category) { result.rows.push(row); }
    }
    if (!allGroups) {
      // Keep the selected chip reachable after marking the last matching achievement complete.
      result.categories = groups.filter((item: CategoryStats): boolean =>
        selected.has(item.category.id) || (query.length === 0 && item.category.id === filters.category));
    }
    return result;
  }
}
