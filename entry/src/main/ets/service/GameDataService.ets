/**
 * Game-data facade: one verified metadata/icon cohort is pinned for this process.
 * Updates/reset/rollback change the next-launch selection, never existing consumers.
 * Legacy community domains retain their bundled compatibility fallback; old per-file
 * caches and Preferences version strings are not evidence of a complete snapshot.
 */
import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../common/AppContext';
import { GameDataUpdater, UpdateProgress } from '../data/remote/GameDataUpdater';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { GameDataManifest, GameDataManifestPolicy, GameDataMissingAvatarError, ItemType } from '../data/remote/GameDataManifestPolicy';
import { Logger } from '../common/Logger';
import { BundledLanguageTables, BundledText } from '../data/local/BundledText';
import { GameDataUpdateStatus } from '../model/GameDataUpdateStatus';
export { GameDataUpdateStatus } from '../model/GameDataUpdateStatus';

const TAG: string = 'GameDataService';

export type GameLanguageTableReader = (table: string, withTexts: boolean) => Promise<string>;

/** 数据域枚举（新增域在此扩展，路径约定在 pathOf） */
export enum GameDataDomain {
  WikiAvatar = 'wiki_avatar',
  WikiWeapon = 'wiki_weapon',
  WikiMonster = 'wiki_monster',
  Achievement = 'achievement',
  AvatarCurve = 'avatar_curve',
}

export class GameDataService {
  private static instance: GameDataService = new GameDataService();

  static getInstance(): GameDataService {
    return GameDataService.instance;
  }

  /** Coalesce startup validation before any metadata consumer or page is mounted. */
  static initializeSnapshot(): Promise<void> { return GameDataUpdater.initializeSnapshot(); }
  static updateStatus(): GameDataUpdateStatus { return GameDataUpdater.updateStatus(); }
  static subscribeUpdate(listener: (status: GameDataUpdateStatus) => void): () => void {
    return GameDataUpdater.subscribeUpdate(listener);
  }
  static async cancelUpdate(expectedId?: number): Promise<GameDataUpdateStatus> {
    const status: GameDataUpdateStatus = await GameDataUpdater.cancelUpdate(expectedId);
    if (status.state === 'cancelled' && (expectedId === undefined || expectedId === status.id)) {
      GameDataService.markChecked();
    }
    return status;
  }

  pendingVersion(): string { return GameDataUpdater.pendingVersion(); }
  pendingState(): string { return GameDataUpdater.pendingState(); }
  canRollback(): boolean { return GameDataUpdater.canRollback(); }
  static selectionReview(): string { return GameDataUpdater.selectionReview(); }
  static async rollbackRemote(review?: string): Promise<boolean> {
    const changed: boolean = await GameDataUpdater.rollback(review);
    if (changed) { GameDataService.markChecked(); }
    return changed;
  }

  /** 该域对应 rawfile 内置文件名（回退源；与远端同名，远端成功后覆盖语义） */
  private static rawfileOf(domain: GameDataDomain): string {
    switch (domain) {
      case GameDataDomain.WikiAvatar:
        return 'wiki_avatar.json';
      case GameDataDomain.WikiWeapon:
        return 'wiki_weapon.json';
      case GameDataDomain.WikiMonster:
        return 'wiki_monster.json';
      case GameDataDomain.Achievement:
        return 'achievement_zh.json';
      case GameDataDomain.AvatarCurve:
        return 'avatar_curve.json';
      default:
        return '';
    }
  }

  /** 该域远端相对路径（GameDataUpdater.metadataPath 用） */
  private static remotePathOf(domain: GameDataDomain): string {
    switch (domain) {
      case GameDataDomain.WikiAvatar:
        return 'wiki_avatar.json';
      case GameDataDomain.WikiWeapon:
        return 'wiki_weapon.json';
      case GameDataDomain.WikiMonster:
        return 'wiki_monster.json';
      case GameDataDomain.Achievement:
        return 'achievement.json';
      case GameDataDomain.AvatarCurve:
        return 'avatar_curve.json';
      default:
        return '';
    }
  }

