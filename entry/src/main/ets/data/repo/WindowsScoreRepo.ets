import { relationalStore } from '@kit.ArkData';
import { BackpackScoreProfile } from '../../model/BackpackScore';
import { WindowsArchive, WindowsArchiveKind, WindowsField, WindowsImportError, WindowsImportIssue } from '../../model/WindowsArchive';
import { WindowsScoreChoice, WindowsScores } from '../../model/WindowsScores';
import { WindowsSchema } from '../db/WindowsSchema';

export class WindowsScoreRepo {
  /** A database containing only the original seeded preset has no scoring customizations. */
  static async summary(store: relationalStore.RdbStore, schema: number): Promise<WindowsArchive | undefined> {
    if (schema < WindowsSchema.SCORES) { return undefined; }
    const choices: string = schema >= WindowsSchema.AVATAR_SCORES ? '(SELECT COUNT(*) FROM avatar_reliquary_score_setting)' : '0';
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT COUNT(*), ${choices}, COUNT(CASE WHEN lower(InnerId) = ? AND PresetKey = 0 AND Name = ''
       AND CritWeight = 1 AND CritHurtWeight = 1 AND AttackPercentWeight = 0.2 AND ChargeEfficiencyWeight = 0.2
       AND ElementalMasteryWeight = 0.2 AND HpPercentWeight = 0 AND DefensePercentWeight = 0 THEN 1 END)
       FROM backpack_reliquary_score_config`, [WindowsScores.SEED]);
    try {
      if (!rs.goToNextRow()) { throw new WindowsImportError(WindowsImportIssue.Schema); }
      const archive: WindowsArchive = new WindowsArchive();
      archive.kind = WindowsArchiveKind.Scores;
      archive.id = 'scores';
      archive.title = 'Snap Hutao';
      archive.count = rs.getLong(0);
      archive.extra = rs.getLong(1);
      return archive.count - rs.getLong(2) + archive.extra > 0 ? archive : undefined;
    } finally { rs.close(); }
  }

  static async read(store: relationalStore.RdbStore, schema: number, archive: WindowsArchive): Promise<WindowsScores> {
    const selected: WindowsArchive | undefined = await WindowsScoreRepo.summary(store, schema);
    if (selected === undefined || !selected.matches(archive)) { throw new WindowsImportError(WindowsImportIssue.Changed); }
    if (archive.count > 101 || archive.extra > 512) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
    const scores: WindowsScores = new WindowsScores();
    const profiles: Set<string> = new Set<string>();
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT InnerId, Name, CAST(PresetKey AS TEXT), CAST(IsActive AS TEXT), CritWeight, CritHurtWeight,
       AttackPercentWeight, ChargeEfficiencyWeight, ElementalMasteryWeight, HpPercentWeight, DefensePercentWeight
       FROM backpack_reliquary_score_config ORDER BY InnerId LIMIT 102`);
    try {
      while (rs.goToNextRow()) {
        const id: string = rs.getString(0);
        if (!WindowsField.guid(id)) { throw new WindowsImportError(WindowsImportIssue.Data); }
        const profile: BackpackScoreProfile = new BackpackScoreProfile();
        profile.id = WindowsScores.localId(id);
        if (profiles.has(profile.id)) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
        profiles.add(profile.id);
        profile.name = rs.getString(1);
        if (/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(profile.name)) { throw new WindowsImportError(WindowsImportIssue.Data); }
        profile.preset = WindowsField.number(rs.getString(2), 0, BackpackScoreProfile.CUSTOM_PRESET);
        if (WindowsField.number(rs.getString(3), 0, 1) === 1) {
          if (scores.active) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
          scores.active = profile.id;
        }
        for (let i: number = 0; i < 7; i++) {
          const weight: string = rs.getString(i + 4);
          if (!weight.trim() || !Number.isFinite(Number(weight))) { throw new WindowsImportError(WindowsImportIssue.Data); }
          profile.weights[i] = rs.getDouble(i + 4);
        }
        BackpackScoreProfile.validate(profile);
        scores.profiles.push(profile);
      }
    } finally { rs.close(); }
    if (schema >= WindowsSchema.AVATAR_SCORES && archive.extra > 0) {
      await WindowsScoreRepo.readChoices(store, scores);
    }
    if (scores.profiles.length !== archive.count || scores.choices.length !== archive.extra) {
      throw new WindowsImportError(WindowsImportIssue.Changed);
    }
    return scores;
  }

  private static async readChoices(store: relationalStore.RdbStore, scores: WindowsScores): Promise<void> {
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT CAST(AvatarId AS TEXT), CAST(Algorithm AS TEXT), CAST(PresetKey AS TEXT), ConfigId
       FROM avatar_reliquary_score_setting ORDER BY AvatarId LIMIT 513`);
    const seen: Set<number> = new Set<number>();
    try {
      while (rs.goToNextRow()) {
        const id: number = WindowsField.number(rs.getString(0), 10000000, 19999999);
        if (seen.has(id)) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
        seen.add(id);
        const algorithm: number = WindowsField.number(rs.getString(1), 0, 2);
        let option: string = 'recommend';
        if (algorithm === 1) {
          option = 'preset:' + WindowsField.number(rs.getString(2), 0, BackpackScoreProfile.CUSTOM_PRESET - 1).toString();
        } else if (algorithm === 2) {
          const source: string = rs.getString(3);
          if (!WindowsField.guid(source)) { throw new WindowsImportError(WindowsImportIssue.Data); }
          option = 'saved:' + WindowsScores.localId(source);
        }
        scores.choices.push(new WindowsScoreChoice(id, option));
      }
    } finally { rs.close(); }
  }
}
