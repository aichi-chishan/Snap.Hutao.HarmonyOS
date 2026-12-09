/** Automatic sign-in is always noninteractive. Manual SignInService retains foreground verification. */
import { UserService } from './UserService';
import { UserRepo } from '../data/repo/UserRepo';
import { BackgroundTaskRepo } from '../data/repo/BackgroundTaskRepo';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { AppContextProvider } from '../common/AppContext';
import { RegionUtil, RetCodes } from '../common/Constants';
import { Logger } from '../common/Logger';
import { ServerTime } from '../common/ServerTime';
import { HoyolabClient } from '../data/network/HoyolabClient';
import { ApiResponse } from '../model/ApiResponse';
import { User } from '../model/User';
import { SignInInfo } from '../model/SignInInfo';
import { BackgroundTaskGuard, BackgroundTaskKind, BackgroundTaskPolicy, BackgroundTaskResult,
  BackgroundOperation, BackgroundTaskState } from '../model/BackgroundTask';
import { GeetestSilentInput, GeetestSolveResult, RiskCheckInput, RiskVerifyService } from './RiskVerifyService';
import { RiskUiHelper } from '../common/RiskUiHelper';
import { HoyolabEndpoints } from '../common/HoyolabEndpoints';

class ForegroundSignInGuard implements BackgroundTaskGuard {
  private user: User;
  private uid: string;
  private region: string;
  private epoch: number;
  private active: () => boolean;
  private deadline: number = Date.now() + BackgroundTaskPolicy.BUDGET_MS;
  constructor(user: User, uid: string, region: string, epoch: number, active: () => boolean) {
    this.user = user; this.uid = uid; this.region = region; this.epoch = epoch;
    this.active = active;
  }
  private canRun(): boolean {
    return this.active() && PreferencesStore.getAutoSignInEnabled() &&
      PreferencesStore.getBackupJournal().length === 0 && Date.now() < this.deadline;
  }
  async isActive(): Promise<boolean> {
    if (!this.canRun()) { return false; }
    if ((await BackgroundTaskRepo.get(BackgroundTaskKind.SIGN_IN)).epoch !== this.epoch) { return false; }
    const saved: User | undefined = await UserRepo.getUserById(this.user.id);
    return this.canRun() && saved !== undefined &&
      BackgroundTaskPolicy.identity(saved) === BackgroundTaskPolicy.identity(this.user) &&
      BackgroundTaskPolicy.owns(saved, this.uid, this.region);
  }
}

export class AutoSignInService {
  private static instance: AutoSignInService = new AutoSignInService();
  static getInstance(): AutoSignInService { return AutoSignInService.instance; }

  private foreground: boolean = false;
  private foregroundGeneration: number = 0;
  private dailyTimer: number = -1;
  private nextDailyRun: number = 0;

  async bootstrapAutoSignIn(): Promise<void> {
    if (!PreferencesStore.getAutoSignInEnabled()) { return; }
    await this.runOnce(PreferencesStore.getCurrentUid());
  }

  setForeground(foreground: boolean): void {
    if (this.foreground === foreground) { return; }
    this.foreground = foreground;
    this.foregroundGeneration++;
    if (foreground) {
      this.scheduleDaily();
    } else if (this.dailyTimer >= 0) {
      clearTimeout(this.dailyTimer);
      this.dailyTimer = -1;
    }
  }

  private scheduleDaily(): void {
    const now: number = Date.now();
    if (this.nextDailyRun === 0) {
      const dayMs: number = 86400000;
      const offsetMs: number = ServerTime.offsetHours('cn_gf01') * 3600000;
      const midnight: number = (Math.floor((now + offsetMs) / dayMs) + 1) * dayMs - offsetMs;
      this.nextDailyRun = midnight + Math.floor(Math.random() * 60) * 1000;
    }
    this.dailyTimer = setTimeout((): void => {
      this.dailyTimer = -1;
      if (!this.foreground) { return; }
      if (Date.now() < this.nextDailyRun) { this.scheduleDaily(); return; }
      this.nextDailyRun = 0;
      this.scheduleDaily();
      this.runForAllUsers().catch(() => { Logger.warn('AutoSignInService', 'daily sign-in scan failed'); });
    }, Math.max(0, this.nextDailyRun - now));
  }

