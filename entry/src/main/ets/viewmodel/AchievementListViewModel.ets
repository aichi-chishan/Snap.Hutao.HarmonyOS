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
  readonly record: AchievementRecord | undefined;
  readonly ordinal: number;
  readonly revision: number;
  private searchText: string | undefined = undefined;

  constructor(archiveId: number, group: CategoryStats, entry: AchievementEntry, record?: AchievementRecord,
    ordinal: number = 0, revision: number = 0) {
    this.archiveId = archiveId;
    this.categoryId = group.category.id;
    this.categoryName = group.category.name;
    this.entry = entry;
    this.record = record;
    this.ordinal = ordinal;
    this.revision = revision;
    this.completed = AchievementRecord.isDone(record);
    const time: number = record?.timestamp ?? 0;
    this.timestamp = this.completed && time > 0 && time < 253402271999 ? time : 0;
    this.progress = record?.status === 1 ? record.current : -1;
  }

  withRecord(group: CategoryStats, record: AchievementRecord): AchievementRow {
    const next: AchievementRow = new AchievementRow(this.archiveId, group, this.entry, record, this.ordinal, this.revision + 1);
    next.searchText = this.searchText;
    return next;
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

/** Cache both orders for the archive. A confirmed manual change replaces only its own row and category. */
export class AchievementListViewModel {
  stats: AchievementStats = new AchievementStats();
  readonly dailyCount: number;
  private categories: CategoryStats[];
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
        const row: AchievementRow = new AchievementRow(archiveId, group, entry, records.get(entry.id), this.rows.length);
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
      this.unfinished = this.rows.slice().sort(AchievementListViewModel.comparePriority);
    }
    return this.unfinished;
  }

  private static comparePriority(a: AchievementRow, b: AchievementRow): number {
    return Number(a.completed) - Number(b.completed) || b.timestamp - a.timestamp ||
      a.entry.order - b.entry.order || a.ordinal - b.ordinal;
  }

  private static updateOrder(rows: AchievementRow[], old: AchievementRow, next: AchievementRow,
    priority: boolean): AchievementRow[] {
    const index: number = rows.indexOf(old);
    if (index < 0) { return rows; }
    const result: AchievementRow[] = rows.slice();
    if (!priority) { result[index] = next; return result; }
    result.splice(index, 1);
    let low: number = 0;
    let high: number = result.length;
    while (low < high) {
      const mid: number = Math.floor((low + high) / 2);
      if (AchievementListViewModel.comparePriority(result[mid], next) < 0) { low = mid + 1; }
      else { high = mid; }
    }
    result.splice(low, 0, next);
    return result;
  }

  private static changeStats(previous: AchievementStats, delta: number, reward: number): AchievementStats {
    const result: AchievementStats = new AchievementStats();
    result.total = previous.total;
    result.done = previous.done + delta;
    result.primogemsTotal = previous.primogemsTotal;
    result.primogemsEarned = previous.primogemsEarned + delta * reward;
    return result;
  }

  applyCompletion(row: AchievementRow, record: AchievementRecord, filters: AchievementFilters,
    visible: AchievementResults): AchievementResults | undefined {
    if (!this.contains(row) || row.archiveId !== record.archiveId || row.entry.id !== record.achId ||
      row.completed === AchievementRecord.isDone(record) || record.current !== (row.record?.current ?? 0)) { return undefined; }
    const index: number = this.categories.findIndex((group: CategoryStats): boolean => group.category.id === row.categoryId);
    if (index < 0) { return undefined; }
    const delta: number = row.completed ? -1 : 1;
    const group: CategoryStats = new CategoryStats();
    group.category = this.categories[index].category;
    group.stats = AchievementListViewModel.changeStats(this.categories[index].stats, delta, row.entry.reward);
    this.stats = AchievementListViewModel.changeStats(this.stats, delta, row.entry.reward);
    this.categories = this.categories.slice();
    this.categories[index] = group;
    this.priorityCategories = undefined;
    const next: AchievementRow = row.withRecord(group, record);
    this.rows[row.ordinal] = next;
    this.byId.set(next.entry.id, next);
    const completeOrder: boolean = visible.rows === (filters.unfinishedFirst ? this.unfinished : this.ordered);
    if (this.ordered) { this.ordered = AchievementListViewModel.updateOrder(this.ordered, row, next, false); }
    if (this.unfinished) { this.unfinished = AchievementListViewModel.updateOrder(this.unfinished, row, next, true); }
    // A status filter can remove the last match from a category. Reuse the regular empty-chip rules in that case.
    if (filters.status !== 0) { return this.filter(filters); }
    const result: AchievementResults = new AchievementResults();
    result.rows = completeOrder ? this.sortedRows(filters.unfinishedFirst) :
      AchievementListViewModel.updateOrder(visible.rows, row, next, filters.unfinishedFirst);
    const groups: CategoryStats[] = this.sortedCategories(filters.unfinishedFirst);
    if (visible.categories.length === groups.length) { result.categories = groups; }
    else {
      const shown: Set<number> = new Set<number>(visible.categories.map((item: CategoryStats): number => item.category.id));
      result.categories = groups.filter((item: CategoryStats): boolean => shown.has(item.category.id));
    }
    return result;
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
