import { GameDataService } from './GameDataService';
import { NameCardPictureService } from './NameCardPictureService';

/** The game-data snapshot belongs to the app. Desktop forms can only display packaged rawfiles. */
export class AppNameCardService {
  static updated(name: string): string {
    if (!/^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(name)) { return ''; }
    try { return GameDataService.getInstance().readIcon('NameCardPic', name); }
    catch (_) { return ''; }
  }

  static async resolve(picture: string): Promise<string> {
    const preview: string = await NameCardPictureService.resolve(picture);
    if (preview) { return preview; }
    return AppNameCardService.updated(picture) ? picture : '';
  }
}
