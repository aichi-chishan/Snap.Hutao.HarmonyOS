import { zlib } from '@kit.BasicServicesKit';
import { AppContextProvider } from '../../common/AppContext';

/** HTL1 keeps the UTF-8 header and footer in the index. Each numbered
 * sibling holds one member of the files object, including its JSON key. */
export class BundledLanguageTables {
  private readonly stem: string;
  private readonly head: Uint8Array;
  private readonly tail: Uint8Array;
  private readonly names: Map<string, number> = new Map<string, number>();
  private readonly sizes: number[] = [];
  private readonly total: number;

  constructor(path: string, index: Uint8Array) {
    if (!/^metadata\/locale_([a-z]{2}|zh-Han[st])\.json$/.test(path) ||
      index.length < 10 || index.length > 16384 || !BundledLanguageTables.matches(index)) {
      throw new Error('Invalid language index');
    }
    this.stem = path.slice(0, -5);
    const view: DataView = new DataView(index.buffer as ArrayBuffer, index.byteOffset, index.byteLength);
    const head: number = view.getUint16(4, true);
    const tail: number = view.getUint16(6, true);
    const count: number = view.getUint16(8, true);
    let cursor: number = 10 + head + tail;
    if (!head || head > 8192 || !tail || !count || count > 64 || cursor >= index.length) {
      throw new Error('Invalid language header');
    }
    this.head = index.subarray(10, 10 + head);
    this.tail = index.subarray(10 + head, cursor);
    let total: number = head + tail + (count - 1) * 2;
    for (let i: number = 0; i < count; i++) {
      if (cursor + 5 > index.length) { throw new Error('Truncated language entry'); }
      const size: number = view.getUint32(cursor, true);
      const length: number = index[cursor + 4];
      cursor += 5;
      total += size;
      if (!size || total > BundledText.MAX_BYTES || !length || length > 80 || cursor + length > index.length) {
        throw new Error('Invalid language table size');
      }
      let name: string = '';
      for (let ch: number = 0; ch < length; ch++) {
        name += String.fromCharCode(index[cursor++]);
      }
      if (!/^[A-Za-z0-9_]+\.json$/.test(name) || this.names.has(name)) { throw new Error('Invalid language table'); }
      this.names.set(name, i);
      this.sizes.push(size);
    }
    if (cursor !== index.length) { throw new Error('Unexpected language index trailer'); }
    this.total = total;
  }

  static matches(bytes: Uint8Array): boolean {
    return bytes.length >= 4 && bytes[0] === 72 && bytes[1] === 84 && bytes[2] === 76 && bytes[3] === 49;
  }

  private async member(i: number, withTexts: boolean = true): Promise<Uint8Array> {
    // File paths depend only on the validated locale and table ordinal.
    const path: string = this.stem + '_' + i + '.json';
    const frame: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent(path + '.z');
    return BundledText.unpackTable(path, frame, this.sizes[i], withTexts);
  }

  private wrap(content: Uint8Array): Uint8Array {
    const bytes: Uint8Array = new Uint8Array(this.head.length + content.length + this.tail.length);
    bytes.set(this.head);
    bytes.set(content, this.head.length);
    bytes.set(this.tail, this.head.length + content.length);
    return bytes;
  }

  header(): Uint8Array { return this.wrap(new Uint8Array(0)); }

  async table(name: string, withTexts: boolean = true): Promise<Uint8Array | undefined> {
    const i: number | undefined = this.names.get(name);
    return i === undefined ? undefined : this.wrap(await this.member(i, withTexts));
  }

  /** Non-display callers still get every original byte, in source order. */
  async complete(): Promise<Uint8Array> {
    const result: Uint8Array = new Uint8Array(this.total);
    result.set(this.head);
    let offset: number = this.head.length;
    for (let i: number = 0; i < this.sizes.length; i++) {
      if (i > 0) {
        result[offset++] = 44; // comma
        result[offset++] = 10; // newline
      }
      const bytes: Uint8Array = await this.member(i);
      result.set(bytes, offset);
      offset += bytes.length;
    }
    result.set(this.tail, offset);
    return result;
  }
}

