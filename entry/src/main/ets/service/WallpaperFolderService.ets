import { fileShare } from '@kit.CoreFileKit';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { Logger } from '../common/Logger';

const TAG: string = 'WallpaperFolderService';

/** Only a picker-granted read permission is needed. Never modify files inside the chosen folder. */
export class WallpaperFolderService {
  private static saving: boolean = false;

  private static policy(uri: string): fileShare.PolicyInfo {
    const policy: fileShare.PolicyInfo = { uri: uri, operationMode: fileShare.OperationMode.READ_MODE };
    return policy;
  }

  private static async release(uri: string): Promise<void> {
    if (!uri.startsWith('file://') || !canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')) {
      return;
    }
    const policy: fileShare.PolicyInfo = WallpaperFolderService.policy(uri);
    try {
      const persisted: boolean[] = await fileShare.checkPersistentPermission([policy]);
      if (!persisted[0]) { return; }
      // The grant may not have been activated yet, especially after a cold start.
      try { await fileShare.deactivatePermission([policy]); } catch (_) {}
      await fileShare.revokePermission([policy]);
    } catch (_) { Logger.warn(TAG, 'could not release previous wallpaper folder grant'); }
  }

  /** An empty URI resets both the session selection and the saved selection. */
  static async select(uri: string): Promise<boolean> {
    if (WallpaperFolderService.saving) { throw new Error('正在保存壁纸目录'); }
    WallpaperFolderService.saving = true;
    try {
      const previous: string = PreferencesStore.getBackgroundFolderPath();
      let permanent: boolean = uri.length === 0;
      if (!permanent && canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')) {
        try {
          await fileShare.persistPermission([WallpaperFolderService.policy(uri)]);
          permanent = true;
        } catch (_) { Logger.warn(TAG, 'picker granted session-only access'); }
      }
      if (permanent) {
        const values: Record<string, string> = {};
        values[PreferencesStore.KEY_BG_FOLDER_PATH] = uri;
        try {
          await PreferencesStore.saveBackgroundSelection(values);
        } catch (error) {
          if (previous !== uri) { await WallpaperFolderService.release(uri); }
          throw error as Error;
        }
      }
      AppStorage.setOrCreate<string>('bgFolderPath', uri);
      if (permanent && previous !== uri) { await WallpaperFolderService.release(previous); }
      return permanent;
    } finally { WallpaperFolderService.saving = false; }
  }
}
