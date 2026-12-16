import { relationalStore } from '@kit.ArkData';
import { WindowsArchive, WindowsField, WindowsImportError, WindowsImportIssue } from '../../model/WindowsArchive';
import { WindowsGoal, WindowsMaterial, WindowsProject } from '../../model/WindowsProject';
import { UigfBounds } from '../../model/UigfBounds';
import { WindowsDatabase } from '../db/WindowsDatabase';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { InventoryRepo } from './InventoryRepo';

/** Keep the selected Windows database read-only, then insert a new local project from the reviewed snapshot. */
export class WindowsProjectRepo {
  private static readonly GOALS: string = `SELECT e.InnerId, CAST(e.Type AS TEXT), CAST(e.Id AS TEXT),
    COALESCE(l.EntryId,''), CAST(l.AvatarLevelFrom AS TEXT), CAST(l.AvatarLevelTo AS TEXT),
    CAST(l.AvatarIsPromoting AS TEXT), CAST(l.SkillALevelFrom AS TEXT), CAST(l.SkillALevelTo AS TEXT),
    CAST(l.SkillELevelFrom AS TEXT), CAST(l.SkillELevelTo AS TEXT), CAST(l.SkillQLevelFrom AS TEXT),
    CAST(l.SkillQLevelTo AS TEXT), CAST(l.WeaponLevelFrom AS TEXT), CAST(l.WeaponLevelTo AS TEXT),
    CAST(l.WeaponIsPromoting AS TEXT)
    FROM cultivate_entries e LEFT JOIN cultivate_entry_level_informations l ON l.EntryId = e.InnerId
    WHERE e.ProjectId = ? ORDER BY e.rowid LIMIT ?`;

  static async read(store: relationalStore.RdbStore, archive: WindowsArchive,
    current: () => boolean): Promise<WindowsProject> {
    const project: WindowsProject = new WindowsProject();
    const goals: Map<string, WindowsGoal> = new Map<string, WindowsGoal>();
    if (archive.count > UigfBounds.MAX_ARCHIVES || archive.count + archive.extra + archive.materials > UigfBounds.MAX_ROWS) {
      throw new WindowsImportError(WindowsImportIssue.TooLarge);
    }
    const entries: relationalStore.ResultSet = await store.querySql(WindowsProjectRepo.GOALS, [archive.id, archive.count + 1]);
    try {
      while (entries.goToNextRow()) {
        const key: string = entries.getString(0);
        if (!WindowsField.guid(key) || goals.has(key)) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
        const goal: WindowsGoal = WindowsProjectRepo.goal(entries);
        goals.set(key, goal);
        project.goals.push(goal);
      }
    } finally { entries.close(); }
    if (project.goals.length !== archive.count) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    WindowsDatabase.check(current);
    const materials: relationalStore.ResultSet = await store.querySql(
      `SELECT m.EntryId, CAST(m.ItemId AS TEXT), CAST(m.Count AS TEXT), CAST(m.IsFinished AS TEXT)
       FROM cultivate_items m JOIN cultivate_entries e ON m.EntryId = e.InnerId
       WHERE e.ProjectId = ? ORDER BY m.rowid LIMIT ?`, [archive.id, archive.materials + 1]);
    try {
      while (materials.goToNextRow()) {
        const goal: WindowsGoal | undefined = goals.get(materials.getString(0));
        if (goal === undefined) { throw new WindowsImportError(WindowsImportIssue.Data); }
        const material: WindowsMaterial = new WindowsMaterial();
        material.id = WindowsField.number(materials.getString(1), 1);
        material.count = WindowsField.number(materials.getString(2));
        material.finished = WindowsField.number(materials.getString(3), 0, 1) === 1;
        goal.materials.push(material);
        if (material.finished) { project.finished++; }
        if (++project.materialCount % 512 === 0) { await WindowsDatabase.pause(current); }
      }
    } finally { materials.close(); }
    if (project.materialCount !== archive.materials) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    WindowsDatabase.check(current);
    const stock: relationalStore.ResultSet = await store.querySql(
      'SELECT CAST(i.ItemId AS TEXT), CAST(i.Count AS TEXT) FROM inventory_items i WHERE i.ProjectId = ? LIMIT ?',
      [archive.id, archive.extra + 1]);
    try {
      while (stock.goToNextRow()) {
        const itemId: number = WindowsField.number(stock.getString(0), 1);
        if (project.inventory.has(itemId)) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
        project.inventory.set(itemId, WindowsField.number(stock.getString(1)));
        if (project.inventory.size % 512 === 0) { await WindowsDatabase.pause(current); }
      }
    } finally { stock.close(); }
    if (archive.extra !== project.inventory.size) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    return project;
  }

