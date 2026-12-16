/**
 * HardChallengeViewModel.ets
 * 强敌挑战页状态容器（含 1034 风控极验重放）。
 * 对齐 Windows DataEntryView：single/mp 各一个 DataEntry（hasData/best/challenges），
 * 仅「单挑/联机」两项切换（Segmented 两项），无难度列表。
 */
import { HardChallengeRoot, HardChallengeData, HardChallengeDataEntry, HardChallengeChallenge, HardChallengeBest,
  HardChallengeSimpleAvatar, HardChallengeScheduleItem } from '../model/HardChallenge';
import { ChallengePeriod, ChallengePeriodChoice } from '../model/ChallengePeriod';
import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengeArchiveService, ChallengeHistoryOwner } from '../service/ChallengeArchiveService';
import { HardChallengeService } from '../service/HardChallengeService';
import { HardChallengeRepo } from '../data/repo/HardChallengeRepo';
import { RiskControlError } from '../data/network/RiskVerifier';
import { RiskUiHelper } from '../common/RiskUiHelper';
import { ChallengeSession } from '../service/ChallengeSession';

@Observed
export class HardChallengeViewModel {
  readonly archive: ChallengeArchive | undefined;
  private requestVersion: number = 0;

  constructor(archive?: ChallengeArchive) { this.archive = archive; }

  private popularityVersion: number = 0;
  private popularityUid: string = '';
  private popularityReady: boolean = false;
  isUnlock: boolean = false;
  /** 单挑 DataEntry */
  single: HardChallengeDataEntry = new HardChallengeDataEntry();
  /** 联机 DataEntry */
  mp: HardChallengeDataEntry = new HardChallengeDataEntry();
  /** 耀金角色（对齐 Windows BlingAvatarView 列表；本地数据非云） */
  blings: HardChallengeSimpleAvatar[] = [];
  popularity: HardChallengeSimpleAvatar[] = [];
  popularityLoading: boolean = false;
  popularityError: string = '';
  /** 档位：0=单挑 1=联机 */
  modeIndex: number = 0;
  scheduleName: string = '';
  /** 当前期 schedule_id（实时/历史存档均更新；期数 chips 高亮与入库键） */
  scheduleId: number = 0;
  /** 本地累积的期数历史（新期在前） */
  history: ChallengePeriod[] = [];
  /** 当前数据是否来自历史存档（false=实时数据） */
  fromHistory: boolean = false;
  recordVersion: number = 0;
  loading: boolean = false;
  message: string = '';
  refreshFailed: boolean = false;
  loaded: boolean = false;
  /** 风控需人机验证（true 时 UI 弹验证窗） */
  needRiskVerify: boolean = false;
  riskGt: string = '';
  riskChallenge: string = '';
  riskPath: string = '';

  invalidate(): void {
    this.requestVersion++;
    this.recordVersion++;
    this.resetPopularity();
  }

  private resetPopularity(): void {
    this.popularityVersion++;
    this.popularityUid = '';
    this.popularityReady = false;
    this.popularityLoading = false;
    this.popularityError = '';
    this.popularity = [];
  }

  private valid(version: number, session: ChallengeHistoryOwner): boolean {
    return version === this.requestVersion && ChallengeArchiveService.current(session, this.archive);
  }

  hasRecord(): boolean {
    return this.single.hasData || this.mp.hasData;
  }

  async initialize(uid: string): Promise<void> {
    const session: ChallengeHistoryOwner | undefined = ChallengeArchiveService.owner('hard_challenge', uid, this.archive);
    if (session === undefined) { this.loaded = true; return; }
    const version: number = ++this.requestVersion;
    this.loading = true;
    this.refreshFailed = false;
    this.message = '';
    try {
      await this.publishTimeline(session, version);
    } catch (e) {
      if (this.valid(version, session)) { this.message = '无法读取本地幽境危战战绩'; }
    } finally {
      if (version === this.requestVersion) { this.loading = false; this.loaded = true; }
    }
  }

