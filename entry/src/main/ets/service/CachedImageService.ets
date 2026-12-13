import { MediaCacheService } from './MediaCacheService';
import { CachedImageProbe } from '../data/local/CachedImageProbe';

/** 远程横幅图片缓存。保留本地路径接口，下载失败时返回空串。 */
export class CachedImageService {
  private static readonly LIMIT: number = 4;
  private static active: number = 0;
  private static queue: (() => void)[] = [];

  /** Callers may scroll off-screen while waiting. Drop those requests before opening a session. */
  static async fetchToCache(url: string, wanted: () => boolean = (): boolean => true,
    cacheOnly: boolean = false, repair: boolean = false): Promise<string> {
    if (!url.startsWith('https://') && !url.startsWith('http://')) { return ''; }
    const generation: number = MediaCacheService.generation();
    if (!wanted() || !MediaCacheService.isCurrent(generation)) { return ''; }
    if (CachedImageService.active >= CachedImageService.LIMIT) {
      await new Promise<void>((resolve: () => void): void => { CachedImageService.queue.push(resolve); });
    } else { CachedImageService.active++; }
    try {
      if (!wanted() || !MediaCacheService.isCurrent(generation)) { return ''; }
      const extension: RegExpMatchArray | null = url.split(/[?#]/)[0].match(/\.(?:jpe?g|png|gif|webp|bmp|svg|ico|tiff?|heic|heif|avif)$/i);
      const suffix: string = extension === null ? '' : extension[0].toLowerCase();
      const name: string = MediaCacheService.urlHash(url) + suffix;
      if (cacheOnly || repair) {
        const path: string = MediaCacheService.path('remoteimg', name);
        const exists: boolean = await MediaCacheService.hasFile(path);
        if (!wanted() || !MediaCacheService.isCurrent(generation)) { return ''; }
        if (cacheOnly) { return exists ? path : ''; }
        if (exists && await CachedImageProbe.file(path)) { return path; }
        if (!wanted() || !MediaCacheService.isCurrent(generation)) { return ''; }
        return await MediaCacheService.fetchFile(url, 'remoteimg', name, generation, '', CachedImageProbe.file);
      }
      return await MediaCacheService.fetchFile(url, 'remoteimg', name, generation);
    } catch (_) {
      return '';
    } finally {
      const next: (() => void) | undefined = CachedImageService.queue.shift();
      if (next !== undefined) { next(); } else { CachedImageService.active--; }
    }
  }
}
