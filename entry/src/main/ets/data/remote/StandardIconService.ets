/**
 * Public PNG icon fallback. Returns an absolute sandbox path (callers use fileUri).
 * In-flight requests are coalesced; missing/transient failures are never cached forever.
 */
import { fileIo } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppContextProvider } from '../../common/AppContext';
import { Logger } from '../../common/Logger';
import { CachedImageProbe } from '../local/CachedImageProbe';
import { MediaCacheState } from '../local/MediaCacheState';

const TAG: string = 'StandardIconService';
const STATIC_BASE: string = 'https://api.snaphutaorp.org/static/raw/';
const STATIC_REDIRECT_BASE: string = 'https://static.snaphutaorp.org/static/raw/';

export class StandardIconService {
  static readonly MAX_BYTES: number = 8 * 1024 * 1024;
  private static readonly MIN_BYTES: number = 45;
  private static readonly PNG_SIGNATURE: number[] = [137, 80, 78, 71, 13, 10, 26, 10];
  private static pending: Map<string, Promise<string>> = new Map<string, Promise<string>>();
  /** Activity badges and their popups can request the same unpublished image seconds apart. */
  private static readonly missing: Map<string, number> = new Map<string, number>();
  private static readonly MISSING_TTL_MS: number = 60000;
  private static readonly MISSING_LIMIT: number = 64;

  static validSegment(value: string): boolean {
    return value.length > 0 && value.length <= 251 && /^[A-Za-z0-9_-]+$/.test(value);
  }

  static localPath(category: string, name: string): string {
    if (!StandardIconService.validSegment(category) || !StandardIconService.validSegment(name)) { return ''; }
    const root: string = AppContextProvider.getCacheDir();
    return root.length > 0 ? `${root}/remote/${category}/${name}.png` : '';
  }

  static isPending(destination: string): boolean {
    return StandardIconService.pending.has(`${MediaCacheState.generation()}:${destination}`);
  }

  /** Preserve existing local aliases; only IconElement uses the upstream intrinsic names. */
  private static sourceName(category: string, name: string): string {
    if (category !== 'IconElement') { return name; }
    switch (name) {
      case 'UI_Icon_Element_Anemo': return 'UI_Icon_Element_Wind';
      case 'UI_Icon_Element_Cryo': return 'UI_Icon_Element_Ice';
      case 'UI_Icon_Element_Dendro': return 'UI_Icon_Element_Grass';
      case 'UI_Icon_Element_Electro': return 'UI_Icon_Element_Electric';
      case 'UI_Icon_Element_Geo': return 'UI_Icon_Element_Rock';
      case 'UI_Icon_Element_Hydro': return 'UI_Icon_Element_Water';
      case 'UI_Icon_Element_Pyro': return 'UI_Icon_Element_Fire';
      default: return name;
    }
  }

  /** Only callers from the same cache generation can share a request. */
  static async ensure(category: string, name: string): Promise<string> {
    const generation: number = MediaCacheState.generation();
    if (!MediaCacheState.isCurrent(generation)) { return ''; }
    let destination: string = '';
    try { destination = StandardIconService.localPath(category, name); }
    catch (_) { return ''; }
    if (destination.length === 0) { return ''; }
    const key: string = `${generation}:${destination}`;
    let task: Promise<string> | undefined = StandardIconService.pending.get(key);
    if (task === undefined) {
      task = StandardIconService.materialize(category, name, destination, generation)
        .catch((error: Error): string => {
          if (MediaCacheState.isCurrent(generation)) {
            Logger.warn(TAG, `icon unavailable (${category}/${name}): ${error.message}`);
          }
          return '';
        }).finally((): void => { StandardIconService.pending.delete(key); });
      StandardIconService.pending.set(key, task);
    }
    return task.then((path: string): string => MediaCacheState.isCurrent(generation) ? path : '');
  }

  private static requireDirectory(directory: string): void {
    const stat: fileIo.Stat = fileIo.lstatSync(directory);
    if (!stat.isDirectory() || stat.isSymbolicLink()) { throw new Error('Unsafe icon cache directory'); }
  }

  private static ensureDirectory(directory: string): void {
    try { fileIo.mkdirSync(directory); }
    catch (_) { StandardIconService.requireDirectory(directory); }
    StandardIconService.requireDirectory(directory);
  }

