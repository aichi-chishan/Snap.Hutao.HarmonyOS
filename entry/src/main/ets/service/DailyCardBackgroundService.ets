import { NameCardPictureService } from './NameCardPictureService';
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
  private static saving: boolean = false;

  /** 卡片进程只校验文件目录，无需加载角色、账号或语言表。 */
  static async current(): Promise<string> {
    try {
      const picture: string = PreferencesStore.getString(PreferencesStore.KEY_DAILY_CARD_BACKGROUND, '');
      return NameCardPictureService.resolve(picture);
    } catch (_) { return ''; }
  }

  static async choices(): Promise<DailyCardBackground[]> {
    const pictures: Set<string> = await NameCardPictureService.bundled();
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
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
      if (picture.length > 0 && !(await NameCardPictureService.bundled()).has(picture)) {
        throw new Error('名片图片不可用');
      }
      await PreferencesStore.saveDailyCardBackground(picture);
    } finally { DailyCardBackgroundService.saving = false; }
  }
}