/** Plain JSON for the workspace, indexed tables or length-prefixed zlib frames for CI. */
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

  static async read(path: string, onTables?: (tables: BundledLanguageTables) => void,
    withTexts: boolean = true): Promise<Uint8Array> {
    if (path !== 'metadata/avatar_meta.json' && !/^(metadata\/(locale_|avatar_skill_)|backpack\/materials\/)([a-z]{2}|zh-Han[st])\.json$/.test(path)) {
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
    if (BundledLanguageTables.matches(frame)) {
      const tables: BundledLanguageTables = new BundledLanguageTables(path, frame);
      if (onTables === undefined) { return tables.complete(); }
      onTables(tables);
      return tables.header();
    }
    return BundledText.unpackTable(path, frame, 0, withTexts);
  }

  /** HTA1 holds a compact JSON document and byte offsets into it. The long fields are
   * stored once, in a second zlib frame. Only a full profile read opens that frame. */
  static async unpackTable(path: string, frame: Uint8Array, expected: number, withTexts: boolean): Promise<Uint8Array> {
    const split: boolean = frame.length >= 4 && frame[0] === 72 && frame[1] === 84 && frame[2] === 65 && frame[3] === 49;
    if (!split) { return BundledText.unpack(frame, expected); }
    if ((path !== 'metadata/avatar_meta.json' && !/^metadata\/locale_([a-z]{2}|zh-Han[st])_[0-9]{1,2}\.json$/.test(path)) ||
      frame.length < 12 || frame.length > BundledText.MAX_BYTES) {
      throw new Error('Invalid avatar data header');
    }
    const index: DataView = new DataView(frame.buffer as ArrayBuffer, frame.byteOffset, frame.byteLength);
    const total: number = index.getUint32(4, true);
    const count: number = index.getUint32(8, true);
    const start: number = 12 + count * 8;
    if (!total || total > BundledText.MAX_BYTES || (expected > 0 && expected !== total) ||
      !count || count > 1024 || start + 4 >= frame.length) {
      throw new Error('Invalid avatar data bounds');
    }
    let removed: number = 0;
    let previous: number = 0;
    for (let i: number = 12; i < start; i += 8) {
      const position: number = index.getUint32(i, true);
      const size: number = index.getUint32(i + 4, true);
      removed += size;
      if (!size || position <= previous || position + removed >= total) { throw new Error('Invalid avatar text range'); }
      previous = position;
    }
    const core: Uint8Array = await BundledText.unpack(frame.subarray(start), total - removed);
    if (!withTexts) { return core; }
    const storyFrame: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent(path + '.stories.z');
    const stories: Uint8Array = await BundledText.unpack(storyFrame, removed);
    const result: Uint8Array = new Uint8Array(total);
    let kept: number = 0;
    let restored: number = 0;
    for (let i: number = 12; i < start; i += 8) {
      const end: number = index.getUint32(i, true);
      const size: number = index.getUint32(i + 4, true);
      result.set(core.subarray(kept, end), kept + restored);
      result.set(stories.subarray(restored, restored + size), end + restored);
      kept = end;
      restored += size;
    }
    result.set(core.subarray(kept), kept + restored);
    return result;
  }

  static async unpack(frame: Uint8Array, expected: number = 0): Promise<Uint8Array> {
    if (frame.byteLength <= 4 || frame.byteLength > BundledText.MAX_BYTES) { throw new Error('Invalid text frame'); }
    const size: number = new DataView(frame.buffer as ArrayBuffer, frame.byteOffset, 4).getUint32(0, true);
    if (size <= 0 || size > BundledText.MAX_BYTES || (expected > 0 && expected !== size)) {
      throw new Error('Invalid text size');
    }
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
