import { InterchangeJson, InterchangeSource } from './InterchangeJson';

/**
 * AchievementData.ets
 * 成就系统数据模型（对齐 Windows 版成就页 + UIAF v1.1 互通格式）。
 * 元数据：官方 Snap.Metadata（metadata/Achievement.json + AchievementGoal.json，含进度目标）；
 * paimon-moe 社区数据集（achievement_zh.json）仅作缺失兜底。
 */

/** 单条成就元数据 */
export class AchievementEntry {
  id: number = 0;
  name: string = '';
  canonicalName: string = '';
  desc: string = '';
  /** 多次累计目标来自官方元数据。0 表示单次目标或无明确上限。 */
  targetProgress: number = 0;
  /** 原石奖励 */
  reward: number = 0;
  /** 加入版本 */
  ver: string = '';
  /** 多阶段组标识（同组阶段共享名字，如"动物园大亨"1/30/300 只） */
  groupKey: string = '';
  /** 组内阶段序号（0 起） */
  stageIndex: number = 0;
  /** 官方元数据：前一阶段 id（0=组首，用于 PreviousId 链聚合） */
  previousId: number = 0;
  /** 官方元数据：所属分类 Goal */
  goalId: number = 0;
  /** 官方元数据：条目顺序 */
  order: number = 0;
  /** 组首条目顺序（组间排序用） */
  groupOrder: number = 0;
  /** 官方 IsDailyQuest 或社区明确 commissions 标签；不从标题/描述猜测。 */
  isDailyQuest: boolean = false;
  dailyQuestKnown: boolean = false;
}

/** 成就分类 */
export class AchievementCategory {
  id: number = 0;
  name: string = '';
  canonicalName: string = '';
  /** 分类图标名（UI_AchievementIcon_*；paimon 分类按顺序映射到已有图标池） */
  icon: string = '';
  entries: AchievementEntry[] = [];
}

/** 成就档案（多存档） */
export class AchievementArchive {
  id: number = 0;
  name: string = '';
  createdAt: number = 0;
  isSelected: boolean = false;
  /** Identity of the database that supplied this header. Never persisted or exported. */
  restoreVersion: number | undefined = undefined;
}

export class AchievementRestoreConflict extends Error {
  readonly restoring: boolean;

  constructor(restoring: boolean) {
    super(restoring ? '正在还原备份，请稍后重试' : '成就档案已变更，请刷新后重试');
    this.restoring = restoring;
  }
}

/** 档案内成就记录（保留未完成进度，不能用是否有记录判断完成） */
export class AchievementRecord {
  archiveId: number = 0;
  achId: number = 0;
  /** 实际进度，如 30/40 的 30；0 也可能是已完成但进度未知 */
  current: number = 0;
  /** UIAF：-1=未识别、0=无效、1=未完成、2=已完成、3=奖励已领取 */
  status: number = 1;
  /** 完成时间戳（秒） */
  timestamp: number = 0;

  static isDone(record: AchievementRecord | undefined): boolean {
    return record !== undefined && record.status >= 2;
  }
}

/** A reviewed absence is distinct from an unchecked one-shot write. Versions are never exported to UIAF. */
export class AchievementCompletion {
  readonly version: number;
  readonly record: AchievementRecord | undefined;
  readonly restoreVersion: number | undefined;

  constructor(version: number, record?: AchievementRecord, restoreVersion?: number) {
    this.version = version;
    this.record = record;
    this.restoreVersion = restoreVersion;
  }
}

/** 对齐 Windows ImportStrategy：Lazy 保留已有项；Aggressive 更新同 ID；Overwrite 替换全部。 */
export enum UiafImportStrategy {
  Lazy = 0,
  Aggressive = 1,
  Overwrite = 2,
}

export class UiafItem {
  id: number = 0;
  timestamp: number = 0;
  current: number = 0;
  status: number = 1;
}

export class UiafInfo {
  export_app: string = '';
  export_app_version: string = '';
  export_timestamp: number = 0;
  uiaf_version: string = 'v1.1';
}

export class UiafExportRoot {
  info: UiafInfo = new UiafInfo();
  list: UiafItem[] = [];
}

