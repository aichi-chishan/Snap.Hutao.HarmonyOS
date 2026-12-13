import { relationalStore } from '@kit.ArkData';
import { WindowsImportError, WindowsImportIssue } from '../../model/WindowsArchive';

/** Remastered ae39e13, Core/Database/Schema/DatabaseMigrations.g.cs. Never run migrations against the selected file. */
export class WindowsSchema {
  private static readonly HISTORY: string[] = [
    '20220720121642_Init',
    '20220813040006_AddAchievement',
    '20220815133601_AddAchievementArchive',
    '20220910080051_AddGacha',
    '20220914131149_AddGachaQueryType',
    '20220918062300_RenameGachaTable',
    '20220924135810_AddAvatarInfo',
    '20221031104940_GameAccount',
    '20221108081525_DailyNoteEntry',
    '20221118095755_SplitStoken',
    '20221118124745_AddAidMid',
    '20221123060511_RenameCookieToLtoken',
    '20221123110240_AddCookieToken',
    '20221128115346_ObjectCache',
    '20221202052444_Cultivation',
    '20221210111128_Inventory',
    '20221217061817_ItemFinishable',
    '20221231104727_SpiralAbyssEntry',
    '20230317151815_UserIsOverSea',
    '20230506065837_RemoveDailyNoteEntryShowInHomeWidget',
    '20230824084447_AddRefreshTimeOnDailyNoteEntry',
    '20230827040435_AddRefreshTimeOnAvatarInfo',
    '20231103032056_AddUserFingerprint',
    '20231126113631_AddUserLastUpdateTime',
    '20231207085530_AddCultivateEntryLevelInformation',
    '20240202015857_ImplReorderableOnUserAndGameAccount',
    '20240219020258_AddPerferredUidOnUser',
    '20240616104646_UidProfilePicture',
    '20240830090102_NewCharacterDetail',
    '20241107151107_AddRoleCombatEntry',
    '20241116142009_RemoveUnusedInventories',
    '20250109084513_AddAvatarStrategy',
    '20250220130835_AddCultivationProjectServerTimeZoneOffset',
    '20250715053417_AddHardChallenge',
    '20250717232456_AddCultivationEntryLevelInformationAvatarIsPromoting',
    '20250718111131_AddCultivationEntryLevelInformationWeaponIsPromoting',
    '20250929023624_DailyNoteRedDotVisible',
    '20251001045335_GameAccountAddMacAddressAndMid',
    '20260218135121_AddBeyondGachaItem',
    '20260605104919_AddBeyondGachaItemQueryType',
    '20260613055435_MigrateCloudGachaItemToBeyondGachaItem',
    '20260710141127_RemoveUidInBeyondGachaItem',
    '20260802042126_AddBackpack',
    '20260805125557_AddBackpackReliquaryScoreConfig',
    '20260913082551_AddBackpackReliquaryPurchasedDefinitePropList',
    '20260919084443_AddBackpackItemEquippedAvatarId',
    '20260925133234_AddAvatarReliquaryScoreSetting',
    '20261022144006_MakeBackpackEquippedAvatarIdNullable',
  ];
  private static readonly MINIMUM: string = '20260710141127_RemoveUidInBeyondGachaItem';
  static readonly BACKPACK: number = 43;
  static readonly SCORES: number = 44;
  static readonly AVATAR_SCORES: number = 47;
  static readonly EXTRA_AFFIXES: number = 45;
  static readonly EQUIPPED: number = 46;

  static async verify(store: relationalStore.RdbStore): Promise<number> {
    const required: string[] = ['__EFMigrationsHistory', 'gacha_archives', 'gacha_items', 'beyond_gacha_items',
      'achievement_archives', 'achievements', 'cultivate_projects', 'cultivate_entries', 'cultivate_entry_level_informations',
      'cultivate_items', 'inventory_items', 'spiral_abysses', 'role_combats', 'hard_challenges', 'avatar_infos'];
    const known: string[] = required.concat(['backpack_archives', 'backpack_items', 'backpack_reliquary_score_config',
      'avatar_reliquary_score_setting']);
    const markers: string = known.map((_name: string): string => '?').join(',');
    const tables: relationalStore.ResultSet = await store.querySql(
      `SELECT name, type, substr(ltrim(sql), 1, 32) FROM sqlite_master WHERE name IN (${markers})`, known);
    const found: Set<string> = new Set<string>();
    try {
      while (tables.goToNextRow()) {
        if (tables.getString(1) !== 'table' || !/^CREATE\s+TABLE\s/i.test(tables.getString(2))) {
          throw new WindowsImportError(WindowsImportIssue.Schema);
        }
        found.add(tables.getString(0));
      }
    } finally { tables.close(); }
    if (required.some((name: string): boolean => !found.has(name))) { throw new WindowsImportError(WindowsImportIssue.Schema); }

    const migrations: relationalStore.ResultSet = await store.querySql(
      'SELECT MigrationId FROM __EFMigrationsHistory ORDER BY MigrationId COLLATE BINARY LIMIT 100');
    let count: number = 0;
    try {
      while (migrations.goToNextRow()) {
        if (count >= WindowsSchema.HISTORY.length || migrations.getString(0) !== WindowsSchema.HISTORY[count]) {
          throw new WindowsImportError(WindowsImportIssue.Schema);
        }
        count++;
      }
    } finally { migrations.close(); }
    if (count <= WindowsSchema.HISTORY.indexOf(WindowsSchema.MINIMUM)) {
      throw new WindowsImportError(WindowsImportIssue.Schema);
    }
    if ((count >= WindowsSchema.BACKPACK && (!found.has('backpack_archives') || !found.has('backpack_items'))) ||
      (count >= WindowsSchema.SCORES && !found.has('backpack_reliquary_score_config')) ||
      (count >= WindowsSchema.AVATAR_SCORES && !found.has('avatar_reliquary_score_setting'))) {
      throw new WindowsImportError(WindowsImportIssue.Schema);
    }
    return count;
  }
}
