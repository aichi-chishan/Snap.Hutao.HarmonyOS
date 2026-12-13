import { AchievementArchive, AchievementRecord, UiafChanges, UiafImportStrategy } from '../model/AchievementData';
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

  async importText(text: string, archive: AchievementArchive, strategy: UiafImportStrategy,
    current: () => boolean, confirm: (summary: UiafChanges) => Promise<boolean>): Promise<UiafImportResult | undefined> {
    const sequence: number = ++this.sequence;
    const owns = (): boolean => sequence === this.sequence && current();
    if (!owns()) { return undefined; }
    const job: UiafImportJob = new UiafImportJob();
    this.job = job;
    let incoming: AchievementRecord[];
    try { incoming = await job.prepare(text, archive.id, strategy, owns); }
    finally { if (this.job === job) { this.job = undefined; } }
    if (!owns()) { return undefined; }
    let reviewed: Map<number, AchievementRecord> | undefined = undefined;
    if (strategy !== UiafImportStrategy.Lazy) {
      reviewed = await AchievementService.getRecords(archive.id);
      if (!owns()) { return undefined; }
      const summary: UiafChanges = new UiafChanges();
      summary.describe(reviewed, incoming, strategy);
      if (strategy === UiafImportStrategy.Overwrite || summary.updated > 0) {
        if (!await confirm(summary) || !owns()) { return undefined; }
      }
    }
    if (!owns()) { return undefined; }
    return AchievementService.commitUiaf(archive.id, incoming, strategy, archive, reviewed);
  }
}
