import { ExchangeDestination } from '../service/ExchangeDestination';
import { common } from '@kit.AbilityKit';
import { ShowDialogSuccessResponse } from '@kit.ArkUI';
import { picker } from '@kit.CoreFileKit';
import { InventoryReview } from '../service/InventoryService';
import { InventoryReviewDialog } from '../components/InventoryReviewDialog';
import { JsonDocument } from '../data/local/JsonDocument';
import { BackpackArchive, BackpackCategory, BackpackFilter, BackpackFilterChoice, BackpackFilterKind, UiifReview, BackpackItem,
  BackpackManualInput, BackpackSortRule } from '../model/BackpackData';
import { DesktopNavigation, SearchFocus } from '../common/DesktopNavigation';
import { BackpackLoadoutRow } from '../components/BackpackLoadoutRow';
import { BackpackLabels } from '../components/BackpackLabels';
import { BackpackFilterIndex } from '../model/BackpackFilterIndex';
import { BackpackCatalog } from '../model/BackpackCatalog';
import { BackpackViewModel } from '../viewmodel/BackpackViewModel';
import { UIIFService } from '../service/UIIFService';
import { CultivateProject } from '../data/repo/CultivationRepo';
import { PageHeader } from '../components/PageHeader';
import { PageBackdrop } from '../components/PageBackdrop';
import { EmptyState } from '../components/EmptyState';
import { NavIcon } from '../components/NavIcon';
import { MetaIcon } from '../components/MetaIcon';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { ReliquaryScaleMark } from '../components/ReliquaryScaleMark';
import { ReliquaryScoreEditor } from '../components/ReliquaryScoreEditor';
import { BackpackScoreEdit, BackpackScoreProfile, BackpackScoring, BackpackStatState, BackpackSubStat } from '../model/BackpackScore';
import { AppButtonModifier, CardSurfaceModifier, SelectMaterialModifier, UiSurface, FieldSurfaceModifier } from '../common/UiSurface';
import { WikiMetaService } from '../service/WikiMetaService';

@Component
struct BackpackFilterSelect {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop labels: ResourceStr[] = [];
  onChoose: (index: number) => void = () => {};

  build() {
    Select(this.labels.map((label: ResourceStr): SelectOption => ({ value: label })))
      .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
      .selected(0).value(this.labels[0]).width('100%').height(44).hoverEffect(HoverEffect.Highlight)
      .onSelect((index: number) => this.onChoose(index))
  }
}

