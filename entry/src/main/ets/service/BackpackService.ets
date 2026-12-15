import { BackpackArchive, BackpackArchiveSnapshot, BackpackChange, BackpackCategory, BackpackImport, BackpackItem,
  BackpackItemDetails, BackpackManualInput, UiifFile, UiifReview } from '../model/BackpackData';
import { BackpackCatalog } from '../model/BackpackCatalog';
import { BackpackRepo } from '../data/repo/BackpackRepo';
import { InventoryRepo, InventorySnapshot } from '../data/repo/InventoryRepo';
import { InventoryReview, InventoryService } from './InventoryService';
import { CultivateProject, CultivationRepo } from '../data/repo/CultivationRepo';
import { UiifImportJob } from './UiifImportJob';
import { UiifExportJob } from './UiifExportJob';
import { UIIFService } from './UIIFService';
import { AppContextProvider } from '../common/AppContext';
import { util } from '@kit.ArkTS';
import { MetaMaterial, WikiAvatarMeta, WikiMetaService, WikiWeaponMeta } from './WikiMetaService';
import { InventoryMaterialReference } from '../model/InventoryMaterialReference';
import { LocalizedGameDataService } from './LocalizedGameDataService';
import { BaseValueService } from './BaseValueService';
import { BackpackDetailService } from './BackpackDetailService';

class BackpackReference {
  ids: number[] = [];
  kind: string = '';
  name: string = '';
  icon: string = '';
  rank: number = 0;
  type: number = 0;
}

/** Reuse the verified catalog and only index the small weapon list for a migration. */
export class BackpackKindLookup {
  private references: Map<string, BackpackReference>;
  private weapons: Set<number>;

  constructor(references: Map<string, BackpackReference>, weapons: Set<number>) {
    this.references = references;
    this.weapons = weapons;
  }

  get(id: number): string {
    if (this.weapons.has(id)) { return 'weapon'; }
    if (this.references.has(`reliquary:${id}`)) { return 'reliquary'; }
    if (this.references.has(`material:${id}`) || BackpackCatalog.supplementalMaterialType(id) !== undefined) { return 'material'; }
    return this.references.has(`furniture:${id}`) ? 'furniture' : '';
  }
}

class BackpackRelicFilterMeta {
  equipType: number = 0;
  setId: number = 0;
  setName: string = '';
}

class BackpackFoodFilterMeta {
  type: number = 0;
  quality: number = -1;
}

class BackpackFilterMetadata {
  reliquaries: Record<string, BackpackRelicFilterMeta> = {};
  relicOrder: Record<string, number> = {};
  food: Record<string, BackpackFoodFilterMeta> = {};
}

/** Offline consumption only. No injection, game process, online inventory or account dependency. */
export class BackpackService {
  private static references: Promise<Map<string, BackpackReference>> | undefined = undefined;
  private static filterMetadata: Promise<BackpackFilterMetadata> | undefined = undefined;

