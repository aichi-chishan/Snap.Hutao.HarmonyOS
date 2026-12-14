import { zlib } from '@kit.BasicServicesKit';
import { AppContextProvider } from '../../common/AppContext';

/** CI stores large offline translations as a 4-byte little-endian length and a zlib stream.
 * The workspace uses ordinary JSON. Remote updates always use their existing verified JSON path. */
export class BundledText {
  static readonly MAX_BYTES: number = 16 * 1024 * 1024;
  private static readonly directories: Map<string, Promise<Set<string>>> = new Map<string, Promise<Set<string>>>();

  private static async index(directory: string): Promise<Set<string>> {
    const names: Set<string> = new Set<string>();
    const files: string[] = await AppContextProvider.getResourceManager().getRawFileList(directory);
    for (const file of files) {
      if (file.endsWith('.json.z')) { names.add(file.slice(file.lastIndexOf('/') + 1)); }
    }
    return names;
  }

  private static files(directory: string): Promise<Set<string>> {
    const cached: Promise<Set<string>> | undefined = BundledText.directories.get(directory);
    if (cached !== undefined) { return cached; }
    const request: Promise<Set<string>> = BundledText.index(directory).catch((error: Error): Set<string> => {
      if (BundledText.directories.get(directory) === request) { BundledText.directories.delete(directory); }
      throw error;
    });
    BundledText.directories.set(directory, request);
    return request;
  }

  static async read(path: string): Promise<Uint8Array> {
    if (!/^(metadata\/(locale_|avatar_skill_)|backpack\/materials\/)([a-z]{2}|zh-Han[st])\.json$/.test(path)) {
      throw new Error('Unknown language resource');
    }
    const slash: number = path.lastIndexOf('/');
    const directory: string = path.slice(0, slash);
    const name: string = path.slice(slash + 1) + '.z';
    const manager = AppContextProvider.getResourceManager();
    let packed: boolean = false;
    try { packed = (await BundledText.files(directory)).has(name); }
    catch (_) { /* A directory lookup can fail even when direct asset access is available. */ }
    if (!packed) {
      try { return await manager.getRawFileContent(path); }
      catch (_) { /* An incomplete listing must not hide the packed variant. */ }
    }
    const frame: Uint8Array = await manager.getRawFileContent(path + '.z');
    return BundledText.unpack(frame);
  }

  static async unpack(frame: Uint8Array): Promise<Uint8Array> {
    if (frame.byteLength <= 4 || frame.byteLength > BundledText.MAX_BYTES) { throw new Error('Invalid text frame'); }
    const size: number = new DataView(frame.buffer as ArrayBuffer, frame.byteOffset, 4).getUint32(0, true);
    if (size <= 0 || size > BundledText.MAX_BYTES) { throw new Error('Invalid text size'); }
    const output: ArrayBuffer = new ArrayBuffer(size);
    const source: ArrayBuffer = frame.slice(4).buffer as ArrayBuffer;
    const zip: zlib.Zip = await zlib.createZip();
    const result: zlib.DecompressionOutputInfo = await zip.uncompress2(output, source, source.byteLength);
    if (result.status !== zlib.ReturnStatus.OK || result.destLength !== size || result.sourceLength !== source.byteLength) {
      throw new Error('Incomplete language data');
    }
    return new Uint8Array(output);
  }
}