@Component
export struct BackpackPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop embedMode: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  @StorageProp('appForeground') @Watch('onRouteVisibility') foreground: boolean = true;
  @Prop @Watch('requestFind') findRequest: number = 0;
  @StorageProp('keyboardTopVp') keyboardTopVp: number = 0;
  @State searchFocused: boolean = false;
  private composing: boolean = false;
  private readonly findFocus: SearchFocus = new SearchFocus();
  private readonly listScroll: Scroller = new Scroller();
  private readonly detailScroll: Scroller = new Scroller();
  private readonly sheetScroll: Scroller = new Scroller();
  private readonly categories: number[] = [-1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9];
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('localeChanged') localeVersion: number = 0;
  @StorageProp('backpackDataVersion') @Watch('archivesChanged') archiveVersion: number = 0;
  @StorageProp('backpackScoreVersion') @Watch('scoresChanged') scoreVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('archivesReplaced') restoreVersion: number = 0;
  @StorageProp('cultivationDataVersion') @Watch('projectsChanged') cultivationVersion: number = 0;
  @State vm: BackpackViewModel = new BackpackViewModel();
  @State @Watch('onBusyChanged') busy: boolean = false;
  @State isWide: boolean = false;
  @State private itemColumns: number = 1;
  @State keyword: string = '';
  @State searchNames: string[] = [];
  @State private suggestions: BackpackFilterChoice[] = [];
  @State private termRevision: number = 0;
  private termIndex: BackpackFilterIndex | undefined = undefined;
  @State categoryIndex: number = 0;
  @State filterChoices: BackpackFilterChoice[] = [];
  @State sortRules: BackpackSortRule[] = [];
  @State private filterVersion: number = 0;
  @State @Watch('onSelectionChanged') selected: BackpackItem | undefined = undefined;
  @State showSheet: boolean = false;
  @State sheetMode: string = '';
  @State newName: string = '';
  @State newUid: string = '';
  @State manualKind: number = 0;
  @State manualId: string = '';
  @State manualCount: string = '1';
  @State manualLevel: string = '1';
  @State manualPromote: string = '0';
  @State manualAffix: string = '';
  @State manualRank: number = 0;
  @State manualMain: string = '';
  @State manualAppend: string = '';
  @State projectIndex: number = 0;
  @State replaceMaterials: boolean = false;
  @State private projectRevision: number = 0;
  @State private projectsPending: boolean = false;
  @State private projectsFailed: boolean = false;
  private readingProjects: number = -1;
  @State editCount: string = '';
  @State scoreEdit: BackpackScoreEdit = new BackpackScoreEdit();
  private savingScore: BackpackScoreEdit | undefined = undefined;
  private source: SimpleDataSource<BackpackItem> = new SimpleDataSource<BackpackItem>([]);
  @State private loadoutOwner: number = 0;
  private loadoutEpoch: number = 0;
  private readonly chooseEquipment: (key: string) => void = (key: string): void => {
    const entry: BackpackItem | undefined = this.loadoutSource.getItems().find((item: BackpackItem): boolean =>
      `${this.loadoutEpoch}:${item.instanceId}` === key);
    if (entry !== undefined) { this.inspectEquipment(entry); }
  };
  private readonly loadoutSource: SimpleDataSource<BackpackItem> = new SimpleDataSource<BackpackItem>([]);
  private searchTimer: number = -1;
  private filterOwner: number = 0;
  private attached: boolean = false;
  private attachment: number = 0;

  aboutToAppear(): void {
    this.attached = true;
    this.vm.activate();
    this.archivesReplaced();
  }
  private current(epoch: number): boolean { return this.attached && this.attachment === epoch; }
  aboutToDisappear(): void {
    this.attached = false;
    this.attachment++;
    this.projectRevision++;
    this.vm.invalidate();
    this.showSheet = false;
    this.selected = undefined;
    this.source.notifyDataReload([]);
    this.collapseLoadout();
    this.findFocus.cancel();
    this.composing = false;
    this.searchFocused = false;
    this.cancelSearchTimer();
  }

  private toast(message: ResourceStr): void { this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: message, duration: 2400 }); }
  private available(): boolean { return this.attached && !this.busy && !this.vm.loading; }
  private onSelectionChanged(): void {
    if (this.loadoutOwner > 0) {
      if (this.selected?.equippedAvatarId !== this.loadoutOwner || this.selected.archiveId !== this.vm.currentId) {
        this.collapseLoadout();
      } else {
        this.loadoutSource.notifyDataReload(this.vm.equipment(this.loadoutOwner));
      }
    }
    this.vm.inspect(this.selected);
  }

  private collapseLoadout(): void {
    this.loadoutEpoch++;
    this.loadoutOwner = 0;
    this.loadoutSource.notifyDataReload([]);
  }

  private toggleLoadout(): void {
    const owner: number = this.selected?.equippedAvatarId ?? 0;
    if (!this.available() || owner <= 0 || this.selected?.archiveId !== this.vm.currentId) { return; }
    if (this.loadoutOwner === owner) { this.collapseLoadout(); return; }
    const equipment: BackpackItem[] = this.vm.equipment(owner);
    if (equipment.length < 2) { return; }
    this.loadoutEpoch++;
    this.loadoutSource.notifyDataReload(equipment);
    this.loadoutOwner = owner;
  }

  private inspectEquipment(item: BackpackItem): void {
    if (!this.available() || this.loadoutOwner <= 0 || item.equippedAvatarId !== this.loadoutOwner ||
      item.archiveId !== this.vm.currentId || !this.vm.equipment(this.loadoutOwner).includes(item)) { return; }
    this.selected = item;
    this.editCount = String(item.count);
    this.revealItem();
  }
  private revealItem(): void {
    if (!this.isWide && (!this.showSheet || this.sheetMode !== 'details')) { return; }
    const scroller: Scroller = this.isWide ? this.detailScroll : this.sheetScroll;
    try { scroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false }); }
    catch (_) { /* A newly mounted details pane already starts at the top. */ }
  }
  private resetManualDraft(): void {
    this.manualKind = 0;
    this.manualId = '';
    this.manualCount = '1';
    this.manualLevel = '1';
    this.manualPromote = '0';
    this.manualAffix = '';
    this.manualRank = 0;
    this.manualMain = '';
    this.manualAppend = '';
  }

  private refreshList(): void {
    if (this.vm.currentId <= 0) { this.resetArchiveView(); return; }
    if (this.filterOwner !== this.vm.currentId) {
      this.projectRevision++;
      this.projectIndex = 0;
      this.replaceMaterials = false;
      // A dismissed sheet may be reopened in the same archive, never across two different archives.
      this.resetManualDraft();
      if (this.sheetMode === 'manual') { this.showSheet = false; this.sheetMode = ''; }
      this.cancelSearchTimer();
      this.filterOwner = this.vm.currentId;
      this.categoryIndex = this.vm.filter.category + 1;
      this.keyword = this.vm.filter.keyword;
      this.searchNames = this.vm.filter.names;
      this.sortRules = this.vm.filter.sortRules;
    }
    this.filterVersion++;
    this.filterChoices = this.vm.filter.choices;
    this.termIndex = undefined;
    this.updateSuggestions();
    this.source.notifyDataReload(this.vm.items);
    this.selected = undefined;
    if (this.projectsPending) { this.flushProjects(); }
  }

  private refreshEditedRow(item: BackpackItem): void {
    this.refreshList();
    this.selected = this.vm.items.find((entry: BackpackItem): boolean =>
      entry.archiveId === item.archiveId && entry.instanceId === item.instanceId);
    if (this.selected === undefined && this.sheetMode === 'details') { this.showSheet = false; }
  }
  private async reload(discardPrevious: boolean = false): Promise<void> {
    const epoch: number = this.attachment;
    await this.vm.load(0, discardPrevious);
    if (this.current(epoch)) { this.refreshList(); }
  }

  private async archivesChanged(): Promise<void> {
    if (!this.attached) { return; }
    const epoch: number = this.attachment;
    const retained: boolean = await this.vm.refreshArchiveList();
    if (!retained && this.current(epoch)) { this.archivesReplaced(); }
  }

  /** A restored snapshot can reuse every local identifier, including the old selected row. */
  private archivesReplaced(): void {
    if (!this.attached) { return; }
    this.attachment++;
    this.busy = false;
    this.resetArchiveView();
    this.reload(true);
  }

  private resetArchiveView(): void {
    this.filterOwner = 0;
    this.termIndex = undefined;
    this.termRevision++;
    this.suggestions = [];
    this.filterVersion++;
    this.findFocus.cancel();
    this.cancelSearchTimer();
    this.composing = false;
    this.searchFocused = false;
    this.showSheet = false;
    this.sheetMode = '';
    this.scoreEdit = new BackpackScoreEdit();
    this.projectRevision++;
    this.projectsPending = false;
    this.projectsFailed = false;
    this.projectIndex = 0;
    this.replaceMaterials = false;
    this.editCount = '';
    this.newName = '';
    this.newUid = '';
    this.resetManualDraft();
    this.collapseLoadout();
    this.selected = undefined;
    this.source.notifyDataReload([]);
    this.categoryIndex = 0;
    this.keyword = '';
    this.searchNames = [];
    this.filterChoices = [];
    this.sortRules = [];
  }

  private scoresChanged(): void {
    if (!this.attached || !this.vm.refreshScores()) { return; }
    if (this.sheetMode === 'score' && this.savingScore !== this.scoreEdit) {
      this.showSheet = false;
      this.sheetMode = '';
      this.scoreEdit = new BackpackScoreEdit();
    }
    this.refreshScoreRows();
  }

  private refreshScoreRows(): void {
    this.filterChoices = this.vm.filter.choices;
    this.termIndex = undefined;
    this.updateSuggestions();
    this.source.notifyDataReload(this.vm.items);
    if (this.selected !== undefined) {
      this.loadoutEpoch++;
      this.onSelectionChanged();
    }
  }
  private async refreshLocalizedItems(): Promise<void> {
    if (!this.attached) { return; }
    const refreshed: boolean = await this.vm.refreshDisplay();
    if (!refreshed || !this.attached) { return; }
    this.filterVersion++;
    this.loadoutEpoch++;
    const selected: BackpackItem | undefined = this.selected;
    if (selected !== undefined) {
      const choices: BackpackItem[] = (selected.equippedAvatarId ?? 0) > 0 ?
        this.vm.equipment(selected.equippedAvatarId ?? 0) : this.vm.items;
      this.selected = choices.find((item: BackpackItem): boolean =>
        item.archiveId === selected.archiveId && item.instanceId === selected.instanceId && item.rawJson === selected.rawJson);
      if (this.selected === undefined && this.sheetMode === 'details') { this.showSheet = false; }
    }
    this.filterChoices = this.vm.filter.choices;
    this.termIndex = undefined;
    this.updateSuggestions();
    if (this.keyword) {
      this.vm.filter.draftChoice = this.previewTerm(this.keyword);
      this.vm.applyFilter();
    }
    this.source.notifyDataReload(this.vm.items);
  }
  private localeChanged(): void { this.refreshLocalizedItems(); }
  private async selectArchive(index: number): Promise<void> {
    if (!this.available() || this.showSheet || this.vm.archives[index] === undefined ||
      this.vm.archives[index].id === this.vm.currentId) { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try { await this.vm.select(this.vm.archives[index].id); if (!this.current(epoch)) { return; } this.refreshList(); }
    catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }
  private options(names: ResourceStr[]): SelectOption[] {
    return names.map((name: ResourceStr): SelectOption => { const option: SelectOption = { value: name }; return option; });
  }
  private categoryLabel(category: number): ResourceStr { return BackpackLabels.category(category); }
  private categoryLabels(): ResourceStr[] {
    const labels: ResourceStr[] = [];
    for (let category: number = -1; category < BackpackCatalog.CATEGORY_NAMES.length; category++) {
      labels.push(this.categoryLabel(category));
    }
    return labels;
  }
  private manualKindLabels(): ResourceStr[] {
    return [this.categoryLabel(BackpackCategory.Material), this.categoryLabel(BackpackCategory.Weapon),
      this.categoryLabel(BackpackCategory.Reliquary), this.categoryLabel(BackpackCategory.Furniture)];
  }
  private manualRankLabels(): ResourceStr[] {
    const labels: ResourceStr[] = [$r('app.string.bag_score_not_provided')];
    for (let rank: number = 1; rank <= 5; rank++) {
      labels.push($r('app.string.wiki_refinement_rank', rank));
    }
    return labels;
  }

  private chooseManualRank(rank: number): void {
    if (!this.available() || !this.showSheet || this.sheetMode !== 'manual' || this.manualKind !== 1 ||
      !Number.isInteger(rank) || rank < 0 || rank > 5) { return; }
    this.manualRank = rank;
    if (!rank) { this.manualAffix = ''; }
  }

  private archiveLabel(archive: BackpackArchive): string {
    const name: string = archive.name.replace(/[\r\n\t]+/g, ' ');
    return `UID ${archive.uid} · ${name}`;
  }
  private archiveOptions(): SelectOption[] {
    return this.options(this.vm.archives.map((archive: BackpackArchive): string => this.archiveLabel(archive)));
  }
  private archiveIndex(): number { return this.vm.archives.findIndex((archive: BackpackArchive): boolean => archive.id === this.vm.currentId); }
  private title(): string {
    const archive: BackpackArchive | undefined = this.vm.currentArchive();
    return archive === undefined ? this.getUIContext().getHostContext()?.resourceManager.getStringSync(
      $r('app.string.bag_archive_select').id) ?? 'UID' : this.archiveLabel(archive);
  }
  private openSheet(mode: string): void {
    if (!this.available()) { return; }
    this.findFocus.cancel();
    if (mode === 'filters') {
      if (this.searchTimer >= 0) { this.applyFilters(); }
      this.filterVersion++;
    }
    if (mode === 'sync') {
      this.projectRevision++;
      this.replaceMaterials = false;
      if (this.projectIndex >= this.vm.projects.length) { this.projectIndex = 0; }
      if (this.projectsPending) { this.flushProjects(); }
    }
    this.sheetMode = mode;
    this.showSheet = true;
  }
  private contentWidthChanged(width: number): void {
    if (!Number.isFinite(width) || width <= 0) { return; }
    const columns: number = width >= 1200 ? 2 : 1;
    if (this.itemColumns !== columns) { this.itemColumns = columns; }
    const wide: boolean = width >= 840;
    if (wide === this.isWide) { return; }
    this.isWide = wide;
    const selected: BackpackItem | undefined = this.selected;
    if (wide && this.sheetMode === 'details') {
      this.showSheet = false;
    } else if (!wide && !this.showSheet && selected !== undefined &&
      selected.archiveId === this.vm.currentId && ((selected.equippedAvatarId ?? 0) > 0 ?
        this.vm.equipment(selected.equippedAvatarId ?? 0) : this.vm.items).some((item: BackpackItem): boolean =>
        item.archiveId === selected.archiveId && item.instanceId === selected.instanceId &&
        item.displayVersion === selected.displayVersion && item.rawJson === selected.rawJson)) {
      // The compact sheet and wide details share the selected row and any unsaved quantity.
      this.openSheet('details');
    }
  }

  private openScore(): void {
    if (!this.available()) { return; }
    try {
      this.scoreEdit = this.vm.beginScoreEdit();
      this.openSheet('score');
    } catch (_) { this.toast($r('app.string.bag_score_open_error')); }
  }
  private scoreConfirmation(edit: BackpackScoreEdit): (profile: BackpackScoreProfile, deletedIds: string[]) => void {
    return (profile: BackpackScoreProfile, deletedIds: string[]): void => {
      if (this.scoreEdit === edit) { this.saveScore(profile, deletedIds); }
    };
  }
  private async saveScore(profile: BackpackScoreProfile, deletedIds: string[]): Promise<void> {
    if (!this.available() || !this.showSheet || this.sheetMode !== 'score' || this.savingScore !== undefined) { return; }
    const edit: BackpackScoreEdit = this.scoreEdit;
    this.savingScore = edit;
    try {
      const changed: boolean = await this.vm.saveScore(edit, profile, deletedIds);
      if (changed && this.attached) { this.refreshScoreRows(); }
      if (!this.available() || this.scoreEdit !== edit || !this.showSheet || this.sheetMode !== 'score') { return; }
      this.showSheet = false;
      this.toast(BackpackScoreProfile.isTransientDefault(profile) && this.vm.scoreSettings.activeId.length > 0 ?
        $r('app.string.bag_score_unchanged') : $r('app.string.bag_score_applied'));
    } catch (_) {
      if (this.available() && this.scoreEdit === edit && this.showSheet && this.sheetMode === 'score') {
        this.toast($r('app.string.bag_score_save_error'));
      }
    } finally { this.savingScore = undefined; }
  }

  private availableSortKeys(): string[] {
    return BackpackCatalog.sortKeys(this.categoryIndex - 1)
      .filter((key: string): boolean => !this.sortRules.some((rule: BackpackSortRule): boolean => rule.key === key));
  }

  private sortLabel(key: string): ResourceStr { return BackpackLabels.sort(key); }

  private sortLabels(): ResourceStr[] {
    const labels: ResourceStr[] = [$r('app.string.bag_add_sort')];
    for (const key of this.availableSortKeys()) { labels.push(this.sortLabel(key)); }
    return labels;
  }

  private numberedFilterChoices(kind: BackpackFilterKind, labels: string[], firstCode: number = 0): BackpackFilterChoice[] {
    return labels.map((label: string, index: number): BackpackFilterChoice => new BackpackFilterChoice(kind, firstCode + index, label));
  }

  private allFilterChoices(kind: BackpackFilterKind): BackpackFilterChoice[] {
    switch (kind) {
      case BackpackFilterKind.Rarity: return this.numberedFilterChoices(kind, ['一星', '二星', '三星', '四星', '五星'], 1);
      case BackpackFilterKind.WeaponType:
        return BackpackCatalog.WEAPON_TYPES.slice(1).map((type: number): BackpackFilterChoice =>
          new BackpackFilterChoice(kind, type, WikiMetaService.weaponTypeName(type)));
      case BackpackFilterKind.EquipType: return this.numberedFilterChoices(kind, BackpackCatalog.RELIC_SLOTS.slice(1), 1);
      case BackpackFilterKind.Set: return this.vm.setChoices;
      case BackpackFilterKind.Owner: return this.vm.ownerChoices(this.categoryIndex - 1);
      case BackpackFilterKind.FoodType: return this.numberedFilterChoices(kind, ['恢复类', '攻击类', '冒险类', '防御类'], 1);
      case BackpackFilterKind.FoodQuality: return this.numberedFilterChoices(kind, ['奇怪的', '普通', '美味的']);
      case BackpackFilterKind.Lock: return this.numberedFilterChoices(kind, ['未锁定', '已锁定', '锁定未知']);
      case BackpackFilterKind.Mark: return this.numberedFilterChoices(kind, ['未标记', '已标记', '标记未知']);
      case BackpackFilterKind.Equipped: return this.numberedFilterChoices(kind, ['未装备', '已装备', '装备状态未知']);
      case BackpackFilterKind.Purchased: return this.numberedFilterChoices(kind, ['未购定向词条', '已购定向词条', '定向词条未知']);
      default: return [];
    }
  }

  private availableFilterChoices(kind: BackpackFilterKind): BackpackFilterChoice[] {
    return this.allFilterChoices(kind).filter((choice: BackpackFilterChoice): boolean =>
      !this.filterChoices.some((selected: BackpackFilterChoice): boolean => selected.kind === choice.kind && selected.code === choice.code));
  }

  private filterLabel(choice: BackpackFilterChoice): ResourceStr { return BackpackLabels.choice(choice); }

  private filterLabels(kind: BackpackFilterKind, title: ResourceStr): ResourceStr[] {
    const labels: ResourceStr[] = [title];
    for (const choice of this.availableFilterChoices(kind)) { labels.push(this.filterLabel(choice)); }
    return labels;
  }

  // Native menus return positions. A delayed selection must never reuse an index from an old menu.
  private currentFilters(version: number): boolean {
    return this.available() && this.vm.currentId > 0 && this.showSheet && this.sheetMode === 'filters' &&
      this.filterVersion === version;
  }

  private chooseFilter(kind: BackpackFilterKind, index: number, version: number): void {
    if (!this.currentFilters(version) || !this.canAddFilter()) { return; }
    const choice: BackpackFilterChoice | undefined = this.availableFilterChoices(kind)[index - 1];
    if (choice === undefined) { return; }
    this.filterChoices = this.filterChoices.concat([choice]);
    this.applyFilters();
  }

  private removeFilter(choice: BackpackFilterChoice, version: number): void {
    if (!this.currentFilters(version)) { return; }
    this.filterChoices = this.filterChoices.filter((selected: BackpackFilterChoice): boolean =>
      selected.kind !== choice.kind || selected.code !== choice.code);
    this.applyFilters();
  }

  private addSortRule(index: number, version: number): void {
    if (!this.currentFilters(version)) { return; }
    const key: string | undefined = this.availableSortKeys()[index - 1];
    if (key === undefined) { return; }
    this.sortRules = this.sortRules.concat([new BackpackSortRule(key, key !== 'id')]);
    this.applyFilters();
  }

  private changeSortRule(key: string, remove: boolean, version: number): void {
    if (!this.currentFilters(version)) { return; }
    this.sortRules = remove ? this.sortRules.filter((rule: BackpackSortRule): boolean => rule.key !== key)
      : this.sortRules.map((rule: BackpackSortRule): BackpackSortRule =>
        rule.key === key ? new BackpackSortRule(key, !rule.descending) : rule);
    this.applyFilters();
  }

  private selectCategory(index: number): void {
    if (!this.available() || this.showSheet || !Number.isInteger(index) || index < 0 || index >= this.categories.length ||
      index === this.categoryIndex) { return; }
    this.sortRules = this.vm.filter.orderFor(index - 1);
    this.categoryIndex = index;
    this.filterChoices = [];
    this.applyFilters();
  }

  private canAddFilter(): boolean {
    const pending: number = this.keyword.trim().length > 0 ? 1 : 0;
    return this.searchNames.length + this.filterChoices.length + pending < BackpackFilter.MAX_NAMES;
  }

  private hasTermRoom(): boolean {
    return this.searchNames.length + this.filterChoices.length < BackpackFilter.MAX_NAMES;
  }

  private termLabel(choice: BackpackFilterChoice): string {
    const label: ResourceStr = this.filterLabel(choice);
    if (typeof label === 'string') { return label; }
    try { return this.getUIContext().getHostContext()?.resourceManager.getStringSync(label.id) ?? choice.label; }
    catch (_) { return choice.label; }
  }

  private searchTerms(): BackpackFilterIndex {
    const category: number = this.categoryIndex - 1;
    if (this.termIndex !== undefined && this.termIndex.category === category) { return this.termIndex; }
    const choices: BackpackFilterChoice[] = [];
    for (const kind of BackpackFilterIndex.kinds(category)) {
      for (const choice of this.allFilterChoices(kind)) { choices.push(choice); }
    }
    const index: BackpackFilterIndex = new BackpackFilterIndex(category, choices,
      (choice: BackpackFilterChoice): string => this.termLabel(choice));
    this.termIndex = index;
    return index;
  }

  private previewTerm(value: string): BackpackFilterChoice | undefined {
    if (!this.hasTermRoom() || !BackpackFilterIndex.key(value)) { return undefined; }
    return this.searchTerms().match(value);
  }

  private updateSuggestions(): void {
    this.termRevision++;
    if (this.composing || !this.hasTermRoom() || !BackpackFilterIndex.key(this.keyword)) {
      if (this.suggestions.length > 0) { this.suggestions = []; }
      return;
    }
    this.suggestions = this.searchTerms().suggest(this.keyword, this.filterChoices);
  }

  private chooseTerm(choice: BackpackFilterChoice, revision: number): void {
    if (!this.canFind() || revision !== this.termRevision ||
      !this.suggestions.some((candidate: BackpackFilterChoice): boolean =>
        candidate.kind === choice.kind && candidate.code === choice.code)) { return; }
    this.commitTerm(choice);
  }

  private commitTerm(choice: BackpackFilterChoice): void {
    if (this.hasTermRoom() && !this.filterChoices.some((item: BackpackFilterChoice): boolean =>
      item.kind === choice.kind && item.code === choice.code)) {
      this.filterChoices = this.filterChoices.concat([choice]);
    }
    this.keyword = '';
    this.applyFilters();
  }

  private dropTerm(choice: BackpackFilterChoice, revision: number): void {
    if (!this.available() || this.showSheet || this.composing || revision !== this.termRevision) { return; }
    this.filterChoices = this.filterChoices.filter((item: BackpackFilterChoice): boolean =>
      item.kind !== choice.kind || item.code !== choice.code);
    this.applyFilters();
  }

  private termAction(choice: BackpackFilterChoice, version: number, add: boolean): () => void {
    return (): void => {
      if (add) { this.chooseTerm(choice, version); } else { this.dropTerm(choice, version); }
    };
  }

  private applyFilters(typing: boolean = false): void {
    this.cancelSearchTimer();
    if (!typing) { this.updateSuggestions(); }
    this.filterVersion++;
    this.vm.filter.draftChoice = this.previewTerm(this.keyword);
    this.vm.filter.keyword = this.hasTermRoom() ? this.keyword : '';
    this.vm.filter.names = this.searchNames;
    this.vm.filter.category = this.categoryIndex - 1;
    this.vm.filter.choices = this.filterChoices;
    this.vm.filter.sortRules = this.sortRules;
    this.vm.applyFilter();
    const selected: BackpackItem | undefined = this.selected;
    if (selected !== undefined && !this.vm.ownsItem(selected, true)) {
      this.selected = undefined;
      if (this.sheetMode === 'details') { this.showSheet = false; }
    }
    this.source.notifyDataReload(this.vm.items);
    if (this.vm.items.length > 0) {
      try { this.listScroll.scrollToIndex(0); } catch (_) { /* The empty state may still own the slot. */ }
    }
  }
  private cancelSearchTimer(): void {
    if (this.searchTimer >= 0) { clearTimeout(this.searchTimer); this.searchTimer = -1; }
  }
  private canFind(): boolean {
    return this.available() && !this.showSheet && !this.composing &&
      this.vm.currentId > 0 && this.hasTermRoom();
  }

  private requestFind(): void {
    if (!this.canFind()) { return; }
    this.findFocus.request((): void => {
      if (!this.canFind()) { return; }
      try { this.getUIContext().getFocusController().requestFocus('backpack-search'); }
      catch (_) { /* The search field may have been detached during a layout change. */ }
    });
  }

  private searchKey(event: KeyEvent): boolean {
    if (!this.canFind()) { return false; }
    if (!this.embedMode && DesktopNavigation.isFind(event)) {
      this.requestFind();
    } else if (DesktopNavigation.isEscape(event) && this.keyword.length > 0) {
      this.findFocus.cancel();
      this.search('');
    } else { return false; }
    event.stopPropagation();
    return true;
  }

  private search(value: string, preview?: PreviewText): void {
    if (!this.available() || this.showSheet || this.vm.currentId <= 0) { return; }
    const wasComposing: boolean = this.composing;
    this.composing = (preview?.value.length ?? 0) > 0;
    if (this.composing) { this.cancelSearchTimer(); this.updateSuggestions(); return; }
    if (!wasComposing && value === this.keyword) { return; }
    this.keyword = value;
    this.cancelSearchTimer();
    if (value === '') { this.applyFilters(); return; }
    this.updateSuggestions();
    const epoch: number = this.attachment;
    this.searchTimer = setTimeout((): void => {
      if (this.current(epoch) && this.keyword === value && !this.composing && !this.vm.loading && this.vm.currentId > 0) {
        this.searchTimer = -1;
        this.applyFilters(true);
      }
    }, 180);
  }
  private submitSearch(value: string): void {
    if (!this.canFind()) { return; }
    const choice: BackpackFilterChoice | undefined = this.previewTerm(value);
    if (choice !== undefined) { this.commitTerm(choice); return; }
    this.searchNames = BackpackFilter.withName(this.searchNames, value);
    this.keyword = '';
    this.applyFilters();
  }
  private removeSearchName(name: string): void {
    if (!this.available() || this.showSheet || !this.searchNames.includes(name)) { return; }
    this.searchNames = this.searchNames.filter((value: string): boolean => value !== name);
    this.applyFilters();
  }
  private resetFilters(version: number, fromSheet: boolean): void {
    if (!this.available() || this.vm.currentId <= 0 || this.filterVersion !== version) { return; }
    if (fromSheet ? !this.currentFilters(version) : this.showSheet || this.vm.items.length > 0) { return; }
    this.keyword = '';
    this.searchNames = [];
    this.filterChoices = [];
    // Clearing the filter keeps the active ordering. Preserve this category's copy for the next visit.
    this.vm.filter.orderFor(-1);
    this.categoryIndex = 0;
    this.applyFilters();
  }
  private onRouteVisibility(): void {
    // Check the list once on return even if the other window committed before our observer was attached.
    this.projectsChanged();
  }

  private async projectsChanged(): Promise<void> {
    if (!this.attached) { return; }
    this.projectRevision++;
    this.projectsPending = true;
    await this.flushProjects();
  }

  private onBusyChanged(): void {
    if (!this.attached || !this.projectsPending) { return; }
    if (this.busy) { this.projectRevision++; }
    else { this.flushProjects(); }
  }

  private async flushProjects(): Promise<void> {
    if (!this.projectsPending || !this.available() || !this.routeVisible || !this.foreground ||
      this.vm.currentId <= 0 || this.readingProjects === this.projectRevision) { return; }
    const epoch: number = this.attachment;
    const revision: number = this.projectRevision;
    const selected: CultivateProject | undefined = this.vm.projects[this.projectIndex];
    const current: () => boolean = (): boolean => this.current(epoch) && this.projectRevision === revision &&
      this.routeVisible && this.foreground && this.available();
    this.readingProjects = revision;
    this.projectsFailed = false;
    try {
      // A restore can notify both the archive and the project list during one turn.
      await Promise.resolve();
      if (!current()) { return; }
      const ready: boolean = await this.vm.refreshProjects(current);
      if (!current()) { return; }
      if (!ready) { this.projectsFailed = true; return; }
      const index: number = selected === undefined ? -1 : this.vm.projects.indexOf(selected);
      this.projectIndex = Math.max(0, index);
      if (index < 0) { this.replaceMaterials = false; }
      this.projectsPending = false;
    } catch (_) {
      if (current()) { this.projectsFailed = true; }
    } finally {
      if (this.readingProjects === revision) { this.readingProjects = -1; }
    }
  }

  private projectReady(): boolean {
    return this.available() && this.routeVisible && this.foreground && !this.projectsPending &&
      this.showSheet && this.sheetMode === 'sync';
  }

  private projectSelection(revision: number): (index: number) => void {
    return (index: number): void => { if (this.projectRevision === revision) { this.chooseProject(index); } };
  }

  private replacementSelection(revision: number): (replace: boolean) => void {
    return (replace: boolean): void => { if (this.projectRevision === revision) { this.chooseReplacement(replace); } };
  }

  private projectPreview(revision: number): () => void {
    return (): void => { if (this.projectRevision === revision) { this.syncMaterials(); } };
  }

  private chooseProject(index: number): void {
    if (!this.projectReady() || !Number.isInteger(index) || this.vm.projects[index] === undefined ||
      index === this.projectIndex) { return; }
    this.projectRevision++;
    this.projectIndex = index;
    this.replaceMaterials = false;
  }
  private chooseReplacement(replace: boolean): void {
    if (!this.projectReady() || !this.vm.projects[this.projectIndex]) { return; }
    this.replaceMaterials = replace;
  }
  private async confirm(title: ResourceStr, message: string, action: ResourceStr): Promise<boolean> {
    if (!this.attached) { return false; }
    const epoch: number = this.attachment;
    const result: ShowDialogSuccessResponse = await this.getUIContext().getPromptAction().showDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: title, message: message,
      buttons: [{ text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') }, { text: action, color: $r('app.color.app_primary') }],
    });
    return result.index === 1 && this.current(epoch);
  }
  private async createArchive(): Promise<void> {
    if (!this.available() || !this.showSheet || this.sheetMode !== 'create') { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      await this.vm.create(this.newName, this.newUid.trim()); if (!this.current(epoch)) { return; }
      this.newName = ''; this.newUid = ''; this.showSheet = false; this.refreshList();
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }
  private async deleteArchive(): Promise<void> {
    const archive: BackpackArchive | undefined = this.vm.currentArchive();
    if (!this.available() || archive === undefined) { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (!context) { return; }
      const warning: string = context.resourceManager.getStringSync($r('app.string.bag_delete_warning').id);
      if (!await this.confirm($r('app.string.bag_delete'), `${archive.name} · UID ${archive.uid}\n${warning}`,
        $r('app.string.bag_delete')) || !this.current(epoch)) { return; }
      await this.vm.remove(archive);
      if (!this.current(epoch)) { return; }
      this.resetArchiveView();
      if (this.vm.currentId > 0) { this.refreshList(); }
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }
  private async confirmUiif(archive: BackpackArchive, summary: UiifReview): Promise<boolean> {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (!context) { return false; }
    const label = (resource: Resource): string => context.resourceManager.getStringSync(resource.id);
    const count = (resource: Resource, value: number): string => label(resource).replace(/%(?:1\$)?d/, value.toString());
    const lines: string[] = [
      label($r('app.string.ach_target')) + ' · ' + archive.name + ' · UID ' + archive.uid,
      label($r('app.string.ach_source_app')) + ' · ' + summary.source,
      summary.uid ? 'UID · ' + summary.uid : label($r('app.string.win_bag_owner')),
      count($r('app.string.win_bag_weapons'), summary.weaponCount) + '   ' +
        count($r('app.string.win_bag_relics'), summary.reliquaryCount),
      count($r('app.string.win_materials'), summary.materialCount) + '   ' +
        count($r('app.string.win_bag_furniture'), summary.furnitureCount),
      count($r('app.string.uiif_existing'), this.vm.allItems.length),
      label(summary.total === 0 ? $r('app.string.uiif_empty_replace') : $r('app.string.uiif_replace_note')),
    ];
    const choice: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
      systemMaterial: UiSurface.dialogMaterial(),
      title: $r('app.string.uiif_preview'), message: lines.join('\n'),
      buttons: [
        { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
        { text: $r('app.string.ach_mode_replace'), color: $r('app.color.danger') },
      ],
    }).catch((): undefined => undefined);
    return choice?.index === 1;
  }

  private async importFile(): Promise<void> {
    const archive: BackpackArchive | undefined = this.vm.currentArchive();
    if (!this.available() || archive === undefined) { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (context === undefined) { throw new Error('页面尚未就绪'); }
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      if (ExchangeDestination.enabled()) {
        const folder: string = await ExchangeDestination.initialFolder();
        if (!(this.current(epoch) && this.vm.currentId === archive.id)) { return; }
        if (folder) { options.defaultFilePathUri = folder; }
      }
      options.maxSelectNumber = 1; options.fileSuffixFilters = ['UIIF JSON|.json'];
      const paths: string[] = await documentPicker.select(options);
      if (paths.length === 0 || !this.current(epoch)) { return; }
      const text: string = await JsonDocument.read(paths[0], UIIFService.MAX_FILE_BYTES,
        (): boolean => this.current(epoch) && this.vm.currentId === archive.id);
      if (!this.current(epoch) || this.vm.currentId !== archive.id) { return; }
      const total: number | undefined = await this.vm.reviewFile(archive, text,
        (summary: UiifReview): Promise<boolean> => this.confirmUiif(archive, summary),
        (): boolean => this.current(epoch) && this.vm.currentId === archive.id);
      if (!this.current(epoch) || total === undefined) { return; }
      this.refreshList();
      this.toast($r('app.string.uiif_imported', total, archive.name));
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }
  private async exportFile(): Promise<void> {
    const archive: BackpackArchive | undefined = this.vm.currentArchive();
    if (!this.available() || archive === undefined) { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      const text: string = await this.vm.exportArchive(archive.id);
      if (!this.current(epoch) || this.vm.currentId !== archive.id) { return; }
      const document: JsonDocument = await JsonDocument.prepare(text, UIIFService.MAX_FILE_BYTES);
      const current = (): boolean => this.current(epoch) && this.vm.currentId === archive.id;
      if (!current()) { return; }
      const savedName: string = await ExchangeDestination.save('UIIF', document, current);
      if (savedName) {
        if (current()) { this.toast($r('app.string.library_export_written', savedName)); }
        return;
      }
      if (!current()) { return; }
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (context === undefined || !this.current(epoch)) { return; }
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [`UIIF_${archive.uid}_${Date.now()}.json`];
      const paths: string[] = await documentPicker.save(options);
      if (paths.length === 0 || !this.current(epoch)) { return; }
      await document.write(paths[0], (): boolean => this.current(epoch) && this.vm.currentId === archive.id);
      if (this.current(epoch)) { this.toast($r('app.string.uiif_exported')); }
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }
  private async saveManual(): Promise<void> {
    if (!this.available() || !this.showSheet || this.sheetMode !== 'manual') { return; }
    const kind: number = this.manualKind;
    const input: BackpackManualInput = new BackpackManualInput();
    input.itemId = this.manualId; input.kind = ['material', 'weapon', 'reliquary', 'furniture'][kind];
    input.count = this.manualCount; input.level = this.manualLevel; input.promoteLevel = this.manualPromote;
    input.affixId = this.manualAffix;
    input.affixLevel = this.manualRank > 0 ? String(this.manualRank - 1) : '';
    input.mainPropId = this.manualMain;
    input.appendPropIds = this.manualAppend;
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      await this.vm.addManual(input);
      if (!this.current(epoch)) { return; }
      this.showSheet = false;
      this.resetManualDraft();
      this.manualKind = kind;
      this.refreshList();
    }
    catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }
  private async syncMaterials(): Promise<void> {
    const archive: BackpackArchive | undefined = this.vm.currentArchive();
    const project: CultivateProject | undefined = this.vm.projects[this.projectIndex];
    if (!this.projectReady() || archive === undefined || project === undefined) { return; }
    const epoch: number = this.attachment;
    const revision: number = this.projectRevision;
    this.busy = true;
    try {
      const replace: boolean = this.replaceMaterials;
      const count: number | undefined = await this.vm.syncMaterials(archive, project, replace,
        (summary: InventoryReview): Promise<boolean> => InventoryReviewDialog.show(this.getUIContext(), summary, true, replace),
        (): boolean => this.current(epoch) && this.routeVisible && this.foreground && this.showSheet &&
          this.sheetMode === 'sync' && revision === this.projectRevision && this.vm.projects[this.projectIndex] === project);
      // The inventory transaction has already committed. A later project update cannot revoke its receipt.
      if (!this.current(epoch) || count === undefined) { return; }
      this.showSheet = false; this.toast($r('app.string.bag_inventory_synced', project.name, String(count)));
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }

  private async saveCount(): Promise<void> {
    const item: BackpackItem | undefined = this.selected;
    if (!this.available() || item === undefined) { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      await this.vm.updateCount(item, this.editCount); if (!this.current(epoch)) { return; }
      this.refreshEditedRow(item);
      this.toast($r('app.string.bag_quantity_saved'));
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }

  private async removeItem(): Promise<void> {
    const item: BackpackItem | undefined = this.selected;
    if (!this.available() || item === undefined) { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      if (!await this.confirm('移除物品记录', `仅从「${this.title()}」移除 ${item.name}（${item.instanceId}）？此操作无法撤销。`,
        '移除此项') || !this.current(epoch)) { return; }
      await this.vm.removeItem(item); if (!this.current(epoch)) { return; } this.refreshList(); this.showSheet = false;
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }

  private async categorize(index: number): Promise<void> {
    const item: BackpackItem | undefined = this.selected;
    if (!this.available() || item === undefined) { return; }
    const epoch: number = this.attachment;
    this.busy = true;
    try {
      await this.vm.categorize(item, [2, 3, 4, 5, 6, 7, 9][index]); if (!this.current(epoch)) { return; }
      this.refreshEditedRow(item);
    } catch (e) { if (this.current(epoch)) { this.toast((e as Error).message); } }
    finally { if (this.current(epoch)) { this.busy = false; } }
  }

  @Builder
  header() {
    Column() {
      PageHeader({ title: $r('app.string.ui_nav_backpack'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp }) {
        if (this.vm.archives.length > 0) {
          Button($r('app.string.ui_cultivation_add_project_action'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).hoverEffect(HoverEffect.Highlight)
            .enabled(this.available()).onClick(() => this.openSheet('create'))
        }
      }
      if (this.vm.archives.length > 0 && !(this.searchFocused && this.keyboardTopVp > 0)) {
        if (this.isWide) {
          Row({ space: 12 }) {
            Column() { this.archivePicker() }.width('32%')
            Column() { this.archiveActions() }.layoutWeight(1)
          }.width('100%').padding({ left: 16, right: 16, bottom: 6 })
        } else {
          Column({ space: 4 }) {
            this.archivePicker()
            this.archiveActions()
          }.width('100%').padding({ left: 16, right: 16, bottom: 6 })
        }
      }
    }
  }

  @Builder
  private archivePicker() {
    Select(this.archiveOptions()).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
      .selected(this.archiveIndex()).value(this.title()).width('100%').height(44)
      .accessibilityDescription($r('app.string.bag_archive_select'))
      .enabled(this.available()).hoverEffect(HoverEffect.Highlight).onSelect((index: number) => { this.selectArchive(index); })
  }

  @Builder
  private archiveActions() {
    Scroll() {
      Row({ space: 8 }) {
        Button($r('app.string.ui_action_import'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.importFile())
        Button($r('app.string.ui_action_export'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.exportFile())
        Button($r('app.string.bag_manual'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.openSheet('manual'))
        Button($r('app.string.bag_sync'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.openSheet('sync'))
        Button($r('app.string.ui_character_configure_score'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.openScore())
        Divider().vertical(true).height(24).color($r('app.color.divider')).accessibilityLevel('no')
        Button($r('app.string.bag_delete'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).fontColor($r('app.color.danger_text'))
          .height(44).focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.deleteArchive())
      }.enabled(this.available()).padding({ left: 2, right: 2 })
    }.width('100%').height(52).align(Alignment.Start)
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(true, this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  private firstArchive() {
    Scroll() {
      Column({ space: 14 }) {
        NavIcon({ name: 'Backpack', iconSize: 60 }).accessibilityLevel('no')
        Text($r('app.string.bag_empty')).fontSize(18).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center).width('100%')
        Text($r('app.string.bag_header_hint')).fontSize(14).fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center).width('100%')
        Button($r('app.string.bag_create_title'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .constraintSize({ minHeight: 44, minWidth: 152 }).margin({ top: 4 })
          .hoverEffect(HoverEffect.Highlight).enabled(this.available()).onClick(() => this.openSheet('create'))
      }.width('100%').constraintSize({ maxWidth: 480 }).padding(this.isWide ? 32 : 20)
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    }.layoutWeight(1).width('100%').align(Alignment.Center)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel)).padding({ left: 16, right: 16, top: 8, bottom: 32 })
  }

  @Builder
  categoryTab(category: number) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        Text(this.categoryLabel(category)).fontSize(13).maxLines(1)
          .fontColor(this.categoryIndex === category + 1 ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
        Text(String(this.vm.categoryCounts[category + 1] ?? 0)).fontSize(11).fontColor($r('app.color.text_secondary'))
      }
    }
    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
    .height(44).padding({ left: 12, right: 12 }).borderRadius(10)
    .border({ width: 1, color: this.categoryIndex === category + 1 ? $r('app.color.app_primary') : $r('app.color.card_stroke') })
    .accessibilityGroup(true).accessibilitySelected(this.categoryIndex === category + 1)
    .hoverEffect(HoverEffect.Highlight).enabled(this.available()).onClick((): void => this.selectCategory(category + 1))
  }

  @Builder
  filters() {
    Column({ space: 8 }) {
      Search({ value: this.keyword, placeholder: $r('app.string.bag_equipment_search') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .id('backpack-search').enabled(this.available() && this.hasTermRoom())
        .onFocus((): void => { this.searchFocused = true; })
        .onBlur((): void => { this.searchFocused = false; this.composing = false; })
        .onKeyPreIme((event: KeyEvent): boolean => this.searchKey(event))
        .searchButton($r('app.string.ui_settings_page_label_add_profile'),
          { fontSize: 13, fontColor: $r('app.color.app_primary_text') })
        .onChange((value: string, preview?: PreviewText): void => this.search(value, preview))
        .onSubmit((value: string): void => this.submitSearch(value))
      if (this.searchNames.length + this.filterChoices.length + this.suggestions.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.suggestions, (choice: BackpackFilterChoice) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 6 }) {
                  Text('＋').fontSize(14).fontColor($r('app.color.app_primary_text')).accessibilityLevel('no')
                  Text(this.filterLabel(choice)).fontSize(13).fontColor($r('app.color.app_primary_text'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
                }
              }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).constraintSize({ maxWidth: 224 }).enabled(this.available())
              .accessibilityGroup(true).accessibilityDescription($r('app.string.ui_settings_page_label_add_profile'))
              .hoverEffect(HoverEffect.Highlight).onClick(this.termAction(choice, this.termRevision, true))
            }, (choice: BackpackFilterChoice): string => `option_${this.termRevision}_${choice.kind}_${choice.code}`)
            ForEach(this.filterChoices, (choice: BackpackFilterChoice) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 6 }) {
                  Text(this.filterLabel(choice)).fontSize(12).fontColor($r('app.color.text_primary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
                  Text('×').fontSize(14).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
                }
              }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).constraintSize({ maxWidth: 224 }).enabled(this.available())
              .accessibilityGroup(true).accessibilityDescription($r('app.string.ui_action_remove'))
              .hoverEffect(HoverEffect.Highlight).onClick(this.termAction(choice, this.termRevision, false))
            }, (choice: BackpackFilterChoice): string => `active_${this.termRevision}_${choice.kind}_${choice.code}`)
            ForEach(this.searchNames, (name: string) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 6 }) {
                  Text(name).fontSize(12).fontColor($r('app.color.text_primary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
                  Text('×').fontSize(13).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
                }
              }
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).constraintSize({ maxWidth: 224 }).hoverEffect(HoverEffect.Highlight).enabled(this.available())
              .accessibilityGroup(true).accessibilityDescription($r('app.string.bag_remove_search'))
              .onClick(() => this.removeSearchName(name))
            }, (name: string): string => name)
          }
        }.width('100%').height(48).align(Alignment.Start).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto)
          .fadingEdge(true, UiSurface.scrollEdge(true, this.surfaceMode, this.surfaceLevel))
      }
      Row({ space: 8 }) {
        if (this.isWide) {
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.categories, (category: number) => { this.categoryTab(category) },
                (category: number): string => 'bag-category-' + category)
            }
          }.layoutWeight(1).height(44).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto)
            .fadingEdge(true, UiSurface.scrollEdge(true, this.surfaceMode, this.surfaceLevel))
            .align(Alignment.Start)
        } else {
          Select(this.options(this.categoryLabels())).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
            .selected(this.categoryIndex).value(this.categoryLabel(this.categoryIndex - 1))
            .layoutWeight(1).height(44).enabled(this.available()).hoverEffect(HoverEffect.Highlight)
            .onSelect((index: number) => this.selectCategory(index))
        }
        Button(this.filterChoices.length + this.sortRules.length > 0 ?
          $r('app.string.ui_filter_count', this.filterChoices.length + this.sortRules.length) :
          $r('app.string.bag_filter_sort'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).constraintSize({ maxWidth: '48%' })
          .hoverEffect(HoverEffect.Highlight).enabled(this.available()).onClick(() => this.openSheet('filters'))
      }.width('100%')
      if (this.vm.scoreSettings.warning.length > 0) {
        Text($r('app.string.bag_score_damaged')).fontSize(12).fontColor($r('app.color.danger_text')).width('100%')
      }
      Row() {
        Text($r('app.string.bag_count', this.vm.items.length, this.vm.categoryCounts[this.categoryIndex] ?? 0))
          .fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        if (this.isWide && this.hasTermRoom()) {
          Text('Ctrl+F').fontSize(11).fontColor($r('app.color.text_secondary'))
        }
      }.width('100%')
    }.padding({ left: 16, right: 16, bottom: 10 })
  }

  @Builder
  filterControl(kind: BackpackFilterKind, title: ResourceStr, version: number) {
    if (this.canAddFilter() && this.availableFilterChoices(kind).length > 0) {
      BackpackFilterSelect({ labels: this.filterLabels(kind, title),
        onChoose: (index: number) => this.chooseFilter(kind, index, version) })
    }
  }

  @Builder
  filterSheet(version: number) {
    Column({ space: 10 }) {
      Text($r('app.string.ui_filter')).fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
      Text($r('app.string.bag_count', this.vm.items.length, this.vm.categoryCounts[this.categoryIndex] ?? 0))
        .fontSize(13).fontColor($r('app.color.text_secondary'))
      if (this.filterChoices.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.filterChoices, (choice: BackpackFilterChoice) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 4 }) {
                Text(this.filterLabel(choice)).fontSize(12).fontColor($r('app.color.text_primary'))
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
                Text('×').fontSize(12).fontColor($r('app.color.text_primary')).accessibilityLevel('no')
              }
            }
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .constraintSize({ minHeight: 44, maxWidth: '96%' }).margin({ right: 6, bottom: 6 })
              .accessibilityGroup(true).accessibilityDescription($r('app.string.ui_action_remove'))
              .hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.removeFilter(choice, version))
          }, (choice: BackpackFilterChoice): string => `${choice.kind}:${choice.code}:${choice.label}`)
        }.width('100%')
      }
      this.filterControl(BackpackFilterKind.Rarity, $r('app.string.ui_backpack_sort_quality'), version)
      if (this.categoryIndex === BackpackCategory.Weapon + 1) {
        this.filterControl(BackpackFilterKind.WeaponType, $r('app.string.wiki_weapon_type'), version)
      }
      if (this.categoryIndex === BackpackCategory.Reliquary + 1) {
        this.filterControl(BackpackFilterKind.EquipType, $r('app.string.bag_equip_type'), version)
        this.filterControl(BackpackFilterKind.Set, $r('app.string.bag_set_name'), version)
        this.filterControl(BackpackFilterKind.Mark, $r('app.string.bag_mark'), version)
        this.filterControl(BackpackFilterKind.Purchased, $r('app.string.bag_purchased_title'), version)
      }
      if (this.categoryIndex === BackpackCategory.Weapon + 1 || this.categoryIndex === BackpackCategory.Reliquary + 1) {
        this.filterControl(BackpackFilterKind.Equipped, $r('app.string.bag_equipment_state'), version)
      }
      if (this.categoryIndex === 0 || this.categoryIndex === BackpackCategory.Weapon + 1 || this.categoryIndex === BackpackCategory.Reliquary + 1) {
        this.filterControl(BackpackFilterKind.Owner, $r('app.string.bag_owner_filter'), version)
        this.filterControl(BackpackFilterKind.Lock, $r('app.string.bag_lock'), version)
      }
      if (this.categoryIndex === BackpackCategory.Food + 1) {
        this.filterControl(BackpackFilterKind.FoodType, $r('app.string.bag_food_type'), version)
        this.filterControl(BackpackFilterKind.FoodQuality, $r('app.string.bag_food_quality'), version)
      }
      Text($r('app.string.bag_sort')).fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
      ForEach(this.sortRules, (rule: BackpackSortRule) => {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          Text(this.sortLabel(rule.key)).fontSize(14).fontColor($r('app.color.text_primary'))
            .width(this.isWide ? '40%' : '100%').padding({ top: 4, bottom: 4 })
          Row({ space: 8 }) {
            Button(rule.descending ? $r('app.string.bag_desc') : $r('app.string.bag_asc'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).layoutWeight(1).fontSize(12).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.changeSortRule(rule.key, false, version))
            Button($r('app.string.ui_action_remove'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).layoutWeight(1).fontSize(12).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.changeSortRule(rule.key, true, version))
          }.width(this.isWide ? '60%' : '100%')
        }.width('100%')
      }, (rule: BackpackSortRule): string => `${rule.key}:${rule.descending}`)
      if (this.availableSortKeys().length > 0) {
        BackpackFilterSelect({ labels: this.sortLabels(),
          onChoose: (index: number) => this.addSortRule(index, version) })
      }
      Row({ space: 8 }) {
        Button($r('app.string.ui_clear_filters'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).layoutWeight(1).hoverEffect(HoverEffect.Highlight).onClick(() => this.resetFilters(version, true))
        Button($r('app.string.cultivate_done'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .height(44).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
          .onClick((): void => { if (this.currentFilters(version)) { this.showSheet = false; } })
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private rowType(item: BackpackItem): ResourceStr {
    if (item.kind === 'weapon' && item.weaponType > 0) {
      return BackpackLabels.choice(new BackpackFilterChoice(BackpackFilterKind.WeaponType, item.weaponType,
        WikiMetaService.weaponTypeName(item.weaponType)));
    }
    if (item.kind === 'reliquary' && item.equipType > 0) {
      return BackpackLabels.choice(new BackpackFilterChoice(BackpackFilterKind.EquipType, item.equipType, `#${item.equipType}`));
    }
    return this.categoryLabel(item.category);
  }

  private subStatColor(stat: BackpackSubStat): ResourceColor {
    if (stat.state === BackpackStatState.Crit) { return $r('app.color.app_primary_text'); }
    if (stat.state === BackpackStatState.Effective) { return $r('app.color.text_primary'); }
    return $r('app.color.text_secondary');
  }

  private rowSelected(item: BackpackItem): boolean {
    const selected: BackpackItem | undefined = this.selected;
    return this.isWide && selected !== undefined && selected.archiveId === item.archiveId &&
      selected.instanceId === item.instanceId && selected.displayVersion === item.displayVersion && selected.rawJson === item.rawJson;
  }

  private inspectRow(item: BackpackItem): void {
    if (!this.available() || this.showSheet || !this.vm.ownsItem(item, true)) { return; }
    this.selected = item;
    this.editCount = String(item.count);
    if (this.isWide) { this.revealItem(); } else { this.openSheet('details'); }
  }

  @Builder
  private relicStat(stat: BackpackSubStat, complete: boolean) {
    Row({ space: 8 }) {
      Text() {
        Span(BackpackLabels.subStat(stat.property))
        if (BackpackLabels.percentWeight(stat.property)) { Span('%') }
      }.fontSize(13).fontColor(this.subStatColor(stat)).layoutWeight(1)
      if (stat.state === BackpackStatState.Inactive) {
        Text($r('app.string.bag_pending_stat', BackpackScoring.statAmount(stat)))
          .fontSize(12).fontColor(this.subStatColor(stat)).textAlign(TextAlign.End).constraintSize({ maxWidth: '55%' })
      } else {
        Text(BackpackScoring.statAmount(stat))
          .fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.subStatColor(stat))
        if (stat.rolls > 0) {
          if (complete) { ReliquaryScaleMark({ amount: stat.rolls - 1, rolls: true }) }
          Text($r('app.string.bag_relic_upgrades', stat.rolls - 1))
            .fontSize(11).fontColor(this.subStatColor(stat)).textAlign(TextAlign.End).constraintSize({ maxWidth: '38%' })
        }
      }
    }.width('100%')
  }

  @Builder
  private relicStats(item: BackpackItem) {
    Column({ space: 5 }) {
      ForEach(item.score.stats, (stat: BackpackSubStat) => {
        this.relicStat(stat, item.score.available)
      }, (stat: BackpackSubStat): string => `${item.score.available}:${stat.property}:${stat.rawValue}:${stat.rolls}:${stat.state}`)
      ForEach(item.score.inactive, (stat: BackpackSubStat) => {
        this.relicStat(stat, false)
      }, (stat: BackpackSubStat): string => `pending_${stat.property}:${stat.rawValue}`)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private itemHeader(item: BackpackItem) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        MetaIcon({ category: item.iconCategory, name: item.icon, iconSize: 48, passive: true, previewOnly: true })
        if (this.vm.equippedAvatarIcon(item.equippedAvatarId).length > 0) {
          MetaIcon({ category: 'AvatarIcon', name: this.vm.equippedAvatarIcon(item.equippedAvatarId),
            iconSize: 24, remoteFallback: false, passive: true })
            .borderRadius(12).backgroundColor($r('app.color.card_inner_tint'))
        }
      }.accessibilityLevel('no')
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (item.kind === 'reliquary') {
            Text(`+${Math.max(0, item.level - 1)}`).fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          } else if (item.kind === 'weapon') {
            Text(`Lv.${item.level}`).fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          } else {
            Text(`× ${item.count}`).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          }
        }.width('100%')
        Text() {
          Span(this.rowType(item))
          if (item.rarity > 0) { Span(' · ' + '★'.repeat(Math.min(5, item.rarity))) }
          Span(` · #${item.itemId}`)
        }.fontSize(11).fontColor($r('app.color.text_secondary'))
        if (item.kind === 'weapon') {
          Text() {
            Span($r('app.string.bag_equipment_ascension', item.promoteLevel))
            if (BackpackCatalog.weaponRank(item) !== undefined) {
              Span(' · ')
              Span($r('app.string.wiki_refinement_rank', BackpackCatalog.weaponRank(item) ?? 0))
            }
          }.fontSize(12).fontColor($r('app.color.text_primary'))
        } else if (item.setName.length > 0) {
          Text(item.setName).fontSize(12).fontColor($r('app.color.text_primary'))
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(22).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
    }.width('100%')
  }

  @Builder
  private itemStatus(item: BackpackItem) {
    Flex({ wrap: FlexWrap.Wrap }) {
      if ((item.equippedAvatarId ?? 0) > 0) {
        Text() {
          Span($r('app.string.bag_equipped'))
          Span(' · ' + this.vm.equippedAvatarName(item.equippedAvatarId))
        }.fontSize(12).fontColor($r('app.color.app_primary_text')).margin({ right: 10 })
      }
      if (item.isLocked === true) {
        Text($r('app.string.bag_locked')).fontSize(12).fontColor($r('app.color.text_secondary')).margin({ right: 10 })
      }
      if (item.isMarked === true) {
        Text($r('app.string.bag_marked')).fontSize(12).fontColor($r('app.color.app_primary_text')).margin({ right: 10 })
      }
      if ((item.purchasedAppendPropIds?.length ?? 0) > 0) {
        Text($r('app.string.bag_purchased')).fontSize(12).fontColor($r('app.color.app_primary_text'))
      }
    }.width('100%')
  }

  @Builder
  itemRow(item: BackpackItem) {
    Column({ space: 7 }) {
      this.itemHeader(item)
      if ((item.equippedAvatarId ?? 0) > 0 || item.isLocked === true || item.isMarked === true ||
        (item.purchasedAppendPropIds?.length ?? 0) > 0) {
        this.itemStatus(item)
      }
      if (item.kind === 'reliquary') {
        Divider().color($r('app.color.divider'))
        Row({ space: 8 }) {
          Text(item.mainStat || $r('app.string.bag_relic_main_id', item.mainPropId))
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
          if (item.score.available) { ReliquaryScaleMark({ amount: item.score.value }) }
          Text() {
            Span($r('app.string.bag_score'))
            Span(item.score.available ? ' ' + item.score.value.toFixed(1) : ' —')
          }.fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
        }.width('100%')
        this.relicStats(item)
      }
    }.width('100%').padding(12).borderRadius(12).attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .border({ width: 1, color: this.rowSelected(item) ? $r('app.color.app_primary') : $r('app.color.card_stroke') })
      .hoverEffect(HoverEffect.Highlight)
      .focusable(true).enabled(this.available()).onClick((): void => this.inspectRow(item))
      .accessibilityGroup(true).accessibilitySelected(this.rowSelected(item)).accessibilityDescription($r('app.string.bag_equipment_details'))
  }

  @Builder
  private identityLine(label: Resource, text: ResourceStr) {
    Row({ space: 8 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).constraintSize({ maxWidth: '44%' })
      Text(text).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
        .wordBreak(WordBreak.BREAK_ALL).textAlign(TextAlign.End).copyOption(CopyOptions.InApp)
    }.width('100%').constraintSize({ minHeight: 26 })
  }

  @Builder
  private loadout() {
    Button(this.loadoutOwner > 0 ? $r('app.string.ui_info_bar_panel_contract_content') :
      $r('app.string.bag_owner_loadout'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .width('100%').constraintSize({ minHeight: 44 })
      .enabled(this.available()).onClick((): void => this.toggleLoadout())
    if (this.loadoutOwner > 0) {
      List({ space: 6 }) {
        LazyForEach(this.loadoutSource, (item: BackpackItem) => {
          ListItem() {
            BackpackLoadoutRow({
              itemName: item.name, iconCategory: item.iconCategory, iconName: item.icon,
              levelText: item.kind === 'weapon' ? `Lv.${item.level}` : `+${item.level > 0 ? item.level - 1 : 0}`,
              subtitle: item.mainStat || item.instanceId, activeItem: this.selected?.instanceId === item.instanceId,
              blocked: !this.attached || this.busy || this.vm.loading, selectionKey: `${this.loadoutEpoch}:${item.instanceId}`,
              onInspect: this.chooseEquipment
            }).reuseId('backpack-loadout')
          }
        }, (item: BackpackItem): string => this.vm.itemKey(item) + ':' + (this.selected?.instanceId === item.instanceId))
      }.width('100%').constraintSize({ maxHeight: 264 }).cachedCount(2).scrollBar(BarState.Auto)
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }
  }

  @Builder
  details() {
    if (this.selected !== undefined) {
      Column({ space: 12 }) {
        Row({ space: 12 }) {
          MetaIcon({ category: this.selected.iconCategory, name: this.selected.icon, iconSize: 48, remoteFallback: false })
          Column({ space: 4 }) {
            Text(this.selected.name).fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              .width('100%').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp)
            if (this.vm.details.type.length > 0) {
              Text(this.vm.details.type).fontSize(13).fontColor($r('app.color.text_secondary'))
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ right: this.isWide ? 0 : 24 })
        Text() {
          if (this.selected.kind === 'reliquary') {
            Span(`+${Math.max(0, this.selected.level - 1)} · `)
            Span(this.selected.mainStat || $r('app.string.bag_relic_main_id', this.selected.mainPropId))
            Span(' · ')
            Span($r('app.string.bag_score_substat_count', this.selected.appendPropIds.length))
          } else if (this.selected.kind === 'weapon') {
            Span(`Lv.${this.selected.level} · `)
            Span($r('app.string.bag_equipment_ascension', this.selected.promoteLevel))
            Span(' · ')
            Span($r('app.string.wiki_refinement'))
            Span(' ')
            Span(BackpackLabels.refinements(this.selected))
          } else {
            Span($r('app.string.ui_backpack_sort_count'))
            Span(' ' + String(this.selected.count))
          }
        }.fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
        if (this.vm.details.description.length > 0) {
          Text(this.vm.details.description).fontSize(13).fontColor($r('app.color.text_secondary'))
            .copyOption(CopyOptions.LocalDevice)
        }
        if (this.selected.setName.length > 0) {
          Text(this.selected.setName)
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
        }
        ForEach(this.vm.details.setEffects, (effect: string) => {
          Text(effect).fontSize(13).fontColor($r('app.color.text_primary')).copyOption(CopyOptions.LocalDevice)
        }, (effect: string, index: number): string => `${index}:${effect}`)
        if (this.selected.kind === 'weapon' || this.selected.kind === 'reliquary') {
          Row({ space: 8 }) {
            if (this.vm.equippedAvatarIcon(this.selected.equippedAvatarId).length > 0) {
              MetaIcon({ category: 'AvatarIcon', name: this.vm.equippedAvatarIcon(this.selected.equippedAvatarId),
                iconSize: 32, remoteFallback: false })
            }
            Text() {
              if (this.selected.equippedAvatarId === undefined) { Span($r('app.string.bag_unknown_equipped')) }
              else if (this.selected.equippedAvatarId === 0) { Span($r('app.string.bag_unequipped')) }
              else {
                Span($r('app.string.bag_equipped'))
                Span(' · ' + this.vm.equippedAvatarName(this.selected.equippedAvatarId))
              }
            }.fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          }
        }
        if (this.vm.equipment(this.selected.equippedAvatarId ?? 0).length > 1) { this.loadout() }
        ForEach([this.selected], (item: BackpackItem) => {
          Column({ space: 2 }) {
            this.identityLine($r('app.string.bag_identity_label'), String(item.itemId))
            this.identityLine($r('app.string.bag_identity_local'), item.instanceId)
            this.identityLine($r('app.string.bag_identity_guid'), item.guid || $r('app.string.bag_identity_unknown'))
            Text() {
              Span(item.isLocked === undefined ? $r('app.string.bag_unknown_lock') :
                item.isLocked ? $r('app.string.bag_locked') : $r('app.string.bag_unlocked'))
              Span(' · ')
              Span(item.isMarked === undefined ? $r('app.string.bag_unknown_mark') :
                item.isMarked ? $r('app.string.bag_marked') : $r('app.string.bag_unmarked'))
            }.fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          }.width('100%')
        }, (item: BackpackItem): string => 'identity_' + this.vm.itemKey(item))
        if (this.selected.kind === 'reliquary') {
          if (this.selected.mainStat.length > 0) {
            Text($r('app.string.bag_relic_main_id', this.selected.mainPropId))
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }
          if (this.selected.purchasedAppendPropIds === undefined || this.selected.purchasedAppendPropIds.length === 0) {
            Text(this.selected.purchasedAppendPropIds === undefined ? $r('app.string.bag_unknown_defined') : $r('app.string.bag_not_purchased'))
              .fontSize(13).fontColor($r('app.color.text_secondary'))
          } else {
            Text($r('app.string.bag_purchased_title')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(BackpackLabels.definedProperties(this.selected.purchasedAppendPropIds), (property: number) => {
                Text() {
                  Span(BackpackLabels.subStat(property))
                  if (BackpackLabels.percentWeight(property)) { Span('%') }
                }.fontSize(13).fontColor($r('app.color.text_secondary')).margin({ right: 12, bottom: 4 })
              }, (property: number): string => `${this.localeVersion}_${property}`)
            }.width('100%')
          }
          Text($r('app.string.bag_score_substat_ids')).fontSize(13).fontColor($r('app.color.text_secondary'))
          Text(this.selected.appendPropIds.length > 0 ? this.selected.appendPropIds.join(', ') :
            $r('app.string.bag_score_not_provided'))
            .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
            .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp)
          ForEach([this.selected], (item: BackpackItem) => {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                if (item.score.available) { ReliquaryScaleMark({ amount: item.score.value }) }
                Text() {
                  Span(BackpackLabels.scoreSummary(item.score))
                  if (item.score.available) {
                    Span(' · ')
                    Span(BackpackLabels.scoreName(item.score))
                  }
                }.fontSize(15).fontWeight(FontWeight.Medium)
                  .fontColor(item.score.available ? $r('app.color.app_primary_text') : $r('app.color.notice_text'))
                  .layoutWeight(1)
              }.width('100%')
              this.relicStats(item)
              if (item.score.inactiveUnknownIds.length > 0) {
                Text($r('app.string.bag_pending_stat', '#' + item.score.inactiveUnknownIds.join(', #')))
                  .fontSize(13).fontColor($r('app.color.text_secondary'))
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
          }, (item: BackpackItem): string => this.vm.itemKey(item))
          Text($r('app.string.bag_score_explanation'))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }
        if (this.selected.kind === 'material' || this.selected.kind === 'furniture') {
          Text($r('app.string.ui_backpack_sort_count')).fontSize(13).fontColor($r('app.color.text_secondary'))
          Row({ space: 8 }) {
            TextInput({ text: this.editCount, placeholder: $r('app.string.ui_backpack_sort_count') })
              .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
              .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number)
              .layoutWeight(1).height(44).enabled(this.available()).enterKeyType(EnterKeyType.Done)
              .onChange((value: string) => this.editCount = value).onSubmit(() => this.saveCount())
            Button($r('app.string.ui_action_save'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44).hoverEffect(HoverEffect.Highlight).enabled(this.available()).onClick(() => this.saveCount())
          }.width('100%')
        }
        if (this.selected.kind === 'material') {
          Text($r('app.string.bag_score_local_category')).fontSize(12).fontColor($r('app.color.text_secondary'))
          Select(this.options([this.categoryLabel(2), this.categoryLabel(3), this.categoryLabel(4), this.categoryLabel(5),
            this.categoryLabel(6), this.categoryLabel(7), $r('app.string.bag_auto_category')]))
            .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel)).hoverEffect(HoverEffect.Highlight)
            .width('100%').height(44).value(this.categoryLabel(this.selected.category)).enabled(this.available())
            .onSelect((index: number) => this.categorize(index))
        }
        Divider().color($r('app.color.divider'))
        Button($r('app.string.ui_action_remove'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).fontColor($r('app.color.danger_text'))
          .height(44).hoverEffect(HoverEffect.Highlight).enabled(this.available()).onClick(() => this.removeItem())
        Text($r('app.string.bag_score_raw_entry')).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(this.selected.rawJson.substring(0, 4000)).fontSize(12).fontFamily('monospace')
          .width('100%').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.InApp)
        if (this.selected.rawJson.length > 4000) {
          Text($r('app.string.bag_score_preview_limit', 4000)).fontSize(12).fontColor($r('app.color.text_secondary'))
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(this.isWide ? 20 : 0)
    } else { EmptyState({ text: $r('app.string.bag_score_select_item') }) }
  }

  @Builder
  sheetContent() {
    Scroll(this.sheetScroll) {
      Column({ space: 14 }) {
        if (this.sheetMode === 'score') {
          ReliquaryScoreEditor({
            initialProfile: this.scoreEdit.profile,
            savedProfiles: this.vm.scoreSettings.profiles,
            warning: this.vm.scoreSettings.warning,
            onConfirm: this.scoreConfirmation(this.scoreEdit),
            onCancel: () => { this.showSheet = false; }
          })
        } else if (this.sheetMode === 'filters') {
          ForEach([this.filterVersion], (version: number) => {
            this.filterSheet(version)
          }, (version: number): string => 'bag-filters-' + version)
        } else if (this.sheetMode === 'create') {
          Text($r('app.string.bag_create_title')).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Text($r('app.string.bag_file_id')).fontSize(13).fontColor($r('app.color.text_secondary'))
          TextInput({ text: this.newName, placeholder: $r('app.string.bag_archive_name') })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).maxLength(80)
            .enterKeyType(EnterKeyType.Next).onChange((value: string) => this.newName = value)
          TextInput({ text: this.newUid, placeholder: $r('app.string.win_bag_uid') })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number).maxLength(10)
            .enterKeyType(EnterKeyType.Done).onChange((value: string) => this.newUid = value).onSubmit(() => this.createArchive())
          Button($r('app.string.bag_create'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(44).width('100%').enabled(this.available()).onClick(() => this.createArchive())
        } else if (this.sheetMode === 'manual') {
          Text($r('app.string.bag_manual')).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Select(this.options(this.manualKindLabels())).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
            .width('100%').height(44).enabled(this.available()).hoverEffect(HoverEffect.Highlight)
            .selected(this.manualKind).value(this.manualKindLabels()[this.manualKind])
            .onSelect((index: number) => this.manualKind = index)
          TextInput({ text: this.manualId, placeholder: $r('app.string.bag_item_id') })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number).onChange((value: string) => this.manualId = value)
          if (this.manualKind === 0 || this.manualKind === 3) {
            TextInput({ text: this.manualCount, placeholder: $r('app.string.bag_manual_count') })
              .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
              .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number)
              .enterKeyType(EnterKeyType.Done).onChange((value: string) => this.manualCount = value).onSubmit(() => this.saveManual())
          } else {
            Text(this.manualKind === 2 ? $r('app.string.bag_manual_artifact') : $r('app.string.bag_manual_weapon')).fontSize(12).fontColor($r('app.color.text_secondary'))
            TextInput({ text: this.manualLevel, placeholder: $r('app.string.ui_base_value_slider_level') })
              .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
              .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
              .type(InputType.Number).onChange((value: string) => this.manualLevel = value)
            if (this.manualKind === 1) {
              TextInput({ text: this.manualPromote, placeholder: $r('app.string.bag_manual_ascension') })
                .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
                .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number).onChange((value: string) => this.manualPromote = value)
              Text($r('app.string.wiki_refinement')).fontSize(13).fontColor($r('app.color.text_secondary'))
              Select(this.options(this.manualRankLabels()))
                .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
                .selected(this.manualRank).value(this.manualRankLabels()[this.manualRank])
                .width('100%').height(44).enabled(this.available()).hoverEffect(HoverEffect.Highlight)
                .accessibilityDescription($r('app.string.wiki_refinement'))
                .onSelect((rank: number): void => this.chooseManualRank(rank))
              if (this.manualRank > 0) {
                TextInput({ text: this.manualAffix, placeholder: $r('app.string.bag_manual_affix') })
                  .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
                  .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number)
                  .maxLength(10).enabled(this.available()).enterKeyType(EnterKeyType.Done)
                  .onChange((value: string): void => { this.manualAffix = value; }).onSubmit(() => this.saveManual())
              }
            } else {
              TextInput({ text: this.manualMain, placeholder: $r('app.string.bag_manual_main') })
                .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
                .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number).onChange((value: string) => this.manualMain = value)
              TextInput({ text: this.manualAppend, placeholder: $r('app.string.bag_manual_sub') })
                .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
                .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
              .enterKeyType(EnterKeyType.Done).onChange((value: string) => this.manualAppend = value).onSubmit(() => this.saveManual())
            }
          }
          Text($r('app.string.bag_manual_note')).fontSize(12).fontColor($r('app.color.text_secondary'))
          Button($r('app.string.bag_manual_add'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(44).width('100%').enabled(this.available()).hoverEffect(HoverEffect.Highlight).onClick(() => this.saveManual())
        } else if (this.sheetMode === 'sync') {
          Text($r('app.string.bag_sync')).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Text(this.title()).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
          if (this.projectsPending && this.projectsFailed) {
            Text($r('app.string.ui_read_failed')).fontSize(13).fontColor($r('app.color.text_secondary'))
            Button($r('app.string.common_retry'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).width('100%').hoverEffect(HoverEffect.Highlight)
              .enabled(this.available()).onClick((): void => { this.flushProjects(); })
          } else if (this.projectsPending) {
            Text($r('app.string.common_loading')).fontSize(13).fontColor($r('app.color.text_secondary'))
          } else if (this.vm.projects.length === 0) {
            EmptyState({ text: $r('app.string.bag_inventory_create_plan') })
          } else {
            Select(this.options(this.vm.projects.map((project: CultivateProject): string => project.name)))
              .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel)).selected(this.projectIndex)
              .width('100%').height(44).hoverEffect(HoverEffect.Highlight).enabled(this.available())
              .value(this.vm.projects[this.projectIndex]?.name ?? '').onSelect(this.projectSelection(this.projectRevision))
            Row({ space: 8 }) {
              Checkbox({ name: 'replace' }).select(this.replaceMaterials)
                .accessibilityText($r('app.string.stock_replace')).hoverEffect(HoverEffect.Highlight)
                .onChange(this.replacementSelection(this.projectRevision))
              Text($r('app.string.stock_replace')).fontSize(14).fontColor($r('app.color.text_primary'))
                .layoutWeight(1).accessibilityLevel('no')
            }.width('100%').constraintSize({ minHeight: 44 }).enabled(this.available())
            Text(this.replaceMaterials ? $r('app.string.stock_replace_note') : $r('app.string.stock_bag_note'))
              .fontSize(13).fontColor(this.replaceMaterials ? $r('app.color.danger_text') : $r('app.color.text_secondary'))
            Button($r('app.string.bag_sync_preview'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44).width('100%').hoverEffect(HoverEffect.Highlight).enabled(this.projectReady())
              .onClick(this.projectPreview(this.projectRevision))
          }
        } else { this.details() }
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  private emptyResults() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.vm.allItems.length === 0) {
          EmptyState({ icon: 'Backpack', text: $r('app.string.bag_no_items') })
          Button($r('app.string.ui_action_import'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(44).hoverEffect(HoverEffect.Highlight).enabled(this.available()).onClick(() => this.importFile())
          Button($r('app.string.bag_manual'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).hoverEffect(HoverEffect.Highlight).enabled(this.available()).onClick(() => this.openSheet('manual'))
        } else {
          EmptyState({ text: $r('app.string.bag_no_matches') })
          ForEach([this.filterVersion], (version: number) => {
            Button($r('app.string.ui_clear_filters'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44).hoverEffect(HoverEffect.Highlight).enabled(this.available())
              .onClick(() => this.resetFilters(version, false))
          }, (version: number): string => 'bag-clear-' + version)
        }
      }.width('100%').constraintSize({ maxWidth: 480 }).padding({ top: 12, bottom: 20 })
    }.layoutWeight(1).height('100%').align(Alignment.Center)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
        this.header()
        if (this.vm.message.length > 0) {
          Text(this.vm.message).fontColor($r('app.color.danger_text')).padding(12)
          Button($r('app.string.common_retry'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(44).enabled(this.available()).onClick(() => this.reload())
        }
        if (this.vm.loading || this.busy) {
          Row({ space: 8 }) {
            LoadingProgress().width(24).height(24)
            Text($r('app.string.ui_common_loading')).fontSize(12).fontColor($r('app.color.text_secondary'))
          }.padding(8)
        }
        if (this.vm.archives.length === 0) {
          if (!this.vm.loading && !this.vm.message) { this.firstArchive() }
        } else {
          this.filters()
          Row({ space: 12 }) {
            if (this.vm.items.length === 0 && !this.vm.loading) {
              this.emptyResults()
            } else {
              List({ space: 8, scroller: this.listScroll }) {
                LazyForEach(this.source, (item: BackpackItem) => { ListItem() { this.itemRow(item) } },
                  (item: BackpackItem): string => this.vm.itemKey(item))
              }.lanes(this.itemColumns, 8).layoutWeight(1).height('100%').padding({ bottom: 24 }).cachedCount(5)
                .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
            }
            if (this.isWide && this.vm.items.length > 0) {
              Scroll(this.detailScroll) {
                if (this.selected !== undefined) {
                  Column() { this.details() }.width('100%')
                    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
                } else { this.details() }
              }.width(340).height('100%').align(Alignment.Top)
                .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
            }
          }.layoutWeight(1).padding({ left: 16, right: 16, bottom: 12 }).alignItems(VerticalAlign.Top)
        }
      }.width('100%').height('100%')
    }.width('100%').height('100%')
      .onAreaChange((_old: Area, area: Area): void => { this.contentWidthChanged(Number(area.width)); })
      .onKeyEvent((event: KeyEvent): void => { this.searchKey(event); })
      .bindSheet($$this.showSheet, this.sheetContent(), {
        height: this.isWide && this.sheetMode === 'create' ? 336 : '80%', showClose: true,
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 600 : undefined,
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }
}

@Entry
@Component
struct BackpackPageRoute {
  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      BackpackPage({ routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
