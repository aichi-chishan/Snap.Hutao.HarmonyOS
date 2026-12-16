/**
 * HomeViewModel.ets
 * 主页仪表盘数据聚合：祈愿统计（本地缓存）/ 实时便笺（本地缓存）/ 签到信息 / 活动日历 / 公告预览。
 * 各数据源独立加载，互不阻塞；失败只标记对应状态，不拖垮整个主页。
 */
import { GachaArchiveStatPage, GachaHomeStatService, HomePoolSummary } from '../service/GachaHomeStatService';
import { DailyNote, NotifyFlags } from '../model/DailyNote';
import { DailyNoteService, DailyNoteTrackedEntry, DailyNoteRefreshSummary } from '../service/DailyNoteService';
import { DailyNoteCacheService } from '../service/DailyNoteCacheService';
import { SignInInfo } from '../model/SignInInfo';
import { SignInService } from '../service/SignInService';
import { CalendarEntryOrder, CalendarService } from '../service/CalendarService';
import { ActCalendarEntry, ActCalendarType } from '../model/ActCalendarEntry';
import { AnnouncementGroup } from '../model/Announcement';
import { AnnouncementContext } from '../model/RegionalContent';
import { User } from '../model/User';
import { AnnouncementService } from '../service/AnnouncementService';
import { UserService } from '../service/UserService';
import { Logger } from '../common/Logger';

const TAG: string = 'HomeViewModel';

/** 周期挑战进度摘要（深境螺旋/幻想真境剧诗/幽境危战） */
export class HomeChallengeSummary {
  /** 深境螺旋：12-3 */
  abyssFloor: string = '';
  /** 深境螺旋：36/36 */
  abyssStar: number = 0;
  abyssMaxStar: number = 0;
  /** 幻想真境剧诗：奖章数 */
  roleCombatMedals: number = 0;
  roleCombatMaxRound: number = 0;
  /** 幽境危战：最佳难度文案 */
  hardChallengeBest: string = '';
  hardChallengeSecond: number = 0;
  loaded: boolean = false;
  message: string = '';

  /** 拷贝构造（供页面 @State 快照；@Observed 深属性不触发容器重建） */
  static of(src: HomeChallengeSummary): HomeChallengeSummary {
    const c: HomeChallengeSummary = new HomeChallengeSummary();
    c.abyssFloor = src.abyssFloor;
    c.abyssStar = src.abyssStar;
    c.abyssMaxStar = src.abyssMaxStar;
    c.roleCombatMedals = src.roleCombatMedals;
    c.roleCombatMaxRound = src.roleCombatMaxRound;
    c.hardChallengeBest = src.hardChallengeBest;
    c.hardChallengeSecond = src.hardChallengeSecond;
    c.loaded = src.loaded;
    c.message = src.message;
    return c;
  }
}

export class HomeNoteEntry {
  userId: number = 0;
  uid: string = '';
  note: DailyNote | undefined = undefined;
  resinThreshold: number = 120;
  homeCoinThreshold: number = 1800;
  notifyFlags: number = NotifyFlags.ALL;
}

/** 同一响应供两种布局和周历使用。只在数据或预告开关变化时重新分组。 */
export class HomeActivityCards {
  readonly pools: ActCalendarEntry[] = [];
  readonly events: ActCalendarEntry[] = [];
  /** 手机将卡池放在活动前面，合并后的可见集合也是两种布局共用的计时范围。 */
  readonly phone: ActCalendarEntry[];
  readonly endDays: number[] = [];

  constructor(entries: ActCalendarEntry[], includeUnscheduled: boolean) {
    for (const entry of entries) {
      if (entry.type === ActCalendarType.CARD_POOL) {
        this.pools.push(entry);
      } else if (includeUnscheduled || (entry.startTime > 0 && entry.endTime > 0)) {
        // Windows UpdateDisplayedActivityCards 只过滤未排期活动，已排期的未来活动也要显示。
        this.events.push(entry);
      } else {
        continue;
      }
      if (entry.endTime > 0) { this.endDays.push(entry.endTime); }
    }
    this.phone = this.pools.concat(this.events);
  }
}

