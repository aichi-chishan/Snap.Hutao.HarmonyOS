import { WishHistoryCategory, WishHistoryItem, WishHistorySnapshot } from '../model/WishHistory';
import { WishHistoryService } from '../service/WishHistoryService';

@Observed
export class WishHistoryViewModel {
  snapshot: WishHistorySnapshot = new WishHistorySnapshot();
  items: WishHistoryItem[] = [];
  category: WishHistoryCategory = WishHistoryCategory.FiveStarAvatar;
  keyword: string = '';
  selectedId: number = 0;
  loading: boolean = false;
  loaded: boolean = false;
  displayTime: number = 0;
  private nextChange: number = 0;
  /** A failed reload may still have a complete, previously accepted local catalog to show. */
  retryNeeded: boolean = false;
  private attached: boolean = false;
  private sequence: number = 0;

  activate(): void { this.attached = true; this.sequence++; this.loading = false; }
  invalidate(): void { this.attached = false; this.sequence++; }

  async load(now: number = Date.now()): Promise<boolean> {
    if (!this.attached) { return false; }
    const sequence: number = ++this.sequence;
    this.loading = true;
    try {
      const result: WishHistorySnapshot = await WishHistoryService.load(now);
      if (!this.current(sequence)) { return false; }
      if (!result.metadataAvailable) {
        this.keepReadable(now);
        return true;
      }
      this.snapshot = result;
      this.retryNeeded = false;
      this.displayTime = result.asOf;
      this.nextChange = WishHistoryService.nextLabelChange(result.items, result.asOf);
      this.applyFilter(true);
      this.loaded = true;
      return true;
    } catch (_) {
      if (!this.current(sequence)) { return false; }
      this.keepReadable(now);
      return true;
    } finally {
      if (this.current(sequence)) { this.loading = false; }
    }
  }

  private keepReadable(now: number): void {
    this.retryNeeded = true;
    this.loaded = true;
    if (this.snapshot.metadataAvailable && now >= this.snapshot.asOf) {
      this.displayTime = now;
      this.nextChange = WishHistoryService.nextLabelChange(this.snapshot.items, now);
      return;
    }
    // The system clock may have moved before a previously shown banner was open.
    this.snapshot = new WishHistorySnapshot();
    this.displayTime = 0;
    this.nextChange = 0;
    this.items = [];
    this.selectedId = 0;
  }

  needsReload(now: number): boolean {
    return !this.loaded || !this.snapshot.metadataAvailable || now < this.snapshot.asOf ||
      (this.snapshot.nextStart > this.displayTime && now >= this.snapshot.nextStart);
  }

  /** 名称变更、期次结束和下一期开启共用一个前台闹钟。没有可变标签时不轮询。 */
  nextDisplayChange(): number {
    if (!this.attached || this.loading || !this.loaded || !this.snapshot.metadataAvailable) { return 0; }
    const start: number = this.snapshot.nextStart;
    // Do not re-arm a missed opening in the past after a failed read. Foreground or Retry can try again.
    const next: number = start > this.displayTime ? Math.min(start, this.nextChange) : this.nextChange;
    return next < Number.MAX_SAFE_INTEGER && next > 0 ? next : 0;
  }

  updateClock(now: number): boolean {
    if (!this.attached || this.loading || this.needsReload(now) ||
      (now >= this.displayTime && now < this.nextChange)) { return false; }
    this.displayTime = now;
    this.nextChange = WishHistoryService.nextLabelChange(this.snapshot.items, now);
    return true;
  }

  setFilter(category: WishHistoryCategory, keyword: string): void {
    this.category = category;
    this.keyword = keyword;
    this.applyFilter();
  }

  select(id: number): void {
    this.selectedId = this.items.some((item: WishHistoryItem): boolean => item.id === id) ? id : 0;
  }

  selected(): WishHistoryItem | undefined {
    return this.items.find((item: WishHistoryItem): boolean => item.id === this.selectedId) ??
      this.snapshot.items.find((item: WishHistoryItem): boolean => item.id === this.selectedId);
  }

  private current(sequence: number): boolean { return this.attached && this.sequence === sequence; }
  private applyFilter(preserveSelection: boolean = false): void {
    this.items = WishHistoryService.filter(this.snapshot.items, this.category, this.keyword);
    const selectable: WishHistoryItem[] = preserveSelection ? this.snapshot.items : this.items;
    if (!selectable.some((item: WishHistoryItem): boolean => item.id === this.selectedId)) { this.selectedId = 0; }
  }
}
