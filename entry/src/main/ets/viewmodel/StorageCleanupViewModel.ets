import { StorageCleanupService, OldResourceSummary } from '../service/StorageCleanupService';

/** A review belongs to one visit to Settings. Only a matching confirmation can consume it. */
@Observed
export class StorageCleanupViewModel {
  busy: boolean = false;
  reviewing: boolean = false;
  status: string = '';
  result: OldResourceSummary = new OldResourceSummary();
  private sequence: number = 0;
  private service: StorageCleanupService = new StorageCleanupService();

  abandon(): void {
    this.sequence++;
    this.service.discard();
    this.reviewing = false;
    this.busy = false;
    this.status = '';
  }

  async inspect(snapshots: boolean = false): Promise<number> {
    if (this.busy || this.reviewing) { return 0; }
    const sequence: number = ++this.sequence;
    this.busy = true;
    this.status = '';
    try {
      const plan: OldResourceSummary = await this.service.inspect(snapshots);
      if (sequence !== this.sequence) { return 0; }
      this.result = plan;
      if (plan.count === 0) {
        this.status = plan.skipped > 0 ? (snapshots ? 'retained' : 'failed') : 'empty';
        this.service.discard();
        return 0;
      }
      this.reviewing = true;
      return sequence;
    } catch (_) {
      if (sequence === this.sequence) { this.status = 'failed'; }
      return 0;
    } finally {
      if (sequence === this.sequence) { this.busy = false; }
    }
  }

  async decide(token: number, confirmed: boolean): Promise<boolean> {
    if (!this.reviewing || token !== this.sequence || token === 0) { return false; }
    this.reviewing = false;
    if (!confirmed) { this.abandon(); return false; }
    this.busy = true;
    try {
      const done: OldResourceSummary = await this.service.confirm();
      if (token !== this.sequence) { return false; }
      this.result = done;
      this.status = 'done';
      return true;
    } catch (_) {
      if (token === this.sequence) { this.status = 'failed'; this.service.discard(); }
      return false;
    } finally {
      if (token === this.sequence) { this.busy = false; }
    }
  }
}