@Observed
export class HomeViewModel {
  /** 祈愿池摘要（有数据的池） */
  gachaPools: HomePoolSummary[] = [];
  gachaPages: GachaArchiveStatPage[] = [];
  private gachaLoadRevision: number = 0;
  gachaTotal: number = 0;
  gachaUid: string = '';
  gachaLoaded: boolean = false;

  /** 所有已存账号的追踪便笺，与完整便笺页使用同一份本地追踪列表。 */
  noteEntries: HomeNoteEntry[] = [];
  noteLoaded: boolean = false;
  noteRefreshing: boolean = false;
  noteCanRefresh: boolean = false;
  private noteLoadRevision: number = 0;
  private noteRefreshRevision: number = 0;
  private noteChangeVersion: number = 0;
  private noteChangeRead: Promise<void> | undefined = undefined;

  /** 签到 */
  signInfo: SignInInfo | undefined = undefined;
  signLoaded: boolean = false;

  /** 保留当前账号的完整响应，预告切换只重新分组。 */
  acts: ActCalendarEntry[] = [];
  activityCards: HomeActivityCards = new HomeActivityCards([], false);
  activityNames: string[] = [];
  activityRevision: number = 0;
  onActivitiesChanged: () => void = (): void => {};
  actsLoaded: boolean = false;
  activityLoadQueued: boolean = false;
  private activityEnabled: boolean = true;
  private includeUnscheduled: boolean = false;
  private activityRequest: number = 0;
  private namesSince: number = 0;
  private namesUntil: number = 0;

  /** 首页按官方分类展示各组的完整列表。 */
  announcementGroups: AnnouncementGroup[] = [];
  announcementsLoaded: boolean = false;
  private announcementRequest: number = 0;
  private announcementLanguage: string = 'zh-cn';

  /** 当前 UID（登录态的） */
  currentUid: string = '';

  /** 是否加载中（任一数据源） */
  loading: boolean = false;
  private loadGeneration: number = 0;
  private ownerUser: User | undefined = undefined;

  /** Session changes invalidate old reads. Reload only after the account transition settles. */
  watchSession(onCommitted: () => void): () => void {
    const users: UserService = UserService.getInstance();
    let watching: boolean = true;
    const unsubscribe: () => void = users.addSessionRevisionListener((): void => {
      if (!watching) { return; }
      this.invalidate();
      if (!users.isSessionTransitionPending()) { onCommitted(); }
    });
    return (): void => {
      watching = false;
      unsubscribe();
    };
  }

  private clearNotes(): void {
    this.noteLoadRevision++;
    this.noteRefreshRevision++;
    this.noteChangeVersion = 0;
    this.noteChangeRead = undefined;
    this.noteEntries = [];
    this.noteCanRefresh = false;
    this.noteLoaded = false;
    this.noteRefreshing = false;
  }

  invalidate(): void {
    this.loadGeneration++;
    this.gachaLoadRevision++;
    this.clearNotes();
  }

  /**
   * 页面可见/登录态变化时调用：聚合加载全部数据源。
   */
  async load(uid: string, language: string = this.announcementLanguage): Promise<boolean> {
    const users: UserService = UserService.getInstance();
    if (users.isSessionTransitionPending()) { return false; }
    const generation: number = ++this.loadGeneration;
    const owner: User | undefined = users.getCurrentUser();
    // 同一账号返回首页时保留已展示的数据；换账号或角色则立即清空。
    if (this.ownerUser !== owner || this.currentUid !== uid) {
      this.ownerUser = owner;
      this.currentUid = uid;
      this.gachaPools = [];
      this.gachaPages = [];
      this.gachaUid = '';
      this.gachaTotal = 0;
      this.clearNotes();
      this.signInfo = undefined;
      this.publishActivities([]);
      this.gachaLoaded = false;
      this.signLoaded = false;
      this.actsLoaded = false;
      this.announcementGroups = [];
      this.announcementsLoaded = false;
    }
    if (language !== this.announcementLanguage) {
      this.announcementLanguage = language;
      this.announcementGroups = [];
      this.announcementsLoaded = false;
    }
    this.loading = true;
    const tasks: Promise<void>[] = [
      this.loadGacha(uid, generation),
      this.loadNote(generation),
      this.loadSignIn(uid, generation),
      this.loadActs(uid, generation),
      this.loadAnnouncements(uid, generation),
    ];
    try {
      await Promise.all(tasks);
    } catch (e) {
      Logger.warn(TAG, `aggregate load fail: ${(e as Error).message}`);
    }
    if (generation !== this.loadGeneration) { return false; }
    this.loading = false;
    return true;
  }

