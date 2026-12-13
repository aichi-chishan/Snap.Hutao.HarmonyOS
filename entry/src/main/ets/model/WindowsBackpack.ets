import { BackpackArchive, BackpackImport, BackpackItem } from './BackpackData';
import { BackpackJson, UIIFCodec } from './UIIFCodec';
import { WindowsField, WindowsImportError, WindowsImportIssue } from './WindowsArchive';

/** Fixed read-only projection. Missing producer columns and SQL NULL remain unknown. */
export class WindowsBagRow {
  itemId: number = 0;
  guid: string = '';
  count: number = 0;
  level: number = 0;
  promote: number = 0;
  refinement: number = 0;
  main: number = 0;
  equipped: number | undefined = undefined;
  rolls: string = '';
  purchased: string = '';
  definite: string = '';
  locked: boolean = false;
  marked: boolean = false;
}

class WindowsStack {
  count: number;
  constructor(count: number) { this.count = count; }
}

class WindowsWeapon {
  level: number;
  promoteLevel: number;
  refinementRank: number;
  constructor(row: WindowsBagRow) {
    this.level = row.level;
    this.promoteLevel = row.promote;
    this.refinementRank = row.refinement;
  }
}

class WindowsRelic {
  level: number;
  mainPropId: number;
  appendPropIdList: number[];
  purchasedAppendPropIdList?: number[];
  definiteAppendPropIdList?: number[];

  constructor(row: WindowsBagRow) {
    this.level = row.level;
    this.mainPropId = row.main;
    this.appendPropIdList = WindowsRelic.list(row.rolls) ?? [];
    this.purchasedAppendPropIdList = WindowsRelic.list(row.purchased);
    this.definiteAppendPropIdList = WindowsRelic.list(row.definite);
  }

  private static list(text: string): number[] | undefined {
    if (!text || text === 'null') { return undefined; }
    if (text.length > 4096) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
    BackpackJson.validate(text);
    const raw: string[] = BackpackJson.elements(text);
    if (raw.length > 128) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
    return raw.map((value: string): number => WindowsField.number(value, 1));
  }
}

class WindowsEquip {
  equippedAvatarId?: number;
  weapon?: WindowsWeapon;
  reliquary?: WindowsRelic;
}

class WindowsItem {
  itemId: number = 0;
  guid?: string;
  isLocked: boolean = false;
  isMarked: boolean = false;
  material?: WindowsStack;
  furniture?: WindowsStack;
  equip?: WindowsEquip;
}

export class WindowsBackpack {
  readonly result: BackpackImport = new BackpackImport();
  private readonly kind: (id: number) => string;
  private guids: Set<string> = new Set<string>();
  private stacks: Set<string> = new Set<string>();
  private bytes: number = 0;

  constructor(kind: (id: number) => string) {
    this.kind = kind;
    this.result.source = 'Snap.Hutao.Remastered';
    this.result.documentJson = new BackpackArchive().documentJson;
    this.bytes = this.result.documentJson.length;
  }

  /** EF SQLite stores ulong as signed int64. Zero is the default for items without an instance GUID. */
  static guid(value: string): string {
    if (value === '0') { return ''; }
    if (!/^-?[1-9]\d{0,18}$/.test(value)) { throw new WindowsImportError(WindowsImportIssue.Data); }
    const signed: bigint = BigInt(value);
    if (BigInt.asIntN(64, signed) !== signed) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return BigInt.asUintN(64, signed).toString();
  }

  add(row: WindowsBagRow): void {
    const kind: string = this.kind(row.itemId);
    const raw: WindowsItem = new WindowsItem();
    raw.itemId = row.itemId;
    raw.isLocked = row.locked;
    raw.isMarked = row.marked;
    const guid: string = WindowsBackpack.guid(row.guid);
    if (guid) {
      if (this.guids.has(guid)) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
      this.guids.add(guid);
      raw.guid = guid;
    }
    if (kind === 'weapon' || kind === 'reliquary') {
      if (row.count > 1 || row.level < 1) { throw new WindowsImportError(WindowsImportIssue.Data); }
      const equip: WindowsEquip = new WindowsEquip();
      equip.equippedAvatarId = row.equipped;
      if (kind === 'weapon') {
        if (row.level > 90 || row.promote > 6 || row.refinement > 4 || row.main !== 0) {
          throw new WindowsImportError(WindowsImportIssue.Data);
        }
        equip.weapon = new WindowsWeapon(row);
        this.result.weaponCount++;
      } else {
        if (row.level > 21 || !row.main) { throw new WindowsImportError(WindowsImportIssue.Data); }
        equip.reliquary = new WindowsRelic(row);
        this.result.reliquaryCount++;
      }
      raw.equip = equip;
    } else if (kind === 'material' || kind === 'furniture') {
      if (row.level || row.main || row.refinement || row.promote || row.equipped) {
        throw new WindowsImportError(WindowsImportIssue.Data);
      }
      const key: string = `${kind}:${row.itemId}`;
      if (this.stacks.has(key)) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
      this.stacks.add(key);
      if (kind === 'material') { raw.material = new WindowsStack(row.count); this.result.materialCount++; }
      else { raw.furniture = new WindowsStack(row.count); this.result.furnitureCount++; }
    } else { throw new WindowsImportError(WindowsImportIssue.Metadata); }
    // The canonical projection contains only ASCII field names, flags and validated decimal numbers.
    const json: string = JSON.stringify(raw);
    const index: number = this.result.items.length;
    this.bytes += json.length + (index > 0 ? 1 : 0);
    if (this.bytes > UIIFCodec.MAX_FILE_BYTES || index >= UIIFCodec.MAX_ITEMS) {
      throw new WindowsImportError(WindowsImportIssue.TooLarge);
    }
    const item: BackpackItem = UIIFCodec.parseItem(json, index);
    this.result.items.push(item);
  }
}
