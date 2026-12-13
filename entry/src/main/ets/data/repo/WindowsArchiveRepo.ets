import { relationalStore } from '@kit.ArkData';
import { RegionUtil } from '../../common/Constants';
import { UigfBounds } from '../../model/UigfBounds';
import { WindowsArchive, WindowsArchiveKind, WindowsArchiveSink, WindowsCatalog,
  WindowsImportError, WindowsImportIssue } from '../../model/WindowsArchive';
import { WindowsDatabase } from '../db/WindowsDatabase';

/** Fixed projections of the Remastered business tables. No account, settings or credential queries. */
export class WindowsArchiveRepo {
  private static readonly WISHES: string = `SELECT a.InnerId, a.Uid,
    (SELECT COUNT(*) FROM gacha_items g WHERE g.ArchiveId = a.InnerId),
    (SELECT COUNT(*) FROM beyond_gacha_items b WHERE b.ArchiveId = a.InnerId)
    FROM gacha_archives a`;
  private static readonly ACHIEVEMENTS: string = `SELECT a.InnerId, a.Name,
    (SELECT COUNT(*) FROM achievements e WHERE e.ArchiveId = a.InnerId), 0
    FROM achievement_archives a`;

  static async catalog(uri: string, current: () => boolean): Promise<WindowsCatalog> {
    const catalog: WindowsCatalog = new WindowsCatalog();
    await WindowsDatabase.read(uri, '', current, async (store: relationalStore.RdbStore, stamp: string): Promise<void> => {
      catalog.stamp = stamp;
      await WindowsArchiveRepo.summaries(store, catalog, WindowsArchiveKind.Wishes);
      WindowsDatabase.check(current);
      await WindowsArchiveRepo.summaries(store, catalog, WindowsArchiveKind.Achievements);
    });
    return catalog;
  }

  private static async summaries(store: relationalStore.RdbStore, catalog: WindowsCatalog,
    kind: WindowsArchiveKind): Promise<void> {
    const query: string = kind === WindowsArchiveKind.Wishes ? WindowsArchiveRepo.WISHES : WindowsArchiveRepo.ACHIEVEMENTS;
    const rs: relationalStore.ResultSet = await store.querySql(query + ' ORDER BY a.InnerId LIMIT ?', [UigfBounds.MAX_ARCHIVES + 1]);
    const seen: Set<string> = new Set<string>();
    try {
      while (rs.goToNextRow()) {
        if (catalog.archives.length + catalog.skipped >= UigfBounds.MAX_ARCHIVES) {
          throw new WindowsImportError(WindowsImportIssue.TooLarge);
        }
        const archive: WindowsArchive = WindowsArchiveRepo.summary(rs, kind);
        if (seen.has(archive.id)) { throw new WindowsImportError(WindowsImportIssue.Data); }
        seen.add(archive.id);
        if (archive.count + archive.extra === 0 ||
          (kind === WindowsArchiveKind.Wishes && !RegionUtil.isCnUid(archive.title))) {
          catalog.skipped++;
          continue;
        }
        catalog.archives.push(archive);
      }
    } finally { rs.close(); }
  }

  private static summary(rs: relationalStore.ResultSet, kind: WindowsArchiveKind): WindowsArchive {
    const archive: WindowsArchive = new WindowsArchive();
    archive.kind = kind;
    archive.id = rs.getString(0);
    archive.title = rs.getString(1).trim();
    archive.count = rs.getLong(2);
    archive.extra = rs.getLong(3);
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(archive.id) ||
      archive.title.length > 128 || /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(archive.title) ||
      (kind === WindowsArchiveKind.Achievements && archive.title.length === 0) ||
      !Number.isSafeInteger(archive.count) || archive.count < 0 ||
      !Number.isSafeInteger(archive.extra) || archive.extra < 0) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return archive;
  }

  static async read(uri: string, stamp: string, archive: WindowsArchive, sink: WindowsArchiveSink,
    current: () => boolean): Promise<void> {
    if (!stamp || archive.count + archive.extra < 1 ||
      (archive.kind === WindowsArchiveKind.Wishes && !RegionUtil.isCnUid(archive.title))) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    if (archive.count + archive.extra > UigfBounds.MAX_ROWS) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
    await WindowsDatabase.read(uri, stamp, current, async (store: relationalStore.RdbStore): Promise<void> => {
      const wishes: boolean = archive.kind === WindowsArchiveKind.Wishes;
      const query: string = wishes ? WindowsArchiveRepo.WISHES : WindowsArchiveRepo.ACHIEVEMENTS;
      const selected: relationalStore.ResultSet = await store.querySql(query + ' WHERE a.InnerId = ? LIMIT 2', [archive.id]);
      try {
        if (!selected.goToNextRow() || !archive.matches(WindowsArchiveRepo.summary(selected, archive.kind)) ||
          selected.goToNextRow()) { throw new WindowsImportError(WindowsImportIssue.Changed); }
      } finally { selected.close(); }
      await WindowsArchiveRepo.rows(store, archive, false, sink, current);
      if (wishes) { await WindowsArchiveRepo.rows(store, archive, true, sink, current); }
    });
  }

  private static async rows(store: relationalStore.RdbStore, archive: WindowsArchive, beyond: boolean,
    sink: WindowsArchiveSink, current: () => boolean): Promise<void> {
    WindowsDatabase.check(current);
    const wishes: boolean = archive.kind === WindowsArchiveKind.Wishes;
    const expected: number = beyond ? archive.extra : archive.count;
    const head: string = wishes ? `SELECT CAST(e.Id AS TEXT), CAST(e.GachaType AS TEXT), CAST(e.QueryType AS TEXT),
      CAST(e.ItemId AS TEXT), e.Time, ` + (beyond ? 'CAST(e.ScheduleId AS TEXT) FROM beyond_gacha_items e' :
      "'0' FROM gacha_items e") :
      'SELECT CAST(e.Id AS TEXT), CAST(e.Current AS TEXT), CAST(e.Status AS TEXT), e.Time FROM achievements e';
    const rs: relationalStore.ResultSet = await store.querySql(head + ' WHERE e.ArchiveId = ? LIMIT ?', [archive.id, expected + 1]);
    let count: number = 0;
    try {
      while (rs.goToNextRow()) {
        if (++count > expected) { throw new WindowsImportError(WindowsImportIssue.Changed); }
        if (wishes) {
          sink.wish(rs.getString(0), rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5), beyond);
        } else {
          sink.achievement(rs.getString(0), rs.getString(1), rs.getString(2), rs.getString(3));
        }
        if (count % 512 === 0) {
          await new Promise<void>((resolve): void => { setTimeout((): void => resolve(), 0); });
          WindowsDatabase.check(current);
        }
      }
      if (count !== expected) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    } finally { rs.close(); }
  }
}