  /** 刷新全部（下拉/手动） */
  async refresh(uid: string): Promise<void> {
    await this.load(uid);
  }

  /** 祈愿刷新后回主页：仅重读祈愿统计（轻量，不触发网络） */
  async reloadGacha(uid: string): Promise<void> {
    await this.loadGacha(uid, this.loadGeneration);
  }

  /** A stale swipe may outlive a reload, owner change or removal of the card. */
  async readGachaPage(header: GachaArchiveStatPage, wanted: () => boolean): Promise<GachaArchiveStatPage | undefined> {
    const revision: number = header.revision;
    const generation: number = this.loadGeneration;
    const id: number = header.archiveId;
    const uid: string = header.uid;
    const current = (): boolean => wanted() && this.gachaLoadRevision === revision && generation === this.loadGeneration;
    if (!current() || !this.gachaPages.some((page: GachaArchiveStatPage): boolean => page.revision === revision &&
      page.archiveId === id && page.uid === uid && !page.ready)) { return undefined; }
    try {
      const loaded: GachaArchiveStatPage = await GachaHomeStatService.buildPage(id, uid, revision, current);
      return current() ? loaded : undefined;
    } catch (_) {
      if (!current()) { return undefined; }
      const failed: GachaArchiveStatPage = new GachaArchiveStatPage();
      failed.uid = uid; failed.archiveId = id; failed.revision = revision; failed.failed = true;
      return failed;
    }
  }

  /** 祈愿统计：本地缓存直接算（不触发网络拉取，主页展示缓存） */
  private async loadGacha(uid: string, generation: number): Promise<void> {
    const revision: number = ++this.gachaLoadRevision;
    const current: () => boolean = (): boolean =>
      generation === this.loadGeneration && revision === this.gachaLoadRevision;
    try {
      const pages: GachaArchiveStatPage[] = await GachaHomeStatService.loadArchivePages(uid, current,
        (primary: GachaArchiveStatPage): void => {
          if (!current()) { return; }
          this.gachaUid = primary.uid;
          this.gachaPools = primary.pools;
          this.gachaTotal = primary.totalCount();
          this.gachaLoaded = true;
        }, revision);
      if (current()) { this.gachaPages = pages; }
    } catch (e) {
      if (!current()) { return; }
      this.gachaPages = [];
      Logger.warn(TAG, `loadGacha fail: ${(e as Error).message}`);
      this.gachaLoaded = true;
    }
  }

  /** 便笺刷新后重读本地缓存（服务层自动刷新/桌面卡片刷新触发，不重复拉网络） */
  async reloadNote(uid: string, version: number = 0): Promise<void> {
    if (uid !== this.currentUid) { return; }
    if (version <= 0) { await this.loadNote(this.loadGeneration); return; }
    // The storage listener and the button completion can arrive in either order.
    if (version <= this.noteChangeVersion) {
      const pending: Promise<void> | undefined = this.noteChangeRead;
      if (pending !== undefined) { return pending; }
      return;
    }
    this.noteChangeVersion = version;
    const read: Promise<void> = this.loadNote(this.loadGeneration);
    this.noteChangeRead = read;
    try { await read; }
    finally { if (this.noteChangeRead === read) { this.noteChangeRead = undefined; } }
  }

