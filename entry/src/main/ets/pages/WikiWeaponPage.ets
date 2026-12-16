import { WikiNameCache, WikiNameIndex, WikiNameQuery, WikiNameSnapshot, WikiNameToken } from '../model/WikiNameSearch';
import { WikiWeaponFacet, WikiWeaponFilter } from '../model/WikiWeaponFilter';
import { wikiNameBar } from '../components/WikiNameBar';
import { fileUri } from '@kit.CoreFileKit';
import { WishHistoryWikiParams } from '../model/WishHistory';
import { CultivationDraftViewModel } from '../viewmodel/CultivationDraftViewModel';
import { CultivationDraftEditor } from '../components/CultivationDraftEditor';
/**
 * WikiWeaponPage.ets（@Entry）
 * 武器资料（对齐 Windows WikiWeaponPage）：列表/详情双栏（宽屏）/ 单栏切换（窄屏）。
 * 数据：rawfile/metadata/weapon_meta.json；图标：rawfile/icons（离线）。
 * 区块：简介（大图/类型/稀有度/描述）、精炼 1-5、养成材料。
 */
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { WikiMetaService, WikiWeaponMeta, MetaMaterial } from '../service/WikiMetaService';
import { BaseValueService, WeaponBaseValues } from '../service/BaseValueService';
import { DesktopNavigation, EmbeddedBack, SearchFocus } from '../common/DesktopNavigation';
import { AppBackButton } from '../components/AppBackButton';
import { PageBackdrop } from '../components/PageBackdrop';
import { PageToolbar } from '../components/PageToolbar';
import { WikiLabel, WikiResults, WikiSourceNote } from '../components/WikiDisplay';
import { WikiDetailText } from '../components/WikiDetailText';
import { wikiMaterialLabel } from '../components/WikiItemQuality';
import { WikiCatalogRow, WikiCatalogTile } from '../components/WikiCatalogCells';
import { MetaIcon } from '../components/MetaIcon';
import { WikiCatalogPosition } from '../components/WikiCatalogPosition';
import { WikiDetailLoad } from '../components/WikiDetailLoad';
import { WikiFilterFocus } from '../components/WikiFilterFocus';
import { WikiWeaponCatalogSource } from '../components/WikiWeaponCatalogSource';
import { WikiFilterGroup } from '../components/WikiFilterGroup';
import { GameDataService } from '../service/GameDataService';
import { MediaCacheState } from '../data/local/MediaCacheState';
import { StandardIconService } from '../data/remote/StandardIconService';
import { CachedImageProbe } from '../data/local/CachedImageProbe';
import { AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier, UiSurface, FieldSurfaceModifier } from '../common/UiSurface';

class WikiWeaponArtFrame {
  source: string;
  sequence: number;
  readonly updated: boolean;
  readonly generation: number = MediaCacheState.generation();
  constructor(source: string, sequence: number, updated: boolean = false) {
    this.source = source; this.sequence = sequence; this.updated = updated;
  }
}

/** Windows GachaEquipIconConverter uses the same icon identity with a UI_Gacha_ prefix. */
@Component
struct WikiWeaponArt {
  @Prop @Watch('resolve') icon: string = '';
  @State sources: WikiWeaponArtFrame[] = [];
  @State private artUnavailable: boolean = false;
  private active: boolean = false;
  private sequence: number = 0;

  aboutToAppear(): void { this.active = true; this.resolve(); }
  aboutToDisappear(): void { this.active = false; this.sequence++; }

  private resolve(): Promise<void> {
    this.artUnavailable = false;
    return this.loadArt(true);
  }

  private async loadArt(preferUpdate: boolean): Promise<void> {
    const sequence: number = ++this.sequence;
    const generation: number = MediaCacheState.generation();
    this.sources = [];
    if (!this.active || !/^UI_EquipIcon_[A-Za-z0-9_-]+$/.test(this.icon)) { return; }
    const name: string = `UI_Gacha_${this.icon.substring(3)}`;
    if (preferUpdate) {
      try {
        const uri: string = GameDataService.getInstance().readIcon('GachaEquipIcon', name);
        if (uri) { this.sources = [new WikiWeaponArtFrame(uri, sequence, true)]; return; }
      } catch (_) { /* The packaged icon remains available. */ }
    }
    if (!MediaCacheState.isCurrent(generation)) { return; }
    let path: string = '';
    try { path = await StandardIconService.ensure('GachaEquipIcon', name); }
    catch (_) { /* The ordinary equipment image is also available offline. */ }
    if (!this.active || sequence !== this.sequence || !MediaCacheState.isCurrent(generation)) { return; }
    if (path.length > 0) { this.sources = [new WikiWeaponArtFrame(fileUri.getUriFromPath(path), sequence)]; }
    else { this.artUnavailable = true; }
  }

  build() {
    Stack() {
      if (this.sources.length > 0) {
        ForEach(this.sources, (frame: WikiWeaponArtFrame) => {
          Image(frame.source).width('100%').height('100%').objectFit(ImageFit.Contain)
            .draggable(false).copyOption(CopyOptions.LocalDevice)
            .onError(() => {
              if (!this.active || this.sources[0]?.sequence !== frame.sequence) { return; }
              this.sources = [];
              if (!frame.updated) {
                CachedImageProbe.report(frame.source);
                this.artUnavailable = MediaCacheState.isCurrent(frame.generation);
              }
              else if (MediaCacheState.isCurrent(frame.generation)) { this.loadArt(false); }
            })
        }, (frame: WikiWeaponArtFrame): string => `${frame.sequence}_${frame.source}`)
      } else {
        MetaIcon({ category: 'EquipIcon', name: this.icon, iconSize: 144,
          previewOnly: !this.artUnavailable, remoteFallback: this.artUnavailable })
      }
    }.width('100%').height('100%')
  }
}

