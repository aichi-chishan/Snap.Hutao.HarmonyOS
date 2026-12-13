import { AchievementRecord } from '../model/AchievementData';
import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { WindowsArchive, WindowsArchiveKind, WindowsArchiveSink, WindowsArchiveTime, WindowsImportError,
  WindowsImportIssue, WindowsPreview } from '../model/WindowsArchive';
import { GameDataService } from './GameDataService';
import { UigfCodec } from './UigfCodec';

class WindowsItem {
  name: string;
  type: string;
  rank: number;

  constructor(name: string, type: string, rank: number) {
    this.name = name;
    this.type = type;
    this.rank = rank;
  }
}

/** Only the compact name/type/rank index is retained, never the selected database or its records. */
class WindowsWishIndex {
  private static version: string = '';
  private static indexes: Map<string, Promise<Map<number, WindowsItem>>> = new Map<string, Promise<Map<number, WindowsItem>>>();

  static async read(file: string): Promise<Map<number, WindowsItem>> {
    const version: string = GameDataService.getInstance().remoteVersion();
    if (version !== WindowsWishIndex.version) {
      WindowsWishIndex.indexes.clear();
      WindowsWishIndex.version = version;
    }
    let pending: Promise<Map<number, WindowsItem>> | undefined = WindowsWishIndex.indexes.get(file);
    if (pending === undefined) {
      pending = WindowsWishIndex.load(file);
      WindowsWishIndex.indexes.set(file, pending);
    }
    try { return await pending; }
    catch (_) {
      if (WindowsWishIndex.indexes.get(file) === pending) { WindowsWishIndex.indexes.delete(file); }
      throw new WindowsImportError(WindowsImportIssue.Metadata);
    }
  }

  private static async load(file: string): Promise<Map<number, WindowsItem>> {
    const list: Record<string, Object>[] = JSON.parse(await GameDataService.readMetadataFile(file)) as Record<string, Object>[];
    const index: Map<number, WindowsItem> = new Map<number, WindowsItem>();
    const beyond: boolean = file === 'BeyondItem.json';
    const avatar: boolean = file === 'avatar_meta.json';
    for (const row of list) {
      const id: number = Number(row[beyond ? 'Id' : 'id']);
      const name: string = String(row[beyond ? 'Name' : 'name'] ?? '');
      const rank: number = Number(row[beyond ? 'RankLevel' : avatar ? 'quality' : 'rankLevel']);
      if (!name || !Number.isSafeInteger(id) || id < 1 || !Number.isInteger(rank) || rank < 1 || rank > 5) { continue; }
      if (index.has(id)) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
      const type: string = beyond ? String(row['TypeDescription'] ?? '') : (avatar ? '角色' : '武器');
      index.set(id, new WindowsItem(name, type, rank));
    }
    if (!index.size) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
    return index;
  }
}

/** Converts one archive in memory. Data are published only after the entire preview has validated. */
export class WindowsArchiveDecoder implements WindowsArchiveSink {
  private preview: WindowsPreview;
  private standard: Map<number, WindowsItem> = new Map<number, WindowsItem>();
  private weapons: Map<number, WindowsItem> = new Map<number, WindowsItem>();
  private beyond: Map<number, WindowsItem> = new Map<number, WindowsItem>();
  private wishes: Map<string, GachaItem> = new Map<string, GachaItem>();
  private ids: Set<number> = new Set<number>();
  private version: string = '';

  constructor(archive: WindowsArchive) { this.preview = new WindowsPreview(archive); }

  async initialize(): Promise<void> {
    if (this.preview.archive.kind !== WindowsArchiveKind.Wishes) { return; }
    this.version = GameDataService.getInstance().remoteVersion();
    if (this.preview.archive.count > 0) {
      this.standard = await WindowsWishIndex.read('avatar_meta.json');
      this.weapons = await WindowsWishIndex.read('weapon_meta.json');
    }
    if (this.preview.archive.extra > 0) { this.beyond = await WindowsWishIndex.read('BeyondItem.json'); }
  }

  private static number(value: string, min: number = 0, max: number = 4294967295): number {
    if (!/^(?:0|-?[1-9]\d{0,15})$/.test(value)) { throw new WindowsImportError(WindowsImportIssue.Data); }
    const parsed: number = Number(value);
    if (!Number.isSafeInteger(parsed) || parsed < min || parsed > max) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return parsed;
  }

  wish(id: string, type: string, query: string, item: string, time: string, schedule: string, beyond: boolean): void {
    const pool: number = WindowsArchiveDecoder.number(type, 1);
    if (!/^[1-9]\d{0,18}$/.test(id) || GachaItem.compareIds(id, GachaItem.MAX_SIGNED_ID) >= 0 ||
      GachaType.isBeyond(pool) !== beyond || GachaType.queryTypeOf(pool) !== WindowsArchiveDecoder.number(query, 1) ||
      (!beyond && !GachaType.isStandard(GachaType.queryTypeOf(pool)))) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    const value: GachaItem = new GachaItem();
    value.uid = this.preview.archive.title;
    value.gachaId = id;
    value.gachaType = pool;
    value.itemId = WindowsArchiveDecoder.number(item, 1);
    value.time = WindowsArchiveTime.serverTime(time);
    value.scheduleId = WindowsArchiveDecoder.number(schedule, 0, beyond ? Number.MAX_SAFE_INTEGER : 0);
    const meta: WindowsItem | undefined = beyond ? this.beyond.get(value.itemId) :
      (this.standard.get(value.itemId) ?? this.weapons.get(value.itemId));
    if (meta === undefined || (!beyond && meta.rank < 3)) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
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
    value.achId = WindowsArchiveDecoder.number(id, 1);
    value.current = WindowsArchiveDecoder.number(current);
    value.status = WindowsArchiveDecoder.number(status, -1, 3);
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
