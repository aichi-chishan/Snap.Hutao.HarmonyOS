import { ServerTime } from '../common/ServerTime';

/** Timeline and detail are published together after the owning request is checked. */
export class ChallengePeriodChoice<T> {
  history: ChallengePeriod[] = [];
  period: ChallengePeriod | undefined = undefined;
  detail: T | undefined = undefined;
}

/** One game period with published metadata and, when present, the selected role's local record. */
export class ChallengePeriod {
  scheduleId: number;
  startTime: number;
  endTime: number;
  name: string;
  hasRecord: boolean = false;
  published: boolean = true;
  recordTime: number = 0;
  totalStar: number = 0;
  summary: string = '';

  constructor(scheduleId: number, startTime: number, endTime: number, name: string = '') {
    this.scheduleId = scheduleId;
    this.startTime = startTime;
    this.endTime = endTime;
    this.name = name;
  }

  static recorded(id: number, start: number, end: number, savedAt: number, stars: number = 0): ChallengePeriod {
    const period: ChallengePeriod = new ChallengePeriod(id, start, end);
    period.hasRecord = true;
    period.published = false;
    period.recordTime = savedAt;
    period.totalStar = stars;
    return period;
  }

  private static validTime(ms: number): boolean {
    return Number.isSafeInteger(ms) && ms > 0 && ms <= 253402300799999;
  }

  private static complete(period: ChallengePeriod): boolean {
    return ChallengePeriod.validTime(period.startTime) && ChallengePeriod.validTime(period.endTime) &&
      period.startTime < period.endTime;
  }

  /** Keep the published pair together. A disjoint record may belong to a newer schedule table. */
  static merge(records: ChallengePeriod[], published: ChallengePeriod[]): ChallengePeriod[] {
    const byId: Map<number, ChallengePeriod> = new Map<number, ChallengePeriod>();
    for (const record of records) { byId.set(record.scheduleId, record); }
    for (const schedule of published) {
      if (!Number.isSafeInteger(schedule.scheduleId) || schedule.scheduleId <= 0) { continue; }
      const record: ChallengePeriod | undefined = byId.get(schedule.scheduleId);
      if (record === undefined) {
        byId.set(schedule.scheduleId, ChallengePeriod.complete(schedule) ? schedule :
          new ChallengePeriod(schedule.scheduleId, 0, 0, schedule.name));
        continue;
      }
      if (!ChallengePeriod.complete(schedule) || (record.hasRecord && ChallengePeriod.complete(record) &&
        (record.endTime < schedule.startTime || record.startTime > schedule.endTime))) { continue; }
      // Only the display copy gets official dates. A malformed record must stay unavailable.
      const row: ChallengePeriod = new ChallengePeriod(record.scheduleId, schedule.startTime, schedule.endTime,
        schedule.name || record.name);
      row.hasRecord = record.hasRecord;
      row.recordTime = record.recordTime;
      row.totalStar = record.totalStar;
      row.summary = record.summary;
      byId.set(row.scheduleId, row);
    }
    return Array.from(byId.values()).sort((a: ChallengePeriod, b: ChallengePeriod): number => b.scheduleId - a.scheduleId);
  }

  static hardChallengeNumber(id: number): number { return id > 5269000 ? id - 5269000 : id; }

  /** Newest played period first, as in Windows. Only a currently open published period can be an automatic preview. */
  static async choose<T>(periods: ChallengePeriod[], imported: boolean, current: () => boolean,
    detailOf: (id: number) => Promise<T | undefined>, now: number = Date.now()): Promise<ChallengePeriodChoice<T> | undefined> {
    if (!current()) { return undefined; }
    const choice: ChallengePeriodChoice<T> = new ChallengePeriodChoice<T>();
    // The summaries are already sorted by merge(). A missing or malformed detail must not hide older records.
    for (const period of periods) {
      if (!period.hasRecord) { continue; }
      const detail: T | undefined = await detailOf(period.scheduleId);
      if (!current()) { return undefined; }
      if (detail !== undefined) {
        choice.period = period;
        choice.detail = detail;
        break;
      }
      // This is a fresh display projection, never the stored row. Do not retain scores from a failed detail.
      period.hasRecord = false;
      period.summary = '';
      period.totalStar = 0;
    }
    choice.history = imported ? periods.filter((row: ChallengePeriod): boolean => row.hasRecord) : periods;
    if (!imported && choice.period === undefined) {
      choice.period = choice.history.find((row: ChallengePeriod): boolean => row.published &&
        ChallengePeriod.complete(row) && row.startTime <= now && now <= row.endTime);
    }
    return choice;
  }

  static serverDate(ms: number): Date { return new Date(ms + ServerTime.offsetHours('cn_gf01') * 3600000); }

  static monthDay(ms: number): string {
    if (!ChallengePeriod.validTime(ms)) { return ''; }
    const date: Date = ChallengePeriod.serverDate(ms);
    return `${date.getUTCMonth() + 1}/${date.getUTCDate()}`;
  }

  static dateRange(start: number, end: number): string {
    const first: string = ChallengePeriod.monthDay(start);
    const last: string = ChallengePeriod.monthDay(end);
    return first.length > 0 && last.length > 0 ? `${first}–${last}` : '';
  }

  static dateTime(ms: number): string {
    if (!ChallengePeriod.validTime(ms)) { return ''; }
    const date: Date = ChallengePeriod.serverDate(ms);
    return `${date.getUTCFullYear()}.${String(date.getUTCMonth() + 1).padStart(2, '0')}.${String(date.getUTCDate()).padStart(2, '0')} ` +
      `${String(date.getUTCHours()).padStart(2, '0')}:${String(date.getUTCMinutes()).padStart(2, '0')}`;
  }

  static detailedRange(start: number, end: number): string {
    const first: string = ChallengePeriod.dateTime(start);
    const last: string = ChallengePeriod.dateTime(end);
    return first.length > 0 && last.length > 0 ? `${first} – ${last}` : first || last;
  }
}
