/**
 * DailyNoteViewModel.ets
 * 实时便笺页状态容器：数据状态、手动刷新命令、阈值设置、自动刷新开关、上次刷新时间。
 */
import { DailyNote, ArchonQuestChapter, DailyNoteChapterMetadata } from '../model/DailyNote';
import { DailyNoteService, DailyNoteTrackedEntry, DailyNoteRefreshSummary, NotifyFlags,
  KEY_NOTE_VERSION } from '../service/DailyNoteService';
import { DailyNoteRepo, DailyNoteRecord } from '../data/repo/DailyNoteRepo';
import { UserRepo } from '../data/repo/UserRepo';
import { User } from '../model/User';
import { BackgroundTaskPolicy } from '../model/BackgroundTask';
import { RegionUtil } from '../common/Constants';
import { DailyNoteReminderService } from '../service/DailyNoteReminderService';
import { DailyNoteCacheService } from '../service/DailyNoteCacheService';
import { UserService } from '../service/UserService';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { Logger } from '../common/Logger';
import { LocalizedGameDataService } from '../service/LocalizedGameDataService';

const TAG: string = 'DailyNoteViewModel';

/** 追踪卡条目（每 UID 一张卡：uid + 昵称 + 快照；对齐 Windows DailyNoteEntries） */
export class NoteCardEntry {
  userId: number = 0;
  uid: string = '';
  nickname: string = '';
  region: string = '';
  level: number = 0;
  isCurrent: boolean = false;
  tracked: boolean = false;
  note: DailyNote | undefined = undefined;
  /** -1 表示未知章节；只有元数据中的真实索引才可作为进度。 */
  archonProgress: number = -1;
  archonTotal: number = 0;
  archonChapterText: string = '';
  renderVersion: number = 0;
}

/** 兼容旧版本保存在 prefs 的魔神任务列表。 */
function archonKey(userId: number, uid: string): string {
  return `dailynote.archon.${userId}.${uid}`;
}

@Observed
export class DailyNoteViewModel {
  readOnly: boolean = false;
  currentUid: string = '';
  private currentUserId: number = 0;
  private loadVersion: number = 0;
  private trackedVersion: number = 0;
  private ownerVersion: number = 0;
  private cardVersion: number = 0;
  cards: NoteCardEntry[] = [];
  onCardsChanged: ((cards: NoteCardEntry[]) => void) | undefined = undefined;
  private chapters: DailyNoteChapterMetadata[] = [];
  private settingsVersion: number = 0;
  private settingsEdit: number = 0;
  private savedResin: number = 0;
  private savedHome: number = 0;
  private savedFlags: number = 0;
  private settingsUserId: number = 0;
  private settingsSave: Promise<void> = Promise.resolve();
  note: DailyNote | undefined = undefined;
  resinThreshold: number = 120;
  homeThreshold: number = 1800;
  notifyFlags: number = NotifyFlags.ALL;
  /** 每 UID 通知设置（半窗编辑态：目标 UID + 阈值/开关位） */
  settingsUid: string = '';
  settingsResinThreshold: number = 120;
  settingsHomeThreshold: number = 1800;
  settingsResinMax: number = 0;
  settingsHomeMax: number = 0;
  settingsNotifyFlags: number = NotifyFlags.ALL;
  isRefreshing: boolean = false;
  isAutoRunning: boolean = false;
  message: string = '';
  loaded: boolean = false;
  lastRefreshAt: number = 0;
  /** 追踪列表（对齐 Windows 多 UID 追踪：uid + 本地缓存快照） */
  trackedEntries: DailyNoteTrackedEntry[] = [];
  trackedBusy: boolean = false;

  invalidate(): void {
    this.ownerVersion++;
    this.loadVersion++;
    this.trackedVersion++;
    this.settingsVersion++;
    this.currentUserId = 0;
    this.readOnly = false;
    this.currentUid = '';
    this.note = undefined;
    this.lastRefreshAt = 0;
    this.resinThreshold = 120;
    this.homeThreshold = 1800;
    this.notifyFlags = NotifyFlags.ALL;
    this.message = '';
    this.loaded = false;
    this.isRefreshing = false;
    this.trackedBusy = false;
    this.isAutoRunning = false;
    this.settingsUserId = 0;
    this.settingsUid = '';
    this.trackedEntries = [];
    this.cards = [];
    this.onCardsChanged?.(this.cards);
  }

  watchSession(changed: () => void): () => void {
    return UserService.getInstance().addSessionRevisionListener(changed);
  }

