/**
 * AchievementRepo.ets
 * achievement_archives / achievement_entries 表 CRUD：多档案管理、完整成就记录读写、原子替换。
 */
import { relationalStore } from '@kit.ArkData';
import { DatabaseRestoreState } from '../db/DatabaseRestoreState';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { AchievementArchive, AchievementCompletion, AchievementRecord, AchievementRestoreConflict, UiafChanges,
  UiafCodec, UiafImportStrategy } from '../../model/AchievementData';

export class AchievementRepo {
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
    const rs: relationalStore.ResultSet = store.querySync(pred);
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
      records = AchievementRepo.readRecords(archiveId, rs, undefined, true);
    } else {
      records = AchievementRepo.readRecords(archiveId, await RelationalStoreHelper.query(AchievementRepo.entriesFor(archiveId)));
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

  private static readRecords(archiveId: number, rs: relationalStore.ResultSet,
    rowIds?: Map<number, number>, joined: boolean = false): Map<number, AchievementRecord> {
    const map: Map<number, AchievementRecord> = new Map();
    try {
      const id: number = rs.getColumnIndex('id');
      const achievement: number = rs.getColumnIndex('ach_id');
      const progress: number = rs.getColumnIndex('current');
      const status: number = rs.getColumnIndex('status');
      const stamp: number = rs.getColumnIndex('timestamp');
      let found: boolean = false;
      while (rs.goToNextRow()) {
        if (joined && !found) {
          found = true;
          if (rs.isColumnNull(id)) { break; }
        }
        const r: AchievementRecord = new AchievementRecord();
        r.archiveId = archiveId;
        r.achId = rs.getLong(achievement);
        r.current = rs.getLong(progress);
        r.status = rs.getLong(status);
        r.timestamp = rs.getLong(stamp);
        map.set(r.achId, r);
        rowIds?.set(r.achId, rs.getLong(id));
      }
      if (joined && !found) { throw new Error('成就档案已变更，请刷新后重试'); }
    } finally { rs.close(); }
    return map;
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
    return AchievementRepo.readRecords(archiveId, store.querySync(pred), rowIds).get(achId);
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

  private static writeRecords(store: relationalStore.RdbStore, archiveId: number, records: AchievementRecord[],
    rowIds?: Map<number, number>): number {
    let inserted: number = 0;
    const CHUNK: number = 500;
    for (let i: number = 0; i < records.length; i += CHUNK) {
      const end: number = Math.min(i + CHUNK, records.length);
      const batch: Array<relationalStore.ValuesBucket> = [];
      for (let j: number = i; j < end; j++) {
        const values: relationalStore.ValuesBucket = AchievementRepo.entryValues(archiveId, records[j]);
        if (rowIds !== undefined) {
          const rowId: number | undefined = rowIds.get(records[j].achId);
          if (rowId === undefined || !Number.isSafeInteger(rowId) || rowId <= 0) { throw new Error('成就记录标识无效'); }
          values['id'] = rowId;
        }
        batch.push(values);
      }
      const count: number = store.batchInsertSync('achievement_entries', batch);
      if (count !== batch.length) {
        throw new Error('成就写入不完整，导入已回滚');
      }
      inserted += count;
    }
    return inserted;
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

  private static assertReviewed(existing: Map<number, AchievementRecord>, incoming: AchievementRecord[],
    strategy: UiafImportStrategy, reviewed?: Map<number, AchievementRecord>): void {
    if (reviewed === undefined) { return; }
    const stale: string = '成就进度已变化，请重新预览后导入';
    if (strategy === UiafImportStrategy.Overwrite) {
      if (existing.size !== reviewed.size) { throw new Error(stale); }
      for (const row of existing.values()) {
        if (!UiafChanges.equal(row, reviewed.get(row.achId))) { throw new Error(stale); }
      }
    } else {
      for (const row of incoming) {
        if (!UiafChanges.equal(existing.get(row.achId), reviewed.get(row.achId))) { throw new Error(stale); }
      }
    }
  }

  /** The last physical row for a repeated ID is the visible one. Never take local row IDs from a file. */
  static async importRecords(archiveId: number, incoming: AchievementRecord[], strategy: UiafImportStrategy,
    expected?: AchievementArchive, reviewed?: Map<number, AchievementRecord>,
    version: number = AchievementRepo.versionOf(reviewed)): Promise<Map<number, AchievementRecord>> {
    UiafCodec.validateRecords(archiveId, incoming, strategy);
    return AchievementRepo.write<Map<number, AchievementRecord>>((store: relationalStore.RdbStore): Map<number, AchievementRecord> => {
      AchievementRepo.assertArchive(store, archiveId, expected);
      const rowIds: Map<number, number> = new Map<number, number>();
      const existing: Map<number, AchievementRecord> = AchievementRepo.readRecords(archiveId,
        store.querySync(AchievementRepo.entriesFor(archiveId)), strategy === UiafImportStrategy.Aggressive ? rowIds : undefined);
      AchievementRepo.assertReviewed(existing, incoming, strategy, reviewed);
      if (strategy === UiafImportStrategy.Overwrite) {
        AchievementRepo.replace(store, archiveId, incoming);
        return existing;
      }
      const additions: AchievementRecord[] = [];
      const updates: AchievementRecord[] = [];
      for (const row of incoming) {
        const prior: AchievementRecord | undefined = existing.get(row.achId);
        if (prior === undefined) { additions.push(row); }
        else if (strategy === UiafImportStrategy.Aggressive && !UiafChanges.equal(prior, row)) { updates.push(row); }
      }
      // Keep explicit-ID replacements separate from auto-incrementing insertions.
      AchievementRepo.writeRecords(store, archiveId, updates, rowIds);
      AchievementRepo.writeRecords(store, archiveId, additions);
      return existing;
    }, expected, version);
  }
}
