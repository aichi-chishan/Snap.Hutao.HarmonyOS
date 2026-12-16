/**
 * AccountInsightsService.ets
 * 账号洞察聚合（对齐 Windows AccountInsightsHistoryService）：
 * 祈愿/颂愿（本地祈愿库）+ 深境螺旋（totalStar）+ 幻想真境剧诗（勋章数，解析期数存档）
 * + 幽境危战（按难度分系列的最佳秒数）→ InsightSeries[]；时间序列取最近 12 期。
 * 只读本地库，不发网络请求；AI 分析用匿名 JSON 不含 UID。
 */
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { GachaRepo } from '../data/repo/GachaRepo';
import { SpiralAbyssRepo } from '../data/repo/SpiralAbyssRepo';
import { RoleCombatRepo } from '../data/repo/RoleCombatRepo';
import { HardChallengeRepo } from '../data/repo/HardChallengeRepo';
import { GachaArchive, GachaArchiveRowInfo, GachaImportChanged } from '../model/GachaArchive';
import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { GachaPoolRules } from '../model/GachaPoolRules';
import { FiveStarDetail, PoolStatistics } from '../model/GachaStatistics';
import { RoleCombatDataItem, RoleCombatRoot } from '../model/RoleCombat';
import { HardChallengeRoot } from '../model/HardChallenge';
import { RegionUtil } from '../common/Constants';
import { WishHistoryService } from './WishHistoryService';
import { GachaStatisticsService } from './GachaStatisticsService';
import { GachaEventIndex } from './GachaEventIndex';
import { GachaItemIdentityService } from './GachaItemIdentityService';
import { LocalizedGameDataService } from './LocalizedGameDataService';
import { GachaHistoryService, HistoryWishView } from './GachaHistoryService';
import { GachaEventMeta, WikiAvatarMeta, WikiMetaService } from './WikiMetaService';
import { UigfService } from './UigfService';
import { InsightBanner, InsightBannerObtain, InsightBundle, InsightDirection, InsightPoint, InsightSeries,
  InsightSeriesSummary, InsightSource,
  InsightWishObtain, InsightWishPool, InsightWishStatistics } from '../model/AccountInsights';
import { Logger } from '../common/Logger';

const TAG: string = 'AccountInsightsService';

export class AccountInsightsService {
  private static instance: AccountInsightsService = new AccountInsightsService();

  static getInstance(): AccountInsightsService {
    return AccountInsightsService.instance;
  }

  /** A restore can replace a database with identical UID and row IDs before page notifications arrive. */
  static captureSource(): () => boolean {
    const version: number = DatabaseRestoreState.version();
    const locale: string = LocalizedGameDataService.current();
    return (): boolean => DatabaseRestoreState.current(version) && LocalizedGameDataService.current() === locale;
  }

  /** A failed source is independent. Cancellation discards the whole result, including partially built series. */
  async build(uid: string, owner: () => boolean = (): boolean => true): Promise<InsightBundle> {
    const bundle: InsightBundle = new InsightBundle();
    if (uid.length === 0 || !owner()) { return bundle; }
    const source: () => boolean = AccountInsightsService.captureSource();
    const current: () => boolean = (): boolean => owner() && source();
    if (!current()) { return bundle; }
    const region: string = RegionUtil.regionOfUid(uid);
    await this.appendWishSeries(uid, bundle, current);
    if (!current()) { return new InsightBundle(); }
    await this.appendAbyssSeries(uid, region, bundle, current);
    if (!current()) { return new InsightBundle(); }
    await this.appendTheaterSeries(uid, region, bundle, current);
    if (!current()) { return new InsightBundle(); }
    await this.appendChallengeSeries(uid, region, bundle, current);
    return current() ? bundle : new InsightBundle();
  }