  /**
   * 读取某域元数据文本（远端更新优先，空则回退 rawfile）。
   * 返回值可能为空串（两者皆无）——调用方自行兜底。
   */
  async readText(domain: GameDataDomain): Promise<string> {
    await GameDataService.initializeSnapshot();
    // 1) 远端更新版
    const remote: string = GameDataUpdater.readMetadata(GameDataService.remotePathOf(domain));
    if (remote.length > 0) {
      return remote;
    }
    // 2) rawfile 内置版
    try {
      const rm = AppContextProvider.getResourceManager();
      const raw: Uint8Array = await rm.getRawFileContent(GameDataService.rawfileOf(domain));
      return util.TextDecoder.create('utf-8').decodeToString(raw);
    } catch (e) {
      Logger.warn(TAG, `rawfile ${domain} not found`);
      return '';
    }
  }

  /** 是否已用远端更新版（判断是否可用远端数据） */
  hasRemote(domain: GameDataDomain): boolean {
    return GameDataUpdater.readMetadata(GameDataService.remotePathOf(domain)).length > 0;
  }

  /**
   * 读取远端更新图标（file:// 前缀供 Image 组件用）；未下载返回空串。
   * 远端图标路径约定：icons/{Category}/{Name}.png（与 rawfile/icons 同构）
   * @param category 类别目录（AvatarIcon/EquipIcon/MonsterIcon/Skill/Talent/ItemIcon/AchievementIcon）
   * @param name 图标名（不含扩展名）
   */
  readIcon(category: string, name: string): string {
    if (category.length === 0 || name.length === 0) {
      return '';
    }
    return GameDataUpdater.readImage(`icons/${category}/${name}.png`);
  }

  /** 是否有远端图标（已下载过） */
  hasIcon(category: string, name: string): boolean {
    return this.readIcon(category, name).length > 0;
  }

  /** 发布清单的 path 保留 metadata/ 前缀；与下载器 itemPath 的落盘规则一致。 */
  static async readMetadataFile(name: string, withAvatarTexts: boolean = true): Promise<string> {
    await GameDataService.initializeSnapshot();
    const path: string = `metadata/${name}`;
    GameDataManifestPolicy.validatePath(path, ItemType.Text);
    const languageFile: boolean = GameDataManifestPolicy.isLanguagePath(path);
    const remote: string = languageFile ? await GameDataUpdater.readLanguageMetadata(path) : GameDataUpdater.readMetadata(path);
    if (remote.length > 0) { return remote; } // Entire selected cohort was verified together at startup.
    const raw: Uint8Array = await GameDataService.bundledMetadata(path, withAvatarTexts);
    const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
    return languageFile ? GameDataManifestPolicy.stripBom(text) : text;
  }

  /** Paired only with the bundled cohort. Developer builds without this optional index use the source tables. */
  static async readBundledWishRanks(): Promise<Uint8Array> {
    try {
      const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent('wish-ranks.bin');
      if (bytes.length > 0 && bytes.length <= 128 * 1024) {
        return bytes;
      }
    } catch (_) { /* The uncompressed source tree has no generated index. */ }
    return new Uint8Array(0);
  }

  /** Both large language tables are packed only in CI. Live updates remain verified JSON. */
  private static bundledMetadata(path: string, withAvatarTexts: boolean): Promise<Uint8Array> {
    return path === GameDataManifestPolicy.AVATAR_PATH || GameDataManifestPolicy.isLanguagePath(path) ?
      BundledText.read(path, undefined, withAvatarTexts) :
      AppContextProvider.getResourceManager().getRawFileContent(path);
  }