  /** The scheduled sweep uses saved roles directly and never changes the selected account. */
  private async runForAllUsers(): Promise<void> {
    const service: UserService = UserService.getInstance();
    const revision: number = service.sessionRevision();
    const generation: number = this.foregroundGeneration;
    const active = (): boolean => this.foreground && this.foregroundGeneration === generation &&
      service.sessionRevision() === revision && !service.isSessionTransitionPending() &&
      PreferencesStore.getAutoSignInEnabled() && PreferencesStore.getBackupJournal().length === 0;
    if (!active()) { return; }
    const epoch: number = (await BackgroundTaskRepo.get(BackgroundTaskKind.SIGN_IN)).epoch;
    const users: User[] = await UserRepo.getAllUsers();
    for (const user of users) {
      if (!user.hasCookie()) { continue; }
      for (const role of BackgroundTaskPolicy.mainlandRoles(user)) {
        if (!active()) { return; }
        const guard: ForegroundSignInGuard = new ForegroundSignInGuard(user, role.gameUid, role.region, epoch, active);
        await this.runBackground(user, role.gameUid, role.region, guard);
      }
    }
  }

  private currentGuard(user: User, uid: string, region: string, epoch: number, revision: number): ForegroundSignInGuard {
    const service: UserService = UserService.getInstance();
    return new ForegroundSignInGuard(user, uid, region, epoch, (): boolean =>
      service.sessionRevision() === revision && service.getCurrentUser() === user && PreferencesStore.getCurrentUid() === uid);
  }

  /** Foreground bootstrap shares the durable per-account/UID lease with native work. */
  async runOnce(uid: string): Promise<void> {
    const revision: number = UserService.getInstance().sessionRevision();
    const user: User | undefined = UserService.getInstance().getCurrentUser();
    const region: string = RegionUtil.regionOfUid(uid);
    if (!PreferencesStore.getAutoSignInEnabled() || user === undefined || !user.hasCookie() ||
      uid !== PreferencesStore.getCurrentUid() || !BackgroundTaskPolicy.owns(user, uid, region)) { return; }
    try {
      await BackgroundTaskRepo.init(AppContextProvider.getAppContext());
      const epoch: number = (await BackgroundTaskRepo.get(BackgroundTaskKind.SIGN_IN)).epoch;
      await this.runBackground(user, uid, region, this.currentGuard(user, uid, region, epoch, revision));
    } catch (e) {
      // Automatic work stays noninteractive and keeps credentials out of logs.
    }
  }

