import { WishHistoryCategory, WishHistoryItem, WishHistoryOccurrence, WishHistoryPool,
  WishHistoryWikiParams } from '../model/WishHistory';
import { WishHistoryViewModel } from '../viewmodel/WishHistoryViewModel';
import { WishHistoryService } from '../service/WishHistoryService';
import { WishBannerImage } from '../components/WishBannerImage';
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
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @State vm: WishHistoryViewModel = new WishHistoryViewModel();
  @State isWide: boolean = false;
  @State selected: WishHistoryItem | undefined = undefined;
  @State private cacheOnly: boolean = false;
  @State appliedLocaleVersion: number = 0;
  private source: SimpleDataSource<WishHistoryItem> = new SimpleDataSource<WishHistoryItem>([]);
  private historySource: SimpleDataSource<WishHistoryOccurrence> = new SimpleDataSource<WishHistoryOccurrence>([]);
  private categoryOptions: SelectOption[] = [
    { value: $r('app.string.ui_gacha_log_orange_avatar_countdown') }, { value: $r('app.string.ui_gacha_log_purple_avatar_countdown') }, { value: $r('app.string.ui_gacha_log_orange_weapon_countdown') }, { value: $r('app.string.ui_gacha_log_purple_weapon_countdown') }
  ];
  private attached: boolean = false;
  private pageSequence: number = 0;
  private mounted: boolean = false;
  private readonly clock: AnnouncementClock = new AnnouncementClock((): void => this.tick(Date.now()));

  aboutToAppear(): void { this.mounted = true; this.onRouteVisibility(); }
  aboutToDisappear(): void { this.mounted = false; this.detach(); }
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
    if (this.vm.needsReload(now) || this.localeVersion !== this.appliedLocaleVersion) { this.reload(true, now); }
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
    if (accepted && this.attached && sequence === this.pageSequence) {
      this.appliedLocaleVersion = this.localeVersion;
      this.syncSources(allowDownloads);
      this.clock.schedule(this.vm.nextDisplayChange());
    }
  }

  private syncSources(allowDownloads: boolean = true): void {
    this.cacheOnly = !allowDownloads;
    this.selected = this.vm.selected();
    this.source.notifyDataReload(this.vm.items);
    this.historySource.notifyDataReload(this.selected?.histories ?? []);
  }

  /** The live clock affects countdown labels but not a historical pool's artwork. */
  private historyKey(history: WishHistoryOccurrence): string {
    return `${this.vm.selectedId}:${history.from}:${history.to}:${JSON.stringify(history.pools)}`;
  }

  private filter(category: number, keyword: string): void {
    if (category < 0 || category > 3) { return; }
    this.vm.setFilter(category as WishHistoryCategory, keyword);
    this.syncSources();
  }

  private select(item: WishHistoryItem): void {
    this.vm.select(item.id);
    this.syncSources();
  }

  private clearSelection(): void { this.vm.select(0); this.syncSources(); }

  private openWiki(): void {
    const item: WishHistoryItem | undefined = this.selected;
    if (!this.attached || item === undefined || !item.known) { return; }
    const params: WishHistoryWikiParams = { itemId: item.id };
    this.getUIContext().getRouter().pushUrl({ url: item.iconCategory === 'AvatarIcon' ? 'pages/WikiAvatarPage' : 'pages/WikiWeaponPage',
      params: params }).catch(() => {
      if (this.attached) { this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: '无法打开图鉴，请稍后重试' }); }
    });
  }

  private metadataText(): string {
    const count: number = this.vm.snapshot.startedEventCount;
    if (count === 0) { return '离线元数据 · 不需要登录或个人抽卡记录'; }
    return `本地元数据：${WishHistoryService.dateText(this.vm.snapshot.earliestFrom)} 至 ${WishHistoryService.dateText(this.vm.snapshot.latestTo)} · ${count} 个已开始卡池`;
  }

  private ignoredText(): string {
    const invalid: number = this.vm.snapshot.ignoredInvalidEvents;
    const future: number = this.vm.snapshot.ignoredFutureEvents;
    const unknown: number = this.vm.snapshot.unknownItemCount;
    const ids: number = this.vm.snapshot.ignoredItemIds;
    return `未开始 ${future} 期不计入 · 无效期次 ${invalid} · 无效物品 ${ids} · 未知名称 ${unknown} 项`;
  }

  private latestPeriod(item: WishHistoryItem): string {
    const pool: WishHistoryPool | undefined = item.histories[0]?.pools[0];
    return pool === undefined ? '期次未知' : WishHistoryService.periodText(pool);
  }

  @Builder
  controls() {
    Column({ space: 8 }) {
      Select(this.categoryOptions).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .selected(this.vm.category)
        .value(this.categoryOptions[this.vm.category].value)
        .height(44)
        .width('100%')
        .fontColor($r('app.color.text_primary'))

        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.ui_filter'))
        .onSelect((index: number) => { this.filter(index, this.vm.keyword); })
      Search({ value: this.vm.keyword, placeholder: '搜索名称或物品 ID' })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .height(44)
        .maxLength(80)
        .onChange((value: string) => { this.filter(this.vm.category, value); })
      Text(`距上次 UP 结束最久优先 · ${this.vm.items.length} 项`)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
    }.width('100%')
  }

  @Builder
  itemRow(item: WishHistoryItem) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        MetaIcon({ category: item.iconCategory, name: item.icon, iconSize: 48, remoteFallback: false, passive: true })
        Column({ space: 5 }) {
          Text(item.name).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).maxLines(2)
          Text(WishHistoryService.countdown(item, this.vm.displayTime))
            .fontSize(13)
            .fontColor(WishHistoryService.ongoing(item, this.vm.displayTime)
              ? $r('app.color.app_primary') : $r('app.color.text_secondary'))
          Text(`${this.latestPeriod(item)} · ${item.histories.length} 次 UP`)
            .fontSize(12).fontColor($r('app.color.text_secondary'))
          Text(`最近结束：${WishHistoryService.dateText(item.lastTime)}`)
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding(12)
    }
    .width('100%')
    .constraintSize({ minHeight: 80 })
    .attributeModifier(new InsetSurfaceModifier(this.vm.selectedId === item.id))
    .accessibilitySelected(this.vm.selectedId === item.id)
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(`${item.name}，${WishHistoryService.countdown(item, this.vm.displayTime)}，查看 ${item.histories.length} 次 UP 历史`)
    .onClick(() => { this.select(item); })
  }

  @Builder
  itemList() {
    Column({ space: 10 }) {
      this.controls()
      if (this.vm.items.length === 0) {
        EmptyState({ text: this.vm.keyword.trim().length > 0 ? '没有匹配的名称或 ID' : '该分类暂无已开始的 UP 记录' })
      } else {
        List({ space: 8 }) {
          LazyForEach(this.source, (item: WishHistoryItem) => {
            ListItem() { this.itemRow(item) }
          }, (item: WishHistoryItem): string => `${item.id}_${this.vm.snapshot.asOf}_${this.appliedLocaleVersion}_${this.vm.selectedId === item.id}_${WishHistoryService.countdown(item, this.vm.displayTime)}`)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(5)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }.width('100%').height('100%').padding(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  historyRow(history: WishHistoryOccurrence) {
    Column({ space: 8 }) {
      Text(`${WishHistoryService.dateText(history.from)} 至 ${WishHistoryService.dateText(history.to)}`)
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      ForEach(history.pools, (pool: WishHistoryPool) => {
        Column({ space: 3 }) {
          // 期次横幅图（对齐 Windows CountdownHistoryTemplate：横幅 + 深色遮罩，文字置下）
          if (pool.banner.length > 0) {
            WishBannerImage({ url: pool.banner, compact: true, cacheOnly: this.cacheOnly })
          }
          Text(pool.name.length > 0 ? pool.name : '未命名卡池')
            .fontSize(14).fontColor($r('app.color.text_primary'))
          Text(`${WishHistoryService.periodText(pool)} · ${WishHistoryService.poolTypeText(pool.type)}`)
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (pool: WishHistoryPool): string => `${pool.type}_${pool.version}_${pool.order}_${pool.name}_${pool.banner}`)
      if (history.pools.length > 1) {
        Text(`同期 ${history.pools.length} 个卡池，UP 次数计为 1 次`)
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
      .borderRadius(12).attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  @Builder
  historyDetail() {
    Column({ space: 12 }) {
      if (this.selected !== undefined) {
        Row({ space: 10 }) {
          if (!this.isWide) {
            Button('返回列表', { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44)
              .onClick(() => { this.clearSelection(); })
          }
          Text(this.selected.name).fontSize(20).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(2)
        }.width('100%')
        Text(WishHistoryService.countdown(this.selected, this.vm.displayTime))
          .fontSize(14).fontColor($r('app.color.app_primary_text')).width('100%')
        Text(`${this.selected.histories.length} 次 UP · 相同物品在相同起止日期的卡池合并计数`)
          .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        if (this.selected.known) {
          Button(this.selected.iconCategory === 'AvatarIcon' ? '打开角色图鉴' : '打开武器图鉴', { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(44)
            .onClick(() => { this.openWiki(); })
        } else {
          Text('本地尚无该物品资料，保留原始 ID；更新游戏数据后可查看名称和图鉴')
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }
        List({ space: 10 }) {
          LazyForEach(this.historySource, (history: WishHistoryOccurrence) => {
            ListItem() { this.historyRow(history) }
          }, (history: WishHistoryOccurrence): string => this.historyKey(history))
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(2)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      } else {
        EmptyState({ text: '选择角色或武器，查看历次 UP 卡池' })
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column({ space: 10 }) {
        if (this.showHeader) {
          PageHeader({ title: '祈愿 UP 历史', embedMode: this.embedMode, topAvoidVp: this.topAvoidVp }) {
            Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).enabled(!this.vm.loading)
              .onClick(() => { this.reload(); })
          }
        }
        Row() {
          Column({ space: 5 }) {
          Text(this.metadataText()).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          Text('按卡池结束时间计算间隔，日期为东八区；仅展示已有记录，不预测未来复刻')
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          if (this.vm.loaded && this.vm.snapshot.metadataAvailable) {
            Text(this.ignoredText()).fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
          }
          }.width('100%').padding(12)
            .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
        }.width('100%').padding({ left: 16, right: 16 })
        if (this.vm.loading) {
          Column({ space: 10 }) {
            LoadingProgress().width(40).height(40).color($r('app.color.app_primary'))
            Text('正在读取本地祈愿元数据').fontColor($r('app.color.text_secondary'))
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.vm.message.length > 0) {
          Column({ space: 12 }) {
            Text(this.vm.message).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            Button($r('app.string.common_retry'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44)
              .onClick(() => { this.reload(); })
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(24)
        } else if (this.isWide) {
          Row({ space: 16 }) {
            Column() { this.itemList() }.width('42%').height('100%')
            Column() { this.historyDetail() }.layoutWeight(1).height('100%')
          }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
        } else if (this.selected !== undefined) {
          Column() { this.historyDetail() }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
        } else {
          Column() { this.itemList() }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
        }
      }.width('100%').height('100%')
    }.width('100%').height('100%')
      .onAreaChange((_old: Area, area: Area) => { this.isWide = Number(area.width) >= 840; })
  }
}

@Entry
@Component
struct WishHistoryPageRoute {
  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      WishHistoryPage({ routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
