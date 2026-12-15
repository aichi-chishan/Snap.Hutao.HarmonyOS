import { CharacterConstellationReference } from '../model/CharacterConstellationCatalog';
import { CharacterDetail, Constellation } from '../model/CharacterData';
import { AppLocaleService } from '../service/AppLocaleService';
import { CharacterConstellationService } from '../service/CharacterConstellationService';
import { ResolvedAvatarConstellation, SkillLevelService } from '../service/SkillLevelService';
import { MetaSkill, WikiMetaService } from '../service/WikiMetaService';

export class CharacterNameCardConstellation {
  avatarId: number = 0;
  detailRevision: number = 0;
  localeRevision: number = 0;
  id: number = 0;
  pos: number = 0;
  name: string = '';
  icon: string = '';
  active: boolean = false;
  known: boolean = false;
  description: string = '';
  specialDescription: string = '';
}

/** The name card, expanded list and sheet share one projection of an immutable page snapshot. */
class CharacterConstellationProjection {
  detail: CharacterDetail | undefined = undefined;
  metadata: MetaSkill[] | undefined = undefined;
  key: string = '';
  rows: CharacterNameCardConstellation[] = [];
}

/** Only the account-independent reference loads asynchronously. Resolve each row from the current snapshot. */
@Observed
export class CharacterConstellationViewModel {
  private catalog: Record<string, CharacterConstellationReference[]> | undefined = undefined;
  private projection: CharacterConstellationProjection = new CharacterConstellationProjection();
  private revision: number = 0;
  loading: boolean = false;
  failed: boolean = false;

  ready(): boolean { return this.catalog !== undefined; }

  releaseRows(): void { this.projection = new CharacterConstellationProjection(); }

  invalidate(): void {
    this.revision++;
    this.releaseRows();
    this.loading = false;
    this.failed = false;
  }

  async load(): Promise<void> {
    if (this.catalog !== undefined || this.loading) { return; }
    const owner: number = ++this.revision;
    this.loading = true;
    this.failed = false;
    try {
      const catalog: Record<string, CharacterConstellationReference[]> = await CharacterConstellationService.load();
      if (owner === this.revision) { this.catalog = catalog; }
    } catch (_) {
      if (owner === this.revision) { this.failed = true; }
    } finally {
      if (owner === this.revision) { this.loading = false; }
    }
  }

  rows(detail: CharacterDetail, metadata: MetaSkill[] | undefined, detailRevision: number,
    localeRevision: number, source: string = ''): CharacterNameCardConstellation[] {
    const cache: CharacterConstellationProjection = this.projection;
    const locale: string = AppLocaleService.current();
    const key: string = `${source}:${detailRevision}:${localeRevision}:${locale}:${this.ready()}`;
    if (cache.key === key && cache.detail === detail && cache.metadata === metadata) { return cache.rows; }
    const rows: CharacterNameCardConstellation[] = this.buildRows(detail, metadata ?? [], detailRevision, localeRevision, locale);
    cache.detail = detail;
    cache.metadata = metadata;
    cache.key = key;
    cache.rows = rows;
    return rows;
  }

  private buildRows(detail: CharacterDetail, metadata: MetaSkill[], detailRevision: number, localeRevision: number,
    locale: string): CharacterNameCardConstellation[] {
    const states: ResolvedAvatarConstellation[] = SkillLevelService.constellationStates(detail);
    const result: CharacterNameCardConstellation[] = [];
    if (states.length === 0) {
      // Unknown depots (including Traveler) may still have their own explicit game-record text.
      // Never borrow a different depot's IDs, positions or effects.
      for (const cell of detail.constellations) {
        if (!Number.isInteger(cell.pos) || cell.pos < 1 || cell.pos > 6 ||
          detail.constellations.filter((other: Constellation): boolean => other.pos === cell.pos).length !== 1) { continue; }
        const row: CharacterNameCardConstellation = this.snapshot(detail.id, detailRevision, localeRevision, cell);
        row.known = cell.activationKnown;
        row.active = row.known && cell.isActived;
        result.push(row);
      }
      return result.sort((a: CharacterNameCardConstellation, b: CharacterNameCardConstellation): number => a.pos - b.pos);
    }
    const references: CharacterConstellationReference[] = this.catalog?.[String(detail.id)] ?? [];
    for (const state of states) {
      const matches: Constellation[] = detail.constellations.filter((cell: Constellation): boolean => cell.id === state.id);
      const cell: Constellation | undefined = matches.length === 1 ? matches[0] : undefined;
      const ref: CharacterConstellationReference | undefined = references.find(
        (entry: CharacterConstellationReference): boolean => entry.id === state.id);
      const row: CharacterNameCardConstellation = this.snapshot(detail.id, detailRevision, localeRevision,
        ref && cell?.name && cell.name !== ref.name ? undefined : cell);
      row.id = state.id;
      row.pos = state.pos;
      row.known = state.state >= 0;
      row.active = state.state === 1;
      if (ref !== undefined) {
        const meta: MetaSkill | undefined = metadata.find((entry: MetaSkill): boolean =>
          entry.i === ref.icon && (entry.canonicalName || entry.n) === ref.name);
        row.name = meta?.n || ref.name;
        row.icon = ref.icon;
        if (meta !== undefined) {
          row.description = WikiMetaService.cleanText(meta.d || row.description);
          row.specialDescription = WikiMetaService.cleanText(ref.special?.[locale] ?? '');
        }
      }
      result.push(row);
    }
    return result;
  }

  private snapshot(avatarId: number, detailRevision: number, localeRevision: number,
    cell: Constellation | undefined): CharacterNameCardConstellation {
    const row: CharacterNameCardConstellation = new CharacterNameCardConstellation();
    row.avatarId = avatarId;
    row.detailRevision = detailRevision;
    row.localeRevision = localeRevision;
    if (cell !== undefined) {
      row.id = cell.id;
      row.pos = cell.pos;
      row.name = cell.name;
      row.icon = cell.icon;
      row.description = WikiMetaService.cleanText(cell.effect);
    }
    return row;
  }
}
