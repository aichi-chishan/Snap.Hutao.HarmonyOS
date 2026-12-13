import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppContextProvider } from '../common/AppContext';
import { StandardIconService } from '../data/remote/StandardIconService';
import { MediaCacheService } from './MediaCacheService';

export class IconCleanupResult {
  removed: number = 0;
  bytes: number = 0;
  errors: number = 0;
  cancelled: boolean = false;
}

/** Windows ImageCache.RemoveDuplicateFilesAsync, limited to cacheDir/remote/<category>/<name>.png.
 * rawicons is needed for local rendering. Updated game data, wallpapers and imported files are out of scope. */
export class BundledIconCleanup {
  private static running: boolean = false;
  private static readonly CHUNK_SIZE: number = 64 * 1024;

  static async removeDuplicates(active: () => boolean): Promise<IconCleanupResult> {
    if (BundledIconCleanup.running) { throw new Error('正在比对图标'); }
    const result: IconCleanupResult = new IconCleanupResult();
    const base: string = AppContextProvider.getCacheDir();
    if (!base || !active()) { result.cancelled = true; return result; }
    const root: string = `${base}/remote`;
    const generation: number = MediaCacheService.generation();
    const current: () => boolean = (): boolean => active() && MediaCacheService.isCurrent(generation);
    BundledIconCleanup.running = true;
    try {
      if (!await BundledIconCleanup.directory(base) || !await BundledIconCleanup.directory(root)) { return result; }
      const categories: string[] = await fileIo.listFile(root, { recursion: false, listNum: 0 });
      const buffer: ArrayBuffer = new ArrayBuffer(BundledIconCleanup.CHUNK_SIZE);
      for (const category of categories) {
        if (!current()) { break; }
        if (!StandardIconService.validSegment(category)) { continue; }
        try {
          await BundledIconCleanup.checkCategory(root, category, buffer, result, current);
        } catch (_) { result.errors++; }
      }
      result.cancelled = !current();
    } catch (error) {
      if ((error as BusinessError).code !== 13900002) { result.errors++; }
    } finally { BundledIconCleanup.running = false; }
    return result;
  }

  private static async directory(path: string): Promise<boolean> {
    const stat: fileIo.Stat = await fileIo.lstat(path);
    return stat.isDirectory() && !stat.isSymbolicLink();
  }

  private static async checkCategory(root: string, category: string, buffer: ArrayBuffer,
    result: IconCleanupResult, current: () => boolean): Promise<void> {
    const directory: string = `${root}/${category}`;
    if (!await BundledIconCleanup.directory(directory)) { return; }
    const names: string[] = await fileIo.listFile(directory, { recursion: false, listNum: 0 });
    if (names.length === 0 || !current()) { return; }
    let packaged: string[] = [];
    try { packaged = await AppContextProvider.getResourceManager().getRawFileList(`icons/${category}`); }
    catch (_) { return; } // A CDN-only category has no bundled counterpart.
    const available: Set<string> = new Set<string>(packaged);
    for (const name of names) {
      if (!current()) { return; }
      if (!name.endsWith('.png') || !available.has(name)) { continue; }
      const path: string = StandardIconService.localPath(category, name.slice(0, -4));
      if (path !== `${directory}/${name}` || StandardIconService.isPending(path)) { continue; }
      try {
        const before: fileIo.Stat = await fileIo.lstat(path);
        if (!before.isFile() || before.isSymbolicLink() || before.size <= 0 || before.size > StandardIconService.MAX_BYTES) {
          continue;
        }
        const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent(`icons/${category}/${name}`);
        if (bytes.byteLength !== before.size || !current() ||
          !await BundledIconCleanup.identical(path, before, bytes, buffer, current)) { continue; }
        if (!await BundledIconCleanup.directory(AppContextProvider.getCacheDir()) ||
          !await BundledIconCleanup.directory(root) || !await BundledIconCleanup.directory(directory)) { continue; }
        const latest: fileIo.Stat = await fileIo.lstat(path);
        if (!current() || StandardIconService.isPending(path) || !BundledIconCleanup.sameFile(before, latest)) { continue; }
        // Keep the last ownership check and unlink in one turn with respect to icon publishing.
        fileIo.unlinkSync(path);
        result.removed++;
        result.bytes += before.size;
      } catch (error) {
        if ((error as BusinessError).code !== 13900002) { result.errors++; }
      }
    }
  }

  private static sameFile(before: fileIo.Stat, after: fileIo.Stat): boolean {
    return after.isFile() && !after.isSymbolicLink() && before.ino === after.ino && before.size === after.size &&
      before.mtime === after.mtime && before.ctime === after.ctime &&
      before.mtimeNs === after.mtimeNs && before.ctimeNs === after.ctimeNs;
  }

  private static async identical(path: string, before: fileIo.Stat, bytes: Uint8Array,
    buffer: ArrayBuffer, current: () => boolean): Promise<boolean> {
    const file: fileIo.File = await fileIo.open(path, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
    try {
      if (!BundledIconCleanup.sameFile(before, await fileIo.stat(file.fd))) { return false; }
      const chunk: Uint8Array = new Uint8Array(buffer);
      let offset: number = 0;
      while (offset < bytes.length) {
        if (!current()) { return false; }
        const length: number = Math.min(buffer.byteLength, bytes.length - offset);
        const read: number = await fileIo.read(file.fd, buffer, { length: length });
        if (read <= 0 || read > length) { return false; }
        for (let index: number = 0; index < read; index++) {
          if (chunk[index] !== bytes[offset + index]) { return false; }
        }
        offset += read;
      }
      return true;
    } finally { await fileIo.close(file); }
  }
}