  sessionPending(): boolean { return UserService.getInstance().isSessionTransitionPending(); }

  hasNotes(): boolean { return this.cards.some((row: NoteCardEntry): boolean => row.note !== undefined); }

  /** A display-only visit owns no refresh, tracking, notification or account operation. */
  private async loadReadOnly(uid: string, owner: number): Promise<void> {
    this.invalidate();
    this.readOnly = true;
    const request: number = this.loadVersion;
    const entries: DailyNoteTrackedEntry[] = await DailyNoteCacheService.readSelected(uid, owner);
    if (request !== this.loadVersion || !this.readOnly) { return; }
    const entry: DailyNoteTrackedEntry | undefined = entries[0];
    if (entry?.record !== undefined) {
      this.attachArchonFromPrefs(entry.userId, entry.uid, entry.record.note);
      this.currentUserId = entry.userId;
      this.currentUid = entry.uid;
      this.trackedEntries = entries;
      this.note = entry.record.note;
      this.lastRefreshAt = this.note.refreshTime;
      this.publishCards();
    }
    this.loaded = true;
  }

  /** 从本地缓存装载 */
  async load(uid: string): Promise<void> {
    const user: User | undefined = UserService.getInstance().getCurrentUser();
    const userId: number = user?.id ?? 0;
    if (!user || uid.length === 0 || user.isOversea) { await this.loadReadOnly(uid, userId); return; }
    if (this.readOnly || this.currentUid !== uid || this.currentUserId !== userId) { this.invalidate(); }
    const version: number = ++this.loadVersion;
    this.trackedVersion++;
    this.currentUid = uid;
    this.currentUserId = userId;
    if (user !== undefined && uid.length > 0) {
      const rec: DailyNoteRecord | undefined = await DailyNoteRepo.get(user.id, uid);
      if (version !== this.loadVersion || UserService.getInstance().getCurrentUser()?.id !== userId) { return; }
      if (rec !== undefined) { this.attachArchonFromPrefs(user.id, uid, rec.note); }
      this.note = rec?.note;
      this.resinThreshold = rec?.resinNotifyThreshold ?? 120;
      this.homeThreshold = rec?.homeCoinNotifyThreshold ?? 1800;
      this.notifyFlags = rec?.notifyFlags ?? NotifyFlags.ALL;
      this.lastRefreshAt = rec?.note.refreshTime ?? 0;
    }
    this.isAutoRunning = DailyNoteService.getInstance().isTimerRunning();
    await this.loadTracked();
    if (version === this.loadVersion) { this.loaded = true; }
  }

  /** 仅为没有原始 JSON 和章节列的旧记录补齐 prefs 中保存的任务信息。 */
  private attachArchonFromPrefs(userId: number, uid: string, note: DailyNote): void {
    if (note.rawJson.length > 0 || note.hasArchonQuestProgress) {
      return;
    }
    const raw: string = PreferencesStore.getString(archonKey(userId, uid), '');
    if (raw.length > 0) {
      note.archonQuests = DailyNote.archonListFromJson(raw);
      note.hasArchonQuestProgress = note.archonQuests.length > 0;
    }
  }

  /** 追踪列表快照（本地缓存，不联网；对齐 Windows 追踪列表展示） */
  async loadTracked(): Promise<void> {
    if (this.readOnly) { await this.loadReadOnly(this.currentUid, this.currentUserId); return; }
    const version: number = ++this.trackedVersion;
    const locale: string = LocalizedGameDataService.current();
    const entries: DailyNoteTrackedEntry[] = await DailyNoteService.getInstance().trackedEntries();
    if (version !== this.trackedVersion || locale !== LocalizedGameDataService.current()) { return; }
    let chapters: DailyNoteChapterMetadata[] = [];
    try {
      chapters = DailyNoteChapterMetadata.fromJson(await LocalizedGameDataService.readJson('Chapter.json', locale));
    } catch (e) {
      Logger.warn(TAG, `AQ metadata unavailable: ${(e as Error).message}`);
    }
    if (version !== this.trackedVersion || locale !== LocalizedGameDataService.current()) { return; }
    for (const entry of entries) {
      if (entry.record !== undefined) { this.attachArchonFromPrefs(entry.userId, entry.uid, entry.record.note); }
      if (entry.userId === this.settingsUserId && entry.uid === this.settingsUid && entry.record !== undefined) {
        this.updateSettingsCapacity(entry.record.note);
      }
    }
    this.chapters = chapters;
    this.trackedEntries = entries;
    this.publishCards();
  }

