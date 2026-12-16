/**
 * GachaLogViewModel.ets
 * 祈愿记录页状态容器：归档管理、分池统计聚合、刷新进度、历史列表、手动 URL 导入命令。
 */
import { GachaLogService, RefreshResult } from '../service/GachaLogService';
import { GachaRepo } from '../data/repo/GachaRepo';
import { GachaType } from '../model/GachaType';
import { GachaArchive, GachaExportPhase, GachaExportProgress, GachaImportCancelled, GachaImportImpact, GachaImportProgress } from '../model/GachaArchive';
import { GachaItem } from '../model/GachaItem';
import { GachaHistorySnapshot, GachaStatistics, PoolStatistics } from '../model/GachaStatistics';
import { GachaStatisticsService } from '../service/GachaStatisticsService';
import { GachaEventIndex } from '../service/GachaEventIndex';
import { GachaItemIdentityService } from '../service/GachaItemIdentityService';
import { RefreshControl, RefreshProgress } from '../model/RefreshProgress';
import { WikiMetaService, GachaEventMeta, WikiAvatarMeta, WikiWeaponMeta } from '../service/WikiMetaService';
import { UigfImportJob } from '../service/UigfImportJob';
import { UigfService, UigfImportResult } from '../service/UigfService';
import { UigfImpactTotals, UigfImportPreparation, UigfImportPreview } from '../model/UigfImportPreparation';
import { Logger } from '../common/Logger';
import { GachaCollection, GachaCollectionService } from '../service/GachaCollectionService';
import { PreferencesStore } from '../data/prefs/PreferencesStore';

const TAG: string = 'GachaLogViewModel';
const HISTORY_ITEM_LIMIT: number = 100000;

/** 选中顺序用于导出，UID 索引用于可复用行。不在每次滚动时扫描全部已选档案。 */
export class UigfUidSelection {
  readonly uids: string[];
  readonly checked: Record<string, boolean> = {};

  constructor(uids: string[] = []) {
    this.uids = uids;
    for (const uid of uids) { this.checked[uid] = true; }
  }
}

@Observed
export class GachaLogViewModel {
  archives: GachaArchive[] = [];
  currentArchiveId: number = 0;
  /** 本地归档与登录账号是两个独立上下文。 */
  currentUid: string = '';
  gameAccountUid: string = '';
  writeStatus: GachaImportProgress | undefined = undefined;
  stoppingWrite: boolean = false;

  canCancelWrite(): boolean {
    return this.writeStatus !== undefined && !this.writeStatus.committing && !this.stoppingWrite;
  }

  cancelImportWrite(): void {
    if (this.canCancelWrite()) { this.stoppingWrite = true; }
  }

  exportStatus: GachaExportProgress | undefined = undefined;
  stoppingExport: boolean = false;

  canCancelExport(): boolean {
    return this.exportStatus !== undefined && this.exportStatus.phase !== GachaExportPhase.Saving && !this.stoppingExport;
  }

  cancelExport(): void {
    if (this.canCancelExport()) { this.stoppingExport = true; }
  }

  async prepareExportJson(current: () => boolean): Promise<string> {
    const generation: number = this.operationGeneration;
    const active = (): boolean => this.operationGeneration === generation && !this.stoppingExport && current();
    let nextReport: number = 0;
    return UigfService.getInstance().buildExportJson(this.exportUids.slice(), this.exportVersion, this.archives, active,
      (status: GachaExportProgress): void => {
        const now: number = Date.now();
        if (!active() || (status.phase !== GachaExportPhase.Checking && now < nextReport)) { return; }
        nextReport = now + 80;
        this.exportStatus = status;
      });
  }

  /** The picker or download library now owns the destination. Never interrupt an accepted write. */
  beginExportWrite(): void {
    const count: number = this.exportUids.length;
    this.exportStatus = new GachaExportProgress(GachaExportPhase.Saving, count, count);
  }

  finishExport(): void {
    this.exportStatus = undefined;
    this.stoppingExport = false;
    this.isTransferring = false;
  }

  isTransferring: boolean = false;
  importPreview: UigfImportPreview = new UigfImportPreview();
  importSelection: UigfUidSelection = new UigfUidSelection();
  exportSelection: UigfUidSelection = new UigfUidSelection();
  get importUids(): string[] { return this.importSelection.uids; }
  importTotals: UigfImpactTotals = new UigfImpactTotals();
  importRevision: number = 0;
  private importReviews: Map<string, GachaImportImpact> = new Map<string, GachaImportImpact>();

