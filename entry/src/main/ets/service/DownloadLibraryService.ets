import { LibraryImage, LibraryManifest, LibraryStatus } from '../model/LibraryManifest';
import { DownloadArea, DownloadDirectory, DownloadWorkspace } from '../data/local/DownloadWorkspace';
import { LibraryImageSource } from '../data/remote/LibraryImageSource';
import { JsonDocument } from '../data/local/JsonDocument';

class ImageRequest {
  readonly owners: (() => boolean)[];
  readonly task: Promise<string>;

  constructor(owners: (() => boolean)[], task: Promise<string>) {
    this.owners = owners;
    this.task = task;
  }
}

/** Public artwork is optional. The compiled catalog and bundled previews are always authoritative. */
export class DownloadLibraryService {
  private static readonly library: DownloadLibraryService = new DownloadLibraryService();
  private directory: DownloadDirectory | undefined = undefined;
  private catalog: LibraryManifest | undefined = undefined;
  private init: Promise<void> | undefined = undefined;
  private listeners: Set<(status: LibraryStatus) => void> = new Set<(status: LibraryStatus) => void>();
  private state: LibraryStatus = new LibraryStatus();
  private saved: Set<string> = new Set<string>();
  private cached: Set<string> = new Set<string>();
  private generation: number = 0;
  private pending: Map<string, ImageRequest> = new Map<string, ImageRequest>();
  private recentlyFailed: Map<string, number> = new Map<string, number>();
  private active: number = 0;
  private queue: (() => void)[] = [];
  private lastPublish: number = 0;

  static getInstance(): DownloadLibraryService { return DownloadLibraryService.library; }

