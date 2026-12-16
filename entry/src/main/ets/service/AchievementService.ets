/**
 * AchievementService.ets
 * 成就系统业务层（对齐 Windows AchievementService/AchievementStatisticsService，无云依赖）：
 * - 元数据：本地 rawfile achievement_zh.json（paimon-moe 社区数据集，73 分类 / 1500+ 成就）
 * - 多档案管理、完整成就进度、UIAF v1.1 导入导出与三种导入策略
 */
import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../common/AppContext';
import { AchievementRepo } from '../data/repo/AchievementRepo';
import { WikiMetaService } from './WikiMetaService';
import { LocalizedGameDataService } from './LocalizedGameDataService';
import {
  AchievementArchive,
  AchievementCompletion,
  AchievementCategory,
  AchievementEntry,
  AchievementRecord,
  AchievementStats,
  CategoryStats,
  UiafChanges,
  UiafCodec,
  UiafImportStrategy,
  UiafWriteProgress,
} from '../model/AchievementData';
import { Logger } from '../common/Logger';
import { GameDataService, GameDataDomain } from './GameDataService';
import { AppConstants } from '../common/Constants';

const TAG: string = 'AchievementService';

/** UIAF 导入结果 */
export class UiafImportResult extends UiafChanges {
  ok: boolean = false;
  message: string = '';
}

export class AchievementRecentCompletion {
  entry: AchievementEntry;
  /** 与成就页一致：未知时间及 UIAF 哨兵归零，只用于展示和排序。 */
  timestamp: number;

  constructor(entry: AchievementEntry, timestamp: number) {
    this.entry = entry;
    this.timestamp = AchievementRecentCompletion.displayTime(timestamp);
  }

  static displayTime(timestamp: number): number {
    return timestamp > 0 && timestamp < 253402271999 ? timestamp : 0;
  }
}

/** 首页每个档案的一次性本地统计快照，翻页时直接读取。 */
export class AchievementArchiveSummary {
  archive: AchievementArchive = new AchievementArchive();
  stats: AchievementStats = new AchievementStats();
  recent: AchievementRecentCompletion[] = [];
}

export class AchievementService {
  private static categories: AchievementCategory[] | undefined = undefined;
  private static idIndex: Map<number, AchievementEntry> = new Map();
  private static metadataVersion: string = '';
  private static loading: Promise<AchievementCategory[]> | undefined = undefined;

  /** 分类图标池（rawfile/icons/AchievementIcon 已有文件；paimon 分类按序循环映射） */
  private static readonly CATEGORY_ICONS: string[] = [
    'UI_AchievementIcon_A001', 'UI_AchievementIcon_A003', 'UI_AchievementIcon_A004',
    'UI_AchievementIcon_A005', 'UI_AchievementIcon_A006', 'UI_AchievementIcon_A008',
    'UI_AchievementIcon_A012', 'UI_AchievementIcon_A013', 'UI_AchievementIcon_A016',
    'UI_AchievementIcon_A019', 'UI_AchievementIcon_A023', 'UI_AchievementIcon_A025',
    'UI_AchievementIcon_A026', 'UI_AchievementIcon_A027', 'UI_AchievementIcon_B002',
    'UI_AchievementIcon_B005', 'UI_AchievementIcon_O001',
  ];

  /** 分类 id → 图标名（未命中回退通用徽章） */
  static categoryIcon(catId: number): string {
    if (catId < 0) {
      return '';
    }
    return AchievementService.CATEGORY_ICONS[catId % AchievementService.CATEGORY_ICONS.length];
  }

  static getArchives(): Promise<AchievementArchive[]> {
    return AchievementRepo.getAllArchives();
  }

  static async createArchive(name: string): Promise<void> {
    await AchievementRepo.createArchive(name);
    AchievementService.publishDataChange();
  }

  static async selectArchive(id: number, expected?: AchievementArchive): Promise<void> {
    await AchievementRepo.selectArchive(id, expected);
    AchievementService.publishDataChange();
  }

  static async deleteArchive(id: number, expected?: AchievementArchive): Promise<void> {
    await AchievementRepo.deleteArchive(id, expected);
    AchievementService.publishDataChange();
  }

