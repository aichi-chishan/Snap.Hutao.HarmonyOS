import { Logger } from '../common/Logger';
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
    const namedSlot: number = CharacterRelicDisplay.namedSlot(relic.posName);
    if (!relic.pos) { this.slot = namedSlot; }
    this.setId = ItemReferenceService.canonicalRelicSet(relic.setId, filters);
    this.setName = sets?.get(this.setId) || relic.setName;
    if ((namedSlot > 0 && namedSlot !== this.slot) || (relic.pos !== 0 && !this.slot) ||
      (relic.rarity !== 0 && !this.rarity)) {
      this.name = relic.name;
      this.setName = relic.setName;
    } else if (filters !== undefined) {
      if (reference !== undefined) { this.supplement(reference, filters, names, sets); }
      else if (this.canResolveSlot()) { this.resolveSlot(filters, names, sets); }
    }
    this.key = JSON.stringify([String(index), this.icon, this.name, String(this.rarity), String(this.slot),
      String(this.setId), this.setName]);
  }

  /** The final digit is part of the bundled file name. Never forward a URL or arbitrary file path. */
  static iconName(raw: string): string {
    const path: string = raw.trim().split(/[?#]/)[0];
    const name: string = path.substring(path.lastIndexOf('/') + 1).replace(/\.png$/i, '');
    return /^UI_RelicIcon_[0-9]+_[1-5]$/.test(name) ? name : '';
  }

  private static namedSlot(raw: string): number {
    switch (raw.trim()) {
      case '生之花': case 'Flower of Life': return 1;
      case '死之羽': case 'Plume of Death': return 2;
      case '时之沙': case 'Sands of Eon': return 3;
      case '空之杯': case 'Goblet of Eonothem': return 4;
      case '理之冠': case 'Circlet of Logos': return 5;
      default: return 0;
    }
  }

  canResolveSlot(): boolean {
    return !this.icon && this.slot > 0 && (this.setId > 0 || this.relic.setName.trim().length > 0);
  }

  needsSet(): boolean { return !this.setId || !this.setName || !this.slot; }
  needsReference(): boolean {
    return this.canResolveSlot() || (this.relic.id > 0 && (!this.name || !this.icon || !this.rarity || this.needsSet()));
  }

  private matchesSet(set: BackpackRelicFilterMeta, sets?: Map<number, string>): boolean {
    const name: string = this.relic.setName.trim();
    return (!this.setId || this.setId === set.setId) && (!this.slot || this.slot === set.equipType) &&
      (!name || name === set.setName || name === sets?.get(set.setId));
  }

  /** A set identifies artwork only together with a position. Never infer a missing rank or single-item ID. */
  private resolveSlot(filters: BackpackFilterMetadata, names?: Map<number, string>, sets?: Map<number, string>): void {
    const variants: BackpackReference[] = ItemReferenceService.relicCandidates(filters, this.setId,
      this.relic.setName.trim(), this.slot, sets);
    const piece: string = this.relic.name.trim();
    for (const candidate of variants) {
      if (candidate.rank < 1 || candidate.rank > 5 || (this.rarity && candidate.rank !== this.rarity)) { continue; }
      const set: BackpackRelicFilterMeta | undefined = filters.reliquaries[candidate.icon];
      if (set === undefined || !this.matchesSet(set, sets)) { continue; }
      let translated: string = '';
      let matches: boolean = !piece || piece === candidate.name;
      for (const id of candidate.ids) {
        const name: string = names?.get(id) ?? '';
        if (name) {
          if (!translated) { translated = name; }
          if (name === piece) { matches = true; translated = name; break; }
        }
      }
      if (!matches) { continue; }
      this.icon = candidate.icon;
      this.name = translated || this.relic.name || candidate.name;
      this.setId = set.setId;
      this.setName = sets?.get(set.setId) || this.relic.setName || set.setName;
      return;
    }
  }

  private supplement(reference: BackpackReference, filters: BackpackFilterMetadata, names?: Map<number, string>,
    sets?: Map<number, string>): void {
    const icon: string = CharacterRelicDisplay.iconName(reference.icon);
    const set: BackpackRelicFilterMeta | undefined = filters.reliquaries[icon];
    const recorded: string = this.relic.name.trim();
    const translated: string = names?.get(this.relic.id) ?? '';
    if (!icon || reference.rank < 1 || reference.rank > 5 || (this.icon && this.icon !== icon) ||
      (this.rarity && this.rarity !== reference.rank) || ItemReferenceService.conflictingRelicName(recorded, icon) ||
      (recorded && translated && recorded !== reference.name && recorded !== translated) ||
      (set !== undefined && !this.matchesSet(set, sets))) {
      // Localized names looked up from a contradictory ID must not replace the recorded identity either.
      this.name = this.relic.name;
      this.setName = this.relic.setName;
      return;
    }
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

  /** A complete localized snapshot needs no backpack tables. Only an unresolved set may need just the filters. */
  async show(relics: Reliquary[], localeVersion: number): Promise<void> {
    if (this.owner === relics && this.localeVersion === localeVersion) { return; }
    this.owner = relics;
    this.localeVersion = localeVersion;
    const ticket: number = ++this.ticket;
    this.rows = relics.map((item: Reliquary, index: number): CharacterRelicDisplay => new CharacterRelicDisplay(item, index));
    if (!this.rows.some((row: CharacterRelicDisplay): boolean => row.relic.id > 0 || row.canResolveSlot())) { return; }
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
    const lookup: boolean = localized.some((item: CharacterRelicDisplay): boolean => item.needsReference());
    const unlocalized = (item: CharacterRelicDisplay): boolean =>
      sets.size > 0 && item.setId > 0 && !sets.has(item.setId);
    const setLookup: boolean = localized.some(unlocalized);
    if (!lookup && !setLookup) {
      this.rows = localized;
      return;
    }
    try {
      const catalog: Map<string, BackpackReference> = lookup ? await ItemReferenceService.catalog() :
        new Map<string, BackpackReference>();
      if (!current()) { return; }
      const needsFilters: boolean = setLookup || localized.some((item: CharacterRelicDisplay): boolean =>
        item.canResolveSlot() || (item.needsReference() && catalog.has(`reliquary:${item.relic.id}`)));
      const filters: BackpackFilterMetadata | undefined = needsFilters ? await ItemReferenceService.getFilterMetadata() : undefined;
      if (!current()) { return; }
      const projected: CharacterRelicDisplay[] = localized.map((row: CharacterRelicDisplay, index: number): CharacterRelicDisplay =>
        row.needsReference() || unlocalized(row) ? new CharacterRelicDisplay(row.relic, index, names, sets,
          row.needsReference() ? catalog.get(`reliquary:${row.relic.id}`) : undefined, filters) : row);
      this.rows = projected;
      // Only aggregate diagnostic counts. No account, character, item identifiers or file URLs.
      const missing: CharacterRelicDisplay[] = projected.filter((row: CharacterRelicDisplay): boolean => !row.icon);
      if (missing.length > 0) {
        const known: number = missing.filter((row: CharacterRelicDisplay): boolean =>
          catalog.has(`reliquary:${row.relic.id}`)).length;
        const slots: number = missing.filter((row: CharacterRelicDisplay): boolean => row.canResolveSlot()).length;
        Logger.warn('CharacterRelics', `missing=${missing.length} knownIds=${known} usableSlots=${slots}`);
      }
    } catch (_) {
      if (current()) {
        this.owner = undefined;
        this.rows = localized;
        Logger.warn('CharacterRelics', 'local item reference unavailable');
      }
    }
  }
}
