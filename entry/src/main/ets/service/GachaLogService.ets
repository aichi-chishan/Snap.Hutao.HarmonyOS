/**
 * GachaLogService.ets
 * 祈愿刷新流程：genAuthKey(SToken)→逐 gacha_type 分页拉取(size=20, end_id 游标)→去重合并写入→进度上报。
 * 手动 URL 兜底：解析 authkey 后走同一分页流程。防封：每页间 1~2s 随机延时；authkey 超时检测。
 */
import { ApiClient } from '../data/network/ApiClient';
import { ApiResponse } from '../model/ApiResponse';
import { GachaAuthApi, GachaAuthInfo } from '../data/network/GachaAuthApi';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { GachaRefreshPool, GachaRepo } from '../data/repo/GachaRepo';
import { GachaType } from '../model/GachaType';
import { GachaItem } from '../model/GachaItem';
import { GachaArchive } from '../model/GachaArchive';
import { RefreshControl, RefreshProgress, PoolOutcome, RecentGachaItem } from '../model/RefreshProgress';
import { User } from '../model/User';
import { UserService } from './UserService';
import { GachaItemIdentityService } from './GachaItemIdentityService';
import { RegionUtil, AppConstants, RetCodes } from '../common/Constants';
import { Logger } from '../common/Logger';

const TAG: string = 'GachaLogService';
const GACHA_HOST: string = 'https://public-operation-hk4e.mihoyo.com/gacha_info/api/getGachaLog';
const BEYOND_HOST: string = 'https://public-operation-hk4e.mihoyo.com/gacha_info/api/getBeyondGachaLog';
/** 千星奇域分页大小（对齐 Windows GachaLogTypedQueryOptions.BeyondSize） */
const BEYOND_PAGE_SIZE: number = 5;

export class RefreshResult {
  ok: boolean = false;
  message: string = '';
  fetchedCount: number = 0;
  uid: string = '';
}

export class GachaLogService {
  private static instance: GachaLogService = new GachaLogService();
  cancelRefresh(control: RefreshControl): void {
    control.cancelled = true;
    control.wake?.();
  }

  static getInstance(): GachaLogService {
    return GachaLogService.instance;
  }

  /**
   * SToken 自动鉴权刷新。
   * @param uid 拉取 UID（默认当前 UID）
   */
  async refreshByStoken(uid: string, onProgress: (p: RefreshProgress) => void, full: boolean = false,
    onlyTypes: number[] | undefined = undefined, control: RefreshControl = new RefreshControl()): Promise<RefreshResult> {
    const user: User | undefined = UserService.getInstance().getCurrentUser();
    if (user === undefined || user.stoken.length === 0) {
      const r: RefreshResult = new RefreshResult();
      r.ok = false;
      r.message = '请先登录并确保 Cookie 含 SToken';
      return r;
    }
    if (user.isOversea || RegionUtil.regionOfUid(uid).startsWith('os_')) {
      const result: RefreshResult = new RefreshResult();
      result.message = '上游不支持海外 SToken 祈愿鉴权，请使用游戏祈愿记录 URL 导入';
      return result;
    }
    const region: string = RegionUtil.regionOfUid(uid);
    const progress: RefreshProgress = new RefreshProgress();
    progress.running = true;
    progress.sourceText = 'SToken 自动鉴权';
    onProgress(progress.snapshot());
    progress.reportText = '正在生成 authkey...';
    onProgress(progress.snapshot());

    const authResp: ApiResponse = await GachaAuthApi.genAuthKey(uid, region, user.stokenCookie());
    if (!authResp.success || authResp.data === undefined) {
      progress.running = false;
      progress.error = authResp.userFriendlyMessage();
      onProgress(progress.snapshot());
      const r: RefreshResult = new RefreshResult();
      r.ok = false;
      r.message = progress.error;
      return r;
    }
    const authInfo: GachaAuthInfo = GachaAuthApi.parseAuthInfo(authResp.data);
    if (authInfo.authkey.length === 0) {
      progress.running = false;
      progress.error = '鉴权失败：未获取到 authkey';
      onProgress(progress.snapshot());
      const r: RefreshResult = new RefreshResult();
      r.ok = false;
      r.message = progress.error;
      return r;
    }
    return this.fetchAll(uid, authInfo, onProgress, progress, full, onlyTypes, control);
  }

