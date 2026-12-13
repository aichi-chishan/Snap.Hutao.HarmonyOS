import { RegionUtil } from '../common/Constants';
import { HardChallengeData, HardChallengeRoot } from './HardChallenge';
import { RoleCombatDataItem, RoleCombatRoot } from './RoleCombat';
import { SpiralAbyssData } from './SpiralAbyss';
import { UigfBounds } from './UigfBounds';
import { WindowsArchive, WindowsArchiveKind, WindowsField, WindowsImportError, WindowsImportIssue, WindowsPeriod } from './WindowsArchive';

/** Remastered stores one typed JSON payload per season and UID. The local abyss and theater formats use
 * that same payload. Hard Challenge stores the API wrapper with exactly one data entry. */
export class WindowsChallenge {
  static readonly MAX_PERIODS: number = 2048;
  static readonly MAX_BYTES: number = 512 * 1024;
  static readonly MAX_TOTAL: number = 16 * 1024 * 1024;

  private static object(raw: Object | undefined): Record<string, Object> {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return raw as Record<string, Object>;
  }

  private static number(raw: Object | undefined, min: number, max: number): number {
    if (typeof raw !== 'number' && typeof raw !== 'string') { throw new WindowsImportError(WindowsImportIssue.Data); }
    return WindowsField.number(String(raw), min, max);
  }

  private static owner(row: Record<string, Object>, uid: string): void {
    for (const key of ['uid', 'role_id', 'game_uid']) {
      if (row[key] !== undefined && String(row[key]) !== uid) { throw new WindowsImportError(WindowsImportIssue.Data); }
    }
    if (row['region'] !== undefined && row['region'] !== RegionUtil.regionOfUid(uid)) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
  }

  /** A collection-shaped object with a forged length must not drive the native history models' array loops. */
  private static validateTree(value: Object | undefined): void {
    if (value === null || value === undefined || typeof value !== 'object') { return; }
    if (Array.isArray(value)) {
      const list: Object[] = value as Object[];
      if (list.length > 4096) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
      for (const entry of list) { WindowsChallenge.validateTree(entry); }
      return;
    }
    const row: Record<string, Object> = value as Record<string, Object>;
    for (const key of Object.keys(row)) {
      if (/^(length|__proto__|constructor|prototype|authkey|cookie|stoken|ltoken|cookie_token)$/i.test(key)) {
        throw new WindowsImportError(WindowsImportIssue.Data);
      }
      WindowsChallenge.validateTree(row[key]);
    }
  }

  static parse(archive: WindowsArchive, scheduleId: number, raw: string): WindowsPeriod {
    if (!RegionUtil.isCnUid(archive.title) || !WindowsArchive.isChallenge(archive.kind)) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    UigfBounds.preflight(raw);
    const root: Record<string, Object> = WindowsChallenge.object(JSON.parse(raw) as Object);
    WindowsChallenge.validateTree(root);
    WindowsChallenge.owner(root, archive.title);
    const schedule: Record<string, Object> = archive.kind === WindowsArchiveKind.Abyss
      ? root : WindowsChallenge.object(root['schedule']);
    WindowsChallenge.owner(schedule, archive.title);
    if (WindowsChallenge.number(schedule['schedule_id'], 1, 4294967295) !== scheduleId) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    const period: WindowsPeriod = new WindowsPeriod();
    period.scheduleId = scheduleId;
    period.startTime = WindowsChallenge.number(schedule['start_time'], 1, 253402300799) * 1000;
    period.endTime = WindowsChallenge.number(schedule['end_time'], 1, 253402300799) * 1000;
    if (period.startTime > period.endTime) { throw new WindowsImportError(WindowsImportIssue.Data); }
    period.json = raw;
    if (archive.kind === WindowsArchiveKind.Abyss) {
      if (root['retcode'] !== undefined || !Array.isArray(root['floors']) || typeof root['max_floor'] !== 'string') {
        throw new WindowsImportError(WindowsImportIssue.Data);
      }
      period.stars = WindowsChallenge.number(root['total_star'], 0, 999);
      const abyss: SpiralAbyssData = SpiralAbyssData.fromJson(root);
      if (abyss.scheduleId !== scheduleId || abyss.totalStar !== period.stars) {
        throw new WindowsImportError(WindowsImportIssue.Data);
      }
    } else if (archive.kind === WindowsArchiveKind.Theater) {
      const theater: RoleCombatDataItem = RoleCombatRoot.dataItemFromJson(root);
      WindowsChallenge.object(root['stat']);
      if (theater.schedule.scheduleId !== scheduleId || !theater.hasData) {
        throw new WindowsImportError(WindowsImportIssue.Data);
      }
    } else {
      // Keep the original inner JSON bytes. The database has no wrapper, only periods with battle data.
      const payload: Record<string, Object> = { 'is_unlock': true, 'data': [root] };
      const challenge: HardChallengeData = HardChallengeRoot.fromJson(payload).data;
      if (challenge.schedule[0]?.scheduleId !== scheduleId || (!challenge.single.hasData && !challenge.mp.hasData)) {
        throw new WindowsImportError(WindowsImportIssue.Data);
      }
      period.json = `{"is_unlock":true,"data":[${raw}]}`;
    }
    return period;
  }
}