  static getRecords(archiveId: number, expected?: AchievementArchive): Promise<Map<number, AchievementRecord>> {
    return AchievementRepo.getRecords(archiveId, expected);
  }

  /** The database can change before the UI receives its next archive notification. No query is required. */
  static isArchiveVersionCurrent(version: number | undefined): boolean {
    return version !== undefined && version >= 0 && version === AchievementRepo.versionOf();
  }

  private static publishDataChange(): number {
    const revision: number = AppStorage.get<number>('achievementDataVersion') ?? 0;
    AppStorage.setOrCreate<number>('achievementDataVersion', revision + 1);
    return revision + 1;
  }

  /** 元数据分类列表（官方包优先 → 远端 paimon 遗留 → rawfile paimon 兜底；进程内缓存一次） */
  static async getCategories(): Promise<AchievementCategory[]> {
    while (AchievementService.loading !== undefined) {
      const pending: Promise<AchievementCategory[]> = AchievementService.loading;
      await pending;
    }
    const locale: string = LocalizedGameDataService.current();
    const version: string = `${GameDataService.getInstance().remoteVersion()}:${locale}`;
    if (AchievementService.categories !== undefined && AchievementService.categories.length > 0 &&
      AchievementService.metadataVersion === version) {
      return AchievementService.categories;
    }
    const loading: Promise<AchievementCategory[]> = AchievementService.loadCategories(locale);
    AchievementService.loading = loading;
    try {
      await loading;
      AchievementService.metadataVersion = version;
    } finally {
      AchievementService.loading = undefined;
    }
    return locale === LocalizedGameDataService.current()
      ? AchievementService.categories ?? [] : AchievementService.getCategories();
  }

  private static async loadCategories(locale: string): Promise<AchievementCategory[]> {
    AchievementService.categories = undefined;
    AchievementService.idIndex = new Map<number, AchievementEntry>();
    // 1) Read the two independent tables directly. A full catalog already carries its daily-quest flags.
    try {
      const tables: Object[] = await Promise.all([
        LocalizedGameDataService.readJson('Achievement.json', locale),
        LocalizedGameDataService.readJson('AchievementGoal.json', locale)
      ]);
      if (!Array.isArray(tables[0]) || !Array.isArray(tables[1])) { throw new Error('Invalid achievement metadata'); }
      const needsMarkers: boolean = AchievementService.parseOfficialMetadata(tables[0] as Record<string, Object>[],
        tables[1] as Record<string, Object>[]);
      if (AchievementService.idIndex.size > 0) {
        if (needsMarkers) {
          try {
            const community: string = await GameDataService.getInstance().readText(GameDataDomain.Achievement);
            AchievementService.applyCommissionMetadata(community);
          } catch (e) {
            Logger.warn(TAG, 'achievement commission markers unavailable');
          }
        }
        return AchievementService.categories ?? [];
      }
      AchievementService.categories = undefined;
    } catch (e) {
      Logger.warn(TAG, `official achievement meta fail: ${JSON.stringify(e)}`);
    }
    // 2) 远端更新版（GitHub 数据源，paimon 遗留格式；官方包缺失时兜底）
    try {
      const remoteText: string = await GameDataService.getInstance().readText(GameDataDomain.Achievement);
      if (remoteText.length > 0) {
        AchievementService.parseMetadata(remoteText);
        return AchievementService.categories ?? [];
      }
    } catch (e) {
      Logger.warn(TAG, `remote achievement meta fail: ${JSON.stringify(e)}`);
    }
    // 3) rawfile 内置 paimon 版（最后兜底）
    try {
      const rm = AppContextProvider.getResourceManager();
      const raw: Uint8Array = await rm.getRawFileContent('achievement_zh.json');
      const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
      AchievementService.parseMetadata(text);
    } catch (e) {
      Logger.warn(TAG, `load metadata fail: ${JSON.stringify(e)}`);
      AchievementService.categories = [];
    }
    return AchievementService.categories ?? [];
  }

