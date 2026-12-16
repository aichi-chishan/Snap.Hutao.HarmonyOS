import { WishHistoryCategory, WishHistoryInterval, WishHistoryItem, WishHistoryOccurrence, WishHistoryPool,
  WishHistoryWikiParams } from '../model/WishHistory';
import { WishHistoryViewModel } from '../viewmodel/WishHistoryViewModel';
import { WishHistoryService } from '../service/WishHistoryService';
import { FeaturedWishLabel } from '../common/FeaturedWishLabel';
import { WishBannerImage } from '../components/WishBannerImage';
import { DesktopNavigation, EmbeddedBack } from '../common/DesktopNavigation';
import { PageHeader } from '../components/PageHeader';
import { PageBackdrop } from '../components/PageBackdrop';
import { MetaIcon } from '../components/MetaIcon';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { EmptyState } from '../components/EmptyState';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { AppButtonModifier, CardSurfaceModifier, SelectMaterialModifier, UiSurface, FieldSurfaceModifier, InsetSurfaceModifier } from '../common/UiSurface';

@Component
export struct WishHistoryPage {
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop embedMode: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  @StorageProp('appForeground') @Watch('onRouteVisibility') foreground: boolean = true;
  @Prop showHeader: boolean = true;
  embeddedBack?: EmbeddedBack = undefined;
  backIndex: number = 18;
  private releaseBack: (() => void) | undefined = undefined;
  private openRequest: number = 0;
  @State private openingWiki: boolean = false;
  private detailRevision: number = -1;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @State vm: WishHistoryViewModel = new WishHistoryViewModel();
  @State isWide: boolean = false;
  @State selected: WishHistoryItem | undefined = undefined;
  @State private cacheOnly: boolean = false;
  @State appliedLocaleVersion: number = 0;
  private catalogRevision: number = 0;
  private source: SimpleDataSource<WishHistoryItem> = new SimpleDataSource<WishHistoryItem>([]);
  private historySource: SimpleDataSource<WishHistoryOccurrence> = new SimpleDataSource<WishHistoryOccurrence>([]);
  private categoryOptions: SelectOption[] = [
    { value: $r('app.string.ui_gacha_log_orange_avatar_countdown') }, { value: $r('app.string.ui_gacha_log_purple_avatar_countdown') }, { value: $r('app.string.ui_gacha_log_orange_weapon_countdown') }, { value: $r('app.string.ui_gacha_log_purple_weapon_countdown') }
  ];
  private attached: boolean = false;
  private pageSequence: number = 0;
  private mounted: boolean = false;
  private readonly clock: AnnouncementClock = new AnnouncementClock((): void => this.tick(Date.now()));

  aboutToAppear(): void {
    this.mounted = true;
    this.releaseBack?.();
    this.releaseBack = this.embeddedBack?.attach(this.backIndex, (): boolean => this.onBackPress());
    this.onRouteVisibility();
  }

  aboutToDisappear(): void {
    this.releaseBack?.();
    this.releaseBack = undefined;
    this.mounted = false;
    this.detach();
  }

  onBackPress(): boolean {
    if (!this.attached || this.isWide || this.selected === undefined) { return false; }
    this.clearSelection();
    return true;
  }

  private onDetailKey(event: KeyEvent): void {
    if (DesktopNavigation.isEscape(event) && this.onBackPress()) { event.stopPropagation(); }
  }

  private goBack(): void {
    if (this.attached && !this.onBackPress() && !this.embedMode) { this.getUIContext().getRouter().back(); }
  }

  private onRouteVisibility(): void {
    if (!this.mounted) { return; }
    if (this.routeVisible && this.foreground) { this.onPageShow(); } else { this.onPageHide(); }
  }

  onPageShow(): void { this.activate(); }
  onPageHide(): void { this.detach(); }

  private activate(): void {
    if (this.attached || !this.mounted || !this.routeVisible || !this.foreground) { return; }
    this.attached = true;
    this.vm.activate();
    const now: number = Date.now();
    if (this.vm.retryNeeded || this.vm.needsReload(now) || this.localeVersion !== this.appliedLocaleVersion) {
      this.reload(this.localeVersion === this.appliedLocaleVersion, now);
    }
    else { this.tick(now); }
  }

