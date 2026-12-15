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
    let firstDay: string = '';
    let lastDay: string = '';
    const queryType: number = GachaType.queryTypeOf(gachaType);
    const summarizePurple: boolean = GachaType.isBeyond(queryType);
    const summarizeBlue: boolean = queryType === GachaType.UGC_STANDARD;
    let featuredCycle: number = 0;
    let featuredSpans: number = 0;
    let featuredCount: number = 0;
    for (const item of items) {
      // Imported IDs need not follow calendar order. Compare archive-local dates without reordering pulls.
      const day: string = typeof item.time === 'string' ? item.time.substring(0, 10) : '';
      if (day.length === 10 && (day < firstDay || day > lastDay) && GachaStatisticsService.validDay(item.time, day)) {
        if (firstDay === '' || day < firstDay) { firstDay = day; }
        if (day > lastDay) { lastDay = day; }
      }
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

      const featured: boolean | undefined = GachaStatisticsService.featured(item, schedule);
      const detail: FiveStarDetail = new FiveStarDetail(item, span);
      detail.isUp = featured === true;
      detail.upKnown = featured !== undefined;
      if (featured === true) {
        detail.totalCyclePull = featuredCycle;
        featuredSpans += featuredCycle;
        featuredCount++;
        featuredCycle = 0;
        const previous: FiveStarDetail | undefined = pool.fiveDetails[pool.fiveDetails.length - 1];
        // 只有上一颗五星明确非 UP，才标记本次保底。
        detail.isGuarantee = previous?.upKnown === true && !previous.isUp;
      }
      pool.fiveDetails.push(detail);
      pool.summaryItems.push(detail);
    }
    pool.startDate = firstDay.replace(/-/g, '.');
    pool.endDate = lastDay.replace(/-/g, '.');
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

  private static featured(item: GachaItem, schedule: GachaEventIndex): boolean | undefined {
    const type: number = GachaType.queryTypeOf(item.gachaType);
    if (!GachaStatisticsService.matchesPool(type, item.itemId)) { return undefined; }
    const ids: number[] | undefined = schedule.find(item)?.upOrange;
    if (ids === undefined || ids.length === 0) { return undefined; }
    let matched: boolean = false;
    for (const id of ids) {
      if (!GachaStatisticsService.matchesPool(type, id)) { return undefined; }
      if (id === item.itemId) { matched = true; }
    }
    if (matched) { return true; }
    // 集录的可选名单不包含用户定轨信息，无法据此判定歪或保底。
    return type === GachaType.CHRONICLE ? undefined : false;
  }

  /** Same ID families as WishHistoryService. A malformed list cannot establish a lost five-star. */
  private static matchesPool(type: number, id: number): boolean {
    if (!Number.isInteger(id)) { return false; }
    const avatar: boolean = id >= 10000000 && id <= 99999999;
    const weapon: boolean = id >= 10000 && id <= 99999;
    if (type === GachaType.AVATAR_EVENT) { return avatar; }
    if (type === GachaType.WEAPON_EVENT) { return weapon; }
    return type === GachaType.CHRONICLE && (avatar || weapon);
  }

  /** Only validate a potential new endpoint. Keep the archive calendar day, regardless of device timezone. */
  private static validDay(time: string, day: string): boolean {
    if (!/^\d{4}-\d{2}-\d{2}(?:$|[ T])/.test(time) ||
      (time.length > 10 && !Number.isFinite(Date.parse(time.replace(' ', 'T'))))) { return false; }
    const stamp: number = Date.parse(`${day}T00:00:00Z`);
    return Number.isFinite(stamp) && new Date(stamp).toISOString().substring(0, 10) === day;
  }
}
