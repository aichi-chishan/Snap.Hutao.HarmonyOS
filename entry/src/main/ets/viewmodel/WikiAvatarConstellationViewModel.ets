import { CharacterConstellationReference } from '../model/CharacterConstellationCatalog';
import { CharacterConstellationService } from '../service/CharacterConstellationService';
import { MetaSkill, WikiMetaService } from '../service/WikiMetaService';

/** Wiki details never depend on a game-record snapshot. The catalog is shared across all languages. */
@Observed
export class WikiAvatarConstellationViewModel {
  private catalog: Record<string, CharacterConstellationReference[]> | undefined = undefined;
  private revision: number = 0;
  loading: boolean = false;
  failed: boolean = false;

  invalidate(): void {
    this.revision++;
    this.loading = false;
    this.failed = false;
  }

  async load(): Promise<void> {
    if (this.catalog !== undefined || this.loading) { return; }
    const request: number = ++this.revision;
    this.loading = true;
    this.failed = false;
    try {
      const catalog: Record<string, CharacterConstellationReference[]> = await CharacterConstellationService.load();
      if (request === this.revision) { this.catalog = catalog; }
    } catch (_) {
      if (request === this.revision) { this.failed = true; }
    } finally {
      if (request === this.revision) { this.loading = false; }
    }
  }

  /** Join at display time so a late catalog read cannot publish the previous selection or language. */
  specialDescription(avatarId: number, index: number, talent: MetaSkill | undefined, locale: string): string {
    return WikiMetaService.cleanText(this.rawSpecial(avatarId, index, talent, locale));
  }

  rawSpecial(avatarId: number, index: number, talent: MetaSkill | undefined, locale: string): string {
    const ref: CharacterConstellationReference | undefined = this.catalog?.[String(avatarId)]?.[index];
    if (ref === undefined || talent === undefined || ref.icon !== talent.i ||
      ref.name !== (talent.canonicalName || talent.n)) { return ''; }
    return ref.special?.[locale] ?? '';
  }
}
