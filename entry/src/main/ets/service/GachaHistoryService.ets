/**
 * GachaHistoryService.ets
 * 祈愿「历史记录」期次汇总（对齐 Windows HistoryWishBuilder + PivotHistory）：
 * 用本地 GachaEvent 期次元数据（版本/池名/UP 列表/起止时间）按 From<=time<=To 归桶用户抽卡，
 * 统计各期总抽数与 UP 五星/四星获取数。
 * UIGF导入和在线拉取均保留原始400池号；统计查询合并301/400，历史期次按原始池号匹配。
 */
import { UigfService } from './UigfService';
import { GachaArchive } from '../model/GachaArchive';
import { GachaRepo } from '../data/repo/GachaRepo';
import { GachaItemIdentityService } from './GachaItemIdentityService';
import { GachaEventIndex } from './GachaEventIndex';
import { GachaItem } from '../model/GachaItem';
import { GachaHistorySnapshot, GachaItemCount } from '../model/GachaStatistics';
import { GachaType } from '../model/GachaType';
import { GachaEventMeta, WikiMetaService, WikiAvatarMeta, WikiWeaponMeta } from './WikiMetaService';
import { Logger } from '../common/Logger';

const TAG: string = 'GachaHistoryService';

/** 期次内单个 UP 条目（头像/武器图标 + 获取数） */
export class HistoryUpItem {
  itemId: number = 0;
  name: string = '';
  canonicalName: string = '';
  /** MetaIcon 图标名（AvatarIcon/EquipIcon 文件名） */
  icon: string = '';
  /** MetaIcon 类目目录名 */
  category: string = 'AvatarIcon';
  rank: number = 0;
  order: number = 0;
  count: number = 0;
}

/** Only catalog entries and distinct obtained items need badge data, not every banner preview. */
class HistoryCatalogItem extends HistoryUpItem {
  elementId: number = 0;
  weaponType: number = 0;
}

/** 单个卡池期次汇总（对齐 Windows HistoryWish 视图字段） */
export class HistoryWishView {
  version: string = '';
  name: string = '';
  type: number = 0;
  totalCount: number = 0;
  /** 起止 epoch ms */
  from: number = 0;
  to: number = 0;
  /** 卡池横幅图 URL（对齐 Windows HistoryWish.BannerImage） */
  banner: string = '';
  orangeUps: HistoryUpItem[] = [];
  purpleUps: HistoryUpItem[] = [];
  /** 实际获得的物品，包含非 UP 和三星。与 UP 列表分开，以保留未抽中的 UP。 */
  obtained: GachaItemCount[] = [];
}

/** Per-banner counters keep explicit IDs authoritative. Old files lacking IDs may use an unambiguous alias. */
class HistoryPeriodCounter {
  private readonly view: HistoryWishView = new HistoryWishView();
  private readonly byId: Map<number, HistoryUpItem> = new Map<number, HistoryUpItem>();
  private readonly byName: Map<string, HistoryUpItem | undefined> = new Map<string, HistoryUpItem | undefined>();
  readonly obtained: Map<string, GachaItemCount> | undefined;

  constructor(event: GachaEventMeta, metadata: Map<number, HistoryCatalogItem>, includeObtained: boolean) {
    this.view.version = event.version;
    this.view.name = event.name;
    this.view.type = event.type;
    this.view.from = event.from;
    this.view.to = event.to;
    this.view.banner = event.banner;
    this.obtained = includeObtained ? new Map<string, GachaItemCount>() : undefined;
    for (const id of event.upOrange) { this.register(id, 5, metadata.get(id), this.view.orangeUps); }
    for (const id of event.upPurple) { this.register(id, 4, metadata.get(id), this.view.purpleUps); }
  }

  private register(id: number, rank: number, meta: HistoryUpItem | undefined, group: HistoryUpItem[]): void {
    if (this.byId.has(id)) { return; }
    const item: HistoryUpItem = new HistoryUpItem();
    item.itemId = id;
    item.rank = rank;
    item.order = group.length;
    item.name = meta?.name || String(id);
    item.canonicalName = meta?.canonicalName ?? '';
    item.icon = meta?.icon ?? '';
    item.category = meta?.category ?? (id >= 10000000 ? 'AvatarIcon' : 'EquipIcon');
    group.push(item);
    this.byId.set(id, item);
    if (meta !== undefined) {
      this.alias(item.name, item);
      this.alias(item.canonicalName, item);
    }
  }