  set importUids(uids: string[]) {
    this.importSelection = new UigfUidSelection(uids);
    const totals: UigfImpactTotals = new UigfImpactTotals();
    for (const uid of uids) {
      const change: GachaImportImpact | undefined = this.importReviews.get(uid);
      if (!change || change.conflict) { totals.blocked++; continue; }
      totals.earlier += change.earlier;
      totals.missing += change.earlier + change.gaps;
      totals.present += change.present;
    }
    this.importTotals = totals;
  }
  get exportUids(): string[] { return this.exportSelection.uids; }
  set exportUids(uids: string[]) { this.exportSelection = new UigfUidSelection(uids); }
  exportVersion: string = 'v4.2';
  isPreparingImport: boolean = false;
  private importJob: UigfImportJob | undefined = undefined;
  private preparedImport: UigfImportPreparation | undefined = undefined;
  private importGeneration: number = 0;
  private loadGeneration: number = 0;
  private statsGeneration: number = 0;
  private itemsGeneration: number = 0;
  private operationGeneration: number = 0;
  /** 当前池 */
  currentPoolType: number = GachaType.AVATAR_EVENT;
  stats: GachaStatistics = new GachaStatistics();
  historySnapshot: GachaHistorySnapshot | undefined = undefined;
  /** 当前池历史列表（倒序） */
  items: GachaItem[] = [];
  progress: RefreshProgress = new RefreshProgress();
  private refreshControl: RefreshControl = new RefreshControl();
  isRefreshing: boolean = false;
  fullRefresh: boolean = false;

  cancelRefresh(): void {
    if (this.isRefreshing && !this.refreshControl.cancelled) {
      GachaLogService.getInstance().cancelRefresh(this.refreshControl);
    }
  }
  message: string = '';
  loaded: boolean = false;
  savedPendingRead: boolean = false;
  private retryArchiveUid: string = '';
  /** 进度更新回调（页面注入，用于强制刷新 UI） */
  onProgressChanged: (() => void) = () => {
  };

  /** 使旧页面/账号读取失效；网络任务仍占用忙碌锁，直到底层调用结束。 */
  invalidateRequests(): void {
    this.historySnapshot = undefined;
    this.savedPendingRead = false;
    this.retryArchiveUid = '';
    this.cancelExport();
    this.clearImport();
    this.exportUids = [];
    this.loadGeneration++;
    this.statsGeneration++;
    this.itemsGeneration++;
    this.operationGeneration++;
    if (this.isRefreshing) {
      this.cancelRefresh();
      // Service 会复用同一个进度对象；失效时断开引用，旧对象后续原地修改也不能泄漏到新页面。
      this.progress = new RefreshProgress();
      this.progress.reportText = '正在停止刷新，请稍后重试';
    }
  }

  /** 只读装载本地归档；登录/默认角色变更不会覆盖用户当前的离线选档。 */
  async load(uid: string, preferredArchiveUid: string = '', includeStats: boolean = true): Promise<void> {
    const accountUid: string = /^[1-9][0-9]{8,9}$/.test(uid) ? uid : '';
    if (accountUid !== this.gameAccountUid) { this.invalidateRequests(); }
    this.gameAccountUid = accountUid;
    this.historySnapshot = undefined;
    const generation: number = ++this.loadGeneration;
    this.statsGeneration++;
    this.itemsGeneration++;
    const requested: string = preferredArchiveUid || this.retryArchiveUid;
    this.loaded = false;
    try {
      await this.readArchive(generation, accountUid, requested, includeStats);
      if (generation !== this.loadGeneration) { return; }
      this.retryArchiveUid = '';
      this.savedPendingRead = false;
      this.loaded = true;
    } catch (error) {
      if (generation !== this.loadGeneration) { return; }
      // Retain only the desired identity for a read-only retry. No previous rows may survive a failed switch.
      this.retryArchiveUid = requested || this.currentUid;
      this.archives = [];
      this.currentArchiveId = 0;
      this.currentUid = '';
      this.historySnapshot = undefined;
      this.items = [];
      this.stats = new GachaStatistics();
      if (error instanceof Error) { throw error; }
      throw new Error('无法读取祈愿归档');
    }
  }

