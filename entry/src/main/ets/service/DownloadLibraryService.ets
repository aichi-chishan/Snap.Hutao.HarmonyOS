import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { LibraryAction, LibraryImage, LibraryManifest, LibraryPack, LibraryStatus, LibraryTotals } from '../model/LibraryManifest';
import { DownloadArea, DownloadDirectory, DownloadWorkspace } from '../data/local/DownloadWorkspace';
import { LibraryImageSource, LibraryTransfer } from '../data/remote/LibraryImageSource';
import { JsonDocument } from '../data/local/JsonDocument';

/** At most one bulk operation is admitted. Detail viewers may come and go independently. */
class ImageRequest {
  private viewers: (() => boolean)[] = [];
  private keeper: (() => boolean) | undefined = undefined;
  readonly task: Promise<string>;
  readonly transfer: LibraryTransfer = new LibraryTransfer();

  constructor(permanent: boolean, current: () => boolean, load: (request: ImageRequest) => Promise<string>) {
    this.join(permanent, current);
    this.task = load(this);
  }

  join(permanent: boolean, current: () => boolean): void {
    if (permanent) { this.keeper = current; }
    else { this.viewers.push(current); }
  }

  keep(): boolean { return this.keeper?.() === true; }
  viewed(): boolean { return this.viewers.some((viewer: () => boolean): boolean => viewer()); }
  wanted(): boolean { return this.keep() || this.viewed(); }
}

