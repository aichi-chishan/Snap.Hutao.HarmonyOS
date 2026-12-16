/**
 * AchievementPage.ets（@Entry）
 * 成就系统：多档案管理 + 完成度统计 + 分类/状态/搜索筛选 + 手动勾选 + UIAF v1.1 导入导出。
 * 元数据优先使用 Snap.Metadata，缺失时使用社区数据集。
 */
import { AchievementImportLink } from '../common/AchievementImportLink';
import { Motion } from '../common/Motion';
import { ExchangeDestination } from '../service/ExchangeDestination';
import { ShowDialogSuccessResponse } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { JsonDocument } from '../data/local/JsonDocument';
import { common } from '@kit.AbilityKit';
import { AchievementService, UiafImportResult } from '../service/AchievementService';
import { AchievementLayoutService } from '../service/AchievementLayoutService';
import { DesktopNavigation, EmbeddedBack, SearchFocus } from '../common/DesktopNavigation';
import { AchievementFilters, AchievementListViewModel, AchievementResults, AchievementRow } from '../viewmodel/AchievementListViewModel';
import { AchievementImportViewModel } from '../viewmodel/AchievementImportViewModel';
import {
  AchievementArchive,
  AchievementCompletion,
  AchievementRecord,
  AchievementRestoreConflict,
  AchievementStats,
  CategoryStats,
  UiafImportStrategy,
  UiafChanges,
  UiafReview,
  UiafWriteProgress,
} from '../model/AchievementData';
import { UiafImportPanel } from '../components/UiafImportPanel';
import { PageToolbar } from '../components/PageToolbar';
import { AppBackButton } from '../components/AppBackButton';
import { MetaIcon } from '../components/MetaIcon';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { PageBackdrop } from '../components/PageBackdrop';
import { AppButtonModifier, CardSurfaceModifier, OverlaySurfaceModifier, SelectMaterialModifier, UiSurface,
  FieldSurfaceModifier } from '../common/UiSurface';

const UIAF_MAX_BYTES: number = 32 * 1024 * 1024;

