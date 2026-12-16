import { RegionUtil } from '../common/Constants';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { AchievementRepo } from '../data/repo/AchievementRepo';
import { GachaRepo } from '../data/repo/GachaRepo';
import { WindowsArchiveRepo } from '../data/repo/WindowsArchiveRepo';
import { WindowsChallengeRepo } from '../data/repo/WindowsChallengeRepo';
import { CharacterArchiveRepo } from '../data/repo/CharacterArchiveRepo';
import { WindowsProjectRepo } from '../data/repo/WindowsProjectRepo';
import { WindowsBackpackRepo } from '../data/repo/WindowsBackpackRepo';
import { WindowsBackpack } from '../model/WindowsBackpack';
import { BackpackKindLookup, BackpackService } from './BackpackService';
import { GameDataService } from './GameDataService';
import { GachaImportChanged, GachaImportImpact, GachaImportProgress } from '../model/GachaArchive';
import { GachaItem, GachaRecordConflict } from '../model/GachaItem';
import { WindowsArchive, WindowsArchiveKind, WindowsCatalog, WindowsImportError,
  WindowsImportIssue, WindowsImportResult, WindowsPreview } from '../model/WindowsArchive';
import { WindowsArchiveDecoder } from './WindowsArchiveDecoder';
import { WindowsProjectService } from './WindowsProjectService';
import { WindowsScoreService } from './WindowsScoreService';

export class WindowsImportService {
  static catalog(uri: string, current: () => boolean): Promise<WindowsCatalog> {
    return WindowsArchiveRepo.catalog(uri, current);
  }

  static async prepare(uri: string, stamp: string, archive: WindowsArchive, current: () => boolean): Promise<WindowsPreview> {
    const version: number = DatabaseRestoreState.version();
    if (version < 0) { throw new WindowsImportError(WindowsImportIssue.LocalChanged); }
    const prepared: WindowsPreview = await WindowsImportService.readPreview(uri, stamp, archive, current);
    if (!current()) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
    if (!DatabaseRestoreState.current(version)) { throw new WindowsImportError(WindowsImportIssue.LocalChanged); }
    prepared.databaseVersion = version;
    return prepared;
  }

  private static async readPreview(uri: string, stamp: string, archive: WindowsArchive,
    current: () => boolean): Promise<WindowsPreview> {
    if (archive.kind === WindowsArchiveKind.Scores) {
      const preview: WindowsPreview = new WindowsPreview(archive);
      preview.scores = await WindowsArchiveRepo.scores(uri, stamp, archive, current);
      WindowsScoreService.plan(preview.scores);
      return preview;
    }
    if (archive.kind === WindowsArchiveKind.Characters) {
      const preview: WindowsPreview = new WindowsPreview(archive);
      preview.characters = await WindowsArchiveRepo.characters(uri, stamp, archive, current);
      preview.duplicates = archive.count - preview.characters.length;
      return preview;
    }
    if (WindowsArchive.isChallenge(archive.kind)) {
      const preview: WindowsPreview = new WindowsPreview(archive);
      preview.periods = await WindowsArchiveRepo.challenge(uri, stamp, archive, current);
      preview.duplicates = archive.count - preview.periods.length;
      preview.existingPeriods = await WindowsChallengeRepo.existing(archive);
      if (!current()) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
      for (const period of preview.periods) {
        if (preview.existingPeriods.has(period.scheduleId)) { preview.present++; } else { preview.incoming++; }
      }
      return preview;
    }
    if (archive.kind === WindowsArchiveKind.Backpack) {
      const version: string = GameDataService.getInstance().remoteVersion();
      let lookup: BackpackKindLookup;
      try { lookup = await BackpackService.itemKindLookup(); }
      catch (_) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
      const bag: WindowsBackpack = new WindowsBackpack((id: number): string => lookup.get(id));
      await WindowsArchiveRepo.backpack(uri, stamp, archive, bag, current);
      if (version !== GameDataService.getInstance().remoteVersion()) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
      const preview: WindowsPreview = new WindowsPreview(archive);
      preview.backpack = bag.result;
      return preview;
    }
    if (archive.kind === WindowsArchiveKind.Cultivation) {
      const preview: WindowsPreview = new WindowsPreview(archive);
      preview.project = await WindowsArchiveRepo.project(uri, stamp, archive, current);
      await WindowsProjectService.prepare(preview.project, current);
      preview.completed = preview.project.finished;
      return preview;
    }
    const decoder: WindowsArchiveDecoder = new WindowsArchiveDecoder(archive);
    await decoder.initialize();
    if (!current()) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
    await WindowsArchiveRepo.read(uri, stamp, archive, decoder, current);
    if (!current()) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
    const verified: WindowsPreview = decoder.finish();
    if (archive.kind === WindowsArchiveKind.Wishes) {
      const pending: Map<string, GachaItem[]> = new Map<string, GachaItem[]>();
      pending.set(archive.title, verified.wishes);
      verified.wishReview = await GachaRepo.reviewImports(pending, (): void => {
        if (!current()) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
      });
      const impact: GachaImportImpact | undefined = verified.wishReview.get(archive.title);
      if (impact === undefined || impact.conflict) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
      verified.incoming = impact.earlier + impact.gaps;
      verified.present = impact.present;
    }
    return verified;
  }