  /**
   * 解析官方元数据（对齐 Snap.Metadata Achievement.json + AchievementGoal.json）：
   * 分类=Goal（含官方图标名），条目按 Goal 归类、PreviousId 链聚合多阶段组（如"动物园大亨"三阶段）。
   */
  private static parseOfficialMetadata(achs: Record<string, Object>[], goals: Record<string, Object>[]): boolean {
    let needsMarkers: boolean = false;
    // 分类（按 Order 排序）
    const catById: Map<number, AchievementCategory> = new Map<number, AchievementCategory>();
    const sortedGoals: Record<string, Object>[] = goals.slice().sort((a: Record<string, Object>, b: Record<string, Object>) => {
      return Number(a['Order'] ?? 0) - Number(b['Order'] ?? 0);
    });
    for (const g of sortedGoals) {
      const cat: AchievementCategory = new AchievementCategory();
      cat.id = Number(g['Id'] ?? 0);
      cat.name = (g['Name'] as string) ?? '';
      cat.canonicalName = String(g['canonicalName'] ?? cat.name);
      cat.icon = (g['Icon'] as string) ?? '';
      catById.set(cat.id, cat);
    }
    // 条目：Goal 归类 + PreviousId 链聚合（0=组首）
    const entryById: Map<number, AchievementEntry> = new Map<number, AchievementEntry>();
    for (const a of achs) {
      const entry: AchievementEntry = new AchievementEntry();
      entry.id = Number(a['Id'] ?? 0);
      entry.name = (a['Title'] as string) ?? '';
      entry.canonicalName = String(a['canonicalName'] ?? entry.name);
      entry.desc = WikiMetaService.cleanText((a['Description'] as string) ?? '');
      const reward: Record<string, Object> | undefined = a['FinishReward'] as Record<string, Object> | undefined;
      entry.reward = reward !== undefined && reward !== null
        ? (Number(reward['Id']) === 201 ? Number(reward['Count'] ?? 0) : 0) : Number(a['Reward'] ?? 0);
      entry.ver = (a['Version'] as string) ?? '';
      entry.previousId = Number(a['PreviousId'] ?? 0);
      entry.goalId = Number(a['Goal'] ?? 0);
      entry.order = Number(a['Order'] ?? 0);
      entry.dailyQuestKnown = typeof a['IsDailyQuest'] === 'boolean';
      entry.isDailyQuest = a['IsDailyQuest'] === true;
      if (!entry.dailyQuestKnown) { needsMarkers = true; }
      const goal: Object = a['Progress'];
      if (typeof goal === 'number' && Number.isSafeInteger(goal) && goal > 1 && goal <= 4294967295) {
        entry.targetProgress = goal;
      }
      entryById.set(entry.id, entry);
    }
    for (const entry of entryById.values()) {
      const cat: AchievementCategory | undefined = catById.get(entry.goalId);
      if (cat === undefined) {
        continue;
      }
      const prev: AchievementEntry | undefined = entry.previousId > 0
        ? entryById.get(entry.previousId)
        : undefined;
      if (prev !== undefined) {
        entry.groupKey = prev.groupKey;
        entry.stageIndex = prev.stageIndex + 1;
        entry.groupOrder = prev.groupOrder;
      } else {
        entry.groupKey = `${entry.goalId}_${entry.id}`;
        entry.stageIndex = 0;
        entry.groupOrder = entry.order;
      }
      cat.entries.push(entry);
    }
    const list: AchievementCategory[] = [];
    const index: Map<number, AchievementEntry> = new Map<number, AchievementEntry>();
    catById.forEach((cat: AchievementCategory) => {
      // 组间按组首 Order，组内按阶段序
      cat.entries.sort((a: AchievementEntry, b: AchievementEntry) => {
        if (a.groupOrder !== b.groupOrder) {
          return a.groupOrder - b.groupOrder;
        }
        if (a.groupKey !== b.groupKey) {
          return a.order - b.order;
        }
        return a.stageIndex - b.stageIndex;
      });
      list.push(cat);
      for (const e of cat.entries) {
        if (e.id > 0) {
          index.set(e.id, e);
        }
      }
    });
    AchievementService.categories = list;
    AchievementService.idIndex = index;
    Logger.info(TAG, `official metadata loaded: ${list.length} categories, ${index.size} entries`);
    return needsMarkers;
  }

