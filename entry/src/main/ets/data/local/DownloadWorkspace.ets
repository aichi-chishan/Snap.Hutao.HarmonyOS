import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { AppContextProvider } from '../../common/AppContext';
import { JsonDocument } from './JsonDocument';

export enum DownloadArea {
  DATA = '数据',
  CACHE = '缓存',
  EXPORT = '导出'
}

/** No user-supplied paths. The system, not a saved preference, chooses the application's download folder. */
export class DownloadDirectory {
  private readonly root: string;
  private exportInode: string = '';
  readonly shared: boolean;
  readonly displayPath: string;

  constructor(root: string, shared: boolean) {
    if (!root.startsWith('/') || root.includes('\\') || root.includes('\0') ||
      root.slice(1).split('/').some((name: string): boolean => !name || name === '.' || name === '..')) {
      throw new Error('Invalid storage root');
    }
    this.root = root;
    this.shared = shared;
    const index: number = root.lastIndexOf('/Download/');
    this.displayPath = shared ? root.slice(index >= 0 ? index + 1 : root.lastIndexOf('/') + 1) : '';
  }

  private static async exists(path: string): Promise<boolean> {
    try { return await fileIo.access(path); }
    catch (_) { return false; }
  }

  private async directory(path: string, create: boolean): Promise<fileIo.Stat> {
    if (create && !await DownloadDirectory.exists(path)) {
      try { await fileIo.mkdir(path); }
      catch (error) { if (!await DownloadDirectory.exists(path)) { throw error as Error; } }
    }
    const info: fileIo.Stat = await fileIo.lstat(path);
    if (!info.isDirectory() || info.isSymbolicLink()) { throw new Error('Invalid storage directory'); }
    return info;
  }

  async prepare(): Promise<void> {
    await this.directory(this.root, !this.shared);
    await this.directory(this.root + '/' + DownloadArea.DATA, true);
    await this.directory(this.root + '/' + DownloadArea.CACHE, true);
    if (this.shared) {
      const folder: fileIo.Stat = await this.directory(this.root + '/' + DownloadArea.EXPORT, true);
      this.exportInode = String(folder.ino);
    }
  }

  /** Display names can coincide on two volumes. Never send the full path to the UI. */
  sameExportFolder(previous: DownloadDirectory | undefined): boolean {
    return this.shared && previous !== undefined && previous.shared && previous.root === this.root &&
      this.exportInode.length > 0 && this.exportInode === previous.exportInode;
  }

  private async folder(area: DownloadArea, category: string, create: boolean): Promise<string> {
    if ((area !== DownloadArea.CACHE && area !== DownloadArea.DATA && area !== DownloadArea.EXPORT) ||
      (area === DownloadArea.EXPORT && !this.shared) ||
      (category !== '' && !/^[A-Za-z0-9_-]{1,64}$/.test(category))) {
      throw new Error('Invalid storage area');
    }
    await this.directory(this.root, false);
    let path: string = this.root + '/' + area;
    await this.directory(path, create);
    if (category) {
      path += '/' + category;
      await this.directory(path, create);
    }
    return path;
  }

  private static checkName(name: string): void {
    if (!/^[A-Za-z0-9_-]{1,240}\.(png|json)$/.test(name)) { throw new Error('Invalid resource name'); }
  }

  async filePath(area: DownloadArea, category: string, name: string): Promise<string> {
    DownloadDirectory.checkName(name);
    return await this.folder(area, category, false) + '/' + name;
  }

