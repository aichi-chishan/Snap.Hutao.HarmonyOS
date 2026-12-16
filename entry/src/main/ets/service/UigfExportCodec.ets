/** Version-aware projection of local records. Unsupported semantics cause an explicit refusal. */
import { InterchangeJson } from '../model/InterchangeJson';
import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { UigfBounds } from '../model/UigfBounds';
import { UigfCodec } from './UigfCodec';

/** UIGF v4.x 常规池单条记录 */
class UigfItem {
  gacha_type: string = '';
  uigf_gacha_type: string = '';
  item_id: string = '';
  count: string = '1';
  time: string = '';
  name: string = '';
  item_type: string = '';
  rank_type: string = '';
  id: string = '';
}

/** UIGF v4.2 千星奇域（hk4e_ugc）单条记录（对齐 Windows Hk4eUGCItem） */
class UigfUgcItem {
  /** Keep non-unit quantities as an extension understood by the importer. */
  count?: string;
  id: string = '';
  schedule_id: string = '';
  item_type: string = '';
  item_id: string = '';
  item_name: string = '';
  rank_type: string = '';
  time: string = '';
  op_gacha_type: string = '';
}

/** UIGF 单存档 */
class UigfEntry {
  uid: number = 0;
  timezone: number = 0;
  lang?: string;
  list: UigfItem[] = [];
}

/** UIGF v4.2 千星奇域单存档 */
class UigfUgcEntry {
  uid: number = 0;
  timezone: number = 0;
  lang?: string;
  list: UigfUgcItem[] = [];
}

/** UIGF v4.2 根（info + hk4e + hk4e_ugc） */
class UigfRoot {
  info: UigfInfo = new UigfInfo();
  hk4e: UigfEntry[] = [];
  hk4e_ugc: UigfUgcEntry[] = [];
}

class UigfInfo {
  export_timestamp: number = 0;
  export_app: string = '';
  export_app_version: string = '';
  version: string = 'v4.2';
}

class UigfExportTotals {
  standard: number = 0;
  beyond: number = 0;
  pools: Map<number, number> = new Map<number, number>();

  add(item: GachaItem): void {
    if (GachaType.isBeyond(item.gachaType)) { this.beyond++; } else { this.standard++; }
    const pool: number = GachaType.queryTypeOf(item.gachaType);
    this.pools.set(pool, (this.pools.get(pool) ?? 0) + 1);
  }

  total(): number { return this.standard + this.beyond; }
}

/** Large exports retain encoded blocks rather than a second full array of projected objects.
 * Only validated numeric UID and timezone values go into the envelope. JSON.stringify escapes all row data. */
class UigfCompactOutput {
  private readonly ordinary: string[] = [];
  private readonly beyond: string[] = [];
  private bytes: number = 0;
  private readonly legacy: boolean;
  private readonly includeBeyond: boolean;
  private activeBeyond: boolean = false;
  private hasStandard: boolean = false;

  constructor(version: string) {
    this.legacy = !version.startsWith('v4.');
    this.includeBeyond = version === 'v4.2';
  }

  private push(target: string[], part: string): void {
    this.bytes += InterchangeJson.byteLength(part);
    if (this.bytes > UigfBounds.MAX_BYTES) { throw new Error('UIGF 导出超过 32 MiB 限制'); }
    target.push(part);
  }

  private section(target: string[], uid: number, timezone: number): void {
    if (target.length) { this.push(target, ','); }
    this.push(target, `{"uid":${uid},"timezone":${timezone},"list":[`);
  }

  start(entry: UigfEntry): void {
    if (!this.legacy) { this.section(this.ordinary, entry.uid, entry.timezone); }
    this.activeBeyond = false;
    this.hasStandard = false;
  }

  /** A list is always serialized whole. Its outer brackets are the only characters removed. */
  flush(entry: UigfEntry, extra: UigfUgcEntry): void {
    if (entry.list.length) {
      if (this.hasStandard) { this.push(this.ordinary, ','); }
      this.push(this.ordinary, JSON.stringify(entry.list).slice(1, -1));
      this.hasStandard = true;
      entry.list = [];
    }
    if (extra.list.length) {
      if (!this.includeBeyond) { throw new Error('所选版本无法表示颂愿'); }
      if (!this.activeBeyond) { this.section(this.beyond, entry.uid, entry.timezone); }
      else { this.push(this.beyond, ','); }
      this.push(this.beyond, JSON.stringify(extra.list).slice(1, -1));
      this.activeBeyond = true;
      extra.list = [];
    }
  }

