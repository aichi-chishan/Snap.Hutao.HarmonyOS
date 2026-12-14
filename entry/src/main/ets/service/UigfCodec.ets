import { InterchangeSource } from '../model/InterchangeJson';
import { UigfError } from '../model/UigfError';
/** Pure UIGF parsing. No UI, storage, SDK singleton or account state. */
import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { UigfImportPreparation } from '../model/UigfImportPreparation';
import { UigfBounds } from '../model/UigfBounds';

/** A draft can hold rows with an omitted rank. Only complete records may reach a selectable preview. */
export class UigfImportDraft {
  source: InterchangeSource = new InterchangeSource();
  archives: Map<string, GachaItem[]> = new Map<string, GachaItem[]>();
  missingRanks: GachaItem[] = [];

  prepare(): UigfImportPreparation {
    for (const row of this.missingRanks) { UigfCodec.validateItem(row); }
    return new UigfImportPreparation(this.source.version, this.archives, undefined, this.source);
  }
}

export class UigfCodec {
  static readonly VERSIONS: string[] = ['v2.2', 'v2.3', 'v2.4', 'v3.0', 'v4.0', 'v4.1', 'v4.2'];
  private checkpoint: (() => void) | undefined = undefined;
  private rowCount: number = 0;
  private omittedRank: boolean = false;

  static supportsImportVersion(version: string): boolean {
    return version === 'v2.0' || version === 'v2.1' || UigfCodec.VERSIONS.includes(version);
  }

  /** Parse once for preview. Validation covers every UID before any selection or database write. */
  prepareImport(text: string, checkpoint?: () => void): UigfImportPreparation {
    return this.parseDraft(text, checkpoint).prepare();
  }

