import { RegionUtil } from '../common/Constants';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { DailyNoteRepo, DailyNoteTrackedEntry } from '../data/repo/DailyNoteRepo';
import { User } from '../model/User';
import { UserService } from './UserService';

/** Local-only fallback for a saved selection when the foreground session is unavailable. */
export class DailyNoteCacheService {
  static async readSelected(requestedUid: string, requestedOwner: number = 0): Promise<DailyNoteTrackedEntry[]> {
    try {
      const users: UserService = UserService.getInstance();
      const session: number = users.sessionRevision();
      const database: number = DatabaseRestoreState.version();
      const owner: number = PreferencesStore.getCurrentUserId();
      const uid: string = PreferencesStore.getCurrentUid();
      if (!Number.isSafeInteger(owner) || owner <= 0 || !RegionUtil.isCnUid(uid) ||
        (requestedOwner !== 0 && requestedOwner !== owner) || (requestedUid.length > 0 && requestedUid !== uid)) {
        return [];
      }
      const region: string = RegionUtil.regionOfUid(uid);
      const current: () => boolean = (): boolean => {
        if (!DatabaseRestoreState.current(database) || users.isSessionTransitionPending() ||
          users.sessionRevision() !== session || PreferencesStore.getBackupJournal().length > 0 ||
          PreferencesStore.getCurrentUserId() !== owner || PreferencesStore.getCurrentUid() !== uid ||
          !PreferencesStore.getTrackedUids(owner).includes(uid)) { return false; }
        const active: User | undefined = users.getCurrentUser();
        return active === undefined || (active.id === owner && !active.isOversea);
      };
      if (!current()) { return []; }
      const rows: DailyNoteTrackedEntry[] = await DailyNoteRepo.listTracked(
        (id: number, role: string, zone: string): boolean => id === owner && role === uid && zone === region, true);
      if (!current() || rows.length !== 1) { return []; }
      const entry: DailyNoteTrackedEntry = rows[0];
      if (entry.userId !== owner || entry.uid !== uid || entry.region !== region || entry.record === undefined) { return []; }
      return rows;
    } catch (_) {
      // Closed storage, journal recovery, and incomplete ownership checks all leave the guide visible.
      return [];
    }
  }
}
