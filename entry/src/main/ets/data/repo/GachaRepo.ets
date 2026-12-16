/**
 * GachaRepo.ets
 * gacha_archives / gacha_items 表 CRUD：按 uid 归档、批量插入、去重查询、统计聚合查询。
 */
import { relationalStore } from '@kit.ArkData';
import { DatabaseRestoreState } from '../db/DatabaseRestoreState';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { GachaArchive, GachaArchiveRowInfo, GachaImportAction, GachaImportChanged, GachaImportImpact, GachaImportProgress } from '../../model/GachaArchive';
import { GachaItem, GachaRecordConflict } from '../../model/GachaItem';
import { GachaType } from '../../model/GachaType';

/** Cursor metadata is resolved only once. Both sync transactions and cancellable reads share the same projection. */
class GachaRecordColumns {
  private readonly id: number;
  private readonly archive: number;
  private readonly pool: number;
  private readonly item: number;
  private readonly count: number;
  private readonly time: number;
  private readonly name: number;
  private readonly type: number;
  private readonly rank: number;
  private readonly cursor: number;
  private readonly schedule: number;

  constructor(rs: relationalStore.ResultSet) {
    this.id = rs.getColumnIndex('id');
    this.archive = rs.getColumnIndex('archive_id');
    this.pool = rs.getColumnIndex('gacha_type');
    this.item = rs.getColumnIndex('item_id');
    this.count = rs.getColumnIndex('count');
    this.time = rs.getColumnIndex('time');
    this.name = rs.getColumnIndex('name');
    this.type = rs.getColumnIndex('item_type');
    this.rank = rs.getColumnIndex('rank_type');
    this.cursor = rs.getColumnIndex('gacha_id');
    this.schedule = rs.getColumnIndex('schedule_id');
  }

  append(rs: relationalStore.ResultSet, context: string, records: Map<string, GachaItem>,
    visit?: (row: GachaItem) => void): number {
    const row: GachaItem = new GachaItem();
    row.id = rs.getLong(this.id);
    row.archiveId = rs.getLong(this.archive);
    row.gachaType = rs.getLong(this.pool);
    row.itemId = rs.getLong(this.item);
    row.count = rs.getLong(this.count);
    row.time = rs.getString(this.time);
    row.name = rs.getString(this.name);
    row.itemType = rs.getString(this.type);
    row.rankType = rs.getLong(this.rank);
    row.gachaId = rs.getString(this.cursor);
    row.scheduleId = rs.getLong(this.schedule);
    const key: string = GachaItem.recordKey(row);
    row.gachaId = GachaItem.decimalId(row.gachaId);
    visit?.(row);
    const previous: GachaItem | undefined = records.get(key);
    records.set(key, previous === undefined ? row : GachaItem.mergeRecord(previous, row, context));
    return row.id;
  }
}

/** Only held by a single incremental refresh. Record identity still spans the archive during validation. */
export class GachaRefreshPool {
  newest: string = '0';
  readonly records: Map<string, GachaItem> = new Map<string, GachaItem>();
}

export class GachaRepo {
  /** Guard both mutations and delayed display results. A restore may reuse all archive IDs and UIDs. */
  static requireVersion(expected?: number): number {
    const version: number = expected ?? DatabaseRestoreState.version();
    if (!DatabaseRestoreState.current(version)) { throw new Error('祈愿归档已变更，请刷新后重试'); }
    return version;
  }

  // ================= 归档 =================

  /** 获取或创建归档（uid 唯一） */
  static async getOrCreateArchive(uid: string): Promise<GachaArchive> {
    if (!/^[1-9][0-9]{8,9}$/.test(uid)) {
      throw new Error('无效的祈愿 UID');
    }
    const version: number = GachaRepo.requireVersion();
    const found: GachaArchive | undefined = await GachaRepo.findArchive(uid);
    GachaRepo.requireVersion(version);
    if (found !== undefined) { return found; }
    const values: relationalStore.ValuesBucket = { 'uid': uid, 'is_selected': 0 };
    try {
      const id: number = await RelationalStoreHelper.insert('gacha_archives', values);
      if (!Number.isSafeInteger(id) || id <= 0) { throw new Error('创建祈愿档案失败'); }
      const created: GachaArchive = new GachaArchive();
      created.restoreVersion = GachaRepo.requireVersion(version);
      created.id = id;
      created.uid = uid;
      return created;
    } catch (error) {
      // Home, refresh and file import can all reach the same unique UID between the read and insert.
      const concurrent: GachaArchive | undefined = await GachaRepo.findArchive(uid);
      GachaRepo.requireVersion(version);
      if (concurrent !== undefined) { return concurrent; }
      if (error instanceof Error) { throw error; }
      throw new Error('创建祈愿档案失败');
    }
  }

