import { common } from '@kit.AbilityKit';
import { gachaPoolLabel } from '../common/GachaPoolLabel';
import { AppButtonModifier, CardSurfaceModifier } from '../common/UiSurface';
import { InsightDirection, InsightPoint, InsightSeries, InsightSource } from '../model/AccountInsights';

export function insightSourceName(source: InsightSource): Resource {
  switch (source) {
    case InsightSource.Abyss: return $r('app.string.ui_nav_abyss');
    case InsightSource.Theater: return $r('app.string.ui_nav_theater');
    case InsightSource.Challenge: return $r('app.string.ui_nav_challenge');
    case InsightSource.Ode: return $r('app.string.ui_gacha_log_switch_to_beyond_gacha_mode_header');
    default: return $r('app.string.tab_gacha');
  }
}

/** 时间轴按记录先后等距排列。画布仅作视觉辅助，展开明细可逐条读取原始数值。 */
@Component
export struct AccountInsightsChart {
  @Prop @Watch('draw') series: InsightSeries = new InsightSeries(InsightSource.Wish, '', '', [], InsightDirection.Neutral);
  @StorageProp('isDarkMode') @Watch('draw') isDarkMode: boolean = false;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @State private detailsOpen: boolean = false;
  private readonly plot: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;

  private metricLabel(): Resource {
    switch (this.series.title) {
      case InsightSource.Abyss: return $r('app.string.insights_stars');
      case InsightSource.Theater: return $r('app.string.insights_medals');
      case InsightSource.Challenge:
        return $r('app.string.insights_seconds', (this.series.difficulty ?? 0) > 0 ? String(this.series.difficulty) : '—');
      default:
        if (this.series.isTimeSeries) { return $r('app.string.insights_monthly'); }
        return this.series.points[0]?.poolType !== undefined ? $r('app.string.insights_pools') :
          $r('app.string.insights_featured');
    }
  }

  private pointLabel(point: InsightPoint): ResourceStr {
    if (point.poolType !== undefined) { return gachaPoolLabel(point.poolType); }
    if (point.fallbackSeason !== undefined) { return $r('app.string.insights_season', point.fallbackSeason); }
    if (point.avatarId !== undefined && this.series.points.some((other: InsightPoint): boolean =>
      other.avatarId !== point.avatarId && other.period === point.period)) {
      return `${point.period} · #${point.avatarId}`;
    }
    return point.period;
  }

  private static pointKey(point: InsightPoint, index: number): string {
    const identity: string = point.avatarId !== undefined ? `avatar:${point.avatarId}` :
      point.poolType !== undefined ? `pool:${point.poolType}` : `period:${index}`;
    return `${identity}:${point.period}:${point.value}`;
  }

  private amount(n: number | null): string {
    return n === null ? '—' : String(Math.round(n * 100) / 100);
  }

  private delta(): string {
    const change: number | null = this.series.summary.latestChangeFromPrevious;
    return (change !== null && change > 0 ? '+' : '') + this.amount(change);
  }

  private axisMax(): number {
    return Math.max(1, this.series.summary.maximum ?? 0);
  }

  private barWidth(point: InsightPoint): string {
    return String((point.value / this.axisMax()) * 100) + '%';
  }

