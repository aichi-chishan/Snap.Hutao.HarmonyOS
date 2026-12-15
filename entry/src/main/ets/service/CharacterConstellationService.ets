import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../common/AppContext';
import { CharacterConstellationCatalog, CharacterConstellationReference } from '../model/CharacterConstellationCatalog';

/** The supplement contains no account state and is shared by all languages and character snapshots. */
export class CharacterConstellationService {
  private static pending: Promise<Record<string, CharacterConstellationReference[]>> | undefined = undefined;

  static load(): Promise<Record<string, CharacterConstellationReference[]>> {
    if (CharacterConstellationService.pending === undefined) {
      CharacterConstellationService.pending = CharacterConstellationService.read()
        .catch((error: Error): Record<string, CharacterConstellationReference[]> => {
          CharacterConstellationService.pending = undefined;
          throw error;
        });
    }
    return CharacterConstellationService.pending;
  }

  private static async read(): Promise<Record<string, CharacterConstellationReference[]>> {
    const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent('character/constellations.json');
    return CharacterConstellationCatalog.parse(util.TextDecoder.create('utf-8').decodeToString(bytes));
  }
}