  /** Display layers: a sparse verified language update keeps the bundled translations it omits. */
  static async readLanguageFiles(name: string, bindTables?: (read: GameLanguageTableReader) => void): Promise<string[]> {
    await GameDataService.initializeSnapshot();
    const path: string = `metadata/${name}`;
    if (!GameDataManifestPolicy.isLanguagePath(path)) { throw new Error('未知游戏语言文件'); }
    const layers: string[] = [];
    try {
      const load: (tables: BundledLanguageTables) => void = (tables: BundledLanguageTables): void => {
        if (bindTables !== undefined) {
          bindTables(async (table: string, withTexts: boolean): Promise<string> => {
            const bytes: Uint8Array | undefined = await tables.table(table, withTexts);
            return bytes === undefined ? '' : util.TextDecoder.create('utf-8').decodeToString(bytes);
          });
        }
      };
      const raw: Uint8Array = await BundledText.read(path, bindTables === undefined ? undefined : load);
      layers.push(GameDataManifestPolicy.stripBom(util.TextDecoder.create('utf-8').decodeToString(raw)));
    } catch (_) { Logger.warn(TAG, `bundled language ${name} unavailable`); }
    const remote: string = await GameDataUpdater.readLanguageMetadata(path);
    if (remote.length > 0) { layers.push(remote); }
    return layers;
  }

  /** 当前远端版本号（无则 ''） */
  remoteVersion(): string {
    return GameDataUpdater.localVersion();
  }

  /** 从 GitHub 触发一次全量更新（进度回调给 UI） */
  async updateAll(onProgress?: (done: number, total: number, current: string) => void, automatic: boolean = false): Promise<string> {
    const manifest = await GameDataUpdater.update((p: UpdateProgress) => {
      if (onProgress !== undefined) {
        onProgress(p.done, p.total, p.current);
      }
    }, automatic);
    GameDataService.markChecked();
    return manifest.channelVersion;
  }

  private static markChecked(): void {
    try { PreferencesStore.setGameDataLastCheckTime(Date.now()); }
    catch (_) { Logger.warn(TAG, 'game data check time unavailable'); }
  }

  static isIncompatibleError(message: string): boolean { return message === GameDataMissingAvatarError.MESSAGE; }

  /** 清单或网络问题返回 null。已核实的角色缺失单独提示，允许直接点更新重新校验。 */
  async checkUpdateAvailable(): Promise<boolean | null> {
    try {
      await GameDataService.initializeSnapshot();
      const manifest: GameDataManifest = await GameDataUpdater.fetchManifest();
      if (!GameDataUpdater.hasUpdate(manifest)) { return false; }
      if (!GameDataUpdater.knownIncompatible(manifest)) { return true; }
    } catch (e) {
      Logger.warn(TAG, `check update fail: ${(e as Error).message}`);
      return null;
    }
    throw new Error(GameDataMissingAvatarError.MESSAGE);
  }

  /** 启动时复用更新器在锁内完成的版本检查，避免分支和清单重复拉取。
   *  成功或主动取消才开始冷却。已有操作或待生效的切换先于启动任务。 */
  async autoCheckAndUpdate(): Promise<boolean> {
    const now: number = Date.now();
    const last: number = PreferencesStore.getGameDataLastCheckTime();
    if (last > 0 && last <= now && now - last < 24 * 60 * 60 * 1000) { return false; }
    await GameDataService.initializeSnapshot();
    const status: GameDataUpdateStatus = GameDataService.updateStatus();
    if (status.id !== 0 || !status.settled || this.pendingState() !== 'none') { return false; }
    try {
      await this.updateAll(undefined, true);
      return this.pendingState() === 'remote';
    } catch (e) {
      Logger.warn(TAG, 'game data auto update fail');
      return false;
    }
  }

  /** 下次启动回退整版内置数据；保留当前读者和既有文件。 */
  static clearRemote(review?: string): void {
    GameDataUpdater.clearAll(review);
    GameDataService.markChecked();
  }
}
