import { GachaItem } from '../model/GachaItem';
import { GachaType } from '../model/GachaType';
import { GameDataService } from './GameDataService';
import { WishItemCatalog, WishItemInfo } from './WishItemCatalog';

/** Only rarity is projected. Imported text, original pool, schedule and decimal cursor remain intact. */
export class WishRankIndex {
  private readonly standard: Map<number, number> = new Map<number, number>();
  private readonly beyond: Map<number, number> = new Map<number, number>();

  private add(id: number, rank: number, beyond: boolean): void {
    const group: Map<number, number> = beyond ? this.beyond : this.standard;
    if (!Number.isSafeInteger(id) || id < 1 || id > 99999999 || group.has(id) ||
      !Number.isInteger(rank) || rank < (beyond ? 1 : 3) || rank > 5) { throw new Error('Invalid wish rank'); }
    group.set(id, rank);
  }

  static parse(bytes: Uint8Array): WishRankIndex {
    const view: DataView = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    if (bytes.byteLength < 12 || bytes.byteLength > 128 * 1024 || view.getUint32(0) !== 0x48545231) {
      throw new Error('Invalid wish index');
    }
    const regular: number = view.getUint32(4, true);
    const beyond: number = view.getUint32(8, true);
    if (!regular || !beyond || 12 + 5 * (regular + beyond) !== bytes.byteLength) { throw new Error('Invalid wish counts'); }
    const ranks: WishRankIndex = new WishRankIndex();
    for (let i: number = 0; i < regular + beyond; i++) {
      const offset: number = 12 + i * 5;
      ranks.add(view.getUint32(offset, true), view.getUint8(offset + 4), i >= regular);
    }
    return ranks;
  }

  static async fromTables(): Promise<WishRankIndex> {
    const ranks: WishRankIndex = new WishRankIndex();
    for (const file of ['avatar_meta.json', 'weapon_meta.json', 'BeyondItem.json']) {
      const beyond: boolean = file === 'BeyondItem.json';
      const table: Map<number, WishItemInfo> = await WishItemCatalog.read(file);
      table.forEach((entry: WishItemInfo, id: number): void => {
        if (beyond || entry.rank >= 3) { ranks.add(id, entry.rank, beyond); }
      });
    }
    return ranks;
  }

  rank(item: GachaItem): number {
    if (GachaType.isBeyond(item.gachaType)) { return this.beyond.get(item.itemId) ?? item.rankType; }
    return this.standard.get(item.itemId) ?? item.rankType;
  }

  project(items: GachaItem[]): GachaItem[] {
    let result: GachaItem[] = items;
    for (let i: number = 0; i < items.length; i++) {
      const rank: number = this.rank(items[i]);
      if (rank === items[i].rankType) { continue; }
      if (result === items) { result = items.slice(); }
      result[i] = GachaItem.displayRank(items[i], rank);
    }
    return result;
  }
}

/** One index per process-pinned data version, shared by Home, history, statistics and insights. */
export class WishRankService {
  private static version: string = '';
  private static pending: Promise<WishRankIndex | undefined> | undefined = undefined;

  static read(): Promise<WishRankIndex | undefined> {
    const version: string = GameDataService.getInstance().remoteVersion();
    if (WishRankService.pending !== undefined && WishRankService.version === version) { return WishRankService.pending; }
    WishRankService.version = version;
    const task: Promise<WishRankIndex | undefined> = WishRankService.load(version).catch((): undefined => {
      if (WishRankService.pending === task) { WishRankService.pending = undefined; }
      return undefined;
    });
    WishRankService.pending = task;
    return task;
  }

  private static async load(version: string): Promise<WishRankIndex | undefined> {
    // The generated index never overrides a newer, active data snapshot.
    if (!version) {
      try {
        const bytes: Uint8Array = await GameDataService.readBundledWishRanks();
        if (bytes.length && GameDataService.getInstance().remoteVersion() === version) { return WishRankIndex.parse(bytes); }
      } catch (_) { /* Fall back to the same local tables used by import. */ }
    }
    const ranks: WishRankIndex = await WishRankIndex.fromTables();
    return GameDataService.getInstance().remoteVersion() === version ? ranks : undefined;
  }
}