  /** 对齐 Windows：首页刷新全部追踪角色，账号归属和交互验证由服务统一控制。 */
  async refreshNotes(): Promise<string> {
    if (!this.noteCanRefresh || this.noteRefreshing || this.noteEntries.length === 0) { return ''; }
    const generation: number = this.loadGeneration;
    const users: UserService = UserService.getInstance();
    if (users.isSessionTransitionPending() || users.getCurrentUser() === undefined) { return ''; }
    const revision: number = users.sessionRevision();
    const refresh: number = ++this.noteRefreshRevision;
    this.noteRefreshing = true;
    try {
      const summary: DailyNoteRefreshSummary = await DailyNoteService.getInstance().refreshTrackedList();
      if (generation !== this.loadGeneration || users.sessionRevision() !== revision) { return ''; }
      if (summary.succeeded > 0) { await this.reloadNote(this.currentUid, summary.version); }
      if (generation !== this.loadGeneration || users.sessionRevision() !== revision) { return ''; }
      if (summary.firstError && this.noteEntries.some((entry: HomeNoteEntry): boolean => entry.note !== undefined)) { return ''; }
      if (summary.total === 0) { return summary.firstError; }
      const message: string = `已刷新 ${summary.succeeded}/${summary.total} 个 UID 的便笺`;
      return summary.firstError.length > 0 ? `${message}：${summary.firstError}` : message;
    } catch (e) {
      if (generation !== this.loadGeneration || users.sessionRevision() !== revision ||
        this.noteEntries.some((entry: HomeNoteEntry): boolean => entry.note !== undefined)) { return ''; }
      if (e instanceof Error) { throw e; }
      throw new Error('便笺刷新失败，请稍后重试');
    } finally {
      if (refresh === this.noteRefreshRevision) { this.noteRefreshing = false; }
    }
  }

  private async loadNote(generation: number): Promise<void> {
    const revision: number = ++this.noteLoadRevision;
    const users: UserService = UserService.getInstance();
    const owner: User | undefined = users.getCurrentUser();
    const interactive: boolean = owner !== undefined && !owner.isOversea && this.currentUid.length > 0 &&
      !users.isSessionTransitionPending();
    if (!interactive) { this.noteCanRefresh = false; this.noteEntries = []; }
    try {
      const tracked: DailyNoteTrackedEntry[] = interactive ? await DailyNoteService.getInstance().trackedEntries() :
        await DailyNoteCacheService.readSelected(this.currentUid, owner?.id ?? 0);
      if (generation !== this.loadGeneration || revision !== this.noteLoadRevision ||
        users.isSessionTransitionPending() || users.getCurrentUser() !== owner) { return; }
      const entries: HomeNoteEntry[] = [];
      for (const item of tracked) {
        const entry: HomeNoteEntry = new HomeNoteEntry();
        entry.userId = item.userId;
        entry.uid = item.uid;
        entry.note = item.record?.note;
        entry.resinThreshold = item.record?.resinNotifyThreshold ?? entry.resinThreshold;
        entry.homeCoinThreshold = item.record?.homeCoinNotifyThreshold ?? entry.homeCoinThreshold;
        entry.notifyFlags = item.record?.notifyFlags ?? entry.notifyFlags;
        entries.push(entry);
      }
      this.noteEntries = entries;
      this.noteCanRefresh = interactive;
      this.noteLoaded = true;
    } catch (e) {
      if (generation !== this.loadGeneration || revision !== this.noteLoadRevision) { return; }
      Logger.warn(TAG, `loadNote fail: ${(e as Error).message}`);
      this.noteLoaded = true;
    }
  }

  /** 签到：网络（luna） */
  private async loadSignIn(uid: string, generation: number): Promise<void> {
    try {
      if (uid.length > 0) {
        const info: SignInInfo = await SignInService.getInstance().fetchInfo(uid);
        if (generation !== this.loadGeneration) { return; }
        this.signInfo = info;
      } else {
        this.signInfo = undefined;
      }
      this.signLoaded = true;
    } catch (e) {
      if (generation !== this.loadGeneration) { return; }
      Logger.warn(TAG, `loadSignIn fail: ${(e as Error).message}`);
      this.signLoaded = true;
    }
  }

  /** 总开关关闭时立即撤下首页的活动数据，同时使在途请求失效。周历本地数据独立加载。 */
  configureActivities(enabled: boolean, includeUnscheduled: boolean): void {
    const changed: boolean = this.activityEnabled !== enabled;
    if (!changed && this.includeUnscheduled === includeUnscheduled) { return; }
    this.includeUnscheduled = includeUnscheduled;
    if (changed) {
      this.activityEnabled = enabled;
      this.activityRequest++;
      this.activityLoadQueued = enabled;
      this.actsLoaded = false;
      this.publishActivities([]);
    } else if (enabled) {
      this.publishActivities(this.acts);
    }
  }

