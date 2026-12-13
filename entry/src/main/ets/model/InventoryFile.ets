import { BackpackJson, UIIFCodec } from './UIIFCodec';
import { BackpackItem } from './BackpackData';

/** Plain fields cross TaskPool. Equipment, opaque extensions and the original document stay out of the preview. */
export class InventoryFile {
  uid: string = '';
  uiif: boolean = false;
  skipped: number = 0;
  pairs: number[] = [];
}

export class InventoryFileCodec {
  private static integer(raw: string | undefined, min: number): number {
    if (raw === undefined || !/^\d+$/.test(raw)) { throw new Error('材料编号和数量必须为整数'); }
    const value: number = Number(raw);
    if (!Number.isSafeInteger(value) || value < min || value > 4294967295) {
      throw new Error('材料编号或数量超出范围');
    }
    return value;
  }

  static read(text: string, check?: () => void): InventoryFile {
    if (!text || text.length > UIIFCodec.MAX_FILE_BYTES || UIIFCodec.byteLength(text) > UIIFCodec.MAX_FILE_BYTES) {
      throw new Error('库存文件为空或超过 16 MiB');
    }
    try { JSON.parse(text); } catch (_) { throw new Error('库存 JSON 语法无效'); }
    check?.();
    const root: Map<string, string> = BackpackJson.fields(text);
    const file: InventoryFile = new InventoryFile();
    file.uiif = root.has('info') || root.has('list');
    if (root.has('materials') === file.uiif) { throw new Error('请提供单一的 UIIF v1.0 或 materials 文件'); }
    const key: string = file.uiif ? 'list' : 'materials';
    const list: string | undefined = root.get(key);
    if (list === undefined) { throw new Error('缺少材料清单'); }
    root.set(key, '[]');
    const header: string = BackpackJson.object(root);
    if (file.uiif) { file.uid = UIIFCodec.parse(header).uid; }
    else { BackpackJson.validate(header, 1); }
    const entries: string[] = BackpackJson.elements(list, UIIFCodec.MAX_ITEMS);
    const ids: Set<number> = new Set<number>();
    const guids: Set<string> = new Set<string>();
    for (let i: number = 0; i < entries.length; i++) {
      if (i % 256 === 0) { check?.(); }
      const raw: string = entries[i];
      BackpackJson.validate(raw, 1);
      const fields: Map<string, string> = BackpackJson.fields(raw);
      let itemId: number;
      let count: number;
      if (file.uiif) {
        const branches: string[] = ['material', 'equip', 'furniture'].filter((branch: string): boolean =>
          fields.has(branch) && fields.get(branch) !== 'null');
        if (branches.length !== 1) { throw new Error(`第 ${i + 1} 项物品类型不明确`); }
        if (branches[0] !== 'material') {
          // Partial equipment and furniture fields are irrelevant to a materials-only import.
          UIIFCodec.itemId(fields.get('itemId'));
          BackpackJson.fields(fields.get(branches[0])!);
          file.skipped++;
          continue;
        }
        const item: BackpackItem = UIIFCodec.parseItem(raw, i);
        if (item.guid) {
          if (guids.has(item.guid)) { throw new Error('材料实例编号重复'); }
          guids.add(item.guid);
        }
        itemId = item.itemId;
        count = item.count;
      } else {
        if (fields.has('material') || fields.has('equip') || fields.has('furniture')) {
          throw new Error('materials 条目不能混用 UIIF 格式');
        }
        itemId = InventoryFileCodec.integer(fields.get('itemId'), 1);
        count = InventoryFileCodec.integer(fields.get('count'), 0);
      }
      if (ids.has(itemId)) { throw new Error(`材料 ID 重复：${itemId}`); }
      ids.add(itemId);
      file.pairs.push(itemId, count);
    }
    check?.();
    if (file.pairs.length === 0) { throw new Error('文件中没有可导入的材料'); }
    return file;
  }

  static counts(file: InventoryFile): Map<number, number> {
    if (file === undefined || file === null || typeof file.uid !== 'string' || typeof file.uiif !== 'boolean' ||
      !Number.isSafeInteger(file.skipped) || file.skipped < 0 || !Array.isArray(file.pairs) ||
      file.pairs.length < 2 || file.pairs.length % 2 !== 0 || file.pairs.length / 2 + file.skipped > UIIFCodec.MAX_ITEMS ||
      (!file.uiif && (file.uid.length > 0 || file.skipped > 0))) { throw new Error('库存解析结果不完整'); }
    if (file.uid.length > 0) { UIIFCodec.validateUid(file.uid); }
    const counts: Map<number, number> = new Map<number, number>();
    for (let i: number = 0; i < file.pairs.length; i += 2) {
      const id: number = file.pairs[i];
      const value: number = file.pairs[i + 1];
      if (!Number.isSafeInteger(id) || id < 1 || id > 4294967295 || counts.has(id) ||
        !Number.isSafeInteger(value) || value < 0 || value > 4294967295) { throw new Error('库存解析结果无效'); }
      counts.set(id, value);
    }
    return counts;
  }
}
