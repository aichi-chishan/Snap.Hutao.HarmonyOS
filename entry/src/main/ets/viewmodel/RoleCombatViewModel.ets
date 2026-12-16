/**
 * RoleCombatViewModel.ets
 * 幻象真境剧诗页状态容器（含 1034 风控极验重放）。
 */
import { RoleCombatRoot, RoleCombatDataItem, RoleCombatRoundData, RoleCombatAvatar } from '../model/RoleCombat';
import { ChallengePeriod, ChallengePeriodChoice } from '../model/ChallengePeriod';
import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengeArchiveService, ChallengeHistoryOwner } from '../service/ChallengeArchiveService';
import { RoleCombatService } from '../service/RoleCombatService';
import { WikiMetaService, RoleCombatScheduleMeta } from '../service/WikiMetaService';
import { RoleCombatRepo } from '../data/repo/RoleCombatRepo';
import { RiskControlError } from '../data/network/RiskVerifier';
import { RiskUiHelper } from '../common/RiskUiHelper';
import { ChallengeSession } from '../service/ChallengeSession';

@Observed
export class RoleCombatViewModel {
  readonly archive: ChallengeArchive | undefined;
  private requestVersion: number = 0;

  constructor(archive?: ChallengeArchive) { this.archive = archive; }

  /** 有数据的档期 */
  dataItems: RoleCombatDataItem[] = [];
  isUnlock: boolean = false;
  loading: boolean = false;
  message: string = '';
  refreshFailed: boolean = false;
  loaded: boolean = false;
  /** 本地累积的期数历史（新期在前） */
  history: ChallengePeriod[] = [];
  recordVersion: number = 0;
  /** 当前数据是否来自历史存档（false=实时数据） */
  fromHistory: boolean = false;
  /** 风控需人机验证（true 时 UI 跳转极验页） */
  needRiskVerify: boolean = false;
  riskGt: string = '';
  riskChallenge: string = '';
  riskPath: string = '';

  current(): RoleCombatDataItem | undefined {
    return this.dataItems[0];
  }

  invalidate(): void { this.requestVersion++; }

  private valid(version: number, session: ChallengeHistoryOwner): boolean {
    return version === this.requestVersion && ChallengeArchiveService.current(session, this.archive);
  }

  hasRecord(): boolean {
    return this.current()?.hasData === true;
  }

