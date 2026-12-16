/** Validate snapshots, stage credentials under new IDs, atomically restore database rows. */
import { relationalStore } from '@kit.ArkData';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { RelationalStoreHelper } from '../data/db/RelationalStoreHelper';
import { BackupTableWriter } from '../data/repo/BackupTableWriter';
import { TokenVault } from '../data/local/TokenVault';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { BackupSnapshot, BackupTable, BackupCredential, BackupCell, BackupSnapshotValidator, BackupRecovery } from '../model/BackupSnapshot';
import { LegacyBackup } from '../model/LegacyBackup';
import { DailyNoteService } from './DailyNoteService';
import { UserService } from './UserService';
import { Logger } from '../common/Logger';
import { Motion } from '../common/Motion';
import { UiSurface } from '../common/UiSurface';
import { AppLocaleService } from './AppLocaleService';
import { BackgroundMediaService } from './BackgroundMediaService';

/** A review contains counts only. The validated rows, preferences and credentials stay private. */
export class BackupReview {
  version: number = 0;
  schema: number = 0;
  exportedAt: number = 0;
  accounts: number = 0;
  wishes: number = 0;
  achievements: number = 0;
  projects: number = -1;
  challenges: number = -1;
  backpackItems: number = -1;
  characterArchives: number = -1;
}

export class BackupResult {
  ok: boolean = false;
  cancelled: boolean = false;
  needsRecovery: boolean = false;
  message: string = '';
}

export class BackupService {
  static readonly MAX_FILE_BYTES: number = 128 * 1024 * 1024;
  private static instance: BackupService = new BackupService();
  private static readonly LEGACY_RESTORE_TABLES: string[] = [
    'user_accounts', 'user_game_roles', 'daily_notes', 'sign_in_info', 'gacha_archives', 'gacha_items',
    'achievement_archives', 'achievement_entries',
  ];
  private busy: boolean = false;

  /** Publish only committed preferences. The setting page applies its native theme/window controls. */
  private publishRestoredPreferences(): void {
    UiSurface.publish();
    Motion.setReducedMotion(PreferencesStore.getReduceMotionEnabled());
    if (!AppLocaleService.applyCurrentPreference()) {
      Logger.warn('BackupService', 'restored application language needs restart');
    }
    AppStorage.setOrCreate<string>('bgType', PreferencesStore.getBackgroundImageType());
    AppStorage.setOrCreate<string>('bgFolderPath', PreferencesStore.getBackgroundFolderPath());
    AppStorage.setOrCreate<boolean>('homeActCalendarShown', PreferencesStore.getHomeActCalendar());
    AppStorage.setOrCreate<boolean>('homeActPreview', PreferencesStore.getHomeActPreview());
    BackgroundMediaService.changed();
    for (const key of ['homeCardsVersion', 'calendarSettingsVersion']) {
      AppStorage.setOrCreate<number>(key, (AppStorage.get<number>(key) ?? 0) + 1);
    }
  }

  /** The database has already changed even when a post-commit cleanup requires a restart. */
  private notifyRestoredData(): void {
    for (const key of ['restoredPreferencesVersion', 'cultivationDataVersion', 'achievementDataVersion']) {
      try { AppStorage.setOrCreate<number>(key, (AppStorage.get<number>(key) ?? 0) + 1); }
      catch (_) { Logger.warn('BackupService', 'restored view could not be refreshed'); }
    }
  }

  static getInstance(): BackupService { return BackupService.instance; }

  private readTable(name: string, rs: relationalStore.ResultSet): BackupTable {
    const table: BackupTable = new BackupTable();
    table.name = name;
    try {
      const columns: string[] = rs.columnNames;
      while (rs.goToNextRow()) {
        const row: Record<string, BackupCell> = {};
        for (let i: number = 0; i < columns.length; i++) {
          const value: relationalStore.ValueType = rs.getValue(i);
          if (value !== null && typeof value !== 'string' && typeof value !== 'number') {
            throw new Error('备份遇到不支持的数据类型');
          }
          row[columns[i]] = value as BackupCell;
        }
        if (name === 'user_accounts') {
          row['cookie_account_token'] = '';
          row['cookie_ltoken_ltuid'] = '';
          row['cookie_stoken_stuid'] = '';
        }
        table.rows.push(row);
      }
    } finally { rs.close(); }
    return table;
  }

