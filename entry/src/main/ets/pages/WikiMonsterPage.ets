import { WikiNameCache, WikiNameIndex, WikiNameQuery, WikiNameSnapshot, WikiNameToken } from '../model/WikiNameSearch';
import { wikiNameBar } from '../components/WikiNameBar';
import { UiSurface, AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier, FieldSurfaceModifier } from '../common/UiSurface';
/**
 * WikiMonsterPage.ets（@Entry）
 * 怪物资料（对齐 Windows WikiMonsterPage）：列表/详情双栏（宽屏）/ 单栏切换（窄屏）。
 * 数据：rawfile/metadata/monster_meta.json（Snap.Metadata 提取）；图标：rawfile/icons/MonsterIcon（离线）。
 */
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { WikiMetaService, WikiMonsterMeta, MetaMaterial } from '../service/WikiMetaService';
import { DesktopNavigation, EmbeddedBack, SearchFocus } from '../common/DesktopNavigation';
import { AppBackButton } from '../components/AppBackButton';
import { PageBackdrop } from '../components/PageBackdrop';
import { PageToolbar } from '../components/PageToolbar';
import { WikiLabel, WikiResults, WikiSourceNote } from '../components/WikiDisplay';
import { WikiDetailText } from '../components/WikiDetailText';
import { WikiCatalogRow, WikiCatalogTile } from '../components/WikiCatalogCells';
import { MetaIcon } from '../components/MetaIcon';
import { BaseValueService, MonsterBaseValues } from '../service/BaseValueService';
import { WikiCatalogPosition } from '../components/WikiCatalogPosition';
import { WikiDetailLoad } from '../components/WikiDetailLoad';
import { WikiFilterFocus } from '../components/WikiFilterFocus';
import { SimpleDataSource } from '../components/SimpleDataSource';

@Component
export struct WikiMonsterPage {
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @Prop embedMode: boolean = false;
  embeddedBack: EmbeddedBack | undefined = undefined;
  private releaseEmbeddedBack: (() => void) | undefined = undefined;
  @Prop @Watch('onFindRequested') findRequest: number = 0;
  private readonly findFocus: SearchFocus = new SearchFocus();
  @State private filterFocus: WikiFilterFocus = new WikiFilterFocus();
  private composing: boolean = false;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @State loading: boolean = true;
  @State monsters: WikiMonsterMeta[] = [];
  @State materials: Map<number, MetaMaterial> = new Map();
  /** 选中项 describeId（monster id 有 90 个 0 值重复，不可作唯一键） */
  @State selectedId: number = 0;
  /** 当前详情对象（页面 @State 显式赋值驱动刷新） */
  @State current: WikiMonsterMeta | undefined = undefined;
  @State keyword: string = '';
  @State nameTokens: WikiNameToken[] = [];
  @State suggestions: WikiNameToken[] = [];
  private static readonly searchCatalog: WikiNameCache<WikiMonsterMeta> = new WikiNameCache<WikiMonsterMeta>();
  private nameIndex: WikiNameIndex = new WikiNameIndex();
  @State gridMode: boolean = false;
  @State isWide: boolean = false;
  @StorageProp('appForeground') @Watch('syncDetail') foreground: boolean = true;
  private readonly detailLoad: WikiDetailLoad = new WikiDetailLoad();
  private pageVisible: boolean = true;
  private detailScroller: Scroller = new Scroller();
  @State visibleCount: number = 0;
  @State appliedLocaleVersion: number = 0;
  @State showDetail: boolean = false;
  private active: boolean = false;
  private loadSequence: number = 0;
  /** 基础属性滑条状态（对齐 Windows 数值曲线，1-110 级） */
  @State curLevel: number = 1;
  @State curHp: number = 0;
  @State curAtk: number = 0;
  @State curDef: number = 0;
  @State baseLoadFailed: boolean = false;
  @State statsExpanded: boolean = true;
  private valueSequence: number = 0;
  /** 列表懒加载数据源 */
  private listSource: SimpleDataSource<WikiMonsterMeta> = new SimpleDataSource([]);
  private readonly catalogPosition: WikiCatalogPosition = new WikiCatalogPosition((grid: boolean): number => {
    const id: number = this.selectedId;
    if (!this.active || this.loading || !id || grid !== this.gridMode || (!this.isWide && this.showDetail)) { return -1; }
    return this.listSource.getItems().findIndex((item: WikiMonsterMeta): boolean => item.describeId === id);
  });

