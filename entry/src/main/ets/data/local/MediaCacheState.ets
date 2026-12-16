/** A cancelled preview is distinct from a missing bundled file, which permits CDN fallback. */
export class MediaCacheClearedError extends Error {
  constructor() { super('媒体缓存已清理'); }
}

/** Shared by the cache producers and the settings sweep in this process. */
export class MediaCacheState {
  private static revision: number = 0;
  private static clearing: boolean = false;
  private static readonly writes: Set<Promise<boolean>> = new Set<Promise<boolean>>();

  static generation(): number { return MediaCacheState.revision; }

  static isCurrent(generation: number): boolean {
    return !MediaCacheState.clearing && generation === MediaCacheState.revision;
  }

  static check(generation: number): void {
    if (!MediaCacheState.isCurrent(generation)) { throw new MediaCacheClearedError(); }
  }

  /** Track only asynchronous local writes. A rename submitted before clear must finish before the sweep. */
  static async write(generation: number, publish: () => Promise<boolean>): Promise<boolean> {
    MediaCacheState.check(generation);
    const task: Promise<boolean> = publish();
    MediaCacheState.writes.add(task);
    try { return await task; }
    finally { MediaCacheState.writes.delete(task); }
  }

  static async beginClear(): Promise<void> {
    MediaCacheState.clearing = true;
    MediaCacheState.revision++;
    const pending: Promise<boolean>[] = Array.from(MediaCacheState.writes);
    if (pending.length > 0) {
      // Wait for every writer, including siblings of a failed write. Each producer handles its own failure.
      await Promise.all(pending.map((task: Promise<boolean>): Promise<boolean> => task.catch((): boolean => false)));
    }
  }

  static endClear(): void { MediaCacheState.clearing = false; }
}
