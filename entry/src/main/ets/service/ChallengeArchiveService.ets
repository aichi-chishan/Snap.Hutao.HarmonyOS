import { RegionUtil } from '../common/Constants';
import { ChallengeArchiveRepo } from '../data/repo/ChallengeArchiveRepo';
import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengePeriod } from '../model/ChallengePeriod';
import { ChallengeSession } from './ChallengeSession';

/** Only history reads accept an archive. Live service calls still require a real ChallengeSession. */
export type ChallengeHistoryOwner = ChallengeSession | ChallengeArchive;

export class ChallengeArchiveService {
  private static valid(archive: ChallengeArchive, kind: string): boolean {
    return archive.kind === kind && archive.count > 0 && RegionUtil.isCnUid(archive.uid) &&
      RegionUtil.regionOfUid(archive.uid) === archive.region;
  }

  static async list(kind: string): Promise<ChallengeArchive[]> {
    if (kind !== 'abyss' && kind !== 'role_combat' && kind !== 'hard_challenge') { return []; }
    const groups: ChallengeArchive[] = await ChallengeArchiveRepo.groups(kind);
    return groups.filter((row: ChallengeArchive): boolean => ChallengeArchiveService.valid(row, kind));
  }

  static owner(kind: string, uid: string, archive: ChallengeArchive | undefined): ChallengeHistoryOwner | undefined {
    if (archive === undefined) { return ChallengeSession.capture(uid); }
    return ChallengeArchiveService.valid(archive, kind) ? archive : undefined;
  }

  /** Bad records keep their period for the live catalog without blocking older playable history. */
  static async periods(kind: string, owner: ChallengeHistoryOwner, current: () => boolean,
    summarize: (period: ChallengePeriod, data: Object) => void): Promise<ChallengePeriod[]> {
    const imported: boolean = owner instanceof ChallengeArchive;
    if (owner instanceof ChallengeArchive && !ChallengeArchiveService.valid(owner, kind)) { return []; }
    const periods: ChallengePeriod[] = [];
    const complete: boolean = await ChallengeArchiveRepo.visitPeriods(kind, owner.uid, owner.region, imported, current,
      (period: ChallengePeriod, raw: string): void => {
        try { summarize(period, JSON.parse(raw) as Object); }
        catch (_) { period.hasRecord = false; }
        periods.push(period);
      });
    return complete && current() ? periods : [];
  }

  static current(owner: ChallengeHistoryOwner, archive: ChallengeArchive | undefined): boolean {
    return owner instanceof ChallengeArchive ? owner === archive : archive === undefined && owner.isCurrent();
  }
}
