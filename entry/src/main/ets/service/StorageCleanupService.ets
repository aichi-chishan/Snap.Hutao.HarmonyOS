import { OldResourceReview, OldResourceSummary } from '../data/local/OldResourceReview';
import { GameDataRetirementReview } from '../data/remote/GameDataRetirementReview';
import { GameDataUpdater } from '../data/remote/GameDataUpdater';
import { MediaCacheService } from './MediaCacheService';

export { OldResourceSummary } from '../data/local/OldResourceReview';

/** User-triggered, single-use review. An update or separate cache clear makes a preview obsolete. */
export class StorageCleanupService {
  private static running: boolean = false;
  private review: OldResourceReview | GameDataRetirementReview | undefined = undefined;
  private update: number = 0;
  private generation: number = 0;

  discard(): void {
    if (this.review instanceof GameDataRetirementReview) { this.review.cancel(); }
    this.review = undefined;
  }

  private valid(owner: OldResourceReview | GameDataRetirementReview): boolean {
    return this.review === owner && MediaCacheService.isCurrent(this.generation) &&
      GameDataUpdater.idleAt(this.update);
  }

  async inspect(snapshots: boolean = false): Promise<OldResourceSummary> {
    this.discard();
    if (StorageCleanupService.running || !GameDataUpdater.updateStatus().settled) { throw new Error('Busy'); }
    this.update = GameDataUpdater.updateStatus().id;
    this.generation = MediaCacheService.generation();
    const owner: OldResourceReview | GameDataRetirementReview = snapshots ?
      new GameDataRetirementReview() : new OldResourceReview();
    this.review = owner;
    try { return await owner.inspect((): boolean => this.valid(owner)); }
    catch (_) { if (this.review === owner) { this.discard(); } throw new Error('Scan unavailable'); }
  }

  async confirm(): Promise<OldResourceSummary> {
    const owner: OldResourceReview | GameDataRetirementReview | undefined = this.review;
    if (StorageCleanupService.running || !owner || !this.valid(owner)) { throw new Error('Review unavailable'); }
    StorageCleanupService.running = true;
    try { return await owner.execute((): boolean => this.valid(owner)); }
    finally {
      if (this.review === owner) { this.discard(); }
      StorageCleanupService.running = false;
    }
  }
}