  private alias(name: string, item: HistoryUpItem): void {
    if (name.length === 0) { return; }
    if (!this.byName.has(name)) { this.byName.set(name, item); }
    else if (this.byName.get(name) !== item) { this.byName.set(name, undefined); }
  }

  track(item: GachaItem): HistoryUpItem | undefined {
    this.view.totalCount++;
    const up: HistoryUpItem | undefined = item.itemId > 0 ? this.byId.get(item.itemId) : this.byName.get(item.name);
    if (up === undefined || up.rank !== item.rankType) { return undefined; }
    up.count++;
    return up;
  }

  finish(): HistoryWishView {
    // Match Windows ToStatisticsImmutableArray: descending count, preserving source order on ties.
    const byCount = (left: HistoryUpItem, right: HistoryUpItem): number =>
      right.count - left.count || left.order - right.order;
    this.view.orangeUps.sort(byCount);
    this.view.purpleUps.sort(byCount);
    if (this.obtained !== undefined) {
      this.view.obtained = Array.from(this.obtained.values()).sort((a: GachaItemCount, b: GachaItemCount): number =>
        b.rankType - a.rankType || b.count - a.count);
    }
    return this.view;
  }
}

export class GachaHistoryService {
  private static instance: GachaHistoryService = new GachaHistoryService();

  static getInstance(): GachaHistoryService {
    return GachaHistoryService.instance;
  }

  /** 按编号建立期次共享索引。只看 UP 统计时跳过获得物徽标。 */
  private async metaLookupMaps(includeObtained: boolean): Promise<Map<number, HistoryCatalogItem>> {
    const map: Map<number, HistoryCatalogItem> = new Map<number, HistoryCatalogItem>();
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
    for (const a of avatars) {
      const it: HistoryCatalogItem = new HistoryCatalogItem();
      it.itemId = a.id;
      it.name = a.name;
      it.canonicalName = a.canonicalName;
      it.icon = a.icon;
      it.category = 'AvatarIcon';
      if (includeObtained) { it.elementId = GachaItemCount.elementBadge(a.vision); }
      map.set(a.id, it);
    }
    const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
    for (const w of weapons) {
      const it: HistoryCatalogItem = new HistoryCatalogItem();
      it.itemId = w.id;
      it.name = w.name;
      it.canonicalName = w.canonicalName;
      it.icon = w.icon;
      it.category = 'EquipIcon';
      if (includeObtained) { it.weaponType = GachaItemCount.weaponBadge(w.weaponType); }
      map.set(w.id, it);
    }
    return map;
  }

  /**
   * 构建全部期次汇总（常规池 301/400/302/500；按开始时间倒序返回）。
   * 无归档数据时返回空数组。
   */
  async buildHistory(archiveId: number, showEmpty: boolean = false,
    snapshot?: GachaHistorySnapshot, current?: () => boolean): Promise<HistoryWishView[]> {
    if (current && !current()) { return []; }
    if (archiveId <= 0) { return []; }
    const local: GachaHistorySnapshot | undefined = snapshot?.archiveId === archiveId ? snapshot : undefined;
    if (local?.restoreVersion !== undefined) { GachaRepo.requireVersion(local.restoreVersion); }
    if (!showEmpty && local?.allItems?.length === 0) { return []; }
    const events: GachaEventMeta[] = await WikiMetaService.getGachaEvents();
    if (current && !current()) { return []; }
    if (events.length === 0) {
      throw new Error('祈愿期次资料暂不可用');
    }
    let version: number | undefined = local?.restoreVersion;
    let uid: string = local?.uid ?? '';
    let items: GachaItem[] | undefined = local?.allItems;
    if (!items) {
      if (!uid) {
        const archive: GachaArchive | undefined = (await GachaRepo.getAllArchives())
          .find((entry: GachaArchive): boolean => entry.id === archiveId);
        if (!archive || (current && !current())) { return []; }
        uid = archive.uid;
        version = archive.restoreVersion;
      }
      const rows: GachaItem[] = await GachaRepo.getItemsByArchive(archiveId, (): void => {
        if (current && !current()) { throw new Error('祈愿历史加载已取消'); }
      }, undefined, uid, version);
      if (current && !current()) { return []; }
      items = await GachaItemIdentityService.forDisplay(rows);
    }
    if (current && !current()) { return []; }
    const periods: HistoryWishView[] = await this.buildFromItems(items, events, UigfService.timezoneOfUid(uid),
      showEmpty, true, undefined, current);
    if (version !== undefined) { GachaRepo.requireVersion(version); }
    return periods;
  }