  private publishActivities(entries: ActCalendarEntry[]): void {
    this.acts = entries;
    this.activityCards = new HomeActivityCards(entries, this.includeUnscheduled);
    this.activityNames = [];
    this.namesUntil = 0;
    this.activityRevision++;
    this.onActivitiesChanged();
  }

  /** 今日名单沿用原响应顺序。倒计时只改变时分秒时，复用名单，不重建周历子项。 */
  syncActivityNames(now: number): void {
    if (now >= this.namesSince && now < this.namesUntil) { return; }
    const names: string[] = [];
    let until: number = Number.MAX_SAFE_INTEGER;
    for (const entry of this.acts) {
      if (!(entry.startTime > 0 && entry.endTime >= entry.startTime)) { continue; }
      if (entry.startTime > now) {
        until = Math.min(until, entry.startTime);
      } else if (entry.endTime >= now) {
        names.push(entry.name);
        until = Math.min(until, entry.endTime + 1);
      }
    }
    this.namesSince = now;
    this.namesUntil = until;
    this.activityNames = names;
  }

  /** 设置页重新开启后，在首页可见时单独补拉。切页同时触发的整页加载优先，避免重复请求。 */
  async resumeActivities(visible: () => boolean): Promise<void> {
    const generation: number = this.loadGeneration;
    const request: number = this.activityRequest;
    await Promise.resolve();
    if (!this.activityLoadQueued || generation !== this.loadGeneration || request !== this.activityRequest ||
      !visible()) { return; }
    const users: UserService = UserService.getInstance();
    if (users.isSessionTransitionPending() || users.getCurrentUser() !== this.ownerUser) { return; }
    await this.loadActs(this.currentUid, generation);
  }

  /** 首页活动日历沿用原响应顺序，保留未公布时间的预告。 */
  private async loadActs(uid: string, generation: number): Promise<void> {
    if (!this.activityEnabled) { return; }
    this.activityLoadQueued = false;
    const request: number = ++this.activityRequest;
    const current: () => boolean = (): boolean => this.activityEnabled &&
      generation === this.loadGeneration && request === this.activityRequest;
    try {
      if (uid.length > 0 && this.ownerUser !== undefined && !this.ownerUser.isOversea) {
        const all: ActCalendarEntry[] = await CalendarService.getInstance().fetchCalendar(uid, current, CalendarEntryOrder.Home);
        if (!current()) { return; }
        this.publishActivities(all);
      }
      this.actsLoaded = true;
    } catch (e) {
      if (!current()) { return; }
      Logger.warn(TAG, `loadActs fail: ${(e as Error).message}`);
      this.actsLoaded = true;
    }
  }

  /** A display-language change does not require another sign-in, calendar or account request. */
  async reloadAnnouncements(language: string): Promise<void> {
    if (language === this.announcementLanguage) { return; }
    this.announcementLanguage = language;
    this.announcementGroups = [];
    this.announcementsLoaded = false;
    await this.loadAnnouncements(this.currentUid, this.loadGeneration);
  }

  /** Windows 首页公告页签按响应第 2、第 1、第 3 组排列。 */
  private async loadAnnouncements(uid: string, generation: number): Promise<void> {
    const request: number = ++this.announcementRequest;
    try {
      const context: AnnouncementContext = AnnouncementContext.forUid(uid);
      const groups: AnnouncementGroup[] = await AnnouncementService.getInstance()
        .fetchGroups(context.region, context.level, this.announcementLanguage);
      if (generation !== this.loadGeneration || request !== this.announcementRequest) { return; }
      this.announcementGroups = groups.length > 1 ? [groups[1], groups[0]].concat(groups.slice(2)) : groups;
      this.announcementsLoaded = true;
    } catch (e) {
      Logger.warn(TAG, `loadAnnouncements fail: ${(e as Error).message}`);
      if (generation !== this.loadGeneration || request !== this.announcementRequest) { return; }
      this.announcementsLoaded = true;
    }
  }
}
