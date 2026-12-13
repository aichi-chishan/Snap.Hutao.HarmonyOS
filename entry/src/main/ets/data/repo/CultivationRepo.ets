/**
 * CultivationRepo.ets
 * cultivate_projects / cultivate_entries / cultivate_items 表 CRUD：
 * 养成计划多项目管理、计算结果落库为条目、材料勾选状态（对齐 Windows CultivateProject/Entry/Item）。
 */
import { relationalStore } from '@kit.ArkData';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { CalItem } from '../../model/Calculate';
import { CultivationDraft } from '../../model/CultivationDraft';
import { Logger } from '../../common/Logger';

const TAG: string = 'CultivationRepo';

/** 养成项目 */
export class CultivateProject {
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

  sameContent(previous: CultivateEntry): boolean {
    if (this.id !== previous.id || this.projectId !== previous.projectId || this.createdAt !== previous.createdAt ||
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
  draft: CultivationDraft = new CultivationDraft();
  items: CalItem[] = [];
}

export class CultivationSaveReport {
  added: number = 0;
  updated: number = 0;
  skipped: number = 0;
  details: string[] = [];
}

export class CultivationRepo {
  // ================= 项目 =================

  static async getProjects(): Promise<CultivateProject[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_projects');
    pred.orderByAsc('id');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const list: CultivateProject[] = [];
    try {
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

  static async createProject(name: string, serverTimeZoneOffset: number = 8): Promise<CultivateProject> {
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
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries');
    pred.equalTo('project_id', projectId);
    pred.orderByDesc('created_at');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const entries: CultivateEntry[] = [];
    try {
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
    await CultivationRepo.attachItems(entries);
    return entries;
  }

  /** 仅查询当前项目的条目，分批限制绑定参数数量。每个条目的材料仍按 id 升序。 */
  private static async attachItems(entries: CultivateEntry[]): Promise<void> {
    const batchSize: number = 500;
    for (let start: number = 0; start < entries.length; start += batchSize) {
      const batch: Map<number, CultivateEntry> = new Map<number, CultivateEntry>();
      for (const entry of entries.slice(start, start + batchSize)) { batch.set(entry.id, entry); }
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
      pred.in('entry_id', Array.from(batch.keys()));
      pred.orderByAsc('id');
      const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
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
  }

  /**
   * 新增条目（一次培养目标 + 其材料清单）。
   * 同名材料合并数量（avatar/skill/weapon consume 中会重复出现同类素材）。
   */
  static async addEntry(projectId: number, avatarId: number, name: string, icon: string,
    level: number, targetLevel: number, items: CalItem[]): Promise<number> {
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

  /** All input/result pairs commit together, including independent copies of the same equipment. */
  static async saveDrafts(projectId: number, prepared: CultivationPreparedEntry[],
    overwrite: boolean, createNew: boolean = false): Promise<CultivationSaveReport> {
    if (prepared.length === 0) { throw new Error('没有可保存的培养目标'); }
    const encoded: string[] = prepared.map((entry: CultivationPreparedEntry): string => CultivationDraft.encode(entry.draft));
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    const report: CultivationSaveReport = new CultivationSaveReport();
    store.beginTransaction();
    try {
      let targetProject: number = projectId;
      if (targetProject === 0) {
        targetProject = store.insertSync('cultivate_projects', { 'name': '默认养成计划', 'created_at': Date.now() });
        if (targetProject <= 0) { throw new Error('项目写入未完成，已撤销本次保存'); }
      }
      const projectPred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_projects');
      projectPred.equalTo('id', targetProject);
      const projectRows: relationalStore.ResultSet = store.querySync(projectPred);
      let exists: boolean = false;
      try { exists = projectRows.goToFirstRow(); } finally { projectRows.close(); }
      if (!exists) { throw new Error('计划已被删除，请重新选择项目'); }
      for (let index: number = 0; index < prepared.length; index++) {
        const entry: CultivationPreparedEntry = prepared[index];
        const draft: CultivationDraft = entry.draft;
        let entryId: number = 0;
        let input: string = '';
        const replacedIds: number[] = [];
        if (draft.entryId > 0 || !createNew) {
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
        for (const replacedId of replacedIds) {
          const materials: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items').equalTo('entry_id', replacedId);
          const target: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_entries').equalTo('id', replacedId);
          if (store.deleteSync(materials) < 0 || store.deleteSync(target) !== 1) { throw new Error('旧目标替换失败，已撤销本次保存'); }
        }
        const finished: Map<number, number> = new Map<number, number>();
        if (entryId > 0) {
          const itemPred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
          itemPred.equalTo('entry_id', entryId);
          const rows: relationalStore.ResultSet = store.querySync(itemPred);
          let itemCount: number = 0;
          try {
            while (rows.goToNextRow()) {
              itemCount++;
              if (rows.getLong(rows.getColumnIndex('finished')) === 1) {
                finished.set(rows.getLong(rows.getColumnIndex('item_id')), rows.getLong(rows.getColumnIndex('count')));
              }
            }
          } finally { rows.close(); }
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
  static async toggleItem(entry: CultivateEntry, item: CultivateEntryItem): Promise<void> {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const rows: relationalStore.ResultSet = store.querySync(CultivationRepo.entryIdentity(entry.id, entry), ['id']);
      try {
        if (!rows.goToFirstRow()) { throw new Error('培养目标已变更'); }
      } finally { rows.close(); }
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_items');
      pred.equalTo('id', item.id).equalTo('entry_id', entry.id).equalTo('item_id', item.itemId)
        .equalTo('count', item.count).equalTo('finished', item.finished ? 1 : 0);
      if (store.updateSync({ 'finished': item.finished ? 0 : 1 }, pred) !== 1) { throw new Error('材料已变更'); }
      store.commit();
    } catch (_) {
      store.rollBack();
      throw new Error('材料条目已变更或写入失败，请刷新计划');
    }
  }
}