/** Short, display-only source fields. Do not accept an archive identifier from the document. */
export class UiafSource extends InterchangeSource {
  constructor() {
    super();
    this.version = 'v1.1';
  }
}

/** Native taskpool transfers simple fields and a flat buffer. No local archive identifiers. */
export class UiafTransfer {
  source: UiafSource = new UiafSource();
  rows: ArrayBuffer = new ArrayBuffer(0);
}

/** Processed input rows include skipped records. Only the final transaction commit makes changes durable. */
export class UiafWriteProgress {
  readonly processed: number;
  readonly total: number;
  readonly committing: boolean;

  constructor(processed: number, total: number, committing: boolean = false) {
    this.processed = processed;
    this.total = total;
    this.committing = committing;
  }
}

export class UiafChanges {
  fileCount: number = 0;
  mergedDone: number = 0;
  mergedTotal: number = 0;
  visibleDone: number = 0;
  visibleTotal: number = 0;
  unknownCount: number = 0;
  added: number = 0;
  updated: number = 0;
  removed: number = 0;
  regressed: number = 0;

  static equal(a: AchievementRecord | undefined, b: AchievementRecord | undefined): boolean {
    if (a === undefined || b === undefined) { return a === b; }
    return a.achId === b.achId && a.current === b.current && a.timestamp === b.timestamp && a.status === b.status;
  }

  describe(existing: Map<number, AchievementRecord>, incoming: AchievementRecord[], strategy: UiafImportStrategy,
    known?: Set<number>): void {
    const counts: UiafCounts = new UiafCounts(existing, known);
    for (const row of incoming) { counts.add(row); }
    counts.project(strategy, this);
  }
}

/** Count the file once. Switching strategies never reparses the document or rereads the archive. */
export class UiafCounts {
  private existing: Map<number, AchievementRecord>;
  private known: Set<number> | undefined;
  private fileCount: number = 0;
  private unknown: number = 0;
  private added: number = 0;
  private updated: number = 0;
  private regressed: number = 0;
  private existingDone: number = 0;
  private existingVisible: number = 0;
  private addedDone: number = 0;
  private addedVisible: number = 0;
  private fileDone: number = 0;
  private fileVisible: number = 0;
  private delta: number = 0;
  private visibleDelta: number = 0;

  constructor(existing: Map<number, AchievementRecord>, known?: Set<number>) {
    this.existing = existing;
    this.known = known;
    existing.forEach((row: AchievementRecord): void => {
      if (AchievementRecord.isDone(row)) {
        this.existingDone++;
        if (!known || known.has(row.achId)) { this.existingVisible++; }
      }
    });
  }

  add(row: AchievementRecord): void {
    this.fileCount++;
    const visible: boolean = !this.known || this.known.has(row.achId);
    if (!visible) { this.unknown++; }
    const done: boolean = AchievementRecord.isDone(row);
    if (done) {
      this.fileDone++;
      if (visible) { this.fileVisible++; }
    }
    const old: AchievementRecord | undefined = this.existing.get(row.achId);
    if (!old) {
      this.added++;
      if (done) {
        this.addedDone++;
        if (visible) { this.addedVisible++; }
      }
    } else if (!UiafChanges.equal(old, row)) {
      this.updated++;
      const change: number = Number(done) - Number(AchievementRecord.isDone(old));
      if (change < 0) { this.regressed++; }
      this.delta += change;
      if (visible) { this.visibleDelta += change; }
    }
  }

  project(strategy: UiafImportStrategy, result: UiafChanges): void {
    const lazy: boolean = strategy === UiafImportStrategy.Lazy;
    const replace: boolean = strategy === UiafImportStrategy.Overwrite;
    result.fileCount = this.fileCount;
    result.unknownCount = this.unknown;
    result.added = this.added;
    result.updated = lazy ? 0 : this.updated;
    result.removed = replace ? this.existing.size + this.added - this.fileCount : 0;
    result.regressed = lazy ? 0 : this.regressed;
    result.mergedTotal = this.existing.size + this.added - result.removed;
    result.mergedDone = replace ? this.fileDone : this.existingDone + this.addedDone + (lazy ? 0 : this.delta);
    result.visibleTotal = this.known?.size ?? result.mergedTotal;
    result.visibleDone = replace ? this.fileVisible : this.existingVisible + this.addedVisible + (lazy ? 0 : this.visibleDelta);
  }
}

