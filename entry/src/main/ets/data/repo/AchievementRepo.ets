/**
 * AchievementRepo.ets
 * achievement_archives / achievement_entries 表 CRUD：多档案管理、完整成就记录读写、原子替换。
 */
import { relationalStore } from '@kit.ArkData';
import { DatabaseRestoreState } from '../db/DatabaseRestoreState';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { AchievementArchive, AchievementCompletion, AchievementRecord, AchievementRestoreConflict, UiafChanges,
  UiafCodec, UiafImportStrategy, UiafWriteProgress } from '../../model/AchievementData';

export class AchievementRepo {
  private static readonly READ_BATCH: number = 2048;
  private static readonly WRITE_BATCH: number = 500;
  /** A reviewed map may be empty. Its identity survives until that particular review is released. */
  private static readonly versions: WeakMap<Map<number, AchievementRecord>, number> =
    new WeakMap<Map<number, AchievementRecord>, number>();

  static versionOf(records?: Map<number, AchievementRecord>): number {
    return (records === undefined ? undefined : AchievementRepo.versions.get(records)) ?? DatabaseRestoreState.version();
  }

  private static requireCurrent(version: number, expected?: AchievementArchive): void {
    if (!DatabaseRestoreState.current(version) ||
      (expected?.restoreVersion !== undefined && expected.restoreVersion !== version)) {
      throw new AchievementRestoreConflict(DatabaseRestoreState.version() < 0);
    }
  }

  // ================= 档案 =================

  static async getAllArchives(): Promise<AchievementArchive[]> {
    const version: number = DatabaseRestoreState.version();
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_archives');
    pred.orderByAsc('id');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const list: AchievementArchive[] = [];
    try {
      while (rs.goToNextRow()) {
        const a: AchievementArchive = new AchievementArchive();
        a.restoreVersion = version;
        a.id = rs.getLong(rs.getColumnIndex('id'));
        a.name = rs.getString(rs.getColumnIndex('name'));
        a.createdAt = rs.getLong(rs.getColumnIndex('created_at'));
        a.isSelected = rs.getLong(rs.getColumnIndex('is_selected')) === 1;
        list.push(a);
      }
    } finally {
      rs.close();
    }
    // Nonempty results carry their own version. An empty result must not look like a newly installed app mid-restore.
    if (list.length === 0) { AchievementRepo.requireCurrent(version); }
    return list;
  }

