/**
 * SpiralAbyssViewModel.ets
 * 深渊页状态容器：当期/上期数据、加载状态（含 1034 风控极验重放）。
 */
import { SpiralAbyssData, SpiralAbyssFloor } from '../model/SpiralAbyss';
import { ChallengePeriod, ChallengePeriodChoice } from '../model/ChallengePeriod';
import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengeArchiveService, ChallengeHistoryOwner } from '../service/ChallengeArchiveService';
import { SpiralAbyssService } from '../service/SpiralAbyssService';
import { SpiralAbyssRepo } from '../data/repo/SpiralAbyssRepo';
import { TowerMetadataService } from '../service/TowerMetadataService';
import { RiskControlError } from '../data/network/RiskVerifier';
import { RiskUiHelper } from '../common/RiskUiHelper';
import { ChallengeSession, ChallengeVerificationCancelled } from '../service/ChallengeSession';

@Observed
export class SpiralAbyssViewModel {
  readonly archive: ChallengeArchive | undefined;
  private requestVersion: number = 0;

  constructor(archive?: ChallengeArchive) { this.archive = archive; }

  abyss: SpiralAbyssData | undefined = undefined;
  loading: boolean = false;
  message: string = '';
  refreshFailed: boolean = false;
  refreshPartial: boolean = false;
  loaded: boolean = false;
  /** 1=当期 2=上期 */
  scheduleType: number = 1;
  /** 本地累积的期数历史（新期在前） */
  history: ChallengePeriod[] = [];
  /** 当前 abyss 是否来自历史存档（false=实时数据） */
  fromHistory: boolean = false;
  publishedOnly: boolean = false;
  recordVersion: number = 0;
  floors: SpiralAbyssFloor[] = [];
  selectedFloorIndex: number = 0;
  /** 风控需人机验证（true 时 UI 跳转极验页） */
  needRiskVerify: boolean = false;
  riskGt: string = '';
  riskChallenge: string = '';
  riskPath: string = '';

  invalidate(): void { this.requestVersion++; }

  private current(version: number, session: ChallengeHistoryOwner): boolean {
    return version === this.requestVersion && ChallengeArchiveService.current(session, this.archive);
  }

  hasRecord(): boolean {
    return this.abyss !== undefined && !this.publishedOnly;
  }

  async initialize(uid: string): Promise<void> {
    const session: ChallengeHistoryOwner | undefined = ChallengeArchiveService.owner('abyss', uid, this.archive);
    if (session === undefined) { this.loaded = true; return; }
    const version: number = ++this.requestVersion;
    this.loading = true;
    this.refreshFailed = false;
    this.refreshPartial = false;
    this.message = '';
    try {
      await TowerMetadataService.preload();
      await this.publishTimeline(session, version);
    } catch (e) {
      if (this.current(version, session)) { this.message = '无法读取本地深境螺旋战绩'; }
    } finally {
      if (version === this.requestVersion) { this.loading = false; this.loaded = true; }
    }
  }

  async load(uid: string): Promise<void> {
    if (this.archive !== undefined) { return; }
    const session: ChallengeSession | undefined = ChallengeSession.capture(uid);
    if (session === undefined) {
      this.message = '请先在「账号与数据」选择默认 UID';
      this.refreshFailed = true;
      this.refreshPartial = false;
      this.loaded = true;
      return;
    }
    const version: number = ++this.requestVersion;
    const selected: number = this.scheduleType;
    this.loading = true;
    this.needRiskVerify = false;
    this.refreshFailed = false;
    this.refreshPartial = false;
    this.message = '';
    const failures: string[] = [];
    const fresh: Map<number, SpiralAbyssData> = new Map<number, SpiralAbyssData>();
    let requestedLast: SpiralAbyssData | undefined = undefined;
    try {
      const challenge: string = RiskUiHelper.consumePendingChallenge();
      await TowerMetadataService.preload();
      for (const type of [selected, selected === 1 ? 2 : 1]) {
        if (!this.current(version, session)) { return; }
        try {
          const abyss: SpiralAbyssData = await SpiralAbyssService.getInstance().fetch(uid, type,
            type === selected && challenge.length > 0 ? challenge : undefined);
          if (!this.current(version, session)) { return; }
          if (!Number.isSafeInteger(abyss.scheduleId) || abyss.scheduleId <= 0 || !abyss.rawJson) {
            throw new Error('深境螺旋期次无效');
          }
          await SpiralAbyssRepo.saveHistory(uid, session.region, abyss.scheduleId, abyss.startTime,
            abyss.endTime, abyss.totalStar, abyss.rawJson);
          fresh.set(abyss.scheduleId, abyss);
          if (type === 2 && selected === 2) { requestedLast = abyss; }
        } catch (e) {
          if (!this.current(version, session)) { return; }
          if (e instanceof RiskControlError) {
            this.needRiskVerify = true;
            this.riskGt = e.gt;
            this.riskChallenge = e.challenge;
            this.riskPath = e.path;
            failures.push('需要完成人机验证');
            break;
          }
          failures.push(`${type === 1 ? '当期' : '上期'}刷新失败：${(e as Error).message}`);
          if (e instanceof ChallengeVerificationCancelled) { break; }
        }
      }
      if (this.current(version, session) && (fresh.size > 0 || this.abyss === undefined)) {
        await this.publishTimeline(session, version, fresh, requestedLast);
      }
      if (this.current(version, session)) { this.message = failures.join('，'); }
    } catch (e) {
      if (this.current(version, session)) { this.message = e instanceof Error && e.message ? e.message : '刷新失败'; }
    } finally {
      if (version === this.requestVersion) {
        this.refreshFailed = this.message.length > 0;
        this.refreshPartial = this.refreshFailed && fresh.size > 0;
        this.loading = false;
        this.loaded = true;
      }
    }
  }