  /**
   * 手动 URL 兜底导入。
   */
  async importByUrl(url: string, uid: string, onProgress: (p: RefreshProgress) => void, full: boolean = false,
    onlyTypes: number[] | undefined = undefined, control: RefreshControl = new RefreshControl()): Promise<RefreshResult> {
    const authInfo: GachaAuthInfo | undefined = GachaAuthApi.parseAuthFromUrl(url);
    if (authInfo === undefined) {
      const r: RefreshResult = new RefreshResult();
      r.ok = false;
      r.message = 'URL 中未解析到有效 authkey';
      return r;
    }
    const progress: RefreshProgress = new RefreshProgress();
    progress.running = true;
    progress.sourceText = '祈愿链接';
    onProgress(progress.snapshot());
    return this.fetchAll('', authInfo, onProgress, progress, full, onlyTypes, control);
  }

  private async fetchAll(expectedUid: string, authInfo: GachaAuthInfo,
    onProgress: (p: RefreshProgress) => void, progress: RefreshProgress, full: boolean,
    onlyTypes: number[] | undefined, control: RefreshControl): Promise<RefreshResult> {
    let archive: GachaArchive | undefined = undefined;
    const restoreVersion: number = DatabaseRestoreState.version();
    let actualUid: string = '';
    let totalInserted: number = 0;
    let failure: string = '';
    const allTypes: number[] = onlyTypes !== undefined && onlyTypes.length > 0
      ? onlyTypes.slice()
      : GachaType.QUERY_ORDER;
    let stored: Map<number, GachaRefreshPool> = new Map<number, GachaRefreshPool>();
    const check: () => void = (): void => {
      if (control.cancelled) { throw new Error('已取消刷新'); }
      if (!DatabaseRestoreState.current(restoreVersion)) { throw new Error('祈愿档案已变更'); }
    };
    for (const gachaType of allTypes) {
      if (control.cancelled) { failure = '已取消刷新'; break; }
      if (!DatabaseRestoreState.current(restoreVersion)) { failure = '祈愿档案已变更'; break; }
      const isBeyond: boolean = GachaType.isBeyond(gachaType);
      const poolName: string = GachaType.nameOf(gachaType);
      // UX07 池级明细：新增/跳过重复/失败原因逐池可辨
      const outcome: PoolOutcome = new PoolOutcome();
      outcome.gachaType = gachaType;
      outcome.name = poolName;
      progress.pools.push(outcome);
      progress.currentPoolType = gachaType;
      progress.currentPoolName = poolName;
      progress.pageNumber = 0;
      progress.recentItems = [];
      progress.fetchedCount = totalInserted;
      progress.reportText = `正在拉取：${poolName}`;
      onProgress(progress.snapshot());
      try {
        let boundary: GachaRefreshPool | undefined = stored.get(gachaType);
        const fresh: GachaItem[] = [];
        const fetchedRecords: Map<string, GachaItem> = new Map<string, GachaItem>();
        let endId: string = '0';
        // 本池是否已成功取到至少一条记录（用于区分正常尾页空与首页即空）
        let poolFetchedAny: boolean = false;
        let complete: boolean = false;
        const pageSize: number = isBeyond ? BEYOND_PAGE_SIZE : AppConstants.GACHA_PAGE_SIZE;
        for (let page: number = 0; page < 999; page++) {
          if (control.cancelled) {
            failure = '已取消刷新';
            break;
          }
          const resp: ApiResponse = await this.fetchPage(authInfo, gachaType, endId, isBeyond, control);
          if (control.cancelled) { failure = '已取消刷新'; break; }
          if (!DatabaseRestoreState.current(restoreVersion)) { failure = '祈愿档案已变更'; break; }
          if (!resp.success) {
            Logger.warn(TAG, `wish request failed pool=${gachaType} page=${page + 1} retcode=${resp.retcode}`);
            failure = `${poolName}：${GachaAuthApiError(resp)}`;
            break;
          }
          let items: GachaItem[];
          try {
            items = this.parseList(resp.data, isBeyond);
          } catch (error) {
            failure = `${poolName}：${(error as Error).message}，未保存本页`;
            break;
          }
          if (items.length === 0) {
            complete = true;
            // 空页可能是合法空池（新号/从未抽过的池），不中断后续池；仅首页即空时告警，
            // 最终全程 0 拉取时在汇总文案中明确提示可能的鉴权问题（不再静默报“完成”）
            if (page === 0 && !poolFetchedAny) {
              Logger.warn(TAG, `wish empty first page pool=${gachaType} lang=${authInfo.lang}`);
            }
            break;
          }
          poolFetchedAny = true;
          // 响应UID是唯一归档依据。手工URL不借用已登录账号UID。
          const pageUid: string = items[0].uid;
          if (!/^[1-9][0-9]{8,9}$/.test(pageUid)
            || (expectedUid.length > 0 && pageUid !== expectedUid)
            || (actualUid.length > 0 && pageUid !== actualUid)
            || items.some((item: GachaItem): boolean => item.uid !== pageUid)) {
            failure = `${poolName}：接口 UID 与归档不一致，未保存本页`;
            break;
          }
          if (items.some((item: GachaItem): boolean => GachaType.queryTypeOf(item.gachaType) !== gachaType)) {
            failure = `${poolName}：接口记录不属于请求卡池，未保存本页`;
            break;
          }
          if (actualUid.length === 0) {
            actualUid = pageUid;
            progress.uid = pageUid;
            archive = await GachaRepo.findArchive(actualUid);
            if (archive !== undefined && !full) {
              stored = await GachaRepo.refreshPools(archive, allTypes, check);
              boundary = stored.get(gachaType);
            }
          }
          check();
          await GachaItemIdentityService.resolveMissing(items, authInfo.lang);
          check();
          // Resolve older localized rows only if this response actually overlaps them.
          if (boundary !== undefined) {
            const missing: GachaItem[] = [];
            for (const item of items) {
              const prior: GachaItem | undefined = boundary.records.get(GachaItem.recordKey(item));
              if (prior !== undefined && prior.itemId === 0) { missing.push(prior); }
            }
            if (missing.length > 0) {
              await GachaItemIdentityService.resolveMissing(missing);
              check();
            }
          }
          // 元数据尚未收录新物品时明确报错（对齐 Windows f008b42f9），不静默落库 itemId=0
          const unresolved: GachaItem | undefined = items.find((item: GachaItem): boolean =>
            GachaType.isStandard(GachaType.queryTypeOf(item.gachaType)) && item.itemId <= 0);
          if (unresolved !== undefined) {
            failure = `${poolName}：祈愿物品“${unresolved.name}”的元数据尚未更新，请稍后重试，未保存本页`;
            Logger.warn(TAG, `wish item metadata missing pool=${gachaType} name=${unresolved.name}`);
            break;
          }
          let reachedWatermark: boolean = false;
          const pageItems: GachaItem[] = [];
          for (const item of items) {
            const key: string = GachaItem.recordKey(item);
            const fetched: GachaItem | undefined = fetchedRecords.get(key);
            if (fetched !== undefined) {
              fetchedRecords.set(key, GachaItem.mergeRecord(fetched, item, `UID ${pageUid}`));
              continue;
            }
            fetchedRecords.set(key, item);
            if (boundary !== undefined && GachaItem.compareIds(item.gachaId, boundary.newest) <= 0) {
              reachedWatermark = true;
              const existing: GachaItem | undefined = boundary.records.get(key);
              if (existing !== undefined) {
                GachaItem.mergeRecord(existing, item, `UID ${pageUid}`);
              }
              // 库外旧记录（水位外）同样计入跳过数，避免 0 新增静默成功不可见
              outcome.duplicates++;
              continue;
            }
            pageItems.push(item);
          }
          const invalid: GachaItem | undefined = pageItems.find(
            (item: GachaItem): boolean => !Number.isSafeInteger(item.itemId) || item.itemId <= 0);
          if (invalid !== undefined) {
            failure = `${poolName}：记录 ${invalid.gachaId} 的物品 ID（item_id=${invalid.itemId}）无法确定，未保存本页`;
            break;
          }
          if (control.cancelled) {
            failure = '已取消刷新';
            break;
          }
          if (!DatabaseRestoreState.current(restoreVersion)) { failure = '祈愿档案已变更'; break; }
          const next: string = items[items.length - 1].gachaId;
          complete = reachedWatermark || items.length < pageSize;
          if (!complete && endId !== '0' && GachaItem.compareIds(next, endId) >= 0) {
            failure = `${poolName}：分页游标没有前进，已停止`;
            break;
          }
          const preview: RecentGachaItem[] = [];
          for (const item of pageItems) {
            fresh.push(item);
            if (preview.length >= pageSize) { continue; }
            const recent: RecentGachaItem = new RecentGachaItem();
            recent.recordId = item.gachaId;
            recent.itemId = item.itemId;
            recent.name = item.name;
            recent.itemType = item.itemType;
            recent.rank = item.rankType;
            recent.count = item.count;
            preview.push(recent);
          }
          progress.pageNumber = page + 1;
          progress.recentItems = preview;
          progress.fetchedCount = totalInserted + fresh.length;
          onProgress(progress.snapshot());
          if (complete || control.cancelled) { break; }
          endId = next;
          await this.delay(control);
        }
        // A partial prefix must never advance the newest stored ID past a missing page.
        if (control.cancelled) { failure = '已取消刷新'; }
        if (!complete && !failure) { failure = `${poolName}：未能完整读取祈愿记录`; }
        if (!DatabaseRestoreState.current(restoreVersion)) { failure = '祈愿档案已变更'; }
        if (failure) {
          outcome.failed = true;
          outcome.errorText = failure;
          break;
        }
        // Release this pool before opening the insertion transaction.
        stored.delete(gachaType);
        boundary = undefined;
        if (fresh.length > 0) {
          if (archive === undefined) { archive = await GachaRepo.getOrCreateArchive(actualUid); }
          if (control.cancelled) { throw new Error('已取消刷新'); }
          if (!DatabaseRestoreState.current(restoreVersion)) { throw new Error('祈愿档案已变更'); }
          for (const item of fresh) { item.archiveId = archive.id; }
          outcome.inserted = full ? await GachaRepo.replaceFetchedWindow(fresh, gachaType, archive.restoreVersion) :
            await GachaRepo.insertItems(fresh, archive.restoreVersion);
          totalInserted += outcome.inserted;
        }
        if (progress.pools.length < allTypes.length) { await this.delay(control); }
      } catch (error) {
        failure = `${poolName}：${(error as Error).message}`;
        outcome.failed = true;
        outcome.errorText = failure;
        Logger.warn(TAG, `wish refresh stopped pool=${gachaType}`);
        break;
      }
    }
    if (archive !== undefined && !control.cancelled && (!failure || totalInserted > 0) &&
      DatabaseRestoreState.current(restoreVersion)) {
      await GachaRepo.selectArchive(archive.id, archive.uid, archive.restoreVersion);
    }
    let totalDuplicates: number = 0;
    for (const outcome of progress.pools) {
      totalDuplicates += outcome.duplicates;
    }
    const result: RefreshResult = new RefreshResult();
    result.uid = actualUid;
    result.ok = failure.length === 0;
    result.fetchedCount = totalInserted;
    if (failure.length > 0) {
      result.message = `已保存 ${totalInserted} 条记录；${failure}`;
    } else if (totalInserted === 0 && totalDuplicates > 0) {
      result.message = `刷新完成：写入 0 条，跳过 ${totalDuplicates} 条已有记录（已是最新；若刚在游戏内祈愿请确认链接为最新后重试，或切换全量刷新）`;
    } else if (totalInserted === 0) {
      result.message = '刷新完成：写入 0 条记录（接口未返回新数据，请确认祈愿链接/authkey 后重试）';
    } else if (totalDuplicates > 0) {
      result.message = `刷新完成：写入 ${totalInserted} 条记录，跳过 ${totalDuplicates} 条已有记录`;
    } else {
      result.message = `刷新完成：写入 ${totalInserted} 条记录`;
    }
    progress.running = false;
    progress.done = result.ok;
    progress.cancelled = control.cancelled && !result.ok;
    progress.error = failure;
    progress.fetchedCount = totalInserted;
    progress.reportText = result.message;
    onProgress(progress.snapshot());
    return result;
  }

