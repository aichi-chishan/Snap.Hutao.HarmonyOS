import { GameDataService } from './GameDataService';
import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { UigfBounds } from '../model/UigfBounds';

export class WishItemInfo {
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
export class WishItemCatalog {
  private static version: string = '';
  private static indexes: Map<string, Promise<Map<number, WishItemInfo>>> = new Map<string, Promise<Map<number, WishItemInfo>>>();

  static async read(file: string): Promise<Map<number, WishItemInfo>> {
    const version: string = GameDataService.getInstance().remoteVersion();
    if (version !== WishItemCatalog.version) {
      WishItemCatalog.indexes.clear();
      WishItemCatalog.version = version;
    }
    let pending: Promise<Map<number, WishItemInfo>> | undefined = WishItemCatalog.indexes.get(file);
    if (pending === undefined) {
      pending = WishItemCatalog.load(file);
      WishItemCatalog.indexes.set(file, pending);
    }
    try { return await pending; }
    catch (_) {
      if (WishItemCatalog.indexes.get(file) === pending) { WishItemCatalog.indexes.delete(file); }
      throw new Error('祈愿物品图鉴不可用，请检查本地游戏数据');
    }
  }

  /** Look up only omitted ranks. Standard and Miliastra items use independent ID namespaces. */
  static async restoreRanks(missing: GachaItem[], checkpoint: () => void): Promise<void> {
    if (missing.length === 0) { return; }
    checkpoint();
    const version: string = GameDataService.getInstance().remoteVersion();
    const check = (): void => {
      checkpoint();
      if (GameDataService.getInstance().remoteVersion() !== version) {
        throw new Error('游戏数据已更新，请重新预览祈愿记录');
      }
    };
    let avatars: Map<number, WishItemInfo> | undefined = undefined;
    let weapons: Map<number, WishItemInfo> | undefined = undefined;
    let beyond: Map<number, WishItemInfo> | undefined = undefined;
    for (let i: number = 0; i < missing.length; i++) {
      if (i > 0 && i % 1024 === 0) {
        await new Promise<void>((resolve): void => { setTimeout(resolve, 0); });
        check();
      }
      const item: GachaItem = missing[i];
      const isBeyond: boolean = GachaType.isBeyond(item.gachaType);
      let meta: WishItemInfo | undefined = undefined;
      if (isBeyond) {
        if (beyond === undefined) {
          beyond = await WishItemCatalog.read('BeyondItem.json');
          check();
        }
        meta = beyond.get(item.itemId);
      } else {
        if (avatars === undefined || weapons === undefined) {
          avatars = await WishItemCatalog.read('avatar_meta.json');
          check();
          weapons = await WishItemCatalog.read('weapon_meta.json');
          check();
        }
        if (avatars.has(item.itemId) && weapons.has(item.itemId)) {
          throw new Error('祈愿物品 ID 在本机图鉴中有歧义，无法补全星级');
        }
        meta = avatars.get(item.itemId) ?? weapons.get(item.itemId);
      }
      if (!meta || (!isBeyond && meta.rank < 3) || meta.name.length > UigfBounds.MAX_FIELD_UNITS ||
        meta.type.length > UigfBounds.MAX_FIELD_UNITS) {
        throw new Error(`物品 ${item.itemId} 缺少星级，本机图鉴无法补全，请更新游戏数据或检查文件`);
      }
      item.rankType = meta.rank;
      if (!item.name) { item.name = meta.name; }
      if (!item.itemType) { item.itemType = meta.type; }
    }
    check();
  }

  private static async load(file: string): Promise<Map<number, WishItemInfo>> {
    const list: Record<string, Object>[] = JSON.parse(await GameDataService.readMetadataFile(file, false)) as Record<string, Object>[];
    const index: Map<number, WishItemInfo> = new Map<number, WishItemInfo>();
    const beyond: boolean = file === 'BeyondItem.json';
    const avatar: boolean = file === 'avatar_meta.json';
    for (const row of list) {
      const id: number = Number(row[beyond ? 'Id' : 'id']);
      const name: string = String(row[beyond ? 'Name' : 'name'] ?? '');
      const rank: number = Number(row[beyond ? 'RankLevel' : avatar ? 'quality' : 'rankLevel']);
      if (!name || !Number.isSafeInteger(id) || id < 1 || !Number.isInteger(rank) || rank < 1 || rank > 5) { continue; }
      if (index.has(id)) { throw new Error('祈愿物品图鉴不可用，请检查本地游戏数据'); }
      const type: string = beyond ? String(row['TypeDescription'] ?? '') : (avatar ? '角色' : '武器');
      index.set(id, new WishItemInfo(name, type, rank));
    }
    if (!index.size) { throw new Error('祈愿物品图鉴不可用，请检查本地游戏数据'); }
    return index;
  }
}