  /** Fixed application reference data, deliberately outside the exact 17-file update cohort. */
  private static catalog(): Promise<Map<string, BackpackReference>> {
    if (BackpackService.references === undefined) {
      BackpackService.references = BackpackService.readCatalog().catch((error: Error): Map<string, BackpackReference> => {
        BackpackService.references = undefined;
        throw error;
      });
    }
    return BackpackService.references;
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

  static getArchives(): Promise<BackpackArchive[]> { return BackpackRepo.getArchives(); }
  static createArchive(name: string, uid: string): Promise<number> { return BackpackRepo.createArchive(name, uid); }
  static selectArchive(id: number): Promise<void> { return BackpackRepo.selectArchive(id); }
  static deleteArchive(id: number, expected?: BackpackArchive): Promise<void> { return BackpackRepo.deleteArchive(id, expected); }
  static getProjects(): Promise<CultivateProject[]> { return CultivationRepo.getProjects(); }

  /** Windows stores a flat numeric ID. Resolve the four UIIF branches once per imported archive. */
  static async itemKindLookup(): Promise<BackpackKindLookup> {
    const references: Map<string, BackpackReference> = await BackpackService.catalog();
    const weapons: Set<number> = new Set<number>((await WikiMetaService.getWeapons()).map((row: WikiWeaponMeta): number => row.id));
    return new BackpackKindLookup(references, weapons);
  }

  static async cultivationMaterialMetadata(): Promise<Map<number, MetaMaterial>> {
    const references: Map<string, BackpackReference> = await BackpackService.catalog();
    const names: Map<number, string> = await LocalizedGameDataService.names('material_meta.json');
    const materials: Map<number, MetaMaterial> = new Map<number, MetaMaterial>();
    for (const id of InventoryMaterialReference.itemIds()) {
      const reference: BackpackReference | undefined = references.get(`material:${id}`);
      if (reference === undefined) { continue; }
      const material: MetaMaterial = new MetaMaterial();
      material.n = names.get(id) ?? reference.name;
      material.canonicalName = reference.name;
      material.i = reference.icon; material.r = reference.rank;
      materials.set(id, material);
    }
    return materials;
  }

  private static async classify(items: BackpackItem[]): Promise<void> {
    if (!items.some((item: BackpackItem): boolean =>
      item.kind === 'material' && item.category === BackpackCategory.Unknown)) { return; }
    const references: Map<string, BackpackReference> = await BackpackService.catalog();
    for (const item of items) {
      if (item.kind === 'material' && item.category === BackpackCategory.Unknown) {
        item.category = BackpackCatalog.category(item.itemId, references.get(`material:${item.itemId}`)?.type);
      }
    }
  }

  static async getItems(id: number): Promise<BackpackItem[]> {
    return BackpackService.displayItems(await BackpackRepo.getItems(id));
  }

  private static async displayItems(items: BackpackItem[]): Promise<BackpackItem[]> {
    if (items.length === 0) { return items; }
    await BackpackService.classify(items);
    const kinds: Set<string> = new Set<string>(items.map((item: BackpackItem): string => item.kind));
    const onlyWeapons: boolean = kinds.size === 1 && kinds.has('weapon');
    const references: Map<string, BackpackReference> | undefined = onlyWeapons ? undefined : await BackpackService.catalog();
    const filters: BackpackFilterMetadata | undefined = kinds.has('reliquary') || kinds.has('material')
      ? await BackpackService.getFilterMetadata() : undefined;
    // Keep localized names out of the process-wide catalog. Read the shared table only for affected bags.
    const supplement: Map<number, MetaMaterial> | undefined = kinds.has('material') &&
      items.some((item: BackpackItem): boolean => item.kind === 'material' &&
        BackpackCatalog.supplementalMaterialType(item.itemId) !== undefined && !references?.has(`material:${item.itemId}`))
      ? await WikiMetaService.getMaterials() : undefined;
    const locale: string = LocalizedGameDataService.current();
    const materialNames: Map<number, string> | undefined = kinds.has('material')
      ? await LocalizedGameDataService.names('material_meta.json', locale) : undefined;
    const relicNames: Map<number, string> | undefined = kinds.has('reliquary')
      ? await LocalizedGameDataService.names('Reliquary.json', locale) : undefined;
    const setNames: Map<number, string> | undefined = kinds.has('reliquary')
      ? await LocalizedGameDataService.names('ReliquarySet.json', locale) : undefined;
    const furnitureNames: Map<number, string> | undefined = kinds.has('furniture')
      ? await LocalizedGameDataService.names('Furniture.json', locale) : undefined;
    if (kinds.has('weapon')) { await WikiMetaService.getWeapons(); }
    if (items.some((item: BackpackItem): boolean => (item.equippedAvatarId ?? 0) > 0)) {
      await WikiMetaService.getAvatars(false);
    }
    for (const item of items) {
      item.name = `${BackpackCatalog.CATEGORY_NAMES[item.category]} #${item.itemId}`;
      if (item.equippedAvatarId !== undefined && item.equippedAvatarId > 0 && (item.kind === 'weapon' || item.kind === 'reliquary')) {
        const avatar: WikiAvatarMeta | undefined = BackpackService.equippedAvatar(item.equippedAvatarId);
        item.equippedName = avatar?.name || `#${item.equippedAvatarId}`;
        item.canonicalEquippedName = avatar?.canonicalName ?? '';
      }
      if (item.kind === 'weapon') {
        const weapon: WikiWeaponMeta | undefined = WikiMetaService.weaponOf(item.itemId);
        if (weapon !== undefined) {
          item.canonicalName = weapon.canonicalName || weapon.name;
          item.name = weapon.name; item.icon = weapon.icon; item.rarity = weapon.rankLevel; item.iconCategory = 'EquipIcon';
          item.weaponType = weapon.weaponType;
        }
      } else {
        const reference: BackpackReference | undefined = references?.get(`${item.kind}:${item.itemId}`);
        if (reference !== undefined) {
          item.canonicalName = reference.name;
          item.name = reference.name; item.icon = reference.icon; item.rarity = reference.rank;
          item.iconCategory = item.kind === 'reliquary' ? 'RelicIcon' : 'ItemIcon';
        } else if (item.kind === 'material' && supplement !== undefined &&
          BackpackCatalog.supplementalMaterialType(item.itemId) !== undefined) {
          const material: MetaMaterial | undefined = supplement.get(item.itemId);
          if (material !== undefined) {
            item.canonicalName = material.canonicalName;
            item.name = material.n || item.name;
            item.icon = material.i;
            item.rarity = material.r;
          }
        }
        if (item.kind === 'reliquary') {
          const relic: BackpackRelicFilterMeta | undefined = filters?.reliquaries[item.icon];
          item.name = relicNames?.get(item.itemId) ?? item.name;
          if (relic !== undefined) {
            item.equipType = relic.equipType; item.setId = relic.setId;
            item.relicOrder = filters?.relicOrder[`${relic.setId}:${item.rarity}`];
            item.canonicalSetName = relic.setName;
            item.setName = setNames?.get(relic.setId) ?? relic.setName;
          }
        } else if (item.kind === 'furniture') {
          item.name = furnitureNames?.get(item.itemId) ?? item.name;
        } else {
          item.name = materialNames?.get(item.itemId) ?? item.name;
          if (item.category === BackpackCategory.Food) {
            const food: BackpackFoodFilterMeta | undefined = filters?.food[String(item.itemId)];
            if (food !== undefined) { item.foodType = food.type; item.foodQuality = food.quality; }
          }
        }
      }
    }
    if (kinds.has('reliquary')) { await BackpackDetailService.fillMainStats(items, locale); }
    return items;
  }

  static async describe(item: BackpackItem): Promise<BackpackItemDetails> {
    const locale: string = LocalizedGameDataService.current();
    const details: BackpackItemDetails = await BackpackDetailService.describe(item, locale);
    return LocalizedGameDataService.current() === locale ? details : new BackpackItemDetails();
  }

  static equippedAvatar(avatarId: number): WikiAvatarMeta | undefined {
    return WikiMetaService.avatarOf(avatarId);
  }

  static purchasedStatNames(ids: number[]): string[] {
    const labels: string[] = [];
    // Purchased affixes use FightProperty values directly. Only rolled substats use affix IDs.
    for (const id of ids) {
      const property: number = id === 2 ? 1 : (id === 5 ? 4 : (id === 8 ? 7 : id));
      const name: string = BaseValueService.fightPropName(property) || `未知属性 #${id}`;
      if (!labels.includes(name)) { labels.push(name); }
    }
    return labels;
  }

  private static getFilterMetadata(): Promise<BackpackFilterMetadata> {
    if (BackpackService.filterMetadata === undefined) {
      BackpackService.filterMetadata = BackpackService.readFilters().catch((error: Error): BackpackFilterMetadata => {
        BackpackService.filterMetadata = undefined;
        throw error;
      });
    }
    return BackpackService.filterMetadata;
  }

  private static async readFilters(): Promise<BackpackFilterMetadata> {
    const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent('backpack/filters.json');
    const data: BackpackFilterMetadata = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as BackpackFilterMetadata;
    return data;
  }

  static createImportJob(): UiifImportJob { return new UiifImportJob(); }
  static createExportJob(): UiifExportJob { return new UiifExportJob(); }

  static async reviewFile(archive: BackpackArchive, text: string, job: UiifImportJob, check: () => void,
    confirm: (summary: UiifReview) => Promise<boolean>): Promise<number | undefined> {
    const file: UiifFile = await job.read(text, check);
    check();
    const summary: UiifReview = UIIFService.review(file, archive.uid);
    const total: number = summary.total;
    const hasMaterials: boolean = summary.materialCount > 0;
    if (!await confirm(summary)) { return undefined; }
    check();
    const references: Map<string, BackpackReference> | undefined = hasMaterials ? await BackpackService.catalog() : undefined;
    check();
    await BackpackRepo.replaceReviewed(archive, file, check, (id: number): BackpackCategory =>
      BackpackCatalog.category(id, references?.get(`material:${id}`)?.type));
    return total;
  }

  static async prepareImport(text: string): Promise<BackpackImport> {
    const parsed: BackpackImport = UIIFService.parse(text);
    await BackpackService.classify(parsed.items);
    return parsed;
  }

  static importSnapshot(id: number, parsed: BackpackImport): Promise<void> { return BackpackRepo.replaceSnapshot(id, parsed); }
  static async addManual(id: number, input: BackpackManualInput, expected?: BackpackArchive,
    isCurrent?: () => boolean): Promise<BackpackChange> {
    const item: BackpackItem = UIIFService.manual(input);
    await BackpackService.classify([item]);
    if (isCurrent !== undefined && !isCurrent()) { throw new Error('档案选择已改变，请重新添加'); }
    return BackpackRepo.addManual(id, item, expected);
  }
  static async exportArchive(id: number, job: UiifExportJob = new UiifExportJob(),
    expected?: BackpackArchive): Promise<string> {
    const snapshot: BackpackArchiveSnapshot = await BackpackRepo.readSnapshot(id, (): void => job.check(), expected);
    const text: string = await job.encode(snapshot);
    job.check();
    BackpackRepo.verifySnapshot(snapshot.archive);
    return text;
  }
  /** Only counts and labels are presented. No transaction or database cursor spans a user decision. */
  static async syncReviewed(archive: BackpackArchive, project: CultivateProject, replace: boolean,
    confirm: (summary: InventoryReview) => Promise<boolean>, current: () => boolean,
    expected?: InventorySnapshot): Promise<number | undefined> {
    if (!current()) { return undefined; }
    const snapshot: InventorySnapshot = expected ?? new InventorySnapshot(project.id, project.name, project.createdAt,
      project.serverTimeZoneOffset, await InventoryRepo.getInventory(project.id));
    if (!current()) { return undefined; }
    if (snapshot.id !== project.id || snapshot.name !== project.name || snapshot.createdAt !== project.createdAt ||
      snapshot.offset !== project.serverTimeZoneOffset) { throw new Error('养成项目已更改，请刷新后重试'); }
    const incoming: Map<number, number> = BackpackRepo.previewMaterials(archive, replace);
    const summary: InventoryReview = InventoryService.compare(incoming, snapshot);
    summary.origin = `${archive.name} · UID ${archive.uid}`;
    if (!await confirm(summary) || !current()) { return undefined; }
    return BackpackRepo.syncMaterials(archive.id, project.id, replace, archive, project, snapshot);
  }

  static syncMaterials(id: number, projectId: number, replace: boolean,
    expectedArchive?: BackpackArchive, expectedProject?: CultivateProject): Promise<number> {
    return BackpackRepo.syncMaterials(id, projectId, replace, expectedArchive, expectedProject);
  }
  static async displayChange(item: BackpackItem): Promise<void> {
    await BackpackService.displayItems([item]);
  }

  static categorize(id: number, instanceId: string, category: number, expectedRawJson?: string,
    expected?: BackpackArchive): Promise<BackpackChange> {
    return BackpackRepo.categorize(id, instanceId, category, expectedRawJson, expected);
  }
  static updateCount(id: number, instanceId: string, count: string, expectedRawJson?: string,
    expected?: BackpackArchive): Promise<BackpackChange> {
    return BackpackRepo.updateCount(id, instanceId, count, expectedRawJson, expected);
  }
  static removeItem(id: number, instanceId: string, expectedRawJson?: string,
    expected?: BackpackArchive): Promise<BackpackChange> {
    return BackpackRepo.removeItem(id, instanceId, expectedRawJson, expected);
  }
}
