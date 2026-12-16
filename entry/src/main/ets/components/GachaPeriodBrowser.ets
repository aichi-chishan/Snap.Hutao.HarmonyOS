import { LengthMetrics } from '@kit.ArkUI';
import { gachaRecordPoolLabel } from '../common/GachaPoolLabel';
import { CardSurfaceModifier, UiSurface } from '../common/UiSurface';
import { GachaItemCount } from '../model/GachaStatistics';
import { HistoryUpItem, HistoryWishView } from '../service/GachaHistoryService';
import { WikiMetaService } from '../service/WikiMetaService';
import { WikiLabel } from './WikiDisplay';
import { WishBannerImage } from './WishBannerImage';
import { WishHistoryService } from '../service/WishHistoryService';
import { SimpleDataSource } from './SimpleDataSource';
import { MetaIcon } from './MetaIcon';

/** Build detail groups at selection time, independent of how often ArkUI redraws their totals. */
class PeriodBreakdown {
  readonly rows: GachaItemCount[][] = [[], [], []];
  readonly totals: number[] = [0, 0, 0];
  readonly featured: HistoryUpItem[];

  constructor(period?: HistoryWishView) {
    this.featured = (period?.orangeUps ?? []).concat(period?.purpleUps ?? []);
    for (const item of period?.obtained ?? []) {
      const index: number = item.rankType - 3;
      if (!Number.isInteger(index) || index < 0 || index >= this.rows.length) { continue; }
      this.rows[index].push(item);
      this.totals[index] += item.count;
    }
  }
}

