import { relationalStore } from '@kit.ArkData';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { BackpackArchive, BackpackArchiveSnapshot, BackpackChange, BackpackItem, BackpackImport } from '../../model/BackpackData';
import { UIIFCodec as UIIFService } from '../../model/UIIFCodec';
import { InventoryMaterialReference } from '../../model/InventoryMaterialReference';
import { CultivateProject } from './CultivationRepo';

/** Imports validate full snapshots. Edits keep other instances untouched in a synchronous transaction. */
export class BackpackRepo {
  private static id(id: number): void {
    if (!Number.isSafeInteger(id) || id < 1) { throw new Error('请选择背包档案'); }
  }

  private static archivePredicate(id: number): relationalStore.RdbPredicates {
    BackpackRepo.id(id);
    return new relationalStore.RdbPredicates('backpack_archives').equalTo('id', id);
  }

  private static itemPredicate(id: number): relationalStore.RdbPredicates {
    BackpackRepo.id(id);
    return new relationalStore.RdbPredicates('backpack_items').equalTo('archive_id', id);
  }

  /** The composite key sorts GUIDs lexically. Use the insertion order for edits and UIIF round trips. */
  private static snapshotOrder(id: number): relationalStore.RdbPredicates {
    return BackpackRepo.itemPredicate(id).orderByAsc('rowid');
  }

  private static readArchives(rs: relationalStore.ResultSet): BackpackArchive[] {
    const archives: BackpackArchive[] = [];
    try {
      while (rs.goToNextRow()) {
        const archive: BackpackArchive = new BackpackArchive();
        archive.id = rs.getLong(rs.getColumnIndex('id'));
        archive.name = rs.getString(rs.getColumnIndex('name'));
        archive.uid = rs.getString(rs.getColumnIndex('uid'));
        archive.isSelected = rs.getLong(rs.getColumnIndex('is_selected')) === 1;
        archive.createdAt = rs.getLong(rs.getColumnIndex('created_at'));
        archive.updatedAt = rs.getLong(rs.getColumnIndex('updated_at'));
        archive.source = rs.getString(rs.getColumnIndex('source'));
        archive.documentJson = rs.getString(rs.getColumnIndex('document_json'));
        archives.push(archive);
      }
    } finally { rs.close(); }
    return archives;
  }

  private static archiveSync(id: number, expected?: BackpackArchive): BackpackArchive {
    const rows: BackpackArchive[] = BackpackRepo.readArchives(
      RelationalStoreHelper.getStore().querySync(BackpackRepo.archivePredicate(id)));
    if (rows.length !== 1) { throw new Error('背包档案已被删除，请重新选择'); }
    if (expected !== undefined && (expected.id !== id || expected.uid !== rows[0].uid ||
      expected.name !== rows[0].name || expected.createdAt !== rows[0].createdAt || expected.updatedAt !== rows[0].updatedAt)) {
      throw new Error('背包档案已变更，请重新确认');
    }
    return rows[0];
  }

  static async getArchives(): Promise<BackpackArchive[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('backpack_archives');
    pred.orderByAsc('id');
    return BackpackRepo.readArchives(await RelationalStoreHelper.query(pred));
  }

  static async getArchive(id: number): Promise<BackpackArchive> { return BackpackRepo.archiveSync(id); }

