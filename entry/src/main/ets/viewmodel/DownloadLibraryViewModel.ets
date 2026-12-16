import { ApplicationStorageUsage } from '../service/ApplicationStorageUsage';
import { LibraryAction, LibraryPack, LibraryStatus, LibraryTotals } from '../model/LibraryManifest';
import { DownloadLibraryService } from '../service/DownloadLibraryService';
import { ExchangeDestination } from '../service/ExchangeDestination';

export { LibraryAction, LibraryPack };

@Observed
export class DownloadLibraryViewModel {
  status: LibraryStatus = new LibraryStatus();
  exportEnabled: boolean = false;
  exportSaving: boolean = false;
  private exportReceipt: string = '';
  private unobserveExport: (() => void) | undefined = undefined;
  usage: ApplicationStorageUsage | undefined = undefined;
  private measurement: number = 0;
  private usageVisible: boolean = false;
  private unsubscribe: (() => void) | undefined = undefined;
  private readonly library: DownloadLibraryService = DownloadLibraryService.getInstance();

  attach(includeUsage: boolean = true): void {
    this.detach();
    this.unobserveExport = ExchangeDestination.subscribe((enabled: boolean, saving: boolean, receipt: string): void => {
      this.exportEnabled = enabled;
      this.exportSaving = saving;
      this.exportReceipt = receipt;
    });
    this.unsubscribe = this.library.subscribe((status: LibraryStatus): void => { this.status = status; });
    this.library.start();
    this.setUsageVisible(includeUsage);
  }

  /** Scrolling away invalidates pending statistics only. Downloads retain their subscription. */
  setUsageVisible(visible: boolean): void {
    if (this.usageVisible === visible) { return; }
    this.usageVisible = visible;
    if (visible) { this.measure(); } else { this.measurement++; }
  }

  async measure(): Promise<void> {
    if (!this.unsubscribe || !this.usageVisible) { return; }
    const request: number = ++this.measurement;
    const usage: ApplicationStorageUsage | undefined = await ApplicationStorageUsage.read();
    if (request === this.measurement && this.unsubscribe !== undefined) { this.usage = usage; }
  }

  detach(): void {
    this.usageVisible = false;
    this.measurement++;
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unobserveExport?.();
    this.unobserveExport = undefined;
  }
  refresh(): void {
    if (this.unsubscribe && !this.status.locked()) { this.library.start(true); this.measure(); }
  }
  retryUnavailable(): void {
    if (this.status.phase === 'unavailable') { this.refresh(); }
  }
  stop(): void { if (this.unsubscribe) { this.library.stop(); } }
  selected(): LibraryTotals { return this.status.totals(this.status.pack); }

  async selectPack(pack: LibraryPack): Promise<boolean> {
    return this.unsubscribe !== undefined && await this.library.selectPack(pack);
  }

  async selectOnDemand(enable: boolean): Promise<boolean> {
    return this.unsubscribe !== undefined && await this.library.selectOnDemand(enable);
  }

  async manage(action: LibraryAction, revision: number): Promise<boolean> {
    if (action === LibraryAction.REMOVE_OFFLINE || action === LibraryAction.MOVE_PRIVATE || !this.unsubscribe || this.status.locked() ||
      this.status.revision !== revision || !this.status.total) { return false; }
    if (action === LibraryAction.CLEAR_CACHE ? this.status.cacheCount === 0 :
      action === LibraryAction.VERIFY ? this.selected().savedCount === 0 : this.selected().total === 0) { return false; }
    await this.library.manage(action, revision);
    if (this.usage !== undefined) { this.measure(); }
    return true;
  }

  async removeOffline(active: () => boolean, confirm: (count: number, bytes: number) => Promise<boolean>): Promise<boolean> {
    const owner: (() => void) | undefined = this.unsubscribe;
    if (!owner || !active() || this.status.locked() || !this.selected().savedCount) { return false; }
    const current = (): boolean => this.unsubscribe === owner && active();
    const reviewed: boolean = await this.library.removeOffline(this.status.revision, current, confirm);
    if (current() && this.usage !== undefined) { this.measure(); }
    return reviewed;
  }

  async movePrivate(active: () => boolean, confirm: (count: number, bytes: number) => Promise<boolean>): Promise<boolean> {
    const owner: (() => void) | undefined = this.unsubscribe;
    if (!owner || !this.status.shared || !active() || this.status.locked() || !this.selected().privateCount) { return false; }
    const current = (): boolean => this.unsubscribe === owner && active();
    const reviewed: boolean = await this.library.movePrivate(this.status.revision, current, confirm);
    if (current() && this.usage !== undefined) { this.measure(); }
    return reviewed;
  }

  async chooseExport(enable: boolean): Promise<boolean> {
    if (!this.unsubscribe || this.exportSaving || (enable && !this.status.shared)) { return false; }
    if (this.exportEnabled === enable) { return true; }
    return ExchangeDestination.select(enable);
  }

  exportFolder(): string {
    if (!this.exportEnabled || this.exportSaving || !this.status.shared || this.status.phase === 'opening') { return ''; }
    return ExchangeDestination.displayFolder(this.status.path);
  }

  latestExport(): string {
    const folder: string = this.exportFolder();
    return folder && this.exportReceipt.startsWith(folder + '/') ? this.exportReceipt : '';
  }

  size(bytes: number): string { return DownloadLibraryViewModel.formatSize(bytes); }

  static formatSize(bytes: number): string {
    if (bytes < 1024) { return bytes + ' B'; }
    if (bytes >= 1073741824) { return (bytes / 1073741824).toFixed(2) + ' GiB'; }
    return bytes < 1048576 ? (bytes / 1024).toFixed(1) + ' KiB' : (bytes / 1048576).toFixed(1) + ' MiB';
  }
}
