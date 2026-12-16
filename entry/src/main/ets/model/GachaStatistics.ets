/**
 * GachaStatistics.ets
 * 分池统计：总抽数、各池数量、出金历史、垫数/水位、五星平均抽数、最非/最欧、每角色用抽数。
 */
import { GachaItem } from './GachaItem';

/** 统计卡的一条抽取记录，间隔从上次同星级开始计算。 */
export class WishSummaryItem {
  gachaId: string;
  itemId: number;
  name: string;
  time: string;
  itemType: string;
  rankType: number;
  lastPull: number;
  isUp: boolean = false;
  upKnown: boolean = false;
  isGuarantee: boolean = false;

  constructor(item: GachaItem, lastPull: number) {
    this.gachaId = item.gachaId;
    this.itemId = item.itemId;
    this.name = item.name;
    this.time = item.time;
    this.itemType = item.itemType;
    this.rankType = item.rankType;
    this.lastPull = lastPull;
  }
}

export class FiveStarDetail extends WishSummaryItem {
  totalCyclePull: number = 0;
}

export class PoolStatistics {
  gachaType: number = 0;
  typeName: string = '';
  totalCount: number = 0;
  fiveStarCount: number = 0;
  fourStarCount: number = 0;
  threeStarCount: number = 0;
  get otherStarCount(): number { return this.totalCount - this.fiveStarCount - this.fourStarCount - this.threeStarCount; }
  /** 本地记录中距上次五星的抽数。 */
  sinceLastFive: number = 0;
  /** 本地记录中距上次四星的抽数。 */
  sinceLastFour: number = 0;
  sinceLastThree: number = 0;
  lastFiveName: string = '';
  lastFiveTime: string = '';
  /** 池最早记录日期（yyyy.MM.dd，空表示无记录） */
  startDate: string = '';
  /** 池最新记录日期（yyyy.MM.dd，空表示无记录） */
  endDate: string = '';

  /** 完整五星间隔的平均抽数。 */
  averageOrangePull: number = 0;
  /** 完整 UP 五星间隔的平均抽数。 */
  averageUpOrangePull: number = 0;
  /** 最非（最大出金间隔抽数） */
  maxOrangePull: number = 0;
  /** 最欧（最小出金间隔抽数） */
  minOrangePull: number = 0;
  /** Permanent Beyond uses four-star intervals as its highest tracked rarity. */
  maxPurplePull: number = 0;
  minPurplePull: number = 0;
  /** 四星平均抽数 */
  averagePurplePull: number = 0;

  /** 五星明细（含每角色抽数/UP 标记） */
  fiveDetails: FiveStarDetail[] = [];

  /** 五星及卡池模板需要的四星、三星记录，最新记录在前。 */
  summaryItems: WishSummaryItem[] = [];
  /** 仅角色活动池需要合并视图。与完整列表共享不可变记录。 */
  combinedItems: WishSummaryItem[] = [];
  hasUpMark: boolean = false;
  hasUnverifiedUp: boolean = false;

  toString(): string {
    return `pool=${this.typeName} total=${this.totalCount} 5star=${this.fiveStarCount} ` +
      `4star=${this.fourStarCount} since5=${this.sinceLastFive} since4=${this.sinceLastFour} ` +
      `avg5=${this.averageOrangePull} min=${this.minOrangePull} max=${this.maxOrangePull}`;
  }
}

export class GachaStatistics {
  revision: number = 0;
  uid: string = '';
  archiveId: number = 0;
  totalPulls: number = 0;
  adjustedWishes: number = 0;
  adjustedBeyond: number = 0;
  pools: PoolStatistics[] = [];
  avatars: GachaItemCount[] = [];
  weapons: GachaItemCount[] = [];
}

/** 当前档案的逻辑记录。期次汇总只接受完整数据，切池缓存按明细上限共同分配。 */
export class GachaHistorySnapshot {
  readonly archiveId: number;
  readonly uid: string;
  readonly allItems: GachaItem[] | undefined;
  readonly restoreVersion: number | undefined;
  private readonly pools: Map<number, GachaItem[]> = new Map<number, GachaItem[]>();
  private readonly limit: number;
  private remaining: number;

  constructor(archiveId: number, uid: string, ordered: GachaItem[], limit: number, restoreVersion?: number) {
    this.restoreVersion = restoreVersion;
    this.archiveId = archiveId;
    this.uid = uid;
    this.allItems = ordered.length <= limit ? ordered : undefined;
    this.limit = limit;
    this.remaining = limit;
  }

  /** Repo 已按精确游标升序排列，分组保持原序。只反转副本，避免改变统计和期次输入。 */
  cachePool(type: number, ordered: GachaItem[]): void {
    const count: number = Math.min(ordered.length, this.limit);
    if (this.pools.has(type) || count > this.remaining) { return; }
    this.pools.set(type, ordered.slice(ordered.length - count).reverse());
    this.remaining -= count;
  }

  itemsFor(type: number): GachaItem[] | undefined { return this.pools.get(type); }
}

/** 当前归档全部常规池的物品计数，不受当前查看的池影响。 */
export class GachaItemCount {
  /** 收藏和期次共用图鉴里的元素与武器类型。未识别的资料不显示徽标。 */
  private static readonly VISIONS: string[] = ['', '火', '水', '草', '雷', '冰', '', '风', '岩'];
  private static readonly WEAPON_TYPES: number[] = [1, 10, 11, 12, 13];

  static elementBadge(vision: string): number {
    return Math.max(0, GachaItemCount.VISIONS.indexOf(vision));
  }

  static weaponBadge(type: number): number {
    return GachaItemCount.WEAPON_TYPES.includes(type) ? type : 0;
  }

  /** Unknown positive IDs may occur at different recorded rarities in one self-contained archive. */
  static unresolvedKey(item: GachaItem, type: string): string {
    return item.itemId > 0 ? `id:${type}:${item.rankType}:${item.itemId}` :
      `name:${type}:${item.rankType}:${item.name.trim()}`;
  }

  static fallbackLabel(item: GachaItem): string {
    return item.name.trim() || (item.itemId > 0 ? '#' + item.itemId : '—');
  }

  itemId: number = 0;
  name: string = '';
  icon: string = '';
  itemType: string = '';
  rankType: number = 0;
  elementId: number = 0;
  weaponType: number = 0;
  count: number = 0;
}