  /** Read only. An absent UID must never create or select an archive. */
  static async findArchive(uid: string): Promise<GachaArchive | undefined> {
    if (uid.length === 0) { return undefined; }
    const version: number = GachaRepo.requireVersion();
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_archives');
    pred.equalTo('uid', uid);
    pred.limitAs(1);
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    try {
      GachaRepo.requireVersion(version);
      if (!rs.goToFirstRow()) { return undefined; }
      const archive: GachaArchive = new GachaArchive();
      archive.restoreVersion = version;
      archive.id = rs.getLong(rs.getColumnIndex('id'));
      archive.uid = rs.getString(rs.getColumnIndex('uid'));
      archive.isSelected = rs.getLong(rs.getColumnIndex('is_selected')) === 1;
      return archive;
    } finally { rs.close(); }
  }

  static async getAllArchives(): Promise<GachaArchive[]> {
    const version: number = GachaRepo.requireVersion();
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_archives');
    pred.orderByAsc('id');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const list: GachaArchive[] = [];
    try {
      GachaRepo.requireVersion(version);
      while (rs.goToNextRow()) {
        const a: GachaArchive = new GachaArchive();
        a.restoreVersion = version;
        a.id = rs.getLong(rs.getColumnIndex('id'));
        a.uid = rs.getString(rs.getColumnIndex('uid'));
        a.isSelected = rs.getLong(rs.getColumnIndex('is_selected')) === 1;
        list.push(a);
      }
    } finally {
      rs.close();
    }
    return list;
  }

  /** One settings query for every archive. Decimal IDs remain text, with separate namespaces.
   * Identical historical copies cost one aggregate row. Heterogeneous groups still pass the
   * full merge rules, including partial legacy properties and localized item aliases. */
  static async archiveSummaries(): Promise<GachaArchiveRowInfo[]> {
    const version: number = GachaRepo.requireVersion();
    const beyond: number[] = [];
    for (const type of GachaType.BEYOND_ORDER) {
      for (const alias of GachaType.storedTypes(type)) { beyond.push(alias); }
    }
    const valid: number[] = beyond.slice();
    for (const type of GachaType.QUERY_ORDER) {
      for (const alias of GachaType.storedTypes(type)) { valid.push(alias); }
    }
    const sql: string = `SELECT a.id, a.uid, a.is_selected, COUNT(g.copies), COALESCE(SUM(g.copies), 0),
      COALESCE(MAX(g.last_id), 0), COALESCE(MAX(g.inspect), 0)
      FROM gacha_archives a LEFT JOIN (
        SELECT archive_id, COUNT(*) AS copies, MAX(id) AS last_id,
          CASE WHEN MIN(CASE WHEN gacha_type IN (${valid.join(',')}) AND gacha_id <> ''
            AND gacha_id NOT GLOB '*[^0-9]*' THEN 1 ELSE 0 END) = 0
            OR (COUNT(*) > 1 AND (MIN(gacha_type) <> MAX(gacha_type)
              OR MIN(COALESCE(item_id,0)) <> MAX(COALESCE(item_id,0))
              OR MIN(COALESCE(rank_type,0)) <> MAX(COALESCE(rank_type,0))
              OR MIN(COALESCE(count,0)) <> MAX(COALESCE(count,0))
              OR MIN(COALESCE(schedule_id,0)) <> MAX(COALESCE(schedule_id,0))
              OR MIN(COALESCE(time,'')) <> MAX(COALESCE(time,''))
              OR (MIN(COALESCE(item_id,0)) <= 0 AND MIN(COALESCE(name,'')) <> MAX(COALESCE(name,'')))))
            THEN 1 ELSE 0 END AS inspect
        FROM gacha_items GROUP BY archive_id, gacha_type IN (${beyond.join(',')}), LTRIM(gacha_id, '0')
      ) g ON g.archive_id = a.id GROUP BY a.id, a.uid, a.is_selected ORDER BY a.id`;
    const rows: GachaArchiveRowInfo[] = [];
    const inspect: GachaArchiveRowInfo[] = [];
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(sql);
    try {
      while (rs.goToNextRow()) {
        const row: GachaArchiveRowInfo = new GachaArchiveRowInfo();
        row.restoreVersion = version;
        row.id = rs.getLong(0);
        row.uid = rs.getString(1);
        row.isSelected = rs.getLong(2) === 1;
        row.count = rs.getLong(3);
        row.physicalCount = rs.getLong(4);
        row.lastRowId = rs.getLong(5);
        rows.push(row);
        if (rs.getLong(6) !== 0) { inspect.push(row); }
      }
    } finally { rs.close(); }
    for (const row of inspect) {
      if (await GachaRepo.countAll(row.id) !== row.count) { throw new Error('祈愿归档已变更，请刷新后重试'); }
    }
    GachaRepo.requireVersion(version);
    return rows;
  }

