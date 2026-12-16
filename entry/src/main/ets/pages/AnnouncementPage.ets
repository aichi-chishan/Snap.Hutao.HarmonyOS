/**
 * AnnouncementPage.ets（@Entry）
 * 游戏公告：动态类型页签（Windows Announcement Pivot style）+ 网格卡片，点击打开详情。
 */
import { EmbeddedBack } from '../common/DesktopNavigation';
import { AnnouncementViewModel } from '../viewmodel/AnnouncementViewModel';
import { Announcement, AnnouncementGroup } from '../model/Announcement';
import { AnnouncementTile } from '../components/AnnouncementTile';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { AppLocaleService } from '../service/AppLocaleService';
import { AnnouncementDetailParams } from '../model/RouteParams';
import { AnnouncementContext } from '../model/RegionalContent';
import { RegionUtil } from '../common/Constants';
import { RedeemCodeSheet } from '../components/RedeemCodeSheet';
import { Loading } from '../components/Loading';
import { EmptyState } from '../components/EmptyState';
import { ErrorHint } from '../components/ErrorHint';
import { PageHeader } from '../components/PageHeader';
import { PageBackdrop } from '../components/PageBackdrop';
import { AppButtonModifier, SelectMaterialModifier, UiSurface } from '../common/UiSurface';

const ANNOUNCEMENT_CN_REGIONS: string[] = ['cn_gf01', 'cn_qd01'];
const ANNOUNCEMENT_CN_REGION_NAMES: Resource[] = [$r('app.string.announcement_cn_official'), $r('app.string.announcement_cn_bilibili')];

