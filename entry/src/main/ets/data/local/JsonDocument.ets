import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';

/** File picker documents only. Keep the native byte buffer bounded even when JSON is large. */
export class JsonDocument {
  private static readonly READ_BYTES: number = 256 * 1024;
  private static readonly WRITE_UNITS: number = 128 * 1024;
  private readonly text: string;

  private constructor(text: string) { this.text = text; }

  private static ensureCurrent(current: () => boolean): void {
    if (!current()) { throw new Error('文件操作已取消'); }
  }

  static async read(uri: string, limit: number, current: () => boolean): Promise<string> {
    JsonDocument.ensureCurrent(current);
    const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const before: fileIo.Stat = await fileIo.stat(file.fd);
      const size: number = before.size;
      if (!Number.isSafeInteger(size) || size < 1 || size > limit) {
        throw new Error(`文件为空或超过 ${limit / 1048576} MiB 限制`);
      }
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: true });
      const buffer: ArrayBuffer = new ArrayBuffer(Math.min(size, JsonDocument.READ_BYTES));
      const parts: string[] = [];
      let consumed: number = 0;
      while (consumed < size) {
        JsonDocument.ensureCurrent(current);
        const length: number = Math.min(buffer.byteLength, size - consumed);
        // Omitting offset advances the same descriptor, even for non-path picker URIs.
        const read: number = await fileIo.read(file.fd, buffer, { length: length });
        if (read !== length) { throw new Error('文件读取不完整，请重新选择'); }
        consumed += read;
        try {
          parts.push(decoder.decodeToString(new Uint8Array(buffer, 0, read), { stream: consumed < size }));
        } catch (_) { throw new Error('请使用有效的 UTF-8 JSON 文件'); }
      }
      const after: fileIo.Stat = await fileIo.stat(file.fd);
      if (after.size !== size || after.mtime !== before.mtime) { throw new Error('读取期间文件发生变化，请重新选择'); }
      JsonDocument.ensureCurrent(current);
      const text: string = parts.join('');
      return text.charCodeAt(0) === 0xFEFF ? text.substring(1) : text;
    } finally { await fileIo.close(file); }
  }

  private static endOfChunk(text: string, start: number): number {
    const end: number = Math.min(start + JsonDocument.WRITE_UNITS, text.length);
    const last: number = text.charCodeAt(end - 1);
    return end < text.length && last >= 0xD800 && last <= 0xDBFF ? end - 1 : end;
  }

  /** Check the UTF-8 limit before opening the picker or touching its destination. */
  static async prepare(text: string, limit: number, current?: () => boolean): Promise<JsonDocument> {
    if (current) { JsonDocument.ensureCurrent(current); }
    const message: string = `导出内容为空或超过 ${limit / 1048576} MiB 限制`;
    if (text.length < 1 || text.length > limit) { throw new Error(message); }
    if (text.length * 3 > limit) {
      const encoder: util.TextEncoder = util.TextEncoder.create('utf-8');
      let bytes: number = 0;
      let chunks: number = 0;
      let start: number = 0;
      while (start < text.length) {
        const end: number = JsonDocument.endOfChunk(text, start);
        bytes += encoder.encodeInto(text.substring(start, end)).byteLength;
        if (bytes > limit) { throw new Error(message); }
        start = end;
        if (++chunks % 8 === 0) {
          await new Promise<void>((resolve) => { setTimeout(resolve, 0); });
          if (current) { JsonDocument.ensureCurrent(current); }
        }
      }
    }
    return new JsonDocument(text);
  }

  async write(uri: string, current: () => boolean): Promise<void> {
    JsonDocument.ensureCurrent(current);
    const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_WRITE);
    let started: boolean = false;
    try {
      JsonDocument.ensureCurrent(current);
      // Check ownership before truncation. Finish an accepted write even if the page later closes.
      await fileIo.truncate(file.fd, 0);
      started = true;
      const encoder: util.TextEncoder = util.TextEncoder.create('utf-8');
      let total: number = 0;
      let start: number = 0;
      while (start < this.text.length) {
        const end: number = JsonDocument.endOfChunk(this.text, start);
        const bytes: Uint8Array = encoder.encodeInto(this.text.substring(start, end));
        const buffer: ArrayBuffer = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength
          ? bytes.buffer as ArrayBuffer : bytes.slice().buffer as ArrayBuffer;
        const written: number = await fileIo.write(file.fd, buffer);
        if (written !== bytes.byteLength) { throw new Error('short write'); }
        total += written;
        start = end;
      }
      await fileIo.fsync(file.fd);
      if ((await fileIo.stat(file.fd)).size !== total) { throw new Error('unexpected length'); }
    } catch (error) {
      if (!started) { throw new Error((error as Error).message); }
      // Only clear bytes from our own already-truncated output, never a pre-existing document on cancellation.
      try { await fileIo.truncate(file.fd, 0); } catch (_) { /* The document provider can also reject cleanup. */ }
      throw new Error('文件写入不完整，请检查剩余空间后重新导出');
    } finally { await fileIo.close(file); }
  }
}