  static async createArchive(name: string, uid: string): Promise<number> {
    UIIFService.validateUid(uid);
    if (name.trim().length === 0 || name.trim().length > 80) { throw new Error('档案名称需为 1–80 个字符'); }
    const created: BackpackArchive = new BackpackArchive();
    const values: relationalStore.ValuesBucket = {
      'name': name.trim(), 'uid': uid, 'is_selected': 1, 'created_at': Date.now(),
      'updated_at': Date.now(), 'source': '手动档案', 'document_json': created.documentJson,
    };
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const clear: relationalStore.ValuesBucket = { 'is_selected': 0 };
      store.updateSync(clear, new relationalStore.RdbPredicates('backpack_archives'));
      const id: number = store.insertSync('backpack_archives', values);
      if (id < 1) { throw new Error('创建档案失败'); }
      store.commit();
      return id;
    } catch (e) { store.rollBack(); throw new Error((e as Error).message); }
  }

  static async selectArchive(id: number): Promise<void> {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      BackpackRepo.archiveSync(id);
      const clear: relationalStore.ValuesBucket = { 'is_selected': 0 };
      const chosen: relationalStore.ValuesBucket = { 'is_selected': 1 };
      store.updateSync(clear, new relationalStore.RdbPredicates('backpack_archives'));
      if (store.updateSync(chosen, BackpackRepo.archivePredicate(id)) !== 1) { throw new Error('选择档案失败'); }
      store.commit();
    } catch (e) { store.rollBack(); throw new Error((e as Error).message); }
  }

  static async deleteArchive(id: number, expected?: BackpackArchive): Promise<void> {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const archive: BackpackArchive = BackpackRepo.archiveSync(id, expected);
      if (store.deleteSync(BackpackRepo.itemPredicate(id)) < 0) { throw new Error('删除物品失败'); }
      if (store.deleteSync(BackpackRepo.archivePredicate(id)) !== 1) { throw new Error('删除背包档案失败'); }
      if (archive.isSelected) {
        const remaining: BackpackArchive[] = BackpackRepo.readArchives(store.querySync(
          new relationalStore.RdbPredicates('backpack_archives').orderByAsc('id')));
        if (remaining.length > 0 && store.updateSync({ 'is_selected': 1 }, BackpackRepo.archivePredicate(remaining[0].id)) !== 1) {
          throw new Error('切换背包档案失败'); }
      }
      store.commit();
    } catch (e) { store.rollBack(); throw new Error((e as Error).message); }
  }

  private static readItems(rs: relationalStore.ResultSet): BackpackItem[] {
    const items: BackpackItem[] = [];
    try {
      while (rs.goToNextRow()) {
        const item: BackpackItem = UIIFService.parseItem(rs.getString(rs.getColumnIndex('raw_json')), items.length);
        item.archiveId = rs.getLong(rs.getColumnIndex('archive_id'));
        item.instanceId = rs.getString(rs.getColumnIndex('instance_id'));
        item.category = rs.getLong(rs.getColumnIndex('category'));
        if (item.itemId !== rs.getLong(rs.getColumnIndex('item_id')) ||
          item.kind !== rs.getString(rs.getColumnIndex('kind')) || !UIIFService.validCategory(item.kind, item.category)) {
          throw new Error('背包记录与原始数据不一致');
        }
        items.push(item);
      }
    } finally { rs.close(); }
    return items;
  }

  static async getItems(id: number): Promise<BackpackItem[]> {
    BackpackRepo.archiveSync(id);
    return BackpackRepo.readItems(await RelationalStoreHelper.query(BackpackRepo.snapshotOrder(id)));
  }

  /** Capture document metadata and items without yielding between the reads. */
  static readSnapshot(id: number): BackpackArchiveSnapshot {
    const snapshot: BackpackArchiveSnapshot = new BackpackArchiveSnapshot();
    snapshot.archive = BackpackRepo.archiveSync(id);
    snapshot.items = BackpackRepo.readItems(RelationalStoreHelper.getStore().querySync(BackpackRepo.snapshotOrder(id)));
    return snapshot;
  }

  private static writeSnapshot(archive: BackpackArchive, documentJson: string, items: BackpackItem[], source: string): void {
    const id: number = archive.id;
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    const rows: relationalStore.ValuesBucket[] = items.map((item: BackpackItem): relationalStore.ValuesBucket => {
      const row: relationalStore.ValuesBucket = {
        'archive_id': id, 'instance_id': item.instanceId, 'item_id': item.itemId,
        'kind': item.kind, 'category': item.category, 'raw_json': item.rawJson,
      };
      return row;
    });
    store.deleteSync(BackpackRepo.itemPredicate(id));
    for (let i: number = 0; i < rows.length; i += 500) {
      const chunk: relationalStore.ValuesBucket[] = rows.slice(i, i + 500);
      if (store.batchInsertSync('backpack_items', chunk) !== chunk.length) { throw new Error('背包写入不完整'); }
    }
    BackpackRepo.advance(archive, source, documentJson);
  }

  static async replaceSnapshot(id: number, prepared: BackpackImport): Promise<void> {
    const archive: BackpackArchive = BackpackRepo.archiveSync(id);
    if (prepared.targetArchiveId !== 0 && (prepared.targetArchiveId !== id || prepared.targetUid !== archive.uid ||
      (prepared.targetCreatedAt > 0 && prepared.targetCreatedAt !== archive.createdAt) ||
      prepared.targetUpdatedAt !== archive.updatedAt)) {
      throw new Error('目标档案已更改，请重新选择文件并确认导入');
    }
    UIIFService.validateSnapshot(archive.uid, prepared.documentJson, prepared.items);
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      BackpackRepo.writeSnapshot(archive, prepared.documentJson, prepared.items, prepared.source);
      store.commit();
    } catch (e) { store.rollBack(); throw new Error((e as Error).message); }
  }

  private static advance(archive: BackpackArchive, source: string, documentJson?: string): void {
    const updatedAt: number = Math.max(Date.now(), archive.updatedAt + 1);
    if (!Number.isSafeInteger(updatedAt)) { throw new Error('背包档案版本无效'); }
    const values: relationalStore.ValuesBucket = { 'updated_at': updatedAt, 'source': source.substring(0, 200) };
    if (documentJson !== undefined) { values['document_json'] = documentJson; }
    const pred: relationalStore.RdbPredicates = BackpackRepo.archivePredicate(archive.id)
      .and().equalTo('updated_at', archive.updatedAt).and().equalTo('created_at', archive.createdAt);
    if (RelationalStoreHelper.getStore().updateSync(values, pred) !== 1) { throw new Error('背包档案已改变'); }
    archive.updatedAt = updatedAt;
    archive.source = source.substring(0, 200);
    if (documentJson !== undefined) { archive.documentJson = documentJson; }
  }

  private static single(id: number, instanceId: string): relationalStore.RdbPredicates {
    return BackpackRepo.itemPredicate(id).and().equalTo('instance_id', instanceId);
  }

  /** The validated one-item document already includes its header and brackets. Every sibling adds one comma. */
  private static checkCapacity(store: relationalStore.RdbStore, archive: BackpackArchive, item: BackpackItem): void {
    const single: string = UIIFService.validateSnapshot(archive.uid, archive.documentJson, [item]);
    const rs: relationalStore.ResultSet = store.querySqlSync(
      'SELECT COUNT(*), COALESCE(SUM(LENGTH(CAST(raw_json AS BLOB))), 0), ' +
      'COALESCE(SUM(CASE WHEN kind=? AND item_id=? THEN 1 ELSE 0 END), 0) ' +
      'FROM backpack_items WHERE archive_id=? AND instance_id<>?', [item.kind, item.itemId, archive.id, item.instanceId]);
    try {
      if (!rs.goToFirstRow()) { throw new Error('无法检查背包容量'); }
      const siblings: number = rs.getLong(0);
      if (siblings >= UIIFService.MAX_ITEMS) { throw new Error('背包条目超过 50000 项'); }
      if (rs.getLong(1) + siblings + UIIFService.byteLength(single) > UIIFService.MAX_FILE_BYTES) {
        throw new Error('背包内容超过 16 MiB');
      }
      if ((item.kind === 'material' || item.kind === 'furniture') && rs.getLong(2) > 0) {
        throw new Error('重复堆叠物品，请直接修改数量');
      }
    } finally { rs.close(); }
  }

  private static nextManualId(store: relationalStore.RdbStore, id: number): string {
    const used: Set<string> = new Set<string>();
    const rs: relationalStore.ResultSet = store.querySqlSync(
      "SELECT instance_id FROM backpack_items WHERE archive_id=? AND instance_id LIKE 'manual:%'", [id]);
    try { while (rs.goToNextRow()) { used.add(rs.getString(0)); } } finally { rs.close(); }
    let serial: number = 1;
    while (used.has(`manual:${serial}`)) { serial++; }
    return `manual:${serial}`;
  }

  static async addManual(id: number, item: BackpackItem, expected?: BackpackArchive): Promise<BackpackChange> {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const archive: BackpackArchive = BackpackRepo.archiveSync(id, expected);
      item.instanceId = BackpackRepo.nextManualId(store, id);
      item.archiveId = id;
      BackpackRepo.checkCapacity(store, archive, item);
      const values: relationalStore.ValuesBucket = {
        'archive_id': id, 'instance_id': item.instanceId, 'item_id': item.itemId,
        'kind': item.kind, 'category': item.category, 'raw_json': item.rawJson,
      };
      if (store.insertSync('backpack_items', values) < 1) { throw new Error('背包写入不完整'); }
      BackpackRepo.advance(archive, '手动编辑');
      store.commit();
      return new BackpackChange(archive, item);
    } catch (e) { store.rollBack(); throw new Error((e as Error).message); }
  }

  /** Validate only the row being edited. The composite key and immutable item ID prevent cross-instance writes. */
  private static editItem(action: string, id: number, instanceId: string, expectedRawJson?: string,
    expected?: BackpackArchive, count?: string, category?: number): BackpackChange {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      const pred: relationalStore.RdbPredicates = BackpackRepo.single(id, instanceId);
      const items: BackpackItem[] = BackpackRepo.readItems(store.querySync(pred));
      if (items.length !== 1 || (expectedRawJson !== undefined && items[0].rawJson !== expectedRawJson)) {
        throw new Error('此物品已被删除或替换，请重新选择');
      }
      const archive: BackpackArchive = BackpackRepo.archiveSync(id, expected);
      const item: BackpackItem = items[0];
      let changed: BackpackItem | undefined = undefined;
      let rows: number = 0;
      if (action === 'categorize' && category !== undefined) {
        if (!UIIFService.validCategory(item.kind, category)) { throw new Error('物品分类无效'); }
        item.category = category;
        UIIFService.validateSnapshot(archive.uid, archive.documentJson, [item]);
        rows = store.updateSync({ 'category': category }, pred);
        changed = item;
      } else if (action === 'count' && count !== undefined) {
        changed = UIIFService.changeCount(item, count);
        BackpackRepo.checkCapacity(store, archive, changed);
        rows = store.updateSync({ 'raw_json': changed.rawJson }, pred);
      } else if (action === 'remove') {
        UIIFService.validateSnapshot(archive.uid, archive.documentJson, [item]);
        rows = store.deleteSync(pred);
      } else { throw new Error('不支持的编辑操作'); }
      if (rows !== 1) { throw new Error('背包物品已改变'); }
      BackpackRepo.advance(archive, category === undefined ? '手动编辑' : archive.source);
      store.commit();
      return new BackpackChange(archive, changed);
    } catch (e) { store.rollBack(); throw new Error((e as Error).message); }
  }

  static async categorize(id: number, instanceId: string, category: number, expectedRawJson?: string,
    expected?: BackpackArchive): Promise<BackpackChange> {
    if (!Number.isInteger(category)) { throw new Error('物品分类无效'); }
    return BackpackRepo.editItem('categorize', id, instanceId, expectedRawJson, expected, undefined, category);
  }

  static async updateCount(id: number, instanceId: string, count: string, expectedRawJson?: string,
    expected?: BackpackArchive): Promise<BackpackChange> {
    if (typeof count !== 'string') { throw new Error('物品数量无效'); }
    return BackpackRepo.editItem('count', id, instanceId, expectedRawJson, expected, count);
  }

  static async removeItem(id: number, instanceId: string, expectedRawJson?: string,
    expected?: BackpackArchive): Promise<BackpackChange> {
    return BackpackRepo.editItem('remove', id, instanceId, expectedRawJson, expected);
  }

  /** Read the chosen archive and project within one transaction; no login/account inference. */
  static async syncMaterials(id: number, projectId: number, replace: boolean,
    expectedArchive?: BackpackArchive, expectedProject?: CultivateProject): Promise<number> {
    BackpackRepo.id(projectId);
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      BackpackRepo.archiveSync(id, expectedArchive);
      const target: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_projects');
      target.equalTo('id', projectId);
      if (expectedProject !== undefined) {
        if (expectedProject.id !== projectId) { throw new Error('养成项目已切换'); }
        target.equalTo('created_at', expectedProject.createdAt).equalTo('name', expectedProject.name)
          .equalTo('server_timezone_offset', expectedProject.serverTimeZoneOffset);
      }
      const project: relationalStore.ResultSet = store.querySync(target);
      try { if (!project.goToFirstRow()) { throw new Error('养成项目已变更或删除，请重新选择'); } }
      finally { project.close(); }
      const items: BackpackItem[] = BackpackRepo.readItems(store.querySync(BackpackRepo.snapshotOrder(id)));
      const inventory: Map<number, number> = new Map<number, number>();
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_inventory').equalTo('project_id', projectId);
      if (!replace) {
        const current: relationalStore.ResultSet = store.querySync(pred);
        try {
          while (current.goToNextRow()) {
            inventory.set(current.getLong(current.getColumnIndex('item_id')), current.getLong(current.getColumnIndex('count')));
          }
        } finally { current.close(); }
      }
      const incoming: Map<number, number> = new Map<number, number>();
      for (const item of items) {
        if (item.kind !== 'material' || !InventoryMaterialReference.includes(item.itemId) || (replace && item.count === 0)) { continue; }
        const count: number = (incoming.get(item.itemId) ?? 0) + item.count;
        if (!Number.isSafeInteger(count) || count > 4294967295) { throw new Error('材料库存数量超出范围'); }
        incoming.set(item.itemId, count);
      }
      incoming.forEach((count: number, itemId: number): void => { inventory.set(itemId, count); });
      const rows: relationalStore.ValuesBucket[] = [];
      inventory.forEach((value: number, itemId: number) => {
        const row: relationalStore.ValuesBucket = { 'project_id': projectId, 'item_id': itemId, 'count': value };
        rows.push(row);
      });
      store.deleteSync(pred);
      for (let i: number = 0; i < rows.length; i += 500) {
        const chunk: relationalStore.ValuesBucket[] = rows.slice(i, i + 500);
        if (store.batchInsertSync('cultivate_inventory', chunk) !== chunk.length) { throw new Error('材料快照写入不完整'); }
      }
      store.commit();
      return incoming.size;
    } catch (e) { store.rollBack(); throw new Error((e as Error).message); }
  }
}