  private tick(now: number): void {
    if (!this.attached || this.vm.loading) { return; }
    if (this.vm.needsReload(now)) { this.reload(true, now); return; }
    if (this.vm.updateClock(now)) { this.source.notifyDataReload(this.vm.items); }
    this.clock.schedule(this.vm.nextDisplayChange());
  }

  private detach(): void {
    this.attached = false;
    this.cancelWiki();
    this.pageSequence++;
    this.vm.invalidate();
    this.clock.cancel();
  }

  private onLocaleChanged(): void { this.reload(false); }

  private async reload(allowDownloads: boolean = true, now: number = Date.now()): Promise<void> {
    if (!this.attached) { return; }
    const sequence: number = ++this.pageSequence;
    this.clock.cancel();
    const accepted: boolean = await this.vm.load(now);
    if (!accepted || !this.attached || sequence !== this.pageSequence) { return; }
    if (this.vm.retryNeeded && this.vm.snapshot.metadataAvailable) {
      // Only elapsed days can have changed. Keep the selected banner list mounted.
      this.source.notifyDataReload(this.vm.items);
    } else {
      this.catalogRevision++;
      this.appliedLocaleVersion = this.localeVersion;
      this.syncSources(allowDownloads);
    }
    this.clock.schedule(this.vm.nextDisplayChange());
  }

  private syncSources(allowDownloads: boolean = true): void {
    this.cacheOnly = !allowDownloads;
    this.source.notifyDataReload(this.vm.items);
    this.syncDetail();
  }

  private syncDetail(): void {
    const current: WishHistoryItem | undefined = this.vm.selected();
    if (this.detailRevision === this.catalogRevision && this.selected?.id === current?.id) { return; }
    this.cancelWiki();
    this.detailRevision = this.catalogRevision;
    this.selected = current;
    this.historySource.notifyDataReload(current?.histories ?? []);
  }

  /** The live clock affects countdown labels but not a historical pool's artwork. */
  private historyKey(history: WishHistoryOccurrence): string {
    return `${this.vm.selectedId}:${history.from}:${history.to}:${JSON.stringify(history.pools)}`;
  }

  private filter(category: number, keyword: string): void {
    if (!this.attached || !Number.isInteger(category) || category < 0 || category > 3 ||
      (this.vm.category === category && this.vm.keyword === keyword)) { return; }
    this.vm.setFilter(category as WishHistoryCategory, keyword);
    this.syncSources();
  }

  private select(item: WishHistoryItem): void {
    if (!this.attached || this.vm.selectedId === item.id || !this.vm.items.includes(item)) { return; }
    this.choose(item.id);
  }

  private clearSelection(): void { this.choose(0); }

  /** Keep the catalog mounted when a compact detail is open. Update just the two selection marks. */
  private choose(id: number): void {
    if (!this.attached) { return; }
    const before: number = this.vm.selectedId;
    this.vm.select(id);
    if (this.vm.selectedId === before) { return; }
    this.cacheOnly = false;
    this.syncDetail();
    for (let index: number = 0; index < this.vm.items.length; index++) {
      const row: WishHistoryItem = this.vm.items[index];
      if (row.id === before || row.id === this.vm.selectedId) { this.source.replaceAt(index, row); }
    }
  }

  private cancelWiki(): void {
    this.openRequest++;
    this.openingWiki = false;
  }

  private wikiAction(): () => void {
    const selected: WishHistoryItem | undefined = this.selected;
    return (): void => { if (selected !== undefined && selected === this.selected) { this.openWiki(); } };
  }

  private async openWiki(): Promise<void> {
    const item: WishHistoryItem | undefined = this.selected;
    if (!this.attached || this.openingWiki || item === undefined || !item.known || item.id !== this.vm.selectedId) { return; }
    const request: number = ++this.openRequest;
    this.openingWiki = true;
    try {
      const params: WishHistoryWikiParams = { itemId: item.id };
      await this.getUIContext().getRouter().pushUrl({
        url: item.iconCategory === 'AvatarIcon' ? 'pages/WikiAvatarPage' : 'pages/WikiWeaponPage', params: params
      });
    } catch (_) {
      if (this.attached && request === this.openRequest && this.selected === item) {
        this.getUIContext().getPromptAction().showToast({
          systemMaterial: UiSurface.dialogMaterial(), message: $r('app.string.featured_wiki_error')
        });
      }
    } finally {
      if (request === this.openRequest) { this.openingWiki = false; }
    }
  }

