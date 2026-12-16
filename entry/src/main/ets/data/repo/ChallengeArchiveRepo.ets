import { relationalStore } from '@kit.ArkData';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { ChallengeArchive } from '../../model/ChallengeArchive';
import { ChallengePeriod } from '../../model/ChallengePeriod';

/** WindowsChallengeRepo writes 0 for the missing local sync timestamp.
 * Online refresh replaces that value. Never include refreshed rows, even for the same UID. */
export class ChallengeArchiveRepo {
  /** Charts need only an ID, the server date and the current payload. Stop once the series is full. */
  static visitMetrics(kind: string, uid: string, region: string,
    visit: (id: number, start: number, raw: string) => boolean, current: () => boolean): Promise<boolean> {
    return ChallengeArchiveRepo.scan(kind, uid, region, false, current, visit, undefined);
  }

  /** Summarize one payload at a time. Only the compact timeline survives a yield, never an array of JSON. */
  static visitPeriods(kind: string, uid: string, region: string, importedOnly: boolean,
    current: () => boolean, visit: (period: ChallengePeriod, raw: string) => void): Promise<boolean> {
    return ChallengeArchiveRepo.scan(kind, uid, region, importedOnly, current, undefined, visit);
  }

  private static async scan(kind: string, uid: string, region: string, importedOnly: boolean, current: () => boolean,
    metric: ((id: number, start: number, raw: string) => boolean) | undefined,
    period: ((entry: ChallengePeriod, raw: string) => void) | undefined): Promise<boolean> {
    if (!uid || !region || !current()) { return false; }
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('challenge_records');
    pred.equalTo('kind', kind);
    pred.equalTo('uid', uid);
    pred.equalTo('region', region);
    if (importedOnly) { pred.equalTo('record_time', 0); }
    pred.orderByDesc('schedule_id');
    const fields: string[] = ['schedule_id', 'start_time', 'raw_json'];
    if (period !== undefined) {
      fields.push('end_time', 'record_time');
      if (kind === 'abyss') { fields.push('total_star'); }
    }
    const rows: relationalStore.ResultSet = await RelationalStoreHelper.query(pred, fields);
    try {
      if (!current()) { return false; }
      if (!rows.goToNextRow()) { return true; }
      const id: number = rows.getColumnIndex('schedule_id');
      const start: number = rows.getColumnIndex('start_time');
      const end: number = period !== undefined ? rows.getColumnIndex('end_time') : -1;
      const saved: number = period !== undefined ? rows.getColumnIndex('record_time') : -1;
      const json: number = rows.getColumnIndex('raw_json');
      const stars: number = period !== undefined && kind === 'abyss' ? rows.getColumnIndex('total_star') : -1;
      let count: number = 0;
      let units: number = 0;
      let began: number = Date.now();
      do {
        if (count >= 24 || units >= 131072 || (count > 0 && Date.now() - began >= 8)) {
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
          if (!current()) { return false; }
          count = 0;
          units = 0;
          began = Date.now();
        }
        const schedule: number = rows.getLong(id);
        count++;
        if (period !== undefined && (!Number.isSafeInteger(schedule) || schedule <= 0)) { continue; }
        const raw: string = rows.getString(json);
        units += raw.length;
        if (metric !== undefined) {
          if (!metric(schedule, rows.getLong(start), raw)) { return current(); }
        } else if (period !== undefined) {
          period(ChallengePeriod.recorded(schedule, rows.getLong(start), rows.getLong(end), rows.getLong(saved),
            kind === 'abyss' ? rows.getLong(stars) : 0), raw);
        }
      } while (rows.goToNextRow());
      return current();
    } finally { rows.close(); }
  }

  static async groups(kind: string): Promise<ChallengeArchive[]> {
    const rows: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
      `SELECT uid, region, COUNT(*) FROM challenge_records
       WHERE kind = ? AND record_time = 0 AND schedule_id > 0
       GROUP BY uid, region ORDER BY MAX(schedule_id) DESC, uid, region`, [kind]);
    const result: ChallengeArchive[] = [];
    try {
      while (rows.goToNextRow()) {
        result.push(new ChallengeArchive(kind, rows.getString(0), rows.getString(1), rows.getLong(2)));
      }
    } finally { rows.close(); }
    return result;
  }
}
