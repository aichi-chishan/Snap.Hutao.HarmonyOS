/**
 * GachaLogPage.ets（Index 祈愿 Tab 内嵌组件）
 * 祈愿记录：总览、历史、角色、武器、UP 倒计时和经验分布。
 *   总览：各池统计卡、保底进度和按池展示的抽取摘要。
 *   历史：当前池全部记录列表（橙/紫/蓝分组标题 + LazyForEach 列表）
 *   角色：全池 5 星/4 星角色头像网格
 *   武器：全池 5 星/4 星/3 星武器头像网格
 *   倒计时：UP 角色与武器的历史期次。
 * 池切换高亮、刷新按钮/进度展示、手动 URL 兜底；未登录引导。
 * 统计区使用等宽 Row，垫数栏按内容确定高度，统计格使用统一高度。
 * 抽取摘要：列表/方块双视图切换（对齐 Windows StatisticsCard LayoutSwitch + SwitchPresenter，
 *   每池独立记忆，持久化键复刻 Control.PanelSelector.StatisticsCard.SummaryList{池类型}）。
 * 快照模式：每次装载/刷新/切池后 syncPoolCards() 整体重建 @State poolCards 数组，
 * 池卡片所有展示字段取自同一 PoolCardData 对象，杜绝“部分统计为 0/切池不刷新”。
 */
import { ExchangeDestination } from '../service/ExchangeDestination';
import { ShowDialogSuccessResponse } from '@kit.ArkUI';
import { picker } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { JsonDocument } from '../data/local/JsonDocument';
import { GachaLogViewModel } from '../viewmodel/GachaLogViewModel';
import { GachaType } from '../model/GachaType';
import { GachaPoolRules } from '../model/GachaPoolRules';
import { gachaPoolLabel, gachaRecordPoolLabel } from '../common/GachaPoolLabel';
import { GachaItem } from '../model/GachaItem';
import { GachaArchive } from '../model/GachaArchive';
import { InterchangeSourceFields } from '../components/InterchangeSourceFields';
import { WishExportProgress, WishImportProgress } from '../components/WishImportProgress';
import { UigfArchiveList } from '../components/UigfArchiveList';
import { PoolOutcome, RecentGachaItem, RefreshProgress, WishPreviewItem, WishRefreshFrame } from '../model/RefreshProgress';
import { WishRefreshDialog } from '../components/WishRefreshDialog';
import { Motion } from '../common/Motion';
import { FiveStarDetail, GachaHistorySnapshot, PoolStatistics, WishSummaryItem, GachaItemCount as ItemCountEntry } from '../model/GachaStatistics';
import { GachaSummaryCell, GachaSummaryCellData } from '../components/GachaSummaryCell';
import { LazyProjection, SimpleDataSource } from '../components/SimpleDataSource';
import { UigfCodec } from '../service/UigfCodec';
import { WikiMetaService } from '../service/WikiMetaService';
import { GachaHistoryService, HistoryWishView } from '../service/GachaHistoryService';
import { GachaCollectionRow, GachaCollectionRows } from '../components/GachaCollectionRows';
import { WikiLabel } from '../components/WikiDisplay';
import { WikiItemQuality } from '../components/WikiItemQuality';
import { GachaPeriodBrowser } from '../components/GachaPeriodBrowser';
import { Loading } from '../components/Loading';
import { MetaIcon } from '../components/MetaIcon';
import { NavIcon } from '../components/NavIcon';
import { PageBackdrop } from '../components/PageBackdrop';
import { PageToolbar } from '../components/PageToolbar';
import { Logger } from '../common/Logger';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier, SelectMaterialModifier, UiSurface, FieldSurfaceModifier } from '../common/UiSurface';
import { WishHistoryPage } from './WishHistoryPage';
import { EmbeddedBack } from '../common/DesktopNavigation';

const GACHA_TAG: string = 'GachaLogPage';
const UIGF_MAX_BYTES: number = 32 * 1024 * 1024;
const UIGF_EXPORT_OPTIONS: SelectOption[] = UigfCodec.VERSIONS.slice().reverse()
  .map((version: string): SelectOption => ({ value: version }));

/** 宽屏按 Windows HorizontalEqualPanel 展示，窄屏纵向排列。 */
const POOL_SINGLE_COLUMN_VP: number = 840;
const POOL_MIN_CARD_WIDTH: number = 302;
const POOL_COMPACT_CARD_WIDTH: number = 272;
const POOL_CARD_GAP: number = 16;
const POOL_VIEW_INSET: number = 16;

class GachaItemIcon {
  category: string;
  name: string;

  constructor(category: string, name: string) {
    this.category = category;
    this.name = name;
  }
}

/** 池卡片快照（每次同步整体重建，非 @Observed 嵌套追踪） */
class PoolCardData {
  gachaType: number = 0;
  typeName: string = '';
  totalCount: number = 0;
  fiveCount: number = 0;
  fourCount: number = 0;
  threeCount: number = 0;
  otherCount: number = 0;
  sinceLastFive: number = 0;
  sinceLastFour: number = 0;
  sinceLastThree: number = 0;
  avgOrange: number = 0;
  avgUpOrange: number = 0;
  avgPurple: number = 0;
  longest: number = 0;
  shortest: number = 0;
  hasUnverifiedUp: boolean = false;
  startDate: string = '';
  endDate: string = '';
  isCurrent: boolean = false;
  /** 当前池是否已抽到过 UP 五星。单条非 UP 提示由该条记录的期次决定。 */
  hasUpMark: boolean = false;
  summaryItems: WishSummaryItem[] = [];
  combinedItems: WishSummaryItem[] = [];
  source: LazyProjection<WishSummaryItem, GachaSummaryCellData> =
    new LazyProjection<WishSummaryItem, GachaSummaryCellData>([], (_pull: WishSummaryItem): GachaSummaryCellData => new GachaSummaryCellData());
  revision: number = 0;
  archiveId: number = 0;
  combined: boolean = false;
  list: boolean = false;
  /** 内容变化时刷新 ForEach 内的摘要。 */
  key: string = '';
}

/** 祈愿记录和颂愿统计，期次详情由 GachaPeriodBrowser 按需渲染。 */

@Component
export struct GachaLogPage {
  /** 设置页只挂载文件互通面板，不拉取账号数据或构建祈愿统计。 */
  @Prop transferOnly: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  @StorageProp('appForeground') @Watch('onRouteVisibility') foreground: boolean = true;
  @Prop @Watch('onArchiveRequested') requestedArchiveUid: string = '';
  onArchiveOpened: (uid: string) => void = () => {};
  embeddedBack?: EmbeddedBack = undefined;
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('gachaDisplayVersion') @Watch('onDisplaySettingsChanged') displaySettingsVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('onRestored') restoreVersion: number = 0;
  @StorageProp('gachaDataVersion') @Watch('onArchiveDataChanged') dataVersion: number = 0;
  @StorageLink('isLoggedIn') @Watch('onLoginStateChanged') isLoggedIn: boolean = false;
  @StorageLink('currentUid') @Watch('onUidChanged') currentUid: string = '';
  @StorageProp('currentUserId') @Watch('onRefreshOwnerChanged') urlUserId: number = 0;
  private pageActive: boolean = false;
  private pageEpoch: number = 0;
  private historyGeneration: number = 0;
  @State vm: GachaLogViewModel = new GachaLogViewModel();
  @State showUrlInput: boolean = false;
  @State @Watch('onTransferPanelChanged') showImportPreview: boolean = false;
  @State @Watch('onTransferPanelChanged') showExportOptions: boolean = false;
  @State private showUigfSheet: boolean = false;
  @State urlInput: string = '';
  @State readingUrl: boolean = false;
  private urlRead: number = 0;
  @State initialized: boolean = false;
  @State private loadFailed: boolean = false;
  private poolSelectionRequest: number = 0;
  @State private poolItemsLoading: boolean = false;
  @State private poolItemsFailed: boolean = false;
  /** 池卡片快照（整体替换驱动渲染） */
  @State poolCards: PoolCardData[] = [];
  @State private summaryInnerWidth: number = 0;
  /** >=840vp 时总览采用单行横向滚动。 */
  @State isWide: boolean = false;
  /** 组件自身尺寸，用于计算横滚卡宽和临时面板的可用高度。 */
  @State areaWidth: number = 0;
  @State areaHeight: number = 0;
  /** 已折叠统计详情的池（对齐 Windows Expander 收起；不在表内 = 初始展开） */
  @State poolCollapsed: number[] = [];
  /** 列表视图开启的池（对齐 Windows Control.PanelSelector.StatisticsCard.SummaryList{池}；不在表内 = 方块视图） */
  @State poolViewList: number[] = [];
  @State showCombinedAvatarPulls: boolean = false;
  /** 期次汇总（对齐 Windows PivotHistory，懒构建：首次切到历史页签时构建） */
  @State historyWishes: HistoryWishView[] = [];
  @State private historySelection: string = '';
  @State private allowHistoryBanner: boolean = true;
  @State private historyError: string = '';
  @State private historyLoading: boolean = false;
  private historyLoadedFor: number = -1;
  @StorageProp('reduceMotion') private reduceMotion: boolean = false;
  @State private refreshVisible: boolean = false;
  @State private progressFrame: WishRefreshFrame = new WishRefreshFrame();
  @State private showProgressDetail: boolean = false;
  private refreshTicket: number = 0;
  private refreshTimer: number = -1;
  private refreshLocale: number = -1;
  private projectedProgress: RefreshProgress | undefined = undefined;
  /** 各池独立的统计/比例分段。 */
  @State ratioPools: number[] = [];
  /** Pivot 当前页 */
  @State pivotIndex: number = 0;
  /** 颂愿（千星奇域）模式：切换后页签/卡片/历史只显示颂愿池（对齐 Windows IsBeyondMode） */
  @State beyondMode: boolean = false;
  /** 角色/武器聚合快照 */
  private readonly avatarRows: GachaCollectionRows = new GachaCollectionRows('avatars');
  private readonly weaponRows: GachaCollectionRows = new GachaCollectionRows('weapons');
  /** 长列表数据源（LazyForEach） */
  historySource: SimpleDataSource<GachaItem> = new SimpleDataSource<GachaItem>([]);
  /** 刷新结果快照（完成后取 vm.progress 终态；UX07 结果摘要卡） */
  @State refreshResult: RefreshProgress | undefined = undefined;
  @State private resultWasFull: boolean = false;
  @State appliedLocaleVersion: number = -1;
  @State private localePending: boolean = false;
  private initialReadPending: boolean = false;
  private archiveLoading: boolean = false;
  private metadataRunning: boolean = false;
  private metadataSequence: number = 0;

  aboutToAppear(): void {
    this.pageActive = true;
    if (this.transferOnly) { this.reloadData(); return; }
    this.loadPoolViewModes();
    this.vm.onProgressChanged = () => {
      if (this.pageActive) { this.syncProgress(); }
    };
    this.initialReadPending = true;
    this.onRouteVisibility();
  }

  aboutToDisappear(): void {
    this.invalidatePoolSelection();
    this.pageActive = false;
    this.retireRefresh();
    this.closeUrlInput();
    this.metadataSequence++;
    this.metadataRunning = false;
    this.archiveLoading = false;
    this.pageEpoch++;
    this.historyGeneration++;
    this.showImportPreview = false;
    this.showExportOptions = false;
    this.vm.invalidateRequests();
    this.vm.onProgressChanged = () => {};
  }

  private displayVisible(): boolean {
    return this.pageActive && !this.transferOnly && this.routeVisible && this.foreground;
  }

  private onRouteVisibility(): void {
    if (!this.routeVisible) { this.closeUrlInput(); }
    if (!this.pageActive || this.transferOnly) { return; }
    if (!this.displayVisible()) {
      this.metadataSequence++;
      this.metadataRunning = false;
      this.historyGeneration++;
      this.historyLoading = false;
      this.allowHistoryBanner = false;
      return;
    }
    if (this.refreshVisible && this.vm.isRefreshing) { this.syncProgress(); }
    if (this.initialReadPending) {
      this.initialReadPending = false;
      this.localePending = false;
      this.reloadData();
      this.loadDisplayMetadata();
      return;
    }
    this.resumeLocale();
    if (this.pivotIndex === 1 && !this.historyError && !this.loadFailed) { this.loadHistoryWishes(false); }
  }

  private onRestored(): void {
    if (!this.pageActive) { return; }
    this.onRefreshOwnerChanged();
    if (this.showImportPreview || this.vm.isPreparingImport) {
      this.showImportPreview = false;
      this.vm.clearImport();
      this.toast($r('app.string.uigf_local_change'));
    }
    this.reloadData();
  }

  onDisplaySettingsChanged(): void {
    if (this.pageActive && !this.vm.isRefreshing) { this.reloadData(); }
  }

  /** 手机页签可能已挂载。来自首页的选档只影响当前浏览，不改写默认档案和登录账号。 */
  onArchiveRequested(): void {
    if (!this.pageActive || this.transferOnly || this.requestedArchiveUid.length === 0) { return; }
    if (this.vm.isRefreshing || this.vm.isTransferring || this.showImportPreview || this.showExportOptions) {
      this.onArchiveOpened(this.requestedArchiveUid);
      this.toast($r('app.string.wish_archive_busy'));
      return;
    }
    this.reloadData();
  }

  onArchiveDataChanged(): void {
    // 本页的导入、删除和网络刷新都会在提交后自行重读。
    if (this.pageActive && !this.vm.isRefreshing && !this.vm.isTransferring) { this.reloadData(); }
  }

  private onLocaleChanged(): void {
    if (!this.pageActive || this.transferOnly) { return; }
    this.localePending = true;
    this.metadataSequence++;
    this.metadataRunning = false;
    this.historyGeneration++;
    this.historyLoadedFor = -1;
    this.historyLoading = false;
    this.historyError = '';
    this.allowHistoryBanner = false;
    this.resumeLocale();
  }

  /** Changes during a native picker, import or archive switch belong to the eventual selected archive. */
  private resumeLocale(): void {
    if (!this.displayVisible() || this.initialReadPending || this.archiveLoading || this.metadataRunning ||
      this.loadFailed || this.vm.isTransferring || this.vm.isRefreshing) { return; }
    if (this.localePending || this.appliedLocaleVersion !== this.localeVersion) {
      this.loadDisplayMetadata(this.localePending);
    }
  }

