import { BackpackCategory, BackpackImport, BackpackItem, BackpackManualInput, BackpackStoredItem,
  UiifExport, UiifFile, UiifReview } from './BackpackData';

import { InterchangeJson as BackpackJson, InterchangeSource } from './InterchangeJson';
export { InterchangeJson as BackpackJson } from './InterchangeJson';

/** Shared by import staging and export. Only identities and counts survive each decoded row. */
class UiifRowChecks {
  readonly guids: Set<string> = new Set<string>();
  readonly stackables: Set<string> = new Set<string>();
  readonly counts: BackpackImport = new BackpackImport();
  bytes: number;

  constructor(header: string) { this.bytes = BackpackJson.byteLength(header); }
}

export class UIIFCodec {
  static readonly MAX_FILE_BYTES: number = 16 * 1024 * 1024;
  static readonly MAX_ITEMS: number = 50000;

  static byteLength(text: string): number { return BackpackJson.byteLength(text); }

  static validateUid(uid: string): void {
    if (!/^[1-9]\d{8,9}$/.test(uid)) { throw new Error('UID 必须为 9 或 10 位数字'); }
  }

  private static uint(raw: string | undefined, label: string, min: number = 0,
    max: number = 4294967295): number {
    if (raw === undefined) { throw new Error(`${label} 必须为整数`); }
    const digits: string = raw[0] === '"' ? JSON.parse(raw) as string : raw;
    if (typeof digits !== 'string' || !/^\d+$/.test(digits)) { throw new Error(`${label} 必须为整数`); }
    const value: number = Number(digits);
    if (!Number.isSafeInteger(value) || value < min || value > max) {
      throw new Error(`${label} 超出范围 ${min}–${max}`);
    }
    return value;
  }

  static itemId(raw: string | undefined): number {
    return UIIFCodec.uint(raw, 'itemId', 1);
  }

  private static optionalString(fields: Map<string, string>, key: string): string {
    const raw: string | undefined = fields.get(key);
    if (raw === undefined || raw === 'null') { return ''; }
    const value: Object = JSON.parse(raw) as Object;
    if (typeof value !== 'string') { throw new Error(`${key} 必须为字符串`); }
    return value as string;
  }

  /** Unknown GUID extensions are accepted only losslessly, never Number(ulong). */
  private static guid(raw: string | undefined): string {
    if (raw === undefined || raw === 'null') { return ''; }
    const value: string = raw[0] === '"' ? JSON.parse(raw) as string : raw;
    if (typeof value !== 'string' || !/^[1-9]\d{0,19}$/.test(value) ||
      (value.length === 20 && value > '18446744073709551615')) {
      throw new Error('扩展 guid 必须为非零 uint64 十进制数或字符串');
    }
    return value;
  }

  private static flag(fields: Map<string, string>, key: string): boolean | undefined {
    const raw: string | undefined = fields.get(key);
    if (raw === undefined || raw === 'null') { return undefined; }
    if (raw !== 'true' && raw !== 'false') { throw new Error(`${key} 必须为布尔值`); }
    return raw === 'true';
  }