  close(): void {
    if (!this.legacy) { this.push(this.ordinary, ']}'); }
    if (this.activeBeyond) { this.push(this.beyond, ']}'); }
  }

  finish(info: Object): string {
    const head: string = '{"info":' + JSON.stringify(info) + (this.legacy ? ',"list":[' : ',"hk4e":[');
    const middle: string = this.includeBeyond ? '],"hk4e_ugc":[' : '';
    if (this.bytes + InterchangeJson.byteLength(head) + middle.length + 2 > UigfBounds.MAX_BYTES) {
      throw new Error('UIGF 导出超过 32 MiB 限制');
    }
    const pieces: string[] = [head];
    for (const block of this.ordinary) { pieces.push(block); }
    if (this.includeBeyond) {
      pieces.push(middle);
      for (const block of this.beyond) { pieces.push(block); }
    }
    pieces.push(']}');
    return pieces.join('');
  }
}

/** Own only projected output. The caller can release the source rows after each UID. */
export class UigfExportCodec {
  private static readonly FIELDS: Set<string> = new Set<string>(['id', 'archiveId', 'uid', 'gachaId', 'gachaType',
    'itemId', 'count', 'time', 'name', 'itemType', 'rankType', 'scheduleId']);
  private complete: boolean = true;
  private compact: UigfCompactOutput | undefined = undefined;
  private textUnits: number = 0;
  private readonly root: UigfRoot = new UigfRoot();
  private readonly uids: Set<string> = new Set<string>();
  private readonly input: UigfExportTotals = new UigfExportTotals();
  private readonly output: UigfExportTotals = new UigfExportTotals();

  constructor(version: string, appVersion: string) {
    if (UigfCodec.VERSIONS.indexOf(version) < 0) { throw new Error('不支持的 UIGF 导出版本'); }
    this.root.info.export_timestamp = Math.floor(Date.now() / 1000);
    this.root.info.export_app = 'Snap.Hutao.HarmonyOS';
    this.root.info.export_app_version = appVersion;
    this.root.info.version = version;
  }

  static build(archives: Map<string, GachaItem[]>, version: string, appVersion: string): string {
    const encoder: UigfExportCodec = new UigfExportCodec(version, appVersion);
    if (archives.size > UigfBounds.MAX_ARCHIVES) { throw new Error('UIGF 最多导出 1024 个归档'); }
    if (!version.startsWith('v4.') && archives.size > 1) { throw new Error(`${version} 只能保存单个 UID，请只选择一个归档或使用 v4.2`); }
    for (const uid of archives.keys()) { encoder.append(uid, archives.get(uid) ?? []); }
    return encoder.finish();
  }

  private static orderedAfter(item: GachaItem, previous: GachaItem | undefined): boolean {
    if (item.gachaId.length > 1 && item.gachaId[0] === '0') { return false; }
    if (previous === undefined) { return true; }
    const order: number = GachaItem.compareIds(previous.gachaId, item.gachaId);
    return order < 0 || (order === 0 && !GachaType.isBeyond(previous.gachaType) && GachaType.isBeyond(item.gachaType));
  }

  /** The repository already returns canonical cursors sorted by ID then namespace. Validate before reusing them. */
  private projectedRows(uid: string, rows: GachaItem[]): GachaItem[] {
    let ordered: boolean = true;
    let previous: GachaItem | undefined = undefined;
    for (const item of rows) {
      UigfExportCodec.checkFields(item);
      this.input.add(item);
      if (ordered) { ordered = UigfExportCodec.orderedAfter(item, previous); }
      previous = item;
    }
    return ordered ? rows : GachaItem.logicalRecords(rows, `UID ${uid}`);
  }

  private start(uid: string): UigfEntry {
    if (!this.complete) { throw new Error('祈愿导出已中止'); }
    this.complete = false;
    const root: UigfRoot = this.root;
    const version: string = root.info.version;
    if (!/^[1-9][0-9]{8,9}$/.test(uid) || Number(uid) > 4294967295) { throw new Error('导出 UID 超出有效范围'); }
    if (this.uids.has(uid)) { throw new Error('导出 UID 重复'); }
    if (this.uids.size >= UigfBounds.MAX_ARCHIVES) { throw new Error('UIGF 最多导出 1024 个归档'); }
    if (!version.startsWith('v4.') && this.uids.size > 0) { throw new Error(`${version} 只能保存单个 UID，请只选择一个归档或使用 v4.2`); }
    const entry: UigfEntry = new UigfEntry();
    entry.uid = Number(uid);
    entry.timezone = UigfCodec.timezoneOfUid(uid);
    return entry;
  }

