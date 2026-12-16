/** 非注入材料库存：手动数量、明确文件导入、官方养成计算器差额。 */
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
  static clear(projectId: number, expected?: InventorySnapshot): Promise<void> { return InventoryRepo.clear(projectId, expected); }

  /** A merge verifies only the edited key. Read the other counts too, including concurrent backpack edits. */
  static async saveCount(expected: InventorySnapshot, itemId: number, count: number): Promise<InventorySnapshot | undefined> {
    await InventoryRepo.setCount(expected.id, itemId, count, expected);
    try {
      const counts: Map<number, number> = await InventoryRepo.getInventory(expected.id, expected.restoreVersion);
      return new InventorySnapshot(expected.id, expected.name, expected.createdAt, expected.offset, counts, expected.restoreVersion);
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
    return incoming.size;
  }

  /** 默认仅更新文件中出现的材料，未提供的数量仍保持未知或既有值。 */
  static async importInventory(projectId: number, text: string, replace: boolean = false, expected?: InventorySnapshot): Promise<number> {
    const incoming: Map<number, number> = InventoryService.parseInventory(text);
    if (replace) { await InventoryRepo.replaceInventory(projectId, incoming, expected); }
    else { await InventoryRepo.mergeInventory(projectId, incoming, expected); }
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
    await InventoryRepo.mergeInventory(projectId, incoming, expected);
    return incoming.size;
  }
}
