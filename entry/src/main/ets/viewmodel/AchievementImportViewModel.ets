import { AchievementArchive, AchievementRecord, UiafChanges, UiafCounts, UiafImportStrategy,
  UiafReview, UiafWriteProgress } from '../model/AchievementData';
import { UiafImportJob } from '../service/UiafImportJob';
import { AchievementService, UiafImportResult } from '../service/AchievementService';

/** Keep parsed rows and the reviewed snapshot out of UI state. A dismissed review cannot be reused. */
export class AchievementImportViewModel {
  private sequence: number = 0;

  private job: UiafImportJob | undefined = undefined;

  cancel(): void {
    this.sequence++;
    this.job?.cancel();
    this.job = undefined;
  }

  async importText(text: string, archive: AchievementArchive, current: () => boolean,
    review: (preview: UiafReview) => Promise<UiafImportStrategy | undefined>,
    confirm: (strategy: UiafImportStrategy, summary: UiafChanges) => Promise<boolean>,
    report?: (progress: UiafWriteProgress) => void): Promise<UiafImportResult | undefined> {
    const sequence: number = ++this.sequence;
    const owns = (): boolean => sequence === this.sequence && current();
    if (!owns()) { return undefined; }
    const job: UiafImportJob = new UiafImportJob();
    this.job = job;
    let incoming: AchievementRecord[];
    try { incoming = await job.prepare(text, archive.id, owns); }
    finally { if (this.job === job) { this.job = undefined; } }
    if (!owns()) { return undefined; }
    const reviewed: Map<number, AchievementRecord> = await AchievementService.getRecords(archive.id, archive);
    if (!owns()) { return undefined; }
    const known: Set<number> = await AchievementService.knownAchievementIds();
    if (!owns()) { return undefined; }
    const preview: UiafReview = new UiafReview();
    preview.archiveName = archive.name;
    preview.source = job.source;
    const counts: UiafCounts = new UiafCounts(reviewed, known);
    for (let index: number = 0; index < incoming.length; index++) {
      if (index > 0 && index % 4096 === 0) {
        await new Promise<void>((resolve): void => { setTimeout(resolve, 0); });
        if (!owns()) { return undefined; }
      }
      counts.add(incoming[index]);
    }
    counts.project(UiafImportStrategy.Lazy, preview.lazy);
    counts.project(UiafImportStrategy.Aggressive, preview.aggressive);
    counts.project(UiafImportStrategy.Overwrite, preview.overwrite);
    const strategy: UiafImportStrategy | undefined = await review(preview);
    if (strategy === undefined || !owns()) { return undefined; }
    const summary: UiafChanges = preview.forStrategy(strategy);
    if (strategy === UiafImportStrategy.Overwrite || summary.updated > 0) {
      if (!await confirm(strategy, summary) || !owns()) { return undefined; }
    }
    try {
      // A successful commit publishes its own version. Only failed work may be suppressed by the ownership check.
      return await AchievementService.commitUiaf(archive.id, incoming, strategy, archive, reviewed, known, owns, report);
    } catch (error) {
      if (!owns()) { return undefined; }
      if (error instanceof Error) { throw error; }
      throw new Error('成就导入失败');
    }
  }
}
