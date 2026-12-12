import { AppContextProvider } from '../common/AppContext';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { WikiAvatarMeta, WikiMetaService } from './WikiMetaService';

/** 桌面卡片只接受随包 NameCardPic 文件名，切换语言不改变已选图片。 */
export class DailyCardBackground {
  readonly avatarId: number;
  readonly name: string;
  readonly icon: string;
  readonly picture: string;
  readonly search: string;

  constructor(avatar: WikiAvatarMeta) {
    this.avatarId = avatar.id;
    this.name = avatar.name;
    this.icon = avatar.icon;
    this.picture = avatar.nameCardPic;
    const alias: string = avatar.nameCardPic.replace(/^UI_NameCardPic_/, '').replace(/_P$/, '');
    const iconName: string = avatar.icon.replace(/^UI_AvatarIcon_/, '');
    this.search = `${avatar.name}\n${avatar.canonicalName}\n${alias}\n${iconName}\n${avatar.id}`.toLowerCase();
  }
}

export class DailyCardBackgroundService {
  private static files: Promise<Set<string>> | undefined = undefined;
  private static saving: boolean = false;

  private static bundled(): Promise<Set<string>> {
    if (DailyCardBackgroundService.files === undefined) {
      DailyCardBackgroundService.files = DailyCardBackgroundService.readFiles().catch((error: Error): Set<string> => {
        DailyCardBackgroundService.files = undefined;
        throw error;
      });
    }
    return DailyCardBackgroundService.files;
  }

  private static async readFiles(): Promise<Set<string>> {
    const files: string[] = await AppContextProvider.getResourceManager().getRawFileList('icons/NameCardPic');
    const pictures: Set<string> = new Set<string>();
    for (const file of files) {
      const name: string = file.replace(/^icons\/NameCardPic\//, '');
      if (/^UI_NameCardPic_[A-Za-z0-9_-]+_P\.png$/.test(name)) { pictures.add(name.slice(0, -4)); }
    }
    if (pictures.size === 0) { throw new Error('没有可用的名片图片'); }
    return pictures;
  }

  /** 卡片进程只校验文件目录，无需加载角色、账号或语言表。 */
  static async current(): Promise<string> {
    try {
      const picture: string = PreferencesStore.getString(PreferencesStore.KEY_DAILY_CARD_BACKGROUND, '');
      if (!picture) { return ''; }
      return (await DailyCardBackgroundService.bundled()).has(picture) ? picture : '';
    } catch (_) { return ''; }
  }

  static async choices(): Promise<DailyCardBackground[]> {
    const pictures: Set<string> = await DailyCardBackgroundService.bundled();
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars();
    const rows: DailyCardBackground[] = [];
    for (const avatar of avatars) {
      if (pictures.has(avatar.nameCardPic)) { rows.push(new DailyCardBackground(avatar)); }
    }
    if (rows.length === 0) { throw new Error('无法读取角色名片'); }
    return rows.sort((a: DailyCardBackground, b: DailyCardBackground): number =>
      a.name.localeCompare(b.name) || a.avatarId - b.avatarId);
  }

  static async save(picture: string): Promise<void> {
    if (DailyCardBackgroundService.saving) { throw new Error('正在保存桌面卡片背景'); }
    DailyCardBackgroundService.saving = true;
    try {
      if (picture.length > 0 && !(await DailyCardBackgroundService.bundled()).has(picture)) {
        throw new Error('名片图片不可用');
      }
      await PreferencesStore.saveDailyCardBackground(picture);
    } finally { DailyCardBackgroundService.saving = false; }
  }
}