  /** 切换当期/上期 */
  async switchSchedule(uid: string, type: number): Promise<void> {
    if (this.archive !== undefined) { return; }
    if (this.scheduleType === type && this.abyss !== undefined && !this.fromHistory) {
      return;
    }
    this.scheduleType = type;
    await this.load(uid);
  }

  /** 回看历史期数（本地存档重建，不发网络请求） */
  async loadFromHistory(uid: string, scheduleId: number): Promise<void> {
    if (this.archive !== undefined && !this.history.some((period: ChallengePeriod): boolean =>
      period.hasRecord && period.scheduleId === scheduleId)) { return; }
    const session: ChallengeHistoryOwner | undefined = ChallengeArchiveService.owner('abyss', uid, this.archive);
    if (session === undefined) { return; }
    const version: number = ++this.requestVersion;
    this.loading = true;
    this.refreshFailed = false;
    this.refreshPartial = false;
    this.message = '';
    try { await this.readHistory(session, version, scheduleId); }
    catch (e) { if (this.current(version, session)) { this.message = '无法读取该期存档'; } }
    finally {
      if (version === this.requestVersion) { this.loading = false; this.loaded = true; }
    }
  }

  private async timeline(session: ChallengeHistoryOwner, version: number): Promise<ChallengePeriod[]> {
    const current = (): boolean => this.current(version, session);
    const periods: ChallengePeriod[] = await ChallengeArchiveService.periods('abyss', session, current,
      (period: ChallengePeriod, payload: Object): void => {
        period.summary = SpiralAbyssData.historyFloor(payload, period.scheduleId);
      });
    if (!current()) { return []; }
    return ChallengePeriod.merge(periods, TowerMetadataService.publishedPeriods());
  }

  private async publishTimeline(session: ChallengeHistoryOwner, version: number,
    fresh?: Map<number, SpiralAbyssData>, requestedLast?: SpiralAbyssData): Promise<void> {
    const history: ChallengePeriod[] = await this.timeline(session, version);
    const valid = (): boolean => this.current(version, session);
    if (!valid()) { return; }
    // An explicit request for the previous period takes precedence over the default newest-record policy.
    if (requestedLast !== undefined && history.some((row: ChallengePeriod): boolean =>
      row.hasRecord && row.scheduleId === requestedLast.scheduleId)) {
      this.history = history;
      this.applyAbyss(requestedLast, false, false);
      return;
    }
    const choice: ChallengePeriodChoice<SpiralAbyssData> | undefined = await ChallengePeriod.choose<SpiralAbyssData>(
      history, this.archive !== undefined, valid, async (id: number): Promise<SpiralAbyssData | undefined> =>
        fresh?.get(id) ?? await this.storedItem(session, version, id));
    if (choice === undefined || !valid()) { return; }
    this.history = choice.history;
    const live: boolean = choice.detail !== undefined && fresh?.get(choice.detail.scheduleId) === choice.detail;
    const preview: boolean = choice.period !== undefined && choice.detail === undefined;
    const data: SpiralAbyssData | undefined = choice.period !== undefined && preview ?
      TowerMetadataService.preview(choice.period) : choice.detail;
    this.applyAbyss(data, !live && data !== undefined, preview);
  }

  private async storedItem(session: ChallengeHistoryOwner, version: number, id: number): Promise<SpiralAbyssData | undefined> {
    const raw: string = await SpiralAbyssRepo.getRawJson(session.uid, session.region, id, this.archive !== undefined);
    if (!this.current(version, session) || !raw) { return undefined; }
    try {
      const data: SpiralAbyssData = SpiralAbyssData.fromJson(JSON.parse(raw));
      return data.scheduleId === id ? data : undefined;
    } catch (_) { return undefined; }
  }

  private async readHistory(session: ChallengeHistoryOwner, version: number, scheduleId: number): Promise<void> {
    const period: ChallengePeriod | undefined = this.history.find((item: ChallengePeriod): boolean => item.scheduleId === scheduleId);
    if (period === undefined) { throw new Error('暂无该期存档'); }
    const data: SpiralAbyssData | undefined = period.hasRecord ? await this.storedItem(session, version, scheduleId) :
      TowerMetadataService.preview(period);
    if (!this.current(version, session)) { return; }
    if (data === undefined) { throw new Error('暂无该期战绩'); }
    this.applyAbyss(data, true, !period.hasRecord);
  }

  private applyAbyss(abyss: SpiralAbyssData | undefined, fromHistory: boolean, publishedOnly: boolean): void {
    this.abyss = abyss;
    this.floors = abyss === undefined ? [] :
      (publishedOnly ? abyss.floors : TowerMetadataService.periodFloors(abyss.scheduleId, abyss.floors));
    this.selectedFloorIndex = this.floors[0]?.index ?? 0;
    this.fromHistory = fromHistory;
    this.publishedOnly = publishedOnly;
    this.recordVersion++;
    this.message = '';
  }

  selectFloor(index: number): void {
    if (this.floors.some((floor: SpiralAbyssFloor): boolean => floor.index === index)) {
      this.selectedFloorIndex = index;
    }
  }

  selectedFloors(): SpiralAbyssFloor[] {
    const selected: SpiralAbyssFloor | undefined =
      this.floors.find((floor: SpiralAbyssFloor): boolean => floor.index === this.selectedFloorIndex);
    return selected === undefined ? [] : [selected];
  }

  backToLive(uid: string): Promise<void> { return this.load(uid); }
}
