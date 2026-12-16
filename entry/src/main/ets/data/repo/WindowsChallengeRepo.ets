import { relationalStore } from '@kit.ArkData';
import { RegionUtil } from '../../common/Constants';
import { WindowsArchive, WindowsArchiveKind, WindowsField, WindowsImportError,
  WindowsImportIssue, WindowsPeriod } from '../../model/WindowsArchive';
import { WindowsChallenge } from '../../model/WindowsChallenge';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { WindowsDatabase } from '../db/WindowsDatabase';

export class WindowsChallengeRepo {
  private static table(kind: WindowsArchiveKind): string {
    if (kind === WindowsArchiveKind.Abyss) { return 'spiral_abysses'; }
    if (kind === WindowsArchiveKind.Theater) { return 'role_combats'; }
    if (kind === WindowsArchiveKind.HardChallenge) { return 'hard_challenges'; }
    throw new WindowsImportError(WindowsImportIssue.Data);
  }

  static summaries(kind: WindowsArchiveKind): string {
    const table: string = WindowsChallengeRepo.table(kind);
    return `SELECT a.InnerId, a.InnerId, a.total, 0
      FROM (SELECT Uid AS InnerId, COUNT(*) AS total FROM ${table} GROUP BY Uid) a`;
  }

  static async read(store: relationalStore.RdbStore, archive: WindowsArchive,
    current: () => boolean): Promise<WindowsPeriod[]> {
    if (archive.count > WindowsChallenge.MAX_PERIODS) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
    const table: string = WindowsChallengeRepo.table(archive.kind);
    const column: string = archive.kind === WindowsArchiveKind.Abyss ? 'SpiralAbyss' :
      archive.kind === WindowsArchiveKind.Theater ? 'RoleCombatData' : 'HardChallengeData';
    const size: string = `length(CAST(e.${column} AS BLOB))`;
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT CAST(e.ScheduleId AS TEXT), ${size}, CASE WHEN ${size} <= ? THEN e.${column} ELSE '' END
       FROM ${table} e WHERE e.Uid = ? ORDER BY e.ScheduleId DESC LIMIT ?`,
      [WindowsChallenge.MAX_BYTES, archive.title, archive.count + 1]);
    const periods: Map<number, WindowsPeriod> = new Map<number, WindowsPeriod>();
    let total: number = 0;
    let count: number = 0;
    try {
      while (rs.goToNextRow()) {
        const id: number = WindowsField.number(rs.getString(0), 1);
        const bytes: number = rs.getLong(1);
        total += bytes;
        if (bytes > WindowsChallenge.MAX_BYTES || total > WindowsChallenge.MAX_TOTAL) {
          throw new WindowsImportError(WindowsImportIssue.TooLarge);
        }
        const item: WindowsPeriod = WindowsChallenge.parse(archive, id, rs.getString(2));
        const previous: WindowsPeriod | undefined = periods.get(id);
        if (previous !== undefined && previous.json !== item.json) {
          throw new WindowsImportError(WindowsImportIssue.Conflict);
        }
        periods.set(id, item);
        if (++count % 8 === 0) { await WindowsDatabase.pause(current); }
      }
    } finally { rs.close(); }
    if (count !== archive.count) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    return Array.from(periods.values());
  }

  static async existing(archive: WindowsArchive): Promise<Set<number>> {
    const ids: Set<number> = new Set<number>();
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
      'SELECT schedule_id FROM challenge_records WHERE uid=? AND region=? AND kind=?',
      [archive.title, RegionUtil.regionOfUid(archive.title), archive.challengeKind()]);
    try { while (rs.goToNextRow()) { ids.add(rs.getLong(0)); } }
    finally { rs.close(); }
    return ids;
  }

  /** Fill gaps under the source role, without changing the signed-in user or replacing a local score. */
  static async insert(archive: WindowsArchive, periods: WindowsPeriod[], reviewed: Set<number>,
    report?: (processed: number, committing: boolean) => void): Promise<number> {
    const uid: string = archive.title;
    if (!RegionUtil.isCnUid(uid) || uid !== archive.id || !periods.length || periods.length > archive.count) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    const region: string = RegionUtil.regionOfUid(uid);
    const kind: string = archive.challengeKind();
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      const predicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('challenge_records');
      predicate.equalTo('uid', uid).equalTo('region', region).equalTo('kind', kind);
      const existing: Set<number> = new Set<number>();
      const rs: relationalStore.ResultSet = await tx.query(predicate, ['schedule_id']);
      try {
        const column: number = rs.getColumnIndex('schedule_id');
        while (rs.goToNextRow()) { existing.add(rs.getLong(column)); }
      } finally { rs.close(); }
      for (const period of periods) {
        if (existing.has(period.scheduleId) !== reviewed.has(period.scheduleId)) {
          throw new WindowsImportError(WindowsImportIssue.LocalChanged);
        }
      }
      report?.(0, false);
      let processed: number = 0;
      let inserted: number = 0;
      const rows: relationalStore.ValuesBucket[] = [];
      for (const period of periods) {
        processed++;
        if (existing.has(period.scheduleId)) { continue; }
        // Windows has no local save timestamp. It must not look like a successful online refresh.
        rows.push({ 'kind': kind, 'uid': uid, 'region': region, 'schedule_id': period.scheduleId,
          'start_time': period.startTime, 'end_time': period.endTime, 'total_star': period.stars,
          'raw_json': period.json, 'record_time': 0 });
        if (rows.length === 8) {
          inserted += await WindowsChallengeRepo.flush(tx, rows);
          report?.(processed, false);
        }
      }
      inserted += await WindowsChallengeRepo.flush(tx, rows);
      report?.(processed, true);
      await tx.commit();
      return inserted;
    } catch (error) {
      await tx.rollback();
      if (error instanceof WindowsImportError) { throw error; }
      throw new WindowsImportError(WindowsImportIssue.Write);
    }
  }

  private static async flush(tx: relationalStore.Transaction, rows: relationalStore.ValuesBucket[]): Promise<number> {
    if (rows.length === 0) { return 0; }
    const count: number = await tx.batchInsert('challenge_records', rows);
    if (count !== rows.length) { throw new WindowsImportError(WindowsImportIssue.Write); }
    rows.length = 0;
    return count;
  }
}