  private async readArchive(generation: number, accountUid: string, requested: string, includeStats: boolean): Promise<void> {
    const archives: GachaArchive[] = await GachaRepo.getAllArchives();
    if (generation !== this.loadGeneration) { return; }
    // 不展示历史版本留下的空 UID 归档，也不在只读装载时创建任何归档。
    this.archives = archives.filter((archive: GachaArchive): boolean =>
      archive.id > 0 && /^[1-9][0-9]{8,9}$/.test(archive.uid));
    let selected: GachaArchive | undefined = this.archives.find((archive: GachaArchive): boolean =>
      requested.length > 0 && archive.uid === requested);
    if (selected === undefined && this.currentUid.length > 0) {
      // 恢复备份后同一自增行号可能属于另一个 UID。本地档案的唯一标识是 UID。
      selected = this.archives.find((archive: GachaArchive): boolean => archive.uid === this.currentUid);
    }
    if (selected === undefined) {
      selected = this.archives.find((archive: GachaArchive): boolean => archive.isSelected);
    }
    if (selected === undefined) {
      selected = this.archives.find((archive: GachaArchive): boolean => archive.uid === accountUid);
    }
    if (selected === undefined && this.archives.length > 0) { selected = this.archives[0]; }
    if (this.currentArchiveId !== (selected?.id ?? 0) || this.currentUid !== (selected?.uid ?? '')) {
      this.stats = new GachaStatistics();
      this.items = [];
    }
    this.currentArchiveId = selected?.id ?? 0;
    this.currentUid = selected?.uid ?? '';
    if (includeStats) { await this.reloadStats(); }
  }

  /** Once a transaction has committed, failure to redisplay it must never offer to run it again. */
  private async reloadCommitted(requested: string = '', includeStats: boolean = true): Promise<void> {
    const operation: number = this.operationGeneration;
    try { await this.load(this.gameAccountUid, requested, includeStats); }
    catch (_) {
      if (operation !== this.operationGeneration) { return; }
      this.savedPendingRead = true;
      Logger.warn(TAG, 'saved wish archive awaiting display reload');
    }
  }

  /** 显式选档才更新本地选中标记；不改变网络账号，不创建归档。 */
  async selectArchive(id: number): Promise<void> {
    if (this.isRefreshing || this.isTransferring) { throw new Error('请等待当前操作完成'); }
    const archive: GachaArchive | undefined = this.archives.find((item: GachaArchive): boolean => item.id === id);
    if (archive === undefined) { throw new Error('所选祈愿档案不存在'); }
    this.clearImport();
    this.exportUids = [];
    this.isTransferring = true;
    const generation: number = ++this.loadGeneration;
    this.statsGeneration++;
    this.itemsGeneration++;
    try {
      await GachaRepo.selectArchive(id, archive.uid, archive.restoreVersion);
      if (generation !== this.loadGeneration) { return; }
      await this.load(this.gameAccountUid, archive.uid);
    } finally { this.isTransferring = false; }
  }

  singleExport(): boolean {
    return !this.exportVersion.startsWith('v4.');
  }

  changeExportVersion(version: string): void {
    if (this.isTransferring || this.isRefreshing || version === this.exportVersion) { return; }
    this.exportVersion = version;
    // Legacy formats have exactly one archive. Do not silently choose a role for the user.
    if (this.singleExport() && this.exportUids.length > 1) { this.exportUids = []; }
  }

  setAllUids(importing: boolean, checked: boolean): void {
    if (this.isTransferring || this.isRefreshing) { return; }
    if (importing) {
      this.importUids = checked ? this.importPreview.uids.slice() : [];
    } else {
      this.exportUids = checked && (!this.singleExport() || this.archives.length === 1)
        ? this.archives.map((archive: GachaArchive): string => archive.uid) : [];
    }
  }

  /** Remove only reviewed conflicts from the whole selection, including UIDs hidden by a search. */
  deselectImportConflicts(revision: number): void {
    if (this.isTransferring || this.isRefreshing || this.isPreparingImport || this.preparedImport === undefined ||
      revision !== this.importRevision || this.importTotals.blocked === 0) { return; }
    const kept: string[] = this.importUids.filter((uid: string): boolean => this.importReviews.get(uid)?.conflict !== true);
    if (kept.length !== this.importUids.length) { this.importUids = kept; }
  }

