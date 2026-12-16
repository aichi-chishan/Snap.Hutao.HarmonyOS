/**
 * DailyNoteService.ets
 * 便笺拉取（DS Gen2/X4 + Cookie + 1034 重试）；缓存刷新时间；阈值判定与本地通知；自动刷新定时器。
 * 注：AppStorage 为 ArkUI 全局对象，无需 import。
 */
import { formProvider, formBindingData, formInfo } from '@kit.FormKit';
import { User } from '../model/User';
import { UserRepo } from '../data/repo/UserRepo';
import { UserGameRole } from '../model/UserGameRole';
import { BackgroundTaskRepo } from '../data/repo/BackgroundTaskRepo';
import { AppContextProvider } from '../common/AppContext';
import { HoyolabEndpoints } from '../common/HoyolabEndpoints';
import { ServerTime } from '../common/ServerTime';
import { DateUtil } from '../common/DateUtil';
import { DailyNoteReminderPlan } from '../model/DailyNoteReminderPlan';
import { DailyNoteReminderService } from './DailyNoteReminderService';
import { UserService } from './UserService';
import { HoyolabClient } from '../data/network/HoyolabClient';
import { ApiResponse } from '../model/ApiResponse';
import { DailyNoteWebhookClient } from '../data/network/DailyNoteWebhookClient';
import { DailyNoteRepo, DailyNoteRecord, DailyNoteTrackedEntry } from '../data/repo/DailyNoteRepo';
import { NotificationHelper } from '../data/local/NotificationHelper';
import { FormSnapshot, FormSnapshotEntry } from '../data/local/FormSnapshot';
import { DailyNote, DailyNoteCardFields, NotifyFlags } from '../model/DailyNote';
import { RiskVerifier } from '../data/network/RiskVerifier';
import { RegionUtil, RetCodes } from '../common/Constants';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { Logger } from '../common/Logger';
import { DailyCardBackgroundService } from './DailyCardBackgroundService';
import { DailyCardOptions, DailyCardOptionsService } from './DailyCardOptionsService';
import { BackgroundTaskGuard, BackgroundTaskKind, BackgroundTaskPolicy, BackgroundTaskResult } from '../model/BackgroundTask';

export { DailyNoteTrackedEntry } from '../data/repo/DailyNoteRepo';
export { NotifyFlags } from '../model/DailyNote';

const TAG: string = 'DailyNoteService';

/** 通知类别基值。实际通知槽还区分所属账号、UID 与提醒来源。 */
export class NotifyIds {
  static readonly RESIN: number = 10001;
  static readonly EXPEDITION: number = 10002;
  static readonly DAILY_TASK: number = 10003;
  static readonly TRANSFORMER: number = 10004;
  static readonly HOME_COIN: number = 10005;
}

/** 单条刷新或一批追踪角色完成后，首页和便笺页按版本各重读一次。 */
export const KEY_NOTE_VERSION: string = 'dailyNoteVersion';
/** AppStorage 键：最近一次自动刷新失败原因（供页面提示；成功刷新后清空） */
export const KEY_NOTE_ERROR: string = 'dailyNoteLastError';

export class DailyNoteRefreshSummary {
  total: number = 0;
  succeeded: number = 0;
  firstError: string = '';
  version: number = 0;
}

/** Only exact local writes are kept until publication. Never retain a role's network response. */
class TrackedCardWrite {
  readonly userId: number;
  readonly uid: string;
  readonly epoch: number;
  readonly time: number;
  constructor(userId: number, uid: string, epoch: number, time: number) {
    this.userId = userId;
    this.uid = uid;
    this.epoch = epoch;
    this.time = time;
  }
}

/** Never use the last role's guard to decide whether other successful roles can update their cards. */
export class DailyNoteUpdateBatch implements BackgroundTaskGuard {
  private readonly revision: number = UserService.getInstance().sessionRevision();
  private readonly writes: TrackedCardWrite[] = [];
  private readonly task?: BackgroundTaskGuard;
  private readonly active?: () => boolean;

  constructor(task?: BackgroundTaskGuard, active?: () => boolean) {
    this.task = task;
    this.active = active;
  }

  async isActive(): Promise<boolean> {
    if (this.task !== undefined && !await this.task.isActive()) { return false; }
    const users: UserService = UserService.getInstance();
    return this.active?.() !== false && this.revision === users.sessionRevision() &&
      !users.isSessionTransitionPending() && PreferencesStore.getBackupJournal().length === 0;
  }

  saved(userId: number, uid: string, epoch: number, time: number): void {
    this.writes.push(new TrackedCardWrite(userId, uid, epoch, time));
  }

  /** An explicitly refreshed default role may be untracked. A batch must not restore a removed snapshot. */
  prepareCards(): boolean {
    const tracked: Map<number, Set<string>> = new Map<number, Set<string>>();
    for (const row of this.writes) {
      let roles: Set<string> | undefined = tracked.get(row.userId);
      if (roles === undefined) {
        roles = new Set<string>(PreferencesStore.getTrackedUids(row.userId));
        tracked.set(row.userId, roles);
      }
      if (!roles.has(row.uid)) {
        FormSnapshot.remove(row.userId, row.uid, row.epoch, row.time);
      }
    }
    return this.writes.length > 0;
  }
}

class TrackedNoteOwnerGuard implements BackgroundTaskGuard {
  private user: User;
  private uid: string;
  private region: string;
  private active?: () => boolean;
  constructor(user: User, uid: string, active?: () => boolean) {
    this.user = user; this.uid = uid; this.region = RegionUtil.regionOfUid(uid); this.active = active;
  }

