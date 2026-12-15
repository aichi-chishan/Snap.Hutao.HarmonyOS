import { taskpool } from '@kit.ArkTS';
import { HarmonySnapshotReadIo } from './HarmonySnapshotIo';
import { GameDataManifest, GameDataManifestPolicy, GameDataSource, ItemType } from './GameDataManifestPolicy';

/** Only immutable receipts can describe a retired version. Unknown files or even extra directories
 * leave the whole tree in place. A recheck also returns the exact identities to remove after staging. */
export function inspectInactiveSnapshot(io: HarmonySnapshotReadIo, folder: string, id: string, detailed: boolean): string[] {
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