@Component
export struct AnnouncementPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
  @Prop embedMode: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageLink('currentUid') @Watch('onOwnerChanged') currentUid: string = '';
  @StorageLink('currentUserId') @Watch('onOwnerChanged') currentUserId: number = 0;
  private attached: boolean = false;
  embeddedBack: EmbeddedBack | undefined = undefined;
  private releaseBack: (() => void) | undefined = undefined;
  private readonly tiles: SimpleDataSource<Announcement> = new SimpleDataSource<Announcement>([]);
  private readonly tileScroller: Scroller = new Scroller();
  private cardRevision: number = 0;
  private openingDetail: boolean = false;
  private readonly onOpen: (item: Announcement) => void = (item: Announcement): void => { this.openDetail(item); };
  @State private columns: number = 1;
  @State private pageVisible: boolean = true;
  @State vm: AnnouncementViewModel = new AnnouncementViewModel();
  /** 前瞻直播兑换码弹层（对齐 Windows AnnouncementPage 兑换码 Flyout） */
  @State showCodeSheet: boolean = false;

  aboutToAppear(): void {
    this.attached = true;
    this.pageVisible = this.routeVisible;
    this.releaseBack?.();
    this.releaseBack = this.embeddedBack?.attach(0, (): boolean => this.closeCodeSheet());
    this.vm.activate();
    this.vm.onItemsChanged = (items: Announcement[]): void => {
      if (!this.attached) { return; }
      this.cardRevision++;
      this.tiles.notifyDataReload(items);
    };
    this.loadRegion(AppLocaleService.apiLanguageCode());
  }
  private onRouteVisibility(): void {
    if (this.routeVisible) { this.onPageShow(); } else { this.onPageHide(); }
  }

  onPageShow(): void { this.pageVisible = true; }
  onPageHide(): void {
    this.pageVisible = false;
    this.showCodeSheet = false;
  }
  aboutToDisappear(): void {
    this.attached = false;
    this.showCodeSheet = false;
    this.releaseBack?.();
    this.releaseBack = undefined;
    this.vm.onItemsChanged = undefined;
    this.vm.dispose();
  }
  onOwnerChanged(): void { this.loadRegion(this.vm.context.language); }

  private loadRegion(language: string): void {
    if (!this.attached) { return; }
    this.showCodeSheet = false;
    const region: string = RegionUtil.regionOfUid(this.currentUid);
    this.vm.load(AnnouncementContext.create(region === 'cn_qd01' ? region : 'cn_gf01', language));
  }
  options(names: ResourceStr[]): SelectOption[] {
    return names.map((name: ResourceStr): SelectOption => { const option: SelectOption = { value: name }; return option; });
  }
  chooseRegion(index: number): void {
    if (!this.attached || !ANNOUNCEMENT_CN_REGIONS[index] || ANNOUNCEMENT_CN_REGIONS[index] === this.vm.context.region) { return; }
    this.showCodeSheet = false;
    this.vm.load(AnnouncementContext.create(ANNOUNCEMENT_CN_REGIONS[index], this.vm.context.language));
  }
  chooseLanguage(index: number): void {
    if (!this.attached || !AnnouncementContext.LANGUAGES[index] || AnnouncementContext.LANGUAGES[index] === this.vm.context.language) { return; }
    this.showCodeSheet = false;
    this.vm.load(AnnouncementContext.create(this.vm.context.region, AnnouncementContext.LANGUAGES[index]));
  }

  toast(msg: ResourceStr): void {
    if (!this.attached) { return; }
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1500 });
  }

  private closeCodeSheet(): boolean {
    if (!this.attached || !this.pageVisible || !this.showCodeSheet) { return false; }
    this.showCodeSheet = false;
    return true;
  }

  @Builder
  codeSheet() {
    RedeemCodeSheet({ codes: this.vm.redeemCodes, active: this.pageVisible && this.showCodeSheet,
      onClose: (): void => { this.closeCodeSheet(); } })
  }

  @Builder
  header() {
    PageHeader({ title: $r('app.string.ui_nav_announcements'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp }) {
      if (this.vm.redeemCodes.length > 0) {
        Button($r('app.string.announcement_codes'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.showCodeSheet))
          .fontSize(12)
          .height(44)
          .margin({ right: 8 })
          .onClick(() => {
            if (this.attached && this.pageVisible && this.vm.redeemCodes.length > 0) { this.showCodeSheet = true; }
          })
      }
      Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .fontSize(12)
        .height(44)
        .enabled(!this.vm.loading)
        .onClick((): void => { this.vm.load(this.vm.context, true); })
    }
  }

  private selectCategory(index: number): void {
    if (index === this.vm.currentIndex || this.vm.loading) { return; }
    if (this.vm.filtered.length > 0) { this.tileScroller.scrollToIndex(0, false, ScrollAlign.START); }
    this.vm.selectGroup(index);
  }

  @Builder
  categoryTabs() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.vm.groups, (group: AnnouncementGroup, index: number) => {
          Button(index === 0 ? $r('app.string.common_all') : group.label, { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.vm.currentIndex === index))
            .height(44).fontSize(13).borderRadius(12).enabled(!this.vm.loading)
            .accessibilitySelected(this.vm.currentIndex === index)
            .onClick((): void => { this.selectCategory(index); })
        }, (group: AnnouncementGroup, index: number): string => `tab_${group.typeId}_${index}_${group.label}`)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .fadingEdge(true, UiSurface.scrollEdge(true))
    .width('100%').align(Alignment.Start)
    .padding({ top: 6, bottom: 8 })
  }

  private async openDetail(item: Announcement): Promise<void> {
    if (!this.attached || !this.pageVisible || this.showCodeSheet || this.openingDetail || this.vm.loading ||
      item.sourceRegion !== this.vm.context.region || item.sourceLanguage !== this.vm.context.language ||
      item.sourceLevel !== this.vm.context.level || !this.vm.filtered.some((row: Announcement): boolean =>
        row.id === item.id && row.title === item.title && row.url === item.url && row.banner === item.banner)) { return; }
    const revision: number = this.cardRevision;
    const params: AnnouncementDetailParams = {
      annId: item.id, title: item.title, url: item.url, banner: item.banner,
      region: item.sourceRegion, language: item.sourceLanguage, level: item.sourceLevel,
    };
    this.openingDetail = true;
    try {
      await this.getUIContext().getRouter().pushUrl({ url: 'pages/AnnouncementDetailPage', params: params });
    } catch (_) {
      if (this.attached && this.pageVisible && this.cardRevision === revision) {
        this.toast($r('app.string.announcement_open_error'));
      }
    } finally { this.openingDetail = false; }
  }

  private updateColumns(width: number): void {
    this.columns = width >= 1200 ? 4 : width >= 840 ? 3 : width >= 540 ? 2 : 1;
  }

  build() {
    Stack() {
      // 壁纸衬底：router 独立页透出壁纸，embed 内嵌时由壳层统一铺（组件内渲染为空）
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
        this.header()
        Flex({ wrap: FlexWrap.Wrap }) {
          Select(this.options(ANNOUNCEMENT_CN_REGION_NAMES)).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
            .selected(ANNOUNCEMENT_CN_REGIONS.indexOf(this.vm.context.region))
            .value(ANNOUNCEMENT_CN_REGION_NAMES[ANNOUNCEMENT_CN_REGIONS.indexOf(this.vm.context.region)])
            .margin({ right: 8, bottom: 6 }).onSelect((index: number) => this.chooseRegion(index))
          Select(this.options(AnnouncementContext.LANGUAGE_NAMES)).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
            .selected(AnnouncementContext.LANGUAGES.indexOf(this.vm.context.language))
            .value(AnnouncementContext.LANGUAGE_NAMES[AnnouncementContext.LANGUAGES.indexOf(this.vm.context.language)])
            .margin({ bottom: 6 }).onSelect((index: number) => this.chooseLanguage(index))
        }.width('100%').padding({ left: 16, right: 16 })
        Text($r('app.string.announcement_official')).fontSize(12).fontColor($r('app.color.text_secondary'))
          .width('100%').padding({ left: 16, right: 16, bottom: 8 })
        if (this.vm.message.length > 0 && this.vm.filtered.length > 0) {
          Text($r('app.string.announcement_retained')).fontSize(12).fontColor($r('app.color.danger_text')).padding(12)
        }
        this.categoryTabs()
        if (this.vm.loading && this.vm.filtered.length === 0) {
          Loading()
        } else if (this.vm.filtered.length === 0) {
          if (this.vm.message.length > 0) {
            ErrorHint({ text: this.vm.message, onRetry: (): void => { this.vm.load(this.vm.context, true); } })
          } else {
            EmptyState({ icon: 'Announcement', text: $r('app.string.announcement_empty') })
          }
        } else {
          if (this.vm.loading) {
            LoadingProgress().width(20).height(20)
          }
          Grid(this.tileScroller) {
            LazyForEach(this.tiles, (item: Announcement) => {
              GridItem() {
                AnnouncementTile({ item: item, active: this.pageVisible && !this.showCodeSheet,
                  showType: this.vm.currentIndex === 0,
                  onOpen: this.onOpen })
                  .reuseId(Announcement.layoutId(item, this.vm.currentIndex === 0))
              }
            }, (item: Announcement): string => `${this.cardRevision}_${item.id}`)
          }
          .columnsTemplate(`repeat(${this.columns}, 1fr)`)
          .columnsGap(10).rowsGap(10).cachedCount(2).scrollBar(BarState.Auto)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .width('100%').layoutWeight(1)
          .padding({ left: 16, right: 16, bottom: 16 })
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.updateColumns(Number(newValue.width));
    })
    .bindSheet($$this.showCodeSheet, this.codeSheet(), {
      preferType: this.columns >= 3 ? SheetType.CENTER : SheetType.BOTTOM, width: this.columns >= 3 ? 480 : undefined,
      title: { title: $r('app.string.ui_announcement_redeem_code_label') }, height: '75%', dragBar: true, showClose: true,
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel)
    })
  }
}

@Entry
@Component
struct AnnouncementPageRoute {
  @State private routeVisible: boolean = true;
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.routeVisible && this.backHandlers.consume(0); }
  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      AnnouncementPage({ routeVisible: this.routeVisible, embeddedBack: this.backHandlers })
    }.width('100%').height('100%')
  }
}