  async load(uid: string): Promise<void> {
    if (this.archive !== undefined) { return; }
    const session: ChallengeSession | undefined = ChallengeSession.capture(uid);
    if (session === undefined) {
      this.message = '请先登录并绑定 UID';
      this.refreshFailed = true;
      this.loaded = true;
      return;
    }
    const version: number = ++this.requestVersion;
    this.loading = true;
    this.needRiskVerify = false;
    this.refreshFailed = false;
    this.message = '';
    try {
      const challenge: string = RiskUiHelper.consumePendingChallenge();
      const root: HardChallengeRoot = await HardChallengeService.getInstance().fetch(uid,
        challenge.length > 0 ? challenge : undefined);
      if (!this.valid(version, session)) { return; }
      const fresh: Map<number, HardChallengeData> = new Map<number, HardChallengeData>();
      // 官方一次返回多期；逐期保存，不能将整个响应归到首期。
      for (let i: number = 0; i < root.periods.length; i++) {
        if (!this.valid(version, session)) { return; }
        const period = root.periods[i];
        if (period.schedule.length === 0 || (!period.single.hasData && !period.mp.hasData)) {
          continue;
        }
        const schedule: HardChallengeScheduleItem = period.schedule[0];
        const raw: string = root.itemRawJson[i] ?? '';
        if (!Number.isSafeInteger(schedule.scheduleId) || schedule.scheduleId <= 0 || !raw) { continue; }
        await HardChallengeRepo.saveHistory(uid, session.region, schedule.scheduleId,
          schedule.startTime * 1000, schedule.endTime * 1000, raw);
        fresh.set(schedule.scheduleId, period);
      }
      if (this.valid(version, session)) { await this.publishTimeline(session, version, fresh, root.isUnlock); }
    } catch (e) {
      if (!this.valid(version, session)) { return; }
      // A refresh can supersede the initial history read. Recover only for the same owner and empty view.
      if (this.scheduleId === 0 && this.history.length === 0) {
        try { await this.publishTimeline(session, version); } catch (_) { /* Keep the refresh failure below. */ }
        if (!this.valid(version, session)) { return; }
      }
      this.refreshFailed = true;
      if (e instanceof RiskControlError) {
        this.needRiskVerify = true;
        this.riskGt = e.gt;
        this.riskChallenge = e.challenge;
        this.riskPath = e.path;
        this.message = '需要完成人机验证';
      } else {
        this.message = e instanceof Error && e.message ? e.message : '刷新失败';
      }
    } finally {
      if (version === this.requestVersion) {
        this.loading = false;
        this.loaded = true;
      }
    }
  }

  /** 历史详情只读本地。首次打开统计再取当期人气，空列表同样视为已取得，失败可重试。 */
  async loadPopularity(uid: string, refresh: boolean = true): Promise<void> {
    if (this.archive !== undefined) { return; }
    const session: ChallengeSession | undefined = ChallengeSession.capture(uid);
    if (session === undefined) { return; }
    if (this.popularityUid !== uid) {
      this.resetPopularity();
      this.popularityUid = uid;
    }
    if (this.popularityLoading || (!refresh && this.popularityReady)) { return; }
    const version: number = ++this.popularityVersion;
    this.popularityLoading = true;
    this.popularityError = '';
    this.popularityReady = false;
    try {
      const result: HardChallengeSimpleAvatar[] = await HardChallengeService.getInstance().fetchPopularity(uid);
      if (version === this.popularityVersion && session.isCurrent()) {
        this.popularity = result;
        this.popularityReady = true;
      }
    } catch (e) {
      if (version === this.popularityVersion && session.isCurrent()) {
        this.popularityError = e instanceof Error && e.message ? e.message : '刷新失败';
      }
    } finally {
      if (version === this.popularityVersion) { this.popularityLoading = false; }
    }
  }

  /** 回看历史期数（本地存档重建，不发网络请求） */
  async loadFromHistory(uid: string, scheduleId: number): Promise<void> {
    if (this.archive !== undefined && !this.history.some((period: ChallengePeriod): boolean =>
      period.hasRecord && period.scheduleId === scheduleId)) { return; }
    const session: ChallengeHistoryOwner | undefined = ChallengeArchiveService.owner('hard_challenge', uid, this.archive);
    if (session === undefined) { return; }
    const version: number = ++this.requestVersion;
    this.loading = true;
    this.refreshFailed = false;
    this.message = '';
    try { await this.readHistory(session, version, scheduleId); }
    catch (e) { if (this.valid(version, session)) { this.message = '无法读取该期存档'; } }
    finally {
      if (version === this.requestVersion) { this.loading = false; this.loaded = true; }
    }
  }

  private async timeline(session: ChallengeHistoryOwner, version: number): Promise<ChallengePeriod[]> {
    const current = (): boolean => this.valid(version, session);
    const periods: ChallengePeriod[] = await ChallengeArchiveService.periods('hard_challenge', session, current,
      (period: ChallengePeriod, payload: Object): void => {
        const data: HardChallengeData = HardChallengeRoot.historySummary(payload);
        period.hasRecord = data.schedule[0]?.scheduleId === period.scheduleId && (data.single.hasData || data.mp.hasData);
        if (!period.hasRecord) { return; }
        period.name = data.schedule[0]?.name ?? '';
        const single: HardChallengeBest | undefined = data.single.hasData ? data.single.best : undefined;
        const multi: HardChallengeBest | undefined = data.mp.hasData ? data.mp.best : undefined;
        const best: HardChallengeBest | undefined =
          (multi?.difficulty ?? 0) > (single?.difficulty ?? 0) ? multi : single ?? multi;
        period.summary = best?.difficultyLabel() ?? '';
      });
    if (!current()) { return []; }
    const metadata: ChallengePeriod[] = await HardChallengeService.publishedPeriods();
    if (!current()) { return []; }
    return ChallengePeriod.merge(periods, metadata);
  }