  static parseItem(raw: string, index: number = 0): BackpackItem {
    const fields: Map<string, string> = BackpackJson.fields(raw);
    const item: BackpackItem = new BackpackItem();
    item.rawJson = raw;
    item.itemId = UIIFCodec.itemId(fields.get('itemId'));
    item.guid = UIIFCodec.guid(fields.get('guid'));
    item.instanceId = item.guid.length > 0 ? `guid:${item.guid}` : `local:${index + 1}`;
    item.isLocked = UIIFCodec.flag(fields, 'isLocked');
    item.isMarked = UIIFCodec.flag(fields, 'isMarked');
    let variants: number = 0;
    for (const kind of ['material', 'equip', 'furniture']) {
      if (fields.has(kind) && fields.get(kind) !== 'null') { variants++; item.kind = kind; }
    }
    if (variants !== 1) { throw new Error('每项必须且只能包含 material、equip、furniture 中的一种'); }
    const detail: Map<string, string> = BackpackJson.fields(fields.get(item.kind)!);
    if (item.kind === 'material' || item.kind === 'furniture') {
      item.count = UIIFCodec.uint(detail.get('count'), 'count');
      item.category = item.kind === 'furniture' ? BackpackCategory.Furniture : BackpackCategory.Unknown;
    } else {
      const weapon: string | undefined = detail.get('weapon');
      const reliquary: string | undefined = detail.get('reliquary');
      const hasWeapon: boolean = weapon !== undefined && weapon !== 'null';
      const hasReliquary: boolean = reliquary !== undefined && reliquary !== 'null';
      if (hasWeapon === hasReliquary) { throw new Error('equip 必须且只能包含 weapon、reliquary 中的一种'); }
      const equip: Map<string, string> = BackpackJson.fields(hasWeapon ? weapon! : reliquary!);
      item.level = UIIFCodec.uint(equip.get('level'), 'level', 1);
      if (hasWeapon) {
        item.kind = 'weapon';
        item.category = BackpackCategory.Weapon;
        item.promoteLevel = UIIFCodec.uint(equip.get('promoteLevel'), 'promoteLevel');
        const refinement: string | undefined = equip.get('refinementRank');
        if (refinement !== undefined && refinement !== 'null') {
          try { item.refinementRank = UIIFCodec.uint(refinement, '精炼索引', 0, 4); } catch (_) {}
        }
        const affixes: string | undefined = equip.get('affixMap');
        if (affixes !== undefined && affixes !== 'null') {
          BackpackJson.fields(affixes).forEach((value: string, key: string) => {
            const id: number = UIIFCodec.uint(key, 'affixMap 属性 ID', 1);
            if (item.affixMap.has(id)) { throw new Error('affixMap 属性 ID 重复'); }
            item.affixMap.set(id, UIIFCodec.uint(value, 'affixMap 等级'));
          });
        }
      } else {
        item.kind = 'reliquary';
        item.category = BackpackCategory.Reliquary;
        item.mainPropId = UIIFCodec.uint(equip.get('mainPropId'), 'mainPropId', 1);
        const append: string | undefined = equip.get('appendPropIdList');
        if (append === undefined) { throw new Error('缺少 appendPropIdList'); }
        item.appendPropIds = BackpackJson.elements(append).map((value: string): number => UIIFCodec.uint(value, '副词条 ID', 1));
        const definite: string | undefined = equip.get('definiteAppendPropIdList') ?? detail.get('definiteAppendPropIdList')
          ?? fields.get('definiteAppendPropIdList');
        if (definite !== undefined && definite !== 'null') {
          try {
            item.definiteAppendPropIds = BackpackJson.elements(definite)
              .map((value: string): number => UIIFCodec.uint(value, '待生效词条 ID', 1));
          } catch (_) {}
        }
      }
      const equipLock: boolean | undefined = UIIFCodec.flag(detail, 'isLocked');
      const equipMark: boolean | undefined = UIIFCodec.flag(detail, 'isMarked');
      if (item.isLocked !== undefined && equipLock !== undefined && item.isLocked !== equipLock) {
        throw new Error('物品与装备的 isLocked 扩展冲突');
      }
      if (item.isMarked !== undefined && equipMark !== undefined && item.isMarked !== equipMark) {
        throw new Error('物品与装备的 isMarked 扩展冲突');
      }
      item.isLocked = item.isLocked ?? equipLock;
      item.isMarked = item.isMarked ?? equipMark;
      // Optional producer extensions. Older archives may have preserved unrecognized values under these keys.
      const equipped: string | undefined = detail.get('equippedAvatarId') ?? fields.get('equippedAvatarId');
      if (equipped !== undefined && equipped !== 'null') {
        try { item.equippedAvatarId = UIIFCodec.uint(equipped, '已装备角色 ID'); } catch (e) {}
      }
      const purchased: string | undefined = equip.get('purchasedAppendPropIdList') ?? detail.get('purchasedAppendPropIdList')
        ?? fields.get('purchasedAppendPropIdList');
      if (!hasWeapon && purchased !== undefined && purchased !== 'null') {
        try {
          item.purchasedAppendPropIds = BackpackJson.elements(purchased)
            .map((value: string): number => UIIFCodec.uint(value, '定向词条 ID', 1));
        } catch (e) {}
      }
    }
    return item;
  }