@Component
export struct AchievementPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('achievementDataVersion') @Watch('onArchivesChanged') dataVersion: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让 */
  @Prop embedMode: boolean = false;
  @Prop @Watch('onPasteRequest') pasteRequest: number = 0;
  @Prop @Watch('onFindRequested') findRequest: number = 0;
  embeddedBack: EmbeddedBack | undefined = undefined;
  private releaseEmbeddedBack: (() => void) | undefined = undefined;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('bottomAvoidVp') private bottomAvoidVp: number = 0;
  @StorageProp('keyboardTopVp') @Watch('onKeyboardChanged') private keyboardTopVp: number = 0;
  @StorageProp('reduceMotion') private reduceMotion: boolean = false;
  @State loading: boolean = true;
  @State private readFailed: boolean = false;
  private appliedHeader: AchievementArchive | undefined = undefined;
  @State isWide: boolean = false;
  @State contentWidth: number = 0;
  @State private contentTop: number = 0;
  @State private contentHeight: number = 0;
  @State private toolsFolded: boolean = false;
  private readonly toolsScroller: Scroller = new Scroller();
  private readonly toolOffsets: Map<string, number> = new Map<string, number>();
  private toolsReady: boolean = false;
  private focusedTool: string = '';
  private requestedTool: string = '';
  @State gridMode: boolean = false;
  @State private gridOrigin: number = -1;
  private returningCategory: number = -1;
  @State categoryColumns: number = 1;
  @State archives: AchievementArchive[] = [];
  @State private archiveOptions: SelectOption[] = [];
  private readonly archiveIndices: Map<number, number> = new Map<number, number>();
  @State currentArchiveId: number = -1;
  @State stats: AchievementStats = new AchievementStats();
  @State categoryRows: CategoryStats[] = [];
  /** 长列表数据源（LazyForEach：1000+ 成就全量渲染卡顿，懒加载只画可视区） */
  private entrySource: SimpleDataSource<AchievementRow> = new SimpleDataSource([]);
  /** 筛选：0=全部 1=已完成 2=未完成 */
  @State statusFilter: number = 0;
  /** 未完成优先排序，完成条目按完成时间倒序。 */
  @State uncompletedFirst: boolean = true;
  /** 分类筛选：-1=全部 */
  @State categoryFilter: number = -1;
  @State keyword: string = '';
  @State visibleCount: number = 0;
  @State showCreate: boolean = false;
  @State newName: string = '';
  @State busy: boolean = false;
  @State importing: boolean = false;
  @State private writeProgress: UiafWriteProgress | undefined = undefined;
  @State private stoppingWrite: boolean = false;
  private writeTicket: number = 0;
  @State showUiafReview: boolean = false;
  private review: UiafReview = new UiafReview();
  private reviewChoice: UiafImportStrategy | undefined = undefined;
  private resolveReview: ((strategy?: UiafImportStrategy) => void) | undefined = undefined;
  @State showFilters: boolean = false;
  @State private pasteArchiveId: number = -1;
  private pasteRevision: number = 0;
  @State dailyQuestOnly: boolean = false;
  @State dailyQuestCount: number = 0;
  private listVm: AchievementListViewModel | undefined = undefined;
  private loadedArchive: number = -1;
  private listRevision: number = 0;
  private appliedVersion: number = -1;
  private appliedRestoreVersion: number | undefined = undefined;
  private displayedFilters: AchievementFilters = new AchievementFilters();
  private displayedResults: AchievementResults = new AchievementResults();
  private readonly entriesScroller: Scroller = new Scroller();
  private readonly groupsScroller: Scroller = new Scroller();
  private readonly panelScroller: Scroller = new Scroller();
  private readonly chipsScroller: Scroller = new Scroller();
  private visibleCategories: Scroller | undefined = undefined;
  private entriesVisible: boolean = false;
  private readonly findFocus: SearchFocus = new SearchFocus();
  private composing: boolean = false;
  private searchTimer: number = -1;
  private attached: boolean = false;
  private dataSequence: number = 0;
  private archiveSequence: number = 0;
  private pendingReload: boolean = false;
  private pageEpoch: number = 0;
  private readonly importVm: AchievementImportViewModel = new AchievementImportViewModel();

  aboutToAppear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = this.embeddedBack?.attach(2, (): boolean => this.onBackPress());
    this.attached = true;
    this.toolsFolded = false;
    this.gridOrigin = -1;
    this.returningCategory = -1;
    this.gridMode = AchievementLayoutService.useGrid();
    this.busy = false;
    this.importing = false;
    this.writeProgress = undefined;
    this.stoppingWrite = false;
    this.pageEpoch++;
    this.startReload(!this.embedMode && this.pasteRequest > 0);
  }

  private onArchivesChanged(): void {
    if (!this.attached) { return; }
    if (!this.readFailed && this.appliedVersion === this.dataVersion && this.loadedArchive === this.currentArchiveId) { return; }
    this.pasteArchiveId = -1;
    if (this.busy) {
      // Our own successful writes also publish a change. Their normal refresh consumes it.
      this.pendingReload = true;
      if (this.resolveReview !== undefined) {
        this.reviewChoice = undefined;
        this.finishUiafReview();
        this.toast($r('app.string.ach_archive_changed'));
      }
      return;
    }
    this.startReload();
  }

  private onPasteRequest(): void {
    if (this.embedMode || this.pasteRequest <= 0 || this.showCreate || this.showUiafReview ||
      this.currentArchiveId < 0 || this.loadedArchive !== this.currentArchiveId ||
      this.appliedVersion !== this.dataVersion) { return; }
    const current: () => boolean = this.archiveControlOwner();
    if (current()) { this.offerClipboardImport(); }
  }

  private startReload(offerPaste: boolean = false): void {
    const epoch: number = this.pageEpoch;
    const sequence: number = this.archiveSequence + 1;
    const version: number = this.dataVersion;
    this.reload().then((): void => {
      if (offerPaste && !this.readFailed && this.attached && epoch === this.pageEpoch &&
        sequence === this.archiveSequence && version === this.dataVersion) { this.onPasteRequest(); }
    });
  }

  aboutToDisappear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = undefined;
    this.attached = false;
    this.detachTools();
    this.focusedTool = '';
    this.requestedTool = '';
    this.visibleCategories = undefined;
    this.entriesVisible = false;
    this.pasteArchiveId = -1;
    this.findFocus.cancel();
    this.composing = false;
    this.writeTicket++;
    this.importVm.cancel();
    this.finishUiafReview();
    this.pageEpoch++;
    this.archiveSequence++;
    this.dataSequence++;
    this.cancelSearchTimer();
  }

  private onLocaleChanged(): void {
    if (!this.attached || this.loading || this.readFailed || this.currentArchiveId < 0) { return; }
    this.refreshData();
  }

  private discardRows(): void {
    this.listVm = undefined;
    this.loadedArchive = -1;
    this.appliedHeader = undefined;
    this.appliedVersion = -1;
    this.appliedRestoreVersion = undefined;
    if (this.gridOrigin >= 0) {
      this.setLayout(true, false);
      this.returningCategory = -1;
    }
    this.categoryRows = [];
    this.stats = new AchievementStats();
    this.visibleCount = 0;
    this.dailyQuestCount = 0;
    this.displayedResults = new AchievementResults();
    this.entrySource.notifyDataReload([]);
  }

  private sameArchive(header?: AchievementArchive): boolean {
    const applied: AchievementArchive | undefined = this.appliedHeader;
    return this.listVm !== undefined && applied !== undefined && header !== undefined &&
      this.loadedArchive === header.id && applied.id === header.id && applied.name === header.name &&
      applied.createdAt === header.createdAt && applied.isSelected === header.isSelected &&
      applied.restoreVersion === header.restoreVersion && this.appliedRestoreVersion === header.restoreVersion &&
      header.restoreVersion !== undefined && AchievementService.isArchiveVersionCurrent(header.restoreVersion);
  }

  private readFailure(headersKnown: boolean): void {
    this.readFailed = true;
    this.toolsFolded = false;
    this.showCreate = false;
    this.pasteArchiveId = -1;
    this.cancelSearchTimer();
    // If even the header query failed, an intervening selection change cannot be ruled out.
    if ((headersKnown || this.appliedVersion === this.dataVersion) &&
      this.sameArchive(this.archiveHeader(this.currentArchiveId))) {
      this.revealTool('top');
      this.listRevision++;
      this.entrySource.notifyDataReload(this.displayedResults.rows);
      return;
    }
    this.discardRows();
    this.currentArchiveId = -1;
    this.archiveIndices.clear();
    this.archives = [];
    this.archiveOptions = [];
  }

  private retryRead(): () => void {
    const epoch: number = this.pageEpoch;
    const sequence: number = this.archiveSequence;
    return (): void => {
      if (this.attached && this.pageEpoch === epoch && this.archiveSequence === sequence &&
        this.readFailed && !this.busy && !this.loading) { this.startReload(); }
    };
  }

  async reload(): Promise<void> {
    this.pendingReload = false;
    this.dataSequence++;
    this.pasteArchiveId = -1;
    const sequence: number = ++this.archiveSequence;
    const epoch: number = this.pageEpoch;
    const current = (): boolean => this.attached && epoch === this.pageEpoch && sequence === this.archiveSequence;
    this.loading = true;
    try {
      const archives: AchievementArchive[] = await AchievementService.getArchives();
      if (!current()) { return; }
      this.archiveIndices.clear();
      for (let index: number = 0; index < archives.length; index++) { this.archiveIndices.set(archives[index].id, index); }
      this.archives = archives;
      this.archiveOptions = archives.map((archive: AchievementArchive): SelectOption => ({ value: archive.name }));
      const target: AchievementArchive | undefined = archives.find((archive: AchievementArchive): boolean => archive.isSelected) ?? archives[0];
      this.currentArchiveId = target?.id ?? -1;
      await this.refreshData();
    } catch (_) {
      if (current()) { this.readFailure(false); }
    } finally {
      if (current()) { this.loading = false; }
    }
  }

  /** Only the newest complete owner, records and metadata can publish a writable snapshot. */
  async refreshData(): Promise<void> {
    const sequence: number = ++this.dataSequence;
    const archiveId: number = this.currentArchiveId;
    const version: number = this.dataVersion;
    const current = (): boolean => this.attached && sequence === this.dataSequence && archiveId === this.currentArchiveId;
    if (!this.sameArchive(this.archiveHeader(archiveId))) { this.discardRows(); }
    if (archiveId < 0) {
      this.clearFilters();
      this.readFailed = false;
      return;
    }
    try {
      const archive: AchievementArchive = this.archiveSnapshot(archiveId);
      if (archive.restoreVersion !== undefined && !AchievementService.isArchiveVersionCurrent(archive.restoreVersion)) {
        this.readFailure(false);
        return;
      }
      const records: Map<number, AchievementRecord> = await AchievementService.getRecords(archiveId, archive);
      if (!current()) { return; }
      const groups: CategoryStats[] = await AchievementService.getCategoryStats(archiveId, records);
      if (!current()) { return; }
      if (this.pendingReload || version !== this.dataVersion ||
        (archive.restoreVersion !== undefined && !AchievementService.isArchiveVersionCurrent(archive.restoreVersion))) {
        this.readFailure(false);
        return;
      }
      const snapshot: AchievementListViewModel = new AchievementListViewModel(archiveId, groups, records);
      // A real empty archive still has the achievement catalog. An unavailable catalog cannot justify zero totals.
      if (snapshot.stats.total === 0) { this.readFailure(true); return; }
      this.listVm = snapshot;
      this.loadedArchive = archiveId;
      this.appliedHeader = archive;
      this.appliedVersion = version;
      this.appliedRestoreVersion = archive.restoreVersion;
      this.listRevision++;
      this.stats = snapshot.stats;
      this.dailyQuestCount = snapshot.dailyCount;
      if (snapshot.dailyCount === 0) { this.dailyQuestOnly = false; }
      if (this.categoryFilter >= 0 && !snapshot.hasCategory(this.categoryFilter)) { this.categoryFilter = -1; }
      this.readFailed = false;
      this.rebuildEntries();
    } catch (_) {
      if (current()) { this.readFailure(true); }
    }
  }

  private rebuildEntries(resetPosition: boolean = false): void {
    if (!this.listVm || this.loadedArchive !== this.currentArchiveId) { return; }
    const filters: AchievementFilters = new AchievementFilters();
    filters.query = this.keyword;
    filters.status = this.statusFilter;
    // A grid can remember the highlighted category for positioning, but counts all matching rows.
    filters.category = this.gridMode ? -1 : this.categoryFilter;
    filters.daily = this.dailyQuestOnly;
    filters.unfinishedFirst = this.uncompletedFirst;
    const result: AchievementResults = this.listVm.filter(filters);
    this.displayedFilters = filters;
    this.displayedResults = result;
    this.publishCategories(result.categories);
    this.visibleCount = result.rows.length;
    this.entrySource.notifyDataReload(result.rows);
    if (resetPosition && this.attached && !this.loading) {
      if (this.gridMode && this.visibleCategories === this.groupsScroller && result.categories.length > 0) {
        if (this.categoryFilter >= 0) { this.centerCategory(); }
        else { this.groupsScroller.scrollToIndex(0); }
      } else if (!this.gridMode && this.entriesVisible && result.rows.length > 0) {
        this.entriesScroller.scrollToIndex(0);
      }
    }
  }

  /** Same completed count can represent different rewards after a UIAF replacement. */
  private static categoryKey(group: CategoryStats): string {
    const stats: AchievementStats = group.stats;
    return `${group.category.id}_${group.category.name}_${group.category.icon}_${stats.done}_${stats.total}_` +
      `${stats.primogemsEarned}_${stats.primogemsTotal}`;
  }

  private static progressColor(stats: AchievementStats): Resource {
    return stats.total > 0 && stats.done >= stats.total ? $r('app.color.success') : $r('app.color.app_primary');
  }

  private activeCategories(): Scroller {
    return this.gridMode ? this.groupsScroller : (this.isWide ? this.panelScroller : this.chipsScroller);
  }

  private publishCategories(next: CategoryStats[]): void {
    const id: number = this.categoryFilter;
    const previous: number = this.gridMode || id < 0 ? -1 :
      this.categoryRows.findIndex((group: CategoryStats): boolean => group.category.id === id);
    this.categoryRows = next;
    if (previous >= 0 && next[previous]?.category.id !== id) { this.centerCategory(); }
  }

  private categoryVisibility(scroller: Scroller, visible: boolean): void {
    if (!visible) {
      if (this.visibleCategories === scroller) { this.visibleCategories = undefined; }
      return;
    }
    if (!this.attached || scroller !== this.activeCategories()) { return; }
    this.visibleCategories = scroller;
    this.centerCategory();
  }

  /** Wait for the destination list's first visible layout. Lists include the leading All item, the grid does not. */
  private centerCategory(): void {
    const scroller: Scroller | undefined = this.visibleCategories;
    const id: number = this.gridMode && this.returningCategory >= 0 ? this.returningCategory : this.categoryFilter;
    if (!this.attached || this.loading || id < 0 || this.currentArchiveId < 0 ||
      this.currentArchiveId !== this.loadedArchive || !scroller || scroller !== this.activeCategories()) { return; }
    this.returningCategory = -1;
    const index: number = this.categoryRows.findIndex((row: CategoryStats): boolean => row.category.id === id);
    if (index < 0) { return; }
    scroller.scrollToIndex(this.gridMode ? index : index + 1, false, ScrollAlign.CENTER);
  }

  private setLayout(grid: boolean, remember: boolean): void {
    if (!this.attached) { return; }
    const returning: boolean = grid && this.gridOrigin >= 0;
    if (returning) {
      this.cancelSearchTimer();
      this.returningCategory = this.categoryFilter >= 0 ? this.categoryFilter : this.gridOrigin;
      this.categoryFilter = -1;
    }
    if (grid || remember) { this.gridOrigin = -1; }
    const changed: boolean = this.gridMode !== grid;
    if (changed) {
      this.visibleCategories = undefined;
      this.entriesVisible = false;
      this.gridMode = grid;
    }
    if (returning || (changed && remember && this.categoryFilter >= 0)) { this.rebuildEntries(); }
    if (remember) { AchievementLayoutService.save(grid); }
  }

  private static completionText(stats: AchievementStats): string {
    return `${stats.done}/${stats.total} - ${(stats.total > 0 ? stats.done / stats.total * 100 : 0).toFixed(2)}%`;
  }

  private static chipLabel(rows: CategoryStats[], id: number): string {
    const entry: CategoryStats | undefined = rows.find((item: CategoryStats): boolean => item.category.id === id);
    return entry === undefined ? '' : `${entry.category.name} ${AchievementPage.completionText(entry.stats)}`;
  }

  private chipText(id: number): ResourceStr {
    return id < 0 ? $r('app.string.ach_all_categories') : AchievementPage.chipLabel(this.categoryRows, id);
  }

  private onContentAreaChange(width: number): void {
    if (!Number.isFinite(width) || width <= 0) { return; }
    this.contentWidth = width;
    this.isWide = width >= 840;
    this.categoryColumns = Math.max(1, Math.floor((width - 20) / 212));
  }

  private updateViewport(top: number, height: number): void {
    if (!Number.isFinite(top) || !Number.isFinite(height) || height <= 0) { return; }
    this.contentTop = top;
    this.contentHeight = height;
  }

  /** Both the keyboard edge and this page's measured area use window vp. Already resized pages need no extra inset. */
  private bottomInset(): number {
    if (this.keyboardTopVp > 0 && this.contentHeight > 0) {
      return Math.min(this.contentHeight, Math.max(0, this.contentTop + this.contentHeight - this.keyboardTopVp));
    }
    return this.embedMode ? 0 : this.bottomAvoidVp;
  }

  private usableHeight(): number {
    return Math.max(0, this.contentHeight - this.bottomInset() - (this.embedMode ? 8 : this.topAvoidVp));
  }

  private compactTools(): boolean {
    return this.contentHeight > 0 && this.usableHeight() < 520;
  }

  private denseToolbar(): boolean {
    return this.contentWidth < 350 || (this.compactTools() && this.contentWidth < 420);
  }

  private toolsVisible(): boolean {
    return !this.compactTools() || !this.toolsFolded;
  }

  private scrollToolbar(): boolean {
    // A fixed toolbar, one full input row and one result row no longer fit simultaneously.
    return this.contentHeight > 0 && this.usableHeight() < 156 && this.toolsVisible() &&
      (this.currentArchiveId >= 0 || this.showCreate);
  }

  private toolsLimit(): number | undefined {
    if (this.contentHeight <= 0) { return undefined; }
    // A 44 vp toolbar button with two 4 vp insets, 8 vp gap and 8 vp bottom padding.
    const room: number = Math.max(1, this.usableHeight() - (this.scrollToolbar() ? 8 : 68));
    if (room >= 320) { return room - 144; }
    return Math.max(1, Math.min(room - 12, Math.max(44, Math.floor(room * 0.52))));
  }

  private detachTools(): void {
    this.toolsReady = false;
    this.toolOffsets.clear();
  }

  private revealTool(slot: string): void {
    if (!this.attached) { return; }
    this.toolsFolded = false;
    this.requestedTool = this.isWide && slot === 'search' ? (this.scrollToolbar() ? 'top' : '') : slot;
    this.alignTool();
  }

  private alignTool(): void {
    if (!this.attached || !this.toolsReady || !this.toolsVisible() || !this.requestedTool) { return; }
    const y: number | undefined = this.requestedTool === 'top' ? 0 : this.toolOffsets.get(this.requestedTool);
    if (y === undefined) { return; }
    this.requestedTool = '';
    this.toolsScroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, y), animation: false });
  }

  private rememberTool(slot: string, top: number): void {
    if (!this.attached || !Number.isFinite(top)) { return; }
    if (this.toolOffsets.get(slot) !== top && this.focusedTool === slot && !this.requestedTool &&
      this.keyboardTopVp > 0) { this.requestedTool = slot; }
    this.toolOffsets.set(slot, top);
    this.alignTool();
  }

  private toolsLaidOut(): void {
    if (!this.attached || !this.toolsVisible()) { return; }
    this.toolsReady = true;
    if (this.requestedTool) { this.alignTool(); }
    else if (this.keyboardTopVp > 0 && this.focusedTool && this.toolsVisible()) { this.revealTool(this.focusedTool); }
  }

  private onKeyboardChanged(): void {
    if (this.focusedTool && this.toolsVisible()) { this.revealTool(this.focusedTool); }
  }

  private focusTool(slot: string, focused: boolean): void {
    if (!this.attached) { return; }
    if (focused) {
      this.focusedTool = slot;
      this.revealTool(slot);
    } else if (this.focusedTool === slot) {
      this.focusedTool = '';
      if (slot === 'search') { this.composing = false; }
    }
  }

  private toggleTools(): void {
    if (!this.compactTools()) { return; }
    this.toolsFolded = !this.toolsFolded;
    if (this.toolsFolded) {
      this.findFocus.cancel();
      this.pasteRevision++;
      this.requestedTool = '';
      this.focusedTool = '';
      this.composing = false;
      this.detachTools();
    } else if (this.pasteArchiveId >= 0) { this.revealTool('paste'); }
    else if (this.showCreate) { this.revealTool('create'); }
    else if (this.showFilters) { this.revealTool('filters'); }
  }

  private toggleCreate(): void {
    if (!this.attached || this.readFailed || this.loading || this.busy) { return; }
    this.showCreate = !this.showCreate || !this.toolsVisible();
    if (this.showCreate) { this.revealTool('create'); }
  }

  private toggleFilters(): void {
    this.showFilters = !this.showFilters || !this.toolsVisible();
    if (this.showFilters) {
      this.toolOffsets.delete('filters');
      this.revealTool('filters');
    }
  }

  private toggleSort(): void {
    this.uncompletedFirst = !this.uncompletedFirst;
    this.rebuildEntries(true);
  }

  private openCategory(id: number): void {
    if (!this.attached || !this.gridMode || this.loading || this.busy || this.composing || this.pendingReload ||
      this.loadedArchive !== this.currentArchiveId || !this.listVm) { return; }
    // A tap may arrive during the 160 ms search delay. Do not open a category excluded by the new query.
    if (this.searchTimer >= 0) {
      this.cancelSearchTimer();
      this.rebuildEntries();
    }
    if (!this.categoryRows.some((group: CategoryStats): boolean => group.category.id === id)) { return; }
    this.gridOrigin = id;
    this.returningCategory = -1;
    this.categoryFilter = id;
    this.setLayout(false, false);
    this.rebuildEntries(true);
  }

  private archiveHeader(id: number): AchievementArchive | undefined {
    const index: number | undefined = this.archiveIndices.get(id);
    const header: AchievementArchive | undefined = index === undefined ? undefined : this.archives[index];
    return header?.id === id ? header : undefined;
  }

  private archiveSnapshot(id: number): AchievementArchive {
    const archive: AchievementArchive | undefined = this.archiveHeader(id);
    if (archive === undefined) { throw new Error(this.label($r('app.string.ach_archive_changed'))); }
    const snapshot: AchievementArchive = new AchievementArchive();
    snapshot.id = archive.id;
    snapshot.name = archive.name;
    snapshot.createdAt = archive.createdAt;
    snapshot.isSelected = archive.isSelected;
    snapshot.restoreVersion = archive.restoreVersion;
    return snapshot;
  }

  private handleRestoreConflict(error: Error, checkbox: boolean = false): boolean {
    if (!(error instanceof AchievementRestoreConflict)) { return false; }
    if (error.restoring) {
      // Recreate native checkboxes without replacing the list that remains valid on rollback.
      if (checkbox && !this.pendingReload) {
        this.listRevision++;
        this.entrySource.notifyDataReload(this.displayedResults.rows);
      }
      this.toast($r('app.string.ach_restore_wait'));
    } else {
      this.pendingReload = true;
      this.toast($r('app.string.ach_archive_changed'));
    }
    return true;
  }

  private endOperation(epoch: number): void {
    if (epoch !== this.pageEpoch && this.attached) { return; }
    this.busy = false;
    this.importing = false;
    if (this.attached && this.pendingReload) { this.startReload(); }
  }

  private async refreshCommitted(before: number): Promise<void> {
    if (this.dataVersion === before + 1) { this.pendingReload = false; }
    if (!this.pendingReload) { await this.refreshData(); }
  }

  private ownsArchive(epoch: number, archiveId: number): boolean {
    return this.attached && epoch === this.pageEpoch && archiveId === this.currentArchiveId;
  }

  /** Keep the header that opened a native menu. A restored database can reuse every archive ID. */
  private archiveControlOwner(): () => boolean {
    const epoch: number = this.pageEpoch;
    const sequence: number = this.archiveSequence;
    const version: number = this.dataVersion;
    const id: number = this.currentArchiveId;
    const headers: AchievementArchive[] = this.archives;
    const owner: AchievementArchive | undefined = this.archiveHeader(id);
    const name: string | undefined = owner?.name;
    const createdAt: number | undefined = owner?.createdAt;
    const restored: number | undefined = owner?.restoreVersion;
    return (): boolean => {
      if (!this.ownsArchive(epoch, id) || this.archiveSequence !== sequence || this.archives !== headers ||
        this.dataVersion !== version || this.loading || this.busy || this.readFailed || this.pendingReload) { return false; }
      if (id < 0) { return headers.length === 0; }
      const current: AchievementArchive | undefined = this.archiveHeader(id);
      return current !== undefined && current.name === name && current.createdAt === createdAt &&
        current.restoreVersion === restored && this.appliedRestoreVersion === restored &&
        AchievementService.isArchiveVersionCurrent(restored);
    };
  }

  private archiveAction(action: () => void): () => void {
    const current: () => boolean = this.archiveControlOwner();
    return (): void => { if (current()) { action(); } };
  }

  private archiveSelection(): (index: number, value: string) => void {
    const current: () => boolean = this.archiveControlOwner();
    const headers: AchievementArchive[] = this.archives;
    return (index: number, value: string): void => {
      if (!current() || !Number.isInteger(index) || index < 0 || index >= headers.length) { return; }
      const target: AchievementArchive = headers[index];
      if (target.name === value && this.archiveIndices.get(target.id) === index &&
        target.restoreVersion === this.appliedRestoreVersion) { this.switchArchive(target.id); }
    };
  }

  private pasteSelection(): (event: ClickEvent, result: PasteButtonOnClickResult) => void {
    const current: () => boolean = this.archiveControlOwner();
    const revision: number = this.pasteRevision;
    return (_event: ClickEvent, result: PasteButtonOnClickResult): void => {
      if (current() && revision === this.pasteRevision && this.toolsVisible()) { this.importUiafFromClipboard(result); }
    };
  }

  private static formatStamp(sec: number): string {
    const d: Date = new Date(sec * 1000);
    const p = (n: number): string => `${n}`.padStart(2, '0');
    return `${d.getFullYear()}.${p(d.getMonth() + 1)}.${p(d.getDate())} `
      + `${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
  }

  private label(resource: Resource): string {
    return this.getUIContext().getHostContext()?.resourceManager.getStringSync(resource.id) ?? '';
  }

  private failure(resource: Resource, detail: string): void {
    const action: string = this.label(resource);
    this.toast(detail ? action + ' · ' + detail : action);
  }

  toast(msg: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 2000 });
  }

  /** Both menus capture an immutable target. A delayed action must not follow a recycled list position. */
  private achievementActions(row: AchievementRow): MenuElement[] {
    const epoch: number = this.pageEpoch;
    const revision: number = this.listRevision;
    const archiveId: number = row.archiveId;
    const id: number = row.entry.id;
    const name: string = row.entry.name;
    const canonical: string = row.entry.canonicalName || name;
    const current = (): boolean => this.ownsArchive(epoch, archiveId) && this.loadedArchive === archiveId &&
      !this.busy && !this.loading && !this.readFailed && !this.pendingReload && !this.gridMode && this.listRevision === revision &&
      row.entry.id === id && this.listVm?.contains(row) === true && this.entrySource.getItems().includes(row);
    return [
      { value: $r('app.string.ui_copy_id', String(id)), action: (): void => { this.copyAchievementId(id, current); } },
      { value: $r('app.string.ach_guide_mys'), action: (): void => { this.openAchievementGuide(canonical, false, current); } },
      { value: $r('app.string.ach_guide_hoyo'), action: (): void => { this.openAchievementGuide(name, true, current); } },
    ];
  }

  private async copyAchievementId(id: number, current: () => boolean): Promise<void> {
    if (!current()) { return; }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, String(id));
      await pasteboard.getSystemPasteboard().setData(data);
      if (current()) { this.toast($r('app.string.ach_id_copied')); }
    } catch (e) {
      if (current()) { this.failure($r('app.string.ui_copy_failed'), (e as Error).message); }
    }
  }

  private async openAchievementGuide(name: string, hoyolab: boolean, current: () => boolean): Promise<void> {
    if (!current()) { return; }
    try {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.openLink(AchievementService.guideUrl(name, hoyolab));
    } catch (e) {
      if (current()) { this.failure($r('app.string.ui_open_failed'), (e as Error).message); }
    }
  }

  private async setCompletion(row: AchievementRow, completed: boolean): Promise<void> {
    const snapshot: AchievementListViewModel | undefined = this.listVm;
    if (!this.attached || this.busy || this.loading || this.readFailed || this.pendingReload || this.currentArchiveId < 0 ||
      this.loadedArchive !== this.currentArchiveId || row.archiveId !== this.currentArchiveId ||
      !snapshot || !snapshot.contains(row) || !this.displayedResults.rows.includes(row) || row.completed === completed) { return; }
    if (this.appliedVersion !== this.dataVersion) { this.startReload(); return; }
    this.busy = true;
    const archiveId: number = this.currentArchiveId;
    const epoch: number = this.pageEpoch;
    const sequence: number = this.dataSequence;
    const before: number = this.appliedVersion;
    try {
      const archive: AchievementArchive = this.archiveSnapshot(archiveId);
      const saved: AchievementCompletion = await AchievementService.setCompleted(archiveId, row.entry.id, completed,
        archive, new AchievementCompletion(before, row.record, this.appliedRestoreVersion));
      if (!this.ownsArchive(epoch, archiveId)) { return; }
      if (snapshot !== this.listVm || sequence !== this.dataSequence || saved.version !== before + 1 ||
        (this.dataVersion !== before && this.dataVersion !== saved.version) ||
        saved.record === undefined || saved.record.status !== (completed ? 3 : 0)) {
        this.pendingReload = true;
        return;
      }
      const index: number = this.displayedResults.rows.indexOf(row);
      const result: AchievementResults | undefined = snapshot.applyCompletion(row, saved.record,
        this.displayedFilters, this.displayedResults);
      if (!result) { this.pendingReload = true; return; }
      this.appliedVersion = saved.version;
      this.pendingReload = false;
      this.stats = snapshot.stats;
      this.publishCategories(result.categories);
      this.displayedResults = result;
      // Filtering or moving between completed and unfinished groups can change the list structure.
      if (index >= 0 && result.rows.length === this.visibleCount && result.rows[index].entry.id === row.entry.id) {
        this.entrySource.replaceAt(index, result.rows[index]);
      } else {
        this.visibleCount = result.rows.length;
        this.entrySource.notifyDataReload(result.rows);
      }
    } catch (e) {
      if (this.ownsArchive(epoch, archiveId)) {
        if (this.handleRestoreConflict(e as Error, true)) { return; }
        // The native checkbox may already show the proposed state. Restore from storage without replaying the tap.
        this.pendingReload = true;
        this.failure($r('app.string.ui_save_failed'), (e as Error).message);
      }
    } finally {
      this.endOperation(epoch);
    }
  }

  async switchArchive(id: number): Promise<void> {
    if (!this.attached || this.busy || this.loading || this.readFailed || this.pendingReload || id === this.currentArchiveId ||
      !this.archiveHeader(id)) {
      return;
    }
    this.busy = true;
    const epoch: number = this.pageEpoch;
    try {
      this.pasteArchiveId = -1;
      const before: number = this.dataVersion;
      await AchievementService.selectArchive(id, this.archiveSnapshot(id));
      if (!this.attached || epoch !== this.pageEpoch) { return; }
      // A successful switch reads only the new records. Keep the selection token in the cached headers current.
      for (const archive of this.archives) { archive.isSelected = archive.id === id; }
      this.archiveSequence++;
      this.currentArchiveId = id;
      await this.refreshCommitted(before);
    } catch (e) {
      if (this.attached && epoch === this.pageEpoch && !this.handleRestoreConflict(e as Error)) {
        this.failure($r('app.string.ui_switch_failed'), (e as Error).message);
      }
    } finally {
      this.endOperation(epoch);
    }
  }

  async createArchive(): Promise<void> {
    if (!this.attached || this.busy || this.loading || this.readFailed) { return; }
    const name: string = this.newName.trim();
    if (name.length === 0) {
      this.toast($r('app.string.ach_invalid_name'));
      return;
    }
    this.busy = true;
    const epoch: number = this.pageEpoch;
    try {
      await AchievementService.createArchive(name);
      if (!this.attached || epoch !== this.pageEpoch) { return; }
      this.showCreate = false;
      this.newName = '';
      this.discardRows();
      await this.reload();
    } catch (e) {
      if (this.attached && epoch === this.pageEpoch && !this.handleRestoreConflict(e as Error)) {
        this.failure($r('app.string.ui_create_failed'), (e as Error).message);
      }
    } finally {
      this.endOperation(epoch);
    }
  }

  currentName(): string {
    return this.archiveHeader(this.currentArchiveId)?.name ?? '';
  }

  async deleteCurrentArchive(): Promise<void> {
    if (!this.attached || this.busy || this.loading || this.readFailed || this.currentArchiveId < 0) { return; }
    const archiveId: number = this.currentArchiveId;
    const epoch: number = this.pageEpoch;
    this.busy = true;
    try {
      const expected: AchievementArchive = this.archiveSnapshot(archiveId);
      const choice: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
        systemMaterial: UiSurface.dialogMaterial(),
        title: $r('app.string.ach_drop_archive'),
        message: expected.name + '\n' + this.label($r('app.string.ach_drop_warning')),
        buttons: [
          { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
          { text: $r('app.string.ui_account_insights_delete'), color: $r('app.color.danger') },
        ],
      }).catch((): undefined => undefined);
      if (choice?.index !== 1 || this.pendingReload || !this.ownsArchive(epoch, archiveId)) { return; }
      await AchievementService.deleteArchive(archiveId, expected);
      if (this.ownsArchive(epoch, archiveId)) {
        this.discardRows();
        await this.reload();
      }
    } catch (e) {
      if (this.ownsArchive(epoch, archiveId) && !this.handleRestoreConflict(e as Error)) {
        this.failure($r('app.string.ui_delete_failed'), (e as Error).message);
      }
    } finally {
      this.endOperation(epoch);
    }
  }

  private offerClipboardImport(): void {
    if (!this.attached || this.busy || this.loading || this.readFailed || this.currentArchiveId < 0) { return; }
    if (this.pasteArchiveId !== this.currentArchiveId) { this.pasteRevision++; }
    this.pasteArchiveId = this.currentArchiveId;
    this.revealTool('paste');
  }

  /** 菜单仅展开系统安全控件。临时授权成功后才读取当前剪贴板，不请求常驻权限。 */
  async importUiafFromClipboard(result: PasteButtonOnClickResult): Promise<void> {
    if (!this.attached || this.busy || this.loading || this.readFailed || this.currentArchiveId < 0 ||
      this.pasteArchiveId !== this.currentArchiveId || !this.toolsVisible()) { return; }
    if (result !== PasteButtonOnClickResult.SUCCESS) { this.toast($r('app.string.paste_denied')); return; }
    this.pasteArchiveId = -1;
    const archiveId: number = this.currentArchiveId;
    const epoch: number = this.pageEpoch;
    this.busy = true;
    try {
      const expected: AchievementArchive = this.archiveSnapshot(archiveId);
      const pd: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
      if (this.pendingReload || !this.ownsArchive(epoch, archiveId)) { return; }
      const text: string = pd.getPrimaryText();
      if (text.length > UIAF_MAX_BYTES) { throw new Error(this.label($r('app.string.ach_too_large'))); }
      if (text.length === 0 || !text.includes('uiaf_version')) {
        this.toast($r('app.string.ach_bad_clipboard'));
        return;
      }
      await this.applyUiaf(text, archiveId, epoch, expected);
    } catch (e) {
      if (!this.pendingReload && this.ownsArchive(epoch, archiveId) && !this.handleRestoreConflict(e as Error)) {
        this.failure($r('app.string.ui_file_import_error'), (e as Error).message);
      }
    } finally {
      this.endOperation(epoch);
    }
  }

  /** 选择文件导入 UIAF */
  async importUiaf(): Promise<void> {
    this.pasteArchiveId = -1;
    if (!this.attached || this.busy || this.loading || this.readFailed || this.currentArchiveId < 0) {
      return;
    }
    const archiveId: number = this.currentArchiveId;
    const epoch: number = this.pageEpoch;
    this.busy = true;
    try {
      const expected: AchievementArchive = this.archiveSnapshot(archiveId);
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      if (ExchangeDestination.enabled()) {
        const folder: string = await ExchangeDestination.initialFolder();
        if (this.pendingReload || !this.ownsArchive(epoch, archiveId)) { return; }
        if (folder) { opts.defaultFilePathUri = folder; }
      }
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.json'];
      const uris: string[] = await docPicker.select(opts);
      if (uris.length === 0 || this.pendingReload || !this.ownsArchive(epoch, archiveId)) {
        return;
      }
      const text: string = await JsonDocument.read(uris[0], UIAF_MAX_BYTES,
        (): boolean => !this.pendingReload && this.ownsArchive(epoch, archiveId));
      if (!this.pendingReload && this.ownsArchive(epoch, archiveId)) { await this.applyUiaf(text, archiveId, epoch, expected); }
    } catch (e) {
      if (!this.pendingReload && this.ownsArchive(epoch, archiveId) && !this.handleRestoreConflict(e as Error)) {
        this.failure($r('app.string.ui_file_import_error'), (e as Error).message);
      }
    } finally {
      this.endOperation(epoch);
    }
  }

  private selectUiafStrategy(review: UiafReview): Promise<UiafImportStrategy | undefined> {
    if (!this.attached || this.resolveReview !== undefined) { return Promise.resolve(undefined); }
    this.review = review;
    this.reviewChoice = undefined;
    return new Promise<UiafImportStrategy | undefined>((resolve): void => {
      this.resolveReview = resolve;
      this.showUiafReview = true;
    });
  }

  private dismissUiafReview(choice?: UiafImportStrategy): void {
    if (!this.showUiafReview || !this.attached || !this.resolveReview) { return; }
    this.reviewChoice = choice;
    this.showUiafReview = false;
  }

  /** Native close, swipe and Back have no choice. Wait for dismissal before opening a second dialog. */
  private finishUiafReview(): void {
    const resolve: ((strategy?: UiafImportStrategy) => void) | undefined = this.resolveReview;
    const choice: UiafImportStrategy | undefined = this.attached ? this.reviewChoice : undefined;
    this.resolveReview = undefined;
    this.reviewChoice = undefined;
    this.showUiafReview = false;
    this.review = new UiafReview();
    resolve?.(choice);
  }

  private async confirmUiaf(archive: AchievementArchive, strategy: UiafImportStrategy, summary: UiafChanges): Promise<boolean> {
    if (!this.getUIContext().getHostContext()) { return false; }
    const count = (resource: Resource, value: number): string => this.label(resource) + ' · ' + value;
    const replace: boolean = strategy === UiafImportStrategy.Overwrite;
    const lines: string[] = [
      archive.name,
      count($r('app.string.ach_file'), summary.fileCount),
      count($r('app.string.ach_new'), summary.added),
      count($r('app.string.ach_updates'), summary.updated),
      count($r('app.string.ach_removed'), summary.removed),
      count($r('app.string.ach_regressed'), summary.regressed),
      count($r('app.string.ach_done_after'), summary.visibleDone) + '/' + summary.visibleTotal,
      this.label(replace ? $r('app.string.ach_replace_info') : $r('app.string.ach_update_info')),
    ];
    const dialog: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
      systemMaterial: UiSurface.dialogMaterial(),
      title: replace ? $r('app.string.ach_preview_replace') : $r('app.string.ach_preview_update'),
      message: lines.join('\n'),
      buttons: [
        { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
        { text: replace ? $r('app.string.ach_replace_action') : $r('app.string.ui_action_import'),
          color: replace || summary.regressed > 0 ? $r('app.color.danger') : $r('app.color.app_primary') },
      ],
    }).catch((): undefined => undefined);
    return dialog?.index === 1;
  }

  private cancelWrite(ticket: number): void {
    if (!this.attached || ticket !== this.writeTicket || !this.writeProgress ||
      this.writeProgress.committing || this.stoppingWrite) { return; }
    this.stoppingWrite = true;
    this.importVm.cancel();
  }

  private dismissWrite(ticket: number): (action: DismissContentCoverAction) => void {
    // Keep the modal in place until SQLite has actually committed or rolled back.
    return (_action: DismissContentCoverAction): void => { this.cancelWrite(ticket); };
  }

  private writeAction(ticket: number): () => void {
    return (): void => { this.cancelWrite(ticket); };
  }

  private async applyUiaf(text: string, archiveId: number, epoch: number, expected: AchievementArchive): Promise<void> {
    if (!this.ownsArchive(epoch, archiveId) || this.readFailed) { return; }
    this.importing = true;
    const before: number = this.dataVersion;
    const ticket: number = ++this.writeTicket;
    const owns = (): boolean => this.ownsArchive(epoch, archiveId) && !this.pendingReload && !this.readFailed &&
      ticket === this.writeTicket && !this.stoppingWrite && this.dataVersion === before;
    let result: UiafImportResult | undefined = undefined;
    try {
      result = await this.importVm.importText(text, expected, owns,
        (preview: UiafReview): Promise<UiafImportStrategy | undefined> => this.selectUiafStrategy(preview),
        (strategy: UiafImportStrategy, summary: UiafChanges): Promise<boolean> => this.confirmUiaf(expected, strategy, summary),
        (progress: UiafWriteProgress): void => {
          if (owns()) { this.writeProgress = progress; }
        });
    } finally {
      if (ticket === this.writeTicket && this.attached) {
        this.writeProgress = undefined;
        this.stoppingWrite = false;
        this.importing = false;
      }
    }
    if (!result || !this.ownsArchive(epoch, archiveId)) { return; }
    if (!result.ok) { this.failure($r('app.string.ui_file_import_error'), result.message); return; }
    this.toast($r('app.string.ach_import_summary', result.visibleDone, result.added, result.updated, result.removed));
    if (result.added > 0 || result.updated > 0 || result.removed > 0) { await this.refreshCommitted(before); }
    else if (!this.pendingReload) { await this.refreshData(); }
  }

  /** 导出 UIAF 到用户选择的文件 */
  async exportUiaf(): Promise<void> {
    if (!this.attached || this.busy || this.loading || this.readFailed || this.currentArchiveId < 0) { return; }
    const epoch: number = this.pageEpoch;
    const archiveId: number = this.currentArchiveId;
    const restored: number | undefined = this.appliedRestoreVersion;
    const current = (): boolean => this.ownsArchive(epoch, archiveId) && !this.pendingReload &&
      AchievementService.isArchiveVersionCurrent(restored);
    if (!current()) { return; }
    const name: string = this.currentName().replace(/[<>:"/\\|?*\u0000-\u001f]/g, '_') || 'uiaf_export';
    this.busy = true;
    try {
      const json: string = await AchievementService.exportUiaf(archiveId, this.archiveSnapshot(archiveId));
      if (!current()) { return; }
      const document: JsonDocument = await JsonDocument.prepare(json, UIAF_MAX_BYTES);
      if (!current()) { return; }
      const savedName: string = await ExchangeDestination.save('UIAF', document, current);
      if (savedName) {
        if (current()) { this.toast($r('app.string.library_export_written', savedName)); }
        return;
      }
      if (!current()) { return; }
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      opts.newFileNames = [`${name}.json`];
      const uris: string[] = await docPicker.save(opts);
      if (uris.length === 0 || !current()) {
        return;
      }
      await document.write(uris[0], current);
      if (!current()) { return; }
      this.toast(this.label($r('app.string.ui_file_export_ok')) + ' · UIAF v1.1');
    } catch (e) {
      if (current()) { this.failure($r('app.string.ui_file_export_error'), (e as Error).message); }
    } finally { this.endOperation(epoch); }
  }

  private importActions(): MenuElement[] {
    const enabled: boolean = !this.busy && !this.loading && !this.readFailed && this.currentArchiveId >= 0;
    return [
      { value: $r('app.string.ach_import_clipboard'), enabled: enabled,
        action: this.archiveAction((): void => { this.offerClipboardImport(); }) },
      { value: $r('app.string.ach_import_file'), enabled: enabled,
        action: this.archiveAction((): void => { this.importUiaf(); }) },
    ];
  }

  private pageActions(): MenuElement[] {
    const enabled: boolean = !this.busy && !this.loading && !this.readFailed && this.currentArchiveId >= 0;
    return [
      { value: $r('app.string.ach_add_archive'), enabled: !this.busy && !this.loading && !this.readFailed,
        action: this.archiveAction((): void => { this.toggleCreate(); }) },
      { value: $r('app.string.ach_drop_archive'), enabled: enabled,
        action: this.archiveAction((): void => { this.deleteCurrentArchive(); }) },
      { value: $r('app.string.ach_import_file'), enabled: enabled,
        action: this.archiveAction((): void => { this.importUiaf(); }) },
      { value: $r('app.string.ach_import_clipboard'), enabled: enabled,
        action: this.archiveAction((): void => { this.offerClipboardImport(); }) },
      { value: this.label($r('app.string.ui_action_export')) + ' UIAF', enabled: enabled,
        action: this.archiveAction((): void => { this.exportUiaf(); }) },
      { value: this.uncompletedFirst ? $r('app.string.ach_default_order') : $r('app.string.ui_achievement_incomplete_first'),
        enabled: enabled, action: this.archiveAction((): void => { this.toggleSort(); }) },
      { value: this.showFilters && this.toolsVisible() ? $r('app.string.ach_filter_hide') : $r('app.string.ach_filter_show'),
        enabled: enabled, action: this.archiveAction((): void => { this.toggleFilters(); }) },
      { value: this.dailyQuestOnly ? $r('app.string.ach_every_quest') : $r('app.string.ach_daily'), enabled: enabled && this.dailyQuestCount > 0,
        action: this.archiveAction((): void => { this.toggleDaily(); }) },
    ];
  }

  private cancelSearchTimer(): void {
    if (this.searchTimer >= 0) { clearTimeout(this.searchTimer); }
    this.searchTimer = -1;
  }

  private chooseCategory(id: number): void {
    this.cancelSearchTimer();
    this.categoryFilter = id;
    this.keyword = '';
    this.rebuildEntries(true);
  }

  private toggleDaily(): void {
    this.cancelSearchTimer();
    this.dailyQuestOnly = !this.dailyQuestOnly;
    this.rebuildEntries(true);
  }

  private clearFilters(): void {
    this.cancelSearchTimer();
    this.returningCategory = -1;
    this.keyword = '';
    this.categoryFilter = -1;
    this.statusFilter = 0;
    this.dailyQuestOnly = false;
    this.rebuildEntries(true);
  }

  private search(value: string, preview?: PreviewText): void {
    if (!this.attached) { return; }
    const wasComposing: boolean = this.composing;
    this.composing = (preview?.value.length ?? 0) > 0;
    if (this.composing) { this.cancelSearchTimer(); return; }
    if (!wasComposing && this.keyword === value) { return; }
    this.cancelSearchTimer();
    this.keyword = value;
    this.categoryFilter = -1;
    if (value.length === 0) { this.rebuildEntries(true); return; }
    const epoch: number = this.pageEpoch;
    this.searchTimer = setTimeout((): void => {
      if (this.attached && this.pageEpoch === epoch && this.keyword === value) {
        this.searchTimer = -1;
        this.rebuildEntries(true);
      }
    }, 160);
  }

  private submitSearch(): void {
    if (this.composing || !this.attached) { return; }
    this.cancelSearchTimer();
    this.rebuildEntries(true);
  }

  private onFindRequested(): void {
    if (!this.attached || this.busy || this.loading || this.currentArchiveId < 0 || this.composing) { return; }
    this.revealTool('search');
    this.findFocus.request((): void => {
      if (!this.attached || this.busy || this.loading || this.currentArchiveId < 0 || this.composing) { return; }
      try { this.getUIContext().getFocusController().requestFocus('achievement-search'); }
      catch (_) { /* The archive or window can close before the input receives focus. */ }
    });
  }

  private onSearchKey(event: KeyEvent): boolean {
    if (this.attached && this.writeProgress && DesktopNavigation.isEscape(event)) {
      this.cancelWrite(this.writeTicket);
      event.stopPropagation();
      return true;
    }
    if (!this.attached || this.busy || this.loading || this.composing) { return false; }
    if (!this.embedMode && this.currentArchiveId >= 0 && DesktopNavigation.isFind(event)) {
      this.onFindRequested();
    } else if (!DesktopNavigation.isEscape(event) || !this.onBackPress()) { return false; }
    event.stopPropagation();
    return true;
  }

  private hasBackStep(): boolean {
    return this.pasteArchiveId >= 0 || this.showCreate || this.gridOrigin >= 0 || this.keyword.length > 0 ||
      (this.compactTools() && this.toolsVisible() && this.showFilters);
  }

  onBackPress(): boolean {
    if (this.attached && this.writeProgress) {
      this.cancelWrite(this.writeTicket);
      return true;
    }
    if (!this.attached || this.busy || this.loading || this.composing || !this.hasBackStep()) { return false; }
    this.findFocus.cancel();
    if (this.pasteArchiveId >= 0) { this.pasteArchiveId = -1; }
    else if (this.showCreate) { this.showCreate = false; }
    else if (this.compactTools() && this.toolsVisible() && this.showFilters) { this.showFilters = false; }
    else if (this.gridOrigin >= 0) { this.setLayout(true, false); }
    else { this.search(''); }
    return true;
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
        this.header()
        if (this.loading) {
          Column({ space: 10 }) {
            LoadingProgress().width(36).height(36).color($r('app.color.app_primary'))
            Text($r('app.string.ui_common_loading')).fontSize(13).fontColor($r('app.color.text_secondary'))
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.readFailed && this.currentArchiveId < 0) {
          Column() { this.readNotice() }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.currentArchiveId < 0) {
          Column({ space: 12 }) {
            Text($r('app.string.ach_add_hint')).fontSize(15).fontColor($r('app.color.text_secondary'))
            Button($r('app.string.ach_add_archive'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44).hoverEffect(HoverEffect.Highlight)
              .onClick(() => { this.toggleCreate(); })
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.gridMode) {
          this.categoryGrid()
        } else {
          Row({ space: 12 }) {
            if (this.isWide) { this.categoryPanel() }
            this.entryList()
          }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
        }
      }.width('100%').height('100%').padding({ bottom: this.bottomInset() })
        .onAreaChange((_old: Area, area: Area): void => {
          this.onContentAreaChange(Number(area.width));
          this.updateViewport(Number(area.globalPosition.y), Number(area.height));
        })
    }.width('100%').height('100%')
      .onKeyEvent((event: KeyEvent): void => { this.onSearchKey(event); })
      .bindContentCover(this.writeProgress !== undefined, this.writeDialog(), {
        backgroundColor: Color.Transparent, transition: Motion.wishCover(this.reduceMotion),
        onWillDismiss: this.dismissWrite(this.writeTicket)
      })
      .bindSheet($$this.showUiafReview, this.uiafSheet(), {
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
        width: this.isWide ? 680 : undefined, height: '88%', showClose: true, dragBar: true,
        title: { title: $r('app.string.ach_import_title') },
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
        onDisappear: (): void => { this.finishUiafReview(); },
      })
  }

  @Builder
  writeDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 12 }) {
        Scroll() {
          Column({ space: 10 }) {
            Text($r('app.string.ach_import_progress')).fontSize(17).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).width('100%')
            Text(this.stoppingWrite ? $r('app.string.uigf_stopping') : this.writeProgress?.committing ?
              $r('app.string.ach_import_committing') : $r('app.string.uigf_writing',
              this.writeProgress?.processed ?? 0, this.writeProgress?.total ?? 0))
              .fontSize(14).fontColor($r('app.color.text_secondary')).width('100%')
            Progress({ value: this.writeProgress?.processed ?? 0, total: Math.max(1, this.writeProgress?.total ?? 0),
              type: ProgressType.Linear }).color($r('app.color.app_primary')).width('100%')
          }.width('100%').accessibilityGroup(true)
        }.width('100%').constraintSize({ maxHeight: 180 }).flexShrink(1).scrollBar(BarState.Auto)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width('100%').constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
          .enabled(!this.stoppingWrite && this.writeProgress?.committing === false)
          .onClick(this.writeAction(this.writeTicket))
      }.width('100%').constraintSize({ maxWidth: 380, maxHeight: '100%' }).padding(18).borderRadius(22)
        .attributeModifier(new OverlaySurfaceModifier(this.surfaceMode, this.surfaceLevel))
    }.width('100%').height('100%').padding({ left: 14, right: 14, top: 28, bottom: 28 })
      .backgroundColor($r('app.color.overlay_scrim'))
  }

  @Builder
  readNotice() {
    Row({ space: 12 }) {
      Text(this.currentArchiveId >= 0 ? $r('app.string.ach_read_retained') : $r('app.string.ach_read_failed'))
        .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
      Button($r('app.string.common_retry'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .constraintSize({ minHeight: 44, maxWidth: '42%' }).hoverEffect(HoverEffect.Highlight)
        .enabled(!this.busy && !this.loading).onClick(this.retryRead())
    }.width('100%').padding(12).borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
  }

  @Builder
  uiafSheet() {
    UiafImportPanel({ review: this.review,
      finish: (strategy?: UiafImportStrategy): void => { this.dismissUiafReview(strategy); } })
  }

  @Builder
  pasteControls() {
    Row({ space: 8 }) {
      Text($r('app.string.ach_import_clipboard')).fontSize(13)
        .fontColor($r('app.color.text_primary')).layoutWeight(1)
      Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(44).fontSize(13).hoverEffect(HoverEffect.Highlight)
        .onClick((): void => { this.pasteArchiveId = -1; })
      PasteButton()
        .constraintSize({ minHeight: 44 }).enabled(!this.busy && !this.loading)
        .accessibilityDescription($r('app.string.ach_import_clipboard'))
        .onClick(this.pasteSelection())
    }.width('100%').padding({ top: 4, bottom: 4 })
      .onAreaChange((_old: Area, area: Area): void => { this.rememberTool('paste', Number(area.position.y)); })
      .onDisAppear((): void => { this.toolOffsets.delete('paste'); })
  }

  @Builder
  achievementToolbar() {
    PageToolbar({ embedMode: this.embedMode || this.hasBackStep() || this.scrollToolbar(),
      leading: (): void => this.toolbarLeading(), trailing: (): void => this.toolbarActions() })
  }

  @Builder
  header() {
    Column({ space: 8 }) {
      if (!this.scrollToolbar()) { this.achievementToolbar() }
      if (this.toolsVisible() && (this.currentArchiveId >= 0 || this.showCreate)) {
        Scroll(this.toolsScroller) {
          this.tools()
        }.width('100%').constraintSize({ maxHeight: this.toolsLimit() }).align(Alignment.Top)
          .scrollBar(BarState.Auto).fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .onAreaChange((_old: Area, _area: Area): void => { this.toolsLaidOut(); })
          .onDisAppear((): void => { this.detachTools(); })
      }
    }.width('100%').padding({ left: 16, right: 16, bottom: 8,
      top: this.embedMode ? 8 : (this.hasBackStep() || this.scrollToolbar() ? this.topAvoidVp : 0) })
  }

  @Builder
  tools() {
    Column({ space: 8 }) {
      if (this.scrollToolbar()) { this.achievementToolbar() }
      if (this.readFailed && !this.loading && this.currentArchiveId >= 0) { this.readNotice() }
      if (this.currentArchiveId >= 0 && this.contentWidth < 1200) {
        Row({ space: 8 }) {
          this.archiveSelector()
          Button($r('app.string.ui_cultivation_add_project_action'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44).fontSize(12)
            .enabled(!this.busy && !this.loading && !this.readFailed)
            .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.toggleCreate(); })
          if (!this.denseToolbar()) {
            this.importButton()
            this.exportButton()
          }
        }.width('100%')
      }
      if (this.currentArchiveId >= 0 && this.pasteArchiveId === this.currentArchiveId) { this.pasteControls() }
      if (this.currentArchiveId >= 0 && !this.isWide) {
        Row({ space: 8 }) {
          this.searchBox()
          Text(this.denseToolbar() ? AchievementPage.completionText(this.stats) :
            `${(this.stats.total > 0 ? this.stats.done / this.stats.total * 100 : 0).toFixed(2)}%`)
            .maxFontSize(12).minFontSize(10).maxLines(2).textAlign(TextAlign.End)
            .fontColor($r('app.color.text_secondary')).constraintSize({ maxWidth: '42%' })
            .accessibilityText(this.label($r('app.string.ach_completion')) + ' ' + AchievementPage.completionText(this.stats))
        }.width('100%').height(44)
          .onAreaChange((_old: Area, area: Area): void => { this.rememberTool('search', Number(area.position.y)); })
          .onDisAppear((): void => { this.toolOffsets.delete('search'); })
      }
      if (this.showCreate) {
        Row({ space: 8 }) {
          TextInput({ text: this.newName, placeholder: $r('app.string.ach_name') })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).fontSize(13).height(44).layoutWeight(1)
            .enabled(!this.busy && !this.readFailed && !this.loading)
            .onFocus((): void => { this.focusTool('create', true); })
            .onBlur((): void => { this.focusTool('create', false); })
            .enterKeyType(EnterKeyType.Done).onChange((value: string) => { this.newName = value; })
            .onSubmit(() => this.createArchive())
          Button($r('app.string.common_confirm'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .enabled(!this.busy && !this.readFailed && !this.loading).hoverEffect(HoverEffect.Highlight)
            .onClick(() => this.createArchive())
        }.width('100%')
          .onAreaChange((_old: Area, area: Area): void => { this.rememberTool('create', Number(area.position.y)); })
          .onDisAppear((): void => { this.toolOffsets.delete('create'); })
      }
      if (this.importing && !this.showUiafReview && this.writeProgress === undefined) {
        Row({ space: 8 }) {
          LoadingProgress().width(20).height(20).color($r('app.color.app_primary'))
          Text($r('app.string.ach_import_progress')).fontSize(13).fontColor($r('app.color.text_secondary'))
        }.width('100%')
      }
      if (this.currentArchiveId >= 0) { this.filterRow() }
    }.width('100%')
  }

  @Builder
  toolbarLeading() {
    Row({ space: 4 }) {
      if (!this.embedMode && (this.hasBackStep() || this.scrollToolbar())) {
        AppBackButton({ onBack: (): void => {
          if (this.hasBackStep()) { this.onBackPress(); }
          else { this.getUIContext().getRouter().back(); }
        } })
      }
      this.viewButton(0)
      this.viewButton(1)
      if (!this.denseToolbar()) {
        Text(this.isWide ? AchievementPage.completionText(this.stats) : `${this.stats.done}/${this.stats.total}`)
          .fontSize(this.isWide ? 14 : 12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ minWidth: 64 }).accessibilityText(this.label($r('app.string.ach_completion')) + ' ' + AchievementPage.completionText(this.stats))
      }
      if (this.isWide && this.currentArchiveId >= 0) { this.searchBox() }
    }.width('100%')
  }

  @Builder
  toolbarActions() {
    if (this.contentWidth >= 1200 && this.currentArchiveId >= 0) {
      Row({ space: 4 }) { this.archiveSelector() }.width(140)
      Button($r('app.string.ui_cultivation_add_project_action'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44).fontSize(12)
        .enabled(!this.busy && !this.loading && !this.readFailed)
        .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.toggleCreate(); })
      Button($r('app.string.ui_account_insights_delete'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44).fontSize(12)
        .enabled(!this.busy && !this.loading && !this.readFailed).hoverEffect(HoverEffect.Highlight)
        .onClick(this.archiveAction((): void => { this.deleteCurrentArchive(); }))
      this.importButton()
      this.exportButton()
    }
    if (this.isWide && this.currentArchiveId >= 0) {
      Button($r('app.string.ui_achievement_incomplete_first'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.uncompletedFirst))
        .height(44).fontSize(12).enabled(!this.busy).hoverEffect(HoverEffect.Highlight).onClick(() => this.toggleSort())
    }
    if (this.compactTools() && (this.currentArchiveId >= 0 || this.showCreate)) {
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph(this.toolsFolded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_up'))
          .fontSize(16).fontColor([$r('app.color.text_primary')]).accessibilityLevel('no')
      }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .width(44).height(44).padding(0).hoverEffect(HoverEffect.Highlight)
        .accessibilityText(this.toolsFolded ? $r('app.string.ach_tools_show') : $r('app.string.ach_tools_hide'))
        .onClick((): void => { this.toggleTools(); })
    }
    Button(this.denseToolbar() ? '…' : $r('app.string.ui_action_more'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
      .width(this.denseToolbar() ? 44 : undefined).fontSize(this.denseToolbar() ? 18 : 12)
      .accessibilityText($r('app.string.ach_more')).hoverEffect(HoverEffect.Highlight)
      .enabled(!this.readFailed && !this.busy && !this.loading)
      .bindMenu(this.pageActions(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  viewButton(slot: number) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(slot === 0 ? $r('sys.symbol.list_bullet') : $r('sys.symbol.square_grid_2x2'))
        .fontSize(17).fontColor([this.gridMode === (slot === 1) ? $r('app.color.on_accent') : $r('app.color.text_secondary')])
        .accessibilityLevel('no')
    }
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.gridMode === (slot === 1)))
      .width(44).height(44).padding(0)
      .accessibilityText(slot === 0 ? $r('app.string.ui_list_view') : $r('app.string.ui_grid_view'))
      .accessibilitySelected(this.gridMode === (slot === 1))
      .hoverEffect(HoverEffect.Highlight).accessibilityLevel('yes').onClick(() => { this.setLayout(slot === 1, true); })
  }

  @Builder
  archiveSelector() {
    Select(this.archiveOptions)
      .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
      .selected(this.archiveIndices.get(this.currentArchiveId) ?? -1)
      .value(this.currentName()).layoutWeight(1).constraintSize({ minHeight: 44 }).font({ size: 12 })
      .accessibilityText($r('app.string.ach_select_archive')).enabled(!this.busy && !this.loading && !this.readFailed)
      .hoverEffect(HoverEffect.Highlight)
      .onSelect(this.archiveSelection())
  }

  @Builder
  searchBox() {
    TextInput({ text: this.keyword, placeholder: $r('app.string.ach_search') })
      .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).fontSize(13).height(44)
      .layoutWeight(1).accessibilityText($r('app.string.ach_search'))
      .id('achievement-search').cancelButton({ style: CancelButtonStyle.INPUT })
      .onFocus((): void => { this.focusTool('search', true); })
      .onBlur((): void => { this.focusTool('search', false); })
      .enterKeyType(EnterKeyType.Search).onSubmit((): void => { this.submitSearch(); })
      .onChange((value: string, preview?: PreviewText): void => { this.search(value, preview); })
      .onKeyPreIme((event: KeyEvent): boolean => this.onSearchKey(event))
  }

  @Builder
  importButton() {
    Button($r('app.string.ui_action_import'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44).fontSize(12)
      .enabled(!this.busy && !this.loading && !this.readFailed).hoverEffect(HoverEffect.Highlight)
      .bindMenu(this.importActions(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  exportButton() {
    Button($r('app.string.ui_action_export'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44).fontSize(12)
      .enabled(!this.busy && !this.loading && !this.readFailed).hoverEffect(HoverEffect.Highlight)
      .onClick(this.archiveAction((): void => { this.exportUiaf(); }))
  }

  @Builder
  entryList() {
    List({ space: 8, scroller: this.entriesScroller }) {
      if (this.visibleCount === 0) {
        ListItem() {
          Text($r('app.string.ach_no_results')).fontSize(13).fontColor($r('app.color.text_secondary'))
            .width('100%').padding(24).textAlign(TextAlign.Center)
        }
      } else {
        LazyForEach(this.entrySource, (row: AchievementRow) => {
          ListItem() { this.achievementRow(row) }
        }, (row: AchievementRow): string =>
          `achievement_${row.archiveId}_${this.listRevision}_${row.entry.id}_${row.revision}`)
      }
    }.layoutWeight(1).height('100%').cachedCount(5).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      .padding({ left: this.isWide ? 0 : 16, right: 16, bottom: 16 })
      .onVisibleAreaChange([0], (visible: boolean): void => { this.entriesVisible = visible && this.attached && !this.gridMode; })
      .onDisAppear((): void => { this.entriesVisible = false; })
  }

  @Builder
  categoryPanel() {
    List({ space: 6, scroller: this.panelScroller }) {
      ListItem() {
        this.categoryChip(-1)
      }
      ForEach(this.categoryRows, (entry: CategoryStats) => {
        ListItem() {
          Row({ space: 12 }) {
            MetaIcon({ category: 'AchievementIcon',
              name: entry.category.icon || AchievementService.categoryIcon(entry.category.id), iconSize: 36, passive: true })
            Column({ space: 6 }) {
              Text(entry.category.name).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
              Text(AchievementPage.completionText(entry.stats)).fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
              Progress({ value: entry.stats.done, total: Math.max(1, entry.stats.total), type: ProgressType.Linear })
                .width('100%').color(AchievementPage.progressColor(entry.stats))
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.width('100%').padding(10).borderRadius(10).constraintSize({ minHeight: 44 })
            .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
            .border({ width: 1, color: this.categoryFilter === entry.category.id ? $r('app.color.app_primary') : $r('app.color.card_stroke') })
            .focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.chooseCategory(entry.category.id))
        }
      }, (entry: CategoryStats): string => AchievementPage.categoryKey(entry))
    }.width(276).height('100%').padding({ left: 16, bottom: 16 }).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      .onVisibleAreaChange([0], (visible: boolean): void => { this.categoryVisibility(this.panelScroller, visible); })
      .onDisAppear((): void => { this.categoryVisibility(this.panelScroller, false); })
  }

  @Builder
  categoryGrid() {
    if (this.categoryRows.length === 0) {
      Column() {
        Text($r('app.string.ach_no_categories')).fontSize(13).fontColor($r('app.color.text_secondary'))
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      Grid(this.groupsScroller) {
        ForEach(this.categoryRows, (entry: CategoryStats) => {
          GridItem() {
            Column({ space: 8 }) {
              MetaIcon({ category: 'AchievementIcon',
                name: entry.category.icon || AchievementService.categoryIcon(entry.category.id), iconSize: 64, previewOnly: true, passive: true })
              Text(entry.category.name).fontSize(14).fontColor($r('app.color.text_primary'))
                .textAlign(TextAlign.Center).width('100%')
              Text(AchievementPage.completionText(entry.stats)).fontSize(12).fontColor($r('app.color.text_secondary'))
              Row({ space: 4 }) {
                MetaIcon({ category: 'ItemIcon', name: 'UI_ItemIcon_201', iconSize: 24, passive: true })
                Text(`${entry.stats.primogemsEarned}/${entry.stats.primogemsTotal}`).fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
              }
              Progress({ value: entry.stats.done, total: Math.max(1, entry.stats.total), type: ProgressType.Linear })
                .width('100%').color(AchievementPage.progressColor(entry.stats))
            }.width('100%').padding(16).constraintSize({ minHeight: 200 }).borderRadius(12)
              .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
              .border({ width: 1, color: this.categoryFilter === entry.category.id ? $r('app.color.app_primary') : $r('app.color.card_stroke') })
              .focusable(true).hoverEffect(HoverEffect.Highlight)
              .accessibilityText(`${entry.category.name}，${AchievementPage.completionText(entry.stats)}`)
              .accessibilityDescription($r('app.string.ach_open_category')).onClick(() => this.openCategory(entry.category.id))
          }
        }, (entry: CategoryStats): string => AchievementPage.categoryKey(entry))
      }.columnsTemplate(`repeat(${this.categoryColumns}, 1fr)`).columnsGap(12).rowsGap(12)
        .width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 }).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        .onVisibleAreaChange([0], (visible: boolean): void => { this.categoryVisibility(this.groupsScroller, visible); })
        .onDisAppear((): void => { this.categoryVisibility(this.groupsScroller, false); })
    }
  }

  @Builder
  statusChip(label: Resource, value: number) {
    Button(label, { type: ButtonType.Normal }).height(44)
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.statusFilter === value))
      .fontSize(12).accessibilitySelected(this.statusFilter === value)
      .margin({ right: 6, bottom: 6 }).hoverEffect(HoverEffect.Highlight)
      .onClick(() => { this.statusFilter = value; this.rebuildEntries(true); })
  }

  @Builder
  categoryChip(id: number) {
    // 文案渲染期按 id 现算：统计数字变化时随重渲染刷新（多参传可变文案会陈旧，官方规则）
    // （@Builder 体内禁止声明变量，经私有方法计算）
    Button(this.chipText(id), { type: ButtonType.Normal }).height(44)
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.categoryFilter === id))
      .fontSize(12).accessibilitySelected(this.categoryFilter === id)
      .hoverEffect(HoverEffect.Highlight).onClick(() => this.chooseCategory(id))
  }

  @Builder
  filterRow() {
    Column({ space: 8 }) {
      if (this.keyword.trim().length > 0 || this.statusFilter !== 0 || this.dailyQuestOnly || this.categoryFilter >= 0) {
        Row({ space: 8 }) {
          Text($r('app.string.wiki_results', this.visibleCount)).fontSize(12)
            .fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Button($r('app.string.ui_clear_filters'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .fontSize(12).height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.clearFilters(); })
        }.width('100%')
      }
      if (this.showFilters) {
        Flex({ wrap: FlexWrap.Wrap }) {
          this.statusChip($r('app.string.common_all'), 0)
          this.statusChip($r('app.string.ach_done'), 1)
          this.statusChip($r('app.string.ach_pending'), 2)
          Button($r('app.string.ui_achievement_incomplete_first'), { type: ButtonType.Normal }).height(44)
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.uncompletedFirst))
            .fontSize(12).accessibilitySelected(this.uncompletedFirst)
            .margin({ right: 6, bottom: 6 }).hoverEffect(HoverEffect.Highlight)
            .onClick(() => this.toggleSort())
          if (this.dailyQuestCount > 0) {
            Button($r('app.string.ach_daily'), { type: ButtonType.Normal }).height(44)
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.dailyQuestOnly))
              .fontSize(12).accessibilitySelected(this.dailyQuestOnly)
              .margin({ right: 6, bottom: 6 }).hoverEffect(HoverEffect.Highlight)
              .onClick(() => { this.toggleDaily(); })
          }
        }.width('100%')
      }
      if (!this.isWide && !this.gridMode) {
        List({ space: 8, scroller: this.chipsScroller }) {
          ListItem() { this.categoryChip(-1) }
          ForEach(this.categoryRows, (entry: CategoryStats) => {
            ListItem() { this.categoryChip(entry.category.id) }
          }, (entry: CategoryStats): string => AchievementPage.categoryKey(entry))
        }.width('100%').height(44).listDirection(Axis.Horizontal).scrollBar(BarState.Off)
          .fadingEdge(true, UiSurface.scrollEdge(true))
          .onVisibleAreaChange([0], (visible: boolean): void => { this.categoryVisibility(this.chipsScroller, visible); })
          .onDisAppear((): void => { this.categoryVisibility(this.chipsScroller, false); })
      }
    }.width('100%')
      .onAreaChange((_old: Area, area: Area): void => { this.rememberTool('filters', Number(area.position.y)); })
      .onDisAppear((): void => { this.toolOffsets.delete('filters'); })
  }

  @Builder
  achievementMenu(row: AchievementRow) {
    Menu() {
      ForEach(this.achievementActions(row), (item: MenuElement) => {
        MenuItem({ content: item.value })
          .enabled(!this.busy && !this.loading && !this.readFailed).hoverEffect(HoverEffect.Highlight).onClick(item.action)
      }, (item: MenuElement): string =>
        `${row.archiveId}_${this.listRevision}_${row.entry.id}_${row.revision}_${typeof item.value === 'string' ? item.value : item.value.id}`)
    }
  }

  @Builder
  achievementRow(row: AchievementRow) {
    Row({ space: 8 }) {
      // 完成标记：对齐 Windows 20px 小盒——系统小圆标 + 24 下限（便于点按），
      // 不再显式放大到 44 占整行高；左距拉开与文本列的呼吸位
      Checkbox({ name: `achievement_${row.entry.id}` })
        .select(row.completed).enabled(!this.busy && !this.readFailed)
        .constraintSize({ minWidth: 24, minHeight: 24 }).margin({ left: 8, right: 4 })
        .accessibilityText(row.entry.name)
        .hoverEffect(HoverEffect.Highlight).onChange((done: boolean) => this.setCompletion(row, done))
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(row.entry.name).copyOption(CopyOptions.LocalDevice).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
          if (row.entry.ver.length > 0) {
            Text(row.entry.ver).copyOption(CopyOptions.LocalDevice)
              .fontSize(11).fontColor($r('app.color.app_primary_text')).padding({ left: 4, right: 4, top: 2, bottom: 2 })
              .borderRadius(3).attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
          }
        }.width('100%')
        Text(row.entry.desc).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        Text(this.isWide ? row.categoryName : $r('app.string.ach_reward', row.categoryName, row.entry.reward))
          .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
        if (row.progress >= 0) {
          Text($r('app.string.ach_current', row.progressText())).fontSize(11).fontColor($r('app.color.app_primary_text')).width('100%')
        }
        if (row.timestamp > 0) {
          Text(AchievementPage.formatStamp(row.timestamp)).fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.isWide) {
        Row({ space: 4 }) {
          MetaIcon({ category: 'ItemIcon', name: 'UI_ItemIcon_201', iconSize: 28 })
          Text(String(row.entry.reward)).fontSize(14).fontColor($r('app.color.text_primary'))
        }.width(64).justifyContent(FlexAlign.End)
      }
      Button('…', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .width(44).height(44).fontSize(18).hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.ui_action_more')).accessibilityDescription(row.entry.name)
        .enabled(!this.busy && !this.loading && !this.readFailed)
        .bindMenu((): void => { this.achievementMenu(row); },
          { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
    }.width('100%').padding(12).borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .alignItems(VerticalAlign.Center).hoverEffect(HoverEffect.Highlight)
      // Keep touch long-press available for native selection of the title and version.
      .bindContextMenu((): void => { this.achievementMenu(row); }, ResponseType.RightClick,
        { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }
}

@Entry
@Component
struct AchievementPageRoute {
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();
  @State private pasteRequest: number = 0;
  private eventOwner: common.UIAbilityContext | undefined = undefined;
  private readonly receiveRequest: () => void = (): void => {
    if (this.eventOwner) { this.pasteRequest++; }
  };

  aboutToAppear(): void {
    try {
      const params: AchievementImportLink | undefined = this.getUIContext().getRouter().getParams() as AchievementImportLink | undefined;
      if (params?.offerUiafPaste === true) { this.pasteRequest = 1; }
    } catch (_) { /* Normal in-app navigation has no link parameters. */ }
  }

  onPageShow(): void {
    if (this.eventOwner) { return; }
    const host: common.UIAbilityContext | undefined = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (!host) { return; }
    host.eventHub.on(AchievementImportLink.EVENT, this.receiveRequest);
    this.eventOwner = host;
  }

  onPageHide(): void {
    const host: common.UIAbilityContext | undefined = this.eventOwner;
    this.eventOwner = undefined;
    host?.eventHub.off(AchievementImportLink.EVENT, this.receiveRequest);
    this.pasteRequest = 0;
  }

  aboutToDisappear(): void { this.onPageHide(); }

  onBackPress(): boolean { return this.backHandlers.consume(2); }

  build() {
    Stack() {
      AchievementPage({ embeddedBack: this.backHandlers, pasteRequest: this.pasteRequest })
    }.width('100%').height('100%')
  }
}