  /** 8 项抗性标签（顺序对齐 subHurts：火/水/草/雷/冰/岩/风/物理） */
  private static readonly RESIST_LABELS: string[] = [
    '火元素抗性', '水元素抗性', '草元素抗性', '雷元素抗性',
    '冰元素抗性', '岩元素抗性', '风元素抗性', '物理抗性',
  ];
  /** WikiMetaService normalizes old compact files to fire/water/grass/electric/ice/rock/wind/physical. */
  private static readonly RESIST_ORDER: number[] = [0, 1, 2, 3, 6, 4, 5, 7];

  aboutToAppear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = this.embeddedBack?.attach(11, (): boolean => this.onBackPress());
    this.active = true;
    this.pageVisible = true;
    this.gridMode = PreferencesStore.getBool('wiki.monster.grid', false);
    this.load();
  }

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
  }

  private onLocaleChanged(): void { this.filterFocus.reset(); this.load(true); }

  async load(preserveSelection: boolean = false): Promise<void> {
    if (!this.active) { return; }
    const sequence: number = ++this.loadSequence;
    const restoreSelection: boolean = preserveSelection && !this.loading;
    if (!restoreSelection) {
      this.loading = true;
      this.valueSequence++;
      this.detailLoad.detach();
    }
    try {
      const monsters: WikiMonsterMeta[] = await WikiMetaService.getMonsters();
      if (!this.active || sequence !== this.loadSequence) { return; }
      if (monsters.length === 0) { throw new Error('怪物资料不可用'); }
      const materials: Map<number, MetaMaterial> = await WikiMetaService.getMonsterDrops();
      if (!this.active || sequence !== this.loadSequence) { return; }
      if (preserveSelection) { WikiMonsterPage.searchCatalog.invalidate(monsters); }
      const catalog: WikiNameSnapshot<WikiMonsterMeta> = WikiMonsterPage.searchCatalog.get(monsters, this.localeVersion,
        (left: WikiMonsterMeta, right: WikiMonsterMeta): number => left.describeId - right.describeId,
        (item: WikiMonsterMeta): WikiNameToken =>
          new WikiNameToken(item.name, item.describeId, item.icon, item.canonicalName, item.title));
      this.monsters = catalog.copyRows();
      this.materials = materials;
      this.nameIndex = catalog.names;
      this.nameTokens = this.nameIndex.relabel(this.nameTokens);
      const filtered: WikiMonsterMeta[] = this.filtered();
      this.visibleCount = filtered.length;
      this.appliedLocaleVersion = this.localeVersion;
      this.listSource.notifyDataReload(filtered);
      this.valueSequence++;
      this.detailLoad.replace();
      if (restoreSelection) {
        const previousId: number = this.selectedId;
        this.current = monsters.find((monster: WikiMonsterMeta): boolean => monster.describeId === previousId);
        this.selectedId = this.current?.describeId ?? 0;
        this.showDetail = this.showDetail && this.current !== undefined;
      } else {
        this.current = this.isWide ? filtered[0] : undefined;
        this.selectedId = this.current?.describeId ?? 0;
        this.showDetail = false;
        if (this.current !== undefined) { this.onMonsterSelected(); }
      }
    } catch (_) {
      if (!this.active || sequence !== this.loadSequence || restoreSelection) { return; }
      this.current = undefined;
      this.selectedId = 0;
      this.showDetail = false;
      this.monsters = [];
      this.suggestions = [];
      this.visibleCount = 0;
      this.listSource.notifyDataReload([]);
    } finally {
      if (this.active && sequence === this.loadSequence) {
        this.loading = false;
        this.syncDetail();
        this.catalogPosition.reveal(this.getUIContext());
      }
    }
  }

  /** 点击列表行：显式赋值页面 @State */
  select(m: WikiMonsterMeta): void {
    if (!this.active) { return; }
    this.showDetail = true;
    this.setCurrent(m);
  }

  private setCurrent(monster: WikiMonsterMeta | undefined): void {
    if (this.current?.describeId === monster?.describeId) { this.syncDetail(); return; }
    if (this.detailLoad.isVisible() && this.current !== undefined && monster !== undefined) {
      this.detailScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false });
    }
    this.valueSequence++;
    this.detailLoad.replace();
    this.current = monster;
    this.selectedId = monster?.describeId ?? 0;
    if (monster === undefined) { this.showDetail = false; }
    else { this.onMonsterSelected(); }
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
    this.detailLoad.sync(shown, this.getUIContext(), (): void => this.calcMonsterBase());
  }

  /** 重置滑条并重算基础属性（切换怪物时） */
  onMonsterSelected(): void {
    this.curLevel = 110;
    this.curHp = Math.round(this.current?.hpBase ?? 0);
    this.curAtk = Math.round(this.current?.attackBase ?? 0);
    this.curDef = Math.round(this.current?.defenseBase ?? 0);
    this.baseLoadFailed = false;
  }

  /** 依据当前怪物+等级重算 生命/攻击/防御（无突破，曲线最高 110 级取数值区间） */
  calcMonsterBase(): void {
    if (!this.active || !this.detailLoad.isVisible()) { return; }
    this.baseLoadFailed = false;
    const sequence: number = ++this.valueSequence;
    const cur: WikiMonsterMeta | undefined = this.current;
    if (cur === undefined || cur.growCurves.length === 0) {
      return;
    }
    if (this.curLevel > 110) {
      this.curLevel = 110;
    }
    BaseValueService.monsterBaseValues(cur.growCurves, cur.hpBase, cur.attackBase, cur.defenseBase,
      this.curLevel).then((v: MonsterBaseValues) => {
      if (this.active && sequence === this.valueSequence && this.current?.describeId === cur.describeId) {
        this.detailLoad.publish((): void => {
          this.curHp = v.hp;
          this.curAtk = v.atk;
          this.curDef = v.def;
        });
      }
    }).catch(() => {
      if (!this.active || sequence !== this.valueSequence || this.current?.describeId !== cur.describeId) { return; }
      this.detailLoad.publish((): void => { this.baseLoadFailed = true; });
    });
  }

  /** 基础属性卡：等级滑条 + 生命/攻击/防御（对齐 Windows 怪物数值曲线 1-110 级） */
  @Builder
  monsterBaseCard() {
    Column() {
      Row({ space: 8 }) {
        Text($r('app.string.ui_base_value_slider_level')).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        if ((this.current?.growCurves.length ?? 0) > 0) {
          Text(`Lv. ${this.curLevel}`).fontSize(13).fontColor($r('app.color.text_primary'))
          if (this.isWide) {
            Column() { this.levelSlider() }
              .width('34%').constraintSize({ maxWidth: 240 })
          }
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
        if (!this.isWide && (this.current?.growCurves.length ?? 0) > 0) {
          Column() { this.levelSlider() }.width('100%').padding({ left: 12, right: 12, bottom: 4 })
        }
        if (this.baseLoadFailed) {
          Button($r('app.string.common_error'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .onClick(() => { this.calcMonsterBase(); })
        } else {
          this.monStat(0)
          this.monStat(1)
          this.monStat(2)
        }
      }
    }
    .width('100%').borderRadius(8)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  levelSlider() {
    Slider({ value: this.curLevel, min: 1, max: 110, step: 1, style: SliderStyle.InSet })
      .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
      .width('100%').blockColor($r('app.color.app_primary')).selectedColor($r('app.color.app_primary'))
      .accessibilityText($r('app.string.ui_base_value_slider_level'))
      .onChange((level: number) => {
        const next: number = Math.round(level);
        if (next === this.curLevel) { return; }
        this.curLevel = next;
        this.calcMonsterBase();
      })
  }

  matName(id: number): string {
    return this.materials.get(id)?.n || `${id}`;
  }

  matIcon(id: number): string {
    const m: MetaMaterial | undefined = this.materials.get(id);
    return m !== undefined ? m.i : '';
  }

  private matCategory(id: number): string {
    return this.matIcon(id).startsWith('UI_RelicIcon_') ? 'RelicIcon' : 'ItemIcon';
  }

  /** The same relic set can drop at several ranks with identical names and icons. */
  private dropRank(id: number): number {
    const rank: number = this.materials.get(id)?.r ?? 0;
    return (Number.isInteger(rank) && rank >= 1 && rank <= 5) || rank === 105 ? rank : 0;
  }

  private dropQuality(id: number): ResourceStr {
    return WikiLabel.display(WikiMetaService.qualityName(this.dropRank(id)));
  }

  /** ArkUI has separate description overloads for strings and resources. Resolve the label in this window. */
  private spokenQuality(id: number): string {
    const label: ResourceStr = this.dropQuality(id);
    if (typeof label === 'string') { return label; }
    try { return this.getUIContext().getHostContext()?.resourceManager.getStringSync(label.id) ?? ''; }
    catch (_) { return ''; }
  }

  private dropQualityColor(id: number): Resource {
    switch (this.dropRank(id)) {
      case 105: return $r('app.color.danger_text');
      case 5: return $r('app.color.five_star_text');
      case 4: return $r('app.color.four_star_text');
      case 3: return $r('app.color.three_star_text');
      case 2: return $r('app.color.success_text');
      default: return $r('app.color.text_secondary');
    }
  }

  filtered(): WikiMonsterMeta[] {
    const query: WikiNameQuery = this.nameIndex.query(this.nameTokens, this.keyword);
    const filtered: WikiMonsterMeta[] = this.monsters.filter((monster: WikiMonsterMeta): boolean =>
      query.matches(monster.describeId));
    this.suggestions = query.suggestions;
    return filtered;
  }

  private setKeyword(keyword: string): void {
    if (keyword.length > 0 && this.nameTokens.length >= 5) { return; }
    this.keyword = keyword;
    this.applyFilter();
  }

  private commitKeyword(): void {
    const keyword: string = this.keyword.trim();
    if (!this.active || this.loading || this.composing || keyword.length === 0 || (!this.isWide && this.showDetail)) { return; }
    this.addName(this.nameIndex.uniqueName(keyword) ?? new WikiNameToken(keyword));
  }

  private pickName(id: number): void {
    const item: WikiNameToken | undefined = this.suggestions.find((token: WikiNameToken): boolean => token.id === id);
    if (item !== undefined) { this.addName(item); }
  }

  private addName(item: WikiNameToken): void {
    if (!this.active || this.loading || this.composing || (!this.isWide && this.showDetail) || this.nameTokens.length >= 5) { return; }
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

  private clearFilters(): void {
    this.keyword = '';
    this.nameTokens = [];
    this.applyFilter();
  }

  private resistanceText(index: number): string {
    return `${((this.current?.subHurts[index] ?? 0) * 100).toFixed(1)}%`;
  }

  /** 筛选后重建懒加载数据源 */
  applyFilter(): void {
    this.filterFocus.clear();
    const filtered: WikiMonsterMeta[] = this.filtered();
    this.visibleCount = filtered.length;
    this.listSource.notifyDataReload(filtered);
    if (!filtered.some((monster: WikiMonsterMeta): boolean => monster.describeId === this.selectedId)) {
      this.setCurrent(filtered[0]);
    }
    this.catalogPosition.reveal(this.getUIContext());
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
    if (wide && !this.loading && this.current === undefined) { this.applyFilter(); }
    this.syncDetail();
  }

  private onFindRequested(): void {
    if (!this.active || this.loading) { return; }
    this.filterFocus.clear();
    if (!this.isWide && this.showDetail) { this.onBackPress(); }
    this.findFocus.request((): void => {
      if (!this.active || this.loading || (!this.isWide && this.showDetail)) { return; }
      try {
        this.getUIContext().getFocusController().requestFocus('wiki-monster-search');
      } catch (_) { /* The input can disappear during a window transition. */ }
    });
  }

  private changeQuery(text: string, preview?: PreviewText): void {
    this.filterFocus.clear();
    this.composing = (preview?.value.length ?? 0) > 0;
    if (!this.composing) { this.setKeyword(text); }
  }

  private beforeInputKey(event: KeyEvent): boolean {
    if (this.composing || !this.active || this.loading || (!this.isWide && this.showDetail)) { return false; }
    if (!DesktopNavigation.isEscape(event)) {
      return this.keyword.length === 0 && this.filterFocus.handle(event,
        (): string[] => this.nameTokens.map((item: WikiNameToken): string => item.key),
        (key: string): void => { this.removeName(key); });
    }
    if (this.keyword.length === 0 && !this.filterFocus.selected) { return false; }
    this.onWikiKey(event);
    return true;
  }

  private onWikiKey(event: KeyEvent): void {
    if (this.composing) { return; }
    if (!this.active || this.loading) { return; }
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

  private setGridMode(grid: boolean): void {
    if (this.gridMode === grid) { return; }
    this.gridMode = grid;
    PreferencesStore.setBool('wiki.monster.grid', grid);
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
    }
    .width('100%').height('100%')
    .onVisibleAreaChange([0], (shown: boolean): void => this.setPageVisible(shown))
    .onAreaChange((_old: Area, area: Area) => this.updateWidth(Number(area.width)))
    .onKeyEvent((event: KeyEvent): void => this.onWikiKey(event))
  }

  @Builder
  header() {
    Column() {
      PageToolbar({ embedMode: true, leading: (): void => { this.toolbarLeading(); } })
      if ((this.isWide || !this.showDetail) && (this.nameTokens.length > 0 || this.suggestions.length > 0)) {
        wikiNameBar({ surfaceMode: this.surfaceMode, surfaceLevel: this.surfaceLevel,
          category: 'MonsterIcon', tokens: this.nameTokens, suggestions: this.suggestions,
          selectedKey: this.filterFocus.selected, tokenScroller: this.filterFocus.scroller,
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
      TextInput({ text: this.keyword, placeholder: $r('app.string.wiki_search_monster') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .id('wiki-monster-search')
        .fontSize(13).height(36).layoutWeight(1).enterKeyType(EnterKeyType.Search)
        .enabled(!this.loading)
        .maxLength(WikiFilterFocus.inputLength(this.nameTokens.length >= 5))
        .onKeyPreIme((event: KeyEvent): boolean => this.beforeInputKey(event))
        .onTextSelectionChange((start: number, end: number): void => this.filterFocus.textSelection(start, end))
        .onBlur((): void => { this.composing = false; this.filterFocus.reset(); })
        .onChange((text: string, preview?: PreviewText): void => this.changeQuery(text, preview))
        .onSubmit(() => this.commitKeyword())
      Text(`${this.nameTokens.length + (this.keyword.trim().length > 0 ? 1 : 0)}/5`)
        .fontSize(11).fontColor($r('app.color.text_secondary'))
      if (this.keyword.length > 0 || this.nameTokens.length > 0) {
        Button('×', { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).width(40).padding(0).accessibilityText($r('app.string.ui_clear_filters'))
          .onClick(() => this.clearFilters())
      }
    } else {
      Text(this.current?.name || this.current?.title || $r('app.string.ui_nav_wiki_monster'))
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
  listPanel() {
    Column() {
      if (this.monsters.length > 0) {
        WikiResults({ count: this.visibleCount, wide: this.isWide })
      }
      if (this.monsters.length === 0) {
        Text($r('app.string.wiki_data_error')).fontSize(13).fontColor($r('app.color.text_secondary')).padding(12)
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
          .onClick(() => { this.load(); })
      } else if (this.visibleCount === 0) {
        Text($r('app.string.wiki_no_monster')).fontSize(13).fontColor($r('app.color.text_secondary')).padding(12)
      } else if (this.gridMode) {
        Grid(this.catalogPosition.grid) {
          LazyForEach(this.listSource, (m: WikiMonsterMeta) => {
            GridItem() {
              WikiCatalogTile({ label: m.name || m.title || `#${m.describeId}`, category: 'MonsterIcon',
                icon: m.icon, iconSize: 48, selected: this.selectedId === m.describeId,
                onChoose: (): void => { this.select(m); } }).reuseId('WikiMonsterGridCell')
            }
          }, (m: WikiMonsterMeta) => `grid_${m.describeId}_${this.appliedLocaleVersion}`)
        }.columnsTemplate(this.isWide ? '1fr 1fr' : '1fr 1fr 1fr')
          .columnsGap(4).rowsGap(4).cachedCount(4).width('100%').layoutWeight(1)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .onVisibleAreaChange([0], (shown: boolean): void => { this.catalogVisible(true, shown); })
          .onDisAppear((): void => { this.catalogVisible(true, false); })
      } else {
        List({ space: 2, scroller: this.catalogPosition.list }) {
          LazyForEach(this.listSource, (m: WikiMonsterMeta) => {
            ListItem() {
              WikiCatalogRow({ label: m.name || m.title || `#${m.describeId}`, category: 'MonsterIcon',
                icon: m.icon, iconSize: 40, selected: this.selectedId === m.describeId,
                onChoose: (): void => { this.select(m); } }).reuseId('WikiMonsterListRow')
            }
          }, (m: WikiMonsterMeta) => `m_${m.describeId}_${this.appliedLocaleVersion}`)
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
          this.monsterProfile()
          if (this.current!.growCurves.length > 0 || this.current!.hpBase > 0 ||
            this.current!.attackBase > 0 || this.current!.defenseBase > 0) {
            this.monsterBaseCard()
          }
          if (this.current!.subHurts.length >= 8) {
            this.resistanceCard()
          }
          if (this.current!.drops.length > 0) {
            this.dropsCard()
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
  monsterProfile() {
    Column({ space: 10 }) {
      Text(this.current!.title || this.current!.name || `#${this.current!.describeId}`)
        .fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
      if (this.current!.description.length > 0) {
        WikiDetailText({ plainText: this.current!.description, markupText: this.current!.descriptionMarkup })
      }
      if (this.current!.affixes.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.current!.affixes, (affix: string) => {
            Text(affix).fontSize(11).fontColor($r('app.color.text_primary'))
              .padding({ left: 8, right: 8, top: 4, bottom: 4 }).margin({ right: 6, bottom: 4 })
              .borderRadius(6).backgroundColor($r('app.color.card_inner_tint'))
          }, (affix: string, index: number) => `affix_${index}_${affix}`)
        }
        .width('100%')
      }
    }
    .width('100%').padding(14).alignItems(HorizontalAlign.Start)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  resistanceCard() {
    GridRow({ columns: 2, gutter: { x: 4, y: 4 } }) {
        ForEach(WikiMonsterPage.RESIST_ORDER, (index: number) => {
          GridCol() {
            Row({ space: 6 }) {
              Text(WikiLabel.display(WikiMonsterPage.RESIST_LABELS[index])).fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Text(this.resistanceText(index))
                .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            }
            .width('100%').constraintSize({ minHeight: 40 })
            .padding({ left: 12, right: 12 })
            .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
            .border({ width: 0.5, color: $r('app.color.card_stroke'), radius: 6 })
          }
        }, (index: number) => `res_${this.selectedId}_${index}_${this.current!.subHurts[index]}_${this.appliedLocaleVersion}`)
    }
    .width('100%')
  }

  @Builder
  dropsCard() {
    Column({ space: 8 }) {
      Text($r('app.string.wiki_drops')).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      GridRow({ columns: { xs: 1, sm: 2, md: 3 }, gutter: 6,
        breakpoints: { value: ['320vp', '560vp'], reference: BreakpointsReference.ComponentSize } }) {
        ForEach(this.current!.drops, (id: number) => {
          GridCol() {
            Row({ space: 8 }) {
              MetaIcon({ category: this.matCategory(id), name: this.matIcon(id), iconSize: 40 })
                .accessibilityLevel('no')
              Column({ space: 3 }) {
                Text(this.matName(id)).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
                if (this.dropRank(id) > 0) {
                  Text(this.dropQuality(id)).fontSize(12).fontWeight(FontWeight.Medium)
                    .fontColor(this.dropQualityColor(id)).width('100%')
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }
            .width('100%').constraintSize({ minHeight: 44 })
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .border({ width: 0.5, color: $r('app.color.card_stroke'), radius: 6 })
            .accessibilityGroup(true).accessibilityText(this.matName(id)).accessibilityDescription(this.spokenQuality(id))
          }
        }, (id: number, index: number) => `drop_${id}_${index}_${this.dropRank(id)}_${this.appliedLocaleVersion}`)
      }
      .width('100%')
    }
    .width('100%').padding(14).borderRadius(8)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  monStat(slot: number) {
    Divider().color($r('app.color.divider'))
    Row() {
      Text(slot === 0 ? $r('app.string.ui_stat_base_hp') :
        slot === 1 ? $r('app.string.ui_stat_base_atk') : $r('app.string.ui_stat_base_def')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Text(`${this.monStatValueOf(slot)}`).fontSize(13)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
    }
    .width('100%').constraintSize({ minHeight: 38 }).padding({ left: 12, right: 12 })
  }

  /** Read calculated state in the builder so level changes update the visible rows. */
  private monStatValueOf(slot: number): number {
    if (slot === 0) { return this.curHp; }
    if (slot === 1) { return this.curAtk; }
    return this.curDef;
  }
}

@Entry
@Component
struct WikiMonsterPageRoute {
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.backHandlers.consume(11); }

  build() {
    Stack() {
      WikiMonsterPage({ embeddedBack: this.backHandlers })
    }.width('100%').height('100%')
  }
}
