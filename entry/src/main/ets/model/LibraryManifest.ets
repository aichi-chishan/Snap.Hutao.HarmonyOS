export enum LibraryPack { ALL, ICONS, ART }
export enum LibraryAction { DOWNLOAD, VERIFY, CLEAR_CACHE, REMOVE_OFFLINE, MOVE_PRIVATE }

/** Read-only distribution index generated in CI. Never accept paths or hashes from public storage. */
export class LibraryImage {
  path: string = '';
  size: number = 0;
  sha256: string = '';
  preview: string = '';
  category: string = '';
  name: string = '';

  pack(): LibraryPack {
    return this.category === 'GachaAvatarIcon' || this.category === 'NameCardPic' ? LibraryPack.ART : LibraryPack.ICONS;
  }

  fileName(): string { return this.name + '-' + this.sha256.slice(0, 16) + '.png'; }
}

export class LibraryManifest {
  revision: string = '';
  images: Map<string, LibraryImage> = new Map<string, LibraryImage>();
  bytes: number = 0;

  static parse(source: string, revision: string): LibraryManifest {
    if (source.length > 2 * 1024 * 1024 || !/^[a-f0-9]{40}$/.test(revision)) { throw new Error('Invalid revision'); }
    const data: Record<string, Object> = JSON.parse(source) as Record<string, Object>;
    const rows: LibraryImage[] = data['images'] as LibraryImage[];
    if (data['schema'] !== 1 || data['revision'] !== revision || !Array.isArray(rows) || !rows.length || rows.length > 10000) {
      throw new Error('Invalid resource index');
    }
    const result: LibraryManifest = new LibraryManifest();
    result.revision = revision;
    for (const row of rows) {
      if (!row || typeof row.path !== 'string' || !/^icons\/[A-Za-z0-9_-]{1,64}\/[A-Za-z0-9_-]{1,180}\.png$/.test(row.path) ||
        !Number.isSafeInteger(row.size) || row.size < 45 || row.size > 8 * 1024 * 1024 ||
        typeof row.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(row.sha256) || result.images.has(row.path)) {
        throw new Error('Invalid image entry');
      }
      const entry: LibraryImage = new LibraryImage();
      entry.path = row.path;
      entry.category = row.path.split('/')[1];
      entry.name = row.path.split('/')[2].slice(0, -4);
      entry.size = row.size;
      entry.sha256 = row.sha256;
      if (entry.category !== 'GachaAvatarIcon') {
        if (typeof row.preview !== 'string' || !/^[a-f0-9]{64}$/.test(row.preview)) { throw new Error('Missing preview'); }
        entry.preview = row.preview;
      }
      result.images.set(entry.path, entry);
      result.bytes += row.size;
      if (result.bytes > 512 * 1024 * 1024) { throw new Error('Image pack too large'); }
    }
    return result;
  }
}

/** Network bytes exclude files already in either area, including overlapping copies. */
export class LibraryTotals {
  total: number = 0;
  bytes: number = 0;
  savedCount: number = 0;
  savedBytes: number = 0;
  networkBytes: number = 0;
  privateCount: number = 0;
  privateBytes: number = 0;

  include(image: LibraryImage): void {
    this.total++;
    this.bytes += image.size;
    this.networkBytes += image.size;
  }

  copyFrom(source: LibraryTotals): void {
    this.total = source.total;
    this.bytes = source.bytes;
    this.savedCount = source.savedCount;
    this.savedBytes = source.savedBytes;
    this.networkBytes = source.networkBytes;
    this.privateCount = source.privateCount;
    this.privateBytes = source.privateBytes;
  }
}

export class LibraryStatus extends LibraryTotals {
  readonly icons: LibraryTotals = new LibraryTotals();
  readonly art: LibraryTotals = new LibraryTotals();
  pack: LibraryPack = LibraryPack.ALL;
  onDemand: boolean = true;
  shared: boolean = false;
  path: string = '';
  cacheCount: number = 0;
  cacheBytes: number = 0;
  blockedCount: number = 0;
  blockedExample: string = '';
  phase: string = 'opening';
  action: LibraryAction = LibraryAction.DOWNLOAD;
  revision: number = 0;
  processed: number = 0;
  planned: number = 0;
  failed: number = 0;
  busy: boolean = false;
  stopped: boolean = false;
  saving: boolean = false;

  locked(): boolean { return this.busy || this.saving; }

  totals(pack: LibraryPack): LibraryTotals {
    if (pack === LibraryPack.ART) { return this.art; }
    return pack === LibraryPack.ICONS ? this.icons : this;
  }

  copy(): LibraryStatus {
    const status: LibraryStatus = new LibraryStatus();
    status.copyFrom(this);
    status.icons.copyFrom(this.icons);
    status.art.copyFrom(this.art);
    status.pack = this.pack;
    status.onDemand = this.onDemand;
    status.shared = this.shared;
    status.path = this.path;
    status.cacheCount = this.cacheCount;
    status.cacheBytes = this.cacheBytes;
    status.blockedCount = this.blockedCount;
    status.blockedExample = this.blockedExample;
    status.phase = this.phase;
    status.action = this.action;
    status.revision = this.revision;
    status.processed = this.processed;
    status.planned = this.planned;
    status.failed = this.failed;
    status.busy = this.busy;
    status.stopped = this.stopped;
    status.saving = this.saving;
    return status;
  }
}
