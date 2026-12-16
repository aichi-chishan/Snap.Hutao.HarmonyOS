/**
 * SettingPage.ets（@Entry）
 * 设置：主题、沉浸光感、每日背景、便笺自动刷新、祈愿数据管理（清空/删除归档）、账号与数据入口、退出登录。
 */
import { LengthMetrics, ShowDialogSuccessResponse } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { bundleManager } from '@kit.AbilityKit';
import { JsonDocument } from '../data/local/JsonDocument';
import { picker } from '@kit.CoreFileKit';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { UserService } from '../service/UserService';
import { DailyNoteService } from '../service/DailyNoteService';
import { GachaArchiveManageService, GachaArchiveRowInfo } from '../service/GachaArchiveManageService';
import lazy { GachaLogPage } from './GachaLogPage';
import lazy { DownloadLibraryPanel } from '../components/DownloadLibraryPanel';
import lazy { WindowsImportPanel } from '../components/WindowsImportPanel';
import { Logger } from '../common/Logger';
import { Motion } from '../common/Motion';
import { GachaArchiveSettingRow } from '../components/GachaArchiveSettingRow';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { PageHeader } from '../components/PageHeader';
import { PageBackdrop } from '../components/PageBackdrop';
import EntryAbility from '../entryability/EntryAbility';
import { GameDataService, GameDataUpdateStatus } from '../service/GameDataService';
import { GameDataUpdater } from '../data/remote/GameDataUpdater';
import { RiskVerifyService } from '../service/RiskVerifyService';
import { AiSettings } from '../components/AiSettings';
import { AppButtonModifier, UiSurface, InsetSurfaceModifier, CardSurfaceModifier, ControlMaterialModifier, SelectMaterialModifier, FieldSurfaceModifier } from '../common/UiSurface';
import { BackupService, BackupReview, BackupResult } from '../service/BackupService';
import { SupportService } from '../service/SupportService';
import { BackgroundMediaService } from '../service/BackgroundMediaService';
import { WallpaperFolderService } from '../service/WallpaperFolderService';
import { BackgroundTaskSettings } from '../components/BackgroundTaskSettings';
import { MediaCacheMeasurement, MediaCacheService } from '../service/MediaCacheService';
import { BundledIconCleanup, IconCleanupResult } from '../service/BundledIconCleanup';
import { AppLocaleService } from '../service/AppLocaleService';
import { AppLanguageChoice, MaterialChoice } from '../components/AppearanceChoices';
import { CalendarWeekService } from '../service/CalendarWeekService';
import { OfficialWebShareMode, OfficialWebShareService } from '../service/OfficialWebShareService';
import { CommonOutcome, CommonOutcomeId } from '../model/CommonOutcome';
import { CommonOutcomeText } from '../model/CommonOutcomeText';

const TAG: string = 'SettingPage';
const SETTING_GROUPS: string[] = ['appearance', 'storage', 'verification', 'ai', 'account', 'home', 'other'];

/** 主页卡片配置行（对齐 Windows SettingHomeCardViewModel：IsPresented + Order） */
class HomeCardRow {
  key: string = '';
  name: string = '';
  presented: boolean = true;
  order: number = 0;
}

@Component
export struct SettingPage {
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
  @Prop embedMode: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('syncLocale') localeVersion: number = 0;
  @State showGroupIndex: boolean = false;
  @State private transferWidth: number = 0;
  private readonly settingsScroller: Scroller = new Scroller();
  @State private selectedGroup: string = 'appearance';
  private readonly groupPositions: Map<string, number> = new Map<string, number>();
  @State themeMode: string = 'system';
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  @State mediaIndex: number = 0;
  @State mediaMuted: boolean = true;
  @State mediaLoop: boolean = true;
  @State importingVideo: boolean = false;
  @State selectedVideos: number = 0;
  @StorageProp('backgroundMediaVersion') @Watch('syncMediaSettings') mediaVersion: number = 0;
  @State firstWeekday: number = 1;
  @State webShareMode: OfficialWebShareMode = OfficialWebShareMode.Copy;
  @StorageProp('backgroundMediaStatus') mediaStatus: string = '';
  private mediaTypes: string[] = ['none', 'local', 'official'];
  private mediaOptions: SelectOption[] = [{ value: $r('app.string.ui_exception_close') }, { value: $r('app.string.ui_setting_background_media_local_folder') }, { value: $r('app.string.ui_setting_background_media_official_launcher_video') }];
  private weekdayOptions: SelectOption[] = [{ value: $r('app.string.ui_weekday_sunday') },
    { value: $r('app.string.ui_weekday_monday') }, { value: $r('app.string.ui_weekday_tuesday') },
    { value: $r('app.string.ui_weekday_wednesday') }, { value: $r('app.string.ui_weekday_thursday') },
    { value: $r('app.string.ui_weekday_friday') }, { value: $r('app.string.ui_weekday_saturday') }];
  @State autoRefresh: boolean = false;
  @State interval: number = 30;
  @State ambientLevel: number = 1;
  /** 界面材质（普通/高级）与高级材质级别（跟随系统推荐/低/中/高）——UiSurface 令牌层 */
  @StorageLink('materialMode') materialModeNum: number = 0;
  @StorageLink('materialLevel') materialLevelNum: number = -1;
  @State dailyBgEnabled: boolean = true;
  /** 背景图片来源（none/local/bing） */
  @StorageLink('bgType') bgType: string = 'local';
  @StorageProp('bgFolderPath') bgFolderPath: string = '';
  @State bgFolderPicking: boolean = false;
  @StorageProp('bgCopyright') bgCopyright: string = '';
  @StorageProp('bgSourceUrl') bgSourceUrl: string = '';
  @StorageProp('dailyWallpaperState') dailyWallpaperState: string = '';
  private readonly wallpaperTypes: string[] = ['none', 'local', 'bing', 'hutao', 'hoyoplay'];
  private readonly wallpaperOptions: SelectOption[] = [
    { value: $r('app.string.ui_wallpaper_none') }, { value: $r('app.string.ui_wallpaper_local') },
    { value: $r('app.string.ui_wallpaper_bing') }, { value: $r('app.string.ui_wallpaper_daily') },
    { value: $r('app.string.ui_wallpaper_launcher') },
  ];
  /** 数据源管理（GitHub 元数据更新） */
  @State dataBusy: boolean = false;
  @State dataDone: number = 0;
  @State dataTotal: number = 0;
  @State dataReusedFiles: number = 0;
  @State dataReusedBytes: number = 0;
  @State dataVersion: string = '';
  @State dataPending: ResourceStr = '';
  @State dataChecking: boolean = false;
  @State dataCanRollback: boolean = false;
  @State dataCanCancel: boolean = false;
  @State dataPhase: ResourceStr = '';
  @State dataCancelling: boolean = false;
  private dataOperationId: number = 0;
  private dataReview: number = 0;
  private dataUnsubscribe: (() => void) | undefined = undefined;
  private dataCancelPending: boolean = false;
  private dataViewActive: boolean = false;
  private dataGeneration: number = 0;
  private dataCheckPending: boolean = false;
  private dataUpdatePending: boolean = false;
  private dataConfirmationPending: boolean = false;
  @State dataHasUpdate: ResourceStr = '';
  @State manualDataFiles: number = 0;
  @State dataUrl: string = '';
  /** The sheet owns a draft. Only the explicit save button transfers it to an existing handler. */
  @State private showAddressEditor: boolean = false;
  @State private editingVerification: boolean = false;
  @State private addressDraft: string = '';
  @State private addressRevision: number = 0;
  @State urlInput: string = '';
  /** 极验自定义组合接口编辑弹窗（对齐 Windows 无感验证 GeetestCustomUrlDialog） */
  @State geetestInput: string = '';
  /** AI 分析（账号洞察）：通道与自定义 API 配置（对齐 Windows 2.0 AI 设置，双通道） */
  /** 应用版本与更新检查（GitHub Releases） */
  @State appVersion: string = '';
  @State backgroundControlsActive: boolean = false;
  /** 顶部用户卡（对齐 Windows 用户区：头像 + 昵称；currentUserId 变化驱动刷新） */
  @StorageLink('currentUserId') @Watch('refreshUserCard') currentUserIdNum: number = 0;
  @State userAvatar: string = '';
  @State userNickname: string = '';
  /** 每日一图加载状态（选中该背景时展示） */
  /** 读取主页卡片配置行（按用户顺序排序） */
  private loadHomeCardRows(): void {
    const rows: HomeCardRow[] = [];
    for (let i = 0; i < PreferencesStore.HOME_CARD_KEYS.length; i++) {
      const key: string = PreferencesStore.HOME_CARD_KEYS[i];
      const r: HomeCardRow = new HomeCardRow();
      r.key = key;
      r.name = PreferencesStore.HOME_CARD_NAMES[i];
      r.presented = PreferencesStore.getHomeCardPresented(key);
      r.order = PreferencesStore.getHomeCardOrder(key);
      rows.push(r);
    }
    rows.sort((a: HomeCardRow, b: HomeCardRow) => a.order - b.order);
    this.homeCardRows = rows;
  }

  /** 卡片显隐切换（立即生效：持久化 + bump 版本戳让主页重排） */
  private toggleHomeCard(row: HomeCardRow, presented: boolean): void {
    PreferencesStore.setHomeCardPresented(row.key, presented);
    this.loadHomeCardRows();
    this.bumpHomeCardsVersion();
  }

  /** 卡片上移/下移（delta=-1/+1）：与相邻卡片交换顺序值 */
  private moveHomeCard(row: HomeCardRow, delta: number): void {
    const idx: number = this.homeCardRows.indexOf(row);
    const otherIdx: number = idx + delta;
    if (idx < 0 || otherIdx < 0 || otherIdx >= this.homeCardRows.length) {
      return;
    }
    const other: HomeCardRow = this.homeCardRows[otherIdx];
    PreferencesStore.setHomeCardOrder(row.key, other.order);
    PreferencesStore.setHomeCardOrder(other.key, row.order);
    this.loadHomeCardRows();
    this.bumpHomeCardsVersion();
  }

  /** 主页卡片配置版本戳（Index 订阅重读配置） */
  private bumpHomeCardsVersion(): void {
    const v: number = (AppStorage.get<number>('homeCardsVersion') ?? 0) + 1;
    AppStorage.setOrCreate<number>('homeCardsVersion', v);
  }