  chooseUigfUid(uid: string, checked: boolean, importing: boolean): void {
    if (this.isTransferring || this.isRefreshing) { return; }
    const available: boolean = importing ? this.importPreview.uids.includes(uid)
      : this.archives.some((archive: GachaArchive): boolean => archive.uid === uid);
    const selection: UigfUidSelection = importing ? this.importSelection : this.exportSelection;
    if (!available || (selection.checked[uid] === true) === checked) { return; }
    const current: string[] = selection.uids;
    if (!importing && checked && this.singleExport()) {
      this.exportUids = [uid];
      return;
    }
    const next: string[] = checked ? current.concat([uid]) : current.filter((value: string): boolean => value !== uid);
    if (importing) { this.importUids = next; } else { this.exportUids = next; }
  }

  /** Native preparation is cancellable and never adopts a stale owner's worker result. */
  async prepareImport(text: string): Promise<boolean> { return await this.prepareImportSource(text, false); }

  async prepareImportFile(uri: string): Promise<boolean> { return await this.prepareImportSource(uri, true); }

  private async compareImport(prepared: UigfImportPreparation, check: () => void, selection?: string[]): Promise<void> {
    const reviews: Map<string, GachaImportImpact> = await UigfService.getInstance().reviewImport(prepared, check);
    check();
    const preview: UigfImportPreview = prepared.preview();
    for (const archive of preview.archives) {
      const change: GachaImportImpact | undefined = reviews.get(archive.uid);
      if (change === undefined) { throw new Error('无法核对祈愿归档'); }
      archive.earlier = change.earlier;
      archive.missing = change.earlier + change.gaps;
      archive.present = change.present;
      archive.conflict = change.conflict;
    }
    this.importReviews = reviews;
    this.importPreview = preview;
    this.importUids = selection ?? preview.uids.slice();
    this.importRevision++;
  }

  private async prepareImportSource(source: string, isFile: boolean): Promise<boolean> {
    this.clearImport();
    const generation: number = this.importGeneration;
    const operation: number = this.operationGeneration;
    const job: UigfImportJob = new UigfImportJob();
    this.importJob = job;
    this.isPreparingImport = true;
    let prepared: UigfImportPreparation | undefined = undefined;
    try {
      const check = (): void => {
        if (generation !== this.importGeneration || operation !== this.operationGeneration) { throw new Error('UIGF 预览已失效'); }
      };
      prepared = await job.prepare(source, isFile, check);
      check();
      await this.compareImport(prepared, check);
      check();
      this.preparedImport = prepared;
      prepared = undefined;
      return true;
    } catch (e) {
      if (generation !== this.importGeneration || operation !== this.operationGeneration) { return false; }
      if (e instanceof Error) { throw e; }
      throw new Error('UIGF 处理失败，请重新选择文件');
    } finally {
      prepared?.dispose();
      if (this.importJob === job) { this.importJob = undefined; this.isPreparingImport = false; }
    }
  }

  clearImport(): void {
    this.importGeneration++;
    this.importJob?.cancel();
    this.importJob = undefined;
    this.isPreparingImport = false;
    this.writeStatus = undefined;
    this.stoppingWrite = false;
    this.preparedImport?.dispose();
    this.preparedImport = undefined;
    this.importReviews = new Map<string, GachaImportImpact>();
    this.importPreview = new UigfImportPreview();
    this.importUids = [];
  }

