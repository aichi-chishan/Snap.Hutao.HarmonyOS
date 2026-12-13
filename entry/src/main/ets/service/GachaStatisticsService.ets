import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { FiveStarDetail, PoolStatistics, WishSummaryItem } from '../model/GachaStatistics';
import { GachaEventIndex } from './GachaEventIndex';
import { GachaEventMeta } from './WikiMetaService';

export class GachaStatisticsService {
  /** 输入为按祈愿 ID 升序排列的同一查询池记录。 */
  static buildPool(items: GachaItem[], gachaType: number, events: GachaEventMeta[], timezone: number): PoolStatistics {
    return GachaStatisticsService.buildIndexedPool(items, gachaType, new GachaEventIndex(events, timezone));
  }

  /** Reuse one index for all pools in a single archive and timezone. */
  static buildIndexedPool(items: GachaItem[], gachaType: number, schedule: GachaEventIndex): PoolStatistics {
    const pool: PoolStatistics = new PoolStatistics();
    pool.gachaType = gachaType;
    pool.typeName = GachaType.nameOf(gachaType);
    pool.totalCount = items.length;
    if (items.length === 0) { return pool; }
    pool.startDate = GachaStatisticsService.date(items[0].time);
    pool.endDate = GachaStatisticsService.date(items[items.length - 1].time);
    const queryType: number = GachaType.queryTypeOf(gachaType);
    const summarizePurple: boolean = GachaType.isBeyond(queryType);
    const summarizeBlue: boolean = queryType === GachaType.UGC_STANDARD;
    let featuredCycle: number = 0;
    let featuredSpans: number = 0;
    let featuredCount: number = 0;
    for (const item of items) {
      pool.sinceLastFive++;
      pool.sinceLastFour++;
      pool.sinceLastThree++;
      featuredCycle++;
      if (item.rankType === 3) {
        if (summarizeBlue) { pool.summaryItems.push(new WishSummaryItem(item, pool.sinceLastThree)); }
        pool.threeStarCount++;
        pool.sinceLastThree = 0;
      }
      if (item.rankType === 4) {
        if (summarizePurple) { pool.summaryItems.push(new WishSummaryItem(item, pool.sinceLastFour)); }
        pool.fourStarCount++;
        pool.sinceLastFour = 0;
      }
      if (item.rankType !== 5) { continue; }

      const span: number = pool.sinceLastFive;
      pool.fiveStarCount++;
      pool.lastFiveName = item.name;
      pool.lastFiveTime = item.time;
      pool.maxOrangePull = Math.max(pool.maxOrangePull, span);
      pool.minOrangePull = pool.minOrangePull === 0 ? span : Math.min(pool.minOrangePull, span);
      pool.sinceLastFive = 0;

      const featured: boolean | undefined = item.itemId > 0 ? schedule.find(item)?.upOrange.includes(item.itemId) : undefined;
      const detail: FiveStarDetail = new FiveStarDetail(item, span);
      detail.isUp = featured === true;
      detail.upKnown = featured !== undefined;
      if (featured === true) {
        detail.totalCyclePull = featuredCycle;
        featuredSpans += featuredCycle;
        featuredCount++;
        featuredCycle = 0;
        const previous: FiveStarDetail | undefined = pool.fiveDetails[pool.fiveDetails.length - 1];
        // 对齐上游 CompleteAdding：上一颗五星非 UP 时的当前 UP 即大保底（每个池生效，不限角色池）；
        // 本地保守保留 upKnown 前提——事件元数据缺失的首颗/未知不臆测。
        detail.isGuarantee = previous?.upKnown === true && !previous.isUp;
      }
      pool.fiveDetails.push(detail);
      pool.summaryItems.push(detail);
    }
    if (pool.fiveStarCount > 0) { pool.averageOrangePull = (items.length - pool.sinceLastFive) / pool.fiveStarCount; }
    pool.hasUpMark = featuredCount > 0;
    if (pool.hasUpMark) { pool.averageUpOrangePull = featuredSpans / featuredCount; }
    if (pool.fourStarCount > 0) { pool.averagePurplePull = (items.length - pool.sinceLastFour) / pool.fourStarCount; }
    pool.fiveDetails.reverse();
    pool.summaryItems.reverse();
    if (queryType === GachaType.AVATAR_EVENT) {
      pool.combinedItems = pool.summaryItems.filter((pull: WishSummaryItem, index: number): boolean => pull.isUp || index === 0);
    }
    return pool;
  }

  private static date(time: string): string {
    return time.length < 10 ? time : time.substring(0, 10).replace(/-/g, '.');
  }
}
