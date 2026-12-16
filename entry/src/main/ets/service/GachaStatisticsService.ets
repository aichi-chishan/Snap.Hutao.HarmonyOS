import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { FiveStarDetail, PoolStatistics, WishSummaryItem } from '../model/GachaStatistics';
import { GachaEventIndex } from './GachaEventIndex';
import { GachaEventMeta } from './WikiMetaService';

export class GachaStatisticsService {
  // The first ten characters have already been checked by dayKey. Validate the clock without converting its offset.
  private static readonly ARCHIVE_TIME: RegExp =
    /^.{10}[ T](?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d+)?)?(?:Z|[+-](?:(?:0\d|1[0-3]):?[0-5]\d|14:?00))?$/;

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
    let firstDay: number = 0;
    let lastDay: number = 0;
    const queryType: number = GachaType.queryTypeOf(gachaType);
    const summarizePurple: boolean = GachaType.isBeyond(queryType);
    const summarizeBlue: boolean = queryType === GachaType.UGC_STANDARD;
    let featuredCycle: number = 0;
    let featuredSpans: number = 0;
    let featuredCount: number = 0;
    let cycleKnown: boolean = true;
    const checksUp: boolean = queryType === GachaType.AVATAR_EVENT || queryType === GachaType.WEAPON_EVENT ||
      queryType === GachaType.UGC_AVATAR_EVENT;
    for (const item of items) {
      // Imported IDs need not follow calendar order. Compare archive-local dates without reordering pulls.
      const day: number = GachaStatisticsService.dayKey(item.time);
      if (day > 0 && (day < firstDay || day > lastDay) && GachaStatisticsService.validDay(item.time, day)) {
        if (firstDay === 0 || day < firstDay) { firstDay = day; }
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
        if (queryType === GachaType.UGC_STANDARD) {
          pool.maxPurplePull = Math.max(pool.maxPurplePull, pool.sinceLastFour);
          pool.minPurplePull = pool.minPurplePull === 0 ? pool.sinceLastFour : Math.min(pool.minPurplePull, pool.sinceLastFour);
        }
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
      if (checksUp && featured === undefined) {
        // An unclassified five-star could itself have ended a cycle. Start counting again at the next verified UP.
        cycleKnown = false;
        pool.hasUnverifiedUp = true;
      }
      if (featured === true) {
        pool.hasUpMark = true;
        if (cycleKnown) {
          detail.totalCyclePull = featuredCycle;
          featuredSpans += featuredCycle;
          featuredCount++;
        }
        cycleKnown = true;
        featuredCycle = 0;
        const previous: FiveStarDetail | undefined = pool.fiveDetails[pool.fiveDetails.length - 1];
        // 只有上一颗五星明确非 UP，才标记本次保底。
        detail.isGuarantee = previous?.upKnown === true && !previous.isUp;
      }
      pool.fiveDetails.push(detail);
      pool.summaryItems.push(detail);
    }
    pool.startDate = GachaStatisticsService.dayLabel(firstDay);
    pool.endDate = GachaStatisticsService.dayLabel(lastDay);
    if (pool.fiveStarCount > 0) { pool.averageOrangePull = (items.length - pool.sinceLastFive) / pool.fiveStarCount; }
    if (featuredCount > 0) { pool.averageUpOrangePull = featuredSpans / featuredCount; }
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
    // Event lookup still uses the original banner number, including each Beyond variant.
    if (type === GachaType.UGC_AVATAR_EVENT) { return id >= 100000 && id <= 999999; }
    return type === GachaType.CHRONICLE && (avatar || weapon);
  }

  /** Read YYYYMMDD directly from the archive without allocating date strings per pull. */
  private static dayKey(time: string): number {
    if (typeof time !== 'string' || time.length < 10) { return 0; }
    let key: number = 0;
    for (let index: number = 0; index < 10; index++) {
      const code: number = time.charCodeAt(index);
      if (index === 4 || index === 7) {
        if (code !== 45) { return 0; } // '-'
        continue;
      }
      const digit: number = code - 48; // '0'
      if (digit < 0 || digit > 9) { return 0; }
      key = key * 10 + digit;
    }
    return key;
  }

  /** Only a possible new endpoint needs Gregorian calendar and optional clock validation. */
  private static validDay(time: string, key: number): boolean {
    const year: number = Math.floor(key / 10000);
    const month: number = Math.floor(key / 100) % 100;
    const day: number = key % 100;
    if (year < 1 || month < 1 || month > 12 || day < 1) { return false; }
    const leap: boolean = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
    const days: number = month === 2 ? (leap ? 29 : 28) :
      (month === 4 || month === 6 || month === 9 || month === 11 ? 30 : 31);
    return day <= days && (time.length === 10 || GachaStatisticsService.ARCHIVE_TIME.test(time));
  }

  private static dayLabel(key: number): string {
    if (key === 0) { return ''; }
    const digits: string = String(key).padStart(8, '0');
    return `${digits.substring(0, 4)}.${digits.substring(4, 6)}.${digits.substring(6)}`;
  }
}
