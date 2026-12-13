import { relationalStore } from '@kit.ArkData';
import { RegionUtil } from '../../common/Constants';
import { UigfBounds } from '../../model/UigfBounds';
import { WindowsArchive, WindowsArchiveKind, WindowsArchiveSink, WindowsCatalog,
  WindowsField, WindowsImportError, WindowsImportIssue, WindowsPeriod } from '../../model/WindowsArchive';
import { WindowsChallengeRepo } from './WindowsChallengeRepo';
import { WindowsScoreRepo } from './WindowsScoreRepo';
import { WindowsScores } from '../../model/WindowsScores';
import { CharacterArchiveCodec, CharacterArchiveRow } from '../../model/CharacterArchive';
import { WindowsProject } from '../../model/WindowsProject';
import { WindowsProjectRepo } from './WindowsProjectRepo';
import { WindowsBackpack } from '../../model/WindowsBackpack';
import { WindowsBackpackRepo } from './WindowsBackpackRepo';
import { WindowsSchema } from '../db/WindowsSchema';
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

  private static readonly PROJECTS: string = `SELECT a.InnerId, a.Name,
    (SELECT COUNT(*) FROM cultivate_entries e WHERE e.ProjectId = a.InnerId),
    (SELECT COUNT(*) FROM inventory_items i WHERE i.ProjectId = a.InnerId), a.ServerTimeZoneOffset,
    (SELECT COUNT(*) FROM cultivate_items m JOIN cultivate_entries e ON e.InnerId = m.EntryId WHERE e.ProjectId = a.InnerId)
    FROM cultivate_projects a`;
  private static readonly BACKPACKS: string = `SELECT a.InnerId, a.Name,
    (SELECT COUNT(*) FROM backpack_items b WHERE b.ArchiveId = a.InnerId), 0 FROM backpack_archives a`;

  private static query(kind: WindowsArchiveKind): string {
    if (kind === WindowsArchiveKind.Wishes) { return WindowsArchiveRepo.WISHES; }
    if (kind === WindowsArchiveKind.Achievements) { return WindowsArchiveRepo.ACHIEVEMENTS; }
    if (kind === WindowsArchiveKind.Cultivation) { return WindowsArchiveRepo.PROJECTS; }
    if (kind === WindowsArchiveKind.Backpack) { return WindowsArchiveRepo.BACKPACKS; }
    if (WindowsArchive.isChallenge(kind)) { return WindowsChallengeRepo.summaries(kind); }
    if (kind === WindowsArchiveKind.Characters) {
      return `SELECT a.InnerId, a.InnerId, a.total, 0 FROM
        (SELECT Uid AS InnerId, COUNT(*) AS total FROM avatar_infos WHERE Info2 IS NOT NULL AND Info2 <> '' GROUP BY Uid) a`;
    }
    throw new WindowsImportError(WindowsImportIssue.Data);
  }

  static async catalog(uri: string, current: () => boolean): Promise<WindowsCatalog> {
    const catalog: WindowsCatalog = new WindowsCatalog();
    await WindowsDatabase.read(uri, '', current, async (store: relationalStore.RdbStore, stamp: string, schema: number): Promise<void> => {
      catalog.stamp = stamp;
      await WindowsArchiveRepo.summaries(store, catalog, WindowsArchiveKind.Wishes);
      WindowsDatabase.check(current);
      await WindowsArchiveRepo.summaries(store, catalog, WindowsArchiveKind.Achievements);
      WindowsDatabase.check(current);
      await WindowsArchiveRepo.summaries(store, catalog, WindowsArchiveKind.Cultivation);
      if (schema >= WindowsSchema.BACKPACK) {
        WindowsDatabase.check(current);
        await WindowsArchiveRepo.summaries(store, catalog, WindowsArchiveKind.Backpack);
      }
      if (schema >= WindowsSchema.SCORES) {
        WindowsDatabase.check(current);
        const scores: WindowsArchive | undefined = await WindowsScoreRepo.summary(store, schema);
        if (scores !== undefined) {
          if (catalog.archives.length + catalog.skipped >= UigfBounds.MAX_ARCHIVES) {
            throw new WindowsImportError(WindowsImportIssue.TooLarge);
          }
          catalog.archives.push(scores);
        }
      }
      for (const kind of [WindowsArchiveKind.Characters, WindowsArchiveKind.Abyss, WindowsArchiveKind.Theater,
        WindowsArchiveKind.HardChallenge]) {
        WindowsDatabase.check(current);
        await WindowsArchiveRepo.summaries(store, catalog, kind);
      }
    });
    return catalog;
  }

  private static async summaries(store: relationalStore.RdbStore, catalog: WindowsCatalog,
    kind: WindowsArchiveKind): Promise<void> {
    const query: string = WindowsArchiveRepo.query(kind);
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
          ((kind === WindowsArchiveKind.Wishes || kind === WindowsArchiveKind.Characters ||
            WindowsArchive.isChallenge(kind)) && !RegionUtil.isCnUid(archive.title))) {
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
    if (kind === WindowsArchiveKind.Cultivation) {
      archive.timezone = WindowsField.timezone(rs.getString(4));
      archive.materials = rs.getLong(5);
    }
    const byUid: boolean = WindowsArchive.isChallenge(kind) || kind === WindowsArchiveKind.Characters;
    if ((!byUid && !WindowsField.guid(archive.id)) || (byUid && archive.id !== archive.title) ||
      !Number.isSafeInteger(archive.materials) || archive.materials < 0 ||
      archive.title.length > 128 || /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(archive.title) ||
      (!byUid && kind !== WindowsArchiveKind.Wishes && archive.title.length === 0) ||
      !Number.isSafeInteger(archive.count) || archive.count < 0 ||
      !Number.isSafeInteger(archive.extra) || archive.extra < 0) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return archive;
  }

  private static async verifySelection(store: relationalStore.RdbStore, archive: WindowsArchive): Promise<void> {
    const sql: string = WindowsArchiveRepo.query(archive.kind) + ' WHERE a.InnerId = ? LIMIT 2';
    const selected: relationalStore.ResultSet = await store.querySql(sql, [archive.id]);
    try {
      if (!selected.goToNextRow() || !archive.matches(WindowsArchiveRepo.summary(selected, archive.kind)) ||
        selected.goToNextRow()) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    } finally { selected.close(); }
  }

  static async scores(uri: string, stamp: string, archive: WindowsArchive, current: () => boolean): Promise<WindowsScores> {
    if (!stamp || archive.kind !== WindowsArchiveKind.Scores) { throw new WindowsImportError(WindowsImportIssue.Data); }
    let result: WindowsScores = new WindowsScores();
    await WindowsDatabase.read(uri, stamp, current,
      async (store: relationalStore.RdbStore, _stamp: string, schema: number): Promise<void> => {
        result = await WindowsScoreRepo.read(store, schema, archive);
      });
    return result;
  }

  static async characters(uri: string, stamp: string, archive: WindowsArchive,
    current: () => boolean): Promise<CharacterArchiveRow[]> {
    if (!stamp || archive.kind !== WindowsArchiveKind.Characters || archive.id !== archive.title ||
      !RegionUtil.isCnUid(archive.title) || archive.count < 1) { throw new WindowsImportError(WindowsImportIssue.Data); }
    if (archive.count > CharacterArchiveCodec.MAX_ROWS) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
    const rows: Map<number, CharacterArchiveRow> = new Map<number, CharacterArchiveRow>();
    await WindowsDatabase.read(uri, stamp, current, async (store: relationalStore.RdbStore): Promise<void> => {
      await WindowsArchiveRepo.verifySelection(store, archive);
      const rs: relationalStore.ResultSet = await store.querySql(
        `SELECT length(CAST(Info2 AS BLOB)), CASE WHEN length(CAST(Info2 AS BLOB)) <= ? THEN Info2 ELSE '' END
         FROM avatar_infos WHERE Uid = ? AND Info2 IS NOT NULL AND Info2 <> '' ORDER BY rowid LIMIT ?`,
        [CharacterArchiveCodec.MAX_ROW_BYTES, archive.title, archive.count + 1]);
      let total: number = 0;
      let count: number = 0;
      try {
        while (rs.goToNextRow()) {
          const bytes: number = rs.getLong(0);
          total += bytes;
          if (bytes > CharacterArchiveCodec.MAX_ROW_BYTES || total > CharacterArchiveCodec.MAX_BYTES) {
            throw new WindowsImportError(WindowsImportIssue.TooLarge);
          }
          const json: string = rs.getString(1);
          const item: Record<string, Object> = CharacterArchiveCodec.detail(json, archive.title);
          const avatarId: number = Number((item['base'] as Record<string, Object>)['id']);
          const previous: CharacterArchiveRow | undefined = rows.get(avatarId);
          if (previous !== undefined && previous.json !== json) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
          rows.set(avatarId, new CharacterArchiveRow(avatarId, json));
          if (++count % 8 === 0) { await WindowsDatabase.pause(current); }
        }
      } finally { rs.close(); }
      if (count !== archive.count) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    });
    return Array.from(rows.values());
  }

  static async challenge(uri: string, stamp: string, archive: WindowsArchive,
    current: () => boolean): Promise<WindowsPeriod[]> {
    if (!stamp || !WindowsArchive.isChallenge(archive.kind) || archive.id !== archive.title ||
      !RegionUtil.isCnUid(archive.title) || archive.count < 1) { throw new WindowsImportError(WindowsImportIssue.Data); }
    let result: WindowsPeriod[] = [];
    await WindowsDatabase.read(uri, stamp, current, async (store: relationalStore.RdbStore): Promise<void> => {
      await WindowsArchiveRepo.verifySelection(store, archive);
      result = await WindowsChallengeRepo.read(store, archive, current);
    });
    return result;
  }

  static async backpack(uri: string, stamp: string, archive: WindowsArchive, bag: WindowsBackpack,
    current: () => boolean): Promise<void> {
    if (!stamp || archive.kind !== WindowsArchiveKind.Backpack || archive.count < 1 || archive.title.length > 80) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    await WindowsDatabase.read(uri, stamp, current,
      async (store: relationalStore.RdbStore, _stamp: string, schema: number): Promise<void> => {
        await WindowsArchiveRepo.verifySelection(store, archive);
        await WindowsBackpackRepo.read(store, schema, archive, bag, current);
      });
  }

  static async project(uri: string, stamp: string, archive: WindowsArchive,
    current: () => boolean): Promise<WindowsProject> {
    if (!stamp || archive.kind !== WindowsArchiveKind.Cultivation || archive.count + archive.extra === 0) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    let result: WindowsProject = new WindowsProject();
    await WindowsDatabase.read(uri, stamp, current, async (store: relationalStore.RdbStore): Promise<void> => {
      await WindowsArchiveRepo.verifySelection(store, archive);
      result = await WindowsProjectRepo.read(store, archive, current);
    });
    return result;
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
      await WindowsArchiveRepo.verifySelection(store, archive);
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
        if (count % 512 === 0) { await WindowsDatabase.pause(current); }
      }
      if (count !== expected) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    } finally { rs.close(); }
  }
}