  /** 列表可在详情打开时刷新或重排。同 UID 的其他账号不能接管详情。 */
  attendanceCard(userId: number, uid: string): NoteCardEntry | undefined {
    if (userId <= 0 || !uid) { return undefined; }
    return this.cards.find((card: NoteCardEntry): boolean => card.userId === userId && card.uid === uid &&
      card.tracked && card.note?.dailyTask.attendanceVisible === true);
  }

  private publishCards(): void {
    const previous: Map<string, NoteCardEntry> = new Map<string, NoteCardEntry>();
    for (const entry of this.cards) { previous.set(`${entry.userId}:${entry.uid}`, entry); }
    const next: NoteCardEntry[] = this.buildCardEntries();
    let revision: number = this.cardVersion;
    for (const row of next) {
      const old: NoteCardEntry | undefined = previous.get(`${row.userId}:${row.uid}`);
      const same: boolean = old !== undefined && (old.note === row.note ||
        (old.note !== undefined && row.note !== undefined && row.note.rawJson.length > 0 &&
          old.note.refreshTime === row.note.refreshTime && old.note.rawJson === row.note.rawJson));
      row.renderVersion = same && old !== undefined ? old.renderVersion : ++revision;
    }
    this.cardVersion = revision;
    this.cards = next;
    this.onCardsChanged?.(next);
  }

  /** 追踪当前 UID（已存在则跳过） */
  async trackCurrent(): Promise<boolean> {
    if (this.readOnly) { return false; }
    if (this.isRefreshing) { this.message = '便笺正在刷新，请稍后添加'; return false; }
    const user: User | undefined = UserService.getInstance().getCurrentUser();
    const uid: string = PreferencesStore.getCurrentUid();
    if (user === undefined || uid !== this.currentUid || !BackgroundTaskPolicy.owns(user, uid, RegionUtil.regionOfUid(uid))) {
      this.message = '请先绑定 UID';
      return false;
    }
    const owner: number = this.ownerVersion;
    const uids: string[] = PreferencesStore.getTrackedUids(user.id);
    if (uids.includes(uid)) {
      this.message = '当前 UID 已在追踪列表';
      return false;
    }
    this.message = '';
    // Windows 添加便笺时先请求当前数据；请求失败仍保留追踪条目供后续刷新。
    const refreshed: boolean = await this.refresh(uid);
    if (owner !== this.ownerVersion) { return false; }
    if (UserService.getInstance().getCurrentUser() !== user || PreferencesStore.getCurrentUid() !== uid) {
      this.message = '当前账号或角色已切换';
      return false;
    }
    // A different tracked role can be removed while this refresh is in flight.
    const latest: string[] = PreferencesStore.getTrackedUids(user.id);
    if (!latest.includes(uid)) { PreferencesStore.setTrackedUids(user.id, latest.concat([uid])); }
    DailyNoteViewModel.notifyHome();
    await this.loadTracked();
    if (refreshed && owner === this.ownerVersion) { await this.rescheduleReminders(user.id, uid); }
    return owner === this.ownerVersion;
  }

  /** 移除追踪 */
  async untrack(userId: number, uid: string): Promise<boolean> {
    if (this.readOnly) { return false; }
    const uids: string[] = PreferencesStore.getTrackedUids(userId);
    const next: string[] = uids.filter((v: string): boolean => v !== uid);
    PreferencesStore.setTrackedUids(userId, next);
    const cancel: Promise<void> = DailyNoteReminderService.cancelUid(userId, uid).catch((error: Error): void => {
      AppStorage.setOrCreate<string>(DailyNoteReminderService.ERROR_KEY, error.message);
    });
    const publication: Promise<boolean> = DailyNoteService.getInstance().removeCardEntry(userId, uid).catch((): boolean => false);
    DailyNoteViewModel.notifyHome();
    await Promise.all([this.loadTracked(), cancel]);
    return publication;
  }

