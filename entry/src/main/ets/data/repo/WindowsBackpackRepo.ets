import { relationalStore } from '@kit.ArkData';
import { BackpackImport } from '../../model/BackpackData';
import { UIIFCodec } from '../../model/UIIFCodec';
import { WindowsArchive, WindowsField, WindowsImportError, WindowsImportIssue } from '../../model/WindowsArchive';
import { WindowsBackpack, WindowsBagRow } from '../../model/WindowsBackpack';
import { WindowsDatabase } from '../db/WindowsDatabase';
import { WindowsSchema } from '../db/WindowsSchema';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';

export class WindowsBackpackRepo {
  static async read(store: relationalStore.RdbStore, schema: number, archive: WindowsArchive, bag: WindowsBackpack,
    current: () => boolean): Promise<void> {
    if (schema < WindowsSchema.BACKPACK) { throw new WindowsImportError(WindowsImportIssue.Schema); }
    if (archive.count > UIIFCodec.MAX_ITEMS) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
    const extra: string = schema >= WindowsSchema.EXTRA_AFFIXES
      ? "COALESCE(b.PurchasedAppendPropIdListJson,''), COALESCE(b.DefiniteAppendPropIdListJson,'')" : "'', ''";
    const owner: string = schema >= WindowsSchema.EQUIPPED ? "COALESCE(CAST(b.EquippedAvatarId AS TEXT),'')" : "''";
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT CAST(b.ItemId AS TEXT), CAST(b.Guid AS TEXT), CAST(b.Count AS TEXT),
        CAST(b.Level AS TEXT), CAST(b.PromoteLevel AS TEXT), CAST(b.RefinementRank AS TEXT),
        COALESCE(CAST(b.MainPropId AS TEXT),'0'), COALESCE(b.AppendPropIdListJson,''),
        CAST(b.IsLocked AS TEXT), CAST(b.IsMarked AS TEXT), ${extra}, ${owner}
        FROM backpack_items b WHERE b.ArchiveId = ? ORDER BY b.rowid LIMIT ?`, [archive.id, archive.count + 1]);
    try {
      const row: WindowsBagRow = new WindowsBagRow();
      while (rs.goToNextRow()) {
        row.itemId = WindowsField.number(rs.getString(0), 1);
        row.guid = rs.getString(1);
        row.count = WindowsField.number(rs.getString(2));
        row.level = WindowsField.number(rs.getString(3));
        row.promote = WindowsField.number(rs.getString(4));
        row.refinement = WindowsField.number(rs.getString(5));
        row.main = WindowsField.number(rs.getString(6));
        row.rolls = rs.getString(7);
        row.locked = WindowsField.number(rs.getString(8), 0, 1) === 1;
        row.marked = WindowsField.number(rs.getString(9), 0, 1) === 1;
        row.purchased = rs.getString(10);
        row.definite = rs.getString(11);
        const equipped: string = rs.getString(12);
        row.equipped = equipped ? WindowsField.number(equipped) : undefined;
        bag.add(row);
        if (bag.result.items.length % 256 === 0) { await WindowsDatabase.pause(current); }
      }
    } finally { rs.close(); }
    if (bag.result.items.length !== archive.count) { throw new WindowsImportError(WindowsImportIssue.Changed); }
  }

  /** Only a reviewed, separate copy can be inserted. Never replace an existing snapshot or change selection. */
  static async insert(archive: WindowsArchive, uid: string, bag: BackpackImport,
    report?: (processed: number, committing: boolean) => void): Promise<string> {
    if (bag.items.length !== archive.count || !archive.count || !archive.title || archive.title.length > 80) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    UIIFCodec.validateUid(uid);
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      const names: Set<string> = new Set<string>();
      const existing: relationalStore.ResultSet = await tx.query(new relationalStore.RdbPredicates('backpack_archives'), ['name']);
      try {
        while (existing.goToNextRow()) { names.add(existing.getString(existing.getColumnIndex('name'))); }
      } finally { existing.close(); }
      let title: string = archive.title;
      let suffix: number = 2;
      while (names.has(title)) {
        const ending: string = ` (${suffix++})`;
        title = archive.title.slice(0, 80 - ending.length).replace(/[\ud800-\udbff]$/, '') + ending;
      }
      const now: number = Date.now();
      report?.(0, false);
      const id: number = await tx.insert('backpack_archives', {
        'name': title, 'uid': uid, 'is_selected': 0, 'created_at': now, 'updated_at': now,
        'source': bag.source, 'document_json': bag.documentJson
      });
      if (id <= 0) { throw new WindowsImportError(WindowsImportIssue.Write); }
      const batch: relationalStore.ValuesBucket[] = [];
      let processed: number = 0;
      for (const item of bag.items) {
        batch.push({ 'archive_id': id, 'instance_id': item.instanceId, 'item_id': item.itemId,
          'kind': item.kind, 'category': item.category, 'raw_json': item.rawJson });
        processed++;
        if (batch.length === 500) {
          await WindowsBackpackRepo.flush(tx, batch);
          report?.(processed, false);
        }
      }
      await WindowsBackpackRepo.flush(tx, batch);
      report?.(processed, true);
      await tx.commit();
      return title;
    } catch (_) {
      await tx.rollback();
      throw new WindowsImportError(WindowsImportIssue.Write);
    }
  }

  private static async flush(tx: relationalStore.Transaction, batch: relationalStore.ValuesBucket[]): Promise<void> {
    if (batch.length === 0) { return; }
    if (await tx.batchInsert('backpack_items', batch) !== batch.length) { throw new WindowsImportError(WindowsImportIssue.Write); }
    batch.length = 0;
  }
}