  /** 主页游戏活动区域设置（对齐 Windows：日历显示默认开 / 未在进行中活动默认关） */
  @State homeActCalendarShown: boolean = true;
  @State homeActPreview: boolean = false;
  /** 主页卡片配置行（显隐 + 顺序，对齐 Windows SettingHomeCardViewModel） */
  @State homeCardRows: HomeCardRow[] = [];
  /** 自动签到开关（默认开，对齐 Windows AutoSignInEnabled 默认 true） */
  @State autoSignIn: boolean = true;
  @StorageProp('isLoggedIn') isLoggedIn: boolean = false;
  /** 祈愿归档（数据管理） */
  @State gachaRows: GachaArchiveRowInfo[] = [];
  private readonly gachaSource: SimpleDataSource<GachaArchiveRowInfo> = new SimpleDataSource<GachaArchiveRowInfo>([]);
  private gachaVisible: boolean = false;
  @State private gachaLoaded: boolean = false;
  @State showUigfTransfer: boolean = false;
  @State showWindowsImport: boolean = false;
  @State private backupBusy: boolean = false;
  private backupPrompt: number = 0;
  @StorageProp('gachaDataVersion') @Watch('invalidateGachaRows') gachaVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('invalidateGachaRows') gachaRestore: number = 0;
  @State gachaActionBusy: boolean = false;
  @State gachaReadFailed: boolean = false;
  @State gachaReading: boolean = false;
  private gachaRead: number = 0;
  private gachaReview: number = 0;
  @State gachaEmptyOverview: boolean = false;
  @State gachaEmptyHistory: boolean = false;
  @State gachaUnobtained: boolean = false;
  /** 仅在存储区域可见时统计，原图下载和已确认的清理保持各自的生命周期。 */
  @State private storageVisible: boolean = false;
  @StorageProp('appForeground') @Watch('refreshMediaCacheSize') private storageForeground: boolean = true;
  @StorageProp('storageUsageVersion') @Watch('onStorageUsageChanged') private storageUsageVersion: number = 0;
  @State mediaCacheSize: string = '';
  @State private mediaCachePartial: boolean = false;
  /** 缓存清理进行中（防重复点击） */
  @State mediaCacheBusy: boolean = false;
  private mediaCachePending: boolean = false;
  @State private checkingIcons: boolean = false;
  @State private cancelIconCheck: boolean = false;
  @State private iconCleanupSummary: IconCleanupResult | undefined = undefined;
  private mediaCacheRead: number = 0;
  private mediaCacheVisit: number = 0;

  aboutToAppear(): void {
    this.loadPreferences();
    this.refreshUserCard();
    this.backgroundControlsActive = true;
    this.attachDataUpdates();
    this.mediaCacheBusy = this.mediaCachePending;
    if (!this.mediaCachePending) { this.checkingIcons = false; this.cancelIconCheck = false; }
    this.loadAppVersion();
    this.gachaActionBusy = false;
    this.backupBusy = false;
    this.gachaLoaded = false;
  }

  private loadPreferences(): void {
    this.syncLocale();
    this.gachaEmptyOverview = PreferencesStore.getBool(PreferencesStore.KEY_GACHA_EMPTY_OVERVIEW, false);
    this.gachaEmptyHistory = PreferencesStore.getBool(PreferencesStore.KEY_GACHA_EMPTY_HISTORY, false);
    this.gachaUnobtained = PreferencesStore.getBool(PreferencesStore.KEY_GACHA_UNOBTAINED, false);
    this.syncMediaSettings();
    this.firstWeekday = CalendarWeekService.firstDayOfWeek();
    this.themeMode = PreferencesStore.getThemeMode();
    this.webShareMode = OfficialWebShareService.shareMode();
    Motion.setReducedMotion(PreferencesStore.getReduceMotionEnabled());
    this.autoRefresh = PreferencesStore.getAutoRefreshEnabled();
    this.interval = PreferencesStore.getRefreshIntervalMinutes();
    // 界面材质（UiSurface 令牌层；StorageLink 与壳层共享同一状态，切换即时生效）
    this.materialModeNum = PreferencesStore.getMaterialMode();
    this.materialLevelNum = PreferencesStore.getMaterialLevel();
    this.dailyBgEnabled = PreferencesStore.getDailyBgEnabled();
    this.dataUrl = GameDataUpdater.manifestUrl();
    this.geetestInput = RiskVerifyService.getCustomCompositeUrl();
    this.homeActCalendarShown = PreferencesStore.getHomeActCalendar();
    this.autoSignIn = PreferencesStore.getAutoSignInEnabled();
    this.loadHomeCardRows();
    this.homeActPreview = PreferencesStore.getHomeActPreview();
  }

  private async openWallpaperSource(): Promise<void> {
    if (this.bgSourceUrl.length === 0) { return; }
    try {
      await this.getHostContext()?.openLink(this.bgSourceUrl);
    } catch (_) {
      this.toast(CommonOutcomeText.text(new CommonOutcome(CommonOutcomeId.Failed), AppLocaleService.current()));
    }
  }