  private endLabel(item: WishHistoryItem): Resource {
    const date: string = WishHistoryService.dateText(item.lastTime);
    return WishHistoryService.ongoing(item, this.vm.displayTime) ? $r('app.string.featured_until', date) :
      $r('app.string.featured_ended', date);
  }

  private itemKey(item: WishHistoryItem): string {
    const span: WishHistoryInterval = WishHistoryService.interval(item, this.vm.displayTime);
    return `${this.catalogRevision}_${item.id}_${this.vm.selectedId === item.id}_${span.active}_${span.days}`;
  }

  @Builder
  controls() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      Select(this.categoryOptions).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .selected(this.vm.category).value(this.categoryOptions[this.vm.category].value)
        .height(44).width(160).flexGrow(1).constraintSize({ maxWidth: '100%' })
        .fontColor($r('app.color.text_primary')).margin({ bottom: 6 })
        .hoverEffect(HoverEffect.Highlight).accessibilityText($r('app.string.ui_filter'))
        .onSelect((index: number): void => { this.filter(index, this.vm.keyword); })
      Search({ value: this.vm.keyword, placeholder: $r('app.string.featured_search') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .height(44).width(216).flexGrow(3).constraintSize({ maxWidth: '100%' })
        .margin({ bottom: 6 }).maxLength(80)
        .onChange((value: string): void => { this.filter(this.vm.category, value); })
    }.width('100%')
  }