  /** 解析元数据 JSON：{ "<分类id>": { name, achievements: [ 单对象 | 对象数组(多阶段) ] } } */
  private static parseMetadata(text: string): void {
    const root: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
    const list: AchievementCategory[] = [];
    const index: Map<number, AchievementEntry> = new Map();
    const keys: string[] = Object.keys(root).sort((a: string, b: string) => Number(a) - Number(b));
    for (const key of keys) {
      const catObj: Record<string, Object> = root[key] as Record<string, Object>;
      const cat: AchievementCategory = new AchievementCategory();
      cat.id = Number(key);
      cat.name = (catObj['name'] as string) ?? '';
      cat.canonicalName = cat.name;
      cat.icon = AchievementService.categoryIcon(cat.id);
      const rawEntries: Object[] = (catObj['achievements'] as Object[]) ?? [];
      let groupSeq: number = 0;
      for (const raw of rawEntries) {
        // 元素可为单对象（含 id 键）或数组（多阶段组，元素才含 id）
        const probe: Record<string, Object> = raw as Record<string, Object>;
        const stages: Record<string, Object>[] = probe['id'] !== undefined
          ? [probe]
          : raw as Record<string, Object>[];
        const groupKey: string = `${cat.id}_${groupSeq}`;
        groupSeq += 1;
        let stageIdx: number = 0;
        for (const st of stages) {
          const entry: AchievementEntry = new AchievementEntry();
          entry.id = Number(st['id'] ?? 0);
          entry.name = (st['name'] as string) ?? '';
          entry.canonicalName = entry.name;
          entry.desc = (st['desc'] as string) ?? '';
          entry.reward = Number(st['reward'] ?? 0);
          entry.ver = (st['ver'] as string) ?? '';
          entry.isDailyQuest = typeof st['commissions'] === 'string'
            && (st['commissions'] as string).trim().length > 0;
          entry.dailyQuestKnown = entry.isDailyQuest;
          entry.groupKey = groupKey;
          entry.stageIndex = stageIdx;
          stageIdx += 1;
          cat.entries.push(entry);
          if (entry.id > 0) {
            index.set(entry.id, entry);
          }
        }
      }
      list.push(cat);
    }
    AchievementService.categories = list;
    AchievementService.idIndex = index;
    Logger.info(TAG, `metadata loaded: ${list.length} categories, ${index.size} entries`);
  }

  private static applyCommissionMetadata(text: string): void {
    const root: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
    for (const key of Object.keys(root)) {
      const category: Record<string, Object> = root[key] as Record<string, Object>;
      if (!Array.isArray(category['achievements'])) {
        continue;
      }
      for (const raw of category['achievements'] as Object[]) {
        const stages: Object[] = Array.isArray(raw) ? raw as Object[] : [raw];
        for (const stage of stages) {
          const item: Record<string, Object> = stage as Record<string, Object>;
          const entry: AchievementEntry | undefined = AchievementService.idIndex.get(Number(item['id']));
          if (entry === undefined || entry.dailyQuestKnown) {
            continue;
          }
          if (typeof item['commissions'] === 'string' && (item['commissions'] as string).trim().length > 0) {
            entry.isDailyQuest = true;
            entry.dailyQuestKnown = true;
          }
        }
      }
    }
  }

  /** 与 Windows SearchInMiyoushe/HoYoLAB 相同的官方社区搜索地址。 */
  static guideUrl(title: string, hoyolab: boolean): string {
    const keyword: string = encodeURIComponent(`${title.trim()} 成就`);
    return hoyolab ? `https://www.hoyolab.com/search?keyword=${keyword}`
      : `https://www.miyoushe.com/ys/search?keyword=${keyword}`;
  }

