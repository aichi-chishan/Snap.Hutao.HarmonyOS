import { AvatarSkillCatalog } from './AvatarSkillReference';
import { LocalePolicy } from './LocalePolicy';

export interface CharacterConstellationReference {
  id: number;
  /** Canonical name and icon join the localized compact metadata, which has no constellation ID. */
  name: string;
  icon: string;
  special?: Record<string, string>;
}

interface CharacterConstellationFile {
  schema: number;
  upstreamRevision: string;
  avatars: Record<string, CharacterConstellationReference[]>;
}

/** Independent bundled supplement. Never join a different skill catalog by array position alone. */
export class CharacterConstellationCatalog {
  static readonly REVISION: string = 'fb3e2692579495c6b181403da01fde1e5b8f9193';

  static parse(text: string): Record<string, CharacterConstellationReference[]> {
    const file: CharacterConstellationFile = JSON.parse(text) as CharacterConstellationFile;
    if (file === null || file.schema !== 1 || file.upstreamRevision !== CharacterConstellationCatalog.REVISION ||
      !file.avatars || typeof file.avatars !== 'object' || Array.isArray(file.avatars) ||
      Object.keys(file.avatars).length !== AvatarSkillCatalog.profiles.length) {
      throw new Error('Invalid constellation catalog');
    }
    const locales: string[] = LocalePolicy.locales();
    for (const profile of AvatarSkillCatalog.profiles) {
      const entries: CharacterConstellationReference[] = file.avatars[String(profile.avatarId)];
      if (!Array.isArray(entries) || entries.length !== profile.constellations.length) {
        throw new Error('Invalid constellation list');
      }
      for (let i: number = 0; i < entries.length; i++) {
        const entry: CharacterConstellationReference = entries[i];
        if (!entry || entry.id !== profile.constellations[i].id || typeof entry.name !== 'string' ||
          !entry.name || typeof entry.icon !== 'string' || !/^UI_Talent_[A-Za-z0-9_]+$/.test(entry.icon)) {
          throw new Error('Invalid constellation identity');
        }
        const special: Record<string, string> | undefined = entry.special;
        if (special !== undefined && (!special || typeof special !== 'object' || Array.isArray(special) ||
          Object.keys(special).length !== locales.length ||
          locales.some((locale: string): boolean => typeof special[locale] !== 'string' || !special[locale].trim()))) {
          throw new Error('Invalid constellation special description');
        }
      }
    }
    return file.avatars;
  }
}