  private async publishTimeline(session: ChallengeHistoryOwner, version: number,
    fresh?: Map<number, HardChallengeData>, unlocked: boolean = false): Promise<void> {
    const history: ChallengePeriod[] = await this.timeline(session, version);
    const valid = (): boolean => this.valid(version, session);
    let storedUnlock: boolean = false;
    const choice: ChallengePeriodChoice<HardChallengeData> | undefined = await ChallengePeriod.choose<HardChallengeData>(
      history, this.archive !== undefined, valid, async (id: number): Promise<HardChallengeData | undefined> => {
        const live: HardChallengeData | undefined = fresh?.get(id);
        if (live !== undefined) { return live; }
        const stored: HardChallengeRoot | undefined = await this.storedItem(session, version, id);
        storedUnlock = stored?.isUnlock ?? false;
        return stored?.data;
      });
    if (choice === undefined || !valid()) { return; }
    this.history = choice.history;
    const live: boolean = choice.detail !== undefined && choice.period !== undefined &&
      fresh?.get(choice.period.scheduleId) === choice.detail;
    this.applyPeriod(choice.period, choice.detail, live ? unlocked : storedUnlock, !live);
  }

  private async storedItem(session: ChallengeHistoryOwner, version: number, id: number): Promise<HardChallengeRoot | undefined> {
    const raw: string = await HardChallengeRepo.getRawJson(session.uid, session.region, id, this.archive !== undefined);
    if (!this.valid(version, session) || !raw) { return undefined; }
    try {
      const root: HardChallengeRoot = HardChallengeRoot.fromJson(JSON.parse(raw));
      const data: HardChallengeData = root.data;
      return data.schedule[0]?.scheduleId === id && (data.single.hasData || data.mp.hasData) ? root : undefined;
    } catch (_) { return undefined; }
  }

  private async readHistory(session: ChallengeHistoryOwner, version: number, scheduleId: number): Promise<void> {
    const period: ChallengePeriod | undefined = this.history.find((entry: ChallengePeriod): boolean => entry.scheduleId === scheduleId);
    if (period === undefined) { throw new Error('暂无该期存档'); }
    const root: HardChallengeRoot | undefined = period.hasRecord ? await this.storedItem(session, version, scheduleId) : undefined;
    if (!this.valid(version, session)) { return; }
    if (period.hasRecord && root === undefined) { throw new Error('暂无该期战绩'); }
    this.applyPeriod(period, root?.data, root?.isUnlock ?? false, true);
  }

  private applyPeriod(selected: ChallengePeriod | undefined, detail: HardChallengeData | undefined,
    isUnlock: boolean, fromHistory: boolean): void {
    const period: HardChallengeData = detail ?? new HardChallengeData();
    const keepMulti: boolean = selected?.scheduleId === this.scheduleId && this.modeIndex === 1 && period.mp.hasData;
    this.isUnlock = isUnlock;
    this.single = period.single;
    this.mp = period.mp;
    this.blings = period.blings;
    this.scheduleId = selected?.scheduleId ?? 0;
    this.scheduleName = period.schedule[0]?.name || selected?.name || '';
    this.modeIndex = keepMulti || (!period.single.hasData && period.mp.hasData) ? 1 : 0;
    this.fromHistory = fromHistory && selected !== undefined;
    this.recordVersion++;
    this.message = '';
  }

  backToLive(uid: string): Promise<void> { return this.load(uid); }

  /** Only the available entries in the displayed record may become the active mode. */
  selectMode(index: number, version?: number): void {
    if (this.loading || (version !== undefined && version !== this.recordVersion) || this.scheduleId <= 0) { return; }
    if ((index === 0 && this.single.hasData) || (index === 1 && this.mp.hasData)) { this.modeIndex = index; }
  }

  currentEntry(): HardChallengeDataEntry {
    return this.modeIndex === 0 ? this.single : this.mp;
  }

  currentBest(): HardChallengeBest | undefined {
    const entry: HardChallengeDataEntry = this.currentEntry();
    return entry.hasData ? entry.best : undefined;
  }

  /** 当前档位全部挑战 */
  challenges(): HardChallengeChallenge[] {
    return this.currentEntry().challenges;
  }

}
