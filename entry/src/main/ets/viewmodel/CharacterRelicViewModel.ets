import { Logger } from '../common/Logger';
import { Reliquary } from '../model/CharacterData';
import { BackpackFilterMetadata, BackpackReference, ItemReferenceService } from '../service/ItemReferenceService';
import { LocalizedGameDataService } from '../service/LocalizedGameDataService';
import { CharacterRelicDisplay } from '../service/CharacterRelicDisplay';

export { CharacterRelicDisplay } from '../service/CharacterRelicDisplay';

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
