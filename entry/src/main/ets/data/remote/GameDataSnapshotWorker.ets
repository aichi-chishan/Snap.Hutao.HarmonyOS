import { taskpool } from '@kit.ArkTS';
import { HarmonySnapshotReadIo } from './HarmonySnapshotIo';
import { GameDataSnapshotStore } from './GameDataSnapshotStore';
import { GameDataItem, GameDataManifest, GameDataSource, GameDataManifestPolicy, GameDataMissingAvatarError, ItemType } from './GameDataManifestPolicy';

/** Only immutable receipts can describe a retired version. Unknown files or even extra directories
 * leave the whole tree in place. A recheck also returns the exact identities to remove after staging. */
function inspectInactiveSnapshot(io: HarmonySnapshotReadIo, folder: string, id: string, detailed: boolean): string[] {
  const manifestPath: string = folder + '/complete.json';
  const bytes: Uint8Array = io.read(manifestPath, GameDataManifestPolicy.MAX_MANIFEST_BYTES);
  const text: string = io.decode(bytes);
  const source: GameDataSource = new GameDataSource();
  source.ref = id.substring(0, 40);
  const receipt: Record<string, Object> = GameDataManifestPolicy.object(GameDataManifestPolicy.parseJson(text), 'receipt');
  if (receipt['sourceRevision'] !== source.ref) { throw new Error('旧版本记录不完整'); }
  const manifest: GameDataManifest = GameDataManifestPolicy.parse(text, source, source.ref, true);
  const folders: Set<string> = new Set<string>();
  const paths: Set<string> = new Set<string>();
  paths.add('complete.json');
  for (const item of manifest.items) {
    if (!item.size || !item.sha256) { throw new Error('缺少旧文件校验信息'); }
    paths.add(item.path);
    const parent: string = item.path.slice(0, item.path.lastIndexOf('/'));
    folders.add(parent);
    if (item.type === ItemType.Icon) { folders.add('icons'); }
  }
  const stack: string[] = [''];
  let count: number = 0;
  const limit: number = paths.size + folders.size;
  while (stack.length > 0) {
    if (taskpool.Task.isCanceled()) { throw new Error('扫描已取消'); }
    const relative: string = stack.pop() ?? '';
    const directory: string = relative ? folder + '/' + relative : folder;
    const names: string[] = io.children(directory, limit - count);
    for (const name of names) {
      const child: string = relative ? relative + '/' + name : name;
      if (folders.has(child)) { stack.push(child); }
      else if (!paths.has(child)) { throw new Error('旧版本中有未识别文件'); }
    }
    count += names.length;
  }
  if (count !== limit) { throw new Error('旧版本文件清单不完整'); }

  const records: string[] = [];
  let size: number = bytes.length;
  for (const item of manifest.items) {
    if (taskpool.Task.isCanceled()) { throw new Error('扫描已取消'); }
    const path: string = folder + '/' + item.path;
    const file: Uint8Array = io.read(path, item.size);
    if (file.length !== item.size || io.sha256(file) !== item.sha256) { throw new Error('旧版本文件已变化'); }
    records.push(item.path, String(file.length), io.fileIdentity(path));
    size += file.length;
  }
  records.push('complete.json', String(bytes.length), io.fileIdentity(manifestPath));
  const signature: string = io.sha256(io.encode(records.join('\n')));
  const result: string[] = ['retirement', io.root, id, manifest.channelVersion, String(paths.size), String(size),
    signature, io.sha256(bytes)];
  return detailed ? result.concat(records) : result;
}