  static parse(text: string): BackpackImport {
    return UIIFCodec.scan(text);
  }

  /** Only raw item slices, counts and the original header cross the native taskpool boundary. */
  static inspect(text: string, checkpoint: () => void): UiifFile {
    const file: UiifFile = new UiifFile();
    const parsed: BackpackImport = UIIFCodec.scan(text, file, checkpoint);
    file.documentJson = parsed.documentJson;
    file.weaponCount = parsed.weaponCount;
    file.reliquaryCount = parsed.reliquaryCount;
    file.materialCount = parsed.materialCount;
    file.furnitureCount = parsed.furnitureCount;
    return file;
  }

  private static scan(text: string, file?: UiifFile, checkpoint?: () => void): BackpackImport {
    if (text.length === 0 || text.length > UIIFCodec.MAX_FILE_BYTES || UIIFCodec.byteLength(text) > UIIFCodec.MAX_FILE_BYTES) {
      throw new Error('UIIF 文件为空或超过 16 MiB');
    }
    checkpoint?.();
    BackpackJson.validate(text, 0, checkpoint);
    checkpoint?.();
    const fields: Map<string, string> = BackpackJson.fields(text);
    const infoRaw: string | undefined = fields.get('info');
    if (infoRaw === undefined) { throw new Error('缺少 UIIF info'); }
    const info: Map<string, string> = BackpackJson.fields(infoRaw);
    if (UIIFCodec.optionalString(info, 'uiif_version') !== 'v1.0') { throw new Error('仅支持 UIIF v1.0'); }
    UIIFCodec.optionalString(info, 'export_app_version');
    if (info.has('export_timestamp') && info.get('export_timestamp') !== 'null') {
      const raw: string = info.get('export_timestamp')!;
      const stamp: string = raw[0] === '"' ? JSON.parse(raw) as string : raw;
      const magnitude: string = stamp.startsWith('-') ? stamp.substring(1) : stamp;
      const limit: string = stamp.startsWith('-') ? '9223372036854775808' : '9223372036854775807';
      if (!/^-?\d+$/.test(stamp) || magnitude.length > 19 || (magnitude.length === 19 && magnitude > limit)) {
        throw new Error('export_timestamp 必须为 Int64 秒时间戳');
      }
    }
    const list: string | undefined = fields.get('list');
    if (list === undefined) { throw new Error('缺少 UIIF list'); }
    const result: BackpackImport = new BackpackImport();
    result.source = UIIFCodec.optionalString(info, 'export_app') || 'UIIF 文件';
    result.uid = UIIFCodec.optionalString(info, 'uid') || UIIFCodec.optionalString(fields, 'uid');
    const rootUid: string = UIIFCodec.optionalString(fields, 'uid');
    if (result.uid.length > 0) { UIIFCodec.validateUid(result.uid); }
    if (rootUid.length > 0 && result.uid !== rootUid) { throw new Error('文件中的 UID 扩展冲突'); }
    const guids: Set<string> = new Set<string>();
    const stackables: Set<string> = new Set<string>();
    BackpackJson.forEachElement(list, (raw: string, index: number): void => {
      if (index % 256 === 0) { checkpoint?.(); }
      const item: BackpackItem = UIIFCodec.readRow(raw, index, guids, stackables, result);
      if (file !== undefined) { file.rows.push(raw); }
      else { result.items.push(item); }
    }, UIIFCodec.MAX_ITEMS);
    checkpoint?.();
    fields.set('list', '[]');
    result.documentJson = BackpackJson.object(fields);
    return result;
  }