/** 按原始池号选择期次，单独展示当期 UP 和实际获得的物品。 */
@Component
export struct GachaPeriodBrowser {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Link @Watch('syncPeriods') periods: HistoryWishView[];
  @Link selectedKey: string;
  @Prop wide: boolean = false;
  @Prop loadBanner: boolean = true;
  @State private current: HistoryWishView | undefined = undefined;
  @State private cacheOnly: boolean = false;
  @State private breakdown: PeriodBreakdown = new PeriodBreakdown();
  private source: SimpleDataSource<HistoryWishView> = new SimpleDataSource<HistoryWishView>([]);
  private active: boolean = false;
  private dataVersion: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.syncPeriods();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.dataVersion++;
    this.source.notifyDataReload([]);
    this.current = undefined;
    this.breakdown = new PeriodBreakdown();
  }

  private static key(period: HistoryWishView): string {
    return `${period.type}:${period.from}:${period.to}`;
  }

  private static dates(period: HistoryWishView): string {
    return `${WishHistoryService.dateText(period.from)} – ${WishHistoryService.dateText(period.to)}`;
  }

  private syncPeriods(): void {
    if (!this.active) { return; }
    const periods: HistoryWishView[] = this.periods;
    const key: string = this.selectedKey;
    const selected: HistoryWishView | undefined =
      periods.find((period: HistoryWishView): boolean => GachaPeriodBrowser.key(period) === key) ?? periods[0];
    this.dataVersion++;
    this.source.notifyDataReload(periods);
    this.show(selected, this.loadBanner);
  }

  private firstVisible(): number {
    const key: string = this.selectedKey;
    return Math.max(0, this.periods.findIndex((period: HistoryWishView): boolean => GachaPeriodBrowser.key(period) === key));
  }

  private show(period: HistoryWishView | undefined, load: boolean): void {
    if (!this.active) { return; }
    this.cacheOnly = !load;
    if (this.current !== period) { this.breakdown = new PeriodBreakdown(period); }
    this.current = period;
    this.selectedKey = period === undefined ? '' : GachaPeriodBrowser.key(period);
  }

  private chooseAt(period: HistoryWishView, version: number): () => void {
    return (): void => {
      if (this.active && version === this.dataVersion) { this.show(period, true); }
    };
  }

  private rankItems(rank: number): GachaItemCount[] { return this.breakdown.rows[rank - 3] ?? []; }
  private rankTotal(rank: number): number { return this.breakdown.totals[rank - 3] ?? 0; }

  private visibleUps(period: HistoryWishView): HistoryUpItem[] {
    const orange: HistoryUpItem[] = period.orangeUps;
    const purple: HistoryUpItem[] = period.purpleUps;
    const capacity: number = this.wide ? 7 : 6;
    if (orange.length + purple.length <= capacity) { return orange.concat(purple); }
    const slots: number = capacity - 1;
    const first: number = Math.min(orange.length, Math.max(Math.ceil(slots / 2), slots - purple.length));
    return orange.slice(0, first).concat(purple.slice(0, slots - first));
  }

  private hiddenUps(period: HistoryWishView): number {
    const total: number = period.orangeUps.length + period.purpleUps.length;
    const capacity: number = this.wide ? 7 : 6;
    return total > capacity ? total - capacity + 1 : 0;
  }

  private rankLabel(rank: number): Resource {
    if (rank === 5) { return $r('app.string.ui_model_intrinsic_item_quality_orange'); }
    if (rank === 4) { return $r('app.string.ui_model_intrinsic_item_quality_purple'); }
    return $r('app.string.ui_model_intrinsic_item_quality_blue');
  }

  private rankColor(rank: number): Resource {
    if (rank === 5) { return $r('app.color.five_star'); }
    if (rank === 4) { return $r('app.color.four_star'); }
    return $r('app.color.three_star');
  }

  @Builder
  preview(item: HistoryUpItem) {
    Column({ space: 2 }) {
      if (item.icon) {
        MetaIcon({ category: item.category, name: item.icon, iconSize: 28, previewOnly: true, passive: true })
          .opacity(item.count > 0 ? 1 : 0.55)
      } else {
        Text(item.name.slice(0, 1)).fontSize(12).fontColor($r('app.color.text_primary'))
          .width(28).height(28).textAlign(TextAlign.Center)
      }
      Text(String(item.count)).fontSize(12).maxLines(1).minFontSize(9).maxFontSize(12)
        .fontWeight(item.count > 0 ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(item.count === 0 ? $r('app.color.text_secondary') :
          item.rank === 5 ? $r('app.color.five_star_text') : $r('app.color.four_star_text'))
        .textAlign(TextAlign.Center).width('100%')
      Row().height(2).width(24).borderRadius(1).backgroundColor(this.rankColor(item.rank))
    }.width(30).accessibilityGroup(true)
      .accessibilityText($r('app.string.gacha_period_featured_item', item.name, item.rank, item.count))
  }

  @Builder
  previewRow(period: HistoryWishView) {
    Row({ space: 5 }) {
      ForEach(this.visibleUps(period), (item: HistoryUpItem) => {
        this.preview(item)
      }, (item: HistoryUpItem): string => `${item.itemId}:${item.rank}:${item.name}:${item.icon}:${item.count}`)
      if (this.hiddenUps(period) > 0) {
        Text('+' + this.hiddenUps(period)).fontSize(12).fontColor($r('app.color.text_secondary'))
          .width(30).maxLines(1).textAlign(TextAlign.Center)
          .accessibilityText($r('app.string.gacha_period_featured_overflow', this.hiddenUps(period)))
      }
    }.width('100%').alignItems(VerticalAlign.Center).hitTestBehavior(HitTestMode.None)
  }

  @Builder
  periodRow(period: HistoryWishView) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(`${period.version} · ${period.name}`).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text($r('app.string.gacha_period_pulls', period.totalCount)).fontSize(12).fontColor($r('app.color.app_primary_text'))
        }.width('100%')
        Text(gachaRecordPoolLabel(period.type))
          .fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (period.orangeUps.length + period.purpleUps.length > 0) { this.previewRow(period) }
        Text(GachaPeriodBrowser.dates(period)).fontSize(11).fontColor($r('app.color.text_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    .width(this.wide ? '100%' : 236).height(136).padding({ left: 10, right: 10 })
    .borderRadius(8)
    .backgroundColor(this.selectedKey === GachaPeriodBrowser.key(period) ? $r('app.color.app_primary_bg') : Color.Transparent)
    .border({ width: 1, color: this.selectedKey === GachaPeriodBrowser.key(period) ?
      $r('app.color.app_primary') : $r('app.color.card_stroke') })
    .accessibilitySelected(this.selectedKey === GachaPeriodBrowser.key(period))
    .hoverEffect(HoverEffect.Highlight)
    .onClick(this.chooseAt(period, this.dataVersion))
  }

  @Builder
  periodList() {
    List({ space: 6, initialIndex: this.firstVisible() }) {
      LazyForEach(this.source, (period: HistoryWishView) => {
        ListItem() { this.periodRow(period) }
      }, (period: HistoryWishView): string => `${GachaPeriodBrowser.key(period)}:${this.dataVersion}`)
    }
    .listDirection(this.wide ? Axis.Vertical : Axis.Horizontal)
    .width(this.wide ? 288 : '100%').height(this.wide ? Math.min(562, this.periods.length * 142) : 140)
    .cachedCount(2).scrollBar(BarState.Auto)
    .fadingEdge(true, UiSurface.scrollEdge(!this.wide, this.surfaceMode, this.surfaceLevel))
    .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
  }

  @Builder
  featured() {
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      ForEach(this.breakdown.featured, (item: HistoryUpItem) => {
        Column({ space: 3 }) {
          if (item.icon.length > 0) {
            MetaIcon({ category: item.category, name: item.icon, iconSize: 36 })
              .opacity(item.count > 0 ? 1 : 0.45)
          }
          Text(item.name).fontSize(11).fontColor($r('app.color.text_primary')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`×${item.count}`).fontSize(12).fontColor($r('app.color.text_secondary'))
        }.width(68).accessibilityGroup(true).accessibilityText(`${item.name} ${item.count}`)
      }, (item: HistoryUpItem): string => `${item.itemId}:${item.name}:${item.icon}:${item.count}`)
    }.width('100%')
  }

  @Builder
  obtainedGroup(rank: number) {
    if (this.rankTotal(rank) > 0) {
      Row({ space: 6 }) {
        Column().width(3).height(14).borderRadius(2).backgroundColor(this.rankColor(rank))
        Text(this.rankLabel(rank)).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text($r('app.string.gacha_period_pulls', this.rankTotal(rank))).fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(6) } }) {
        ForEach(this.rankItems(rank), (item: GachaItemCount) => {
          Row({ space: 5 }) {
            if (item.icon.length > 0) {
              MetaIcon({ category: item.itemType === '角色' ? 'AvatarIcon' : 'EquipIcon', name: item.icon,
                iconSize: 32, previewOnly: true }).accessibilityLevel('no-hide-descendants')
            }
            Column({ space: 3 }) {
              Text(item.name).fontSize(12).fontColor($r('app.color.text_primary')).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).accessibilityText(item.name)
              if (item.elementId > 0 || item.weaponType > 0) {
                Row({ space: 3 }) {
                  if (item.elementId > 0) {
                    MetaIcon({ category: 'IconElement', name: WikiMetaService.elementIconById(item.elementId),
                      iconSize: 16, previewOnly: true, passive: true }).accessibilityLevel('no-hide-descendants')
                  }
                  Text(WikiLabel.display(item.elementId > 0 ? WikiMetaService.elementNameById(item.elementId) :
                    WikiMetaService.weaponTypeName(item.weaponType)))
                    .fontSize(11).fontColor($r('app.color.text_secondary')).flexShrink(1)
                }.padding({ left: 5, right: 5, top: 2, bottom: 2 })
                  .borderRadius(6).backgroundColor($r('app.color.card_inner_tint'))
              }
            }.alignItems(HorizontalAlign.Start).constraintSize({ maxWidth: 100 }).flexShrink(1)
            Text(`×${item.count}`).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
              .accessibilityText($r('app.string.wish_collection_obtained', item.count))
          }.constraintSize({ minHeight: 36, maxWidth: '100%' }).accessibilityGroup(true)
        }, (item: GachaItemCount): string =>
          `${item.itemType}:${item.itemId}:${item.rankType}:${item.name}:${item.icon}:${item.count}:${item.elementId}:${item.weaponType}`)
      }.width('100%')
    }
  }

  @Builder
  details() {
    if (this.current !== undefined) {
      Column({ space: 10 }) {
        if (this.current.banner.length > 0) {
          WishBannerImage({ url: this.current.banner, cacheOnly: this.cacheOnly })
        }
        Text() {
          Span(`${this.current.version} · ${this.current.name} · `)
          Span($r('app.string.gacha_period_pulls', this.current.totalCount))
        }
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        if (this.current.orangeUps.length + this.current.purpleUps.length > 0) {
          Text($r('app.string.gacha_period_featured')).fontSize(12).fontColor($r('app.color.text_secondary'))
          this.featured()
        }
        if (this.current.totalCount === 0) {
          Text($r('app.string.gacha_period_no_records')).fontSize(12).fontColor($r('app.color.text_secondary'))
        } else {
          Divider().color($r('app.color.divider'))
          this.obtainedGroup(5)
          this.obtainedGroup(4)
          this.obtainedGroup(3)
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(12).borderRadius(12)
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .border({ width: 1, color: $r('app.color.card_stroke') })
    }
  }

  build() {
    Column({ space: 10 }) {
      if (this.wide) {
        Row({ space: 12 }) {
          this.periodList()
          Column() { this.details() }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.periodList()
        this.details()
      }
    }.width('100%')
  }
}
