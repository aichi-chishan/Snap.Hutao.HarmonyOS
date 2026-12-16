/** 首页成就卡：每页对应一个本地档案，翻页浏览，点击打开成就管理。 */
import { DateUtil } from '../common/DateUtil';
import { Logger } from '../common/Logger';
import { Motion } from '../common/Motion';
import { CardSurfaceModifier } from '../common/UiSurface';
import { AchievementArchive } from '../model/AchievementData';
import { AchievementArchiveSummary, AchievementRecentCompletion, AchievementService } from '../service/AchievementService';
import { HomeArchiveSwiper } from './HomeArchiveSwiper';
import { SimpleDataSource } from './SimpleDataSource';
import { NavIcon } from './NavIcon';

@Component
export struct HomeAchievementCard {
  @StorageProp('achievementDataVersion') @Watch('onDataChanged') dataVersion: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('onDataChanged') localeVersion: number = 0;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  @Prop fillHeight: boolean = false;
  onTap: () => void = () => {};

  @State pages: AchievementArchiveSummary[] = [];
  @State pageIndex: number = 0;
  @State loaded: boolean = false;
  @State loadFailed: boolean = false;
  @State private pagerRevision: number = 0;
  private readonly slides: HomeArchiveSwiper = new HomeArchiveSwiper();
  private readonly pageSource: SimpleDataSource<AchievementArchiveSummary> = new SimpleDataSource<AchievementArchiveSummary>([]);
  private attached: boolean = false;
  private loadSequence: number = 0;

  aboutToAppear(): void {
    this.attached = true;
    this.reload();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.loadSequence++;
    this.pagerRevision++;
    this.pageSource.notifyDataReload([]);
    this.pages = [];
    this.loaded = false;
    this.pageIndex = 0;
  }

  onDataChanged(): void {
    if (this.attached) { this.reload(); }
  }

  private static sameArchive(left?: AchievementArchive, right?: AchievementArchive): boolean {
    return left?.id === right?.id && left?.name === right?.name && left?.createdAt === right?.createdAt;
  }

  async reload(): Promise<void> {
    const sequence: number = ++this.loadSequence;
    const isCurrent: () => boolean = (): boolean => this.attached && sequence === this.loadSequence;
    try {
      const pages: AchievementArchiveSummary[] = await AchievementService.getArchiveSummaries(isCurrent);
      if (!isCurrent()) { return; }
      const selectedIndex: number = pages.findIndex((page: AchievementArchiveSummary): boolean => page.archive.isSelected);
      const previous: AchievementArchiveSummary | undefined =
        this.pages.find((page: AchievementArchiveSummary): boolean => page.archive.isSelected);
      // 内容刷新时保留用户翻到的档案，外部改选时跟随新的选中档案。
      let index: number = selectedIndex;
      if (HomeAchievementCard.sameArchive(previous?.archive, pages[selectedIndex]?.archive)) {
        const displayed: AchievementArchive | undefined = this.pages[this.pageIndex]?.archive;
        const retained: number = pages.findIndex((page: AchievementArchiveSummary): boolean =>
          HomeAchievementCard.sameArchive(page.archive, displayed));
        if (retained >= 0) { index = retained; }
      }
      this.pagerRevision++;
      this.pages = pages;
      this.pageIndex = Math.max(0, index);
      this.pageSource.notifyDataReload(pages);
      this.loadFailed = false;
    } catch (error) {
      if (!isCurrent()) { return; }
      this.loadFailed = true;
      Logger.warn('HomeAchievementCard', `读取成就档案失败: ${(error as Error).message}`);
    } finally {
      if (isCurrent()) { this.loaded = true; }
    }
  }

  private selectPage(index: number): void {
    if (this.attached && Number.isInteger(index) && index >= 0 && index < this.pages.length) { this.pageIndex = index; }
  }

  private changePage(revision: number): (index: number) => void {
    return (index: number): void => {
      if (this.pagerRevision === revision) { this.selectPage(index); }
    };
  }

  private openArchive(): void {
    if (this.attached) { this.onTap(); }
  }

  private static pageKey(page: AchievementArchiveSummary): string {
    const recent: string[] = page.recent.map((item: AchievementRecentCompletion): string =>
      `${item.entry.id}:${item.entry.name}:${item.timestamp}`);
    return `${page.archive.id}:${page.archive.createdAt}:${page.archive.name}:${page.stats.done}:${page.stats.total}:` +
      `${page.stats.primogemsEarned}:${page.stats.primogemsTotal}:${recent.join('|')}`;
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        NavIcon({ name: 'Achievement', iconSize: 20 })
        Text($r('app.string.ui_nav_achievement')).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).maxLines(1)
        Text(this.pages[this.pageIndex]?.archive.name ?? '').fontSize(12).fontColor($r('app.color.app_primary_text'))
          .layoutWeight(1).textAlign(TextAlign.End).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').height(40).flexShrink(0).focusable(true).hoverEffect(HoverEffect.Highlight)
        .onClick(() => this.openArchive())