/** Read-only verification. A reuse batch returns candidate bytes for native async hashing by the writer. */
@Concurrent
export function prepareGameDataSnapshot(filesDir: string, mode: string, id: string, itemText: string = '',
  expectedHash: string = ''): string[] | ArrayBuffer | ArrayBuffer[] {
  if (taskpool.Task.isCanceled()) { throw new Error('快照校验已取消'); }
  const io: HarmonySnapshotReadIo = new HarmonySnapshotReadIo(filesDir);
  const store: GameDataSnapshotStore = new GameDataSnapshotStore(io.root, io);
  let result: string[] | ArrayBuffer | ArrayBuffer[];
  const languageRead: boolean = mode === 'language';
  if (mode === 'retiredList') {
    const folder: string = io.root + '/snapshots';
    const names: string[] = io.exists(folder) ? io.children(folder, 4096) : [];
    result = ['retiredList', io.root].concat(names.filter((name: string): boolean => GameDataSnapshotStore.validId(name)));
  } else if (mode === 'retired' || mode === 'retiredFiles') {
    result = inspectInactiveSnapshot(io, store.snapshotPath(id), id, mode === 'retiredFiles');
  } else if (mode === 'usage') {
    if (!GameDataSnapshotStore.validId(id)) { throw new Error('游戏数据扫描任务无效'); }
    const used: number = io.usedBytes((): boolean => taskpool.Task.isCanceled());
    result = ['usage', io.root, id, String(used)];
  } else if (mode === 'reuse' || mode === 'verifyIcons') {
    if (itemText.length > GameDataManifestPolicy.REUSE_BATCH_COUNT * 2048) { throw new Error('快照复用请求过大'); }
    const entries: Object[] = GameDataManifestPolicy.array(GameDataManifestPolicy.parseJson(itemText), 'batch');
    if (!entries.length || entries.length > GameDataManifestPolicy.REUSE_BATCH_COUNT) { throw new Error('快照复用数量无效'); }
    const directory: string = mode === 'reuse' ? store.snapshotPath(id) : store.stagingPath(id);
    const buffers: ArrayBuffer[] = [];
    let total: number = 0;
    for (const entry of entries) {
      if (taskpool.Task.isCanceled()) { throw new Error('快照校验已取消'); }
      const item: GameDataItem = GameDataManifestPolicy.workerItem(entry);
      total += item.size;
      if (item.size === 0 || (entries.length > 1 && total > GameDataManifestPolicy.REUSE_BATCH_BYTES)) {
        throw new Error('快照复用尺寸无效');
      }
      const path: string = `${directory}/${item.path}`;
      if (mode === 'reuse') {
        // A missing file is a cache miss only for that path. No fallback is allowed for staged readback.
        try { buffers.push(io.read(path, item.size).buffer as ArrayBuffer); }
        catch (_) { buffers.push(new ArrayBuffer(0)); }
      } else {
        if (item.type !== ItemType.Icon) { throw new Error('批量图标校验类型无效'); }
        const bytes: Uint8Array = io.read(path, item.size);
        GameDataManifestPolicy.validateBytes(item, bytes, io.sha256(bytes));
      }
    }
    result = mode === 'reuse' ? buffers : ['verifyIcons', io.root, id, itemText];
  } else if (mode === 'file' || languageRead) {
    if (itemText.length > 2048 || expectedHash.length !== 64 || !/^[0-9a-f]{64}$/.test(expectedHash)) { throw new Error('文件校验归属无效'); }
    const item: GameDataItem = GameDataManifestPolicy.workerItem(GameDataManifestPolicy.parseJson(itemText));
    const languageFile: boolean = GameDataManifestPolicy.isLanguagePath(item.path);
    if (languageRead && (!languageFile || item.size === 0)) { throw new Error('语言文件校验收据无效'); }
    const limit: number = GameDataManifestPolicy.maxFileBytes(item.path);
    const directory: string = languageRead ? store.snapshotPath(id) : store.stagingPath(id);
    const bytes: Uint8Array = io.read(`${directory}/${item.path}`, item.size > 0 ? item.size : limit);
    const hash: string = io.sha256(bytes); GameDataManifestPolicy.validateBytes(item, bytes, hash);
    if (hash !== expectedHash) { throw new Error('文件摘要与校验任务不一致'); }
    const receipt: string[] = ['file', io.root, id, itemText, String(bytes.length), hash];
    if (languageFile) { GameDataManifestPolicy.validateLanguageText(item.path, io.decode(bytes)); }
    else if (item.path === GameDataManifestPolicy.AVATAR_PATH) {
      // Bind the coverage result to the same file receipt. All other errors still fail the worker.
      try { GameDataManifestPolicy.validateAvatarCoverage(io.decode(bytes)); receipt.push('0'); }
      catch (error) {
        if (!(error instanceof GameDataMissingAvatarError)) { throw error as Error; }
        receipt.push(String(error.avatarId));
      }
    } else if (item.type === ItemType.Text) { GameDataManifestPolicy.parseJson(io.decode(bytes)); }
    result = languageRead ? bytes.buffer as ArrayBuffer : receipt;
  } else { result = store.prepare(mode, id); }
  io.verifyUnchanged();
  if (taskpool.Task.isCanceled()) { throw new Error('快照校验已取消'); }
  return result;
}
