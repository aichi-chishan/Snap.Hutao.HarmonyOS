import { Ledger } from '../model/Ledger';
import { LedgerService } from '../service/LedgerService';
import { SessionReportCache } from './SessionReportCache';

@Observed
export class LedgerViewModel {
  ledger: Ledger | undefined = undefined;
  availableMonths: number[] = [];
  /** 0 由接口选择最新月份。 */
  month: number = 0;
  loading: boolean = false;
  message: string = '';
  stale: boolean = false;
  private generation: number = 0;
  private reports: SessionReportCache | undefined = undefined;
  private optionPeriod: number = -1;
  private stopWatching: (() => void) | undefined = undefined;
  private active: boolean = true;

  activate(): void { this.active = true; this.loading = false; }
  dispose(): void { this.active = false; this.clear(); }
  clear(): void {
    this.stopWatching?.();
    this.stopWatching = undefined;
    this.reports = undefined;
    this.optionPeriod = -1;
    this.generation++;
    this.ledger = undefined;
    this.availableMonths = [];
    this.month = 0;
    this.message = '';
    this.stale = false;
    this.loading = false;
  }

  private setAvailableMonths(ledger: Ledger): void {
    const choices: number[] = ledger.optionalMonth.length > 0 ? ledger.optionalMonth.slice() : this.availableMonths.slice();
    if (!choices.includes(ledger.month)) { choices.unshift(ledger.month); }
    const cached: number[] = this.reports?.availableMonths() ?? [];
    for (const month of cached) {
      if (!choices.includes(month)) { choices.push(month); }
    }
    this.availableMonths = choices;
  }

  async load(uid: string, ownerId: number, isCurrent: () => boolean): Promise<void> {
    if (!this.active || !isCurrent()) { return; }
    const month: number = this.month;
    if (!Number.isInteger(month) || month < 0 || month > 12) { this.clear(); return; }
    const reports: SessionReportCache | undefined = SessionReportCache.forSelection(ownerId, uid);
    if (!reports) { this.clear(); return; }
    if (this.reports !== reports) {
      this.stopWatching?.();
      this.reports = reports;
      this.stopWatching = reports.watch((): void => this.clear());
      this.optionPeriod = -1;
    }
    const currentPeriod: number = reports.period(0);
    if (this.optionPeriod !== currentPeriod) {
      this.optionPeriod = currentPeriod;
      this.availableMonths = reports.availableMonths();
    }
    const period: number = reports.period(month);
    const day: string = reports.day();
    const request: number = reports.nextRequest();
    const generation: number = ++this.generation;
    this.ledger = reports.readLedger(period);
    this.loading = true;
    this.message = '';
    this.stale = false;
    const owns: () => boolean = (): boolean => this.active && this.generation === generation &&
      this.month === month && isCurrent() && reports.current() && reports.period(month) === period;
    try {
      const ledger: Ledger = await LedgerService.getInstance().fetchMonth(month, uid, owns);
      if (!owns()) { return; }
      const accepted: Ledger | undefined = reports.saveLedger(month, period, day, request, ledger);
      if (!accepted) { this.clear(); return; }
      this.ledger = accepted;
      this.setAvailableMonths(accepted);
    } catch (_) {
      if (owns()) {
        this.ledger = reports.readLedger(period);
        this.stale = this.ledger !== undefined;
        if (!this.ledger) { this.message = '暂时无法获取札记'; }
      }
    } finally {
      if (this.generation === generation) {
        if (owns()) { this.loading = false; }
        else { this.clear(); }
      }
    }
  }
}
