import { bundleManager } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppContextProvider } from '../../common/AppContext';
import { Logger } from '../../common/Logger';
import { CachedImageProbe } from './CachedImageProbe';
import { MediaCacheState } from './MediaCacheState';

const META_TAG: string = 'BundledIconCache';

/**
 * 进程内图标解析缓存：按清理代次、根目录和图标名区分，使用前确认文件仍在。
 * 有界 LRU：长会话翻图鉴/祈愿会累计上千条目，无上限的 Map 会持续占用内存。
 * 只淘汰「记住的路径」，磁盘缓存文件保留，重新访问时命中异步文件检查即可，不重复读包。
 */
const RAW_CACHE_LIMIT: number = 512;
const RAW_CACHE: Map<string, string> = new Map<string, string>();

class RawIconLoad {
  owners: (() => boolean)[] = [];
  result: Promise<string> | undefined = undefined;
}

const RAW_PENDING: Map<string, RawIconLoad> = new Map<string, RawIconLoad>();

/** 写入并维护 LRU 顺序（Map 迭代序 = 插入序，重设键即移到最新）。 */
function cachePut(key: string, path: string): void {
  if (RAW_CACHE.has(key)) {
    RAW_CACHE.delete(key);
  }
  RAW_CACHE.set(key, path);
  while (RAW_CACHE.size > RAW_CACHE_LIMIT) {
    const oldest: string | undefined = RAW_CACHE.keys().next().value;
    if (oldest === undefined) {
      break;
    }
    RAW_CACHE.delete(oldest);
  }
}

export class BundledIconCache {
  private static bundleKey: Promise<string> | undefined = undefined;
  private static pendingBundleGeneration: number | undefined = undefined;
  private static readonly directories: Map<string, Promise<Set<string>>> = new Map<string, Promise<Set<string>>>();
  private static directoryGeneration: number = -1;

  /** 只处理随包图标。每个调用者独立判断请求是否仍有效，共享任务只写一次。 */
  static async resolve(category: string, name: string, owner: () => boolean): Promise<string> {
    const generation: number = MediaCacheState.generation();
    MediaCacheState.check(generation);
    if (!owner() || !/^[A-Za-z0-9_-]+$/.test(category) || !/^[A-Za-z0-9_-]+$/.test(name)) { return ''; }
    const root: string = AppContextProvider.getCacheDir();
    if (!root) { return ''; }
    const key: string = `${generation}:${root}/${category}/${name}`;
    const path: string = await BundledIconCache.rawPath(root, key, category, name, owner, generation);
    // 清理前的读包失败也要取消，不能作为缺图信号触发 CDN 回退。
    MediaCacheState.check(generation);
    return path;
  }

  /** Only the PNG inventory and bytes change the cache key across CI builds. No per-image manifest scan. */
  static installedBundle(): Promise<string> {
    // 已读出的包标记可一直复用。若首次读取仍在等待，清理后的新请求独立读取。
    const generation: number = MediaCacheState.generation();
    const pending: number | undefined = BundledIconCache.pendingBundleGeneration;
    if (BundledIconCache.bundleKey === undefined || (pending !== undefined && pending !== generation)) {
      BundledIconCache.pendingBundleGeneration = generation;
      BundledIconCache.bundleKey = BundledIconCache.readKey().then((key: string): string => {
        if (MediaCacheState.generation() === generation) { BundledIconCache.pendingBundleGeneration = undefined; }
        return key;
      });
    }
    return BundledIconCache.bundleKey;
  }

  private static async readKey(): Promise<string> {
    try {
      const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent('bundled-icons.sha256');
      if (bytes.byteLength === 64) {
        let key: string = '';
        for (const byte of bytes) { key += String.fromCharCode(byte); }
        if (/^[a-f0-9]{64}$/.test(key)) { return 'assets-' + key; }
      }
    } catch (_) { /* Unstaged source builds keep their version-specific cache. */ }
    try {
      const info: bundleManager.BundleInfo = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      return `${info.versionCode}-${info.updateTime}`;
    } catch (_) { return `run-${Date.now()}`; }
  }

  /** Read only the two known package directories. An inconclusive listing never suppresses a file read. */
  private static async listDirectory(path: string): Promise<Set<string>> {
    const names: Set<string> = new Set<string>();
    try {
      const entries: string[] = await AppContextProvider.getResourceManager().getRawFileList(path);
      const prefix: string = path + '/';
      for (const entry of entries) {
        const child: string = entry.startsWith(prefix) ? entry.slice(prefix.length) : entry;
        const name: string = path === 'icons' ? child.replace(/\/$/, '') : child;
        if (path === 'icons' ? !/^[A-Za-z0-9_-]+$/.test(name) : !/^[A-Za-z0-9_-]+\.png$/.test(name)) {
          return new Set<string>();
        }
        names.add(name);
      }
    } catch (_) { return new Set<string>(); }
    return names;
  }

  private static directory(path: string, generation: number): Promise<Set<string>> {
    if (BundledIconCache.directoryGeneration !== generation) {
      BundledIconCache.directories.clear();
      BundledIconCache.directoryGeneration = generation;
    }
    let task: Promise<Set<string>> | undefined = BundledIconCache.directories.get(path);
    if (task === undefined) {
      task = BundledIconCache.listDirectory(path);
      BundledIconCache.directories.set(path, task);
    }
    return task;
  }