  async confirmImport(fillGaps: boolean = false, includeStats: boolean = true): Promise<UigfImportResult> {
    if (this.isRefreshing || this.isTransferring) { throw new Error('请等待当前操作完成'); }
    const prepared: UigfImportPreparation | undefined = this.preparedImport;
    if (prepared === undefined) { throw new Error('请先选择并预览 UIGF 文件'); }
    const generation: number = this.importGeneration;
    const operation: number = this.operationGeneration;
    const selection: string[] = this.importUids.slice();
    this.stoppingWrite = false;
    this.isTransferring = true;
    try {
      const check = (): void => {
        if (this.stoppingWrite) { throw new GachaImportCancelled(); }
        if (generation !== this.importGeneration || operation !== this.operationGeneration || prepared !== this.preparedImport) {
          throw new Error('UIGF 预览已失效，未写入数据');
        }
      };
      if (this.importTotals.blocked > 0) { throw new Error('所选归档存在冲突，请取消勾选后再导入'); }
      const result: UigfImportResult = await UigfService.getInstance().importPrepared(prepared, selection,
        check, fillGaps, this.importReviews, (status: GachaImportProgress): void => {
          check();
          this.writeStatus = status;
        });
      if (generation === this.importGeneration) { this.writeStatus = undefined; }
      if (result.reviewChanged) {
        check();
        await this.compareImport(prepared, check, selection);
        result.message = '本地数据已变化，未写入任何记录。请核对更新后的预览';
      }
      if (result.ok) {
        AppStorage.setOrCreate<number>('gachaDataVersion', Date.now());
        if (generation !== this.importGeneration || operation !== this.operationGeneration) { return result; }
        this.clearImport();
        await this.reloadCommitted(result.uid, includeStats);
      }
      return result;
    } finally {
      if (generation === this.importGeneration) { this.writeStatus = undefined; this.stoppingWrite = false; }
      this.isTransferring = false;
    }
  }

  /** 归档统计与选中的历史池无关。 */
  async selectPool(gachaType: number, includeHistory: boolean = true): Promise<void> {
    this.currentPoolType = gachaType;
    Logger.info(TAG, `selectPool -> ${GachaType.nameOf(gachaType)}(${gachaType})`);
    // 颂愿仅显示总览。切换时让旧页的明细读取失效，无需为隐藏的列表扫描大档案。
    if (!includeHistory) {
      this.itemsGeneration++;
      this.items = [];
      return;
    }
    await this.reloadItems();
  }

  private readOwner(): GachaArchive {
    const owner: GachaArchive | undefined = this.archives.find((row: GachaArchive): boolean =>
      row.id === this.currentArchiveId && row.uid === this.currentUid);
    if (!owner) { throw new Error('祈愿归档已变更，请刷新后重试'); }
    if (owner.restoreVersion !== undefined) { GachaRepo.requireVersion(owner.restoreVersion); }
    return owner;
  }

