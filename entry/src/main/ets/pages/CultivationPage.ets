/**
 * CultivationPage.ets（@Entry）
 * 养成计划：候选角色（角色列表）→ 勾选 + 目标等级 → 批量计算材料消耗 → 材料清单；
 * 计算结果可保存为持久化培养条目（多项目 + 材料勾选，对齐 Windows CultivationPage）。
 * 数据源：character/list（角色）+ batch_compute（材料）+ 本地计划库。
 */
import { CultivationDraftViewModel } from '../viewmodel/CultivationDraftViewModel';
import { CultivationDraftEditor } from '../components/CultivationDraftEditor';
import { CultivationService } from '../service/CultivationService';
import { CultivationDraft } from '../model/CultivationDraft';
import { CultivationFilterKind, CultivationFilterToken } from '../model/CultivationFilterToken';
import { CultivationFilterIndex } from '../service/CultivationFilterIndex';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { JsonDocument } from '../data/local/JsonDocument';
import { InventoryReviewDialog } from '../components/InventoryReviewDialog';
import { InventoryReview } from '../service/InventoryService';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { CultivationRepairPanel } from '../components/CultivationRepairPanel';
import { CultivationViewModel, CultivateTarget, InventoryMaterialView, CultivationRepairReview,
  CultivationPlanState } from '../viewmodel/CultivationViewModel';
import { CalItem } from '../model/Calculate';
import { CultivateEntry, CultivateEntryItem, CultivateProject } from '../data/repo/CultivationRepo';
import { CultivationResinPanel } from '../components/CultivationResinPanel';
import { AppBackButton } from '../components/AppBackButton';
import { PageHeader } from '../components/PageHeader';
import { PageBackdrop } from '../components/PageBackdrop';
import { NavIcon } from '../components/NavIcon';
import { BackpackArchive } from '../model/BackpackData';
import { MetaIcon } from '../components/MetaIcon';
import { WikiMetaService } from '../service/WikiMetaService';
import { AppButtonModifier, CardSurfaceModifier, SelectMaterialModifier, UiSurface, FieldSurfaceModifier, InsetSurfaceModifier } from '../common/UiSurface';
import { DesktopNavigation, SearchFocus } from '../common/DesktopNavigation';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { WikiLabel } from '../components/WikiDisplay';

