import { GameDataService } from './GameDataService';
import { AppContextProvider } from '../common/AppContext';

/** NameCardPic is optional metadata. Only images installed with this application may be used as rawfile paths. */
export class NameCardPictureService {
  private static files: Promise<Set<string>> | undefined = undefined;
  private static previews: Set<string> = new Set<string>();

  static hasPreview(name: string): boolean { return NameCardPictureService.previews.has(name); }

  static updated(name: string): string {
    if (!/^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(name)) { return ''; }
    try { return GameDataService.getInstance().readIcon('NameCardPic', name); }
    catch (_) { return ''; }
  }

  static bundled(): Promise<Set<string>> {
    if (NameCardPictureService.files === undefined) {
      NameCardPictureService.files = NameCardPictureService.readFiles().catch((error: Error): Set<string> => {
        NameCardPictureService.files = undefined;
        throw error;
      });
    }
    return NameCardPictureService.files;
  }

  private static async readFiles(): Promise<Set<string>> {
    const files: string[] = await AppContextProvider.getResourceManager().getRawFileList('icons/NameCardPic');
    const pictures: Set<string> = new Set<string>();
    for (const file of files) {
      const name: string = file.replace(/^icons\/NameCardPic\//, '');
      if (/^UI_NameCardPic_[A-Za-z0-9_-]+_P\.png$/.test(name)) { pictures.add(name.slice(0, -4)); }
    }
    if (pictures.size === 0) { throw new Error('没有可用的名片图片'); }
    NameCardPictureService.previews = pictures;
    return pictures;
  }

  /** Widgets require a packaged rawfile. Only in-app callers may opt into a verified snapshot. */
  static async resolve(picture: string, inApp: boolean = false): Promise<string> {
    if (!/^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(picture)) { return ''; }
    try {
      if ((await NameCardPictureService.bundled()).has(picture)) { return picture; }
    } catch (_) { /* A verified update can be displayed without a bundled preview. */ }
    return inApp && NameCardPictureService.updated(picture) ? picture : '';
  }
}