  private static readRow(raw: string, index: number, guids: Set<string>, stackables: Set<string>,
    result: BackpackImport): BackpackItem {
    let item: BackpackItem;
    try { item = UIIFCodec.parseItem(raw, index); }
    catch (e) { throw new Error(`第 ${index + 1} 项：${(e as Error).message}`); }
    if (item.guid.length > 0) {
      if (guids.has(item.guid)) { throw new Error(`重复实例 guid：${item.guid}`); }
      guids.add(item.guid);
    }
    if (item.kind === 'material' || item.kind === 'furniture') {
      const key: string = `${item.kind}:${item.itemId}`;
      if (stackables.has(key)) { throw new Error(`重复堆叠物品：${key}，请先核对数量`); }
      stackables.add(key);
    }
    if (item.kind === 'weapon') { result.weaponCount++; }
    if (item.kind === 'reliquary') { result.reliquaryCount++; }
    if (item.kind === 'material') { result.materialCount++; }
    if (item.kind === 'furniture') { result.furnitureCount++; }
    return item;
  }

  static review(file: UiifFile, uid: string): UiifReview {
    UIIFCodec.validateUid(uid);
    if (!file || typeof file.documentJson !== 'string' || !Array.isArray(file.rows) ||
      file.rows.length > UIIFCodec.MAX_ITEMS) { throw new Error('UIIF 解析结果不完整'); }
    const header: BackpackImport = UIIFCodec.parse(file.documentJson);
    if (header.items.length !== 0 || header.documentJson !== file.documentJson) {
      throw new Error('UIIF 档案头不完整或包含额外物品');
    }
    if (header.uid && header.uid !== uid) { throw new Error('文件 UID 与当前档案不符，请切换或创建正确的档案'); }
    const summary: UiifReview = new UiifReview();
    summary.uid = header.uid;
    summary.source = header.source === 'UIIF 文件' ? 'UIIF v1.0' : InterchangeSource.label(header.source);
    summary.weaponCount = file.weaponCount;
    summary.reliquaryCount = file.reliquaryCount;
    summary.materialCount = file.materialCount;
    summary.furnitureCount = file.furnitureCount;
    for (const count of [file.weaponCount, file.reliquaryCount, file.materialCount, file.furnitureCount]) {
      if (!Number.isInteger(count) || count < 0 || count > UIIFCodec.MAX_ITEMS) {
        throw new Error('UIIF 解析数量无效');
      }
      summary.total += count;
    }
    if (summary.total !== file.rows.length) { throw new Error('UIIF 条目数量不匹配'); }
    return summary;
  }

  private static checkedRow(raw: string, index: number, checks: UiifRowChecks, checkpoint?: () => void): BackpackItem {
    if (typeof raw !== 'string' || raw.length === 0 || raw.length > UIIFCodec.MAX_FILE_BYTES) {
      throw new Error('UIIF 物品数据无效');
    }
    checks.bytes += UIIFCodec.byteLength(raw) + (index > 0 ? 1 : 0);
    if (checks.bytes > UIIFCodec.MAX_FILE_BYTES) { throw new Error('背包内容超过 16 MiB'); }
    // A stored row is one standalone JSON object at depth two under root.list.
    // Ordinary rows share the batch checkpoint. Large extensions also yield cancellation checks inside arrays.
    BackpackJson.validate(raw, 2, raw.length >= 131072 ? checkpoint : undefined, true);
    return UIIFCodec.readRow(raw, index, checks.guids, checks.stackables, checks.counts);
  }

