/** 项目级材料库存。未知库存不落库；显式 0 表示已确认没有该材料。 */
import { relationalStore } from '@kit.ArkData';
import { DatabaseRestoreState } from '../db/DatabaseRestoreState';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';

/** Project and quantities presented to the user. An absent entry is distinct from an explicit zero. */
export class InventorySnapshot {
  readonly id: number;
  readonly name: string;
  readonly createdAt: number;
  readonly offset: number;
  readonly counts: Map<number, number>;
  readonly restoreVersion: number;
  /** Last stock commit observed before this quantity query started. Process-local, never serialized. */
  readonly stockVersion: number;

  constructor(id: number, name: string, createdAt: number, offset: number, counts: Map<number, number>,
    restoreVersion: number = DatabaseRestoreState.version(), stockVersion: number = 0) {
    this.id = id;
    this.name = name;
    this.createdAt = createdAt;
    this.offset = offset;
    this.counts = counts;
    this.restoreVersion = restoreVersion;
    this.stockVersion = stockVersion;
  }
}

export class InventoryRepo {
  static requireCurrent(expected?: number): number {
    const version: number = DatabaseRestoreState.version();
    if (version < 0) { throw new Error('正在还原备份，请稍后重试'); }
    if (expected !== undefined && expected !== version) { throw new Error('备份已还原，请刷新库存后重新确认'); }
    return version;
  }

  static validateProject(projectId: number): void {
    if (!Number.isSafeInteger(projectId) || projectId <= 0) {
      throw new Error('请选择有效的养成项目');
    }
  }

  static validateCount(itemId: number, count: number): void {
    if (!Number.isSafeInteger(itemId) || itemId <= 0 || itemId > 4294967295
      || !Number.isSafeInteger(count) || count < 0 || count > 4294967295) {
      throw new Error('材料 ID 必须为正整数，库存必须为 0 到 4294967295 的整数');
    }
  }

  static async getInventory(projectId: number, restoreVersion?: number): Promise<Map<number, number>> {
    const version: number = InventoryRepo.requireCurrent(restoreVersion);
    InventoryRepo.validateProject(projectId);
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_inventory');
    pred.equalTo('project_id', projectId);
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const inventory: Map<number, number> = new Map<number, number>();
    try {
      InventoryRepo.requireCurrent(version);
      const itemColumn: number = rs.getColumnIndex('item_id');
      const countColumn: number = rs.getColumnIndex('count');
      while (rs.goToNextRow()) { inventory.set(rs.getLong(itemColumn), rs.getLong(countColumn)); }
    } finally {
      rs.close();
    }
    return inventory;
  }

  static async setCount(projectId: number, itemId: number, count: number, expected?: InventorySnapshot): Promise<void> {
    const inventory: Map<number, number> = new Map<number, number>();
    inventory.set(itemId, count);
    await InventoryRepo.mergeInventory(projectId, inventory, expected);
  }

  static async mergeInventory(projectId: number, inventory: Map<number, number>, expected?: InventorySnapshot): Promise<void> {
    InventoryRepo.write(projectId, inventory, false, expected);
  }

  static async replaceInventory(projectId: number, inventory: Map<number, number>, expected?: InventorySnapshot): Promise<void> {
    InventoryRepo.write(projectId, inventory, true, expected);
  }

  static async clear(projectId: number, expected?: InventorySnapshot): Promise<void> {
    await InventoryRepo.replaceInventory(projectId, new Map<number, number>(), expected);
  }

  private static requireProject(store: relationalStore.RdbStore, projectId: number, expected?: InventorySnapshot): void {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_projects').equalTo('id', projectId);
    if (expected !== undefined) {
      if (expected.id !== projectId) { throw new Error('养成项目已变更，请重新选择项目'); }
      pred.and().equalTo('name', expected.name).and().equalTo('created_at', expected.createdAt)
        .and().equalTo('server_timezone_offset', expected.offset);
    }
    const rows: relationalStore.ResultSet = store.querySync(pred, ['id']);
    try {
      if (!rows.goToFirstRow()) { throw new Error('养成项目已删除或变更，请重新选择项目'); }
    } finally { rows.close(); }
  }

