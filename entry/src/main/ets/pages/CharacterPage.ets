/**
 * CharacterPage.ets（@Entry）
 * 我的角色：角色列表 + 选中角色详情（武器/圣遗物/面板属性）。
 * 宽屏：左列表 + 右详情；窄屏：列表 + 详情顺序展示。
 */
import { DesktopNavigation, EmbeddedBack, SearchFocus } from '../common/DesktopNavigation';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { CharacterViewModel, CharacterSortKind } from '../viewmodel/CharacterViewModel';
import { CharacterGridSummary } from '../viewmodel/CharacterGridSummary';
import { CharacterOfflineGuide } from '../components/CharacterOfflineGuide';
import { CharacterArchivePanel } from '../components/CharacterArchivePanel';
import { CharacterArchiveView } from '../service/CharacterArchiveService';
import { CharacterFilterToken } from '../viewmodel/CharacterFilter';
import { CharacterListItem, CharacterDetail, DetailedWeapon, Reliquary, RelicProperty, BaseProperty } from '../model/CharacterData';
import { ReliquaryScore } from '../common/ReliquaryScore';
import { RiskUiHelper } from '../common/RiskUiHelper';
import { PageBackdrop } from '../components/PageBackdrop';
import { PageToolbar } from '../components/PageToolbar';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { WikiCatalogPosition } from '../components/WikiCatalogPosition';
import { CharacterFilterBox } from '../components/CharacterFilterBox';
import { CharacterSkillSheet } from '../components/CharacterSkillSheet';
import { CharacterWeaponSheet } from '../components/CharacterWeaponSheet';
import { CharacterNameCard, CharacterNameCardData, CharacterNameCardSkill } from '../components/CharacterNameCard';
import { CharacterConstellationDetails } from '../components/CharacterConstellationDetails';
import { CharacterConstellationViewModel, CharacterNameCardConstellation } from '../viewmodel/CharacterConstellationViewModel';
import { NavIcon } from '../components/NavIcon';
import { MetaIcon } from '../components/MetaIcon';
import { WikiMetaService, WikiAvatarMeta, MetaSkill } from '../service/WikiMetaService';
import { CharacterRelicDisplay, CharacterRelicViewModel } from '../viewmodel/CharacterRelicViewModel';
import { CharacterExportLabels, CharacterExportService } from '../service/CharacterExportService';
import { CultivationDraftViewModel } from '../viewmodel/CultivationDraftViewModel';
import { CultivationDraftEditor } from '../components/CultivationDraftEditor';
import { ReliquaryScoreEditor } from '../components/ReliquaryScoreEditor';
import { ReliquaryScaleMark } from '../components/ReliquaryScaleMark';
import { PromoteState } from '../model/PromoteState';
import { SkillLevelService, ResolvedAvatarSkill } from '../service/SkillLevelService';
import { Logger } from '../common/Logger';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { BackpackScoreEdit, BackpackScoreProfile, CharacterScoreOption } from '../model/BackpackScore';
import {AppButtonModifier, CardSurfaceModifier, SelectMaterialModifier, UiSurface} from '../common/UiSurface';

const TAG: string = 'CharacterPage';
let nextRosterId: number = 0;
const VIEW_MODE_KEY: string = 'Control.PanelSelector.AvatarPropertyPage.Summary.Avatars';
const SORT_KEY: string = 'Snap::Hutao::AvatarProperty::SortDescriptionKind';
const SORT_LABELS: Resource[] = [
  $r('app.string.ui_character_default_sort'), $r('app.string.ui_base_value_slider_level'), $r('app.string.ui_backpack_sort_quality'),
  $r('app.string.ui_character_constellation'), $r('app.string.ui_character_friendship'), $r('app.string.ui_stat_max_hp'),
  $r('app.string.ui_stat_atk'), $r('app.string.ui_stat_def'), $r('app.string.ui_stat_em'),
];

@Component
export struct CharacterPage {
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop embedMode: boolean = false;
  @Prop @Watch('requestFind') findRequest: number = 0;
  private readonly findFocus: SearchFocus = new SearchFocus();
  private readonly filterId: string = `character-roster-${++nextRosterId}`;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  embeddedBack: EmbeddedBack | undefined = undefined;
  private releaseEmbeddedBack: (() => void) | undefined = undefined;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageLink('currentUid') @Watch('accountChanged') currentUid: string = '';
  @StorageLink('isLoggedIn') @Watch('loginChanged') isLoggedIn: boolean = false;
  @StorageProp('restoredPreferencesVersion') @Watch('onRestored') restoreVersion: number = 0;
  @StorageProp('backpackScoreVersion') @Watch('onScoresChanged') scoreVersion: number = 0;
  @State vm: CharacterViewModel = new CharacterViewModel();
  @State private showArchives: boolean = false;
  @State private detailRevision: number = 0;
  @State @Watch('refreshRelics') isWide: boolean = false;
  @State contentWidth: number = 0;
  @State showGrid: boolean = false;
  @State @Watch('refreshRelics') showMobileDetail: boolean = false;
  @State @Watch('refreshRosterMarks') selectingForPlan: boolean = false;
  @State propertiesExpanded: boolean = false;
  @State talentsExpanded: boolean = false;
  @State private relicVm: CharacterRelicViewModel = new CharacterRelicViewModel();
  private detailScroller: Scroller = new Scroller();
  @State private rosterColumns: string = '1fr 1fr';
  @State private compactGrid: boolean = false;
  @State private rosterCount: number = 0;
  private readonly rosterSource: SimpleDataSource<CharacterListItem> = new SimpleDataSource<CharacterListItem>([]);
  private readonly rosterPosition: WikiCatalogPosition = new WikiCatalogPosition((grid: boolean): number =>
    this.rosterIndex(grid));
  private rosterOwner: CharacterListItem[] | undefined = undefined;
  private rosterDetails: Map<number, CharacterDetail> | undefined = undefined;
  private rosterVersion: number = 0;
  private rosterLocale: number = -1;
  private markedCharacter: number = 0;
  private markedPlan: Set<number> = new Set<number>();
  private markedPlanMode: boolean = false;
  /** 当前选中角色详情（页面 @State 驱动刷新；VM 内 @Observed 深属性不触发刷新） */
  @State @Watch('detailChanged') currentDetail: CharacterDetail | undefined = undefined;
  @State showSkillSheet: boolean = false;
  @State selectedSkill: CharacterNameCardSkill | undefined = undefined;
  @State private selectedWeapon: DetailedWeapon | undefined = undefined;
  @State private constellationVm: CharacterConstellationViewModel = new CharacterConstellationViewModel();
  @State private selectedConstellation: CharacterNameCardConstellation | undefined = undefined;
  @State showScoreSheet: boolean = false;
  @State scoreEdit: BackpackScoreEdit = new BackpackScoreEdit();
  @State private scorePickerRetry: number = 0;
  private scoreEditAvatarId: number = 0;
  private savingScore: boolean = false;
  /** 当前选中角色 id（页面态） */
  @State @Watch('refreshRosterMarks') selectedId: number = 0;
  @State @Watch('keepFilteredSelection') charTokens: CharacterFilterToken[] = [];
  @State charSort: CharacterSortKind = CharacterSortKind.Default;
  /** 养成计划选择半窗（多项目时让用户选，对齐 Windows 当前养成计划口径） */
  @State showPlanSheet: boolean = false;
  @State draftVm: CultivationDraftViewModel = new CultivationDraftViewModel();
  @State @Watch('refreshRosterMarks') planSelectedIds: number[] = [];
  @State appliedLocaleVersion: number = -1;
  private attached: boolean = false;
  private metadataSequence: number = 0;
  private exportRequest: number = 0;

  private onRestored(): void {
    if (!this.attached) { return; }
    this.charTokens = [];
    this.accountChanged();
  }

  private loginChanged(): void {
    if (this.attached && !this.vm.archiveId) { this.accountChanged(); }
  }

  private onScoresChanged(): void {
    if (!this.attached) { return; }
    if (this.currentDetail !== undefined && !this.vm.loadScoreOptions(this.currentDetail.id)) { return; }
    this.showScoreSheet = false;
    this.scoreEditAvatarId = 0;
  }

  private browseArchives(): void {
    if (!this.attached || !this.routeVisible || this.showPlanSheet || this.showSkillSheet || this.showScoreSheet) { return; }
    this.findFocus.cancel();
    this.showArchives = true;
  }

  accountChanged(): void {
    this.findFocus.cancel();
    this.closeSkillSheet();
    this.constellationVm.releaseRows();
    this.detailRevision++;
    this.showArchives = false;
    this.showScoreSheet = false;
    this.showPlanSheet = false; this.draftVm.cancel(); this.planSelectedIds = [];
    this.selectingForPlan = false; this.showMobileDetail = false; this.selectedId = 0; this.currentDetail = undefined;
    this.reload();
  }

  aboutToDisappear(): void {
    this.exportRequest++;
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = undefined;
    this.attached = false;
    this.rosterPosition.detach();
    this.findFocus.cancel();
    this.rosterOwner = undefined;
    this.rosterDetails = undefined;
    this.closeSkillSheet();
    this.constellationVm.invalidate();
    this.relicVm.release();
    this.showArchives = false;
    this.vm.dispose();
    this.metadataSequence++;
    this.showScoreSheet = false;
    this.draftVm.cancel();
  }