  /** Only a language refresh may reuse the current logical records. Writes and archive changes always read again. */
  async reloadStats(localeCurrent?: () => boolean, includePeriods: boolean = false): Promise<GachaHistorySnapshot | undefined> {
    const cached: GachaHistorySnapshot | undefined = localeCurrent ? this.historySnapshot : undefined;
    if (!localeCurrent) { this.historySnapshot = undefined; }
    const generation: number = ++this.statsGeneration;
    // A cancelled language refresh must not invalidate the user's pending pool selection.
    const itemsGeneration: number = localeCurrent ? this.itemsGeneration : ++this.itemsGeneration;
    const archiveId: number = this.currentArchiveId;
    const selectedPool: number = this.currentPoolType;
    const stats: GachaStatistics = new GachaStatistics();
    stats.revision = generation;
    stats.uid = this.currentUid;
    stats.archiveId = archiveId;
    if (archiveId <= 0) {
      this.stats = stats;
      this.items = [];
      return undefined;
    }
    const owner: GachaArchive = this.readOwner();
    const current: () => boolean = (): boolean => generation === this.statsGeneration &&
      archiveId === this.currentArchiveId && stats.uid === this.currentUid && (!localeCurrent || localeCurrent());
    let allItems: GachaItem[] | undefined = cached?.archiveId === archiveId && cached.uid === stats.uid &&
      cached.restoreVersion === owner.restoreVersion ? cached.allItems : undefined;
    if (!allItems) {
      let stored: GachaItem[];
      try {
        stored = await GachaRepo.getItemsByArchive(archiveId, (): void => {
          if (!current()) { throw new Error('Obsolete wish statistics read'); }
        }, undefined, owner.uid, owner.restoreVersion);
      } catch (error) {
        if (!current()) { return undefined; }
        throw error as Error;
      }
      if (!current()) { return undefined; }
      allItems = await GachaItemIdentityService.forDisplay(stored);
    }
    if (!current()) { return undefined; }
    const events: GachaEventMeta[] = await WikiMetaService.getGachaEvents();
    if (!current()) { return undefined; }
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
    if (!current()) { return undefined; }
    const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
    if (!current()) { return undefined; }
    if (owner.restoreVersion !== undefined) { GachaRepo.requireVersion(owner.restoreVersion); }
    const collection: GachaCollection = GachaCollectionService.count(allItems, avatars, weapons, events,
      PreferencesStore.getBool(PreferencesStore.KEY_GACHA_UNOBTAINED, false));

    const grouped: Map<number, GachaItem[]> = new Map<number, GachaItem[]>();
    for (const item of allItems) {
      const type: number = GachaType.queryTypeOf(item.gachaType);
      if (item.recordedRankType !== undefined && item.recordedRankType !== item.rankType) {
        if (GachaType.isBeyond(type)) { stats.adjustedBeyond++; } else { stats.adjustedWishes++; }
      }
      const group: GachaItem[] = grouped.get(type) ?? [];
      group.push(item);
      grouped.set(type, group);
    }
    const timezone: number = UigfService.timezoneOfUid(stats.uid);
    const schedule: GachaEventIndex = new GachaEventIndex(events, timezone);
    for (const type of GachaType.QUERY_ORDER.concat(GachaType.BEYOND_ORDER)) {
      const pool: PoolStatistics = GachaStatisticsService.buildIndexedPool(grouped.get(type) ?? [], type, schedule);
      if (GachaType.isStandard(type)) { stats.totalPulls += pool.totalCount; }
      stats.pools.push(pool);
    }
    stats.avatars = collection.avatars;
    stats.weapons = collection.weapons;
    const snapshot: GachaHistorySnapshot = new GachaHistorySnapshot(archiveId, stats.uid, allItems, HISTORY_ITEM_LIMIT,
      owner.restoreVersion);
    const history: GachaItem[] = grouped.get(selectedPool) ?? (GachaType.queryTypeOf(selectedPool) === selectedPool
      ? [] : allItems.filter((item: GachaItem): boolean => item.gachaType === selectedPool));
    snapshot.cachePool(selectedPool, history);
    for (const pool of stats.pools) {
      snapshot.cachePool(pool.gachaType, grouped.get(pool.gachaType) ?? []);
    }
    this.historySnapshot = snapshot;
    this.stats = stats;
    if (this.ownsHistoryRead(itemsGeneration, archiveId, stats.uid, selectedPool)) {
      if (localeCurrent) { this.itemsGeneration++; }
      this.items = snapshot.itemsFor(selectedPool) ?? [];
    }
    // Only the caller building the visible period list gets the full array. Keep the shared cache bounded.
    return includePeriods && !snapshot.allItems
      ? new GachaHistorySnapshot(archiveId, stats.uid, allItems, allItems.length, owner.restoreVersion) : snapshot;
  }

  adjustedRanks(beyond: boolean): number {
    if (this.stats.archiveId !== this.currentArchiveId || this.stats.uid !== this.currentUid) { return 0; }
    return beyond ? this.stats.adjustedBeyond : this.stats.adjustedWishes;
  }

  private ownsHistoryRead(generation: number, archiveId: number, uid: string, pool: number): boolean {
    return generation === this.itemsGeneration && archiveId === this.currentArchiveId &&
      uid === this.currentUid && pool === this.currentPoolType;
  }

  /** 重载当前池历史；旧选档/旧池结果不能覆盖新上下文。 */
  async reloadItems(): Promise<void> {
    const generation: number = ++this.itemsGeneration;
    const archiveId: number = this.currentArchiveId;
    const uid: string = this.currentUid;
    const pool: number = this.currentPoolType;
    if (archiveId <= 0) { this.items = []; return; }
    const current = (): boolean => this.ownsHistoryRead(generation, archiveId, uid, pool);
    try {
      const owner: GachaArchive = this.readOwner();
      const snapshot: GachaHistorySnapshot | undefined = this.historySnapshot;
      const cached: GachaItem[] | undefined = snapshot?.archiveId === archiveId && snapshot.uid === uid &&
        snapshot.restoreVersion === owner.restoreVersion ? snapshot.itemsFor(pool) : undefined;
      if (cached !== undefined) { this.items = cached; return; }
      this.items = [];
      const stored: GachaItem[] = await GachaRepo.getItems(archiveId, pool, HISTORY_ITEM_LIMIT, 0, owner, (): void => {
        if (!current()) { throw new Error('Obsolete wish history read'); }
      });
      if (!current()) { return; }
      const items: GachaItem[] = await GachaItemIdentityService.forDisplay(stored);
      if (!current()) { return; }
      if (owner.restoreVersion !== undefined) { GachaRepo.requireVersion(owner.restoreVersion); }
      this.items = items;
    } catch (error) {
      if (current()) {
        this.items = [];
        if (error instanceof Error) { throw error; }
        throw new Error('读取祈愿明细失败');
      }
    }
  }

