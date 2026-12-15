import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { http } from '@kit.NetworkKit';
import { fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../../common/AppContext';
import { LibraryImage, LibraryManifest } from '../../model/LibraryManifest';
import { DownloadDirectory, DownloadArea } from '../local/DownloadWorkspace';

const STATIC_ROOT: string = 'https://static.snaphutaorp.org/static/raw/';
const SOURCE_ROOT: string = 'https://raw.githubusercontent.com/aichi-chishan/Snap.Hutao.HarmonyOS/';

/** A transfer can have multiple viewers and an offline owner. The service cancels
 * the shared wire request only when none of them still needs the response. */
export class LibraryTransfer {
  private stop: (() => void) | undefined = undefined;

  cancel(): void { this.stop?.(); }

  async request(url: string, size: number): Promise<http.HttpResponse | undefined> {
    const task: http.HttpRequest = http.createHttp();
    const cancelled: Promise<http.HttpResponse | undefined> = new Promise<http.HttpResponse | undefined>(
      (resolve: (response: http.HttpResponse | undefined) => void): void => {
        this.stop = (): void => resolve(undefined);
      });
    try {
      const response: Promise<http.HttpResponse> = task.request(url, {
        method: http.RequestMethod.GET, expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 5500, readTimeout: 12000, maxRedirects: 0,
        maxLimit: Math.max(size, 1024), usingCache: false
      });
      // The UI does not wait for a late network callback after destroy().
      return await Promise.race<http.HttpResponse | undefined>([response, cancelled]);
    } finally {
      this.stop = undefined;
      try { task.destroy(); } catch (_) { /* Already closed by the OS. */ }
    }
  }
}

/** Only public, content-addressed images cross this boundary. No account, session or arbitrary URL. */
export class LibraryImageSource {
  static async hash(bytes: Uint8Array): Promise<string> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    await md.update({ data: bytes });
    const data: cryptoFramework.DataBlob = await md.digest();
    let hash: string = '';
    for (const byte of data.data) { hash += byte.toString(16).padStart(2, '0'); }
    return hash;
  }

  static async catalog(): Promise<LibraryManifest> {
    const manager = AppContextProvider.getResourceManager();
    const revision: Uint8Array = await manager.getRawFileContent('build-revision.txt');
    const catalog: Uint8Array = await manager.getRawFileContent('managed-assets.json');
    if (catalog.length > 2 * 1024 * 1024) { throw new Error('Resource index too large'); }
    return LibraryManifest.parse(util.TextDecoder.create('utf-8').decodeToString(catalog),
      util.TextDecoder.create('utf-8').decodeToString(revision).trim());
  }

  static async stored(directory: DownloadDirectory, area: DownloadArea, image: LibraryImage,
    found?: () => void): Promise<Uint8Array | undefined> {
    try {
      const bytes: Uint8Array = await directory.read(area, image.category, image.fileName(), image.size, found);
      if (await LibraryImageSource.hash(bytes) === image.sha256) { return bytes; }
    } catch (_) { /* User-managed resources can disappear at any time. */ }
    return undefined;
  }

  static async uri(directory: DownloadDirectory, area: DownloadArea, image: LibraryImage): Promise<string> {
    return fileUri.getUriFromPath(await directory.filePath(area, image.category, image.fileName()));
  }

  private static async request(url: string, image: LibraryImage, transfer: LibraryTransfer): Promise<Uint8Array | undefined> {
    try {
      const response: http.HttpResponse | undefined = await transfer.request(url, image.size);
      if (response === undefined || response.responseCode !== http.ResponseCode.OK || !(response.result instanceof ArrayBuffer) ||
        response.result.byteLength !== image.size) { return undefined; }
      const bytes: Uint8Array = new Uint8Array(response.result as ArrayBuffer);
      return await LibraryImageSource.hash(bytes) === image.sha256 ? bytes : undefined;
    } catch (_) { return undefined; }
  }

  static async fetch(catalog: LibraryManifest, image: LibraryImage, current: () => boolean,
    transfer: LibraryTransfer): Promise<Uint8Array | undefined> {
    if (!current() || catalog.images.get(image.path) !== image || !/^[a-f0-9]{40}$/.test(catalog.revision)) { return undefined; }
    const direct: string = STATIC_ROOT + image.category + '/' + image.name + '.png';
    const exact: string = SOURCE_ROOT + catalog.revision + '/entry/src/main/resources/rawfile/' + image.path;
    const first: Uint8Array | undefined = await LibraryImageSource.request(direct, image, transfer);
    if (!current()) { return undefined; }
    if (first !== undefined) { return first; }
    const pinned: Uint8Array | undefined = await LibraryImageSource.request(exact, image, transfer);
    return current() ? pinned : undefined;
  }
}