  aboutToAppear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = this.embeddedBack?.attach(4, (): boolean => this.onBackPress());
    this.attached = true;
    this.vm.activate((): void => { this.onCharacterUpdated(); });
    this.showGrid = PreferencesStore.getNumber(VIEW_MODE_KEY, 0) === 1;
    const savedSort: number = PreferencesStore.getNumber(SORT_KEY, CharacterSortKind.Default);
    this.charSort = Number.isInteger(savedSort) && savedSort >= 0 && savedSort < SORT_LABELS.length
      ? savedSort as CharacterSortKind : CharacterSortKind.Default;
    this.loadDisplayMetadata();
    this.reload();
  }

  private onLocaleChanged(): void { this.closeSkillSheet(); this.refreshRelics(); this.loadDisplayMetadata(); }

  private detailChanged(): void { this.closeSkillSheet(); this.refreshRelics(); }

  private refreshRelics(): void {
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (!this.attached || !this.routeVisible || (!this.isWide && !this.showMobileDetail) ||
      detail === undefined || detail.id !== this.selectedId || detail.reliquaries.length === 0) {
      this.relicVm.release();
      return;
    }
    this.relicVm.show(detail.reliquaries, this.localeVersion);
  }

  private async loadDisplayMetadata(): Promise<void> {
    if (!this.attached) { return; }
    const sequence: number = ++this.metadataSequence;
    const localeVersion: number = this.localeVersion;
    await WikiMetaService.ensureIconMaps();
    if (!this.attached || sequence !== this.metadataSequence) { return; }
    this.appliedLocaleVersion = localeVersion;
    this.keepFilteredSelection();
  }

  /** 页面显示：风控已由 service 层统一验证窗消化（tryResolveRisk），此处仅保留兜底重放 */
  private onRouteVisibility(): void {
    this.refreshRelics();
    if (this.routeVisible) { this.onPageShow(); }
    else { this.exportRequest++; this.findFocus.cancel(); this.closeSkillSheet(); this.showArchives = false; }
  }

  private canFind(): boolean {
    return this.attached && this.routeVisible && (this.isLoggedIn || this.vm.archiveId > 0) &&
      !this.showArchives && !this.showScoreSheet && !this.showSkillSheet && !this.showPlanSheet;
  }

  private requestFind(): void {
    if (!this.canFind()) { return; }
    if (!this.isWide) { this.showMobileDetail = false; }
    this.findFocus.request((): void => {
      if (!this.canFind() || (!this.isWide && this.showMobileDetail)) { return; }
      try { this.getUIContext().getFocusController().requestFocus(this.filterId); }
      catch (_) { /* The toolbar can be replaced during a resize. */ }
    });
  }

  private onCharacterKey(event: KeyEvent): void {
    if (!this.embedMode && this.canFind() && DesktopNavigation.isFind(event)) {
      this.requestFind();
      event.stopPropagation();
    }
  }

  onPageShow(): void {
    if (this.currentDetail !== undefined) { this.vm.loadScoreOptions(this.currentDetail.id); }
    if (!this.vm.archiveId && RiskUiHelper.hasPendingChallenge()) {
      // 用户刚完成验证：重放重载
      this.vm.resetRiskAndReload(this.currentUid);
    }
  }

  /** 缓存与每个成功批次直接更新页面，不等待整轮远端刷新。 */
  private onCharacterUpdated(): void {
    if (!this.attached) { return; }
    const visible: CharacterListItem[] = this.filteredItems();
    this.publishRoster(visible);
    if (visible.length === 0) {
      this.selectedId = 0;
      this.currentDetail = undefined;
      if (!this.vm.loading) { this.showMobileDetail = false; }
      return;
    }
    const selectionVisible: boolean = visible.some((item: CharacterListItem): boolean => item.id === this.vm.selectedId);
    if ((this.selectedId === 0 || !selectionVisible) && this.vm.selectedId !== visible[0].id) {
      this.vm.select(this.vm.archiveUid || this.currentUid, visible[0].id);
      return;
    }
    this.syncDetail();
  }

  /** 页面详情使用整体引用替换，保留 V1 状态更新语义。 */
  syncDetail(): void {
    const previousId: number = this.currentDetail?.id ?? 0;
    this.selectedId = this.vm.selectedId;
    const detail: CharacterDetail | undefined = this.vm.detailOfSelected();
    if (this.currentDetail !== detail) { this.closeSkillSheet(); this.detailRevision++; }
    this.currentDetail = detail;
    if (this.currentDetail !== undefined && this.currentDetail.id !== previousId) {
      this.vm.loadScoreOptions(this.currentDetail.id);
    }
  }

  /** 选择角色：VM 切换 + 页面回填（守卫过期竞态结果，点击 id 与选中态不一致时丢弃） */
  selectCharacter(id: number, reveal: boolean = true): void {
    this.closeSkillSheet();
    Logger.info(TAG, `selectCharacter id=${id}`);
    this.showScoreSheet = false;
    this.selectedId = id;
    if (reveal) { this.showMobileDetail = true; }
    const uid: string = this.vm.archiveUid || this.currentUid;
    const archive: number = this.vm.archiveId;
    if (this.isWide) { this.detailScroller.scrollEdge(Edge.Top); }
    this.vm.select(uid, id).then(() => {
      Logger.info(TAG, `selectCharacter done id=${id} pageSel=${this.selectedId} vmSel=${this.vm.selectedId}`);
      if (!this.attached || (this.vm.archiveUid || this.currentUid) !== uid || this.vm.archiveId !== archive || this.selectedId !== id) {
        return;
      }
      this.syncDetail();
    }).catch((e: Error) => {
      Logger.warn(TAG, `selectCharacter fail id=${id}: ${e.message}`);
    });
  }

  reload(): void {
    this.vm.load(this.isLoggedIn ? this.currentUid : '').catch(() => { Logger.warn(TAG, 'character refresh interrupted'); });
  }

  private openArchive(view: CharacterArchiveView): void {
    if (!this.attached || !this.routeVisible || !this.showArchives) { return; }
    this.closeSkillSheet();
    this.constellationVm.releaseRows();
    this.showArchives = false;
    this.showScoreSheet = false;
    this.showPlanSheet = false;
    this.draftVm.cancel();
    this.planSelectedIds = [];
    this.selectingForPlan = false;
    this.showMobileDetail = false;
    this.currentDetail = undefined;
    this.selectedId = 0;
    this.vm.openArchive(view);
    this.charTokens = [];
  }

  private canSaveArchive(): boolean {
    return this.attached && this.isLoggedIn && !this.vm.archiveId && this.currentUid.length > 0 &&
      !this.vm.loading && !this.vm.detailLoading && !this.vm.loadingDetail && this.vm.items.length > 0 &&
      this.vm.items.every((entry: CharacterListItem): boolean => this.vm.detailMap.has(entry.id));
  }

  private filteredItems(): CharacterListItem[] {
    return this.vm.filteredItems(this.charTokens, this.charSort, this.appliedLocaleVersion === this.localeVersion,
      this.appliedLocaleVersion);
  }

  private displayAvatar(id: number): WikiAvatarMeta | undefined {
    return this.appliedLocaleVersion === this.localeVersion ? WikiMetaService.avatarOf(id) : undefined;
  }

  private avatarName(id: number, fallback: string): string {
    return this.displayAvatar(id)?.name || fallback;
  }

  private currentNameCardPic(): string {
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (detail === undefined) { return ''; }
    return this.displayAvatar(detail.id)?.nameCardPic || WikiMetaService.nameCardPicOf(detail.name);
  }

  private currentSkills(): MetaSkill[] {
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (detail === undefined) { return []; }
    return this.displayAvatar(detail.id)?.skills ?? WikiMetaService.skillsOfAvatar(detail.name);
  }

  private constellationRows(): CharacterNameCardConstellation[] {
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (detail === undefined) { return []; }
    const source: string = `${this.currentUid}:${this.vm.archiveId}:${this.vm.archiveUid}`;
    return this.constellationVm.rows(detail, this.displayAvatar(detail.id)?.talents,
      this.detailRevision, this.localeVersion, source);
  }

  private currentConstellation(): CharacterNameCardConstellation {
    const selected: CharacterNameCardConstellation | undefined = this.selectedConstellation;
    if (selected === undefined) { return new CharacterNameCardConstellation(); }
    // A tap may precede the bundled text or the localized avatar metadata.
    return this.constellationRows().find((row: CharacterNameCardConstellation): boolean =>
      row.id === selected.id && row.pos === selected.pos) ?? selected;
  }

  private currentWeaponName(): string {
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (detail === undefined) { return ''; }
    const localized: string = this.appliedLocaleVersion === this.localeVersion
      ? WikiMetaService.nameOfWeapon(detail.weapon.id) : '';
    return localized || detail.weapon.name;
  }

  toast(msg: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1500 });
  }

  private keepFilteredSelection(): void {
    if (!this.attached) { return; }
    const visible: CharacterListItem[] = this.filteredItems();
    this.publishRoster(visible);
    this.revealRoster();
    if (visible.some((item: CharacterListItem): boolean => item.id === this.selectedId)) { return; }
    if (visible.length === 0) { this.selectedId = 0; this.currentDetail = undefined; return; }
    this.selectCharacter(visible[0].id, false);
  }

  private publishRoster(rows: CharacterListItem[]): void {
    const next: CharacterListItem[] = this.vm.items;
    const changed: boolean = this.rosterOwner !== next || this.rosterLocale !== this.appliedLocaleVersion;
    const previous: CharacterListItem[] = this.rosterSource.getItems();
    const priorDetails: Map<number, CharacterDetail> | undefined = this.rosterDetails;
    const details: Map<number, CharacterDetail> = this.vm.detailMap;
    this.rosterDetails = details;
    if (!changed && (previous === rows || (previous.length === rows.length &&
      rows.every((item: CharacterListItem, index: number): boolean => previous[index] === item)))) {
      // Each accepted batch supplies a new map with unchanged entries shared by reference.
      if (this.showGrid && priorDetails !== undefined && priorDetails !== details) {
        for (let index: number = 0; index < rows.length; index++) {
          const item: CharacterListItem = rows[index];
          if (priorDetails.get(item.id) !== details.get(item.id)) { this.rosterSource.replaceAt(index, item); }
        }
      }
      return;
    }
    if (changed) {
      this.rosterOwner = next;
      this.rosterLocale = this.appliedLocaleVersion;
      this.rosterVersion++;
    }
    this.rememberRosterMarks();
    this.rosterSource.notifyDataReload(rows);
    this.rosterCount = rows.length;
  }

  private rememberRosterMarks(): void {
    this.markedCharacter = this.selectedId;
    this.markedPlanMode = this.selectingForPlan;
    this.markedPlan = new Set<number>(this.planSelectedIds);
  }

  /** A selection move changes at most two row keys. Only entering/leaving selection mode changes every row. */
  private refreshRosterMarks(): void {
    if (!this.attached || this.rosterSource.totalCount() === 0) { return; }
    const rows: CharacterListItem[] = this.rosterSource.getItems();
    const selected: number = this.markedCharacter;
    const planned: Set<number> = this.markedPlan;
    const changedMode: boolean = this.markedPlanMode !== this.selectingForPlan;
    this.rememberRosterMarks();
    if (changedMode) {
      this.rosterSource.notifyDataReload(rows);
      return;
    }
    for (let index: number = 0; index < rows.length; index++) {
      const id: number = rows[index].id;
      if ((id === selected) !== (id === this.markedCharacter) || planned.has(id) !== this.markedPlan.has(id)) {
        this.rosterSource.replaceAt(index, rows[index]);
      }
    }
  }

  private rosterIndex(grid: boolean): number {
    if (!this.attached || !this.routeVisible || this.showGrid !== grid || (!this.isWide && this.showMobileDetail)) {
      return -1;
    }
    const id: number = this.selectedId;
    return this.rosterSource.getItems().findIndex((item: CharacterListItem): boolean => item.id === id);
  }

  private rosterVisible(grid: boolean, shown: boolean): void {
    if (!this.attached || (shown && grid !== this.showGrid)) { return; }
    this.rosterPosition.visibility(grid ? this.rosterPosition.grid : this.rosterPosition.list, shown, this.getUIContext());
  }

  private revealRoster(): void {
    if (this.attached && this.routeVisible && (this.isWide || !this.showMobileDetail)) {
      this.rosterPosition.reveal(this.getUIContext());
    }
  }

  private measureRoster(width: number): void {
    if (!Number.isFinite(width) || width <= 0) { return; }
    const count: number = width >= 600 ? 4 : width >= 320 ? 3 : width >= 216 ? 2 : 1;
    this.compactGrid = (width - 6 * (count - 1)) / count < 130;
    const columns: string = count === 4 ? '1fr 1fr 1fr 1fr' : count === 3 ? '1fr 1fr 1fr' : count === 2 ? '1fr 1fr' : '1fr';
    if (columns === this.rosterColumns) { return; }
    this.rosterColumns = columns;
    this.revealRoster();
  }

  private ownsRosterItem(item: CharacterListItem): boolean {
    return this.attached && this.routeVisible && this.vm.items.includes(item);
  }

  private rosterKey(item: CharacterListItem): string {
    const fields: string[] = [String(this.rosterVersion), String(item.id), String(item.level), String(item.rarity), String(item.fetter),
      String(item.activedConstellationNum), String(this.selectedId === item.id),
      String(this.selectingForPlan), String(this.planSelectedIds.includes(item.id)), String(this.appliedLocaleVersion),
      this.vm.archiveUid || this.currentUid, String(this.vm.archiveId), item.name, item.icon, item.element,
      String(item.weaponType), String(item.weapon.id), String(item.weapon.type), String(item.weapon.level),
      String(item.weapon.rarity), String(item.weapon.affixLevel)];
    if (this.showGrid) { fields.push(this.vm.gridSummary(item, this.appliedLocaleVersion).key); }
    return JSON.stringify(fields);
  }

  private togglePlanSelection(id: number): void {
    this.planSelectedIds = this.planSelectedIds.includes(id)
      ? this.planSelectedIds.filter((selected: number): boolean => selected !== id) : this.planSelectedIds.concat(id);
  }

  private planSelectedCharacters(): void {
    if (!this.selectingForPlan || this.draftVm.busy) { return; }
    const selected: CharacterListItem[] = this.vm.items.filter((item: CharacterListItem): boolean =>
      this.planSelectedIds.includes(item.id));
    if (selected.length === 0) { return; }
    this.selectingForPlan = false;
    this.planSelectedIds = [];
    this.openBatchCharacterDraft(selected);
  }

  private activateRosterItem(item: CharacterListItem): void {
    if (!this.ownsRosterItem(item)) { return; }
    if (this.selectingForPlan) { this.togglePlanSelection(item.id); }
    else { this.selectCharacter(item.id); }
  }

  private selectView(grid: boolean): void {
    this.showGrid = grid;
    PreferencesStore.setNumber(VIEW_MODE_KEY, grid ? 1 : 0);
  }

  private selectSort(index: number): void {
    if (this.charSort === index) { return; }
    this.charSort = index as CharacterSortKind;
    PreferencesStore.setNumber(SORT_KEY, index);
    const rows: CharacterListItem[] = this.filteredItems();
    this.publishRoster(rows);
    this.revealRoster();
    const first: CharacterListItem | undefined = rows[0];
    if (first !== undefined) { this.selectCharacter(first.id, false); }
  }

  private listIcon(item: CharacterListItem): string {
    const meta: WikiAvatarMeta | undefined = this.displayAvatar(item.id);
    return meta?.sideIcon || meta?.icon || item.icon;
  }

  private canOpenTalent(avatarId: number, detailRevision: number, localeRevision: number): boolean {
    return this.attached && this.routeVisible && this.currentDetail?.id === avatarId && this.selectedId === avatarId &&
      detailRevision === this.detailRevision && localeRevision === this.localeVersion &&
      !this.showArchives && !this.showPlanSheet && !this.showScoreSheet && !this.showSkillSheet;
  }

  private openSkillSheet(skill: CharacterNameCardSkill): void {
    if (!this.canOpenTalent(skill.avatarId, skill.detailRevision, skill.localeRevision)) { return; }
    this.selectedWeapon = undefined;
    this.selectedConstellation = undefined;
    this.selectedSkill = skill;
    this.showSkillSheet = true;
  }

  private openConstellationSheet(entry: CharacterNameCardConstellation): void {
    if (!this.canOpenTalent(entry.avatarId, entry.detailRevision, entry.localeRevision)) { return; }
    this.selectedWeapon = undefined;
    this.selectedSkill = undefined;
    this.selectedConstellation = entry;
    this.showSkillSheet = true;
  }

  private openWeaponSheet(avatarId: number, weaponId: number, detailRevision: number, localeRevision: number): void {
    if (!this.canOpenTalent(avatarId, detailRevision, localeRevision)) { return; }
    const weapon: DetailedWeapon | undefined = this.currentDetail?.weapon;
    if (weapon === undefined || weapon.equipmentState !== 'equipped' || weaponId <= 0 || weapon.id !== weaponId) { return; }
    this.selectedSkill = undefined;
    this.selectedConstellation = undefined;
    this.selectedWeapon = weapon;
    this.showSkillSheet = true;
  }

  private closeSkillSheet(): void {
    this.showSkillSheet = false;
    this.selectedSkill = undefined;
    this.selectedWeapon = undefined;
    this.selectedConstellation = undefined;
  }

  onBackPress(): boolean {
    if (this.showSkillSheet) { this.closeSkillSheet(); return true; }
    if (!this.isWide && this.showMobileDetail) { this.showMobileDetail = false; return true; }
    return false;
  }

  private characterSortOptions(): SelectOption[] {
    return SORT_LABELS.map((label: Resource): SelectOption => ({ value: label }));
  }

  @Builder
  viewModeButton(grid: boolean) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Stack({ alignContent: Alignment.Bottom }) {
        Row() {
          SymbolGlyph(grid ? $r('sys.symbol.square_grid_2x2') : $r('sys.symbol.list_bullet'))
            .fontSize(17).fontColor([$r('app.color.text_primary')])
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
        if (this.showGrid === grid) {
          Rect().width(16).height(2).borderRadius(1).fill($r('app.color.app_primary')).margin({ bottom: 1 })
        }
      }.width('100%').height('100%')
    }
    .width(40).height(34).padding(0).borderWidth(0).borderRadius(4)
    .backgroundColor(this.showGrid === grid ? $r('app.color.nav_selected') : Color.Transparent)
    .accessibilityText(grid ? $r('app.string.ui_grid_view') : $r('app.string.ui_list_view')).accessibilitySelected(this.showGrid === grid)
    .hoverEffect(HoverEffect.Highlight).onClick(() => this.selectView(grid))
  }

  @Builder
  viewSwitch() {
    Row() {
      this.viewModeButton(false)
      this.viewModeButton(true)
    }.attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
      .border({ width: 0.5, color: $r('app.color.card_stroke'), radius: 6 }).clip(true)
  }

  @Builder
  sortSelect() {
    Select(this.characterSortOptions()).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
      .font({ size: 13 }).selected(this.charSort).value(SORT_LABELS[this.charSort]).width(108).height(36)
      .accessibilityDescription($r('app.string.ui_character_sort')).hoverEffect(HoverEffect.Highlight)
      .onSelect((index: number): void => this.selectSort(index))
  }

  @Builder
  scoreSelect() {
    ForEach([this.scorePickerKey()], (owner: string) => {
      Select(this.scoreSelectOptions()).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .font({ size: 13 }).selected(this.vm.scoreOptionIndex)
        .value(this.scoreLabel(this.vm.scoreOptions[this.vm.scoreOptionIndex]))
        .width(this.isWide ? 148 : undefined).layoutWeight(this.isWide ? 0 : 1).height(36)
        .enabled(this.currentDetail !== undefined).accessibilityDescription($r('app.string.ui_avatar_property_score_algorithm'))
        .hoverEffect(HoverEffect.Highlight).onSelect((index: number): void => { this.setScoreOption(owner, index); })
    }, (owner: string): string => owner)
  }

  @Builder
  scoreButton() {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph($r('sys.symbol.info_circle')).fontSize(16).fontColor([$r('app.color.text_primary')])
    }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).width(36).height(36).padding(0)
      .accessibilityText($r('app.string.ui_character_configure_score')).enabled(this.currentDetail !== undefined).onClick(() => this.openScoreEditor())
  }

  @Builder
  toolbarLeading() {
    if (!this.isWide && this.showMobileDetail) {
      Button($r('app.string.ui_character_back'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(44).onClick(() => { this.showMobileDetail = false; })
      Text(this.currentDetail !== undefined ? this.avatarName(this.currentDetail.id, this.currentDetail.name) : $r('app.string.ui_nav_character'))
        .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    } else {
      this.viewSwitch()
      if (this.isWide) {
        this.sortSelect()
        this.scoreSelect()
        this.scoreButton()
        CharacterFilterBox({ tokens: this.charTokens, inputId: this.filterId }).layoutWeight(1)
      } else {
        Text(String(this.rosterCount) + ' 位角色').fontSize(12).fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(1)
      }
    }
  }

  @Builder
  exportMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.ui_character_export_to_text') }).enabled(this.currentDetail !== undefined)
        .onClick(() => this.exportDetailText())
      MenuItem({ content: $r('app.string.ui_character_export_all_to_text') }).enabled(this.filteredItems().length > 0)
        .onClick(() => this.exportAllText())
    }
  }

  @Builder
  cultivationMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.ui_character_calculate_current') }).enabled(this.selectedId !== 0 && !this.draftVm.busy)
        .onClick(() => this.addCurrentWithWeapon())
      MenuItem({ content: $r('app.string.ui_character_calculate_part') }).enabled(this.vm.items.length > 0 && !this.draftVm.busy)
        .onClick(() => { this.planSelectedIds = []; this.selectingForPlan = true; this.showMobileDetail = false; })
      MenuItem({ content: $r('app.string.ui_character_calculate_all') }).enabled(this.vm.items.length > 0 && !this.draftVm.busy)
        .onClick(() => this.openBatchCharacterDraft(this.vm.items))
    }
  }

  @Builder
  moreMenu() {
    Menu() {
      if (!this.isWide) {
        MenuItem({ content: $r('app.string.ui_character_export_to_text_label'), builder: (): void => { this.exportMenu(); } })
      }
      if (this.contentWidth < 1200) {
        MenuItem({ content: $r('app.string.ui_cultivate_calculate'), builder: (): void => { this.cultivationMenu(); } })
        if (!this.vm.archiveId) {
          MenuItem({ content: $r('app.string.ui_character_sync') }).enabled(!this.vm.loading).onClick(() => this.reload())
        }
      }
      // 触屏上同样可对选中角色执行列表右键菜单里的单项操作。
      MenuItem({ content: $r('app.string.ui_character_add_avatar_to_plan') }).enabled(this.selectedId !== 0 && !this.draftVm.busy)
        .onClick(() => this.addCurrentToPlan())
      MenuItem({ content: $r('app.string.ui_character_add_weapon_to_plan') }).enabled(this.selectedId !== 0 && !this.draftVm.busy)
        .onClick(() => this.addCurrentToPlan(true))
      MenuItem({ content: '米游社攻略' }).enabled(this.currentDetail !== undefined).onClick(() => this.openStrategy('mys'))
      MenuItem({ content: 'B站攻略' }).enabled(this.currentDetail !== undefined).onClick(() => this.openStrategy('bili'))
    }
  }

  @Builder
  archivesSheet() {
    CharacterArchivePanel({
      liveUid: this.isLoggedIn && !this.vm.archiveId ? this.currentUid : '',
      canSave: this.canSaveArchive(),
      openedId: this.vm.archiveId,
      currentIds: (): number[] => this.canSaveArchive() ? this.vm.items.map((item: CharacterListItem): number => item.id) : [],
      onOpen: (view: CharacterArchiveView): void => this.openArchive(view),
      onDeleted: (id: number): void => {
        if (this.attached && this.vm.archiveId === id) { this.accountChanged(); }
      }
    })
  }

  @Builder
  toolbarTrailing() {
    Button($r('app.string.roster_snapshots'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .constraintSize({ minHeight: 44, maxWidth: this.isWide ? 140 : 88 })
      .labelStyle({ minFontSize: 11, maxFontSize: 14, maxLines: 2 }).hoverEffect(HoverEffect.Highlight)
      .accessibilityText($r('app.string.roster_archives'))
      .onClick((): void => { this.browseArchives(); })
      .bindSheet($$this.showArchives, this.archivesSheet(), {
        title: { title: $r('app.string.roster_archives') }, height: '85%', showClose: true, dragBar: true,
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
        width: this.isWide ? Math.min(960, this.contentWidth - 32) : undefined,
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel)
      })
    if (this.isWide) {
      Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        Row({ space: 5 }) {
          SymbolGlyph($r('sys.symbol.arrow_right_to_line')).fontSize(15).fontColor([$r('app.color.text_primary')])
          Text($r('app.string.ui_character_export_to_text_label')).fontSize(13).fontColor($r('app.color.text_primary'))
        }
      }.height(36).padding({ left: 8, right: 8 }).borderRadius(6).backgroundColor(Color.Transparent)
        .enabled(this.isLoggedIn || this.vm.archiveId > 0).hoverEffect(HoverEffect.Highlight)
        .bindMenu((): void => { this.exportMenu(); }, { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
    }
    if (this.contentWidth >= 1200) {
      Button($r('app.string.ui_cultivate_calculate'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
        .height(36).borderRadius(6).fontSize(13).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
        .enabled(this.isLoggedIn || this.vm.archiveId > 0).hoverEffect(HoverEffect.Highlight)
        .bindMenu((): void => { this.cultivationMenu(); }, { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
      if (!this.vm.archiveId) {
        Button($r('app.string.ui_character_sync'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(36).borderRadius(6).fontSize(13).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
          .enabled(this.isLoggedIn && !this.vm.loading).hoverEffect(HoverEffect.Highlight).onClick(() => this.reload())
      }
    }
    Button('···', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
      .width(40).height(36).padding(0).borderRadius(6).fontSize(22).fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent).accessibilityText($r('app.string.ui_character_more'))
      .enabled(this.isLoggedIn || this.vm.archiveId > 0).hoverEffect(HoverEffect.Highlight)
      .bindMenu((): void => { this.moreMenu(); }, { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
      .bindSheet($$this.showScoreSheet, this.scoreEditorSheet(), { preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 680 : undefined,
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        height: '80%', showClose: true, blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel), backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  header() {
    Column({ space: 4 }) {
      PageToolbar({ embedMode: this.embedMode || (!this.isWide && this.showMobileDetail),
        leading: (): void => this.toolbarLeading(), trailing: (): void => this.toolbarTrailing() })
      if (this.vm.archiveId > 0) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text() {
              Span($r('app.string.roster_offline'))
              Span(` · #${this.vm.archiveId}`)
            }.fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
            Text(`UID ${this.vm.archiveUid} · ${new Date(this.vm.archivedAt).toLocaleString()}`)
              .fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Button($r('app.string.roster_return'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .constraintSize({ minHeight: 44, maxWidth: '40%' }).labelStyle({ maxLines: 2, minFontSize: 11, maxFontSize: 14 })
            .hoverEffect(HoverEffect.Highlight).onClick((): void => this.accountChanged())
        }.width('100%').padding({ left: 12, right: 8, top: 6, bottom: 6 }).borderRadius(12)
          .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      }
      if (!this.isWide && (this.isLoggedIn || this.vm.archiveId > 0)) {
        Row({ space: 8 }) {
          if (this.showMobileDetail) {
            this.scoreSelect()
            this.scoreButton()
          } else {
            CharacterFilterBox({ tokens: this.charTokens, inputId: this.filterId }).layoutWeight(1)
            this.sortSelect()
          }
        }.width('100%').padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
      }
    }.width('100%').padding({ left: 12, right: 12, bottom: 10 })
  }

  @Builder
  planMark(id: number) {
    Stack() {
      if (this.planSelectedIds.includes(id)) {
        NavIcon({ name: 'Check', iconSize: 14 })
      }
    }.width(22).height(22).borderRadius(4)
      .border({ width: 1, color: this.planSelectedIds.includes(id) ? $r('app.color.app_primary') : $r('app.color.text_secondary') })
      .accessibilityLevel('no')
  }

  @Builder
  rosterActions(item: CharacterListItem) {
    Menu() {
      MenuItem({ content: $r('app.string.ui_character_add_avatar_to_plan') }).onClick(() => this.openCharacterDraft([item]))
      MenuItem({ content: $r('app.string.ui_character_add_weapon_to_plan') }).onClick(() => this.openCharacterDraft([item], true))
      MenuItem({ content: $r('app.string.ui_character_add_both_to_plan') }).onClick(() => this.addCurrentWithWeapon(item))
    }.enabled(!this.draftVm.busy)
  }

  @Builder
  characterRow(c: CharacterListItem) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Column() {
          if (this.selectedId === c.id) {
            Rect().width(3).height(30).fill($r('app.color.app_primary')).borderRadius(2)
          }
        }.width(3)
        MetaIcon({ category: 'AvatarIcon', name: this.listIcon(c), iconSize: 42, previewOnly: true, remoteFallback: true, passive: true })
        Column({ space: 3 }) {
          Text(this.avatarName(c.id, c.name)).fontSize(14)
            .fontWeight(this.selectedId === c.id ? FontWeight.Medium : FontWeight.Normal)
            .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('Lv. ' + c.level).fontSize(12).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.selectingForPlan) { this.planMark(c.id) }
      }.width('100%').padding({ left: 6, right: 8 })
    }
    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
    .width('100%').height(64).padding(0).border({ width: 0 }).borderRadius(6)
    .backgroundColor(this.selectedId === c.id ? $r('app.color.app_primary_bg') : Color.Transparent)
    .accessibilityGroup(true).accessibilitySelected(this.selectingForPlan ? this.planSelectedIds.includes(c.id) : this.selectedId === c.id)
    .accessibilityText(this.avatarName(c.id, c.name) + '，等级 ' + c.level +
      (this.selectingForPlan ? (this.planSelectedIds.includes(c.id) ? '，已选择' : '，未选择') : ''))
    .onClick(() => this.activateRosterItem(c))
    .bindContextMenuWithResponse((): void => { this.rosterActions(c); },
      { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  private gridWeapon(summary: CharacterGridSummary) {
    Row({ space: 5 }) {
      if (summary.weaponId > 0) {
        if (summary.weaponIcon) {
          MetaIcon({ category: 'EquipIcon', name: summary.weaponIcon, iconSize: this.compactGrid ? 24 : 30,
            previewOnly: true, remoteFallback: false, passive: true }).accessibilityLevel('no')
        }
        Column({ space: 2 }) {
          if (!this.compactGrid || !summary.weaponIcon) {
            Text(summary.weaponName).fontSize(11).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
          Text(`Lv.${summary.weaponLevel} · R${summary.refinement}`)
            .maxLines(1).minFontSize(9).maxFontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      } else {
        Text(summary.unequipped ? $r('app.string.bag_unequipped') : $r('app.string.bag_unknown_equipped'))
          .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%').textAlign(TextAlign.Center)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.width('100%').constraintSize({ minHeight: 34 }).accessibilityGroup(true)
      .accessibilityDescription(this.compactGrid && summary.weaponIcon ? summary.weaponName : '')
  }

  @Builder
  characterTile(c: CharacterListItem, summary: CharacterGridSummary) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          MetaIcon({ category: 'AvatarIcon', name: WikiMetaService.iconOfAvatar(c.id) || c.icon, iconSize: 48, previewOnly: true, remoteFallback: true, passive: true })
          Column({ space: 4 }) {
            Text('C' + summary.constellation).fontSize(12).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.app_primary_text')).accessibilityDescription($r('app.string.ui_character_constellation'))
            Text('♥ ' + summary.friendship).fontSize(11).fontColor($r('app.color.text_secondary'))
              .accessibilityDescription($r('app.string.ui_character_friendship'))
          }.alignItems(HorizontalAlign.Start)
        }
        Text(this.avatarName(c.id, c.name)).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%').textAlign(TextAlign.Center)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Text(c.level > 0 ? `Lv. ${c.level}` : 'Lv. —').fontSize(12).fontColor($r('app.color.text_secondary'))
          if (this.selectingForPlan) { this.planMark(c.id) }
        }.constraintSize({ minHeight: 22 })
        Divider().color($r('app.color.divider'))
        this.gridWeapon(summary)
        Text(`A ${summary.normal}  E ${summary.skill}  Q ${summary.burst}`)
          .width('100%').maxLines(1).minFontSize(10).maxFontSize(13).fontWeight(FontWeight.Medium)
          .textAlign(TextAlign.Center).fontColor($r('app.color.text_primary'))
          .accessibilityDescription($r('app.string.character_skill_title'))
      }.width('100%').padding({ top: 8, bottom: 8, left: 6, right: 6 })
    }
    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
    .width('100%').padding(0).constraintSize({ minHeight: 174 }).borderRadius(8)
    .backgroundColor(this.selectedId === c.id ? $r('app.color.app_primary_bg') : Color.Transparent)
    .border({ width: this.selectedId === c.id ? 1 : 0, color: $r('app.color.app_primary') })
    .accessibilityGroup(true).accessibilitySelected(this.selectingForPlan ? this.planSelectedIds.includes(c.id) : this.selectedId === c.id)
    .hoverEffect(HoverEffect.Highlight).focusable(true)
    .onClick(() => this.activateRosterItem(c))
    .bindContextMenuWithResponse((): void => { this.rosterActions(c); },
      { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  planSelectionActions() {
    Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).fontSize(12).height(44)
      .onClick(() => { this.selectingForPlan = false; this.planSelectedIds = []; })
    Button($r('app.string.ui_character_plan_selected'), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).fontSize(12).height(44)
      .enabled(this.planSelectedIds.length > 0 && !this.draftVm.busy)
      .onClick(() => this.planSelectedCharacters())
  }

  @Builder
  rosterPanel() {
    Column({ space: 4 }) {
      if (this.showGrid) {
        Grid(this.rosterPosition.grid) {
          LazyForEach(this.rosterSource, (item: CharacterListItem) => {
            GridItem() { this.characterTile(item, this.vm.gridSummary(item, this.appliedLocaleVersion)) }
          }, (item: CharacterListItem): string => this.rosterKey(item))
        }
        .columnsTemplate(this.rosterColumns).columnsGap(6).rowsGap(6).cachedCount(2)
        .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        .onAreaChange((_old: Area, area: Area): void => this.measureRoster(Number(area.width)))
        .onVisibleAreaChange([0], (shown: boolean): void => this.rosterVisible(true, shown))
        .onDisAppear((): void => this.rosterVisible(true, false))
      } else {
        List({ space: 2, scroller: this.rosterPosition.list }) {
          LazyForEach(this.rosterSource, (item: CharacterListItem) => {
            ListItem() { this.characterRow(item) }
          }, (item: CharacterListItem): string => this.rosterKey(item))
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(4)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .onVisibleAreaChange([0], (shown: boolean): void => this.rosterVisible(false, shown))
          .onDisAppear((): void => this.rosterVisible(false, false))
      }
      if (this.selectingForPlan) {
        Row({ space: 4 }) {
          Text('已选 ' + this.planSelectedIds.length).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          this.planSelectionActions()
        }.width('100%')
      }
      Text('共 ' + this.rosterCount + ' 位角色')
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').textAlign(TextAlign.Center).padding(8)
    }
    .width(this.isWide ? (this.showGrid ? (this.contentWidth >= 1200 ? 454 : 284) : 220) : '100%').height('100%').padding(6)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
  }

  @Builder
  propertiesPanel() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row() {
          Text($r('app.string.ui_character_header')).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          SymbolGlyph(this.propertiesExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(14).fontColor([$r('app.color.text_secondary')])
        }.width('100%').padding({ left: 14, right: 14 })
      }
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .width('100%').height(48).padding(0).backgroundColor(Color.Transparent)
      .onClick(() => { this.propertiesExpanded = !this.propertiesExpanded; })
      if (this.propertiesExpanded && this.currentDetail !== undefined) {
        GridRow({ columns: this.isWide ? 2 : 1, gutter: { x: 24, y: 8 } }) {
          ForEach(this.currentDetail.selectedProperties, (property: BaseProperty) => {
            GridCol() {
              Row({ space: 10 }) {
                Text(CharacterPage.propLabel(property.propertyType)).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
                Text() {
                  Span(property.displayValue).fontColor($r('app.color.text_primary'))
                  Span(property.displayAddition).fontColor($r('app.color.success_text'))
                }.fontSize(13).textAlign(TextAlign.End).constraintSize({ maxWidth: '65%' })
              }.width('100%').constraintSize({ minHeight: 28 })
            }
          }, (property: BaseProperty): string =>
            `${this.appliedLocaleVersion}:${property.propertyType}:${property.displayValue}:${property.displayAddition}`)
        }.width('100%').padding({ left: 14, right: 14, bottom: 14 })
      }
    }.width('100%').attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
  }

  private recommendation(slot: number): string {
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (detail === undefined) { return ''; }
    let properties: string[] = detail.recommend.subProperties;
    if (slot === 0) { properties = detail.recommend.sandMainProperties; }
    else if (slot === 1) { properties = detail.recommend.gobletMainProperties; }
    else if (slot === 2) { properties = detail.recommend.circletMainProperties; }
    const labels: string[] = [];
    for (const property of properties) {
      const label: string = this.propertyText(property, true);
      if (!labels.includes(label)) { labels.push(label); }
    }
    return labels.length > 0 ? labels.join(' · ') : '未提供推荐';
  }

  @Builder
  recommendationTile(slot: number) {
    Column({ space: 10 }) {
      Text([
        $r('app.string.ui_character_recommended_sand_properties'),
        $r('app.string.ui_character_recommended_goblet_properties'),
        $r('app.string.ui_character_recommended_circlet_properties'),
        $r('app.string.ui_character_recommended_append_properties'),
      ][slot])
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: 8 }) {
        Text(this.recommendation(slot)).fontSize(14).fontColor($r('app.color.text_primary'))
          .layoutWeight(1).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (slot === 0) {
          Image($r('app.media.UI_Icon_RelicType3')).width(30).height(30).renderMode(ImageRenderMode.Template)
            .fillColor($r('app.color.text_secondary')).opacity(0.65).accessibilityLevel('no')
        } else if (slot === 1) {
          Image($r('app.media.UI_Icon_RelicType4')).width(30).height(30).renderMode(ImageRenderMode.Template)
            .fillColor($r('app.color.text_secondary')).opacity(0.65).accessibilityLevel('no')
        } else if (slot === 2) {
          Image($r('app.media.UI_Icon_RelicType5')).width(30).height(30).renderMode(ImageRenderMode.Template)
            .fillColor($r('app.color.text_secondary')).opacity(0.65).accessibilityLevel('no')
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 92 }).padding(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
  }

  @Builder
  recommendationPanel() {
    GridRow({ columns: { xs: 1, sm: 2, md: 4 }, gutter: { x: 10, y: 10 },
      breakpoints: { value: ['320vp', '800vp'], reference: BreakpointsReference.ComponentSize } }) {
      ForEach([0, 1, 2, 3], (slot: number) => {
        GridCol() { this.recommendationTile(slot) }
      }, (slot: number): string => String(slot))
    }.width('100%')
  }

  private relicKey(relic: Reliquary): string {
    return `${this.detailRevision}:${this.selectedId}:${relic.id}:${relic.pos}:${this.vm.scoreOptionIndex}:` +
      `${this.vm.scoreSettings.revision}:${this.appliedLocaleVersion}`;
  }

  @Builder
  private relicScoreLabel(score: number) {
    Row({ space: 5 }) {
      ReliquaryScaleMark({ amount: score })
      Text(score.toFixed(1) + ' 分').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.five_star_text'))
    }.accessibilityGroup(true)
  }

  @Builder
  relicCard(relic: Reliquary, display: CharacterRelicDisplay) {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        MetaIcon({ category: 'RelicIcon', name: display.icon, iconSize: 42,
          previewOnly: true, remoteFallback: false, passive: true })
        Column({ space: 3 }) {
          Text(display.name || `#${relic.id}`).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text() {
            if (display.slot > 0) {
              Span(this.relicSlot(display.slot))
              if (display.setName) { Span(' · ') }
            }
            Span(display.setName || (display.slot ? '' : relic.posName))
          }.fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        Text('+' + relic.level + (display.rarity > 0 ? ' · ' + '★'.repeat(display.rarity) : ''))
          .fontSize(12).fontColor($r('app.color.text_secondary'))
        this.relicScoreLabel(this.relicScoreOf(relic))
      }.width('100%')
      Divider().color($r('app.color.card_stroke'))
      Row({ space: 8 }) {
        Text(CharacterPage.relicPropLabel(relic.mainProperty.propertyType)).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(relic.mainProperty.value).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      }.width('100%').constraintSize({ minHeight: 32 })
      Divider().color($r('app.color.card_stroke'))
      Column({ space: 4 }) {
        ForEach(relic.subProperties, (property: RelicProperty) => {
          Row({ space: 7 }) {
            Text(CharacterPage.relicPropLabel(property.propertyType)).fontSize(12).fontColor($r('app.color.text_secondary'))
              .layoutWeight(1).maxLines(2)
            Text(property.value).fontSize(13).fontColor($r('app.color.text_primary'))
            if (property.rollCount > 0) {
              Row({ space: 4 }) {
                ReliquaryScaleMark({ amount: property.rollCount, rolls: true })
                Text(String(property.rollCount)).fontSize(11).fontColor($r('app.color.four_star_text'))
                  .width(18).height(18).textAlign(TextAlign.Center).borderRadius(9)
                  .border({ width: 1, color: $r('app.color.four_star') })
                  .accessibilityText('包含初始词条，共 ' + property.rollCount + ' 次')
              }
            }
          }.width('100%').constraintSize({ minHeight: 28 })
        }, (property: RelicProperty): string => property.propertyType + '_' + property.value + '_' + property.times)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 244 }).padding(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
  }

  @Builder
  additionalDetails() {
    Column({ space: 0 }) {
      Button(this.talentsExpanded ? $r('app.string.ui_character_hide_talents') : $r('app.string.ui_character_talents'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .width('100%').height(44).hoverEffect(HoverEffect.Highlight)
        .onClick(() => { this.talentsExpanded = !this.talentsExpanded; })
      if (this.talentsExpanded && this.currentDetail !== undefined) {
        if (this.currentDetail.weapon.id > 0) {
          Text(this.currentWeaponName() + ' · ' + PromoteState.label(this.currentDetail.weapon.promoteLevel))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').padding(12)
        }
        ForEach(this.currentSkills(), (skill: MetaSkill, index: number) => {
          Column({ space: 6 }) {
            Text(skill.n + ' ' + this.skillLevelAt(index)).fontSize(14).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).width('100%')
            Text(WikiMetaService.cleanText(skill.d)).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          }.width('100%').padding(12)
        }, (skill: MetaSkill, index: number): string => String(this.selectedId) + '_' + index + '_' + this.appliedLocaleVersion + '_' + this.skillLevelAt(index))
        this.constellationLoadStatus()
        ForEach(this.constellationRows(), (entry: CharacterNameCardConstellation) => {
          CharacterConstellationDetails({ entry: entry }).padding(12)
        }, (entry: CharacterNameCardConstellation): string =>
          `${entry.detailRevision}:${entry.avatarId}:${entry.id}:${entry.pos}:${entry.localeRevision}:${this.appliedLocaleVersion}:${this.constellationVm.ready()}`)
      }
    }.width('100%').attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
  }

  @Builder
  detailPanel() {
    Column({ space: 12 }) {
      if (this.currentDetail !== undefined) {
        this.detailHeader()
        this.propertiesPanel()
        this.recommendationPanel()
        GridRow({ columns: { xs: 1, sm: 2, md: 3 }, gutter: { x: 10, y: 10 },
          breakpoints: { value: ['360vp', '720vp'], reference: BreakpointsReference.ComponentSize } }) {
          ForEach(this.relicVm.rows, (display: CharacterRelicDisplay) => {
            GridCol() { this.relicCard(display.relic, display) }
          }, (display: CharacterRelicDisplay): string => this.relicKey(display.relic) + ':' + display.key)
        }.width('100%')
        this.additionalDetails()
      }
    }.width('100%').onAppear((): void => { this.constellationVm.load(); })
  }

  private nameCardData(): CharacterNameCardData {
    const card: CharacterNameCardData = new CharacterNameCardData();
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (detail === undefined) { return card; }
    card.avatarId = detail.id;
    card.detailRevision = this.detailRevision;
    card.localeRevision = this.localeVersion;
    card.name = this.avatarName(detail.id, detail.name);
    card.icon = WikiMetaService.iconOfAvatar(detail.id) || detail.icon;
    card.level = detail.level; card.rarity = detail.rarity; card.fetter = detail.fetter;
    card.promoteLevel = Number.isInteger(detail.promoteLevel) && detail.promoteLevel >= 0 && detail.promoteLevel <= 6
      ? detail.promoteLevel : -1;
    if (detail.reliquaries.length > 0) {
      card.scoreValue = this.totalRelicScore();
      card.scoreText = card.scoreValue.toFixed(1) + ' 分';
    }
    card.nameCardPic = this.currentNameCardPic();
    card.weaponId = detail.weapon.id;
    card.equipmentState = detail.weapon.equipmentState;
    card.weaponName = this.currentWeaponName();
    card.weaponIcon = WikiMetaService.iconOfWeapon(detail.weapon.id);
    card.weaponLevel = detail.weapon.level; card.weaponRarity = detail.weapon.rarity;
    card.refinement = detail.weapon.affixLevel;
    const metadata: MetaSkill[] = this.currentSkills();
    const resolved: ResolvedAvatarSkill[] = SkillLevelService.resolve(detail);
    const detailRevision: number = this.detailRevision;
    const localeRevision: number = this.localeVersion;
    for (const kind of ['A', 'E', 'Q']) {
      const skill: CharacterNameCardSkill = new CharacterNameCardSkill();
      skill.avatarId = detail.id;
      skill.detailRevision = detailRevision;
      skill.localeRevision = localeRevision;
      const known: ResolvedAvatarSkill | undefined = resolved.find((row: ResolvedAvatarSkill): boolean => row.kind === kind);
      const meta: MetaSkill | undefined = metadata.find((item: MetaSkill): boolean => known === undefined
        ? item.k === kind : (item.canonicalName || item.n) === known.name && item.i === known.icon);
      if (known !== undefined) {
        skill.id = known.skillId;
        skill.groupId = known.groupId;
        skill.displayLevel = known.displayLevel;
        skill.name = known.name;
        skill.icon = known.icon;
        skill.levelText = SkillLevelService.formatSkill(known);
      }
      if (meta !== undefined) {
        skill.name = meta.n;
        skill.icon = meta.i;
        skill.description = WikiMetaService.cleanText(meta.d);
      }
      card.skills.push(skill);
    }
    card.constellations = this.constellationRows();
    return card;
  }

  @Builder
  detailHeader() {
    CharacterNameCard({ data: this.nameCardData(), compact: !this.isWide, cardHeight: this.isWide ? Math.min(400, Math.max(320, (this.contentWidth - 244) * 0.46)) : 300,
      onWeapon: (avatarId: number, weaponId: number, detail: number, locale: number): void =>
        this.openWeaponSheet(avatarId, weaponId, detail, locale),
      onSkill: (skill: CharacterNameCardSkill): void => this.openSkillSheet(skill),
      onConstellation: (entry: CharacterNameCardConstellation): void => this.openConstellationSheet(entry) })
  }

  @Builder
  constellationLoadStatus() {
    if (this.constellationVm.loading) {
      LoadingProgress().width(28).height(28).color($r('app.color.app_primary'))
        .accessibilityText($r('app.string.common_loading'))
    } else if (this.constellationVm.failed) {
      Row({ space: 12 }) {
        Text($r('app.string.wiki_data_error')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.constellationVm.load(); })
      }.width('100%').padding(10)
    }
  }

  @Builder
  skillSheet() {
    if (this.selectedWeapon !== undefined) {
      CharacterWeaponSheet({ weapon: this.selectedWeapon,
        propertyLabel: (type: string): ResourceStr => CharacterPage.propLabel(type) })
    } else if (this.selectedSkill !== undefined) {
      CharacterSkillSheet({ skill: this.selectedSkill })
    } else if (this.selectedConstellation !== undefined) {
      Scroll() {
        Column({ space: 12 }) {
          CharacterConstellationDetails({ entry: this.currentConstellation() })
          this.constellationLoadStatus()
        }.width('100%').padding({ left: 20, right: 20, top: 10, bottom: 32 })
      }.width('100%').height('100%').align(Alignment.Top).fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }
  }

  @Builder
  planPickerSheet() {
    CultivationDraftEditor({ vm: this.draftVm, uid: this.vm.archiveId ? '' : this.currentUid,
      onClose: (): void => { this.showPlanSheet = false; this.draftVm.cancel(); } })
  }

  private exportLabels(): CharacterExportLabels {
    const labels: CharacterExportLabels = new CharacterExportLabels();
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context === undefined) { return labels; }
    const text = (key: Resource): string => context.resourceManager.getStringSync(key.id);
    labels.friendship = text($r('app.string.ui_character_friendship'));
    labels.weapon = text($r('app.string.ui_gacha_pivot_weapon')) + ' · ';
    labels.unequipped = text($r('app.string.bag_unequipped'));
    labels.unknownEquipment = text($r('app.string.bag_unknown_equipped'));
    labels.main = text($r('app.string.character_weapon_main'));
    labels.secondary = text($r('app.string.wiki_secondary'));
    labels.calculated = text($r('app.string.character_weapon_curve'));
    labels.unknownLevel = text($r('app.string.character_skill_unknown'));
    labels.unknownBonus = text($r('app.string.character_export_unknown_bonus'));
    labels.unknownTalents = text($r('app.string.character_export_unknown_talents'));
    labels.ascension = (stage: number): string => stage < 0 ? text($r('app.string.character_weapon_unknown_ascension')) :
      context.resourceManager.getStringSync($r('app.string.bag_equipment_ascension').id, stage);
    labels.score = (amount: string): string =>
      context.resourceManager.getStringSync($r('app.string.character_export_score').id, amount);
    return labels;
  }

  private async exportDetailText(): Promise<void> {
    const request: number = ++this.exportRequest;
    const detail: CharacterDetail | undefined = this.currentDetail;
    if (detail === undefined || this.selectedId !== detail.id || this.vm.selectedId !== detail.id) { return; }
    await this.copyCharacters([detail], false, request);
  }

  private async exportAllText(): Promise<void> {
    // An incomplete batch is still a newer choice and cancels a pending single-character copy.
    const request: number = ++this.exportRequest;
    const visible: CharacterListItem[] = this.filteredItems();
    if (visible.length === 0) { this.toast($r('app.string.character_export_empty')); return; }
    const details: CharacterDetail[] = [];
    for (const item of visible) {
      const detail: CharacterDetail | undefined = this.vm.detailMap.get(item.id);
      if (detail === undefined || detail.id !== item.id) {
        this.toast($r('app.string.character_export_incomplete'));
        return;
      }
      details.push(detail);
    }
    await this.copyCharacters(details, true, request);
  }

  private async copyCharacters(details: CharacterDetail[], batch: boolean, request: number): Promise<void> {
    const locale: number = this.localeVersion;
    const restored: number = this.restoreVersion;
    const score: number = this.scoreVersion;
    const filters: CharacterFilterToken[] = this.charTokens;
    const sort: CharacterSortKind = this.charSort;
    const uid: string = this.currentUid;
    const revision: number = this.detailRevision;
    const operation: CharacterExportService = this.vm.beginTextExport((): boolean =>
      request === this.exportRequest && this.attached && this.routeVisible &&
      locale === this.localeVersion && restored === this.restoreVersion && score === this.scoreVersion && uid === this.currentUid &&
      (batch ? filters === this.charTokens && sort === this.charSort :
        revision === this.detailRevision && this.selectedId === details[0].id && this.currentDetail === details[0]));
    if (!operation.current()) { return; }
    try {
      const text: string = await operation.text(details,
        (type: string, relic: boolean): string => this.propertyText(type, relic), this.exportLabels());
      if (!text || !operation.current()) { return; }
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      if (operation.current()) {
        this.toast(batch ? $r('app.string.character_export_copied', details.length) : $r('app.string.ui_ai_copied_text'));
      }
    } catch (_) {
      if (operation.current()) { this.toast($r('app.string.ui_copy_failed')); }
    }
  }

  private addCurrentToPlan(weaponOnly: boolean = false): void {
    const character: CharacterListItem | undefined = this.vm.items.find((item: CharacterListItem): boolean => item.id === this.selectedId);
    if (character !== undefined) { this.openCharacterDraft([character], weaponOnly); }
  }

  private openCharacterDraft(items: CharacterListItem[], weaponOnly: boolean = false): void {
    if (this.draftVm.busy || items.length === 0 ||
      !items.every((item: CharacterListItem): boolean => this.ownsRosterItem(item))) { return; }
    this.showPlanSheet = true;
    if (this.vm.archiveId) {
      this.draftVm.archived(this.vm.archiveUid, items.slice(), this.vm.detailMap, weaponOnly ? 'weapon' : 'avatar', false);
      return;
    }
    this.draftVm.characters(this.currentUid, items.slice(), weaponOnly).then(() => {});
  }

  private addCurrentWithWeapon(character?: CharacterListItem): void {
    const target: CharacterListItem | undefined = character ??
      this.vm.items.find((item: CharacterListItem): boolean => item.id === this.selectedId);
    if (target === undefined || this.draftVm.busy || !this.ownsRosterItem(target)) { return; }
    this.showPlanSheet = true;
    if (this.vm.archiveId) {
      this.draftVm.archived(this.vm.archiveUid, [target], this.vm.detailMap, 'both', false);
      return;
    }
    this.draftVm.characterAndWeapon(this.currentUid, target).then(() => {});
  }

  private openBatchCharacterDraft(items: CharacterListItem[]): void {
    if (this.draftVm.busy || items.length === 0) { return; }
    this.showPlanSheet = true;
    if (this.vm.archiveId) {
      this.draftVm.archived(this.vm.archiveUid, items.slice(), this.vm.detailMap, 'both', true);
      return;
    }
    this.draftVm.batchCharacters(this.currentUid, items.slice()).then(() => {});
  }

  static kindLabel(k: string): string {
    switch (k) {
      case 'A': return '普攻';
      case 'E': return '战技';
      case 'Q': return '元素爆发';
      case 'P': return '被动';
      default: return '其他';
    }
  }

  /** Skill IDs join verified metadata; unknown mapping is displayed explicitly. */
  private skillLevelAt(idx: number): string {
    const detail: CharacterDetail | undefined = this.currentDetail;
    const meta: MetaSkill | undefined = this.currentSkills()[idx];
    if (detail === undefined || meta === undefined) { return ''; }
    const skill: ResolvedAvatarSkill | undefined = SkillLevelService.forMetaSkill(detail, meta);
    return skill !== undefined ? SkillLevelService.formatSkill(skill)
      : ['A', 'E', 'Q'].indexOf(SkillLevelService.kindOfMetaSkill(detail, meta)) >= 0 ? '等级未知' : '';
  }

  /** 战斗天赋等级徽章（无参读取组件状态；参数 name/idx 为常量槽位，满足 @Builder 刷新规则） */
  @Builder
  skillLevelBadge(idx: number) {
    if (this.skillLevelAt(idx).length > 0) {
      Text(this.skillLevelAt(idx))
        .fontSize(10)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.app_primary_text'))
        .padding({ left: 6, right: 6, top: 1, bottom: 1 })
        .borderRadius(7)
        .backgroundColor($r('app.color.app_primary_bg'))
    }
  }

  /** 攻略外链：米游社/B站搜索当前角色（openLink 拉起浏览器） */
  openStrategy(target: string): void {
    if (this.currentDetail === undefined) {
      return;
    }
    const name: string = this.currentDetail.name;
    const url: string = target === 'mys'
      ? `https://www.miyoushe.com/ys/search?keyword=${encodeURIComponent(name + ' 攻略')}`
      : `https://search.bilibili.com/all?keyword=${encodeURIComponent('原神 ' + name + ' 攻略')}`;
    try {
      const host = this.getUIContext().getHostContext();
      if (host === undefined) {
        return;
      }
      const ui = host as common.UIAbilityContext;
      ui.openLink(url).catch((e: Error) => {
        this.toast(`打开失败：${e.message}`);
      });
    } catch (e) {
      this.toast(`打开失败：${(e as Error).message}`);
    }
  }

  private relicSlot(slot: number): ResourceStr {
    switch (slot) {
      case 1: return $r('app.string.bag_slot_flower');
      case 2: return $r('app.string.bag_slot_plume');
      case 3: return $r('app.string.bag_slot_sands');
      case 4: return $r('app.string.bag_slot_goblet');
      case 5: return $r('app.string.bag_slot_circlet');
      default: return '';
    }
  }

  private relicScoreOf(reliquary: Reliquary): number {
    const detail: CharacterDetail | undefined = this.currentDetail;
    return detail === undefined ? 0 : ReliquaryScore.forCharacter(reliquary, detail, this.vm.scoreWeights(detail.id));
  }

  private totalRelicScore(): number {
    const detail: CharacterDetail | undefined = this.currentDetail;
    return detail === undefined ? 0 : ReliquaryScore.totalForCharacter(detail, this.vm.scoreWeights(detail.id));
  }

  private scoreLabel(option: CharacterScoreOption | undefined): ResourceStr {
    return option === undefined || option.key === 'recommend'
      ? $r('app.string.ui_character_score_algorithm_hoyolab_recommend') : option.label;
  }

  private scoreSelectOptions(): SelectOption[] {
    return this.vm.scoreOptions.map((option: CharacterScoreOption): SelectOption => ({ value: this.scoreLabel(option) }));
  }

  /** The same menu position can mean another saved profile after a rename or deletion. */
  private scorePickerKey(): string {
    return [this.selectedId, this.detailRevision, this.restoreVersion, this.scoreVersion,
      this.vm.scoreSettings.revision, this.vm.scoreOptionIndex, this.scorePickerRetry].join(':');
  }

  private async setScoreOption(owner: string, index: number): Promise<void> {
    if (!this.attached || !this.routeVisible || this.showScoreSheet || this.currentDetail === undefined ||
      this.currentDetail.id !== this.selectedId || owner !== this.scorePickerKey()) { return; }
    try {
      await this.vm.selectScoreOption(this.currentDetail.id, index);
    } catch (_) {
      if (!this.attached || !this.routeVisible || owner !== this.scorePickerKey()) { return; }
      this.scorePickerRetry++;
      this.toast($r('app.string.bag_score_save_error'));
    }
  }

  private openScoreEditor(): void {
    if (this.currentDetail === undefined) { return; }
    this.scoreEditAvatarId = this.currentDetail.id;
    this.scoreEdit = this.vm.beginScoreEdit(this.scoreEditAvatarId);
    this.showScoreSheet = true;
  }

  private scoreConfirmation(owner: BackpackScoreEdit): (profile: BackpackScoreProfile, deletedIds: string[]) => void {
    return (profile: BackpackScoreProfile, deletedIds: string[]): void => {
      if (this.scoreEdit === owner) { this.saveScore(profile, deletedIds); }
    };
  }

  private async saveScore(profile: BackpackScoreProfile, deletedIds: string[]): Promise<void> {
    if (!this.attached || !this.routeVisible || !this.showScoreSheet || this.savingScore ||
      this.currentDetail?.id !== this.scoreEditAvatarId) {
      return;
    }
    const edit: BackpackScoreEdit = this.scoreEdit;
    this.savingScore = true;
    try {
      await this.vm.saveScore(this.scoreEditAvatarId, edit, profile, deletedIds);
      if (this.attached && this.scoreEdit === edit) { this.showScoreSheet = false; }
    } catch (_) {
      if (this.attached && this.routeVisible && this.showScoreSheet && this.scoreEdit === edit) {
        this.toast($r('app.string.bag_score_save_error'));
      }
    } finally { this.savingScore = false; }
  }

  @Builder
  scoreEditorSheet() {
    Scroll() {
      Column() {
        ReliquaryScoreEditor({
          initialProfile: this.scoreEdit.profile,
          savedProfiles: this.vm.scoreSettings.profiles,
          warning: this.vm.scoreSettings.warning,
          onConfirm: this.scoreConfirmation(this.scoreEdit),
          onCancel: () => { this.showScoreSheet = false; }
        })
      }.width('100%').padding(20)
    }.width('100%').height('100%')
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  private propertyText(type: string, relic: boolean = false): string {
    const label: ResourceStr = relic ? CharacterPage.relicPropLabel(type) : CharacterPage.propLabel(type);
    if (typeof label === 'string') { return label; }
    return this.getUIContext().getHostContext()?.resourceManager.getStringSync(label.id) ?? type;
  }

  static relicPropLabel(type: string): ResourceStr {
    if (type === '2' || type === 'FIGHT_PROP_HP') { return $r('app.string.ui_stat_hp'); }
    if (type === '5' || type === 'FIGHT_PROP_ATTACK') { return $r('app.string.ui_stat_atk'); }
    if (type === '8' || type === 'FIGHT_PROP_DEFENSE') { return $r('app.string.ui_stat_def'); }
    return CharacterPage.propLabel(type);
  }

  /** 属性类型 → 界面语言标签（兼容：字符串 FIGHT_PROP_* 与数字 FightProperty 枚举） */
  static propLabel(type: string): ResourceStr {
    switch (type) {
      case '2':
      case 'FIGHT_PROP_HP':
      case 'FIGHT_PROP_MAX_HP':
      case '2000': return $r('app.string.ui_stat_max_hp');
      case '5':
      case 'FIGHT_PROP_ATTACK':
      case 'FIGHT_PROP_CUR_ATTACK':
      case '2001': return $r('app.string.ui_stat_atk');
      case '8':
      case 'FIGHT_PROP_DEFENSE':
      case 'FIGHT_PROP_CUR_DEFENSE':
      case '2002': return $r('app.string.ui_stat_def');
      case 'FIGHT_PROP_HP_PERCENT':
      case '3':
      case '3.0': return $r('app.string.ui_stat_hp');
      case 'FIGHT_PROP_ATTACK_PERCENT':
      case '6':
      case '6.0': return $r('app.string.ui_stat_atk');
      case 'FIGHT_PROP_DEFENSE_PERCENT':
      case '9':
      case '9.0': return $r('app.string.ui_stat_def');
      case 'FIGHT_PROP_BASE_HP':
      case '1': return $r('app.string.ui_stat_base_hp');
      case 'FIGHT_PROP_BASE_ATTACK':
      case '4': return $r('app.string.ui_stat_base_atk');
      case 'FIGHT_PROP_BASE_DEFENSE':
      case '7': return $r('app.string.ui_stat_base_def');
      case 'FIGHT_PROP_CRITICAL':
      case '20': return $r('app.string.ui_stat_cr');
      case 'FIGHT_PROP_CRITICAL_HURT':
      case '22': return $r('app.string.ui_stat_c_dmg');
      case 'FIGHT_PROP_ELEMENT_MASTERY':
      case '28': return $r('app.string.ui_stat_em');
      case 'FIGHT_PROP_CHARGE_EFFICIENCY':
      case '23': return $r('app.string.ui_stat_ce');
      case 'FIGHT_PROP_HEAL_ADD':
      case '26': return $r('app.string.ui_stat_hb');
      case 'FIGHT_PROP_HEALED_ADD':
      case '27': return $r('app.string.ui_stat_hdb');
      case 'FIGHT_PROP_FIRE_ADD_HURT':
      case '40': return $r('app.string.ui_stat_db_fire');
      case 'FIGHT_PROP_WATER_ADD_HURT':
      case '42': return $r('app.string.ui_stat_db_water');
      case 'FIGHT_PROP_GRASS_ADD_HURT':
      case '43': return $r('app.string.ui_stat_db_grass');
      case 'FIGHT_PROP_ELEC_ADD_HURT':
      case '41': return $r('app.string.ui_stat_db_elec');
      case 'FIGHT_PROP_ICE_ADD_HURT':
      case '46': return $r('app.string.ui_stat_db_ice');
      case 'FIGHT_PROP_WIND_ADD_HURT':
      case '44': return $r('app.string.ui_stat_db_wind');
      case 'FIGHT_PROP_ROCK_ADD_HURT':
      case '45': return $r('app.string.ui_stat_db_rock');
      case 'FIGHT_PROP_PHYSICAL_ADD_HURT':
      case '30': return $r('app.string.ui_stat_db_physical');
      case 'FIGHT_PROP_FIRE_SUB_HURT':
      case '50': return $r('app.string.ui_stat_res_fire');
      case 'FIGHT_PROP_WATER_SUB_HURT':
      case '52': return $r('app.string.ui_stat_res_water');
      case 'FIGHT_PROP_GRASS_SUB_HURT':
      case '53': return $r('app.string.ui_stat_res_grass');
      case 'FIGHT_PROP_ELEC_SUB_HURT':
      case '51': return $r('app.string.ui_stat_res_elec');
      case 'FIGHT_PROP_ICE_SUB_HURT':
      case '56': return $r('app.string.ui_stat_res_ice');
      case 'FIGHT_PROP_WIND_SUB_HURT':
      case '54': return $r('app.string.ui_stat_res_wind');
      case 'FIGHT_PROP_ROCK_SUB_HURT':
      case '55': return $r('app.string.ui_stat_res_rock');
      case 'FIGHT_PROP_PHYSICAL_SUB_HURT':
      case '29': return $r('app.string.ui_stat_res_physical');
      case 'FIGHT_PROP_SPEED_PERCENT':
      case '11': return $r('app.string.ui_stat_movement_speed');
      case 'FIGHT_PROP_SKILL_CD_MINUS_RATIO':
      case '80': return $r('app.string.ui_stat_skill_cd_reduce');
      case 'FIGHT_PROP_SHIELD_COST_MINUS_RATIO':
      case '81': return $r('app.string.ui_stat_shield_strength');
      case 'FIGHT_PROP_CUR_HP':
      case '1010': return $r('app.string.ui_stat_current_hp');
      default: return type;
    }
  }

  @Builder
  detailViewport() {
    Scroll(this.detailScroller) {
      Column({ space: 12 }) {
        if (this.currentDetail !== undefined) {
          this.detailPanel()
        } else if (this.vm.loading || this.vm.detailLoading || this.vm.loadingDetail) {
          LoadingProgress().width(36).height(36).color($r('app.color.app_primary'))
          Text($r('app.string.ui_common_loading')).fontSize(13).fontColor($r('app.color.text_secondary'))
        } else if (!this.vm.archiveId && this.selectedId > 0) {
          Button($r('app.string.common_error'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
            .onClick((): void => { this.selectCharacter(this.selectedId); })
        } else {
          Text($r('app.string.ui_character_select_detail')).fontSize(13).fontColor($r('app.color.text_secondary'))
        }
      }.width('100%').padding({ bottom: 16, right: this.isWide ? 4 : 0 })
    }.width('100%').height('100%').scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      .bindSheet($$this.showSkillSheet, this.skillSheet(), {
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
        width: this.isWide ? 560 : undefined, height: '82%', showClose: true, dragBar: true,
        title: { title: this.selectedWeapon !== undefined ? $r('app.string.character_weapon_details') :
          this.selectedConstellation !== undefined ? $r('app.string.ui_character_constellation') :
          $r('app.string.character_skill_title') },
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
        onDisappear: (): void => { if (!this.showSkillSheet) { this.closeSkillSheet(); } },
      })
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column({ space: 0 }) {
        this.header()
        if (!this.isLoggedIn && !this.vm.archiveId) {
          CharacterOfflineGuide({ active: this.routeVisible && !this.showArchives,
            onBrowse: (): void => { this.browseArchives(); } }).layoutWeight(1).width('100%')
        } else {
          if (this.vm.items.length === 0) {
            Column({ space: 10 }) {
              if (this.vm.loading) {
                LoadingProgress().width(32).height(32).color($r('app.color.app_primary'))
                Text($r('app.string.ui_common_loading')).fontSize(13).fontColor($r('app.color.text_secondary'))
              } else if (this.vm.retryRoster) {
                Button($r('app.string.common_error'), { type: ButtonType.Normal })
                  .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                  .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
                  .onClick((): void => { this.reload(); })
              } else {
                Text(this.vm.message || $r('app.string.ui_character_no_data'))
                  .fontSize(14).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
              }
            }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(24)
          } else if (this.isWide) {
            Row({ space: 12 }) {
              this.rosterPanel()
              Column() { this.detailViewport() }.layoutWeight(1).height('100%')
            }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, bottom: 12 })
          } else {
            Column() {
              if (this.showMobileDetail) { this.detailViewport() }
              else { this.rosterPanel() }
            }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, bottom: 12 })
          }
        }
      }
      .width('100%').height('100%')
      .onKeyEvent((event: KeyEvent): void => this.onCharacterKey(event))
      .onAreaChange((_old: Area, area: Area) => {
        const width: number = Number(area.width);
        if (!Number.isFinite(width) || width <= 0) { return; }
        const nextWide: boolean = width >= 840;
        if (this.isWide && !nextWide && this.currentDetail !== undefined && !this.selectingForPlan) {
          this.showMobileDetail = true;
        }
        this.contentWidth = width;
        this.isWide = nextWide;
      })
      .bindSheet($$this.showPlanSheet, this.planPickerSheet(), {
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 680 : undefined,
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel), title: { title: '加入养成计划' },
        showClose: true, dragBar: true, height: '90%', onDisappear: (): void => { this.draftVm.cancel(); },
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel), backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel) })
    }.width('100%').height('100%')
  }
}

@Entry
@Component
struct CharacterPageRoute {
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.backHandlers.consume(4); }

  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      CharacterPage({ embeddedBack: this.backHandlers, routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