  private async capture(): Promise<BackupSnapshot> {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    const snapshot: BackupSnapshot = new BackupSnapshot();
    // Database v11 and v12 only add indexes. Keep the v10 record layout for existing readers.
    const storageVersion: number = store.version;
    snapshot.schemaVersion = storageVersion === 11 || storageVersion === 12 ? 10 : storageVersion;
    snapshot.exportedAt = Math.floor(Date.now() / 1000);
    snapshot.preferences = PreferencesStore.exportPortable();
    const transaction: relationalStore.Transaction = await store.createTransaction();
    try {
      for (const name of BackupSnapshotValidator.tablesForSchema(snapshot.schemaVersion)) {
        snapshot.tables.push(this.readTable(name, await transaction.querySql(`SELECT * FROM ${name}`)));
      }
      await transaction.commit();
    } catch (e) { await transaction.rollback(); throw new Error((e as Error).message); }
    for (const row of this.table(snapshot, 'user_accounts').rows) {
      const credential: BackupCredential = new BackupCredential();
      credential.userId = Number(row['id']);
      credential.cookie = await TokenVault.loadCookie(credential.userId, true);
      snapshot.credentials.push(credential);
    }
    BackupSnapshotValidator.validate(snapshot);
    return snapshot;
  }

  async buildBackupJson(): Promise<string> {
    if (this.busy) { throw new Error('备份或还原正在进行'); }
    if (PreferencesStore.getBackupJournal().length > 0) { throw new Error('上次还原需要恢复，请重启应用'); }
    this.busy = true;
    try { return JSON.stringify(await this.capture()); }
    finally { this.busy = false; }
  }

  private table(snapshot: BackupSnapshot, name: string): BackupTable {
    for (const table of snapshot.tables) { if (table.name === name) { return table; } }
    throw new Error(`缺少备份数据表 ${name}`);
  }

  private review(snapshot: BackupSnapshot, legacy: boolean): BackupReview {
    const summary: BackupReview = new BackupReview();
    summary.version = legacy ? 1 : snapshot.version;
    summary.schema = legacy ? 0 : snapshot.schemaVersion;
    if (Number.isSafeInteger(snapshot.exportedAt) && snapshot.exportedAt > 0 && snapshot.exportedAt <= 253402300799) {
      summary.exportedAt = snapshot.exportedAt;
    }
    summary.accounts = this.table(snapshot, 'user_accounts').rows.length;
    summary.wishes = this.table(snapshot, 'gacha_items').rows.length;
    summary.achievements = this.table(snapshot, 'achievement_entries').rows.length;
    if (!legacy) {
      summary.projects = this.table(snapshot, 'cultivate_projects').rows.length;
      summary.challenges = this.table(snapshot, 'challenge_records').rows.length;
      if (snapshot.schemaVersion >= 7) { summary.backpackItems = this.table(snapshot, 'backpack_items').rows.length; }
      if (snapshot.schemaVersion >= 10) { summary.characterArchives = this.table(snapshot, 'character_archives').rows.length; }
    }
    return summary;
  }

  private async validateDatabase(snapshot: BackupSnapshot): Promise<void> {
    const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
    if (snapshot.schemaVersion > store.version) { throw new Error('备份来自更新版本，请先更新应用'); }
    for (const table of snapshot.tables) {
      const rs: relationalStore.ResultSet = await store.querySql(`SELECT * FROM ${table.name} LIMIT 0`);
      const columns: Set<string> = new Set<string>(rs.columnNames);
      rs.close();
      for (const row of table.rows) {
        for (const column of Object.keys(row)) {
          if (!columns.has(column)) { throw new Error(`备份字段不受支持：${table.name}.${column}`); }
        }
      }
    }
    this.checkReference(snapshot, 'user_game_roles', 'user_id', 'user_accounts');
    this.checkReference(snapshot, 'daily_notes', 'user_id', 'user_accounts');
    this.checkReference(snapshot, 'sign_in_info', 'user_id', 'user_accounts');
    this.checkReference(snapshot, 'gacha_items', 'archive_id', 'gacha_archives');
    this.checkReference(snapshot, 'achievement_entries', 'archive_id', 'achievement_archives');
    this.checkReference(snapshot, 'cultivate_entries', 'project_id', 'cultivate_projects');
    this.checkReference(snapshot, 'cultivate_items', 'entry_id', 'cultivate_entries');
    this.checkReference(snapshot, 'cultivate_inventory', 'project_id', 'cultivate_projects');
    if (snapshot.schemaVersion >= 7) {
      this.checkReference(snapshot, 'backpack_items', 'archive_id', 'backpack_archives');
    }
    if (snapshot.schemaVersion >= 10) {
      this.checkReference(snapshot, 'character_archive_items', 'archive_id', 'character_archives');
    }
    for (const row of this.table(snapshot, 'challenge_records').rows) {
      if (!/^\d{9,10}$/.test(String(row['uid'])) ||
        ['cn_gf01', 'cn_qd01', 'os_usa', 'os_euro', 'os_asia', 'os_cht'].indexOf(String(row['region'])) < 0 ||
        ['abyss', 'role_combat', 'hard_challenge'].indexOf(String(row['kind'])) < 0 ||
        !Number.isSafeInteger(row['schedule_id']) || Number(row['schedule_id']) <= 0) {
        throw new Error('挑战历史归属或期数无效');
      }
    }
  }