  /** 完成度统计（总览） */
  static async getOverallStats(archiveId: number, snapshot?: Map<number, AchievementRecord>,
    categories?: AchievementCategory[]): Promise<AchievementStats> {
    const cats: AchievementCategory[] = categories ?? await AchievementService.getCategories();
    const records: Map<number, AchievementRecord> = snapshot ?? await AchievementRepo.getRecords(archiveId);
    const stats: AchievementStats = new AchievementStats();
    for (const cat of cats) {
      for (const e of cat.entries) {
        stats.total += 1;
        stats.primogemsTotal += e.reward;
        if (AchievementRecord.isDone(records.get(e.id))) {
          stats.done += 1;
          stats.primogemsEarned += e.reward;
        }
      }
    }
    return stats;
  }

  /** One archive lookup and one completion scan for the entire carousel. */
  static async getArchiveSummaries(isCurrent: () => boolean = (): boolean => true): Promise<AchievementArchiveSummary[]> {
    const archives: AchievementArchive[] = await AchievementService.getArchives();
    if (archives.length === 0 || !isCurrent()) { return []; }
    const categories: AchievementCategory[] = await AchievementService.getCategories();
    if (!isCurrent()) { return []; }
    const entries: Map<number, AchievementEntry> = new Map<number, AchievementEntry>();
    let totalReward: number = 0;
    for (const category of categories) {
      for (const entry of category.entries) { entries.set(entry.id, entry); totalReward += entry.reward; }
    }
    const summaries: Map<number, AchievementArchiveSummary> = new Map<number, AchievementArchiveSummary>();
    for (const archive of archives) {
      const summary: AchievementArchiveSummary = new AchievementArchiveSummary();
      summary.archive = archive;
      summary.stats.total = entries.size;
      summary.stats.primogemsTotal = totalReward;
      summaries.set(archive.id, summary);
    }
    await AchievementRepo.visitCompletions(isCurrent, (id: number, completed: Map<number, number>): void => {
      const summary: AchievementArchiveSummary | undefined = summaries.get(id);
      if (summary !== undefined) { AchievementService.summarize(summary, completed, entries); }
    });
    return isCurrent() ? Array.from(summaries.values()) : [];
  }

  private static summarize(summary: AchievementArchiveSummary, completed: Map<number, number>,
    entries: Map<number, AchievementEntry>): void {
    let first: AchievementEntry | undefined = undefined;
    let second: AchievementEntry | undefined = undefined;
    let firstTime: number = 0;
    let secondTime: number = 0;
    for (const id of completed.keys()) {
      const entry: AchievementEntry | undefined = entries.get(id);
      if (entry === undefined) { continue; }
      summary.stats.done++;
      summary.stats.primogemsEarned += entry.reward;
      const time: number = AchievementRecentCompletion.displayTime(completed.get(id) ?? 0);
      if (first === undefined || time > firstTime || (time === firstTime && id < first.id)) {
        second = first;
        secondTime = firstTime;
        first = entry;
        firstTime = time;
      } else if (second === undefined || time > secondTime || (time === secondTime && id < second.id)) {
        second = entry;
        secondTime = time;
      }
    }
    if (first !== undefined) { summary.recent.push(new AchievementRecentCompletion(first, firstTime)); }
    if (second !== undefined) { summary.recent.push(new AchievementRecentCompletion(second, secondTime)); }
  }

  /** 分类维度统计 */
  static async getCategoryStats(archiveId: number, snapshot?: Map<number, AchievementRecord>): Promise<CategoryStats[]> {
    const cats: AchievementCategory[] = await AchievementService.getCategories();
    const records: Map<number, AchievementRecord> = snapshot ?? await AchievementRepo.getRecords(archiveId);
    const list: CategoryStats[] = [];
    for (const cat of cats) {
      const cs: CategoryStats = new CategoryStats();
      cs.category = cat;
      for (const e of cat.entries) {
        cs.stats.total += 1;
        cs.stats.primogemsTotal += e.reward;
        if (AchievementRecord.isDone(records.get(e.id))) {
          cs.stats.done += 1;
          cs.stats.primogemsEarned += e.reward;
        }
      }
      list.push(cs);
    }
    return list;
  }