  /** Appends and full-window replacements use new SQLite row IDs, including equal-sized refreshes. */
  private static detailSql(count: number): string {
    const placeholders: string[] = [];
    for (let i: number = 0; i < count; i++) { placeholders.push('?'); }
    return `SELECT a.id, a.uid, COUNT(g.id), COALESCE(MAX(g.id),0) FROM gacha_archives a
      LEFT JOIN gacha_items g ON a.id = g.archive_id WHERE a.id IN (${placeholders.join(',')}) GROUP BY a.id, a.uid`;
  }

  private static verifyDetails(rs: relationalStore.ResultSet, targets: GachaArchiveRowInfo[]): void {
    const expected: Map<number, GachaArchiveRowInfo> = new Map<number, GachaArchiveRowInfo>();
    try {
      for (const target of targets) { expected.set(target.id, target); }
      while (rs.goToNextRow()) {
        const row: GachaArchiveRowInfo | undefined = expected.get(rs.getLong(0));
        if (row === undefined || row.uid !== rs.getString(1)) { throw new Error('祈愿归档已变更，请重新确认'); }
        if (row.physicalCount !== rs.getLong(2) || row.lastRowId !== rs.getLong(3)) {
          throw new Error('祈愿明细已变更，请重新确认');
        }
        expected.delete(row.id);
      }
      if (expected.size > 0) { throw new Error('祈愿归档已变更，请重新确认'); }
    } finally { rs.close(); }
  }

  private static checkDetails(store: relationalStore.RdbStore, targets: GachaArchiveRowInfo[]): void {
    for (let start: number = 0; start < targets.length; start += 500) {
      const batch: GachaArchiveRowInfo[] = targets.slice(start, start + 500);
      const ids: number[] = batch.map((row: GachaArchiveRowInfo): number => row.id);
      GachaRepo.verifyDetails(store.querySqlSync(GachaRepo.detailSql(batch.length), ids), batch);
    }
  }

  static async verifyExport(targets: GachaArchiveRowInfo[], check: () => void): Promise<void> {
    const version: number = GachaRepo.requireVersion();
    for (const target of targets) { GachaRepo.requireVersion(target.restoreVersion); }
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    for (let start: number = 0; start < targets.length; start += 500) {
      check();
      const batch: GachaArchiveRowInfo[] = targets.slice(start, start + 500);
      const ids: number[] = batch.map((row: GachaArchiveRowInfo): number => row.id);
      GachaRepo.verifyDetails(await store.querySql(GachaRepo.detailSql(batch.length), ids), batch);
    }
    check();
    GachaRepo.requireVersion(version);
  }

