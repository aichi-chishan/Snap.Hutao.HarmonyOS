/**
 * CultivationRepo.ets
 * cultivate_projects / cultivate_entries / cultivate_items 表 CRUD：
 * 养成计划多项目管理、计算结果落库为条目、材料勾选状态（对齐 Windows CultivateProject/Entry/Item）。
 */
import { relationalStore } from '@kit.ArkData';
import { DatabaseRestoreState } from '../db/DatabaseRestoreState';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { CalItem } from '../../model/Calculate';
import { CultivationDraft } from '../../model/CultivationDraft';
import { Logger } from '../../common/Logger';

const TAG: string = 'CultivationRepo';

/** An optimistic comparison failed. Reload the displayed project without retrying the user's tap. */
export class CultivationConflict extends Error {
  constructor(message: string = '材料或目标已变更，请重新确认') { super(message); }
}

/** 养成项目 */
export class CultivateProject {
  /** In-memory ownership only. A database restore can recreate all persisted keys. */
  restoreVersion: number = DatabaseRestoreState.version();
  id: number = 0;
  name: string = '';
  createdAt: number = 0;
  serverTimeZoneOffset: number = 8;
}

/** 条目内单个材料（含勾选状态） */
export class CultivateEntryItem {
  id: number = 0;
  itemId: number = 0;
  name: string = '';
  icon: string = '';
  count: number = 0;
  finished: boolean = false;
}

/** 养成条目（一个角色/一批培养目标 + 其材料清单） */
export class CultivateEntry {
  restoreVersion: number = DatabaseRestoreState.version();
  id: number = 0;
  projectId: number = 0;
  createdAt: number = 0;
  presentationRevision: number = 0;
  avatarId: number = 0;
  name: string = '';
  icon: string = '';
  level: number = 0;
  targetLevel: number = 0;
  items: CultivateEntryItem[] = [];
  inputJson: string = '';

  /** Keep previous callbacks bound to the old value, even after the row has been replaced. */
  withToggledItem(item: CultivateEntryItem, revision: number): CultivateEntry {
    const next: CultivateEntry = new CultivateEntry();
    next.restoreVersion = this.restoreVersion;
    next.id = this.id; next.projectId = this.projectId; next.createdAt = this.createdAt;
    next.avatarId = this.avatarId; next.name = this.name; next.icon = this.icon;
    next.level = this.level; next.targetLevel = this.targetLevel; next.inputJson = this.inputJson;
    next.presentationRevision = revision;
    next.items = this.items.map((row: CultivateEntryItem): CultivateEntryItem => {
      if (row.id !== item.id) { return row; }
      const changed: CultivateEntryItem = new CultivateEntryItem();
      changed.id = row.id; changed.itemId = row.itemId; changed.name = row.name;
      changed.icon = row.icon; changed.count = row.count; changed.finished = !row.finished;
      return changed;
    });
    return next;
  }

  sameContent(previous: CultivateEntry): boolean {
    if (this.restoreVersion !== previous.restoreVersion || this.id !== previous.id ||
      this.projectId !== previous.projectId || this.createdAt !== previous.createdAt ||
      this.avatarId !== previous.avatarId || this.name !== previous.name || this.icon !== previous.icon ||
      this.level !== previous.level || this.targetLevel !== previous.targetLevel || this.inputJson !== previous.inputJson ||
      this.items.length !== previous.items.length) { return false; }
    for (let index: number = 0; index < this.items.length; index++) {
      const a: CultivateEntryItem = this.items[index];
      const b: CultivateEntryItem = previous.items[index];
      if (a.id !== b.id || a.itemId !== b.itemId || a.finished !== b.finished || a.count !== b.count ||
        a.name !== b.name || a.icon !== b.icon) { return false; }
    }
    return true;
  }

  /** 已备齐材料数 */
  finishedCount(): number {
    let n: number = 0;
    for (const it of this.items) {
      if (it.finished) {
        n++;
      }
    }
    return n;
  }
}

export class CultivationPreparedEntry {
  restoreVersion: number = DatabaseRestoreState.version();
  draft: CultivationDraft = new CultivationDraft();
  items: CalItem[] = [];
}

/** Only the two corrected totals can be written. Other rows remain part of the read-only snapshot. */
export class CultivationExperienceRepair {
  readonly entry: CultivateEntry;
  readonly books: CalItem;
  readonly mora: CalItem;
  readonly previousMora: CultivateEntryItem | undefined;