  /** Some event rewards have no preview. Index the item folder only after the first failed package read. */
  private static async itemAbsent(name: string, generation: number): Promise<boolean> {
    const items: Set<string> = await BundledIconCache.directory('icons/ItemIcon', generation);
    return items.has('UI_ItemIcon_201.png') && items.has('UI_ItemIcon_202.png') && !items.has(name + '.png');
  }

  private static async exists(path: string): Promise<boolean> {
    try { return await fileIo.access(path); } catch (_) { return false; }
  }

  private static rawPath(root: string, key: string, category: string, name: string,
    owner: () => boolean, generation: number): Promise<string> {
    const pending: RawIconLoad | undefined = RAW_PENDING.get(key);
    if (pending?.result !== undefined) {
      pending.owners.push(owner);
      return pending.result;
    }
    const request: RawIconLoad = new RawIconLoad();
    request.owners.push(owner);
    RAW_PENDING.set(key, request);
    const wanted: () => boolean = (): boolean => {
      if (MediaCacheState.isCurrent(generation) &&
        request.owners.some((isCurrent: () => boolean): boolean => isCurrent())) { return true; }
      if (RAW_PENDING.get(key) === request) { RAW_PENDING.delete(key); }
      return false;
    };
    const result: Promise<string> = BundledIconCache.materializeRaw(root, key, category, name, wanted, generation)
      .catch((error: Error): string => {
        if (MediaCacheState.isCurrent(generation)) {
          Logger.warn(META_TAG, `rawfile ${category}/${name} fail: ${error.message}`);
        }
        return '';
      }).finally(() => {
        if (RAW_PENDING.get(key) === request) { RAW_PENDING.delete(key); }
      });
    request.result = result;
    return result;
  }

  private static async materializeRaw(root: string, key: string, category: string, name: string,
    wanted: () => boolean, generation: number): Promise<string> {
    const cached: string | undefined = RAW_CACHE.get(key);
    if (cached !== undefined && !CachedImageProbe.suspect(cached) && await BundledIconCache.exists(cached)) {
      if (!wanted()) { return ''; }
      cachePut(key, cached);
      return cached;
    }
    if (RAW_CACHE.get(key) === cached) { RAW_CACHE.delete(key); }
    const bundle: string = await BundledIconCache.installedBundle();
    if (!wanted()) { return ''; }
    const directory: string = `${root}/rawicons/${bundle}/${category}`;
    const dest: string = `${directory}/${name}.png`;
    const repair: boolean = CachedImageProbe.suspect(dest);
    if (await BundledIconCache.exists(dest) && (!repair || await CachedImageProbe.file(dest))) {
      if (!wanted()) { return ''; }
      if (repair) { CachedImageProbe.verified(dest); }
      cachePut(key, dest);
      return dest;
    }
    if (!wanted()) { return ''; }
    if (category === 'GachaAvatarImg' || category === 'GachaAvatarIcon' || category === 'Costume') {
      const folders: Set<string> = await BundledIconCache.directory('icons', generation);
      if (!wanted() || (folders.has('AvatarIcon') && folders.has('ItemIcon') && !folders.has(category))) { return ''; }
    }
    if (category === 'ItemIcon' && BundledIconCache.directoryGeneration === generation &&
      BundledIconCache.directories.has('icons/ItemIcon')) {
      if (await BundledIconCache.itemAbsent(name, generation) || !wanted()) { return ''; }
    }
    let bytes: Uint8Array;
    try {
      bytes = await AppContextProvider.getResourceManager().getRawFileContent(`icons/${category}/${name}.png`);
    } catch (error) {
      if (category === 'ItemIcon' && wanted() && await BundledIconCache.itemAbsent(name, generation)) { return ''; }
      throw error as Error;
    }
    if (!wanted()) { return ''; }
    if (repair && (!await CachedImageProbe.content(bytes) || !wanted())) { return ''; }
    const written: boolean = await MediaCacheState.write(generation, async (): Promise<boolean> => {
      try { await fileIo.mkdir(directory, true); }
      catch (error) { if (!(await fileIo.stat(directory)).isDirectory()) { throw error as Error; } }
      return wanted() && await BundledIconCache.writeCache(dest, bytes, wanted);
    });
    if (!written || !wanted()) { return ''; }
    if (repair) { CachedImageProbe.verified(dest); }
    cachePut(key, dest);
    return dest;
  }

  /** Publish only a complete, closed write from an OS-unique staging directory. */
  private static async writeCache(dest: string, raw: Uint8Array, wanted: () => boolean): Promise<boolean> {
    const staging: string = await fileIo.mkdtemp(`${dest}.stage-XXXXXX`);
    try {
      if (!wanted()) { return false; }
      const temporary: string = `${staging}/image.png`;
      const file: fileIo.File = await fileIo.open(temporary,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.NOFOLLOW);
      try {
        if (!wanted()) { return false; }
        const buffer: ArrayBuffer = new Uint8Array(raw).buffer as ArrayBuffer;
        if (await fileIo.write(file.fd, buffer) !== buffer.byteLength) { throw new Error('Incomplete icon cache write'); }
      } finally { await fileIo.close(file); }
      if (!wanted()) { return false; }
      await fileIo.rename(temporary, dest);
      return true;
    } finally {
      try { await fileIo.rmdir(staging); } catch (_) { /* Cache cleanup is best effort. */ }
    }
  }
}