  /** Canvas 初始化及自身尺寸变化都会触发 onReady。单点居中，零值落在基线上。 */
  private draw(): void {
    if (!this.ready || !this.series.isTimeSeries) { return; }
    const ctx: CanvasRenderingContext2D = this.plot;
    const w: number = ctx.width;
    const h: number = ctx.height;
    const inset: number = 7;
    ctx.clearRect(0, 0, w, h);
    const points: InsightPoint[] = this.series.points;
    if (points.length === 0 || w <= inset * 2 || h <= inset * 2) { return; }
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (!host) { return; }
    const accent: number = host.resourceManager.getColorSync($r('app.color.app_primary').id);
    ctx.strokeStyle = host.resourceManager.getColorSync($r('app.color.divider').id);
    ctx.lineWidth = 1;
    ctx.beginPath();
    for (let row: number = 0; row <= 2; row++) {
      const y: number = inset + row * (h - inset * 2) / 2;
      ctx.moveTo(inset, y);
      ctx.lineTo(w - inset, y);
    }
    ctx.stroke();

    const top: number = this.axisMax();
    const step: number = points.length > 1 ? (w - inset * 2) / (points.length - 1) : 0;
    const start: number = points.length > 1 ? inset : w / 2;
    const ordinate: (n: number) => number = (n: number): number => h - inset - (n / top) * (h - inset * 2);
    ctx.strokeStyle = accent;
    ctx.fillStyle = accent;
    ctx.lineWidth = 2;
    if (points.length > 1) {
      ctx.beginPath();
      ctx.moveTo(start, ordinate(points[0].value));
      for (let i: number = 1; i < points.length; i++) {
        ctx.lineTo(start + i * step, ordinate(points[i].value));
      }
      ctx.stroke();
    }
    for (let i: number = 0; i < points.length; i++) {
      ctx.beginPath();
      ctx.arc(start + i * step, ordinate(points[i].value), i === points.length - 1 ? 4.5 : 3, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  @Builder
  values() {
    ForEach(this.series.points, (point: InsightPoint) => {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(this.pointLabel(point)).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
          Text(this.amount(point.value)).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
        }.width('100%')
        if (!this.series.isTimeSeries) {
          Row() {
            if (point.value > 0) {
              Column().width(this.barWidth(point)).height(6).borderRadius(3).backgroundColor($r('app.color.app_primary'))
            }
          }.height(6).width('100%').borderRadius(3).backgroundColor($r('app.color.app_primary_bg'))
            .accessibilityLevel('no')
        }
      }.width('100%').accessibilityGroup(true)
    }, (point: InsightPoint, index: number): string => AccountInsightsChart.pointKey(point, index))
  }

  @Builder
  trend() {
    Column({ space: 4 }) {
      Text($r('app.string.insights_latest', this.amount(this.series.summary.latest)))
        .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.app_primary_text')).width('100%')
      if (this.series.summary.latestChangeFromPrevious !== null) {
        Text($r('app.string.insights_change', this.delta())).fontSize(13)
          .fontColor($r('app.color.text_primary')).width('100%')
      }
      Text($r('app.string.insights_sample', this.series.summary.recordedPeriodCount, this.amount(this.series.summary.average)))
        .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
    }.width('100%').accessibilityGroup(true)
    Row({ space: 6 }) {
      Column() {
        Text(this.amount(this.axisMax())).fontSize(12).fontColor($r('app.color.text_secondary'))
        Blank()
        Text('0').fontSize(12).fontColor($r('app.color.text_secondary'))
      }.height(108).alignItems(HorizontalAlign.End).accessibilityLevel('no-hide-descendants')
      Canvas(this.plot)
        .layoutWeight(1).height(108).accessibilityLevel('no')
        .onReady((): void => { this.ready = true; this.draw(); })
        .onDisAppear((): void => { this.ready = false; })
    }.width('100%')
    if (this.series.points.length > 1) {
      Row({ space: 4 }) {
        Text(this.pointLabel(this.series.points[0])).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(this.pointLabel(this.series.points[this.series.points.length - 1])).fontSize(12)
          .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.End).layoutWeight(1)
      }.width('100%')
      Button({ type: ButtonType.Normal }) {
        Text(this.detailsOpen ? $r('app.string.insights_collapse') : $r('app.string.insights_expand'))
          .fontSize(13).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
      }
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .constraintSize({ minHeight: 44 }).width('100%').hoverEffect(HoverEffect.Highlight)
        .onClick((): void => { this.detailsOpen = !this.detailsOpen; })
      if (this.detailsOpen) { this.values() }
    } else {
      Text(this.pointLabel(this.series.points[0])).fontSize(13).fontColor($r('app.color.text_secondary'))
        .width('100%').textAlign(TextAlign.Center)
    }
  }

  build() {
    Column({ space: 10 }) {
      Column({ space: 4 }) {
        Text(insightSourceName(this.series.title)).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%')
        Text(this.metricLabel()).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        if (this.series.direction !== InsightDirection.Neutral) {
          Text(this.series.direction === InsightDirection.LowerIsBetter ? $r('app.string.insights_lower') :
            $r('app.string.insights_higher')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }
      }.width('100%').accessibilityGroup(true)
      if (this.series.points.length === 0) {
        Text($r('app.string.common_empty')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.series.isTimeSeries) {
        this.trend()
      } else {
        Text($r('app.string.insights_total', this.series.summary.recordedPeriodCount, this.amount(this.series.summary.total)))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text')).width('100%')
        this.values()
      }
    }
    .width('100%').padding(14).borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }
}
