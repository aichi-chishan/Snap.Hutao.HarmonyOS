import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../common/AppContext';
import { CharacterConstellationCatalog } from '../model/CharacterConstellationCatalog';
import { AvatarWikiSkill, AvatarWikiSkillKind } from '../model/AvatarWikiSkill';
import { MetaSkill } from './WikiMetaService';
import { WikiTermCatalog, WikiTermFile, WikiTermSource, WikiTermTarget } from '../model/WikiTerm';

/** A small offline supplement from the same revision as the talent identity catalog. */
export class WikiTermService {
  private static pending: Promise<WikiTermFile> | undefined = undefined;

  static create(avatarId: number, locale: string, skills: AvatarWikiSkill[], talents: MetaSkill[]): WikiTermSource {
    const source: WikiTermSource = new WikiTermSource();
    source.avatarId = avatarId;
    source.locale = locale;
    for (const skill of skills) {
      const kind: string = skill.kind === AvatarWikiSkillKind.Inherent ? 'P' : 'S';
      const target: WikiTermTarget = new WikiTermTarget(kind + skill.id, skill.name, skill.description);
      target.groupId = skill.groupId;
      source.skills.push(target);
    }
    for (const talent of talents) {
      const target: WikiTermTarget = new WikiTermTarget('', talent.n, talent.linked ?? talent.d);
      target.canonical = talent.canonicalName || talent.n;
      target.icon = talent.i;
      source.talents.push(target);
    }
    return source;
  }

  static async load(): Promise<WikiTermFile> {
    if (WikiTermService.pending !== undefined) { return WikiTermService.pending; }
    const reading: Promise<WikiTermFile> = AppContextProvider.getResourceManager()
      .getRawFileContent('character/wiki_terms.json').then((bytes: Uint8Array): WikiTermFile =>
        WikiTermCatalog.parse(util.TextDecoder.create('utf-8').decodeToString(bytes), CharacterConstellationCatalog.REVISION));
    WikiTermService.pending = reading;
    try {
      return await reading;
    } catch (error) {
      if (WikiTermService.pending === reading) { WikiTermService.pending = undefined; }
      throw error as Error;
    }
  }
}
