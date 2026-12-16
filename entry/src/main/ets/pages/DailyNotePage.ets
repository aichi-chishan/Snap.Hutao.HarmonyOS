/**
 * DailyNotePage.ets（Index 便笺 Tab 内嵌组件）
 * 工具栏提供刷新、验证、添加与通知设置。
 * 每个追踪角色一张状态卡；宽屏按 308vp 原生瀑布流排列，窄屏单列。
 * 卡片呈现任务、树脂、宝钱、派遣和恢复进度。
 */
import { common } from '@kit.AbilityKit';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { DailyNoteViewModel, NoteCardEntry } from '../viewmodel/DailyNoteViewModel';
import { DailyNote, Expedition } from '../model/DailyNote';
import { NotificationHelper } from '../data/local/NotificationHelper';
import { DailyNoteRefreshSummary, NotifyFlags } from '../service/DailyNoteService';
import { DailyNoteService } from '../service/DailyNoteService';
import { DailyNoteReminderService } from '../service/DailyNoteReminderService';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { DateUtil } from '../common/DateUtil';
import { DesktopNavigation } from '../common/DesktopNavigation';
import { NavIcon } from '../components/NavIcon';
import { MetaIcon } from '../components/MetaIcon';
import { DailyNoteLabels } from '../components/DailyNoteLabels';
import { DailyNoteAttendanceSheet } from '../components/DailyNoteAttendanceSheet';
import { DailyCardBackgroundPicker } from '../components/DailyCardBackgroundPicker';
import { PageBackdrop } from '../components/PageBackdrop';
import { PageHeader } from '../components/PageHeader';
import { NoteLaunchParams } from './LaunchGamePage';
import { PageToolbar } from '../components/PageToolbar';
import { AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier, UiSurface, FieldSurfaceModifier } from '../common/UiSurface';

/** shimmer 行渲染数据（单实例传入 @Builder，保证动态渲染；进度条 Max/Value） */
class NoteRowData {
  category: string = 'ItemIcon';
  icon: string = '';
  main: ResourceStr = '';
  sub: ResourceStr = '';
  progress: number = 0;
  max: number = 1;
  showProgress: boolean = true;
  attendanceOwner: number = 0;
  attendanceUid: string = '';
}

/** 派遣条目渲染数据（shimmer 底衬行 + 头像 32 + 'X 时 Y 分'/'已完成'） */
class ExpRowData {
  avatar: string = '';
  /** 本地无图标时的远端回退 URL（接口 avatar_side_icon；哈希命名时用） */
  avatarUrl: string = '';
  source: Expedition;
  captured: number;

  constructor(expedition: Expedition, refreshMs: number) {
    this.source = expedition;
    this.captured = refreshMs;
    this.avatar = expedition.iconName();
    this.avatarUrl = expedition.iconUrl();
  }
}

@Component
export struct DailyNotePage {
  @Prop @Watch('onVisibilityChanged') active: boolean = true;
  @Prop @Watch('onVisibilityChanged') pageVisible: boolean = true;
  @StorageProp('appForeground') @Watch('onVisibilityChanged') foreground: boolean = true;
  @State displayNow: number = Date.now();
  onOpenLaunch: (uid: string) => void = () => {};
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageLink('isLoggedIn') @Watch('onOwnerChanged') isLoggedIn: boolean = false;
  @StorageProp('restoredPreferencesVersion') @Watch('onOwnerChanged') restoreVersion: number = 0;
  @StorageProp('currentUid') @Watch('onOwnerChanged') currentUid: string = '';
  @StorageProp('currentUserId') @Watch('onOwnerChanged') ownerId: number = 0;
  @State vm: DailyNoteViewModel = new DailyNoteViewModel();
  @StorageLink('dailyNoteVersion') @Watch('onNoteVersion') noteVersion: number = 0;
  private handledNoteVersion: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  @State allowNotify: boolean = false;
  /** 顶栏「通知设置」半窗：自动刷新开关 + 间隔 */
  @State showNoteSettings: boolean = false;
  @State showCardBackground: boolean = false;
  @State @Watch('onAttendanceChanged') showAttendance: boolean = false;
  @State attendanceEntry: NoteCardEntry | undefined = undefined;
  /** 每卡「通知设置」半窗：每 UID 开关位 + 树脂/宝钱阈值 */
  @State showUidSettings: boolean = false;
  @State noteAutoRefresh: boolean = PreferencesStore.getAutoRefreshEnabled();
  @State systemReminders: boolean = DailyNoteReminderService.isEnabled();
  @State changingReminders: boolean = false;
  @StorageLink('dailyNoteReminderError') reminderError: string = '';
  @State webhookInput: string = '';
  @State noteInterval: number = PreferencesStore.getRefreshIntervalMinutes();
  /** 最近一次后台（自动）刷新失败原因：风控拦截/网络异常时给用户可见反馈 */
  @StorageLink('dailyNoteLastError') lastNoteError: string = '';
  /** 内容区 >=840 使用独立卡轨；卡内保留两列派遣所需宽度。 */
  @State isWide: boolean = false;
  @State compactActions: boolean = true;
  /** 派遣 Grid 自身宽度（onAreaChange 读取；列数按 MinItemWidth=140 推导，不读屏幕宽） */
  @State expGridW: number = 0;

  /** 顶栏按钮槽位（@Builder 参数只放常量槽位，文案/状态渲染期读 vm） */
  private static readonly BAR_REFRESH: number = 0;
  private static readonly BAR_VERIFY: number = 1;
  private static readonly BAR_ADD: number = 2;
  private static readonly BAR_NOTIFY: number = 3;
  private static readonly BAR_WIDGETS: number = 4;
  /** 派遣网格：对齐 Windows UniformPanel MinItemWidth=140 / Spacing=6 */
  private static readonly EXP_MIN_ITEM: number = 140;
  private static readonly EXP_GAP: number = 6;
  /** 两列派遣需 286vp，另计两侧 padding 8、边框 1，留少量取整余量。 */
  private static readonly CARD_WIDTH: number = 308;
  private static readonly CARD_PADDING: number = 8;
  private static readonly ROW_RADIUS: number = 4;
  /** 参变仪进度条上限：7 天秒数（对齐 Windows Maximum=604800） */
  private static readonly TRANSFORMER_MAX: number = 604800;
  private firstCard: number = 0;
  private lastCard: number = -1;
  private initialRefreshPending: boolean = false;
  private readonly displayClock: AnnouncementClock = new AnnouncementClock((): void => this.syncNoteClock());
  private ownerTimer: number = -1;
  private releaseSession: (() => void) | undefined = undefined;
  private attached: boolean = false;
  private viewer: number = 0;
  private settingsRequest: number = 0;
  private cardSource: SimpleDataSource<NoteCardEntry> = new SimpleDataSource<NoteCardEntry>([]);

