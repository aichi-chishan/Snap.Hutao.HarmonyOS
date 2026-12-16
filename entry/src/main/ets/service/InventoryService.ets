/** 非注入材料库存：手动数量、明确文件导入、官方养成计算器差额。 */
import { Logger } from '../common/Logger';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { InventoryRepo, InventorySnapshot } from '../data/repo/InventoryRepo';
import { InventoryFile, InventoryFileCodec } from '../model/InventoryFile';
import { CalBatchResult } from '../model/Calculate';

export class InventoryReview {
  project: string = '';
  origin: string = '';
  added: number = 0;
  changed: number = 0;
  unchanged: number = 0;
  kept: number = 0;
  zero: number = 0;
  skipped: number = 0;
}

export class InventoryService {
  private static epoch: number = -1;
  private static readonly revisions: Map<number, number> = new Map<number, number>();

  /** The shared signal only wakes observers. Each project tracks exactly which writes its own read covered. */
  static stockVersion(projectId: number): number {
    const epoch: number = DatabaseRestoreState.version();
    if (epoch < 0) { return -1; }
    if (InventoryService.epoch !== epoch) {
      InventoryService.revisions.clear();
      InventoryService.epoch = epoch;
    }
    return InventoryService.revisions.get(projectId) ?? 0;
  }

  static committed(projectId: number, restoreVersion: number): void {
    if (!DatabaseRestoreState.current(restoreVersion)) { return; }
    InventoryService.revisions.set(projectId, InventoryService.stockVersion(projectId) + 1);
    try {
      const signal: number = AppStorage.get<number>('inventoryDataVersion') ?? 0;
      AppStorage.setOrCreate<number>('inventoryDataVersion', signal + 1);
    } catch (_) {
      // An observer error after commit must never cause callers to repeat the write.
      Logger.warn('InventoryService', 'inventory refresh notification failed');
    }
  }

  static async readStock(expected: InventorySnapshot): Promise<InventorySnapshot> {
    const version: number = InventoryService.stockVersion(expected.id);
    const counts: Map<number, number> = await InventoryRepo.getInventory(expected.id, expected.restoreVersion);
    return new InventorySnapshot(expected.id, expected.name, expected.createdAt, expected.offset,
      counts, expected.restoreVersion, version);
  }

  static async clear(projectId: number, expected?: InventorySnapshot): Promise<void> {
    const epoch: number = InventoryRepo.requireCurrent(expected?.restoreVersion);
    await InventoryRepo.clear(projectId, expected);
    InventoryService.committed(projectId, epoch);
  }

  /** A merge verifies only the edited key. Read the other counts too, including concurrent backpack edits. */
  static async saveCount(expected: InventorySnapshot, itemId: number, count: number): Promise<InventorySnapshot | undefined> {
    await InventoryRepo.setCount(expected.id, itemId, count, expected);
    InventoryService.committed(expected.id, expected.restoreVersion);
    try {
      const first: InventorySnapshot = await InventoryService.readStock(expected);
      if (first.stockVersion === InventoryService.stockVersion(expected.id)) { return first; }
      // A second commit can land after the cursor was read but before this continuation runs.
      return await InventoryService.readStock(expected);
    } catch (_) {
      // The transaction already committed. A failed read needs the normal refresh path, never a replay.
      return undefined;
    }
  }

  static parseInventory(text: string): Map<number, number> {
    return InventoryFileCodec.counts(InventoryFileCodec.read(text));
  }

  static compare(incoming: Map<number, number>, expected: InventorySnapshot): InventoryReview {
    const summary: InventoryReview = new InventoryReview();
    summary.project = expected.name;
    incoming.forEach((count: number, id: number): void => {
      const previous: number | undefined = expected.counts.get(id);
      if (previous === undefined) { summary.added++; }
      else if (previous === count) { summary.unchanged++; }
      else { summary.changed++; }
      if (count === 0) { summary.zero++; }
    });
    summary.kept = expected.counts.size - summary.unchanged - summary.changed;
    return summary;
  }

  static async mergeReviewed(file: InventoryFile, expected: InventorySnapshot,
    confirm: (summary: InventoryReview) => Promise<boolean>, current: () => boolean): Promise<number> {
    if (!current()) { return 0; }
    InventoryRepo.requireCurrent(expected.restoreVersion);
    const incoming: Map<number, number> = InventoryFileCodec.counts(file);
    const summary: InventoryReview = InventoryService.compare(incoming, expected);
    summary.origin = (file.uiif ? 'UIIF v1.0' : 'JSON') + (file.uid ? ` · UID ${file.uid}` : '');
    summary.skipped = file.skipped;
    if (!await confirm(summary) || !current()) { return 0; }
    await InventoryRepo.mergeInventory(expected.id, incoming, expected);
    if (incoming.size > 0) { InventoryService.committed(expected.id, expected.restoreVersion); }
    return incoming.size;
  }

  /** 默认仅更新文件中出现的材料，未提供的数量仍保持未知或既有值。 */
  static async importInventory(projectId: number, text: string, replace: boolean = false, expected?: InventorySnapshot): Promise<number> {
    const incoming: Map<number, number> = InventoryService.parseInventory(text);
    const epoch: number = InventoryRepo.requireCurrent(expected?.restoreVersion);
    if (replace) { await InventoryRepo.replaceInventory(projectId, incoming, expected); }
    else { await InventoryRepo.mergeInventory(projectId, incoming, expected); }
    if (replace || incoming.size > 0) { InventoryService.committed(projectId, epoch); }
    return incoming.size;
  }

  /** 数据缺失拒绝同步，绝不把缺失的 lack_num 当成 0；只更新响应中的材料。 */
  static async syncFromCalculator(projectId: number, result: CalBatchResult, expected?: InventorySnapshot): Promise<number> {
    if (!result.hasUserInfo || result.overallConsume.length === 0) {
      throw new Error('计算器未返回账号库存，现有库存未改变');
    }
    const incoming: Map<number, number> = new Map<number, number>();
    for (const item of result.overallConsume) {
      if (!item.hasInventoryData || !Number.isSafeInteger(item.num) || !Number.isSafeInteger(item.lackNum)) {
        throw new Error('计算器库存数据不完整，现有库存未改变');
      }
      // lack_num 可为负（库存超过需求），不可截断后再计算。
      const count: number = item.num - item.lackNum;
      InventoryRepo.validateCount(item.id, count);
      if (incoming.has(item.id)) {
        throw new Error(`计算器返回重复材料：${item.id}`);
      }
      incoming.set(item.id, count);
    }
    const epoch: number = InventoryRepo.requireCurrent(expected?.restoreVersion);
    await InventoryRepo.mergeInventory(projectId, incoming, expected);
    InventoryService.committed(projectId, epoch);
    return incoming.size;
  }
}
