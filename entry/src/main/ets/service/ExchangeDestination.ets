import { DownloadWorkspace } from '../data/local/DownloadWorkspace';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { JsonDocument } from '../data/local/JsonDocument';
import { DownloadLibraryService } from './DownloadLibraryService';

/** A device-local opt-in for user-triggered, non-credential exchange files. Never used by full backups. */
export class ExchangeDestination {
  private static readonly KEY: string = 'storage.download.exchange.v1';

  static enabled(): boolean {
    try { return PreferencesStore.getBool(ExchangeDestination.KEY, false) === true; }
    catch (_) { return false; }
  }

  static select(enabled: boolean): boolean {
    try { PreferencesStore.setBool(ExchangeDestination.KEY, enabled); }
    catch (_) { return false; }
    return ExchangeDestination.enabled() === enabled;
  }

  /** A picker hint only. Do not choose a file or grant access to its contents. */
  static async initialFolder(): Promise<string> {
    if (!ExchangeDestination.enabled()) { return ''; }
    try {
      const directory = await DownloadWorkspace.open();
      const uri: string = await directory.exportFolderUri();
      return ExchangeDestination.enabled() ? uri : '';
    } catch (_) { return ''; }
  }

  static async save(format: string, document: JsonDocument, current: () => boolean): Promise<boolean> {
    if (!ExchangeDestination.enabled() || !current()) { return false; }
    if (format !== 'UIAF' && format !== 'UIGF' && format !== 'UIIF') { throw new Error('Unsupported format'); }
    try {
      await DownloadLibraryService.exportFile(format, document, (): boolean => current() && ExchangeDestination.enabled());
      return true;
    } catch (_) {
      // If download access is lost, preserve the existing user-selected file dialog.
      return false;
    }
  }
}