  private ownsViewer(viewer: number): boolean { return this.attached && this.viewer === viewer; }

  private canDisplayNotes(): boolean {
    return this.attached && this.active && this.pageVisible && this.foreground &&
      (this.vm.readOnly ? this.vm.cards.length > 0 : this.isLoggedIn && this.currentUid.length > 0);
  }

  private syncNoteClock(): void {
    if (!this.canDisplayNotes() || this.vm.cards.length === 0) { this.displayClock.cancel(); return; }
    const now: number = Date.now();
    this.displayNow = now;
    const end: number = Math.min(this.vm.cards.length - 1, Math.max(this.lastCard, 0));
    let next: number = 0;
    for (let index: number = Math.min(this.firstCard, end); index <= end; index++) {
      const at: number = this.vm.cards[index].note?.nextDisplayChange(now, true) ?? 0;
      if (at > now && (next === 0 || at < next)) { next = at; }
    }
    this.displayClock.schedule(next);
  }

  private onCardRange(first: number, last: number): void {
    if (!Number.isSafeInteger(first) || !Number.isSafeInteger(last) || first < 0 || last < first ||
      (this.firstCard === first && this.lastCard === last)) { return; }
    this.firstCard = first;
    this.lastCard = last;
    this.syncNoteClock();
  }

  onVisibilityChanged(): void {
    if (!this.active || !this.isLoggedIn || !this.pageVisible) {
      this.settingsRequest++;
      this.showAttendance = false;
      this.showUidSettings = false;
    }
    if (this.vm.readOnly && this.active && this.foreground && this.pageVisible) {
      this.readCache(this.viewer, false);
      return;
    }
    this.syncNoteClock();
    if (this.initialRefreshPending && this.canDisplayNotes()) { this.refreshMissing(this.viewer); }
  }

  onOwnerChanged(): void {
    if (!this.attached) { return; }
    this.handledNoteVersion = 0;
    const viewer: number = ++this.viewer;
    this.initialRefreshPending = false;
    this.firstCard = 0;
    this.lastCard = -1;
    this.showAttendance = false;
    this.attendanceEntry = undefined;
    this.showCardBackground = false;
    this.showUidSettings = false;
    this.showNoteSettings = false;
    this.webhookInput = '';
    this.vm.invalidate();
    clearTimeout(this.ownerTimer);
    if (this.vm.sessionPending()) { return; }
    // The owner ID and UID are published separately. Wait for both notifications to settle.
    this.ownerTimer = setTimeout((): void => {
      if (this.ownsViewer(viewer)) { this.readCache(viewer, false); }
    }, 0);
  }

  aboutToDisappear(): void {
    this.releaseSession?.();
    this.releaseSession = undefined;
    this.attached = false;
    this.showAttendance = false;
    this.attendanceEntry = undefined;
    this.showCardBackground = false;
    this.showUidSettings = false;
    this.showNoteSettings = false;
    this.webhookInput = '';
    this.initialRefreshPending = false;
    this.displayClock.cancel();
    this.viewer++;
    clearTimeout(this.ownerTimer);
    this.vm.onCardsChanged = undefined;
    this.vm.invalidate();
    this.cardSource.notifyDataReload(this.vm.cards);
  }

  onLocaleChanged(): void {
    if (!this.attached) { return; }
    const viewer: number = this.viewer;
    if (!this.isLoggedIn || !this.currentUid || this.vm.readOnly) { this.readCache(viewer, false); return; }
    this.vm.loadTracked().catch((error: Error): void => {
      if (this.ownsViewer(viewer)) { this.toast(error.message); }
    });
  }

  onNoteVersion(): void {
    if (!this.attached || (this.noteVersion > 0 && this.noteVersion <= this.handledNoteVersion)) { return; }
    this.handledNoteVersion = this.noteVersion;
    if (!this.vm.isRefreshing && !this.vm.trackedBusy) { this.readCache(this.viewer, false); }
  }

  private async readCache(viewer: number, refreshMissing: boolean): Promise<void> {
    if (!this.ownsViewer(viewer) || this.vm.sessionPending()) { return; }
    const uid: string = this.currentUid;
    const readOnly: boolean = !this.isLoggedIn || this.ownerId <= 0 || uid.length === 0;
    try {
      await this.vm.reloadFromCache(uid, readOnly, this.ownerId);
      if (this.ownsViewer(viewer) && refreshMissing && !readOnly && !this.vm.readOnly) {
        this.initialRefreshPending = true;
        await this.refreshMissing(viewer);
      }
    } catch (_) {
      if (this.ownsViewer(viewer)) {
        this.vm.loaded = true;
        if (!readOnly && !this.vm.hasNotes()) { this.toast('无法读取便笺，请重试'); }
      }
    }
  }

  /** 手机页签可能提前挂载。首次可见时只补一次当前角色的空快照，计时回调不联网。 */
  private async refreshMissing(viewer: number): Promise<void> {
    if (!this.ownsViewer(viewer) || !this.initialRefreshPending || !this.canDisplayNotes() || this.vm.readOnly) { return; }
    this.initialRefreshPending = false;
    const uid: string = this.currentUid;
    if (this.vm.note !== undefined || this.vm.isRefreshing || this.vm.trackedBusy ||
      !this.vm.cards.some((entry: NoteCardEntry): boolean => entry.userId === this.ownerId && entry.uid === uid &&
        entry.tracked && entry.note === undefined)) { return; }
    try {
      const ok: boolean = await this.vm.refresh(uid);
      if (!ok && this.ownsViewer(viewer)) { this.toast(this.vm.message); }
    } catch (_) {
      if (this.ownsViewer(viewer)) { this.toast('便笺刷新失败，请重试'); }
    }
  }

  private canEditSettings(perRole: boolean): boolean {
    return this.canDisplayNotes() && !this.vm.readOnly && !this.vm.sessionPending() &&
      (perRole ? this.showUidSettings : this.showNoteSettings);
  }

  private async toggleSystemReminders(enabled: boolean): Promise<void> {
    if (!this.canEditSettings(false) || this.changingReminders || enabled === this.systemReminders) { return; }
    const viewer: number = this.viewer;
    this.changingReminders = true;
    this.systemReminders = enabled;
    try {
      if (enabled && !NotificationHelper.isEnabled()) {
        const host = this.getUIContext().getHostContext();
        const granted: boolean = host !== undefined &&
          await NotificationHelper.requestPermission(host as common.UIAbilityContext);
        if (!this.ownsViewer(viewer) || !this.showNoteSettings) { return; }
        this.allowNotify = granted;
        if (!granted) {
          this.toast('未获得通知授权，代理提醒未启用');
          return;
        }
      }
      if (enabled) { await this.vm.enableTrackedReminders(); }
      else { await DailyNoteReminderService.setEnabled(false); }
      if (this.ownsViewer(viewer) && enabled && DailyNoteReminderService.isEnabled()) {
        this.toast('代理提醒已启用，将按追踪角色的最新便笺安排');
      }
    } catch (e) {
      if (this.ownsViewer(viewer)) {
        this.reminderError = (e as Error).message;
        this.toast(this.reminderError);
      }
    } finally {
      if (this.attached) {
        this.systemReminders = DailyNoteReminderService.isEnabled();
        this.changingReminders = false;
      }
    }
  }