  private static goal(rs: relationalStore.ResultSet): WindowsGoal {
    const goal: WindowsGoal = new WindowsGoal();
    goal.avatar = WindowsField.number(rs.getString(1), 1, 2) === 1;
    goal.itemId = WindowsField.number(rs.getString(2), 1);
    if (!rs.getString(3)) { return goal; }
    const start: number = goal.avatar ? 4 : 13;
    const max: number = goal.avatar ? 100 : 90;
    goal.current = WindowsField.number(rs.getString(start), 0, max);
    goal.target = WindowsField.number(rs.getString(start + 1), 0, max);
    goal.promoting = WindowsField.number(rs.getString(start + 2), 0, 1) === 1;
    if (goal.avatar) {
      for (let col: number = 7; col <= 12; col++) { goal.talents.push(WindowsField.number(rs.getString(col), 0, 10)); }
    }
    return goal;
  }

  static async insert(archive: WindowsArchive, project: WindowsProject,
    report?: (processed: number, committing: boolean) => void): Promise<string> {
    if (project.goals.length !== archive.count || project.inventory.size !== archive.extra ||
      project.materialCount !== archive.materials) { throw new WindowsImportError(WindowsImportIssue.Data); }
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const tx: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      const names: Set<string> = new Set<string>();
      const existing: relationalStore.ResultSet = await tx.query(new relationalStore.RdbPredicates('cultivate_projects'), ['name']);
      try {
        while (existing.goToNextRow()) { names.add(existing.getString(existing.getColumnIndex('name'))); }
      } finally { existing.close(); }
      let title: string = archive.title;
      let suffix: number = 2;
      while (names.has(title)) { title = `${archive.title} (${suffix++})`; }
      const now: number = Date.now();
      report?.(0, false);
      const id: number = await tx.insert('cultivate_projects', {
        'name': title, 'server_timezone_offset': archive.timezone, 'created_at': now
      });
      if (id <= 0) { throw new WindowsImportError(WindowsImportIssue.Write); }
      const batch: relationalStore.ValuesBucket[] = [];
      let written: number = 0;
      let processed: number = 0;
      for (const goal of project.goals) {
        const entry: number = await tx.insert('cultivate_entries', {
          'project_id': id, 'avatar_id': goal.itemId, 'name': goal.name, 'icon': goal.icon,
          'level': goal.current, 'target_level': goal.target, 'created_at': now, 'input_json': goal.input
        });
        if (entry <= 0) { throw new WindowsImportError(WindowsImportIssue.Write); }
        report?.(++processed, false);
        for (const item of goal.materials) {
          batch.push({ 'entry_id': entry, 'item_id': item.id, 'count': item.count,
            'name': item.name, 'icon': item.icon, 'finished': item.finished ? 1 : 0 });
          written++;
          processed++;
          if (batch.length === 500) {
            await WindowsProjectRepo.flush(tx, 'cultivate_items', batch);
            report?.(processed, false);
          }
        }
      }
      if (written !== archive.materials) { throw new WindowsImportError(WindowsImportIssue.Data); }
      await WindowsProjectRepo.flush(tx, 'cultivate_items', batch);
      report?.(processed, false);
      for (const itemId of project.inventory.keys()) {
        const count: number = project.inventory.get(itemId) ?? -1;
        InventoryRepo.validateCount(itemId, count);
        batch.push({ 'project_id': id, 'item_id': itemId, 'count': count });
        processed++;
        if (batch.length === 500) {
          await WindowsProjectRepo.flush(tx, 'cultivate_inventory', batch);
          report?.(processed, false);
        }
      }
      await WindowsProjectRepo.flush(tx, 'cultivate_inventory', batch);
      report?.(processed, true);
      await tx.commit();
      return title;
    } catch (_) {
      await tx.rollback();
      throw new WindowsImportError(WindowsImportIssue.Write);
    }
  }

  private static async flush(tx: relationalStore.Transaction, table: string, rows: relationalStore.ValuesBucket[]): Promise<void> {
    if (rows.length === 0) { return; }
    if (await tx.batchInsert(table, rows) !== rows.length) { throw new WindowsImportError(WindowsImportIssue.Write); }
    rows.length = 0;
  }
}
