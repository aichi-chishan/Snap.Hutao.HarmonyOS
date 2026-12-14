import { bundleManager } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppContextProvider } from '../../common/AppContext';
import { Logger } from '../../common/Logger';
import { CachedImageProbe } from './CachedImageProbe';

const META_TAG: string = 'BundledIconCache';

/**
 * 进程内图标解析缓存：key = category/name → 沙盒路径；使用前确认文件仍在。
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

  /** 只处理随包图标。每个调用者独立判断请求是否仍有效，共享任务只写一次。 */
  static async resolve(category: string, name: string, owner: () => boolean): Promise<string> {
    if (!owner() || !/^[A-Za-z0-9_-]+$/.test(category) || !/^[A-Za-z0-9_-]+$/.test(name)) { return ''; }
    const root: string = AppContextProvider.getCacheDir();
    if (!root) { return ''; }
    const key: string = `${root}/${category}/${name}`;
    return BundledIconCache.rawPath(root, key, category, name, owner);
  }

  /** Only the PNG inventory and bytes change the cache key across CI builds. No per-image manifest scan. */
  static installedBundle(): Promise<string> {
    if (BundledIconCache.bundleKey === undefined) { BundledIconCache.bundleKey = BundledIconCache.readKey(); }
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

  private static async exists(path: string): Promise<boolean> {
    try { return await fileIo.access(path); } catch (_) { return false; }
  }

  private static rawPath(root: string, key: string, category: string, name: string,
    owner: () => boolean): Promise<string> {
    const pending: RawIconLoad | undefined = RAW_PENDING.get(key);
    if (pending?.result !== undefined) {
      pending.owners.push(owner);
      return pending.result;
    }
    const request: RawIconLoad = new RawIconLoad();
    request.owners.push(owner);
    RAW_PENDING.set(key, request);
    const wanted: () => boolean = (): boolean => {
      if (request.owners.some((isCurrent: () => boolean): boolean => isCurrent())) { return true; }
      if (RAW_PENDING.get(key) === request) { RAW_PENDING.delete(key); }
      return false;
    };
    const result: Promise<string> = BundledIconCache.materializeRaw(root, key, category, name, wanted)
      .catch((error: Error): string => {
        Logger.warn(META_TAG, `rawfile ${category}/${name} fail: ${error.message}`);
        return '';
      }).finally(() => {
        if (RAW_PENDING.get(key) === request) { RAW_PENDING.delete(key); }
      });
    request.result = result;
    return result;
  }

  private static async materializeRaw(root: string, key: string, category: string, name: string,
    wanted: () => boolean): Promise<string> {
    const cached: string | undefined = RAW_CACHE.get(key);
    if (cached !== undefined && !CachedImageProbe.suspect(cached) && await BundledIconCache.exists(cached)) {
      cachePut(key, cached);
      return cached;
    }
    if (RAW_CACHE.get(key) === cached) { RAW_CACHE.delete(key); }
    const bundle: string = await BundledIconCache.installedBundle();
    const directory: string = `${root}/rawicons/${bundle}/${category}`;
    const dest: string = `${directory}/${name}.png`;
    const repair: boolean = CachedImageProbe.suspect(dest);
    if (await BundledIconCache.exists(dest) && (!repair || await CachedImageProbe.file(dest))) {
      if (repair) { CachedImageProbe.verified(dest); }
      cachePut(key, dest);
      return dest;
    }
    if (!wanted()) { return ''; }
    const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent(`icons/${category}/${name}.png`);
    if (!wanted()) { return ''; }
    if (repair && (!await CachedImageProbe.content(bytes) || !wanted())) { return ''; }
    try { await fileIo.mkdir(directory, true); }
    catch (error) { if (!(await fileIo.stat(directory)).isDirectory()) { throw error as Error; } }
    if (!wanted() || !await BundledIconCache.writeCache(dest, bytes, wanted)) { return ''; }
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
