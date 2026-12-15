import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { LibraryAction, LibraryImage, LibraryManifest, LibraryPack, LibraryStatus, LibraryTotals } from '../model/LibraryManifest';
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
  private static readonly PACK_KEY: string = 'storage.library.pack.v1';
  private static readonly DEMAND_KEY: string = 'storage.library.on_demand.v1';
  private static readonly library: DownloadLibraryService = new DownloadLibraryService();
  private directory: DownloadDirectory | undefined = undefined;
  private catalog: LibraryManifest | undefined = undefined;
  private init: Promise<void> | undefined = undefined;
  private listeners: Set<(status: LibraryStatus) => void> = new Set<(status: LibraryStatus) => void>();
  private state: LibraryStatus = new LibraryStatus();
  private saved: Set<string> = new Set<string>();
  private cached: Set<string> = new Set<string>();
  private generation: number = 0;
  private demandEpoch: number = 0;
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

  private preferences(): void {
    try {
      const pack: number = PreferencesStore.getNumber(DownloadLibraryService.PACK_KEY, LibraryPack.ALL);
      if (pack === LibraryPack.ICONS || pack === LibraryPack.ART) { this.state.pack = pack; }
    } catch (_) { /* Full remains the default range. */ }
    try { this.state.onDemand = PreferencesStore.getBool(DownloadLibraryService.DEMAND_KEY, true) === true; }
    catch (_) { this.state.onDemand = false; }
  }

  selectPack(pack: LibraryPack): boolean {
    if (!this.catalog || this.state.busy ||
      (pack !== LibraryPack.ALL && pack !== LibraryPack.ICONS && pack !== LibraryPack.ART) ||
      !this.state.totals(pack).total) { return false; }
    if (this.state.pack === pack) { return true; }
    try { PreferencesStore.setNumber(DownloadLibraryService.PACK_KEY, pack); }
    catch (_) { return false; }
    this.state.pack = pack;
    this.state.phase = 'ready';
    this.state.revision++;
    this.publish();
    return true;
  }

  selectOnDemand(enable: boolean): boolean {
    if (!this.catalog || this.state.busy) { return false; }
    if (this.state.onDemand === enable) { return true; }
    try { PreferencesStore.setBool(DownloadLibraryService.DEMAND_KEY, enable); }
    catch (_) { return false; }
    this.state.onDemand = enable;
    this.demandEpoch++;
    this.state.revision++;
    this.publish();
    return true;
  }

  /** A listed original must never continue down the unverified fallback path. */
  async isListed(category: string, name: string): Promise<boolean> {
    await this.start();
    return this.catalog?.images.has('icons/' + category + '/' + name + '.png') === true;
  }

  start(retry: boolean = false): Promise<void> {
    if (this.init !== undefined && (!retry || this.state.busy)) { return this.init; }
    this.generation++;
    this.recentlyFailed.clear();
    this.pending.clear();
    const revision: number = this.state.revision + 1;
    this.state = new LibraryStatus();
    this.state.revision = revision;
    this.preferences();
    this.state.busy = true;
    this.publish();
    this.init = this.prepare(retry).catch((): void => {
      const failed: LibraryStatus = new LibraryStatus();
      failed.revision = this.state.revision;
      failed.shared = this.state.shared;
      failed.path = this.state.path;
      failed.onDemand = this.state.onDemand;
      failed.phase = 'unavailable';
      this.state = failed;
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
    // Build category buckets once. A cold start must not rescan every image for every folder.
    const groups: Map<string, LibraryImage[]> = new Map<string, LibraryImage[]>();
    for (const image of catalog.images.values()) {
      const bucket: LibraryImage[] | undefined = groups.get(image.category);
      if (bucket) { bucket.push(image); } else { groups.set(image.category, [image]); }
    }
    for (const category of groups.keys()) {
      const saved: Set<string> = new Set<string>(await directory.names(DownloadArea.DATA, category));
      const cached: Set<string> = new Set<string>(await directory.names(DownloadArea.CACHE, category));
      const images: LibraryImage[] = groups.get(category) ?? [];
      for (const image of images) {
        this.state.include(image);
        this.state.totals(image.pack()).include(image);
        const name: string = image.fileName();
        if (saved.has(name)) { this.mark(image, DownloadArea.DATA, true); }
        if (cached.has(name)) { this.mark(image, DownloadArea.CACHE, true); }
      }
    }
    if (this.state.totals(this.state.pack).total === 0) { this.state.pack = LibraryPack.ALL; }
    this.catalog = catalog;
    this.state.phase = 'ready';
  }

  private mark(image: LibraryImage, area: DownloadArea, present: boolean): void {
    const keys: Set<string> = area === DownloadArea.DATA ? this.saved : this.cached;
    if (keys.has(image.path) === present) { return; }
    const totals: LibraryTotals = this.state.totals(image.pack());
    const other: Set<string> = area === DownloadArea.DATA ? this.cached : this.saved;
    if (present) {
      keys.add(image.path);
      this.recentlyFailed.delete(image.path);
    } else { keys.delete(image.path); }
    const delta: number = present ? image.size : -image.size;
    if (!other.has(image.path)) {
      this.state.networkBytes -= delta;
      totals.networkBytes -= delta;
    }
    this.state.revision++;
    if (area === DownloadArea.DATA) {
      totals.savedCount += present ? 1 : -1;
      totals.savedBytes += delta;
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
    const network: boolean = allowNetwork && this.state.onDemand;
    const epoch: number = this.demandEpoch;
    const local: boolean = this.saved.has(image.path) || this.cached.has(image.path);
    if (!network && !local) { return ''; }
    const key: string = image.path + (network ? ':fetch' + epoch : ':disk');
    const generation: number = this.generation;
    const shared: ImageRequest | undefined = this.pending.get(key);
    if (shared !== undefined) {
      shared.owners.push(current);
      const uri: string = await shared.task;
      return generation === this.generation && current() ? uri : '';
    }
    if (this.queue.length >= 48 || (!local && (this.recentlyFailed.get(image.path) ?? 0) > Date.now())) { return ''; }
    const owners: (() => boolean)[] = [current];
    const wanted = (): boolean => generation === this.generation && (!network || epoch === this.demandEpoch) &&
      owners.some((owner: () => boolean): boolean => owner());
    const task: Promise<string> = this.resolve(catalog, directory, image, false, network, wanted).catch((): string => '');
    const request: ImageRequest = new ImageRequest(owners, task);
    this.pending.set(key, request);
    const result: string = await task;
    if (this.pending.get(key) === request) { this.pending.delete(key); }
    this.publish();
    if (!result && network && wanted()) { this.recentlyFailed.set(image.path, Date.now() + 30000); }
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

  async manage(action: LibraryAction, expectedRevision?: number): Promise<void> {
    if (this.init === undefined) { await this.start(); }
    const catalog: LibraryManifest | undefined = this.catalog;
    const directory: DownloadDirectory | undefined = this.directory;
    if (this.state.busy || !catalog || !directory ||
      (expectedRevision !== undefined && expectedRevision !== this.state.revision)) { return; }
    const clear: boolean = action === LibraryAction.CLEAR_CACHE;
    const verify: boolean = action === LibraryAction.VERIFY;
    if (!clear && !verify && action !== LibraryAction.DOWNLOAD) { return; }
    const pack: LibraryPack = this.state.pack;
    const items: LibraryImage[] = [];
    for (const image of catalog.images.values()) {
      if (clear) {
        if (this.cached.has(image.path)) { items.push(image); }
      } else if ((pack === LibraryPack.ALL || pack === image.pack()) && (!verify || this.saved.has(image.path))) {
        items.push(image);
      }
    }
    if (!items.length) { return; }
    if (clear) {
      this.generation++;
      this.pending.clear();
    }
    this.recentlyFailed.clear();
    this.state.revision++;
    this.state.action = action;
    this.state.phase = clear ? 'clearing' : verify ? 'verifying' : 'downloading';
    this.state.busy = true;
    this.state.stopped = false;
    this.state.failed = 0;
    this.state.processed = 0;
    this.state.planned = items.length;
    this.publish();
    let consecutiveFailures: number = 0;
    const current = (): boolean => !this.state.stopped && (clear || verify || consecutiveFailures < 8);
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
          } else if (verify) {
            // An offline check reads only DATA. Do not repair, publish a cached copy or go online.
            await this.acquire();
            try {
              if (!current()) { return; }
              ok = await LibraryImageSource.stored(directory, DownloadArea.DATA, image) !== undefined;
              if (!current()) { return; }
              this.mark(image, DownloadArea.DATA, ok);
            } finally { this.release(); }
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