  /** Recheck exact per-row syntax and identities in slices before opening the replacement transaction. */
  static async storageRows(file: UiifFile, uid: string, check: () => void,
    categoryOf: (id: number) => BackpackCategory): Promise<BackpackStoredItem[]> {
    check();
    const review: UiifReview = UIIFCodec.review(file, uid);
    const checks: UiifRowChecks = new UiifRowChecks(file.documentJson);
    const items: BackpackStoredItem[] = [];
    let slice: number = 0;
    for (let i: number = 0; i < review.total; i++) {
      if (i > 0 && (i % 256 === 0 || slice >= 131072)) {
        await new Promise<void>((resolve): void => { setTimeout(resolve, 0); });
        check();
        slice = 0;
      }
      const raw: string = file.rows[i];
      const item: BackpackItem = UIIFCodec.checkedRow(raw, i, checks);
      slice += raw.length;
      const row: BackpackStoredItem = new BackpackStoredItem();
      row.itemId = item.itemId;
      row.instanceId = item.instanceId;
      row.kind = item.kind;
      row.category = item.kind === 'material' ? categoryOf(item.itemId) : item.category;
      if (!UIIFCodec.validCategory(row.kind, row.category)) { throw new Error('背包分类无效'); }
      row.rawJson = raw;
      items.push(row);
    }
    const counts: BackpackImport = checks.counts;
    if (counts.weaponCount !== review.weaponCount || counts.reliquaryCount !== review.reliquaryCount ||
      counts.materialCount !== review.materialCount || counts.furnitureCount !== review.furnitureCount) {
      throw new Error('UIIF 内容与预览不一致');
    }
    check();
    return items;
  }

  static export(documentJson: string, items: BackpackItem[]): string {
    const text: string = UIIFCodec.compose(documentJson, items);
    UIIFCodec.parse(text);
    return text;
  }

  private static compose(documentJson: string, items: BackpackStoredItem[]): string {
    const fields: Map<string, string> = BackpackJson.fields(documentJson);
    fields.set('list', `[${items.map((item: BackpackStoredItem): string => item.rawJson).join(',')}]`);
    return BackpackJson.object(fields);
  }

  static validCategory(kind: string, category: number): boolean {
    if (!Number.isInteger(category)) { return false; }
    if (kind === 'weapon') { return category === BackpackCategory.Weapon; }
    if (kind === 'reliquary') { return category === BackpackCategory.Reliquary; }
    if (kind === 'furniture') { return category === BackpackCategory.Furniture; }
    return kind === 'material' && ((category >= 2 && category <= 7) || category === BackpackCategory.Unknown);
  }

  private static verifyIdentity(item: BackpackStoredItem, raw: BackpackItem, identities: Set<string>): void {
    if (typeof item.instanceId !== 'string' || item.instanceId.length === 0 || item.instanceId.length > 160 ||
      identities.has(item.instanceId) || item.itemId !== raw.itemId || item.kind !== raw.kind ||
      !UIIFCodec.validCategory(item.kind, item.category) || (raw.guid.length > 0 && item.instanceId !== `guid:${raw.guid}`)) {
      throw new Error('物品身份、类型或分类与原始数据不一致');
    }
    identities.add(item.instanceId);
  }

  /** Validate one row at a time, retaining the original slices and no second collection of display items. */
  static encodeStored(documentJson: string, items: BackpackStoredItem[], check: () => void): UiifExport {
    check();
    if (items.length > UIIFCodec.MAX_ITEMS) { throw new Error('背包条目超过 50000 项'); }
    const header: BackpackImport = UIIFCodec.scan(documentJson, undefined, check);
    if (header.items.length !== 0) { throw new Error('档案头不能包含重复的物品列表'); }
    const checks: UiifRowChecks = new UiifRowChecks(header.documentJson);
    const identities: Set<string> = new Set<string>();
    for (let i: number = 0; i < items.length; i++) {
      if (i % 256 === 0) { check(); }
      const row: BackpackStoredItem = items[i];
      const raw: BackpackItem = UIIFCodec.checkedRow(row.rawJson, i, checks, check);
      UIIFCodec.verifyIdentity(row, raw, identities);
    }
    check();
    const result: UiifExport = new UiifExport();
    result.uid = header.uid;
    result.total = items.length;
    result.text = UIIFCodec.compose(header.documentJson, items);
    check();
    return result;
  }

