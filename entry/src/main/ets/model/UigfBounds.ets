import { UigfError } from './UigfError';

enum UigfScope {
  Other,
  Root,
  Info,
  Sections,
  Archive,
  List,
  Row,
}

/** One frame per nesting depth. Only keys consumed by this importer affect a Genshin archive. */
class UigfFrame {
  private static readonly root: Set<string> = new Set(['info', 'hk4e', 'hk4e_ugc', 'list']);
  private static readonly info: Set<string> = new Set(['uid', 'region_time_zone', 'version', 'uigf_version',
    'export_timestamp', 'export_time', 'export_app', 'export_app_version']);
  private static readonly archive: Set<string> = new Set(['uid', 'timezone', 'list']);
  private static readonly row: Set<string> = new Set(['id', 'uid', 'item_id', 'name', 'item_name', 'item_type',
    'gacha_type', 'uigf_gacha_type', 'op_gacha_type', 'rank_type', 'schedule_id', 'count', 'time']);
  private static readonly integers: Set<string> = new Set(['uid', 'region_time_zone', 'timezone', 'id', 'item_id',
    'gacha_type', 'uigf_gacha_type', 'op_gacha_type', 'rank_type', 'schedule_id', 'count', 'export_timestamp']);

  scope: UigfScope = UigfScope.Other;
  field: string = '';
  expectingKey: boolean = false;
  integer: boolean = false;
  private keys: Set<string> | undefined = undefined;
  private readonly seen: Set<string> = new Set<string>();

  enter(object: boolean, parent?: UigfFrame): void {
    this.scope = UigfScope.Other;
    this.field = '';
    this.integer = false;
    this.keys = undefined;
    this.seen.clear();
    if (!parent) {
      if (object) { this.scope = UigfScope.Root; this.keys = UigfFrame.root; }
    } else if (object) {
      if (parent.scope === UigfScope.Root && parent.field === 'info') {
        this.scope = UigfScope.Info;
        this.keys = UigfFrame.info;
      } else if (parent.scope === UigfScope.Sections) {
        this.scope = UigfScope.Archive;
        this.keys = UigfFrame.archive;
      } else if (parent.scope === UigfScope.List) {
        this.scope = UigfScope.Row;
        this.keys = UigfFrame.row;
      }
    } else if (parent.scope === UigfScope.Root && (parent.field === 'hk4e' || parent.field === 'hk4e_ugc')) {
      this.scope = UigfScope.Sections;
    } else if ((parent.scope === UigfScope.Root || parent.scope === UigfScope.Archive) && parent.field === 'list') {
      this.scope = UigfScope.List;
    }
    this.expectingKey = this.keys !== undefined;
  }

  nextField(): void {
    this.field = '';
    this.integer = false;
    this.expectingKey = this.keys !== undefined;
  }

  key(text: string, start: number, end: number): void {
    this.expectingKey = false;
    // Recognized keys are ASCII with at most 18 characters, each possibly encoded as \uXXXX.
    if (!this.keys || end - start > 108) { return; }
    let key: string = text.substring(start, end);
    if (key.includes('\\')) {
      key = key.replace(/\\u([0-9a-fA-F]{4})/g, (_: string, hex: string): string =>
        String.fromCharCode(Number.parseInt(hex, 16)));
    }
    if (!this.keys.has(key)) { return; }
    if (this.seen.has(key)) { throw new UigfError('UIGF 字段重复：' + key); }
    this.seen.add(key);
    this.field = key;
    this.integer = UigfFrame.integers.has(key);
  }
}

/** Independent bounds apply before parsing, normalization, transfer, and hydration. */
export class UigfBounds {
  static readonly MAX_BYTES: number = 32 * 1024 * 1024;
  static readonly MAX_TEXT_UNITS: number = 32 * 1024 * 1024;
  static readonly MAX_ARCHIVES: number = 1024;
  static readonly MAX_ROWS: number = 262144;
  static readonly MAX_DEPTH: number = 32;
  static readonly MAX_FIELD_UNITS: number = 4096;
  static readonly MAX_WIRE_UNITS: number = 48 * 1024 * 1024;
  static readonly WAIT_MS: number = 30000;

  /** Validate the original tokens before JSON.parse can round a numeric literal or discard a repeated field. */
  static preflight(text: string, checkpoint?: () => void): void {
    if (text.length === 0 || text.length > UigfBounds.MAX_TEXT_UNITS) { throw new UigfError('UIGF 文件为空或超过 32 Mi 字符限制'); }
    const frames: UigfFrame[] = [];
    let depth: number = 0;
    let quote: number = -1;
    let escaped: boolean = false;
    let rows: number = 0;
    let bytes: number = text.length;
    for (let i: number = 0; i < text.length; i++) {
      if (i % 4096 === 0) { checkpoint?.(); }
      const code: number = text.charCodeAt(i);
      if (code >= 128) {
        // text.length already includes both code units of a surrogate pair.
        const paired: boolean = code >= 0xDC00 && code <= 0xDFFF && i > 0 &&
          text.charCodeAt(i - 1) >= 0xD800 && text.charCodeAt(i - 1) <= 0xDBFF;
        if (!paired) { bytes += code < 2048 ? 1 : 2; }
        if (bytes > UigfBounds.MAX_BYTES) { throw new UigfError('UIGF 文件超过 32 MiB 限制'); }
      }
      const c: string = text.charAt(i);
      if (quote >= 0) {
        if (escaped) { escaped = false; }
        else if (c === '\\') { escaped = true; }
        else if (c === '"') {
          if (depth > 0 && frames[depth - 1].expectingKey) { frames[depth - 1].key(text, quote + 1, i); }
          quote = -1;
        }
      } else if (c === '"') {
        quote = i;
      } else if (c === '{' || c === '[') {
        if (depth >= UigfBounds.MAX_DEPTH) { throw new UigfError('UIGF JSON 嵌套超过 32 层限制'); }
        if (depth === frames.length) { frames.push(new UigfFrame()); }
        const frame: UigfFrame = frames[depth];
        frame.enter(c === '{', depth > 0 ? frames[depth - 1] : undefined);
        if (frame.scope === UigfScope.Row && ++rows > UigfBounds.MAX_ROWS) {
          throw new UigfError('UIGF 原始记录超过 262144 条，请拆分文件');
        }
        depth++;
      } else if (c === '}' || c === ']') {
        if (--depth < 0) { throw new UigfError('UIGF JSON 格式无效'); }
      } else if (depth > 0 && c === ',') {
        frames[depth - 1].nextField();
      } else if (depth > 0 && (c === '.' || c === 'e' || c === 'E') && frames[depth - 1].integer) {
        throw new UigfError('UIGF 字段必须是十进制整数：' + frames[depth - 1].field);
      }
    }
    if (quote >= 0 || depth !== 0) { throw new UigfError('UIGF JSON 格式无效'); }
    if (bytes > UigfBounds.MAX_BYTES) { throw new UigfError('UIGF 文件超过 32 MiB 限制'); }
    checkpoint?.();
  }
}