/** Only source labels and counters reach ArkUI. */
export class UiafReview {
  source: UiafSource = new UiafSource();
  archiveName: string = '';
  lazy: UiafChanges = new UiafChanges();
  aggressive: UiafChanges = new UiafChanges();
  overwrite: UiafChanges = new UiafChanges();

  forStrategy(strategy: UiafImportStrategy): UiafChanges {
    if (strategy === UiafImportStrategy.Lazy) { return this.lazy; }
    if (strategy === UiafImportStrategy.Aggressive) { return this.aggressive; }
    if (strategy === UiafImportStrategy.Overwrite) { return this.overwrite; }
    throw new Error('未知导入策略');
  }
}

/** 无平台依赖的 UIAF 编解码，完整验证后才允许写入数据库。 */
export class UiafCodec {
  static readonly MAX_BYTES: number = 32 * 1024 * 1024;

  private static integer(value: Object, label: string, min: number, max: number, allowString: boolean = false): number {
    const numeric: Object = allowString && typeof value === 'string' && /^-?\d+$/.test(value) ? Number(value) : value;
    if (typeof numeric !== 'number' || !Number.isSafeInteger(numeric) || numeric < min || numeric > max) {
      throw new Error(`${label} 必须是 ${min} 到 ${max} 之间的整数`);
    }
    return numeric;
  }

  private static field(raw: string | undefined, label: string, min: number, max: number,
    allowString: boolean = true): number {
    if (raw !== undefined) {
      if (/^-?\d+$/.test(raw)) { return UiafCodec.integer(Number(raw), label, min, max); }
      if (allowString && raw.startsWith('"')) {
        return UiafCodec.integer(JSON.parse(raw) as Object, label, min, max, true);
      }
    }
    throw new Error(`${label} 必须是整数`);
  }

  private static displayField(value: string | undefined): string {
    if (value === undefined || value === 'null') { return ''; }
    return InterchangeSource.label(JSON.parse(value) as Object);
  }

  static parse(text: string, archiveId: number, check?: () => void, source?: UiafSource): AchievementRecord[] {
    if (!text || text.length > UiafCodec.MAX_BYTES || InterchangeJson.byteLength(text) > UiafCodec.MAX_BYTES) {
      throw new Error('UIAF 文件为空或超过 32 MiB');
    }
    check?.();
    try { JSON.parse(text); } catch (_) { throw new Error('UIAF JSON 语法无效'); }
    // Reject duplicate list, ID and progress fields before any destructive action is presented.
    const root: Map<string, string> = InterchangeJson.fields(text);
    const info: Map<string, string> = InterchangeJson.fields(root.get('info') ?? '');
    const version: string = info.get('uiaf_version') ?? '';
    if (!version || JSON.parse(version) !== 'v1.1') { throw new Error('仅支持 UIAF v1.1，请先转换文件版本'); }
    for (const key of ['export_app', 'export_app_version']) {
      const value: string | undefined = info.get(key);
      if (value !== undefined && value !== 'null' && !value.startsWith('"')) {
        throw new Error(`info.${key} 必须是字符串`);
      }
    }
    const exported: string | undefined = info.get('export_timestamp');
    const timestamp: number | undefined = exported === undefined || exported === 'null'
      ? undefined : UiafCodec.field(exported, 'info.export_timestamp', -62135596800, 253402300799);
    if (source !== undefined) {
      source.app = UiafCodec.displayField(info.get('export_app'));
      source.appVersion = UiafCodec.displayField(info.get('export_app_version'));
      source.exportedAt = timestamp;
      source.version = 'v1.1';
    }
    const records: AchievementRecord[] = [];
    const ids: Set<number> = new Set<number>();
    InterchangeJson.forEachElement(root.get('list') ?? '', (raw: string, i: number): void => {
      if (i % 256 === 0) { check?.(); }
      const label: string = `list[${i}]`;
      const item: Map<string, string> = InterchangeJson.fields(raw);
      const record: AchievementRecord = new AchievementRecord();
      record.archiveId = archiveId;
      record.achId = UiafCodec.field(item.get('id'), `${label}.id`, 1, 4294967295);
      record.current = UiafCodec.field(item.get('current'), `${label}.current`, 0, 4294967295);
      record.status = UiafCodec.field(item.get('status'), `${label}.status`, -1, 3, false);
      record.timestamp = UiafCodec.field(item.get('timestamp'), `${label}.timestamp`, -62135596800, 253402300799);
      if (ids.has(record.achId)) { throw new Error(`文件包含重复成就 ID：${record.achId}`); }
      ids.add(record.achId);
      records.push(record);
    });
    check?.();
    return records;
  }