@Component
export struct CultivationPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
  @Prop embedMode: boolean = false;
  @Prop @Watch('requestFind') findRequest: number = 0;
  private readonly findFocus: SearchFocus = new SearchFocus();
  private planFieldFocused: boolean = false;
  @State private composingSearch: boolean = false;
  @Prop @Watch('syncMaterialClock') routeVisible: boolean = true;
  @StorageProp('appForeground') @Watch('syncMaterialClock') foreground: boolean = true;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('currentUserId') @Watch('accountChanged') currentUserId: number = 0;
  @StorageLink('currentUid') @Watch('accountChanged') currentUid: string = '';
  @StorageLink('isLoggedIn') @Watch('accountChanged') isLoggedIn: boolean = false;
  @StorageProp('inventoryDataVersion') @Watch('stockChanged') stockSignal: number = 0;
  @StorageProp('cultivationDataVersion') @Watch('refreshSavedPlan') cultivationDataVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('preferencesRestored') restoredVersion: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('localeChanged') localeVersion: number = 0;
  @State @Watch('syncPlanRows') vm: CultivationViewModel = new CultivationViewModel();
  /** 目标等级输入（临时） */
  @State showDraft: boolean = false;
  @State draftVm: CultivationDraftViewModel = new CultivationDraftViewModel();
  @State private targetQuery: string = '';
  @State private selectedOnly: boolean = false;
  @State private includeWeapons: boolean = false;
  @State private targetCount: number = 0;
  @State private targetViewport: number = 400;
  private readonly targetSource: SimpleDataSource<CultivateTarget> = new SimpleDataSource<CultivateTarget>([]);
  private accountReload: number = -1;
  private accountRequest: number = 0;
  private pendingAccountReload: boolean = false;
  private rosterWatch: number = 0;
  private stopWatchingRoster: (() => void) | undefined = undefined;
  private pendingPlanRefresh: boolean = false;
  private pendingStockRefresh: boolean = false;
  private stockReading: boolean = false;
  @State showInventory: boolean = false;
  @State private showRepair: boolean = false;
  @State private showResin: boolean = false;
  @State private checkingExperience: boolean = false;
  private repairSummary: CultivationRepairReview | undefined = undefined;
  private applyRepair: boolean = false;
  private resolveRepair: ((accepted: boolean) => void) | undefined = undefined;
  @State private inventoryReading: boolean = false;
  @State editInventory: boolean = false;
  @State materialQuery: string = '';
  @State materialRowCount: number = 0;
  @State incompleteFirst: boolean = false;
  @State private missingOnly: boolean = false;
  @State private allCovered: boolean = false;
  @State private inventoryEditId: number = 0;
  @State private inventoryEditTitle: string = '';
  @State private inventoryEditNotice: ResourceStr = '';
  @State private inventoryEditToken: number = 0;
  private inventorySheetId: number = 0;
  private editRevision: number = -1;
  @State inventoryCountText: string = '';
  @State showCreateProject: boolean = false;
  private projectEditorToken: number = 0;
  private projectRestoreVersion: number = -1;
  @State projectName: string = '';
  @State projectOffsetIndex: number = 0;
  @State @Watch('onPlanFilterChanged') planSearch: string = '';
  @State showPlanFilters: boolean = false;
  @State @Watch('onPlanFilterChanged') planTokens: CultivationFilterToken[] = [];
  @State private planSuggestions: CultivationFilterToken[] = [];
  private planFilterIndex: CultivationFilterIndex | undefined = undefined;
  private applyingSuggestion: boolean = false;
  @State private matchingGoals: number = 0;
  @State private showGoalMaterials: boolean = true;
  private readonly planSource: SimpleDataSource<CultivateEntry> = new SimpleDataSource<CultivateEntry>([]);
  private readonly planScroller: Scroller = new Scroller();
  private planRowsRevision: number = -1;
  private visibleProject: number = 0;
  private goalListMounted: boolean = false;
  private inventorySource: SimpleDataSource<InventoryMaterialView> = new SimpleDataSource<InventoryMaterialView>([]);
  private readonly materialClock: AnnouncementClock = new AnnouncementClock((): void => this.syncMaterialClock());
  private attached: boolean = false;
  private review: number = 0;
  private editingProject: number = 0;
  /** 内容区宽 >=840 双栏（对齐 WikiAvatarPage 断点写法） */
  @State isWide: boolean = false;

  private canFind(): boolean {
    return this.attached && this.foreground && this.routeVisible && !this.composingSearch &&
      !this.showInventory && !this.showResin && !this.showCreateProject && !this.showDraft && !this.checkingExperience && !this.vm.loading;
  }

  private requestFind(): void {
    if (!this.canFind()) { return; }
    const plan: boolean = !this.planFieldFocused && this.vm.planEntries.length > 0 &&
      this.planTokens.length < CultivationFilterToken.LIMIT;
    this.findFocus.request((): void => {
      if (!this.canFind()) { return; }
      const visiblePlan: boolean = plan && this.vm.planEntries.length > 0 &&
        this.planTokens.length < CultivationFilterToken.LIMIT;
      try {
        this.getUIContext().getFocusController().requestFocus(visiblePlan ? 'cultivation-plan' : 'cultivation-candidates');
      } catch (_) { /* The page or search field was detached. */ }
    });
  }

  private onPlanKey(event: KeyEvent): void {
    if (!this.embedMode && this.canFind() && DesktopNavigation.isFind(event)) {
      this.requestFind();
      event.stopPropagation();
    }
  }

  private changeSearch(plan: boolean, text: string, preview?: PreviewText): void {
    this.composingSearch = (preview?.value.length ?? 0) > 0;
    if (this.composingSearch) { return; }
    if (plan) { this.planSearch = text; }
    else if (this.targetQuery !== text) { this.targetQuery = text; this.refreshTargetRows(); }
  }

  private escapeSearch(plan: boolean, event: KeyEvent): boolean {
    if (!this.canFind() || !DesktopNavigation.isEscape(event) || !(plan ? this.planSearch : this.targetQuery)) { return false; }
    this.findFocus.cancel();
    this.changeSearch(plan, '');
    event.stopPropagation();
    return true;
  }

  private preferencesRestored(): void {
    // Cancel the old owner before clearing its project. The scheduled load reads the restored choice.
    this.accountChanged();
    this.showCreateProject = false;
    this.vm.restorePlanPreferences();
  }

  private cancelAccountReload(): void {
    this.accountRequest++;
    if (this.accountReload >= 0) { clearTimeout(this.accountReload); }
    this.accountReload = -1;
  }

  /** Login, owner and UID may arrive separately. Read the settled selection once, only while visible. */
  private scheduleAccountReload(): void {
    if (!this.pendingAccountReload || this.accountReload >= 0 || !this.attached ||
      !this.routeVisible || !this.foreground || this.vm.switchingOwner()) { return; }
    const request: number = this.accountRequest;
    this.accountReload = setTimeout((): void => {
      if (!this.attached || request !== this.accountRequest || !this.pendingAccountReload) { return; }
      this.accountReload = -1;
      this.loadData();
    }, 0);
  }

  accountChanged(): void {
    this.cancelAccountReload();
    this.pendingAccountReload = this.attached;
    this.pendingPlanRefresh = false;
    this.pendingStockRefresh = false;
    this.materialClock.cancel();
    if (this.resolveRepair) { this.finishRepair(true); }
    this.checkingExperience = false;
    this.findFocus.cancel();
    this.composingSearch = false;
    this.review++;
    this.editingProject = 0;
    this.showCreateProject = false;
    this.projectName = '';
    this.showDraft = false;
    this.showInventory = false;
    this.inventoryReading = false;
    this.clearInventoryEdit();
    this.inventorySource.notifyDataReload([]);
    this.materialRowCount = 0;
    this.showResin = false;
    this.planRowsRevision = this.vm.planRevision;
    this.visibleProject = 0;
    this.planSource.notifyDataReload([]);
    this.matchingGoals = 0;
    this.draftVm.cancel();
    this.vm.invalidate();
    this.vm.clearCandidates();
    this.showGoalMaterials = true;
    this.targetQuery = ''; this.selectedOnly = false; this.includeWeapons = false;
    this.refreshTargetRows();
    this.scheduleAccountReload();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.rosterWatch++;
    this.pendingAccountReload = false;
    this.cancelAccountReload();
    this.stopWatchingRoster?.();
    this.stopWatchingRoster = undefined;
    this.pendingPlanRefresh = false;
    this.pendingStockRefresh = false;
    if (this.resolveRepair) { this.finishRepair(true); }
    this.checkingExperience = false;
    this.findFocus.cancel();
    this.materialClock.cancel();
    this.review++;
    this.editingProject = 0;
    this.draftVm.cancel();
    this.vm.invalidate();
    this.vm.clearCandidates();
    this.targetSource.notifyDataReload([]);
    this.targetCount = 0;
  }

  private acceptReview(review: number, projectId: number): boolean {
    if (!this.attached || this.review !== review || projectId <= 0 || projectId !== this.vm.currentProjectId) { return false; }
    this.review++;
    return true;
  }

  @Builder
  draftSheet() {
    CultivationDraftEditor({ vm: this.draftVm, uid: this.isLoggedIn ? this.currentUid : '',
      onClose: (): void => { this.showDraft = false; this.draftVm.cancel(); } })
  }

  private async editSelected(): Promise<void> {
    const uid: string = this.isLoggedIn ? this.currentUid : '';
    if (!this.attached || this.showDraft || this.draftVm.busy || this.vm.planLoading || !this.vm.canChoose(uid)) { return; }
    const ids: number[] = [];
    const equipment: Map<number, number> = new Map<number, number>();
    const project: number = this.vm.currentProjectId;
    const includeWeapons: boolean = this.includeWeapons && uid.length > 0;
    for (const target of this.vm.targets) {
      if (!target.selected) { continue; }
      ids.push(target.avatarId);
      if (includeWeapons) { equipment.set(target.avatarId, target.weaponId); }
    }
    if (ids.length === 0) { return; }
    this.showDraft = true;
    const current = (): boolean => this.attached && this.showDraft && this.vm.currentProjectId === project &&
      this.vm.canChoose(uid) && this.vm.selectionMatches(ids, equipment);
    await this.draftVm.selectedTargets(uid, ids, project, includeWeapons ? equipment : undefined,
      this.vm.showingCachedCandidates, current);
  }

  private editEntry(entry: CultivateEntry): void {
    this.showDraft = true; this.draftVm.edit(entry).then(() => {});
  }

  aboutToAppear(): void {
    this.attached = true;
    this.stopWatchingRoster?.();
    const watch: number = ++this.rosterWatch;
    this.stopWatchingRoster = this.vm.watchRoster((): void => {
      if (this.attached && this.rosterWatch === watch) { this.accountChanged(); }
    });
    this.refreshPlanVocabulary();
    this.loadData();
    this.syncPlanRows();
  }

  loadData(): void {
    if (!this.attached) { return; }
    if (!this.routeVisible || !this.foreground || this.vm.switchingOwner()) {
      this.pendingAccountReload = true;
      return;
    }
    this.cancelAccountReload();
    this.pendingAccountReload = false;
    this.pendingPlanRefresh = false;
    this.pendingStockRefresh = false;
    const request: number = this.accountRequest;
    const publish = (): void => {
      if (this.attached && request === this.accountRequest) { this.refreshTargetRows(); }
    };
    this.vm.load(this.isLoggedIn ? this.currentUid : '', publish).then(publish);
    publish();
    this.loadSavedPlan();
  }

  private loadSavedPlan(): void {
    if (!this.attached || this.pendingAccountReload) { return; }
    this.pendingPlanRefresh = false;
    const request: number = this.accountRequest;
    this.vm.loadPlan().then((): void => {
      if (request === this.accountRequest) { this.planReady(); }
    });
  }

  private refreshSavedPlan(): void {
    if (this.resolveRepair) { this.finishRepair(true); }
    if (!this.attached || this.pendingAccountReload) { return; }
    this.pendingPlanRefresh = true;
    this.flushPlanRefresh();
  }

  /** A busy write often reloads its own commit. Only read again for a version it did not cover. */
  private flushPlanRefresh(): void {
    if (!this.pendingPlanRefresh || this.pendingAccountReload || !this.attached || !this.foreground || !this.routeVisible ||
      this.accountReload >= 0 || this.vm.planBusy) { return; }
    this.pendingPlanRefresh = false;
    if (this.vm.planDataVersion !== this.cultivationDataVersion) { this.loadSavedPlan(); }
  }

  private stockChanged(): void {
    if (!this.attached || this.pendingAccountReload) { return; }
    this.pendingStockRefresh = true;
    this.flushStockRefresh();
  }

  private async flushStockRefresh(): Promise<void> {
    if (!this.pendingStockRefresh || this.pendingAccountReload || this.stockReading || !this.attached || !this.routeVisible || !this.foreground ||
      this.accountReload >= 0 || this.pendingPlanRefresh || this.vm.planBusy || this.vm.planLoading) { return; }
    this.pendingStockRefresh = false;
    if (!this.vm.hasNewStock()) { return; }
    const previous: number = this.vm.inventoryRevision;
    const request: number = this.accountRequest;
    const view: CultivationViewModel = this.vm;
    const current: () => boolean = (): boolean => this.attached && this.vm === view && this.routeVisible &&
      this.foreground && request === this.accountRequest && !this.pendingAccountReload &&
      !this.pendingPlanRefresh && this.accountReload < 0;
    this.stockReading = true;
    try {
      const changed: boolean = await view.refreshStock(current);
      if (current() && changed && this.showInventory && !this.updateVisibleStock(previous, true)) {
        // A deficit list can change order. An editable list only needs changed rows.
        this.refreshMaterials();
      }
    } finally {
      this.stockReading = false;
      if (this.attached && request === this.accountRequest && (!current() || view.planBusy || view.planLoading)) {
        this.pendingStockRefresh = true;
      }
      if (this.pendingStockRefresh) { this.flushStockRefresh(); }
    }
  }

  private localeChanged(): void {
    if (!this.attached) { return; }
    this.refreshPlanVocabulary();
    if (this.pendingAccountReload) { return; }
    const request: number = this.accountRequest;
    this.vm.refreshDisplay().then((): void => {
      if (request !== this.accountRequest) { return; }
      this.refreshTargetRows();
      this.planReady();
    });
  }

  private planReady(): void {
    if (!this.attached) { return; }
    this.syncMaterialClock();
    this.syncPlanRows();
    this.refreshMaterials();
  }

  private syncMaterialClock(): void {
    if (this.checkingExperience && (!this.routeVisible || !this.foreground)) {
      this.review++;
      this.checkingExperience = false;
      this.finishRepair(true);
    }
    if (this.pendingAccountReload) {
      this.materialClock.cancel();
      if (!this.routeVisible || !this.foreground) { this.cancelAccountReload(); }
      else { this.scheduleAccountReload(); }
      return;
    }
    if (this.pendingPlanRefresh) { this.flushPlanRefresh(); }
    if (this.pendingStockRefresh) { this.flushStockRefresh(); }
    if (!this.attached || !this.foreground || !this.routeVisible || this.vm.planEntries.length === 0) {
      this.materialClock.cancel();
      return;
    }
    const now: number = Date.now();
    if (this.vm.refreshMaterialRotation(now) && !this.editInventory) { this.refreshMaterials(); }
    this.materialClock.schedule(this.vm.nextMaterialChange(now));
  }

  private openTargetSource(url: string): void {
    this.getUIContext().getRouter().pushUrl({ url: url }).catch((error: Error): void => this.toast(error.message));
  }

  private targetSources(): MenuElement[] {
    return [
      { value: $r('app.string.ui_nav_wiki_avatar'), action: (): void => this.openTargetSource('pages/WikiAvatarPage') },
      { value: $r('app.string.ui_nav_wiki_weapon'), action: (): void => this.openTargetSource('pages/WikiWeaponPage') },
      { value: $r('app.string.ui_nav_character'), action: (): void => this.openTargetSource('pages/CharacterPage') },
    ];
  }

  toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1800 });
  }

  /** 材料今日是否可刷（周一四/二五/三六轮换，周日全开；对齐 Windows Material.IsItemOfToday） */
  isTodayItem(itemId: number): boolean {
    return this.vm.isTodayItem(itemId);
  }

  private selectOptions(labels: ResourceStr[]): SelectOption[] {
    return labels.map((label: ResourceStr): SelectOption => ({ value: label }));
  }

  private syncPlanRows(): void {
    if (this.pendingAccountReload) { return; }
    if (this.pendingPlanRefresh) { this.flushPlanRefresh(); }
    if (this.pendingStockRefresh) { this.flushStockRefresh(); }
    if (!this.attached || this.planRowsRevision === this.vm.planRevision) { return; }
    const project: number = this.vm.currentProjectId;
    const reset: boolean = this.visibleProject !== project;
    const changed: CultivateEntry | undefined = this.vm.changedPlanEntry;
    const single: boolean = !reset && this.planRowsRevision + 1 === this.vm.planRevision;
    this.visibleProject = project;
    this.planRowsRevision = this.vm.planRevision;
    if (single && changed !== undefined) {
      const index: number = this.planSource.getItems().findIndex((entry: CultivateEntry): boolean => entry.id === changed.id);
      if (index >= 0) { this.planSource.replaceAt(index, changed); }
      return;
    }
    this.replacePlanRows(reset);
  }

  private onPlanFilterChanged(): void {
    if (!this.attached || this.applyingSuggestion) { return; }
    this.planSuggestions = this.planFilterIndex?.suggest(this.planSearch, this.planTokens) ?? [];
    this.replacePlanRows(true);
  }

  private replacePlanRows(reset: boolean): void {
    const rows: CultivateEntry[] = this.filteredPlanEntries();
    this.matchingGoals = rows.length;
    this.planSource.notifyDataReload(rows);
    if (reset && rows.length > 0 && this.goalListMounted) {
      this.planScroller.scrollToIndex(0, false, ScrollAlign.START);
    }
  }

  private visibleEntry(entry: CultivateEntry): CultivateEntry | undefined {
    if (!this.attached || !this.routeVisible || !this.foreground || this.vm.planBusy || this.vm.planLoading ||
      entry.projectId !== this.vm.currentProjectId || this.planRowsRevision !== this.vm.planRevision) { return undefined; }
    return this.planSource.getItems().find((row: CultivateEntry): boolean => row.id === entry.id &&
      row.presentationRevision === entry.presentationRevision && entry.sameContent(row));
  }

  private actOnEntry(entry: CultivateEntry, edit: boolean): void {
    const current: CultivateEntry | undefined = this.visibleEntry(entry);
    if (current === undefined) { return; }
    if (edit) { this.editEntry(current); } else { this.confirmRemoveEntry(current); }
  }

  private toggleMaterial(entry: CultivateEntry, itemId: number): void {
    const current: CultivateEntry | undefined = this.visibleEntry(entry);
    if (current !== undefined) { this.vm.togglePlanItem(current, itemId).then((): void => this.syncPlanRows()); }
  }

  private planQualityLabels(): ResourceStr[] {
    return [$r('app.string.ui_model_intrinsic_item_quality_white'), $r('app.string.ui_model_intrinsic_item_quality_green'),
      $r('app.string.ui_model_intrinsic_item_quality_blue'), $r('app.string.ui_model_intrinsic_item_quality_purple'),
      $r('app.string.ui_model_intrinsic_item_quality_orange'), $r('app.string.ui_model_intrinsic_item_quality_red')];
  }

  private planVisionLabels(): ResourceStr[] {
    return [$r('app.string.ui_model_intrinsic_element_name_fire'), $r('app.string.ui_model_intrinsic_element_name_water'),
      $r('app.string.ui_model_intrinsic_element_name_elec'), $r('app.string.ui_model_intrinsic_element_name_grass'),
      $r('app.string.ui_model_intrinsic_element_name_ice'), $r('app.string.ui_model_intrinsic_element_name_wind'),
      $r('app.string.ui_model_intrinsic_element_name_rock')];
  }

  private planTokenLabel(token: CultivationFilterToken): ResourceStr {
    switch (token.kind) {
      case CultivationFilterKind.Target:
        return token.value === '1' ? $r('app.string.ui_gacha_pivot_avatar') : $r('app.string.ui_backpack_category_weapon');
      case CultivationFilterKind.Quality:
        return this.planQualityLabels()[CultivationFilterToken.options(token.kind).indexOf(token.value)] ?? token.value;
      case CultivationFilterKind.Weapon:
        return WikiLabel.display(WikiMetaService.weaponTypeName(Number(token.value)));
      case CultivationFilterKind.Element:
        return this.planVisionLabels()[CultivationFilterToken.options(token.kind).indexOf(token.value)] ?? token.value;
      default:
        return token.value;
    }
  }

  private refreshPlanVocabulary(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.planFilterIndex = new CultivationFilterIndex((token: CultivationFilterToken): string => {
      const label: ResourceStr = this.planTokenLabel(token);
      if (typeof label === 'string') { return label; }
      try { return context?.resourceManager.getStringSync(label.id) ?? ''; }
      catch (_) { return ''; }
    });
    this.planSuggestions = this.planFilterIndex.suggest(this.planSearch, this.planTokens);
  }

  private suggestionGroup(kind: CultivationFilterKind): Resource {
    if (kind === CultivationFilterKind.Target) { return $r('app.string.cultivate_plan_type'); }
    if (kind === CultivationFilterKind.Quality) { return $r('app.string.ui_backpack_sort_quality'); }
    if (kind === CultivationFilterKind.Element) { return $r('app.string.cultivate_plan_element'); }
    return $r('app.string.cultivate_plan_weapon_type');
  }

  private chooseSuggestion(token: CultivationFilterToken): void {
    if (!this.attached || !this.routeVisible || !this.foreground || this.composingSearch ||
      this.planTokens.length >= CultivationFilterToken.LIMIT || this.hasPlanToken(token) ||
      !this.planSuggestions.some((item: CultivationFilterToken): boolean => item === token)) { return; }
    // The draft already consumes a slot. Replace it without filtering the entire project twice.
    this.applyingSuggestion = true;
    this.planSearch = '';
    this.planTokens = this.planTokens.concat([token]);
    this.applyingSuggestion = false;
    this.onPlanFilterChanged();
  }

  private ownsProjectEditor(token: number): boolean {
    return this.attached && this.foreground && this.routeVisible && this.showCreateProject &&
      token === this.projectEditorToken && this.projectRestoreVersion === this.vm.planRestoreVersion;
  }

  private async createProject(token: number): Promise<void> {
    if (!this.ownsProjectEditor(token)) { return; }
    const offset: number = GameCalendarRules.OFFSET_HOURS[this.projectOffsetIndex];
    const saved: boolean = await this.vm.createProject(this.projectName, offset, this.projectRestoreVersion);
    if (!this.ownsProjectEditor(token)) { return; }
    if (saved) {
      this.showCreateProject = false;
      this.planReady();
    }
    this.toast(this.vm.planMessage);
  }

  @Builder
  resinSheet() {
    CultivationResinPanel({ vm: this.vm })
  }

  @Builder
  header() {
    PageHeader({ title: $r('app.string.ui_nav_cultivation'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp }) {
      Row({ space: 6 }) {
        Button($r('app.string.cultivate_add_target'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .fontSize(13).height(44).enabled(!this.vm.planBusy)
          .hoverEffect(HoverEffect.Highlight).bindMenu(this.targetSources(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
        Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .fontSize(13).height(44)
          .enabled(!this.vm.planBusy && !this.vm.loading).hoverEffect(HoverEffect.Highlight).onClick(() => this.loadData())
      }
    }
  }

  private refreshTargetRows(): void {
    if (!this.attached) { return; }
    const rows: CultivateTarget[] = this.vm.filteredTargets(this.targetQuery, this.selectedOnly);
    this.targetSource.notifyDataReload(rows);
    this.targetCount = rows.length;
  }

  private chooseTarget(target: CultivateTarget): void {
    if (!this.attached || this.showDraft || this.draftVm.busy ||
      !this.targetSource.getItems().some((item: CultivateTarget): boolean =>
        item.avatarId === target.avatarId && item.roster === target.roster)) { return; }
    if (this.vm.toggleCandidate(target.avatarId, target.roster)) { this.refreshTargetRows(); }
  }

  @Builder
  targetRow(target: CultivateTarget) {
    Row({ space: 10 }) {
      if (target.icon.length > 0) {
        MetaIcon({ category: 'AvatarIcon', name: target.icon, iconSize: 48, circular: true,
          previewOnly: true, passive: true })
      } else {
        Text(target.name.length > 0 ? target.name.substring(0, 1) : '◇')
          .width(48).height(48).textAlign(TextAlign.Center)
          .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
          .borderRadius(24).backgroundColor($r('app.color.app_primary_bg'))
      }
      Column({ space: 3 }) {
        Text(target.name || `#${target.avatarId}`)
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text() {
          Span(`Lv.${target.level}`)
          if (!target.offline && target.constellation >= 0 && target.constellation <= 6) {
            Span(`  ·  C${target.constellation}`)
          }
          if (target.friendship > 0 && target.friendship <= 10) {
            Span('  ·  ')
            Span($r('app.string.cultivate_friendship', target.friendship))
          }
        }.fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        if (target.weaponId > 0) {
          Row({ space: 4 }) {
            if (target.weaponIcon.length > 0) {
              MetaIcon({ category: 'EquipIcon', name: target.weaponIcon, iconSize: 22,
                previewOnly: true, passive: true })
            }
            Text() {
              Span(target.weaponName || `#${target.weaponId}`)
              if (target.weaponLevel > 0) { Span(`  Lv.${target.weaponLevel}`) }
              if (target.refinement >= 1 && target.refinement <= 5) { Span(`  R${target.refinement}`) }
            }.fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          }.width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(target.selected ? '✓' : '○')
        .fontSize(20).fontWeight(FontWeight.Medium)
        .fontColor(target.selected ? $r('app.color.app_primary_text') : $r('app.color.text_secondary'))
        .accessibilityLevel('no')
    }
    .width('100%').padding(10)
    .attributeModifier(new InsetSurfaceModifier(target.selected))
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityGroup(true).accessibilitySelected(target.selected)
    .onClick((): void => this.chooseTarget(target))
  }

  @Builder
  materialRow(item: CalItem) {
    Row({ space: 8 }) {
      Text(item.name.length > 0 ? item.name.substring(0, 1) : '◇')
        .fontSize(13)
        .width(30)
        .height(44)
        .textAlign(TextAlign.Center)
        .borderRadius(8)
        .backgroundColor($r('app.color.app_primary_bg'))
      Text(item.name)
        .fontSize(12)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(`× ${item.num}`)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.app_primary_text'))
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }

  /** 结果区附加：保存到养成计划（对齐 Windows 条目持久化） */
  @Builder
  savePlanBar() {
    if (this.vm.result !== undefined && this.vm.result.overallConsume.length > 0) {
      Button(this.vm.planBusy ? '保存中...' : '保存计算结果到养成计划', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .width('100%')
        .height(44)
        .fontSize(14)
        .borderRadius(10)
        .onClick(() => {
          this.vm.saveResultToPlan().then((ok: boolean) => {
            if (ok) { this.syncPlanRows(); }
            this.toast(ok ? this.vm.message : (this.vm.message.length > 0 ? this.vm.message : '保存失败'));
          });
        })
    }
  }

  private openProjectEditor(): void {
    if (!this.attached || !this.routeVisible || !this.foreground || this.showCreateProject ||
      this.vm.planLoading || this.vm.planBusy) { return; }
    this.projectEditorToken++;
    this.projectRestoreVersion = this.vm.planRestoreVersion;
    this.projectName = '';
    this.projectOffsetIndex = 0;
    this.showCreateProject = true;
  }

  @Builder
  projectChoices() {
    Row({ space: 6 }) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.vm.projects, (p: CultivateProject) => {
            Text(p.name)
              .fontSize(12)
              .fontColor(this.vm.currentProjectId === p.id ? $r('app.color.on_accent') : $r('app.color.text_primary'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.vm.currentProjectId === p.id
                ? $r('app.color.app_primary') : $r('app.color.card_inner_tint'))
              .border({ width: 1, color: this.vm.currentProjectId === p.id
                ? $r('app.color.app_primary') : $r('app.color.divider') })
              .constraintSize({ minWidth: 48, minHeight: 44, maxWidth: 215 })
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
              .accessibilitySelected(this.vm.currentProjectId === p.id).focusable(true)
              .enabled(!this.vm.planBusy)
              .hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                this.review++;
                this.vm.selectProject(p.id, p.restoreVersion).then((): void => this.planReady());
              })
          }, (p: CultivateProject) => `proj_${p.restoreVersion}_${p.id}_${p.name}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .fadingEdge(true, UiSurface.scrollEdge(true, this.surfaceMode, this.surfaceLevel))
      .layoutWeight(1)
      Text('＋')
        .fontSize(19)
        .fontColor($r('app.color.app_primary_text'))
        .width(44).focusable(true)
        .height(44)
        .textAlign(TextAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.app_primary_bg'))
        .enabled(!this.vm.planBusy && !this.vm.planLoading)
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.cultivate_plan_new'))
        .accessibilityLevel('yes')
        .onClick((): void => this.openProjectEditor())
      if (this.vm.currentProjectId > 0) {
        NavIcon({ name: 'Delete', iconSize: 16, symbolColor: $r('app.color.danger') })
          .width(44).focusable(true)
          .height(44)
          .borderRadius(15)
          .backgroundColor($r('app.color.card_inner_tint'))
          .enabled(!this.vm.planBusy && !this.vm.planLoading)
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.cultivate_plan_remove'))
          .accessibilityLevel('yes')
          .onClick(() => {
            this.confirmDeleteProject();
          })
      }
    }
    .width('100%')
  }

  /** The create sheet stays attached to the same host when the first project is saved. */
  @Builder
  projectBar() {
    Column() {
      if (this.vm.projects.length > 0) {
        this.projectChoices()
      } else if (this.vm.planState === CultivationPlanState.NoProjects) {
        Column({ space: 10 }) {
          Text($r('app.string.cultivate_first_title'))
            .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text($r('app.string.cultivate_first_hint'))
            .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          Button($r('app.string.cultivate_plan_new'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .width('100%').constraintSize({ minHeight: 44 }).labelStyle({ maxLines: 2, minFontSize: 12, maxFontSize: 15 })
            .enabled(!this.vm.planBusy && !this.vm.planLoading).hoverEffect(HoverEffect.Highlight)
            .onClick((): void => this.openProjectEditor())
        }.width('100%').alignItems(HorizontalAlign.Start).padding(14)
          .attributeModifier(new InsetSurfaceModifier())
      }
    }
    .width('100%')
    .bindSheet($$this.showCreateProject, this.createProjectSheet(), { height: '65%', showClose: true,
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel), preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 480 : undefined,
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  createProjectSheet() {
    this.projectFields(this.projectEditorToken)
  }

  @Builder
  projectFields(token: number) {
    Scroll() {
      Column({ space: 14 }) {
        Text($r('app.string.cultivate_plan_new')).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
        TextInput({ text: this.projectName, placeholder: $r('app.string.cultivate_plan_name') })
          .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).maxLength(80)
          .onChange((value: string): void => { if (this.ownsProjectEditor(token)) { this.projectName = value; } })
        Text($r('app.string.ui_server_time_zone')).fontSize(13).fontColor($r('app.color.text_secondary'))
        Select(this.selectOptions(GameCalendarRules.OFFSET_HOURS.map((offset: number): string => GameCalendarRules.offsetLabel(offset))))
          .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .selected(this.projectOffsetIndex).value(GameCalendarRules.offsetLabel(GameCalendarRules.OFFSET_HOURS[this.projectOffsetIndex]))
          .width('100%').onSelect((index: number): void => {
            if (this.ownsProjectEditor(token)) { this.projectOffsetIndex = index; }
          })
        Button($r('app.string.ui_setting_create_desktop_shortcut_action'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width('100%').height(44)
          .enabled(this.projectName.trim().length > 0 && !this.vm.planBusy)
          .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.createProject(token); })
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  private confirmDeleteProject(): void {
    const projectId: number = this.vm.currentProjectId;
    const version: number = this.vm.planRestoreVersion;
    const review: number = ++this.review;
    this.getUIContext().showAlertDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: $r('app.string.cultivate_plan_delete'), message: $r('app.string.cultivate_plan_delete_note'),
      primaryButton: { value: $r('app.string.common_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.ui_account_insights_delete'), action: (): void => {
        if (!this.acceptReview(review, projectId)) { return; }
        this.vm.deleteCurrentProject(projectId, version).then((message: string) => this.finishPlanAction(message));
      } }
    });
  }

  private confirmRemoveEntry(entry: CultivateEntry): void {
    const review: number = ++this.review;
    this.getUIContext().showAlertDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: $r('app.string.cultivate_plan_delete_entry'),
      message: $r('app.string.cultivate_plan_delete_prompt', this.vm.entryName(entry)),
      primaryButton: { value: $r('app.string.common_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.ui_account_insights_delete'), action: (): void => {
        if (!this.acceptReview(review, entry.projectId)) { return; }
        this.vm.removeEntry(entry).then((message: string) => this.finishPlanAction(message));
      } }
    });
  }

  /** 条目内单个材料行（点击切换已备齐；已备齐划线置灰） */
  @Builder
  planItemRow(entry: CultivateEntry, item: CultivateEntryItem) {
    Row({ space: 8 }) {
      Text(item.finished ? '✓' : '○')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(item.finished ? $r('app.color.success_text') : $r('app.color.text_secondary'))
        .width(24)
      MetaIcon({ category: 'ItemIcon', name: item.icon, iconSize: 30, passive: true, previewOnly: true })
      Text(this.vm.materialName(item))
        .fontSize(13)
        .fontColor(item.finished ? $r('app.color.text_secondary') : $r('app.color.text_primary'))
        .decoration({ type: item.finished ? TextDecorationType.LineThrough : TextDecorationType.None })
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.isTodayItem(item.itemId)) {
        Text($r('app.string.ui_travelers_diary_today'))
          .fontSize(9)
          .fontColor($r('app.color.notice_text'))
          .backgroundColor($r('app.color.notice_bg'))
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(6)
      }
      Text(`× ${item.count}`)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(item.finished ? $r('app.color.text_secondary') : $r('app.color.app_primary_text'))
    }
    .width('100%').constraintSize({ minHeight: 44 })
    .padding({ top: 5, bottom: 5 })
    .enabled(!this.vm.planBusy && !this.vm.planLoading)
    .hoverEffect(HoverEffect.Highlight)
    .focusable(true).accessibilityGroup(true)
    .accessibilityText(item.finished ?
      $r('app.string.cultivate_plan_ready_item', this.vm.materialName(item), item.count) :
      $r('app.string.cultivate_plan_missing_item', this.vm.materialName(item), item.count))
    .accessibilityDescription($r('app.string.cultivate_plan_tap_item'))
    .onClick((): void => this.toggleMaterial(entry, item.id))
  }

  @Builder
  planProgress(entry: CultivateEntry) {
    Flex({ wrap: FlexWrap.Wrap }) {
      if (this.vm.entryRotation(entry) >= 0) {
        Text($r('app.string.ui_cultivation_available_today'))
          .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
          .margin({ right: 10, bottom: 3 })
      }
      if (this.vm.entryProgress(entry).levels.length > 0) {
        Text() {
          Span(this.vm.entryProgress(entry).levels)
          if (this.vm.entryProgress(entry).promoteOnly) {
            Span(' · ')
            Span($r('app.string.ui_cultivation_promote_only'))
          }
        }
        .fontSize(12).fontColor($r('app.color.text_primary'))
        .margin({ right: 10, bottom: 3 })
      }
      ForEach(this.vm.entryProgress(entry).talents, (talent: string) => {
        Text(talent).fontSize(12).fontColor($r('app.color.text_primary'))
          .margin({ right: 10, bottom: 3 })
      }, (talent: string): string => talent)
      if (!this.vm.entryProgress(entry).hasDetails) {
        Text($r('app.string.ui_cultivation_levels_unavailable'))
          .fontSize(11).fontColor($r('app.color.text_secondary'))
      }
    }
    .width('100%')
  }

  /** 单个培养条目卡（角色或武器、进度、材料勾选清单） */
  @Builder
  planEntryCard(entry: CultivateEntry) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (entry.icon.length > 0) {
            if (entry.icon.startsWith('http')) {
              Image(entry.icon)
                .width(40)
                .height(40)
                .objectFit(ImageFit.Cover)
                .borderRadius(20)
            } else {
              MetaIcon({ category: entry.avatarId >= 10000000 ? 'AvatarIcon' : 'EquipIcon', name: entry.icon, iconSize: 40 })
                .borderRadius(20)
                .clip(true)
            }
          } else if (WikiMetaService.iconOfAvatar(entry.avatarId).length > 0) {
            MetaIcon({ category: 'AvatarIcon', name: WikiMetaService.iconOfAvatar(entry.avatarId), iconSize: 40 })
              .borderRadius(20)
              .clip(true)
          } else {
            Text(entry.name.length > 0 ? entry.name.substring(0, 1) : '◇')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_accent'))
              .width(40)
              .height(40)
              .textAlign(TextAlign.Center)
              .borderRadius(20)
              .backgroundColor($r('app.color.app_primary'))
          }
        }
        Column({ space: 2 }) {
          Text(this.vm.entryName(entry))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          if (entry.items.length > 0) {
            Text($r('app.string.ui_cultivation_materials_ready', `${entry.finishedCount()}/${entry.items.length}`))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button($r('app.string.ui_action_edit'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).fontSize(12)
          .constraintSize({ maxWidth: '26%' }).labelStyle({ minFontSize: 11, maxFontSize: 13, maxLines: 2 })
          .enabled(!this.vm.planBusy && !this.vm.planLoading)
          .hoverEffect(HoverEffect.Highlight).onClick((): void => this.actOnEntry(entry, true))
        Button($r('app.string.ui_account_insights_delete'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).fontSize(12).fontColor($r('app.color.danger_text'))
          .constraintSize({ maxWidth: '28%' }).labelStyle({ minFontSize: 11, maxFontSize: 13, maxLines: 2 })
          .enabled(!this.vm.planBusy && !this.vm.planLoading)
          .hoverEffect(HoverEffect.Highlight)
          .onClick((): void => this.actOnEntry(entry, false))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      this.planProgress(entry)
      if (this.showGoalMaterials && entry.items.length > 0) {
        Divider().color($r('app.color.divider'))
        ForEach(entry.items, (item: CultivateEntryItem) => {
          this.planItemRow(entry, item)
        }, (item: CultivateEntryItem): string =>
          `pe_${item.id}_${item.itemId}_${item.count}_${item.finished}_${this.isTodayItem(item.itemId)}_${this.vm.materialName(item)}`)
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  @Builder
  resinButton() {
    Button(this.vm.resinStats?.incomplete ? $r('app.string.cultivate_resin_partial') :
      (this.vm.resinStats?.totalResin ?? 0) > 0 ?
      $r('app.string.cultivate_resin_short', this.vm.resinStats?.totalResin ?? 0) :
      $r('app.string.cultivate_resin_title'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .height(44).margin({ right: 6, bottom: 4 })
      .labelStyle({ minFontSize: 11, maxFontSize: 13, maxLines: 2 })
      .accessibilityDescription($r('app.string.cultivate_resin_title'))
      .enabled(!this.vm.planBusy && !this.vm.planLoading && this.vm.resinStats !== undefined)
      .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.showResin = true; })
      .bindSheet($$this.showResin, this.resinSheet(), {
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
        width: this.isWide ? 560 : undefined, height: '84%', showClose: true, dragBar: true,
        title: { title: $r('app.string.cultivate_resin_title') },
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  private ownsInventoryRead(review: number, projectId: number): boolean {
    return this.attached && this.showInventory && this.editInventory && this.editingProject === projectId &&
      this.review === review && projectId > 0 && this.vm.currentProjectId === projectId;
  }

  private async confirmInventory(summary: InventoryReview): Promise<boolean> {
    return InventoryReviewDialog.show(this.getUIContext(), summary);
  }

  private async importInventoryFile(): Promise<void> {
    if (this.inventoryReading || this.vm.planBusy || this.vm.planLoading) { return; }
    const projectId: number = this.vm.currentProjectId;
    const version: number = this.vm.inventoryRevision;
    const review: number = ++this.review;
    const current = (): boolean => this.ownsInventoryRead(review, projectId) && version === this.vm.inventoryRevision;
    if (!current()) { return; }
    this.inventoryReading = true;
    if (this.inventoryEditId > 0) { this.inventoryEditToken++; }
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (context === undefined) { throw new Error('页面尚未就绪'); }
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['JSON|.json'];
      const files: string[] = await documentPicker.select(options);
      if (files.length !== 1 || !current()) { return; }
      const text: string = await JsonDocument.read(files[0], 16 * 1024 * 1024, current);
      if (!current()) { return; }
      const message: string = await this.vm.importInventoryText(projectId, text,
        (summary: InventoryReview): Promise<boolean> => this.confirmInventory(summary), current);
      if (this.ownsInventoryRead(review, projectId)) { this.finishPlanAction(message); }
    } catch (e) { if (current()) { this.toast((e as Error).message); } }
    finally {
      if (this.attached && review === this.review) {
        this.inventoryReading = false;
        this.review++;
      }
    }
  }

  private openMaterialSheet(editable: boolean): void {
    this.inventorySheetId = ++this.review;
    this.inventoryReading = false;
    this.editingProject = this.vm.currentProjectId;
    this.editInventory = editable;
    this.missingOnly = false;
    this.materialQuery = '';
    this.clearInventoryEdit();
    this.showInventory = true;
    this.refreshMaterials();
  }

  private clearInventoryEdit(): void {
    this.inventoryEditId = 0;
    this.inventoryEditNotice = '';
    this.inventoryEditTitle = '';
    this.inventoryCountText = '';
    this.editRevision = -1;
  }

  private changeMaterialQuery(sheet: number, value: string, preview?: PreviewText): void {
    if (!this.attached || !this.showInventory || sheet !== this.inventorySheetId ||
      (preview?.value.length ?? 0) > 0 || value === this.materialQuery) { return; }
    this.materialQuery = value;
    this.refreshMaterials();
  }

  private changeGapFilter(only: boolean, checked: boolean): void {
    if (!this.attached || !this.showInventory || this.editInventory ||
      this.editingProject !== this.vm.currentProjectId || checked === (only ? this.missingOnly : this.incompleteFirst)) { return; }
    if (only) { this.missingOnly = checked; } else { this.incompleteFirst = checked; }
    this.refreshMaterials();
  }

  private refreshMaterials(): void {
    if (!this.attached || !this.showInventory) { return; }
    if (!this.editInventory && this.editingProject !== this.vm.currentProjectId) {
      this.editingProject = this.vm.currentProjectId;
      this.materialQuery = '';
      this.missingOnly = false;
    }
    const rows: InventoryMaterialView[] = this.vm.filteredMaterials(this.materialQuery, this.editInventory,
      this.incompleteFirst, this.missingOnly);
    this.allCovered = !this.editInventory && this.missingOnly && !this.materialQuery.trim().length &&
      rows.length === 0 && this.vm.inventoryRows.some((row: InventoryMaterialView): boolean => row.planned > 0);
    if (this.inventoryEditId > 0 && (this.editRevision !== this.vm.inventoryRevision ||
      this.editingProject !== this.vm.currentProjectId ||
      !rows.some((row: InventoryMaterialView): boolean => row.itemId === this.inventoryEditId))) {
      this.clearInventoryEdit();
    }
    this.materialRowCount = rows.length;
    this.inventorySource.notifyDataReload(rows);
  }

  private finishPlanAction(message: string): void {
    if (!this.attached || !message) { return; }
    this.planReady();
    this.toast(message);
  }

  private canEditInventory(sheet: number, revision: number): boolean {
    return this.attached && this.foreground && this.routeVisible && this.showInventory && this.editInventory &&
      this.inventorySheetId === sheet && this.editingProject > 0 && this.editingProject === this.vm.currentProjectId &&
      revision === this.vm.inventoryRevision && this.vm.planDataVersion === this.cultivationDataVersion &&
      this.vm.materialLabelVersion === this.localeVersion && this.vm.planState !== CultivationPlanState.Failed &&
      !this.vm.planBusy && !this.vm.planLoading && !this.inventoryReading;
  }

  private beginInventoryEdit(row: InventoryMaterialView, sheet: number, revision: number): void {
    if (!this.canEditInventory(sheet, revision) || !this.inventorySource.getItems().includes(row) ||
      !this.vm.inventoryRows.includes(row)) { return; }
    this.editRevision = revision;
    this.inventoryEditNotice = '';
    this.inventoryEditId = row.itemId;
    this.inventoryEditTitle = row.editTitle;
    this.inventoryCountText = row.known ? String(row.current) : '';
    this.inventoryEditToken++;
  }

  /** A newly mounted field has a new owner even when the same material was selected again. */
  private ownsInventoryEdit(token: number): boolean {
    return this.inventoryEditId > 0 && this.inventoryEditToken === token &&
      this.canEditInventory(this.inventorySheetId, this.editRevision);
  }

  private changeInventoryCount(token: number, value: string): void {
    if (this.ownsInventoryEdit(token)) { this.inventoryCountText = value; }
  }

  /** Inventory editing filters by name or ID and orders by ID, so changing quantities cannot move a row. */
  private updateVisibleStock(previous: number, external: boolean = false): boolean {
    const changes: Map<number, InventoryMaterialView> | undefined = this.vm.changedStock;
    if (!this.editInventory || this.editingProject !== this.vm.currentProjectId ||
      this.vm.inventoryRevision !== previous + 1 || changes === undefined) { return false; }
    const visible: InventoryMaterialView[] = this.inventorySource.getItems();
    if (external && this.inventoryEditId > 0 && this.editRevision === previous) {
      const before: InventoryMaterialView | undefined =
        visible.find((row: InventoryMaterialView): boolean => row.itemId === this.inventoryEditId);
      const after: InventoryMaterialView | undefined = changes.get(this.inventoryEditId);
      if (before && (!after || (before.known === after.known && before.current === after.current))) {
        this.editRevision = this.vm.inventoryRevision;
      } else {
        const draft: string = this.inventoryCountText.trim();
        const title: string = this.inventoryEditTitle;
        this.clearInventoryEdit();
        if (/^\d{1,10}$/.test(draft) && before && (!before.known || draft !== String(before.current))) {
          this.inventoryEditNotice = $r('app.string.inventory_edit_superseded', title, draft);
        }
      }
    } else if (!external || this.inventoryEditId > 0) { this.clearInventoryEdit(); }
    for (let i: number = 0; i < visible.length; i++) {
      const next: InventoryMaterialView | undefined = changes.get(visible[i].itemId);
      if (next !== undefined && next !== visible[i]) { this.inventorySource.replaceAt(i, next); }
    }
    return true;
  }

  private inventorySaveText(title: string, saved: number, latest: number | undefined): string {
    const written: string = `✓ ${title} × ${saved}`;
    if (latest === saved) { return written; }
    const fallback: string = `${written} → ${latest ?? '?'}`;
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (context === undefined) { return fallback; }
      if (latest === undefined) {
        return context.resourceManager.getStringSync($r('app.string.inventory_save_cleared').id, title, String(saved));
      }
      return context.resourceManager.getStringSync($r('app.string.inventory_save_changed').id,
        title, String(saved), String(latest));
    } catch (_) { return fallback; }
  }

  private async saveInventoryCount(token: number): Promise<void> {
    if (!this.ownsInventoryEdit(token)) { return; }
    const quantity: string = this.inventoryCountText.trim();
    if (!/^\d+$/.test(quantity) || Number(quantity) > 4294967295) {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (context) { this.toast(context.resourceManager.getStringSync($r('app.string.stock_count_invalid').id)); }
      return;
    }
    const sheet: number = this.inventorySheetId;
    const previous: number = this.editRevision;
    const title: string = this.inventoryEditTitle;
    const count: number = Number(quantity);
    const message: string = await this.vm.setInventoryCount(this.editingProject, this.inventoryEditId, count,
      (current: number | undefined): string => this.inventorySaveText(title, count, current));
    if (this.pendingStockRefresh) { this.flushStockRefresh(); }
    if (!this.attached || !message) { return; }
    if (this.showInventory && this.inventorySheetId === sheet && this.inventoryEditToken === token) {
      if (this.updateVisibleStock(previous)) { this.toast(message); }
      else { this.finishPlanAction(message); }
    } else { this.planReady(); }
  }

  private repairMessage(updated: number): string {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context === undefined) { return ''; }
    return updated > 0 ? context.resourceManager.getStringSync($r('app.string.cultivate_repair_added').id, updated) :
      context.resourceManager.getStringSync($r('app.string.cultivate_repair_none').id);
  }

  private confirmRepair(summary: CultivationRepairReview): Promise<boolean> {
    if (!this.attached || !this.routeVisible || !this.foreground || this.resolveRepair || summary.rows.length === 0) {
      return Promise.resolve(false);
    }
    this.repairSummary = summary;
    this.applyRepair = false;
    return new Promise<boolean>((resolve: (accepted: boolean) => void): void => {
      this.resolveRepair = resolve;
      this.showRepair = true;
    });
  }

  private chooseRepair(summary: CultivationRepairReview, accepted: boolean): void {
    if (!this.showRepair || !this.resolveRepair || summary !== this.repairSummary) { return; }
    this.applyRepair = accepted;
    this.showRepair = false;
  }

  /** Only an explicit tap followed by dismissal of the current sheet may authorize the transaction. */
  private finishRepair(cancelled: boolean = false): void {
    const resolve: ((accepted: boolean) => void) | undefined = this.resolveRepair;
    const accepted: boolean = !cancelled && this.applyRepair && this.attached && this.routeVisible && this.foreground;
    this.resolveRepair = undefined;
    this.repairSummary = undefined;
    this.showRepair = false;
    this.applyRepair = false;
    resolve?.(accepted);
  }

  private async checkExperience(): Promise<void> {
    const id: number = this.vm.currentProjectId;
    if (!this.attached || !this.routeVisible || !this.foreground || id <= 0 || this.showDraft || this.showInventory ||
      this.showCreateProject || this.showResin || this.checkingExperience || !this.vm.canCheckExperience || this.vm.planBusy || this.vm.planLoading) {
      return;
    }
    this.findFocus.cancel();
    const review: number = ++this.review;
    const current = (): boolean => this.attached && this.routeVisible && this.foreground &&
      this.review === review && this.vm.currentProjectId === id;
    this.checkingExperience = true;
    try {
      const message: string = await this.vm.repairLegacyExperience(id,
        (summary: CultivationRepairReview): Promise<boolean> =>
          current() ? this.confirmRepair(summary) : Promise.resolve(false), current,
        (updated: number): string => this.repairMessage(updated));
      if (current() && message) { this.finishPlanAction(message); }
    } catch (error) {
      if (current()) { this.toast((error as Error).message); }
    } finally {
      if (this.review === review) { this.checkingExperience = false; }
      if (this.pendingPlanRefresh) { this.flushPlanRefresh(); }
    }
  }

  @Builder
  repairSheet() {
    if (this.repairSummary !== undefined) {
      CultivationRepairPanel({ summary: this.repairSummary,
        decide: (summary: CultivationRepairReview, accepted: boolean): void => this.chooseRepair(summary, accepted) })
    }
  }

  @Builder
  inventorySection() {
    Flex({ wrap: FlexWrap.Wrap }) {
      Button($r('app.string.ui_cultivation_material_statistics'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
        .enabled(this.vm.currentProjectId > 0 && !this.vm.planLoading && !this.vm.planBusy)
        .hoverEffect(HoverEffect.Highlight).onClick(() => this.openMaterialSheet(false))
      Button($r('app.string.cultivate_manage_stock'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
        .enabled(this.vm.currentProjectId > 0 && !this.vm.planLoading && !this.vm.planBusy)
        .hoverEffect(HoverEffect.Highlight).onClick(() => this.openMaterialSheet(true))
      if (this.vm.planEntries.length > 0) { this.resinButton() }
      if (this.vm.canCheckExperience) {
        Button($r('app.string.cultivate_repair_open'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).labelStyle({ maxLines: 2, minFontSize: 11, maxFontSize: 13 })
          .margin({ right: 6, bottom: 4 })
          .enabled(!this.checkingExperience && !this.vm.planBusy && !this.vm.planLoading)
          .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.checkExperience(); })
      }
      if (this.isLoggedIn && this.vm.planEntries.length > 0) {
        Button($r('app.string.ui_character_sync'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .fontSize(12).height(44).margin({ bottom: 4 })
          .enabled(this.currentUid.length > 0 && !this.vm.planLoading && !this.vm.planBusy)
          .hoverEffect(HoverEffect.Highlight).onClick(() => this.vm.syncProjectProgress().then((message: string) => this.finishPlanAction(message)))
      }
    }
    .width('100%')
    .bindSheet($$this.showInventory, this.materialSheet(), {
      preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
      width: this.isWide ? 680 : undefined, height: '85%', showClose: true, dragBar: true,
      title: { title: this.editInventory ? $r('app.string.stock_title') : $r('app.string.ui_cultivation_material_statistics') },
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel), blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  private materialBorder(quality: number): Resource {
    if (quality >= 5) { return $r('app.color.five_star'); }
    if (quality === 4) { return $r('app.color.four_star'); }
    if (quality === 3) { return $r('app.color.three_star'); }
    return $r('app.color.divider');
  }

  @Builder
  inventoryMaterialRow(row: InventoryMaterialView, sheet: number) {
    Row({ space: 10 }) {
      MetaIcon({ category: 'ItemIcon', name: row.icon, iconSize: 36, passive: true, previewOnly: true })
        .border({ width: 1, color: this.materialBorder(row.quality), radius: 6 })
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(row.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (row.availableToday && !this.editInventory) {
            Text($r('app.string.ui_cultivation_available_today')).fontSize(11).fontColor($r('app.color.app_primary_text'))
          }
        }
        .width('100%')
        if (this.editInventory) {
          Text(row.known ? $r('app.string.stock_item_count', String(row.itemId), String(row.current)) :
            $r('app.string.stock_item_unknown', String(row.itemId)))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        } else {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
            Text(row.known ? $r('app.string.stock_total', String(row.current), String(row.planned)) :
              $r('app.string.stock_total_unknown', String(row.planned)))
              .fontSize(13).fontColor($r('app.color.text_primary')).margin({ right: 8 })
            if (row.experience !== undefined && !row.stockReady) {
              Text((row.experience?.missing ?? 0) > 0 ? $r('app.string.stock_exp_missing', row.missingExperienceText) :
                $r('app.string.stock_exp_enough'))
                .fontSize(13).fontWeight(FontWeight.Medium)
                .fontColor(row.shortfall > 0 ? $r('app.color.app_primary_text') : $r('app.color.success_text'))
            } else {
              Text(row.stockReady ? $r('app.string.stock_enough') :
                $r('app.string.stock_shortfall', String(row.shortfall)))
                .fontSize(13).fontWeight(FontWeight.Medium)
                .fontColor(row.stockReady ? $r('app.color.success_text') : $r('app.color.app_primary_text'))
            }
          }.width('100%')
          if (row.marked > 0 || row.crafted > 0 || (row.experience?.credit ?? 0) > 0) {
            Text() {
              if (row.marked > 0) { Span($r('app.string.stock_marked', String(row.marked))) }
              if (row.marked > 0 && (row.crafted > 0 || (row.experience?.credit ?? 0) > 0)) { Span(' · ') }
              if (row.crafted > 0) { Span($r('app.string.stock_crafted', String(row.crafted))) }
              if ((row.experience?.credit ?? 0) > 0) { Span($r('app.string.stock_exp_credit', row.creditedExperienceText)) }
            }.fontSize(12).fontColor($r('app.color.text_secondary'))
          }
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.editInventory) { Text($r('app.string.ui_action_edit')).fontSize(12).fontColor($r('app.color.app_primary_text')) }
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 10, right: 10, top: 7, bottom: 7 })
    .borderRadius(10)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .accessibilityGroup(true).focusable(this.editInventory)
    .hoverEffect(this.editInventory ? HoverEffect.Highlight : HoverEffect.None)
    .onClick((): void => this.beginInventoryEdit(row, sheet, this.vm.inventoryRevision))
  }

  @Builder
  inventoryEditor(token: number) {
    Column({ space: 4 }) {
      Text(this.inventoryEditTitle).width('100%').fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Row({ space: 6 }) {
        TextInput({ text: this.inventoryCountText, placeholder: $r('app.string.stock_count_placeholder') })
          .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number)
          .layoutWeight(1).accessibilityDescription(this.inventoryEditTitle)
          .onChange((value: string): void => this.changeInventoryCount(token, value))
          .onSubmit((): void => { this.saveInventoryCount(token); })
        Button($r('app.string.ui_action_save'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .height(44).fontSize(12).hoverEffect(HoverEffect.Highlight).accessibilityDescription(this.inventoryEditTitle)
          .onClick((): void => { this.saveInventoryCount(token); })
      }.width('100%')
    }.width('100%').enabled(this.ownsInventoryEdit(token))
  }

  @Builder
  inventorySearch(sheet: number) {
    Search({ value: this.materialQuery, placeholder: $r('app.string.stock_search') })
      .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
      .accessibilityText($r('app.string.stock_search')).hoverEffect(HoverEffect.Highlight)
      .onChange((value: string, preview?: PreviewText): void => this.changeMaterialQuery(sheet, value, preview))
  }

  @Builder
  materialGapToggle(only: boolean) {
    Row({ space: 2 }) {
      Checkbox({ name: only ? 'cultivation-missing' : 'cultivation-incomplete' })
        .select(only ? this.missingOnly : this.incompleteFirst)
        .width(44).height(44).hoverEffect(HoverEffect.Highlight)
        .accessibilityText(only ? $r('app.string.stock_gap_only') : $r('app.string.stock_gap_first'))
        .onChange((checked: boolean): void => this.changeGapFilter(only, checked))
      Text(only ? $r('app.string.stock_gap_only') : $r('app.string.stock_gap_first'))
        .fontSize(13).fontColor($r('app.color.text_secondary')).constraintSize({ minHeight: 44 })
        .flexShrink(1).hoverEffect(HoverEffect.Highlight).accessibilityLevel('no')
        .onClick((): void => this.changeGapFilter(only, !(only ? this.missingOnly : this.incompleteFirst)))
    }.constraintSize({ maxWidth: '100%' })
  }

  @Builder
  materialSheet() {
    Column({ space: 10 }) {
      if (this.editInventory) {
        Flex({ wrap: FlexWrap.Wrap }) {
          Button($r('app.string.ui_action_import'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
            .onClick(() => this.importInventoryFile())
          if (this.isLoggedIn) {
            Button($r('app.string.stock_from_calc'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
              .enabled(this.currentUid.length > 0)
              .onClick(() => this.vm.syncInventory().then((message: string) => this.finishPlanAction(message)))
          }
          Button($r('app.string.stock_from_bag'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
            .onClick(() => this.chooseInventoryBackpack())
          Button($r('app.string.stock_clear'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .fontSize(12).height(44).margin({ bottom: 4 })
            .fontColor($r('app.color.danger_text')).onClick(() => this.confirmClearInventory())
        }
        .width('100%')
        .enabled(!this.inventoryReading && !this.vm.planBusy && !this.vm.planLoading)
        if (this.inventoryReading) {
          Text($r('app.string.ui_settings_processing')).fontSize(12).fontColor($r('app.color.text_secondary'))
        }
        if (this.inventoryEditNotice !== '' && !this.inventoryReading) {
          Text(this.inventoryEditNotice).width('100%').fontSize(13).fontColor($r('app.color.text_primary'))
            .wordBreak(WordBreak.BREAK_WORD)
        }
        if (this.inventoryEditId > 0 && !this.inventoryReading) {
          ForEach([this.inventoryEditToken], (token: number) => {
            this.inventoryEditor(token)
          }, (token: number): string => String(token))
        }
      } else {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          this.materialGapToggle(false)
          this.materialGapToggle(true)
        }.width('100%')
      }
      this.inventorySearch(this.inventorySheetId)
      if (this.materialRowCount === 0) {
        Text(this.allCovered ? $r('app.string.stock_gap_none') :
          (this.materialQuery.trim().length > 0 ? $r('app.string.stock_no_match') : $r('app.string.stock_no_demand')))
          .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          .textAlign(TextAlign.Center).padding(20)
      } else {
        List({ space: 6 }) {
          LazyForEach(this.inventorySource, (row: InventoryMaterialView) => {
            ListItem() { this.inventoryMaterialRow(row, this.inventorySheetId) }
          }, (row: InventoryMaterialView): string =>
            `${row.itemId}:${row.planned}:${row.required}:${row.shortfall}:${row.known}:${row.current}:${row.availableToday}:` +
            `${row.experience?.credit ?? 0}:${row.experience?.missing ?? 0}:` +
            `${row.name}:${row.icon}:${row.quality}:${this.editInventory}:${this.inventorySheetId}:${row.catalogRevision}`)
        }
        .width('100%')
        .layoutWeight(1)
        .cachedCount(5)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 18, right: 18, top: 14, bottom: 18 })
    .alignItems(HorizontalAlign.Start)
  }

  private confirmClearInventory(): void {
    const projectId: number = this.vm.currentProjectId;
    const version: number = this.vm.inventoryRevision;
    const review: number = ++this.review;
    this.getUIContext().showAlertDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: $r('app.string.stock_clear'), message: $r('app.string.stock_clear_confirm'),
      primaryButton: { value: $r('app.string.common_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.ui_action_clear'), action: (): void => {
        if (this.showInventory && this.editInventory && version === this.vm.inventoryRevision && this.acceptReview(review, projectId)) {
          this.vm.clearInventory(projectId).then((message: string) => this.finishPlanAction(message));
        }
      } }
    });
  }

  private async chooseInventoryBackpack(): Promise<void> {
    const projectId: number = this.vm.currentProjectId;
    const version: number = this.vm.inventoryRevision;
    const review: number = ++this.review;
    try {
      const archives: BackpackArchive[] = await this.vm.getBackpackArchives();
      if (!this.ownsInventoryRead(review, projectId) || version !== this.vm.inventoryRevision) { return; }
      if (archives.length === 0) { this.toast('请先创建背包档案'); return; }
      const sheets: SheetInfo[] = archives.map((archive: BackpackArchive): SheetInfo => {
        const sheet: SheetInfo = { title: `${archive.name} · ${archive.uid}`, action: (): void => {
          if (this.showInventory && this.editInventory && version === this.vm.inventoryRevision && this.acceptReview(review, projectId)) {
            const selected: number = this.review;
            const owns = (): boolean => this.ownsInventoryRead(selected, projectId) && version === this.vm.inventoryRevision;
            this.vm.syncBackpackInventory(archive, projectId,
              (summary: InventoryReview): Promise<boolean> => InventoryReviewDialog.show(this.getUIContext(), summary, true, true),
              owns).then((message: string): void => {
                if (this.ownsInventoryRead(selected, projectId)) { this.finishPlanAction(message); }
              });
          }
        } };
        return sheet;
      });
      this.getUIContext().showActionSheet({ systemMaterial: UiSurface.dialogMaterial(),
        title: $r('app.string.stock_from_bag'), message: $r('app.string.stock_choose_bag'),
        sheets: sheets, confirm: { value: $r('app.string.common_cancel'), action: (): void => {} }
      });
    } catch (e) { if (this.attached) { this.toast((e as Error).message); } }
  }

  private filteredPlanEntries(): CultivateEntry[] {
    return this.vm.filteredEntries(this.effectivePlanTokens());
  }

  private hasPlanToken(token: CultivationFilterToken): boolean {
    const key: string = token.key();
    return this.planTokens.some((selected: CultivationFilterToken): boolean => selected.key() === key);
  }

  private effectivePlanTokens(): CultivationFilterToken[] {
    if (this.planTokens.length >= CultivationFilterToken.LIMIT) { return this.planTokens; }
    const draft: CultivationFilterToken = new CultivationFilterToken(CultivationFilterKind.Name, this.planSearch);
    return draft.value.length > 0 && !this.hasPlanToken(draft) ? this.planTokens.concat([draft]) : this.planTokens;
  }

  private setPlanToken(token: CultivationFilterToken, selected: boolean): void {
    if (!selected) {
      const key: string = token.key();
      this.planTokens = this.planTokens.filter((item: CultivationFilterToken): boolean => item.key() !== key);
    } else if (this.effectivePlanTokens().length < CultivationFilterToken.LIMIT && !this.hasPlanToken(token)) {
      this.planTokens = this.planTokens.concat([token]);
    }
  }

  private commitPlanSearch(value: string): void {
    if (this.composingSearch) { return; }
    const token: CultivationFilterToken = new CultivationFilterToken(CultivationFilterKind.Name, value);
    if (token.value.length === 0) { return; }
    if (!this.hasPlanToken(token)) {
      if (this.planTokens.length >= CultivationFilterToken.LIMIT) { return; }
      this.planTokens = this.planTokens.concat([token]);
    }
    this.planSearch = '';
  }

  private clearPlanFilters(): void {
    this.planSearch = '';
    this.planTokens = [];
  }

  @Builder
  planTokenMenu(kind: CultivationFilterKind) {
    Menu() {
      ForEach(CultivationFilterToken.options(kind), (value: string) => {
        MenuItem({ content: this.planTokenLabel(new CultivationFilterToken(kind, value)) })
          .selected(this.hasPlanToken(new CultivationFilterToken(kind, value)))
          .selectIcon(true)
          .enabled(this.hasPlanToken(new CultivationFilterToken(kind, value)) ||
            this.effectivePlanTokens().length < CultivationFilterToken.LIMIT)
          .onChange((selected: boolean): void => this.setPlanToken(new CultivationFilterToken(kind, value), selected))
      }, (value: string): string => `${kind}_${value}`)
    }
  }

  @Builder
  planFilterMenuButton(kind: CultivationFilterKind, label: ResourceStr) {
    Button(label, { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .height(44).margin({ right: 6, bottom: 6 })
      .hoverEffect(HoverEffect.Highlight).bindMenu(() => { this.planTokenMenu(kind) }, { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  suggestedFilters() {
    Row({ space: 8 }) {
      Text($r('app.string.cultivate_filter_suggestions')).fontSize(12).fontColor($r('app.color.text_secondary'))
        .constraintSize({ maxWidth: '32%' }).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.planSuggestions, (token: CultivationFilterToken) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                Text(this.suggestionGroup(token.kind)).fontSize(11).fontColor($r('app.color.text_secondary'))
                Text(this.planTokenLabel(token)).fontSize(13).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.app_primary_text'))
              }
            }.height(44).attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .accessibilityGroup(true).accessibilityDescription($r('app.string.cultivate_filter_add'))
              .hoverEffect(HoverEffect.Highlight).onClick((): void => this.chooseSuggestion(token))
          }, (token: CultivationFilterToken): string => `${this.localeVersion}_${token.key()}`)
        }
      }.scrollable(ScrollDirection.Horizontal).layoutWeight(1).height(44).align(Alignment.Start)
        .scrollBar(BarState.Off).fadingEdge(true, UiSurface.scrollEdge(true, this.surfaceMode, this.surfaceLevel))
    }.width('100%')
  }

  @Builder
  planFilters() {
    Row({ space: 8 }) {
      Search({ value: this.planSearch, placeholder: $r('app.string.cultivate_plan_search') })
        .id('cultivation-plan')
        .accessibilityText($r('app.string.cultivate_plan_search')).hoverEffect(HoverEffect.Highlight)
        .onFocus((): void => { this.planFieldFocused = true; })
        .onBlur((): void => { this.planFieldFocused = false; this.composingSearch = false; })
        .onKeyPreIme((event: KeyEvent): boolean => this.escapeSearch(true, event))
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .layoutWeight(1)
        .enabled(this.planTokens.length < CultivationFilterToken.LIMIT)
        .searchButton($r('app.string.ui_settings_page_label_add_profile'),
          { fontSize: 13, fontColor: $r('app.color.app_primary_text') })
        .onChange((value: string, preview?: PreviewText): void => this.changeSearch(true, value, preview))
        .onSubmit((value: string): void => this.commitPlanSearch(value))
      Button(this.showPlanFilters ? $r('app.string.ui_info_bar_panel_contract_content') :
        (this.effectivePlanTokens().length > 0 ? $r('app.string.ui_filter_count', this.effectivePlanTokens().length)
          : $r('app.string.ui_filter')), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(12).height(44)
        .hoverEffect(HoverEffect.Highlight).onClick(() => this.showPlanFilters = !this.showPlanFilters)
    }.width('100%')
    if (!this.composingSearch && this.planSuggestions.length > 0) { this.suggestedFilters() }
    if (this.effectivePlanTokens().length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.planTokens, (token: CultivationFilterToken) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              Text(this.planTokenLabel(token)).fontSize(12).fontColor($r('app.color.text_primary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
              Text('×').fontSize(13).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
            }
          }
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).constraintSize({ maxWidth: 240 }).margin({ right: 6, bottom: 6 })
          .accessibilityGroup(true).accessibilityDescription($r('app.string.cultivate_plan_filter_remove')).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.setPlanToken(token, false))
        }, (token: CultivationFilterToken): string => `${this.localeVersion}_${token.key()}`)
        Button($r('app.string.ui_clear_filters'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(44).fontSize(12).fontColor($r('app.color.app_primary_text')).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.Highlight).onClick(() => this.clearPlanFilters())
      }.width('100%')
    }
    if (this.showPlanFilters) {
      Flex({ wrap: FlexWrap.Wrap }) {
        this.planFilterMenuButton(CultivationFilterKind.Target, $r('app.string.cultivate_plan_type'))
        this.planFilterMenuButton(CultivationFilterKind.Quality, $r('app.string.ui_backpack_sort_quality'))
        this.planFilterMenuButton(CultivationFilterKind.Weapon, $r('app.string.cultivate_plan_weapon_type'))
        this.planFilterMenuButton(CultivationFilterKind.Element, $r('app.string.cultivate_plan_element'))
        Text(`${this.effectivePlanTokens().length}/${CultivationFilterToken.LIMIT}`)
          .height(44).fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%')
    }
  }

  @Builder
  targetLink(slot: number) {
    Row({ space: 12 }) {
      NavIcon({ name: slot === 0 ? 'WikiAvatar' : slot === 1 ? 'WikiWeapon' : 'AvatarProperty', iconSize: 28 })
      Column({ space: 3 }) {
        Text(slot === 0 ? $r('app.string.ui_nav_wiki_avatar') : slot === 1 ?
          $r('app.string.ui_nav_wiki_weapon') : $r('app.string.ui_nav_character'))
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(slot === 0 ? $r('app.string.cultivate_plan_from_avatar') : slot === 1 ?
          $r('app.string.cultivate_plan_from_weapon') : $r('app.string.cultivate_plan_from_role'))
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(20).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
    }.width('100%').constraintSize({ minHeight: 62 }).padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .attributeModifier(new InsetSurfaceModifier()).accessibilityGroup(true)
      .focusable(true).hoverEffect(HoverEffect.Highlight).enabled(!this.vm.planBusy && !this.vm.planLoading)
      .onClick((): void => {
        this.openTargetSource(slot === 0 ? 'pages/WikiAvatarPage' :
          slot === 1 ? 'pages/WikiWeaponPage' : 'pages/CharacterPage');
      })
  }

  @Builder
  savedGoals() {
    if (this.matchingGoals === 0) {
      Text($r('app.string.cultivate_plan_no_matches')).fontSize(13).fontColor($r('app.color.text_secondary')).padding(8)
    } else {
      Row({ space: 8 }) {
        Text($r('app.string.cultivate_plan_visible', this.matchingGoals, this.vm.planEntries.length))
          .fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Button(this.showGoalMaterials ? $r('app.string.cultivate_plan_hide_all') :
          $r('app.string.cultivate_plan_show_all'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .labelStyle({ maxLines: 2, maxFontSize: 13, minFontSize: 11 }).height(44)
          .constraintSize({ maxWidth: '62%' }).hoverEffect(HoverEffect.Highlight)
          .onClick((): void => { this.showGoalMaterials = !this.showGoalMaterials; })
      }.width('100%')
      List({ space: 10, scroller: this.planScroller }) {
        LazyForEach(this.planSource, (entry: CultivateEntry) => {
          ListItem() { this.planEntryCard(entry) }
        }, (entry: CultivateEntry): string => `plan_${entry.projectId}_${entry.id}_${entry.presentationRevision}_` +
          `${this.vm.materialLabelVersion}_${this.vm.entryName(entry)}_t${this.vm.entryRotation(entry)}`)
      }.width('100%').constraintSize({ maxHeight: this.targetViewport })
        .cachedCount(1).scrollBar(BarState.Auto)
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        .onAppear((): void => { this.goalListMounted = true; })
        .onDisAppear((): void => { this.goalListMounted = false; })
    }
  }

  /** 养成计划区（项目条 + 条目清单；置于计算区上方，可持续追踪） */
  @Builder
  planSection() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        NavIcon({ name: 'Cultivation', iconSize: 20 })
        Text($r('app.string.ui_nav_cultivation'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        if (this.vm.currentProjectId > 0) {
          Text($r('app.string.cultivate_plan_count', this.vm.planEntries.length))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
      }
      .width('100%')
      this.projectBar()
      if (this.vm.currentProjectId > 0) {
        Text(GameCalendarRules.offsetLabel(this.vm.currentProjectOffset()))
          .fontSize(11).fontColor($r('app.color.text_secondary'))
        this.inventorySection()
      }
      if (this.vm.message.length > 0) {
        Text(this.vm.message).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.vm.planMessage.length > 0) {
        Text(this.vm.planMessage).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.vm.planLoading || this.vm.planBusy || this.vm.planState === CultivationPlanState.Loading) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color($r('app.color.app_primary'))
          Text(this.checkingExperience ? $r('app.string.cultivate_repair_checking') : $r('app.string.cultivate_plan_busy'))
            .fontSize(13).fontColor($r('app.color.text_secondary'))
        }.width('100%').accessibilityGroup(true)
      }
      if (this.vm.planState === CultivationPlanState.Failed && !this.vm.planBusy) {
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => this.loadSavedPlan())
      }
      if (this.vm.planState === CultivationPlanState.NoGoals && !this.vm.planBusy) {
        Text($r('app.string.cultivate_plan_empty'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ top: 10, bottom: 10 })
          .textAlign(TextAlign.Center)
        this.targetLink(0)
        this.targetLink(1)
        this.targetLink(2)
      } else if (this.vm.planEntries.length > 0) {
        this.planFilters()
        this.savedGoals()
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /** 计算结果材料汇总 */
  @Builder
  resultSection() {
    if (this.vm.result !== undefined && this.vm.result.overallConsume.length > 0) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          NavIcon({ name: 'Cultivation', iconSize: 20 })
          Text('所需材料汇总')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text(`${this.vm.selectedCount} 个角色`)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        ForEach(this.vm.result.overallConsume, (item: CalItem) => {
          this.materialRow(item)
        }, (item: CalItem) => `cal_item_${item.id}_${item.num}_${item.name}`)
      }
      .width('100%')
      .padding(14)
      .borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .border({ width: 1, color: $r('app.color.card_stroke') })
    }
  }

  /** 宽屏左栏：养成计划（项目/树脂统计/条目） */
  @Builder
  planColumn() {
    Column({ space: 10 }) {
      this.planSection()
    }
    .width('100%')
  }

  /** The candidate list scrolls independently and hands off at its edges to the outer plan. */
  @Builder
  computeColumn() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text($r('app.string.cultivate_candidates'))
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(`${this.targetCount} / ${this.vm.targets.length}`)
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      Text(this.vm.showingCachedCandidates ? $r('app.string.cultivate_cached_candidates') :
        (this.isLoggedIn && this.currentUid.length > 0 ?
          $r('app.string.cultivate_live_hint') : $r('app.string.cultivate_offline_hint')))
        .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      Search({ value: this.targetQuery, placeholder: this.isLoggedIn && this.currentUid.length > 0 ?
        $r('app.string.cultivate_search') : $r('app.string.cultivate_search_offline') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .id('cultivation-candidates')
        .onFocus((): void => { this.planFieldFocused = false; })
        .onBlur((): void => { this.composingSearch = false; })
        .onKeyPreIme((event: KeyEvent): boolean => this.escapeSearch(false, event))
        .onChange((value: string, preview?: PreviewText): void => this.changeSearch(false, value, preview))
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        Row({ space: 2 }) {
          Checkbox({ name: 'selected-candidates' }).select(this.selectedOnly)
            .accessibilityText($r('app.string.cultivate_selected_only'))
            .onChange((selected: boolean): void => { this.selectedOnly = selected; this.refreshTargetRows(); })
          Text($r('app.string.cultivate_selected_only')).fontSize(13).fontColor($r('app.color.text_primary'))
            .hoverEffect(HoverEffect.Highlight).constraintSize({ minHeight: 40 })
            .onClick((): void => { this.selectedOnly = !this.selectedOnly; this.refreshTargetRows(); })
        }.margin({ right: 12 })
        if (this.isLoggedIn && this.currentUid.length > 0) {
          Row({ space: 2 }) {
            Checkbox({ name: 'candidate-weapons' }).select(this.includeWeapons)
              .accessibilityText($r('app.string.cultivate_include_weapon'))
              .onChange((selected: boolean): void => { this.includeWeapons = selected; })
            Text($r('app.string.cultivate_include_weapon')).fontSize(13).fontColor($r('app.color.text_primary'))
              .hoverEffect(HoverEffect.Highlight).constraintSize({ minHeight: 40 })
              .onClick((): void => { this.includeWeapons = !this.includeWeapons; })
          }
        }
      }.width('100%')
      Button($r('app.string.cultivate_review', this.vm.selectedCount), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .constraintSize({ minHeight: 44 }).width('100%')
        .enabled(this.vm.selectedCount > 0 && (!this.vm.loading || this.vm.showingCachedCandidates) &&
          !this.vm.planBusy && !this.vm.planLoading && !this.draftVm.busy)
        .hoverEffect(HoverEffect.Highlight)
        .onClick(() => this.editSelected())
      if (this.vm.selectionSaveFailed) {
        Text($r('app.string.cultivate_save_error')).fontSize(12).fontColor($r('app.color.danger_text'))
      }
      if (this.vm.loading && this.vm.targets.length === 0) {
        Text($r('app.string.cultivate_refreshing')).fontSize(12).fontColor($r('app.color.text_secondary'))
      } else if (this.vm.candidateFailed) {
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => this.loadData())
      } else if (this.vm.targets.length === 0) {
        Text($r('app.string.cultivate_empty')).fontSize(12).fontColor($r('app.color.text_secondary'))
      } else if (this.targetCount === 0) {
        Text(this.selectedOnly && this.vm.selectedCount === 0 ?
          $r('app.string.cultivate_no_selection') : $r('app.string.cultivate_no_match'))
          .fontSize(13).fontColor($r('app.color.text_secondary'))
        Button($r('app.string.cultivate_reset'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => {
            this.targetQuery = ''; this.selectedOnly = false; this.refreshTargetRows();
          })
      }
      if (this.targetCount > 0) {
        List({ space: 6 }) {
          LazyForEach(this.targetSource, (target: CultivateTarget) => {
            ListItem() { this.targetRow(target) }
          }, (target: CultivateTarget): string =>
            `${target.roster}:${target.avatarId}:${target.selected}:${target.name}:${target.icon}:${target.weaponName}:${target.weaponIcon}`)
        }
        .width('100%').constraintSize({ maxHeight: this.targetViewport })
        .enabled(!this.vm.loading || this.vm.showingCachedCandidates).cachedCount(2)
        .scrollBar(BarState.Auto)
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }.width('100%').padding(14).borderRadius(12)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
      this.header()
      if (this.vm.loading && this.vm.targets.length === 0 && this.vm.projects.length === 0) {
        Column({ space: 10 }) {
          LoadingProgress()
            .width(36)
            .height(36)
            .color($r('app.color.app_primary'))
          Text($r('app.string.ui_common_loading'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding({ top: 80, bottom: 80 })
      } else {
        if (this.isWide) {
          Row({ space: 12 }) {
            Scroll() { this.planColumn() }
              .layoutWeight(1).height('100%').align(Alignment.Top)
              .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
            Scroll() { this.computeColumn() }
              .layoutWeight(1).height('100%').align(Alignment.Top)
              .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
            .padding({ left: 16, right: 16, bottom: 16 })
        } else {
          Scroll() {
            Column({ space: 10 }) {
              this.planColumn()
              this.computeColumn()
            }.width('100%')
          }.width('100%').layoutWeight(1).align(Alignment.Top)
            .padding({ left: 16, right: 16, bottom: 16 })
            .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        }
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showDraft, this.draftSheet(), { height: '90%', showClose: true, dragBar: true,
      onDisappear: (): void => { this.draftVm.cancel(); }, backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 680 : undefined,
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
    .backgroundColor(Color.Transparent)
    .onKeyEvent((event: KeyEvent): void => this.onPlanKey(event))
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width: number = Number(newValue.width);
      if (Number.isFinite(width) && width > 0) { this.isWide = width >= 840; }
      const height: number = Number(newValue.height);
      if (Number.isFinite(height) && height > 0) {
        this.targetViewport = Math.max(180, Math.min(640, Math.floor(height * 0.62)));
      }
    })
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showRepair, this.repairSheet(), {
      preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
      width: this.isWide ? 580 : undefined, height: '82%', showClose: true, dragBar: true,
      title: { title: $r('app.string.cultivate_repair_title') },
      onWillDismiss: (action: DismissSheetAction): void => {
        if (this.showRepair) { this.applyRepair = false; this.showRepair = false; }
        action.dismiss();
      },
      onDisappear: (): void => { if (!this.showRepair) { this.finishRepair(); } },
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }
}

@Entry
@Component
struct CultivationPageRoute {
  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      CultivationPage({ routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
