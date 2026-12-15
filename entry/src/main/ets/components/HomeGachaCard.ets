import { HomePoolSummary, GachaArchiveStatPage } from '../service/GachaHomeStatService';
import { GachaType } from '../model/GachaType';
import { GachaPoolRules } from '../model/GachaPoolRules';
import { gachaPoolLabel } from '../common/GachaPoolLabel';
import { HomeArchiveSwiper } from './HomeArchiveSwiper';
import { SimpleDataSource } from './SimpleDataSource';
import { PressCard } from './PressCard';
import { NavIcon } from './NavIcon';
import { Motion } from '../common/Motion';

const DASHBOARD_POOLS: number[] = [GachaType.AVATAR_EVENT, GachaType.WEAPON_EVENT, GachaType.PERMANENT];

/** 保底条槽位（单参数按引用传递，避免多参 Builder 不刷新——官方规则） */
class PityBarSlot {
  summary: HomePoolSummary = new HomePoolSummary();
  isFive: boolean = true;
}

@Component
export struct HomeGachaCard {
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  @StorageProp('helpLocaleVersion') @Watch('refreshLabels') localeVersion: number = 0;
  @StorageProp('appForeground') @Watch('observePage') foreground: boolean = true;
  @Prop @Watch('observePage') active: boolean = true;
  @Prop fillHeight: boolean = false;
  @Prop @Watch('replacePages') uid: string = '';
  @Prop pools: HomePoolSummary[] = [];
  @Prop loaded: boolean = false;
  @Prop @Watch('replacePages') pages: GachaArchiveStatPage[] = [];
  @State pageIndex: number = 0;
  private viewedUid: string = '';
  private preferredUid: string = '';
  onTap: (uid: string) => void = () => {};

  loadPage: (page: GachaArchiveStatPage, wanted: () => boolean) => Promise<GachaArchiveStatPage | undefined> =
    async (): Promise<GachaArchiveStatPage | undefined> => undefined;
  private readonly slides: HomeArchiveSwiper = new HomeArchiveSwiper();
  private readonly pageSource: SimpleDataSource<GachaArchiveStatPage> = new SimpleDataSource<GachaArchiveStatPage>([]);
  private attached: boolean = false;
  private onscreen: boolean = false;
  private request: number = 0;
  @State private pagerRevision: number = 0;

  aboutToAppear(): void {
    this.attached = true;
    this.replacePages();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.onscreen = false;
    this.request++;
    this.pageSource.notifyDataReload([]);
  }

  private replacePages(): void {
    if (!this.attached) { return; }
    this.pagerRevision++;
    this.onPagesChanged();
    this.pageSource.notifyDataReload(this.pages.slice());
    this.observePage();
  }

  private refreshLabels(): void {
    if (this.attached) { this.pageSource.notifyDataReload(this.pageSource.getItems()); }
  }

  private markVisible(shown: boolean): void {
    if (this.onscreen === shown) { return; }
    this.onscreen = shown;
    this.observePage();
  }

  private canRead(): boolean {
    return this.attached && this.active && this.foreground && this.onscreen;
  }

  private observePage(): void {
    const request: number = ++this.request;
    const index: number = this.pageIndex;
    if (!this.canRead() || index < 0 || index >= this.pageSource.totalCount()) { return; }
    const page: GachaArchiveStatPage = this.pageSource.getData(index);
    if (page.ready) { return; }
    const current = (): boolean => this.canRead() && this.request === request && this.pageIndex === index &&
      this.pageSource.getData(index) === page;
    this.loadPage(page, current).then((result: GachaArchiveStatPage | undefined): void => {
      if (!current() || result === undefined || result.revision !== page.revision ||
        result.archiveId !== page.archiveId || result.uid !== page.uid) { return; }
      this.pageSource.replaceAt(index, result);
    });
  }

  private changePage(revision: number): (index: number) => void {
    return (index: number): void => {
      if (!this.canRead() || revision !== this.pagerRevision || !Number.isInteger(index) ||
        index < 0 || index >= this.pages.length || index === this.pageIndex) { return; }
      this.pageIndex = index;
      this.viewedUid = this.pages[index].uid;
      this.observePage();
    };
  }