  private async fetchPage(authInfo: GachaAuthInfo, gachaType: number, endId: string, isBeyond: boolean,
    control: RefreshControl): Promise<ApiResponse> {
    const cnHost: string = isBeyond ? BEYOND_HOST : GACHA_HOST;
    const host: string = authInfo.isOversea
      ? cnHost.replace('public-operation-hk4e.mihoyo.com', 'public-operation-hk4e-sg.hoyoverse.com') : cnHost;
    const size: number = isBeyond ? BEYOND_PAGE_SIZE : AppConstants.GACHA_PAGE_SIZE;
    const url: string = `${host}?lang=${authInfo.lang}&auth_appid=${AppConstants.GACHA_AUTH_APPID}` +
      `&authkey=${encodeURIComponent(authInfo.authkey)}&authkey_ver=${authInfo.authkeyVer}` +
      `&sign_type=${authInfo.signType}&gacha_type=${gachaType}&size=${size}&end_id=${endId}`;
    const headers: Record<string, string> = { 'User-Agent': AppConstants.UA_MOBILE, 'Referer': 'https://webstatic.mihoyo.com/' };
    // 网络抖动/瞬时错误：单页最多重试 2 次（仅网络类错误重试；authkey 失效/风控不重试以免浪费时间）
    for (let attempt: number = 0; attempt < 3; attempt++) {
      if (control.cancelled) { throw new Error('已取消刷新'); }
      const resp: ApiResponse = await ApiClient.getInstance().get(url, headers);
      if (resp.success) {
        return resp;
      }
      // retcode == -2 由 ApiClient 网络异常归一化产生；HTTP 5xx 映射为 -1/-2 也重试
      if ((resp.retcode === -2 || resp.retcode === -1) && attempt < 2) {
        await this.delay(control);
        continue;
      }
      return resp;
    }
    throw new Error('祈愿请求重试已结束');
  }

