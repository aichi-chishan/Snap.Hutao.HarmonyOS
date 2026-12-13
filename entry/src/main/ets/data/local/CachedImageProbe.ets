import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';

/** Only used after a renderer error. Normal cache hits do not pay for an extra decode. */
export class CachedImageProbe {
  private static readonly suspects: Set<string> = new Set<string>();

  /** A render failure is only a hint. Never open, replace or delete a path supplied by the UI. */
  static report(uri: string): void {
    if (!uri.startsWith('file://')) { return; }
    try {
      const path: string = new fileUri.FileUri(uri).path;
      if (!path) { return; }
      const suspects: Set<string> = CachedImageProbe.suspects;
      suspects.delete(path);
      suspects.add(path);
      if (suspects.size > 128) {
        const first: string | undefined = suspects.values().next().value;
        if (first !== undefined) { suspects.delete(first); }
      }
    } catch (_) {}
  }

  static suspect(path: string): boolean { return CachedImageProbe.suspects.has(path); }
  static verified(path: string): void { CachedImageProbe.suspects.delete(path); }

  static async content(bytes: Uint8Array): Promise<boolean> {
    if (bytes.byteLength === 0 || bytes.byteLength > 16 * 1024 * 1024) { return false; }
    try {
      const buffer: ArrayBuffer = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength ?
        bytes.buffer as ArrayBuffer : new Uint8Array(bytes).buffer as ArrayBuffer;
      return await CachedImageProbe.decode(image.createImageSource(buffer));
    } catch (_) { return false; }
  }

  static async file(path: string): Promise<boolean> {
    let file: fileIo.File | undefined;
    try {
      file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
      const stat: fileIo.Stat = await fileIo.stat(file.fd);
      if (!stat.isFile() || stat.size <= 0 || stat.size > 16 * 1024 * 1024) { return false; }
      return await CachedImageProbe.decode(image.createImageSource(file.fd));
    } catch (_) { return false; }
    finally { if (file !== undefined) { await fileIo.close(file).catch((): void => {}); } }
  }

  private static async decode(source: image.ImageSource): Promise<boolean> {
    let pixels: image.PixelMap | undefined;
    try {
      const info: image.ImageInfo = await source.getImageInfo();
      if (info.size.width <= 0 || info.size.height <= 0 || info.size.width > 8192 || info.size.height > 8192 ||
        info.size.width * info.size.height > 32 * 1024 * 1024) { return false; }
      const size: image.Size = { width: Math.min(32, info.size.width), height: Math.min(32, info.size.height) };
      const options: image.DecodingOptions = { desiredSize: size };
      pixels = await source.createPixelMap(options);
      return pixels !== undefined;
    } finally {
      if (pixels !== undefined) { await pixels.release().catch((): void => {}); }
      await source.release().catch((): void => {});
    }
  }
}
