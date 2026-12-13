import { relationalStore } from '@kit.ArkData';
import { BackupCell, BackupSnapshotValidator, BackupTable } from '../../model/BackupSnapshot';

/** Write an already validated table after deletion inside the caller's replacement transaction. */
export class BackupTableWriter {
  private static readonly MAX_PARAMETERS: number = 900;
  private static readonly MAX_ROWS: number = 128;
  private static readonly MAX_TEXT_UNITS: number = 256 * 1024;

  static async restore(tx: relationalStore.Transaction, table: BackupTable): Promise<void> {
    if (!BackupSnapshotValidator.TABLES.includes(table.name)) { throw new Error('不支持的数据表'); }
    if (table.rows.length < 16) {
      for (const row of table.rows) {
        const values: relationalStore.ValuesBucket = {};
        for (const key of Object.keys(row)) { values[key] = row[key]; }
        await tx.insert(table.name, values);
      }
      return;
    }

    // batchInsert uses REPLACE. A key collision must abort the entire restore, not drop the older row.
    // Derive identifiers only from the validated schema. Data, including exact wish IDs, stays bound.
    let start: number = 0;
    while (start < table.rows.length) {
      const columns: string[] = Object.keys(table.rows[start]);
      if (columns.length === 0 || columns.length > BackupTableWriter.MAX_PARAMETERS ||
        columns.some((name: string): boolean => !/^[a-z][a-z0-9_]*$/.test(name))) {
        throw new Error('备份含无效字段');
      }
      const limit: number = Math.min(table.rows.length, start + BackupTableWriter.MAX_ROWS,
        start + Math.floor(BackupTableWriter.MAX_PARAMETERS / columns.length));
      const tuple: string = '(' + columns.map((): string => '?').join(',') + ')';
      const slots: string[] = [];
      const args: relationalStore.ValueType[] = [];
      let units: number = 0;
      for (let i: number = start; i < limit; i++) {
        const row: Record<string, BackupCell> = table.rows[i];
        // A missing column uses SQLite's default. An explicit null stays null.
        if (i > start && (Object.keys(row).length !== columns.length ||
          columns.some((column: string): boolean => row[column] === undefined))) { break; }
        let added: number = 0;
        for (const key of columns) {
          const value: BackupCell = row[key];
          if (typeof value === 'string') { added += value.length; }
        }
        if (i > start && units + added > BackupTableWriter.MAX_TEXT_UNITS) { break; }
        for (const key of columns) { args.push(row[key]); }
        slots.push(tuple);
        units += added;
      }
      await tx.execute(`INSERT OR ABORT INTO ${table.name} (${columns.join(',')}) VALUES ${slots.join(',')}`, args);
      start += slots.length;
    }
    const rs: relationalStore.ResultSet = await tx.querySql(`SELECT COUNT(*) FROM ${table.name}`);
    try {
      if (!rs.goToFirstRow() || rs.getLong(0) !== table.rows.length) { throw new Error('备份写入不完整'); }
    } finally { rs.close(); }
  }
}