  private project(uid: string, it: GachaItem, entry: UigfEntry, ugcEntry: UigfUgcEntry): void {
    const version: string = this.root.info.version;
    this.output.add(it);
    UigfExportCodec.checkRepresentable(it, version);
    if (it.uid.length > 0 && it.uid !== uid) { throw new Error('记录 UID 与导出归档不一致'); }
    if (UigfCodec.normalizeTime(it.time, entry.timezone, entry.timezone) !== it.time) { throw new Error('导出时间不是归档服务器的标准本地时间，不能保真导出'); }
    if (GachaType.isBeyond(it.gachaType)) {
      const u: UigfUgcItem = new UigfUgcItem();
      if (it.count !== 1) { u.count = String(it.count); }
      u.id = it.gachaId;
      u.schedule_id = String(it.scheduleId);
      u.item_type = it.itemType;
      u.item_id = String(it.itemId);
      u.item_name = it.name;
      u.rank_type = String(it.rankType);
      u.time = it.time;
      u.op_gacha_type = String(it.gachaType);
      ugcEntry.list.push(u);
    } else {
      const u: UigfItem = new UigfItem();
      const typeStr: string = String(it.gachaType);
      u.gacha_type = typeStr;
      u.uigf_gacha_type = String(GachaType.queryTypeOf(it.gachaType));
      u.item_id = String(it.itemId);
      u.count = String(it.count > 0 ? it.count : 1);
      u.time = it.time;
      u.name = it.name;
      u.item_type = it.itemType;
      u.rank_type = String(it.rankType);
      u.id = it.gachaId;
      entry.list.push(u);
    }
  }

  private close(uid: string, entry: UigfEntry, ugcEntry: UigfUgcEntry): void {
    if (this.compact !== undefined) {
      this.compact.flush(entry, ugcEntry);
      this.compact.close();
      // The legacy info envelope derives the server timezone from the only UID.
      if (!this.root.info.version.startsWith('v4.')) { this.root.hk4e.push(entry); }
    } else {
      // Windows 从 hk4e 建立 UID 选择列表，即使该 UID 只有颂愿记录。
      this.root.hk4e.push(entry);
      if (ugcEntry.list.length > 0) {
        ugcEntry.uid = entry.uid;
        ugcEntry.timezone = entry.timezone;
        this.root.hk4e_ugc.push(ugcEntry);
      }
    }
    this.uids.add(uid);
    this.complete = true;
  }

  append(uid: string, raw: GachaItem[]): void {
    const entry: UigfEntry = this.start(uid);
    const items: GachaItem[] = this.projectedRows(uid, raw);
    if (this.output.total() + items.length > UigfBounds.MAX_ROWS) { throw new Error('UIGF 导出超过 262144 条记录限制'); }
    const ugcEntry: UigfUgcEntry = new UigfUgcEntry();
    this.compact?.start(entry);
    for (const it of items) { this.project(uid, it, entry, ugcEntry); }
    this.close(uid, entry, ugcEntry);
  }

  private switchToBlocks(): UigfCompactOutput {
    if (this.compact !== undefined) { return this.compact; }
    const compact: UigfCompactOutput = new UigfCompactOutput(this.root.info.version);
    const extras: Map<number, UigfUgcEntry> = new Map<number, UigfUgcEntry>();
    for (const row of this.root.hk4e_ugc) { extras.set(row.uid, row); }
    for (const row of this.root.hk4e) {
      compact.start(row);
      compact.flush(row, extras.get(row.uid) ?? new UigfUgcEntry());
      compact.close();
    }
    this.root.hk4e = [];
    this.root.hk4e_ugc = [];
    this.compact = compact;
    return compact;
  }

  /** Only repository results can use the single-pass path. Validate ordering across every boundary. */
  async appendArchive(uid: string, rows: GachaItem[], check: () => void, report?: (done: number) => void): Promise<void> {
    check();
    const entry: UigfEntry = this.start(uid);
    if (this.output.total() + rows.length > UigfBounds.MAX_ROWS) { throw new Error('UIGF 导出超过 262144 条记录限制'); }
    const other: UigfUgcEntry = new UigfUgcEntry();
    let compact: UigfCompactOutput | undefined = this.compact;
    if (this.output.total() + rows.length >= 4096) { compact = this.switchToBlocks(); }
    compact?.start(entry);
    let units: number = 0;
    let block: number = 0;
    let previous: GachaItem | undefined = undefined;
    for (let index: number = 0; index < rows.length; index++) {
      const item: GachaItem = rows[index];
      UigfExportCodec.checkFields(item);
      if (!UigfExportCodec.orderedAfter(item, previous)) { throw new Error('本地祈愿游标顺序已变化，请重新导出'); }
      previous = item;
      this.input.add(item);
      this.project(uid, item, entry, other);
      units += item.name.length + item.itemType.length + item.gachaId.length;
      if (++block >= 256 || units >= 65536 || (!compact && this.textUnits + units >= 262144)) {
        this.textUnits += units;
        if (!compact && this.textUnits >= 262144) {
          compact = this.switchToBlocks();
          compact.start(entry);
        }
        compact?.flush(entry, other);
        block = 0;
        units = 0;
        if (index + 1 < rows.length) { report?.(index + 1); }
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
        check();
      }
    }
    this.textUnits += units;
    this.close(uid, entry, other);
    report?.(rows.length);
  }

