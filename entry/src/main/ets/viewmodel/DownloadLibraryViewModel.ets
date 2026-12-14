import { LibraryStatus } from '../model/LibraryManifest';
import { DownloadLibraryService } from '../service/DownloadLibraryService';
import { ExchangeDestination } from '../service/ExchangeDestination';

@Observed
export class DownloadLibraryViewModel {
  status: LibraryStatus = new LibraryStatus();
  exportEnabled: boolean = false;
  private unsubscribe: (() => void) | undefined = undefined;
  private readonly library: DownloadLibraryService = DownloadLibraryService.getInstance();

  attach(): void {
    this.detach();
    this.exportEnabled = ExchangeDestination.enabled();
    this.unsubscribe = this.library.subscribe((status: LibraryStatus): void => { this.status = status; });
    this.library.start();
  }

  detach(): void { this.unsubscribe?.(); this.unsubscribe = undefined; }
  refresh(): void { if (this.unsubscribe && !this.status.busy) { this.library.start(true); } }
  stop(): void { if (this.unsubscribe) { this.library.stop(); } }
  async manage(clear: boolean): Promise<void> {
    if (this.unsubscribe && !this.status.busy) { await this.library.manage(clear); }
  }

  chooseExport(enable: boolean): boolean {
    if (!this.unsubscribe || (enable && !this.status.shared)) { return false; }
    const saved: boolean = ExchangeDestination.select(enable);
    this.exportEnabled = ExchangeDestination.enabled();
    return saved;
  }

  size(bytes: number): string {
    if (bytes < 1024) { return bytes + ' B'; }
    return bytes < 1048576 ? (bytes / 1024).toFixed(1) + ' KiB' : (bytes / 1048576).toFixed(1) + ' MiB';
  }
}
