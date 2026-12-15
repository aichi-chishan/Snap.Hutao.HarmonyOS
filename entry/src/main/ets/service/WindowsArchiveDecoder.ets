import { AchievementRecord } from '../model/AchievementData';
import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { UigfBounds } from '../model/UigfBounds';
import { WindowsArchive, WindowsArchiveKind, WindowsArchiveSink, WindowsArchiveTime, WindowsField, WindowsImportError,
  WindowsImportIssue, WindowsPreview } from '../model/WindowsArchive';
import { GameDataService } from './GameDataService';
import { UigfCodec } from './UigfCodec';
import { WishItemCatalog, WishItemInfo } from './WishItemCatalog';

/** Converts one archive in memory. Data are published only after the entire preview has validated. */
export class WindowsArchiveDecoder implements WindowsArchiveSink {
  private preview: WindowsPreview;
  private standard: Map<number, WishItemInfo> = new Map<number, WishItemInfo>();
  private weapons: Map<number, WishItemInfo> = new Map<number, WishItemInfo>();
  private beyond: Map<number, WishItemInfo> = new Map<number, WishItemInfo>();
  private wishes: Map<string, GachaItem> = new Map<string, GachaItem>();
  private ids: Set<number> = new Set<number>();
  private version: string = '';

  constructor(archive: WindowsArchive) { this.preview = new WindowsPreview(archive); }

  async initialize(): Promise<void> {
    if (this.preview.archive.kind !== WindowsArchiveKind.Wishes) { return; }
    this.version = GameDataService.getInstance().remoteVersion();
    try {
      if (this.preview.archive.count > 0) {
        this.standard = await WishItemCatalog.read('avatar_meta.json');
        this.weapons = await WishItemCatalog.read('weapon_meta.json');
      }
      if (this.preview.archive.extra > 0) { this.beyond = await WishItemCatalog.read('BeyondItem.json'); }
    } catch (_) {
      throw new WindowsImportError(WindowsImportIssue.Metadata);
    }
  }

  wish(id: string, type: string, query: string, item: string, time: string, schedule: string, beyond: boolean): void {
    const pool: number = WindowsField.number(type, 1);
    const queryType: number = WindowsField.number(query);
    const expected: number = GachaType.queryTypeOf(pool);
    // Windows 20220914131149 为旧祈愿补 0。20260605104919 仅正确回填了四种颂愿子池，
    // 1000 / 2000 的旧行仍可能为 0。只在原始池和来源表一致时按 ToQueryType 还原。
    const legacyDefault: boolean = queryType === 0 && (!beyond || pool === GachaType.UGC_STANDARD ||
      pool === GachaType.UGC_AVATAR_EVENT);
    if (!/^[1-9]\d{0,18}$/.test(id) || GachaItem.compareIds(id, GachaItem.MAX_SIGNED_ID) >= 0 ||
      GachaType.isBeyond(pool) !== beyond || (!beyond && !GachaType.isStandard(expected)) ||
      (!legacyDefault && queryType !== expected)) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    const value: GachaItem = new GachaItem();
    value.uid = this.preview.archive.title;
    value.gachaId = id;
    value.gachaType = pool;
    value.itemId = WindowsField.number(item, 1);
    value.time = WindowsArchiveTime.serverTime(time);
    value.scheduleId = WindowsField.number(schedule, 0, beyond ? Number.MAX_SAFE_INTEGER : 0);
    // Windows 表中没有名称和星级。与 UIGF 补全一致，常规池遇到重号不能直接选角色。
    const avatar: WishItemInfo | undefined = beyond ? undefined : this.standard.get(value.itemId);
    const weapon: WishItemInfo | undefined = beyond ? undefined : this.weapons.get(value.itemId);
    const meta: WishItemInfo | undefined = beyond ? this.beyond.get(value.itemId) : (avatar ?? weapon);
    if ((avatar !== undefined && weapon !== undefined) || meta === undefined || (!beyond && meta.rank < 3) ||
      meta.name.length > UigfBounds.MAX_FIELD_UNITS || meta.type.length > UigfBounds.MAX_FIELD_UNITS) {
      throw new WindowsImportError(WindowsImportIssue.Metadata);
    }
    value.name = meta.name;
    value.rankType = meta.rank;
    value.itemType = meta.type;
    UigfCodec.validateItem(value);
    const key: string = GachaItem.recordKey(value);
    const previous: GachaItem | undefined = this.wishes.get(key);
    if (previous === undefined) { this.wishes.set(key, value); return; }
    try { this.wishes.set(key, GachaItem.mergeRecord(previous, value)); }
    catch (_) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
    this.preview.duplicates++;
  }

  achievement(id: string, current: string, status: string, time: string): void {
    const value: AchievementRecord = new AchievementRecord();
    value.achId = WindowsField.number(id, 1);
    value.current = WindowsField.number(current);
    value.status = WindowsField.number(status, -1, 3);
    value.timestamp = WindowsArchiveTime.seconds(time);
    if (this.ids.has(value.achId)) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
    this.ids.add(value.achId);
    if (AchievementRecord.isDone(value)) { this.preview.completed++; }
    this.preview.achievements.push(value);
  }

  finish(): WindowsPreview {
    if (this.preview.archive.kind === WindowsArchiveKind.Wishes &&
      GameDataService.getInstance().remoteVersion() !== this.version) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
    this.preview.wishes = Array.from(this.wishes.values());
    const count: number = this.preview.wishes.length + this.preview.duplicates + this.preview.achievements.length;
    if (count === 0 || count !== this.preview.archive.count + this.preview.archive.extra) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    return this.preview;
  }
}