  snapshot(): string {
    const pools: string = GachaType.QUERY_ORDER.concat(GachaType.BEYOND_ORDER).map((type: number): string =>
      `${type}:${this.input.pools.get(type) ?? 0}/${this.output.pools.get(type) ?? 0}`).join(',');
    return `export snapshot archives=${this.uids.size} rows=${this.input.total()} unique=${this.output.total()} ` +
      `standard=${this.input.standard}/${this.output.standard} beyond=${this.input.beyond}/${this.output.beyond} pools=${pools}`;
  }

  finish(): string {
    if (!this.complete) { throw new Error('祈愿导出不完整'); }
    if (this.uids.size === 0) { throw new Error('请至少选择一个 UID'); }
    const version: string = this.root.info.version;
    const root: UigfRoot = this.root;
    if (!version.startsWith('v4.')) {
      const single: UigfEntry = root.hk4e[0];
      const info: Record<string, Object> = {
        'uid': String(single.uid), 'uigf_version': version,
        'export_timestamp': root.info.export_timestamp,
        'export_time': UigfCodec.normalizeTime(new Date(root.info.export_timestamp * 1000).toISOString(), 0, single.timezone),
        'export_app': root.info.export_app, 'export_app_version': root.info.export_app_version,
        'region_time_zone': single.timezone
      };
      if (this.compact !== undefined) { return this.compact.finish(info); }
      const legacyRoot: Record<string, Object> = { 'info': info, 'list': single.list };
      return InterchangeJson.stringify(legacyRoot, this.output.total(), UigfBounds.MAX_BYTES, 'UIGF');
    }
    if (this.compact !== undefined) { return this.compact.finish(root.info); }
    // hk4e_ugc is a v4.2 field even if its array is empty.
    const modernRoot: Record<string, Object> = { 'info': root.info, 'hk4e': root.hk4e };
    if (version === 'v4.2') { modernRoot['hk4e_ugc'] = root.hk4e_ugc; }
    return InterchangeJson.stringify(modernRoot, this.output.total(), UigfBounds.MAX_BYTES, 'UIGF');
  }

  private static checkRepresentable(item: GachaItem, version: string): void {
    UigfCodec.validateItem(item);
    if (item.name.length > UigfBounds.MAX_FIELD_UNITS || item.itemType.length > UigfBounds.MAX_FIELD_UNITS ||
      item.gachaId.length > UigfBounds.MAX_FIELD_UNITS) { throw new Error('UIGF 导出字段超过 4096 字符限制'); }
    if (GachaItem.compareIds(item.gachaId, GachaItem.MAX_SIGNED_ID) >= 0) {
      throw new Error('祈愿 ID 超出 Windows 可导入范围，已停止导出');
    }
    if (item.itemId > 4294967295) { throw new Error('物品 ID 超出 Windows 可导入范围，已停止导出'); }
    if (GachaType.isBeyond(item.gachaType) && version !== 'v4.2') { throw new Error(`${version} 不支持颂愿记录，请使用 v4.2`); }
    if (!GachaType.isBeyond(item.gachaType) && item.scheduleId !== 0) { throw new Error('常规祈愿包含非零期次字段，UIGF 常规分区无法保留，已停止导出'); }
    if (version.startsWith('v2.') && item.gachaType === 500) { throw new Error(`${version} 不支持集录祈愿，请使用 v3.0 或以上版本`); }
    if (version === 'v2.2' && ((item.itemType !== '角色' && item.itemType !== '武器') || /[A-Za-z]/.test(item.name))) {
      throw new Error('v2.2 仅支持已知中文物品文本，无法确认此记录语言，请使用 v2.3 或以上版本');
    }
  }

  private static checkFields(item: GachaItem): void {
    for (const key of Object.keys(item)) {
      if (!UigfExportCodec.FIELDS.has(key)) { throw new Error('记录包含未支持字段，无法保证无损导出'); }
    }
  }
}
