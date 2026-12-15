import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengeArchiveService } from '../service/ChallengeArchiveService';

@Observed
export class ChallengeArchiveViewModel {
  rows: ChallengeArchive[] = [];
  revision: number = 0;
  failed: boolean = false;

  invalidate(): void {
    this.revision++;
    this.rows = [];
    this.failed = false;
  }

  async refresh(kind: string): Promise<void> {
    this.invalidate();
    const revision: number = this.revision;
    try {
      const rows: ChallengeArchive[] = await ChallengeArchiveService.list(kind);
      if (revision === this.revision) { this.rows = rows; }
    } catch (_) {
      if (revision === this.revision) { this.failed = true; }
    }
  }

  select(row: ChallengeArchive, revision: number): ChallengeArchive | undefined {
    if (this.revision !== revision) { return undefined; }
    return this.rows.find((entry: ChallengeArchive): boolean => entry.kind === row.kind &&
      entry.uid === row.uid && entry.region === row.region);
  }
}