  async isActive(): Promise<boolean> {
    if (this.active?.() === false || PreferencesStore.getBackupJournal().length > 0) { return false; }
    const saved: User | undefined = await UserRepo.getUserById(this.user.id);
    return this.active?.() !== false && saved !== undefined &&
      BackgroundTaskPolicy.identity(saved) === BackgroundTaskPolicy.identity(this.user) &&
      BackgroundTaskPolicy.owns(saved, this.uid, this.region) && PreferencesStore.getBackupJournal().length === 0 &&
      PreferencesStore.getTrackedUids(saved.id).includes(this.uid);
  }
}

class ForegroundNotePresentationGuard implements BackgroundTaskGuard {
  private user: User;
  private uid: string;
  private revision: number;
  private owner?: BackgroundTaskGuard;
  constructor(user: User, uid: string, revision: number, owner?: BackgroundTaskGuard) {
    this.user = user; this.uid = uid; this.revision = revision; this.owner = owner;
  }
  async isActive(): Promise<boolean> {
    if (this.owner !== undefined && !await this.owner.isActive()) { return false; }
    return UserService.getInstance().sessionRevision() === this.revision &&
      !UserService.getInstance().isSessionTransitionPending() && UserService.getInstance().getCurrentUser() === this.user &&
      PreferencesStore.getCurrentUid() === this.uid && PreferencesStore.getBackupJournal().length === 0 &&
      BackgroundTaskPolicy.owns(this.user, this.uid, RegionUtil.regionOfUid(this.uid));
  }
}

class DailyNoteCardTarget {
  readonly formId: string;
  readonly dimension: number;

  constructor(formId: string, dimension: number) {
    this.formId = formId;
    this.dimension = dimension;
  }
}

class CardDelivery {
  users: number = 0;
  revision: number = 0;
  latest: Record<string, string> = {};
}

export class DailyNoteService {
  private static instance: DailyNoteService = new DailyNoteService();
  private publication: number = 0;
  private readonly deliveries: Map<string, CardDelivery> = new Map<string, CardDelivery>();
  private timer: number = -1;
  private timerRunning: boolean = false;
  /** 当前定时器间隔（分钟）：同间隔重复 start 不重启计时 */
  private intervalMin: number = 0;
  /** 手动/自动/卡片刷新共用的结算信号；失败也会结算，便于回前台等待旧请求退出。 */
  private refreshInFlight: Promise<void> | undefined = undefined;
  private foreground: boolean = false;
  private autoRevision: number = 0;
  private bootstrapRevision: number = -1;
  private autoRunRevision: number = -1;
  private autoRun: Promise<void> | undefined = undefined;

  static getInstance(): DailyNoteService {
    return DailyNoteService.instance;
  }

  static readonly WEBHOOK_KEY: string = 'dailynote.webhook_url';

  static webhookUrl(): string {
    return PreferencesStore.getString(DailyNoteService.WEBHOOK_KEY, '');
  }