  /** 刷新追踪列表（顺序联网拉取全部被追踪 UID） */
  async refreshTracked(observedVersion: () => number = (): number => 0): Promise<DailyNoteRefreshSummary> {
    if (this.readOnly) { return new DailyNoteRefreshSummary(); }
    if (this.trackedBusy) {
      const result: DailyNoteRefreshSummary = new DailyNoteRefreshSummary();
      result.firstError = '正在刷新中，请稍候';
      return result;
    }
    this.trackedBusy = true;
    const owner: number = this.ownerVersion;
    const before: number = observedVersion();
    try {
      const result: DailyNoteRefreshSummary = await DailyNoteService.getInstance().refreshTrackedList(true, 0,
        (): boolean => owner === this.ownerVersion);
      // A concurrent local change can arrive while this view ignores its own storage notification.
      if (owner === this.ownerVersion && (result.succeeded > 0 || observedVersion() !== before)) {
        await this.load(PreferencesStore.getCurrentUid());
      }
      return result;
    } finally {
      if (owner === this.ownerVersion) { this.trackedBusy = false; }
    }
  }

  /** 服务层刷新成功（自动刷新定时器 / 桌面卡片手动刷新）后重读本地缓存，保持界面数值同步 */
  async reloadFromCache(uid: string, readOnly: boolean = false, owner: number = 0): Promise<void> {
    if (readOnly) { await this.loadReadOnly(uid, owner); return; }
    await this.load(uid);
  }

  /** A card can belong to another tracked account. Its UID is a local reminder, never a login target. */
  launchHint(entry: NoteCardEntry): string {
    if (this.readOnly) { return ''; }
    if (this.currentUserId <= 0 || UserService.getInstance().getCurrentUser()?.id !== this.currentUserId ||
      this.currentUid !== PreferencesStore.getCurrentUid() || !entry.tracked || !RegionUtil.isCnUid(entry.uid)) {
      return '';
    }
    return this.trackedEntries.some((item: DailyNoteTrackedEntry): boolean =>
      item.userId === entry.userId && item.uid === entry.uid) ? entry.uid : '';
  }

  /** 只展示追踪条目，当前角色用最新快照；移除追踪后卡片立即消失。 */
  buildCardEntries(): NoteCardEntry[] {
    const entries: NoteCardEntry[] = [];
    const currentNote: DailyNote | undefined = this.note;
    const currentTracked: DailyNoteTrackedEntry | undefined = this.trackedEntries.find((item: DailyNoteTrackedEntry): boolean =>
      item.userId === this.currentUserId && item.uid === this.currentUid);
    if (currentTracked !== undefined && this.currentUserId > 0 && this.currentUid.length > 0 && currentNote !== undefined) {
      const cur: NoteCardEntry = new NoteCardEntry();
      cur.userId = this.currentUserId;
      cur.uid = this.currentUid;
      cur.nickname = currentTracked.nickname;
      cur.region = currentTracked.region;
      cur.level = currentTracked.level;
      cur.isCurrent = true;
      cur.tracked = true;
      cur.note = currentNote;
      this.applyArchonProgress(cur);
      entries.push(cur);
    }
    for (const t of this.trackedEntries) {
      if (t.userId === this.currentUserId && t.uid === this.currentUid && currentNote !== undefined) {
        continue; // 当前 UID 卡已用最新数据展示
      }
      const e: NoteCardEntry = new NoteCardEntry();
      e.userId = t.userId;
      e.uid = t.uid;
      e.isCurrent = t.userId === this.currentUserId && t.uid === this.currentUid;
      e.tracked = true;
      e.nickname = t.nickname;
      e.region = t.region;
      e.level = t.level;
      e.note = t.record?.note;
      this.applyArchonProgress(e);
      entries.push(e);
    }
    return entries;
  }

  /** 对齐 Windows DailyNoteArchonQuestView：首条章节在 AQ 原序中的索引 / AQ 总数。 */
  private applyArchonProgress(entry: NoteCardEntry): void {
    const note: DailyNote | undefined = entry.note;
    if (note === undefined || !note.hasArchonQuestProgress || this.chapters.length === 0) { return; }
    entry.archonTotal = this.chapters.length;
    const current: ArchonQuestChapter | undefined = note.archonQuests[0];
    if (current === undefined) {
      entry.archonProgress = this.chapters.length;
      return;
    }
    const index: number = this.chapters.findIndex((chapter: DailyNoteChapterMetadata): boolean => chapter.id === current.id);
    entry.archonProgress = index;
    if (index < 0) { return; }
    const chapter: DailyNoteChapterMetadata = this.chapters[index];
    const numberText: string = chapter.numberText || current.chapterNum;
    const title: string = chapter.title || current.chapterTitle;
    entry.archonChapterText = `${numberText} ${title}`.trim();
  }

  private static nonnegativeSetting(amount: number): number {
    return Number.isFinite(amount) ? Math.max(0, Math.floor(amount)) : 0;
  }

