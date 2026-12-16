/**
 * PreferencesStore.ets
 * @ohos.data.preferences 封装：设置项读写（当前账号/UID、刷新间隔、自动刷新、主题、设备ID、阈值）。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Logger } from '../../common/Logger';
import { BackupSnapshotValidator } from '../../model/BackupSnapshot';

const TAG: string = 'Prefs';

export class PreferencesStore {
  static readonly KEY_DAILY_CARD_BACKGROUND: string = 'dailynote.card_background_pic';
  /** Display and privacy choices belong to this device, outside the portable dailynote.* namespace. */
  static readonly KEY_DAILY_CARD_OPTIONS: string = 'widget.options.v1';
  static readonly PREFS_NAME: string = 'snap_hutao_prefs';

  // ---- keys ----
  static readonly KEY_CURRENT_USER_ID: string = 'app.current_user_id';
  static readonly KEY_CURRENT_UID: string = 'app.current_uid';
  static readonly KEY_USER_ORDER: string = 'app.user_order';
  static readonly KEY_REFRESH_INTERVAL: string = 'dailynote.refresh_interval_minutes';
  static readonly KEY_AUTO_REFRESH: string = 'dailynote.auto_refresh_enabled';
  static readonly KEY_THEME_MODE: string = 'theme.mode';
  /** 应用内减少动态效果；不代表操作系统辅助功能设置。 */
  static readonly KEY_REDUCE_MOTION: string = 'app.reduce_motion';
  static readonly KEY_DEVICE_ID: string = 'app.device_id';
  static readonly KEY_BBS_DEVICE_ID: string = 'app.bbs_device_id';
  static readonly KEY_AMBIENT_STRENGTH: string = 'app.ambient_strength';
  static readonly KEY_DAILY_BG_ENABLED: string = 'app.daily_bg_enabled';
  static readonly KEY_BG_IMAGE_TYPE: string = 'app.bg_image_type';
  static readonly KEY_BG_FOLDER_PATH: string = 'app.bg_folder_path';
  static readonly KEY_DEVICE_FP: string = 'app.device_fp';
  static readonly KEY_DEVICE_FP_TIME: string = 'app.device_fp_time';
  /** 极验自定义组合接口（{0}=gt {1}=challenge），留空禁用（对齐 Windows GeetestCustomCompositeUrl） */
  static readonly KEY_GEETEST_CUSTOM_URL: string = 'risk.geetest_custom_composite_url';
  /** 主页游戏活动日历显示（对齐 Windows IsHomeAnnouncementActivityCalendarPresented，默认开） */
  static readonly KEY_HOME_ACT_CALENDAR: string = 'home.act_calendar_presented';
  /** 主页显示未在进行中的版本活动事件（对齐 Windows HomeAnnouncementActPreviewEnabled，默认关） */
  static readonly KEY_HOME_ACT_PREVIEW: string = 'home.act_preview_enabled';
  /** 应用启动次数（主页欢迎语文案用，对齐 Windows LaunchTimes） */
  static readonly KEY_LAUNCH_TIMES: string = 'app.launch_times';
  /** 元数据自动检查上次触发时刻（启动自动检查节流，24h 一次） */
  static readonly KEY_GAMEDATA_LAST_CHECK_TIME: string = 'gamedata.last_check_time';
  /** Windows AppOptions：三个祈愿显示开关均默认关闭。 */
  static readonly KEY_GACHA_EMPTY_OVERVIEW: string = 'gacha.empty_overview_visible';
  static readonly KEY_GACHA_EMPTY_HISTORY: string = 'gacha.empty_history_visible';
  static readonly KEY_GACHA_UNOBTAINED: string = 'gacha.unobtained_visible';

  /** 主页仪表板卡片键（数组顺序即默认顺序，对齐 Windows HomeCards 七卡） */
  static readonly HOME_CARD_KEYS: string[] =
    ['launch', 'gacha', 'achievement', 'dailynote', 'ledger', 'calendar', 'signin'];
  /** 卡片显示名（与 HOME_CARD_KEYS 一一对应） */
  static readonly HOME_CARD_NAMES: string[] =
    ['启动游戏', '祈愿记录', '成就管理', '实时便笺', '旅行者札记', '活动日历', '每日签到'];

  // ---- defaults ----
  static readonly DEFAULT_REFRESH_INTERVAL: number = 30;
  static readonly DAILY_NOTE_REFRESH_INTERVALS: number[] = [4, 8, 30, 40, 60];
  static readonly DEFAULT_AUTO_REFRESH: boolean = false;
  static readonly DEFAULT_THEME_MODE: string = 'system';
  static readonly DEFAULT_REDUCE_MOTION: boolean = false;
  /** 沉浸光感强度 0~1（0=关闭），默认 0.25 */
  static readonly DEFAULT_AMBIENT_STRENGTH: number = 0.25;
  static readonly DEFAULT_DAILY_BG_ENABLED: boolean = true;

  private static prefs: preferences.Preferences | undefined = undefined;
  private static initializing: Promise<void> | undefined = undefined;
  private static readonly localWrites: Map<string, Promise<boolean>> = new Map<string, Promise<boolean>>();

  static async init(context: common.Context): Promise<void> {
    if (PreferencesStore.prefs !== undefined) {
      return;
    }
    if (PreferencesStore.initializing === undefined) {
      PreferencesStore.initializing = PreferencesStore.open(context);
    }
    const pending: Promise<void> = PreferencesStore.initializing;
    try { await pending; }
    finally {
      if (PreferencesStore.initializing === pending) { PreferencesStore.initializing = undefined; }
    }
  }

  private static async open(context: common.Context): Promise<void> {
    const p: preferences.Preferences = await preferences.getPreferences(context, PreferencesStore.PREFS_NAME);
    PreferencesStore.prefs = p;
    Logger.info(TAG, 'preferences initialized');
  }

  /** 是否已完成初始化（Form 卡片进程可能早于 EntryAbility 启动，调用前需判断） */
  static isReady(): boolean {
    return PreferencesStore.prefs !== undefined;
  }

  private static getStore(): preferences.Preferences {
    if (PreferencesStore.prefs === undefined) {
      throw new Error('preferences not initialized');
    }
    return PreferencesStore.prefs;
  }

  // ---- 通用 ----
  static getString(key: string, def: string): string {
    return PreferencesStore.getStore().getSync(key, def) as string;
  }

  static getNumber(key: string, def: number): number {
    return PreferencesStore.getStore().getSync(key, def) as number;
  }

  static getBool(key: string, def: boolean): boolean {
    return PreferencesStore.getStore().getSync(key, def) as boolean;
  }

  static setString(key: string, value: string): void {
    const store = PreferencesStore.getStore();
    store.putSync(key, value);
    store.flush().catch((e: Error) => {
      Logger.warn(TAG, `flush fail ${e.message}`);
    });
  }

  static setNumber(key: string, value: number): void {
    const store = PreferencesStore.getStore();
    store.putSync(key, value);
    store.flush().catch((e: Error) => {
      Logger.warn(TAG, `flush fail ${e.message}`);
    });
  }

  static setBool(key: string, value: boolean): void {
    const store = PreferencesStore.getStore();
    store.putSync(key, value);
    store.flush().catch((e: Error) => {
      Logger.warn(TAG, `flush fail ${e.message}`);
    });
  }

  /** These device-local choices need confirmed persistence before the UI can report success. */
  static async saveLocalChoice(key: string, value: boolean | number): Promise<boolean> {
    if (key === 'storage.library.on_demand.v1' || key === 'storage.download.exchange.v1') {
      if (typeof value !== 'boolean') { return false; }
    } else if ((key !== 'setup.local.stage.v1' && key !== 'storage.library.pack.v1') ||
      typeof value !== 'number' || !Number.isSafeInteger(value)) { return false; }

    // Serialize each key so a second edit never captures a provisional value as its rollback target.
    const prior: Promise<boolean> | undefined = PreferencesStore.localWrites.get(key);
    const write = (): Promise<boolean> => PreferencesStore.persistLocalChoice(key, value);
    const task: Promise<boolean> = prior === undefined ? write() : prior.then(write);
    PreferencesStore.localWrites.set(key, task);
    try { return await task; }
    finally {
      if (PreferencesStore.localWrites.get(key) === task) { PreferencesStore.localWrites.delete(key); }
    }
  }

  private static async persistLocalChoice(key: string, value: boolean | number): Promise<boolean> {
    try {
      const store: preferences.Preferences = PreferencesStore.getStore();
      const before: preferences.ValueType | undefined = store.hasSync(key) ? store.getSync(key, value) : undefined;
      store.putSync(key, value);
      try {
        await store.flush();
      } catch (_) {
        if (store.hasSync(key) && store.getSync(key, value) === value) {
          if (before === undefined) { store.deleteSync(key); }
          else { store.putSync(key, before); }
          await store.flush();
        }
        return false;
      }
      return store.hasSync(key) && store.getSync(key, value) === value;
    } catch (_) { return false; }
  }

  // ---- 业务便捷方法 ----
  private static readonly LEGACY_BUILD_PAIR: string = 'app.update.launched_builds_v1';

  /** Portable application preferences only; exclude device identity, installation history and secrets. */
  static exportPortable(): Record<string, string | number | boolean> {
    const all: Record<string, Object> = PreferencesStore.getStore().getAllSync() as Record<string, Object>;
    const result: Record<string, string | number | boolean> = {};
    for (const key of Object.keys(all)) {
      const value: Object = all[key];
      if (key !== PreferencesStore.LEGACY_BUILD_PAIR && BackupSnapshotValidator.portableKey(key) &&
        (typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean')) {
        result[key] = value as string | number | boolean;
      }
    }
    return result;
  }

  static async replacePortable(values: Record<string, string | number | boolean>): Promise<void> {
    const store: preferences.Preferences = PreferencesStore.getStore();
    const previous: Record<string, string | number | boolean> = PreferencesStore.exportPortable();
    for (const key of Object.keys(previous)) {
      store.deleteSync(key);
    }
    for (const key of Object.keys(values)) {
      if (key === PreferencesStore.LEGACY_BUILD_PAIR) { continue; }
      if (!BackupSnapshotValidator.portableKey(key)) {
        throw new Error('不允许还原设备身份或凭据设置');
      }
      store.putSync(key, values[key]);
    }
    await store.flush();
  }

  static getBackupJournal(): string {
    return PreferencesStore.getString('backup.restore_journal_v1', '');
  }

  static async saveBackupJournal(text: string): Promise<void> {
    const store: preferences.Preferences = PreferencesStore.getStore();
    if (text.length > 0) { store.putSync('backup.restore_journal_v1', text); }
    else { store.deleteSync('backup.restore_journal_v1'); }
    await store.flush();
  }

  static getCurrentUserId(): number {
    return PreferencesStore.getNumber(PreferencesStore.KEY_CURRENT_USER_ID, 0);
  }

  static setCurrentUserId(id: number): void {
    PreferencesStore.setNumber(PreferencesStore.KEY_CURRENT_USER_ID, id);
  }

  static getCurrentUid(): string {
    return PreferencesStore.getString(PreferencesStore.KEY_CURRENT_UID, '');
  }

  static setCurrentUid(uid: string): void {
    PreferencesStore.setString(PreferencesStore.KEY_CURRENT_UID, uid);
  }

  static parseUserOrder(value: string | number | boolean): number[] {
    if (typeof value !== 'string') { return []; }
    try {
      const parsed: Object = JSON.parse(value) as Object;
      if (!Array.isArray(parsed)) { return []; }
      const order: number[] = [];
      for (const id of parsed as Object[]) {
        if (typeof id === 'number' && Number.isSafeInteger(id) && id > 0 && !order.includes(id)) {
          order.push(id);
        }
      }
      return order;
    } catch (e) { return []; }
  }

  static getUserOrder(): number[] {
    return PreferencesStore.parseUserOrder(PreferencesStore.getString(PreferencesStore.KEY_USER_ORDER, '[]'));
  }

  static async saveUserOrder(order: number[]): Promise<void> {
    const store: preferences.Preferences = PreferencesStore.getStore();
    const key: string = PreferencesStore.KEY_USER_ORDER;
    const previous: string = PreferencesStore.getString(key, '[]');
    store.putSync(key, JSON.stringify(order));
    try {
      await store.flush();
    } catch (e) {
      store.putSync(key, previous);
      await store.flush().catch((): void => { Logger.warn(TAG, 'user order rollback failed'); });
      throw new Error('账号顺序保存失败，请稍后重试');
    }
  }

  static async saveDailyCardOptions(text: string): Promise<void> {
    const values: Record<string, string> = {};
    values[PreferencesStore.KEY_DAILY_CARD_OPTIONS] = text;
    await PreferencesStore.saveStrings(values, '桌面卡片设置保存失败，请重试');
  }

  static async saveDailyCardBackground(picture: string): Promise<void> {
    const store: preferences.Preferences = PreferencesStore.getStore();
    const key: string = PreferencesStore.KEY_DAILY_CARD_BACKGROUND;
    const previous: string = PreferencesStore.getString(key, '');
    store.putSync(key, picture);
    try {
      await store.flush();
    } catch (_) {
      if (PreferencesStore.getString(key, '') === picture) {
        store.putSync(key, previous);
        await store.flush().catch((): void => { Logger.warn(TAG, 'card background rollback failed'); });
      }
      throw new Error('桌面卡片背景保存失败，请重试');
    }
  }

  static getCookieExchangeTime(userId: number): number {
    return PreferencesStore.getNumber(`session.cookie_refresh_${userId}`, 0);
  }

  static setCookieExchangeTime(userId: number, time: number): void {
    PreferencesStore.setNumber(`session.cookie_refresh_${userId}`, time);
  }

  static getRefreshIntervalMinutes(): number {
    const minutes: number = PreferencesStore.getNumber(PreferencesStore.KEY_REFRESH_INTERVAL, PreferencesStore.DEFAULT_REFRESH_INTERVAL);
    // Honor earlier versions' persisted 5/10/15-minute choices until the user chooses a new interval.
    return PreferencesStore.DAILY_NOTE_REFRESH_INTERVALS.includes(minutes) || minutes === 5 || minutes === 10 || minutes === 15
      ? minutes : PreferencesStore.DEFAULT_REFRESH_INTERVAL;
  }

  static setRefreshIntervalMinutes(min: number): void {
    if (PreferencesStore.DAILY_NOTE_REFRESH_INTERVALS.includes(min)) {
      PreferencesStore.setNumber(PreferencesStore.KEY_REFRESH_INTERVAL, min);
    }
  }

  static getAutoRefreshEnabled(): boolean {
    return PreferencesStore.getBool(PreferencesStore.KEY_AUTO_REFRESH, PreferencesStore.DEFAULT_AUTO_REFRESH);
  }

  static setAutoRefreshEnabled(enabled: boolean): void {
    PreferencesStore.setBool(PreferencesStore.KEY_AUTO_REFRESH, enabled);
  }

  static getThemeMode(): string {
    return PreferencesStore.getString(PreferencesStore.KEY_THEME_MODE, PreferencesStore.DEFAULT_THEME_MODE);
  }

  static setThemeMode(mode: string): void {
    PreferencesStore.setString(PreferencesStore.KEY_THEME_MODE, mode);
  }

  static getReduceMotionEnabled(): boolean {
    return PreferencesStore.getBool(PreferencesStore.KEY_REDUCE_MOTION,
      PreferencesStore.DEFAULT_REDUCE_MOTION) === true;
  }

  static setReduceMotionEnabled(enabled: boolean): void {
    PreferencesStore.setBool(PreferencesStore.KEY_REDUCE_MOTION, enabled);
  }

  static getDeviceId(): string {
    let id: string = PreferencesStore.getString(PreferencesStore.KEY_DEVICE_ID, '');
    if (id.length === 0) {
      id = PreferencesStore.genDeviceId();
      PreferencesStore.setString(PreferencesStore.KEY_DEVICE_ID, id);
    }
    return id;
  }

  /** BBS 登录链路稳定 device_id（GUID 形态）。固定设备身份可显著降低登录风控触发率 */
  static getBbsDeviceId(): string {
    let id: string = PreferencesStore.getString(PreferencesStore.KEY_BBS_DEVICE_ID, '');
    if (id.length === 0) {
      id = PreferencesStore.genDeviceId();
      PreferencesStore.setString(PreferencesStore.KEY_BBS_DEVICE_ID, id);
    }
    // GUID 形态：8-4-4-4-12（genDeviceId 生成 53 位 hex，裁取 32 位按段拼接）
    const hex: string = id.replace(/-/g, '').substring(0, 32);
    return `${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}`;
  }

  static getAmbientStrength(): number {
    return PreferencesStore.getNumber(PreferencesStore.KEY_AMBIENT_STRENGTH, PreferencesStore.DEFAULT_AMBIENT_STRENGTH);
  }

  static setAmbientStrength(v: number): void {
    PreferencesStore.setNumber(PreferencesStore.KEY_AMBIENT_STRENGTH, v);
  }

  // ===== 界面材质（UiSurface 令牌层；键未初始化时从旧 ambient_strength 迁移） =====
  static readonly KEY_MATERIAL_MODE: string = 'app.material.mode';
  static readonly KEY_MATERIAL_LEVEL: string = 'app.material.level';

  /** 模式：0=普通材质，1=高级材质（沉浸光感） */
  static getMaterialMode(): number {
    const v: number = PreferencesStore.getNumber(PreferencesStore.KEY_MATERIAL_MODE, -1);
    if (v >= 0) {
      return v;
    }
    // 迁移：旧「沉浸光感」关闭 → 普通材质；标准/增强 → 高级材质
    const migrated: number = PreferencesStore.getAmbientStrength() <= 0 ? 0 : 1;
    PreferencesStore.setNumber(PreferencesStore.KEY_MATERIAL_MODE, migrated);
    return migrated;
  }

  static setMaterialMode(v: number): void {
    PreferencesStore.setNumber(PreferencesStore.KEY_MATERIAL_MODE, v);
  }

  /** 级别：-1=跟随系统推荐，0=低，1=中，2=高 */
  static getMaterialLevel(): number {
    const v: number = PreferencesStore.getNumber(PreferencesStore.KEY_MATERIAL_LEVEL, -99);
    if (v > -99) {
      return v;
    }
    // 迁移：旧「增强」→ 高；旧「标准」→ 中；其余 → 跟随系统推荐
    const strength: number = PreferencesStore.getAmbientStrength();
    const migrated: number = strength >= 1 ? 2 : (strength > 0 ? 1 : -1);
    PreferencesStore.setNumber(PreferencesStore.KEY_MATERIAL_LEVEL, migrated);
    return migrated;
  }

  static setMaterialLevel(v: number): void {
    PreferencesStore.setNumber(PreferencesStore.KEY_MATERIAL_LEVEL, v);
  }

  static getDailyBgEnabled(): boolean {
    return PreferencesStore.getBool(PreferencesStore.KEY_DAILY_BG_ENABLED, PreferencesStore.DEFAULT_DAILY_BG_ENABLED);
  }

  static setDailyBgEnabled(v: boolean): void {
    PreferencesStore.setBool(PreferencesStore.KEY_DAILY_BG_ENABLED, v);
  }

  // ---- 背景图片（对齐 Windows BackgroundImageType：none/local/bing）----

  /** 背景来源类型；未设置时按旧版"每日背景"开关迁移（开=local 内置图 / 关=none） */
  static getBackgroundImageType(): string {
    const saved: string = PreferencesStore.getString(PreferencesStore.KEY_BG_IMAGE_TYPE, '');
    if (saved.length > 0) {
      return saved;
    }
    // 默认 none：主题渐变（最稳妥，避免本地/内置图与浅色主题叠加产生偏色）
    return 'none';
  }

  static setBackgroundImageType(v: string): void {
    PreferencesStore.setString(PreferencesStore.KEY_BG_IMAGE_TYPE, v);
  }

  static getBackgroundFolderPath(): string {
    return PreferencesStore.getString(PreferencesStore.KEY_BG_FOLDER_PATH, '');
  }

  /** Publish media paths only after all the related preferences have flushed successfully. */
  static async saveBackgroundSelection(values: Record<string, string>): Promise<void> {
    await PreferencesStore.saveStrings(values, '背景设置保存失败，请重试');
  }

  static async saveImportedScores(values: Record<string, string>): Promise<void> {
    for (const key of Object.keys(values)) {
      if (key !== 'app.backpack.score_profiles.v1' && !/^app\.relic\.score\.option\.1\d{7}$/.test(key)) {
        throw new Error('评分方案的存储键无效');
      }
    }
    await PreferencesStore.saveStrings(values, '评分方案保存失败，请重试');
  }

  /** Restore only keys still owned by this write if persistence fails. */
  private static async saveStrings(values: Record<string, string>, failure: string): Promise<void> {
    const store: preferences.Preferences = PreferencesStore.getStore();
    const before: Map<string, string> = new Map<string, string>();
    const written: string[] = [];
    try {
      for (const key of Object.keys(values)) {
        if (store.hasSync(key)) { before.set(key, PreferencesStore.getString(key, '')); }
        store.putSync(key, values[key]);
        written.push(key);
      }
      await store.flush();
    } catch (_) {
      for (const key of written) {
        if (store.getSync(key, '') !== values[key]) { continue; }
        const original: string | undefined = before.get(key);
        if (original === undefined) { store.deleteSync(key); }
        else { store.putSync(key, original); }
      }
      await store.flush().catch((): void => { Logger.warn(TAG, 'preference rollback failed'); });
      throw new Error(failure);
    }
  }

  // ---- 设备指纹（device_fp，降风控）----

  static getDeviceFp(): string {
    return PreferencesStore.getString(PreferencesStore.KEY_DEVICE_FP, '');
  }

  static getHomeActCalendar(): boolean {
    return PreferencesStore.getBool(PreferencesStore.KEY_HOME_ACT_CALENDAR, true);
  }

  static setHomeActCalendar(v: boolean): void {
    PreferencesStore.setBool(PreferencesStore.KEY_HOME_ACT_CALENDAR, v);
  }

  static getHomeActPreview(): boolean {
    return PreferencesStore.getBool(PreferencesStore.KEY_HOME_ACT_PREVIEW, false);
  }

  static setHomeActPreview(v: boolean): void {
    PreferencesStore.setBool(PreferencesStore.KEY_HOME_ACT_PREVIEW, v);
  }

  /** 主页卡片是否显示（对齐 Windows SettingHomeCardViewModel.IsPresented，默认开） */
  static getHomeCardPresented(key: string): boolean {
    return PreferencesStore.getBool(`home.card_${key}_presented`, true);
  }

  static setHomeCardPresented(key: string, v: boolean): void {
    PreferencesStore.setBool(`home.card_${key}_presented`, v);
  }

  /** 主页卡片顺序（对齐 Windows SettingHomeCardViewModel.Order；未设置时按 HOME_CARD_KEYS 默认序） */
  static getHomeCardOrder(key: string): number {
    const def: number = PreferencesStore.HOME_CARD_KEYS.indexOf(key);
    return PreferencesStore.getNumber(`home.card_${key}_order`, def);
  }

  static setHomeCardOrder(key: string, order: number): void {
    PreferencesStore.setNumber(`home.card_${key}_order`, order);
  }

  // ---- 自动签到（对齐 Windows AutoSignInService：默认开，按 UID 记进度/冷却）----

  static getAutoSignInEnabled(): boolean {
    return PreferencesStore.getBool('signin.auto_enabled', true);
  }

  static setAutoSignInEnabled(v: boolean): void {
    PreferencesStore.setBool('signin.auto_enabled', v);
  }

  /** 某 UID 已自动签到的服务器日 key（如 cn_gf01:2026-09-19） */
  static getAutoSignInCompletedDay(uid: string): string {
    return PreferencesStore.getString(`signin.auto_completed_${uid}`, '');
  }

  static setAutoSignInCompletedDay(uid: string, dayKey: string): void {
    PreferencesStore.setString(`signin.auto_completed_${uid}`, dayKey);
  }

  /** 某 UID 上次自动签到失败时间戳（ms；0=无失败） */
  static getAutoSignInLastFail(uid: string): number {
    return PreferencesStore.getNumber(`signin.auto_lastfail_${uid}`, 0);
  }

  static setAutoSignInLastFail(uid: string, ms: number): void {
    PreferencesStore.setNumber(`signin.auto_lastfail_${uid}`, ms);
  }

  /** 某 UID 上次自动签到的区服（变更时重置进度，对齐 Windows LastRegion） */
  static getAutoSignInRegion(uid: string): string {
    return PreferencesStore.getString(`signin.auto_region_${uid}`, '');
  }

  static setAutoSignInRegion(uid: string, region: string): void {
    PreferencesStore.setString(`signin.auto_region_${uid}`, region);
  }

  // ---- 便笺追踪列表（对齐 Windows DailyNote 多 UID 追踪；按登录用户隔离）----

  static getTrackedUids(userId: number): string[] {
    const raw: string = PreferencesStore.getString(`dailynote.tracked_${userId}`, '');
    if (raw.length === 0) {
      return [];
    }
    try {
      const arr = JSON.parse(raw) as Array<string>;
      const out: string[] = [];
      for (const v of arr) {
        if (typeof v === 'string' && v.length > 0) {
          out.push(v);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  static setTrackedUids(userId: number, uids: string[]): void {
    PreferencesStore.setString(`dailynote.tracked_${userId}`, JSON.stringify(uids));
  }

  /** 启动次数自增（欢迎语文案；EntryAbility onCreate 调用一次） */
  static bumpLaunchTimes(): number {
    const n: number = PreferencesStore.getNumber(PreferencesStore.KEY_LAUNCH_TIMES, 0) + 1;
    PreferencesStore.setNumber(PreferencesStore.KEY_LAUNCH_TIMES, n);
    return n;
  }

  static getLaunchTimes(): number {
    return PreferencesStore.getNumber(PreferencesStore.KEY_LAUNCH_TIMES, 0);
  }

  static getGameDataLastCheckTime(): number {
    return PreferencesStore.getNumber(PreferencesStore.KEY_GAMEDATA_LAST_CHECK_TIME, 0);
  }

  static setGameDataLastCheckTime(time: number): void {
    PreferencesStore.setNumber(PreferencesStore.KEY_GAMEDATA_LAST_CHECK_TIME, time);
  }

  static setDeviceFp(fp: string): void {
    PreferencesStore.setString(PreferencesStore.KEY_DEVICE_FP, fp);
    PreferencesStore.setNumber(PreferencesStore.KEY_DEVICE_FP_TIME, Date.now());
  }

  static getDeviceFpTime(): number {
    return PreferencesStore.getNumber(PreferencesStore.KEY_DEVICE_FP_TIME, 0);
  }

  /** 生成 32 位 hex 设备 ID（x-rpc-device_id） */
  private static genDeviceId(): string {
    const chars: string[] = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'];
    let result: string = '';
    for (let i = 0; i < 32; i++) {
      result += chars[Math.floor(Math.random() * 16)];
    }
    return result;
  }
}