  async buildFromItems(items: GachaItem[], events: GachaEventMeta[], timezone: number,
    showEmpty: boolean = false, includeObtained: boolean = false, index?: GachaEventIndex,
    current?: () => boolean): Promise<HistoryWishView[]> {
    if (current && !current()) { return []; }
    if (items.length === 0 && !showEmpty) {
      return [];
    }
    // Aggregate while scanning. Memory depends on distinct periods and drops, not the number of repeated pulls.
    const schedule: GachaEventIndex = index ?? new GachaEventIndex(events, timezone);
    const buckets: Map<GachaEventMeta, HistoryPeriodCounter> = new Map<GachaEventMeta, HistoryPeriodCounter>();
    let metadata: Map<number, HistoryCatalogItem> | undefined = undefined;
    for (let offset: number = 0; offset < items.length; offset++) {
      if (offset > 0 && offset % 2048 === 0) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
        if (current && !current()) { return []; }
      }
      const item: GachaItem = items[offset];
      const type: number = item.gachaType;
      if (type !== GachaType.AVATAR_EVENT && type !== 400 && type !== GachaType.WEAPON_EVENT &&
        type !== GachaType.CHRONICLE) { continue; }
      const event: GachaEventMeta | undefined = schedule.find(item);
      if (!event) { continue; }
      if (metadata === undefined) {
        metadata = await this.metaLookupMaps(includeObtained);
        if (current && !current()) { return []; }
      }
      let bucket: HistoryPeriodCounter | undefined = buckets.get(event);
      if (bucket === undefined) {
        bucket = new HistoryPeriodCounter(event, metadata, includeObtained);
        buckets.set(event, bucket);
      }
      const up: HistoryUpItem | undefined = bucket.track(item);
      if (bucket.obtained !== undefined) {
        GachaHistoryService.countDrop(bucket.obtained, item, metadata.get(up?.itemId ?? item.itemId));
      }
    }
    if (buckets.size === 0 && !showEmpty) { return []; }
    if (metadata === undefined) { metadata = await this.metaLookupMaps(false); }
    if (current && !current()) { return []; }
    const views: HistoryWishView[] = [];
    for (const event of events) {
      const found: HistoryPeriodCounter | undefined = buckets.get(event);
      if (!found && !showEmpty) { continue; }
      const bucket: HistoryPeriodCounter = found ?? new HistoryPeriodCounter(event, metadata, false);
      views.push(bucket.finish());
    }
    const order: number[] = [301, 400, 302, 500, 200, 100];
    views.sort((a: HistoryWishView, b: HistoryWishView): number =>
      b.from - a.from || order.indexOf(a.type) - order.indexOf(b.type));
    Logger.info(TAG, `history wishes built: ${views.length}`);
    return views;
  }

  private static countDrop(obtained: Map<string, GachaItemCount>, item: GachaItem,
    meta: HistoryCatalogItem | undefined): void {
    const id: number = meta?.itemId ?? item.itemId;
    const type: string = meta ? (meta.category === 'AvatarIcon' ? '角色' : '武器') :
      GachaItemIdentityService.displayType(item);
    const key: string = meta ? `${item.rankType}:${id}` : GachaItemCount.unresolvedKey(item, type);
    let row: GachaItemCount | undefined = obtained.get(key);
    if (row === undefined) {
      row = new GachaItemCount();
      row.itemId = id;
      row.name = meta?.name || GachaItemCount.fallbackLabel(item);
      row.icon = meta?.icon ?? '';
      row.rankType = item.rankType;
      row.itemType = type;
      row.elementId = meta?.elementId ?? 0;
      row.weaponType = meta?.weaponType ?? 0;
      obtained.set(key, row);
    } else if (!meta && id > 0 && row.name === '#' + id && item.name.trim()) {
      row.name = item.name.trim();
    }
    row.count++;
  }
}
