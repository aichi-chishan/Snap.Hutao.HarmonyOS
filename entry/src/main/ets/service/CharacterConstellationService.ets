import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../common/AppContext';
import { CharacterConstellationCatalog, CharacterConstellationReference } from '../model/CharacterConstellationCatalog';

/** The supplement contains no account state and is shared by all languages and character snapshots. */
export class CharacterConstellationService {
  private static pending: Promise<Record<string, CharacterConstellationReference[]>> | undefined = undefined;

  static async load(): Promise<Record<string, CharacterConstellationReference[]>> {
    if (CharacterConstellationService.pending !== undefined) { return CharacterConstellationService.pending; }
    try {
      const read: Promise<Uint8Array> = AppContextProvider.getResourceManager().getRawFileContent('character/constellations.json');
      CharacterConstellationService.pending = read.then((bytes: Uint8Array): Record<string, CharacterConstellationReference[]> =>
        CharacterConstellationCatalog.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)));
      return await CharacterConstellationService.pending;
    } catch (error) {
      // Evict failed reads and invalid catalogs so the sheet's retry issues a fresh request.
      CharacterConstellationService.pending = undefined;
      throw error as Error;
    }
  }
}