  /** Explicit settings action; clears only this owner's current server-day block, never opens auth UI. */
  async retryCurrent(): Promise<BackgroundTaskResult> {
    if (!PreferencesStore.getAutoSignInEnabled()) {
      return BackgroundTaskResult.of('disabled', '请先开启自动签到');
    }
    const revision: number = UserService.getInstance().sessionRevision();
    const user: User | undefined = UserService.getInstance().getCurrentUser();
    const uid: string = PreferencesStore.getCurrentUid();
    const region: string = RegionUtil.regionOfUid(uid);
    if (user === undefined || !BackgroundTaskPolicy.owns(user, uid, region)) {
      return BackgroundTaskResult.of('login_required', '请先登录并选择属于此账号的 UID');
    }
    try {
      await BackgroundTaskRepo.init(AppContextProvider.getAppContext());
      const epoch: number = (await BackgroundTaskRepo.get(BackgroundTaskKind.SIGN_IN)).epoch;
      const guard: ForegroundSignInGuard = this.currentGuard(user, uid, region, epoch, revision);
      if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '账号或数据状态已变化，请稍后重试'); }
      const state: BackgroundTaskState = new BackgroundTaskState();
      state.kind = BackgroundTaskKind.SIGN_IN; state.userId = user.id; state.uid = uid; state.region = region;
      await BackgroundTaskRepo.clearBlocked(state);
      return await this.runBackground(user, uid, region, guard);
    } catch (e) { return BackgroundTaskResult.of('blocked', '自动签到暂不可用，请检查本地数据或登录状态'); }
  }

  /** Bound to an explicit owner. A failed/uncertain POST is checked with GET before another POST. */
  async runBackground(user: User, uid: string, region: string, guard: BackgroundTaskGuard): Promise<BackgroundTaskResult> {
    const day: string = BackgroundTaskPolicy.day(region);
    const op: BackgroundOperation = await BackgroundTaskRepo.operation(BackgroundTaskKind.SIGN_IN, user.id, uid, region);
    if (!BackgroundTaskPolicy.due(op, day, Date.now(), true)) {
      if (op.completedDay === day) { return BackgroundTaskResult.of('already_signed', '今日已签到', day); }
      if (op.day === day && (op.status === 'captcha' || op.status === 'login_required' || op.status === 'manual')) {
        return BackgroundTaskResult.of(op.status, '需要手动处理，请在应用内处理后重新排队');
      }
      return BackgroundTaskResult.of('cooldown', '已有任务在执行或仍在冷却，等待下次调度');
    }
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止或账号选择已变化'); }
    const token: string = `${Date.now()}-${Math.random()}`;
    if (!await BackgroundTaskRepo.claimOperation(op, day, token, Date.now())) {
      return BackgroundTaskResult.of('cooldown', '已有签到任务在执行，等待下次调度');
    }
    let result: BackgroundTaskResult = BackgroundTaskResult.of('retry', '签到未完成，等待下次调度');
    try {
      result = await this.signOwned(user, uid, region, guard);
      if (!await guard.isActive()) { result = BackgroundTaskResult.of('cancelled', '任务已停止，未提交本地成功状态'); }
    } catch (e) {
      result = BackgroundTaskResult.of('retry', '网络或安全凭据暂不可用，等待下次调度');
    }
    await BackgroundTaskRepo.finishOperation(op, token, result, 30);
    return result;
  }

  private async signOwned(user: User, uid: string, region: string, guard: BackgroundTaskGuard): Promise<BackgroundTaskResult> {
    if (!BackgroundTaskPolicy.owns(user, uid, region)) {
      return BackgroundTaskResult.of('login_required', '请在应用内补齐登录凭据后重新排队');
    }
    const missingCookie: boolean = user.cookieToken.length === 0 || user.gameRecordCookie().length === 0;
    if (missingCookie && !await this.renewCookie(user, guard)) {
      return BackgroundTaskResult.of('login_required', '请在应用内补齐登录凭据后重新排队');
    }
    const first: BackgroundTaskResult = await this.signAttempt(user, uid, region, guard);
    if (!missingCookie && first.status === 'login_required' && await this.renewCookie(user, guard)) {
      return this.signAttempt(user, uid, region, guard);
    }
    return first;
  }

  private async renewCookie(user: User, guard: BackgroundTaskGuard): Promise<boolean> {
    if ((user.stoken.length === 0 && user.stokenV2.length === 0) || !await guard.isActive()) { return false; }
    return UserService.getInstance().refreshCookieTokenForced(user, (): Promise<boolean> => guard.isActive());
  }

  private async signAttempt(user: User, uid: string, region: string, guard: BackgroundTaskGuard): Promise<BackgroundTaskResult> {
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    const beforeDay: string = BackgroundTaskPolicy.day(region);
    const response: ApiResponse = await HoyolabClient.fetchSignInfo(uid, region, user.gameRecordCookie());
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    const blocked: BackgroundTaskResult | undefined = BackgroundTaskPolicy.resultForResponse(response);
    if (blocked !== undefined) { return blocked; }
    if (response.data === undefined) { return BackgroundTaskResult.of('retry', '未取得签到状态，稍后再试'); }
    const data: Record<string, Object> = response.data as Record<string, Object>;
    const signedFlag: Object = data['is_sign'];
    if (signedFlag !== true && signedFlag !== false && signedFlag !== 0 && signedFlag !== 1 &&
      signedFlag !== 'true' && signedFlag !== 'false') {
      return BackgroundTaskResult.of('retry', '签到状态格式异常，本次未提交签到');
    }
    const info: SignInInfo = SignInInfo.fromInfo(response.data);
    const day: string = /^\d{4}-\d{2}-\d{2}$/.test(info.serverDate) ? `${region}:${info.serverDate}` : beforeDay;
    if (day !== beforeDay || BackgroundTaskPolicy.day(region) !== beforeDay) {
      return BackgroundTaskResult.of('manual', '设备日期与服务器日期不一致，请检查系统时间后重新排队');
    }
    if (info.signedToday) { return BackgroundTaskResult.of('already_signed', '今日已签到', day); }
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    let signed: ApiResponse = await HoyolabClient.signIn(uid, region, user.gameRecordCookie());
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    // 静默过验一次（对齐上游后台签到链路）：体内极验仅自定义通道解题，1034 走注册链换 challenge；
    // 任一路径无 UI 不可达仍失败 → 落 captcha 等应用内手动（保持原分类语义）
    signed = await this.resolveSilentRisk(user, uid, region, guard, signed);
    if (!await guard.isActive()) { return BackgroundTaskResult.of('cancelled', '任务已停止'); }
    const signBlocked: BackgroundTaskResult | undefined = BackgroundTaskPolicy.resultForResponse(signed);
    if (signBlocked !== undefined) { return signBlocked; }
    if (signed.retcode === RetCodes.ALREADY_SIGNED) { return BackgroundTaskResult.of('already_signed', '今日已签到', day); }
    if (BackgroundTaskPolicy.day(region) !== beforeDay) {
      return BackgroundTaskResult.of('retry', '跨日请求已结束，下次调度会先查询服务器签到状态');
    }
    return BackgroundTaskResult.of('success', '后台签到成功', day);
  }

  /**
   * 后台静默过验（无 UI）：仅当已配置自定义极验接口时体内极验可解；
   * 1034 经注册链换 challenge（其内部同样先试自定义通道，弹窗路径在后台不可达时快速返回 ''）。
   * 解题/换取失败或重放仍被拦时原样返回响应，由 resultForResponse 落 captcha。
   */
  private async resolveSilentRisk(user: User, uid: string, region: string, guard: BackgroundTaskGuard,
    resp: ApiResponse): Promise<ApiResponse> {
    const cookie: string = user.gameRecordCookie();
    // a) 体内极验：成功 HTTP 但 data 携带 gt/challenge（与前台 resolveSignRisk 同口径）
    if (resp.success && resp.data !== undefined) {
      const data: Record<string, Object> = resp.data as Record<string, Object>;
      const inBodySuccess: boolean = Boolean(data['success'] ?? false);
      const gt: string = String(data['gt'] ?? '');
      const challenge: string = String(data['challenge'] ?? '');
      if (inBodySuccess && gt.length > 0 && challenge.length > 0) {
        const input: GeetestSilentInput = new GeetestSilentInput();
        input.gt = gt;
        input.challenge = challenge;
        const solved: GeetestSolveResult | undefined = await RiskVerifyService.getInstance().solveGtSilently(input);
        if (solved === undefined || !await guard.isActive()) { return resp; }
        const replay: Record<string, string> = RiskUiHelper.riskReplayHeaders(solved.challenge, solved.validate);
        return HoyolabClient.signIn(uid, region, cookie, replay);
      }
      return resp;
    }
    // b) retcode 1034：注册链换 challenge 后重放（签到路径同前台口径）
    if (resp.isRiskControl()) {
      const check: RiskCheckInput = new RiskCheckInput();
      check.cookie = cookie;
      check.path = HoyolabEndpoints.signUrl('sign', region);
      const challenge: string = await RiskVerifyService.getInstance().checkRiskChallenge(check);
      if (challenge.length === 0 || !await guard.isActive()) { return resp; }
      const replay: Record<string, string> = RiskUiHelper.riskReplayHeaders(challenge);
      return HoyolabClient.signIn(uid, region, cookie, replay);
    }
    return resp;
  }
}