  constructor(entry: CultivateEntry, books: CalItem, mora: CalItem) {
    this.entry = entry;
    this.books = books;
    this.mora = mora;
    this.previousMora = entry.items.find((item: CultivateEntryItem): boolean => item.itemId === 202);
  }
}

/** Only the matching project rows from a user-reviewed replacement are compared on commit. */
export class CultivationSaveReview {
  restoreVersion: number = DatabaseRestoreState.version();
  project: CultivateProject | undefined = undefined;
  existing: CultivateEntry[] = [];
  updated: number = 0;
  removed: number = 0;
  repeated: number = 0;
  overwrite: boolean = false;
}

export class CultivationSaveReport {
  added: number = 0;
  updated: number = 0;
  removed: number = 0;
  skipped: number = 0;
  details: string[] = [];
}

export class CultivationRepo {
  /** Check at the start and end of asynchronous reads and before entering synchronous write transactions. */
  static requireCurrent(expected?: number): number {
    const version: number = DatabaseRestoreState.version();
    if (version < 0) { throw new Error('正在还原备份，请稍后重试'); }
    if (expected !== undefined && expected !== version) { throw new CultivationConflict('备份已还原，请刷新后重新确认'); }
    return version;
  }

  // ================= 项目 =================

  static async getProjects(): Promise<CultivateProject[]> {
    const version: number = CultivationRepo.requireCurrent();
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_projects');
    pred.orderByAsc('id');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const list: CultivateProject[] = [];
    try {
      CultivationRepo.requireCurrent(version);
      while (rs.goToNextRow()) {
        const p: CultivateProject = new CultivateProject();
        p.id = rs.getLong(rs.getColumnIndex('id'));
        p.name = rs.getString(rs.getColumnIndex('name'));
        p.createdAt = rs.getLong(rs.getColumnIndex('created_at'));
        p.serverTimeZoneOffset = rs.getLong(rs.getColumnIndex('server_timezone_offset'));
        list.push(p);
      }
    } finally {
      rs.close();
    }
    return list;
  }