  /** 当前应用版本号（bundleManager versionName） */
  private loadAppVersion(): void {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.appVersion = info.versionName;
    } catch (e) {
      Logger.warn('SettingPage', `versionName fail: ${(e as Error).message}`);
    }
  }

  private getHostContext(): common.UIAbilityContext | undefined {
    const ctx = this.getUIContext().getHostContext();
    return ctx !== undefined ? ctx as common.UIAbilityContext : undefined;
  }

  private canStartBackup(): boolean {
    return this.dataViewActive && this.backgroundControlsActive && !this.backupBusy &&
      !this.gachaActionBusy && !this.showWindowsImport && !UserService.getInstance().isSessionTransitionPending();
  }

  private backupCurrent(generation: number, session: number): boolean {
    return this.dataViewActive && generation === this.dataGeneration &&
      session === UserService.getInstance().sessionRevision() && !UserService.getInstance().isSessionTransitionPending();
  }

  async exportBackup(): Promise<void> {
    if (!this.canStartBackup()) { return; }
    const generation: number = this.dataGeneration;
    const session: number = UserService.getInstance().sessionRevision();
    const current = (): boolean => this.backupCurrent(generation, session);
    this.backupBusy = true;
    try {
      const json: string = await BackupService.getInstance().buildBackupJson();
      if (!current()) { return; }
      const document: JsonDocument = await JsonDocument.prepare(json, BackupService.MAX_FILE_BYTES);
      if (!current()) { return; }
      const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      opts.newFileNames = [`hutao_backup_${Date.now()}.json`];
      const uris: string[] = await new picker.DocumentViewPicker().save(opts);
      if (uris.length !== 1 || !current()) { return; }
      await document.write(uris[0], current);
      if (current()) { this.toast($r('app.string.backup_saved')); }
    } catch (_) {
      if (current()) { this.toast($r('app.string.backup_save_failed')); }
    } finally {
      if (this.dataViewActive && generation === this.dataGeneration) { this.backupBusy = false; }
    }
  }

  private async confirmRestoreBackup(summary: BackupReview): Promise<boolean> {
    const context: common.UIAbilityContext | undefined = this.getHostContext();
    if (!this.backgroundControlsActive || context === undefined) { return false; }
    const prompt: number = ++this.backupPrompt;
    const label = (resource: Resource): string => context.resourceManager.getStringSync(resource.id);
    const kept: string = label($r('app.string.backup_kept'));
    const row = (resource: Resource, count: number): string => label(resource) + ' · ' + (count < 0 ? kept : String(count));
    const details: string[] = [
      label($r('app.string.ui_settings_restore_confirm')),
      summary.exportedAt > 0 ? `v${summary.version} · ${new Date(summary.exportedAt * 1000).toLocaleString()}` : `v${summary.version}`,
      row($r('app.string.ui_section_account'), summary.accounts),
      row($r('app.string.ui_section_wish'), summary.wishes),
      row($r('app.string.ui_nav_achievement'), summary.achievements),
      row($r('app.string.ui_nav_cultivation'), summary.projects),
      row($r('app.string.backup_challenges'), summary.challenges),
      row($r('app.string.ui_nav_backpack'), summary.backpackItems),
      row($r('app.string.roster_archives'), summary.characterArchives),
      label($r('app.string.backup_warning')),
    ];
    const choice: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
      systemMaterial: UiSurface.dialogMaterial(),
      title: $r('app.string.ui_settings_restore_backup'),
      message: details.join('\n'),
      buttons: [
        { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
        { text: $r('app.string.ui_action_restore'), color: $r('app.color.danger') },
      ],
    }).catch((): undefined => undefined);
    return choice?.index === 1 && this.backgroundControlsActive && prompt === this.backupPrompt;
  }

  async restoreBackup(): Promise<void> {
    if (!this.canStartBackup()) { return; }
    const generation: number = this.dataGeneration;
    const session: number = UserService.getInstance().sessionRevision();
    const current = (): boolean => this.backupCurrent(generation, session);
    this.backupBusy = true;
    try {
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['JSON|.json'];
      const uris: string[] = await new picker.DocumentViewPicker().select(opts);
      if (uris.length !== 1 || !current()) { return; }
      const text: string = await JsonDocument.read(uris[0], BackupService.MAX_FILE_BYTES, current);
      if (!current()) { return; }
      const result: BackupResult = await BackupService.getInstance().restoreFromText(text,
        (summary: BackupReview): Promise<boolean> => this.confirmRestoreBackup(summary), current);
      // A successful restore itself advances the session revision. Only the page still needs to match.
      if (!this.dataViewActive || generation !== this.dataGeneration || result.cancelled) { return; }
      if (result.ok && !result.needsRecovery) {
        this.loadPreferences();
        this.applyTheme(this.themeMode);
        this.refreshUserCard();
        // Every mounted settings view receives the restore notification, including after a cleanup failure.
      }
      this.toast(result.needsRecovery ? $r('app.string.backup_recovery') :
        result.ok ? $r('app.string.backup_restored') : $r('app.string.backup_restore_failed'));
    } catch (_) {
      if (current()) { this.toast($r('app.string.backup_restore_failed')); }
    } finally {
      if (this.dataViewActive && generation === this.dataGeneration) { this.backupBusy = false; }
    }
  }

  /** 保存极验自定义组合接口（留空禁用） */
  applyGeetestUrl(): void {
    const template: string = this.geetestInput.trim();
    PreferencesStore.setString(PreferencesStore.KEY_GEETEST_CUSTOM_URL, template);
    this.showAddressEditor = false;
    this.toast(template.length > 0 ? '已保存，触发人机验证时优先尝试自动过验' : '已清除，恢复弹窗验证');
  }

  /** 只发布最后一次读取。数据或页面变化后旧弹窗不再有权删除。 */
  async loadGachaRows(): Promise<void> {
    if (!this.dataViewActive) { return; }
    const request: number = ++this.gachaRead;
    this.gachaReading = true;
    this.gachaReadFailed = false;
    try {
      const rows: GachaArchiveRowInfo[] = await GachaArchiveManageService.getInstance().listRows();
      if (this.dataViewActive && request === this.gachaRead) {
        this.gachaSource.notifyDataReload(rows);
        this.gachaRows = rows;
      }
    } catch (e) {
      if (!this.dataViewActive || request !== this.gachaRead) { return; }
      this.gachaRows = [];
      this.gachaSource.notifyDataReload([]);
      this.gachaReadFailed = true;
      Logger.warn(TAG, 'load gacha rows failed');
    } finally {
      if (this.dataViewActive && request === this.gachaRead) {
        this.gachaLoaded = true;
        this.gachaReading = false;
      }
    }
  }

  private invalidateGachaRows(): void {
    this.gachaRead++;
    this.gachaReading = false;
    this.gachaLoaded = false;
    this.gachaVisibility(this.gachaVisible);
  }

  private gachaVisibility(visible: boolean): void {
    this.gachaVisible = visible;
    if (visible && this.dataViewActive && this.backgroundControlsActive && !this.gachaLoaded && !this.gachaReading) {
      this.loadGachaRows();
    }
  }

  private async confirmGachaRemoval(row?: GachaArchiveRowInfo): Promise<void> {
    if (!this.dataViewActive || !this.backgroundControlsActive || this.gachaActionBusy || this.backupBusy ||
      !this.gachaLoaded || this.gachaReadFailed || this.gachaReading) { return; }
    const all: boolean = row === undefined;
    // Use the owned data source, never the child component's copied @Prop or an old menu's row.
    const rows: GachaArchiveRowInfo[] = this.gachaSource.getItems();
    const targets: GachaArchiveRowInfo[] = row === undefined ? rows.slice() :
      rows.filter((item: GachaArchiveRowInfo): boolean => item.id === row.id && item.uid === row.uid &&
        item.restoreVersion === row.restoreVersion && item.physicalCount === row.physicalCount &&
        item.lastRowId === row.lastRowId && item.count === row.count);
    if (targets.length === 0) { return; }
    const review: number = ++this.gachaReview;
    const read: number = this.gachaRead;
    this.gachaActionBusy = true;
    try {
      const choice: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
        systemMaterial: UiSurface.dialogMaterial(),
        title: all ? $r('app.string.ui_settings_delete_wish') : $r('app.string.ui_settings_delete_wish_archive'),
        message: row === undefined ? $r('app.string.ui_settings_delete_wish_confirm') :
          $r('app.string.uigf_delete_one', row.uid, row.count),
        buttons: [
          { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
          { text: all ? $r('app.string.ui_action_clear') : $r('app.string.ui_account_insights_delete'), color: $r('app.color.danger') },
        ],
      }).catch((): undefined => undefined);
      if (choice?.index !== 1 || !this.dataViewActive || !this.backgroundControlsActive ||
        review !== this.gachaReview || read !== this.gachaRead) { return; }
      GachaArchiveManageService.getInstance().deleteReviewed(targets, all);
      this.toast(all ? $r('app.string.uigf_delete_all_done') : $r('app.string.uigf_delete_done'));
    } catch (_) {
      if (this.dataViewActive && review === this.gachaReview) {
        this.toast($r('app.string.uigf_delete_changed'));
        this.loadGachaRows();
      }
    } finally {
      if (this.dataViewActive && review === this.gachaReview) { this.gachaActionBusy = false; }
    }
  }

  toast(msg: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1500 });
  }

  /** 让自动刷新设置实时生效 */
  syncAutoTimer(): void {
    if (this.autoRefresh) {
      DailyNoteService.getInstance().startAutoRefresh(PreferencesStore.getRefreshIntervalMinutes());
    } else {
      DailyNoteService.getInstance().stopAutoRefresh();
    }
  }

  private applyReduceMotion(enabled: boolean): void {
    PreferencesStore.setReduceMotionEnabled(enabled);
    Motion.setReducedMotion(enabled);
  }

  applyTheme(mode: string): void {
    if (mode !== 'system' && mode !== 'dark' && mode !== 'light') { return; }
    const host = this.getUIContext().getHostContext();
    if (host === undefined) { return; }
    const previous: string = PreferencesStore.getThemeMode();
    try {
      PreferencesStore.setThemeMode(mode);
      EntryAbility.changeTheme(host.getApplicationContext(), mode);
      this.themeMode = mode;
    } catch (_) {
      this.themeMode = previous;
      PreferencesStore.setThemeMode(previous);
      Logger.warn(TAG, 'applyTheme fail');
      this.toast($r('app.string.ui_save_failed'));
    }
  }

  /** 顶部用户卡数据刷新（登录/切换/退出时由 currentUserId 变化驱动） */
  refreshUserCard(): void {
    const user = UserService.getInstance().getCurrentUser();
    this.userAvatar = user !== undefined ? user.avatar : '';
    this.userNickname = user !== undefined ? user.displayName : '';
  }

  /** 顶部用户卡（对齐 Windows 用户区：圆形头像 + 昵称；未登录显示登录入口） */
  @Builder
  userCard() {
    Row({ space: 12 }) {
      if (this.userAvatar.length > 0) {
        Image(this.userAvatar)
          .width(48)
          .height(48)
          .borderRadius(24)
          .objectFit(ImageFit.Cover)
          .backgroundColor($r('app.color.app_primary_bg'))
          .draggable(false)
      } else {
        Column() {
          Text(this.isLoggedIn && this.userNickname.length > 0 ? this.userNickname.substring(0, 1) : '旅')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.app_primary_text'))
        }
        .width(48)
        .height(48)
        .borderRadius(24)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.app_primary_bg'))
      }
      Column({ space: 3 }) {
        Text(this.isLoggedIn && this.userNickname.length > 0 ? this.userNickname : $r('app.string.ui_settings_not_logged_in'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.isLoggedIn ? $r('app.string.ui_settings_signed_in') : $r('app.string.ui_account_insights_no_account'))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Button(this.isLoggedIn ? $r('app.string.ui_section_account') : $r('app.string.page_title_login'),
        { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum, !this.isLoggedIn))
        .fontSize(13)
        .height(44)
        .accessibilityText(this.isLoggedIn ? '打开账号与数据' : '前往登录')
        .onClick(() => {
          this.getUIContext().getRouter().pushUrl({ url: this.isLoggedIn ? 'pages/UserPage' : 'pages/LoginPage' }).catch(() => {
          });
        })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
  }

  private setContentWidth(width: number): void {
    const wide: boolean = width >= 840;
    const target: number = wide ? Math.min(1040, Math.floor(width)) : 0;
    if (wide !== this.showGroupIndex) { this.showGroupIndex = wide; }
    if (target !== this.transferWidth) { this.transferWidth = target; }
  }

  @Builder
  header() {
    PageHeader({ title: $r('app.string.page_title_setting'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp })
  }

  @Builder
  sectionTitle(title: ResourceStr) {
    Text(title)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
      .margin({ top: 6, bottom: 2 })
  }

  private groupLabel(id: string): Resource {
    switch (id) {
      case 'appearance': return $r('app.string.ui_section_appearance');
      case 'storage': return $r('app.string.ui_section_storage');
      case 'verification': return $r('app.string.ui_section_verification');
      case 'ai': return $r('app.string.ui_section_ai');
      case 'account': return $r('app.string.ui_section_account');
      case 'home': return $r('app.string.ui_section_home');
      default: return $r('app.string.ui_section_other');
    }
  }

  @Builder
  groupTitle(id: string) {
    Row({ space: 8 }) {
      Divider().vertical(true).height(14).color($r('app.color.app_primary')).strokeWidth(3)
      Text(this.groupLabel(id))
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
    }
    .width('100%')
    .margin({ bottom: 4 })
    .alignItems(VerticalAlign.Center)
  }

  private updateGroup(): void {
    if (!this.showGroupIndex) { return; }
    const offset: number = this.settingsScroller.currentOffset().yOffset + 20;
    let active: string = SETTING_GROUPS[0];
    for (const id of SETTING_GROUPS) {
      const position: number | undefined = this.groupPositions.get(id);
      if (position !== undefined && position <= offset) { active = id; }
    }
    this.selectedGroup = this.settingsScroller.isAtEnd() ? SETTING_GROUPS[SETTING_GROUPS.length - 1] : active;
  }

  private scrollToGroup(id: string): void {
    const position: number | undefined = this.groupPositions.get(id);
    if (position === undefined || !Number.isFinite(position)) { return; }
    this.selectedGroup = id;
    this.settingsScroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, position - 12), animation: false });
  }

  @Builder
  groupIndex() {
    Scroll() {
      Column({ space: 2 }) {
        ForEach(SETTING_GROUPS, (id: string) => {
          Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
            Text(this.groupLabel(id))
              .width('100%')
              .textAlign(TextAlign.Start)
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
          }
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .padding({ left: 10, right: 10 })
            .backgroundColor(this.selectedGroup === id ? $r('app.color.app_primary_bg') : Color.Transparent)
            .borderRadius(UiSurface.INSET_RADIUS)
            .accessibilitySelected(this.selectedGroup === id)
            .accessibilityGroup(true)
            .hoverEffect(HoverEffect.Highlight).onClick(() => this.scrollToGroup(id))
        }, (id: string): string => id)
      }
      .width('100%')
      .padding(4)
      .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum, false))
      .border({ width: 1, color: $r('app.color.card_stroke'), radius: 12 })
    }
    .fadingEdge(true, UiSurface.scrollEdge(false, this.materialModeNum, this.materialLevelNum))
    .width(152)
    .height('100%')
    .padding({ left: 4, right: 12, top: 16 })
    .align(Alignment.TopStart)
    .scrollBar(BarState.Auto)
  }

  syncLocale(): void {
    this.firstWeekday = CalendarWeekService.firstDayOfWeek();
  }

  @Builder
  webShareSetting() {
    Flex({ direction: this.showGroupIndex ? FlexDirection.Row : FlexDirection.Column, space: { main: LengthMetrics.vp(12) } }) {
      Column({ space: 4 }) {
        Text($r('app.string.ui_web_share_title')).fontSize(14).fontColor($r('app.color.text_primary'))
        Text($r('app.string.ui_web_share_description')).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(this.showGroupIndex ? 1 : 0)
      Select([{ value: $r('app.string.ui_web_share_copy') }, { value: $r('app.string.ui_web_share_file') }])
        .attributeModifier(new SelectMaterialModifier(this.materialModeNum, this.materialLevelNum))
        .selected(this.webShareMode === OfficialWebShareMode.Copy ? 0 : 1)
        .value(this.webShareMode === OfficialWebShareMode.Copy ? $r('app.string.ui_web_share_copy') : $r('app.string.ui_web_share_file'))
        .width(this.showGroupIndex ? 208 : '100%')
        .constraintSize({ minHeight: 44 })
        .onSelect((index: number) => {
          this.webShareMode = index === 0 ? OfficialWebShareMode.Copy : OfficialWebShareMode.SavePng;
          OfficialWebShareService.setShareMode(this.webShareMode);
        })
    }
    .width('100%').padding(14)
    .attributeModifier(new InsetSurfaceModifier())
  }

  @Builder
  themeSection() {
    Flex({ wrap: FlexWrap.Wrap }) {
      this.themeChip('system', $r('app.string.ui_language_system'))
      this.themeChip('light', $r('app.string.ui_theme_light'))
      this.themeChip('dark', $r('app.string.ui_theme_dark'))
    }
    .width('100%')
  }

  private gachaDisplayLabel(key: string): Resource {
    if (key === PreferencesStore.KEY_GACHA_EMPTY_OVERVIEW) { return $r('app.string.ui_wish_show_empty_overview'); }
    if (key === PreferencesStore.KEY_GACHA_EMPTY_HISTORY) { return $r('app.string.ui_wish_show_empty_history'); }
    return $r('app.string.ui_wish_show_unobtained');
  }

  private gachaDisplayEnabled(key: string): boolean {
    if (key === PreferencesStore.KEY_GACHA_EMPTY_OVERVIEW) { return this.gachaEmptyOverview; }
    if (key === PreferencesStore.KEY_GACHA_EMPTY_HISTORY) { return this.gachaEmptyHistory; }
    return this.gachaUnobtained;
  }

  @Builder
  uigfTransferSheet() {
    GachaLogPage({ transferOnly: true })
  }

  @Builder
  windowsImportSheet() {
    WindowsImportPanel()
  }

  @Builder
  gachaDisplayOption(key: string) {
    Row({ space: 12 }) {
      Text(this.gachaDisplayLabel(key)).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.gachaDisplayEnabled(key) }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum))
        .selectedColor($r('app.color.app_primary'))
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText(this.gachaDisplayLabel(key))
        .onChange((checked: boolean): void => {
          if (key === PreferencesStore.KEY_GACHA_EMPTY_OVERVIEW) { this.gachaEmptyOverview = checked; }
          else if (key === PreferencesStore.KEY_GACHA_EMPTY_HISTORY) { this.gachaEmptyHistory = checked; }
          else { this.gachaUnobtained = checked; }
          PreferencesStore.setBool(key, checked);
          AppStorage.setOrCreate<number>('gachaDisplayVersion', (AppStorage.get<number>('gachaDisplayVersion') ?? 0) + 1);
        })
    }
    .width('100%').padding(14).constraintSize({ minHeight: 52 })
    .attributeModifier(new InsetSurfaceModifier())
  }

  @Builder
  wallpaperSelector() {
    Row({ space: 8 }) {
      Text($r('app.string.ui_section_background')).fontSize(14)
        .fontColor($r('app.color.text_primary')).layoutWeight(1)
      Select(this.wallpaperOptions)
        .attributeModifier(new SelectMaterialModifier(this.materialModeNum, this.materialLevelNum))
        .selected(this.wallpaperTypes.indexOf(this.bgType))
        .value(this.wallpaperOptions[Math.max(0, this.wallpaperTypes.indexOf(this.bgType))].value)
        .width(this.showGroupIndex ? 208 : '58%').constraintSize({ minHeight: 44 })
        .onSelect((index: number): void => {
          this.bgType = this.wallpaperTypes[index];
          PreferencesStore.setBackgroundImageType(this.bgType);
        })
    }.width('100%')
  }

  /** Detach observation without cancelling foreground work or writing torn-down State. */
  private onRouteVisibility(): void {
    if (this.routeVisible) { this.onPageShow(); } else { this.onPageHide(); }
  }

  onPageShow(): void {
    this.backgroundControlsActive = true;
    this.gachaVisibility(this.gachaVisible);
    this.onStorageUsageChanged();
  }

  onPageHide(): void { this.backgroundControlsActive = false; this.mediaCacheRead++; this.mediaCacheVisit++;
    this.showAddressEditor = false; this.addressDraft = '';
    this.dataReview++; this.backupPrompt++; this.gachaReview++; this.gachaActionBusy = false; }

  aboutToDisappear(): void {
    this.showAddressEditor = false;
    this.addressDraft = '';
    this.gachaReview++;
    this.gachaRead++;
    this.gachaReading = false;
    this.gachaVisible = false;
    this.gachaSource.notifyDataReload([]);
    this.storageVisible = false;
    this.mediaCacheRead++;
    this.mediaCacheVisit++;
    this.backgroundControlsActive = false;
    this.dataViewActive = false; this.dataGeneration++;
    this.dataUnsubscribe?.(); this.dataUnsubscribe = undefined;
  }

  private attachDataUpdates(): void {
    this.dataUnsubscribe?.(); this.dataUnsubscribe = undefined;
    this.dataViewActive = true; this.dataGeneration++;
    const generation: number = this.dataGeneration;
    this.dataChecking = this.dataCheckPending;
    this.refreshDataState();
    this.dataUnsubscribe = GameDataService.subscribeUpdate((status: GameDataUpdateStatus): void => {
      if (this.dataViewActive && generation === this.dataGeneration) { this.applyDataUpdateStatus(status); }
    });
  }

  private dataActionBlocked(): boolean {
    return this.dataCheckPending || this.dataUpdatePending || this.dataConfirmationPending ||
      !GameDataService.updateStatus().settled;
  }

  private applyDataUpdateStatus(status: GameDataUpdateStatus): void {
    if (!this.dataViewActive || status.id < this.dataOperationId) { return; }
    this.dataOperationId = status.id;
    this.dataBusy = this.dataUpdatePending || !status.settled;
    this.dataCanCancel = status.canCancel;
    this.dataCancelling = status.state === 'cancelling' && !status.settled;
    this.dataDone = status.done; this.dataTotal = status.total;
    this.dataReusedFiles = status.reusedFiles;
    this.dataReusedBytes = status.reusedBytes;
    if (status.state === 'preparing') { this.dataPhase = $r('app.string.ui_update_checking'); }
    else if (status.state === 'downloading') {
      this.dataPhase = $r('app.string.pack_tasks', status.activeFiles, status.done, status.total);
    } else if (status.state === 'validating') { this.dataPhase = $r('app.string.pack_validating'); }
    else if (this.dataCancelling) { this.dataPhase = $r('app.string.pack_stopping'); }
    else if (status.state === 'failed' && !status.settled) { this.dataPhase = $r('app.string.pack_draining'); }
    else { this.dataPhase = ''; }
    if (!status.settled) {
      this.manualDataFiles = 0;
      this.dataHasUpdate = '';
      return;
    }
    this.refreshDataState();
    this.manualDataFiles = status.state === 'available' ? status.total : 0;
    if (status.state === 'incompatible' || (status.state === 'failed' && GameDataService.isIncompatibleError(status.error))) {
      this.dataHasUpdate = $r('app.string.pack_incompatible');
    } else if (status.state === 'completed') {
      this.dataHasUpdate = this.dataPending !== '' ? '' : $r('app.string.ui_update_current');
    } else if (status.state === 'cancelled') { this.dataHasUpdate = $r('app.string.ui_update_cancelled'); }
    else if (status.state === 'failed') { this.dataHasUpdate = $r('app.string.pack_error', status.error); }
    else { this.dataHasUpdate = ''; }
  }

  private refreshDataState(): void {
    this.dataVersion = GameDataService.getInstance().remoteVersion();
    const pending: string = GameDataService.getInstance().pendingState();
    this.dataPending = pending === 'bundled' ? $r('app.string.pack_reset') :
      pending === 'remote' ? $r('app.string.pack_version', GameDataService.getInstance().pendingVersion()) : '';
    this.dataCanRollback = GameDataService.getInstance().canRollback();
  }

  private storageVisibility(visible: boolean): void {
    if (!this.dataViewActive || visible === this.storageVisible) { return; }
    this.storageVisible = visible;
    this.refreshMediaCacheSize();
  }

  private storageMeasurementsVisible(): boolean {
    return this.storageVisible && this.storageForeground && this.routeVisible && this.backgroundControlsActive;
  }

  private onStorageUsageChanged(): void {
    if (!this.dataViewActive || !this.backgroundControlsActive || this.mediaCachePending) { return; }
    this.mediaCacheBusy = false;
    this.checkingIcons = false;
    this.cancelIconCheck = false;
    this.refreshMediaCacheSize();
  }

  private refreshMediaCacheSize(): void {
    const generation: number = this.dataGeneration;
    const read: number = ++this.mediaCacheRead;
    if (!this.dataViewActive || this.mediaCachePending || !this.storageMeasurementsVisible()) { return; }
    // 可见性改变时都会使 read 失效，扫描每个文件时只检查普通字段。
    const current = (): boolean => this.dataViewActive && generation === this.dataGeneration && read === this.mediaCacheRead;
    this.mediaCachePartial = false;
    this.mediaCacheSize = '';
    MediaCacheService.measure(current).then((result: MediaCacheMeasurement) => {
      if (!current() || result.cancelled) { return; }
      this.mediaCacheSize = result.partial && !result.bytes ? '' : MediaCacheService.formatSize(result.bytes);
      this.mediaCachePartial = result.partial;
    }).catch(() => {
      if (current()) { this.mediaCachePartial = true; }
    });
  }

  private async clearMediaCache(duplicatesOnly: boolean = false): Promise<void> {
    if (!this.dataViewActive || !this.backgroundControlsActive || this.mediaCachePending) { return; }
    const generation: number = this.dataGeneration;
    const visit: number = this.mediaCacheVisit;
    const current = (): boolean => this.dataViewActive && generation === this.dataGeneration &&
      visit === this.mediaCacheVisit && this.backgroundControlsActive;
    this.mediaCacheRead++;
    this.mediaCachePending = true;
    this.mediaCacheBusy = true;
    this.checkingIcons = duplicatesOnly;
    this.cancelIconCheck = false;
    this.iconCleanupSummary = undefined;
    try {
      if (duplicatesOnly) {
        const result: IconCleanupResult = await BundledIconCleanup.removeDuplicates((): boolean =>
          current() && !this.cancelIconCheck);
        if (current()) { this.iconCleanupSummary = result; }
        return;
      }
      const ok: boolean = await MediaCacheService.clear();
      if (current()) {
        this.toast(ok ? $r('app.string.storage_cache_cleared') : $r('app.string.storage_cache_clear_partial'));
      }
    } catch (e) {
      if (current()) { this.toast($r('app.string.storage_cache_clear_failed')); }
    } finally {
      this.mediaCachePending = false;
      // 部分完成或取消也可能已经删除文件。仅发布用量失效，不触发其他页面的图片重载。
      AppStorage.setOrCreate<number>('storageUsageVersion', (AppStorage.get<number>('storageUsageVersion') ?? 0) + 1);
    }
  }

  /** Checking never changes the process-pinned dataset. */
  async checkDataUpdate(): Promise<void> {
    if (!this.dataViewActive || this.dataActionBlocked()) { return; }
    const generation: number = this.dataGeneration;
    this.manualDataFiles = 0;
    this.dataCheckPending = true; this.dataChecking = true;
    const operation: number = GameDataService.updateStatus().id;
    const source: string = this.dataUrl;
    const current = (): boolean => this.dataViewActive && generation === this.dataGeneration &&
      GameDataService.updateStatus().id === operation && this.dataUrl === source;
    try {
      const has: boolean | null = await GameDataService.getInstance().checkUpdateAvailable();
      if (!current()) { return; }
      this.refreshDataState();
      this.dataHasUpdate = has === null ? $r('app.string.ui_update_check_failed') :
        has ? $r('app.string.pack_available') : this.dataPending !== '' ? '' : $r('app.string.ui_update_current');
    } catch (e) {
      if (current()) {
        this.dataHasUpdate = GameDataService.isIncompatibleError((e as Error).message) ?
          $r('app.string.pack_incompatible') : $r('app.string.ui_update_check_failed');
      }
    } finally {
      this.dataCheckPending = false;
      if (this.dataViewActive) { this.dataChecking = false; }
    }
  }

  async updateGameData(): Promise<void> {
    if (!this.dataViewActive || this.dataActionBlocked()) { return; }
    const generation: number = this.dataGeneration;
    this.dataUpdatePending = true; this.dataBusy = true;
    this.manualDataFiles = 0;
    this.dataDone = 0; this.dataTotal = 0; this.dataHasUpdate = '';
    this.dataReusedFiles = 0; this.dataReusedBytes = 0;
    let operationId: number = this.dataOperationId;
    try {
      // Progress belongs to the service subscription, not this page's Promise lifetime.
      const update: Promise<string> = GameDataService.getInstance().updateAll();
      operationId = GameDataService.updateStatus().id;
      await update;
      if (!this.dataViewActive || generation !== this.dataGeneration || operationId !== GameDataService.updateStatus().id) { return; }
      this.applyDataUpdateStatus(GameDataService.updateStatus());
      this.toast(this.dataPending !== '' ? $r('app.string.pack_saved') : $r('app.string.ui_update_current'));
    } catch (e) {
      if (this.dataViewActive && generation === this.dataGeneration && operationId === GameDataService.updateStatus().id) {
        const status: GameDataUpdateStatus = GameDataService.updateStatus();
        this.applyDataUpdateStatus(status);
        if (status.state !== 'cancelled' && status.state !== 'failed') { this.dataHasUpdate = $r('app.string.pack_error', (e as Error).message); }
      }
    } finally {
      this.dataUpdatePending = false;
      if (this.dataViewActive) {
        // Reconcile ownership without replacing a new error with an older terminal status.
        this.dataBusy = !GameDataService.updateStatus().settled; this.refreshDataState();
      }
    }
  }

  private async cancelGameData(): Promise<void> {
    if (!this.dataViewActive || this.dataCancelPending || this.dataConfirmationPending || !this.dataCanCancel) { return; }
    const generation: number = this.dataGeneration;
    const operationId: number = this.dataOperationId;
    this.dataCancelPending = true; this.dataConfirmationPending = true;
    try {
      const response: ShowDialogSuccessResponse = await this.getUIContext().getPromptAction().showDialog({ systemMaterial: UiSurface.dialogMaterial(),
        title: $r('app.string.ui_settings_cancel_update'),
        message: $r('app.string.ui_settings_stop_download'),
        buttons: [{ text: $r('app.string.ui_action_continue'), color: $r('app.color.text_secondary') }, { text: $r('app.string.ui_settings_cancel_update'), color: $r('app.color.app_primary') }],
      });
      if (!this.dataViewActive || generation !== this.dataGeneration || response.index !== 1) { return; }
      const result: GameDataUpdateStatus = await GameDataService.cancelUpdate(operationId);
      if (!this.dataViewActive || generation !== this.dataGeneration || result.id !== operationId ||
        GameDataService.updateStatus().id !== operationId) { return; }
      this.applyDataUpdateStatus(GameDataService.updateStatus());
      if (result.state === 'completed') { this.toast('更新已经完成，取消不会撤销已保存结果；请重启后查看'); }
      else if (result.state === 'cancelled') { this.toast('本次更新已取消'); }
    } catch (e) {
      if (this.dataViewActive && generation === this.dataGeneration) { this.toast(`无法完成取消：${(e as Error).message}`); }
    } finally {
      this.dataCancelPending = false; this.dataConfirmationPending = false;
      if (this.dataViewActive) { this.applyDataUpdateStatus(GameDataService.updateStatus()); }
    }
  }

  applyDataUrl(): void {
    if (!this.dataViewActive || this.dataActionBlocked()) { return; }
    try {
      const url: string = this.urlInput.trim();
      GameDataUpdater.setManifestUrl(url);
      this.dataUrl = GameDataUpdater.manifestUrl();
      this.manualDataFiles = 0;
      this.showAddressEditor = false;
      this.dataHasUpdate = '';
      this.toast('受信任数据源已保存，下次更新使用');
    } catch (e) { this.toast(`数据源未更改：${(e as Error).message}`); }
  }

  private async changeSavedData(rollback: boolean): Promise<void> {
    if (!this.dataViewActive || this.dataActionBlocked()) { return; }
    const generation: number = this.dataGeneration;
    const epoch: number = ++this.dataReview;
    const review: string = GameDataService.selectionReview();
    this.dataConfirmationPending = true;
    let response: ShowDialogSuccessResponse;
    try {
      response = await this.getUIContext().getPromptAction().showDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: rollback ? $r('app.string.ui_settings_previous_data') : $r('app.string.ui_settings_reset_builtin'),
      message: $r('app.string.ui_settings_data_next_launch'),
      buttons: [{ text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') }, { text: $r('app.string.common_confirm'), color: $r('app.color.app_primary') }],
      });
    } finally { this.dataConfirmationPending = false; }
    if (!this.dataViewActive || generation !== this.dataGeneration || response.index !== 1 || epoch !== this.dataReview ||
      this.dataActionBlocked()) { return; }
    if (review !== GameDataService.selectionReview()) { this.toast($r('app.string.storage_busy')); return; }
    this.dataUpdatePending = true; this.dataBusy = true;
    try {
      if (rollback) {
        if (!await GameDataService.rollbackRemote(review)) { throw new Error('没有可用的上一版数据'); }
      } else { GameDataService.clearRemote(review); }
      if (this.dataViewActive && generation === this.dataGeneration) { this.refreshDataState(); this.toast('下次启动的数据已调整，请重启应用'); }
    } catch (e) {
      if (this.dataViewActive && generation === this.dataGeneration) { this.toast(`未能调整数据：${(e as Error).message}`); }
    } finally {
      this.dataUpdatePending = false;
      if (this.dataViewActive) { this.applyDataUpdateStatus(GameDataService.updateStatus()); }
    }
  }

  /** 选择本地背景图片文件夹（FOLDER 模式） */
  async pickBgFolder(): Promise<void> {
    if (this.bgFolderPicking || !this.dataViewActive) { return; }
    const generation: number = this.dataGeneration;
    this.bgFolderPicking = true;
    try {
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris: string[] = await docPicker.select(opts);
      if (uris.length === 0 || !uris[0] || !this.dataViewActive || generation !== this.dataGeneration) { return; }
      const persisted: boolean = await WallpaperFolderService.select(uris[0]);
      if (this.dataViewActive && generation === this.dataGeneration) {
        this.toast(persisted ? $r('app.string.ui_bg_folder_saved') : $r('app.string.ui_bg_folder_temporary'));
      }
    } catch (_) {
      if (this.dataViewActive && generation === this.dataGeneration) { this.toast($r('app.string.ui_bg_folder_picker_failed')); }
    } finally {
      this.bgFolderPicking = false;
    }
  }

  private syncMediaSettings(): void {
    this.mediaIndex = Math.max(0, this.mediaTypes.indexOf(PreferencesStore.getString(BackgroundMediaService.TYPE_KEY, 'none')));
    this.mediaMuted = PreferencesStore.getBool(BackgroundMediaService.MUTED_KEY, true);
    this.mediaLoop = PreferencesStore.getBool(BackgroundMediaService.LOOP_KEY, true);
    this.selectedVideos = BackgroundMediaService.localCount();
  }

  private async chooseVideoType(index: number): Promise<void> {
    if (this.importingVideo || !this.dataViewActive || index === this.mediaIndex || !this.mediaTypes[index]) { return; }
    this.importingVideo = true;
    try {
      await BackgroundMediaService.selectType(this.mediaTypes[index]);
    } catch (_) {
      if (this.dataViewActive) { this.syncMediaSettings(); this.toast($r('app.string.media_save_failed')); }
    } finally { this.importingVideo = false; }
  }

  private async resetBackgroundSelection(video: boolean): Promise<void> {
    if (!this.dataViewActive || (video ? this.importingVideo : this.bgFolderPicking)) { return; }
    const generation: number = this.dataGeneration;
    const previous: string = video ? PreferencesStore.getString(BackgroundMediaService.FILES_KEY, '') : this.bgFolderPath;
    if (!previous) { return; }
    if (video) { this.importingVideo = true; } else { this.bgFolderPicking = true; }
    try {
      const choice: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
        systemMaterial: UiSurface.dialogMaterial(),
        title: video ? $r('app.string.media_reset_videos') : $r('app.string.media_reset_folder'),
        message: video ? $r('app.string.media_keep_videos') : $r('app.string.media_keep_images'),
        buttons: [
          { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
          { text: $r('app.string.ui_action_clear'), color: $r('app.color.app_primary_text') }
        ]
      }).catch((): undefined => undefined);
      if (choice?.index !== 1 || !this.dataViewActive || !this.backgroundControlsActive || generation !== this.dataGeneration) {
        return;
      }
      if (video) {
        if (previous !== PreferencesStore.getString(BackgroundMediaService.FILES_KEY, '')) { return; }
        await BackgroundMediaService.resetLocal();
      } else if (previous === this.bgFolderPath) {
        await WallpaperFolderService.select('');
      }
    } catch (_) {
      if (this.dataViewActive && generation === this.dataGeneration) { this.toast($r('app.string.media_save_failed')); }
    } finally {
      if (video) { this.importingVideo = false; } else { this.bgFolderPicking = false; }
    }
  }

  async importBackgroundVideos(): Promise<void> {
    if (this.importingVideo || !this.dataViewActive) { return; }
    const generation: number = this.dataGeneration;
    this.importingVideo = true;
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 10;
      options.fileSuffixFilters = [`视频|${BackgroundMediaService.VIDEO_EXTENSIONS.join(',')}`];
      const uris: string[] = await new picker.DocumentViewPicker().select(options);
      if (uris.length === 0 || !this.dataViewActive || generation !== this.dataGeneration) { return; }
      const count: number = await BackgroundMediaService.importVideos(uris);
      if (this.dataViewActive && generation === this.dataGeneration) { this.toast($r('app.string.media_imported', count)); }
    } catch (_) {
      if (this.dataViewActive && generation === this.dataGeneration) { this.toast($r('app.string.media_import_failed')); }
    } finally {
      this.importingVideo = false;
    }
  }

  @Builder
  backgroundMediaSection() {
    this.sectionTitle($r('app.string.ui_section_background_video'))
    Column({ space: 12 }) {
      Select(this.mediaOptions).attributeModifier(new SelectMaterialModifier(this.materialModeNum, this.materialLevelNum)).selected(this.mediaIndex).value(this.mediaOptions[this.mediaIndex].value)
        .enabled(!this.importingVideo)
        .onSelect((index: number) => { this.chooseVideoType(index); }).hoverEffect(HoverEffect.Highlight)
      if (this.mediaIndex === 1) {
        Button(this.importingVideo ? $r('app.string.ui_common_loading') : $r('app.string.ui_settings_choose_video'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum)).constraintSize({ minHeight: 44 })
          .enabled(!this.importingVideo)
          .onClick(() => { this.importBackgroundVideos(); })
        Text($r('app.string.ui_settings_random_video')).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
      if (this.selectedVideos > 0) {
        Row({ space: 8 }) {
          Text($r('app.string.media_play_count', this.selectedVideos))
            .fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Button($r('app.string.ui_action_clear'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum)).constraintSize({ minHeight: 44 })
            .enabled(!this.importingVideo).accessibilityText($r('app.string.media_reset_videos'))
            .onClick(() => { this.resetBackgroundSelection(true); })
        }.width('100%')
      }
      Row({ space: 12 }) {
        Text($r('app.string.ui_setting_background_video_is_muted_header')).fontColor($r('app.color.text_primary'))
        Toggle({ type: ToggleType.Switch, isOn: this.mediaMuted }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum)).onChange((value: boolean) => {
          this.mediaMuted = value;
          PreferencesStore.setBool(BackgroundMediaService.MUTED_KEY, value);
          BackgroundMediaService.changed();
        })
        Text($r('app.string.ui_setting_background_video_is_looping_header')).fontColor($r('app.color.text_primary'))
        Toggle({ type: ToggleType.Switch, isOn: this.mediaLoop }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum)).onChange((value: boolean) => {
          this.mediaLoop = value;
          PreferencesStore.setBool(BackgroundMediaService.LOOP_KEY, value);
          BackgroundMediaService.changed();
        })
      }
      Text(this.mediaStatus).fontSize(12).fontColor($r('app.color.text_secondary'))
      Text($r('app.string.ui_settings_video_fallback'))
        .fontSize(12).fontColor($r('app.color.text_secondary'))
    }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
      .attributeModifier(new InsetSurfaceModifier())
    this.sectionTitle($r('app.string.ui_section_calendar'))
    Row({ space: 12 }) {
      Text($r('app.string.ui_setting_apperance_first_day_of_week_header')).fontColor($r('app.color.text_primary')).layoutWeight(1)
      Select(this.weekdayOptions).attributeModifier(new SelectMaterialModifier(this.materialModeNum, this.materialLevelNum)).selected(this.firstWeekday).value(this.weekdayOptions[this.firstWeekday].value)
        .onSelect((index: number) => {
          this.firstWeekday = index;
          CalendarWeekService.setFirstDayOfWeek(index);
          AppStorage.setOrCreate('calendarSettingsVersion', Date.now());
        }).hoverEffect(HoverEffect.Highlight)
    }.width('100%').padding(14).attributeModifier(new InsetSurfaceModifier())
  }

  @Builder
  themeChip(mode: string, label: ResourceStr) {
    Button(label, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
      .fontSize(14)
      .fontColor(this.themeMode === mode ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
      .padding({ left: 14, right: 14, top: 8, bottom: 8 }).margin({ right: 6, bottom: 4 })
      .constraintSize({ minWidth: 60, minHeight: 44 })
      .attributeModifier(new InsetSurfaceModifier(this.themeMode === mode))
      .accessibilitySelected(this.themeMode === mode).hoverEffect(HoverEffect.Highlight)
      .onClick(() => { this.applyTheme(mode); })
  }

  @Builder
  rowItem(title: ResourceStr, subtitle: ResourceStr, action: () => void) {
    Row() {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
        if (subtitle !== '') {
          Text(subtitle)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text('›')
        .fontSize(20)
        .fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
    .padding(14)
    .attributeModifier(new InsetSurfaceModifier())
    .hoverEffect(HoverEffect.Highlight)
    .onClick(action)
  }

  @Builder
  private appearanceSettingsGroup() {
    Column({ space: 8 }) {
      this.groupTitle('appearance')
      AppLanguageChoice({ wide: this.showGroupIndex })
      this.sectionTitle($r('app.string.ui_section_theme'))
      this.themeSection()

      Row({ space: 12 }) {
        Column({ space: 4 }) {
          Text($r('app.string.ui_settings_reduce_motion'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.ui_settings_reduced_motion_info'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.reduceMotion }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum))
          .constraintSize({ minWidth: 44, minHeight: 44 })
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.ui_settings_reduce_motion'))
          .onChange((enabled: boolean) => {
            this.applyReduceMotion(enabled);
          })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
      .borderRadius(12)

      MaterialChoice()
      this.rowItem($r('app.string.desktop_gallery_title'), '', (): void => {
        if (!this.routeVisible) { return; }
        this.getUIContext().getRouter().pushUrl({ url: 'pages/DesktopGalleryPage' })
          .catch((): void => this.toast($r('app.string.ui_open_failed')));
      })
      this.backgroundMediaSection()
      Column({ space: 8 }) {
        this.wallpaperSelector()
        if (this.dailyWallpaperState === 'loading') {
          Text($r('app.string.ui_common_loading')).fontSize(12).fontColor($r('app.color.text_secondary'))
        } else if (this.dailyWallpaperState === 'unavailable') {
          Text(CommonOutcomeText.text(new CommonOutcome(CommonOutcomeId.NetworkUnavailable), AppLocaleService.current()))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        } else if (this.bgCopyright.length > 0 || this.bgSourceUrl.length > 0) {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text($r('app.string.ui_wallpaper_copyright')).fontSize(14).fontColor($r('app.color.text_primary'))
              if (this.bgCopyright.length > 0) {
                Text(this.bgCopyright).fontSize(12).fontColor($r('app.color.text_secondary'))
              }
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (this.bgSourceUrl.length > 0) { Text('›').fontSize(18).fontColor($r('app.color.text_secondary')) }
          }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 8, right: 8 })
          .focusable(this.bgSourceUrl.length > 0).accessibilityGroup(true)
          .hoverEffect(this.bgSourceUrl.length > 0 ? HoverEffect.Highlight : HoverEffect.None)
          .onClick((): void => { this.openWallpaperSource(); })
        }

        if (this.bgType === 'local') {
          Row() {
            Column({ space: 2 }) {
              Text($r('app.string.ui_setting_background_image_custom_folder_header'))
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
              Text(this.bgFolderPath.length > 0 ? this.bgFolderPath : $r('app.string.ui_settings_no_wallpaper'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (this.bgFolderPath.length > 0) {
              Button($r('app.string.ui_action_clear'), { type: ButtonType.Normal })
                .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
                .fontSize(12).constraintSize({ minHeight: 44 }).margin({ right: 6 })
                .enabled(!this.bgFolderPicking).accessibilityText($r('app.string.media_reset_folder'))
                .onClick(() => { this.resetBackgroundSelection(false); })
            }
            Button($r('app.string.ui_action_choose'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
              .fontSize(12).constraintSize({ minHeight: 44 }).enabled(!this.bgFolderPicking)
              .onClick(() => {
                this.pickBgFolder();
              })
          }
          .width('100%')
          .padding({ top: 4, bottom: 4 })
        }

        Text($r('app.string.ui_settings_wallpaper_sources'))
          .fontSize(10)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
    }
    .width('100%').padding(this.showGroupIndex ? 14 : 12)
    .alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
    .onAreaChange((_old: Area, area: Area) => { this.groupPositions.set('appearance', Number(area.position.y)); })
  }

  @Builder
  private storageSettingsGroup() {
    Column({ space: 8 }) {
      this.groupTitle('storage')
      DownloadLibraryPanel({ active: this.backgroundControlsActive,
        usageVisible: this.storageMeasurementsVisible(),
        onUsageChanged: (): void => this.refreshMediaCacheSize() })
      this.sectionTitle($r('app.string.ui_settings_game_data'))
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_settings_data_source'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.ui_settings_verified_data'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text($r('app.string.ui_settings_data_source'))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          Text(this.dataVersion.length > 0 ? $r('app.string.ui_update_installed', this.dataVersion) : $r('app.string.pack_bundled'))
            .fontSize(12).fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button($r('app.string.ui_action_edit'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
          .enabled(!this.dataBusy && !this.dataChecking)
          .constraintSize({ minHeight: 44 })
          .fontSize(12).hoverEffect(HoverEffect.Highlight)
          .accessibilityDescription($r('app.string.ui_settings_data_source'))
          .onClick((): void => this.openAddressEditor(false))
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 2, bottom: 4 })
      if (this.manualDataFiles > 0) {
        Text($r('app.string.library_optional', this.manualDataFiles)).fontSize(13)
          .fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.dataHasUpdate !== '') {
        Row() {
          Text(this.dataHasUpdate)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 2, bottom: 2 })
      }
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        Button(this.dataChecking ? $r('app.string.ui_update_checking') : $r('app.string.ui_check_update'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
          .enabled(!this.dataBusy && !this.dataChecking)
          .fontSize(13)
          .constraintSize({ minHeight: 44 })
          .margin({ right: 10 })
          .onClick(() => {
            this.checkDataUpdate();
          })
        Button(this.dataBusy ? $r('app.string.ui_settings_processing') : $r('app.string.ui_settings_download_verify'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum, true))
          .enabled(!this.dataBusy && !this.dataChecking)
          .fontSize(13)
          .constraintSize({ minHeight: 44 })
          .onClick(() => {
            this.updateGameData();
          })
        if (this.dataCanCancel || this.dataCancelling) {
          Button(this.dataCancelling ? $r('app.string.ui_settings_cancelling') : $r('app.string.ui_settings_cancel_update'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
            .enabled(this.dataCanCancel)
            .fontSize(13)
            .constraintSize({ minHeight: 44 })
            .margin({ left: 8 })
            .onClick(() => { this.cancelGameData(); })
        }
        if (this.dataBusy) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color($r('app.color.app_primary'))
            .margin({ left: 10 })
        } else if (this.dataDone > 0 && this.dataTotal > 0) {
          Text(`${this.dataDone}/${this.dataTotal}`)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .margin({ left: 10 })
        }
      }
      .width('100%')
      .padding(14)

      if (this.dataBusy && this.dataTotal > 0) {
        Progress({ value: this.dataDone, total: this.dataTotal, type: ProgressType.Linear })
          .width('100%').color($r('app.color.app_primary'))
          .accessibilityText(`${this.dataDone} / ${this.dataTotal}`)
      }
      if (this.dataReusedFiles > 0 && this.dataReusedBytes > 0) {
        Text($r('app.string.pack_reuse', this.dataReusedFiles, MediaCacheService.formatSize(this.dataReusedBytes)))
          .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
      }
      if (this.dataPhase !== '') {
        Text(this.dataPhase).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.dataPending !== '') {
        Text(this.dataPending).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        Button($r('app.string.ui_settings_previous_data'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
          .constraintSize({ minHeight: 44 }).margin({ right: 8, bottom: 8 })
          .enabled(this.dataCanRollback && !this.dataBusy && !this.dataChecking)
          .onClick(() => { this.changeSavedData(true).catch(() => { if (this.dataViewActive) { this.toast('无法完成确认，请重试'); } }); })
        Button($r('app.string.ui_settings_reset_builtin'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
          .constraintSize({ minHeight: 44 }).margin({ bottom: 8 })
          .enabled(!this.dataBusy && !this.dataChecking)
          .onClick(() => { this.changeSavedData(false).catch(() => { if (this.dataViewActive) { this.toast('无法完成确认，请重试'); } }); })
      }.width('100%')

      this.sectionTitle($r('app.string.ui_section_wish'))
      this.gachaDisplayOption(PreferencesStore.KEY_GACHA_EMPTY_OVERVIEW)
      this.gachaDisplayOption(PreferencesStore.KEY_GACHA_EMPTY_HISTORY)
      this.gachaDisplayOption(PreferencesStore.KEY_GACHA_UNOBTAINED)
      this.sectionTitle($r('app.string.ui_section_wish_data'))
      Button($r('app.string.uigf_manage_title'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
        .width('100%').height(44).enabled(!this.gachaActionBusy && !this.backupBusy)
        .onClick((): void => { this.showUigfTransfer = true; })
        .bindSheet($$this.showUigfTransfer, this.uigfTransferSheet(), {
          width: this.transferWidth || undefined,
          title: { title: $r('app.string.uigf_manage_title') }, height: '85%', showClose: true, dragBar: true,
          preferType: this.showGroupIndex ? SheetType.CENTER : SheetType.BOTTOM,
          systemMaterial: UiSurface.dialogMaterial(this.materialModeNum, this.materialLevelNum),
          blurStyle: UiSurface.overlayBlur(this.materialModeNum, this.materialLevelNum),
          backgroundColor: UiSurface.overlayTint(this.materialModeNum, this.materialLevelNum),
        })
      Column({ space: 8 }) {
        if (this.gachaReading || !this.gachaLoaded) {
          Text($r('app.string.common_loading')).fontSize(12).fontColor($r('app.color.text_secondary'))
        } else if (this.gachaReadFailed) {
          Button($r('app.string.common_error'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum)).height(44)
            .onClick(() => { this.loadGachaRows(); })
        } else if (this.gachaRows.length === 0) {
          Text($r('app.string.ui_settings_no_wish_archives'))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').padding({ top: 6, bottom: 6 })
        } else {
          List({ space: 4 }) {
            LazyForEach(this.gachaSource, (row: GachaArchiveRowInfo) => {
              ListItem() {
                GachaArchiveSettingRow({
                  archive: row, blocked: this.gachaActionBusy || this.backupBusy,
                  removeArchive: (item: GachaArchiveRowInfo): void => { this.confirmGachaRemoval(item); },
                }).reuseId('wish-archive-setting')
              }
            }, (row: GachaArchiveRowInfo): string =>
              `gr_${row.restoreVersion}_${row.id}_${row.uid}_${row.count}_${row.physicalCount}_${row.lastRowId}`)
          }
          .width('100%').constraintSize({ maxHeight: 336 }).cachedCount(2).scrollBar(BarState.Auto)
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
          .fadingEdge(true, UiSurface.scrollEdge(false, this.materialModeNum, this.materialLevelNum))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .attributeModifier(new InsetSurfaceModifier())
        }
        Row() {
          Column({ space: 2 }) {
            Text($r('app.string.ui_settings_delete_wish'))
              .fontSize(15)
              .fontColor($r('app.color.danger_text'))
            Text($r('app.string.ui_settings_delete_wish_confirm'))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text($r('app.string.ui_action_clear'))
            .fontSize(12)
            .fontColor($r('app.color.danger_text'))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(10)
            .border({ width: 1, color: $r('app.color.danger') })
            .enabled(this.gachaLoaded && this.gachaRows.length > 0 && !this.gachaActionBusy && !this.backupBusy && !this.gachaReadFailed && !this.gachaReading)
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => { this.confirmGachaRemoval(); })
        }
        .width('100%')
        .padding(14)
        .attributeModifier(new InsetSurfaceModifier())
      }.width('100%')
      .onVisibleAreaChange([0], (visible: boolean): void => this.gachaVisibility(visible))

      this.sectionTitle($r('app.string.ui_settings_cache'))
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_action_clear_cache'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text(this.mediaCachePartial ? (this.mediaCacheSize.length > 0 ?
            $r('app.string.storage_cache_partial', this.mediaCacheSize) : $r('app.string.storage_cache_unavailable')) :
            this.mediaCacheSize.length > 0 ? $r('app.string.ui_settings_cache_size', this.mediaCacheSize) :
              $r('app.string.ui_common_loading'))
            .fontSize(12)
            .fontColor(this.mediaCachePartial ? $r('app.color.notice_text') : $r('app.color.text_secondary'))
          if (this.mediaCachePartial && !this.mediaCacheBusy) {
            Button($r('app.string.storage_cache_retry'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
              .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
              .onClick((): void => this.refreshMediaCacheSize())
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button(this.mediaCacheBusy ? $r('app.string.ui_common_loading') : $r('app.string.ui_action_clear_cache'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
          .fontSize(12)
          .constraintSize({ minHeight: 44 })
          .enabled(!this.mediaCacheBusy).hoverEffect(HoverEffect.Highlight)
          .onClick(() => {
            this.clearMediaCache();
          })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())

      Column({ space: 8 }) {
        Text($r('app.string.media_check_scope')).fontSize(13).fontColor($r('app.color.text_secondary'))
        if (this.checkingIcons) {
          Text($r('app.string.media_comparing')).fontSize(12).fontColor($r('app.color.app_primary_text'))
        } else if (this.iconCleanupSummary !== undefined) {
          if (this.iconCleanupSummary.cancelled) {
            Text($r('app.string.ui_update_cancelled')).fontSize(12).fontColor($r('app.color.text_secondary'))
          }
          Flex({ wrap: FlexWrap.Wrap }) {
            Text($r('app.string.media_removed', this.iconCleanupSummary.removed))
              .fontSize(13).fontColor($r('app.color.app_primary_text')).margin({ right: 10 })
            Text(MediaCacheService.formatSize(this.iconCleanupSummary.bytes))
              .fontSize(13).fontColor($r('app.color.text_secondary'))
          }
          if (this.iconCleanupSummary.errors > 0) {
            Text($r('app.string.media_unchecked', this.iconCleanupSummary.errors))
              .fontSize(12).fontColor($r('app.color.danger_text'))
          }
        }
        Button({ type: ButtonType.Normal }) {
          Text(this.checkingIcons ? $r('app.string.common_cancel') : $r('app.string.media_duplicates'))
            .fontSize(13).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
        }
          .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
          .constraintSize({ minHeight: 44 }).width('100%').padding(8)
          .enabled(this.checkingIcons ? !this.cancelIconCheck : !this.mediaCacheBusy)
          .hoverEffect(HoverEffect.Highlight)
          .onClick((): void => {
            if (this.checkingIcons) { this.cancelIconCheck = true; }
            else { this.clearMediaCache(true); }
          })
      }
      .width('100%').padding(14).alignItems(HorizontalAlign.Start)
      .attributeModifier(new InsetSurfaceModifier())
    }
    .width('100%').padding(this.showGroupIndex ? 14 : 12)
    .alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
    .onAreaChange((_old: Area, area: Area) => { this.groupPositions.set('storage', Number(area.position.y)); })
    .onVisibleAreaChange([0], (visible: boolean): void => this.storageVisibility(visible))
  }

  @Builder
  private verificationSettingsGroup() {
    Column({ space: 8 }) {
      this.groupTitle('verification')
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_setting_geetest_custom_url_header'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          if (this.geetestInput.length > 0) {
            Text(this.geetestInput).fontSize(12).fontColor($r('app.color.text_secondary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text(this.geetestInput.length > 0 ? $r('app.string.ui_action_edit') : $r('app.string.ui_settings_configure'))
          .fontSize(12)
          .fontColor($r('app.color.app_primary_text'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.app_primary') })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
      .constraintSize({ minHeight: 44 }).focusable(true).accessibilityGroup(true)
      .hoverEffect(HoverEffect.Highlight)
      .onClick((): void => this.openAddressEditor(true))
    }
    .width('100%').padding(this.showGroupIndex ? 14 : 12)
    .alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
    .onAreaChange((_old: Area, area: Area) => { this.groupPositions.set('verification', Number(area.position.y)); })
  }

  @Builder
  private aiSettingsGroup() {
    Column({ space: 8 }) {
      this.groupTitle('ai')
      AiSettings()
    }
    .width('100%').padding(this.showGroupIndex ? 14 : 12)
    .alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
    .onAreaChange((_old: Area, area: Area) => { this.groupPositions.set('ai', Number(area.position.y)); })
  }

  @Builder
  private accountSettingsGroup() {
    Column({ space: 8 }) {
      this.groupTitle('account')
      this.rowItem($r('app.string.ui_section_account'), '', () => {
        this.getUIContext().getRouter().pushUrl({ url: 'pages/UserPage' });
      })
      this.rowItem($r('app.string.ui_ai_insights'), '', () => {
        this.getUIContext().getRouter().pushUrl({ url: 'pages/AccountInsightsPage' });
      })
      if (this.isLoggedIn) {
        Row() {
          Text($r('app.string.ui_setting_hutao_passport_logout_action'))
            .fontSize(15)
            .fontColor($r('app.color.danger_text'))
          Blank()
        }
        .width('100%')
        .padding(14)
        .attributeModifier(new InsetSurfaceModifier())
        .onClick(() => {
          UserService.getInstance().logout().then(() => {
            this.toast('已退出登录');
          });
        })
      }

      this.sectionTitle($r('app.string.ui_section_sign_in'))
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_card_sign_in_auto_sign_in'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.ui_settings_auto_sign_info'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text(this.autoSignIn ? $r('app.string.ui_action_enable') : $r('app.string.ui_action_disable'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
        Toggle({ type: ToggleType.Switch, isOn: this.autoSignIn }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum))
          .margin({ left: 10 })
          .onChange((isOn: boolean) => {
            this.autoSignIn = isOn;
            PreferencesStore.setAutoSignInEnabled(isOn);
          })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())

      BackgroundTaskSettings({ active: this.backgroundControlsActive })
    }
    .width('100%').padding(this.showGroupIndex ? 14 : 12)
    .alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
    .onAreaChange((_old: Area, area: Area) => { this.groupPositions.set('account', Number(area.position.y)); })
  }

  @Builder
  private homeSettingsGroup() {
    Column({ space: 8 }) {
      this.groupTitle('home')
      this.sectionTitle($r('app.string.ui_section_home_cards'))
      Text($r('app.string.ui_setting_home_card_description'))
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .padding({ bottom: 4 })
      ForEach(this.homeCardRows, (row: HomeCardRow) => {
        Row({ space: 8 }) {
          Text(row.name)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text('↑')
            .fontSize(18)
            .fontColor($r('app.color.text_secondary'))
            .width(30)
            .height(30)
            .textAlign(TextAlign.Center)
            .borderRadius(15)
            .backgroundColor($r('app.color.card_inner_tint'))
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              this.moveHomeCard(row, -1);
            })
          Text('↓')
            .fontSize(18)
            .fontColor($r('app.color.text_secondary'))
            .width(30)
            .height(30)
            .textAlign(TextAlign.Center)
            .borderRadius(15)
            .backgroundColor($r('app.color.card_inner_tint'))
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              this.moveHomeCard(row, 1);
            })
          Text(row.presented ? $r('app.string.ui_setting_empty_history_visible_on') : $r('app.string.ui_setting_empty_history_visible_off'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
          Toggle({ type: ToggleType.Switch, isOn: row.presented }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum))
            .onChange((isOn: boolean) => {
              this.toggleHomeCard(row, isOn);
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .attributeModifier(new InsetSurfaceModifier())
      }, (row: HomeCardRow) => `${row.key}_${row.presented}_${row.order}`)

      this.sectionTitle($r('app.string.ui_section_home_calendar'))
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_setting_home_announcement_act_is_enable_header'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.ui_setting_home_announcement_act_is_enable_description'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text(this.homeActCalendarShown ? $r('app.string.ui_setting_empty_history_visible_on') : $r('app.string.ui_setting_empty_history_visible_off'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
        Toggle({ type: ToggleType.Switch, isOn: this.homeActCalendarShown }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum))
          .margin({ left: 10 })
          .onChange((isOn: boolean) => {
            this.homeActCalendarShown = isOn;
            PreferencesStore.setHomeActCalendar(isOn);
            AppStorage.setOrCreate<boolean>('homeActCalendarShown', isOn);
          })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_setting_home_announcement_act_preview_header'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.ui_setting_home_announcement_act_preview_description'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text(this.homeActPreview ? $r('app.string.ui_setting_empty_history_visible_on') : $r('app.string.ui_setting_empty_history_visible_off'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
        Toggle({ type: ToggleType.Switch, isOn: this.homeActPreview }).attributeModifier(new ControlMaterialModifier(this.materialModeNum, this.materialLevelNum))
          .margin({ left: 10 })
          .onChange((isOn: boolean) => {
            this.homeActPreview = isOn;
            PreferencesStore.setHomeActPreview(isOn);
            AppStorage.setOrCreate<boolean>('homeActPreview', isOn);
          })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
    }
    .width('100%').padding(this.showGroupIndex ? 14 : 12)
    .alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
    .onAreaChange((_old: Area, area: Area) => { this.groupPositions.set('home', Number(area.position.y)); })
  }

  @Builder
  private otherSettingsGroup() {
    Column({ space: 8 }) {
      this.groupTitle('other')
      this.webShareSetting()
      this.sectionTitle($r('app.string.ui_section_backup'))
      if (this.backupBusy) {
        Text($r('app.string.ui_settings_processing')).fontSize(13).fontColor($r('app.color.text_secondary'))
      }
      Button($r('app.string.win_import'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
        .width('100%').constraintSize({ minHeight: 44 }).enabled(!this.gachaActionBusy && !this.backupBusy)
        .onClick((): void => { this.showWindowsImport = true; })
        .bindSheet($$this.showWindowsImport, this.windowsImportSheet(), {
          width: this.transferWidth || undefined,
          title: { title: $r('app.string.win_import') }, height: '90%', showClose: true, dragBar: true,
          preferType: this.showGroupIndex ? SheetType.CENTER : SheetType.BOTTOM,
          systemMaterial: UiSurface.dialogMaterial(this.materialModeNum, this.materialLevelNum),
          blurStyle: UiSurface.overlayBlur(this.materialModeNum, this.materialLevelNum),
          backgroundColor: UiSurface.overlayTint(this.materialModeNum, this.materialLevelNum),
        })
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_settings_export_backup'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.ui_settings_backup_credentials'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text($r('app.string.ui_action_export'))
          .fontSize(12)
          .fontColor($r('app.color.app_primary_text'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.app_primary') })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
      .hoverEffect(HoverEffect.Highlight)
      .enabled(!this.backupBusy && !this.gachaActionBusy).focusable(true).accessibilityGroup(true)
      .onClick((): void => { this.exportBackup(); })
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_settings_restore_backup'))
            .fontSize(15)
            .fontColor($r('app.color.danger_text'))
          Text($r('app.string.ui_settings_restore_scope'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text($r('app.string.ui_action_restore'))
          .fontSize(12)
          .fontColor($r('app.color.danger_text'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.danger') })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
      .hoverEffect(HoverEffect.Highlight)
      .enabled(!this.backupBusy && !this.gachaActionBusy).focusable(true).accessibilityGroup(true)
      .onClick((): void => { this.restoreBackup(); })

      this.sectionTitle($r('app.string.ui_settings_feedback'))
      this.rowItem($r('app.string.ui_settings_help'), '', () => {
        this.getUIContext().getRouter().pushUrl({ url: 'pages/HelpPage' });
      })
      this.rowItem('GitHub Issues', '', () => {
        SupportService.openIssues().catch(() => { this.toast('暂时无法打开反馈页面'); });
      })
      this.sectionTitle($r('app.string.ui_section_about'))
      this.rowItem(`胡桃工具箱（鸿蒙版）${this.appVersion.length > 0 ? ` v${this.appVersion}` : ''}`,
        '多账号与服务器 · 本地数据存储', () => {
        this.toast(`胡桃工具箱 Snap.Hutao.HarmonyOS v${this.appVersion}`);
      })
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.ui_check_update'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text($r('app.string.ui_setting_key_shortcut_virtual_key_code_action'))
          .fontSize(12)
          .fontColor($r('app.color.app_primary_text'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.app_primary') })
      }
      .width('100%')
      .padding(14)
      .attributeModifier(new InsetSurfaceModifier())
      .hoverEffect(HoverEffect.Highlight)
      .onClick(() => {
        this.getUIContext().getRouter().pushUrl({ url: 'pages/UpdatePage' });
      })
    }
    .width('100%').padding(this.showGroupIndex ? 14 : 12)
    .alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum))
    .onAreaChange((_old: Area, area: Area) => { this.groupPositions.set('other', Number(area.position.y)); })
  }

  private openAddressEditor(verification: boolean): void {
    if (!this.dataViewActive || !this.backgroundControlsActive || !this.routeVisible || this.showAddressEditor ||
      (!verification && (this.dataBusy || this.dataChecking))) { return; }
    if (verification) { this.geetestInput = RiskVerifyService.getCustomCompositeUrl(); }
    this.editingVerification = verification;
    this.addressDraft = verification ? this.geetestInput : this.dataUrl;
    this.addressRevision++;
    this.showAddressEditor = true;
  }

  private ownsAddressEditor(ticket: number): boolean {
    return this.dataViewActive && this.backgroundControlsActive && this.routeVisible &&
      this.showAddressEditor && ticket === this.addressRevision;
  }

  private changeAddressDraft(ticket: number, text: string): void {
    if (this.ownsAddressEditor(ticket)) { this.addressDraft = text; }
  }

  private cancelAddressEditor(ticket: number): void {
    if (!this.ownsAddressEditor(ticket)) { return; }
    this.showAddressEditor = false;
    this.addressDraft = '';
  }

  private addressDismissal(ticket: number): (action: DismissSheetAction) => void {
    return (action: DismissSheetAction): void => {
      this.cancelAddressEditor(ticket);
      action.dismiss();
    };
  }

  private saveAddressEditor(ticket: number): void {
    if (!this.ownsAddressEditor(ticket)) { return; }
    if (this.editingVerification) {
      this.geetestInput = this.addressDraft;
      this.applyGeetestUrl();
    } else {
      if (this.dataBusy || this.dataChecking) { return; }
      this.urlInput = this.addressDraft;
      this.applyDataUrl();
    }
    // A rejected address leaves the editor open with the original draft for correction.
    if (!this.showAddressEditor) { this.addressDraft = ''; }
  }

  private addressTitle(): Resource {
    return this.editingVerification ? $r('app.string.ui_setting_geetest_custom_url_header') :
      $r('app.string.ui_settings_data_source');
  }

  @Builder
  private verificationHelp() {
    Text($r('app.string.ui_settings_geetest_help'))
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
    Text($r('app.string.ui_setting_geetest_return_data_header'))
      .fontSize(14)
      .fontColor($r('app.color.text_primary'))
      .width('100%')
    Text('{\n  "code": 0,\n  "data": {\n    "gt": "same gt below",\n    "challenge": "same challenge below",\n    "validate": "validation result"\n  }\n}')
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%').wordBreak(WordBreak.BREAK_ALL)
      .padding(8)
      .borderRadius(8)
      .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum, false))
    Text($r('app.string.ui_setting_geetest_return_data_desc1'))
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
    Text($r('app.string.ui_setting_geetest_return_data_desc2'))
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
    Text($r('app.string.ui_setting_geetest_sample_header'))
      .fontSize(14)
      .fontColor($r('app.color.text_primary'))
      .width('100%')
    Text('https://my.api.com/geetest?gt={0}&challenge={1}')
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%').wordBreak(WordBreak.BREAK_ALL)
      .padding(8)
      .borderRadius(8)
      .attributeModifier(new CardSurfaceModifier(this.materialModeNum, this.materialLevelNum, false))
    Text($r('app.string.ui_setting_geetest_sample_desc1'))
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
    Text($r('app.string.ui_setting_geetest_sample_desc2'))
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
    Text($r('app.string.ui_setting_geetest_sample_desc3'))
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
  }

  @Builder
  private addressForm(ticket: number) {
    TextInput({ placeholder: this.editingVerification ? 'https://your.api/geetest?gt={0}&challenge={1}' :
      'https://raw.githubusercontent.com/aichi-chishan/snap-hutao-data/main/manifest-hutao.json', text: this.addressDraft })
      .attributeModifier(new FieldSurfaceModifier(this.materialModeNum, this.materialLevelNum))
      .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
      .fontSize(14).width('100%').constraintSize({ minHeight: 44 })
      .accessibilityText(this.addressTitle()).enterKeyType(EnterKeyType.Done)
      .onChange((text: string): void => this.changeAddressDraft(ticket, text))
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End,
      space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum))
        .fontSize(14).constraintSize({ minHeight: 44, minWidth: 88, maxWidth: '100%' })
        .hoverEffect(HoverEffect.Highlight).onClick((): void => this.cancelAddressEditor(ticket))
      Button($r('app.string.ui_action_save'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.materialModeNum, this.materialLevelNum, true))
        .fontSize(14).constraintSize({ minHeight: 44, minWidth: 88, maxWidth: '100%' })
        .enabled(this.editingVerification || (!this.dataBusy && !this.dataChecking))
        .hoverEffect(HoverEffect.Highlight).onClick((): void => this.saveAddressEditor(ticket))
    }.width('100%')
    if (this.editingVerification) {
      this.verificationHelp()
    } else {
      Text($r('app.string.ui_settings_manifest_help')).fontSize(13)
        .fontColor($r('app.color.text_secondary')).width('100%')
    }
  }

  @Builder
  private addressSheet() {
    // All actions scroll with the field, including when the keyboard leaves less than one row of height.
    Scroll() {
      Column({ space: 12 }) {
        ForEach([this.addressRevision], (ticket: number) => {
          this.addressForm(ticket)
        }, (ticket: number): string => String(ticket))
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: 18, right: 18, top: 10, bottom: 24 })
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.materialModeNum, this.materialLevelNum))
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
        this.header()
        Row() { this.userCard() }
          .width('100%').padding({ left: 16, right: 16, bottom: 6 })
        Row() {
          Scroll(this.settingsScroller) {
            Column({ space: 10 }) {
              this.appearanceSettingsGroup()
              this.storageSettingsGroup()
              this.verificationSettingsGroup()
              this.aiSettingsGroup()
              this.accountSettingsGroup()
              this.homeSettingsGroup()
              this.otherSettingsGroup()
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 10, bottom: 20 })
            .alignItems(HorizontalAlign.Center)
          }
          .layoutWeight(1)
          .height('100%')
          .align(Alignment.Top)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.materialModeNum, this.materialLevelNum))
          .onScrollStop((): void => this.updateGroup())
          if (this.showGroupIndex) { this.groupIndex() }
        }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .onAreaChange((_old: Area, area: Area) => { this.setContentWidth(Number(area.width)); })
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showAddressEditor, this.addressSheet(), {
      title: { title: this.addressTitle() }, height: '90%', showClose: true, dragBar: true,
      width: this.showGroupIndex ? 560 : undefined,
      preferType: this.showGroupIndex ? SheetType.CENTER : SheetType.BOTTOM,
      keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE,
      enableOutsideInteractive: false,
      onWillDismiss: this.addressDismissal(this.addressRevision),
      systemMaterial: UiSurface.dialogMaterial(this.materialModeNum, this.materialLevelNum),
      blurStyle: UiSurface.overlayBlur(this.materialModeNum, this.materialLevelNum),
      backgroundColor: UiSurface.overlayTint(this.materialModeNum, this.materialLevelNum)
    })
  }
}

@Entry
@Component
struct SettingPageRoute {
  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      SettingPage({ routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