  private checkReference(snapshot: BackupSnapshot, child: string, key: string, parent: string): void {
    const ids: Set<number> = new Set<number>();
    for (const row of this.table(snapshot, parent).rows) { ids.add(Number(row['id'])); }
    for (const row of this.table(snapshot, child).rows) {
      if (!ids.has(Number(row[key]))) { throw new Error(`备份包含失去归属的数据：${child}`); }
    }
  }

  /** Keep local preferences for data sections that the old file never represented. */
  private retainLocalPreferences(snapshot: BackupSnapshot, oldPrefs: Record<string, string | number | boolean>, legacy: boolean): void {
    const legacyExtraSettings: string[] = [
      'cultivation_resin_world_level', 'wiki.avatar.grid', 'wiki.weapon.grid', 'wiki.monster.grid',
      'background.media.type', 'background.media.muted', 'background.media.loop', 'ai.provider',
    ];
    for (const key of Object.keys(oldPrefs)) {
      if (snapshot.preferences[key] !== undefined) { continue; }
      const legacyPlanOrCalendar: boolean = legacy && (key.startsWith('cultivation.') || key === 'calendar.first_day_of_week'
        || key === 'app.calendar_server_time_zone_offset' || legacyExtraSettings.includes(key));
      const localScoreSettings: boolean = snapshot.schemaVersion < 7 &&
        (key === 'app.backpack.score_profiles.v1' || key.startsWith('app.relic.score.option.') ||
          /^relic\.score\.algorithm\.[1-9]\d{7}$/.test(key));
      if (legacyPlanOrCalendar || localScoreSettings) { snapshot.preferences[key] = oldPrefs[key]; }
    }
  }

  /** Old vault entries stay intact until commit. Never overwrite credentials at an existing ID. */
  private remapUsers(snapshot: BackupSnapshot, nextId: number): void {
    const ids: Map<number, number> = new Map<number, number>();
    let selected: number = 0;
    for (const row of this.table(snapshot, 'user_accounts').rows) {
      ids.set(Number(row['id']), ++nextId);
      row['id'] = nextId;
      row['cookie_account_token'] = '';
      row['cookie_ltoken_ltuid'] = '';
      row['cookie_stoken_stuid'] = '';
      if (row['is_selected'] === 1 && selected === 0) { selected = nextId; } else { row['is_selected'] = 0; }
    }
    for (const name of ['user_game_roles', 'daily_notes', 'sign_in_info']) {
      for (const row of this.table(snapshot, name).rows) { row['user_id'] = ids.get(Number(row['user_id']))!; }
    }
    for (const credential of snapshot.credentials) { credential.userId = ids.get(credential.userId)!; }
    const prefs: Record<string, string | number | boolean> = {};
    for (const key of Object.keys(snapshot.preferences)) {
      if (key.indexOf('dailynote.tracked_') === 0) {
        const id: number | undefined = ids.get(Number(key.substring('dailynote.tracked_'.length)));
        if (id !== undefined) { prefs[`dailynote.tracked_${id}`] = snapshot.preferences[key]; }
      } else if (key === PreferencesStore.KEY_USER_ORDER) {
        const order: number[] = [];
        for (const oldId of PreferencesStore.parseUserOrder(snapshot.preferences[key])) {
          const id: number | undefined = ids.get(oldId);
          if (id !== undefined) { order.push(id); }
        }
        prefs[key] = JSON.stringify(order);
      } else { prefs[key] = snapshot.preferences[key]; }
    }
    prefs[PreferencesStore.KEY_CURRENT_USER_ID] = selected;
    let uid: string = '';
    for (const row of this.table(snapshot, 'user_game_roles').rows) {
      if (row['user_id'] === selected && row['is_default'] === 1) { uid = String(row['game_uid']); }
    }
    prefs[PreferencesStore.KEY_CURRENT_UID] = uid;
    snapshot.preferences = prefs;
  }