  private static prepareDirectory(category: string): string {
    const root: string = AppContextProvider.getCacheDir();
    StandardIconService.requireDirectory(root);
    StandardIconService.ensureDirectory(`${root}/remote`);
    const directory: string = `${root}/remote/${category}`;
    StandardIconService.ensureDirectory(directory);
    return directory;
  }

  private static hasPngSignature(bytes: Uint8Array): boolean {
    if (bytes.byteLength < StandardIconService.PNG_SIGNATURE.length) { return false; }
    for (let index: number = 0; index < StandardIconService.PNG_SIGNATURE.length; index++) {
      if (bytes[index] !== StandardIconService.PNG_SIGNATURE[index]) { return false; }
    }
    return true;
  }

  /** Revalidate even previously successful paths: the OS can evict files in cacheDir. */
  private static cached(destination: string): boolean {
    try {
      const stat: fileIo.Stat = fileIo.lstatSync(destination);
      if (!stat.isFile() || stat.isSymbolicLink() || stat.size < StandardIconService.MIN_BYTES ||
        stat.size > StandardIconService.MAX_BYTES) { return false; }
      const file: fileIo.File = fileIo.openSync(destination, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
      try {
        const header: ArrayBuffer = new ArrayBuffer(StandardIconService.PNG_SIGNATURE.length);
        return fileIo.readSync(file.fd, header) === header.byteLength &&
          StandardIconService.hasPngSignature(new Uint8Array(header));
      } finally { fileIo.closeSync(file); }
    } catch (_) { return false; }
  }

  private static isRedirect(status: number): boolean {
    return status === 301 || status === 302 || status === 303 || status === 307 || status === 308;
  }

  /** Exact comparison excludes credentials, ports, query/fragment, changed paths and other hosts. */
  private static checkedRedirect(response: http.HttpResponse, expected: string): string {
    const headers: Record<string, Object> = response.header as Record<string, Object>;
    if (headers === undefined || headers === null || typeof headers !== 'object' || Array.isArray(headers)) {
      throw new Error('Missing icon redirect headers');
    }
    let location: string = '';
    let count: number = 0;
    for (const key of Object.keys(headers)) {
      if (key.toLowerCase() === 'location') {
        count++;
        if (typeof headers[key] !== 'string') { throw new Error('Invalid icon redirect location'); }
        location = headers[key] as string;
      }
    }
    if (count !== 1 || location !== expected) { throw new Error('Untrusted icon redirect'); }
    return location;
  }

  /** Never enable automatic redirects: every hop retains the same size and timeout limits. */
  private static async requestIcon(url: string): Promise<http.HttpResponse> {
    const request: http.HttpRequest = http.createHttp();
    try {
      return await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 10000,
        readTimeout: 20000,
        maxLimit: StandardIconService.MAX_BYTES,
        maxRedirects: 0,
        usingCache: false,
      });
    } finally { request.destroy(); }
  }

  /** 平台在 maxRedirects=0 且收到 3xx 时的拒绝（libcurl 47 → 2300047），此时拿不到 Location */
  private static redirectRefusedByClient(failure: BusinessError): boolean {
    if (failure === undefined || failure === null) { return false; }
    const message: string = typeof failure.message === 'string' ? failure.message : '';
    return failure.code === 2300047 || /redirect/i.test(message);
  }

  /**
   * 取图标：入口固定为 api 主机。
   * - 平台把 3xx 作为响应返回：Location 必须精确等于固定的 static 目标，否则 fail closed
   *   （不发起第二次请求，语义与原实现一致）；
   * - API24 实测：maxRedirects=0 时客户端对 3xx 直接抛 2300047 而不是返回 302，因此拿不到
   *   Location；此时只按硬编码的 static 主机 + 同一相对路径重试一次。
   * 两条路径都只访问 api/static 两个固定地址，不会跟随服务端给出的任意 URL。
   */
  private static async requestPinnedRedirect(url: string, pinned: string, generation: number): Promise<http.HttpResponse> {
    let response: http.HttpResponse;
    try {
      response = await StandardIconService.requestIcon(url);
    } catch (error) {
      MediaCacheState.check(generation);
      const failure: BusinessError = error as BusinessError;
      if (!StandardIconService.redirectRefusedByClient(failure)) { throw error as Error; }
      Logger.warn(TAG, `client refused to follow redirect (${failure.code}); retrying pinned static host`);
      return await StandardIconService.requestIcon(pinned);
    }
    if (!StandardIconService.isRedirect(response.responseCode)) { return response; }
    MediaCacheState.check(generation);
    StandardIconService.checkedRedirect(response, pinned);
    return await StandardIconService.requestIcon(pinned);
  }

  private static async materialize(category: string, name: string, destination: string,
    generation: number): Promise<string> {
    StandardIconService.prepareDirectory(category);
    const repair: boolean = CachedImageProbe.suspect(destination);
    if (StandardIconService.cached(destination)) {
      if (!repair) { return destination; }
      const valid: boolean = await CachedImageProbe.file(destination);
      MediaCacheState.check(generation);
      if (valid) {
        CachedImageProbe.verified(destination);
        return destination;
      }
    }
    // Check disk first. A local repair is usable immediately, even during a CDN miss window.
    const key: string = `${generation}:${destination}`;
    const lastMiss: number | undefined = StandardIconService.missing.get(key);
    if (lastMiss !== undefined) {
      const elapsed: number = Date.now() - lastMiss;
      if (elapsed >= 0 && elapsed < StandardIconService.MISSING_TTL_MS) { return ''; }
      StandardIconService.missing.delete(key);
    }
    const relative: string = `${category}/${StandardIconService.sourceName(category, name)}.png`;
    const response: http.HttpResponse = await StandardIconService.requestPinnedRedirect(
      `${STATIC_BASE}${relative}`, `${STATIC_REDIRECT_BASE}${relative}`, generation);
    MediaCacheState.check(generation);
    if (response.responseCode === http.ResponseCode.NOT_FOUND || response.responseCode === http.ResponseCode.GONE) {
      if (StandardIconService.missing.size >= StandardIconService.MISSING_LIMIT) {
        const oldest: string | undefined = StandardIconService.missing.keys().next().value;
        if (oldest !== undefined) { StandardIconService.missing.delete(oldest); }
      }
      StandardIconService.missing.set(key, Date.now());
      return '';
    }
    // A redirect on the second request is rejected here; a loop can never add a third hop.
    if (response.responseCode !== http.ResponseCode.OK || !(response.result instanceof ArrayBuffer)) {
      throw new Error('Invalid icon response');
    }
    const bytes: Uint8Array = new Uint8Array(response.result as ArrayBuffer);
    // This is a bounded signature/size guard, not a full PNG decoder.
    if (bytes.byteLength < StandardIconService.MIN_BYTES || bytes.byteLength > StandardIconService.MAX_BYTES ||
      !StandardIconService.hasPngSignature(bytes)) { throw new Error('Invalid PNG icon'); }
    if (repair && !await CachedImageProbe.content(bytes)) { throw new Error('Replacement icon cannot be decoded'); }
    // No await between the last generation check and the synchronous rename.
    MediaCacheState.check(generation);
    const directory: string = StandardIconService.prepareDirectory(category);
    if (repair || !StandardIconService.cached(destination)) { StandardIconService.publish(directory, destination, bytes); }
    if (repair) { CachedImageProbe.verified(destination); }
    return destination;
  }

  /** API9 mkdtemp/rename/write: only this invocation's unique staging directory is ever removed. */
  private static publish(directory: string, destination: string, bytes: Uint8Array): void {
    const temporary: string = fileIo.mkdtempSync(`${directory}/.standard-icon-XXXXXX`);
    try {
      const staged: string = `${temporary}/image.png`;
      const file: fileIo.File = fileIo.openSync(staged,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.NOFOLLOW);
      try {
        const payload: ArrayBuffer = new Uint8Array(bytes).buffer as ArrayBuffer;
        if (fileIo.writeSync(file.fd, payload) !== payload.byteLength) { throw new Error('Incomplete icon write'); }
        fileIo.fsyncSync(file.fd);
      } finally { fileIo.closeSync(file); }
      // Same-filesystem rename publishes only a fully written file, never a partially truncated target.
      fileIo.renameSync(staged, destination);
    } finally {
      try { fileIo.rmdirSync(temporary); }
      catch (_) { Logger.warn(TAG, 'owned icon staging cleanup deferred'); }
    }
  }
}
