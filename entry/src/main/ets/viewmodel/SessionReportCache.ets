import { RegionUtil } from '../common/Constants';
import { ServerTime } from '../common/ServerTime';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { ActCalendarEntry } from '../model/ActCalendarEntry';
import { Ledger } from '../model/Ledger';
import { User } from '../model/User';
import { UserGameRole } from '../model/UserGameRole';
import { UserService } from '../service/UserService';

class LedgerSnapshot {
  readonly ledger: Ledger;
  readonly day: string;
  readonly request: number;

  constructor(ledger: Ledger, day: string, request: number) {
    this.ledger = ledger;
    this.day = day;
    this.request = request;
  }

  /** The Home card labels dayData as today, even when the server omitted its date. */
  display(today: string): Ledger {
    if (this.ledger.dayData === undefined || (today === this.day &&
      (!this.ledger.date || this.ledger.date === today))) { return this.ledger; }
    const month: Ledger = new Ledger();
    month.uid = this.ledger.uid;
    month.region = this.ledger.region;
    month.nickname = this.ledger.nickname;
    month.month = this.ledger.month;
    month.optionalMonth = this.ledger.optionalMonth.slice();
    month.monthData = this.ledger.monthData;
    return month;
  }
}

/** At most one signed-in role. Do not keep User objects, credentials or raw responses. */
export class SessionReportCache {
  private static selected: SessionReportCache | undefined = undefined;
  private readonly owner: number;
  private readonly uid: string;
  private readonly region: string;
  private readonly session: number;
  private readonly database: number;
  private readonly months: Map<number, LedgerSnapshot> = new Map<number, LedgerSnapshot>();
  private readonly invalidations: Set<() => void> = new Set<() => void>();
  private readonly unsubscribe: () => void;
  private serial: number = 0;
  private calendarRequest: number = 0;
  private calendar: ActCalendarEntry[] | undefined = undefined;

  private constructor(owner: number, uid: string) {
    this.owner = owner;
    this.uid = uid;
    this.region = RegionUtil.regionOfUid(uid);
    this.database = DatabaseRestoreState.version();
    const users: UserService = UserService.getInstance();
    this.session = users.sessionRevision();
    this.unsubscribe = users.addSessionRevisionListener((): void => this.revoke());
  }

  private static bound(owner: number, uid: string): boolean {
    if (!Number.isSafeInteger(owner) || owner <= 0 || !RegionUtil.isCnUid(uid) || DatabaseRestoreState.version() < 0) {
      return false;
    }
    const users: UserService = UserService.getInstance();
    if (users.isSessionTransitionPending()) { return false; }
    const user: User | undefined = users.getCurrentUser();
    if (!user || user.id !== owner || user.isOversea || !user.hasCookie()) { return false; }
    const region: string = RegionUtil.regionOfUid(uid);
    return user.roles.some((role: UserGameRole): boolean => role.gameUid === uid && role.region === region &&
      (role.userId === 0 || role.userId === owner));
  }

  static forSelection(owner: number, uid: string): SessionReportCache | undefined {
    const previous: SessionReportCache | undefined = SessionReportCache.selected;
    if (previous && !previous.current()) { previous.revoke(); }
    if (!SessionReportCache.bound(owner, uid)) { return undefined; }
    const cache: SessionReportCache | undefined = SessionReportCache.selected;
    if (cache && cache.owner === owner && cache.uid === uid) { return cache; }
    cache?.revoke();
    const next: SessionReportCache = new SessionReportCache(owner, uid);
    SessionReportCache.selected = next;
    return next;
  }

  current(): boolean {
    return SessionReportCache.selected === this && DatabaseRestoreState.current(this.database) &&
      UserService.getInstance().sessionRevision() === this.session && SessionReportCache.bound(this.owner, this.uid);
  }

  watch(clear: () => void): () => void {
    this.invalidations.add(clear);
    return (): void => { this.invalidations.delete(clear); };
  }

  private revoke(): void {
    if (SessionReportCache.selected !== this) { return; }
    SessionReportCache.selected = undefined;
    this.unsubscribe();
    this.months.clear();
    this.calendar = undefined;
    const listeners: Array<() => void> = Array.from(this.invalidations);
    this.invalidations.clear();
    for (const clear of listeners) { clear(); }
  }

  nextRequest(): number { return ++this.serial; }

  day(): string { return ServerTime.date(this.region); }

  /** monthInfo accepts a month number only. Match the most recent occurrence in the server's calendar. */
  period(month: number): number {
    const date: string = this.day();
    const current: number = Number(date.substring(5, 7));
    const year: number = Number(date.substring(0, 4));
    return (year - (month > current ? 1 : 0)) * 12 + (month || current) - 1;
  }

  readLedger(period: number): Ledger | undefined {
    if (!this.current()) { return undefined; }
    const snapshot: LedgerSnapshot | undefined = this.months.get(period);
    return snapshot?.display(this.day());
  }

  availableMonths(): number[] {
    const choices: number[] = [];
    if (!this.current()) { return choices; }
    const latest: number = this.period(0);
    for (let offset: number = 0; offset < 12; offset++) {
      const period: number = latest - offset;
      if (this.months.has(period)) { choices.push(period % 12 + 1); }
    }
    return choices;
  }

  saveLedger(month: number, period: number, day: string, request: number, ledger: Ledger): Ledger | undefined {
    if (!this.current() || String(ledger.uid) !== this.uid || ledger.region !== this.region ||
      !Number.isInteger(ledger.month) || ledger.month < 1 || ledger.month > 12 ||
      (month !== 0 && ledger.month !== month)) { return undefined; }
    // A live "latest" response may lag the server's month rollover. Never reuse it as the new month.
    if (ledger.month !== period % 12 + 1) { return ledger; }
    const existing: LedgerSnapshot | undefined = this.months.get(period);
    if (existing && existing.request > request) { return existing.display(this.day()); }
    const snapshot: LedgerSnapshot = new LedgerSnapshot(ledger, day, request);
    this.months.set(period, snapshot);
    const latest: number = this.period(0);
    for (const key of this.months.keys()) {
      if (key > latest || latest - key >= 12) { this.months.delete(key); }
    }
    return this.day() === day ? ledger : snapshot.display(this.day());
  }

  activities(): ActCalendarEntry[] | undefined {
    return this.current() ? this.calendar : undefined;
  }

  saveActivities(request: number, entries: ActCalendarEntry[]): boolean {
    if (!this.current() || request <= this.calendarRequest) { return false; }
    this.calendarRequest = request;
    this.calendar = entries.slice();
    return true;
  }
}