  parseDraft(text: string, checkpoint?: () => void): UigfImportDraft {
    if (text.length === 0 || text.length > UigfImportPreparation.MAX_TEXT_CODE_UNITS) {
      throw new UigfError('UIGF 文件为空或超过 32 Mi 字符限制');
    }
    this.checkpoint = checkpoint;
    this.rowCount = 0;
    this.omittedRank = false;
    UigfBounds.preflight(text, checkpoint);
    let root: Record<string, Object>;
    try { root = JSON.parse(text) as Record<string, Object>; }
    catch (_) { throw new UigfError('UIGF JSON 格式无效'); }
    checkpoint?.();
    if (root === null || typeof root !== 'object' || Array.isArray(root)) { throw new UigfError('UIGF 根节点必须是对象'); }
    const info: Record<string, Object> = root['info'] as Record<string, Object>;
    if (info === undefined || info === null || typeof info !== 'object' || Array.isArray(info)) { throw new UigfError('UIGF 缺少有效 info'); }
    const rawVersion: Object | undefined = info['version'] ?? info['uigf_version'];
    if (typeof rawVersion !== 'string') { throw new UigfError('UIGF 版本必须为字符串'); }
    const version: string = rawVersion;
    if (!UigfCodec.supportsImportVersion(version)) {
      throw new UigfError(`不支持的 UIGF 版本：${version}`);
    }
    if (info['version'] !== undefined && info['uigf_version'] !== undefined && info['version'] !== info['uigf_version']) {
      throw new UigfError('UIGF 版本字段不一致');
    }
    const draft: UigfImportDraft = new UigfImportDraft();
    const pending: Map<string, GachaItem[]> = draft.archives;
    const indexes: Map<string, Map<string, GachaItem>> = new Map<string, Map<string, GachaItem>>();
    if (version.startsWith('v4.')) {
      if (root['hk4e'] === undefined && root['hk4e_ugc'] === undefined) { throw new UigfError('UIGF 缺少 hk4e/hk4e_ugc'); }
      if (version !== 'v4.2' && root['hk4e_ugc'] !== undefined) { throw new UigfError(`${version} 不支持颂愿分区，请使用 v4.2`); }
      this.parseSections(root['hk4e'], false, pending, indexes);
      this.parseSections(root['hk4e_ugc'], true, pending, indexes);
    } else {
      if (root['hk4e'] !== undefined || root['hk4e_ugc'] !== undefined) { throw new UigfError('旧版 UIGF 必须使用 info.uid 与 list'); }
      const section: Record<string, Object> = {
        'uid': info['uid'],
        'timezone': info['region_time_zone'] ?? UigfCodec.timezoneOfUid(String(info['uid'] ?? '')),
        'list': root['list']
      };
      this.parseSections([section], false, pending, indexes);
    }
    if (pending.size === 0) { throw new UigfError('UIGF 没有可导入的原神归档'); }
    for (const uid of pending.keys()) {
      const rows: GachaItem[] = Array.from((indexes.get(uid) ?? new Map<string, GachaItem>()).values());
      pending.set(uid, rows);
      if (this.omittedRank) {
        for (let i: number = 0; i < rows.length; i++) {
          if (i % 1024 === 0) { checkpoint?.(); }
          // A compatible duplicate may already have supplied the rank.
          if (rows[i].rankType === 0) { draft.missingRanks.push(rows[i]); }
        }
      }
    }
    const source: InterchangeSource = draft.source;
    source.version = version;
    source.app = InterchangeSource.label(info['export_app']);
    source.appVersion = InterchangeSource.label(info['export_app_version']);
    const timestamp: Object | undefined = info['export_timestamp'];
    if (timestamp !== undefined && timestamp !== null && timestamp !== '') {
      const seconds: number = UigfCodec.number(timestamp, '导出时间');
      if (seconds > 0 && seconds < 253402271999) { source.exportedAt = seconds; }
    }
    if (source.exportedAt === undefined && !version.startsWith('v4.')) {
      // Legacy exporters can supply a wall-clock label without an offset. Preserve it without guessing a zone.
      const label: string = InterchangeSource.label(info['export_time']);
      if (/^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}$/.test(label)) {
        try { source.exportTime = UigfCodec.normalizeTime(label, 0, 0); }
        catch (_) { /* Unknown optional source metadata does not invalidate the recorded wishes. */ }
      }
    }
    return draft;
  }

  private parseSections(raw: Object | undefined, isUgc: boolean,
    pending: Map<string, GachaItem[]>, indexes: Map<string, Map<string, GachaItem>>): void {
    if (raw === undefined) {
      return;
    }
    if (!Array.isArray(raw)) {
      throw new UigfError('UIGF 归档必须是数组');
    }
    for (const section of raw as Object[]) {
      this.checkpoint?.();
      const sec: Record<string, Object> = section as Record<string, Object>;
      if (sec === null || typeof sec !== 'object' || Array.isArray(sec)) {
        throw new UigfError('无效的 UIGF 归档');
      }
      const uid: string = UigfCodec.decimal(sec['uid'], 'UID');
      if (!/^[1-9][0-9]{8,9}$/.test(uid)) {
        throw new UigfError(`无效的 UID：${uid}`);
      }
      const timezone: number = UigfCodec.number(sec['timezone'] ?? UigfCodec.timezoneOfUid(uid), '归档时区');
      if (!Number.isFinite(timezone) || timezone < -12 || timezone > 14) {
        throw new UigfError(`UID ${uid} 的时区无效`);
      }
      if (!Array.isArray(sec['list'])) {
        throw new UigfError(`UID ${uid} 的 list 必须是数组`);
      }
      if (!pending.has(uid) && pending.size >= UigfBounds.MAX_ARCHIVES) { throw new UigfError('UIGF 最多预览 1024 个归档，请拆分文件'); }
      if (!pending.has(uid)) { pending.set(uid, []); }
      const known: Map<string, GachaItem> = indexes.get(uid) ?? new Map<string, GachaItem>();
      indexes.set(uid, known);
      for (const rawItem of sec['list'] as Object[]) {
        this.rowCount++;
        if (this.rowCount > UigfBounds.MAX_ROWS) { throw new UigfError('UIGF 原始记录超过 262144 条，请拆分文件'); }
        if (this.rowCount % 256 === 0) { this.checkpoint?.(); }
        const it: Record<string, Object> = rawItem as Record<string, Object>;
        if (it === null || typeof it !== 'object' || Array.isArray(it)) {
          throw new UigfError(`UID ${uid} 含无效记录`);
        }
        const cursor: string = UigfCodec.decimal(it['id'], '祈愿 id');
        if (!/^[0-9]+$/.test(cursor) || (typeof it['id'] === 'number' && !Number.isSafeInteger(Number(it['id'])))) {
          throw new UigfError('祈愿 id 必须是精确的十进制字符串');
        }
        const item: GachaItem = new GachaItem();
        item.uid = uid;
        item.gachaId = GachaItem.decimalId(cursor);
        item.gachaType = UigfCodec.number(isUgc ? it['op_gacha_type'] : (it['gacha_type'] ?? it['uigf_gacha_type']), '卡池类型');
        if (isUgc ? !GachaType.isBeyond(item.gachaType)
          : !(GachaType.isStandard(item.gachaType) || item.gachaType === 400)) {
          throw new UigfError(`记录 ${cursor} 的卡池类型无效`);
        }
        if (it['uid'] !== undefined && UigfCodec.decimal(it['uid'], '记录 UID') !== uid) { throw new UigfError(`记录 ${cursor} 的 UID 与归档不一致`); }
        if (!isUgc && it['uigf_gacha_type'] !== undefined && UigfCodec.number(it['uigf_gacha_type'], 'UIGF 卡池') !== GachaType.queryTypeOf(item.gachaType)) {
          throw new UigfError(`记录 ${cursor} 的原始卡池与 UIGF 卡池不一致`);
        }
        item.itemId = UigfCodec.number(it['item_id'] ?? 0, 'item_id');
        if (!Number.isSafeInteger(item.itemId) || item.itemId <= 0) {
          throw new UigfError(`记录 ${cursor} 缺少有效 item_id`);
        }
        item.count = UigfCodec.number(it['count'] ?? 1, '数量');
        const rank: Object | undefined = it['rank_type'];
        const omitted: boolean = rank === undefined || rank === null || rank === '';
        if (omitted) { this.omittedRank = true; }
        item.rankType = omitted ? 0 : UigfCodec.number(rank, '星级');
        if (typeof it['time'] !== 'string') { throw new UigfError('祈愿时间必须为字符串'); }
        item.time = UigfCodec.normalizeTime(it['time'] as string, timezone,
          UigfCodec.timezoneOfUid(uid));
        const name: Object = (isUgc ? it['item_name'] : it['name']) ?? '';
        const itemType: Object = it['item_type'] ?? '';
        if (typeof name !== 'string' || typeof itemType !== 'string') { throw new UigfError('物品名称与类型必须为字符串'); }
        if (name.length > UigfBounds.MAX_FIELD_UNITS || itemType.length > UigfBounds.MAX_FIELD_UNITS) { throw new UigfError('UIGF 记录字段超过 4096 字符限制'); }
        item.name = name;
        item.itemType = itemType;
        item.scheduleId = UigfCodec.number(it['schedule_id'] ?? 0, '期次');
        if (isUgc && (!Number.isSafeInteger(item.scheduleId) || item.scheduleId < 0)) {
          throw new UigfError(`记录 ${cursor} 的卡池期次无效`);
        }
        UigfCodec.validateItem(item, omitted);
        const key: string = GachaItem.recordKey(item);
        const previous: GachaItem | undefined = known.get(key);
        if (previous !== undefined) {
          try { known.set(key, GachaItem.mergeRecord(previous, item, `UID ${uid}`)); }
          catch (e) { throw new UigfError((e as Error).message); }
          continue;
        }
        known.set(key, item);
      }
    }
  }

  private static decimal(value: Object | undefined, label: string): string {
    if (typeof value === 'string' && value.length > UigfBounds.MAX_FIELD_UNITS) { throw new UigfError('UIGF 数值字段过长'); }
    if ((typeof value !== 'string' && typeof value !== 'number') || !/^[0-9]+$/.test(String(value)) ||
      (typeof value === 'number' && !Number.isSafeInteger(value))) { throw new UigfError(`${label}必须是精确的十进制字符串`); }
    return String(value);
  }

  private static number(value: Object | undefined, label: string): number {
    if (typeof value === 'number' && Number.isSafeInteger(value)) { return value; }
    if (typeof value === 'string' && value.length <= UigfBounds.MAX_FIELD_UNITS && /^-?\d+$/.test(value)) {
      const parsed: number = Number(value);
      if (Number.isSafeInteger(parsed)) { return parsed; }
    }
    throw new UigfError(`${label}必须为精确的十进制整数`);
  }

  static validateItem(item: GachaItem, omittedRank: boolean = false): void {
    if (!/^[0-9]+$/.test(item.gachaId) || !(GachaType.isValid(item.gachaType) || item.gachaType === 400)) { throw new UigfError('祈愿记录包含无效卡池或 ID'); }
    const minRank: number = GachaType.isBeyond(item.gachaType) ? 1 : 3;
    const invalid: string[] = [];
    if (!Number.isSafeInteger(item.itemId) || item.itemId <= 0) { invalid.push(`物品 ID（item_id=${item.itemId}）`); }
    if (!Number.isSafeInteger(item.count) || item.count <= 0) { invalid.push(`数量（count=${item.count}）`); }
    if (!(omittedRank && item.rankType === 0) &&
      (!Number.isInteger(item.rankType) || item.rankType < minRank || item.rankType > 5)) {
      invalid.push(`星级（rank_type=${item.rankType}）`);
    }
    if (!Number.isSafeInteger(item.scheduleId) || item.scheduleId < 0) { invalid.push(`期次（schedule_id=${item.scheduleId}）`); }
    if (invalid.length > 0) {
      throw new UigfError(`记录 ${item.gachaId}（${item.name}，${item.itemType}）的${invalid.join('、')}无效`);
    }
  }

  /** Windows InferRegionTimeZone：美服UTC-5、欧服UTC+1，其余UTC+8。 */
  static timezoneOfUid(uid: string): number {
    return uid.startsWith('6') ? -5 : (uid.startsWith('7') ? 1 : 8);
  }

  /** UIGF时间为entry.timezone当地时间；显式ISO偏移优先，并换算至归档服务器时区。 */
  static normalizeTime(value: string, sourceTimezone: number, targetTimezone: number): string {
    const match: RegExpMatchArray | null = value.match(/^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})(?:\.\d+)?(Z|[+-]\d{2}:?\d{2})?$/);
    if (match === null) {
      throw new UigfError(`无效的祈愿时间：${value}`);
    }
    const wall: number = Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]),
      Number(match[4]), Number(match[5]), Number(match[6]));
    const check: Date = new Date(wall);
    if (check.getUTCFullYear() !== Number(match[1]) || check.getUTCMonth() + 1 !== Number(match[2])
      || check.getUTCDate() !== Number(match[3]) || Number(match[4]) > 23 || Number(match[5]) > 59
      || Number(match[6]) > 59) {
      throw new UigfError(`无效的祈愿日期：${value}`);
    }
    let offset: number = sourceTimezone;
    const zone: string = match[7] ?? '';
    if (zone === 'Z') {
      offset = 0;
    } else if (zone.length > 0) {
      const z: string = zone.replace(':', '');
      const hours: number = Number(z.substring(1, 3));
      const minutes: number = Number(z.substring(3, 5));
      if (hours > 14 || minutes > 59 || (hours === 14 && minutes > 0)) {
        throw new UigfError('无效的ISO时区');
      }
      offset = (hours + minutes / 60) * (zone.startsWith('-') ? -1 : 1);
    }
    const normalized: Date = new Date(wall + (targetTimezone - offset) * 3600000);
    if (normalized.getUTCFullYear() < 100 || normalized.getUTCFullYear() > 9999) {
      throw new UigfError('祈愿时间超出可保存范围');
    }
    return normalized.toISOString().substring(0, 19).replace('T', ' ');
  }
}