  /** 手动切换完成状态 */
  static async toggle(archiveId: number, achId: number): Promise<boolean> {
    const version: number = AppStorage.get<number>('achievementDataVersion') ?? 0;
    const records: Map<number, AchievementRecord> = await AchievementRepo.getRecords(archiveId);
    const previous: AchievementRecord | undefined = records.get(achId);
    const done: boolean = !AchievementRecord.isDone(previous);
    await AchievementService.setCompleted(archiveId, achId, done, undefined,
      new AchievementCompletion(version, previous, AchievementRepo.versionOf(records)));
    return done;
  }

  static async setCompleted(archiveId: number, achId: number, done: boolean, expected?: AchievementArchive,
    reviewed?: AchievementCompletion): Promise<AchievementCompletion> {
    const version: number = AppStorage.get<number>('achievementDataVersion') ?? 0;
    if (reviewed !== undefined && reviewed.version !== version) { throw new Error('成就档案已变更，请刷新后重试'); }
    const restoreVersion: number = AchievementRepo.versionOf();
    const saved: AchievementRecord | undefined = await AchievementRepo.setRecord(archiveId, achId, done,
      Math.floor(Date.now() / 1000), expected, reviewed);
    return new AchievementCompletion(saved === undefined ? version : AchievementService.publishDataChange(), saved,
      restoreVersion);
  }

  /** UIAF v1.1 导出（JSON 字符串） */
  static async exportUiaf(archiveId: number, expected?: AchievementArchive): Promise<string> {
    const records: Map<number, AchievementRecord> = await AchievementRepo.getRecords(archiveId, expected);
    Logger.info(TAG, `export uiaf: ${records.size} entries`);
    return UiafCodec.export(Array.from(records.values()), AppConstants.APP_VERSION, Math.floor(Date.now() / 1000));
  }

  /** UIAF v1.1 导入；默认惰性合并，不覆盖已有数据。验证失败不写数据库。 */
  static async importUiaf(archiveId: number, text: string,
    strategy: UiafImportStrategy = UiafImportStrategy.Lazy, expected?: AchievementArchive): Promise<UiafImportResult> {
    const result: UiafImportResult = new UiafImportResult();
    let incoming: AchievementRecord[];
    try {
      incoming = UiafCodec.parse(text, archiveId);
    } catch (e) {
      result.message = (e as Error).message;
      return result;
    }
    if (archiveId <= 0) {
      result.message = '请先选择成就档案';
      return result;
    }
    return AchievementService.commitUiaf(archiveId, incoming, strategy, expected);
  }

  static async knownAchievementIds(): Promise<Set<number>> {
    const known: Set<number> = new Set<number>();
    const categories: AchievementCategory[] = await AchievementService.getCategories();
    for (const category of categories) {
      for (const entry of category.entries) { known.add(entry.id); }
    }
    return known;
  }

  static async commitUiaf(archiveId: number, incoming: AchievementRecord[], strategy: UiafImportStrategy,
    expected?: AchievementArchive, reviewed?: Map<number, AchievementRecord>, known?: Set<number>,
    current?: () => boolean, report?: (progress: UiafWriteProgress) => void): Promise<UiafImportResult> {
    const restoreVersion: number = AchievementRepo.versionOf(reviewed);
    const ids: Set<number> = known ?? await AchievementService.knownAchievementIds();
    const existing: Map<number, AchievementRecord> =
      await AchievementRepo.importRecords(archiveId, incoming, strategy, expected, reviewed, restoreVersion, current, report);
    const result: UiafImportResult = new UiafImportResult();
    result.describe(existing, incoming, strategy, ids);
    if (result.added > 0 || result.updated > 0 || result.removed > 0) { AchievementService.publishDataChange(); }
    result.ok = true;
    result.message = `当前存档已完成 ${result.visibleDone} 项成就。导入记录：新增 ${result.added}，更新 ${result.updated}，移除 ${result.removed}`;
    Logger.info(TAG, `import uiaf: file=${result.fileCount} total=${result.mergedTotal} done=${result.mergedDone} add=${result.added} upd=${result.updated} del=${result.removed}`);
    return result;
  }
}
