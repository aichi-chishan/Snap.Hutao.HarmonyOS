import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../common/AppContext';

export class BackpackReference {
  ids: number[] = [];
  kind: string = '';
  name: string = '';
  icon: string = '';
  rank: number = 0;
  type: number = 0;
}

export class BackpackRelicFilterMeta {
  equipType: number = 0;
  setId: number = 0;
  setName: string = '';
}

export class BackpackFoodFilterMeta {
  type: number = 0;
  quality: number = -1;
}

export class BackpackFilterMetadata {
  reliquaries: Record<string, BackpackRelicFilterMeta> = {};
  relicOrder: Record<string, number> = {};
  relicSetAliases: Record<string, number> = {};
  food: Record<string, BackpackFoodFilterMeta> = {};
}

/** Game-record positions use equipType. Icon suffixes are a different numbering scheme. */
class RelicSlotIndex {
  private readonly slots: Map<string, string> = new Map<string, string>();
  private readonly canonical: Map<string, number> = new Map<string, number>();
  private readonly localized: WeakMap<Map<number, string>, Map<string, number>> =
    new WeakMap<Map<number, string>, Map<string, number>>();

  constructor(filters: BackpackFilterMetadata) {
    for (const icon of Object.keys(filters.reliquaries)) {
      const meta: BackpackRelicFilterMeta = filters.reliquaries[icon];
      if (!/^UI_RelicIcon_[1-9]\d*_[1-5]$/.test(icon) || !meta ||
        !Number.isSafeInteger(meta.setId) || meta.setId <= 0 || typeof meta.setName !== 'string' ||
        !Number.isInteger(meta.equipType) || meta.equipType < 1 || meta.equipType > 5) { continue; }
      const key: string = `${meta.setId}:${meta.equipType}`;
      // A second icon for one position makes the slot ambiguous, even if one name happens to match.
      this.slots.set(key, this.slots.has(key) ? '' : icon);
      RelicSlotIndex.addName(this.canonical, meta.setName, meta.setId);
    }
  }

  private static addName(index: Map<string, number>, name: string, id: number): void {
    const key: string = name.trim();
    if (!key) { return; }
    const previous: number | undefined = index.get(key);
    index.set(key, previous === undefined || previous === id ? id : 0);
  }

  private uniqueSet(name: string, sets?: Map<number, string>): number {
    const canonical: number | undefined = this.canonical.get(name);
    if (sets === undefined || sets.size === 0) { return canonical ?? 0; }
    let translated: Map<string, number> | undefined = this.localized.get(sets);
    if (translated === undefined) {
      const index: Map<string, number> = new Map<string, number>();
      sets.forEach((label: string, id: number): void => RelicSlotIndex.addName(index, label, id));
      this.localized.set(sets, index);
      translated = index;
    }
    const local: number | undefined = translated.get(name);
    return canonical !== undefined && local !== undefined && canonical !== local ? 0 : canonical ?? local ?? 0;
  }

  find(setId: number, name: string, slot: number, sets?: Map<number, string>): string {
    const id: number = setId > 0 ? setId : this.uniqueSet(name, sets);
    return this.slots.get(`${id}:${slot}`) ?? '';
  }
}

/** Fixed, language-independent tables shared by backpack and character displays. Both reads are lazy and retryable. */
export class ItemReferenceService {
  private static references: Promise<Map<string, BackpackReference>> | undefined = undefined;
  private static filterMetadata: Promise<BackpackFilterMetadata> | undefined = undefined;
  private static relics: Map<string, BackpackReference[]> = new Map<string, BackpackReference[]>();
  private static relicNames: Map<string, string> = new Map<string, string>();
  private static readonly relicSlots: WeakMap<BackpackFilterMetadata, RelicSlotIndex> =
    new WeakMap<BackpackFilterMetadata, RelicSlotIndex>();

  static catalog(): Promise<Map<string, BackpackReference>> {
    if (ItemReferenceService.references === undefined) {
      ItemReferenceService.references = ItemReferenceService.readCatalog().catch((error: Error): Map<string, BackpackReference> => {
        ItemReferenceService.references = undefined;
        throw error;
      });
    }
    return ItemReferenceService.references;
  }

  private static async readCatalog(): Promise<Map<string, BackpackReference>> {
    const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent('backpack/reference.json');
    const rows: BackpackReference[] = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as BackpackReference[];
    const references: Map<string, BackpackReference> = new Map<string, BackpackReference>();
    const relics: Map<string, BackpackReference[]> = new Map<string, BackpackReference[]>();
    const relicNames: Map<string, string> = new Map<string, string>();
    if (!Array.isArray(rows)) { throw new Error('背包参考元数据无效'); }
    for (const row of rows) {
      if (row === null || !Array.isArray(row.ids) || typeof row.name !== 'string' || typeof row.icon !== 'string' ||
        !Number.isSafeInteger(row.type) || !Number.isSafeInteger(row.rank) || !['material', 'reliquary', 'furniture'].includes(row.kind)) {
        throw new Error('背包参考元数据无效');
      }
      if (row.kind === 'reliquary' && row.ids.length > 0) {
        const variants: BackpackReference[] = relics.get(row.icon) ?? [];
        variants.push(row);
        relics.set(row.icon, variants);
        const previous: string | undefined = relicNames.get(row.name);
        relicNames.set(row.name, previous === undefined || previous === row.icon ? row.icon : '');
      }
      for (const id of row.ids) {
        const key: string = `${row.kind}:${id}`;
        if (!Number.isSafeInteger(id) || id <= 0 || references.has(key)) { throw new Error('背包参考物品 ID 无效'); }
        references.set(key, row);
      }
    }
    ItemReferenceService.relics = relics;
    ItemReferenceService.relicNames = relicNames;
    return references;
  }

  /** Normalize a game-record effect ID only through the bundled ReliquarySet metadata. */
  static canonicalRelicSet(id: number, filters?: BackpackFilterMetadata): number {
    const mapped: number | undefined = filters?.relicSetAliases?.[String(id)];
    return mapped !== undefined && Number.isSafeInteger(mapped) && mapped > 0 ? mapped : id;
  }

  static conflictingRelicName(name: string, icon: string): boolean {
    const known: string = ItemReferenceService.relicNames.get(name.trim()) ?? '';
    return known.length > 0 && known !== icon;
  }

  /** Use only after catalog() resolves. Each candidate represents a rank, regardless of its alias count. */
  static relicCandidates(filters: BackpackFilterMetadata, setId: number, setName: string, slot: number,
    sets?: Map<number, string>): BackpackReference[] {
    let index: RelicSlotIndex | undefined = ItemReferenceService.relicSlots.get(filters);
    if (index === undefined) {
      index = new RelicSlotIndex(filters);
      ItemReferenceService.relicSlots.set(filters, index);
    }
    const icon: string = index.find(setId, setName, slot, sets);
    return icon ? ItemReferenceService.relics.get(icon) ?? [] : [];
  }

  static getFilterMetadata(): Promise<BackpackFilterMetadata> {
    if (ItemReferenceService.filterMetadata === undefined) {
      ItemReferenceService.filterMetadata = ItemReferenceService.readFilters().catch((error: Error): BackpackFilterMetadata => {
        ItemReferenceService.filterMetadata = undefined;
        throw error;
      });
    }
    return ItemReferenceService.filterMetadata;
  }

  private static async readFilters(): Promise<BackpackFilterMetadata> {
    const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent('backpack/filters.json');
    return JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as BackpackFilterMetadata;
  }
}