  /** Merges compare only touched keys, while a clear or replacement must still match the whole inventory. */
  private static checkCounts(store: relationalStore.RdbStore, expected: InventorySnapshot,
    incoming: Map<number, number>, replace: boolean): void {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_inventory')
      .equalTo('project_id', expected.id);
    let expectedRows: number = expected.counts.size;
    if (!replace) {
      expectedRows = 0;
      for (const key of incoming.keys()) {
        if (expected.counts.has(key)) { expectedRows++; }
        if (incoming.size === 1) { pred.and().equalTo('item_id', key); }
      }
    }
    const rs: relationalStore.ResultSet = store.querySync(pred, ['item_id', 'count']);
    try {
      const itemColumn: number = rs.getColumnIndex('item_id');
      const countColumn: number = rs.getColumnIndex('count');
      let matched: number = 0;
      while (rs.goToNextRow()) {
        const id: number = rs.getLong(itemColumn);
        if (!replace && !incoming.has(id)) { continue; }
        if (expected.counts.get(id) !== rs.getLong(countColumn)) { throw new Error('库存已更改，请刷新后重新确认'); }
        matched++;
      }
      if (matched !== expectedRows) { throw new Error('库存已更改，请刷新后重新确认'); }
    } finally { rs.close(); }
  }

  private static write(projectId: number, inventory: Map<number, number>, replace: boolean,
    expected?: InventorySnapshot): void {
    InventoryRepo.requireCurrent(expected?.restoreVersion);
    InventoryRepo.validateProject(projectId);
    inventory.forEach((count: number, itemId: number) => InventoryRepo.validateCount(itemId, count));
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    store.beginTransaction();
    try {
      InventoryRepo.requireProject(store, projectId, expected);
      InventoryRepo.writeCountsInTransaction(store, projectId, inventory, replace, expected);
      store.commit();
    } catch (e) {
      store.rollBack();
      throw new Error(e instanceof Error ? e.message : '库存写入失败，已回滚');
    }
  }

  /** Caller holds the transaction and has verified the project identity and input bounds. */
  static writeCountsInTransaction(store: relationalStore.RdbStore, projectId: number,
    inventory: Map<number, number>, replace: boolean, expected?: InventorySnapshot): void {
    // Backpack sync also enters here directly under its own transaction.
    InventoryRepo.requireCurrent(expected?.restoreVersion);
    if (expected !== undefined) {
      if (expected.id !== projectId) { throw new Error('养成项目已更改，请重新确认'); }
      InventoryRepo.checkCounts(store, expected, inventory, replace);
    }
    if (replace) {
      const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('cultivate_inventory')
        .equalTo('project_id', projectId);
      const removed: number = store.deleteSync(pred);
      if (removed < 0 || (expected !== undefined && removed !== expected.counts.size)) {
        throw new Error('未能完整清空项目库存');
      }
      const remaining: relationalStore.ResultSet = store.querySync(pred, ['item_id']);
      try { if (remaining.goToFirstRow()) { throw new Error('未能完整清空项目库存'); } }
      finally { remaining.close(); }
    }
    // The composite primary key is (project_id, item_id). Each supplied key is intentionally replaced.
    let batch: relationalStore.ValuesBucket[] = [];
    for (const itemId of inventory.keys()) {
      const values: relationalStore.ValuesBucket = { 'project_id': projectId, 'item_id': itemId, 'count': inventory.get(itemId)! };
      batch.push(values);
      if (batch.length === 500) {
        InventoryRepo.insert(store, batch);
        batch = [];
      }
    }
    if (batch.length > 0) { InventoryRepo.insert(store, batch); }
  }

  private static insert(store: relationalStore.RdbStore, batch: relationalStore.ValuesBucket[]): void {
    if (store.batchInsertSync('cultivate_inventory', batch) !== batch.length) {
      throw new Error('库存写入不完整，操作已回滚');
    }
  }
}