  /** Ignore unknown files and never descend into a user-created folder. */
  async names(area: DownloadArea, category: string): Promise<string[]> {
    if (area === DownloadArea.EXPORT) { throw new Error('Not a managed area'); }
    const parent: string = await this.folder(area, '', false);
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(category)) { throw new Error('Invalid category'); }
    if (!await DownloadDirectory.exists(parent + '/' + category)) { return []; }
    const folder: string = await this.folder(area, category, false);
    const contents: string[] = await fileIo.listFile(folder, { recursion: false, listNum: 10001 });
    if (contents.length > 10000) { throw new Error('Directory too large'); }
    return contents.map((name: string): string => name.startsWith('/') ? name.slice(1) : name);
  }

  /** Only allow ordinary files. Callers must validate the bytes against the packaged manifest. */
  async read(area: DownloadArea, category: string, name: string, size: number, found?: () => void): Promise<Uint8Array> {
    DownloadDirectory.checkName(name);
    if (!Number.isSafeInteger(size) || size < 1 || size > 16 * 1024 * 1024) { throw new Error('Invalid file length'); }
    const path: string = await this.filePath(area, category, name);
    const meta: fileIo.Stat = await fileIo.lstat(path);
    found?.();
    if (meta.isSymbolicLink() || !meta.isFile() || meta.size !== size) { throw new Error('Unexpected resource'); }
    const file: fileIo.File = await fileIo.open(path, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
    try {
      const info: fileIo.Stat = await fileIo.stat(file.fd);
      if (!info.isFile() || info.size !== size) { throw new Error('Changed resource'); }
      const buffer: ArrayBuffer = new ArrayBuffer(size);
      if (await fileIo.read(file.fd, buffer) !== size) { throw new Error('Short resource'); }
      return new Uint8Array(buffer);
    } finally { await fileIo.close(file); }
  }

  private static identity(info: fileIo.Stat, size: number): string {
    if (info.isSymbolicLink() || !info.isFile() || info.size !== size) { return ''; }
    return `${info.ino}:${info.size}:${info.mtimeNs ?? info.mtime}:${info.ctimeNs ?? info.ctime}`;
  }

  /** Record the exact offline files present before presenting the native confirmation. */
  async originalIdentity(category: string, name: string, size: number): Promise<string> {
    return this.imageIdentity(DownloadArea.DATA, category, name, size);
  }

  async imageIdentity(area: DownloadArea, category: string, name: string, size: number): Promise<string> {
    if ((area !== DownloadArea.DATA && area !== DownloadArea.CACHE) || !name.endsWith('.png')) { return ''; }
    const path: string = await this.filePath(area, category, name);
    return DownloadDirectory.identity(await fileIo.lstat(path), size);
  }

  /** The only files eligible for release are reviewed private artwork with an independently
   * verified copy already in the system Downloads directory. Recheck both identities after reading. */
  async releaseTransferred(area: DownloadArea, category: string, name: string, size: number, reviewed: string,
    destination: DownloadDirectory, matches: (bytes: Uint8Array) => Promise<boolean>, current: () => boolean): Promise<boolean> {
    if (this.shared || !destination.shared || this.root === destination.root || !reviewed || !current()) { return false; }
    const pairValid = async (source: Uint8Array): Promise<boolean> => {
      if (!current() || !await matches(source) || !current()) { return false; }
      const id: string = await destination.imageIdentity(area, category, name, size);
      if (!id || id === reviewed || !current()) { return false; }
      const target: Uint8Array = await destination.read(area, category, name, size);
      if (!current() || !await matches(target) || !current()) { return false; }
      return await destination.imageIdentity(area, category, name, size) === id;
    };
    return this.removeImage(area, category, name, size, reviewed, pairValid, current);
  }

  async removeCache(category: string, name: string, size: number,
    matches: (bytes: Uint8Array) => Promise<boolean>, current: () => boolean): Promise<boolean> {
    return this.removeImage(DownloadArea.CACHE, category, name, size, '', matches, current);
  }

  async removeOriginal(category: string, name: string, size: number, reviewed: string,
    matches: (bytes: Uint8Array) => Promise<boolean>, current: () => boolean): Promise<boolean> {
    if (!reviewed) { return false; }
    return this.removeImage(DownloadArea.DATA, category, name, size, reviewed, matches, current);
  }

  /** Never traverse an export folder, link or unlisted path. Recheck identity after asynchronous hashing. */
  private async removeImage(area: DownloadArea, category: string, name: string, size: number, reviewed: string,
    matches: (bytes: Uint8Array) => Promise<boolean>, current: () => boolean): Promise<boolean> {
    if (!current() || !name.endsWith('.png') || (area !== DownloadArea.CACHE && area !== DownloadArea.DATA)) { return false; }
    const path: string = await this.filePath(area, category, name);
    const before: string = DownloadDirectory.identity(await fileIo.lstat(path), size);
    if (!before || ((area === DownloadArea.DATA || reviewed !== '') && reviewed !== before) || !current()) { return false; }
    if (!await matches(await this.read(area, category, name, size))) { return false; }
    await this.folder(area, category, false);
    const after: string = DownloadDirectory.identity(await fileIo.lstat(path), size);
    if (!current() || after !== before) { return false; }
    await fileIo.unlink(path);
    return true;
  }

  /** Publish a complete object on the same volume. Move mode 1 always preserves an existing document. */
  private async publish(area: DownloadArea, category: string, name: string, write: (path: string) => Promise<void>,
    current: () => boolean): Promise<string> {
    DownloadDirectory.checkName(name);
    const directory: string = await this.folder(area, category, true);
    const destination: string = directory + '/' + name;
    if (!current() || await DownloadDirectory.exists(destination)) { throw new Error('Destination unavailable'); }
    const staging: string = await fileIo.mkdtemp(directory + '/.hutao-XXXXXX');
    const temp: string = staging + '/payload';
    let moved: boolean = false;
    try {
      await this.directory(staging, false);
      await write(temp);
      await this.folder(area, category, false);
      await this.directory(staging, false);
      const info: fileIo.Stat = await fileIo.lstat(temp);
      if (!current() || info.isSymbolicLink() || !info.isFile() || info.size < 1) { throw new Error('Cancelled or incomplete'); }
      await fileIo.moveFile(temp, destination, 1);
      moved = true;
      return destination;
    } finally {
      try {
        await this.folder(area, category, false);
        await this.directory(staging, false);
        if (!moved && await DownloadDirectory.exists(temp)) { await fileIo.unlink(temp); }
        if ((await fileIo.listFile(staging, { recursion: false, listNum: 1 })).length === 0) { await fileIo.rmdir(staging); }
      } catch (_) { /* A removed device or folder must not turn a committed write into a failure. */ }
    }
  }

  async save(area: DownloadArea, category: string, name: string, bytes: Uint8Array,
    current: () => boolean): Promise<string> {
    if (area === DownloadArea.EXPORT || !bytes.byteLength || bytes.byteLength > 16 * 1024 * 1024) {
      throw new Error('Invalid resource');
    }
    return this.publish(area, category, name, async (path: string): Promise<void> => {
      const file: fileIo.File = await fileIo.open(path,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.NOFOLLOW);
      try {
        const buffer: ArrayBuffer = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength ?
          bytes.buffer as ArrayBuffer : bytes.slice().buffer as ArrayBuffer;
        if (!current() || await fileIo.write(file.fd, buffer) !== bytes.byteLength) { throw new Error('Short write'); }
        await fileIo.fsync(file.fd);
        if ((await fileIo.stat(file.fd)).size !== bytes.byteLength) { throw new Error('Size mismatch'); }
      } finally { await fileIo.close(file); }
    }, current);
  }

  async exportFolderUri(): Promise<string> {
    if (!this.shared) { return ''; }
    const path: string = await this.folder(DownloadArea.EXPORT, '', true);
    return fileUri.getUriFromPath(path);
  }

  /** Explicit user export only, never a backup scheduled on startup or during sync. */
  async exportDocument(name: string, document: JsonDocument, current: () => boolean): Promise<void> {
    if (!/^(UIAF|UIIF|UIGF)_[0-9]{10,16}\.json$/.test(name)) { throw new Error('Unsupported exchange'); }
    await this.publish(DownloadArea.EXPORT, '', name, async (path: string): Promise<void> => {
      const file: fileIo.File = await fileIo.open(path,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.NOFOLLOW);
      await fileIo.close(file);
      await document.write(path, current);
    }, current);
  }
}

