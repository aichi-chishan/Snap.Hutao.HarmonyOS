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
  count: number = 0;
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

export class GachaHistoryService {
  private static instance: GachaHistoryService = new GachaHistoryService();

  static getInstance(): GachaHistoryService {
    return GachaHistoryService.instance;
  }

  /** id → 角色/武器 名称与图标（仅 UP 条目需要，走已缓存的元数据列表） */
  private async metaLookupMaps(): Promise<Map<number, HistoryUpItem>> {
    const map: Map<number, HistoryUpItem> = new Map<number, HistoryUpItem>();
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
    for (const a of avatars) {
      const it: HistoryUpItem = new HistoryUpItem();
      it.itemId = a.id;
      it.name = a.name;
      it.canonicalName = a.canonicalName;
      it.icon = a.icon;
      it.category = 'AvatarIcon';
      map.set(a.id, it);
    }
    const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
    for (const w of weapons) {
      const it: HistoryUpItem = new HistoryUpItem();
      it.itemId = w.id;
      it.name = w.name;
      it.canonicalName = w.canonicalName;
      it.icon = w.icon;
      it.category = 'EquipIcon';
      map.set(w.id, it);
    }
    return map;
  }

  /**
   * 构建全部期次汇总（常规池 301/400/302/500；按开始时间倒序返回）。
   * 无归档数据时返回空数组。
   */
  async buildHistory(archiveId: number, showEmpty: boolean = false,
    snapshot?: GachaHistorySnapshot): Promise<HistoryWishView[]> {
    if (archiveId <= 0 || (!showEmpty && snapshot?.archiveId === archiveId && snapshot.allItems?.length === 0)) {
      return [];
    }
    const events: GachaEventMeta[] = await WikiMetaService.getGachaEvents();
    if (events.length === 0) {
      throw new Error('祈愿期次资料暂不可用');
    }
    if (snapshot !== undefined && snapshot.archiveId === archiveId && snapshot.allItems !== undefined) {
      return this.buildFromItems(snapshot.allItems, events, UigfService.timezoneOfUid(snapshot.uid), showEmpty, true);
    }
    const archive: GachaArchive | undefined = (await GachaRepo.getAllArchives())
      .find((entry: GachaArchive): boolean => entry.id === archiveId);
    const timezone: number = UigfService.timezoneOfUid(archive?.uid ?? '');
    const items: GachaItem[] = await GachaItemIdentityService.forDisplay(await GachaRepo.getItemsByArchive(archiveId));
    return await this.buildFromItems(items, events, timezone, showEmpty, true);
  }

  async buildFromItems(items: GachaItem[], events: GachaEventMeta[], timezone: number,
    showEmpty: boolean = false, includeObtained: boolean = false, index?: GachaEventIndex): Promise<HistoryWishView[]> {
    if (items.length === 0 && !showEmpty) {
      return [];
    }
    // 只解析一次每条祈愿时间，按原始池号定位唯一的期次。
    const schedule: GachaEventIndex = index ?? new GachaEventIndex(events, timezone);
    const buckets: Map<GachaEventMeta, GachaItem[]> = new Map<GachaEventMeta, GachaItem[]>();
    for (const it of items) {
      const t: number = it.gachaType;
      if (t === GachaType.AVATAR_EVENT || t === 400 || t === GachaType.WEAPON_EVENT ||
        t === GachaType.CHRONICLE) {
        const event: GachaEventMeta | undefined = schedule.find(it);
        if (event === undefined) { continue; }
        const arr: GachaItem[] | undefined = buckets.get(event);
        if (arr === undefined) {
          buckets.set(event, [it]);
        } else {
          arr.push(it);
        }
      }
    }
    if (buckets.size === 0 && !showEmpty) { return []; }
    const metaMap: Map<number, HistoryUpItem> = await this.metaLookupMaps();
    const views: HistoryWishView[] = [];
    for (const ev of events) {
      const bucket: GachaItem[] = buckets.get(ev) ?? [];
      if (bucket.length === 0 && !showEmpty) {
        continue;
      }
      const view: HistoryWishView = new HistoryWishView();
      view.version = ev.version;
      view.name = ev.name;
      view.type = ev.type;
      view.from = ev.from;
      view.to = ev.to;
      view.banner = ev.banner;
      const upIndex: Map<number, HistoryUpItem> = new Map<number, HistoryUpItem>();
      const upByName: Map<string, HistoryUpItem> = new Map<string, HistoryUpItem>();
      const registerUp = (id: number, list: HistoryUpItem[]): void => {
        const meta: HistoryUpItem | undefined = metaMap.get(id);
        const up: HistoryUpItem = new HistoryUpItem();
        up.itemId = id;
        up.name = meta !== undefined ? meta.name : `${id}`;
        up.canonicalName = meta?.canonicalName ?? '';
        up.icon = meta !== undefined ? meta.icon : '';
        up.category = meta !== undefined ? meta.category : 'AvatarIcon';
        list.push(up);
        upIndex.set(id, up);
        upByName.set(up.name, up);
        if (up.canonicalName.length > 0 && !upByName.has(up.canonicalName)) {
          upByName.set(up.canonicalName, up);
        }
      };
      for (const id of ev.upOrange) {
        registerUp(id, view.orangeUps);
      }
      for (const id of ev.upPurple) {
        registerUp(id, view.purpleUps);
      }
      const obtained: Map<string, GachaItemCount> = new Map<string, GachaItemCount>();
      for (const it of bucket) {
        view.totalCount++;
        // item_id 优先（服务端新数据），0 时按名称兜底（老记录/UIGF v3.x 导入）
        const up: HistoryUpItem | undefined = it.itemId > 0
          ? upIndex.get(it.itemId)
          : upByName.get(it.name);
        if (up !== undefined) {
          up.count++;
        }
        // 账号洞察只消费期次和 UP 统计，无需构造明细或携带本地物品名。
        if (includeObtained) {
          GachaHistoryService.countDrop(obtained, it, metaMap.get(it.itemId) ?? up);
        }
      }
      view.obtained = Array.from(obtained.values()).sort((a: GachaItemCount, b: GachaItemCount): number =>
        b.rankType - a.rankType || b.count - a.count);
      if (view.totalCount > 0 || showEmpty) {
        views.push(view);
      }
    }
    const order: number[] = [301, 400, 302, 500, 200, 100];
    views.sort((a: HistoryWishView, b: HistoryWishView): number =>
      b.from - a.from || order.indexOf(a.type) - order.indexOf(b.type));
    Logger.info(TAG, `history wishes built: ${views.length}`);
    return views;
  }

  private static countDrop(obtained: Map<string, GachaItemCount>, item: GachaItem,
    meta: HistoryUpItem | undefined): void {
    const id: number = meta?.itemId ?? item.itemId;
    const avatar: boolean = id > 0 ? id >= 10000000 : item.itemType === '角色' || item.itemType === 'Character';
    const key: string = id > 0 ? `${item.rankType}:${id}` : `${item.rankType}:${avatar}:${item.name}`;
    let row: GachaItemCount | undefined = obtained.get(key);
    if (row === undefined) {
      row = new GachaItemCount();
      row.itemId = id;
      row.name = meta?.name ?? item.name;
      row.icon = meta?.icon ?? '';
      row.rankType = item.rankType;
      row.itemType = avatar ? '角色' : '武器';
      obtained.set(key, row);
    }
    row.count++;
  }
}