  /** 祈愿 + 颂愿：按月（近 12 个月）与按池分布 */
  private async appendWishSeries(uid: string, bundle: InsightBundle, current: () => boolean): Promise<void> {
    try {
      const archive: GachaArchive | undefined = await GachaRepo.findArchive(uid);
      if (!current() || archive === undefined) { return; }
      if (archive.uid !== uid || !Number.isSafeInteger(archive.id) || archive.id <= 0 ||
        archive.restoreVersion === undefined || !DatabaseRestoreState.current(archive.restoreVersion)) {
        throw new GachaImportChanged();
      }
      const stamp: GachaArchiveRowInfo = new GachaArchiveRowInfo();
      stamp.id = archive.id;
      stamp.uid = uid;
      stamp.restoreVersion = archive.restoreVersion;
      const rows: GachaItem[] = await GachaRepo.getItemsByArchive(archive.id, (): void => {
        if (!current()) { throw new GachaImportChanged(); }
      }, stamp, uid);
      if (!current() || rows.length === 0) { return; }
      const items: GachaItem[] = await GachaItemIdentityService.forDisplay(rows);
      if (!current()) { return; }
      const normal: GachaItem[] = [];
      const beyond: GachaItem[] = [];
      for (const item of items) {
        if (item.archiveId !== archive.id || (item.uid && item.uid !== uid)) { throw new GachaImportChanged(); }
        if (GachaType.isBeyond(item.gachaType)) {
          beyond.push(item);
        } else {
          normal.push(item);
        }
      }
      this.addWishCharts(normal, InsightSource.Wish, bundle);
      this.addWishCharts(beyond, InsightSource.Ode, bundle);
      if (items.length > 0 && current()) { await this.appendWishStatistics(items, uid, bundle, current); }
    } catch (_) {
      if (!current()) { return; }
      Logger.warn(TAG, 'wish history unavailable');
      bundle.failedSources.push(InsightSource.Wish);
    }
  }

  private addWishCharts(items: GachaItem[], source: InsightSource, bundle: InsightBundle): void {
    if (items.length === 0) { return; }
    bundle.series.push(new InsightSeries(source, '按月', '抽', this.monthlyPoints(items), InsightDirection.Neutral));
    bundle.series.push(new InsightSeries(source, '按池', '抽', this.poolPoints(items), InsightDirection.Neutral, false));
  }

  private async appendWishStatistics(items: GachaItem[], uid: string, bundle: InsightBundle,
    current: () => boolean): Promise<void> {
    const events: GachaEventMeta[] = await WikiMetaService.getGachaEvents();
    if (!current()) { return; }
    const timezone: number = UigfService.timezoneOfUid(uid);
    const groups: Map<number, GachaItem[]> = new Map<number, GachaItem[]>();
    for (const item of items) {
      const type: number = GachaType.queryTypeOf(item.gachaType);
      const group: GachaItem[] = groups.get(type) ?? [];
      group.push(item);
      groups.set(type, group);
    }
    const types: number[] = [301, 302, 500, 200, 100, 1000, 2000];
    const names: string[] = ['avatar_event', 'weapon_event', 'chronicled', 'standard', 'novice', 'beyond_standard', 'beyond_event'];
    const computed: InsightWishStatistics = new InsightWishStatistics();
    const schedule: GachaEventIndex = new GachaEventIndex(events, timezone);
    for (let index: number = 0; index < types.length; index++) {
      const pool: PoolStatistics = GachaStatisticsService.buildIndexedPool(groups.get(types[index]) ?? [], types[index], schedule);
      computed.pools.push(AccountInsightsService.insightPool(pool, names[index]));
      if (types[index] === GachaType.AVATAR_EVENT) {
        const featured: InsightSeries | undefined = await AccountInsightsService.featuredChart(pool, current);
        if (!current()) { return; }
        bundle.featuredChart = featured;
      }
    }
    bundle.wishStatistics = computed;
    if (events.length === 0) { return; }
    try {
      const banners: HistoryWishView[] = await GachaHistoryService.getInstance().buildFromItems(items, events, timezone,
        false, false, schedule, current);
      if (!current()) { return; }
      for (const entry of banners.slice(0, 24)) {
        const banner: InsightBanner = new InsightBanner();
        banner.from = WishHistoryService.dateText(entry.from);
        banner.to = WishHistoryService.dateText(entry.to);
        for (const feature of entry.orangeUps.slice(0, 6)) {
          const obtain: InsightBannerObtain = new InsightBannerObtain();
          obtain.name = feature.name;
          obtain.recorded_obtain_count = feature.count;
          banner.featured_five_stars.push(obtain);
        }
        computed.recent_banner_featured_characters_and_weapons.push(banner);
      }
    } catch (_) {
      if (current()) { Logger.warn(TAG, 'wish banner insights unavailable'); }
    }
  }