  /** Called before restoring any login session after process startup. */
  async recoverInterruptedRestore(): Promise<void> {
    if (this.busy) { return; }
    const text: string = PreferencesStore.getBackupJournal();
    if (text.length === 0) { return; }
    const journal: BackupRecovery = JSON.parse(text) as BackupRecovery;
    if (journal.marker.length === 0 || !Array.isArray(journal.oldUsers) || !Array.isArray(journal.newUsers)) {
      throw new Error('备份恢复日志无效');
    }
    // Hold the account fence through journal repair, including all vault cleanup.
    await UserService.getInstance().beginLocalSessionReplacement();
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
      'SELECT marker FROM backup_recovery WHERE id=1');
    let committed: boolean = false;
    try { committed = rs.goToFirstRow() && rs.getString(0) === journal.marker; } finally { rs.close(); }
    await PreferencesStore.replacePortable(committed ? journal.nextPreferences : journal.oldPreferences);
    for (const id of (committed ? journal.oldUsers : journal.newUsers)) { await TokenVault.removeCookie(id); }
    await PreferencesStore.saveBackupJournal('');
    await UserService.getInstance().reloadLocalSession();
    this.publishRestoredPreferences();
    this.notifyRestoredData();
  }

  async restoreFromText(text: string, confirm?: (summary: BackupReview) => Promise<boolean>,
    current?: () => boolean): Promise<BackupResult> {
    const result: BackupResult = new BackupResult();
    if (this.busy) { result.message = '备份或还原正在进行'; return result; }
    if (PreferencesStore.getBackupJournal().length > 0) {
      result.needsRecovery = true;
      result.message = '上次还原需要恢复，请重启应用';
      return result;
    }
    this.busy = true;
    let transaction: relationalStore.Transaction | undefined = undefined;
    const staged: number[] = [];
    let oldPrefs: Record<string, string | number | boolean> = {};
    let prefsChanged: boolean = false;
    let journalSaved: boolean = false;
    let committed: boolean = false;
    let replacing: boolean = false;
    let replacementRevision: number = -1;
    const daily: DailyNoteService = DailyNoteService.getInstance();
    let wasRunning: boolean = false;
    try {
      const store: relationalStore.RdbStore = RelationalStoreHelper.getStore();
      const parsed: Object = JSON.parse(text) as Object;
      if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) { throw new Error('无效备份'); }
      const root: Record<string, Object> = parsed as Record<string, Object>;
      const legacy: boolean = root['version'] === 1;
      const snapshot: BackupSnapshot = legacy ? LegacyBackup.convert(parsed, store.version) : parsed as BackupSnapshot;
      BackupSnapshotValidator.validate(snapshot);
      await this.validateDatabase(snapshot);
      if (confirm !== undefined) {
        if ((current !== undefined && !current()) || !await confirm(this.review(snapshot, legacy)) ||
          (current !== undefined && !current())) {
          result.cancelled = true;
          return result;
        }
      }
      // Invalid input never changes the session. Once validated, drain all old-owner work
      // before even capturing preferences or opening the account replacement transaction.
      DatabaseRestoreState.begin();
      replacing = true;
      wasRunning = daily.isTimerRunning();
      daily.stopAutoRefresh();
      replacementRevision = await UserService.getInstance().beginLocalSessionReplacement();
      oldPrefs = PreferencesStore.exportPortable();
      transaction = await store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE });
      const oldUsers: BackupTable = this.readTable('user_accounts', await transaction.querySql('SELECT * FROM user_accounts'));
      const maxRs: relationalStore.ResultSet = await transaction.querySql(
        "SELECT MAX(value) AS max_id FROM (SELECT COALESCE(MAX(id),0) AS value FROM user_accounts UNION ALL SELECT seq AS value FROM sqlite_sequence WHERE name='user_accounts')");
      let nextId: number = 0;
      try { if (maxRs.goToFirstRow()) { nextId = maxRs.getLong(0); } } finally { maxRs.close(); }
      this.remapUsers(snapshot, nextId);
      this.retainLocalPreferences(snapshot, oldPrefs, legacy);
      const journal: BackupRecovery = new BackupRecovery();
      journal.marker = `${Date.now()}-${Math.random()}`;
      journal.oldPreferences = oldPrefs;
      journal.nextPreferences = snapshot.preferences;
      journal.oldUsers = oldUsers.rows.map((row: Record<string, BackupCell>): number => Number(row['id']));
      journal.newUsers = snapshot.credentials.map((credential: BackupCredential): number => credential.userId);
      journalSaved = true;
      await PreferencesStore.saveBackupJournal(JSON.stringify(journal));
      for (const credential of snapshot.credentials) {
        staged.push(credential.userId);
        if (credential.cookie.length > 0) { await TokenVault.saveCookie(credential.userId, credential.cookie); }
      }
      // Child-first deletion and parent-first insertion also work when SQLite foreign keys
      // are enabled. A pre-v7 payload intentionally never touches the Backpack tables.
      const names: string[] = BackupSnapshotValidator.tablesForSchema(snapshot.schemaVersion)
        .filter((name: string): boolean => !legacy || BackupService.LEGACY_RESTORE_TABLES.includes(name));
      for (let i: number = names.length - 1; i >= 0; i--) {
        await transaction.delete(new relationalStore.RdbPredicates(names[i]));
      }
      for (const name of names) {
        await BackupTableWriter.restore(transaction, this.table(snapshot, name));
      }
      await transaction.delete(new relationalStore.RdbPredicates('backup_recovery'));
      await transaction.insert('backup_recovery', { 'id': 1, 'marker': journal.marker });
      prefsChanged = true;
      await PreferencesStore.replacePortable(snapshot.preferences);
      await transaction.commit();
      transaction = undefined;
      committed = true;
      for (const user of oldUsers.rows) { await TokenVault.removeCookie(Number(user['id'])); }
      await PreferencesStore.saveBackupJournal('');
      journalSaved = false;
      await UserService.getInstance().reloadLocalSession();
      this.publishRestoredPreferences();
      AppStorage.setOrCreate<number>('dailyNoteVersion', Date.now());
      result.ok = true;
      result.message = legacy ? '旧版备份已还原；已有养成、挑战历史和背包存档保留，请重启应用' :
        (snapshot.schemaVersion < 7 ? '备份已还原，已有背包和离线角色快照保留，请重启应用' :
          snapshot.schemaVersion < 10 ? '备份已还原，已有离线角色快照保留，请重启应用' : '全部本地数据已还原，请重启应用');
    } catch (e) {
      // A committed replacement with unfinished vault cleanup must retain its journal.
      let recovered: boolean = !committed || !journalSaved;
      if (transaction !== undefined) {
        try { await transaction.rollback(); } catch (rollbackError) { recovered = false; }
      }
      if (!committed && recovered) {
        if (prefsChanged) {
          try { await PreferencesStore.replacePortable(oldPrefs); } catch (prefsError) { recovered = false; }
        }
        for (const id of staged) {
          try { await TokenVault.removeCookie(id); } catch (vaultError) { recovered = false; }
        }
      }
      if (journalSaved && recovered) {
        try { await PreferencesStore.saveBackupJournal(''); } catch (journalError) { recovered = false; }
      }
      if (!committed && recovered && replacementRevision >= 0 && PreferencesStore.getBackupJournal().length === 0) {
        UserService.getInstance().cancelLocalSessionReplacement(replacementRevision);
      }
      result.ok = committed;
      result.needsRecovery = !recovered;
      result.message = !recovered ? '还原恢复待完成，请重启应用后重试' : (committed ? '数据已还原，请重启应用刷新会话' : `未还原：${(e as Error).message}`);
      Logger.warn('BackupService', committed ? 'post-restore session refresh failed' : 'restore rejected or rolled back');
    } finally {
      if (replacing) { DatabaseRestoreState.finish(committed); }
      if (committed) { this.notifyRestoredData(); }
      this.busy = false;
      if (wasRunning && !committed && PreferencesStore.getBackupJournal().length === 0) {
        daily.startAutoRefresh(PreferencesStore.getRefreshIntervalMinutes());
      }
    }
    return result;
  }
}
