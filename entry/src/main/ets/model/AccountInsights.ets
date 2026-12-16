/**
 * AccountInsights.ets
 * 账号洞察（对齐 Windows Service/AccountInsights/InsightModels）：
 * 把祈愿/颂愿/深境螺旋/幻想真境剧诗/幽境危战的历史数据聚合成逐期序列，
 * 供图表展示与 AI 分析（匿名 JSON，不含 UID 与个人标识）。
 */

export enum InsightDirection {
  Neutral = 0,
  HigherIsBetter = 1,
  LowerIsBetter = 2
}

/** 快照保留历史类别名，界面按类别使用本机语言资源。 */
export enum InsightSource {
  Wish = '祈愿',
  Ode = '颂愿',
  Abyss = '深境螺旋',
  Theater = '幻想真境剧诗',
  Challenge = '幽境危战'
}

/** 单个数据点：period=期间标签（yyyy-MM / yyyy-MM-dd / 池名），value=数值 */
export class InsightPoint {
  period: string = '';
  value: number = 0;
  poolType?: number;
  fallbackSeason?: number;
  /** 仅供本地 UP 角色去重和渲染，不写入匿名序列。 */
  avatarId?: number;

  constructor(period: string, value: number, poolType?: number) {
    this.period = period;
    this.value = value;
    this.poolType = poolType;
  }

  static season(date: string, id: number, amount: number): InsightPoint {
    const point: InsightPoint = new InsightPoint(date || `第 ${id} 期`, amount);
    if (!date) { point.fallbackSeason = id; }
    return point;
  }
}

/** 一条序列（时间序列或分类分布） */
export class InsightSeries {
  title: InsightSource;
  metric: string = '';
  unit: string = '';
  points: InsightPoint[] = [];
  direction: InsightDirection = InsightDirection.Neutral;
  isTimeSeries: boolean = true;
  /** 幽境危战按难度分系列时的难度等级 */
  difficulty: number | null = null;
  readonly summary: InsightSeriesSummary;

  constructor(title: InsightSource, metric: string, unit: string, points: InsightPoint[],
    direction: InsightDirection, isTimeSeries: boolean = true, difficulty: number | null = null) {
    this.title = title;
    this.metric = metric;
    this.unit = unit;
    // 图、明细与快照共用这份有序样本，非数值和负数不代表有效的数量或耗时。
    this.points = points.filter((point: InsightPoint): boolean => Number.isFinite(point.value) && point.value >= 0);
    this.summary = new InsightSeriesSummary(this.points, isTimeSeries);
    this.direction = direction;
    this.isTimeSeries = isTimeSeries;
    this.difficulty = difficulty;
  }
}

/** 聚合结果（失败的数据源显式列出，不静默吞掉） */
export class InsightBundle {
  series: InsightSeries[] = [];
  failedSources: InsightSource[] = [];
  wishStatistics?: InsightWishStatistics;
  featuredChart?: InsightSeries;

  /** UP 角色只在本地图表展示，避免在匿名快照的 series 中重复载入。 */
  charts(): InsightSeries[] {
    return this.featuredChart === undefined ? this.series : this.series.concat(this.featuredChart);
  }
}

export class InsightWishObtain {
  name: string = '';
  date: string = '';
  pulls_for_this_five_star: number = 0;
  is_featured: boolean | null = null;
  is_guaranteed: boolean | null = null;
  pulls_since_previous_featured: number | null = null;
}

export class InsightWishPool {
  pool: string = '';
  total_wishes: number = 0;
  five_star_count: number = 0;
  four_star_count: number = 0;
  five_star_rate_in_observed_wishes: number | null = null;
  average_wishes_per_five_star: number | null = null;
  average_wishes_per_featured_five_star: number | null = null;
  minimum_wishes_per_five_star: number = 0;
  maximum_wishes_per_five_star: number = 0;
  current_wishes_since_last_five_star: number = 0;
  game_guarantee_threshold: number = 0;
  recorded_five_star_obtains: InsightWishObtain[] = [];
}

export class InsightBannerObtain {
  name: string = '';
  recorded_obtain_count: number = 0;
}

export class InsightBanner {
  from: string = '';
  to: string = '';
  featured_five_stars: InsightBannerObtain[] = [];
}

export class InsightWishStatistics {
  origin: string = 'Snap Hutao local wish statistics';
  scope_note: string = 'Use observed rarity and pity only. Partial imports and absent banner metadata limit conclusions.';
  pools: InsightWishPool[] = [];
  recent_banner_featured_characters_and_weapons: InsightBanner[] = [];
}

/** 序列摘要（对齐 Windows CreateAnonymousJson 的 summary 块） */
export class InsightSeriesSummary {
  recordedPeriodCount: number = 0;
  latest: number | null = null;
  minimum: number | null = null;
  maximum: number | null = null;
  average: number | null = null;
  latestChangeFromPrevious: number | null = null;
  total: number = 0;

  constructor(points: InsightPoint[], isTimeSeries: boolean) {
    this.recordedPeriodCount = points.length;
    if (points.length === 0) { return; }
    for (const point of points) {
      this.total += point.value;
      if (this.minimum === null || point.value < this.minimum) { this.minimum = point.value; }
      if (this.maximum === null || point.value > this.maximum) { this.maximum = point.value; }
    }
    this.average = Math.round(this.total / points.length * 100) / 100;
    if (isTimeSeries) {
      this.latest = points[points.length - 1].value;
      if (points.length > 1) {
        this.latestChangeFromPrevious = this.latest - points[points.length - 2].value;
      }
    }
  }
}
