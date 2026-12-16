import { UIContext } from '@kit.ArkUI';
import { UiSurface } from '../common/UiSurface';
import { WishHistoryWikiParams } from '../model/WishHistory';

/** 周历按元数据 ID 打开图鉴，避免本地化名称或同名角色造成误选。 */
export async function openCalendarWiki(context: UIContext, id: number, avatar: boolean,
  attached: () => boolean): Promise<void> {
  if (!attached() || !Number.isSafeInteger(id) || id <= 0) { return; }
  const params: WishHistoryWikiParams = { itemId: id };
  const url: string = avatar ? 'pages/WikiAvatarPage' : 'pages/WikiWeaponPage';
  try {
    await context.getRouter().pushUrl({ url: url, params: params });
  } catch (_) {
    if (!attached()) { return; }
    try {
      context.getPromptAction().showToast({ message: $r('app.string.ui_open_failed'), systemMaterial: UiSurface.dialogMaterial() });
    } catch (_) {
      // 窗口退出时提示可能已不可用。
    }
  }
}
