import { relationalStore } from '@kit.ArkData';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { ChallengeArchive } from '../../model/ChallengeArchive';

/** WindowsChallengeRepo writes 0 for the missing local sync timestamp.
 * Online refresh replaces that value. Never include refreshed rows, even for the same UID. */
export class ChallengeArchiveRepo {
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
