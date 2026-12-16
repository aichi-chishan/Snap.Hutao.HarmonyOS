import { relationalStore } from '@kit.ArkData';
import { CharacterArchive, CharacterArchiveCodec, CharacterArchiveRow } from '../../model/CharacterArchive';
import { DatabaseRestoreState } from '../db/DatabaseRestoreState';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';

/** User-owned offline snapshots. The live per-UID network cache is never read or written here. */
export class CharacterArchiveRepo {
  static async list(): Promise<CharacterArchive[]> {
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
      `SELECT a.id, a.uid, a.created_at, a.source,
        (SELECT COUNT(*) FROM character_archive_items i WHERE i.archive_id = a.id)
       FROM character_archives a ORDER BY a.created_at DESC, a.id DESC`);
    const archives: CharacterArchive[] = [];
    try {
      while (rs.goToNextRow()) {
        const archive: CharacterArchive = new CharacterArchive();
        archive.id = rs.getLong(0);
        archive.uid = rs.getString(1);
        archive.createdAt = rs.getLong(2);
        archive.source = rs.getString(3);
        archive.count = rs.getLong(4);
        archives.push(archive);
      }
    } finally { rs.close(); }
    return archives;
  }

  static async read(expected: CharacterArchive, current: () => boolean): Promise<CharacterArchiveRow[]> {
    if (!current()) { return []; }
    if (expected.count < 1 || expected.count > CharacterArchiveCodec.MAX_ROWS) { throw new Error('角色快照大小无效'); }
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
      `SELECT i.avatar_id, i.raw_json FROM character_archive_items i
       JOIN character_archives a ON a.id = i.archive_id
       WHERE a.id = ? AND a.uid = ? AND a.created_at = ? AND a.source = ? ORDER BY i.rowid LIMIT ?`,
      [expected.id, expected.uid, expected.createdAt, expected.source, expected.count + 1]);
    const rows: CharacterArchiveRow[] = [];
    let bytes: number = 0;
    let lastYield: number = 0;
    try {
      if (!current()) { return []; }
      while (rs.goToNextRow()) {
        const json: string = rs.getString(1);
        bytes += CharacterArchiveCodec.byteLength(json);
        if (bytes > CharacterArchiveCodec.MAX_BYTES) { throw new Error('角色快照超过大小限制'); }
        rows.push(new CharacterArchiveRow(rs.getLong(0), json));
        if (rows.length < expected.count && (rows.length % 32 === 0 || bytes - lastYield >= 512 * 1024)) {
          lastYield = bytes;
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
          if (!current()) { return []; }
        }
      }
    } finally { rs.close(); }
    if (rows.length !== expected.count) { throw new Error('角色快照已变更'); }
    return rows;
  }

  static async create(uid: string, source: string, rows: CharacterArchiveRow[],
    current?: () => boolean, report?: (processed: number, committing: boolean) => void): Promise<CharacterArchive> {
    const version: number = DatabaseRestoreState.version();
    if (version < 0) { throw new Error('正在还原数据'); }
    if (!CharacterArchiveCodec.cnUid(uid) || (source !== 'windows' && source !== 'local') ||
      rows.length < 1 || rows.length > CharacterArchiveCodec.MAX_ROWS) { throw new Error('角色快照信息无效'); }
    const archive: CharacterArchive = new CharacterArchive();
    archive.uid = uid;
    archive.source = source;
    archive.count = rows.length;
    archive.createdAt = Date.now();
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      if (!DatabaseRestoreState.current(version) || (current && !current())) { throw new Error('角色快照已取消'); }
      report?.(0, false);
      archive.id = await tx.insert('character_archives', { 'uid': uid, 'source': source, 'created_at': archive.createdAt });
      if (archive.id < 1) { throw new Error('创建角色快照失败'); }
      let bytes: number = 0;
      for (let index: number = 0; index < rows.length; index += 8) {
        if (!DatabaseRestoreState.current(version) || (current && !current())) { throw new Error('角色快照已取消'); }
        const values: relationalStore.ValuesBucket[] = [];
        for (const row of rows.slice(index, index + 8)) {
          CharacterArchiveCodec.detail(row.json, uid, row.avatarId);
          bytes += CharacterArchiveCodec.byteLength(row.json);
          if (bytes > CharacterArchiveCodec.MAX_BYTES) { throw new Error('角色快照超过大小限制'); }
          values.push({ 'archive_id': archive.id, 'avatar_id': row.avatarId, 'raw_json': row.json });
        }
        if (await tx.batchInsert('character_archive_items', values) !== values.length) {
          throw new Error('写入角色详情不完整');
        }
        report?.(index + values.length, false);
      }
      if (!DatabaseRestoreState.current(version) || (current && !current())) { throw new Error('角色快照已取消'); }
      report?.(rows.length, true);
      await tx.commit();
      return archive;
    } catch (_) {
      await tx.rollback();
      throw new Error('无法保存角色快照');
    }
  }

  static async remove(expected: CharacterArchive, current?: () => boolean): Promise<void> {
    const version: number = DatabaseRestoreState.version();
    if (version < 0) { throw new Error('正在还原数据'); }
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      if (!DatabaseRestoreState.current(version) || (current && !current())) { throw new Error('角色快照已变更'); }
      const items: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('character_archive_items');
      items.equalTo('archive_id', expected.id);
      const archive: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('character_archives');
      archive.equalTo('id', expected.id).equalTo('uid', expected.uid)
        .equalTo('created_at', expected.createdAt).equalTo('source', expected.source);
      if (await tx.delete(items) !== expected.count || await tx.delete(archive) !== 1) {
        throw new Error('角色快照已变更');
      }
      if (!DatabaseRestoreState.current(version) || (current && !current())) { throw new Error('角色快照已变更'); }
      await tx.commit();
    } catch (_) {
      await tx.rollback();
      throw new Error('未能删除角色快照，请刷新后重试');
    }
  }
}