  /** 刷新只改变滑条范围，保留已保存的阈值及编辑中的选择。 */
  private updateSettingsCapacity(note: DailyNote): void {
    this.settingsResinMax = DailyNoteViewModel.nonnegativeSetting(note.maxResin);
    this.settingsHomeMax = DailyNoteViewModel.nonnegativeSetting(note.maxHomeCoin);
  }

  sliderThreshold(resin: boolean): number {
    return resin ? Math.min(this.settingsResinThreshold, this.settingsResinMax) :
      Math.min(this.settingsHomeThreshold, this.settingsHomeMax);
  }

  /** 重开时先等已发出的写入完成，防止滑块读回旧阈值。 */
  async openUidSettings(userId: number, uid: string): Promise<boolean> {
    if (this.readOnly) { return false; }
    const version: number = ++this.settingsVersion;
    this.settingsUserId = 0;
    this.settingsUid = '';
    await this.settingsSave;
    if (version !== this.settingsVersion || !PreferencesStore.getTrackedUids(userId).includes(uid)) { return false; }
    const rec: DailyNoteRecord | undefined = await DailyNoteRepo.get(userId, uid);
    if (version !== this.settingsVersion || rec === undefined || !PreferencesStore.getTrackedUids(userId).includes(uid)) {
      return false;
    }
    this.settingsUserId = userId;
    this.settingsUid = uid;
    this.updateSettingsCapacity(rec.note);
    this.settingsResinThreshold = DailyNoteViewModel.nonnegativeSetting(rec.resinNotifyThreshold);
    this.settingsHomeThreshold = DailyNoteViewModel.nonnegativeSetting(rec.homeCoinNotifyThreshold);
    this.settingsNotifyFlags = rec.notifyFlags;
    this.savedResin = this.settingsResinThreshold;
    this.savedHome = this.settingsHomeThreshold;
    this.savedFlags = this.settingsNotifyFlags;
    return true;
  }

  /** 保存某 UID 的通知设置 */
  private async saveUidSettings(): Promise<void> {
    const version: number = this.settingsVersion;
    const edit: number = ++this.settingsEdit;
    const userId: number = this.settingsUserId;
    const uid: string = this.settingsUid;
    const resin: number = this.settingsResinThreshold;
    const home: number = this.settingsHomeThreshold;
    const flags: number = this.settingsNotifyFlags;
    const work: Promise<void> = this.settingsSave.then(async (): Promise<void> => {
      const user: User | undefined = await UserRepo.getUserById(userId);
      if (user === undefined || !BackgroundTaskPolicy.owns(user, uid, RegionUtil.regionOfUid(uid)) ||
        PreferencesStore.getBackupJournal().length > 0 || !PreferencesStore.getTrackedUids(userId).includes(uid)) {
        throw new Error('该角色已不可用');
      }
      await DailyNoteRepo.updateThresholds(userId, uid, resin, home, flags);
      if (version === this.settingsVersion) {
        this.savedResin = resin;
        this.savedHome = home;
        this.savedFlags = flags;
      }
      if (userId === this.currentUserId && uid === this.currentUid) {
        this.resinThreshold = resin;
        this.homeThreshold = home;
        this.notifyFlags = flags;
      }
    });
    this.settingsSave = work.catch((): void => {
      if (version !== this.settingsVersion || edit !== this.settingsEdit) { return; }
      this.settingsResinThreshold = this.savedResin;
      this.settingsHomeThreshold = this.savedHome;
      this.settingsNotifyFlags = this.savedFlags;
    });
    await work;
    DailyNoteViewModel.notifyHome();
    await this.rescheduleReminders(userId, uid);
  }

  private static notifyHome(): void {
    AppStorage.setOrCreate<number>(KEY_NOTE_VERSION, (AppStorage.get<number>(KEY_NOTE_VERSION) ?? 0) + 1);
  }

  /** 开启全局代理提醒时覆盖全部追踪角色。只读已保存的快照，不触发网络刷新或 Webhook。 */
  async enableTrackedReminders(): Promise<void> {
    if (this.readOnly) { return; }
    await DailyNoteReminderService.setEnabled(true);
    const targets: DailyNoteTrackedEntry[] = await DailyNoteService.getInstance().trackedEntries();
    let firstError: string = '';
    for (const target of targets) {
      if (!DailyNoteReminderService.isEnabled() || PreferencesStore.getBackupJournal().length > 0) { return; }
      if (target.record === undefined) { continue; }
      try {
        await DailyNoteReminderService.sync(target.userId, target.uid);
      } catch (e) {
        if (!firstError) { firstError = (e as Error).message; }
      }
    }
    if (firstError && DailyNoteReminderService.isEnabled()) { throw new Error(firstError); }
  }