  aboutToAppear(): void {
    this.attached = true;
    this.releaseSession?.();
    this.releaseSession = this.vm.watchSession((): void => this.onOwnerChanged());
    const viewer: number = ++this.viewer;
    this.vm.onCardsChanged = (cards: NoteCardEntry[]): void => {
      if (this.attached) {
        this.syncNoteClock();
        this.updateAttendance();
        this.cardSource.notifyDataReload(cards);
      }
    };
    if (this.isLoggedIn && this.ownerId > 0 && this.currentUid && !this.vm.sessionPending()) {
      this.vm.syncAutoRefresh();
      this.allowNotify = NotificationHelper.isEnabled();
    }
    this.readCache(viewer, true);
  }

  toast(msg: string): void {
    if (!this.attached || !this.active || !msg) { return; }
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1800 });
  }

  @Builder
  loginGuide() {
    Column({ space: 14 }) {
      NavIcon({ name: 'DailyNote', iconSize: 60 })
      Text('需登录后查看实时便笺')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text('登录并绑定 UID 后，可查看树脂/派遣/洞天宝钱等实时数据')
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
      Button($r('app.string.common_go_login'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
        .onClick(() => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/LoginPage' });
        })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  // ==================== 顶部 CommandBar 操作卡 ====================

  private barLabel(slot: number): Resource {
    if (slot === DailyNotePage.BAR_WIDGETS) { return $r('app.string.note_widgets'); }
    if (slot === DailyNotePage.BAR_REFRESH) {
      return this.vm.isRefreshing || this.vm.trackedBusy ? $r('app.string.note_refreshing') : $r('app.string.ui_daily_note_refresh');
    }
    if (slot === DailyNotePage.BAR_VERIFY) {
      return $r('app.string.note_verify');
    }
    if (slot === DailyNotePage.BAR_ADD) {
      return $r('app.string.note_add_entry');
    }
    return $r('app.string.ui_daily_note_notification_setting');
  }

  /** 顶栏图标：返回 NavIcon 可识别的系统符号名（替代 emoji，随主题色且不随字体漂移） */
  private barGlyph(slot: number): string {
    if (slot === DailyNotePage.BAR_VERIFY) {
      return 'Check';
    }
    if (slot === DailyNotePage.BAR_ADD) {
      return 'Setting';
    }
    return 'Setting';
  }

  private onNoteKey(event: KeyEvent): void {
    if (!this.active || !this.pageVisible || !this.foreground || !this.isLoggedIn || this.vm.readOnly || this.currentUid.length === 0 ||
      this.showNoteSettings ||
      this.showCardBackground || this.showUidSettings || this.showAttendance || !DesktopNavigation.isRefresh(event)) { return; }
    event.stopPropagation();
    if (this.vm.loaded && !this.vm.isRefreshing && !this.vm.trackedBusy) {
      this.onBarAction(DailyNotePage.BAR_REFRESH);
    }
  }

  private onBarAction(slot: number): void {
    if (!this.canDisplayNotes() || this.vm.readOnly || this.vm.sessionPending()) { return; }
    const viewer: number = this.viewer;
    if (slot === DailyNotePage.BAR_WIDGETS) { this.showCardBackground = true; return; }
    if (slot === DailyNotePage.BAR_REFRESH) {
      this.vm.refreshTracked((): number => this.noteVersion).then((summary: DailyNoteRefreshSummary): void => {
        if (!this.ownsViewer(viewer)) { return; }
        if (summary.version > this.handledNoteVersion) { this.handledNoteVersion = summary.version; }
        if (summary.firstError && this.vm.hasNotes()) { return; }
        if (summary.total === 0) {
          this.toast(summary.firstError || '暂无已追踪角色，请先添加实时便笺');
        } else {
          const progress: string = `已刷新 ${summary.succeeded}/${summary.total} 个角色`;
          this.toast(summary.firstError.length > 0 ? `${progress}，${summary.firstError}` : progress);
        }
      }).catch((error: Error): void => { if (this.ownsViewer(viewer) && !this.vm.hasNotes()) { this.toast(error.message); } });
      return;
    }
    if (slot === DailyNotePage.BAR_VERIFY) {
      if (this.isLoggedIn && this.currentUid.length > 0) {
        this.getUIContext().getRouter().pushUrl({ url: 'pages/OfficialWebPage', params: { kind: 'daily-note' } }).catch(() => {
          this.toast('无法打开米游社验证页面');
        });
      } else { this.toast('请先登录并选择国服角色'); }
      return;
    }
    if (slot === DailyNotePage.BAR_ADD) {
      this.vm.trackCurrent().then((added: boolean) => {
        if (!this.ownsViewer(viewer)) { return; }
        this.toast(added ? (this.vm.message.length > 0 ? `已添加便笺，${this.vm.message}` : '已追踪当前 UID') : this.vm.message);
      }).catch((error: Error): void => { if (this.ownsViewer(viewer)) { this.toast(error.message); } });
      return;
    }
    // 通知设置：Windows 顶栏 Flyout（自动刷新开关 + 间隔）
    this.noteAutoRefresh = PreferencesStore.getAutoRefreshEnabled();
    this.noteInterval = PreferencesStore.getRefreshIntervalMinutes();
    this.webhookInput = DailyNoteService.webhookUrl();
    this.showNoteSettings = true;
  }

  @Builder
  barButton(slot: number) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 6 }) {
        if (slot === DailyNotePage.BAR_REFRESH) {
          Text('⟳').fontSize(20).fontColor($r('app.color.text_secondary'))
        } else if (slot === DailyNotePage.BAR_ADD) {
          Text('+').fontSize(22).fontColor($r('app.color.text_secondary'))
        } else if (slot === DailyNotePage.BAR_WIDGETS) {
          SymbolGlyph($r('sys.symbol.square_grid_2x2')).fontSize(16).fontColor([$r('app.color.text_secondary')])
        } else {
          NavIcon({ name: this.barGlyph(slot), iconSize: 15, symbolColor: $r('app.color.text_secondary') })
        }
        if (this.isWide || (!this.compactActions && slot === DailyNotePage.BAR_REFRESH)) {
          Text(this.barLabel(slot))
            .fontSize(13).maxLines(2).constraintSize({ maxWidth: this.isWide ? 110 : 76 })
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor($r('app.color.text_primary'))
        }
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    }
    .height(44)
    .constraintSize({ minWidth: 44 })
    .padding({ left: 10, right: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(6)
    .enabled((slot !== DailyNotePage.BAR_REFRESH && slot !== DailyNotePage.BAR_ADD) || (!this.vm.isRefreshing && !this.vm.trackedBusy))
    .accessibilityText(slot === DailyNotePage.BAR_VERIFY ? $r('app.string.note_verify')
      : slot === DailyNotePage.BAR_REFRESH ? $r('app.string.note_refresh_all') : this.barLabel(slot))
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => {
      this.onBarAction(slot);
    })
  }

  /** Windows CommandBar 的操作集中在右侧。 */
  @Builder
  toolbarActions() {
    Row({ space: 4 }) {
      this.barButton(DailyNotePage.BAR_REFRESH)
      this.barButton(DailyNotePage.BAR_VERIFY)
      this.barButton(DailyNotePage.BAR_ADD)
      this.barButton(DailyNotePage.BAR_WIDGETS)
      this.barButton(DailyNotePage.BAR_NOTIFY)
    }
  }

  @Builder
  errorBanner() {
    Row({ space: 6 }) {
      Text('⚠')
        .fontSize(12)
        .fontColor($r('app.color.danger_text'))
      Text(this.lastNoteError)
        .fontSize(11)
        .fontColor($r('app.color.danger_text'))
        .layoutWeight(1)
        .maxLines(2)
      Text($r('app.string.ui_daily_note_refresh'))
        .fontSize(11)
        .fontColor($r('app.color.app_primary_text'))
        .hoverEffect(HoverEffect.Highlight)
        .onClick(() => {
          const viewer: number = this.viewer;
          this.vm.refresh(this.currentUid).then((ok: boolean) => {
            if (this.ownsViewer(viewer)) { this.toast(ok ? '已刷新' : this.vm.message); }
          });
        })
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(8)
    .backgroundColor($r('app.color.danger_bg'))
    .margin({ left: 16, right: 16, top: 12 })
  }

  @Builder
  loadingBlock() {
    Column({ space: 12 }) {
      LoadingProgress()
        .width(36)
        .height(36)
        .color($r('app.color.app_primary'))
      Text(this.vm.message.length > 0 ? this.vm.message : $r('app.string.note_loading'))
        .fontSize(13)
        .fontColor(this.vm.message.length > 0 ? $r('app.color.danger_text') : $r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 32, bottom: 24 })
  }

  // ==================== 每 UID 追踪卡 ====================

  private makeRow(category: string, icon: string, main: ResourceStr, sub: ResourceStr,
    progress: number, max: number): NoteRowData {
    const row: NoteRowData = new NoteRowData();
    row.category = category;
    row.icon = icon;
    row.main = main;
    row.sub = sub;
    row.max = max > 0 ? max : 1;
    row.progress = Math.max(0, Math.min(progress, row.max));
    return row;
  }

  /** 6 行 shimmer 行数据（对齐 Windows DailyNoteEntryTemplate：魔神任务/树脂/宝钱/每日委托/周本折扣/参变仪） */
  private cardRows(entry: NoteCardEntry): NoteRowData[] {
    const rows: NoteRowData[] = [];
    const n: DailyNote | undefined = entry.note;
    if (n === undefined) {
      const empty: NoteRowData = this.makeRow('ItemIcon', '', $r('app.string.note_not_refreshed'),
        $r('app.string.note_refresh_hint'), 0, 1);
      empty.showProgress = false;
      rows.push(empty);
      return rows;
    }
    // 1 魔神任务（rawfile icons/Mark 无 Main_Start/Proce → MetaIcon 占位/云端兜底）
    const archon: NoteRowData = this.makeRow('Mark',
      n.archonQuestFinished() ? 'UI_MarkQuest_Main_Proce' : 'UI_MarkQuest_Main_Start',
      DailyNoteLabels.quest(n), n.archonQuestFinished() ? $r('app.string.note_quest_complete') :
        (entry.archonChapterText || n.archonQuestSubText()),
      entry.archonProgress, entry.archonTotal);
    archon.showProgress = entry.archonProgress >= 0 && entry.archonTotal > 0;
    rows.push(archon);
    // 2 树脂
    rows.push(this.makeRow('ItemIcon', 'UI_ItemIcon_106',
      n.formattedResin(), DailyNoteLabels.resin(n, this.displayNow), n.currentResin, n.maxResin));
    // 3 洞天宝钱
    rows.push(this.makeRow('ItemIcon', 'UI_ItemIcon_204',
      DailyNoteLabels.coin(n), DailyNoteLabels.coinRecovery(n, this.displayNow), n.currentHomeCoin, n.maxHomeCoin));
    // 4 每日委托
    const task: string = n.commissionState(this.displayNow);
    const daily: NoteRowData = this.makeRow('Mark',
      task === 'claimed' ? 'UI_MarkQuest_Events_Proce' : 'UI_MarkQuest_Events_Start',
      n.displayedTasks(this.displayNow), DailyNoteLabels.commission(n, this.displayNow), n.finishedTaskNum, n.totalTaskNum);
    daily.showProgress = task !== 'reset' && task !== 'unknown';
    if (n.dailyTask.attendanceVisible && entry.tracked && !this.vm.readOnly) {
      daily.attendanceOwner = entry.userId;
      daily.attendanceUid = entry.uid;
    }
    rows.push(daily);
    // 5 周本折扣（方向对齐 Windows：已消耗/上限）
    const weeklyAvailable: boolean = n.weeklyAvailable(this.displayNow);
    const weekly: NoteRowData = this.makeRow('Mark', 'UI_MarkTower',
      weeklyAvailable ? n.formattedResinDiscount() : '—', weeklyAvailable ? $r('app.string.note_discount_used') :
        $r('app.string.widget_refresh'), n.resinDiscountUsedNum(), n.resinDiscountNumLimit);
    weekly.showProgress = weeklyAvailable;
    rows.push(weekly);
    // 6 参量质变仪
    const transformer: NoteRowData = this.makeRow('ItemIcon', 'UI_ItemIcon_220021',
      DailyNoteLabels.transformer(n, this.displayNow), DailyNoteLabels.cooldown(n, this.displayNow),
      n.transformerElapsedSecond(this.displayNow), DailyNotePage.TRANSFORMER_MAX);
    transformer.showProgress = n.hasTransformerProgress();
    rows.push(transformer);
    return rows;
  }

  /** shimmer 行：高 48、底衬 tint + 1px 描边 + 圆角 4，进度条铺满行底（透明度 0.2），图标 32×32 */
  @Builder
  noteRow(row: NoteRowData) {
    Stack({ alignContent: Alignment.Center }) {
      if (row.showProgress) {
        Progress({ value: row.progress, total: row.max, type: ProgressType.Linear })
          .width('100%')
          .height(48)
          .style({ strokeWidth: 48, strokeRadius: DailyNotePage.ROW_RADIUS })
          .color($r('app.color.app_primary'))
          .backgroundColor(Color.Transparent)
          .opacity(0.2)
      }
      Row({ space: 8 }) {
        MetaIcon({ category: row.category, name: row.icon, iconSize: 32, remoteFallback: !this.vm.readOnly,
          previewOnly: this.vm.readOnly, passive: this.vm.readOnly })
        Column({ space: 2 }) {
          Text(row.main)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(row.sub)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (row.attendanceOwner > 0 && row.attendanceUid.length > 0) {
          Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
            Image($r('app.media.daily_encounter')).width(24).height(24)
              .renderMode(ImageRenderMode.Template).fillColor($r('app.color.app_primary'))
          }
          .width(44).height(44).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.note_points_title'))
          .accessibilityDescription(`UID ${row.attendanceUid}`)
          .onClick((): void => this.openAttendance(row.attendanceOwner, row.attendanceUid))
        }
      }
      .width('100%')
      .padding({ left: 12, right: row.attendanceOwner > 0 ? 2 : 12 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .borderRadius(DailyNotePage.ROW_RADIUS)
    .clip(true)
    .backgroundColor($r('app.color.card_inner_tint'))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /** 派遣列数（对齐 Windows UniformPanel.MeasureOverride：floor((W+gap)/(minItem+gap))） */
  private updateExpWidth(width: number): void {
    if (Number.isFinite(width) && width > 0) { this.expGridW = width; }
  }

  private expTemplate(): string {
    const cols: number = Math.max(1, Math.floor((this.expGridW + DailyNotePage.EXP_GAP)
      / (DailyNotePage.EXP_MIN_ITEM + DailyNotePage.EXP_GAP)));
    return Array(cols).fill('1fr').join(' ');
  }

  /** 派遣条目：shimmer 底衬行（进度 Max=TotalTime / Value=PassedTime 20% 透明度）+ 头像 32 + 剩余文本 */
  @Builder
  expRow(item: ExpRowData) {
    Stack({ alignContent: Alignment.Center }) {
      Progress({ value: item.source.passedSecond(item.captured, this.displayNow),
        total: item.source.totalSecond(), type: ProgressType.Linear })
        .width('100%')
        .height(40)
        .style({ strokeWidth: 40, strokeRadius: DailyNotePage.ROW_RADIUS })
        .color($r('app.color.app_primary'))
        .backgroundColor(Color.Transparent)
        .opacity(0.2)
      Row({ space: 12 }) {
        if (item.avatar.length > 0) {
          MetaIcon({ category: 'AvatarIcon', name: item.avatar, iconSize: 32, remoteFallback: !this.vm.readOnly,
            previewOnly: this.vm.readOnly, passive: this.vm.readOnly })
        } else if (!this.vm.readOnly && item.avatarUrl.length > 0) {
          // 接口返回哈希命名（本地/CDN 无此图标）：直接用接口 URL，加载失败落中性占位
          MetaIcon({ category: 'AvatarIcon', name: item.avatarUrl, iconSize: 32 })
        } else {
          Stack({ alignContent: Alignment.Center }) {
            NavIcon({ name: 'Airplane', iconSize: 15, symbolColor: $r('app.color.text_secondary') })
          }
          .width(32)
          .height(32)
        }
        Text(DailyNoteLabels.expedition(item.source, item.captured, this.displayNow))
          .fontSize(14)
          .fontColor(item.source.isFinished() ? $r('app.color.success_text') : $r('app.color.text_primary'))
          .maxLines(2).layoutWeight(1).minFontSize(11).maxFontSize(14)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 8, right: 8 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(40)
    .borderRadius(DailyNotePage.ROW_RADIUS)
    .clip(true)
    .backgroundColor($r('app.color.card_inner_tint'))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /** 派遣探索区：无头行/无「全部领取」（对齐 Windows），Grid 双列/窄卡单列 */
  @Builder
  expSection(entry: NoteCardEntry) {
    if (entry.note !== undefined && entry.note.expeditions.length > 0) {
      Grid() {
        ForEach(entry.note.expeditions, (exp: Expedition) => {
          GridItem() {
            this.expRow(new ExpRowData(exp, entry.note?.refreshTime ?? 0))
          }
        }, (exp: Expedition, idx: number) => `exp_${idx}_${exp.avatarSideIcon}_${exp.status}_${exp.remainedTime}`)
      }
      .accessibilityDescription($r('app.string.note_expeditions'))
      .columnsTemplate(this.expTemplate())
      .columnsGap(DailyNotePage.EXP_GAP)
      .rowsGap(DailyNotePage.EXP_GAP)
      .width('100%')
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.updateExpWidth(Number(newValue.width));
      })
    }
  }

  private cardHeadText(entry: NoteCardEntry): string {
    const parts: string[] = [entry.nickname.length > 0 ? entry.nickname : `UID ${entry.uid}`];
    if (entry.region === 'cn_gf01') { parts.push('天空岛'); }
    else if (entry.region === 'cn_qd01') { parts.push('世界树'); }
    if (entry.level > 0) { parts.push(`Lv.${entry.level}`); }
    return parts.join(' | ');
  }

  /** Only warn when the state's estimates could affect a decision. Never print the stored timestamp. */
  private refreshTimeText(entry: NoteCardEntry): ResourceStr {
    if (!this.refreshTimeStale(entry)) { return ''; }
    return this.vm.readOnly ? $r('app.string.cultivate_unknown') : $r('app.string.note_refresh_check');
  }

  private refreshTimeStale(entry: NoteCardEntry): boolean {
    return entry.note !== undefined && DateUtil.isNoteStale(entry.note.refreshTime, this.displayNow);
  }

  private canEditCard(entry: NoteCardEntry): boolean {
    return this.canDisplayNotes() && !this.vm.readOnly && !this.vm.sessionPending() &&
      this.vm.cards.some((row: NoteCardEntry): boolean => row.userId === entry.userId &&
        row.uid === entry.uid && row.renderVersion === entry.renderVersion);
  }

  private onCardRemove(entry: NoteCardEntry): void {
    if (!this.canEditCard(entry)) { return; }
    const viewer: number = this.viewer;
    this.vm.untrack(entry.userId, entry.uid).then((published: boolean): void => {
      if (!this.ownsViewer(viewer)) { return; }
      this.toast(published ? '已移除追踪' : '已移除追踪，请手动刷新桌面卡片');
    }).catch((): void => { if (this.ownsViewer(viewer)) { this.toast('移除追踪失败，请重试'); } });
  }

  private onCardNotify(entry: NoteCardEntry): void {
    if (!this.canEditCard(entry)) { return; }
    const viewer: number = this.viewer;
    const request: number = ++this.settingsRequest;
    this.vm.openUidSettings(entry.userId, entry.uid).then((ready: boolean): void => {
      if (!this.ownsViewer(viewer) || request !== this.settingsRequest || !this.canEditCard(entry)) { return; }
      if (ready) { this.showUidSettings = true; }
      else { this.toast('请先刷新该角色的便笺'); }
    }).catch((): void => {
      if (this.ownsViewer(viewer) && request === this.settingsRequest) { this.toast('无法读取通知设置'); }
    });
  }

  private onCardLaunch(entry: NoteCardEntry): void {
    if (!this.canEditCard(entry)) { return; }
    const uid: string = this.vm.launchHint(entry);
    if (this.isLoggedIn && uid.length > 0) { this.onOpenLaunch(uid); }
  }

  /** 每 UID 追踪卡（对齐 Windows DailyNoteEntryTemplate：卡体 padding 8、区块间距 8、行间距 6） */
  @Builder
  noteCard(entry: NoteCardEntry) {
    Column({ space: 8 }) {
      // 卡头行 MinHeight 40：左 = 角色昵称/区服/等级（14fp）；右 = 40×40 透明按钮
      Row() {
        Text(this.cardHeadText(entry))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (entry.tracked && !this.vm.readOnly) {
          Stack({ alignContent: Alignment.Center }) {
            NavIcon({ name: 'LaunchGame', iconSize: 17, symbolColor: $r('app.color.text_secondary') })
          }
          .width(40).height(40).focusable(true)
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.ui_nav_launch'))
          .accessibilityDescription(`UID ${entry.uid}`)
          .accessibilityLevel('yes')
          .onClick((): void => this.onCardLaunch(entry))
          Stack({ alignContent: Alignment.Center }) {
            NavIcon({ name: 'Close', iconSize: 16, symbolColor: $r('app.color.text_secondary') })
          }
          .width(40)
          .height(40)
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.note_remove_entry'))
          .accessibilityLevel('yes')
          .onClick(() => { this.onCardRemove(entry); })
        }
        if (!this.vm.readOnly) {
          Stack({ alignContent: Alignment.Center }) {
            NavIcon({ name: 'Setting', iconSize: 17, symbolColor: $r('app.color.text_secondary') })
          }
          .width(40)
          .height(40)
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.note_notify_settings'))
          .accessibilityLevel('yes')
          .onClick(() => { this.onCardNotify(entry); })
        }
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Center)

      // 计时只替换变化的行，保留其余图标和卡片。
      Column({ space: 6 }) {
        ForEach(this.cardRows(entry), (row: NoteRowData) => {
          this.noteRow(row)
        }, (row: NoteRowData, idx: number) =>
          `row_${idx}_${row.icon}_${DailyNoteLabels.key(row.main)}_${DailyNoteLabels.key(row.sub)}_` +
          `${row.progress}_${row.max}_${row.showProgress}_` +
          `${row.attendanceOwner}_${row.attendanceUid}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      this.expSection(entry)

      if (this.refreshTimeStale(entry)) {
        Text(this.refreshTimeText(entry)).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
    }
    .width('100%')
    .padding(DailyNotePage.CARD_PADDING)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
    .alignItems(HorizontalAlign.Start)
  }

  private cardKey(entry: NoteCardEntry): string {
    const rt: number = entry.note !== undefined ? entry.note.refreshTime : 0;
    return `card_${entry.renderVersion}_${entry.userId}_${entry.uid}_${entry.nickname}_${entry.region}_${entry.level}_` +
      `${entry.isCurrent ? 1 : 0}_${entry.tracked ? 1 : 0}_${rt}_` +
      `${entry.archonProgress}_${entry.archonTotal}_${entry.archonChapterText}`;
  }

  /** 宽屏卡宽包含派遣双列及卡内留白；窄屏继续填满内容区。 */
  @Builder
  noteWaterfall() {
    WaterFlow() {
      LazyForEach(this.cardSource, (entry: NoteCardEntry) => {
        FlowItem() {
          this.noteCard(entry)
        }
        .width('100%')
      }, (entry: NoteCardEntry) => this.cardKey(entry))
    }
    .columnsTemplate(this.isWide ? `repeat(auto-fill,${DailyNotePage.CARD_WIDTH}vp)` : '1fr')
    .onScrollIndex((first: number, last: number): void => this.onCardRange(first, last))
    .cachedCount(2)
    .columnsGap(12)
    .rowsGap(12)
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 16, right: 16, top: 16, bottom: 16 })
    .scrollBar(BarState.Auto)
    .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  // ==================== 半窗设置 ====================

  private openAttendance(userId: number, uid: string): void {
    if (!this.canDisplayNotes() || this.vm.readOnly) { return; }
    const current: NoteCardEntry | undefined = this.vm.attendanceCard(userId, uid);
    if (!current) { return; }
    this.attendanceEntry = current;
    this.showAttendance = true;
  }

  onAttendanceChanged(): void {
    if (!this.showAttendance) { this.attendanceEntry = undefined; }
  }

  private updateAttendance(): void {
    if (!this.showAttendance || !this.attendanceEntry) { return; }
    this.attendanceEntry = this.vm.attendanceCard(this.attendanceEntry.userId, this.attendanceEntry.uid);
    if (!this.attendanceEntry) { this.showAttendance = false; }
  }

  @Builder
  attendanceSheet() {
    if (this.attendanceEntry?.note !== undefined) {
      DailyNoteAttendanceSheet({
        role: this.attendanceEntry.nickname ? `${this.attendanceEntry.nickname} · UID ${this.attendanceEntry.uid}` :
          `UID ${this.attendanceEntry.uid}`,
        task: this.attendanceEntry.note.dailyTask,
        captured: this.attendanceEntry.note.refreshTime,
        active: this.showAttendance && this.canDisplayNotes()
      })
    }
  }

  @Builder
  desktopCardSheet() {
    DailyCardBackgroundPicker()
  }

  private flagLabel(flag: number): Resource {
    switch (flag) {
      case NotifyFlags.RESIN: return $r('app.string.widget_resin');
      case NotifyFlags.EXPEDITION: return $r('app.string.note_expedition_notify');
      case NotifyFlags.DAILY_TASK: return $r('app.string.note_commissions');
      case NotifyFlags.TRANSFORMER: return $r('app.string.note_transformer_notify');
      default: return $r('app.string.note_currency');
    }
  }

  @Builder
  flagToggle(flag: number) {
    Row({ space: 12 }) {
      Text(this.flagLabel(flag))
        .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: (this.vm.settingsNotifyFlags & flag) !== 0 })
        .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .accessibilityText(this.flagLabel(flag))
        .hoverEffect(HoverEffect.Highlight)
        .onChange((enabled: boolean): void => {
          if (!this.canEditSettings(true) || ((this.vm.settingsNotifyFlags & flag) !== 0) === enabled) { return; }
          const viewer: number = this.viewer;
          this.vm.toggleUidFlag(flag).catch((error: Error): void => {
            if (this.ownsViewer(viewer)) { this.toast(error.message); }
          });
        })
    }.width('100%').constraintSize({ minHeight: 44 })
  }

  private thresholdMax(resin: boolean): number { return resin ? this.vm.settingsResinMax : this.vm.settingsHomeMax; }

  private thresholdValue(resin: boolean): number { return resin ? this.vm.settingsResinThreshold : this.vm.settingsHomeThreshold; }

  @Builder
  thresholdSlider(resin: boolean) {
    Column({ space: 4 }) {
      Row() {
        Text(resin ? $r('app.string.note_resin_threshold') : $r('app.string.note_coin_threshold'))
          .fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1).margin({ right: 8 })
        if (this.thresholdMax(resin) > 0) {
          Text(`${this.thresholdValue(resin)} / ${this.thresholdMax(resin)}`).fontSize(13)
            .fontColor(this.thresholdValue(resin) > this.thresholdMax(resin) ?
              $r('app.color.notice_text') : $r('app.color.text_primary'))
        } else {
          Text(resin ? '--' : $r('app.string.note_home_locked')).fontSize(13)
            .fontColor($r('app.color.text_secondary')).maxLines(2).flexShrink(1)
        }
      }.width('100%')
      if (this.thresholdMax(resin) > 0) {
        Slider({ value: this.vm.sliderThreshold(resin), min: 0, max: this.thresholdMax(resin), step: 1 })
          .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .width('100%').showTips(true)
          .accessibilityText(resin ? $r('app.string.note_resin_threshold') : $r('app.string.note_coin_threshold'))
          .onChange((value: number, mode: SliderChangeMode) => {
            if (!this.canEditSettings(true)) { return; }
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
              const viewer: number = this.viewer;
              const saved: Promise<void> = resin ? this.vm.setUidResinThreshold(Math.round(value))
                : this.vm.setUidHomeThreshold(Math.round(value));
              saved.catch((error: Error): void => { if (this.ownsViewer(viewer)) { this.toast(error.message); } });
            }
          })
      }
    }.width('100%')
  }

  /** 每卡「通知设置」半窗：每 UID 通知开关位 + 树脂/宝钱阈值（沿用原每 UID 设置 UI） */
  @Builder
  uidSettingsSheet() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Text('通知对象')
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
          Blank()
          Text(`UID ${this.vm.settingsUid}`)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
        }
        .width('100%')

        Row() {
          Text('系统通知')
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Blank()
          if (!this.allowNotify) {
            Button('授权通知', { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .fontSize(12)
              .height(44)
              .onClick(() => {
                if (!this.canEditSettings(true)) { return; }
                const viewer: number = this.viewer;
                const host = this.getUIContext().getHostContext();
                if (host === undefined) {
                  return;
                }
                NotificationHelper.requestPermission(host as common.UIAbilityContext).then((ok: boolean) => {
                  if (!this.ownsViewer(viewer) || !this.showUidSettings) { return; }
                  this.allowNotify = ok;
                  this.toast(ok ? '通知已授权' : '授权失败，可到系统设置开启');
                });
              })
          } else {
            Text('已授权')
              .fontSize(12)
              .fontColor($r('app.color.success_text'))
          }
        }
        .width('100%')

        Column() {
          this.flagToggle(NotifyFlags.RESIN)
          this.flagToggle(NotifyFlags.EXPEDITION)
          this.flagToggle(NotifyFlags.DAILY_TASK)
          this.flagToggle(NotifyFlags.TRANSFORMER)
          this.flagToggle(NotifyFlags.HOME_COIN)
        }.width('100%')

        this.thresholdSlider(true)
        this.thresholdSlider(false)

        Text('树脂/宝钱达到阈值或派遣/每日委托完成时发送系统通知（随自动刷新检测，需先授权通知）。')
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 16 })
    }.width('100%').height('100%').align(Alignment.Top)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  /** 顶栏「通知设置」半窗：自动刷新开关 + 间隔（沿用现有间隔枚举，见汇报） */
  @Builder
  noteSettingsSheet() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Text($r('app.string.ui_daily_note_setting_auto_refresh'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
          Blank()
          Toggle({ type: ToggleType.Switch, isOn: this.noteAutoRefresh }).attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
            .onChange((isOn: boolean) => {
              if (!this.canEditSettings(false)) { return; }
              this.noteAutoRefresh = isOn;
              PreferencesStore.setAutoRefreshEnabled(isOn);
              if (isOn) {
                DailyNoteService.getInstance().startAutoRefresh(this.noteInterval);
              } else {
                DailyNoteService.getInstance().stopAutoRefresh();
              }
            })
        }
        .width('100%')

        Column({ space: 4 }) {
          Text($r('app.string.note_refresh_interval')).fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
          if (!PreferencesStore.DAILY_NOTE_REFRESH_INTERVALS.includes(this.noteInterval)) {
            Text(`当前间隔 ${this.noteInterval} 分钟`).fontSize(12).fontColor($r('app.color.text_secondary'))
          }
          ForEach(PreferencesStore.DAILY_NOTE_REFRESH_INTERVALS, (min: number) => {
            Row({ space: 8 }) {
              Text(this.noteInterval === min ? '◉' : '○')
                .fontSize(14)
                .fontColor(this.noteInterval === min ? $r('app.color.app_primary') : $r('app.color.text_secondary'))
              Text(`每 ${min} 分钟自动刷新`)
                .fontSize(14)
                .fontColor(this.noteInterval === min ? $r('app.color.app_primary') : $r('app.color.text_primary'))
              Blank()
              if (this.noteInterval === min) {
                Text('✓')
                  .fontSize(13)
                  .fontColor($r('app.color.app_primary_text'))
              }
            }
            .width('100%')
            .padding({ left: 6, right: 6, top: 9, bottom: 9 })
            .borderRadius(10)
            .backgroundColor(this.noteInterval === min ? $r('app.color.app_primary_bg') : $r('app.color.page_background'))
            .enabled(this.noteAutoRefresh)
            .opacity(this.noteAutoRefresh ? 1 : 0.45)
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              if (!this.canEditSettings(false)) { return; }
              this.noteInterval = min;
              PreferencesStore.setRefreshIntervalMinutes(min);
              if (this.noteAutoRefresh) {
                DailyNoteService.getInstance().startAutoRefresh(min);
              }
            })
          }, (min: number) => `${min}`)
        }
        .width('100%')

        Row() {
          Text('系统代理提醒').fontSize(14).fontColor($r('app.color.text_primary'))
          Blank()
          Toggle({ type: ToggleType.Switch, isOn: this.systemReminders }).attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
            .enabled(!this.changingReminders)
            .hoverEffect(HoverEffect.Highlight)
            .onChange((enabled: boolean) => { this.toggleSystemReminders(enabled); })
        }.width('100%')
        Text('按上次便笺估算树脂、宝钱、派遣和参量质变仪的到期时间。退出应用后由系统提醒；游戏内消耗后需刷新校正。')
          .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
        if (this.reminderError.length > 0) {
          Text(this.reminderError).fontSize(12).fontColor($r('app.color.notice_text')).width('100%')
        }

        Text($r('app.string.note_webhook_url'))
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        TextInput({ text: this.webhookInput, placeholder: 'https://example.com/daily-note' })
          .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
          .onChange((value: string) => { if (this.canEditSettings(false)) { this.webhookInput = value; } })
        Text('配置后，每次刷新会发送 UID 和便笺数据。留空关闭。')
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        Button('保存 Webhook', { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
          .onClick(() => {
            if (!this.canEditSettings(false)) { return; }
            try {
              DailyNoteService.setWebhookUrl(this.webhookInput);
              this.toast(this.webhookInput.trim().length > 0 ? 'Webhook 已保存' : 'Webhook 已关闭');
            } catch (e) {
              this.toast((e as Error).message);
            }
          })

        Text('自动刷新在应用运行时获取服务器数据；桌面卡片刷新由系统调度。系统代理提醒按最近快照执行，无需保持应用运行。')
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 16 })
    }.width('100%').height('100%').align(Alignment.Top)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  build() {
    Stack() {
      // 壁纸衬底：本页恒为 Index 壳层内嵌（壳层已铺壁纸），PageBackdrop 渲染为空仅透传
      PageBackdrop({ embedMode: true })
      Column() {
        if (this.vm.readOnly && this.vm.cards.length > 0) {
          this.noteWaterfall()
        } else if (!this.isLoggedIn && !this.vm.loaded) {
          Column() {
            LoadingProgress().width(32).height(32).color($r('app.color.app_primary'))
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (!this.isLoggedIn || (this.vm.readOnly && this.currentUid.length > 0)) {
          this.loginGuide()
        } else if (this.currentUid.length === 0) {
          Column({ space: 14 }) {
            NavIcon({ name: 'Passport', iconSize: 60 })
            Text('请先选择默认 UID')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Button('去「账号与数据」选择', { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
              .onClick(() => {
                this.getUIContext().getRouter().pushUrl({ url: 'pages/UserPage' });
              })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          Row() {
            PageToolbar({ trailing: (): void => this.toolbarActions() })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8 })
          .bindSheet($$this.showCardBackground, this.desktopCardSheet(), {
            preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
            width: this.isWide ? 660 : undefined,
            title: { title: $r('app.string.note_widgets') }, showClose: true, dragBar: true, height: '85%',
            systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
            blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
            backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
          })

          // 内容区：错误横幅 + 加载态 + 追踪卡瀑布流（宽屏断点读内容区自身宽度 >=840）
          Column() {
            if (this.lastNoteError.length > 0 && !this.vm.hasNotes()) {
              this.errorBanner()
            }
            if (!this.vm.loaded || (this.vm.isRefreshing && this.vm.cards.length === 0)) {
              this.loadingBlock()
            }
            if (this.vm.cards.length > 0) {
              this.noteWaterfall()
            } else if (this.vm.loaded && !this.vm.isRefreshing) {
              Text($r('app.string.note_track_current'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 32 })
            }
          }
          .width('100%')
          .layoutWeight(1)
          .bindSheet($$this.showAttendance, this.attendanceSheet(), {
            preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
            width: this.isWide ? 560 : undefined,
            title: { title: $r('app.string.note_points_title') }, showClose: true, dragBar: true,
            height: this.isWide ? Math.min(480, 200 + 52 *
              (this.attendanceEntry?.note?.dailyTask.attendanceRewards.length ?? 0)) : undefined,
            detents: this.isWide ? undefined : [SheetSize.MEDIUM, SheetSize.LARGE],
            systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
            blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
            backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
          })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .onAreaChange((oldValue: Area, newValue: Area) => {
        const width: number = Number(newValue.width);
        if (!Number.isFinite(width) || width <= 0) { return; }
        this.isWide = width >= 840;
        this.compactActions = width < 360;
      })
      .onKeyEvent((event: KeyEvent): void => this.onNoteKey(event))
      .bindSheet($$this.showNoteSettings, this.noteSettingsSheet(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
        width: this.isWide ? 560 : undefined,
        title: { title: $r('app.string.note_notify_header') },
        showClose: true,
        dragBar: true,
        height: this.isWide ? '82%' : undefined,
        detents: this.isWide ? undefined : [SheetSize.MEDIUM, SheetSize.LARGE],
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      })
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showUidSettings, this.uidSettingsSheet(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
      preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
      width: this.isWide ? 560 : undefined,
      title: { title: $r('app.string.ui_daily_note_notification_setting') },
      showClose: true,
      dragBar: true,
      height: this.isWide ? '82%' : undefined,
      detents: this.isWide ? undefined : [SheetSize.MEDIUM, SheetSize.LARGE],
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
    })
  }
}

/** Desktop card entry. The embedded content retains its own visibility and refresh policy. */
@Entry
@Component
struct DailyNotePageRoute {
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @State private pageVisible: boolean = true;
  private openingLaunch: boolean = false;

  onPageShow(): void { this.pageVisible = true; }
  onPageHide(): void { this.pageVisible = false; }

  /** Only a deliberate action on a displayed note provides a launcher hint. */
  private async openLaunch(uid: string): Promise<void> {
    if (!this.pageVisible || this.openingLaunch || !uid) { return; }
    this.openingLaunch = true;
    try {
      const params: NoteLaunchParams = new NoteLaunchParams(uid);
      await this.getUIContext().getRouter().pushUrl({ url: 'pages/LaunchGamePage', params: params });
    } catch (_) {
      if (!this.pageVisible) { return; }
      try {
        this.getUIContext().getPromptAction().showToast({
          message: $r('app.string.ui_open_failed'), systemMaterial: UiSurface.dialogMaterial()
        });
      } catch (_) { /* The window has closed. */ }
    } finally {
      this.openingLaunch = false;
    }
  }

  build() {
    Stack() {
      PageBackdrop()
      Column() {
        PageHeader({ title: $r('app.string.page_title_note'), topAvoidVp: this.topAvoidVp })
        DailyNotePage({ pageVisible: this.pageVisible, onOpenLaunch: (uid: string): void => { this.openLaunch(uid); } })
          .width('100%').layoutWeight(1)
      }.width('100%').height('100%')
    }.width('100%').height('100%')
  }
}