  static validateRecords(archiveId: number, records: AchievementRecord[], strategy: UiafImportStrategy,
    seen: Set<number> = new Set<number>()): void {
    if (!Number.isSafeInteger(archiveId) || archiveId <= 0 ||
      ![UiafImportStrategy.Lazy, UiafImportStrategy.Aggressive, UiafImportStrategy.Overwrite].includes(strategy)) {
      throw new Error('成就目标或导入策略无效');
    }
    for (const record of records) {
      if (record.archiveId !== archiveId || seen.has(record.achId)) { throw new Error('成就记录重复或归属无效'); }
      UiafCodec.integer(record.achId, 'id', 1, 4294967295);
      UiafCodec.integer(record.current, 'current', 0, 4294967295);
      UiafCodec.integer(record.status, 'status', -1, 3);
      UiafCodec.integer(record.timestamp, 'timestamp', -62135596800, 253402300799);
      seen.add(record.achId);
    }
  }

  static merge(existing: Map<number, AchievementRecord>, incoming: AchievementRecord[],
    strategy: UiafImportStrategy = UiafImportStrategy.Lazy): AchievementRecord[] {
    if (strategy !== UiafImportStrategy.Lazy && strategy !== UiafImportStrategy.Aggressive
      && strategy !== UiafImportStrategy.Overwrite) {
      throw new Error('未知导入策略');
    }
    const merged: Map<number, AchievementRecord> = strategy === UiafImportStrategy.Overwrite
      ? new Map<number, AchievementRecord>() : new Map<number, AchievementRecord>(existing);
    for (const record of incoming) {
      if (strategy !== UiafImportStrategy.Lazy || !merged.has(record.achId)) {
        merged.set(record.achId, record);
      }
    }
    return Array.from(merged.values()).sort((a: AchievementRecord, b: AchievementRecord) => a.achId - b.achId);
  }

  static export(records: AchievementRecord[], appVersion: string, timestamp: number): string {
    const root: UiafExportRoot = new UiafExportRoot();
    root.info.export_app = 'Snap.Hutao.HarmonyOS';
    root.info.export_app_version = appVersion;
    root.info.export_timestamp = timestamp;
    const sorted: AchievementRecord[] = records.slice().sort((a: AchievementRecord, b: AchievementRecord) => a.achId - b.achId);
    for (const record of sorted) {
      const item: UiafItem = new UiafItem();
      item.id = record.achId;
      item.current = record.current;
      item.status = record.status;
      item.timestamp = record.timestamp;
      root.list.push(item);
    }
    return InterchangeJson.stringify(root, root.list.length, UiafCodec.MAX_BYTES, 'UIAF');
  }
}

/** 成就完成度统计 */
export class AchievementStats {
  total: number = 0;
  done: number = 0;
  /** 已获原石 */
  primogemsEarned: number = 0;
  /** 全部完成可得原石 */
  primogemsTotal: number = 0;

  percent(): number {
    return this.total > 0 ? Math.round((this.done / this.total) * 1000) / 10 : 0;
  }
}

/** 分类完成度（分类维度统计行） */
export class CategoryStats {
  category: AchievementCategory = new AchievementCategory();
  stats: AchievementStats = new AchievementStats();
}