/** An image discovered at the original app-private fallback. No arbitrary paths are retained. */
class TemporaryArtwork {
  readonly image: LibraryImage;
  readonly area: DownloadArea;
  constructor(image: LibraryImage, area: DownloadArea) {
    this.image = image;
    this.area = area;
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
  private blocked: Set<string> = new Set<string>();
  private fallback: DownloadDirectory | undefined = undefined;
  private temporary: Map<string, TemporaryArtwork> = new Map<string, TemporaryArtwork>();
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

  private cancelUnused(): void {
    for (const request of this.pending.values()) {
      if (!request.wanted()) { request.transfer.cancel(); }
    }
  }

  private preferences(): void {
    try {
      const pack: number = PreferencesStore.getNumber(DownloadLibraryService.PACK_KEY, LibraryPack.ALL);
      if (pack === LibraryPack.ICONS || pack === LibraryPack.ART) { this.state.pack = pack; }
    } catch (_) { /* Full remains the default range. */ }
    try { this.state.onDemand = PreferencesStore.getBool(DownloadLibraryService.DEMAND_KEY, true) === true; }
    catch (_) { this.state.onDemand = false; }
  }

  async selectPack(pack: LibraryPack): Promise<boolean> {
    if (!this.directory || this.state.locked() ||
      (pack !== LibraryPack.ALL && pack !== LibraryPack.ICONS && pack !== LibraryPack.ART) ||
      !this.state.totals(pack).total) { return false; }
    return this.state.pack === pack || await this.saveChoice(pack);
  }

  async selectOnDemand(enable: boolean): Promise<boolean> {
    if (!this.directory || this.state.locked()) { return false; }
    return this.state.onDemand === enable || await this.saveChoice(enable);
  }

  private async saveChoice(value: LibraryPack | boolean): Promise<boolean> {
    const key: string = typeof value === 'boolean' ? DownloadLibraryService.DEMAND_KEY : DownloadLibraryService.PACK_KEY;
    const previous: boolean = this.state.onDemand;
    this.state.saving = true;
    this.state.revision++;
    if (typeof value === 'boolean') {
      // Block implicit fetches at tap time. An in-flight response cannot publish across a policy change.
      this.demandEpoch++;
      this.state.onDemand = false;
      this.cancelUnused();
    }
    this.publish();
    let saved: boolean = false;
    try { saved = await PreferencesStore.saveLocalChoice(key, value); }
    catch (_) { saved = false; }
    if (typeof value === 'boolean') { this.state.onDemand = saved ? value : previous; }
    else if (saved) {
      this.state.pack = value;
      this.state.phase = 'ready';
    }
    this.state.saving = false;
    this.publish();
    return saved;
  }

  /** Only a confirmed absence from the packaged index permits an unlisted CDN fallback. */
  async isListed(category: string, name: string): Promise<boolean | undefined> {
    await this.start();
    return this.catalog?.images.has('icons/' + category + '/' + name + '.png');
  }

  start(retry: boolean = false): Promise<void> {
    if (this.init !== undefined && (!retry || this.state.locked())) { return this.init; }
    this.generation++;
    this.cancelUnused();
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
    this.temporary.clear();
    this.fallback = undefined;
    const knownConflicts: Set<string> = this.blocked;
    this.blocked = new Set<string>();
    // A refresh invalidates the old export target immediately, even while the catalog is loading.
    const opening: Promise<DownloadDirectory | undefined> = DownloadWorkspace.open(retry)
      .catch((): undefined => undefined);
    // Retain the trusted identity list even if a user folder becomes unavailable during the scan.
    try { this.catalog = await LibraryImageSource.catalog(); } catch (_) { this.catalog = undefined; }
    const directory: DownloadDirectory | undefined = await opening;
    if (!directory || !DownloadWorkspace.isCurrent(directory)) { throw new Error('Download directory unavailable'); }
    this.state.shared = directory.shared;
    this.state.path = directory.displayPath;
    if (directory.shared) { this.fallback = await DownloadWorkspace.existingFallback(); }
    const catalog: LibraryManifest | undefined = this.catalog;
    if (!catalog) { throw new Error('Image index unavailable'); }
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
        if (saved.has(name)) {
          if (knownConflicts.has(DownloadLibraryService.location(DownloadArea.DATA, image))) {
            await this.checked(directory, DownloadArea.DATA, image, (): boolean => true);
          } else { this.mark(image, DownloadArea.DATA, true); }
        }
        if (cached.has(name)) {
          if (knownConflicts.has(DownloadLibraryService.location(DownloadArea.CACHE, image))) {
            await this.checked(directory, DownloadArea.CACHE, image, (): boolean => true);
          } else { this.mark(image, DownloadArea.CACHE, true); }
        }
      }
      if (this.fallback) {
        await this.scanTemporary(this.fallback, category, images, DownloadArea.DATA);
        await this.scanTemporary(this.fallback, category, images, DownloadArea.CACHE);
      }
    }
    if (this.state.totals(this.state.pack).total === 0) { this.state.pack = LibraryPack.ALL; }
    this.directory = directory;
    this.state.phase = 'ready';
  }

  private static location(area: DownloadArea, image: LibraryImage): string {
    return area + '/' + image.category + '/' + image.fileName();
  }

  private async scanTemporary(directory: DownloadDirectory, category: string, images: LibraryImage[],
    area: DownloadArea): Promise<void> {
    let files: string[];
    try { files = await directory.names(area, category); }
    catch (_) { return; } // A missing fallback folder must not disable public storage.
    if (!files.length) { return; }
    const names: Set<string> = new Set<string>(files);
    for (const image of images) {
      if (names.has(image.fileName())) { this.markTemporary(image, area, true); }
    }
  }

  private hasTemporary(image: LibraryImage): boolean {
    return this.temporary.size > 0 && (this.temporary.has(DownloadLibraryService.location(DownloadArea.DATA, image)) ||
      this.temporary.has(DownloadLibraryService.location(DownloadArea.CACHE, image)));
  }

  private hasLocalCopy(image: LibraryImage): boolean {
    return this.saved.has(image.path) || this.cached.has(image.path) || this.hasTemporary(image);
  }

  private markTemporary(image: LibraryImage, area: DownloadArea, present: boolean): void {
    const key: string = DownloadLibraryService.location(area, image);
    if (this.temporary.has(key) === present) { return; }
    const other: DownloadArea = area === DownloadArea.CACHE ? DownloadArea.DATA : DownloadArea.CACHE;
    const unique: boolean = !this.temporary.has(DownloadLibraryService.location(other, image)) &&
      !this.saved.has(image.path) && !this.cached.has(image.path);
    if (present) { this.temporary.set(key, new TemporaryArtwork(image, area)); }
    else { this.temporary.delete(key); }
    const delta: number = present ? image.size : -image.size;
    const group: LibraryTotals = this.state.totals(image.pack());
    group.privateCount += present ? 1 : -1;
    group.privateBytes += delta;
    this.state.privateCount = this.temporary.size;
    this.state.privateBytes += delta;
    if (unique) {
      this.state.networkBytes -= delta;
      group.networkBytes -= delta;
    }
    this.state.revision++;
  }

  private async localCopy(directory: DownloadDirectory, area: DownloadArea, image: LibraryImage,
    current: () => boolean): Promise<Uint8Array | undefined> {
    if (!this.temporary.has(DownloadLibraryService.location(area, image)) || !current()) { return undefined; }
    const bytes: Uint8Array | undefined = await LibraryImageSource.stored(directory, area, image);
    if (!current()) { return undefined; }
    if (bytes === undefined) { this.markTemporary(image, area, false); }
    return bytes;
  }

  private conflict(image: LibraryImage, area: DownloadArea, occupied: boolean): void {
    const path: string = DownloadLibraryService.location(area, image);
    if (occupied === this.blocked.has(path)) { return; }
    if (occupied) { this.blocked.add(path); } else { this.blocked.delete(path); }
    this.state.blockedCount = this.blocked.size;
    this.state.blockedExample = '';
    for (const name of this.blocked) { this.state.blockedExample = name; break; }
    this.state.revision++;
  }

  private async checked(directory: DownloadDirectory, area: DownloadArea, image: LibraryImage,
    current: () => boolean): Promise<Uint8Array | undefined> {
    let found: boolean = false;
    const bytes: Uint8Array | undefined = await LibraryImageSource.stored(directory, area, image,
      (): void => { found = true; });
    if (current()) {
      this.conflict(image, area, found && bytes === undefined);
      this.mark(image, area, bytes !== undefined);
    }
    return bytes;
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
    if (!other.has(image.path) && !this.hasTemporary(image)) {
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
    if (!directory || !catalog || !image || !current() || this.state.phase === 'clearing' || this.state.phase === 'moving') { return ''; }
    const network: boolean = allowNetwork && this.state.onDemand;
    const epoch: number = this.demandEpoch;
    const local: boolean = this.hasLocalCopy(image);
    if (!network && !local) { return ''; }
    const generation: number = this.generation;
    const wanted = (): boolean => current() && generation === this.generation && (!network || epoch === this.demandEpoch);
    const key: string = image.path + (network ? ':fetch' : ':disk');
    if (!this.pending.has(key) && (this.queue.length >= 48 ||
      (!local && (this.recentlyFailed.get(image.path) ?? 0) > Date.now()))) { return ''; }
    const result: string = await this.obtain(catalog, directory, image, false, network, wanted);
    if (!result && network && wanted()) { this.recentlyFailed.set(image.path, Date.now() + 30000); }
    return wanted() ? result : '';
  }

  /** Join before acquiring a network slot, even when the other owner is batch download. */
  private async obtain(catalog: LibraryManifest, directory: DownloadDirectory, image: LibraryImage,
    permanent: boolean, network: boolean, current: () => boolean): Promise<string> {
    const key: string = image.path + (network ? ':fetch' : ':disk');
    let task: ImageRequest | undefined = this.pending.get(key);
    if (task !== undefined && task.wanted()) { task.join(permanent, current); }
    else {
      task?.transfer.cancel();
      task = new ImageRequest(permanent, current, (request: ImageRequest): Promise<string> =>
        this.resolve(catalog, directory, image, network, request).catch((): string => ''));
      this.pending.set(key, task);
    }
    const result: string = await task.task;
    if (this.pending.get(key) === task) {
      this.pending.delete(key);
      if (!permanent) { this.publish(); }
    }
    if (!current()) { return ''; }
    if (permanent && result && !this.saved.has(image.path)) {
      // A late bulk owner may join a cache publication already in progress. Promote it without a second request.
      if (this.blocked.has(DownloadLibraryService.location(DownloadArea.DATA, image))) { return ''; }
      await this.acquire();
      try {
        if (!current()) { return ''; }
        let cached: Uint8Array | undefined = await LibraryImageSource.stored(directory, DownloadArea.CACHE, image);
        const fallback: DownloadDirectory | undefined = this.fallback;
        if (!cached && fallback) {
          cached = await this.localCopy(fallback, DownloadArea.DATA, image, current) ??
            await this.localCopy(fallback, DownloadArea.CACHE, image, current);
        }
        if (!cached || !current()) { return ''; }
        return await this.save(directory, DownloadArea.DATA, image, cached, current);
      } finally { this.release(); }
    }
    return result;
  }

  private async save(directory: DownloadDirectory, area: DownloadArea, image: LibraryImage,
    bytes: Uint8Array, current: () => boolean): Promise<string> {
    if (!current()) { return ''; }
    const generation: number = this.generation;
    try { await directory.save(area, image.category, image.fileName(), bytes, current); }
    catch (_) {
      if (!current() || !await this.checked(directory, area, image, current)) { return ''; }
    }
    if (!current()) {
      // A move already handed to the OS can commit after its owner has left. Reconcile
      // only the original directory and catalog, without returning a URI to that owner.
      const sameTarget = (): boolean => this.generation === generation && this.directory === directory &&
        this.catalog?.images.get(image.path) === image;
      if (sameTarget()) { await this.checked(directory, area, image, sameTarget); }
      return '';
    }
    this.conflict(image, area, false);
    this.mark(image, area, true);
    return await LibraryImageSource.uri(directory, area, image);
  }

  private async saveOriginal(directory: DownloadDirectory, image: LibraryImage, bytes: Uint8Array,
    request: ImageRequest): Promise<string> {
    const uri: string = await this.save(directory, DownloadArea.DATA, image, bytes, (): boolean => request.keep());
    // A surviving viewer can use a verified offline move even if the batch was paused mid-move.
    if (!uri && request.viewed() && this.saved.has(image.path)) {
      return await LibraryImageSource.uri(directory, DownloadArea.DATA, image);
    }
    return uri;
  }

  private async resolve(catalog: LibraryManifest, directory: DownloadDirectory, image: LibraryImage,
    network: boolean, request: ImageRequest): Promise<string> {
    await this.acquire();
    const current = (): boolean => request.wanted();
    try {
      if (!current()) { return ''; }
      const data: string = DownloadLibraryService.location(DownloadArea.DATA, image);
      const cache: string = DownloadLibraryService.location(DownloadArea.CACHE, image);
      if (request.keep() || this.saved.has(image.path) || this.blocked.has(data)) {
        const saved: Uint8Array | undefined = await this.checked(directory, DownloadArea.DATA, image, current);
        if (!current()) { return ''; }
        if (saved) { return await LibraryImageSource.uri(directory, DownloadArea.DATA, image); }
      }
      const blocked: boolean = this.blocked.has(data);
      if (blocked && !request.viewed()) { return ''; }
      let bytes: Uint8Array | undefined = undefined;
      if (!request.keep() || blocked || this.cached.has(image.path) || this.blocked.has(cache)) {
        bytes = await this.checked(directory, DownloadArea.CACHE, image, current);
        if (!current()) { return ''; }
        if (bytes && (!request.keep() || blocked)) { return await LibraryImageSource.uri(directory, DownloadArea.CACHE, image); }
      }
      // Browsing can keep using verified private artwork. Only an explicit download or migration writes a public copy.
      const fallback: DownloadDirectory | undefined = this.fallback;
      if (!bytes && fallback && this.hasTemporary(image)) {
        for (const area of [DownloadArea.DATA, DownloadArea.CACHE]) {
          bytes = await this.localCopy(fallback, area, image, current);
          if (!current()) { return ''; }
          if (bytes) {
            if (!request.keep() || blocked) { return await LibraryImageSource.uri(fallback, area, image); }
            return await this.saveOriginal(directory, image, bytes, request);
          }
        }
      }
      // An occupied, unverified target cannot accept a new file. Do not spend bandwidth replacing it.
      if ((!request.keep() || blocked) && this.blocked.has(cache)) { return ''; }
      if (!bytes && network && current()) { bytes = await LibraryImageSource.fetch(catalog, image, current, request.transfer); }
      if (!bytes || !current()) { return ''; }
      if (request.keep() && !blocked) {
        const uri: string = await this.saveOriginal(directory, image, bytes, request);
        if (uri || !request.viewed()) { return uri; }
      }
      return await this.save(directory, DownloadArea.CACHE, image, bytes, current);
    } finally { this.release(); }
  }

  stop(): void {
    if (!this.state.busy || this.state.phase === 'opening') { return; }
    this.state.stopped = true;
    this.cancelUnused();
    this.publish();
  }

  async manage(action: LibraryAction, expectedRevision?: number): Promise<void> {
    // Offline originals require a separate, one-shot review bound to an attached screen.
    if (action === LibraryAction.REMOVE_OFFLINE || action === LibraryAction.MOVE_PRIVATE) { return; }
    await this.runBatch(action, expectedRevision);
  }

  async removeOffline(revision: number, active: () => boolean,
    confirm: (count: number, bytes: number) => Promise<boolean>): Promise<boolean> {
    const directory: DownloadDirectory | undefined = this.directory;
    const catalog: LibraryManifest | undefined = this.catalog;
    const status: LibraryStatus = this.state;
    const reviewing = (): boolean => active() && this.state === status && !status.locked() &&
      status.revision === revision && this.directory === directory && this.catalog === catalog;
    if (!directory || !catalog || !reviewing()) { return false; }
    const identities: Map<string, string> = new Map<string, string>();
    let bytes: number = 0;
    for (const image of catalog.images.values()) {
      if (!this.saved.has(image.path) || (status.pack !== LibraryPack.ALL && status.pack !== image.pack())) { continue; }
      if (!reviewing()) { return false; }
      try {
        const id: string = await directory.originalIdentity(image.category, image.fileName(), image.size);
        if (id) { identities.set(image.path, id); bytes += image.size; }
      } catch (_) { /* A missing folder or changed entry is never eligible. */ }
    }
    if (!reviewing() || identities.size === 0) { return false; }
    if (!await confirm(identities.size, bytes)) { return true; }
    if (!reviewing()) { return false; }
    await this.runBatch(LibraryAction.REMOVE_OFFLINE, revision, identities, active);
    return true;
  }

  /** A private directory can outlive a temporary failure to obtain the public folder.
   * Only an explicit, still-current review may release the private copies. */
  async movePrivate(revision: number, active: () => boolean,
    confirm: (count: number, bytes: number) => Promise<boolean>): Promise<boolean> {
    const source: DownloadDirectory | undefined = this.fallback;
    const target: DownloadDirectory | undefined = this.directory;
    const status: LibraryStatus = this.state;
    const live = (): boolean => active() && this.state === status && this.directory === target && this.fallback === source;
    const reviewing = (): boolean => live() && !status.locked() && status.revision === revision;
    if (!source || source.shared || !target?.shared || !reviewing()) { return false; }
    const reviewed: Map<TemporaryArtwork, string> = new Map<TemporaryArtwork, string>();
    let bytes: number = 0;
    for (const item of this.temporary.values()) {
      if (!reviewing()) { return false; }
      const image: LibraryImage = item.image;
      if (status.pack !== LibraryPack.ALL && status.pack !== image.pack()) { continue; }
      try {
        const identity: string = await source.imageIdentity(item.area, image.category, image.fileName(), image.size);
        if (!identity) { continue; }
        reviewed.set(item, identity);
        bytes += image.size;
      } catch (_) { /* Missing and replaced directories stay out of the review. */ }
    }
    if (!reviewing() || !reviewed.size) { return false; }
    if (!await confirm(reviewed.size, bytes)) { return true; }
    if (!reviewing()) { return false; }
    this.generation++;
    this.cancelUnused();
    this.pending.clear();
    status.revision++;
    status.action = LibraryAction.MOVE_PRIVATE;
    status.phase = 'moving';
    status.busy = true;
    status.stopped = false;
    status.failed = 0;
    status.processed = 0;
    status.planned = reviewed.size;
    this.publish();
    const current = (): boolean => live() && !status.stopped;
    try {
      // One image at a time bounds memory during simultaneous source and destination checks.
      for (const item of reviewed.keys()) {
        if (!current()) { break; }
        let moved: boolean = false;
        await this.acquire();
        try {
          moved = await this.transferOne(source, target, item, reviewed.get(item) ?? '', current);
        } catch (_) { /* A stale item is skipped independently. */ }
        finally { this.release(); }
        if (!current() && !moved) { break; }
        status.processed++;
        if (moved) { this.markTemporary(item.image, item.area, false); }
        else { status.failed++; }
        this.publish(false);
      }
      if (status.processed < status.planned) { status.stopped = true; }
      status.phase = status.stopped ? 'stopped' : status.failed ? 'partial' : 'done';
    } finally {
      status.busy = false;
      this.publish();
    }
    return true;
  }

  private async transferOne(source: DownloadDirectory, target: DownloadDirectory, item: TemporaryArtwork,
    reviewed: string, current: () => boolean): Promise<boolean> {
    const image: LibraryImage = item.image;
    const file: string = image.fileName();
    if (!reviewed || !current() ||
      await source.imageIdentity(item.area, image.category, file, image.size) !== reviewed) { return false; }
    const data: Uint8Array | undefined = await LibraryImageSource.stored(source, item.area, image);
    if (data === undefined || !current()) { return false; }
    if (!await this.save(target, item.area, image, data, current) || !current()) { return false; }
    const matches = async (bytes: Uint8Array): Promise<boolean> => await LibraryImageSource.hash(bytes) === image.sha256;
    let released: boolean = false;
    try {
      released = await source.releaseTransferred(item.area, image.category, file, image.size,
        reviewed, target, matches, current);
    } finally {
      if (!released && current()) { await this.checked(target, item.area, image, current); }
    }
    return released;
  }

  private async runBatch(action: LibraryAction, expectedRevision?: number, identities?: Map<string, string>,
    active?: () => boolean): Promise<void> {
    if (this.init === undefined) { await this.start(); }
    const catalog: LibraryManifest | undefined = this.catalog;
    const directory: DownloadDirectory | undefined = this.directory;
    if (this.state.locked() || !catalog || !directory ||
      (expectedRevision !== undefined && expectedRevision !== this.state.revision)) { return; }
    const clear: boolean = action === LibraryAction.CLEAR_CACHE;
    const verify: boolean = action === LibraryAction.VERIFY;
    const remove: boolean = action === LibraryAction.REMOVE_OFFLINE;
    if (remove && (!identities || !active || !active())) { return; }
    if (!clear && !verify && !remove && action !== LibraryAction.DOWNLOAD) { return; }
    const pack: LibraryPack = this.state.pack;
    const items: LibraryImage[] = [];
    const missing: LibraryImage[] = [];
    const existing: LibraryImage[] = [];
    for (const image of catalog.images.values()) {
      if (clear) {
        if (this.cached.has(image.path)) { items.push(image); }
      } else if ((pack === LibraryPack.ALL || pack === image.pack()) &&
        ((!verify && !remove) || this.saved.has(image.path))) {
        if (action === LibraryAction.DOWNLOAD && this.saved.has(image.path)) { existing.push(image); }
        else if (action === LibraryAction.DOWNLOAD && !this.hasLocalCopy(image)) { missing.push(image); }
        else { items.push(image); }
      }
    }
    // Promote cache and private copies first, then fill gaps, then recheck existing originals.
    for (const image of missing) { items.push(image); }
    for (const image of existing) { items.push(image); }
    if (!items.length) { return; }
    if (clear || remove) {
      this.generation++;
      this.cancelUnused();
      this.pending.clear();
    }
    this.recentlyFailed.clear();
    this.state.revision++;
    this.state.action = action;
    this.state.phase = clear || remove ? 'clearing' : verify ? 'verifying' : 'downloading';
    this.state.busy = true;
    this.state.stopped = false;
    this.state.failed = 0;
    this.state.processed = 0;
    this.state.planned = items.length;
    this.publish();
    let consecutiveFailures: number = 0;
    const current = (): boolean => !this.state.stopped && (!remove || active?.() === true);
    const mayFetch = (): boolean => current() && consecutiveFailures < 8;
    let cursor: number = 0;
    const worker = async (): Promise<void> => {
      while (cursor < items.length && current()) {
        const image: LibraryImage = items[cursor++];
        let ok: boolean = false;
        try {
          if (clear || remove) {
            const matches = async (bytes: Uint8Array): Promise<boolean> => await LibraryImageSource.hash(bytes) === image.sha256;
            if (remove) {
              const reviewed: string = identities?.get(image.path) ?? '';
              ok = await directory.removeOriginal(image.category, image.fileName(), image.size, reviewed, matches, current);
            } else {
              ok = await directory.removeCache(image.category, image.fileName(), image.size, matches, current);
            }
            if (ok) { this.mark(image, remove ? DownloadArea.DATA : DownloadArea.CACHE, false); }
          } else if (verify) {
            // An offline check reads only DATA. Do not repair, publish a cached copy or go online.
            await this.acquire();
            try {
              if (!current()) { return; }
              ok = await this.checked(directory, DownloadArea.DATA, image, current) !== undefined;
              if (!current()) { return; }
            } finally { this.release(); }
          } else {
            if (mayFetch()) { ok = (await this.obtain(catalog, directory, image, true, true, mayFetch)).length > 0; }
            // Backoff can start while another worker is checking a local file. Finish those
            // checks on disk, without joining any network request or counting skipped gaps.
            if (!ok && current() && !mayFetch()) {
              if (!this.hasLocalCopy(image)) { continue; }
              ok = (await this.obtain(catalog, directory, image, true, false, current)).length > 0;
            }
          }
        } catch (_) { ok = false; }
        if (!current() && !ok) { return; }
        this.state.processed++;
        if (!ok) { this.state.failed++; }
        if (action === LibraryAction.DOWNLOAD && mayFetch()) {
          if (ok) { consecutiveFailures = 0; }
          else if (!this.blocked.has(DownloadLibraryService.location(DownloadArea.DATA, image))) {
            consecutiveFailures++;
            if (!mayFetch()) { this.cancelUnused(); }
          }
        }
        this.publish(false);
      }
    };
    try {
      await Promise.all([worker(), worker(), worker()]);
      if (remove && !current() && this.state.processed < items.length) { this.state.stopped = true; }
      this.state.phase = this.state.stopped ? 'stopped' : this.state.failed > 0 ? 'partial' : 'done';
    } finally {
      this.state.busy = false;
      this.publish();
    }
  }

  private static exportStamp: number = 0;

  static async exportFile(format: string, document: JsonDocument, current: () => boolean,
    target?: DownloadDirectory): Promise<string> {
    const directory: DownloadDirectory = target ?? await DownloadWorkspace.open();
    const owned = (): boolean => current() && DownloadWorkspace.isCurrent(directory);
    if (!directory.shared || !owned()) { throw new Error('Download directory unavailable'); }
    DownloadLibraryService.exportStamp = Math.max(Date.now(), DownloadLibraryService.exportStamp + 1);
    const name: string = format + '_' + DownloadLibraryService.exportStamp + '.json';
    await directory.exportDocument(name, document, owned);
    // The system may have accepted the move just before a refresh. Report the committed file once.
    return directory.displayPath + '/' + DownloadArea.EXPORT + '/' + name;
  }
}
