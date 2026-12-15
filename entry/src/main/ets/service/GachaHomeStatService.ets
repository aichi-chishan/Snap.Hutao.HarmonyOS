/**
 * GachaHomeStatService.ets
 * 主页祈愿统计卡「多归档翻页」数据源（对齐 Windows GachaStatisticsCard FlipView+PipsPager 多存档切换）：
 * 先读取主档案。多档案翻页时再按 UID 读取并汇总记录。
 * 仅读本地库不触网；uid 为空的归档跳过（空 UID 归档坑，见 AGENTS.md）。
 */
import { GachaRepo } from '../data/repo/GachaRepo';
import { GachaArchive } from '../model/GachaArchive';
import { GachaType } from '../model/GachaType';
import { WishRankIndex, WishRankService } from './WishRankService';
import { GachaItem } from '../model/GachaItem';

/** 单池轻量统计行（Swiper 页内面板：名称/总抽/距保底橙紫，无重图） */
export class HomePoolSummary {
  gachaType: number = 0;
  typeName: string = '';
  totalCount: number = 0;
  fiveStarCount: number = 0;
  fourStarCount: number = 0;
  sinceLastFive: number = 0;
  sinceLastFour: number = 0;
}

/** 单归档统计页（FlipView 一页 = 一个 UID 的各池面板） */
export class GachaArchiveStatPage {
  uid: string = '';
  archiveId: number = 0;
  revision: number = 0;
  ready: boolean = false;
  failed: boolean = false;
  pools: HomePoolSummary[] = [];

  /** 面板总抽数（页脚指示可选用） */
  totalCount(): number {
    let total: number = 0;
    for (let i = 0; i < this.pools.length; i++) {
      total += this.pools[i].totalCount;
    }
    return total;
  }
}

export class GachaHomeStatService {
  /** 先发布当前角色的摘要，再按原有归档顺序补齐翻页。每个有效档案只读一次。 */
  static async loadArchivePages(uid: string, isCurrent: () => boolean,
    publishPrimary: (page: GachaArchiveStatPage) => void, revision: number = 0): Promise<GachaArchiveStatPage[]> {
    const archives: GachaArchive[] = (await GachaRepo.getAllArchives())
      .filter((archive: GachaArchive): boolean => archive.id > 0 && /^[1-9][0-9]{8,9}$/.test(archive.uid));
    if (!isCurrent()) { return []; }
    const selected: GachaArchive | undefined = archives.find((item: GachaArchive): boolean => item.uid === uid)
      ?? archives.find((item: GachaArchive): boolean => item.isSelected) ?? archives[0];
    if (selected === undefined) {
      publishPrimary(new GachaArchiveStatPage());
      return [];
    }
    const primary: GachaArchiveStatPage = await GachaHomeStatService.buildPage(selected.id, selected.uid, revision, isCurrent);
    if (!isCurrent()) { return []; }
    publishPrimary(primary);
    if (archives.length < 2) { return []; }
    const pages: GachaArchiveStatPage[] = [];
    for (const archive of archives) {
      if (!isCurrent()) { return []; }
      if (archive.id === selected.id) { pages.push(primary); continue; }
      if (archives.length === 2) {
        // The only neighbour of a two-page card is cheap to warm and immediately swipeable.
        pages.push(await GachaHomeStatService.buildPage(archive.id, archive.uid, revision, isCurrent));
      } else {
        const header: GachaArchiveStatPage = new GachaArchiveStatPage();
        header.uid = archive.uid;
        header.archiveId = archive.id;
        header.revision = revision;
        pages.push(header);
      }
    }
    return pages;
  }

  /** 单归档页构建：常规池顺序（QUERY_ORDER）逐池统计，仅保留有数据的池 */
  static async buildPage(archiveId: number, uid: string, revision: number,
    isCurrent: () => boolean): Promise<GachaArchiveStatPage> {
    const records: GachaItem[] = await GachaRepo.getItemsByArchive(archiveId, (): void => {
      if (!isCurrent()) { throw new Error('本地祈愿统计已取消'); }
    }, undefined, uid);
    const page: GachaArchiveStatPage = new GachaArchiveStatPage();
    page.uid = uid;
    page.archiveId = archiveId;
    page.revision = revision;
    if (records.length > 0 && isCurrent()) {
      const ranks: WishRankIndex | undefined = await WishRankService.read();
      if (isCurrent()) { page.pools = GachaHomeStatService.summarize(records, ranks); }
    }
    page.ready = isCurrent();
    return page;
  }

  /** 输入按祈愿 ID 从旧到新排列。五星会累加四星垫数，四星只重置自身垫数。 */
  static summarize(items: GachaItem[], ranks?: WishRankIndex): HomePoolSummary[] {
    const pools: Map<number, HomePoolSummary> = new Map<number, HomePoolSummary>();
    for (const type of GachaType.QUERY_ORDER) {
      const row: HomePoolSummary = new HomePoolSummary();
      row.gachaType = type;
      row.typeName = GachaType.nameOf(type);
      pools.set(type, row);
    }
    for (const item of items) {
      const row: HomePoolSummary | undefined = pools.get(GachaType.queryTypeOf(item.gachaType));
      if (row === undefined) { continue; }
      row.totalCount++;
      const rank: number = ranks?.rank(item) ?? item.rankType;
      if (rank === 5) {
        row.fiveStarCount++;
        row.sinceLastFive = 0;
        row.sinceLastFour++;
      } else if (rank === 4) {
        row.fourStarCount++;
        row.sinceLastFive++;
        row.sinceLastFour = 0;
      } else if (rank === 3) {
        row.sinceLastFive++;
        row.sinceLastFour++;
      }
    }
    return Array.from(pools.values()).filter((row: HomePoolSummary): boolean => row.totalCount > 0);
  }
}