  static setWebhookUrl(value: string): void {
    const target: string = value.trim();
    if (target.length > 0 && !/^https?:\/\/[^\s@/]+(?:[/?#][^\s]*)?$/.test(target)) {
      throw new Error('请输入有效的 HTTP 或 HTTPS 地址');
    }
    PreferencesStore.setString(DailyNoteService.WEBHOOK_KEY, target);
  }

  /** User-requested refresh. Interactive verification and its single retry stay in this service. */
  async refresh(uid: string): Promise<DailyNote> {
    if (this.refreshInFlight !== undefined) {
      throw new Error('正在刷新中，请稍候');
    }
    // Capture the foreground owner before runRefresh yields. The callback must never use a newly selected account.
    const user: User | undefined = UserService.getInstance().getCurrentUser();
    if (user === undefined || !BackgroundTaskPolicy.owns(user, uid, RegionUtil.regionOfUid(uid))) {
      throw new Error('请先选择已绑定的国服角色');
    }
    const owner: ForegroundNotePresentationGuard = new ForegroundNotePresentationGuard(user, uid,
      UserService.getInstance().sessionRevision());
    return this.runRefresh<DailyNote>(async (): Promise<DailyNote> => {
      if (!await owner.isActive()) { throw new Error('当前角色已切换'); }
      return this.doRefresh(uid, true, user, owner);
    });
  }

  private async runRefresh<T>(work: () => Promise<T>): Promise<T> {
    const operation: Promise<T> = Promise.resolve().then<T>(work);
    const settled: Promise<void> = operation.then<void, void>((): void => {}, (): void => {});
    this.refreshInFlight = settled;
    try {
      return await operation;
    } finally {
      if (this.refreshInFlight === settled) { this.refreshInFlight = undefined; }
    }
  }

  /** Refresh an explicit owner from saved credentials. Scheduled tracked refresh can run its configured side effects. */
  async refreshBackground(user: User, uid: string, region: string, guard: BackgroundTaskGuard,
    trackedEffects: boolean = false, batch?: DailyNoteUpdateBatch): Promise<BackgroundTaskResult> {
    if (!BackgroundTaskPolicy.owns(user, uid, region) || user.cookieToken.length === 0 || user.gameRecordCookie().length === 0) {
      return BackgroundTaskResult.of('login_required', '请在应用内补齐登录凭据后重新排队');
    }
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    const extra: Record<string, string> = {};
    const response: ApiResponse = await HoyolabClient.fetchDailyNote(uid, region, user.gameRecordCookie(), extra);
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    const blocked: BackgroundTaskResult | undefined = BackgroundTaskPolicy.resultForResponse(response);
    if (blocked !== undefined) { return blocked; }
    if (response.data === undefined) { return BackgroundTaskResult.of('retry', '便笺响应为空，等待下次调度'); }
    const note: DailyNote = DailyNote.fromJson(response.data);
    note.refreshTime = Date.now();
    const prev: DailyNoteRecord | undefined = trackedEffects ? await DailyNoteRepo.get(user.id, uid) : undefined;
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    await DailyNoteRepo.upsert(user.id, uid, note, (): Promise<boolean> => guard.isActive());
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    if (!batch) { DailyNoteService.bumpVersion(); }
    // 多账号卡片：选中账号条目恒更新（兼容旧单卡契约）；其余条目限已追踪（发布期逐条校验归属后渲染）
    const isTrackedEntry: boolean = PreferencesStore.getTrackedUids(user.id).includes(uid);
    const isSelectedEntry: boolean = await UserRepo.getSelectedUserId() === user.id &&
      (await UserRepo.getDefaultRole(user.id))?.gameUid === uid;
    if (isTrackedEntry || isSelectedEntry) {
      await this.updateCardSnapshot(note, user.id, uid, guard, true, batch);
    }
    if (trackedEffects) {
      await this.evalAndNotify(user.id, uid, note, prev, guard);
      await this.syncReminders(user.id, uid, guard);
      await this.forwardWebhook(uid, note, guard);
    }
    return BackgroundTaskResult.of('success', '后台便笺已刷新', BackgroundTaskPolicy.day(region));
  }

  /** Local tracking records across saved accounts, including roles with no cached snapshot yet. */
  async trackedEntries(): Promise<DailyNoteTrackedEntry[]> {
    const tracked: Map<number, Set<string>> = new Map<number, Set<string>>();
    return DailyNoteRepo.listTracked((owner: number, uid: string, region: string): boolean => {
      if (owner <= 0 || !RegionUtil.isCnUid(uid) || RegionUtil.regionOfUid(uid) !== region) { return false; }
      let uids: Set<string> | undefined = tracked.get(owner);
      if (uids === undefined) {
        uids = new Set<string>(PreferencesStore.getTrackedUids(owner));
        tracked.set(owner, uids);
      }
      return uids.has(uid);
    });
  }

  async refreshTrackedEntry(userId: number, uid: string): Promise<DailyNote> {
    if (this.refreshInFlight !== undefined) { throw new Error('正在刷新中，请稍候'); }
    return this.runRefresh<DailyNote>(async (): Promise<DailyNote> => {
      const user: User | undefined = await UserRepo.getUserById(userId);
      if (user === undefined) { throw new Error('该账号已移除'); }
      return await this.refreshOwnedEntry(user, uid, true);
    });
  }

  /** 手动强刷全部追踪；自动调用传入过期时间与本批有效性检查。 */
  async refreshTrackedList(interactive: boolean = true, staleAfterMs: number = 0,
    active?: () => boolean): Promise<DailyNoteRefreshSummary> {
    const summary: DailyNoteRefreshSummary = new DailyNoteRefreshSummary();
    if (this.refreshInFlight !== undefined) { summary.firstError = '正在刷新中，请稍候'; return summary; }
    const batch: DailyNoteUpdateBatch = new DailyNoteUpdateBatch(undefined, active);
    return this.runRefresh<DailyNoteRefreshSummary>(async (): Promise<DailyNoteRefreshSummary> => {
      const users: User[] = await UserRepo.getAllUsers();
      for (const user of users) {
        for (const role of BackgroundTaskPolicy.mainlandRoles(user)) {
          if (active?.() === false) { return summary; }
          const uid: string = role.gameUid;
          if (!PreferencesStore.getTrackedUids(user.id).includes(uid)) { continue; }
          try {
            if (staleAfterMs > 0) {
              const cached: DailyNoteRecord | undefined = await DailyNoteRepo.get(user.id, uid);
              if (active?.() === false) { return summary; }
              if (cached !== undefined && cached.note.refreshTime > 0 &&
                Date.now() - cached.note.refreshTime < staleAfterMs) { continue; }
            }
            summary.total++;
            await this.refreshOwnedEntry(user, uid, interactive, active, batch);
            summary.succeeded++;
          } catch (e) {
            if (active?.() === false) { return summary; }
            if (summary.firstError.length === 0) { summary.firstError = (e as Error).message; }
          }
        }
      }
      if (summary.succeeded > 0) {
        summary.version = await this.publishTrackedBatch(batch, true);
      }
      return summary;
    });
  }

  async publishTrackedBatch(batch: DailyNoteUpdateBatch, clearError: boolean = false): Promise<number> {
    let version: number = 0;
    try {
      if (!await batch.isActive()) { return 0; }
      version = DailyNoteService.bumpVersion();
      if (clearError) { DailyNoteService.clearError(); }
      if (batch.prepareCards()) { await this.pushAllCards(batch); }
    } catch (_) {
      Logger.warn(TAG, 'tracked card update unavailable');
    }
    return version;
  }

  private async refreshOwnedEntry(user: User, uid: string, allowInteractive: boolean,
    active?: () => boolean, batch?: DailyNoteUpdateBatch): Promise<DailyNote> {
    const guard: TrackedNoteOwnerGuard = new TrackedNoteOwnerGuard(user, uid, active);
    await this.assertTrackedActive(guard);
    const selected: User | undefined = UserService.getInstance().getCurrentUser();
    if (selected !== undefined && selected.id === user.id &&
      BackgroundTaskPolicy.identity(selected) === BackgroundTaskPolicy.identity(user) && PreferencesStore.getCurrentUid() === uid) {
      return this.doRefresh(uid, allowInteractive, selected, guard, batch);
    }
    return this.doRefresh(uid, false, user, guard, batch);
  }

  private async assertTrackedActive(guard?: BackgroundTaskGuard): Promise<void> {
    if (guard !== undefined && !await guard.isActive()) { throw new Error('该角色已停止追踪或账号已变化'); }
  }

  /** 实际刷新流程：网络拉取 → 落库 → 广播版本戳 → 卡片快照 → 阈值通知 */
  private async doRefresh(uid: string, interactive: boolean, user: User,
    guard: BackgroundTaskGuard, batch?: DailyNoteUpdateBatch): Promise<DailyNote> {
    const revision: number = UserService.getInstance().sessionRevision();
    if (!user.hasCookie()) {
      throw new Error('请先登录');
    }
    const presentation: ForegroundNotePresentationGuard = new ForegroundNotePresentationGuard(user, uid, revision, guard);
    // 若缺 cookie_token/ltoken（旧账号），先用 SToken 补齐再拉取
    if (user.cookieToken.length === 0 || user.ltoken.length === 0) {
      if (!interactive) { throw new Error('请打开应用补齐登录凭据'); }
      await UserService.getInstance().completeTokenChainPublic(user);
    }
    const region: string = RegionUtil.regionOfUid(uid);
    const cookie: string = user.gameRecordCookie();
    if (cookie.length === 0) {
      throw new Error('账号缺少 cookie_token，请重新登录');
    }

    // 降低风控概率：请求前随机 600~1200ms 抖动
    await DailyNoteService.delay(600 + Math.floor(Math.random() * 600));
    await this.assertTrackedActive(guard);

    const extra: Record<string, string> = {};
    // 拉取
    let resp: ApiResponse = await HoyolabClient.fetchDailyNote(uid, region, cookie, extra);
    if (resp.isRiskControl()) {
      if (!interactive || HoyolabEndpoints.isOverseaRegion(region) || !await presentation.isActive()) {
        throw new Error('请打开应用完成人机验证');
      }
      // 1034：自动弹统一验证窗，成功后带 challenge 服务内重放一次
      const replayChallenge: string = await RiskVerifier.tryResolveRisk(resp, cookie, HoyolabEndpoints.gameRecordUrl('dailyNote', region));
      if (replayChallenge.length === 0) {
        throw new Error('人机验证未完成或被取消，请稍后再试');
      }
      await this.assertTrackedActive(guard);
      extra['x-rpc-challenge'] = replayChallenge;
      if (!await presentation.isActive()) { throw new Error('当前角色已切换'); }
      resp = await HoyolabClient.fetchDailyNote(uid, region, cookie, extra);
    }
    // Cookie 鉴权失效（-100/10001）：强制换新凭证后重试一次（对齐 Windows CookieToken 刷新）
    if (!resp.success && UserService.isCookieAuthError(resp)) {
      if (!interactive || !await presentation.isActive()) { throw new Error('请打开应用重新登录'); }
      resp = await UserService.retryWithRefreshedCookie(user, async (): Promise<ApiResponse> => {
        await this.assertTrackedActive(guard);
        const retryExtra: Record<string, string> = {};
        for (const k of Object.keys(extra)) {
          retryExtra[k] = extra[k];
        }
        return HoyolabClient.fetchDailyNote(uid, region, user.gameRecordCookie(), retryExtra);
      });
    }
    if (!resp.success || resp.data === undefined) {
      if (resp.retcode === RetCodes.RISK_CONTROL) {
        throw new Error('被风控拦截，请稍后再试');
      }
      throw new Error(resp.userFriendlyMessage());
    }

    const note: DailyNote = DailyNote.fromJson(resp.data);
    note.refreshTime = Date.now();
    const prev: DailyNoteRecord | undefined = await DailyNoteRepo.get(user.id, uid);
    await this.assertTrackedActive(guard);
    await DailyNoteRepo.upsert(user.id, uid, note, (): Promise<boolean> => guard.isActive());
    await this.assertTrackedActive(guard);

    if (!batch) {
      DailyNoteService.bumpVersion();
      DailyNoteService.clearError();
    }

    // Foreground work follows its presenting session. A tracked background role follows its own binding.
    await this.updateCardSnapshot(note, user.id, uid, guard, false, batch);

    await this.evalAndNotify(user.id, uid, note, prev, guard);
    await this.assertTrackedActive(guard);
    await this.syncReminders(user.id, uid, guard);
    await this.forwardWebhook(uid, note, guard);
    Logger.info(TAG, 'daily note refreshed');
    return note;
  }

  private async syncReminders(userId: number, uid: string, guard: BackgroundTaskGuard): Promise<void> {
    try {
      await DailyNoteReminderService.sync(userId, uid, guard);
    } catch (e) {
      if (await guard.isActive()) {
        AppStorage.setOrCreate<string>(DailyNoteReminderService.ERROR_KEY, (e as Error).message);
        Logger.warn(TAG, 'agent reminder update failed');
      }
    }
  }

  private async forwardWebhook(uid: string, note: DailyNote, guard?: BackgroundTaskGuard): Promise<void> {
    const webhook: string = DailyNoteService.webhookUrl();
    if (webhook.length === 0 || note.rawJson.length === 0 || (guard !== undefined && !await guard.isActive())) { return; }
    try { await DailyNoteWebhookClient.send(webhook, uid, note.rawJson); }
    catch (e) { Logger.warn(TAG, 'webhook delivery failed'); }
  }

  /** 刷新成功后更新桌面卡片快照并主动推送 formProvider */
  private async updateCardSnapshot(note: DailyNote, userId: number, uid: string,
    guard: BackgroundTaskGuard, strict: boolean = false, batch?: DailyNoteUpdateBatch): Promise<void> {
    try {
      const fields: DailyNoteCardFields = note.cardFields();
      await BackgroundTaskRepo.init(AppContextProvider.getAppContext());
      const epoch: number = (await BackgroundTaskRepo.get(BackgroundTaskKind.DAILY_NOTE)).epoch;
      if (!await guard.isActive()) { return; }
      FormSnapshot.save(fields.resin, fields.maxResin, fields.expeditionText, fields.dailyText, fields.homeCoinText,
        note.refreshTime, fields.resinRecoveryText, userId, uid, epoch, '', PreferencesStore.getCurrentUserId(),
        PreferencesStore.getCurrentUid(), fields);
      if (!await guard.isActive()) {
        FormSnapshot.remove(userId, uid, epoch, note.refreshTime);
        return;
      }
      if (batch) { batch.saved(userId, uid, epoch, note.refreshTime); }
      else { await this.pushAllCards(guard); }
    } catch (e) {
      if (strict) { throw new Error('卡片缓存更新未完成'); }
      Logger.warn(TAG, 'card snapshot update failed');
    }
  }

  /** Local/session-transition hook: failure to clear durable snapshot is not swallowed. */
  async clearCardSnapshot(): Promise<void> {
    FormSnapshot.clear();
    await this.pushAllCards(undefined, true);
  }

  async removeCardEntry(userId: number, uid: string): Promise<boolean> {
    if (PreferencesStore.getTrackedUids(userId).includes(uid)) { return false; }
    try {
      FormSnapshot.remove(userId, uid);
      await this.pushAllCards(undefined, true);
      return true;
    } catch (_) { return false; }
  }

  /** Game role metadata can fall back to an identifier. Do not forward one to the launcher. */
  private static cardNickname(raw: string): string {
    if (typeof raw !== 'string') { return ''; }
    const name: string = raw.trim();
    if (!name || /[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/.test(name)) { return ''; }
    const compact: string = name.replace(/[\s\u200b-\u200f\u2060#＃:：=._()（）–—-]/g, '');
    if (!compact || /^(?:uid|id|gameuid|账号|帐号|角色编号)?[0-9０-９]+$/i.test(compact) ||
      /[0-9０-９]{9,}/.test(compact)) { return ''; }
    return name;
  }

  /**
   * 组装桌面卡片推送数据（多账号）：逐条校验归属后输出——
   * 顶层主字段 = 当前账号条目（旧键契约不变）；其余条目以 entry{N}_ 前缀平铺键输出（N=1..5，2*4 宽卡多行渲染）。
   * 主条目必须匹配选中账号及默认角色。其他槽位只接受所属账号已追踪的国服角色。
   */
  async cardDataForCurrentOwner(): Promise<Record<string, string>> {
    const data: Record<string, string> = FormSnapshot.empty();
    try {
      if (UserService.getInstance().isSessionTransitionPending() || PreferencesStore.getBackupJournal().length > 0) { return data; }
      const entries: FormSnapshotEntry[] = FormSnapshot.entries();
      if (entries.length === 0) { return data; }
      const epoch: number = (await BackgroundTaskRepo.get(BackgroundTaskKind.DAILY_NOTE)).epoch;
      const selectedUserId: number = await UserRepo.getSelectedUserId();
      const selectedUid: string = PreferencesStore.getCurrentUid();
      if (selectedUserId <= 0 || !RegionUtil.isCnUid(selectedUid)) { return data; }
      const users: number[] = entries.filter((entry: FormSnapshotEntry): boolean => entry.epoch === epoch)
        .map((entry: FormSnapshotEntry): number => entry.userId);
      if (users.length === 0) { return data; }
      users.push(selectedUserId);
      const roles: UserGameRole[] = await UserRepo.getCardRoles(users);
      if (!roles.some((role: UserGameRole): boolean => role.userId === selectedUserId && role.gameUid === selectedUid &&
        role.isDefault && role.region === RegionUtil.regionOfUid(selectedUid))) { return data; }
      const picture: string = await DailyCardBackgroundService.current();
      if (await UserRepo.getSelectedUserId() !== selectedUserId ||
        (await BackgroundTaskRepo.get(BackgroundTaskKind.DAILY_NOTE)).epoch !== epoch ||
        UserService.getInstance().isSessionTransitionPending() || PreferencesStore.getBackupJournal().length > 0 ||
        PreferencesStore.getCurrentUserId() !== selectedUserId || PreferencesStore.getCurrentUid() !== selectedUid) { return data; }

      // No awaits from the final ownership check through projection. Do not promote a different account into slot 0.
      const tracked: Map<number, string[]> = new Map<number, string[]>();
      let slot: number = 1;
      let primary: boolean = false;
      const now: number = Date.now();
      for (const entry of FormSnapshot.entries()) {
        if (entry.epoch !== epoch || !RegionUtil.isCnUid(entry.uid)) { continue; }
        const role: UserGameRole | undefined = roles.find((r: UserGameRole): boolean =>
          r.userId === entry.userId && r.gameUid === entry.uid && r.region === RegionUtil.regionOfUid(entry.uid));
        if (role === undefined) { continue; }
        const current: boolean = entry.userId === selectedUserId && entry.uid === selectedUid && role.isDefault;
        if (!current) {
          if (slot >= FormSnapshot.MAX_ENTRIES) { continue; }
          if (!tracked.has(entry.userId)) { tracked.set(entry.userId, PreferencesStore.getTrackedUids(entry.userId)); }
          if (!tracked.get(entry.userId)?.includes(entry.uid)) { continue; }
        }
        const record: Record<string, string> = entry.toRecord(now);
        record['nickname'] = DailyNoteService.cardNickname(role.nickname);
        for (const key of Object.keys(record)) {
          if (key === 'nameCardPic' || key === 'tipText') { continue; }
          data[current ? key : `entry${slot}_${key}`] = record[key];
        }
        if (current) { primary = true; } else { slot++; }
      }
      if (primary || slot > 1) {
        data['nicknameSource'] = 'role';
        data['entryCount'] = String(slot);
        data['nameCardPic'] = picture;
      }
      return data;
    } catch (_) { return FormSnapshot.empty(); }
  }

  /** A launcher can recreate the extension without passing its saved dimension. Only verified wide forms get other roles. */
  async publishCard(formId: string, tip: string = '', guard?: BackgroundTaskGuard, formDimension: number = 0,
    live?: () => boolean): Promise<void> {
    if (!formId || formId.length > 256 || (live !== undefined && !live())) { return; }
    let dimension: number = formDimension;
    if (dimension !== 2 && dimension !== 3) {
      try {
        const forms: formInfo.RunningFormInfo[] = await formProvider.getPublishedRunningFormInfos();
        const match: formInfo.RunningFormInfo | undefined = forms.find((form: formInfo.RunningFormInfo): boolean =>
          form.formId === formId);
        if (match && !this.isNoteCard(match)) { return; }
        dimension = match?.dimension === 3 ? 3 : 2;
      } catch (_) { dimension = 2; }
    }
    await this.publishBatch([new DailyNoteCardTarget(formId, dimension)], tip, guard, live);
  }

  private async cardProjection(tip: string): Promise<Record<string, string>> {
    const data: Record<string, string> = await this.cardDataForCurrentOwner();
    const options: DailyCardOptions = DailyCardOptionsService.current();
    data['tipText'] = tip;
    data['artVisibility'] = String(options.artVisibility);
    data['blurRadius'] = String(options.blurRadius);
    data['artScale'] = String(options.artScale);
    data['primaryDetail'] = options.primary;
    data['secondaryDetail'] = options.secondary;
    data['showNickname'] = options.showNickname ? '1' : '0';
    data['showExtras'] = options.showExtras ? '1' : '0';
    if (!options.showNickname || data['nicknameSource'] !== 'role') {
      data['nicknameSource'] = '';
      data['nickname'] = '';
      for (let n: number = 1; n < FormSnapshot.MAX_ENTRIES; n++) { data[`entry${n}_nickname`] = ''; }
    }
    return data;
  }

  private formPayload(data: Record<string, string>, dimension: number): Record<string, string> {
    const payload: Record<string, string> = {};
    const extras: boolean = dimension === 3 && data['showExtras'] === '1';
    for (const key of Object.keys(data)) {
      // The host can merge updates. Erase previously visible slots rather than just hiding their UI.
      payload[key] = !extras && key.startsWith('entry') && key !== 'entryCount' ? '' : data[key];
    }
    if (!extras) { payload['entryCount'] = data['entryCount'] === '0' ? '0' : '1'; }
    payload['formDimension'] = dimension === 3 ? '3' : '2';
    payload['extraPage'] = '0';
    return payload;
  }

  private async updateTargets(targets: DailyNoteCardTarget[], data: Record<string, string>, revision: number): Promise<boolean> {
    const writes: Promise<boolean>[] = targets.map(async (target: DailyNoteCardTarget): Promise<boolean> => {
      const state: CardDelivery | undefined = this.deliveries.get(target.formId);
      if (state === undefined || revision < state.revision) { return true; }
      state.revision = revision;
      state.latest = this.formPayload(data, target.dimension);
      // A slow OS write (including the correction below) can finish after a later clear, resize or privacy change.
      // Repair with the newest redacted payload for this ID. Other instances never wait for this one.
      let sent: Record<string, string>;
      do {
        sent = state.latest;
        try {
          await formProvider.updateForm(target.formId, formBindingData.createFormBindingData(sent));
        } catch (_) {
          if (sent === state.latest) { return false; }
        }
      } while (sent !== state.latest);
      return true;
    });
    return (await Promise.all(writes)).every((ok: boolean): boolean => ok);
  }

  /** Keep the last packet only while overlapping publications for a form are settling. */
  private async publishBatch(targets: DailyNoteCardTarget[], tip: string, guard?: BackgroundTaskGuard,
    live?: () => boolean): Promise<void> {
    if (targets.length === 0 || (live !== undefined && !live())) { return; }
    const revision: number = ++this.publication;
    for (const target of targets) {
      let state: CardDelivery | undefined = this.deliveries.get(target.formId);
      if (state === undefined) {
        state = new CardDelivery();
        this.deliveries.set(target.formId, state);
      }
      state.users++;
    }
    try {
      if (guard !== undefined && !await guard.isActive()) { return; }
      const data: Record<string, string> = await this.cardProjection(tip);
      if (guard !== undefined && !await guard.isActive()) { return; }
      if (live !== undefined && !live()) { return; }
      let ok: boolean = await this.updateTargets(targets, data, revision);
      if (live !== undefined && !live()) { return; }
      const latest: Record<string, string> = await this.cardProjection(tip);
      if (guard !== undefined && !await guard.isActive()) { latest['tipText'] = ''; }
      if (live !== undefined && !live()) { return; }
      if (JSON.stringify(latest) !== JSON.stringify(data)) {
        latest['tipText'] = '';
        ok = await this.updateTargets(targets, latest, revision) && ok;
      }
      if (!ok) { throw new Error('部分桌面卡片未更新'); }
    } finally {
      for (const target of targets) {
        const state: CardDelivery | undefined = this.deliveries.get(target.formId);
        if (state !== undefined && --state.users === 0) { this.deliveries.delete(target.formId); }
      }
    }
  }

  /** Display preferences never fetch an account. The next launcher update retries an incomplete publication. */
  async setCardOptions(options: DailyCardOptions): Promise<boolean> {
    await DailyCardOptionsService.save(options);
    try {
      await this.pushAllCards(undefined, true);
      return true;
    } catch (_) { return false; }
  }

  /** 背景独立于便笺快照，设置后只重发本地数据，不刷新账号或触发网络。 */
  async setCardBackground(picture: string): Promise<boolean> {
    await DailyCardBackgroundService.save(picture);
    try {
      await this.pushAllCards(undefined, true);
      return true;
    } catch (_) { return false; }
  }

  private isNoteCard(form: formInfo.RunningFormInfo): boolean {
    return form.abilityName === 'DailyNoteFormExtensionAbility' && form.formName === 'DailyNoteCard';
  }

  private async pushAllCards(guard?: BackgroundTaskGuard, strict: boolean = false): Promise<void> {
    try {
      const forms: Array<formInfo.RunningFormInfo> = await formProvider.getPublishedRunningFormInfos();
      const targets: DailyNoteCardTarget[] = [];
      for (const form of forms) {
        if (this.isNoteCard(form) && form.formId.length > 0 && form.formId.length <= 256) {
          targets.push(new DailyNoteCardTarget(form.formId, form.dimension));
        }
      }
      await this.publishBatch(targets, '', guard);
    } catch (e) {
      if (strict) { throw new Error('桌面卡片清理未完成，请重试'); }
      Logger.warn(TAG, 'card update unavailable');
    }
  }

  /** 阈值判定 → 本地通知（边沿触发：仅当本次达标且上次未达标） */
  async evalAndNotify(userId: number, uid: string, note: DailyNote, prev: DailyNoteRecord | undefined,
    guard?: BackgroundTaskGuard): Promise<void> {
    if (!NotificationHelper.isEnabled()) {
      return;
    }
    const publish = async (title: string, text: string, id: number): Promise<void> => {
      if (guard === undefined || await guard.isActive()) { await NotificationHelper.publish(title, text, id); }
    };
    const flags: number = prev !== undefined ? prev.notifyFlags : NotifyFlags.ALL;
    const resinTh: number = prev !== undefined ? prev.resinNotifyThreshold : 120;
    const homeTh: number = prev !== undefined ? prev.homeCoinNotifyThreshold : 1800;
    const prevNote: DailyNote | undefined = prev !== undefined ? prev.note : undefined;

    const newlyMet = (flag: number, threshold: number = 0): boolean => {
      if (!note.matchesNotification(flag, flags, threshold)) { return false; }
      if (prevNote === undefined || !prevNote.matchesNotification(flag, flags, threshold)) { return true; }
      // 委托奖励持续未领时，服务器新日重新提醒。
      if (flag !== NotifyFlags.DAILY_TASK) { return false; }
      const offset: number = ServerTime.offsetHours(RegionUtil.regionOfUid(uid));
      return prevNote.refreshTime <= 0 ||
        DateUtil.noteDay(prevNote.refreshTime, offset) !== DateUtil.noteDay(note.refreshTime, offset);
    };
    if (newlyMet(NotifyFlags.RESIN, resinTh)) {
      await publish(`UID ${uid} · 树脂已达标`,
        `当前树脂 ${note.currentResin}/${note.maxResin}，已达阈值 ${resinTh}`, DailyNoteService.notificationId(userId, uid, NotifyIds.RESIN));
    }
    if (newlyMet(NotifyFlags.EXPEDITION)) {
      await publish(`UID ${uid} · 派遣已完成`, '所有派遣任务已完成', DailyNoteService.notificationId(userId, uid, NotifyIds.EXPEDITION));
    }
    if (newlyMet(NotifyFlags.DAILY_TASK)) {
      await publish(`UID ${uid} · 每日委托奖励未领取`, note.extraTaskRewardDescription(),
        DailyNoteService.notificationId(userId, uid, NotifyIds.DAILY_TASK));
    }
    if (newlyMet(NotifyFlags.TRANSFORMER)) {
      await publish(`UID ${uid} · 参变仪就绪`, '参量质变仪已可使用', DailyNoteService.notificationId(userId, uid, NotifyIds.TRANSFORMER));
    }
    if (newlyMet(NotifyFlags.HOME_COIN, homeTh)) {
      await publish(`UID ${uid} · 洞天宝钱已达标`,
        `当前宝钱 ${note.currentHomeCoin}/${note.maxHomeCoin}，已达阈值 ${homeTh}`, DailyNoteService.notificationId(userId, uid, NotifyIds.HOME_COIN));
    }
  }

  private static notificationId(userId: number, uid: string, kind: number): number {
    return DailyNoteReminderPlan.notificationId(userId, uid, kind - NotifyIds.RESIN, false);
  }

  /** Ability 生命周期只控制前台轮询；OS 显式后台任务使用独立的 refreshBackground。 */
  setForeground(foreground: boolean): void {
    if (this.foreground === foreground) { return; }
    this.foreground = foreground;
    if (!foreground) { this.stopAutoRefresh(); }
  }

  /** 同间隔重复 start 不重置计时；用户选项和前台状态同时允许时才开表。 */
  startAutoRefresh(intervalMin: number): void {
    if (!this.foreground || !PreferencesStore.isReady() || !PreferencesStore.getAutoRefreshEnabled() || intervalMin <= 0) {
      this.stopAutoRefresh();
      return;
    }
    if (this.timerRunning && this.intervalMin === intervalMin) {
      return;
    }
    this.stopAutoRefresh();
    this.intervalMin = intervalMin;
    const revision: number = this.autoRevision;
    this.timer = setInterval((): void => {
      this.tickAutoRefresh(revision);
    }, intervalMin * 60 * 1000);
    this.timerRunning = true;
    Logger.info(TAG, `auto refresh started every ${intervalMin}min`);
  }

  stopAutoRefresh(): void {
    this.autoRevision++;
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    this.timerRunning = false;
  }

  isTimerRunning(): boolean {
    return this.timerRunning;
  }

  /** 本次进入前台补扫一次；初始化和 onForeground 重复调用时合并同一批工作。 */
  async bootstrapAutoRefresh(): Promise<void> {
    if (!PreferencesStore.isReady()) {
      return;
    }
    if (!this.foreground || !PreferencesStore.getAutoRefreshEnabled()) {
      this.stopAutoRefresh();
      return;
    }
    const intervalMin: number = PreferencesStore.getRefreshIntervalMinutes();
    this.startAutoRefresh(intervalMin);
    if (this.bootstrapRevision !== this.autoRevision || this.autoRun !== undefined) {
      await this.tickAutoRefresh(this.autoRevision);
    }
  }

  private canAutoRefresh(revision: number): boolean {
    return revision === this.autoRevision && this.foreground && this.timerRunning && PreferencesStore.isReady() &&
      PreferencesStore.getAutoRefreshEnabled() && PreferencesStore.getBackupJournal().length === 0 &&
      !UserService.getInstance().isSessionTransitionPending();
  }

  private async tickAutoRefresh(revision: number): Promise<void> {
    if (!this.canAutoRefresh(revision)) { return; }
    if (this.autoRun !== undefined) {
      const sameRun: boolean = this.autoRunRevision === revision;
      const pendingRun: Promise<void> = this.autoRun;
      await pendingRun;
      // 回前台的新批次等待旧请求退出；同一批的重复触发只等待，不重新请求失败项。
      if (!sameRun) { await this.tickAutoRefresh(revision); }
      return;
    }
    this.autoRunRevision = revision;
    const running: Promise<void> = this.refreshStaleTracked(revision, this.intervalMin * 60 * 1000);
    this.autoRun = running;
    try {
      await running;
    } finally {
      if (this.autoRun === running) { this.autoRun = undefined; }
    }
  }

  private async refreshStaleTracked(revision: number, staleAfterMs: number): Promise<void> {
    while (this.refreshInFlight !== undefined) {
      const pendingRefresh: Promise<void> = this.refreshInFlight;
      await pendingRefresh;
      if (!this.canAutoRefresh(revision)) { return; }
    }
    if (!this.canAutoRefresh(revision)) { return; }
    // 开表不等于已补扫：账号/备份门控解除后的 bootstrap 仍可补上本次前台工作。
    this.bootstrapRevision = revision;
    const sessionRevision: number = UserService.getInstance().sessionRevision();
    const active: () => boolean = (): boolean => this.canAutoRefresh(revision) &&
      UserService.getInstance().sessionRevision() === sessionRevision;
    try {
      const summary: DailyNoteRefreshSummary = await this.refreshTrackedList(false, staleAfterMs, active);
      if (!active()) { return; }
      if (summary.firstError.length > 0) { DailyNoteService.publishError(summary.firstError); }
      else if (summary.succeeded > 0) { DailyNoteService.clearError(); }
    } catch (e) {
      if (active()) {
        DailyNoteService.publishError((e as Error).message);
        Logger.warn(TAG, `auto refresh fail ${(e as Error).message}`);
      }
    }
  }

  /** 自增数据版本戳：AppStorage 全局广播（页面/主页订阅后重读本地缓存） */
  private static bumpVersion(): number {
    const v: number = AppStorage.get<number>(KEY_NOTE_VERSION) ?? 0;
    AppStorage.setOrCreate<number>(KEY_NOTE_VERSION, v + 1);
    return v + 1;
  }

  /** 记录最近一次刷新失败原因（页面提示用） */
  private static publishError(msg: string): void {
    AppStorage.setOrCreate<string>(KEY_NOTE_ERROR, msg);
  }

  /** 清空失败原因（刷新成功） */
  private static clearError(): void {
    AppStorage.setOrCreate<string>(KEY_NOTE_ERROR, '');
  }

  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }
}