  private static insightPool(pool: PoolStatistics, name: string): InsightWishPool {
    const result: InsightWishPool = new InsightWishPool();
    result.pool = name;
    result.total_wishes = pool.totalCount;
    result.five_star_count = pool.fiveStarCount;
    result.four_star_count = pool.fourStarCount;
    result.five_star_rate_in_observed_wishes = pool.totalCount > 0 ? pool.fiveStarCount / pool.totalCount : null;
    result.average_wishes_per_five_star = pool.fiveStarCount > 0 ? pool.averageOrangePull : null;
    result.average_wishes_per_featured_five_star = pool.averageUpOrangePull > 0 ? pool.averageUpOrangePull : null;
    result.minimum_wishes_per_five_star = pool.minOrangePull;
    result.maximum_wishes_per_five_star = pool.maxOrangePull;
    result.current_wishes_since_last_five_star = pool.sinceLastFive;
    result.game_guarantee_threshold = GachaPoolRules.fiveStarThreshold(pool.gachaType);
    const shown: number = Math.min(35, pool.fiveDetails.length);
    for (let index: number = 0; index < shown; index++) {
      const detail: FiveStarDetail = pool.fiveDetails[index];
      const obtain: InsightWishObtain = new InsightWishObtain();
      obtain.name = detail.name;
      obtain.date = detail.time.substring(0, 10);
      obtain.pulls_for_this_five_star = detail.lastPull;
      obtain.is_featured = detail.upKnown ? detail.isUp : null;
      const previous: FiveStarDetail | undefined = pool.fiveDetails[index + 1];
      if (detail.upKnown && previous?.upKnown === true) { obtain.is_guaranteed = detail.isUp && !previous.isUp; }
      if (detail.isUp && detail.totalCyclePull > 0) { obtain.pulls_since_previous_featured = detail.totalCyclePull; }
      result.recorded_five_star_obtains.push(obtain);
    }
    return result;
  }

  /** 同一角色在不同语言的存档中可能有多个名字。只合并已确认的 UP，以编号为准。 */
  private static async featuredChart(pool: PoolStatistics, current: () => boolean): Promise<InsightSeries | undefined> {
    const counts: Map<string, InsightPoint> = new Map<string, InsightPoint>();
    for (const item of pool.fiveDetails) {
      if (!item.isUp || !item.upKnown) { continue; }
      const id: number = Number.isSafeInteger(item.itemId) && item.itemId > 0 ? item.itemId : 0;
      const name: string = item.name.trim();
      if (id === 0 && !name) { continue; }
      const key: string = id > 0 ? `id:${id}` : `name:${name}`;
      let point: InsightPoint | undefined = counts.get(key);
      if (point === undefined) {
        point = new InsightPoint(name, 0);
        if (id > 0) { point.avatarId = id; }
        counts.set(key, point);
      }
      if (!point.period && name) { point.period = name; }
      point.value++;
    }
    if (counts.size === 0) { return undefined; }
    try {
      const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
      if (!current()) { return undefined; }
      for (const avatar of avatars) {
        const match: InsightPoint | undefined = counts.get(`id:${avatar.id}`);
        if (match && avatar.name.trim()) { match.period = avatar.name; }
      }
    } catch (_) {
      if (!current()) { return undefined; }
      Logger.warn(TAG, 'featured avatar labels unavailable');
    }
    const points: InsightPoint[] = Array.from(counts.values());
    for (const point of points) {
      if (!point.period) { point.period = `#${point.avatarId}`; }
    }
    points.sort((a: InsightPoint, b: InsightPoint): number => b.value - a.value ||
      a.period.localeCompare(b.period) || (a.avatarId ?? 0) - (b.avatarId ?? 0));
    return new InsightSeries(InsightSource.Wish, '已获得的 UP 五星角色', '抽', points.slice(0, 15), InsightDirection.Neutral, false);
  }