  private parseList(data: Object | undefined, isBeyond: boolean = false): GachaItem[] {
    if (data === undefined || data === null || typeof data !== 'object' || Array.isArray(data)) {
      throw new Error('祈愿接口响应缺少有效数据');
    }
    const obj = data as Record<string, Object>;
    if (!Array.isArray(obj['list'])) { throw new Error('祈愿接口响应缺少记录列表'); }
    const list: Object[] = obj['list'] as Object[];
    const items: GachaItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const raw: Object = list[i];
      if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
        throw new Error(`第 ${i + 1} 条祈愿记录格式无效`);
      }
      const id: Object | undefined = (raw as Record<string, Object>)['id'];
      const cursor: string = String(id ?? '');
      if ((typeof id !== 'string' && typeof id !== 'number') || !/^[0-9]+$/.test(cursor) ||
        (typeof id === 'number' && !Number.isSafeInteger(id)) || GachaItem.compareIds(cursor, '0') <= 0 ||
        GachaItem.compareIds(cursor, GachaItem.MAX_SIGNED_ID) > 0) {
        throw new Error(`第 ${i + 1} 条祈愿记录 ID 无效`);
      }
      const item: GachaItem = GachaItem.fromServer(raw, isBeyond);
      item.gachaId = GachaItem.decimalId(item.gachaId);
      items.push(item);
    }
    return items;
  }

  private async delay(control: RefreshControl): Promise<void> {
    if (control.cancelled) { return; }
    const min: number = AppConstants.GACHA_DELAY_MIN;
    const max: number = AppConstants.GACHA_DELAY_MAX;
    const ms: number = min + Math.floor(Math.random() * (max - min));
    await new Promise<void>((resolve) => {
      const timer: number = setTimeout((): void => { control.wake = undefined; resolve(); }, ms);
      control.wake = (): void => { clearTimeout(timer); control.wake = undefined; resolve(); };
    });
  }
}

function GachaAuthApiError(resp: ApiResponse): string {
  if (resp.retcode === RetCodes.RISK_CONTROL) {
    return '被风控拦截，请稍后再试';
  }
  if (resp.retcode === -101 || resp.retcode === 10201 || resp.retcode === -100) {
    return 'authkey 已失效或超时，请重新刷新';
  }
  return resp.userFriendlyMessage();
}
