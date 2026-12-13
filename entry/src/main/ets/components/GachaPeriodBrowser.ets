import { LengthMetrics } from '@kit.ArkUI';
import { fileUri } from '@kit.CoreFileKit';
import { CardSurfaceModifier } from '../common/UiSurface';
import { GachaItemCount } from '../model/GachaStatistics';
import { HistoryUpItem, HistoryWishView } from '../service/GachaHistoryService';
import { CachedImageService } from '../service/CachedImageService';
import { WishHistoryService } from '../service/WishHistoryService';
import { SimpleDataSource } from './SimpleDataSource';
import { MetaIcon } from './MetaIcon';

/** 按原始池号选择期次，单独展示当期 UP 和实际获得的物品。 */
@Component
export struct GachaPeriodBrowser {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('isDarkMode') isDark: boolean = false;
  @Link @Watch('syncPeriods') periods: HistoryWishView[];
  @Link selectedKey: string;
  @Prop wide: boolean = false;
  @Prop loadBanner: boolean = true;
  @State private current: HistoryWishView | undefined = undefined;
  @State private banner: string = '';
  private source: SimpleDataSource<HistoryWishView> = new SimpleDataSource<HistoryWishView>([]);
  private active: boolean = false;
  private bannerSequence: number = 0;
  private dataVersion: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.syncPeriods();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.bannerSequence++;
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

  private async show(period: HistoryWishView | undefined, load: boolean): Promise<void> {
    if (!this.active) { return; }
    const sequence: number = ++this.bannerSequence;
    const sameBanner: boolean = this.current?.banner === period?.banner && this.banner.length > 0;
    this.current = period;
    this.selectedKey = period === undefined ? '' : GachaPeriodBrowser.key(period);
    if (sameBanner) { return; }
    this.banner = '';
    if (!load || period === undefined || period.banner.length === 0) { return; }
    try {
      const path: string = await CachedImageService.fetchToCache(period.banner);
      if (this.active && sequence === this.bannerSequence && path.length > 0) {
        this.banner = fileUri.getUriFromPath(path);
      }
    } catch (_) {
      // 横幅不可用时保留本地统计。
    }
  }

  private rankItems(rank: number): GachaItemCount[] {
    return this.current?.obtained.filter((item: GachaItemCount): boolean => item.rankType === rank) ?? [];
  }

  private rankTotal(rank: number): number {
    return this.rankItems(rank).reduce((total: number, item: GachaItemCount): number => total + item.count, 0);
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
  periodRow(period: HistoryWishView) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(`${period.version} · ${period.name}`).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(`${period.totalCount} 抽`).fontSize(12).fontColor($r('app.color.app_primary_text'))
        }.width('100%')
        Text(WishHistoryService.poolTypeText(period.type)).fontSize(12).fontColor($r('app.color.text_secondary'))
        Text(GachaPeriodBrowser.dates(period)).fontSize(11).fontColor($r('app.color.text_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    .width(this.wide ? '100%' : 236).height(84).padding({ left: 10, right: 10 })
    .borderRadius(8)
    .backgroundColor(this.selectedKey === GachaPeriodBrowser.key(period) ? $r('app.color.app_primary_bg') : Color.Transparent)
    .border({ width: 1, color: this.selectedKey === GachaPeriodBrowser.key(period) ?
      $r('app.color.app_primary') : $r('app.color.card_stroke') })
    .accessibilitySelected(this.selectedKey === GachaPeriodBrowser.key(period))
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => { this.show(period, true); })
  }

  @Builder
  periodList() {
    List({ space: 6, initialIndex: this.firstVisible() }) {
      LazyForEach(this.source, (period: HistoryWishView) => {
        ListItem() { this.periodRow(period) }
      }, (period: HistoryWishView): string => `${GachaPeriodBrowser.key(period)}:${this.dataVersion}`)
    }
    .listDirection(this.wide ? Axis.Vertical : Axis.Horizontal)
    .width(this.wide ? 288 : '100%').height(this.wide ? Math.min(444, this.periods.length * 90) : 92)
    .cachedCount(2).scrollBar(BarState.Auto)
    .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
  }

  @Builder
  featured() {
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      ForEach((this.current?.orangeUps ?? []).concat(this.current?.purpleUps ?? []), (item: HistoryUpItem) => {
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
        Text(`${this.rankTotal(rank)} 抽`).fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(6) } }) {
        ForEach(this.rankItems(rank), (item: GachaItemCount) => {
          Row({ space: 5 }) {
            if (item.icon.length > 0) {
              MetaIcon({ category: item.itemType === '角色' ? 'AvatarIcon' : 'EquipIcon', name: item.icon, iconSize: 32 })
            }
            Text(item.name).fontSize(12).fontColor($r('app.color.text_primary')).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: 100 })
            Text(`×${item.count}`).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
          }.constraintSize({ minHeight: 36 }).accessibilityGroup(true).accessibilityText(`${item.name} ${item.count}`)
        }, (item: GachaItemCount): string => `${item.itemType}:${item.itemId}:${item.name}:${item.icon}:${item.count}`)
      }.width('100%')
    }
  }

  @Builder
  details() {
    if (this.current !== undefined) {
      Column({ space: 10 }) {
        if (this.banner.length > 0) {
          Stack() {
            Image(this.banner).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
              .copyOption(CopyOptions.LocalDevice)
            if (this.isDark) {
              Column().width('100%').height('100%').backgroundColor($r('app.color.wallpaper_mask'))
                .hitTestBehavior(HitTestMode.None)
            }
          }.width('100%').aspectRatio(1080 / 533).constraintSize({ maxHeight: 260 }).borderRadius(8).clip(true)
        }
        Text(`${this.current.version} · ${this.current.name} · ${this.current.totalCount} 抽`)
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        if (this.current.orangeUps.length + this.current.purpleUps.length > 0) {
          Text('当期 UP').fontSize(12).fontColor($r('app.color.text_secondary'))
          this.featured()
        }
        if (this.current.totalCount === 0) {
          Text('本期暂无祈愿记录').fontSize(12).fontColor($r('app.color.text_secondary'))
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
