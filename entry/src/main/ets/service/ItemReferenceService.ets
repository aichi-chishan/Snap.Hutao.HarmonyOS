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
  food: Record<string, BackpackFoodFilterMeta> = {};
}

/** Fixed, language-independent tables shared by backpack and character displays. Both reads are lazy and retryable. */
export class ItemReferenceService {
  private static references: Promise<Map<string, BackpackReference>> | undefined = undefined;
  private static filterMetadata: Promise<BackpackFilterMetadata> | undefined = undefined;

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
    if (!Array.isArray(rows)) { throw new Error('背包参考元数据无效'); }
    for (const row of rows) {
      if (row === null || !Array.isArray(row.ids) || typeof row.name !== 'string' || typeof row.icon !== 'string' ||
        !Number.isSafeInteger(row.type) || !Number.isSafeInteger(row.rank) || !['material', 'reliquary', 'furniture'].includes(row.kind)) {
        throw new Error('背包参考元数据无效');
      }
      for (const id of row.ids) {
        const key: string = `${row.kind}:${id}`;
        if (!Number.isSafeInteger(id) || id <= 0 || references.has(key)) { throw new Error('背包参考物品 ID 无效'); }
        references.set(key, row);
      }
    }
    return references;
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