  async initialize(uid: string): Promise<void> {
    const session: ChallengeHistoryOwner | undefined = ChallengeArchiveService.owner('role_combat', uid, this.archive);
    if (session === undefined) { this.loaded = true; return; }
    const version: number = ++this.requestVersion;
    this.loading = true;
    this.refreshFailed = false;
    this.message = '';
    try {
      await this.publishTimeline(session, version);
    } catch (e) {
      if (this.valid(version, session)) { this.message = '无法读取本地幻想真境剧诗战绩'; }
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
      const root: RoleCombatRoot = await RoleCombatService.getInstance().fetch(uid,
        challenge.length > 0 ? challenge : undefined);
      if (!this.valid(version, session)) { return; }
      const fresh: Map<number, RoleCombatDataItem> = new Map<number, RoleCombatDataItem>();
      // 期数历史入库（每期一条，按 schedule_id UPSERT，对齐 Windows RoleCombatEntry）
      for (let i = 0; i < root.data.length; i++) {
        if (!this.valid(version, session)) { return; }
        const item: RoleCombatDataItem = root.data[i];
        const id: number = item.schedule.scheduleId;
        if (!item.hasData || !Number.isSafeInteger(id) || id <= 0) { continue; }
        const raw: string = root.itemRawJson[i] ?? '';
        if (!raw) { continue; }
        await RoleCombatRepo.saveHistory(uid, session.region, id, item.schedule.startTime * 1000,
          item.schedule.endTime * 1000, raw);
        fresh.set(id, item);
      }
      if (this.valid(version, session)) { await this.publishTimeline(session, version, fresh, root.isUnlock); }
    } catch (e) {
      if (!this.valid(version, session)) { return; }
      // A refresh can supersede the initial history read. Recover only for the same owner and empty view.
      if (this.current() === undefined && this.history.length === 0) {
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

  /** 回看历史期数（本地存档重建，不发网络请求） */
  async loadFromHistory(uid: string, scheduleId: number): Promise<void> {
    if (this.archive !== undefined && !this.history.some((period: ChallengePeriod): boolean =>
      period.hasRecord && period.scheduleId === scheduleId)) { return; }
    const session: ChallengeHistoryOwner | undefined = ChallengeArchiveService.owner('role_combat', uid, this.archive);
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
    const periods: ChallengePeriod[] = await ChallengeArchiveService.periods('role_combat', session, current,
      (period: ChallengePeriod, payload: Object): void => {
        const item: RoleCombatDataItem = RoleCombatRoot.historySummary(payload);
        period.hasRecord = item.hasData && item.schedule.scheduleId === period.scheduleId;
        if (period.hasRecord && item.stat.maxRoundId > 0) {
          const tarot: string = item.stat.tarotFinishedCount > 0 ? ` 圣牌 ${item.stat.tarotFinishedCount}` : '';
          period.summary = `第 ${item.stat.maxRoundId} 幕${tarot}`;
        }
      });
    if (!current()) { return []; }
    const metadata: RoleCombatScheduleMeta[] = await WikiMetaService.getRoleCombatSchedules();
    if (!current()) { return []; }
    return ChallengePeriod.merge(periods,
      metadata.map((entry: RoleCombatScheduleMeta): ChallengePeriod => new ChallengePeriod(entry.id, entry.begin, entry.end)));
  }

  private async publishTimeline(session: ChallengeHistoryOwner, version: number,
    fresh?: Map<number, RoleCombatDataItem>, unlocked: boolean = false): Promise<void> {
    const history: ChallengePeriod[] = await this.timeline(session, version);
    const valid = (): boolean => this.valid(version, session);
    const choice: ChallengePeriodChoice<RoleCombatDataItem> | undefined = await ChallengePeriod.choose<RoleCombatDataItem>(
      history, this.archive !== undefined, valid, async (id: number): Promise<RoleCombatDataItem | undefined> =>
        fresh?.get(id) ?? await this.storedItem(session, version, id));
    if (choice === undefined || !valid()) { return; }
    this.history = choice.history;
    const live: boolean = choice.detail !== undefined && fresh?.get(choice.detail.schedule.scheduleId) === choice.detail;
    this.applyItem(choice.period, choice.detail, live ? unlocked : choice.period !== undefined, !live);
  }

  private async storedItem(session: ChallengeHistoryOwner, version: number, id: number): Promise<RoleCombatDataItem | undefined> {
    const raw: string = await RoleCombatRepo.getRawJson(session.uid, session.region, id, this.archive !== undefined);
    if (!this.valid(version, session) || !raw) { return undefined; }
    try {
      const item: RoleCombatDataItem = RoleCombatRoot.dataItemFromJson(JSON.parse(raw));
      return item.hasData && item.schedule.scheduleId === id ? item : undefined;
    } catch (_) { return undefined; }
  }

  private async readHistory(session: ChallengeHistoryOwner, version: number, scheduleId: number): Promise<void> {
    const period: ChallengePeriod | undefined = this.history.find((entry: ChallengePeriod): boolean => entry.scheduleId === scheduleId);
    if (period === undefined) { throw new Error('暂无该期存档'); }
    const detail: RoleCombatDataItem | undefined = period.hasRecord ? await this.storedItem(session, version, scheduleId) : undefined;
    if (!this.valid(version, session)) { return; }
    if (period.hasRecord && detail === undefined) { throw new Error('暂无该期战绩'); }
    this.applyItem(period, detail, true, true);
  }

  private applyItem(period: ChallengePeriod | undefined, detail: RoleCombatDataItem | undefined, unlocked: boolean,
    fromHistory: boolean): void {
    let item: RoleCombatDataItem | undefined = detail;
    if (item === undefined && period !== undefined) {
      item = new RoleCombatDataItem();
      item.schedule.scheduleId = period.scheduleId;
      item.schedule.startTime = period.startTime / 1000;
      item.schedule.endTime = period.endTime / 1000;
    }
    if (item !== undefined) { RoleCombatViewModel.sortBackupAvatars(item); }
    this.dataItems = item === undefined ? [] : [item];
    this.isUnlock = unlocked;
    this.fromHistory = fromHistory && item !== undefined;
    this.recordVersion++;
    this.message = '';
  }

  backToLive(uid: string): Promise<void> { return this.load(uid); }

  /** Windows RoleCombatView：借用/试用优先，其次品质、ElementName 枚举值和角色 ID。 */
  private static sortBackupAvatars(item: RoleCombatDataItem): void {
    const elements: string[] = ['None', 'Pyro', 'Hydro', 'Dendro', 'Electro', 'Cryo', '', 'Anemo', 'Geo'];
    item.detail.backupAvatars = item.detail.backupAvatars.slice().sort((left: RoleCombatAvatar, right: RoleCombatAvatar): number =>
      right.avatarType - left.avatarType || right.rarity - left.rarity ||
      elements.indexOf(right.element) - elements.indexOf(left.element) || right.avatarId - left.avatarId);
  }

  /** 当前档期回合数列表（有回合数据的） */
  rounds(): RoleCombatRoundData[] {
    const cur = this.current();
    if (cur === undefined) {
      return [];
    }
    return cur.detail.roundsData;
  }

}
