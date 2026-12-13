import { relationalStore } from '@kit.ArkData';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { AppContextProvider } from '../../common/AppContext';
import { WindowsImportError, WindowsImportIssue } from '../../model/WindowsArchive';
import { WindowsSchema } from './WindowsSchema';

/** FilePicker grants are temporary. Never attach the source to the live database, copy it or retain its path. */
export class WindowsDatabase {
  private static readonly MAX_SIZE: number = 512 * 1024 * 1024;
  private static pending: Promise<void> = Promise.resolve();

  static check(current: () => boolean): void {
    if (!current()) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
  }

  static async pause(current: () => boolean): Promise<void> {
    await new Promise<void>((resolve): void => { setTimeout((): void => resolve(), 0); });
    WindowsDatabase.check(current);
  }

  static async read(uri: string, expected: string, current: () => boolean,
    visit: (store: relationalStore.RdbStore, stamp: string, schema: number) => Promise<void>): Promise<void> {
    // Serialize use of the same read-only store across dismiss/reopen, including close().
    const previous: Promise<void> = WindowsDatabase.pending;
    let release: () => void = (): void => {};
    WindowsDatabase.pending = new Promise<void>((resolve): void => { release = resolve; });
    await previous;
    let issue: WindowsImportIssue = WindowsImportIssue.File;
    try {
      WindowsDatabase.check(current);
      const config: relationalStore.StoreConfig = WindowsDatabase.config(uri);
      const before: string = await WindowsDatabase.stamp(uri);
      if (expected && before !== expected) { throw new WindowsImportError(WindowsImportIssue.Changed); }
      WindowsDatabase.check(current);
      const store: relationalStore.RdbStore = await relationalStore.getRdbStore(AppContextProvider.getAppContext(), config);
      try {
        issue = WindowsImportIssue.Schema;
        const schema: number = await WindowsSchema.verify(store);
        WindowsDatabase.check(current);
        issue = WindowsImportIssue.Data;
        await visit(store, before, schema);
      } finally {
        await store.close();
      }
      WindowsDatabase.check(current);
      issue = WindowsImportIssue.Changed;
      if (before !== await WindowsDatabase.stamp(uri)) { throw new WindowsImportError(issue); }
    } catch (error) {
      if (error instanceof WindowsImportError) { throw error; }
      // Native file and SQLite errors may contain the original path or other private details.
      throw new WindowsImportError(issue);
    } finally { release(); }
  }

  private static config(uri: string): relationalStore.StoreConfig {
    if (!uri.startsWith('file://') || /[?#]/.test(uri)) { throw new WindowsImportError(WindowsImportIssue.File); }
    const path: string = new fileUri.FileUri(uri).path;
    const slash: number = path.lastIndexOf('/');
    const name: string = path.slice(slash + 1);
    if (slash <= 0 || !path.startsWith('/') || /[\\\x00-\x1f\x7f]/.test(path) ||
      path.slice(1).split('/').some((part: string): boolean => !part || part === '.' || part === '..') ||
      !/^.+\.db$/i.test(name)) { throw new WindowsImportError(WindowsImportIssue.File); }
    const config: relationalStore.StoreConfig = {
      name: name, rootDir: path.slice(0, slash), securityLevel: relationalStore.SecurityLevel.S3,
      isReadOnly: true, allowRebuild: false, encrypt: false
    };
    return config;
  }

  private static async stamp(uri: string): Promise<string> {
    const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat: fileIo.Stat = await fileIo.stat(file.fd);
      if (stat.size > WindowsDatabase.MAX_SIZE) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
      if (!stat.isFile() || stat.size < 512) { throw new WindowsImportError(WindowsImportIssue.File); }
      const header: ArrayBuffer = new ArrayBuffer(100);
      if (await fileIo.read(file.fd, header) !== header.byteLength) { throw new WindowsImportError(WindowsImportIssue.File); }
      const bytes: Uint8Array = new Uint8Array(header);
      const magic: string = 'SQLite format 3\x00';
      for (let i: number = 0; i < magic.length; i++) {
        if (bytes[i] !== magic.charCodeAt(i)) { throw new WindowsImportError(WindowsImportIssue.File); }
      }
      const view: DataView = new DataView(header);
      const page: number = view.getUint16(16) === 1 ? 65536 : view.getUint16(16);
      if (page < 512 || (page & (page - 1)) !== 0 || stat.size % page !== 0) {
        throw new WindowsImportError(WindowsImportIssue.File);
      }
      // SQLite change counter, page count and schema cookie supplement filesystem identity and mtime.
      return `${stat.ino}:${stat.size}:${stat.mtime}:${view.getUint32(24)}:${view.getUint32(28)}:${view.getUint32(40)}`;
    } finally { await fileIo.close(file); }
  }
}