  private async loadDisplayMetadata(reloadStats: boolean = false): Promise<void> {
    if (!this.displayVisible()) { return; }
    this.metadataRunning = true;
    const sequence: number = ++this.metadataSequence;
    const epoch: number = this.pageEpoch;
    const localeVersion: number = this.localeVersion;
    const current: () => boolean = (): boolean => this.displayVisible() && sequence === this.metadataSequence &&
      (!reloadStats || (epoch === this.pageEpoch && !this.archiveLoading && !this.vm.isTransferring && !this.vm.isRefreshing));
    try {
      try {
        await WikiMetaService.ensureIconMaps();
        if (!current()) { return; }
        await WikiMetaService.ensureBeyondItemMaps();
      } catch (_) {
        Logger.warn(GACHA_TAG, 'optional display metadata unavailable');
      }
      if (!current() || this.loadFailed) { return; }
      let periods: GachaHistorySnapshot | undefined = undefined;
      if (reloadStats) {
        const selection: number = this.poolSelectionRequest;
        periods = await this.vm.reloadStats(current, this.pivotIndex === 1);
        if (!current() || (!periods && this.vm.currentArchiveId > 0)) { return; }
        if (selection === this.poolSelectionRequest) { this.invalidatePoolSelection(); }
      }
      this.appliedLocaleVersion = localeVersion;
      this.localePending = false;
      this.syncAll();
      if (reloadStats && this.pivotIndex === 1) { this.loadHistoryWishes(false, periods); }
    } catch (_) {
      if (current()) {
        this.initialized = false;
        this.loadFailed = true;
      }
    } finally {
      if (sequence === this.metadataSequence) {
        this.metadataRunning = false;
        if (this.localePending) { this.resumeLocale(); }
      }
    }
  }

  /** 登录只影响自动鉴权刷新，不关闭本地归档。 */
  onLoginStateChanged(): void {
    this.onRefreshOwnerChanged();
    this.showImportPreview = false;
    this.showExportOptions = false;
    this.vm.clearImport();
    this.vm.exportUids = [];
    if (this.pageActive) { this.reloadData(); }
  }

  onUidChanged(): void {
    this.onRefreshOwnerChanged();
    this.showImportPreview = false;
    this.showExportOptions = false;
    this.vm.clearImport();
    this.vm.exportUids = [];
    if (this.pageActive) { this.reloadData(); }
  }

  private resetLocalView(): void {
    if (this.localePending) {
      this.metadataSequence++;
      this.metadataRunning = false;
    }
    this.invalidatePoolSelection();
    this.historyGeneration++;
    this.historyLoading = false;
    this.historyLoadedFor = -1;
    this.historyWishes = [];
    this.historySelection = '';
    this.historyError = '';
    this.poolCards = [];
    this.avatarRows.update([], this.appliedLocaleVersion);
    this.weaponRows.update([], this.appliedLocaleVersion);
    this.historySource.notifyDataReload([]);
  }

  private failArchiveRead(): void {
    this.archiveLoading = false;
    this.initialized = false;
    this.loadFailed = true;
    this.resetLocalView();
  }

  private publishArchive(): void {
    if (this.vm.savedPendingRead) { this.failArchiveRead(); return; }
    // The queued locale pass publishes these same records. Avoid mounting the old-language rows first.
    if (this.localePending) { this.resumeLocale(); return; }
    this.syncAll();
    this.resumeLocale();
    if (this.pivotIndex === 1) { this.loadHistoryWishes(); }
  }

  /** 无论是否登录都装载本地；退出登录不能把旧的存储 UID 当作刷新凭据。 */
  reloadData(): void {
    if (this.initialReadPending && !this.displayVisible()) { return; }
    if (this.showExportOptions) {
      // A refreshed owner list must never leave the old checkboxes bound to different archive IDs.
      this.showExportOptions = false;
      this.vm.cancelExport();
      this.vm.exportUids = [];
      this.toast($r('app.string.uigf_local_change'));
    }
    const epoch: number = ++this.pageEpoch;
    const requested: string = this.transferOnly ? '' : this.requestedArchiveUid;
    if (requested.length > 0) {
      this.closeUrlInput();
      this.beyondMode = false;
      this.pivotIndex = 0;
      this.vm.currentPoolType = GachaType.AVATAR_EVENT;
      this.refreshResult = undefined;
    }
    this.loadFailed = false;
    this.initialized = false;
    this.archiveLoading = true;
    this.resetLocalView();
    this.vm.load(this.isLoggedIn ? this.currentUid : '', requested, !this.transferOnly).then(() => {
      if (!this.pageActive || epoch !== this.pageEpoch) { return; }
      this.archiveLoading = false;
      if (requested.length > 0) {
        this.onArchiveOpened(requested);
        if (this.vm.currentUid !== requested) { this.toast($r('app.string.wish_archive_gone')); }
      }
      this.initialized = true;
      if (this.transferOnly) { return; }
      this.publishArchive();
    }).catch((): void => {
      if (this.pageActive && epoch === this.pageEpoch) {
        // Preserve a requested home-card UID until a successful read consumes it.
        this.failArchiveRead();
        Logger.warn(GACHA_TAG, 'local archive load failed');
      }
    });
  }

