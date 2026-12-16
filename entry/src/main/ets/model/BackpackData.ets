import { BackpackScoreResult } from './BackpackScore';

/** Offline backpack records. UIIF v1.0 has no standard UID, instance ID or lock fields. */
export enum BackpackCategory {
  Weapon = 0, Reliquary = 1, UpgradeItem = 2, Food = 3, Material = 4,
  Gadget = 5, Quest = 6, PreciousItem = 7, Furniture = 8, Unknown = 9,
}

export class BackpackArchive {
  /** In-memory read generation. Not a UIIF or database field. */
  restoreVersion?: number;
  id: number = 0;
  name: string = '';
  uid: string = '';
  isSelected: boolean = false;
  createdAt: number = 0;
  updatedAt: number = 0;
  source: string = '';
  documentJson: string = '{"info":{"uiif_version":"v1.0"},"list":[]}';
}

/** Only persistence fields are needed for file exchange in either direction. */
export class BackpackStoredItem {
  /** Local identity, never a rounded number or the shared itemId of duplicate equipment. */
  instanceId: string = '';
  itemId: number = 0;
  kind: string = '';
  category: BackpackCategory = BackpackCategory.Unknown;
  rawJson: string = '';
}

export class BackpackItem extends BackpackStoredItem {
  /** Derived view only; never written into the original UIIF item. */
  score: BackpackScoreResult = new BackpackScoreResult();
  displayVersion: number = 0;
  archiveId: number = 0;
  guid: string = '';
  count: number = 1;
  level: number = 0;
  promoteLevel: number = 0;
  affixMap: Map<number, number> = new Map<number, number>();
  /** Windows archives store the zero-based refinement index without its affix ID. */
  refinementRank: number | undefined = undefined;
  mainPropId: number = 0;
  /** Derived from mainPropId, rarity and the raw UIIF level. */
  mainStat: string = '';
  appendPropIds: number[] = [];
  /** Revealed future substats. They must never contribute to the current score. */
  definiteAppendPropIds: number[] | undefined = undefined;
  isLocked: boolean | undefined = undefined;
  isMarked: boolean | undefined = undefined;
  equippedAvatarId: number | undefined = undefined;
  purchasedAppendPropIds: number[] | undefined = undefined;
  name: string = '';
  canonicalName: string = '';
  canonicalSetName: string = '';
  equippedName: string = '';
  canonicalEquippedName: string = '';
  icon: string = '';
  iconCategory: string = 'ItemIcon';
  rarity: number = 0;
  weaponType: number = 0;
  equipType: number = 0;
  setId: number = 0;
  setName: string = '';
  /** 仅用于展示排序，不改写 UIIF。上游的 0 是有效顺序。 */
  relicOrder: number | undefined = undefined;
  foodType: number = 0;
  foodQuality: number = -1;
}

/** Result of a committed single-row transaction. No metadata or revision fields enter UIIF. */
export class BackpackChange {
  archive: BackpackArchive;
  item: BackpackItem | undefined;

  constructor(archive: BackpackArchive, item?: BackpackItem) {
    this.archive = archive;
    this.item = item;
  }
}

export class BackpackItemDetails {
  type: string = '';
  description: string = '';
  setEffects: string[] = [];
}

export class BackpackImport {
  documentJson: string = '';
  source: string = '';
  uid: string = '';
  items: BackpackItem[] = [];
  weaponCount: number = 0;
  reliquaryCount: number = 0;
  materialCount: number = 0;
  furnitureCount: number = 0;
  /** UI-only ownership fence. Never populated from an imported file or exported as UIIF. */
  restoreVersion?: number;
  targetArchiveId: number = 0;
  targetUid: string = '';
  targetCreatedAt: number = 0;
  targetUpdatedAt: number = 0;
}

/** Compact native preview. Raw extension numbers never pass through a JS number. */
export class UiifFile {
  documentJson: string = '';
  rows: string[] = [];
  weaponCount: number = 0;
  reliquaryCount: number = 0;
  materialCount: number = 0;
  furnitureCount: number = 0;
}

/** Read-only display data by value. The page never owns a list of imported items. */
export class UiifReview {
  uid: string = '';
  source: string = '';
  weaponCount: number = 0;
  reliquaryCount: number = 0;
  materialCount: number = 0;
  furnitureCount: number = 0;
  total: number = 0;
}

export class BackpackArchiveSnapshot {
  archive: BackpackArchive = new BackpackArchive();
  items: BackpackStoredItem[] = [];
}

/** The worker reports the optional UID found in the file for comparison with the local archive. */
export class UiifExport {
  uid: string = '';
  text: string = '';
  total: number = 0;
}

export class BackpackFilter {
  static readonly MAX_NAMES: number = 5;
  names: string[] = [];
  keyword: string = '';
  category: number = -1;
  lockedOnly: boolean = false;
  sort: string = 'default';
  choices: BackpackFilterChoice[] = [];
  draftChoice: BackpackFilterChoice | undefined = undefined;
  sortRules: BackpackSortRule[] = [];
  private readonly savedOrders: Map<number, BackpackSortRule[]> = new Map<number, BackpackSortRule[]>();

  /** Keep the priority and direction of every category for the lifetime of the current archive view. */
  orderFor(nextCategory: number): BackpackSortRule[] {
    if (this.category === nextCategory) { return this.sortRules; }
    this.savedOrders.set(this.category, this.sortRules.slice());
    return this.savedOrders.get(nextCategory)?.slice() ?? [];
  }

  /** Keep multi-word names intact. The live search field previews the next alternative. */
  static withName(names: string[], draft: string): string[] {
    const name: string = draft.trim();
    if (!name || names.length >= BackpackFilter.MAX_NAMES) { return names; }
    const key: string = name.toLowerCase();
    return names.some((value: string): boolean => value.toLowerCase() === key) ? names : names.concat([name]);
  }
}

export enum BackpackFilterKind {
  Rarity, WeaponType, EquipType, Set, FoodType, FoodQuality, Lock, Mark, Equipped, Purchased, Owner,
}

export class BackpackFilterChoice {
  readonly kind: BackpackFilterKind;
  readonly code: number;
  readonly label: string;

  constructor(kind: BackpackFilterKind, code: number, label: string) {
    this.kind = kind;
    this.code = code;
    this.label = label;
  }
}

export class BackpackSortRule {
  key: string = 'id';
  descending: boolean = false;

  constructor(key: string, descending: boolean) { this.key = key; this.descending = descending; }
}

export class BackpackManualInput {
  itemId: string = '';
  kind: string = 'material';
  count: string = '1';
  level: string = '1';
  promoteLevel: string = '0';
  affixId: string = '';
  /** Empty means unknown. UIIF stores ranks as indices from 0 (R1) to 4 (R5). */
  affixLevel: string = '';
  mainPropId: string = '';
  appendPropIds: string = '';
  category: BackpackCategory = BackpackCategory.Unknown;
}