@Component
export struct WikiWeaponPage {
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('isDarkMode') isDarkMode: boolean = false;
  @Prop embedMode: boolean = false;
  embeddedBack: EmbeddedBack | undefined = undefined;
  private releaseEmbeddedBack: (() => void) | undefined = undefined;
  @Prop @Watch('onFindRequested') findRequest: number = 0;
  private readonly findFocus: SearchFocus = new SearchFocus();
  @State private filterFocus: WikiFilterFocus = new WikiFilterFocus();
  private composing: boolean = false;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @State loading: boolean = true;
  /** Metadata and route ownership belong to this mounted page only. */
  private active: boolean = false;
  private loadSequence: number = 0;
  private routeItemId: number = 0;
  private routeRequested: boolean = false;
  @State routeMessage: ResourceStr = '';
  @State weapons: WikiWeaponMeta[] = [];
  @State materials: Map<number, MetaMaterial> = new Map();
  @State selectedId: number = 0;
  /** 当前详情对象（页面 @State 显式赋值驱动刷新） */
  @State current: WikiWeaponMeta | undefined = undefined;
  @State keyword: string = '';
  @State nameTokens: WikiNameToken[] = [];
  @State suggestions: WikiNameToken[] = [];
  private static readonly searchCatalog: WikiNameCache<WikiWeaponMeta> = new WikiNameCache<WikiWeaponMeta>();
  private nameIndex: WikiNameIndex = new WikiNameIndex();
  @State gridMode: boolean = false;
  @State showFilters: boolean = false;
  @State qualities: string[] = [];
  @State weaponTypes: string[] = [];
  @State properties: string[] = [];
  private facetIndex: WikiWeaponFilter = new WikiWeaponFilter();
  @State private activeFacets: WikiWeaponFacet[] = [];
  @State private facetSuggestions: WikiWeaponFacet[] = [];
  @State private draftSlots: number = 0;
  @State visibleCount: number = 0;
  @State appliedLocaleVersion: number = 0;
  @State showDetail: boolean = false;
  @State isWide: boolean = false;
  @StorageProp('appForeground') @Watch('syncDetail') foreground: boolean = true;
  private readonly detailLoad: WikiDetailLoad = new WikiDetailLoad();
  private pageVisible: boolean = true;
  @State private detailReady: boolean = false;
  private detailScroller: Scroller = new Scroller();
  /** 列表懒加载数据源 */
  private readonly listSource: WikiWeaponCatalogSource = new WikiWeaponCatalogSource();
  private readonly catalogPosition: WikiCatalogPosition = new WikiCatalogPosition((grid: boolean): number => {
    const id: number = this.selectedId;
    if (!this.active || this.loading || !id || grid !== this.gridMode || (!this.isWide && this.showDetail)) { return -1; }
    return this.listSource.getItems().findIndex((item: WikiWeaponMeta): boolean => item.id === id);
  });
  /** 基础数值滑条状态 */
  @State curLevel: number = 1;
  @State curPromoted: boolean = false;
  @State curAttack: number = 0;
  @State curSecondary: string = '';
  @State baseLoadFailed: boolean = false;
  @State statsExpanded: boolean = true;
  @State refinementIndex: number = 0;
  private valueSequence: number = 0;

  toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel), message: msg, duration: 1500
      });
    } catch (_) { /* The host may already have closed. */ }
  }
  @State draftVm: CultivationDraftViewModel = new CultivationDraftViewModel();
  @State showPlanSheet: boolean = false;

  aboutToDisappear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = undefined;
    this.findFocus.cancel();
    this.filterFocus.reset();
    this.composing = false;
    this.active = false;
    this.detailLoad.detach();
    this.catalogPosition.detach();
    this.loadSequence++;
    this.valueSequence++;
    this.showPlanSheet = false;
    this.draftVm.cancel();
  }

  aboutToAppear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = this.embeddedBack?.attach(10, (): boolean => this.onBackPress());
    this.active = true;
    this.pageVisible = true;
    this.readRouteItem();
    this.gridMode = PreferencesStore.getBool('wiki.weapon.grid', false);
    this.load();
  }

  private readRouteItem(): void {
    this.routeItemId = 0;
    this.routeRequested = false;
    // Embedded pages share Index's router context; it must never select a Wiki item.
    if (this.embedMode) { return; }
    try {
      const params: WishHistoryWikiParams | undefined = this.getUIContext().getRouter().getParams() as WishHistoryWikiParams | undefined;
      if (params !== undefined && params !== null && params.itemId !== undefined) {
        this.routeRequested = true;
        if (typeof params.itemId === 'number' && Number.isInteger(params.itemId)
          && params.itemId >= 10000 && params.itemId <= 99999) { this.routeItemId = params.itemId; }
      }
    } catch (_) {
      this.routeRequested = true;
    }
  }

  private ownsLoad(sequence: number): boolean { return this.active && sequence === this.loadSequence; }

  private onLocaleChanged(): void { this.filterFocus.reset(); this.load(true); }

  async load(preserveSelection: boolean = false): Promise<void> {
    if (!this.active) { return; }
    const sequence: number = ++this.loadSequence;
    const restoreSelection: boolean = preserveSelection && !this.loading;
    const requested: boolean = this.routeRequested;
    const itemId: number = this.routeItemId;
    if (!restoreSelection) {
      this.valueSequence++;
      this.detailLoad.detach();
      this.detailReady = false;
      this.loading = true;
      this.routeMessage = '';
    }
    try {
      const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
      if (!this.ownsLoad(sequence)) { return; }
      if (weapons.length === 0) { throw new Error('武器资料不可用'); }
      const materials: Map<number, MetaMaterial> = await WikiMetaService.getMaterials();
      if (!this.ownsLoad(sequence)) { return; }
      if (preserveSelection) { WikiWeaponPage.searchCatalog.invalidate(weapons); }
      const catalog: WikiNameSnapshot<WikiWeaponMeta> = WikiWeaponPage.searchCatalog.get(weapons, this.localeVersion,
        (left: WikiWeaponMeta, right: WikiWeaponMeta): number => right.sort - left.sort,
        (item: WikiWeaponMeta): WikiNameToken =>
          new WikiNameToken(item.name, item.id, item.icon, item.canonicalName));
      this.weapons = catalog.copyRows();
      this.materials = materials;
      this.nameIndex = catalog.names;
      this.facetIndex = new WikiWeaponFilter([WikiWeaponFilter.QUALITIES, WikiMetaService.WEAPON_TYPES,
        this.propertyOptions()], (value: string): string => this.facetLabel(value));
      this.nameTokens = this.nameIndex.relabel(this.nameTokens);
      const filtered: WikiWeaponMeta[] = this.filtered();
      const previousId: number = this.selectedId;
      if (restoreSelection) {
        this.current = weapons.find((item: WikiWeaponMeta): boolean => item.id === previousId);
        this.showDetail = this.showDetail && this.current !== undefined;
      } else {
        // A requested unknown/invalid ID must not silently display the first unrelated item.
        this.current = requested
          ? weapons.find((item: WikiWeaponMeta): boolean => item.id === itemId)
          : (this.isWide ? filtered[0] : undefined);
        this.showDetail = requested && this.current !== undefined;
        this.routeMessage = requested && this.current === undefined ? $r('app.string.wiki_missing_item') : '';
      }
      this.selectedId = this.current?.id ?? 0;
      this.visibleCount = filtered.length;
      this.appliedLocaleVersion = this.localeVersion;
      this.listSource.notifyDataReload(filtered);
      this.valueSequence++;
      this.detailLoad.replace();
      if (this.current !== undefined && !restoreSelection) { this.onWeaponSelected(); }
    } catch (_) {
      if (!this.ownsLoad(sequence)) { return; }
      if (restoreSelection) { return; }
      this.weapons = [];
      this.suggestions = [];
      this.facetSuggestions = [];
      this.current = undefined;
      this.selectedId = 0;
      this.showDetail = false;
      this.visibleCount = 0;
      this.routeMessage = $r('app.string.wiki_data_error');
      this.listSource.notifyDataReload([]);
    } finally {
      if (this.ownsLoad(sequence)) {
        this.loading = false;
        this.syncDetail();
        this.catalogPosition.reveal(this.getUIContext());
      }
    }
  }

  /** 点击列表行：显式赋值页面 @State，并重置数值滑条 */
  select(w: WikiWeaponMeta): void {
    if (!this.active) { return; }
    this.routeMessage = '';
    this.showDetail = true;
    this.setCurrent(w);
  }

  private setCurrent(weapon: WikiWeaponMeta | undefined): void {
    if (this.current?.id === weapon?.id) { this.syncDetail(); return; }
    if (this.detailLoad.isVisible() && this.current !== undefined && weapon !== undefined) {
      this.detailScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false });
    }
    this.valueSequence++;
    this.detailLoad.replace();
    this.detailReady = false;
    this.current = weapon;
    this.selectedId = weapon?.id ?? 0;
    if (weapon === undefined) { this.showDetail = false; }
    else { this.onWeaponSelected(); }
    this.syncDetail();
  }

  private setPageVisible(shown: boolean): void {
    if (!this.active || shown === this.pageVisible) { return; }
    this.pageVisible = shown;
    this.syncDetail();
  }

  private syncDetail(): void {
    if (!this.active) { return; }
    const shown: boolean = this.pageVisible && this.foreground && !this.loading &&
      this.current !== undefined && (this.isWide || this.showDetail);
    this.detailLoad.sync(shown, this.getUIContext(), (): void => {
      this.detailReady = true;
      this.calcWeaponBase();
    });
  }

  /** 依据等级和突破阶段重算攻击力和副属性。 */
  async calcWeaponBase(): Promise<void> {
    const weapon: WikiWeaponMeta | undefined = this.current;
    if (!this.active || !this.detailLoad.isVisible() || weapon === undefined) { return; }
    const sequence: number = ++this.valueSequence;
    const maxLv: number = BaseValueService.weaponMaxLevel(weapon.rankLevel);
    if (this.curLevel > maxLv) {
      this.curLevel = maxLv;
    }
    this.baseLoadFailed = false;
    try {
      const values: WeaponBaseValues = await BaseValueService.weaponBaseValues(weapon.growCurves, weapon.promoteId,
        maxLv, this.curLevel, this.curPromoted);
      if (!this.active || sequence !== this.valueSequence || this.current?.id !== weapon.id) { return; }
      this.detailLoad.publish((): void => {
        this.curAttack = values.attack;
        this.curSecondary = values.secondary;
      });
    } catch (_) {
      if (!this.active || sequence !== this.valueSequence || this.current?.id !== weapon.id) { return; }
      this.detailLoad.publish((): void => {
        this.baseLoadFailed = true;
        this.curAttack = 0;
        this.curSecondary = '';
      });
    }
  }

  /** 重置滑条为选中武器状态 */
  onWeaponSelected(): void {
    this.curLevel = this.maxLevel();
    this.curPromoted = false;
    this.curAttack = 0;
    this.curSecondary = '';
    this.refinementIndex = 0;
    this.baseLoadFailed = false;
  }

  /** 当前武器最大等级 */
  maxLevel(): number {
    return BaseValueService.weaponMaxLevel(this.current?.rankLevel ?? 0);
  }

  private secondaryLabel(): string {
    return BaseValueService.fightPropName(this.current?.secondaryProperty ?? 0);
  }

  private secondaryValue(): string {
    const prefix: string = `${this.secondaryLabel()} `;
    return this.curSecondary.startsWith(prefix) ? this.curSecondary.substring(prefix.length) : this.curSecondary;
  }

  private confirmAddPlan(): void {
    if (this.current !== undefined) { this.addToPlan(this.current.id); }
  }

  private async addToPlan(id: number, fromCatalog: boolean = false): Promise<void> {
    if (!this.active || this.loading || this.showPlanSheet || this.draftVm.busy || id <= 0) { return; }
    if (fromCatalog && ((!this.isWide && this.showDetail) ||
      !this.listSource.getItems().some((item: WikiWeaponMeta): boolean => item.id === id))) { return; }
    this.showPlanSheet = true;
    await this.draftVm.offline('weapon', id);
  }

  private facetLabel(value: string): string {
    const label: ResourceStr = WikiLabel.display(value);
    if (typeof label === 'string') { return label; }
    try { return this.getUIContext().getHostContext()?.resourceManager.getStringSync(label.id) ?? value; }
    catch (_) { return value; }
  }

  private filterGroups(): string[][] { return [this.qualities, this.weaponTypes, this.properties]; }

  private withFacets(groups: string[][], additions: WikiWeaponFacet[]): string[][] {
    const result: string[][] = groups.slice();
    for (const item of additions) {
      if (!result[item.group].includes(item.value)) { result[item.group] = result[item.group].concat(item.value); }
    }
    return result;
  }

  private totalFilters(groups: string[][]): number {
    return this.nameTokens.length + groups[0].length + groups[1].length + groups[2].length;
  }

  private filtered(): WikiWeaponMeta[] {
    const selected: string[][] = this.filterGroups();
    const chosen: WikiWeaponFacet[] = this.facetIndex.items.filter((item: WikiWeaponFacet): boolean =>
      selected[item.group].includes(item.value));
    const suggestions: WikiWeaponFacet[] = this.facetIndex.suggest(this.keyword, chosen);
    const draft: WikiWeaponFacet[] = this.facetIndex.parse(this.keyword);
    const preview: string[][] = this.withFacets(selected, draft);
    const count: number = this.totalFilters(preview);
    const groups: string[][] = count <= WikiWeaponFilter.LIMIT ? preview : selected;
    this.draftSlots = draft.length > 0 ? count - this.filterCount() : Number(this.keyword.trim().length > 0);
    this.activeFacets = chosen;
    this.facetSuggestions = suggestions;
    const query: WikiNameQuery = this.nameIndex.query(this.nameTokens, draft.length > 0 ? '' : this.keyword);
    const filtered: WikiWeaponMeta[] = this.weapons.filter((weapon: WikiWeaponMeta): boolean =>
      (groups[0].length === 0 || groups[0].includes(WikiMetaService.qualityName(weapon.rankLevel))) &&
      (groups[1].length === 0 || groups[1].includes(WikiMetaService.weaponTypeName(weapon.weaponType))) &&
      (groups[2].length === 0 || groups[2].includes(BaseValueService.fightPropName(weapon.secondaryProperty))) &&
      query.matches(weapon.id));
    this.suggestions = query.suggestions.slice(0, 8 - suggestions.length);
    return filtered;
  }

  private applyFilter(): void {
    this.filterFocus.clear();
    const filtered: WikiWeaponMeta[] = this.filtered();
    const index: number = filtered.findIndex((weapon: WikiWeaponMeta): boolean => weapon.id === this.selectedId);
    const staysVisible: boolean = index >= 0 && index < this.listSource.totalCount() &&
      this.listSource.getData(index) === filtered[index] && this.catalogItemVisible(index);
    this.visibleCount = filtered.length;
    this.listSource.updateFiltered(filtered);
    if (index < 0) { this.setCurrent(filtered[0]); }
    if (filtered.length > 0 && !staysVisible) { this.catalogPosition.reveal(this.getUIContext()); }
  }

  private catalogItemVisible(index: number): boolean {
    if (!this.active || this.loading || (!this.isWide && this.showDetail)) { return false; }
    try {
      const scroller: Scroller = this.gridMode ? this.catalogPosition.grid : this.catalogPosition.list;
      // List and Grid return a zero-sized rect for an item outside the visible range.
      const rect: RectResult = scroller.getItemRect(index);
      return rect.width > 0 && rect.height > 0;
    } catch (_) { return false; }
  }

  private catalogVisible(grid: boolean, shown: boolean): void {
    if (!this.active || (shown && grid !== this.gridMode)) { return; }
    this.catalogPosition.visibility(grid ? this.catalogPosition.grid : this.catalogPosition.list, shown, this.getUIContext());
  }

  private updateWidth(width: number): void {
    if (!Number.isFinite(width) || width <= 0) { return; }
    const wide: boolean = width >= 840;
    if (wide === this.isWide) { return; }
    this.isWide = wide;
    this.catalogPosition.reveal(this.getUIContext());
    if (wide && !this.loading && this.current === undefined && !this.routeRequested) { this.applyFilter(); }
    this.syncDetail();
  }

  private onFindRequested(): void {
    if (!this.active || this.loading || this.showPlanSheet || this.showFilters) { return; }
    this.filterFocus.clear();
    if (!this.isWide && this.showDetail) { this.onBackPress(); }
    this.findFocus.request((): void => {
      if (!this.active || this.loading || this.showPlanSheet || this.showFilters || (!this.isWide && this.showDetail)) { return; }
      try {
        this.getUIContext().getFocusController().requestFocus('wiki-weapon-search');
      } catch (_) { /* The input can disappear during a window transition. */ }
    });
  }

  private changeQuery(text: string, preview?: PreviewText): void {
    this.filterFocus.clear();
    this.composing = (preview?.value.length ?? 0) > 0;
    if (!this.composing) { this.setKeyword(text); }
  }

  private beforeInputKey(event: KeyEvent): boolean {
    if (this.composing || !this.active || this.loading || this.showPlanSheet || this.showFilters ||
      (!this.isWide && this.showDetail)) { return false; }
    if (!DesktopNavigation.isEscape(event)) {
      // The keyboard order must match the rendered strip: facets, followed by exact names and free text.
      return this.keyword.length === 0 && this.filterFocus.handle(event,
        (): string[] => this.activeFacets.map((item: WikiWeaponFacet): string => item.key)
          .concat(this.nameTokens.map((item: WikiNameToken): string => item.key)),
        (key: string): void => {
          if (this.activeFacets.some((item: WikiWeaponFacet): boolean => item.key === key)) { this.toggleFacet(key, false); }
          else { this.removeName(key); }
        });
    }
    if (this.keyword.length === 0 && !this.filterFocus.selected) { return false; }
    this.onWikiKey(event);
    return true;
  }

  private onWikiKey(event: KeyEvent): void {
    if (this.composing) { return; }
    if (!this.active || this.loading || this.showPlanSheet || this.showFilters) { return; }
    if (!this.embedMode && DesktopNavigation.isFind(event)) {
      event.stopPropagation();
      this.onFindRequested();
      return;
    }
    if (!DesktopNavigation.isEscape(event)) { return; }
    this.findFocus.cancel();
    const wasSelected: boolean = this.filterFocus.clear();
    if (this.keyword.length > 0 && (this.isWide || !this.showDetail)) {
      event.stopPropagation();
      this.setKeyword('');
      return;
    }
    if (wasSelected || this.onBackPress()) { event.stopPropagation(); }
  }

  onBackPress(): boolean {
    if (this.isWide || !this.showDetail) { return false; }
    this.showDetail = false;
    this.syncDetail();
    return true;
  }

  private back(): void {
    if (!this.onBackPress()) { this.getUIContext().getRouter().back(); }
  }

  private filterCount(): number {
    return this.nameTokens.length + this.qualities.length + this.weaponTypes.length + this.properties.length;
  }

  private setKeyword(keyword: string): void {
    if (keyword.length > 0 && this.filterCount() >= WikiWeaponFilter.LIMIT) { return; }
    this.keyword = keyword;
    this.applyFilter();
  }

  private commitKeyword(): void {
    const keyword: string = this.keyword.trim();
    if (!this.active || this.composing || keyword.length === 0) { return; }
    const facets: WikiWeaponFacet[] = this.facetIndex.parse(keyword);
    if (facets.length > 0) { this.addFacets(facets); return; }
    this.addName(new WikiNameToken(keyword));
  }

  private addFacets(items: WikiWeaponFacet[]): void {
    const groups: string[][] = this.withFacets(this.filterGroups(), items);
    if (this.totalFilters(groups) > WikiWeaponFilter.LIMIT) { return; }
    this.qualities = groups[0];
    this.weaponTypes = groups[1];
    this.properties = groups[2];
    this.keyword = '';
    this.applyFilter();
  }

  private toggleFacet(key: string, add: boolean): void {
    if (!this.active || this.loading || this.composing) { return; }
    const source: WikiWeaponFacet[] = add ? this.facetSuggestions : this.activeFacets;
    const item: WikiWeaponFacet | undefined = source.find((facet: WikiWeaponFacet): boolean => facet.key === key);
    if (item === undefined) { return; }
    if (add) { this.addFacets([item]); return; }
    const values: string[] = this.filterGroups()[item.group];
    this.updateFilterGroup(item.group, values.filter((value: string): boolean => value !== item.value));
  }

  private pickName(id: number): void {
    const item: WikiNameToken | undefined = this.suggestions.find((token: WikiNameToken): boolean => token.id === id);
    if (item !== undefined) { this.addName(item); }
  }

  private addName(item: WikiNameToken): void {
    if (!this.active || this.filterCount() >= WikiWeaponFilter.LIMIT) { return; }
    if (!this.nameTokens.some((token: WikiNameToken): boolean => token.key === item.key)) {
      this.nameTokens = this.nameTokens.concat(item);
    }
    this.keyword = '';
    this.applyFilter();
  }

  private removeName(key: string): void {
    this.nameTokens = this.nameTokens.filter((item: WikiNameToken): boolean => item.key !== key);
    this.applyFilter();
  }

  private updateFilterGroup(group: number, values: string[]): void {
    const groups: string[][] = this.filterGroups();
    const adding: boolean = values.length > groups[group].length;
    groups[group] = values;
    const draft: WikiWeaponFacet[] = this.facetIndex.parse(this.keyword);
    const textCount: number = Number(draft.length === 0 && this.keyword.trim().length > 0);
    if (adding && this.totalFilters(this.withFacets(groups, draft)) + textCount > WikiWeaponFilter.LIMIT) { return; }
    // A sheet choice can commit the last pending facet and close the input's five-token budget.
    if (adding && draft.length > 0 && draft.every((item: WikiWeaponFacet): boolean =>
      groups[item.group].includes(item.value))) { this.keyword = ''; }
    if (group === 0) { this.qualities = values; }
    else if (group === 1) { this.weaponTypes = values; }
    else { this.properties = values; }
    this.applyFilter();
  }

  private clearFilters(): void {
    this.keyword = '';
    this.nameTokens = [];
    this.qualities = [];
    this.weaponTypes = [];
    this.properties = [];
    this.applyFilter();
  }

  private setGridMode(grid: boolean): void {
    if (this.gridMode === grid) { return; }
    this.gridMode = grid;
    PreferencesStore.setBool('wiki.weapon.grid', grid);
  }

  private propertyOptions(): string[] {
    const types: number[] = Array.from(new Set(this.weapons.map((weapon: WikiWeaponMeta): number => weapon.secondaryProperty)));
    const labels: string[] = types.sort((left: number, right: number): number => left - right)
      .map((type: number): string => BaseValueService.fightPropName(type))
      .filter((label: string): boolean => label.length > 0);
    return Array.from(new Set<string>(labels));
  }

  @Builder
  planPickerSheet() {
    CultivationDraftEditor({ vm: this.draftVm,
      onClose: (): void => { this.showPlanSheet = false; this.draftVm.cancel(); } })
  }


  static rankColor(r: number): Resource {
    if (r >= 5) {
      return $r('app.color.five_star');
    }
    if (r === 4) {
      return $r('app.color.four_star');
    }
    return $r('app.color.text_secondary');
  }

  matName(id: number): string {
    const m: MetaMaterial | undefined = this.materials.get(id);
    return m !== undefined ? m.n : `${id}`;
  }

  matIcon(id: number): string {
    const m: MetaMaterial | undefined = this.materials.get(id);
    return m !== undefined ? m.i : '';
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
        this.header()
        if (this.routeMessage !== '') {
          Text(this.routeMessage).fontSize(12).fontColor($r('app.color.text_secondary'))
            .width('100%').padding({ bottom: 8 })
        }
        if (this.loading) {
          Column({ space: 10 }) {
            LoadingProgress().width(36).height(36).color($r('app.color.app_primary'))
            Text($r('app.string.ui_common_loading')).fontSize(13).fontColor($r('app.color.text_secondary'))
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          Row({ space: 12 }) {
            this.listPanel()
            this.detailPanel()
          }
          .layoutWeight(1).width('100%').alignItems(VerticalAlign.Top)
        }
      }
      .width('100%').height('100%')
      .padding({ left: 12, right: 12, bottom: 12 })
      .bindSheet($$this.showPlanSheet, this.planPickerSheet(), { preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 680 : undefined,
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        title: { title: $r('app.string.ui_add_to_plan') },
        showClose: true,
        dragBar: true,
        height: '90%',
        onDisappear: (): void => { this.draftVm.cancel(); },
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      })
    }
    .width('100%').height('100%')
    .onVisibleAreaChange([0], (shown: boolean): void => this.setPageVisible(shown))
    .onAreaChange((_old: Area, area: Area) => this.updateWidth(Number(area.width)))
    .onKeyEvent((event: KeyEvent): void => this.onWikiKey(event))
  }

  @Builder
  header() {
    Column() {
      PageToolbar({ embedMode: true,
        leading: (): void => { this.toolbarLeading(); }, trailing: (): void => { this.toolbarTrailing(); } })
      if ((this.isWide || !this.showDetail) && (this.filterCount() > 0 || this.suggestions.length > 0 ||
        this.facetSuggestions.length > 0)) {
        wikiNameBar({ surfaceMode: this.surfaceMode, surfaceLevel: this.surfaceLevel,
          category: 'EquipIcon', tokens: this.nameTokens, suggestions: this.suggestions,
          selectedKey: this.filterFocus.selected, tokenScroller: this.filterFocus.scroller,
          facets: this.activeFacets, facetSuggestions: this.facetSuggestions,
          onFacet: (key: string, add: boolean): void => { this.toggleFacet(key, add); },
          onRemove: (key: string): void => { this.removeName(key); },
          onPick: (id: number): void => { this.pickName(id); } })
      }
    }
    .width('100%').padding({ top: (this.embedMode ? 0 : this.topAvoidVp) + 8, bottom: 10 })
  }

  @Builder
  toolbarLeading() {
    if (!this.embedMode || (!this.isWide && this.showDetail)) {
      AppBackButton({ accessibilityLabel: !this.isWide && this.showDetail ? $r('app.string.wiki_back_to_list') : $r('app.string.ui_plugin_setting_back_button'),
        onBack: () => this.back() })
    }
    if (this.isWide || !this.showDetail) {
      Row({ space: 2 }) {
        this.viewButton(false)
        this.viewButton(true)
      }
      TextInput({ text: this.keyword, placeholder: $r('app.string.ui_wi_ki_weapon_auto_suggest_box_place_holder') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .id('wiki-weapon-search')
        .fontSize(13).height(36).layoutWeight(1).enterKeyType(EnterKeyType.Search)
        .enabled(!this.loading)
        .maxLength(WikiFilterFocus.inputLength(this.filterCount() >= WikiWeaponFilter.LIMIT))
        .onKeyPreIme((event: KeyEvent): boolean => this.beforeInputKey(event))
        .onTextSelectionChange((start: number, end: number): void => this.filterFocus.textSelection(start, end))
        .onBlur((): void => { this.composing = false; this.filterFocus.reset(); })
        .onChange((text: string, preview?: PreviewText): void => this.changeQuery(text, preview))
        .onSubmit(() => this.commitKeyword())
      Text(`${this.filterCount() + this.draftSlots}/${WikiWeaponFilter.LIMIT}`)
        .fontSize(11).fontColor(this.filterCount() + this.draftSlots > WikiWeaponFilter.LIMIT ?
          $r('app.color.danger_text') : $r('app.color.text_secondary'))
      Button(this.filterCount() > 0 ? $r('app.string.ui_filter_count', this.filterCount()) : $r('app.string.ui_filter'),
        { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(40).fontSize(12).onClick(() => { this.showFilters = true; })
        .bindSheet($$this.showFilters, this.filterSheet(), { title: { title: $r('app.string.ui_wi_ki_weapon_auto_suggest_box_place_holder') }, height: '80%', showClose: true,
          preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 560 : undefined,
          systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel), blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
          backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel) })
    } else {
      Text(this.current?.name ?? $r('app.string.ui_nav_wiki_weapon'))
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
    }
  }

  @Builder
  viewButton(grid: boolean) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(grid ? $r('sys.symbol.grid') : $r('sys.symbol.list_bullet')).fontSize(18)
        .fontColor([this.gridMode === grid ? $r('app.color.on_accent') : $r('app.color.text_secondary')])
    }
    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.gridMode === grid))
    .width(40).height(40).padding(0)
    .accessibilityText(grid ? $r('app.string.ui_grid_view') : $r('app.string.ui_list_view'))
    .accessibilitySelected(this.gridMode === grid)
    .onClick(() => this.setGridMode(grid))
  }

  @Builder
  toolbarTrailing() {
    if (this.current !== undefined && (this.isWide || this.showDetail) && !this.loading) {
      Button(this.isWide ? $r('app.string.ui_add_to_plan') : '＋', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(40).width(this.isWide ? 144 : 40).fontSize(this.isWide ? 13 : 20)
        .accessibilityText($r('app.string.ui_add_to_plan'))
        .enabled(!this.draftVm.busy).onClick(() => this.confirmAddPlan())
    }
  }

  @Builder
  filterSheet() {
    Scroll() {
      Column({ space: 14 }) {
        WikiFilterGroup({ title: $r('app.string.ui_backpack_sort_quality'), options: WikiWeaponFilter.QUALITIES, selected: this.qualities,
          onChange: (values: string[]) => this.updateFilterGroup(0, values) })
        WikiFilterGroup({ title: $r('app.string.wiki_weapon_type'), options: WikiMetaService.WEAPON_TYPES, selected: this.weaponTypes,
          onChange: (values: string[]) => this.updateFilterGroup(1, values) })
        WikiFilterGroup({ title: $r('app.string.wiki_secondary'), options: this.propertyOptions(), selected: this.properties,
          onChange: (values: string[]) => this.updateFilterGroup(2, values) })
        Button($r('app.string.ui_clear_filters'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44)
          .enabled(this.filterCount() > 0 || this.keyword.length > 0).onClick(() => this.clearFilters())
      }.width('100%').constraintSize({ maxWidth: 560 }).padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%')
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  listPanel() {
    Column() {
      if (this.weapons.length > 0) {
        WikiResults({ count: this.visibleCount, wide: this.isWide })
      }
      if (this.weapons.length === 0) {
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
          .onClick(() => { this.load(); })
      } else if (this.visibleCount === 0) {
        Text($r('app.string.wiki_no_weapon')).fontSize(13).fontColor($r('app.color.text_secondary')).padding(12)
      } else if (this.gridMode) {
        Grid(this.catalogPosition.grid) {
          LazyForEach(this.listSource, (w: WikiWeaponMeta) => {
            GridItem() {
              WikiCatalogTile({ label: w.name, category: 'EquipIcon', quality: w.rankLevel,
                icon: w.icon, iconSize: 48, selected: this.selectedId === w.id,
                onPlan: (): void => { this.addToPlan(w.id, true); },
                onChoose: (): void => { this.select(w); } }).reuseId('WikiWeaponGridCell')
            }
          }, (w: WikiWeaponMeta) => `grid_${w.id}_${w.rankLevel}_${this.appliedLocaleVersion}`)
        }.columnsTemplate(this.isWide ? '1fr 1fr' : '1fr 1fr 1fr')
          .columnsGap(4).rowsGap(4).cachedCount(4).width('100%').layoutWeight(1)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .onVisibleAreaChange([0], (shown: boolean): void => { this.catalogVisible(true, shown); })
          .onDisAppear((): void => { this.catalogVisible(true, false); })
      } else {
        List({ space: 2, scroller: this.catalogPosition.list }) {
          LazyForEach(this.listSource, (w: WikiWeaponMeta) => {
            ListItem() {
              WikiCatalogRow({ label: w.name, category: 'EquipIcon',
                icon: w.icon, iconSize: 38, selected: this.selectedId === w.id,
                onPlan: (): void => { this.addToPlan(w.id, true); },
                onChoose: (): void => { this.select(w); } }).reuseId('WikiWeaponListRow')
            }
          }, (w: WikiWeaponMeta) => `w_${w.id}_${this.appliedLocaleVersion}`)
        }
        .cachedCount(5).width('100%').layoutWeight(1).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        .onVisibleAreaChange([0], (shown: boolean): void => { this.catalogVisible(false, shown); })
        .onDisAppear((): void => { this.catalogVisible(false, false); })
      }
    }
    .width(this.isWide ? 216 : '100%').height('100%').padding(6)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
    .visibility(this.isWide || !this.showDetail ? Visibility.Visible : Visibility.None)
  }

  @Builder
  detailPanel() {
    if (this.current !== undefined && (this.isWide || this.showDetail)) {
      Scroll(this.detailScroller) {
        Column({ space: 12 }) {
          Column() {
            this.weaponProfile()
            if (this.current!.description.length > 0) {
              Text(this.current!.description).fontSize(13).lineHeight(20).fontColor($r('app.color.text_primary'))
                .width('100%').padding({ left: 14, right: 14, top: 10, bottom: 12 })
            }
          }.width('100%').attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).clip(true)
          this.baseValueCard()
          if (this.current!.cultivationItems.length > 0) { this.materialsCard(); }
          if (this.current!.affixName.length > 0 || this.current!.affixDesc.length > 0) {
            this.refinementCard()
          }
          WikiSourceNote()
        }
        .width('100%').padding({ bottom: 4 })
      }
      .height('100%').layoutWeight(1)
      .scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }
  }

  @Builder
  weaponProfile() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Image($rawfile('wiki/weapon/UI_GachaShowPanel_Bg_Weapon.png'))
        .width('100%').height('100%').objectFit(ImageFit.Fill).opacity(this.isDarkMode ? 0.45 : 1)
      Row({ space: 12 }) {
        Scroll() {
          Column({ space: 10 }) {
            this.ascensionIcon(false)
            if (this.current!.awakenIcon.length > 0) { this.ascensionIcon(true); }
          }.width('100%')
        }.width(this.isWide ? 80 : 60).height('100%').align(Alignment.Top)
          .scrollBar(BarState.Off).fadingEdge(true, UiSurface.scrollEdge(true))
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        if (this.detailReady) {
          WikiWeaponArt({ icon: this.current!.icon }).layoutWeight(1).height('100%')
        } else {
          Blank().layoutWeight(1)
        }
      }
      .width('100%').height('100%').padding(this.isWide ? 16 : 10)
      Text(this.current!.name).fontSize(this.isWide ? 20 : 16).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.image_foreground')).margin({ right: 14, bottom: 12, left: 84 })
        .padding({ left: 10, right: 10, top: 5, bottom: 5 }).borderRadius(UiSurface.CONTROL_RADIUS)
        .backgroundColor($r('app.color.image_scrim'))
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').aspectRatio(2).clip(true)
  }

  @Builder
  ascensionIcon(awakened: boolean) {
    Column({ space: 2 }) {
      MetaIcon({ category: 'EquipIcon', name: awakened ? this.current!.awakenIcon : this.current!.icon,
        iconSize: this.isWide ? 72 : 48, previewOnly: true, remoteFallback: this.detailReady })
      Text(awakened ? $r('app.string.ui_after_ascension') : $r('app.string.ui_before_ascension'))
        .fontSize(11).fontColor($r('app.color.image_foreground')).textAlign(TextAlign.Center)
        .width('100%').padding({ top: 3, bottom: 3 }).borderRadius(5)
        .backgroundColor($r('app.color.image_scrim')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%').padding(2).borderRadius(6).backgroundColor($r('app.color.card_inner_tint'))
    .border({ width: 0.5, color: $r('app.color.card_stroke'), radius: 6 })
  }

  @Builder
  materialsCard() {
    Column({ space: 10 }) {
      Text($r('app.string.ui_wi_ki_avatar_ascension_materials_header')).fontSize(14)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      GridRow({ columns: this.isWide ? 3 : 2, gutter: 6 }) {
        ForEach(this.current!.cultivationItems, (id: number) => {
          GridCol() {
            Row({ space: 8 }) {
              MetaIcon({ category: 'ItemIcon', name: this.matIcon(id), iconSize: 40 }).accessibilityLevel('no')
              wikiMaterialLabel({ label: this.matName(id), quality: this.materials.get(id)?.r ?? 0, context: this.getUIContext() })
            }
            .width('100%').constraintSize({ minHeight: 44 })
            .padding({ left: 4, right: 8, top: 4, bottom: 4 })
            .border({ width: 0.5, color: $r('app.color.card_stroke'), radius: 6 })
          }
        }, (id: number, index: number): string => `m_${id}_${index}_${this.materials.get(id)?.r ?? 0}_${this.appliedLocaleVersion}`)
      }.width('100%')
    }
    .width('100%').padding(14).borderRadius(8)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  refinementCard() {
    Column({ space: 10 }) {
      Text(this.current!.affixName || $r('app.string.wiki_refinement')).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      if (this.current!.affixDesc.length > 0) {
        Row({ space: 6 }) {
          ForEach(this.current!.affixDesc, (_description: string, index: number) => {
            Button(`${index + 1}`, { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.refinementIndex === index))
              .height(44).width(40).padding(0)
              .accessibilityText($r('app.string.wiki_refinement_rank', index + 1)).accessibilitySelected(this.refinementIndex === index)
              .onClick(() => { this.refinementIndex = index; })
          }, (_description: string, index: number) => `r_${this.selectedId}_${index}`)
        }
        .width('100%')
        WikiDetailText({ plainText: this.current!.affixDesc[this.refinementIndex] ?? '',
          markupText: this.current!.affixMarkup[this.refinementIndex] ?? '' })
      }
    }
    .width('100%').padding(14).borderRadius(8)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  baseValueCard() {
    Column() {
      Row({ space: 8 }) {
        Text($r('app.string.ui_base_value_slider_level')).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(`Lv. ${this.curLevel}`).fontSize(13).fontColor($r('app.color.text_primary'))
        if (this.isWide) {
          this.promotedControl()
          Column() { this.levelSlider() }
            .width('34%').constraintSize({ maxWidth: 240 })
        }
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph(this.statsExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(14).fontColor([$r('app.color.text_secondary')])
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(40).width(40).padding(0)
          .accessibilityText(this.statsExpanded ? $r('app.string.wiki_base_collapse') : $r('app.string.wiki_base_expand'))
          .onClick(() => { this.statsExpanded = !this.statsExpanded; })
      }
      .width('100%').padding({ left: 12, right: 8, top: 4, bottom: 4 })
      if (this.statsExpanded) {
        if (!this.isWide) {
          Row({ space: 8 }) {
            this.promotedControl()
            Column() { this.levelSlider() }.layoutWeight(1)
          }
          .width('100%').padding({ left: 8, right: 12, bottom: 4 })
        }
        Divider().color($r('app.color.divider'))
        Row() {
          Text($r('app.string.ui_stat_base_atk')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Text(this.curAttack > 0 ? `${this.curAttack}` : '—')
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        }
        .width('100%').constraintSize({ minHeight: 38 }).padding({ left: 12, right: 12 })
        if (this.baseLoadFailed) {
          Button($r('app.string.common_error'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .onClick(() => { this.calcWeaponBase(); })
        } else if (this.curSecondary.length > 0) {
          Divider().color($r('app.color.divider'))
          Row({ space: 8 }) {
            Text(WikiLabel.display(this.secondaryLabel())).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            Text(this.secondaryValue()).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          }
          .width('100%').constraintSize({ minHeight: 38 }).padding({ left: 12, right: 12 })
        }
      }
    }
    .width('100%').borderRadius(8)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  levelSlider() {
    Slider({ value: this.curLevel, min: 1, max: this.maxLevel(), step: 1, style: SliderStyle.InSet })
      .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
      .width('100%').blockColor($r('app.color.app_primary')).selectedColor($r('app.color.app_primary'))
      .accessibilityText($r('app.string.ui_base_value_slider_level'))
      .onChange((level: number) => {
        const next: number = Math.round(level);
        if (next === this.curLevel) { return; }
        this.curLevel = next;
        this.calcWeaponBase();
      })
  }

  @Builder
  promotedControl() {
    Row({ space: 6 }) {
      Text($r('app.string.ui_after_ascension')).fontSize(12).fontColor($r('app.color.text_secondary'))
      Toggle({ type: ToggleType.Switch, isOn: this.curPromoted })
        .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.ui_after_ascension'))
        .onChange((promoted: boolean) => {
          this.curPromoted = promoted;
          this.calcWeaponBase();
        })
    }
  }
}

@Entry
@Component
struct WikiWeaponPageRoute {
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.backHandlers.consume(10); }

  build() {
    Stack() {
      WikiWeaponPage({ embeddedBack: this.backHandlers })
    }.width('100%').height('100%')
  }
}

