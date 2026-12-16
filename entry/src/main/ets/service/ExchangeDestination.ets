import { DownloadArea, DownloadDirectory, DownloadWorkspace } from '../data/local/DownloadWorkspace';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { JsonDocument } from '../data/local/JsonDocument';
import { DownloadLibraryService } from './DownloadLibraryService';

type ExportObserver = (selected: boolean, saving: boolean, receipt: string) => void;

/** Only explicit, non-credential exchange files can use the user-facing folder. */
export class ExchangeDestination {
  private static readonly KEY: string = 'storage.download.exchange.v1';
  private static readonly observers: Set<ExportObserver> = new Set<ExportObserver>();
  private static pending: boolean | undefined = undefined;
  private static revision: number = 0;
  private static latest: string = '';
  private static latestLocation: number = 0;

  static enabled(): boolean {
    // Preferences.putSync updates the memory view before flush settles. Never publish there in the meantime.
    if (ExchangeDestination.pending !== undefined) { return false; }
    try { return PreferencesStore.getBool(ExchangeDestination.KEY, false) === true; }
    catch (_) { return false; }
  }

  static subscribe(observer: ExportObserver): () => void {
    ExchangeDestination.observers.add(observer);
    const detach: () => void = DownloadWorkspace.onLocationChange((): void => ExchangeDestination.notify(observer));
    ExchangeDestination.notify(observer);
    return (): void => { detach(); ExchangeDestination.observers.delete(observer); };
  }

  private static notify(observer: ExportObserver): void {
    if (!ExchangeDestination.observers.has(observer)) { return; }
    const next: boolean | undefined = ExchangeDestination.pending;
    const location: number = DownloadWorkspace.exportLocation();
    const receipt: string = location !== 0 && location === ExchangeDestination.latestLocation ? ExchangeDestination.latest : '';
    try { observer(next ?? ExchangeDestination.enabled(), next !== undefined, receipt); }
    catch (_) { /* An unmounted panel must not interfere with other observers or a completed file. */ }
  }

  private static publish(): void {
    for (const observer of Array.from(ExchangeDestination.observers)) { ExchangeDestination.notify(observer); }
  }

  static async select(enabled: boolean): Promise<boolean> {
    if (ExchangeDestination.pending !== undefined) { return false; }
    ExchangeDestination.revision++;
    ExchangeDestination.pending = enabled;
    ExchangeDestination.publish();
    let saved: boolean = false;
    try { saved = await PreferencesStore.saveLocalChoice(ExchangeDestination.KEY, enabled); }
    catch (_) { saved = false; }
    ExchangeDestination.pending = undefined;
    const effective: boolean = ExchangeDestination.enabled();
    if (!effective) { ExchangeDestination.latest = ''; ExchangeDestination.latestLocation = 0; }
    ExchangeDestination.publish();
    return saved && effective === enabled;
  }

  static displayFolder(path: string): string {
    return path ? path + '/' + DownloadArea.EXPORT : '';
  }

  private static active(revision: number): boolean {
    return revision === ExchangeDestination.revision && ExchangeDestination.enabled();
  }

  /** A picker hint only. Do not choose a file or grant access to its contents. */
  static async initialFolder(): Promise<string> {
    if (!ExchangeDestination.enabled()) { return ''; }
    const revision: number = ExchangeDestination.revision;
    try {
      const directory: DownloadDirectory = await DownloadWorkspace.open();
      if (!ExchangeDestination.active(revision) || !DownloadWorkspace.isCurrent(directory)) { return ''; }
      const uri: string = await directory.exportFolderUri();
      return ExchangeDestination.active(revision) && DownloadWorkspace.isCurrent(directory) ? uri : '';
    } catch (_) { return ''; }
  }

  /** A non-empty name is a committed receipt. Never open a second picker after a successful move. */
  static async save(format: string, document: JsonDocument, current: () => boolean): Promise<string> {
    if (!ExchangeDestination.enabled() || !current()) { return ''; }
    if (format !== 'UIAF' && format !== 'UIGF' && format !== 'UIIF') { throw new Error('Unsupported format'); }
    const revision: number = ExchangeDestination.revision;
    let directory: DownloadDirectory;
    let receipt: string = '';
    try {
      directory = await DownloadWorkspace.open();
      receipt = await DownloadLibraryService.exportFile(format, document,
        (): boolean => current() && ExchangeDestination.active(revision), directory);
    } catch (_) { return ''; }
    if (ExchangeDestination.active(revision) && DownloadWorkspace.isCurrent(directory)) {
      ExchangeDestination.latest = receipt;
      ExchangeDestination.latestLocation = DownloadWorkspace.exportLocation();
      ExchangeDestination.publish();
    }
    return receipt.slice(receipt.lastIndexOf('/') + 1);
  }
}