  /** Confirm exactly the snapshot shown to the user. Never reopen a selected file at commit time. */
  static async commit(preview: WindowsPreview, backpackUid: string = '', check?: () => void,
    progress?: (status: GachaImportProgress) => void): Promise<WindowsImportResult> {
    const archive: WindowsArchive = preview.archive;
    const result: WindowsImportResult = new WindowsImportResult();
    result.title = archive.title;
    result.kind = archive.kind;
    const verify = (): void => {
      check?.();
      if (!DatabaseRestoreState.current(preview.databaseVersion)) {
        throw new WindowsImportError(WindowsImportIssue.LocalChanged);
      }
    };
    const total: number = archive.kind === WindowsArchiveKind.Cultivation ?
      archive.count + archive.extra + archive.materials : archive.count - preview.duplicates;
    let nextReport: number = 0;
    const report = (processed: number, committing: boolean): void => {
      verify();
      const now: number = Date.now();
      if (committing || now >= nextReport) {
        nextReport = now + 80;
        progress?.(new GachaImportProgress(processed, total, committing));
        verify();
      }
    };
    try {
      verify();
      if (archive.kind !== WindowsArchiveKind.Wishes && archive.kind !== WindowsArchiveKind.Scores) {
        report(0, false);
      }
      if (archive.kind === WindowsArchiveKind.Wishes && RegionUtil.isCnUid(archive.title) &&
        preview.wishes.length > 0 && preview.wishes.length + preview.duplicates === archive.count + archive.extra) {
        const pending: Map<string, GachaItem[]> = new Map<string, GachaItem[]>();
        pending.set(archive.title, preview.wishes);
        if (preview.wishReview === undefined) { throw new WindowsImportError(WindowsImportIssue.Data); }
        result.inserted = await GachaRepo.importArchives(pending, true, preview.wishReview, verify, progress);
        result.skipped = archive.count + archive.extra - result.inserted;
      } else if (archive.kind === WindowsArchiveKind.Achievements &&
        preview.achievements.length > 0 && preview.achievements.length === archive.count) {
        result.title = await AchievementRepo.createWithRecords(archive.title, preview.achievements, report);
        result.inserted = preview.achievements.length;
      } else if (archive.kind === WindowsArchiveKind.Cultivation && preview.project !== undefined) {
        result.title = await WindowsProjectRepo.insert(archive, preview.project, report);
        result.inserted = archive.count + archive.extra + archive.materials;
      } else if (archive.kind === WindowsArchiveKind.Backpack && preview.backpack !== undefined && RegionUtil.isCnUid(backpackUid)) {
        result.title = await WindowsBackpackRepo.insert(archive, backpackUid, preview.backpack, report);
        result.inserted = archive.count;
      } else if (WindowsArchive.isChallenge(archive.kind)) {
        result.inserted = await WindowsChallengeRepo.insert(archive, preview.periods, preview.existingPeriods, report);
        result.skipped = archive.count - result.inserted;
      } else if (archive.kind === WindowsArchiveKind.Characters && archive.title === archive.id &&
        preview.characters.length + preview.duplicates === archive.count) {
        await CharacterArchiveRepo.create(archive.title, 'windows', preview.characters, undefined, report);
        result.inserted = preview.characters.length;
        result.skipped = preview.duplicates;
      } else if (archive.kind === WindowsArchiveKind.Scores && preview.scores !== undefined) {
        result.inserted = await WindowsScoreService.commit(preview.scores);
        result.skipped = archive.count + archive.extra - result.inserted;
      } else { throw new WindowsImportError(WindowsImportIssue.Data); }
    } catch (error) {
      // Repositories have rolled back by this point. Preserve cancellation even if the adapter wrapped its error.
      verify();
      if (error instanceof WindowsImportError) { throw error; }
      if (error instanceof GachaImportChanged) { throw new WindowsImportError(WindowsImportIssue.LocalChanged); }
      throw new WindowsImportError(error instanceof GachaRecordConflict ? WindowsImportIssue.Conflict : WindowsImportIssue.Write);
    }
    if (result.inserted > 0) { WindowsImportService.publish(archive.kind); }
    return result;
  }

  private static publish(kind: WindowsArchiveKind): void {
    let key: string = 'challengeDataVersion';
    if (kind === WindowsArchiveKind.Wishes) { key = 'gachaDataVersion'; }
    else if (kind === WindowsArchiveKind.Cultivation) { key = 'cultivationDataVersion'; }
    else if (kind === WindowsArchiveKind.Backpack) { key = 'backpackDataVersion'; }
    else if (kind === WindowsArchiveKind.Scores) { key = 'backpackScoreVersion'; }
    else if (kind === WindowsArchiveKind.Characters) { key = 'characterArchiveVersion'; }
    else if (kind === WindowsArchiveKind.Achievements) { key = 'achievementDataVersion'; }
    AppStorage.setOrCreate<number>(key, Math.max(Date.now(), (AppStorage.get<number>(key) ?? 0) + 1));
  }
}