  /** 按月计数（period=yyyy-MM，字典序即时间序，取最近 12 个月） */
  private monthlyPoints(items: GachaItem[]): InsightPoint[] {
    const counts: Map<string, number> = new Map<string, number>();
    for (const item of items) {
      // item.time 为 'yyyy-MM-dd HH:mm:ss'（服务器时间）
      const month: string = item.time.length >= 7 ? item.time.substring(0, 7) : '';
      if (month.length === 0) {
        continue;
      }
      counts.set(month, (counts.get(month) ?? 0) + 1);
    }
    const months: string[] = Array.from(counts.keys()).sort();
    const out: InsightPoint[] = [];
    for (const month of months.slice(-12)) {
      out.push(new InsightPoint(month, counts.get(month) ?? 0));
    }
    return out;
  }

  /** 对齐 Windows QueryType，双角色池与活动颂愿子池分别合并。期次匹配仍使用原始池号。 */
  private poolPoints(items: GachaItem[]): InsightPoint[] {
    const counts: Map<number, number> = new Map<number, number>();
    for (const item of items) {
      const type: number = GachaType.queryTypeOf(item.gachaType);
      counts.set(type, (counts.get(type) ?? 0) + 1);
    }
    const types: number[] = Array.from(counts.keys()).sort((a: number, b: number): number => a - b);
    const out: InsightPoint[] = [];
    for (const type of types) {
      out.push(new InsightPoint(GachaType.nameOf(type), counts.get(type) ?? 0, type));
    }
    return out;
  }

  /** 深境螺旋只需最近 12 期的星数，数据库无需返回每层战斗 JSON。 */
  private async appendAbyssSeries(uid: string, region: string, bundle: InsightBundle, current: () => boolean): Promise<void> {
    try {
      const entries = await SpiralAbyssRepo.listHistory(uid, region, 12, false);
      if (!current()) { return; }
      const points: InsightPoint[] = [];
      for (const entry of entries) {
        const period: string = entry.startTime > 0 ? WishHistoryService.dateText(entry.startTime) : '';
        points.push(InsightPoint.season(period, entry.scheduleId, entry.totalStar));
      }
      if (points.length > 0) {
        bundle.series.push(new InsightSeries(InsightSource.Abyss, '每期星数', '星', points.reverse(), InsightDirection.HigherIsBetter));
      }
    } catch (_) {
      if (!current()) { return; }
      Logger.warn(TAG, 'abyss history unavailable');
      bundle.failedSources.push(InsightSource.Abyss);
    }
  }

  /** 只统计有明确勋章数的最近 12 期，缺报与已确认的零枚分开处理。 */
  private async appendTheaterSeries(uid: string, region: string, bundle: InsightBundle, current: () => boolean): Promise<void> {
    let incomplete: boolean = false;
    try {
      const points: InsightPoint[] = [];
      await RoleCombatRepo.visitHistory(uid, region, (scheduleId: number, startTime: number, rawJson: string): boolean => {
        if (!current()) { return false; }
        try {
          const item: RoleCombatDataItem = RoleCombatRoot.historySummary(JSON.parse(rawJson));
          if (scheduleId <= 0 || item.schedule.scheduleId !== scheduleId) { incomplete = true; return true; }
          if (!item.hasData) { return true; }
          if (!item.stat.hasMedalNumber) { incomplete = true; return true; }
          const period: string = startTime > 0 ? WishHistoryService.dateText(startTime) : '';
          points.push(InsightPoint.season(period, scheduleId, item.stat.medalNumber));
        } catch (_) { incomplete = true; }
        return points.length < 12;
      }, current);
      if (!current()) { return; }
      if (points.length > 0) {
        bundle.series.push(new InsightSeries(InsightSource.Theater, '每期勋章', '枚', points.reverse(), InsightDirection.HigherIsBetter));
      }
    } catch (_) { incomplete = true; }
    if (incomplete) { bundle.failedSources.push(InsightSource.Theater); }
  }