export class DownloadWorkspace {
  private static pending: Promise<DownloadDirectory> | undefined = undefined;
  private static active: DownloadDirectory | undefined = undefined;
  private static exportId: number = 0;
  private static readonly listeners: Set<() => void> = new Set<() => void>();

  /** Pending work belongs to one opening. Completed receipts may survive a refresh of the same folder. */
  static isCurrent(directory: DownloadDirectory): boolean { return DownloadWorkspace.active === directory; }
  static exportLocation(): number { return DownloadWorkspace.active?.shared ? DownloadWorkspace.exportId : 0; }

  static onLocationChange(listener: () => void): () => void {
    DownloadWorkspace.listeners.add(listener);
    return (): void => { DownloadWorkspace.listeners.delete(listener); };
  }

  private static notify(): void {
    for (const listener of Array.from(DownloadWorkspace.listeners)) {
      try { listener(); } catch (_) { /* A closing panel cannot invalidate the system directory. */ }
    }
  }

  static open(retry: boolean = false): Promise<DownloadDirectory> {
    if (!retry && DownloadWorkspace.pending !== undefined) { return DownloadWorkspace.pending; }
    const previous: DownloadDirectory | undefined = DownloadWorkspace.active;
    DownloadWorkspace.active = undefined;
    const task: Promise<DownloadDirectory> = DownloadWorkspace.prepare().then((directory: DownloadDirectory): DownloadDirectory => {
      if (DownloadWorkspace.pending === task) {
        if (!directory.sameExportFolder(previous)) { DownloadWorkspace.exportId++; }
        DownloadWorkspace.active = directory;
        DownloadWorkspace.notify();
      }
      return directory;
    }).catch((error: Error): DownloadDirectory => {
      if (DownloadWorkspace.pending === task) { DownloadWorkspace.pending = undefined; }
      throw error;
    });
    DownloadWorkspace.pending = task;
    if (previous !== undefined) { DownloadWorkspace.notify(); }
    return task;
  }

  private static fallback(): DownloadDirectory {
    return new DownloadDirectory(AppContextProvider.getFilesDir() + '/Hutao', false);
  }

  /** Merely opening a working public directory must never create an additional private root. */
  static async existingFallback(): Promise<DownloadDirectory | undefined> {
    try {
      if (await fileIo.access(AppContextProvider.getFilesDir() + '/Hutao')) { return DownloadWorkspace.fallback(); }
    } catch (_) { /* A missing temporary store is normal. */ }
    return undefined;
  }

  private static async prepare(): Promise<DownloadDirectory> {
    try {
      const context: common.UIAbilityContext = AppContextProvider.getAppContext() as common.UIAbilityContext;
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
      const locations: string[] = await new picker.DocumentViewPicker(context).save(options);
      if (locations.length !== 1 || !locations[0].startsWith('file://')) { throw new Error('No app download directory'); }
      const path: string = new fileUri.FileUri(locations[0]).path.replace(/\/+$/, '');
      if (path.endsWith('/Download')) { throw new Error('Shared download root rejected'); }
      const directory: DownloadDirectory = new DownloadDirectory(path, true);
      await directory.prepare();
      return directory;
    } catch (_) {
      const local: DownloadDirectory = DownloadWorkspace.fallback();
      await local.prepare();
      return local;
    }
  }
}