  private archiveOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (const archive of this.vm.archives) {
      const option: SelectOption = { value: archive.uid };
      options.push(option);
    }
    return options;
  }

  private currentArchiveIndex(): number {
    return this.vm.archives.findIndex((archive: GachaArchive): boolean =>
      archive.id === this.vm.currentArchiveId && archive.uid === this.vm.currentUid);
  }

  /** A native picker or menu can outlive a reload, including a restore with identical row IDs. */
  private archiveControlOwner(): () => boolean {
    const epoch: number = this.pageEpoch;
    const revision: number = this.dataVersion;
    const restored: number = this.restoreVersion;
    const archives: GachaArchive[] = this.vm.archives;
    const id: number = this.vm.currentArchiveId;
    const uid: string = this.vm.currentUid;
    const beyond: boolean = this.beyondMode;
    const idle: boolean = !this.vm.isRefreshing && !this.vm.isTransferring;
    return (): boolean => idle && this.displayVisible() && !this.loadFailed && !this.archiveLoading &&
      !this.vm.isRefreshing && !this.vm.isTransferring && !this.showImportPreview && !this.showExportOptions &&
      epoch === this.pageEpoch && revision === this.dataVersion && restored === this.restoreVersion &&
      archives === this.vm.archives && id === this.vm.currentArchiveId && uid === this.vm.currentUid &&
      beyond === this.beyondMode;
  }

  private archiveSelection(): (index: number, value: string) => void {
    const current: () => boolean = this.archiveControlOwner();
    const archives: GachaArchive[] = this.vm.archives;
    return (index: number, value: string): void => {
      if (!current() || !Number.isInteger(index) || index < 0 || index >= archives.length) { return; }
      const target: GachaArchive = archives[index];
      if (target.uid === value && target.id !== this.vm.currentArchiveId) { this.chooseLocalArchive(target.id); }
    };
  }

  private async chooseLocalArchive(id: number): Promise<void> {
    if (!this.pageActive || this.archiveLoading || this.vm.isRefreshing || this.vm.isTransferring) { return; }
    const epoch: number = ++this.pageEpoch;
    this.closeUrlInput();
    this.showImportPreview = false;
    this.showExportOptions = false;
    this.archiveLoading = true;
    this.initialized = false;
    this.resetLocalView();
    try {
      await this.vm.selectArchive(id);
      if (!this.pageActive || epoch !== this.pageEpoch) { return; }
      this.archiveLoading = false;
      this.initialized = true;
      this.loadFailed = false;
      this.publishArchive();
    } catch (_) {
      if (this.pageActive && epoch === this.pageEpoch) { this.failArchiveRead(); }
    }
  }

  private async removeLocalArchive(): Promise<void> {
    const archiveId: number = this.vm.currentArchiveId;
    const uid: string = this.vm.currentUid;
    const reviewed: GachaArchive | undefined = this.vm.archives.find((row: GachaArchive): boolean =>
      row.id === archiveId && row.uid === uid);
    const current: () => boolean = this.archiveControlOwner();
    if (!current() || !reviewed || archiveId <= 0 || !uid) { return; }
    let epoch: number = this.pageEpoch;
    try {
      const choice: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
        systemMaterial: UiSurface.dialogMaterial(),
        title: $r('app.string.wish_delete_title', uid),
        message: $r('app.string.wish_delete_body'),
        buttons: [
          { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
          { text: $r('app.string.ui_account_insights_delete'), color: $r('app.color.danger') },
        ],
      }).catch((): undefined => undefined);
      if (choice?.index !== 1 || !current()) { return; }
      epoch = ++this.pageEpoch;
      this.vm.clearImport();
      await this.vm.deleteCurrentArchive(reviewed);
      if (!this.pageActive || epoch !== this.pageEpoch) { return; }
      this.showExportOptions = false;
      this.showImportPreview = false;
      this.refreshResult = undefined;
      this.resetLocalView();
      this.publishArchive();
    } catch (e) {
      if (this.pageActive && epoch === this.pageEpoch) {
        this.resumeLocale();
        this.toast($r('app.string.wish_delete_error', (e as Error).message));
      }
    }
  }

  private archiveActions(): MenuElement[] {
    const current: () => boolean = this.archiveControlOwner();
    const guarded = (run: () => void): (() => void) => {
      return (): void => { if (current()) { run(); } };
    };
    const idle: boolean = !this.vm.isRefreshing && !this.vm.isTransferring;
    const actions: MenuElement[] = [
      { value: $r('app.string.uigf_import'), enabled: idle, action: guarded((): void => { this.uigfImport(); }) },
      { value: $r('app.string.uigf_export'), enabled: idle && this.vm.archives.length > 0,
        action: guarded((): void => { this.prepareUigfExport(); }) },
      { value: $r('app.string.wish_url_menu'), enabled: idle, action: guarded((): void => {
        if (this.showUrlInput) { this.closeUrlInput(); } else { this.showUrlInput = true; }
      }) },
      { value: this.vm.fullRefresh ? $r('app.string.ui_gacha_full_refresh_selected') : $r('app.string.ui_gacha_full_refresh'),
        enabled: idle, action: guarded((): void => { this.vm.fullRefresh = !this.vm.fullRefresh; }) },
      { value: $r('app.string.ui_ai_insights'), enabled: idle,
        action: guarded((): void => { this.getUIContext().getRouter().pushUrl({ url: 'pages/AccountInsightsPage' }); }) },
      { value: $r('app.string.ui_settings_delete_wish_archive'), enabled: idle && this.vm.currentArchiveId > 0,
        action: guarded((): void => { this.removeLocalArchive(); }) },
    ];
    if (!this.isLoggedIn) {
      actions.push({ value: $r('app.string.wish_online_login'), enabled: idle,
        action: guarded((): void => { this.getUIContext().getRouter().pushUrl({ url: 'pages/LoginPage' }); }) });
    }
    if (idle && this.refreshResult?.hasPoolResults()) {
      const ticket: number = this.refreshTicket;
      actions.push({ value: $r('app.string.wish_result'), action: guarded((): void => {
        if (ticket === this.refreshTicket) { this.showProgressDetail = !this.showProgressDetail; }
      }) });
    }
    if (!this.beyondMode) {
      actions.push({ value: $r('app.string.ui_gacha_pivot_statistics'), enabled: idle,
        action: guarded((): void => { this.selectPivot(5); }) });
    }
    return actions;
  }

  private retireRefresh(): void {
    this.refreshTicket++;
    if (this.refreshTimer >= 0) { clearTimeout(this.refreshTimer); this.refreshTimer = -1; }
    this.refreshVisible = false;
    this.progressFrame = new WishRefreshFrame();
    this.refreshLocale = -1;
    this.projectedProgress = undefined;
    this.showProgressDetail = false;
    this.refreshResult = undefined;
  }

  private onRefreshOwnerChanged(): void {
    this.closeUrlInput();
    if (this.vm.isRefreshing) { this.vm.invalidateRequests(); }
    this.retireRefresh();
  }

  private async refreshAccount(): Promise<void> { await this.runRefresh(false, 0); }

  private async retryPool(gachaType: number): Promise<void> { await this.runRefresh(false, gachaType); }

  private async submitUrlImport(): Promise<void> { await this.runRefresh(true, 0); }

  private async runRefresh(manual: boolean, pool: number): Promise<void> {
    if (!this.displayVisible() || this.archiveLoading || this.loadFailed || this.vm.isRefreshing || this.vm.isTransferring) { return; }
    if (!manual && (!this.isLoggedIn || !this.vm.gameAccountUid)) {
      this.toast($r('app.string.wish_default_role'));
      return;
    }
    const epoch: number = this.pageEpoch;
    const full: boolean = this.vm.fullRefresh;
    const types: number[] = pool > 0 ? [pool] : (this.beyondMode ? GachaType.BEYOND_ORDER : GachaType.QUERY_ORDER);
    this.retireRefresh();
    const ticket: number = this.refreshTicket;
    const initial: WishRefreshFrame = new WishRefreshFrame();
    initial.ticket = ticket;
    initial.manual = manual;
    initial.full = full;
    initial.pool = pool;
    this.progressFrame = initial;
    this.refreshVisible = true;
    const link: string = manual ? this.urlInput : '';
    this.closeUrlInput();
    const ok: boolean = manual ? await this.vm.importByUrl(link, types) : await this.vm.refresh(types);
    if (!this.pageActive || ticket !== this.refreshTicket) { return; }
    if (epoch !== this.pageEpoch) { this.retireRefresh(); return; }
    this.resultWasFull = full;
    // Never offer a logged-in retry for records imported through a different role's link.
    if (!manual) { this.refreshResult = this.vm.progress; }
    this.finishRefresh(ok, ticket);
    if (ok || this.vm.progress.fetchedCount > 0 || this.vm.savedPendingRead) {
      this.resetLocalView();
      this.publishArchive();
    } else { this.resumeLocale(); }
  }

  private finishRefresh(ok: boolean, ticket: number): void {
    const previous: WishRefreshFrame = this.progressFrame;
    const progress: RefreshProgress = this.vm.progress;
    const stopped: boolean = progress.cancelled || previous.stage === 'stopping';
    const frame: WishRefreshFrame = new WishRefreshFrame();
    frame.ticket = ticket;
    frame.pool = progress.currentPoolType || previous.pool;
    frame.saved = progress.fetchedCount;
    frame.full = previous.full;
    frame.manual = previous.manual;
    frame.stage = ok ? 'success' : (stopped ? 'cancelled' : 'failure');
    if (ok) { frame.items = previous.items; }
    if (!ok && !stopped) {
      const message: string = progress.error || this.vm.message;
      if (message.includes('元数据') || message.includes('物品 ID')) { frame.failure = 'metadata'; }
      else if (message.includes('UID') || message.includes('归档不一致')) { frame.failure = 'owner'; }
      else if (frame.manual && (message.includes('authkey') || message.includes('URL'))) { frame.failure = 'link'; }
    }
    this.projectedProgress = undefined;
    this.progressFrame = frame;
    if (!this.displayVisible()) { this.refreshVisible = false; return; }
    if (frame.stage !== 'failure') {
      this.refreshTimer = setTimeout((): void => {
        if (ticket !== this.refreshTicket) { return; }
        this.refreshTimer = -1;
        // Retain the final grid for the native exit transition. The next operation replaces it.
        this.refreshVisible = false;
      }, 850);
    }
  }

  private refreshAction(action: string, ticket: number): void {
    if (!this.displayVisible() || !this.refreshVisible || this.refreshTicket !== ticket) { return; }
    const frame: WishRefreshFrame = this.progressFrame;
    if (this.vm.isRefreshing) {
      if (action === 'cancel' && frame.stage === 'loading') {
        const stopping: WishRefreshFrame = new WishRefreshFrame();
        stopping.ticket = ticket;
        stopping.stage = 'stopping';
        stopping.manual = frame.manual;
        stopping.full = frame.full;
        stopping.pool = frame.pool;
        this.progressFrame = stopping;
        this.vm.cancelRefresh();
      }
      return;
    }
    this.refreshVisible = false;
    if (action !== 'retry' || frame.stage !== 'failure') { return; }
    if (frame.manual) { this.showUrlInput = true; }
    else if (frame.pool > 0) { this.retryPool(frame.pool); }
    else { this.refreshAccount(); }
  }

  private dismissRefresh(ticket: number): (action: DismissContentCoverAction) => void {
    return (action: DismissContentCoverAction): void => {
      if (ticket !== this.refreshTicket || !this.refreshVisible) { return; }
      if (this.vm.isRefreshing) { this.refreshAction('cancel', ticket); return; }
      this.refreshAction('close', ticket);
      action.dismiss();
    };
  }

  /** Per-pool counts live behind the explicit results menu. They never obscure the current archive. */
  showRefreshResult(): boolean {
    return this.showProgressDetail && !this.vm.isRefreshing && !this.vm.isTransferring &&
      this.refreshResult !== undefined && this.refreshResult.hasPoolResults();
  }

  dismissRefreshResult(): void { this.showProgressDetail = false; }

  private resultOrEmpty(): RefreshProgress {
    return this.refreshResult !== undefined ? this.refreshResult : new RefreshProgress();
  }

  /** 同步历史列表数据源 */
  syncHistorySource(): void {
    this.historySource.notifyDataReload(this.vm.items);
  }

  /** Project one accepted server page, looking up repeated items only once for that page. */
  syncProgress(): void {
    if (!this.refreshVisible || !this.vm.isRefreshing || !this.displayVisible() ||
      this.progressFrame.stage !== 'loading') { return; }
    const progress: RefreshProgress = this.vm.progress;
    if (!progress.running) { return; }
    const prior: WishRefreshFrame = this.progressFrame;
    if (this.projectedProgress === progress && this.refreshLocale === this.appliedLocaleVersion) { return; }
    const frame: WishRefreshFrame = new WishRefreshFrame();
    frame.ticket = this.refreshTicket;
    frame.pool = progress.currentPoolType;
    frame.page = progress.pageNumber;
    frame.full = prior.full;
    frame.manual = prior.manual;
    const art: Map<string, GachaItemIcon> = new Map<string, GachaItemIcon>();
    const titles: Map<string, string> = new Map<string, string>();
    for (let index: number = 0; index < progress.recentItems.length; index++) {
      const row: RecentGachaItem = progress.recentItems[index];
      const id: string = row.itemId > 0 ? String(row.itemId) : row.itemType + ':' + row.name;
      if (!art.has(id)) {
        art.set(id, this.itemIcon(row.itemId, row.name, row.itemType));
        titles.set(id, this.displayItemName(row.itemId, row.name, row.itemType) || row.name);
      }
      const icon: GachaItemIcon | undefined = art.get(id);
      const item: WishPreviewItem = new WishPreviewItem();
      item.title = titles.get(id) ?? row.name;
      const first: number = item.title.trim().codePointAt(0) ?? 0;
      item.initial = first > 0 ? String.fromCodePoint(first) : '★';
      item.category = icon?.category ?? '';
      item.icon = icon?.name ?? '';
      item.rank = row.rank;
      item.count = row.count;
      item.key = `${frame.ticket}:${frame.pool}:${frame.page}:${index}:${row.recordId}:${this.appliedLocaleVersion}:` +
        `${item.rank}:${item.count}:${item.category}:${item.icon}:${item.title}`;
      frame.items.push(item);
    }
    this.projectedProgress = progress;
    this.refreshLocale = this.appliedLocaleVersion;
    this.progressFrame = frame;
  }

  /** 同步全部统计/历史快照到页面状态（@State 直接驱动） */
  syncAll(): void {
    this.syncPoolCards();
    this.syncCounts();
    this.syncProgress();
    this.syncHistorySource();
  }

  /** 全归档统计已由 ViewModel 聚合，切换卡池不会重复计数或丢失三星。 */
  syncCounts(): void {
    this.avatarRows.update(this.vm.stats.avatars, this.appliedLocaleVersion);
    this.weaponRows.update(this.vm.stats.weapons, this.appliedLocaleVersion);
  }

  /** 按 vm.stats.pools 整体重建池卡片快照：每个字段同源，杜绝匹配不到/字段错配 */
  syncPoolCards(): void {
    const cards: PoolCardData[] = [];
    const pools: PoolStatistics[] = this.vm.stats.pools;
    const showEmpty: boolean = PreferencesStore.getBool(PreferencesStore.KEY_GACHA_EMPTY_OVERVIEW, false);
    // 按 Windows PivotOverview 中统计卡的布局顺序显示。
    const order: number[] = this.beyondMode ? GachaType.BEYOND_ORDER
      : [GachaType.AVATAR_EVENT, GachaType.WEAPON_EVENT, GachaType.PERMANENT, GachaType.CHRONICLE, GachaType.NOVICE];
    for (const type of order) {
      const pool: PoolStatistics | undefined = pools.find((entry: PoolStatistics): boolean => entry.gachaType === type);
      if (pool === undefined || (pool.totalCount <= 0 && !showEmpty)) {
        continue;
      }
      const card: PoolCardData = new PoolCardData();
      card.gachaType = pool.gachaType;
      card.typeName = pool.typeName;
      card.totalCount = pool.totalCount;
      card.fiveCount = pool.fiveStarCount;
      card.fourCount = pool.fourStarCount;
      card.threeCount = pool.threeStarCount;
      card.otherCount = pool.otherStarCount;
      card.sinceLastFive = pool.sinceLastFive;
      card.sinceLastFour = pool.sinceLastFour;
      card.sinceLastThree = pool.sinceLastThree;
      card.avgOrange = pool.averageOrangePull;
      card.avgUpOrange = pool.averageUpOrangePull;
      card.avgPurple = pool.averagePurplePull;
      card.longest = type === GachaType.UGC_STANDARD ? pool.maxPurplePull : pool.maxOrangePull;
      card.shortest = type === GachaType.UGC_STANDARD ? pool.minPurplePull : pool.minOrangePull;
      card.hasUnverifiedUp = pool.hasUnverifiedUp;
      card.startDate = pool.startDate;
      card.endDate = pool.endDate;
      card.isCurrent = pool.gachaType === this.vm.currentPoolType;
      card.hasUpMark = pool.hasUpMark;
      card.summaryItems = pool.summaryItems;
      card.combinedItems = pool.combinedItems;
      card.revision = this.vm.stats.revision;
      card.archiveId = this.vm.stats.archiveId;
      card.combined = this.showsCombined(card.gachaType);
      card.list = this.isPoolListView(card);
      card.source = new LazyProjection<WishSummaryItem, GachaSummaryCellData>(this.visibleSummaryItems(card),
        (pull: WishSummaryItem): GachaSummaryCellData => this.cellData(card, pull));
      card.key = `${GachaLogPage.cardKey(card)}_${this.appliedLocaleVersion}`;
      cards.push(card);
      Logger.info(GACHA_TAG, `card ${pool.typeName}: total=${card.totalCount} ` +
        `5star=${card.fiveCount} 4star=${card.fourCount} since=${card.sinceLastFive} ` +
        `min=${card.shortest} max=${card.longest} current=${card.isCurrent}`);
    }
    this.poolCards = cards;
    Logger.info(GACHA_TAG, `syncPoolCards current=${this.vm.currentPoolType} cards=${cards.length}`);
  }

  /** 每个发布的统计快照都有独立版本号。切池无需序列化所有出货明细。 */
  private static cardKey(card: PoolCardData): string {
    return `${card.archiveId}:${card.revision}:${card.gachaType}:${card.isCurrent}:${card.combined}:${card.list}`;
  }

  private widePoolCardWidth(): number {
    const count: number = Math.max(1, this.poolCards.length);
    const viewport: number = this.areaWidth - 2 * POOL_VIEW_INSET;
    // Four 44-vp header controls and their spacing still leave room for the pool title at 272 vp.
    // Fit all cards in the pane when possible. Otherwise keep the desktop width for horizontal browsing.
    const fitted: number = Math.floor((viewport - (count - 1) * POOL_CARD_GAP) / count);
    return fitted >= POOL_COMPACT_CARD_WIDTH ? fitted : POOL_MIN_CARD_WIDTH;
  }

  /** 该池统计详情是否已折叠（对齐 Windows Expander：默认展开，仅折叠统计详情） */
  private isPoolCollapsed(card: PoolCardData): boolean {
    return this.poolCollapsed.indexOf(card.gachaType) >= 0;
  }

  /** 卡头 Chevron 点击：每卡独立切换（初始展开） */
  private togglePoolDetail(card: PoolCardData): void {
    const next: number[] = [];
    let removed: boolean = false;
    for (let i = 0; i < this.poolCollapsed.length; i++) {
      if (this.poolCollapsed[i] === card.gachaType) {
        removed = true;
      } else {
        next.push(this.poolCollapsed[i]);
      }
    }
    if (!removed) {
      next.push(card.gachaType);
    }
    this.poolCollapsed = next;
  }

  /** 池记录视图持久化键（复刻 Windows：Control.PanelSelector.StatisticsCard.SummaryList{池类型}） */
  private static listViewKey(gachaType: number): string {
    return `Control.PanelSelector.StatisticsCard.SummaryList${gachaType}`;
  }

  /** 启动时装载各池视图记忆（缺省 = 方块视图，对齐 Windows 默认 OrangeGrid） */
  private loadPoolViewModes(): void {
    const list: number[] = [];
    if (PreferencesStore.isReady()) {
      const types: number[] = GachaType.QUERY_ORDER.concat(GachaType.BEYOND_ORDER);
      for (const t of types) {
        if (PreferencesStore.getBool(GachaLogPage.listViewKey(t), false)) {
          list.push(t);
        }
      }
    }
    this.poolViewList = list;
  }

  /** 该池是否列表视图 */
  private isPoolListView(card: PoolCardData): boolean {
    return this.poolViewList.indexOf(card.gachaType) >= 0;
  }

  /** 切换池记录视图并保存布局。 */
  private setPoolListView(gachaType: number, isList: boolean): void {
    const next: number[] = [];
    for (const t of this.poolViewList) {
      if (t !== gachaType) {
        next.push(t);
      }
    }
    if (isList) {
      next.push(gachaType);
    }
    this.poolViewList = next;
    this.syncPoolCards();
    if (PreferencesStore.isReady()) {
      PreferencesStore.setBool(GachaLogPage.listViewKey(gachaType), isList);
    }
  }

  /** 是否展示 UP 平均抽数列。 */
  private static poolHasUp(gachaType: number): boolean {
    return gachaType === GachaType.AVATAR_EVENT || gachaType === GachaType.WEAPON_EVENT ||
      gachaType === GachaType.UGC_AVATAR_EVENT;
  }

  /** 内容宽度决定祈愿总览断点。 */
  onPoolAreaChange(widthVp: number, heightVp: number): void {
    if (!Number.isFinite(widthVp) || widthVp <= 0) { return; }
    this.areaWidth = widthVp;
    if (Number.isFinite(heightVp) && heightVp > 0) { this.areaHeight = heightVp; }
    this.isWide = widthVp >= POOL_SINGLE_COLUMN_VP;
  }

  toast(msg: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1800 });
  }

  private static itemType(itemType: string): string {
    switch (itemType.trim().toLowerCase()) {
      case 'weapon':
      case '武器': return '武器';
      case 'avatar':
      case 'character':
      case '角色': return '角色';
      default: return itemType;
    }
  }

  private displayItemName(id: number, name: string, itemType: string): string {
    return WikiMetaService.displayNameOfItem(id, GachaLogPage.cleanName(name), GachaLogPage.itemType(itemType));
  }

  private poolLabelText(type: number): string {
    const label: ResourceStr = gachaRecordPoolLabel(type);
    if (typeof label === 'string') { return label; }
    return this.getUIContext().getHostContext()?.resourceManager.getStringSync(label.id) ?? GachaType.nameOf(type);
  }

  private itemIcon(id: number, name: string, itemType: string): GachaItemIcon {
    const normalized: string = GachaLogPage.itemType(itemType);
    const clean: string = GachaLogPage.cleanName(name);
    if (id > 0) {
      const beyond: string = WikiMetaService.iconOfBeyondId(id);
      if (beyond.length > 0) { return new GachaItemIcon('BeyondItemIcon', beyond); }
      const avatar: string = WikiMetaService.iconOfAvatar(id);
      if (avatar.length > 0) { return new GachaItemIcon('AvatarIcon', avatar); }
      const weapon: string = WikiMetaService.iconOfWeapon(id);
      if (weapon.length > 0) { return new GachaItemIcon('EquipIcon', weapon); }
    }
    const weapon: string = WikiMetaService.iconOfWeaponName(clean);
    const avatar: string = WikiMetaService.iconOfAvatarName(clean);
    if (weapon.length > 0 && (normalized === '武器' || avatar.length === 0)) {
      return new GachaItemIcon('EquipIcon', weapon);
    }
    if (avatar.length > 0) { return new GachaItemIcon('AvatarIcon', avatar); }
    const beyond: string = WikiMetaService.iconOfBeyondName(clean);
    if (beyond.length > 0) { return new GachaItemIcon('BeyondItemIcon', beyond); }
    return new GachaItemIcon(normalized === '武器' ? 'EquipIcon' : 'AvatarIcon', '');
  }

  private displayItemType(item: GachaItem): string {
    const type: string = GachaLogPage.itemType(item.itemType);
    if (type.length > 0) { return type; }
    const icon: GachaItemIcon = this.itemIcon(item.itemId, item.name, item.itemType);
    if (icon.name.length === 0) { return '—'; }
    switch (icon.category) {
      case 'EquipIcon': return '武器';
      case 'BeyondItemIcon': return '颂愿物品';
      default: return '角色';
    }
  }

  private itemTypeLabel(item: GachaItem): ResourceStr {
    const type: string = this.displayItemType(item);
    if (type === '角色') { return $r('app.string.ui_gacha_pivot_avatar'); }
    if (type === '武器') { return $r('app.string.ui_gacha_pivot_weapon'); }
    if (type === '颂愿物品') { return $r('app.string.wish_beyond_item'); }
    return type;
  }

  private static pullColor(rank: number): Resource {
    if (rank === 5) { return $r('app.color.five_star'); }
    return rank === 4 ? $r('app.color.four_star') : $r('app.color.three_star');
  }

  private static averageText(value: number): string {
    return value.toFixed(2);
  }

  private static countText(count: number, total: number): string {
    const percent: number = total > 0 ? count * 100 / total : 0;
    return `${count} [${percent.toFixed(2)}%]`;
  }

  private showsCombined(gachaType: number): boolean {
    return this.showCombinedAvatarPulls && gachaType === GachaType.AVATAR_EVENT;
  }

  private visibleSummaryItems(card: PoolCardData): WishSummaryItem[] {
    if (!this.showsCombined(card.gachaType)) { return card.summaryItems; }
    return card.combinedItems;
  }

  private summaryPullCount(gachaType: number, pull: WishSummaryItem): number {
    return this.showsCombined(gachaType) && pull.isUp && pull instanceof FiveStarDetail
      ? pull.totalCyclePull : pull.lastPull;
  }

  private summaryThreshold(gachaType: number, pull: WishSummaryItem): number {
    // 颂愿摘要包含不同星级，进度分母须与该条记录的同星级间隔对应。
    if (pull.rankType === 3) { return GachaPoolRules.threeStarThreshold(gachaType); }
    if (pull.rankType === 4) { return GachaPoolRules.fourStarThreshold(gachaType); }
    if (pull.rankType !== 5) { return 0; }
    const threshold: number = GachaPoolRules.fiveStarThreshold(gachaType);
    if (!this.showsCombined(gachaType) || !pull.isUp) { return threshold; }
    return pull instanceof FiveStarDetail && pull.totalCyclePull > 0 ? threshold * 2 : 0;
  }

  private summaryItemKey(gachaType: number, pull: WishSummaryItem): string {
    return `${pull.gachaId}_${pull.rankType}_${this.appliedLocaleVersion}_${this.showsCombined(gachaType)}`;
  }

  /** 清洗抽卡记录名：剔除星级符号/空格（★/◆/空格），对齐元数据名字做 icon 映射 */
  private static cleanName(raw: string): string {
    if (raw.length === 0) {
      return raw;
    }
    let s: string = raw;
    if (s.startsWith('★ ') || s.startsWith('◆ ') || s.startsWith('♢ ')) {
      s = s.substring(2);
    }
    s = s.trim();
    return s;
  }

  @Builder
  poolTabs() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.beyondMode ? GachaType.BEYOND_ORDER : GachaType.QUERY_ORDER, (type: number) => {
          Text(gachaPoolLabel(type))
            .fontSize(12)
            .fontColor(this.vm.currentPoolType === type ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(6)
            .backgroundColor(this.vm.currentPoolType === type ? $r('app.color.nav_selected') : $r('app.color.card_inner_tint'))
            .border({ width: 1, color: $r('app.color.card_stroke') })
            .constraintSize({ minWidth: 56, minHeight: 44 })
            .enabled(!this.vm.isRefreshing && !this.vm.isTransferring)
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              this.selectPool(type);
            })
        }, (type: number) => `${type}`)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Auto)
    .fadingEdge(true, UiSurface.scrollEdge(true))
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(44)
  }

  /** 颂愿（千星奇域）模式切换。 */
  @Builder
  beyondToggleChip() {
    Button() {
      Row({ space: 4 }) {
        Text('✦').fontSize(15).fontColor(this.beyondMode ? $r('app.color.app_primary_text') : $r('app.color.text_secondary'))
        if (this.isWide) {
          Text($r('app.string.ui_gacha_log_switch_to_beyond_gacha_mode_header'))
            .fontSize(13).fontColor($r('app.color.text_primary')).maxLines(1)
        }
      }
    }
      .type(ButtonType.Normal).buttonStyle(ButtonStyleMode.NORMAL)
      .constraintSize({ minHeight: 44, minWidth: 44 })
      .accessibilityText($r('app.string.ui_gacha_log_switch_to_beyond_gacha_mode_header'))
      .accessibilityDescription(this.beyondMode ? $r('app.string.ui_option_selected') : $r('app.string.ui_option_unselected'))
      .enabled(!this.vm.isRefreshing && !this.vm.isTransferring)
      .padding({ left: this.isWide ? 8 : 0, right: this.isWide ? 8 : 0 })
      .borderRadius(6)
      .backgroundColor(this.beyondMode ? $r('app.color.nav_selected') : Color.Transparent)
      .hoverEffect(HoverEffect.Highlight)
      .onClick(() => {
        this.toggleBeyondMode();
      })
  }

  /** 切换颂愿模式：换默认选中池并重建快照 */
  toggleBeyondMode(): void {
    if (!this.pageActive || this.vm.isRefreshing || this.vm.isTransferring) { return; }
    this.beyondMode = !this.beyondMode;
    // 颂愿模式仅保留总览页签（PivotBeyondModeBehavior 语义）：离开颂愿时也先回到总览
    if (this.pivotIndex !== 0) { this.pivotIndex = 0; }
    const target: number = this.beyondMode ? GachaType.UGC_STANDARD : GachaType.AVATAR_EVENT;
    this.selectPool(target);
  }

  /**
   * 保底进度条单元（对齐 Windows CardProgressBar：底层通栏 Progress + 上层文字块，MinHeight 32）。
   * slot：0=五星 1=四星 2=三星；数值在渲染期按 gachaType 从 poolCards 读卡（多参 @Builder 传可变数值内部 UI 不刷新，见 AGENTS.md）。
   * 对齐关键：数值文本 layoutWeight(1) + 居中，占满剩余宽度——位数不影响布局。
   * 两个栏位在 Row 内平分宽度，垫数栏按内容确定高度。
   */
  // @Builder 内禁局部变量声明（ArkTS）：数值经私有方法在渲染期直读，不得先取 const 再用
  // 对齐 Windows CardProgressBar：轨道 32 高、填充与外框同值 4 圆角（小曲率矩形），
  // 填充自绘平铺（不用 Progress 直角端头），数值置于右半区居中。
  @Builder
  guaranteeBar(gachaType: number, slot: number) {
    if (this.guaranteeBarVisible(gachaType, slot)) {
      Stack({ alignContent: Alignment.Center }) {
        Row() {
          Blank()
            .width(`${this.guaranteeFillPercent(gachaType, slot)}%`).height('100%')
            .backgroundColor(this.guaranteeColorOf(slot)).opacity(0.2)
            .borderRadius(4)
        }.width('100%').height('100%')
        Row({ space: 4 }) {
          Text(this.guaranteeLabelOf(slot)).fontSize(11).fontColor(this.guaranteeTextOf(slot)).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            Text(`${this.sinceOfType(gachaType, slot)}`).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.guaranteeTextOf(slot)).maxLines(1)
          }.layoutWeight(1).justifyContent(FlexAlign.Center)
        }.width('100%').padding({ left: 7, right: 7 }).alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1).height(32).borderRadius(4).clip(true)
      .border({ width: 1, color: $r('app.color.card_stroke') })
      .accessibilityText(this.guaranteeLabelOf(slot)).accessibilityDescription(this.guaranteeDescOfType(gachaType, slot))
    }
  }

  /** 填充占比（百分比，夹取 0..100；保底阈值为 0 时回退 0） */
  private guaranteeFillPercent(gachaType: number, slot: number): number {
    const total: number = this.guaranteeOfType(gachaType, slot);
    if (total <= 0) { return 0; }
    const value: number = Math.min(this.sinceOfType(gachaType, slot), total);
    return Math.max(0, Math.min(100, value * 100 / total));
  }

  private cardOfType(gachaType: number): PoolCardData | undefined {
    return this.poolCards.find((c: PoolCardData): boolean => c.gachaType === gachaType);
  }

  private guaranteeOf(card: PoolCardData, slot: number): number {
    if (slot === 0) { return GachaPoolRules.fiveStarThreshold(card.gachaType); }
    if (slot === 1) { return GachaPoolRules.fourStarThreshold(card.gachaType); }
    return GachaPoolRules.threeStarThreshold(card.gachaType);
  }

  private sinceOf(card: PoolCardData, slot: number): number {
    if (slot === 0) { return card.sinceLastFive; }
    if (slot === 1) { return card.sinceLastFour; }
    return card.sinceLastThree;
  }

  private guaranteeLabelOf(slot: number): Resource {
    if (slot === 0) { return $r('app.string.ui_gacha_card_to_five'); }
    if (slot === 1) { return $r('app.string.ui_gacha_card_to_four'); }
    return $r('app.string.ui_gacha_card_to_three');
  }

  private guaranteeDescOf(card: PoolCardData, slot: number): Resource {
    const guarantee: number = this.guaranteeOf(card, slot);
    const cur: number = this.sinceOf(card, slot);
    const count: number = slot === 0 ? card.fiveCount : slot === 1 ? card.fourCount : card.threeCount;
    return $r('app.string.wish_stat_progress', cur, guarantee, count);
  }

  private guaranteeBarVisible(gachaType: number, slot: number): boolean {
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    return card !== undefined && this.guaranteeOf(card, slot) > 0;
  }

  private guaranteeOfType(gachaType: number, slot: number): number {
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    return card === undefined ? 0 : this.guaranteeOf(card, slot);
  }

  private sinceOfType(gachaType: number, slot: number): number {
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    return card === undefined ? 0 : this.sinceOf(card, slot);
  }

  private guaranteeColorOf(slot: number): Resource {
    if (slot === 0) { return $r('app.color.five_star'); }
    if (slot === 1) { return $r('app.color.four_star'); }
    return $r('app.color.three_star');
  }

  private guaranteeTextOf(slot: number): Resource {
    if (slot === 0) { return $r('app.color.five_star_text'); }
    if (slot === 1) { return $r('app.color.four_star_text'); }
    return $r('app.color.three_star_text');
  }

  private guaranteeDescOfType(gachaType: number, slot: number): Resource {
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    return card === undefined ? $r('app.string.wish_stat_na') : this.guaranteeDescOf(card, slot);
  }

  /**
   * 统计格（对齐 Windows BorderShimmer 盒状格子：说明 + 大数值，固定高度保证跨卡对齐）。
   * slot：均值行 0=主均值 1=UP 均值；占比行 5/4/3/其他。数值在渲染期读卡（多参 @Builder 传可变数值内部 UI 不刷新，见 AGENTS.md）。
   * 等分统计行的宽度，数值随可用宽度缩小。
   */
  @Builder
  statCellBox(gachaType: number, slot: number) {
    if (this.cardOfType(gachaType) !== undefined) {
      Column({ space: 2 }) {
        Text(this.statCaptionOfType(gachaType, slot))
          .fontSize(11)
          .fontColor(this.statCaptionColorOf(slot))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Row({ space: 3 }) {
          Text(this.statValueOfType(gachaType, slot)).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.statValueColorOf(slot))
            .maxFontSize(15).minFontSize(10).maxLines(1)
          if (this.statShowUnitOf(gachaType, slot)) {
            Text($r('app.string.ui_account_insights_unit_wish')).fontSize(10)
              .fontColor($r('app.color.text_secondary')).maxLines(1).flexShrink(1)
          }
        }.width('100%')
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .height(64)
      .padding({ left: 7, right: 7 })
      .borderRadius(4)
      .border({ width: 1, color: $r('app.color.divider') })
    }
  }

  private statCaptionOf(card: PoolCardData, slot: number): ResourceStr {
    if (slot === 0) {
      return card.gachaType === GachaType.UGC_STANDARD
        ? $r('app.string.wish_stat_avg_four') : $r('app.string.wish_stat_avg_five');
    }
    if (slot === 1) { return $r('app.string.wish_stat_avg_up'); }
    if (slot === 5) { return $r('app.string.ui_model_intrinsic_item_quality_orange'); }
    if (slot === 4) { return $r('app.string.ui_model_intrinsic_item_quality_purple'); }
    if (slot === 3) { return $r('app.string.ui_model_intrinsic_item_quality_blue'); }
    return $r('app.string.wish_stat_other');
  }

  private statValueOf(card: PoolCardData, slot: number): string {
    if (slot === 0) {
      const average: number = card.gachaType === GachaType.UGC_STANDARD ? card.avgPurple : card.avgOrange;
      return average > 0 ? GachaLogPage.averageText(average) : '—';
    }
    if (slot === 1) { return card.avgUpOrange > 0 ? GachaLogPage.averageText(card.avgUpOrange) : '—'; }
    if (slot === 5) { return GachaLogPage.countText(card.fiveCount, card.totalCount); }
    if (slot === 4) { return GachaLogPage.countText(card.fourCount, card.totalCount); }
    if (slot === 3) { return GachaLogPage.countText(card.threeCount, card.totalCount); }
    return GachaLogPage.countText(card.otherCount, card.totalCount);
  }

  private statValueColorOf(slot: number): Resource {
    if (slot === 5) { return $r('app.color.five_star_text'); }
    if (slot === 4) { return $r('app.color.four_star_text'); }
    if (slot === 3) { return $r('app.color.three_star_text'); }
    if (slot === 6) { return $r('app.color.success_text'); }
    return $r('app.color.text_primary');
  }

  private statCaptionColorOf(slot: number): Resource {
    if (slot === 5) { return $r('app.color.five_star_text'); }
    if (slot === 4) { return $r('app.color.four_star_text'); }
    if (slot === 3) { return $r('app.color.three_star_text'); }
    if (slot === 6) { return $r('app.color.success_text'); }
    return $r('app.color.text_secondary');
  }

  private statShowUnitOf(gachaType: number, slot: number): boolean {
    if (slot !== 0 && slot !== 1) { return false; }
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    if (card === undefined) { return false; }
    if (slot === 1) { return card.avgUpOrange > 0; }
    return (gachaType === GachaType.UGC_STANDARD ? card.avgPurple : card.avgOrange) > 0;
  }

  /** 上下叠放半高统计格（对齐 Windows Case 0 右列：最大/最小两行各占一半）；数字只缩不放
   *  slot 0=最非 1=最欧；数值在渲染期读卡 */
  @Builder
  statMiniBox(gachaType: number, slot: number) {
    if (this.cardOfType(gachaType) !== undefined) {
      Text(this.statMiniTextOfType(gachaType, slot))
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxFontSize(13)
        .minFontSize(9)
        .maxLines(1)
        .textAlign(TextAlign.Center)
        .width('100%')
        .layoutWeight(1)
        .borderRadius(4)
        .border({ width: 1, color: $r('app.color.divider') })
    }
  }

  private statMiniTextOf(card: PoolCardData, slot: number): Resource {
    const rank: number = card.gachaType === GachaType.UGC_STANDARD ? 4 : 5;
    const span: number = slot === 0 ? card.longest : card.shortest;
    const label: string = span > 0 ? String(span) : '—';
    return slot === 0 ? $r('app.string.wish_stat_max', rank, label) : $r('app.string.wish_stat_min', rank, label);
  }

  private statCaptionOfType(gachaType: number, slot: number): ResourceStr {
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    return card === undefined ? '' : this.statCaptionOf(card, slot);
  }

  private statValueOfType(gachaType: number, slot: number): string {
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    return card === undefined ? '' : this.statValueOf(card, slot);
  }

  private statMiniTextOfType(gachaType: number, slot: number): ResourceStr {
    const card: PoolCardData | undefined = this.cardOfType(gachaType);
    return card === undefined ? '' : this.statMiniTextOf(card, slot);
  }

  /** 分段器单元（对齐 Windows StatisticsSegmented：全宽二等分） */
  @Builder
  statSegmentChip(gachaType: number, label: Resource, ratio: boolean) {
    Stack({ alignContent: Alignment.Bottom }) {
      Text(label).height(44).width('100%').textAlign(TextAlign.Center)
        .fontSize(13).fontWeight(this.showsRatio(gachaType) === ratio ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.showsRatio(gachaType) === ratio ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
      if (this.showsRatio(gachaType) === ratio) {
        Row().width(18).height(2).borderRadius(1).backgroundColor($r('app.color.app_primary')).margin({ bottom: 2 })
      }
    }.layoutWeight(1).height(44).borderRadius(4)
      .backgroundColor(this.showsRatio(gachaType) === ratio ? $r('app.color.card_inner_tint') : Color.Transparent)
      .accessibilityText(label)
      .accessibilityDescription(this.showsRatio(gachaType) === ratio ? $r('app.string.ui_option_selected') : $r('app.string.ui_option_unselected'))
      .hoverEffect(HoverEffect.Highlight)
      .onClick(() => {
        this.setRatio(gachaType, ratio);
      })
  }

  private showsRatio(gachaType: number): boolean { return this.ratioPools.includes(gachaType); }

  private setRatio(gachaType: number, ratio: boolean): void {
    if (this.showsRatio(gachaType) === ratio) { return; }
    this.ratioPools = ratio ? [...this.ratioPools, gachaType]
      : this.ratioPools.filter((type: number): boolean => type !== gachaType);
  }

  /**
   * 抽取摘要（对齐 Windows StatisticsCard SwitchPresenter）：列表/方块双视图，
   * 视图由 poolViewList 每池记忆（见 setPoolListView）。Windows 侧仅 ToolTip（悬停显示时间），
   * 无点击弹窗，故条目不加 onClick。
   */
  @Builder
  summaryArea(card: PoolCardData) {
    if (card.summaryItems.length === 0) {
      Text(GachaType.isBeyond(card.gachaType) ? $r('app.string.gacha_summary_empty') : $r('app.string.gacha_no_five'))
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
    } else {
      this.summaryViewport(card)
    }
  }

  private summaryColumns(): number {
    const fallback: number = (this.isWide ? this.widePoolCardWidth() : this.areaWidth - 2 * POOL_VIEW_INSET) - 20;
    const width: number = this.summaryInnerWidth > 0 ? this.summaryInnerWidth : fallback;
    return Math.max(1, Math.floor((width + 3) / 47));
  }

  private summaryHeight(card: PoolCardData, list: boolean): number {
    const lanes: number = list ? 1 : this.summaryColumns();
    const rows: number = Math.ceil(card.source.totalCount() / lanes);
    return Math.max(0, Math.min(rows, list ? 8 : 5) * (list ? 44 : 68) - 4);
  }

  private cellData(card: PoolCardData, pull: WishSummaryItem): GachaSummaryCellData {
    const cell: GachaSummaryCellData = new GachaSummaryCellData();
    const icon: GachaItemIcon = this.itemIcon(pull.itemId, pull.name, pull.itemType);
    cell.iconName = icon.name;
    cell.category = icon.category;
    cell.name = this.displayItemName(pull.itemId, pull.name, pull.itemType);
    cell.rank = pull.rankType;
    cell.time = pull.time;
    cell.count = this.summaryPullCount(card.gachaType, pull);
    cell.threshold = this.summaryThreshold(card.gachaType, pull);
    cell.guarantee = pull.isGuarantee;
    cell.up = pull.isUp;
    cell.lost = pull.upKnown && !pull.isUp;
    cell.key = this.summaryItemKey(card.gachaType, pull);
    cell.list = card.list;
    cell.tileLayout = icon.name ? 'wish-icon' : 'wish-initial';
    cell.rowLayout = `row:${cell.tileLayout}:${cell.threshold > 0}:${cell.up}:${cell.guarantee}`;
    return cell;
  }

  /** Both layouts have a finite viewport, including inside the phone's vertical Scroll. */
  @Builder
  summaryViewport(card: PoolCardData) {
    List({ space: 4 }) {
      LazyForEach(card.source, (cell: GachaSummaryCellData) => {
        ListItem() {
          GachaSummaryCell({ item: cell })
            .reuseId(cell.list ? cell.rowLayout : cell.tileLayout)
        }
      }, (cell: GachaSummaryCellData): string => cell.key)
    }
    .lanes(card.list ? 1 : this.summaryColumns(), 3)
    .width('100%').height(this.isWide ? '100%' : this.summaryHeight(card, card.list))
    .cachedCount(card.list ? 4 : 2).scrollBar(BarState.Auto)
    .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    .onAreaChange((_old: Area, area: Area): void => {
      const width: number = Math.floor(Number(area.width));
      if (width > 0 && width !== this.summaryInnerWidth) { this.summaryInnerWidth = width; }
    })
  }

  /** 卡头记录视图切换按钮（对齐 Windows LayoutSwitch 两档：≡ 列表 / ▦ 方块） */
  @Builder
  poolViewBtn(card: PoolCardData, isListMode: boolean) {
    Button() {
      Stack({ alignContent: Alignment.Bottom }) {
        SymbolGlyph(isListMode ? $r('sys.symbol.list_bullet') : $r('sys.symbol.square_grid_2x2'))
          .fontSize(17).height(44)
          .fontColor([this.isPoolListView(card) === isListMode ? $r('app.color.text_primary') : $r('app.color.text_secondary')])
        if (this.isPoolListView(card) === isListMode) {
          Row().width(14).height(2).borderRadius(1).backgroundColor($r('app.color.app_primary')).margin({ bottom: 4 })
        }
      }.height(44)
    }
      .type(ButtonType.Normal).buttonStyle(ButtonStyleMode.NORMAL)
      .width(44)
      .height(44)
      .padding(0)
      .accessibilityText(isListMode ? $r('app.string.ui_list_view') : $r('app.string.ui_grid_view'))
      .borderRadius(6)
      .backgroundColor(this.isPoolListView(card) === isListMode
        ? $r('app.color.card_inner_tint')
        : Color.Transparent)
      .hoverEffect(HoverEffect.Highlight)
      .onClick(() => {
        this.setPoolListView(card.gachaType, isListMode);
      })
  }

  /**
   * 单张池卡片：对齐电脑版 Windows StatisticsCard.xaml
   *   外框 Grid（AcrylicGridCardStyle）
   *   ├─ Expander「卡头 + 统计详情」：卡头常显（池名 + 抽数 + Chevron），详情可折叠
   *   └─ 抽取摘要列表或网格在详情折叠后仍可查看。
   * Chevron 折叠状态每卡独立（对齐 WinUI Expander 内建开合），初始展开。
   */
  @Builder
  poolCard(card: PoolCardData) {
    Column() {
      // 卡头：池名、折叠时的总抽数、布局切换及展开按钮。
      Row({ space: 2 }) {
        Row({ space: 4 }) {
          Text(gachaPoolLabel(card.gachaType))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            .maxFontSize(16).minFontSize(12)
            .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.isPoolCollapsed(card)) {
            Text($r('app.string.wish_count_compact', card.totalCount)).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
          }
        }
        .layoutWeight(1).constraintSize({ minHeight: 44 }).borderRadius(8).hoverEffect(HoverEffect.Highlight)
        .bindTips(gachaPoolLabel(card.gachaType), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
        .onClick(() => { this.togglePoolDetail(card); })

        if (card.gachaType === GachaType.AVATAR_EVENT) {
          Toggle({ type: ToggleType.Button, isOn: this.showCombinedAvatarPulls }) {
            Text('★').fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor(this.showCombinedAvatarPulls ? $r('app.color.app_primary_text') : $r('app.color.text_secondary'))
          }
          .width(44).height(44).padding(0).hoverEffect(HoverEffect.Highlight)
          .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .selectedColor($r('app.color.nav_selected'))
          .borderRadius(6)
          .accessibilityText($r('app.string.wish_combined'))
          .bindTips($r('app.string.wish_combined'), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
          .onChange((isOn: boolean) => {
            if (this.showCombinedAvatarPulls !== isOn) { this.showCombinedAvatarPulls = isOn; this.syncPoolCards(); }
          })
        }
        if (!this.isPoolCollapsed(card)) {
          Row() {
            this.poolViewBtn(card, true)
            this.poolViewBtn(card, false)
          }.borderRadius(6).border({ width: 1, color: $r('app.color.card_stroke') })
        }
        Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
          SymbolGlyph(this.isPoolCollapsed(card) ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_up'))
            .fontSize(16).fontColor([$r('app.color.text_primary')])
        }
          .width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.isPoolCollapsed(card) ? $r('app.string.wish_card_expand') : $r('app.string.wish_card_collapse'))
          .hoverEffect(HoverEffect.Highlight)
          .onClick(() => { this.togglePoolDetail(card); })
      }
      .width('100%')
      .padding({ left: 10, right: 4, top: 2, bottom: 2 })
      .alignItems(VerticalAlign.Center)
      .borderRadius(6)
      .backgroundColor($r('app.color.card_inner_tint'))

      Column({ space: 7 }) {
        if (!this.isPoolCollapsed(card)) {
          Row() {
            Text(`${card.totalCount}`).fontSize(44).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Text($r('app.string.ui_account_insights_unit_wish')).fontSize(12).fontColor($r('app.color.text_secondary'))
              .margin({ left: 8, bottom: 8 })
          }.width('100%').alignItems(VerticalAlign.Bottom)

          Row({ space: 5 }) {
            if (card.gachaType !== GachaType.UGC_STANDARD) {
              this.guaranteeBar(card.gachaType, 0)
            }
            this.guaranteeBar(card.gachaType, 1)
            if (card.gachaType === GachaType.UGC_STANDARD) {
              this.guaranteeBar(card.gachaType, 2)
            }
          }.width('100%').alignItems(VerticalAlign.Top)

          Row({ space: 5 }) {
            Divider().layoutWeight(1).color($r('app.color.divider'))
            if (card.startDate.length > 0) {
              Text(`${card.startDate} - ${card.endDate}`).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
            }
            Divider().layoutWeight(1).color($r('app.color.divider'))
          }.width('100%').height(18)

          Row() {
            this.statSegmentChip(card.gachaType, $r('app.string.ui_gacha_card_statistics'), false)
            this.statSegmentChip(card.gachaType, $r('app.string.ui_gacha_card_ratio'), true)
          }.width('100%').borderRadius(4).border({ width: 1, color: $r('app.color.divider') })

          if (!this.showsRatio(card.gachaType)) {
            Row({ space: 4 }) {
              this.statCellBox(card.gachaType, 0)
              if (GachaLogPage.poolHasUp(card.gachaType)) {
                this.statCellBox(card.gachaType, 1)
              }
              Column({ space: 4 }) {
                this.statMiniBox(card.gachaType, 0)
                this.statMiniBox(card.gachaType, 1)
              }.layoutWeight(1).height(64)
            }.width('100%')
            if (card.hasUnverifiedUp) {
              Text($r('app.string.wish_stat_incomplete')).fontSize(12).fontColor($r('app.color.text_secondary'))
                .width('100%')
            }
          } else {
            Row({ space: 4 }) {
              if (card.gachaType !== GachaType.UGC_STANDARD) {
                this.statCellBox(card.gachaType, 5)
              }
              this.statCellBox(card.gachaType, 4)
              this.statCellBox(card.gachaType, 3)
              if (card.gachaType === GachaType.UGC_STANDARD) {
                this.statCellBox(card.gachaType, 6)
              }
            }.width('100%')
          }
        }

        Divider().width('100%').color($r('app.color.divider'))
        if (this.isWide) {
          Column() { this.summaryArea(card) }
            .width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
        } else {
          this.summaryArea(card)
        }
      }.width('100%').layoutWeight(this.isWide ? 1 : 0).padding(10)
    }
    .width(this.isWide ? this.widePoolCardWidth() : '100%')
    .height(this.isWide ? LayoutPolicy.matchParent : LayoutPolicy.wrapContent)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .borderRadius(8)
    .border({
      width: card.isCurrent && !this.isWide ? 2 : 1,
      color: card.isCurrent && !this.isWide ? $r('app.color.app_primary') : $r('app.color.card_stroke'),
    })
  }

  /** 宽屏等高横滚，窄屏随页面纵向滚动。 */
  @Builder
  poolCardsArea() {
    if (this.poolCards.length === 0) {
      Text(this.vm.currentArchiveId > 0 ? $r('app.string.wish_archive_empty') : $r('app.string.wish_start_archive'))
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .padding({ top: 24, bottom: 24 })
        .textAlign(TextAlign.Center)
    } else if (this.isWide) {
      Scroll() {
        Row({ space: POOL_CARD_GAP }) {
          ForEach(this.poolCards, (card: PoolCardData) => {
            this.poolCard(card)
          }, (card: PoolCardData): string => card.key)
        }
          .width(this.poolCards.length * this.widePoolCardWidth() + (this.poolCards.length - 1) * POOL_CARD_GAP)
          .height('100%')
          .alignItems(VerticalAlign.Top)
      }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(true))
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.TopStart)
    } else {
      Column({ space: 10 }) {
        ForEach(this.poolCards, (card: PoolCardData) => {
          this.poolCard(card)
        }, (card: PoolCardData): string => card.key)
      }.width('100%')
    }
  }

  @Builder
  itemRow(item: GachaItem) {
    Row({ space: 10 }) {
      this.historyItemIcon(this.itemIcon(item.itemId, item.name, item.itemType), item.rankType)
      Column({ space: 2 }) {
        Text(this.displayItemName(item.itemId, item.name, item.itemType))
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.itemTypeLabel(item))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(item.time)
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .onClick(() => {
      this.showItemDetail(item);
    })
    .hoverEffect(HoverEffect.Highlight)
  }

  @Builder
  historyItemIcon(icon: GachaItemIcon, rank: number) {
    if (icon.name.length > 0) {
      MetaIcon({ category: icon.category, name: icon.name, iconSize: 36, remoteFallback: true, passive: true })
        .borderRadius(18).clip(true)
    } else {
      this.starPlaceholder(rank)
    }
  }

  /** 星级占位（无元数据映射时兜底） */
  @Builder
  starPlaceholder(rank: number) {
    Text(rank === 5 ? '★' : (rank === 4 ? '◆' : '·'))
      .fontSize(16)
      .fontColor(rank === 5 ? $r('app.color.app_primary') : (rank === 4 ? $r('app.color.notice_text') : $r('app.color.text_secondary')))
      .width(36)
      .height(36)
      .textAlign(TextAlign.Center)
      .borderRadius(18)
      .backgroundColor(rank === 5 ? $r('app.color.app_primary_bg') : $r('app.color.card_inner_tint'))
      .border({ width: 1, color: rank === 5 ? $r('app.color.app_primary') : $r('app.color.divider') })
  }

  /** 弹出抽卡记录详情 */
  showItemDetail(item: GachaItem): void {
    try {
      const poolName: string = this.poolLabelText(item.gachaType);
      const type: ResourceStr = this.itemTypeLabel(item);
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      const typeName: string = typeof type === 'string' ? type : manager?.getStringSync(type.id) ?? this.displayItemType(item);
      let rank: string = item.rankStars();
      if (item.recordedRankType !== undefined && item.recordedRankType !== item.rankType) {
        const original: string = Number.isInteger(item.recordedRankType) &&
          item.recordedRankType > 0 && item.recordedRankType <= 5 ? String(item.recordedRankType) + '★' : '—';
        rank = manager?.getStringSync(
          $r('app.string.wish_recorded_rank').id, rank, original) ?? rank;
      }
      this.getUIContext().getPromptAction().showDialog({
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        title: this.displayItemName(item.itemId, item.name, item.itemType),
        message: $r('app.string.wish_draw_detail', typeName, rank, poolName, item.time),
        buttons: [{ text: $r('app.string.ui_action_close'), color: $r('app.color.app_primary_text') }]
      }).catch((): void => {});
    } catch (_) { /* Navigation can release the dialog host while resolving localized display names. */ }
  }

  /** 抽卡历史列表（当前选中池，LazyForEach 虚拟滚动；历史页） */
  @Builder
  recentSection() {
    Column({ space: 6 }) {
      Text($r('app.string.wish_draw_history')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      if (this.poolItemsLoading) {
        Loading()
      } else if (this.poolItemsFailed) {
        Button($r('app.string.common_error'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
          .enabled(!this.vm.isRefreshing && !this.vm.isTransferring)
          .onClick((): void => { this.selectPool(this.vm.currentPoolType); })
      } else if (this.vm.items.length === 0) {
        Text($r('app.string.gacha_history_empty')).fontSize(13).fontColor($r('app.color.text_secondary'))
          .width('100%').padding({ top: 20, bottom: 20 }).textAlign(TextAlign.Center)
      } else {
        List({ space: 0 }) {
          LazyForEach(this.historySource, (item: GachaItem) => {
            ListItem() { this.itemRow(item) }
          }, (item: GachaItem): string =>
            `${item.archiveId}_${item.gachaType}_${item.gachaId}_${item.time}_${item.itemId}_${item.name}_${item.rankType}_${item.recordedRankType ?? -1}_${item.itemType}_${this.appliedLocaleVersion}`)
        }.width('100%').height(420).cachedCount(5).scrollBar(BarState.Auto)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  private refreshDialog() {
    WishRefreshDialog({ frame: this.progressFrame,
      onAction: (action: string, ticket: number): void => this.refreshAction(action, ticket) })
  }

  /** 刷新结果摘要卡（UX07：来源/目标/增量全量/新增/重复/失败分列 + 失败池单项重试） */
  @Builder
  resultPanel() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text($r('app.string.wish_result'))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Text(this.resultWasFull ? $r('app.string.wish_result_full') : $r('app.string.wish_result_incremental'))
          .fontSize(12).fontColor($r('app.color.text_secondary')).constraintSize({ maxWidth: '35%' })
        Button($r('app.string.wish_less'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .constraintSize({ minHeight: 44 }).fontSize(12).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.dismissRefreshResult())
      }
      .width('100%')
      Text($r('app.string.wish_result_uid', this.resultOrEmpty().uid || '--', this.resultOrEmpty().fetchedCount))
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      // 池级明细：新增/重复分列，失败池给出原因与单项重试（部分成功可见）
      ForEach(this.resultOrEmpty().pools, (o: PoolOutcome) => {
        Row({ space: 8 }) {
          Text(gachaPoolLabel(o.gachaType))
            .fontSize(12)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (o.failed) {
            Text($r('app.string.pull_incomplete'))
              .fontSize(11)
              .fontColor($r('app.color.danger_text'))
              .layoutWeight(2)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Button($r('app.string.gacha_retry_pool')).attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.retryPool(o.gachaType))
          } else {
            Text(o.inserted > 0 ? $r('app.string.gacha_inserted', o.inserted) : $r('app.string.gacha_no_new'))
              .fontSize(11)
              .fontColor($r('app.color.app_primary_text'))
            Text($r('app.string.gacha_dupes', o.duplicates))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }, (o: PoolOutcome) => `po_${o.gachaType}_${o.inserted}_${o.duplicates}_${o.failed}_${o.errorText}`)
      Button($r('app.string.wish_result_retry')).attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
        .onClick(() => this.refreshAccount())
    }
    .width('100%')
    .padding(12)
    .borderRadius(10)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
    .alignItems(HorizontalAlign.Start)
  }

  private closeUrlInput(): void {
    this.urlRead++;
    this.readingUrl = false;
    this.showUrlInput = false;
    this.urlInput = '';
  }

  private editUrl(value: string): void {
    if (!this.pageActive || !this.showUrlInput || value === this.urlInput) { return; }
    this.urlRead++;
    this.readingUrl = false;
    this.urlInput = value;
  }

  /** 用户明确授权后填入草稿。提交前不访问链接，不将原文放入日志或提示。 */
  async importFromClipboard(result: PasteButtonOnClickResult): Promise<void> {
    if (!this.pageActive || !this.showUrlInput || this.readingUrl || this.vm.isRefreshing || this.vm.isTransferring) { return; }
    if (result !== PasteButtonOnClickResult.SUCCESS) { this.toast($r('app.string.paste_denied')); return; }
    const epoch: number = this.pageEpoch;
    const read: number = ++this.urlRead;
    this.readingUrl = true;
    const current = (): boolean => this.pageActive && epoch === this.pageEpoch && read === this.urlRead &&
      this.showUrlInput && !this.vm.isRefreshing && !this.vm.isTransferring;
    try {
      const clipboard: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
      if (!current()) { return; }
      const value: string = clipboard.getPrimaryText().trim();
      if (!value.startsWith('https://') || !/[?&]authkey=[^&#\s]+/.test(value) || /\s/.test(value)) {
        this.toast($r('app.string.wish_url_invalid'));
        return;
      }
      this.urlInput = value;
    } catch (_) {
      if (current()) { this.toast($r('app.string.ui_read_failed')); }
    } finally {
      if (read === this.urlRead) { this.readingUrl = false; }
    }
  }

  /** 选择 UIGF 文件；文档读取、UTF-8 解码及全文件校验在 taskpool 完成。 */
  async uigfImport(): Promise<void> {
    if (!this.pageActive || this.vm.isRefreshing || this.vm.isTransferring) { return; }
    const epoch: number = this.pageEpoch;
    this.vm.isTransferring = true;
    this.vm.clearImport();
    this.showImportPreview = false;
    this.showExportOptions = false;
    try {
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      if (ExchangeDestination.enabled()) {
        const folder: string = await ExchangeDestination.initialFolder();
        if (!(this.pageActive && epoch === this.pageEpoch)) { return; }
        if (folder) { opts.defaultFilePathUri = folder; }
      }
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.json'];
      const uris: string[] = await docPicker.select(opts);
      if (!this.pageActive || epoch !== this.pageEpoch || uris.length === 0) {
        return;
      }
      const ready: boolean = await this.vm.prepareImportFile(uris[0]);
      if (!this.pageActive || epoch !== this.pageEpoch || !ready) { return; }
      this.showImportPreview = true;
    } catch (e) {
      if (this.pageActive && epoch === this.pageEpoch) {
        this.vm.clearImport();
        this.showImportPreview = false;
        this.toast($r('app.string.wish_import_error', (e as Error).message));
      }
    } finally {
      this.vm.isTransferring = false;
      this.resumeLocale();
    }
  }

  /** 用户选择目标版本和 UID 后导出；不能表示的数据会明确拒绝。 */
  async uigfExport(): Promise<void> {
    if (!this.pageActive || this.vm.isRefreshing || this.vm.isTransferring || this.vm.archives.length === 0 ||
      this.vm.exportUids.length === 0) { return; }
    const epoch: number = this.pageEpoch;
    const revision: number = this.dataVersion;
    const attached = (): boolean => this.pageActive && epoch === this.pageEpoch;
    const current = (): boolean => attached() && revision === this.dataVersion && !this.vm.stoppingExport;
    this.vm.isTransferring = true;
    try {
      const json: string = await this.vm.prepareExportJson(current);
      if (!current()) { return; }
      const document: JsonDocument = await JsonDocument.prepare(json, UIGF_MAX_BYTES, current);
      if (!current()) { return; }
      this.vm.beginExportWrite();
      const savedName: string = await ExchangeDestination.save('UIGF', document, current);
      if (savedName) {
        if (current()) { this.showExportOptions = false; this.toast($r('app.string.library_export_written', savedName)); }
        return;
      }
      if (!current()) { return; }
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      opts.newFileNames = ['uigf_gacha_export.json'];
      const uris: string[] = await docPicker.save(opts);
      if (!current() || uris.length === 0) { return; }
      await document.write(uris[0], current);
      if (!current()) { return; }
      this.showExportOptions = false;
      this.toast($r('app.string.uigf_export_saved', this.vm.exportVersion));
    } catch (e) {
      if (current()) {
        Logger.warn('GachaLogPage', 'UIGF export did not complete');
        this.toast($r('app.string.uigf_export_failed', (e as Error).message));
      }
    } finally {
      const stopped: boolean = this.vm.stoppingExport;
      this.vm.finishExport();
      if (attached() && revision !== this.dataVersion) {
        this.showExportOptions = false;
        this.vm.exportUids = [];
        this.toast($r('app.string.uigf_local_change'));
        this.reloadData();
      } else if (attached() && stopped) { this.toast($r('app.string.uigf_export_stopped')); }
      if (this.localePending || this.appliedLocaleVersion !== this.localeVersion) { this.resumeLocale(); }
    }
  }

  private async confirmUigfImport(fillGaps: boolean = false): Promise<void> {
    if (!this.pageActive || this.loadFailed || this.vm.isRefreshing || this.vm.isTransferring) { return; }
    const epoch: number = this.pageEpoch;
    try {
      const result = await this.vm.confirmImport(fillGaps, !this.transferOnly);
      if (!this.pageActive || epoch !== this.pageEpoch) { return; }
      if (result.ok) {
        this.showImportPreview = false;
        if (this.vm.savedPendingRead) { this.failArchiveRead(); return; }
        this.toast($r('app.string.wish_rows_imported', result.inserted));
        if (this.transferOnly) { return; }
        this.resetLocalView();
        this.publishArchive();
      } else {
        this.toast(result.cancelled ? $r('app.string.uigf_stopped') :
          result.reviewChanged ? $r('app.string.uigf_review_changed') : result.message);
      }
    } catch (e) {
      if (this.pageActive && epoch === this.pageEpoch) { this.toast($r('app.string.wish_import_error', (e as Error).message)); }
    } finally { this.resumeLocale(); }
  }

  private prepareUigfExport(): void {
    if (!this.pageActive || this.vm.isRefreshing || this.vm.isTransferring) { return; }
    this.vm.clearImport();
    this.showImportPreview = false;
    this.vm.setAllUids(false, true);
    this.showExportOptions = true;
  }

  private chooseExportVersion(index: number): void {
    if (this.vm.isTransferring || !Number.isInteger(index) || index < 0 || index >= UIGF_EXPORT_OPTIONS.length) { return; }
    this.vm.changeExportVersion(String(UIGF_EXPORT_OPTIONS[index].value));
  }

  private changeUigfSelection(uid: string, selected: boolean, importing: boolean): void {
    if (this.vm.isTransferring || this.vm.isRefreshing) { return; }
    this.vm.chooseUigfUid(uid, selected, importing);
  }

  private onTransferPanelChanged(): void {
    // Settings already owns a modal sheet. The normal wish page presents its own review over the current pivot.
    this.showUigfSheet = this.pageActive && !this.transferOnly && (this.showImportPreview || this.showExportOptions);
  }

  private cancelUigfReview(): void {
    if (this.vm.isRefreshing) { return; }
    if (this.vm.isTransferring) {
      if (this.showExportOptions) { this.vm.cancelExport(); } else { this.vm.cancelImportWrite(); }
      return;
    }
    if (this.showImportPreview) { this.vm.clearImport(); }
    if (this.showExportOptions) { this.vm.exportUids = []; }
    this.showImportPreview = false;
    this.showExportOptions = false;
  }

  private dismissUigfSheet(action: DismissSheetAction): void {
    if (this.vm.isTransferring || this.vm.isRefreshing) { return; }
    this.cancelUigfReview();
    action.dismiss();
  }

  private uidCount(importing: boolean): number {
    return importing ? this.vm.importPreview.archiveCount : this.vm.archives.length;
  }

  private selectedUidCount(importing: boolean): number {
    return importing ? this.vm.importUids.length : this.vm.exportUids.length;
  }

  @Builder
  archiveChecks(importing: boolean) {
    Row({ space: 8 }) {
      Text($r('app.string.uigf_picked', this.selectedUidCount(importing), this.uidCount(importing)))
        .fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      if (this.uidCount(importing) > 1 && (importing || !this.vm.singleExport())) {
        Button(this.selectedUidCount(importing) === this.uidCount(importing)
          ? $r('app.string.uigf_select_none') : $r('app.string.uigf_select_all'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).fontSize(12).enabled(!this.vm.isTransferring && !this.vm.isRefreshing)
          .hoverEffect(HoverEffect.Highlight)
          .onClick((): void => { this.vm.setAllUids(importing, this.selectedUidCount(importing) !== this.uidCount(importing)); })
      }
    }.width('100%')
  }

  @Builder
  importPreviewPanel() {
    Column({ space: 8 }) {
      Text($r('app.string.uigf_unique', this.vm.importPreview.totalCount))
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      if (this.vm.importPreview.restoredRanks > 0) {
        Text($r('app.string.uigf_catalog_ranks', this.vm.importPreview.restoredRanks))
          .fontSize(12).fontColor($r('app.color.app_primary_text'))
      }
      InterchangeSourceFields({ source: this.vm.importPreview.source, versionLabel: $r('app.string.uigf_version') })
      Text($r('app.string.uigf_merge_hint')).fontSize(12).fontColor($r('app.color.text_secondary'))
      if (this.vm.importTotals.blocked > 0) {
        Text($r('app.string.uigf_conflicting_count', this.vm.importTotals.blocked))
          .fontSize(13).fontColor($r('app.color.danger_text'))
      } else if (this.vm.importUids.length > 0) {
        Text($r('app.string.uigf_impact', this.vm.importTotals.earlier, this.vm.importTotals.missing,
          this.vm.importTotals.present)).fontSize(13).fontColor($r('app.color.text_primary'))
        if (this.vm.importTotals.missing === 0 && this.vm.importTotals.present > 0) {
          Text($r('app.string.uigf_no_new')).fontSize(12).fontColor($r('app.color.text_secondary'))
        } else if (this.vm.importTotals.missing > 0 && this.vm.importTotals.earlier === 0) {
          Text($r('app.string.uigf_gap_only')).fontSize(12).fontColor($r('app.color.app_primary_text'))
        }
      }
      Text($r('app.string.uigf_select')).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      this.archiveChecks(true)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  exportOptionsPanel() {
    Column({ space: 8 }) {
      Text($r('app.string.uigf_export_to')).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Select(UIGF_EXPORT_OPTIONS).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .selected(UIGF_EXPORT_OPTIONS.findIndex((option: SelectOption): boolean => option.value === this.vm.exportVersion))
        .value(this.vm.exportVersion).constraintSize({ minHeight: 44 }).accessibilityText($r('app.string.uigf_version')).hoverEffect(HoverEffect.Highlight)
        .enabled(!this.vm.isTransferring).onSelect((index: number) => { this.chooseExportVersion(index); })
      Text($r('app.string.uigf_export_hint')).fontSize(12).fontColor($r('app.color.text_secondary'))
      if (this.vm.singleExport()) {
        Text($r('app.string.uigf_legacy_one')).fontSize(12).fontColor($r('app.color.app_primary_text'))
      }
      this.archiveChecks(false)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  transferReview() {
    Column({ space: 8 }) {
      Scroll() {
        if (this.showImportPreview) {
          this.importPreviewPanel()
        } else if (this.showExportOptions) {
          this.exportOptionsPanel()
        }
      }.width('100%').constraintSize({ maxHeight: '48%' }).align(Alignment.Top).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      Column() {
        if (this.vm.writeStatus !== undefined) {
          WishImportProgress({ status: this.vm.writeStatus, stopping: this.vm.stoppingWrite })
        } else if (this.vm.exportStatus !== undefined) {
          WishExportProgress({ status: this.vm.exportStatus, stopping: this.vm.stoppingExport })
        }
        if (this.showImportPreview || this.showExportOptions) {
          UigfArchiveList({ vm: this.vm, importing: this.showImportPreview, revision: this.vm.importRevision,
            selectUid: (uid: string, checked: boolean, importing: boolean): void => {
              if (!this.pageActive || (importing ? !this.showImportPreview : !this.showExportOptions)) { return; }
              this.changeUigfSelection(uid, checked, importing);
            } }).layoutWeight(1)
        }
      }.width('100%').layoutWeight(1)
      Row({ space: 8 }) {
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(48).layoutWeight(1).labelStyle({ minFontSize: 11, maxFontSize: 14, maxLines: 2 })
          .enabled(!this.vm.isRefreshing && (!this.vm.isTransferring || this.vm.canCancelWrite() || this.vm.canCancelExport()))
          .hoverEffect(HoverEffect.Highlight)
          .onClick((): void => { this.cancelUigfReview(); })
        if (this.showImportPreview) {
          Button($r('app.string.uigf_confirm_added', this.vm.importTotals.earlier), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(48).layoutWeight(1.4).labelStyle({ minFontSize: 11, maxFontSize: 14, maxLines: 2 })
            .enabled(this.vm.importTotals.blocked === 0 && this.vm.importTotals.earlier > 0 &&
              !this.vm.isTransferring && !this.vm.isRefreshing)
            .hoverEffect(HoverEffect.Highlight).onClick(() => this.confirmUigfImport())
          Button($r('app.string.uigf_fill_added', this.vm.importTotals.missing), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(48).layoutWeight(1.4).labelStyle({ minFontSize: 11, maxFontSize: 14, maxLines: 2 })
            .enabled(this.vm.importTotals.blocked === 0 && this.vm.importTotals.missing > 0 &&
              !this.vm.isTransferring && !this.vm.isRefreshing)
            .hoverEffect(HoverEffect.Highlight).onClick(() => this.confirmUigfImport(true))
        } else if (this.showExportOptions) {
          Button($r('app.string.uigf_export_action'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(48).layoutWeight(1.4).labelStyle({ minFontSize: 11, maxFontSize: 14, maxLines: 2 })
            .enabled(this.vm.exportUids.length > 0 && !this.vm.isTransferring && !this.vm.isRefreshing)
            .hoverEffect(HoverEffect.Highlight).onClick(() => this.uigfExport())
        }
      }.width('100%')
    }.width('100%').height('100%').padding({ left: 16, right: 16, top: 4, bottom: 16 })
  }

  @Builder
  archivePicker() {
    if (this.vm.archives.length > 0) {
      Select(this.archiveOptions())
        .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .font({ size: 13 }).borderRadius(6)
        .selected(this.currentArchiveIndex()).value(this.vm.currentUid)
        .width(this.isWide ? 144 : '100%').constraintSize({ minHeight: 44, maxWidth: 144 }).optionWidth(160)
        .accessibilityText($r('app.string.wish_archive_picker')).accessibilityDescription(this.vm.currentUid)
        .enabled(!this.vm.isRefreshing && !this.vm.isTransferring)
        .onSelect(this.archiveSelection())
    } else {
      Text($r('app.string.ui_settings_no_wish_archives')).fontSize(12).fontColor($r('app.color.text_secondary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
  }

  @Builder
  toolbarTabs() {
    Scroll() {
      Row({ space: 2 }) {
        this.pivotTab(0, $r('app.string.ui_gacha_pivot_overview'))
        if (!this.beyondMode) {
          this.pivotTab(1, $r('app.string.ui_gacha_pivot_history'))
          this.pivotTab(2, $r('app.string.ui_gacha_pivot_avatar'))
          this.pivotTab(3, $r('app.string.ui_gacha_pivot_weapon'))
          this.pivotTab(4, $r('app.string.ui_gacha_pivot_countdown'))
        }
      }
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(44)
      .fadingEdge(true, UiSurface.scrollEdge(true))
      .align(Alignment.TopStart)
  }

  @Builder
  toolbarActions() {
    Button() {
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(17).fontColor([$r('app.color.text_primary')])
        if (this.isWide) {
          Text($r('app.string.common_refresh')).fontSize(13).fontColor($r('app.color.text_primary')).maxLines(1)
        }
      }
    }
      .type(ButtonType.Normal).buttonStyle(ButtonStyleMode.NORMAL).backgroundColor(Color.Transparent).borderRadius(6)
      .padding({ left: this.isWide ? 8 : 0, right: this.isWide ? 8 : 0 })
      .constraintSize({ minHeight: 44, minWidth: 44 }).hoverEffect(HoverEffect.Highlight)
      .accessibilityText($r('app.string.common_refresh'))
      .enabled(this.isLoggedIn && this.vm.gameAccountUid.length > 0 && !this.vm.isRefreshing && !this.vm.isTransferring)
      .onClick(() => { this.refreshAccount(); })
    this.beyondToggleChip()
    Button('⋯').type(ButtonType.Normal).buttonStyle(ButtonStyleMode.NORMAL).backgroundColor(Color.Transparent).borderRadius(6)
      .fontSize(18).fontColor($r('app.color.text_primary')).width(44).height(44).padding(0)
      .hoverEffect(HoverEffect.Highlight).accessibilityText($r('app.string.wish_archive_actions'))
      .bindMenu(this.archiveActions(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  toolbarLeading() {
    Row({ space: 8 }) {
      this.archivePicker()
      Column() { this.toolbarTabs() }.layoutWeight(1)
    }.width('100%')
  }

  @Builder
  compactToolbar() {
    Column() {
      Row({ space: 4 }) {
        Column() { this.archivePicker() }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        this.toolbarActions()
      }.width('100%')
      this.toolbarTabs()
    }.width('100%')
  }

  @Builder
  importBusyNotice() {
    Row({ space: 8 }) {
      Text($r('app.string.wish_uigf_preparing')).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button($r('app.string.common_cancel')).constraintSize({ minHeight: 44 })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .onClick(() => { this.vm.clearImport(); this.showImportPreview = false; })
    }.width('100%')
  }

  @Builder
  urlInputPanel() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text($r('app.string.wish_url_title'))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        PasteButton()
          .constraintSize({ minHeight: 44 })
          .enabled(!this.readingUrl && !this.vm.isTransferring && !this.vm.isRefreshing)
          .accessibilityDescription($r('app.string.wish_url_menu'))
          .onClick((_event: ClickEvent, result: PasteButtonOnClickResult): void => {
            this.importFromClipboard(result);
          })
      }.width('100%')
      TextInput({ placeholder: $r('app.string.wish_url_placeholder'), text: this.urlInput })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .type(InputType.Password).showPasswordIcon(true).enableAutoFill(false)
        .fontSize(13).height(44).accessibilityText($r('app.string.wish_url_title'))
        .enabled(!this.vm.isRefreshing && !this.vm.isTransferring)
        .onChange((value: string): void => this.editUrl(value))
      Text($r('app.string.wish_url_review')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: 10 }) {
        Button($r('app.string.common_cancel'))
          .layoutWeight(1)
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
          .onClick((): void => this.closeUrlInput())
        Button($r('app.string.ui_action_import'))
          .layoutWeight(1)
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
          .enabled(!this.readingUrl && !this.vm.isRefreshing && !this.vm.isTransferring && this.urlInput.length > 0)
          .onClick(() => {
            this.submitUrlImport();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  private hasTransferPanels(): boolean {
    return this.vm.isPreparingImport || this.showRefreshResult() || this.showUrlInput;
  }

  @Builder
  transferPanels() {
    if (this.vm.isPreparingImport) { this.importBusyNotice() }
    if (this.showRefreshResult()) {
      this.resultPanel()
    }
    if (this.showUrlInput) { this.urlInputPanel() }
  }

  @Builder
  transferContent() {
    if (this.showImportPreview || this.showExportOptions) {
      this.transferReview()
    } else {
      this.transferLanding()
    }
  }

  @Builder
  transferLanding() {
    Scroll() {
      Column({ space: 12 }) {
        Text($r('app.string.uigf_help'))
          .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        if (this.loadFailed) {
          if (this.vm.savedPendingRead) {
            Text($r('app.string.wish_saved_reload')).fontSize(14).fontColor($r('app.color.text_secondary'))
          }
          Button(this.vm.savedPendingRead ? $r('app.string.common_retry') : $r('app.string.common_error'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .hoverEffect(HoverEffect.Highlight)
            .onClick((): void => { this.reloadData(); })
        } else if (!this.initialized) {
          Loading()
        } else {
          Row({ space: 8 }) {
            Button($r('app.string.uigf_import'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .layoutWeight(1).height(44).enabled(!this.vm.isTransferring).hoverEffect(HoverEffect.Highlight)
              .onClick((): void => { this.uigfImport(); })
            Button($r('app.string.uigf_export'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .layoutWeight(1).height(44).hoverEffect(HoverEffect.Highlight).enabled(!this.vm.isTransferring && this.vm.archives.length > 0)
              .onClick((): void => { this.prepareUigfExport(); })
          }.width('100%')
          if (this.vm.archives.length === 0) {
            Text($r('app.string.ui_settings_no_wish_archives')).fontSize(12)
              .fontColor($r('app.color.text_secondary')).width('100%')
          }
          this.transferPanels()
        }
      }.width('100%').padding(16)
    }.width('100%').height('100%').align(Alignment.Top)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  build() {
    Stack() {
      if (this.transferOnly) {
        this.transferContent()
      } else {
        this.gachaContent()
      }
    }.width('100%').height('100%')
      .bindContentCover(this.refreshVisible && this.routeVisible && this.foreground, this.refreshDialog(), {
        backgroundColor: Color.Transparent,
        transition: Motion.wishCover(this.reduceMotion),
        onWillDismiss: this.dismissRefresh(this.progressFrame.ticket)
      })
      .bindSheet($$this.showUigfSheet, this.transferReview(), {
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
        width: this.isWide ? 680 : undefined, height: '88%', showClose: true, dragBar: true,
        title: { title: this.showExportOptions ? $r('app.string.uigf_export') : $r('app.string.uigf_import') },
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
        onWillDismiss: (action: DismissSheetAction): void => { this.dismissUigfSheet(action); },
      })
  }

  @Builder
  gachaContent() {
    Stack() {
      // 壁纸衬底：本页恒为 Index 壳层内嵌（壳层已铺壁纸），PageBackdrop 渲染为空仅透传
      PageBackdrop({ embedMode: true })
      Column() {
        Column() {
          if (this.isWide) {
            PageToolbar({ leading: (): void => this.toolbarLeading(), trailing: (): void => this.toolbarActions() })
          } else {
            PageToolbar({ leading: (): void => this.compactToolbar() })
          }
        }.width('100%').padding({ left: 16, right: 16, top: 6, bottom: 8 })
          .enabled(this.initialized && !this.loadFailed)

        if (this.initialized && !this.loadFailed && this.pivotIndex < 4 && this.vm.adjustedRanks(this.beyondMode) > 0) {
          Column() {
            Text($r('app.string.wish_rank_notice', this.vm.adjustedRanks(this.beyondMode)))
              .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
          }.width('100%').padding({ left: 16, right: 16, bottom: 8 })
        }
        if (this.loadFailed) {
          Column({ space: 12 }) {
            if (this.vm.savedPendingRead) {
              Text($r('app.string.wish_saved_reload')).fontSize(14).fontColor($r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
            }
            Button(this.vm.savedPendingRead ? $r('app.string.common_retry') : $r('app.string.common_error'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
              .onClick((): void => { this.reloadData(); })
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(16)
        } else if (!this.initialized) {
          Column() { Loading() }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.isWide && this.pivotIndex === 0) {
          Column({ space: 8 }) {
            if (this.hasTransferPanels()) {
              Scroll() {
                Column({ space: 10 }) { this.transferPanels() }.width('100%')
              }
                .width('100%')
                .constraintSize({ maxHeight: this.areaHeight * 0.4 })
                .scrollBar(BarState.Auto)
                .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
                .align(Alignment.TopStart)
            }
            this.poolCardsArea()
          }.width('100%').layoutWeight(1)
            .padding({ left: POOL_VIEW_INSET, right: POOL_VIEW_INSET, bottom: 16 })
        } else if (this.pivotIndex === 2 || this.pivotIndex === 3) {
          Column() {
            if (this.pivotIndex === 2) { this.collectionList(this.avatarRows) }
            else { this.collectionList(this.weaponRows) }
          }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
        } else if (!this.beyondMode && this.pivotIndex === 4 && !this.vm.isPreparingImport && !this.vm.isRefreshing &&
          !this.showUrlInput) {
          Column() {
            WishHistoryPage({ embedMode: true, showHeader: false, routeVisible: this.routeVisible,
              embeddedBack: this.embeddedBack, backIndex: 1 })
          }.width('100%').layoutWeight(1)
        } else {
          Scroll() {
            Column({ space: 10 }) {
              this.transferPanels()

              if (this.vm.currentArchiveId > 0 && !this.isWide && this.pivotIndex === 0) {
                this.poolTabs()
              }

              if (this.pivotIndex === 0) {
                this.poolCardsArea()
              } else if (this.pivotIndex === 1) {
                this.historyWishSection()
                if (this.vm.currentArchiveId > 0) { this.poolTabs() }
                this.recentSection()
              } else if (this.pivotIndex === 5) {
                this.distributionPanel()
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 16 })
            .alignItems(HorizontalAlign.Center)
          }
          .width('100%')
          .layoutWeight(1)
          .align(Alignment.Top)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      this.onPoolAreaChange(Number(newValue.width), Number(newValue.height));
    })
    }
    .width('100%')
    .height('100%')
  }

  /** Pivot 页签按钮 */
  @Builder
  pivotTab(index: number, label: Resource) {
    Stack({ alignContent: Alignment.Bottom }) {
      Text(label)
        .fontSize(14).fontWeight(this.pivotIndex === index ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.pivotIndex === index ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
        .padding({ left: 10, right: 10 }).height(44).maxLines(1)
      Row().width(22).height(3).borderRadius(2).backgroundColor($r('app.color.app_primary')).margin({ bottom: 2 })
        .scale({ x: this.pivotIndex === index ? 1 : 0.35, y: 1 })
        .opacity(this.pivotIndex === index ? 1 : 0)
        .animation(this.reduceMotion ? { duration: 0 } : Motion.easeOut(155))
    }.height(44).constraintSize({ minWidth: 44 }).borderRadius(6)
      .accessibilityText(label)
      .accessibilityDescription(this.pivotIndex === index ? $r('app.string.ui_option_selected') : $r('app.string.ui_option_unselected'))
      .hoverEffect(HoverEffect.Highlight)
      .onClick(() => { this.selectPivot(index); })
  }

  private selectPivot(index: number): void {
    this.pivotIndex = index;
    if (index === 1) { this.loadHistoryWishes(); }
  }

  /** 期次汇总（对齐 Windows PivotHistory：版本+池名+UP 五星/四星获取数+时间跨度） */
  async loadHistoryWishes(preloadBanners: boolean = true, periods?: GachaHistorySnapshot): Promise<void> {
    if (!this.displayVisible() || this.localePending || this.archiveLoading || this.vm.currentArchiveId <= 0 || this.historyLoading) {
      return;
    }
    if (this.historyLoadedFor === this.vm.currentArchiveId) {
      return;
    }
    this.historyLoading = true;
    this.historyError = '';
    const epoch: number = this.pageEpoch;
    const generation: number = ++this.historyGeneration;
    const archiveId: number = this.vm.currentArchiveId;
    try {
      const views: HistoryWishView[] = await GachaHistoryService.getInstance()
        .buildHistory(archiveId,
        PreferencesStore.getBool(PreferencesStore.KEY_GACHA_EMPTY_HISTORY, false), periods ?? this.vm.historySnapshot,
        (): boolean => this.displayVisible() && epoch === this.pageEpoch && generation === this.historyGeneration &&
          archiveId === this.vm.currentArchiveId);
      if (!this.displayVisible() || epoch !== this.pageEpoch || generation !== this.historyGeneration || archiveId !== this.vm.currentArchiveId) { return; }
      this.allowHistoryBanner = preloadBanners;
      this.historyWishes = views;
      this.historyLoadedFor = archiveId;
    } catch (e) {
      if (this.displayVisible() && epoch === this.pageEpoch && generation === this.historyGeneration && archiveId === this.vm.currentArchiveId) {
        this.historyError = 'unavailable';
      }
    } finally {
      if (generation === this.historyGeneration) { this.historyLoading = false; }
    }
  }

  @Builder
  historyWishSection() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text($r('app.string.gacha_period_title'))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text(`${this.historyWishes.length}`)
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
        Blank()
        Text($r('app.string.gacha_period_hint'))
          .fontSize(10)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')

      if (this.historyLoading || this.localePending) {
        Loading()
      } else if (this.historyError.length > 0) {
        Button($r('app.string.gacha_period_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
          .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.loadHistoryWishes(); })
      } else if (this.historyWishes.length === 0) {
        Text(this.vm.currentArchiveId > 0
          ? $r('app.string.gacha_period_no_data')
          : $r('app.string.gacha_period_no_archive'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ top: 6, bottom: 6 })
          .textAlign(TextAlign.Center)
      } else if (this.routeVisible && this.foreground) {
        GachaPeriodBrowser({ periods: this.historyWishes, selectedKey: this.historySelection,
          wide: this.isWide, loadBanner: this.allowHistoryBanner })
      }
    }.width('100%')
  }

  /** A row is immutable for its data-source key. Native List owns the whole available height. */
  @Builder
  private collectionTile(entry: ItemCountEntry, columns: number) {
    Column({ space: 4 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack({ alignContent: Alignment.BottomStart }) {
          Column() {
            if (entry.icon) {
              MetaIcon({ category: entry.itemType === '角色' ? 'AvatarIcon' : 'EquipIcon',
                name: entry.icon, iconSize: 52, passive: true, previewOnly: true, remoteFallback: false })
            } else {
              Text(entry.name ? entry.name.substring(0, 1) : '★').width(52).height(52).textAlign(TextAlign.Center)
                .fontSize(18).fontWeight(FontWeight.Bold).fontColor(WikiItemQuality.ink(entry.rankType))
            }
          }.width(52).height(52).borderRadius(14).clip(true).backgroundColor($r('app.color.card_inner_tint'))
            .border({ width: 1.5, color: GachaLogPage.pullColor(entry.rankType) })
            .opacity(entry.count === 0 ? 0.4 : 1).accessibilityLevel('no-hide-descendants')
          if (entry.elementId > 0) {
            Row() {
              MetaIcon({ category: 'IconElement', name: WikiMetaService.elementIconById(entry.elementId),
                iconSize: 16, passive: true, previewOnly: true, remoteFallback: false })
            }.padding(2).borderRadius(10).backgroundColor($r('app.color.icon_dark_chip')).accessibilityLevel('no')
          }
        }.margin({ top: 6, right: 4 })
        Text('×' + entry.count).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.image_foreground'))
          .padding({ left: 5, right: 5, top: 1, bottom: 1 }).borderRadius(8)
          .backgroundColor($r('app.color.image_scrim'))
          .accessibilityText(entry.count === 0 ? $r('app.string.wish_collection_missing') :
            $r('app.string.wish_collection_obtained', entry.count))
      }
      Text(GachaLogPage.cleanName(entry.name)).fontSize(12).fontColor($r('app.color.text_primary'))
        .width('100%').textAlign(TextAlign.Center).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        .accessibilityText(GachaLogPage.cleanName(entry.name))
      if (entry.elementId > 0 || entry.weaponType > 0) {
        Text(WikiLabel.display(entry.elementId > 0 ? WikiMetaService.elementNameById(entry.elementId) :
          WikiMetaService.weaponTypeName(entry.weaponType)))
          .fontSize(11).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
          .constraintSize({ maxWidth: '100%' }).padding({ left: 5, right: 5, top: 2, bottom: 2 })
          .borderRadius(6).backgroundColor($r('app.color.card_inner_tint'))
      }
    }.width(100 / columns + '%').padding({ left: 2, right: 2 }).accessibilityGroup(true)
  }

  @Builder
  private collectionRow(row: GachaCollectionRow) {
    if (!row.count) {
      Text($r('app.string.wish_collection_empty')).fontSize(14).fontColor($r('app.color.text_secondary'))
        .width('100%').padding({ top: 24, bottom: 24 }).textAlign(TextAlign.Center)
    } else {
      Column({ space: 10 }) {
        if (row.first) {
          if (row.start > 0) { Divider().color($r('app.color.divider')) }
          Row({ space: 8 }) {
            Text(WikiItemQuality.label(row.rank)).fontColor(WikiItemQuality.ink(row.rank))
              .fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1)
            Text($r('app.string.wish_collection_count', row.count)).fontSize(12).fontColor($r('app.color.text_secondary'))
          }.width('100%')
        }
        Row() {
          ForEach(row.visibleItems(), (entry: ItemCountEntry) => {
            this.collectionTile(entry, row.columns)
          }, (_entry: ItemCountEntry, index: number): string => row.key + '_' + index)
        }.width('100%').alignItems(VerticalAlign.Top)
      }.width('100%').padding({ bottom: row.last ? 14 : 4 })
    }
  }

  @Builder
  private collectionList(source: GachaCollectionRows) {
    Column() {
      List({ space: 10 }) {
        if (this.hasTransferPanels()) {
          ListItem() { Column({ space: 10 }) { this.transferPanels() }.width('100%') }
        }
        LazyForEach(source, (row: GachaCollectionRow) => {
          ListItem() { this.collectionRow(row) }
        }, (row: GachaCollectionRow): string => row.key)
      }.width('100%').height('100%').cachedCount(2).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        .onAreaChange((_old: Area, area: Area): void => source.resize(Number(area.width)))
    }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, top: 12 })
      .borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  private invalidatePoolSelection(): void {
    this.poolSelectionRequest++;
    this.poolItemsLoading = false;
    this.poolItemsFailed = false;
  }

  /** 总览直接使用已加载的全档统计，明细读盘和重试只影响当前历史列表。 */
  private async selectPool(type: number): Promise<void> {
    if (!this.pageActive || this.vm.isRefreshing || this.vm.isTransferring ||
      GachaType.isBeyond(type) !== this.beyondMode) { return; }
    const request: number = ++this.poolSelectionRequest;
    const epoch: number = this.pageEpoch;
    const current: () => boolean = (): boolean => this.pageActive && epoch === this.pageEpoch &&
      request === this.poolSelectionRequest && type === this.vm.currentPoolType;
    this.poolItemsFailed = false;
    this.poolItemsLoading = !this.beyondMode;
    this.historySource.notifyDataReload([]);
    const pending: Promise<void> = this.vm.selectPool(type, !this.beyondMode);
    this.syncPoolCards();
    try {
      await pending;
      if (current()) { this.syncHistorySource(); }
    } catch (_) {
      if (current()) { this.poolItemsFailed = true; }
    } finally { if (current()) { this.poolItemsLoading = false; } }
  }
  /** 胡桃云经验分布未接入（占位）：本移植版不提供云统计，不做任何预测。 */
  @Builder
  distributionPanel() {
    Column({ space: 6 }) {
      Text($r('app.string.wish_distribution')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text($r('app.string.wish_distribution_scope'))
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14)
      .borderRadius($r('app.float.card_radius')).attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }
}