      if (!this.loaded) {
        Row({ space: 8 }) {
          LoadingProgress().width(22).height(22).color($r('app.color.app_primary'))
          Text($r('app.string.common_loading')).fontSize(12).fontColor($r('app.color.text_secondary'))
        }.width('100%').height(this.fillHeight ? undefined : 84)
          .layoutWeight(this.fillHeight ? 1 : 0).justifyContent(FlexAlign.Center)
      } else if (this.pages.length === 0) {
        Text(this.loadFailed ? $r('app.string.common_error') : $r('app.string.ach_add_hint'))
          .fontSize(13).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
          .width('100%').height(this.fillHeight ? undefined : 84).layoutWeight(this.fillHeight ? 1 : 0)
          .focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => {
            if (this.loadFailed) { this.reload(); } else { this.openArchive(); }
          })
      } else {
        Swiper(this.slides.controller) {
          LazyForEach(this.pageSource, (page: AchievementArchiveSummary) => {
            HomeAchievementSlide({ page: page, inset: this.pages.length > 1 ? 20 : 0 })
              .reuseId(`achievement-${page.recent.length}`)
              .focusable(true).hoverEffect(HoverEffect.Highlight)
              .accessibilityDescription($r('app.string.ui_nav_achievement')).onClick(() => this.openArchive())
          }, (page: AchievementArchiveSummary): string =>
            `${HomeAchievementCard.pageKey(page)}:${this.pages.length > 1}:${this.localeVersion}`)
        }
        .index(this.pageIndex).loop(false).cachedCount(1).disableSwipe(this.pages.length === 1)
        .indicator(this.pages.length > 1 ? new DotIndicator().itemWidth(6).itemHeight(6)
          .selectedItemWidth(16).selectedItemHeight(6).maxDisplayCount(7)
          .color($r('app.color.divider')).selectedColor($r('app.color.app_primary')) : false)
        .displayArrow(this.pages.length > 1, true)
        .duration(this.reduceMotion ? 0 : 240).curve(Motion.springFast())
        .effectMode(this.reduceMotion ? EdgeEffect.None : EdgeEffect.Spring)
        .onAnimationStart((from: number, target: number): void => {
          if (this.attached && !this.reduceMotion) { this.slides.preload(from, target, this.pageIndex, this.pageSource.totalCount()); }
        })
        .onChange(this.changePage(this.pagerRevision))
        .width('100%').height(this.fillHeight ? undefined : (this.pages.length > 1 ? 132 : 110))
        .layoutWeight(this.fillHeight ? 1 : 0)
      }
    }.width('100%').height(this.fillHeight ? '100%' : undefined).padding(12).borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }
}

@Reusable
@Component
struct HomeAchievementSlide {
  @Prop page: AchievementArchiveSummary = new AchievementArchiveSummary();
  @Prop inset: number = 0;

  aboutToReuse(params: Record<string, ESObject>): void {
    this.page = params['page'] as AchievementArchiveSummary;
    this.inset = params['inset'] as number;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Progress({ value: this.page.stats.done, total: Math.max(1, this.page.stats.total), type: ProgressType.Ring })
            .width(62).height(62).color($r('app.color.app_primary')).style({ strokeWidth: 5 })
          Column() {
            Text(`${this.page.stats.done}`).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Text(`/ ${this.page.stats.total}`).fontSize(11).fontColor($r('app.color.text_secondary'))
          }
        }
        Column({ space: 5 }) {
          Text(`${this.page.stats.percent()}%`).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.app_primary_text'))
          Progress({ value: this.page.stats.done, total: Math.max(1, this.page.stats.total), type: ProgressType.Linear })
            .width('100%').color($r('app.color.app_primary')).backgroundColor($r('app.color.divider'))
          Text($r('app.string.ach_home_reward', this.page.stats.primogemsEarned, this.page.stats.primogemsTotal))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%')
      Row({ space: 10 }) {
        ForEach(this.page.recent, (item: AchievementRecentCompletion) => {
          Column({ space: 2 }) {
            Text(item.entry.name).fontSize(13).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(item.timestamp > 0 ? DateUtil.formatTimestamp(item.timestamp * 1000).replace(/-/g, '.') : '')
              .fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .visibility(item.timestamp > 0 ? Visibility.Visible : Visibility.None)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        }, (item: AchievementRecentCompletion): string => `${item.entry.id}:${item.entry.name}:${item.timestamp}`)
      }.width('100%').alignItems(VerticalAlign.Top)
        .visibility(this.page.recent.length > 0 ? Visibility.Visible : Visibility.None)
    }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      .padding({ bottom: this.inset })
  }
}
