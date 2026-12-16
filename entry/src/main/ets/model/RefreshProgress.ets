/**
 * RefreshProgress.ets
 * 祈愿刷新进度状态（供 Service → ViewModel → UI 传递）。
 */
/** A handle belongs to one invocation. A second window cannot reset or cancel it. */
export class RefreshControl {
  cancelled: boolean = false;
  wake: (() => void) | undefined = undefined;
}

export class RefreshProgress {
  running: boolean = false;
  currentPoolName: string = '';
  currentPoolType: number = 0;
  pageNumber: number = 0;
  cancelled: boolean = false;
  fetchedCount: number = 0;
  reportText: string = '';
  done: boolean = false;
  error: string = '';
  /** One verified response page in server order. Entries are immutable after publication. */
  recentItems: RecentGachaItem[] = [];
  /** 本次刷新来源（'SToken 自动鉴权' / '祈愿链接'；结果摘要卡用） */
  sourceText: string = '';
  /** 本次刷新归属 UID（服务端响应校验后回填；结果摘要卡用） */
  uid: string = '';
  /** 各池结果明细（UX07：新增/重复/失败分列，部分成功可见） */
  pools: PoolOutcome[] = [];

  /** The live accumulator never crosses the UI boundary. Outcome rows keep changing until commit. */
  snapshot(): RefreshProgress {
    const copy: RefreshProgress = new RefreshProgress();
    copy.running = this.running;
    copy.currentPoolName = this.currentPoolName;
    copy.currentPoolType = this.currentPoolType;
    copy.pageNumber = this.pageNumber;
    copy.cancelled = this.cancelled;
    copy.fetchedCount = this.fetchedCount;
    copy.reportText = this.reportText;
    copy.done = this.done;
    copy.error = this.error;
    copy.recentItems = this.recentItems.slice();
    copy.sourceText = this.sourceText;
    copy.uid = this.uid;
    copy.pools = this.pools.map((row: PoolOutcome): PoolOutcome => row.snapshot());
    return copy;
  }

  /** 是否有可展示的池级结果（刷新至少开始过一个池） */
  hasPoolResults(): boolean {
    return this.pools.length > 0;
  }
}

/** 单池刷新结果（UX07 闭环明细：新增写入/跳过重复/失败原因） */
export class PoolOutcome {
  gachaType: number = 0;
  name: string = '';
  /** 新写入记录数 */
  inserted: number = 0;
  /** 增量模式下跳过的已有记录数 */
  duplicates: number = 0;
  /** 本池是否失败/取消（后续池未尝试） */
  failed: boolean = false;
  /** 失败/取消原因（failed 时非空） */
  errorText: string = '';

  snapshot(): PoolOutcome {
    const copy: PoolOutcome = new PoolOutcome();
    copy.gachaType = this.gachaType;
    copy.name = this.name;
    copy.inserted = this.inserted;
    copy.duplicates = this.duplicates;
    copy.failed = this.failed;
    copy.errorText = this.errorText;
    return copy;
  }
}

/** 刷新进度中的单条新记录（头像流条目） */
export class RecentGachaItem {
  recordId: string = '';
  itemId: number = 0;
  name: string = '';
  itemType: string = '';
  rank: number = 0;
  count: number = 1;
}

/** Render-only projection. No account identity, raw URL or network error is passed to the modal. */
export class WishPreviewItem {
  key: string = '';
  category: string = '';
  icon: string = '';
  title: string = '';
  initial: string = '';
  rank: number = 0;
  count: number = 1;
}

export class WishRefreshFrame {
  ticket: number = 0;
  pool: number = 0;
  page: number = 0;
  stage: string = 'loading';
  saved: number = 0;
  full: boolean = false;
  manual: boolean = false;
  failure: string = '';
  items: WishPreviewItem[] = [];
}