  static async selectArchive(id: number, uid: string, restoreVersion?: number): Promise<void> {
    GachaRepo.requireVersion(restoreVersion);
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const clear: relationalStore.ValuesBucket = { 'is_selected': 0 };
      const select: relationalStore.ValuesBucket = { 'is_selected': 1 };
      store.updateSync(clear, new relationalStore.RdbPredicates('gacha_archives').equalTo('is_selected', 1));
      const target: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_archives');
      target.equalTo('id', id).equalTo('uid', uid);
      if (store.updateSync(select, target) !== 1) { throw new Error('祈愿归档已变更，请重新选择'); }
      store.commit();
    } catch (error) {
      store.rollBack();
      throw new Error(error instanceof Error ? error.message : '选择祈愿归档失败');
    }
  }

  static async deleteArchive(id: number, uid: string, restoreVersion?: number): Promise<void> {
    const target: GachaArchive = new GachaArchive();
    target.id = id;
    target.uid = uid;
    target.restoreVersion = restoreVersion;
    GachaRepo.deleteArchives([target], false);
  }

  /** 在同一事务内核对用户看过的归档集合并删除。清空操作不能接纳弹窗打开后新增的归档。 */
  static deleteArchives(targets: GachaArchive[], all: boolean, reviewed: boolean = false): void {
    if (targets.length === 0) { throw new Error('未选择要删除的祈愿归档'); }
    const expected: Map<number, string> = new Map<number, string>();
    for (const target of targets) {
      GachaRepo.requireVersion(target.restoreVersion);
      if (!Number.isSafeInteger(target.id) || target.id <= 0 || expected.has(target.id)) {
        throw new Error('祈愿归档无效，请刷新后重试');
      }
      expected.set(target.id, target.uid);
    }
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const rs: relationalStore.ResultSet = store.querySync(new relationalStore.RdbPredicates('gacha_archives'));
      try {
        let matches: number = 0;
        while (rs.goToNextRow()) {
          const id: number = rs.getLong(rs.getColumnIndex('id'));
          if (expected.get(id) === rs.getString(rs.getColumnIndex('uid'))) { matches++; }
          else if (all || expected.has(id)) { throw new Error('祈愿归档已变更，请重新确认'); }
        }
        if (matches !== expected.size) { throw new Error('祈愿归档已变更，请重新确认'); }
      } finally { rs.close(); }

      if (reviewed) {
        const rows: GachaArchiveRowInfo[] = [];
        for (const target of targets) {
          if (!(target instanceof GachaArchiveRowInfo)) { throw new Error('请重新核对祈愿归档'); }
          rows.push(target);
        }
        GachaRepo.checkDetails(store, rows);
      }
      const ids: number[] = Array.from(expected.keys());
      for (let offset: number = 0; offset < ids.length; offset += 500) {
        const batch: number[] = ids.slice(offset, offset + 500);
        const details: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_items');
        details.in('archive_id', batch);
        store.deleteSync(details);
        const remaining: relationalStore.ResultSet = store.querySync(details.limitAs(1));
        try {
          if (remaining.goToFirstRow()) { throw new Error('祈愿明细未全部删除'); }
        } finally { remaining.close(); }
        const archives: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_archives');
        archives.in('id', batch);
        if (store.deleteSync(archives) !== batch.length) { throw new Error('祈愿归档未全部删除'); }
      }
      store.commit();
    } catch (error) {
      store.rollBack();
      throw new Error(error instanceof Error ? error.message : '删除祈愿归档失败，已回滚');
    }
  }

  // ================= 明细 =================

  /** Windows looks up the newest ID per query type. Share one cancellable, unsorted read across all pools. */
  static async refreshPools(archive: GachaArchive, types: number[], active: () => void): Promise<Map<number, GachaRefreshPool>> {
    const check = (): void => {
      active();
      GachaRepo.requireVersion(archive.restoreVersion);
    };
    check();
    const grouped: Map<number, GachaRefreshPool> = new Map<number, GachaRefreshPool>();
    for (const type of types) { grouped.set(type, new GachaRefreshPool()); }
    const records: Map<string, GachaItem> = await GachaRepo.archiveIndex(archive.id, check);
    check();
    let count: number = 0;
    for (const key of records.keys()) {
      const row: GachaItem = records.get(key)!;
      records.delete(key);
      const pool: GachaRefreshPool | undefined = grouped.get(GachaType.queryTypeOf(row.gachaType));
      if (pool !== undefined) {
        pool.records.set(key, row);
        if (GachaItem.compareIds(row.gachaId, pool.newest) > 0) { pool.newest = row.gachaId; }
      }
      if (++count % 1024 === 0) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
        check();
      }
    }
    return grouped;
  }

  /** 某归档某池全部游标 id（去重用） */
  static async getAllGachaIds(archiveId: number, gachaType: number): Promise<string[]> {
    return (await GachaRepo.getItemsByType(archiveId, gachaType))
      .map((item: GachaItem): string => item.gachaId);
  }

  /** 增量写入在事务内再次核对逻辑身份，重试和别名池查询都不会重复插入。 */
  static async insertItems(items: GachaItem[], restoreVersion?: number): Promise<number> {
    GachaRepo.requireVersion(restoreVersion);
    if (items.length === 0) { return 0; }
    const grouped: Map<number, GachaItem[]> = new Map<number, GachaItem[]>();
    for (const item of items) {
      if (item.archiveId <= 0) { throw new Error('祈愿记录缺少归档'); }
      const group: GachaItem[] = grouped.get(item.archiveId) ?? [];
      group.push(item);
      grouped.set(item.archiveId, group);
    }
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    let inserted: number = 0;
    store.beginTransaction();
    try {
      for (const archiveId of grouped.keys()) {
        const uid: string = GachaRepo.archiveUidSync(store, archiveId);
        inserted += GachaRepo.insertNewRecords(store, archiveId, uid, grouped.get(archiveId) ?? [], true);
      }
      store.commit();
      return inserted;
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '保存祈愿记录失败');
    }
  }

  private static watermarks(records: Map<string, GachaItem>): Map<number, string> {
    const oldest: Map<number, string> = new Map<number, string>();
    for (const item of records.values()) {
      const pool: number = GachaType.queryTypeOf(item.gachaType);
      const cursor: string | undefined = oldest.get(pool);
      if (cursor === undefined || GachaItem.compareIds(item.gachaId, cursor) < 0) { oldest.set(pool, item.gachaId); }
    }
    return oldest;
  }

  private static action(uid: string, item: GachaItem, known: Map<string, GachaItem>,
    oldest: Map<number, string>): GachaImportAction {
    if (item.uid.length > 0 && item.uid !== uid) { throw new Error('祈愿记录 UID 与归档不一致'); }
    const previous: GachaItem | undefined = known.get(GachaItem.recordKey(item));
    if (previous !== undefined) {
      GachaItem.assertCompatible(previous, item, `UID ${uid}`);
      return GachaImportAction.Present;
    }
    const cursor: string = oldest.get(GachaType.queryTypeOf(item.gachaType)) ?? GachaItem.MAX_SIGNED_ID;
    return GachaItem.compareIds(item.gachaId, cursor) < 0 ? GachaImportAction.Earlier : GachaImportAction.Gap;
  }

  /** Incoming records are already unique in both the Windows and UIGF preparations. Never create an archive on preview. */
  static async reviewImports(pending: Map<string, GachaItem[]>, active: () => void): Promise<Map<string, GachaImportImpact>> {
    const version: number = DatabaseRestoreState.version();
    const check = (): void => {
      active();
      if (!DatabaseRestoreState.current(version)) { throw new GachaImportChanged(); }
    };
    check();
    const headers: Map<string, number> = new Map<string, number>();
    for (const archive of await GachaRepo.getAllArchives()) {
      if (!pending.has(archive.uid)) { continue; }
      if (headers.has(archive.uid) || !Number.isSafeInteger(archive.id) || archive.id <= 0) { throw new GachaImportChanged(); }
      headers.set(archive.uid, archive.id);
    }
    const results: Map<string, GachaImportImpact> = new Map<string, GachaImportImpact>();
    for (const entry of pending) {
      check();
      const uid: string = entry[0];
      const incoming: GachaItem[] = entry[1];
      const id: number = headers.get(uid) ?? 0;
      const impact: GachaImportImpact = new GachaImportImpact(uid, id, incoming.length);
      impact.restoreVersion = version;
      results.set(uid, impact);
      if (id === 0) { impact.earlier = incoming.length; continue; }
      try {
        const known: Map<string, GachaItem> = await GachaRepo.archiveIndex(id, check);
        check();
        const oldest: Map<number, string> = GachaRepo.watermarks(known);
        for (let index: number = 0; index < incoming.length; index++) {
          const action: GachaImportAction = GachaRepo.action(uid, incoming[index], known, oldest);
          impact.actions[index] = action;
          if (action === GachaImportAction.Present) { impact.present++; }
          else if (action === GachaImportAction.Earlier) { impact.earlier++; }
          else { impact.gaps++; }
          if ((index + 1) % 1024 === 0) {
            await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
            check();
          }
        }
      } catch (error) {
        if (!(error instanceof GachaRecordConflict)) { throw error as Error; }
        impact.conflict = true;
        impact.earlier = 0; impact.gaps = 0; impact.present = 0;
      }
    }
    check();
    return results;
  }

  /** A dedicated transaction owns all selected UIDs, even across asynchronous batch boundaries. */
  private static async importReviewed(pending: Map<string, GachaItem[]>, fillGaps: boolean,
    reviews: Map<string, GachaImportImpact>, check?: () => void,
    progress?: (status: GachaImportProgress) => void): Promise<number> {
    let total: number = 0;
    for (const entry of pending) {
      const review: GachaImportImpact | undefined = reviews.get(entry[0]);
      if (!/^[1-9][0-9]{8,9}$/.test(entry[0]) || !review || review.uid !== entry[0] ||
        review.conflict || review.actions.length !== entry[1].length) { throw new GachaImportChanged(); }
      total += entry[1].length;
    }
    progress?.(new GachaImportProgress(0, total));
    check?.();
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      check?.();
      const headers: Map<string, number> = new Map<string, number>();
      const rs: relationalStore.ResultSet = await tx.query(new relationalStore.RdbPredicates('gacha_archives'), ['id', 'uid']);
      try {
        while (rs.goToNextRow()) {
          const uid: string = rs.getString(1);
          if (!pending.has(uid)) { continue; }
          const id: number = rs.getLong(0);
          if (headers.has(uid) || !Number.isSafeInteger(id) || id <= 0) { throw new GachaImportChanged(); }
          headers.set(uid, id);
        }
      } finally { rs.close(); }
      let processed: number = 0;
      let inserted: number = 0;
      let published: number = 0;
      for (const entry of pending) {
        check?.();
        const uid: string = entry[0];
        const input: GachaItem[] = entry[1];
        const review: GachaImportImpact | undefined = reviews.get(uid);
        let archiveId: number = headers.get(uid) ?? 0;
        if (!review || review.archiveId !== archiveId) { throw new GachaImportChanged(); }
        const known: Map<string, GachaItem> = archiveId === 0 ? new Map<string, GachaItem>() :
          await GachaRepo.archiveIndex(archiveId, check, tx);
        if (archiveId === 0) {
          const values: relationalStore.ValuesBucket = { 'uid': uid, 'is_selected': 0 };
          archiveId = await tx.insert('gacha_archives', values);
          if (!Number.isSafeInteger(archiveId) || archiveId <= 0) { throw new Error('创建祈愿档案失败'); }
        }
        check?.();
        const oldest: Map<number, string> = GachaRepo.watermarks(known);
        for (let start: number = 0; start < input.length; start += 500) {
          const batch: relationalStore.ValuesBucket[] = [];
          const end: number = Math.min(start + 500, input.length);
          for (let index: number = start; index < end; index++) {
            const item: GachaItem = input[index];
            const action: GachaImportAction = GachaRepo.action(uid, item, known, oldest);
            if (review.actions[index] !== action) { throw new GachaImportChanged(); }
            if (action === GachaImportAction.Present || (!fillGaps && action === GachaImportAction.Gap)) { continue; }
            const values: relationalStore.ValuesBucket = GachaRepo.valuesOf(item);
            values['archive_id'] = archiveId;
            batch.push(values);
            known.set(GachaItem.recordKey(item), item);
          }
          if (batch.length > 0) {
            if (await tx.batchInsert('gacha_items', batch) !== batch.length) { throw new Error('祈愿记录未完整写入'); }
            inserted += batch.length;
          } else if (end < input.length) {
            // A run of already-known rows must not monopolize the UI task.
            await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
          }
          check?.();
          processed += end - start;
          if (processed - published >= 500 && processed < total) {
            progress?.(new GachaImportProgress(processed, total));
            published = processed;
            check?.();
          }
        }
      }
      check?.();
      progress?.(new GachaImportProgress(processed, total, true));
      check?.();
      await tx.commit();
      return inserted;
    } catch (error) {
      await tx.rollback();
      if (error instanceof Error) { throw error; }
      throw new Error('祈愿写入失败，已撤回所有批次');
    }
  }

  /** Reviewed UI paths use a transaction object. The one-shot adapter keeps its synchronous transaction. */
  static async importArchives(pending: Map<string, GachaItem[]>, fillGaps: boolean = false,
    reviews?: Map<string, GachaImportImpact>, check?: () => void,
    progress?: (status: GachaImportProgress) => void): Promise<number> {
    if (pending.size === 0) { throw new Error('请至少选择一个 UID'); }
    const version: number = DatabaseRestoreState.version();
    if (!DatabaseRestoreState.current(version)) { throw new GachaImportChanged(); }
    if (reviews !== undefined) {
      for (const uid of pending.keys()) {
        const review: GachaImportImpact | undefined = reviews.get(uid);
        if (!review || review.restoreVersion !== version) { throw new GachaImportChanged(); }
      }
      return GachaRepo.importReviewed(pending, fillGaps, reviews, (): void => {
        check?.();
        if (!DatabaseRestoreState.current(version)) { throw new GachaImportChanged(); }
      }, progress);
    }
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    let inserted: number = 0;
    store.beginTransaction();
    try {
      for (const uid of pending.keys()) {
        if (!/^[1-9][0-9]{8,9}$/.test(uid)) { throw new Error('无效的祈愿 UID'); }
        const archivePred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_archives');
        archivePred.equalTo('uid', uid);
        const archiveRs: relationalStore.ResultSet = store.querySync(archivePred);
        let archiveId: number = 0;
        try {
          if (archiveRs.goToFirstRow()) { archiveId = archiveRs.getLong(archiveRs.getColumnIndex('id')); }
        } finally { archiveRs.close(); }
        if (archiveId <= 0) {
          const values: relationalStore.ValuesBucket = { 'uid': uid, 'is_selected': 0 };
          archiveId = store.insertSync('gacha_archives', values);
          if (archiveId <= 0) { throw new Error('创建祈愿档案失败'); }
        }
        inserted += GachaRepo.insertNewRecords(store, archiveId, uid, pending.get(uid) ?? [], fillGaps);
      }
      store.commit();
      return inserted;
    } catch (e) {
      store.rollBack();
      if (e instanceof GachaRecordConflict) { throw e; }
      throw new Error(e instanceof Error ? e.message : '导入祈愿记录失败，全部变更已回滚');
    }
  }

  private static archiveUidSync(store: relationalStore.RdbStore, archiveId: number): string {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_archives');
    pred.equalTo('id', archiveId);
    const rs: relationalStore.ResultSet = store.querySync(pred);
    try {
      if (!rs.goToFirstRow()) { throw new Error('祈愿归档不存在'); }
      return rs.getString(rs.getColumnIndex('uid'));
    } finally { rs.close(); }
  }

  private static insertNewRecords(store: relationalStore.RdbStore, archiveId: number, uid: string,
    items: GachaItem[], fillGaps: boolean): number {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_items');
    pred.equalTo('archive_id', archiveId);
    pred.orderByAsc('id');
    const known: Map<string, GachaItem> = GachaRepo.readIndex(store.querySync(pred), `UID ${uid}`);
    const oldest: Map<number, string> = !fillGaps ?
      GachaRepo.watermarks(known) : new Map<number, string>();
    const batch: relationalStore.ValuesBucket[] = [];
    let inserted: number = 0;
    const incoming: GachaItem[] = GachaItem.logicalRecords(items, `UID ${uid}`);
    for (let index: number = 0; index < incoming.length; index++) {
      const item: GachaItem = incoming[index];
      const action: GachaImportAction = GachaRepo.action(uid, item, known, oldest);
      if (action === GachaImportAction.Present || (!fillGaps && action === GachaImportAction.Gap)) { continue; }
      const values: relationalStore.ValuesBucket = GachaRepo.valuesOf(item);
      values['archive_id'] = archiveId;
      batch.push(values);
      if (batch.length === 500) {
        if (store.batchInsertSync('gacha_items', batch) !== batch.length) { throw new Error('祈愿记录未完整写入'); }
        inserted += batch.length;
        batch.length = 0;
      }
    }
    if (batch.length > 0) {
      if (store.batchInsertSync('gacha_items', batch) !== batch.length) { throw new Error('祈愿记录未完整写入'); }
      inserted += batch.length;
    }
    return inserted;
  }

  /** 全量刷新仅替换服务器实际返回窗口，较早的本地历史保留。 */
  static async replaceFetchedWindow(items: GachaItem[], queryType: number, restoreVersion?: number): Promise<number> {
    GachaRepo.requireVersion(restoreVersion);
    if (items.length === 0) {
      return 0;
    }
    const archiveId: number = items[0].archiveId;
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const uid: string = GachaRepo.archiveUidSync(store, archiveId);
      const ordered: GachaItem[] = GachaRepo.sortByCursor(GachaItem.logicalRecords(items, `UID ${uid}`), false);
      const oldest: string = ordered[0].gachaId;
      const itemPred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_items');
      itemPred.equalTo('archive_id', archiveId);
      itemPred.orderByAsc('id');
      const replaceIds: number[] = [];
      const known: Map<string, GachaItem> = GachaRepo.readIndex(store.querySync(itemPred), `UID ${uid}`,
        (row: GachaItem): void => {
          if (GachaType.queryTypeOf(row.gachaType) === queryType && GachaItem.compareIds(row.gachaId, oldest) >= 0) {
            replaceIds.push(row.id);
          }
        });
      for (let i: number = 0; i < ordered.length; i++) {
        const item: GachaItem = ordered[i];
        if (item.archiveId !== archiveId || (item.uid.length > 0 && item.uid !== uid) ||
          GachaType.queryTypeOf(item.gachaType) !== queryType) { throw new Error('全量刷新记录与归档或卡池不一致'); }
        const previous: GachaItem | undefined = known.get(GachaItem.recordKey(item));
        if (previous !== undefined) {
          // Prefer fresh fields and preserve local details that the server omitted.
          ordered[i] = GachaItem.mergeRecord(item, previous, `UID ${uid}`);
        }
      }
      // 全量刷新只删除已核对的物理行。任一批不足时回滚，不留下混合的新旧窗口。
      for (let index: number = 0; index < replaceIds.length; index += 500) {
        const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_items');
        const ids: number[] = replaceIds.slice(index, index + 500);
        pred.equalTo('archive_id', archiveId);
        pred.in('id', ids);
        if (store.deleteSync(pred) !== ids.length) { throw new Error('祈愿记录未完整删除，刷新已回滚'); }
      }
      for (let index: number = 0; index < ordered.length; index += 500) {
        const rows: relationalStore.ValuesBucket[] = ordered.slice(index, index + 500)
          .map((item: GachaItem): relationalStore.ValuesBucket => GachaRepo.valuesOf(item));
        if (store.batchInsertSync('gacha_items', rows) !== rows.length) {
          throw new Error('祈愿记录未完整写入');
        }
      }
      store.commit();
      return ordered.length;
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '保存祈愿记录失败');
    }
  }

  private static valuesOf(it: GachaItem): relationalStore.ValuesBucket {
    const values: relationalStore.ValuesBucket = {
      'archive_id': it.archiveId, 'gacha_type': it.gachaType, 'item_id': it.itemId,
      'count': it.count, 'time': it.time, 'name': it.name, 'item_type': it.itemType,
      'rank_type': it.rankType, 'gacha_id': it.gachaId, 'schedule_id': it.scheduleId
    };
    return values;
  }

  /** 分页查询某池明细（倒序） */
  static async getItems(archiveId: number, gachaType: number, limit: number, offset: number,
    owner?: GachaArchive, check?: () => void): Promise<GachaItem[]> {
    if (!Number.isSafeInteger(limit) || limit < 0 || !Number.isSafeInteger(offset) || offset < 0) {
      throw new Error('无效的祈愿分页范围');
    }
    if (owner && (owner.id !== archiveId || !owner.uid)) { throw new GachaImportChanged(); }
    const items: GachaItem[] = await GachaRepo.readPool(archiveId, gachaType, owner, check);
    check?.();
    if (owner) { GachaRepo.requireVersion(owner.restoreVersion); }
    return GachaRepo.sortByCursor(items, true).slice(offset, offset + limit);
  }

  /** Validate conflicts across the full archive, but only sort the requested pool. */
  private static async readPool(archiveId: number, gachaType: number, owner?: GachaArchive,
    check?: () => void): Promise<GachaItem[]> {
    const types: number[] = GachaType.storedTypes(gachaType);
    const records: Map<string, GachaItem> = await GachaRepo.checkedIndex(archiveId, check, undefined,
      owner?.uid ?? '', owner?.restoreVersion);
    const items: GachaItem[] = [];
    for (const item of records.values()) {
      if (types.includes(item.gachaType)) { items.push(item); }
    }
    return items;
  }

  static async getItemsByType(archiveId: number, gachaType: number): Promise<GachaItem[]> {
    return GachaRepo.sortByCursor(await GachaRepo.readPool(archiveId, gachaType), false);
  }

  static async getItemsByArchive(archiveId: number, check?: () => void, stamp?: GachaArchiveRowInfo,
    expectedUid: string = '', expectedVersion?: number): Promise<GachaItem[]> {
    const records: Map<string, GachaItem> = await GachaRepo.checkedIndex(archiveId, check, stamp, expectedUid, expectedVersion);
    return GachaRepo.sortByCursor(Array.from(records.values()), false);
  }

  private static async checkedIndex(archiveId: number, check: (() => void) | undefined,
    stamp: GachaArchiveRowInfo | undefined, expectedUid: string, expectedVersion?: number): Promise<Map<string, GachaItem>> {
    const version: number = GachaRepo.requireVersion(stamp?.restoreVersion ?? expectedVersion);
    if (stamp !== undefined) { stamp.restoreVersion = version; }
    const records: Map<string, GachaItem> = await GachaRepo.archiveIndex(archiveId, check, undefined, stamp);
    check?.();
    if (expectedUid && (await GachaRepo.findArchive(expectedUid))?.id !== archiveId) { throw new GachaImportChanged(); }
    check?.();
    GachaRepo.requireVersion(version);
    return records;
  }

  private static async archiveIndex(archiveId: number, check?: () => void,
    tx?: relationalStore.Transaction, stamp?: GachaArchiveRowInfo): Promise<Map<string, GachaItem>> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('gacha_items');
    pred.equalTo('archive_id', archiveId);
    pred.orderByAsc('id');
    const rs: relationalStore.ResultSet = tx !== undefined ? await tx.query(pred) : await RelationalStoreHelper.query(pred);
    const records: Map<string, GachaItem> = new Map<string, GachaItem>();
    const context: string = `归档 ${archiveId}`;
    try {
      check?.();
      if (!rs.goToNextRow()) { return records; }
      const columns: GachaRecordColumns = new GachaRecordColumns(rs);
      let read: number = 0;
      let last: number = 0;
      do {
        last = columns.append(rs, context, records);
        if (++read % 1024 === 0) {
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
          check?.();
        }
      } while (rs.goToNextRow());
      if (stamp !== undefined) { stamp.physicalCount = read; stamp.lastRowId = last; }
      return records;
    } finally { rs.close(); }
  }

  /** 游标为64位十进制字符串；不转换为number，避免同秒十连乱序及精度损失。 */
  private static sortByCursor(items: GachaItem[], descending: boolean): GachaItem[] {
    return items.sort((a: GachaItem, b: GachaItem): number => {
      const order: number = GachaItem.compareIds(a.gachaId, b.gachaId);
      const stable: number = order || (GachaType.isBeyond(a.gachaType) ? 1 : 0) - (GachaType.isBeyond(b.gachaType) ? 1 : 0);
      return descending ? -stable : stable;
    });
  }

  private static readIndex(rs: relationalStore.ResultSet, context: string,
    visit?: (row: GachaItem) => void): Map<string, GachaItem> {
    const records: Map<string, GachaItem> = new Map<string, GachaItem>();
    try {
      if (!rs.goToNextRow()) { return records; }
      const columns: GachaRecordColumns = new GachaRecordColumns(rs);
      do { columns.append(rs, context, records, visit); } while (rs.goToNextRow());
      return records;
    } finally { rs.close(); }
  }

  /** 统计某归档总抽数与各池数量 */
  static async countAll(archiveId: number): Promise<number> {
    return (await GachaRepo.archiveIndex(archiveId)).size;
  }

  static async countByType(archiveId: number, gachaType: number): Promise<number> {
    const types: number[] = GachaType.storedTypes(gachaType);
    const records: Map<string, GachaItem> = await GachaRepo.archiveIndex(archiveId);
    let count: number = 0;
    for (const item of records.values()) { if (types.includes(item.gachaType)) { count++; } }
    return count;
  }
}
