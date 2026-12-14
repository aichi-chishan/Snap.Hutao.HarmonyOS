import { ApplicationStorageUsage } from '../service/ApplicationStorageUsage';
import { LibraryStatus } from '../model/LibraryManifest';
import { DownloadLibraryService } from '../service/DownloadLibraryService';
import { ExchangeDestination } from '../service/ExchangeDestination';

@Observed
export class DownloadLibraryViewModel {
  status: LibraryStatus = new LibraryStatus();
  exportEnabled: boolean = false;
  usage: ApplicationStorageUsage | undefined = undefined;
  private measurement: number = 0;
  private unsubscribe: (() => void) | undefined = undefined;
  private readonly library: DownloadLibraryService = DownloadLibraryService.getInstance();

  attach(): void {
    this.detach();
    this.exportEnabled = ExchangeDestination.enabled();
    this.unsubscribe = this.library.subscribe((status: LibraryStatus): void => { this.status = status; });
    this.library.start();
    this.measure();
  }

  async measure(): Promise<void> {
    if (!this.unsubscribe) { return; }
    const request: number = ++this.measurement;
    const usage: ApplicationStorageUsage | undefined = await ApplicationStorageUsage.read();
    if (request === this.measurement && this.unsubscribe !== undefined) { this.usage = usage; }
  }

  detach(): void { this.measurement++; this.unsubscribe?.(); this.unsubscribe = undefined; }
  refresh(): void {
    if (this.unsubscribe && !this.status.busy) { this.library.start(true); this.measure(); }
  }
  stop(): void { if (this.unsubscribe) { this.library.stop(); } }
  async manage(clear: boolean): Promise<void> {
    if (this.unsubscribe && !this.status.busy) { await this.library.manage(clear); this.measure(); }
  }

  chooseExport(enable: boolean): boolean {
    if (!this.unsubscribe || (enable && !this.status.shared)) { return false; }
    const saved: boolean = ExchangeDestination.select(enable);
    this.exportEnabled = ExchangeDestination.enabled();
    return saved;
  }

  size(bytes: number): string { return DownloadLibraryViewModel.formatSize(bytes); }

  static formatSize(bytes: number): string {
    if (bytes < 1024) { return bytes + ' B'; }
    if (bytes >= 1073741824) { return (bytes / 1073741824).toFixed(2) + ' GiB'; }
    return bytes < 1048576 ? (bytes / 1024).toFixed(1) + ' KiB' : (bytes / 1048576).toFixed(1) + ' MiB';
  }
}