  static validateSnapshot(uid: string, documentJson: string, items: BackpackItem[]): string {
    UIIFCodec.validateUid(uid);
    const header: BackpackImport = UIIFCodec.parse(documentJson);
    if (header.items.length !== 0) { throw new Error('档案头不能包含重复的物品列表'); }
    const text: string = UIIFCodec.compose(documentJson, items);
    const parsed: BackpackImport = UIIFCodec.parse(text);
    if (parsed.uid.length > 0 && parsed.uid !== uid) { throw new Error('UIIF UID 与目标档案不一致'); }
    if (parsed.items.length !== items.length) { throw new Error('物品数与原始列表不一致'); }
    const identities: Set<string> = new Set<string>();
    for (let i: number = 0; i < items.length; i++) {
      UIIFCodec.verifyIdentity(items[i], parsed.items[i], identities);
    }
    return text;
  }

  /** Explicitly entered fields only; no invented artifact substats, lock state, names or GUIDs. */
  static manual(input: BackpackManualInput): BackpackItem {
    const id: number = UIIFCodec.uint(input.itemId.trim(), '物品 ID', 1);
    let raw: string = '';
    if (input.kind === 'material' || input.kind === 'furniture') {
      const count: number = UIIFCodec.uint(input.count.trim(), '数量');
      raw = `{"itemId":${id},"${input.kind}":{"count":${count}}}`;
    } else if (input.kind === 'weapon') {
      const level: number = UIIFCodec.uint(input.level.trim(), '等级', 1);
      const promote: number = UIIFCodec.uint(input.promoteLevel.trim(), '突破等级');
      const affix: string = input.affixId.trim();
      const index: string = input.affixLevel.trim();
      let refinement: string = '';
      if (affix || index) {
        const rank: number = UIIFCodec.uint(index, '精炼索引', 0, 4);
        // Preserve a known rank even when no official affix is supplied. Do not invent an ID.
        refinement = affix ? `,"affixMap":{"${UIIFCodec.uint(affix, '精炼词条 ID', 1)}":${rank}}` :
          `,"refinementRank":${rank}`;
      }
      raw = `{"itemId":${id},"equip":{"weapon":{"level":${level},"promoteLevel":${promote}${refinement}}}}`;
    } else if (input.kind === 'reliquary') {
      const level: number = UIIFCodec.uint(input.level.trim(), 'UIIF 原始等级', 1);
      const main: number = UIIFCodec.uint(input.mainPropId.trim(), '主词条 ID', 1);
      const append: number[] = input.appendPropIds.trim().length === 0 ? [] :
        input.appendPropIds.trim().split(/[，,\s]+/).map((value: string): number => UIIFCodec.uint(value, '副词条 ID', 1));
      raw = `{"itemId":${id},"equip":{"reliquary":{"level":${level},"mainPropId":${main},"appendPropIdList":[${append.join(',')}]}}}`;
    } else { throw new Error('不支持的物品类型'); }
    const item: BackpackItem = UIIFCodec.parseItem(raw);
    if (item.kind === 'material' && input.category >= 2 && input.category <= 7) { item.category = input.category; }
    return item;
  }

  static changeCount(item: BackpackItem, text: string): BackpackItem {
    if (item.kind !== 'material' && item.kind !== 'furniture') { throw new Error('只有材料或摆设可修改数量'); }
    const count: number = UIIFCodec.uint(text.trim(), '数量');
    const fields: Map<string, string> = BackpackJson.fields(item.rawJson);
    const detail: Map<string, string> = BackpackJson.fields(fields.get(item.kind)!);
    detail.set('count', String(count));
    fields.set(item.kind, BackpackJson.object(detail));
    const changed: BackpackItem = UIIFCodec.parseItem(BackpackJson.object(fields));
    changed.instanceId = item.instanceId;
    changed.archiveId = item.archiveId;
    changed.category = item.category;
    return changed;
  }
}