  @Builder
  itemRow(item: WishHistoryItem) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        MetaIcon({ category: item.iconCategory, name: item.icon, iconSize: 48, remoteFallback: false, passive: true,
          previewOnly: true }).accessibilityLevel('no')
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(FeaturedWishLabel.count(item.histories.length)).fontSize(12).fontColor($r('app.color.text_secondary'))
              .constraintSize({ maxWidth: '46%' }).maxLines(2)
          }.width('100%')
          Text(FeaturedWishLabel.countdown(item, this.vm.displayTime)).fontSize(14)
            .fontColor(WishHistoryService.ongoing(item, this.vm.displayTime)
              ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
          Text() {
            Span(FeaturedWishLabel.period(item.histories[item.lastPeriod]?.pools[0]))
            Span(' · ')
            Span(this.endLabel(item))
          }.fontSize(12).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding(12)
    }
    .width('100%').constraintSize({ minHeight: 88 })
    .attributeModifier(new InsetSurfaceModifier(this.vm.selectedId === item.id))
    .accessibilityGroup(true).accessibilitySelected(this.vm.selectedId === item.id)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => { this.select(item); })
  }

  @Builder
  itemList() {
    Column({ space: 10 }) {
      this.controls()
      if (this.vm.items.length === 0) {
        EmptyState({ text: this.vm.keyword.trim().length > 0 ? $r('app.string.featured_no_match') :
          $r('app.string.featured_empty') })
      } else {
        List({ space: 8 }) {
          LazyForEach(this.source, (item: WishHistoryItem) => {
            ListItem() { this.itemRow(item) }
          }, (item: WishHistoryItem): string => this.itemKey(item))
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(5)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }.width('100%').height('100%').padding(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  historyRow(history: WishHistoryOccurrence) {
    Column({ space: 8 }) {
      Text(`${WishHistoryService.dateText(history.from)} – ${WishHistoryService.dateText(history.to)}`)
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      ForEach(history.pools, (pool: WishHistoryPool) => {
        Column({ space: 3 }) {
          // 期次横幅图（对齐 Windows CountdownHistoryTemplate：横幅 + 深色遮罩，文字置下）
          if (pool.banner.length > 0) {
            WishBannerImage({ url: pool.banner, compact: true, cacheOnly: this.cacheOnly })
          }
          if (pool.name.length > 0) {
            Text(pool.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          }
          Text() {
            Span(FeaturedWishLabel.period(pool))
            Span(' · ')
            Span(FeaturedWishLabel.poolType(pool.type))
          }.fontSize(13).fontColor($r('app.color.text_secondary'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (pool: WishHistoryPool): string => `${pool.type}_${pool.version}_${pool.order}_${pool.name}_${pool.banner}`)
      if (history.pools.length > 1) {
        Text($r('app.string.featured_simultaneous'))
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
      .borderRadius(12).attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  @Builder
  historyDetail() {
    Column({ space: 8 }) {
      if (this.selected !== undefined) {
        if (!this.isWide && this.embedMode) {
          Button($r('app.string.wiki_back_to_list'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.clearSelection(); })
        }
        List({ space: 10 }) {
          ListItem() {
            Column({ space: 10 }) {
              Row({ space: 12 }) {
                MetaIcon({ category: this.selected!.iconCategory, name: this.selected!.icon, iconSize: 56,
                  previewOnly: true, remoteFallback: false, passive: true }).accessibilityLevel('no')
                Column({ space: 4 }) {
                  Text(this.selected!.name).fontSize(20).fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_primary')).maxLines(2)
                  Text() {
                    Span(FeaturedWishLabel.countdown(this.selected!, this.vm.displayTime))
                    Span(' · ')
                    Span(FeaturedWishLabel.count(this.selected!.histories.length))
                  }.fontSize(14).fontColor($r('app.color.app_primary_text'))
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              }.width('100%')
              if (this.selected!.known) {
                Button(this.selected!.iconCategory === 'AvatarIcon' ? $r('app.string.featured_avatar') :
                  $r('app.string.featured_weapon'), { type: ButtonType.Normal })
                  .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
                  .width('100%').constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
                  .enabled(!this.openingWiki).onClick(this.wikiAction())
              } else {
                Text($r('app.string.featured_unknown_item')).fontSize(13).fontColor($r('app.color.text_secondary'))
              }
            }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
              .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
          }
          LazyForEach(this.historySource, (history: WishHistoryOccurrence) => {
            ListItem() { this.historyRow(history) }
          }, (history: WishHistoryOccurrence): string => this.historyKey(history))
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(2)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      } else {
        EmptyState({ text: $r('app.string.featured_prompt') })
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column({ space: 10 }) {
        if (this.showHeader) {
          PageHeader({ title: $r('app.string.ui_nav_banner_history'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp,
            onBack: (): void => { this.goBack(); } }) {
            Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).hoverEffect(HoverEffect.Highlight).enabled(!this.vm.loading)
              .onClick(() => { this.reload(); })
          }
        }
        if (!this.showHeader && this.vm.retryNeeded && this.vm.snapshot.metadataAvailable) {
          Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).hoverEffect(HoverEffect.Highlight).enabled(!this.vm.loading)
            .onClick((): void => { this.reload(); })
        }
        if (this.vm.loading && !this.vm.snapshot.metadataAvailable) {
          Column() {
            LoadingProgress().width(40).height(40).color($r('app.color.app_primary'))
              .accessibilityText($r('app.string.ui_common_loading'))
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.vm.retryNeeded && !this.vm.snapshot.metadataAvailable) {
          Column({ space: 12 }) {
            Text($r('app.string.featured_unavailable')).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            Button($r('app.string.common_retry'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44).hoverEffect(HoverEffect.Highlight)
              .onClick((): void => { this.reload(); })
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(24)
        } else {
          Row({ space: this.isWide ? 16 : 0 }) {
            Column() { this.itemList() }.width(this.isWide ? '42%' : '100%').height('100%')
              .visibility(this.isWide || this.selected === undefined ? Visibility.Visible : Visibility.None)
            if (this.isWide || this.selected !== undefined) {
              Column() { this.historyDetail() }.layoutWeight(1).height('100%')
            }
          }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
        }
      }.width('100%').height('100%')
    }.width('100%').height('100%')
      .onKeyEvent((event: KeyEvent): void => { this.onDetailKey(event); })
      .onAreaChange((_old: Area, area: Area) => { this.isWide = Number(area.width) >= 840; })
  }
}

@Entry
@Component
struct WishHistoryPageRoute {
  @State private routeVisible: boolean = true;
  private readonly embeddedBack: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.routeVisible && this.embeddedBack.consume(18); }

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      WishHistoryPage({ routeVisible: this.routeVisible, embeddedBack: this.embeddedBack })
    }.width('100%').height('100%')
  }
}