  /** Select the same fallback as the project picker without materializing the complete project list. */
  static async calendarProject(selectedId: number): Promise<CultivateProject | undefined> {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    const preferred: number = Number.isSafeInteger(selectedId) && selectedId > 0 ? selectedId : 0;
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT id, name, created_at, server_timezone_offset FROM cultivate_projects WHERE id = ' +
      'COALESCE((SELECT id FROM cultivate_projects WHERE id = ?), (SELECT MIN(id) FROM cultivate_projects))',
      [preferred]);
    try {
      if (!rs.goToNextRow()) { return undefined; }
      const project: CultivateProject = new CultivateProject();
      project.id = rs.getLong(rs.getColumnIndex('id'));
      project.name = rs.getString(rs.getColumnIndex('name'));
      project.createdAt = rs.getLong(rs.getColumnIndex('created_at'));
      project.serverTimeZoneOffset = rs.getLong(rs.getColumnIndex('server_timezone_offset'));
      return project;
    } finally { rs.close(); }
  }

  /** Stream only rotation IDs for one entry at a time. Completed materials still identify the entry's family. */
  static async visitCalendarTargets(projectId: number, materialIds: number[], current: () => boolean,
    visit: (targetId: number, itemIds: number[]) => void): Promise<void> {
    if (!current() || !materialIds.length) { return; }
    const markers: string = materialIds.map((): string => '?').join(',');
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT e.id, e.avatar_id, i.item_id FROM cultivate_entries e JOIN cultivate_items i ON i.entry_id = e.id ' +
      'WHERE e.project_id = ? AND i.item_id IN (' + markers + ') ORDER BY e.created_at DESC, e.id ASC',
      [projectId, ...materialIds]);
    try {
      const entryColumn: number = rs.getColumnIndex('id');
      const targetColumn: number = rs.getColumnIndex('avatar_id');
      const itemColumn: number = rs.getColumnIndex('item_id');
      let entry: number = -1;
      let target: number = 0;
      let ids: number[] = [];
      while (current() && rs.goToNextRow()) {
        const next: number = rs.getLong(entryColumn);
        if (next !== entry) {
          if (ids.length > 0) { visit(target, ids); }
          if (!current()) { return; }
          entry = next;
          target = rs.getLong(targetColumn);
          ids = [];
        }
        ids.push(rs.getLong(itemColumn));
      }
      if (ids.length > 0 && current()) { visit(target, ids); }
    } finally { rs.close(); }
  }

  static async createProject(name: string, serverTimeZoneOffset: number = 8, restoreVersion?: number): Promise<CultivateProject> {
    CultivationRepo.requireCurrent(restoreVersion);
    const projectName: string = name.trim();
    if (projectName.length === 0) { throw new Error('请输入项目名称'); }
    const createdAt: number = Date.now();
    const values: relationalStore.ValuesBucket = {
      'name': projectName,
      'created_at': createdAt,
      'server_timezone_offset': serverTimeZoneOffset,
    };
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    const duplicates: relationalStore.ResultSet = store.querySync(
      new relationalStore.RdbPredicates('cultivate_projects').equalTo('name', projectName), ['id']);
    try {
      if (duplicates.goToFirstRow()) { throw new Error('已存在同名养成项目'); }
    } finally { duplicates.close(); }
    const id: number = store.insertSync('cultivate_projects', values);
    if (id <= 0) { throw new Error('创建养成项目失败'); }
    const p: CultivateProject = new CultivateProject();
    p.id = id;
    p.name = projectName;
    p.createdAt = createdAt;
    p.serverTimeZoneOffset = serverTimeZoneOffset;
    Logger.info(TAG, `created project ${id}`);
    return p;
  }

  /** 同一事务删除项目、条目、材料与该项目的库存。 */
  static async deleteProject(id: number, expected?: CultivateProject): Promise<void> {
    CultivationRepo.requireCurrent(expected?.restoreVersion);
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const project: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_projects');
      project.equalTo('id', id);
      if (expected !== undefined) {
        if (id !== expected.id) { throw new Error('养成项目已切换'); }
        project.equalTo('name', expected.name).equalTo('created_at', expected.createdAt)
          .equalTo('server_timezone_offset', expected.serverTimeZoneOffset);
      }
      store.executeSync('DELETE FROM cultivate_items WHERE entry_id IN (SELECT id FROM cultivate_entries WHERE project_id = ?)', [id]);
      if (store.deleteSync(new relationalStore.RdbPredicates('cultivate_entries').equalTo('project_id', id)) < 0 ||
        store.deleteSync(new relationalStore.RdbPredicates('cultivate_inventory').equalTo('project_id', id)) < 0 ||
        store.deleteSync(project) !== 1) {
        throw new Error('养成项目已变更，请刷新后重试');
      }
      store.commit();
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '删除养成项目失败');
    }
  }

  // ================= 条目 =================

  /** 项目内条目（含材料清单） */
  static async getEntries(projectId: number): Promise<CultivateEntry[]> {
    const version: number = CultivationRepo.requireCurrent();
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries');
    pred.equalTo('project_id', projectId);
    pred.orderByDesc('created_at');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const entries: CultivateEntry[] = CultivationRepo.readEntries(rs, version);
    await CultivationRepo.attachItems(entries);
    CultivationRepo.requireCurrent(version);
    return entries;
  }

  /** Keep the reviewed rows independent of the page, including its filters and mutable view state. */
  static async reviewEntries(projectId: number, displayed: CultivateEntry[]): Promise<CultivateEntry[]> {
    const entries: CultivateEntry[] = await CultivationRepo.getEntries(projectId);
    CultivationRepo.verifyContents(entries, displayed);
    return entries;
  }

  private static readEntries(rs: relationalStore.ResultSet, restoreVersion?: number): CultivateEntry[] {
    const entries: CultivateEntry[] = [];
    try {
      CultivationRepo.requireCurrent(restoreVersion);
      while (rs.goToNextRow()) {
        const e: CultivateEntry = new CultivateEntry();
        e.id = rs.getLong(rs.getColumnIndex('id'));
        e.projectId = rs.getLong(rs.getColumnIndex('project_id'));
        e.createdAt = rs.getLong(rs.getColumnIndex('created_at'));
        e.avatarId = rs.getLong(rs.getColumnIndex('avatar_id'));
        e.name = rs.getString(rs.getColumnIndex('name'));
        e.icon = rs.getString(rs.getColumnIndex('icon'));
        e.level = rs.getLong(rs.getColumnIndex('level'));
        e.targetLevel = rs.getLong(rs.getColumnIndex('target_level'));
        e.inputJson = rs.getString(rs.getColumnIndex('input_json'));
        entries.push(e);
      }
    } finally {
      rs.close();
    }
    return entries;
  }

  /** The preflight uses async queries. The final comparison reads the same rows within the write transaction. */
  private static matchingQuery(projectId: number, ids: number[]): relationalStore.RdbPredicates {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries');
    pred.equalTo('project_id', projectId).and().in('avatar_id', ids).orderByAsc('id');
    return pred;
  }

  static async matchingEntries(projectId: number, ids: number[]): Promise<CultivateEntry[]> {
    const version: number = CultivationRepo.requireCurrent();
    const entries: CultivateEntry[] = [];
    for (let start: number = 0; start < ids.length; start += 500) {
      const pred: relationalStore.RdbPredicates = CultivationRepo.matchingQuery(projectId, ids.slice(start, start + 500));
      const batch: CultivateEntry[] = CultivationRepo.readEntries(await RelationalStoreHelper.query(pred), version);
      for (const entry of batch) { entries.push(entry); }
    }
    await CultivationRepo.attachItems(entries);
    CultivationRepo.requireCurrent(version);
    return entries;
  }

  private static verifyOverwrite(store: relationalStore.RdbStore, projectId: number,
    ids: number[], expected: CultivateEntry[]): void {
    const entries: CultivateEntry[] = [];
    for (let start: number = 0; start < ids.length; start += 500) {
      const pred: relationalStore.RdbPredicates = CultivationRepo.matchingQuery(projectId, ids.slice(start, start + 500));
      const batch: CultivateEntry[] = CultivationRepo.readEntries(store.querySync(pred));
      for (const entry of batch) { entries.push(entry); }
    }
    CultivationRepo.attachReviewedItems(store, entries, expected);
    // The order determines which existing copy survives an overwrite.
    for (let index: number = 0; index < entries.length; index++) {
      if (!entries[index].sameContent(expected[index])) { throw new Error('目标或材料状态已变化，请重新确认'); }
    }
  }

  private static attachReviewedItems(store: relationalStore.RdbStore, entries: CultivateEntry[], expected: CultivateEntry[]): void {
    if (entries.length !== expected.length) { throw new Error('培养目标已变化，请重新确认'); }
    for (let start: number = 0; start < entries.length; start += 500) {
      const batch: Map<number, CultivateEntry> = new Map<number, CultivateEntry>();
      for (const entry of entries.slice(start, start + 500)) { batch.set(entry.id, entry); }
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
      pred.in('entry_id', Array.from(batch.keys())).orderByAsc('entry_id').orderByAsc('id');
      CultivationRepo.readItems(store.querySync(pred), batch);
    }
  }

  /** Today-first ordering and equal creation times are irrelevant to a repair. Match by entry ID. */
  private static verifyContents(entries: CultivateEntry[], expected: CultivateEntry[]): Map<number, CultivateEntry> {
    const byId: Map<number, CultivateEntry> = new Map<number, CultivateEntry>();
    for (const entry of expected) { byId.set(entry.id, entry); }
    if (entries.length !== expected.length || byId.size !== expected.length) {
      throw new Error('培养目标已变化，请刷新后重新确认');
    }
    for (const entry of entries) {
      const previous: CultivateEntry | undefined = byId.get(entry.id);
      if (previous === undefined || !entry.sameContent(previous)) { throw new Error('目标或材料状态已变化，请重新确认'); }
    }
    return byId;
  }

  /** 仅查询当前项目的条目，分批限制绑定参数数量。每个条目的材料仍按 id 升序。 */
  private static async attachItems(entries: CultivateEntry[]): Promise<void> {
    const batchSize: number = 500;
    for (let start: number = 0; start < entries.length; start += batchSize) {
      const batch: Map<number, CultivateEntry> = new Map<number, CultivateEntry>();
      for (const entry of entries.slice(start, start + batchSize)) { batch.set(entry.id, entry); }
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
      pred.in('entry_id', Array.from(batch.keys()));
      pred.orderByAsc('entry_id').orderByAsc('id');
      const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
      CultivationRepo.readItems(rs, batch);
    }
  }

  private static readItems(rs: relationalStore.ResultSet, batch: Map<number, CultivateEntry>): void {
    try {
      const entryColumn: number = rs.getColumnIndex('entry_id');
      while (rs.goToNextRow()) {
        const entry: CultivateEntry | undefined = batch.get(rs.getLong(entryColumn));
        if (entry === undefined) { continue; }
        const it: CultivateEntryItem = new CultivateEntryItem();
        it.id = rs.getLong(rs.getColumnIndex('id'));
        it.itemId = rs.getLong(rs.getColumnIndex('item_id'));
        it.name = rs.getString(rs.getColumnIndex('name'));
        it.icon = rs.getString(rs.getColumnIndex('icon'));
        it.count = rs.getLong(rs.getColumnIndex('count'));
        it.finished = rs.getLong(rs.getColumnIndex('finished')) === 1;
        entry.items.push(it);
      }
    } finally {
      rs.close();
    }
  }

  /**
   * 新增条目（一次培养目标 + 其材料清单）。
   * 同名材料合并数量（avatar/skill/weapon consume 中会重复出现同类素材）。
   */
  static async addEntry(projectId: number, avatarId: number, name: string, icon: string,
    level: number, targetLevel: number, items: CalItem[], restoreVersion?: number): Promise<number> {
    CultivationRepo.requireCurrent(restoreVersion);
    const entryValues: relationalStore.ValuesBucket = {
      'project_id': projectId,
      'avatar_id': avatarId,
      'name': name,
      'icon': icon,
      'level': level,
      'target_level': targetLevel,
      'created_at': Date.now(),
    };
    // 先合并到新对象，避免重复保存时改写原始计算结果；同步事务防止半条计划。
    const merged: Map<string, CalItem> = new Map<string, CalItem>();
    for (const it of items) {
      if (it.num <= 0) {
        continue;
      }
      const key: string = it.id > 0 ? String(it.id) : it.name;
      let target: CalItem | undefined = merged.get(key);
      if (target === undefined) {
        target = new CalItem();
        target.id = it.id;
        target.name = it.name;
        target.icon = it.icon;
        merged.set(key, target);
      }
      target.num += it.num;
    }
    if (merged.size === 0) {
      throw new Error('没有需要培养的材料；未创建空计划条目');
    }
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const entryId: number = store.insertSync('cultivate_entries', entryValues);
      if (entryId <= 0) { throw new Error('条目写入未完成，已撤销本次保存'); }
      const rows: relationalStore.ValuesBucket[] = [];
      for (const it of merged.values()) {
        const values: relationalStore.ValuesBucket = {
          'entry_id': entryId,
          'item_id': it.id,
          'name': it.name,
          'icon': it.icon,
          'count': it.num,
          'finished': 0
        };
        rows.push(values);
      }
      const inserted: number = store.batchInsertSync('cultivate_items', rows);
      if (inserted !== rows.length) {
        throw new Error('材料写入不完整，已撤销本次保存');
      }
      store.commit();
      return entryId;
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '保存养成计划失败');
    }
  }

  private static requireProject(store: relationalStore.RdbStore, projectId: number, expected?: CultivateProject): void {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_projects');
    pred.equalTo('id', projectId);
    if (expected !== undefined) {
      if (expected.id !== projectId) { throw new Error('养成项目已切换，请重新确认'); }
      pred.equalTo('name', expected.name).equalTo('created_at', expected.createdAt)
        .equalTo('server_timezone_offset', expected.serverTimeZoneOffset);
    }
    const rows: relationalStore.ResultSet = store.querySync(pred, ['id']);
    try {
      if (!rows.goToFirstRow()) { throw new CultivationConflict('计划已被删除或变更，请重新选择项目'); }
    } finally { rows.close(); }
  }

  /** Recheck the entire reviewed project, then patch only missing books and their Mora cost by entry ID. */
  static async repairExperience(project: CultivateProject, expected: CultivateEntry[],
    repairs: CultivationExperienceRepair[]): Promise<void> {
    if (repairs.length === 0) { return; }
    CultivationRepo.requireCurrent(project.restoreVersion);
    for (const entry of expected) { CultivationRepo.requireCurrent(entry.restoreVersion); }
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      CultivationRepo.requireProject(store, project.id, project);
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries');
      pred.equalTo('project_id', project.id);
      const entries: CultivateEntry[] = CultivationRepo.readEntries(store.querySync(pred));
      CultivationRepo.attachReviewedItems(store, entries, expected);
      const remaining: Map<number, CultivateEntry> = CultivationRepo.verifyContents(entries, expected);
      for (const repair of repairs) {
        const entry: CultivateEntry = repair.entry;
        const previous: CultivateEntryItem | undefined = repair.previousMora;
        if (entry.projectId !== project.id || remaining.get(entry.id) !== entry || repair.books.id !== 104003 ||
          repair.mora.id !== 202 || !Number.isSafeInteger(repair.books.num) || repair.books.num <= 0 ||
          !Number.isSafeInteger(repair.mora.num) || repair.mora.num - (previous?.count ?? 0) !== repair.books.num * 4000 ||
          entry.items.some((item: CultivateEntryItem): boolean => item.itemId === 104003)) {
          throw new Error('补算清单已变化，请重新确认');
        }
        remaining.delete(entry.id);
        if (previous !== undefined) {
          const mora: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
          mora.equalTo('id', previous.id).equalTo('entry_id', entry.id).equalTo('item_id', 202)
            .equalTo('count', previous.count).equalTo('finished', previous.finished ? 1 : 0);
          if (store.updateSync({ 'count': repair.mora.num, 'finished': 0 }, mora) !== 1) {
            throw new Error('摩拉更新未完成，已撤销本次补算');
          }
        }
        const additions: CalItem[] = previous === undefined ? [repair.books, repair.mora] : [repair.books];
        for (const item of additions) {
          const values: relationalStore.ValuesBucket = {
            'entry_id': entry.id, 'item_id': item.id, 'name': item.name, 'icon': item.icon, 'count': item.num, 'finished': 0
          };
          if (store.insertSync('cultivate_items', values) <= 0) { throw new Error('材料写入未完成，已撤销本次补算'); }
        }
      }
      store.commit();
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '补算失败，原计划保持不变');
    }
  }

  /** All input/result pairs commit together, including independent copies of the same equipment. */
  static async saveDrafts(projectId: number, prepared: CultivationPreparedEntry[],
    overwrite: boolean, createNew: boolean = false, review?: CultivationSaveReview): Promise<CultivationSaveReport> {
    if (prepared.length === 0) { throw new Error('没有可保存的培养目标'); }
    CultivationRepo.requireCurrent(review?.restoreVersion);
    CultivationRepo.requireCurrent(review?.project?.restoreVersion);
    const encoded: string[] = prepared.map((entry: CultivationPreparedEntry): string => {
      CultivationRepo.requireCurrent(entry.restoreVersion);
      return CultivationDraft.encode(entry.draft);
    });
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    const report: CultivationSaveReport = new CultivationSaveReport();
    const replaceById: Map<number, number> = new Map<number, number>();
    if (overwrite && !createNew) {
      for (let index: number = 0; index < prepared.length; index++) {
        const draft: CultivationDraft = prepared[index].draft;
        if (draft.entryId === 0) { replaceById.set(draft.itemId, index); }
      }
    }
    if (projectId === 0 && prepared.every((entry: CultivationPreparedEntry, index: number): boolean =>
      entry.draft.entryId === 0 && (entry.items.length === 0 ||
        (replaceById.has(entry.draft.itemId) && replaceById.get(entry.draft.itemId) !== index)))) {
      report.skipped = prepared.length;
      report.details.push('所有目标均已达成，未创建空项目');
      return report;
    }
    store.beginTransaction();
    try {
      let targetProject: number = projectId;
      if (targetProject === 0) {
        targetProject = store.insertSync('cultivate_projects', { 'name': '默认养成计划', 'created_at': Date.now() });
        if (targetProject <= 0) { throw new Error('项目写入未完成，已撤销本次保存'); }
      }
      CultivationRepo.requireProject(store, targetProject, review?.project);
      // Reuse the rows just checked under the transaction, without two more SELECTs per goal.
      const reviewedByItem: Map<number, CultivateEntry[]> = new Map<number, CultivateEntry[]>();
      const reviewedCounts: Map<number, number> = new Map<number, number>();
      const checked: boolean = review !== undefined && review.overwrite && projectId > 0;
      if (checked && review !== undefined) {
        CultivationRepo.verifyOverwrite(store, targetProject, Array.from(replaceById.keys()), review.existing);
        for (const row of review.existing) {
          const matching: CultivateEntry[] = reviewedByItem.get(row.avatarId) ?? [];
          matching.push(row);
          reviewedByItem.set(row.avatarId, matching);
          reviewedCounts.set(row.id, row.items.length);
        }
      }
      for (let index: number = 0; index < prepared.length; index++) {
        const entry: CultivationPreparedEntry = prepared[index];
        const draft: CultivationDraft = entry.draft;
        if (draft.entryId === 0 && replaceById.has(draft.itemId) && replaceById.get(draft.itemId) !== index) {
          report.skipped++; report.details.push(`${draft.name}：同编号按最后一个目标覆盖`); continue;
        }
        let entryId: number = 0;
        let input: string = '';
        const replacedIds: number[] = [];
        let reviewed: CultivateEntry | undefined = undefined;
        if (checked && draft.entryId === 0) {
          const matches: CultivateEntry[] = reviewedByItem.get(draft.itemId) ?? [];
          if (matches.length > 0) {
            reviewed = matches[0];
            entryId = reviewed.id;
            for (let copy: number = 1; copy < matches.length; copy++) { replacedIds.push(matches[copy].id); }
          }
        } else if (draft.entryId > 0 || !createNew) {
          const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries');
          pred.equalTo('project_id', targetProject).orderByAsc('id');
          if (draft.entryId > 0) { pred.equalTo('id', draft.entryId); }
          else { pred.equalTo('avatar_id', draft.itemId); }
          const existing: relationalStore.ResultSet = store.querySync(pred);
          try {
            if (existing.goToFirstRow()) {
              entryId = existing.getLong(existing.getColumnIndex('id'));
              input = existing.getString(existing.getColumnIndex('input_json'));
              if (overwrite && draft.entryId === 0) {
                while (existing.goToNextRow()) { replacedIds.push(existing.getLong(existing.getColumnIndex('id'))); }
              }
            }
          } finally { existing.close(); }
        }
        if (draft.entryId > 0 && (entryId !== draft.entryId || input !== draft.expectedInput)) {
          throw new Error(`${draft.name} 的计划已变更，请关闭编辑后重新打开`);
        }
        if (entryId > 0 && draft.entryId === 0 && !overwrite) {
          report.skipped++; report.details.push(`${draft.name}：已存在，跳过`); continue;
        }
        const merged: Map<number, CalItem> = new Map<number, CalItem>();
        for (const item of entry.items) {
          if (!Number.isSafeInteger(item.id) || item.id <= 0 || !Number.isSafeInteger(item.num) || item.num < 0) {
            throw new Error(`${draft.name} 的材料结果无效，已撤销本次保存`);
          }
          if (item.num === 0) { continue; }
          const value: CalItem = merged.get(item.id) ?? new CalItem();
          value.id = item.id; value.name = item.name; value.icon = item.icon; value.num += item.num;
          if (!Number.isSafeInteger(value.num)) { throw new Error('材料数量超出安全范围，已撤销本次保存'); }
          merged.set(item.id, value);
        }
        if (merged.size === 0 && entryId === 0) {
          report.skipped++; report.details.push(`${draft.name}：已达目标，无新增材料`); continue;
        }
        // A completed replacement retires the old copies. Explicit edits/resyncs keep their own entry.
        const retire: boolean = merged.size === 0 && entryId > 0 && draft.entryId === 0 && overwrite;
        if (retire) { replacedIds.push(entryId); }
        for (const replacedId of replacedIds) {
          const materials: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items').equalTo('entry_id', replacedId);
          const target: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries').equalTo('id', replacedId);
          const removed: number = store.deleteSync(materials);
          if (removed < 0 || removed !== (reviewedCounts.get(replacedId) ?? removed) || store.deleteSync(target) !== 1) {
            throw new Error('旧目标替换失败，已撤销本次保存');
          }
        }
        report.removed += replacedIds.length;
        if (retire) {
          report.details.push(`${draft.name}：已达成，移除 ${replacedIds.length} 个旧目标`);
          continue;
        }
        const finished: Map<number, number> = new Map<number, number>();
        if (entryId > 0) {
          const itemPred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
          itemPred.equalTo('entry_id', entryId);
          let itemCount: number = 0;
          if (reviewed !== undefined) {
            itemCount = reviewed.items.length;
            for (const material of reviewed.items) {
              if (material.finished) { finished.set(material.itemId, material.count); }
            }
          } else {
            const rows: relationalStore.ResultSet = store.querySync(itemPred);
            try {
              while (rows.goToNextRow()) {
                itemCount++;
                if (rows.getLong(rows.getColumnIndex('finished')) === 1) {
                  finished.set(rows.getLong(rows.getColumnIndex('item_id')), rows.getLong(rows.getColumnIndex('count')));
                }
              }
            } finally { rows.close(); }
          }
          if (store.deleteSync(itemPred) !== itemCount) { throw new Error('旧材料更新未完成，已撤销本次保存'); }
        }
        const values: relationalStore.ValuesBucket = {
          'project_id': targetProject, 'avatar_id': draft.itemId, 'name': draft.name, 'icon': draft.icon,
          'level': draft.current, 'target_level': draft.target, 'input_json': encoded[index]
        };
        if (entryId > 0) {
          const updatePred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries');
          updatePred.equalTo('id', entryId);
          if (store.updateSync(values, updatePred) !== 1) { throw new Error('计划更新未完成'); }
          report.updated++; report.details.push(`${draft.name}：已更新`);
        } else {
          values['created_at'] = Date.now();
          entryId = store.insertSync('cultivate_entries', values);
          if (entryId <= 0) { throw new Error('条目写入未完成，已撤销本次保存'); }
          report.added++; report.details.push(`${draft.name}：已新增`);
        }
        for (const item of merged.values()) {
          const itemRowId: number = store.insertSync('cultivate_items', {
            'entry_id': entryId, 'item_id': item.id, 'name': item.name, 'icon': item.icon,
            'count': item.num, 'finished': finished.get(item.id) === item.num ? 1 : 0
          });
          if (itemRowId <= 0) { throw new Error('材料写入未完成，已撤销本次保存'); }
        }
      }
      store.commit();
      return report;
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '保存失败，原计划保持不变');
    }
  }

  private static entryIdentity(entryId: number, expected?: CultivateEntry): relationalStore.RdbPredicates {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries');
    pred.equalTo('id', entryId);
    if (expected !== undefined) {
      if (expected.id !== entryId) { throw new Error('培养目标已变更'); }
      pred.equalTo('project_id', expected.projectId).equalTo('avatar_id', expected.avatarId)
        .equalTo('created_at', expected.createdAt).equalTo('level', expected.level)
        .equalTo('target_level', expected.targetLevel).equalTo('input_json', expected.inputJson);
    }
    return pred;
  }

  static async removeEntry(entryId: number, expected?: CultivateEntry): Promise<void> {
    CultivationRepo.requireCurrent(expected?.restoreVersion);
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      if (store.deleteSync(new relationalStore.RdbPredicates('cultivate_items').equalTo('entry_id', entryId)) < 0 ||
        store.deleteSync(CultivationRepo.entryIdentity(entryId, expected)) !== 1) {
        throw new Error('培养目标已变更，请刷新后重试');
      }
      store.commit();
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '删除培养目标失败');
    }
  }

  /** Compare the reviewed target and material in the same transaction as the toggle. */
  static async toggleItem(entry: CultivateEntry, item: CultivateEntryItem, project?: CultivateProject): Promise<void> {
    CultivationRepo.requireCurrent(entry.restoreVersion);
    CultivationRepo.requireCurrent(project?.restoreVersion);
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      if (project !== undefined) { CultivationRepo.requireProject(store, entry.projectId, project); }
      const entries: CultivateEntry[] = CultivationRepo.readEntries(store.querySync(CultivationRepo.entryIdentity(entry.id, entry)));
      if (entries.length !== 1) { throw new CultivationConflict(); }
      // A local update reuses the sibling materials. Check those rows as well, bounded to this one entry.
      CultivationRepo.attachReviewedItems(store, entries, [entry]);
      if (!entries[0].sameContent(entry)) { throw new CultivationConflict(); }
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
      pred.equalTo('id', item.id).equalTo('entry_id', entry.id).equalTo('item_id', item.itemId)
        .equalTo('count', item.count).equalTo('finished', item.finished ? 1 : 0);
      const changed: number = store.updateSync({ 'finished': item.finished ? 0 : 1 }, pred);
      if (changed === 0) { throw new CultivationConflict(); }
      if (changed !== 1) { throw new Error('材料写入未完成'); }
      store.commit();
    } catch (e) {
      store.rollBack();
      if (e instanceof CultivationConflict) { throw e; }
      throw new Error('材料写入失败，请稍后重试');
    }
  }
}