  /** 各难度分别保留最近 12 期。按时间倒序读取，避免重复查库和为每个难度重新扫描全部历史。 */
  private async appendChallengeSeries(uid: string, region: string, bundle: InsightBundle, current: () => boolean): Promise<void> {
    let incomplete: boolean = false;
    try {
      const groups: Map<number, InsightPoint[]> = new Map<number, InsightPoint[]>();
      await HardChallengeRepo.visitHistory(uid, region, (scheduleId: number, start: number, raw: string): boolean => {
        try {
          const data = HardChallengeRoot.historySummary(JSON.parse(raw));
          if (scheduleId <= 0 || data.schedule[0]?.scheduleId !== scheduleId) { incomplete = true; return true; }
          if (!data.single.hasData || data.single.best.second <= 0) { return true; }
          const difficulty: number = data.single.best.difficulty;
          const points: InsightPoint[] = groups.get(difficulty) ?? [];
          if (points.length >= 12) { return true; }
          const date: string = start > 0 ? WishHistoryService.dateText(start) : '';
          points.push(InsightPoint.season(date, scheduleId, data.single.best.second));
          groups.set(difficulty, points);
        } catch (_) { incomplete = true; }
        // Earlier seasons can introduce another difficulty. Keep reading without retaining the payloads.
        return true;
      }, current);
      if (!current()) { return; }
      const difficulties: number[] = Array.from(groups.keys()).sort((a: number, b: number): number => a - b);
      for (const difficulty of difficulties) {
        const points: InsightPoint[] = groups.get(difficulty) ?? [];
        bundle.series.push(new InsightSeries(InsightSource.Challenge, `最快通关（难度 ${difficulty}）`, '秒',
          points.reverse(), InsightDirection.LowerIsBetter, true, difficulty));
      }
    } catch (_) { incomplete = true; }
    if (incomplete) { bundle.failedSources.push(InsightSource.Challenge); }
  }

  /**
   * AI 分析用匿名 JSON（对齐 Windows CreateAnonymousJson：序列 + 摘要，无 UID/无个人标识）。
   * 手工拼 JSON 字符串以符合 ArkTS 禁匿名对象字面量的约束。
   */
  static anonymousJson(bundle: InsightBundle, includePoints: boolean = true): string {
    const parts: string[] = [];
    for (const series of bundle.series) {
      const pointParts: string[] = [];
      if (includePoints) {
        for (const point of series.points) {
          pointParts.push(`{"period":${JSON.stringify(point.period)},"value":${point.value}}`);
        }
      }
      const values: InsightSeriesSummary = series.summary;
      const summary: string = `"summary":{"recorded_period_count":${values.recordedPeriodCount},` +
        `"latest":${values.latest},"minimum":${values.minimum},"maximum":${values.maximum},` +
        `"average":${values.average},"latest_change_from_previous":${values.latestChangeFromPrevious}}`;
      const direction: string = series.direction === InsightDirection.HigherIsBetter
        ? 'higher_is_better' : series.direction === InsightDirection.LowerIsBetter
          ? 'lower_is_better' : 'neutral';
      parts.push(`{${summary},"difficulty":${series.difficulty !== null ? series.difficulty : 'null'},` +
        `"kind":"${series.isTimeSeries ? 'time_series' : 'category_distribution'}",` +
        `"category":${JSON.stringify(series.title)},"metric":${JSON.stringify(series.metric)},"unit":${JSON.stringify(series.unit)},` +
        `"direction":"${direction}"${includePoints ? `,"periods":[${pointParts.join(',')}]` : ''}}`);
    }
    const wish: string = includePoints && bundle.wishStatistics !== undefined
      ? `,"hu_tao_computed_gacha_statistics":${JSON.stringify(bundle.wishStatistics)}` : '';
    return `{"schema_version":1,"series":[${parts.join(',')}]${wish}}`;
  }
}