  private async rescheduleReminders(userId: number, uid: string): Promise<void> {
    try {
      await DailyNoteReminderService.sync(userId, uid);
    } catch (e) {
      AppStorage.setOrCreate<string>(DailyNoteReminderService.ERROR_KEY, (e as Error).message);
    }
  }

  /** 每 UID 树脂阈值 */
  async setUidResinThreshold(th: number): Promise<void> {
    if (!this.settingsUid || this.settingsResinMax <= 0 || !Number.isInteger(th) ||
      th < 0 || th > this.settingsResinMax || th === this.settingsResinThreshold) { return; }
    this.settingsResinThreshold = th;
    await this.saveUidSettings();
  }

  /** 每 UID 宝钱阈值 */
  async setUidHomeThreshold(th: number): Promise<void> {
    if (!this.settingsUid || this.settingsHomeMax <= 0 || !Number.isInteger(th) ||
      th < 0 || th > this.settingsHomeMax || th === this.settingsHomeThreshold) { return; }
    this.settingsHomeThreshold = th;
    await this.saveUidSettings();
  }

  /** 每 UID 开关位切换 */
  async toggleUidFlag(flag: number): Promise<void> {
    if (!this.settingsUid || !Number.isInteger(flag) || flag <= 0 || flag > NotifyFlags.ALL ||
      (flag & (flag - 1)) !== 0) { return; }
    this.settingsNotifyFlags = this.settingsNotifyFlags ^ flag;
    await this.saveUidSettings();
  }

  /** The service owns all interactive verification and scoped retries. */
  async refresh(uid: string): Promise<boolean> {
    if (this.readOnly || this.isRefreshing || !uid || uid !== this.currentUid) { return false; }
    const owner: number = this.ownerVersion;
    const user: User | undefined = UserService.getInstance().getCurrentUser();
    if (user === undefined || user.id !== this.currentUserId || PreferencesStore.getCurrentUid() !== uid) { return false; }
    const current = (): boolean => owner === this.ownerVersion && this.currentUid === uid &&
      user === UserService.getInstance().getCurrentUser() && PreferencesStore.getCurrentUid() === uid;
    this.isRefreshing = true;
    this.message = '';
    try {
      const note: DailyNote = await DailyNoteService.getInstance().refresh(uid);
      if (!current()) { return false; }
      this.note = note;
      this.lastRefreshAt = note.refreshTime;
      await this.load(uid);
      return current();
    } catch (e) {
      if (!current()) { return false; }
      this.message = (e as Error).message;
      Logger.warn(TAG, 'daily note refresh failed');
      return false;
    } finally {
      if (owner === this.ownerVersion) { this.isRefreshing = false; }
    }
  }

  /** 树脂阈值 */
  async setResinThreshold(th: number): Promise<void> {
    if (this.readOnly) { return; }
    this.resinThreshold = th;
    await this.saveThresholds();
  }

  /** 洞天宝钱阈值 */
  async setHomeThreshold(th: number): Promise<void> {
    if (this.readOnly) { return; }
    this.homeThreshold = th;
    await this.saveThresholds();
  }

  /** 开关位切换 */
  async toggleFlag(flag: number): Promise<void> {
    if (this.readOnly) { return; }
    this.notifyFlags = this.notifyFlags ^ flag;
    await this.saveThresholds();
  }

  private async saveThresholds(): Promise<void> {
    const user = UserService.getInstance().getCurrentUser();
    if (user === undefined || this.currentUid.length === 0) {
      return;
    }
    await DailyNoteRepo.updateThresholds(user.id, this.currentUid,
      this.resinThreshold, this.homeThreshold, this.notifyFlags);
  }

  /** 根据偏好启动/停止自动刷新 */
  syncAutoRefresh(): void {
    if (this.readOnly) { return; }
    const enabled: boolean = PreferencesStore.getAutoRefreshEnabled();
    if (enabled) {
      DailyNoteService.getInstance().startAutoRefresh(PreferencesStore.getRefreshIntervalMinutes());
      this.isAutoRunning = true;
    } else {
      DailyNoteService.getInstance().stopAutoRefresh();
      this.isAutoRunning = false;
    }
  }
}