  private static write<T>(operation: (store: relationalStore.RdbStore) => T, expected?: AchievementArchive,
    version: number = DatabaseRestoreState.version()): T {
    AchievementRepo.requireCurrent(version, expected);
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const result: T = operation(store);
      store.commit();
      return result;
    } catch (error) {
      store.rollBack();
      if (error instanceof Error) { throw error; }
      throw new Error('成就写入失败，已回滚');
    }
  }

  private static assertArchive(store: relationalStore.RdbStore, id: number, expected?: AchievementArchive,
    checkSelection: boolean = false): void {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_archives');
    pred.equalTo('id', id);
    AchievementRepo.checkHeader(store.querySync(pred), id, expected, checkSelection);
  }

  private static checkHeader(rs: relationalStore.ResultSet, id: number, expected?: AchievementArchive,
    checkSelection: boolean = false): void {
    try {
      if (!rs.goToNextRow() || (expected !== undefined && (expected.id !== id ||
        expected.name !== rs.getString(rs.getColumnIndex('name')) ||
        expected.createdAt !== rs.getLong(rs.getColumnIndex('created_at')) ||
        (checkSelection && expected.isSelected !== (rs.getLong(rs.getColumnIndex('is_selected')) === 1))))) {
        throw new Error('成就档案已变更，请刷新后重试');
      }
    } finally { rs.close(); }
  }

  private static select(store: relationalStore.RdbStore, id: number): void {
    const clear: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_archives');
    clear.equalTo('is_selected', 1);
    if (store.updateSync({ 'is_selected': 0 }, clear) < 0) { throw new Error('重置成就档案选择失败'); }
    const target: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_archives');
    target.equalTo('id', id);
    if (store.updateSync({ 'is_selected': 1 }, target) !== 1) { throw new Error('选择成就档案失败'); }
  }

  private static names(store: relationalStore.RdbStore): Set<string> {
    return AchievementRepo.readNames(store.querySync(new relationalStore.RdbPredicates('achievement_archives')));
  }

  private static readNames(rs: relationalStore.ResultSet): Set<string> {
    const names: Set<string> = new Set<string>();
    try {
      const column: number = rs.getColumnIndex('name');
      while (rs.goToNextRow()) { names.add(rs.getString(column)); }
    } finally { rs.close(); }
    return names;
  }

  private static insertArchive(store: relationalStore.RdbStore, name: string): AchievementArchive {
    const archive: AchievementArchive = new AchievementArchive();
    archive.restoreVersion = DatabaseRestoreState.version();
    archive.name = name;
    archive.createdAt = Date.now();
    const values: relationalStore.ValuesBucket = { 'name': name, 'is_selected': 0, 'created_at': archive.createdAt };
    archive.id = store.insertSync('achievement_archives', values);
    if (archive.id <= 0) { throw new Error('创建成就档案失败'); }
    return archive;
  }

  static async createArchive(name: string): Promise<AchievementArchive> {
    const title: string = name.trim();
    if (!title) { throw new Error('请输入档案名称'); }
    return AchievementRepo.write<AchievementArchive>((store: relationalStore.RdbStore): AchievementArchive => {
      if (AchievementRepo.names(store).has(title)) { throw new Error('已存在同名档案'); }
      const created: AchievementArchive = AchievementRepo.insertArchive(store, title);
      AchievementRepo.select(store, created.id);
      created.isSelected = true;
      return created;
    });
  }

  static async selectArchive(id: number, expected?: AchievementArchive): Promise<void> {
    AchievementRepo.write<void>((store: relationalStore.RdbStore): void => {
      AchievementRepo.assertArchive(store, id, expected);
      AchievementRepo.select(store, id);
    }, expected);
  }

  static async deleteArchive(id: number, expected?: AchievementArchive): Promise<void> {
    AchievementRepo.write<void>((store: relationalStore.RdbStore): void => {
      AchievementRepo.assertArchive(store, id, expected);
      const details: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_entries');
      details.equalTo('archive_id', id);
      if (store.deleteSync(details) < 0) { throw new Error('删除成就记录失败'); }
      const remaining: relationalStore.ResultSet = store.querySync(details.limitAs(1));
      try {
        if (remaining.goToNextRow()) { throw new Error('仍有未删除的成就记录'); }
      } finally { remaining.close(); }
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_archives');
      pred.equalTo('id', id);
      if (store.deleteSync(pred) !== 1) { throw new Error('删除成就档案失败'); }
      const others: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_archives');
      others.orderByAsc('id');
      const rs: relationalStore.ResultSet = store.querySync(others);
      let first: number = 0;
      let selected: number = 0;
      try {
        while (rs.goToNextRow()) {
          const other: number = rs.getLong(rs.getColumnIndex('id'));
          if (!first) { first = other; }
          if (!selected && rs.getLong(rs.getColumnIndex('is_selected')) === 1) { selected = other; }
        }
      } finally { rs.close(); }
      if (first > 0) { AchievementRepo.select(store, selected || first); }
    }, expected);
  }

  // ================= 完成记录 =================

  /** 读某档案全部成就记录（含未完成进度） */
  static async getRecords(archiveId: number, expected?: AchievementArchive): Promise<Map<number, AchievementRecord>> {
    const version: number = DatabaseRestoreState.version();
    let records: Map<number, AchievementRecord>;
    if (expected !== undefined) {
      if (expected.id !== archiveId) { throw new Error('成就档案已变更，请刷新后重试'); }
      // Resolve the parent and its records in the same SQLite snapshot. An empty archive still has a parent row.
      const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
        'SELECT e.id AS id, e.ach_id AS ach_id, e.current AS current, e.status AS status, e.timestamp AS timestamp ' +
        'FROM achievement_archives a LEFT JOIN achievement_entries e ON e.archive_id = a.id ' +
        'WHERE a.id = ? AND a.name = ? AND a.created_at = ? ORDER BY e.id',
        [archiveId, expected.name, expected.createdAt]);
      records = await AchievementRepo.readInBatches(archiveId, rs, undefined, true);
    } else {
      records = await AchievementRepo.readInBatches(archiveId, await RelationalStoreHelper.query(AchievementRepo.entriesFor(archiveId)));
    }
    AchievementRepo.versions.set(records, version);
    return records;
  }

  private static entriesFor(archiveId: number): relationalStore.RdbPredicates {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_entries');
    pred.equalTo('archive_id', archiveId);
    pred.orderByAsc('id');
    return pred;
  }

  private static readBatch(archiveId: number, rs: relationalStore.ResultSet, map: Map<number, AchievementRecord>,
    rowIds?: Map<number, number>, joined: boolean = false): number {
    const id: number = rs.getColumnIndex('id');
    const achievement: number = rs.getColumnIndex('ach_id');
    const progress: number = rs.getColumnIndex('current');
    const status: number = rs.getColumnIndex('status');
    const stamp: number = rs.getColumnIndex('timestamp');
    let count: number = 0;
    while (count < AchievementRepo.READ_BATCH && rs.goToNextRow()) {
      if (joined && count === 0 && rs.isColumnNull(id)) { return 0; }
      const row: AchievementRecord = new AchievementRecord();
      row.archiveId = archiveId;
      row.achId = rs.getLong(achievement);
      row.current = rs.getLong(progress);
      row.status = rs.getLong(status);
      row.timestamp = rs.getLong(stamp);
      map.set(row.achId, row);
      rowIds?.set(row.achId, rs.getLong(id));
      count++;
    }
    if (joined && count === 0) { throw new Error('成就档案已变更，请刷新后重试'); }
    return count;
  }

  private static pause(): Promise<void> {
    return new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
  }

  private static async readInBatches(archiveId: number, rs: relationalStore.ResultSet,
    rowIds?: Map<number, number>, joined: boolean = false, check?: () => void): Promise<Map<number, AchievementRecord>> {
    const map: Map<number, AchievementRecord> = new Map<number, AchievementRecord>();
    try {
      check?.();
      let first: boolean = true;
      while (AchievementRepo.readBatch(archiveId, rs, map, rowIds, joined && first) === AchievementRepo.READ_BATCH) {
        first = false;
        await AchievementRepo.pause();
        check?.();
      }
      return map;
    } finally { rs.close(); }
  }

  /** One ordered scan of four scalar columns. Only the current archive's completion map is live. */
  static async visitCompletions(current: () => boolean,
    visit: (archiveId: number, completed: Map<number, number>) => void): Promise<void> {
    if (!current()) { return; }
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
      'SELECT archive_id, ach_id, status, timestamp FROM achievement_entries ORDER BY archive_id, id');
    const completed: Map<number, number> = new Map<number, number>();
    let archiveId: number = 0;
    let count: number = 0;
    try {
      if (!current()) { return; }
      while (rs.goToNextRow()) {
        const owner: number = rs.getLong(0);
        if (owner !== archiveId) {
          if (!current()) { return; }
          if (archiveId > 0) { visit(archiveId, completed); }
          completed.clear();
          archiveId = owner;
        }
        // Match the detail page's last-row-wins rule for old databases with duplicate IDs.
        const id: number = rs.getLong(1);
        if (rs.getLong(2) >= 2) { completed.set(id, rs.getLong(3)); }
        else { completed.delete(id); }
        if (++count % 2048 === 0) {
          await new Promise<void>((resolve): void => { setTimeout((): void => resolve(), 0); });
          if (!current()) { return; }
        }
      }
      if (archiveId > 0 && current()) { visit(archiveId, completed); }
    } finally { rs.close(); }
  }

  /** Imported legacy duplicates use the last physical row, as in readRecords and visitCompletions. */
  private static latestRecord(store: relationalStore.RdbStore, archiveId: number, achId: number,
    rowIds?: Map<number, number>): AchievementRecord | undefined {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_entries');
    pred.equalTo('archive_id', archiveId).and().equalTo('ach_id', achId).orderByDesc('id').limitAs(1);
    const rs: relationalStore.ResultSet = store.querySync(pred);
    const map: Map<number, AchievementRecord> = new Map<number, AchievementRecord>();
    try {
      AchievementRepo.readBatch(archiveId, rs, map, rowIds);
      return map.get(achId);
    } finally { rs.close(); }
  }

  /** Compare the raw record, including hidden progress and timestamp sentinels, in the same transaction. */
  static async setRecord(archiveId: number, achId: number, done: boolean, timestampSec: number,
    expected?: AchievementArchive, reviewed?: AchievementCompletion): Promise<AchievementRecord | undefined> {
    return AchievementRepo.write<AchievementRecord | undefined>((store: relationalStore.RdbStore): AchievementRecord | undefined => {
      AchievementRepo.assertArchive(store, archiveId, expected, reviewed !== undefined);
      const rowIds: Map<number, number> = new Map<number, number>();
      const previous: AchievementRecord | undefined = AchievementRepo.latestRecord(store, archiveId, achId, rowIds);
      if (reviewed !== undefined && ((reviewed.record !== undefined && reviewed.record.archiveId !== archiveId) ||
        !UiafChanges.equal(previous, reviewed.record))) {
        throw new Error('成就进度已变化，请重新确认');
      }
      const status: number = done ? 3 : 0;
      const timestamp: number = done ? timestampSec : 0;
      if (previous !== undefined) {
        const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_entries');
        pred.equalTo('id', rowIds.get(achId)!).and().equalTo('archive_id', archiveId).and().equalTo('ach_id', achId);
        const state: relationalStore.ValuesBucket = { 'status': status, 'timestamp': timestamp };
        if (store.updateSync(state, pred) !== 1) { throw new Error('无法更新成就记录'); }
      } else {
        if (!done) { return undefined; }
        const values: relationalStore.ValuesBucket = {
          'archive_id': archiveId, 'ach_id': achId, 'current': 0, 'status': status, 'timestamp': timestamp,
        };
        if (store.insertSync('achievement_entries', values) <= 0) { throw new Error('无法添加成就记录'); }
      }
      const saved: AchievementRecord | undefined = AchievementRepo.latestRecord(store, archiveId, achId);
      if (saved === undefined || saved.status !== status || saved.timestamp !== timestamp ||
        saved.current !== (previous?.current ?? 0)) { throw new Error('成就记录未完整写入'); }
      return saved;
    }, expected, reviewed?.restoreVersion);
  }

  /** New archive and records share one transaction. Existing archives and the user's selection are left intact. */
  static async createWithRecords(name: string, records: AchievementRecord[],
    report?: (processed: number, committing: boolean) => void): Promise<string> {
    const base: string = name.trim();
    if (!base || records.length === 0) { throw new Error('成就档案为空'); }
    const version: number = DatabaseRestoreState.version();
    AchievementRepo.requireCurrent(version);
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      AchievementRepo.requireCurrent(version);
      const names: Set<string> = AchievementRepo.readNames(
        await tx.query(new relationalStore.RdbPredicates('achievement_archives')));
      let title: string = base;
      let suffix: number = 2;
      while (names.has(title)) { title = `${base} (${suffix++})`; }
      report?.(0, false);
      AchievementRepo.requireCurrent(version);
      const id: number = await tx.insert('achievement_archives', {
        'name': title, 'is_selected': 0, 'created_at': Date.now()
      });
      if (id <= 0) { throw new Error('创建成就档案失败'); }
      for (let start: number = 0; start < records.length; start += 500) {
        report?.(start, false);
        const end: number = Math.min(start + 500, records.length);
        const batch: relationalStore.ValuesBucket[] = [];
        for (let index: number = start; index < end; index++) {
          batch.push(AchievementRepo.entryValues(id, records[index]));
        }
        AchievementRepo.requireCurrent(version);
        if (await tx.batchInsert('achievement_entries', batch) !== batch.length) {
          throw new Error('成就写入不完整，导入已回滚');
        }
      }
      report?.(records.length, true);
      AchievementRepo.requireCurrent(version);
      await tx.commit();
      return title;
    } catch (error) {
      await tx.rollback();
      if (error instanceof Error) { throw error; }
      throw new Error('成就写入失败，已回滚');
    }
  }

  private static entryValues(archiveId: number, record: AchievementRecord): relationalStore.ValuesBucket {
    const values: relationalStore.ValuesBucket = {
      'archive_id': archiveId, 'ach_id': record.achId, 'current': record.current,
      'status': record.status, 'timestamp': record.timestamp
    };
    return values;
  }

  private static writeRecords(store: relationalStore.RdbStore, archiveId: number, records: AchievementRecord[]): number {
    for (let i: number = 0; i < records.length; i += AchievementRepo.WRITE_BATCH) {
      const end: number = Math.min(i + AchievementRepo.WRITE_BATCH, records.length);
      const batch: relationalStore.ValuesBucket[] = [];
      for (let j: number = i; j < end; j++) { batch.push(AchievementRepo.entryValues(archiveId, records[j])); }
      if (store.batchInsertSync('achievement_entries', batch) !== batch.length) {
        throw new Error('成就写入不完整，导入已回滚');
      }
    }
    return records.length;
  }

  private static replace(store: relationalStore.RdbStore, id: number, records: AchievementRecord[]): number {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_entries');
    pred.equalTo('archive_id', id);
    if (store.deleteSync(pred) < 0) { throw new Error('无法替换成就记录'); }
    return AchievementRepo.writeRecords(store, id, records);
  }

  static async replaceRecords(archiveId: number, records: AchievementRecord[]): Promise<number> {
    return AchievementRepo.write<number>((store: relationalStore.RdbStore): number => {
      AchievementRepo.assertArchive(store, archiveId);
      return AchievementRepo.replace(store, archiveId, records);
    });
  }

  /** Check overwrite conflicts before the delete. Merge strategies compare only IDs in their input. */
  private static async checkReplacement(existing: Map<number, AchievementRecord>,
    reviewed: Map<number, AchievementRecord> | undefined, check: () => void): Promise<void> {
    if (reviewed === undefined) { return; }
    const stale: string = '成就进度已变化，请重新预览后导入';
    if (existing.size !== reviewed.size) { throw new Error(stale); }
    let count: number = 0;
    for (const row of existing.values()) {
      if (!UiafChanges.equal(row, reviewed.get(row.achId))) { throw new Error(stale); }
      if (++count % AchievementRepo.READ_BATCH === 0) {
        await AchievementRepo.pause();
        check();
      }
    }
  }

  private static async insertBatch(tx: relationalStore.Transaction, batch: relationalStore.ValuesBucket[],
    check: () => void): Promise<void> {
    if (await tx.batchInsert('achievement_entries', batch) !== batch.length) {
      throw new Error('成就写入不完整，导入已回滚');
    }
    check();
  }

  /** The last physical row for a repeated ID is the visible one. Never take local row IDs from a file. */
  static async importRecords(archiveId: number, incoming: AchievementRecord[], strategy: UiafImportStrategy,
    expected?: AchievementArchive, reviewed?: Map<number, AchievementRecord>,
    version: number = AchievementRepo.versionOf(reviewed), current?: () => boolean,
    report?: (progress: UiafWriteProgress) => void): Promise<Map<number, AchievementRecord>> {
    const total: number = incoming.length;
    const check = (): void => {
      AchievementRepo.requireCurrent(version, expected);
      if (current && !current()) { throw new Error('成就导入已取消'); }
    };
    check();
    report?.(new UiafWriteProgress(0, total));
    const seen: Set<number> = new Set<number>();
    for (let start: number = 0; start < Math.max(1, total); start += AchievementRepo.READ_BATCH) {
      if (start > 0) { await AchievementRepo.pause(); }
      check();
      UiafCodec.validateRecords(archiveId, incoming.slice(start, start + AchievementRepo.READ_BATCH), strategy, seen);
    }
    seen.clear();
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      check();
      const header: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_archives');
      header.equalTo('id', archiveId);
      AchievementRepo.checkHeader(await tx.query(header), archiveId, expected, true);
      check();
      const replace: boolean = strategy === UiafImportStrategy.Overwrite;
      const rowIds: Map<number, number> = new Map<number, number>();
      const existing: Map<number, AchievementRecord> = await AchievementRepo.readInBatches(archiveId,
        await tx.query(AchievementRepo.entriesFor(archiveId), ['id', 'ach_id', 'current', 'status', 'timestamp']),
        strategy === UiafImportStrategy.Aggressive ? rowIds : undefined, false, check);
      check();
      if (replace) {
        await AchievementRepo.checkReplacement(existing, reviewed, check);
        check();
        const remove: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('achievement_entries');
        remove.equalTo('archive_id', archiveId);
        if (await tx.delete(remove) < 0) { throw new Error('无法替换成就记录'); }
        check();
      }
      for (let start: number = 0; start < total; start += AchievementRepo.WRITE_BATCH) {
        const end: number = Math.min(start + AchievementRepo.WRITE_BATCH, total);
        const additions: relationalStore.ValuesBucket[] = [];
        const updates: relationalStore.ValuesBucket[] = [];
        for (let index: number = start; index < end; index++) {
          const row: AchievementRecord = incoming[index];
          const prior: AchievementRecord | undefined = existing.get(row.achId);
          if (!replace && reviewed && !UiafChanges.equal(prior, reviewed.get(row.achId))) {
            throw new Error('成就进度已变化，请重新预览后导入');
          }
          if (replace || prior === undefined) {
            additions.push(AchievementRepo.entryValues(archiveId, row));
          } else if (strategy === UiafImportStrategy.Aggressive && !UiafChanges.equal(prior, row)) {
            const rowId: number | undefined = rowIds.get(row.achId);
            if (rowId === undefined || !Number.isSafeInteger(rowId) || rowId <= 0) { throw new Error('成就记录标识无效'); }
            const values: relationalStore.ValuesBucket = AchievementRepo.entryValues(archiveId, row);
            values['id'] = rowId;
            updates.push(values);
          }
        }
        // Explicit IDs and auto-incremented insertions must not share a batch's column set.
        if (updates.length > 0) { await AchievementRepo.insertBatch(tx, updates, check); }
        if (additions.length > 0) { await AchievementRepo.insertBatch(tx, additions, check); }
        if (!updates.length && !additions.length && end < total) { await AchievementRepo.pause(); }
        check();
        report?.(new UiafWriteProgress(end, total));
        check();
      }
      report?.(new UiafWriteProgress(total, total, true));
      check();
      await tx.commit();
      return existing;
    } catch (error) {
      await tx.rollback();
      if (error instanceof Error) { throw error; }
      throw new Error('成就写入失败，已回滚');
    }
  }
}