  subscribe(listener: (status: LibraryStatus) => void): () => void {
    this.listeners.add(listener);
    listener(this.state.copy());
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(force: boolean = true): void {
    if (this.listeners.size === 0 || (!force && Date.now() - this.lastPublish < 120)) { return; }
    this.lastPublish = Date.now();
    for (const listener of this.listeners) { listener(this.state.copy()); }
  }

  start(retry: boolean = false): Promise<void> {
    if (this.init !== undefined && (!retry || this.state.busy)) { return this.init; }
    this.generation++;
    this.recentlyFailed.clear();
    this.pending.clear();
    this.state = new LibraryStatus();
    this.state.busy = true;
    this.publish();
    this.init = this.prepare(retry).catch((): void => {
      this.state.phase = 'unavailable';
    }).finally((): void => {
      this.state.busy = false;
      this.publish();
    });
    return this.init;
  }

  private async prepare(retry: boolean): Promise<void> {
    this.directory = undefined;
    this.catalog = undefined;
    this.cached.clear();
    this.saved.clear();
    const directory: DownloadDirectory = await DownloadWorkspace.open(retry);
    this.directory = directory;
    this.state.shared = directory.shared;
    this.state.path = directory.displayPath;
    const catalog: LibraryManifest = await LibraryImageSource.catalog();
    this.state.total = catalog.images.size;
    this.state.bytes = catalog.bytes;
    const groups: Set<string> = new Set<string>();
    for (const image of catalog.images.values()) { groups.add(image.category); }
    for (const category of groups) {
      const saved: Set<string> = new Set<string>(await directory.names(DownloadArea.DATA, category));
      const cached: Set<string> = new Set<string>(await directory.names(DownloadArea.CACHE, category));
      for (const image of catalog.images.values()) {
        if (image.category !== category) { continue; }
        const name: string = image.fileName();
        if (saved.has(name)) { this.mark(image, DownloadArea.DATA, true); }
        if (cached.has(name)) { this.mark(image, DownloadArea.CACHE, true); }
      }
    }
    this.catalog = catalog;
    this.state.phase = 'ready';
  }

  private mark(image: LibraryImage, area: DownloadArea, present: boolean): void {
    const keys: Set<string> = area === DownloadArea.DATA ? this.saved : this.cached;
    if (keys.has(image.path) === present) { return; }
    if (present) { keys.add(image.path); } else { keys.delete(image.path); }
    const delta: number = present ? image.size : -image.size;
    if (area === DownloadArea.DATA) {
      this.state.savedCount = keys.size;
      this.state.savedBytes += delta;
    } else {
      this.state.cacheCount = keys.size;
      this.state.cacheBytes += delta;
    }
  }

  /** Four shared slots bound the amount of image memory held during concurrent detail/pack requests. */
  private async acquire(): Promise<void> {
    if (this.active < 4) { this.active++; return; }
    await new Promise<void>((resolve: () => void): void => { this.queue.push(resolve); });
  }

  private release(): void {
    const next: (() => void) | undefined = this.queue.shift();
    if (next !== undefined) { next(); }
    else { this.active--; }
  }

  async image(category: string, name: string, current: () => boolean, allowNetwork: boolean = true): Promise<string> {
    if (!current() || !/^[A-Za-z0-9_-]{1,64}$/.test(category) || !/^[A-Za-z0-9_-]{1,180}$/.test(name)) { return ''; }
    await this.start();
    const catalog: LibraryManifest | undefined = this.catalog;
    const directory: DownloadDirectory | undefined = this.directory;
    const image: LibraryImage | undefined = catalog?.images.get('icons/' + category + '/' + name + '.png');
    if (!directory || !catalog || !image || !current() || this.state.phase === 'clearing') { return ''; }
    if (!allowNetwork && !this.saved.has(image.path) && !this.cached.has(image.path)) { return ''; }
    const key: string = image.path + (allowNetwork ? ':fetch' : ':disk');
    const generation: number = this.generation;
    const shared: ImageRequest | undefined = this.pending.get(key);
    if (shared !== undefined) {
      shared.owners.push(current);
      const uri: string = await shared.task;
      return generation === this.generation && current() ? uri : '';
    }
    if (this.queue.length >= 48 || (this.recentlyFailed.get(image.path) ?? 0) > Date.now()) { return ''; }
    const owners: (() => boolean)[] = [current];
    const wanted = (): boolean => generation === this.generation && owners.some((owner: () => boolean): boolean => owner());
    const task: Promise<string> = this.resolve(catalog, directory, image, false, allowNetwork, wanted).catch((): string => '');
    const request: ImageRequest = new ImageRequest(owners, task);
    this.pending.set(key, request);
    const result: string = await task;
    if (this.pending.get(key) === request) { this.pending.delete(key); }
    this.publish();
    if (!result && allowNetwork && wanted()) { this.recentlyFailed.set(image.path, Date.now() + 30000); }
    return current() && generation === this.generation ? result : '';
  }

  private async resolve(catalog: LibraryManifest, directory: DownloadDirectory, image: LibraryImage,
    permanent: boolean, allowNetwork: boolean, current: () => boolean): Promise<string> {
    await this.acquire();
    try {
      if (!current()) { return ''; }
      if (permanent || this.saved.has(image.path)) {
        const saved: Uint8Array | undefined = await LibraryImageSource.stored(directory, DownloadArea.DATA, image);
        if (!current()) { return ''; }
        this.mark(image, DownloadArea.DATA, saved !== undefined);
        if (saved) { return await LibraryImageSource.uri(directory, DownloadArea.DATA, image); }
      }
      let bytes: Uint8Array | undefined = undefined;
      if (this.cached.has(image.path)) {
        bytes = await LibraryImageSource.stored(directory, DownloadArea.CACHE, image);
        if (!current()) { return ''; }
        this.mark(image, DownloadArea.CACHE, bytes !== undefined);
        if (bytes && !permanent) { return await LibraryImageSource.uri(directory, DownloadArea.CACHE, image); }
      }
      if (!bytes && allowNetwork && current()) { bytes = await LibraryImageSource.fetch(catalog, image, current); }
      if (!bytes || !current()) { return ''; }
      const area: DownloadArea = permanent ? DownloadArea.DATA : DownloadArea.CACHE;
      try { await directory.save(area, image.category, image.fileName(), bytes, current); }
      catch (_) {
        // A concurrent writer may have won. User replacements are never overwritten or trusted.
        if (!current() || !await LibraryImageSource.stored(directory, area, image)) { return ''; }
      }
      if (!current()) { return ''; }
      this.mark(image, area, true);
      return await LibraryImageSource.uri(directory, area, image);
    } finally { this.release(); }
  }

  stop(): void {
    if (!this.state.busy || this.state.phase === 'opening') { return; }
    this.state.stopped = true;
    this.publish();
  }

  async manage(clear: boolean): Promise<void> {
    if (this.state.busy) { return; }
    await this.start();
    const catalog: LibraryManifest | undefined = this.catalog;
    const directory: DownloadDirectory | undefined = this.directory;
    if (this.state.busy || !catalog || !directory) { return; }
    if (clear) {
      this.generation++;
      this.pending.clear();
    }
    this.recentlyFailed.clear();
    this.state.phase = clear ? 'clearing' : 'downloading';
    this.state.busy = true;
    this.state.stopped = false;
    this.state.failed = 0;
    this.state.processed = 0;
    const items: LibraryImage[] = [];
    for (const image of catalog.images.values()) {
      if (!clear || this.cached.has(image.path)) { items.push(image); }
    }
    this.state.planned = items.length;
    this.publish();
    let consecutiveFailures: number = 0;
    const current = (): boolean => !this.state.stopped && (clear || consecutiveFailures < 8);
    let cursor: number = 0;
    const worker = async (): Promise<void> => {
      while (cursor < items.length && current()) {
        const image: LibraryImage = items[cursor++];
        let ok: boolean = false;
        try {
          if (clear) {
            ok = await directory.removeCache(image.category, image.fileName(), image.size,
              async (bytes: Uint8Array): Promise<boolean> => await LibraryImageSource.hash(bytes) === image.sha256, current);
            if (ok) { this.mark(image, DownloadArea.CACHE, false); }
          } else {
            ok = (await this.resolve(catalog, directory, image, true, true, current)).length > 0;
          }
        } catch (_) { ok = false; }
        if (!current() && !ok) { return; }
        this.state.processed++;
        if (!ok) { this.state.failed++; consecutiveFailures++; }
        else { consecutiveFailures = 0; }
        this.publish(false);
      }
    };
    try {
      await Promise.all([worker(), worker(), worker()]);
      this.state.phase = this.state.stopped ? 'stopped' : this.state.failed > 0 ? 'partial' : 'done';
    } finally {
      this.state.busy = false;
      this.publish();
    }
  }

  static async exportFile(format: string, document: JsonDocument, current: () => boolean): Promise<void> {
    const directory: DownloadDirectory = await DownloadWorkspace.open();
    if (!current() || !directory.shared) { throw new Error('Download directory unavailable'); }
    await directory.exportDocument(format + '_' + Date.now() + '.json', document, current);
  }
}
