import { storageStatistics } from '@kit.CoreFileKit';

/** The system data figure already contains cache bytes. Public download files are shown separately. */
export class ApplicationStorageUsage {
  readonly app: number;
  readonly data: number;
  readonly cache: number;
  readonly total: number;

  private constructor(app: number, data: number, cache: number) {
    this.app = app;
    this.data = data;
    this.cache = cache;
    this.total = app + data;
  }

  static async read(): Promise<ApplicationStorageUsage | undefined> {
    try {
      const stats: storageStatistics.BundleStats = await storageStatistics.getCurrentBundleStats();
      if (!Number.isSafeInteger(stats.appSize) || !Number.isSafeInteger(stats.dataSize) ||
        !Number.isSafeInteger(stats.cacheSize) || stats.appSize < 0 || stats.dataSize < 0 ||
        stats.cacheSize < 0 || stats.cacheSize > stats.dataSize || !Number.isSafeInteger(stats.appSize + stats.dataSize)) {
        return undefined;
      }
      return new ApplicationStorageUsage(stats.appSize, stats.dataSize, stats.cacheSize);
    } catch (_) { return undefined; }
  }
}
