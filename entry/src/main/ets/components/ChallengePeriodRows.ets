import { ChallengePeriod } from '../model/ChallengePeriod';
import { SimpleDataSource } from './SimpleDataSource';

/** Keep one source mounted while the rail changes selection, receives newer scores or switches archives. */
export class ChallengePeriodRows extends SimpleDataSource<ChallengePeriod> {
  /** One route-owned selection callback for the mounted list, released when it disappears. */
  onChoose?: (period: ChallengePeriod, sourceRevision: number) => void;
  private readonly positions: Map<number, number> = new Map<number, number>();
  private readonly ranges: WeakMap<ChallengePeriod, string> = new WeakMap<ChallengePeriod, string>();
  private sourceRevision: number = 0;
  private selected: number = 0;
  private named: boolean = false;

  constructor() { super([]); }

  publish(periods: ChallengePeriod[], named: boolean, sourceRevision: number = 0): void {
    const rows: ChallengePeriod[] = this.getItems();
    if (this.sourceRevision !== sourceRevision || this.named !== named || rows.length !== periods.length ||
      rows.some((row: ChallengePeriod, i: number): boolean => row.scheduleId !== periods[i].scheduleId)) {
      this.sourceRevision = sourceRevision;
      this.named = named;
      this.positions.clear();
      for (let i: number = 0; i < periods.length; i++) { this.positions.set(periods[i].scheduleId, i); }
      this.notifyDataReload(periods.slice());
      return;
    }
    // Same order: preserve the viewport and cached labels on untouched rows.
    for (let i: number = 0; i < rows.length; i++) {
      const before: ChallengePeriod = rows[i];
      const next: ChallengePeriod = periods[i];
      if (before.startTime !== next.startTime || before.endTime !== next.endTime ||
        before.summary !== next.summary || before.name !== next.name || before.recordTime !== next.recordTime ||
        before.hasRecord !== next.hasRecord || before.totalStar !== next.totalStar) {
        this.replaceAt(i, next);
      }
    }
  }

  select(id: number): void {
    if (id === this.selected) { return; }
    const previous: number = this.selected;
    this.selected = id;
    for (const target of [previous, id]) {
      const index: number | undefined = this.positions.get(target);
      if (index !== undefined) { this.replaceAt(index, this.getData(index)); }
    }
  }

  has(id: number): boolean { return this.positions.has(id); }

  /** A queued tap can refer to a row with the same schedule number in another archive. */
  owns(period: ChallengePeriod): boolean {
    const index: number | undefined = this.positions.get(period.scheduleId);
    return index !== undefined && this.getData(index) === period;
  }

  firstVisible(): number {
    return Math.max(0, (this.positions.get(this.selected) ?? 0) - 2);
  }

  /** Reuse native subtrees of the same shape even when their period labels are different. */
  reuseGroup(period: ChallengePeriod): string {
    return `period:${this.named && period.name.length > 0}:${period.summary.length > 0}:${period.startTime > 0 || period.endTime > 0}`;
  }

  key(period: ChallengePeriod): string {
    return `${this.sourceRevision}:${period.scheduleId}:${period.startTime}:${period.endTime}:${period.recordTime}:${period.hasRecord}:` +
      `${period.totalStar}:${this.named}:${period.scheduleId === this.selected}:${period.name.length}:${period.name}:${period.summary}`;
  }

  /** Date conversion is deferred until LazyForEach requests the cell. Old snapshots are not retained. */
  range(period: ChallengePeriod): string {
    let value: string | undefined = this.ranges.get(period);
    if (value === undefined) {
      value = ChallengePeriod.detailedRange(period.startTime, period.endTime);
      this.ranges.set(period, value);
    }
    return value;
  }
}