  onPagesChanged(): void {
    const previous: number = this.preferredUid === this.uid
      ? this.pages.findIndex((page: GachaArchiveStatPage): boolean => page.uid === this.viewedUid) : -1;
    const preferred: number = this.pages.findIndex((page: GachaArchiveStatPage): boolean => page.uid === this.uid);
    this.preferredUid = this.uid;
    this.pageIndex = previous >= 0 ? previous : Math.max(0, preferred);
    this.viewedUid = this.pages[this.pageIndex]?.uid ?? '';
  }

  private visibleUid(): string {
    return this.pages[this.pageIndex]?.uid ?? this.uid;
  }

  private static archivePageKey(page: GachaArchiveStatPage): string {
    const counts: string[] = page.pools.map((row: HomePoolSummary): string =>
      `${row.gachaType}:${row.sinceLastFive}:${row.sinceLastFour}`);
    return `${page.revision}:${page.archiveId}:${page.uid}:${page.ready}:${page.failed}:${counts.join('|')}`;
  }

  build() {
    PressCard({ fillHeight: this.fillHeight, radius: 8, onTap: (): void => { this.onTap(this.visibleUid()); } }) {
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          NavIcon({ name: 'GachaLog', iconSize: 20 })
          Text($r('app.string.ui_home_pity_title')).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).maxLines(1).layoutWeight(1)
          Text(this.visibleUid()).fontSize(12)
            .fontColor($r('app.color.text_primary')).maxLines(1)
        }.width('100%').height(44).padding({ left: 7, right: 7 })
        .border({ width: 1, radius: 5, color: $r('app.color.card_stroke') })

        if (this.pages.length > 1) {
          Swiper(this.slides.controller) {
            LazyForEach(this.pageSource, (page: GachaArchiveStatPage) => {
              HomeWishSlide({ pools: page.pools, ready: page.ready, failed: page.failed, inset: 12,
                localeVersion: this.localeVersion })
            }, (page: GachaArchiveStatPage): string => `${HomeGachaCard.archivePageKey(page)}_${this.localeVersion}`)
          }.width('100%').layoutWeight(1).index(this.pageIndex).loop(false).cachedCount(1)
          .indicator(new DotIndicator().itemWidth(5).itemHeight(5).selectedItemWidth(7).selectedItemHeight(7).maxDisplayCount(7)
            .color($r('app.color.text_hint')).selectedColor($r('app.color.text_secondary')).bottom(0))
          .duration(this.reduceMotion ? 0 : 240)
          .curve(Motion.springFast())
          .effectMode(this.reduceMotion ? EdgeEffect.None : EdgeEffect.Spring)
          .onAnimationStart((from: number, target: number): void => {
            if (this.canRead() && !this.reduceMotion) { this.slides.preload(from, target, this.pageIndex, this.pageSource.totalCount()); }
          })
          .onChange(this.changePage(this.pagerRevision))
        } else if (!this.loaded) {
          Column() { LoadingProgress().width(24).height(24).color($r('app.color.app_primary')) }
            .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.uid.length > 0) {
          HomeWishSlide({ pools: this.pools, ready: true, failed: false, inset: 0, localeVersion: this.localeVersion })
            .width('100%').layoutWeight(1)
        } else {
          Column({ space: 4 }) {
            NavIcon({ name: 'GachaLog', iconSize: 40 })
            Text($r('app.string.ui_section_wish')).fontSize(13).fontColor($r('app.color.text_secondary'))
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        }
      }.width('100%').height(this.fillHeight ? '100%' : 196).padding(10)
        .onVisibleAreaChange([0], (shown: boolean): void => this.markVisible(shown))
    }
  }
}

/** Reuse the progress bars while keeping navigation and data ownership on the card. */
@Reusable
@Component
struct HomeWishSlide {
  @Prop pools: HomePoolSummary[] = [];
  @Prop ready: boolean = false;
  @Prop failed: boolean = false;
  @Prop inset: number = 0;
  @Prop localeVersion: number = 0;

  aboutToReuse(params: Record<string, ESObject>): void {
    this.pools = params['pools'] as HomePoolSummary[];
    this.ready = params['ready'] as boolean;
    this.failed = params['failed'] as boolean;
    this.inset = params['inset'] as number;
    this.localeVersion = params['localeVersion'] as number;
  }

