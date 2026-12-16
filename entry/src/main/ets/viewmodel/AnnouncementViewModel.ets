import { AnnouncementService } from '../service/AnnouncementService';
import { MiyoliveService } from '../service/MiyoliveService';
import { Announcement, AnnouncementGroup } from '../model/Announcement';
import { AnnouncementContext } from '../model/RegionalContent';
import { MiyoliveCode } from '../model/MiyoliveCode';
import { RegionUtil } from '../common/Constants';

@Observed
export class AnnouncementViewModel {
  groups: AnnouncementGroup[] = [];
  currentIndex: number = 0;
  filtered: Announcement[] = [];
  onItemsChanged: ((items: Announcement[]) => void) | undefined = undefined;
  redeemCodes: MiyoliveCode[] = [];
  context: AnnouncementContext = new AnnouncementContext();
  loading: boolean = false;
  failed: boolean = false;
  loaded: boolean = false;
  isWide: boolean = false;
  private generation: number = 0;
  private active: boolean = true;

  activate(): void { this.active = true; }
  dispose(): void { this.active = false; this.generation++; this.loading = false; }

  async load(context: AnnouncementContext = this.context, force: boolean = false): Promise<void> {
    if (!this.active) { return; }
    const next: AnnouncementContext = AnnouncementContext.create(context.region, context.language, context.level);
    const generation: number = ++this.generation;
    if (next.key() !== this.context.key()) { this.groups = []; this.currentIndex = 0; this.applyFilter(); }
    this.context = next; this.redeemCodes = []; this.loading = true; this.failed = false;
    if (!RegionUtil.isOverseaRegion(next.region)) { this.loadRedeemCodes(generation); }
    try {
      const groups: AnnouncementGroup[] = await AnnouncementService.getInstance().fetchGroups(next.region, next.level, next.language, force);
      if (!this.active || generation !== this.generation) { return; }
      const all: AnnouncementGroup = new AnnouncementGroup(); all.typeId = 0; all.label = '全部';
      const seen: Set<number> = new Set<number>();
      for (const group of groups) {
        for (const item of group.items) { if (!seen.has(item.id)) { seen.add(item.id); all.items.push(item); } }
      }
      all.items.sort((a: Announcement, b: Announcement): number => b.startTime - a.startTime);
      const selected: number | undefined = this.currentIndex > 0 ? this.groups[this.currentIndex]?.typeId : undefined;
      this.groups = [all].concat(groups);
      this.currentIndex = selected === undefined ? 0 : Math.max(0, this.groups.findIndex(
        (group: AnnouncementGroup, index: number): boolean => index > 0 && group.typeId === selected));
      this.applyFilter();
    } catch (_) {
      if (!this.active || generation !== this.generation) { return; }
      // The service already considered the last validated listing. A view copy may contain withdrawn IDs.
      this.groups = [];
      this.currentIndex = 0;
      this.failed = true;
      this.applyFilter();
    } finally {
      if (this.active && generation === this.generation) { this.loading = false; this.loaded = true; }
    }
  }

  selectGroup(index: number): void {
    if (!this.active || index === this.currentIndex || !Number.isInteger(index) || index < 0 || index >= this.groups.length) { return; }
    this.currentIndex = index; this.applyFilter();
  }

  private async loadRedeemCodes(generation: number): Promise<void> {
    try {
      const codes: MiyoliveCode[] = await MiyoliveService.getInstance().fetchRedeemCodes();
      if (this.active && generation === this.generation && !RegionUtil.isOverseaRegion(this.context.region)) { this.redeemCodes = codes; }
    } catch (_) { /* Auxiliary CN-only public feed never changes the selected announcement result. */ }
  }

  private applyFilter(): void {
    this.filtered = this.groups[this.currentIndex]?.items.slice() ?? [];
    this.onItemsChanged?.(this.filtered);
  }
}
