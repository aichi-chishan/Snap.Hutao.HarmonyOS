import { Reliquary } from '../model/CharacterData';
import { BackpackFilterMetadata, BackpackReference, BackpackRelicFilterMeta, ItemReferenceService } from '../service/ItemReferenceService';
import { LocalizedGameDataService } from '../service/LocalizedGameDataService';

/** Keep the original properties and score inputs untouched, including incomplete offline records. */
export class CharacterRelicDisplay {
  readonly relic: Reliquary;
  readonly key: string;
  icon: string;
  name: string;
  rarity: number;
  setName: string;
  setId: number;
  slot: number;

  constructor(relic: Reliquary, index: number, names?: Map<number, string>, sets?: Map<number, string>,
    reference?: BackpackReference, filters?: BackpackFilterMetadata) {
    this.relic = relic;
    this.icon = CharacterRelicDisplay.iconName(relic.icon);
    this.name = names?.get(relic.id) || relic.name;
    this.rarity = Number.isInteger(relic.rarity) && relic.rarity >= 1 && relic.rarity <= 5 ? relic.rarity : 0;
    this.slot = Number.isInteger(relic.pos) && relic.pos >= 1 && relic.pos <= 5 ? relic.pos : 0;
    this.setId = relic.setId;
    this.setName = sets?.get(this.setId) || relic.setName;
    if (reference !== undefined) { this.supplement(reference, filters, sets); }
    this.key = JSON.stringify([String(index), this.icon, this.name, String(this.rarity), String(this.slot),
      String(this.setId), this.setName]);
  }

  /** The final digit is part of the bundled file name. Never forward a URL or arbitrary file path. */
  static iconName(raw: string): string {
    const path: string = raw.trim().split(/[?#]/)[0];
    const name: string = path.substring(path.lastIndexOf('/') + 1).replace(/\.png$/i, '');
    return /^UI_RelicIcon_[0-9]+_[1-5]$/.test(name) ? name : '';
  }

  needsSet(): boolean { return !this.setId || !this.setName || !this.slot; }
  needsReference(): boolean {
    return this.relic.id > 0 && (!this.name || !this.icon || !this.rarity || this.needsSet());
  }

  private supplement(reference: BackpackReference, filters?: BackpackFilterMetadata, sets?: Map<number, string>): void {
    const icon: string = CharacterRelicDisplay.iconName(reference.icon);
    const set: BackpackRelicFilterMeta | undefined = filters?.reliquaries[icon];
    if (!icon || reference.rank < 1 || reference.rank > 5 || (this.icon && this.icon !== icon) ||
      (this.rarity && this.rarity !== reference.rank) || (set !== undefined &&
      ((this.setId && this.setId !== set.setId) || (this.slot && this.slot !== set.equipType)))) { return; }
    this.icon = icon;
    this.name = this.name || reference.name;
    this.rarity = this.rarity || reference.rank;
    if (set !== undefined) {
      this.slot = this.slot || set.equipType;
      this.setId = this.setId || set.setId;
      this.setName = sets?.get(this.setId) || this.setName || set.setName;
    }
  }
}

@Observed
export class CharacterRelicViewModel {
  rows: CharacterRelicDisplay[] = [];
  private ticket: number = 0;
  private owner: Reliquary[] | undefined = undefined;
  private localeVersion: number = -1;

  release(): void {
    this.ticket++;
    this.owner = undefined;
    if (this.rows.length > 0) { this.rows = []; }
  }

  /** Called only when the detail pane is visible. A complete snapshot needs no backpack tables. */
  async show(relics: Reliquary[], localeVersion: number): Promise<void> {
    if (this.owner === relics && this.localeVersion === localeVersion) { return; }
    this.owner = relics;
    this.localeVersion = localeVersion;
    const ticket: number = ++this.ticket;
    this.rows = relics.map((item: Reliquary, index: number): CharacterRelicDisplay => new CharacterRelicDisplay(item, index));
    if (!relics.some((item: Reliquary): boolean => item.id > 0)) { return; }
    const locale: string = LocalizedGameDataService.current();
    const current = (): boolean => ticket === this.ticket && locale === LocalizedGameDataService.current();
    const names: Map<number, string> = await LocalizedGameDataService.names('Reliquary.json', locale)
      .catch((): Map<number, string> => new Map<number, string>());
    if (!current()) { return; }
    const sets: Map<number, string> = await LocalizedGameDataService.names('ReliquarySet.json', locale)
      .catch((): Map<number, string> => new Map<number, string>());
    if (!current()) { return; }
    const localized: CharacterRelicDisplay[] = relics.map((item: Reliquary, index: number): CharacterRelicDisplay =>
      new CharacterRelicDisplay(item, index, names, sets));
    if (!localized.some((item: CharacterRelicDisplay): boolean => item.needsReference())) {
      this.rows = localized;
      return;
    }
    try {
      const catalog: Map<string, BackpackReference> = await ItemReferenceService.catalog();
      if (!current()) { return; }
      const needsFilters: boolean = localized.some((item: CharacterRelicDisplay): boolean =>
        item.needsReference() && catalog.has(`reliquary:${item.relic.id}`));
      const filters: BackpackFilterMetadata | undefined = needsFilters ? await ItemReferenceService.getFilterMetadata() : undefined;
      if (!current()) { return; }
      this.rows = relics.map((item: Reliquary, index: number): CharacterRelicDisplay =>
        new CharacterRelicDisplay(item, index, names, sets, catalog.get(`reliquary:${item.id}`), filters));
    } catch (_) {
      if (current()) { this.owner = undefined; this.rows = localized; }
    }
  }
}