  /** GachaStatisticsSlim 固定展示角色、武器和常驻三池；已有归档的空池从零计数。 */
  private static dashboardPools(rows: HomePoolSummary[]): HomePoolSummary[] {
    return DASHBOARD_POOLS.map((type: number): HomePoolSummary => {
      const row: HomePoolSummary | undefined = rows.find((item: HomePoolSummary): boolean => item.gachaType === type);
      if (row !== undefined) { return row; }
      const empty: HomePoolSummary = new HomePoolSummary();
      empty.gachaType = type;
      return empty;
    });
  }

  private static pitySlot(summary: HomePoolSummary, isFive: boolean): PityBarSlot {
    const slot: PityBarSlot = new PityBarSlot();
    slot.summary = summary;
    slot.isFive = isFive;
    return slot;
  }

  private pityCount(slot: PityBarSlot): number {
    return slot.isFive ? slot.summary.sinceLastFive : slot.summary.sinceLastFour;
  }

  private pityThreshold(slot: PityBarSlot): number {
    return slot.isFive ? GachaPoolRules.fiveStarThreshold(slot.summary.gachaType)
      : GachaPoolRules.fourStarThreshold(slot.summary.gachaType);
  }

  private pityTint(slot: PityBarSlot): Resource {
    return slot.isFive ? $r('app.color.five_star') : $r('app.color.four_star');
  }

  private pityText(slot: PityBarSlot): Resource {
    return slot.isFive ? $r('app.color.five_star_text') : $r('app.color.four_star_text');
  }

  @Builder
  pityBar(slot: PityBarSlot) {
    // 渲染期经私有方法现算抽数/阈值/色值：summary 按引用传入，数据变化随父级重建刷新
    // （@Builder 体内禁止声明变量，见 ArkUI build 规则）
    Stack() {
      Progress({ value: Math.min(this.pityCount(slot), this.pityThreshold(slot)),
        total: this.pityThreshold(slot), type: ProgressType.Linear })
        .width('100%').height(32).style({ strokeWidth: 32, strokeRadius: 4 })
        .color(this.pityTint(slot)).backgroundColor(Color.Transparent).opacity(0.23)
      Row({ space: 2 }) {
        Text(slot.isFive ? $r('app.string.ui_home_pity_five') : $r('app.string.ui_home_pity_four'))
          .fontSize(11).fontColor(this.pityText(slot)).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(`${this.pityCount(slot)}`).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(this.pityText(slot)).maxLines(1)
      }.width('100%').padding({ left: 5, right: 5 })
    }.width('100%').height(32).border({ width: 1, color: $r('app.color.card_stroke'), radius: 4 })
    .clip(true).accessibilityGroup(true)
  }

  @Builder
  poolPanel(summary: HomePoolSummary) {
    Column({ space: 4 }) {
      Text(gachaPoolLabel(summary.gachaType)).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center).width('100%')
      this.pityBar(HomeWishSlide.pitySlot(summary, true))
      this.pityBar(HomeWishSlide.pitySlot(summary, false))
    }.layoutWeight(1).height('100%').padding(4).justifyContent(FlexAlign.End)
    .border({ width: 1, radius: 5, color: $r('app.color.card_stroke') })
  }

  @Builder
  poolRow() {
    Row({ space: 6 }) {
      ForEach(HomeWishSlide.dashboardPools(this.pools), (summary: HomePoolSummary) => {
        this.poolPanel(summary)
      }, (summary: HomePoolSummary): string =>
        `${summary.gachaType}_${summary.sinceLastFive}_${summary.sinceLastFour}_${this.localeVersion}`)
    }.width('100%').height('100%')
  }

  build() {
    Column() {
      if (this.ready) {
        this.poolRow()
      } else if (this.failed) {
        Text($r('app.string.common_error')).fontSize(13).fontColor($r('app.color.text_secondary'))
      } else {
        LoadingProgress().width(24).height(24).color($r('app.color.app_primary'))
          .accessibilityText($r('app.string.common_loading'))
      }
    }.padding({ bottom: this.inset }).width('100%').height('100%').justifyContent(FlexAlign.Center)
  }
}