  /** 自动鉴权仅针对登录账号 UID，绝不借用离线选档 UID。onlyTypes 限定池（失败池单项重试）。 */
  async refresh(onlyTypes: number[] | undefined = undefined): Promise<boolean> {
    if (this.isRefreshing || this.isTransferring) { return false; }
    if (this.gameAccountUid.length === 0) {
      this.message = '请先登录并选择默认 UID';
      return false;
    }
    const uid: string = this.gameAccountUid;
    const operation: number = ++this.operationGeneration;
    this.isRefreshing = true;
    this.progress = new RefreshProgress();
    this.refreshControl = new RefreshControl();
    try {
      const result: RefreshResult = await GachaLogService.getInstance()
        .refreshByStoken(uid, (p: RefreshProgress) => {
          if (operation !== this.operationGeneration) { return; }
          this.progress = p;
          this.onProgressChanged();
        }, this.fullRefresh, onlyTypes, this.refreshControl);
      // 已发生的持久化变更仍需通知其它页面，但不能恢复过期的页面状态。
      if (result.ok || result.fetchedCount > 0) { AppStorage.setOrCreate<number>('gachaDataVersion', Date.now()); }
      if (operation !== this.operationGeneration) { return false; }
      this.message = result.message;
      if (result.ok || result.fetchedCount > 0) { await this.reloadCommitted(); }
      return operation === this.operationGeneration && result.ok;
    } catch (e) {
      if (operation === this.operationGeneration) {
        this.message = (e as Error).message;
        Logger.warn(TAG, 'wish refresh did not finish');
      }
      return false;
    } finally { this.isRefreshing = false; }
  }

  /** URL 自带鉴权；归属由服务端响应校验，不能借用选档或登录账号。 */
  async importByUrl(url: string, onlyTypes: number[] | undefined = undefined): Promise<boolean> {
    if (this.isRefreshing || this.isTransferring) { return false; }
    const operation: number = ++this.operationGeneration;
    this.isRefreshing = true;
    this.progress = new RefreshProgress();
    this.refreshControl = new RefreshControl();
    try {
      const result: RefreshResult = await GachaLogService.getInstance()
        .importByUrl(url, '', (p: RefreshProgress) => {
          if (operation !== this.operationGeneration) { return; }
          this.progress = p;
          this.onProgressChanged();
        }, this.fullRefresh, onlyTypes, this.refreshControl);
      if (result.ok || result.fetchedCount > 0) { AppStorage.setOrCreate<number>('gachaDataVersion', Date.now()); }
      if (operation !== this.operationGeneration) { return false; }
      this.message = result.message;
      if (result.ok || result.fetchedCount > 0) { await this.reloadCommitted(result.uid); }
      return operation === this.operationGeneration && result.ok;
    } catch (e) {
      if (operation === this.operationGeneration) { this.message = (e as Error).message; }
      return false;
    } finally { this.isRefreshing = false; }
  }

  /** 删除后的装载仍然只读；不因登录 UID 重新创建已删除归档。 */
  async deleteCurrentArchive(reviewed?: GachaArchive): Promise<void> {
    if (this.isRefreshing || this.isTransferring) { throw new Error('请等待当前操作完成'); }
    const archiveId: number = this.currentArchiveId;
    if (archiveId <= 0) { return; }
    const target: GachaArchive | undefined = this.archives.find((row: GachaArchive): boolean =>
      row.id === archiveId && row.uid === this.currentUid);
    if (!target || (reviewed && (target.id !== reviewed.id || target.uid !== reviewed.uid ||
      target.restoreVersion !== reviewed.restoreVersion))) { throw new Error('祈愿归档已变更，请刷新后重试'); }
    const operation: number = ++this.operationGeneration;
    this.isTransferring = true;
    try {
      await GachaRepo.deleteArchive(archiveId, target.uid, target.restoreVersion);
      AppStorage.setOrCreate<number>('gachaDataVersion', Date.now());
      if (operation !== this.operationGeneration) { return; }
      await this.reloadCommitted();
    } finally { this.isTransferring = false; }
  }
}
