import { WishHistoryWikiParams } from '../model/WishHistory';
import { CultivationDraftViewModel } from '../viewmodel/CultivationDraftViewModel';
import { CultivationDraftEditor } from '../components/CultivationDraftEditor';
/**
 * WikiAvatarPage.ets（@Entry）
 * 角色资料（对齐 Windows WikiAvatarPage）：列表/详情双栏（宽屏）/ 单栏切换（窄屏）。
 * 数据：本地元数据 rawfile/metadata/avatar_meta.json（Snap.Metadata 公开仓库提取）；
 * 图标：rawfile/icons（离线）。区块：简介(元素/武器/生日/命座/CV)、养成材料、基础属性曲线(滑条+突破)、天赋技能、命座、料理、语音、故事。
 */
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { common } from '@kit.AbilityKit';
import { WikiMetaService, WikiAvatarMeta, AvatarCostumeMeta, MetaText, MetaMaterial, NameCardMeta } from '../service/WikiMetaService';
import { StandardIconService } from '../data/remote/StandardIconService';
import { Motion } from '../common/Motion';
import { CharacterViewModel, AddPlanResult } from '../viewmodel/CharacterViewModel';
import { CharacterDetail } from '../model/CharacterData';
import { CultivationRepo, CultivateProject } from '../data/repo/CultivationRepo';
import { fileUri } from '@kit.CoreFileKit';
import { BundledIconCache } from '../data/local/BundledIconCache';
import { CachedImageProbe } from '../data/local/CachedImageProbe';
import { DesktopNavigation, EmbeddedBack, SearchFocus } from '../common/DesktopNavigation';
import { AppBackButton } from '../components/AppBackButton';
import { PageBackdrop } from '../components/PageBackdrop';
import { PageToolbar } from '../components/PageToolbar';
import { WikiTermDescription } from '../components/WikiTermDescription';
import { WikiTermSource } from '../model/WikiTerm';
import { WikiTermService } from '../service/WikiTermService';
import { AvatarSkillParameterService } from '../service/AvatarSkillParameterService';
import { AvatarWikiSkill, AvatarSkillParameterRow } from '../model/AvatarWikiSkill';
import { WikiLabel, WikiResults, WikiSourceNote } from '../components/WikiDisplay';
import { wikiMaterialLabel } from '../components/WikiItemQuality';
import { WikiCatalogRow, WikiCatalogTile, WikiTextRow } from '../components/WikiCatalogCells';
import { WikiAvatarConstellations } from '../components/WikiAvatarConstellations';
import { MetaIcon } from '../components/MetaIcon';
import { WikiCatalogPosition } from '../components/WikiCatalogPosition';
import { WikiDetailLoad } from '../components/WikiDetailLoad';
import { WikiFilterFocus } from '../components/WikiFilterFocus';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { WikiAvatarFilter, WikiAvatarFilterEdit, WikiAvatarFilterIndex, WikiAvatarToken } from '../service/WikiAvatarFilter';
import { WikiAvatarGuide } from '../service/WikiAvatarGuide';
import { MediaCacheState } from '../data/local/MediaCacheState';
import { GameDataService } from '../service/GameDataService';
import { DownloadLibraryService } from '../service/DownloadLibraryService';
import { NameCardImage } from '../components/NameCardImage';
import { AppNameCardService } from '../service/AppNameCardService';
import { AppLocaleService } from '../service/AppLocaleService';
import { BaseValueService, AvatarGrowInfo, AvatarBaseValues } from '../service/BaseValueService';
import { AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier, UiSurface, FieldSurfaceModifier, InsetSurfaceModifier } from '../common/UiSurface';

/** 立绘 CDN 类目（对齐 Windows GachaAvatarImgConverter：2048×1024 横版完整立绘） */
const SPLASH_IMG_CATEGORY: string = 'GachaAvatarImg';
/** 角色抠图类目（320×1024 竖版，随包索引对应下载目录中的已验证原图） */
const SPLASH_ICON_CATEGORY: string = 'GachaAvatarIcon';
/** 皮肤立绘类目（对齐 Windows CostumeConverter：官方静态 CDN Costumes 全身立绘） */
const COSTUME_ART_CATEGORY: string = 'Costume';

class SplashArtFrame {
  readonly token: number;
  readonly source: string;
  readonly portraitSuffix: string;

  readonly generation: number = MediaCacheState.generation();
  readonly category: string;
  readonly name: string;
  readonly updated: boolean;

  constructor(token: number, source: string, category: string, name: string, portraitSuffix: string, updated: boolean) {
    this.category = category;
    this.name = name;
    this.updated = updated;
    this.token = token;
    this.source = source;
    this.portraitSuffix = portraitSuffix;
  }
}

/**
 * 单张角色立绘（按需拉取 + 沙盒缓存）：
 * 首选 GachaAvatarImg（UI_Gacha_AvatarImg_{icon 去掉 UI_AvatarIcon_ 前缀}，对齐 Windows
 * GachaAvatarImgConverter，2048×1024 横版完整立绘，容器按 2:1 呈现）；
 * 旅行者等 CDN 缺失时回退 GachaAvatarIcon 竖版抠图，均缺失显示占位。
 * costumeFrontIcon 非空（皮肤 FrontIcon，UI_AvatarIcon_XxxCostumeYyy）时改取
 * Costume/UI_Costume_X 皮肤立绘（同一套缓存→rawfile→CDN 三级解析）。
 */
@Reusable
@Component
export struct SplashArtView {
  @Prop @Watch('onIconChanged') icon: string = '';
  /** 皮肤立绘覆盖（非默认服装的 FrontIcon；空串=默认立绘） */
  @Prop @Watch('onIconChanged') costumeFrontIcon: string = '';
  @StorageProp('appForeground') @Watch('syncArt') foreground: boolean = true;
  @State private frames: SplashArtFrame[] = [];
  @State private resolvingArt: boolean = false;
  private inView: boolean = false;
  private resolveToken: number = 0;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.resolve();
  }

  aboutToDisappear(): void { this.detach(); }
  aboutToRecycle(): void { this.detach(); }

  private detach(): void { this.active = false; this.inView = false; this.resolveToken++; }

  private setInView(shown: boolean): void {
    if (!this.active || this.inView === shown) { return; }
    this.inView = shown;
    this.syncArt();
  }

  private syncArt(): void {
    if (!this.active || !this.inView || !this.foreground) {
      this.resolvingArt = false;
      this.resolveToken++;
      return;
    }
    if (this.frames.length === 0) { this.resolve(); }
  }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.detach();
    this.icon = params['icon'] as string;
    this.costumeFrontIcon = (params['costumeFrontIcon'] as string) ?? '';
    this.active = true;
    this.resolve();
  }

  private current(token: number): boolean {
    return this.active && this.inView && this.foreground && token === this.resolveToken;
  }

  onIconChanged(): void {
    this.resolve();
  }

  private async resolve(): Promise<void> {
    const token: number = ++this.resolveToken;
    if (!this.active) { return; }
    // A replaced avatar must not display the previous identity while its image is loading.
    this.frames = [];
    this.resolvingArt = false;
    if (!this.inView || !this.foreground) { return; }
    if (/^UI_AvatarIcon_[A-Za-z0-9_-]+$/.test(this.costumeFrontIcon)) {
      const artName: string = WikiMetaService.costumeArtName(this.costumeFrontIcon);
      await this.loadArt(COSTUME_ART_CATEGORY, artName, token);
      return;
    }
    if (!/^UI_AvatarIcon_[A-Za-z0-9_-]+$/.test(this.icon)) { return; }
    const suffix: string = this.icon.substring('UI_AvatarIcon_'.length);
    await this.loadArt(SPLASH_IMG_CATEGORY, `UI_Gacha_AvatarImg_${suffix}`, token, suffix);
  }

  private updatedImage(category: string, name: string): string {
    try { return GameDataService.getInstance().readIcon(category, name); }
    catch (_) { return ''; }
  }

  private async loadArt(category: string, name: string, token: number, portrait: string = '',
    preferUpdate: boolean = true): Promise<void> {
    const generation: number = MediaCacheState.generation();
    const current = (): boolean => this.current(token) && MediaCacheState.isCurrent(generation);
    if (!current() || !/^[A-Za-z0-9_-]+$/.test(name)) { return; }
    this.resolvingArt = true;
    try {
      const updated: string = preferUpdate ? this.updatedImage(category, name) : '';
      if (updated) {
        this.frames = [new SplashArtFrame(token, updated, category, name, portrait, true)];
        return;
      }
      const path: string = await BundledIconCache.resolve(category, name, current);
      if (!current()) { return; }
      if (path) {
        this.frames = [new SplashArtFrame(token, fileUri.getUriFromPath(path), category, name, portrait, false)];
        return;
      }
      // If only the portrait is installed, show it immediately instead of waiting on a network miss.
      if (portrait) {
        const key: string = `UI_Gacha_AvatarIcon_${portrait}`;
        const local: string = this.updatedImage(SPLASH_ICON_CATEGORY, key);
        if (local) {
          this.frames = [new SplashArtFrame(token, local, SPLASH_ICON_CATEGORY, key, '', true)];
          return;
        }
      }
      const uri: string = await this.original(category, name, current);
      if (!current()) { return; }
      if (uri) { this.frames = [new SplashArtFrame(token, uri, category, name, portrait, false)]; }
      else if (portrait) { await this.loadPortrait(portrait); }
    } catch (_) {
      if (current() && portrait) { await this.loadPortrait(portrait); }
    } finally {
      if (this.resolveToken === token) { this.resolvingArt = false; }
    }
  }

  private async original(category: string, name: string, current: () => boolean): Promise<string> {
    if (category === SPLASH_ICON_CATEGORY) {
      const library: DownloadLibraryService = DownloadLibraryService.getInstance();
      const listed: boolean | undefined = await library.isListed(category, name);
      if (!current()) { return ''; }
      if (listed !== false) { return library.image(category, name, current); }
    }
    const path: string = await StandardIconService.ensure(category, name);
    return current() && path ? fileUri.getUriFromPath(path) : '';
  }

  private loadPortrait(suffix: string): Promise<void> {
    return this.loadArt(SPLASH_ICON_CATEGORY, `UI_Gacha_AvatarIcon_${suffix}`, ++this.resolveToken);
  }

  private onImageError(frame: SplashArtFrame): void {
    if (!this.active || this.frames[0]?.token !== frame.token) { return; }
    this.frames = [];
    if (!frame.updated) { CachedImageProbe.report(frame.source); }
    if (!this.inView || !this.foreground || !MediaCacheState.isCurrent(frame.generation)) { return; }
    if (frame.updated) {
      this.loadArt(frame.category, frame.name, ++this.resolveToken, frame.portraitSuffix, false);
    } else if (frame.portraitSuffix) {
      this.loadPortrait(frame.portraitSuffix);
    }
  }

  build() {
    Stack() {
      if (this.frames.length > 0) {
        ForEach(this.frames, (frame: SplashArtFrame) => {
          Image(frame.source)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
            .copyOption(CopyOptions.LocalDevice)
            .onError(() => { this.onImageError(frame); })
        }, (frame: SplashArtFrame): string => `${frame.token}`)
      } else {
        Column() {
          if (this.resolvingArt) {
            LoadingProgress().width(26).height(26).color($r('app.color.app_primary'))
              .accessibilityText($r('app.string.common_loading'))
          } else {
            Text($r('app.string.wiki_no_splash')).fontSize(13).fontColor($r('app.color.text_secondary'))
          }
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.card_inner_tint'))
    .onVisibleAreaChange([0], (shown: boolean): void => this.setInView(shown))
  }
}

@Component
export struct WikiAvatarPage {
  @StorageProp('helpLocaleVersion') @Watch('onLocaleChanged') localeVersion: number = 0;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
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
  @State avatars: WikiAvatarMeta[] = [];
  @State materials: Map<number, MetaMaterial> = new Map();
  @State selectedId: number = 0;
  /** 当前详情对象（页面 @State 显式赋值驱动刷新；@Builder 内方法派生在当前构建不触发重绘） */
  @State current: WikiAvatarMeta | undefined = undefined;
  @State keyword: string = '';
  @State gridMode: boolean = false;
  @State showFilters: boolean = false;
  @State filterTokens: WikiAvatarToken[] = [];
  @State suggestionCount: number = 0;
  @StorageProp('keyboardTopVp') keyboardTopVp: number = 0;
  @State private suggestionTop: number = -1;
  @State private contentBottom: number = 0;
  @State contentLocale: string = '';
  private filterCatalog: WikiAvatarToken[] = [];
  private filterIndex: WikiAvatarFilterIndex = new WikiAvatarFilterIndex();
  private suggestionSource: SimpleDataSource<WikiAvatarToken> = new SimpleDataSource<WikiAvatarToken>([]);
  @State visibleCount: number = 0;
  @State appliedLocaleVersion: number = 0;
  @State showDetail: boolean = false;
  @State isWide: boolean = false;
  @StorageProp('appForeground') @Watch('syncDetail') foreground: boolean = true;
  private readonly detailLoad: WikiDetailLoad = new WikiDetailLoad();
  private pageVisible: boolean = true;
  @State private detailReady: boolean = false;
  private detailScroller: Scroller = new Scroller();
  private detailViewport: number = 0;
  // The outer card moves when skill/constellation content reflows. Its pager also moves under the outfit strip.
  private splashCardTop: number = 0;
  private splashInset: number = 0;
  private pinnedSplashY: number = 0;
  private pinnedSplashRevision: number = -1;
  private topBinding: number = 0;
  @State private showDetailTop: boolean = false;
  @State baseExpanded: boolean = true;
  @State private voicesOpen: boolean = false;
  @State private storiesOpen: boolean = false;
  @State private textPanelHeight: number = 320;
  @State private deferredTexts: boolean = false;
  @State private textReadFailed: boolean = false;
  private readingTexts: boolean = false;
  private textTicket: number = 0;
  private textAvatar: WikiAvatarMeta | undefined = undefined;
  private readonly voiceSource: SimpleDataSource<MetaText> = new SimpleDataSource<MetaText>([]);
  private readonly storySource: SimpleDataSource<MetaText> = new SimpleDataSource<MetaText>([]);
  @State skillItems: AvatarWikiSkill[] = [];
  @State private termSource: WikiTermSource = new WikiTermSource();
  @State skillStripWidth: number = 0;
  @State selectedSkillId: number = 0;
  @State selectedSkillLevel: number = 0;
  @State skillsLoading: boolean = false;
  @State skillLoadFailed: boolean = false;
  @State parametersExpanded: boolean = true;
  private skillSequence: number = 0;
  /** 角色列表懒加载数据源（140+ 项全量渲染开销大，LazyForEach 只画可视区） */
  private listSource: SimpleDataSource<WikiAvatarMeta> = new SimpleDataSource([]);
  private readonly catalogPosition: WikiCatalogPosition = new WikiCatalogPosition((grid: boolean): number => {
    const id: number = this.selectedId;
    if (!this.active || this.loading || !id || grid !== this.gridMode || (!this.isWide && this.showDetail)) { return -1; }
    return this.listSource.getItems().findIndex((item: WikiAvatarMeta): boolean => item.id === id);
  });
  /** 立绘 Swiper 独立数据源（与列表同数据；LazyForEach+cachedCount(1) 按需创建立绘页，避免全量下载） */
  private splashSource: SimpleDataSource<WikiAvatarMeta> = new SimpleDataSource([]);
  /** 基础属性滑条状态（对齐 Windows BaseValueSlider） */
  @State curLevel: number = 1;
  @State curPromoted: boolean = false;
  @State curHp: number = 0;
  @State curAtk: number = 0;
  @State curDef: number = 0;
  @State curBonusText: string = '';
  @State private bonusProperty: number = 0;
  /** 名片名称/描述（NameCard.json 懒加载，跟随 current 异步刷新） */
  @State ncName: string = '';
  @State ncDesc: string = '';
  @State ncPicture: string = '';
  @State private foodVisible: boolean = false;
  @State private traceVisible: boolean = false;
  private nameCardRequest: number = 0;
  /** 当前角色在列表中的位置（立绘 Swiper 翻页联动） */
  @State curIdx: number = 0;
  @State private splashRevision: number = 0;
  @State private splashCount: number = 0;
  private prefetchTicket: number = 0;
  /** 当前角色的服装选择（0=默认款；对齐 Windows CostumesView 翻页，切换角色时复位） */
  @State costumeIdx: number = 0;
  /** 基础属性计算请求序号（拖动滑条连发时丢弃过期异步结果） */
  private calcSeq: number = 0;
  /** 该角色无基础属性元数据（旅行者等，官方数据不含其成长曲线） */
  @State baseDataMissing: boolean = false;
  @State baseLoadFailed: boolean = false;
  /** 养成计划加入动作（复用 CharacterViewModel.addAvatarToPlan，对齐 Windows WikiAvatarPage CultivateCommand） */
  @State draftVm: CultivationDraftViewModel = new CultivationDraftViewModel();
  /** 养成计划选择半窗（多项目时让用户选，逻辑与 CharacterPage 同款） */
  @State showPlanSheet: boolean = false;
  /** 待选养成计划列表（bindSheet 数据源） */
  @State pendingProjects: CultivateProject[] = [];
  /** 待加入计划的图鉴角色快照（选项目期间固定） */
  @State pendingDetail: CharacterDetail | undefined = undefined;
  /** 加入计划进行中（防重复点击） */
  @State addingPlan: boolean = false;

  toast(msg: ResourceStr): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel), message: msg, duration: 1500
      });
    } catch (_) { /* The host may already have closed. */ }
  }

  aboutToDisappear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = undefined;
    this.findFocus.cancel();
    this.filterFocus.reset();
    this.composing = false;
    this.active = false;
    this.detailLoad.detach();
    this.detailViewport = 0;
    this.pinnedSplashRevision = -1;
    this.splashCardTop = 0;
    this.splashInset = 0;
    this.setDetailTop(false);
    this.syncTextPanels(false);
    this.catalogPosition.detach();
    this.loadSequence++;
    this.calcSeq++;
    this.skillSequence++;
    this.showPlanSheet = false;
    this.draftVm.cancel();
  }

  aboutToAppear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = this.embeddedBack?.attach(9, (): boolean => this.onBackPress());
    this.active = true;
    this.pageVisible = true;
    this.readRouteItem();
    this.gridMode = PreferencesStore.getBool('wiki.avatar.grid', false);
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
          && params.itemId >= 10000000 && params.itemId <= 99999999) { this.routeItemId = params.itemId; }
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
      this.detailLoad.detach();
      this.calcSeq++;
      this.skillSequence++;
      this.nameCardRequest++;
      this.detailReady = false;
      this.setDetailTop(false);
      this.loading = true;
      this.routeMessage = '';
    }
    try {
      const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
      if (!this.ownsLoad(sequence)) { return; }
      if (avatars.length === 0) { throw new Error('角色资料不可用'); }
      const materials: Map<number, MetaMaterial> = await WikiMetaService.getMaterials();
      if (!this.ownsLoad(sequence)) { return; }
      // Windows Wiki uses the real Avatar array; WithPlayers belongs to identity/icon lookup contexts.
      this.avatars = avatars.filter((avatar: WikiAvatarMeta): boolean => avatar.id !== 10000005 && avatar.id !== 10000007)
        .sort((left: WikiAvatarMeta, right: WikiAvatarMeta): number =>
          right.begin.localeCompare(left.begin) || right.sort - left.sort);
      this.contentLocale = AppLocaleService.current();
      this.filterCatalog = WikiAvatarFilter.catalog(this.avatars, this.contentLocale);
      this.filterIndex = new WikiAvatarFilterIndex(this.filterCatalog);
      this.filterTokens = WikiAvatarFilter.relabel(this.filterCatalog, this.filterTokens);
      this.refreshSuggestions();
      this.materials = materials;
      const filtered: WikiAvatarMeta[] = this.filtered();
      const previousId: number = this.selectedId;
      const costumeId: number | undefined = this.current?.costumes?.[this.costumeIdx]?.id;
      if (restoreSelection) {
        this.current = this.avatars.find((item: WikiAvatarMeta): boolean => item.id === previousId);
        this.showDetail = this.showDetail && this.current !== undefined;
        this.costumeIdx = Math.max(0, this.current?.costumes?.findIndex((item: AvatarCostumeMeta): boolean =>
          item.id === costumeId) ?? 0);
      } else {
        // A requested unknown/invalid ID must not silently display the first unrelated item.
        this.current = requested
          ? this.avatars.find((item: WikiAvatarMeta): boolean => item.id === itemId)
          : (this.isWide ? filtered[0] : undefined);
        this.showDetail = requested && this.current !== undefined;
        this.routeMessage = requested && this.current === undefined ? $r('app.string.wiki_missing_item') : '';
      }
      this.selectedId = this.current?.id ?? 0;
      this.visibleCount = filtered.length;
      this.appliedLocaleVersion = this.localeVersion;
      this.replaceDetail(restoreSelection && this.selectedId === previousId);
      this.syncTextPanels(restoreSelection && this.selectedId === previousId);
      this.listSource.notifyDataReload(filtered);
      const selected: WikiAvatarMeta | undefined = this.current;
      // A search term can be language-specific; keep its selected artwork visible after a locale switch.
      this.setSplashItems(selected !== undefined && !filtered.some((item: WikiAvatarMeta): boolean =>
        item.id === selected.id) ? [selected] : filtered);
      if (selected !== undefined && !restoreSelection) { this.onAvatarSelected(); }
    } catch (_) {
      if (!this.ownsLoad(sequence)) { return; }
      if (restoreSelection) { return; }
      this.avatars = [];
      this.current = undefined;
      this.syncTextPanels(false);
      this.selectedId = 0;
      this.showDetail = false;
      this.visibleCount = 0;
      this.routeMessage = $r('app.string.wiki_data_error');
      this.listSource.notifyDataReload([]);
      this.setSplashItems([]);
    } finally {
      if (this.ownsLoad(sequence)) {
        this.loading = false;
        this.syncDetail();
        if (restoreSelection) { this.syncDetailTop(); }
        this.catalogPosition.reveal(this.getUIContext());
      }
    }
  }

  /** 点击列表行：显式赋值页面 @State（弃方法派生，确保详情刷新） */
  select(a: WikiAvatarMeta): void {
    if (!this.active) { return; }
    this.openDetail(a);
    this.syncCurIdx();
  }

  private openDetail(avatar: WikiAvatarMeta, fromSwipe: boolean = false): void {
    this.showFilters = false;
    this.routeMessage = '';
    this.showDetail = true;
    this.setCurrent(avatar, fromSwipe);
  }

  private setCurrent(avatar: WikiAvatarMeta | undefined, fromSwipe: boolean = false): void {
    if (!fromSwipe) { this.pinnedSplashRevision = -1; }
    if (this.current?.id === avatar?.id) { this.syncDetail(); this.syncDetailTop(); return; }
    if (!fromSwipe) { this.setDetailTop(false); }
    if (!fromSwipe && this.detailLoad.isVisible() && this.current !== undefined && avatar !== undefined) {
      this.detailScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false });
    }
    this.current = avatar;
    this.replaceDetail(false);
    this.syncTextPanels(false);
    this.selectedId = avatar?.id ?? 0;
    if (avatar === undefined) { this.showDetail = false; }
    else { this.onAvatarSelected(); }
    this.syncDetail();
  }

  private replaceDetail(preserveSelection: boolean): void {
    this.detailLoad.replace();
    this.calcSeq++;
    this.skillSequence++;
    this.nameCardRequest++;
    this.detailReady = false;
    this.ncName = '';
    this.ncDesc = '';
    this.ncPicture = '';
    this.skillItems = [];
    this.termSource = new WikiTermSource();
    this.skillLoadFailed = false;
    this.skillsLoading = this.current !== undefined;
    if (!preserveSelection) {
      this.selectedSkillId = 0;
      this.selectedSkillLevel = 0;
    }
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
      this.calcAvatarBase();
      this.loadNameCardInfo();
      this.loadSkills(true);
      if (this.deferredTexts && !this.textReadFailed) { this.loadTextRows(); }
    });
  }

  // Do not send a reload to the old Swiper. Its delayed indices describe its original list.
  private setSplashItems(items: WikiAvatarMeta[]): void {
    this.splashSource = new SimpleDataSource<WikiAvatarMeta>(items);
    this.splashCount = items.length;
    this.syncCurIdx();
  }

  /** 滑动开始时只预热目标角色的随包头像。切页、返回和切换筛选后作废，不发起 CDN 请求。 */
  private preloadSwipe(revision: number, from: number, index: number): void {
    if (!this.active || this.reduceMotion || revision !== this.splashRevision || (!this.isWide && !this.showDetail) ||
      from !== this.curIdx || !Number.isInteger(index) || index < 0 || index >= this.splashCount || index === from) { return; }
    const target: WikiAvatarMeta = this.splashSource.getData(index);
    if (!target || !target.icon) { return; }
    const ticket: number = ++this.prefetchTicket;
    const current = (): boolean => this.active && !this.reduceMotion && revision === this.splashRevision &&
      ticket === this.prefetchTicket && (this.isWide || this.showDetail) && (this.curIdx === from || this.curIdx === index);
    BundledIconCache.resolve('AvatarIcon', target.icon, current).catch((): string => '');
  }

  private pinSplash(): void {
    this.pinnedSplashRevision = -1;
    if (this.splashCardTop <= 0) { return; }
    try {
      const offset: number = this.detailScroller.currentOffset().yOffset;
      if (!Number.isFinite(offset) || offset <= 0) { return; }
      this.pinnedSplashY = this.splashCardTop + this.splashInset - offset;
      this.pinnedSplashRevision = this.splashRevision;
    } catch (_) { /* An unmeasured viewport keeps its normal offset. */ }
  }

  /** Use parent-relative layout coordinates. Scrolling itself must never generate a second correction. */
  private placeSplash(card: boolean, top: number, revision: number): void {
    if (!this.active || revision !== this.splashRevision || !Number.isFinite(top) || top < 0) { return; }
    if (card) {
      if (top === this.splashCardTop) { return; }
      this.splashCardTop = top;
    } else {
      if (top === this.splashInset) { return; }
      this.splashInset = top;
    }
    if (this.pinnedSplashRevision !== revision || this.loading || !this.current ||
      (!this.isWide && !this.showDetail)) { return; }
    const offset: number = Math.max(0, this.splashCardTop + this.splashInset - this.pinnedSplashY);
    try {
      this.detailScroller.scrollTo({ xOffset: 0, yOffset: offset, animation: false });
    } catch (_) { this.pinnedSplashRevision = -1; }
  }

  private finishSwipe(revision: number, index: number): void {
    if (!this.active || revision !== this.splashRevision || (!this.isWide && !this.showDetail)
      || !Number.isInteger(index) || index < 0 || index >= this.splashCount || index === this.curIdx) { return; }
    const target: WikiAvatarMeta = this.splashSource.getData(index);
    if (target === undefined || target.id === this.selectedId) { return; }
    // A native swipe already knows the position. Keep its pager and cached neighbours mounted.
    this.pinSplash();
    this.curIdx = index;
    this.openDetail(target, true);
    this.catalogPosition.reveal(this.getUIContext());
  }

  private chooseCostume(index: number, costumeId: number): void {
    if (!this.active || !Number.isInteger(index) || index < 0 ||
      index === this.costumeIdx || this.current?.costumes[index]?.id !== costumeId) { return; }
    this.splashRevision++;
    this.costumeIdx = index;
  }

  /** 同步当前角色在列表中的下标（立绘 Swiper 用） */
  private syncCurIdx(): void {
    this.splashRevision++;
    // 循环内只读局部快照，状态只写一次（lint: 避免循环里反复读写状态变量）
    const avatars: WikiAvatarMeta[] = this.splashSource.getItems();
    const selectedId: number = this.selectedId;
    let found: number = -1;
    for (let i = 0; i < avatars.length; i++) {
      if (avatars[i].id === selectedId) {
        found = i;
        break;
      }
    }
    this.curIdx = found >= 0 ? found : 0;
  }

  /** Do not mount or populate long dialogue lists before the user opens the corresponding card. */
  private textRows(stories: boolean): MetaText[] {
    if (this.deferredTexts) { return []; }
    const owner: WikiAvatarMeta | undefined = this.textAvatar ?? this.current;
    return (stories ? owner?.stories : owner?.fetters) ?? [];
  }

  private textSource(stories: boolean): SimpleDataSource<MetaText> {
    return stories ? this.storySource : this.voiceSource;
  }

  private textOpen(stories: boolean): boolean {
    return stories ? this.storiesOpen : this.voicesOpen;
  }

  private setTextOpen(stories: boolean, open: boolean): void {
    const items: MetaText[] = open ? this.textRows(stories) : [];
    const visible: boolean = open && (this.deferredTexts || items.length > 0);
    if (!visible && !this.textOpen(stories)) { return; }
    this.textSource(stories).notifyDataReload(items);
    if (stories) { this.storiesOpen = visible; }
    else { this.voicesOpen = visible; }
    if (visible && this.deferredTexts) { this.loadTextRows(); }
  }

  private syncTextPanels(preserve: boolean): void {
    this.textTicket++;
    this.readingTexts = false;
    this.textReadFailed = false;
    this.textAvatar = undefined;
    this.deferredTexts = this.current?.textsDeferred === true;
    this.setTextOpen(false, preserve && this.voicesOpen);
    this.setTextOpen(true, preserve && this.storiesOpen);
  }

  private async loadTextRows(): Promise<void> {
    if (!this.active || !this.detailLoad.isVisible() || !this.deferredTexts || this.readingTexts || this.current === undefined ||
      (!this.voicesOpen && !this.storiesOpen)) { return; }
    const ticket: number = ++this.textTicket;
    const avatarId: number = this.current.id;
    const locale: string = this.contentLocale;
    const owns = (): boolean => this.active && ticket === this.textTicket && this.current?.id === avatarId &&
      locale === this.contentLocale && locale === AppLocaleService.current();
    this.textReadFailed = false;
    this.readingTexts = true;
    try {
      const roster: WikiAvatarMeta[] = await WikiMetaService.getAvatars();
      if (!owns()) { return; }
      const entry: WikiAvatarMeta | undefined = roster.find((item: WikiAvatarMeta): boolean => item.id === avatarId);
      this.detailLoad.publish((): void => {
        if (!owns()) { return; }
        if (entry === undefined || entry.textsDeferred) { this.textReadFailed = true; return; }
        this.textAvatar = entry;
        this.deferredTexts = false;
        this.setTextOpen(false, this.voicesOpen);
        this.setTextOpen(true, this.storiesOpen);
      });
    } catch (_) {
      if (owns()) { this.detailLoad.publish((): void => { if (owns()) { this.textReadFailed = true; } }); }
    } finally {
      if (ticket === this.textTicket) { this.readingTexts = false; }
    }
  }

  private toggleTexts(stories: boolean): void {
    if (this.active && this.current !== undefined) {
      this.setTextOpen(stories, !this.textOpen(stories));
    }
  }

  private resizeTextPanels(viewport: number): void {
    if (!Number.isFinite(viewport) || viewport <= 0) { return; }
    if (viewport !== this.detailViewport) { this.pinnedSplashRevision = -1; }
    this.detailViewport = viewport;
    this.syncDetailTop();
    const height: number = Math.max(120, Math.min(400, Math.round(viewport * 0.65)));
    if (height !== this.textPanelHeight) { this.textPanelHeight = height; }
  }

  // Only a threshold crossing is observable. Neither the offset nor a nested text list drives page state.
  private setDetailTop(visible: boolean): void {
    if (this.showDetailTop === visible) { return; }
    this.topBinding++;
    this.showDetailTop = visible;
  }

  private syncDetailTop(): void {
    if (!this.active || this.loading || !this.current || (!this.isWide && !this.showDetail) || this.detailViewport <= 0) {
      this.setDetailTop(false);
      return;
    }
    try {
      const offset: number = this.detailScroller.currentOffset().yOffset;
      this.setDetailTop(Number.isFinite(offset) && offset > this.detailViewport);
    } catch (_) { this.setDetailTop(false); }
  }

  private detailTopAction(binding: number): () => void {
    return (): void => {
      if (binding !== this.topBinding || !this.showDetailTop || !this.active || this.loading || !this.current ||
        this.showFilters || this.showPlanSheet || (!this.isWide && !this.showDetail)) { return; }
      this.pinnedSplashRevision = -1;
      try {
        if (this.reduceMotion) {
          this.detailScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false });
          this.setDetailTop(false);
        } else {
          this.detailScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: { duration: 240, curve: Motion.springSoft() } });
        }
      } catch (_) { this.setDetailTop(false); }
    };
  }

  /** 重置滑条并重算基础属性（切换角色时） */
  onAvatarSelected(): void {
    this.curLevel = this.avatarMaxLevel();
    this.curPromoted = false;
    this.curHp = 0;
    this.curAtk = 0;
    this.curDef = 0;
    this.curBonusText = '';
    this.costumeIdx = 0;
    this.baseLoadFailed = false;
    this.baseDataMissing = false;
  }

  private async loadSkills(preserveSelection: boolean = false): Promise<void> {
    if (!this.active || !this.detailLoad.isVisible()) { return; }
    this.skillLoadFailed = false;
    const avatarId: number = this.current?.id ?? 0;
    const sequence: number = ++this.skillSequence;
    const previousId: number = preserveSelection ? this.selectedSkillId : 0;
    const previousLevel: number = this.selectedSkillLevel;
    this.skillItems = [];
    this.termSource = new WikiTermSource();
    this.selectedSkillId = 0;
    this.selectedSkillLevel = 0;
    this.skillsLoading = avatarId > 0;
    if (avatarId === 0) { return; }
    try {
      const skills: AvatarWikiSkill[] = await AvatarSkillParameterService.forAvatar(avatarId);
      if (!this.active || sequence !== this.skillSequence || this.current?.id !== avatarId) { return; }
      this.detailLoad.publish((): void => {
        this.skillItems = skills;
        this.termSource = WikiTermService.create(avatarId, this.contentLocale, skills, this.current?.talents ?? []);
        const selected: AvatarWikiSkill | undefined = skills.find((skill: AvatarWikiSkill): boolean => skill.id === previousId) ?? skills[0];
        this.selectedSkillId = selected?.id ?? 0;
        this.selectedSkillLevel = selected !== undefined && selected.id === previousId && selected.levels.includes(previousLevel)
          ? previousLevel : selected?.defaultLevel ?? 0;
      });
    } catch (_) {
      if (this.active && sequence === this.skillSequence && this.current?.id === avatarId) {
        this.detailLoad.publish((): void => {
          this.termSource = WikiTermService.create(avatarId, this.contentLocale, [], this.current?.talents ?? []);
          this.skillLoadFailed = true;
        });
      }
    } finally {
      if (this.active && sequence === this.skillSequence) {
        this.detailLoad.publish((): void => { this.skillsLoading = false; });
      }
    }
  }

  private selectSkill(id: number): void {
    const skill: AvatarWikiSkill | undefined = this.skillItems.find((item: AvatarWikiSkill): boolean => item.id === id);
    if (skill === undefined || this.selectedSkillId === id) { return; }
    this.selectedSkillId = id;
    this.selectedSkillLevel = skill.defaultLevel;
  }

  private selectedSkill(): AvatarWikiSkill | undefined {
    return this.skillItems.find((skill: AvatarWikiSkill): boolean => skill.id === this.selectedSkillId);
  }

  private skillLevelOptions(): SelectOption[] {
    return (this.selectedSkill()?.levels ?? []).map((level: number): SelectOption => {
      const option: SelectOption = { value: 'Lv. ' + level };
      return option;
    });
  }

  private skillLevelIndex(): number {
    return this.selectedSkill()?.levels.indexOf(this.selectedSkillLevel) ?? -1;
  }

  private selectSkillLevel(index: number): void {
    const level: number | undefined = this.selectedSkill()?.levels[index];
    if (level !== undefined) { this.selectedSkillLevel = level; }
  }

  private skillParameterRows(): AvatarSkillParameterRow[] {
    const skill: AvatarWikiSkill | undefined = this.selectedSkill();
    return skill === undefined ? [] : AvatarSkillParameterService.rows(skill, this.selectedSkillLevel);
  }

  private updateSkillWidth(width: number): void {
    if (Number.isFinite(width) && width > 0 && Math.floor(width) !== this.skillStripWidth) {
      this.skillStripWidth = Math.floor(width);
    }
  }

  private skillTabWidth(): number {
    const count: number = Math.max(1, this.skillItems.length);
    const available: number = this.skillStripWidth - 4 * (count - 1);
    return Math.max(64, Math.floor(available / count));
  }

  /** 名片描述懒加载（NameCard.json 按大图名匹配；与 current 异步对齐，避免切换串台） */
  async loadNameCardInfo(): Promise<void> {
    if (!this.active || !this.detailLoad.isVisible()) { return; }
    const request: number = ++this.nameCardRequest;
    const avatar: WikiAvatarMeta | undefined = this.current;
    this.ncName = '';
    this.ncDesc = '';
    this.ncPicture = '';
    if (avatar === undefined || avatar.nameCardPic.length === 0) {
      return;
    }
    const current = (): boolean => this.active && request === this.nameCardRequest &&
      this.current?.id === avatar.id && this.current?.nameCardPic === avatar.nameCardPic;
    // The local description and artwork can become available in either order.
    const details: Promise<void> = WikiMetaService.getNameCardByPic(avatar.nameCardPic, avatar.nameCardIcon)
      .then((info: NameCardMeta | undefined): void => {
        if (!current() || info === undefined) { return; }
        this.detailLoad.publish((): void => {
          this.ncName = info.name;
          this.ncDesc = info.description;
        });
      }).catch((): void => { /* The character's name remains the fallback. */ });
    const picture: Promise<void> = AppNameCardService.resolve(avatar.nameCardPic)
      .then((name: string): void => {
        if (current()) { this.detailLoad.publish((): void => { this.ncPicture = name; }); }
      })
      .catch((): void => { /* Text remains readable without artwork. */ });
    await Promise.all([details, picture]);
  }

  /** 图鉴元素中文 → API 英文元素名（addAvatarToPlan → elementAttrIdOf 需要 Pyro/Hydro/… 口径） */
  private static elementEn(vision: string): string {
    switch (vision) {
      case '火': return 'Pyro';
      case '水': return 'Hydro';
      case '雷': return 'Electro';
      case '草': return 'Dendro';
      case '冰': return 'Cryo';
      case '风': return 'Anemo';
      case '岩': return 'Geo';
      default: return vision;
    }
  }

  /** 由图鉴元数据构造最小可用 CharacterDetail（addAvatarToPlan 只消费 id/name/element/level/icon 等基础字段）：
   *  图鉴为离线数据，无等级/命座 → 当前等级取 1（目标固定 90）、命座 0、突破 0 */
  private buildWikiDetail(a: WikiAvatarMeta): CharacterDetail {
    const d: CharacterDetail = new CharacterDetail();
    d.id = a.id;
    d.name = a.name;
    d.element = WikiAvatarPage.elementEn(a.vision);
    d.level = 1;
    d.rarity = a.quality;
    d.icon = a.icon;
    d.promoteLevel = 0;
    return d;
  }

  private confirmAddPlan(): void {
    if (this.current !== undefined) { this.addToPlan(this.current.id); }
  }

  private async addToPlan(id: number, fromCatalog: boolean = false): Promise<void> {
    if (!this.active || this.loading || this.showPlanSheet || this.draftVm.busy || id <= 0) { return; }
    if (fromCatalog && ((!this.isWide && this.showDetail) ||
      !this.listSource.getItems().some((item: WikiAvatarMeta): boolean => item.id === id))) { return; }
    this.showPlanSheet = true;
    await this.draftVm.offline('avatar', id);
  }

  private filtered(): WikiAvatarMeta[] {
    return WikiAvatarFilter.filter(this.avatars, this.filterTokens);
  }

  private applyFilter(): void {
    this.filterFocus.clear();
    const filtered: WikiAvatarMeta[] = this.filtered();
    this.visibleCount = filtered.length;
    this.listSource.notifyDataReload(filtered);
    if (!filtered.some((avatar: WikiAvatarMeta): boolean => avatar.id === this.selectedId)) {
      this.setCurrent(filtered[0]);
    }
    this.setSplashItems(filtered);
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
    this.pinnedSplashRevision = -1;
    this.isWide = wide;
    this.syncDetailTop();
    this.catalogPosition.reveal(this.getUIContext());
    if (wide && !this.loading && this.current === undefined && !this.routeRequested) { this.applyFilter(); }
    this.syncDetail();
  }

  private onFindRequested(): void {
    if (!this.active || this.loading || this.showPlanSheet) { return; }
    this.filterFocus.clear();
    if (!this.isWide && this.showDetail) { this.onBackPress(); }
    this.findFocus.request((): void => {
      if (!this.active || this.loading || this.showPlanSheet || (!this.isWide && this.showDetail)) { return; }
      try {
        this.getUIContext().getFocusController().requestFocus('wiki-avatar-search');
        this.showSuggestions();
      } catch (_) { /* The input can disappear during a window transition. */ }
    });
  }

  private changeQuery(text: string, preview?: PreviewText): void {
    this.filterFocus.clear();
    this.composing = (preview?.value.length ?? 0) > 0;
    if (!this.composing && this.filterTokens.length < WikiAvatarFilter.LIMIT) { this.editFilterText(text); }
  }

  private beforeInputKey(event: KeyEvent): boolean {
    if (this.composing || !this.active || this.loading || this.showPlanSheet || (!this.isWide && this.showDetail)) { return false; }
    if (!DesktopNavigation.isEscape(event)) {
      return this.keyword.length === 0 && this.filterFocus.handle(event,
        (): string[] => this.filterTokens.map((token: WikiAvatarToken): string => token.key()),
        (key: string): void => {
          const token: WikiAvatarToken | undefined = this.filterTokens.find((item: WikiAvatarToken): boolean => item.key() === key);
          if (token !== undefined) { this.removeFilter(token); }
        });
    }
    if (!this.showFilters && this.keyword.length === 0 && !this.filterFocus.selected) { return false; }
    this.onWikiKey(event);
    return true;
  }

  private onWikiKey(event: KeyEvent): void {
    if (this.composing) { return; }
    if (!this.active || this.loading || this.showPlanSheet) { return; }
    if (!this.embedMode && DesktopNavigation.isFind(event)) {
      event.stopPropagation();
      this.onFindRequested();
      return;
    }
    if (!DesktopNavigation.isEscape(event)) { return; }
    this.findFocus.cancel();
    const wasSelected: boolean = this.filterFocus.clear();
    if (this.showFilters) {
      event.stopPropagation();
      this.showFilters = false;
      return;
    }
    if (this.keyword.length > 0) {
      event.stopPropagation();
      this.keyword = '';
      return;
    }
    if (wasSelected || this.onBackPress()) { event.stopPropagation(); }
  }

  onBackPress(): boolean {
    if (this.showFilters) { this.showFilters = false; return true; }
    if (this.isWide || !this.showDetail) { return false; }
    this.showDetail = false;
    this.syncDetail();
    this.setDetailTop(false);
    this.splashRevision++;
    return true;
  }

  private back(): void {
    if (!this.onBackPress()) { this.getUIContext().getRouter().back(); }
  }

  /** Leave a full result row, the match count and padding below the suggestions when space permits. */
  private suggestionHeight(): number {
    const maxRows: number = Math.min(4, this.suggestionCount);
    if (maxRows === 0 || this.suggestionTop < 0 || this.contentBottom <= 0) { return maxRows * 44; }
    const bottom: number = this.keyboardTopVp > 0 ? Math.min(this.contentBottom, this.keyboardTopVp) : this.contentBottom;
    // The 56 vp avatar tile reserves another 82 vp for its name and quality label.
    const resultHeight: number = this.gridMode ? 138 : 56;
    const room: number = bottom - this.suggestionTop - resultHeight - 44;
    return Math.min(maxRows, Math.max(1, Math.floor(room / 44))) * 44;
  }

  private refreshSuggestions(): void {
    if (!this.showFilters) { return; }
    const choices: WikiAvatarToken[] = WikiAvatarFilter.suggestions(this.filterCatalog, this.filterTokens, this.keyword);
    this.suggestionCount = choices.length;
    this.suggestionSource.notifyDataReload(choices);
  }

  private showSuggestions(): void {
    this.showFilters = !this.loading && this.filterTokens.length < WikiAvatarFilter.LIMIT;
    this.refreshSuggestions();
  }

  private editFilterText(value: string): void {
    const edit: WikiAvatarFilterEdit = this.filterIndex.edit(value, this.filterTokens);
    if (edit.selected.length !== this.filterTokens.length) {
      this.filterTokens = edit.selected;
      this.applyFilter();
    }
    this.keyword = edit.draft;
    this.showSuggestions();
  }

  private addFilter(token: WikiAvatarToken): void {
    if (this.composing || this.filterTokens.length >= WikiAvatarFilter.LIMIT) { return; }
    const selected: WikiAvatarToken[] = WikiAvatarFilter.add(this.filterTokens, token);
    this.keyword = '';
    this.showFilters = false;
    if (selected.length === this.filterTokens.length) { return; }
    this.filterTokens = selected;
    this.applyFilter();
  }

  private commitFilterText(): void {
    const token: WikiAvatarToken | undefined = WikiAvatarFilter.fromText(this.filterCatalog, this.keyword);
    if (token !== undefined) { this.addFilter(token); }
  }

  private removeFilter(token: WikiAvatarToken): void {
    const key: string = token.key();
    this.filterTokens = this.filterTokens.filter((item: WikiAvatarToken): boolean => item.key() !== key);
    this.applyFilter();
    this.refreshSuggestions();
  }

  private clearFilters(): void {
    this.keyword = '';
    this.filterTokens = [];
    this.showFilters = false;
    this.applyFilter();
  }

  private async openStrategy(target: string): Promise<void> {
    const avatar: WikiAvatarMeta | undefined = this.current;
    if (!this.active || avatar === undefined) { return; }
    const url: string = WikiAvatarGuide.url(target, avatar.id, avatar.canonicalName || avatar.name, this.contentLocale);
    if (url.length === 0) {
      this.toast(WikiAvatarGuide.unavailable(this.contentLocale));
      return;
    }
    try {
      const host: common.UIAbilityContext | undefined = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
      if (host !== undefined) { await host.openLink(url); }
    } catch (error) {
      if (this.active && this.current?.id === avatar.id) {
        this.toast($r('app.string.wiki_guide_error'));
      }
    }
  }

  @Builder
  planPickerSheet() {
    CultivationDraftEditor({ vm: this.draftVm,
      onClose: (): void => { this.showPlanSheet = false; this.draftVm.cancel(); } })
  }

  /** 依据当前角色+等级+突破重算 生命/攻击/防御/突破属性 */
  calcAvatarBase(): void {
    if (!this.active || !this.detailLoad.isVisible()) { return; }
    const seq: number = ++this.calcSeq;
    const cur: WikiAvatarMeta | undefined = this.current;
    this.baseLoadFailed = false;
    if (cur === undefined || cur.growCurves.length === 0) {
      this.baseDataMissing = true;
      this.curHp = 0;
      this.curAtk = 0;
      this.curDef = 0;
      this.curBonusText = '';
      return;
    }
    this.baseDataMissing = false;
    const maxLv: number = BaseValueService.avatarMaxLevel(cur.quality);
    if (this.curLevel > maxLv) {
      this.curLevel = maxLv;
    }
    const info: AvatarGrowInfo = new AvatarGrowInfo();
    info.hpBase = cur.hpBase;
    info.attackBase = cur.attackBase;
    info.defenseBase = cur.defenseBase;
    info.promoteId = cur.promoteId;
    info.growCurves = cur.growCurves;
    const reqLevel: number = this.curLevel;
    const reqPromoted: boolean = this.curPromoted;
    BaseValueService.avatarBaseValues(info, reqLevel, reqPromoted).then((v: AvatarBaseValues) => {
      // 异步返回时角色/等级/突破任一变化即为过期结果，丢弃（防拖动滑条连发时旧值覆盖新值）
      if (!this.active || seq !== this.calcSeq || this.curLevel !== reqLevel || this.curPromoted !== reqPromoted) {
        return;
      }
      if (this.current !== undefined && this.current.id === cur.id) {
        this.detailLoad.publish((): void => {
          this.baseDataMissing = false;
          this.curHp = v.hp;
          this.curAtk = v.atk;
          this.curDef = v.def;
          this.bonusProperty = v.bonusType;
          this.curBonusText = v.bonusType > 0 ? BaseValueService.fightPropText(v.bonusType, v.bonusValue) : '';
        });
      }
    }).catch(() => {
      if (!this.active || seq !== this.calcSeq || this.current?.id !== cur.id) { return; }
      this.detailLoad.publish((): void => {
        this.baseLoadFailed = true;
        this.curHp = 0;
        this.curAtk = 0;
        this.curDef = 0;
        this.curBonusText = '';
      });
    });
  }

  /** 当前角色最大等级 */
  avatarMaxLevel(): number {
    return BaseValueService.avatarMaxLevel(this.current?.quality ?? 0);
  }

  static qualityColor(q: number): Resource {
    return q >= 5 ? $r('app.color.five_star') : $r('app.color.four_star');
  }

  matName(id: number): string {
    const m: MetaMaterial | undefined = this.materials.get(id);
    return m !== undefined ? m.n : `${id}`;
  }

  /** 对应上游 Material.Description。 */
  matDesc(id: number): string {
    const m: MetaMaterial | undefined = this.materials.get(id);
    return m !== undefined ? m.d : '';
  }

  /** 料理食用效果（上游 Material.EffectDescription） */
  matEffect(id: number): string {
    if (id === this.dishId(true) && this.current?.foodEffect) { return this.current.foodEffect; }
    return this.materials.get(id)?.e ?? '';
  }

  matIcon(id: number): string {
    const m: MetaMaterial | undefined = this.materials.get(id);
    return m !== undefined ? m.i : '';
  }

  cvOf(a: WikiAvatarMeta, idx: number): string {
    return a.cv.length > idx ? a.cv[idx] : '—';
  }

  build() {
    Stack() {
      // 壁纸衬底：router 独立页透出壁纸，embed 内嵌时由壳层统一铺（组件内渲染为空）
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
      this.header()
      if (this.routeMessage !== '') {
        Text(this.routeMessage).fontSize(12).fontColor($r('app.color.text_secondary'))
          .width('100%').padding({ left: 16, right: 16, bottom: 8 })
      }
      if (this.loading) {
        Column({ space: 10 }) {
          LoadingProgress().width(36).height(36).color($r('app.color.app_primary'))
          Text($r('app.string.ui_common_loading'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Row({ space: 10 }) {
          this.listPanel()
          this.detailPanel()
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 12 })
        .alignItems(VerticalAlign.Top)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
    .onVisibleAreaChange([0], (shown: boolean): void => this.setPageVisible(shown))
    .onAreaChange((_old: Area, area: Area): void => {
      this.updateWidth(Number(area.width));
      const bottom: number = Number(area.globalPosition.y) + Number(area.height);
      if (Number.isFinite(bottom) && bottom > 0) { this.contentBottom = bottom; }
    })
    .onKeyEvent((event: KeyEvent): void => this.onWikiKey(event))
    // 养成计划选择半窗（多项目时让用户选目标计划；$$ 双向同步下滑关闭）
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
    .width('100%')
    .height('100%')
  }

  @Builder
  header() {
    Column() {
      PageToolbar({ embedMode: true,
        leading: (): void => { this.toolbarLeading(); }, trailing: (): void => { this.toolbarTrailing(); } })
      if ((this.isWide || !this.showDetail) && this.filterTokens.length > 0) { this.selectedFilters() }
      if ((this.isWide || !this.showDetail) && this.showFilters) { this.filterSuggestions() }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: (this.embedMode ? 0 : this.topAvoidVp) + 8, bottom: 10 })
  }

  @Builder
  toolbarLeading() {
    if (!this.embedMode || (!this.isWide && this.showDetail)) {
      AppBackButton({ accessibilityLabel: !this.isWide && this.showDetail ? $r('app.string.wiki_back_to_list') : $r('app.string.ui_plugin_setting_back_button'),
        onBack: () => this.back() })
    }
    if (!this.isWide && this.showDetail) {
      Text(this.current?.name ?? $r('app.string.ui_nav_wiki_avatar')).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    } else {
      Row({ space: 2 }) {
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.list_bullet')).fontSize(18)
            .fontColor([!this.gridMode ? $r('app.color.on_accent') : $r('app.color.text_secondary')])
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, !this.gridMode))
          .width(40).height(40).padding(0).accessibilityText($r('app.string.ui_list_view'))
          .accessibilitySelected(!this.gridMode)
          .onClick(() => { this.gridMode = false; PreferencesStore.setBool('wiki.avatar.grid', false); })
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.grid')).fontSize(18)
            .fontColor([this.gridMode ? $r('app.color.on_accent') : $r('app.color.text_secondary')])
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.gridMode))
          .width(40).height(40).padding(0).accessibilityText($r('app.string.ui_grid_view'))
          .accessibilitySelected(this.gridMode)
          .onClick(() => { this.gridMode = true; PreferencesStore.setBool('wiki.avatar.grid', true); })
      }
      Row({ space: 2 }) {
        TextInput({ text: this.keyword, placeholder: $r('app.string.ui_wi_ki_avatar_auto_suggest_box_place_holder') })
          .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
          .id('wiki-avatar-search')
          .fontSize(13).height(40).layoutWeight(1).enterKeyType(EnterKeyType.Search)
          .enabled(!this.loading)
          .maxLength(WikiFilterFocus.inputLength(this.filterTokens.length >= WikiAvatarFilter.LIMIT))
          .onFocus((): void => { this.showSuggestions(); })
          .onKeyPreIme((event: KeyEvent): boolean => this.beforeInputKey(event))
          .onTextSelectionChange((start: number, end: number): void => this.filterFocus.textSelection(start, end))
          .onBlur((): void => { this.composing = false; this.filterFocus.reset(); })
          .onChange((text: string, preview?: PreviewText): void => this.changeQuery(text, preview))
          .onSubmit((): void => { this.commitFilterText(); })
        Button({ type: ButtonType.Normal }) {
          Row({ space: 4 }) {
            Text(`${this.filterTokens.length}/${WikiAvatarFilter.LIMIT}`).fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(14).fontColor([$r('app.color.text_secondary')])
          }
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
          .padding({ left: 5, right: 5 }).accessibilityText($r('app.string.ui_filter_count', this.filterTokens.length))
          .enabled(!this.loading && this.filterTokens.length < WikiAvatarFilter.LIMIT)
          .onClick((): void => {
            if (this.keyword.trim().length > 0) { this.commitFilterText(); }
            else if (this.showFilters) { this.showFilters = false; }
            else { this.showSuggestions(); }
          })
      }.layoutWeight(1).constraintSize({ maxWidth: 600 })
    }
  }

  @Builder
  toolbarTrailing() {
    Button(this.isWide ? (this.addingPlan ? $r('app.string.ui_settings_processing') : $r('app.string.ui_add_to_plan')) : '＋', { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .height(40).fontSize(this.isWide ? 13 : 20).width(this.isWide ? 144 : 40)
      .accessibilityText($r('app.string.ui_add_to_plan')).enabled(this.current !== undefined && !this.addingPlan)
      .onClick(() => { this.confirmAddPlan(); })
  }

  @Builder
  selectedFilters() {
    Row({ space: 6 }) {
      List({ space: 6, scroller: this.filterFocus.scroller }) {
        ForEach(this.filterTokens, (token: WikiAvatarToken) => {
          ListItem() {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                Text(token.label).fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(this.filterFocus.selected === token.key() ? $r('app.color.on_accent') :
                    $r('app.color.text_primary')).flexShrink(1)
                Text('×').fontSize(14).accessibilityLevel('no')
                  .fontColor(this.filterFocus.selected === token.key() ? $r('app.color.on_accent') :
                    $r('app.color.text_secondary'))
              }
            }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.filterFocus.selected === token.key()))
              .height(44).constraintSize({ maxWidth: 220 }).accessibilityText(token.label)
              .accessibilitySelected(this.filterFocus.selected === token.key())
              .accessibilityDescription($r('app.string.ui_action_clear')).onClick((): void => { this.removeFilter(token); })
          }
        }, (token: WikiAvatarToken): string => `${token.key()}_${this.appliedLocaleVersion}_${this.filterFocus.selected === token.key()}`)
      }.layoutWeight(1).height(44).listDirection(Axis.Horizontal).scrollBar(BarState.Off)
        .fadingEdge(true, UiSurface.scrollEdge(true))
      Button($r('app.string.ui_clear_filters'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(44).fontSize(12).onClick((): void => { this.clearFilters(); })
    }.width('100%').margin({ top: 4 })
  }

  @Builder
  filterSuggestions() {
    Column() {
      if (this.suggestionCount > 0) {
        List() {
          LazyForEach(this.suggestionSource, (token: WikiAvatarToken) => {
            ListItem() {
              WikiCatalogRow({ label: token.label, category: 'AvatarIcon', iconSize: 30, compact: true, selected: false,
                icon: token.icon,
                onChoose: (): void => { this.addFilter(token); } }).reuseId('WikiAvatarSuggestion')
            }
          }, (token: WikiAvatarToken): string => `${token.key()}_${token.icon}_${this.appliedLocaleVersion}`)
        }.width('100%').height(this.suggestionHeight()).cachedCount(1).scrollBar(BarState.Auto)
          .fadingEdge(true, UiSurface.scrollEdge(true))
      } else {
        Text($r('app.string.common_empty')).fontSize(12).fontColor($r('app.color.text_secondary')).padding(12)
      }
    }.width('100%').constraintSize({ maxWidth: 600 }).alignItems(HorizontalAlign.Start)
      .onAreaChange((_old: Area, area: Area): void => {
        const top: number = Number(area.globalPosition.y);
        if (Number.isFinite(top)) { this.suggestionTop = top; }
      })
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8).margin({ top: 4 })
  }

  /** 左侧列表（搜索 + 品质筛选 + 角色行） */
  @Builder
  listPanel() {
    Column({ space: 8 }) {
      if (this.avatars.length > 0) {
        WikiResults({ count: this.visibleCount, wide: this.isWide })
      }
      if (this.avatars.length === 0) {
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
          .onClick(() => { this.load(); })
      } else if (this.visibleCount === 0) {
        Text($r('app.string.wiki_no_avatar')).fontSize(13).fontColor($r('app.color.text_secondary')).padding(12)
      } else if (this.gridMode) {
        Grid(this.catalogPosition.grid) {
          LazyForEach(this.listSource, (a: WikiAvatarMeta) => {
            GridItem() {
              WikiCatalogTile({ label: a.name, category: 'AvatarIcon', quality: a.quality,
                icon: a.icon, iconSize: 56, selected: this.selectedId === a.id,
                onPlan: (): void => { this.addToPlan(a.id, true); },
                onChoose: (): void => { this.select(a); } }).reuseId('WikiAvatarGridCell')
            }
          }, (a: WikiAvatarMeta) => `grid_${a.id}_${a.quality}_${this.appliedLocaleVersion}`)
        }.columnsTemplate(this.isWide ? '1fr 1fr' : '1fr 1fr 1fr')
          .columnsGap(8).rowsGap(8).cachedCount(4).width('100%').layoutWeight(1)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .onVisibleAreaChange([0], (shown: boolean): void => { this.catalogVisible(true, shown); })
          .onDisAppear((): void => { this.catalogVisible(true, false); })
      } else {
      List({ space: 4, scroller: this.catalogPosition.list }) {
        LazyForEach(this.listSource, (a: WikiAvatarMeta) => {
          ListItem() {
            WikiCatalogRow({ label: a.name, category: 'AvatarIcon',
              icon: a.sideIcon || a.icon, iconSize: 36, selected: this.selectedId === a.id,
              onPlan: (): void => { this.addToPlan(a.id, true); },
              onChoose: (): void => { this.select(a); } }).reuseId('WikiAvatarListRow')
          }
        }, (a: WikiAvatarMeta) => `a_${a.id}_${this.appliedLocaleVersion}`)
      }
      .cachedCount(5)
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      .onVisibleAreaChange([0], (shown: boolean): void => { this.catalogVisible(false, shown); })
      .onDisAppear((): void => { this.catalogVisible(false, false); })
      }
    }
    .width(this.isWide ? 216 : '100%')
    .height('100%')
    .padding(6)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .borderRadius(8)
    .visibility(this.isWide || !this.showDetail ? Visibility.Visible : Visibility.None)
  }

  /** 资料中的材料行，保留固定 ID 与语言版本作为渲染键。 */
  @Builder
  materialItem(id: number) {
    Row({ space: 8 }) {
      MetaIcon({ category: 'ItemIcon', name: this.matIcon(id), iconSize: 34 }).accessibilityLevel('no')
      wikiMaterialLabel({ label: this.matName(id), quality: this.materials.get(id)?.r ?? 0, context: this.getUIContext() })
    }
    .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 4, right: 8, top: 4, bottom: 4 })
    .borderRadius(6).backgroundColor($r('app.color.card_inner_tint'))
  }

  /** 右侧详情（无参：直接读 @State current；传参 @Builder 为值快照，切换角色不刷新） */
  @Builder
  detailPanel() {
    if (this.current !== undefined && (this.isWide || this.showDetail)) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Scroll(this.detailScroller) {
          Column({ space: 12 }) {
            this.profileCard()
            this.strategyBlock()
            this.baseValueCard()
            this.skillsCard()
            this.talentsCard()
            if (this.current!.cook !== null) {
              this.cookCard()
            }
            this.traceEffectCard()
            this.splashCard()
            this.textsCard(false)
            this.textsCard(true)
            this.nameCardBlock()
            WikiSourceNote()
          }.width('100%').padding({ bottom: 64 })
        }
        .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        .onAreaChange((_old: Area, area: Area): void => this.resizeTextPanels(Number(area.height)))
        .onWillScroll((_x: number, _y: number, _state: ScrollState, source: ScrollSource): void => {
          if (source !== ScrollSource.SCROLLER) { this.pinnedSplashRevision = -1; }
        })
        .onDidScroll((): void => this.syncDetailTop())
        if (this.showDetailTop && !this.showFilters && !this.showPlanSheet) {
          Button({ type: ButtonType.Capsule }) {
            SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(20).fontColor([$r('app.color.on_accent')])
              .accessibilityLevel('no')
          }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true, true))
            .width(44).height(44).padding(0).margin({ right: 12, bottom: 12 })
            .hoverEffect(HoverEffect.Highlight).focusable(true).accessibilityText($r('app.string.wiki_back_to_top'))
            .bindTips($r('app.string.wiki_back_to_top'), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
            .transition(Motion.riseIn(6)).onClick(this.detailTopAction(this.topBinding))
        }
      }.layoutWeight(1).height('100%')
    }
  }

  /** 装扮资料与立绘是否可用相互独立。 */
  private alternateCostume(): boolean {
    return this.current?.costumes[this.costumeIdx]?.isDefault === false;
  }

  private costumeNameOf(): string {
    return this.current?.costumes[this.costumeIdx]?.name ?? '';
  }

  private costumeDescOf(): string {
    return this.current?.costumes[this.costumeIdx]?.description ?? '';
  }

  private costumeChipLabel(c: AvatarCostumeMeta): ResourceStr {
    return c.isDefault ? $r('app.string.ui_setting_control_material_default') : c.name;
  }

  /** 立绘卡（FlipView 式翻页：Swiper 左右滑动切换相邻角色立绘，仅渲染当前±1 页控制内存） */
  @Builder
  splashCard() {
    if (this.current !== undefined) {
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Text($r('app.string.wiki_splash'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          if (this.splashCount > 1 && !this.alternateCostume()) {
            Text($r('app.string.wiki_splash_swipe')).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontSize(10)
              .fontColor($r('app.color.text_secondary'))
          } else {
            Blank()
          }
          Text(`${this.curIdx + 1}/${Math.max(1, this.splashCount)}`)
            .fontSize(10)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')

        // 服装切换（对齐 Windows CostumesView：默认款居首，皮肤按期次排列）
        if (this.current.costumes.length > 1) {
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.current.costumes, (c: AvatarCostumeMeta, idx: number) => {
                Text(this.costumeChipLabel(c))
                  .fontSize(11)
                  .fontColor(this.costumeIdx === idx ? $r('app.color.app_primary') : $r('app.color.text_secondary'))
                  .height(44).padding({ left: 10, right: 10 }).focusable(true)
                  .borderRadius(10)
                  .backgroundColor(this.costumeIdx === idx ? $r('app.color.app_primary_bg') : Color.Transparent)
                  .hoverEffect(HoverEffect.Highlight)
                  .accessibilityText(c.isDefault ? $r('app.string.ui_setting_control_material_default') :
                    $r('app.string.wiki_select_costume', c.name)).accessibilitySelected(this.costumeIdx === idx)
                  .onClick(() => { this.chooseCostume(idx, c.id); })
              }, (c: AvatarCostumeMeta) => `${this.current?.id ?? 0}_${c.id}_${this.appliedLocaleVersion}`)
            }
          }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).align(Alignment.Start)
            .fadingEdge(true, UiSurface.scrollEdge(true))
        }

        if (this.alternateCostume()) {
          // 缺失或无效的皮肤图只显示占位，不能配上默认装扮的立绘。
          Column() {
            SplashArtView({ icon: '', costumeFrontIcon: this.current!.costumes[this.costumeIdx]?.frontIcon ?? '' })
              .reuseId('AvatarCostume')
          }
          .width('100%')
          .aspectRatio(2)
          .constraintSize({ minHeight: 170, maxHeight: 460 })
          .borderRadius($r('app.float.card_radius'))
          .clip(true)
        } else {
          ForEach([this.splashRevision], (revision: number) => {
            Swiper() {
              LazyForEach(this.splashSource, (a: WikiAvatarMeta) => {
                SplashArtView({ icon: a.icon }).reuseId('AvatarSplash')
              }, (a: WikiAvatarMeta) => `sp_${a.id}_${a.icon}`)
            }
            .index(this.curIdx)
            .loop(false)
            .indicator(false)
            .duration(this.reduceMotion ? 0 : 240)
            .curve(Motion.springSoft())
            .effectMode(this.reduceMotion ? EdgeEffect.None : EdgeEffect.Spring)
            .cachedCount(1)
            .onAnimationStart((from: number, target: number): void => { this.preloadSwipe(revision, from, target); })
            .onChange((idx: number): void => { this.finishSwipe(revision, idx); })
            .onAreaChange((_old: Area, area: Area): void => this.placeSplash(false, Number(area.position.y), revision))
            .width('100%')
            // 2:1 比例（对齐 Windows ConstrainedBox AspectRatio 2048:1024）：完整立绘铺满不裁切
            .aspectRatio(2)
            .constraintSize({ minHeight: 170, maxHeight: 460 })
            .borderRadius($r('app.float.card_radius'))
            .clip(true)
          }, (revision: number): string => String(revision))
        }
        if (this.costumeNameOf().length > 0) {
          Text(this.costumeNameOf()).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%').copyOption(CopyOptions.InApp)
        }
        if (this.costumeDescOf().length > 0) {
          Text(this.costumeDescOf()).fontSize(13).lineHeight(20)
            .fontColor($r('app.color.text_secondary')).width('100%').copyOption(CopyOptions.InApp)
        }
      }
      .width('100%')
      .onAreaChange((_old: Area, area: Area): void => this.placeSplash(true, Number(area.position.y), this.splashRevision))
      .padding(14)
      .borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    }
  }

  /** 等级和突破计算保持原逻辑，仅折叠数值行。 */
  @Builder
  baseValueCard() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Text($r('app.string.ui_base_value_slider_level')).fontSize(13).fontColor($r('app.color.text_primary'))
        Text('Lv. ' + this.curLevel).fontSize(13).fontColor($r('app.color.text_primary')).width(58)
        if (this.isWide) {
          Text($r('app.string.ui_after_ascension')).fontSize(12).fontColor($r('app.color.text_secondary'))
        }
        Toggle({ type: ToggleType.Switch, isOn: this.curPromoted })
          .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .accessibilityText($r('app.string.ui_after_ascension'))
          .onChange((isOn: boolean) => { this.curPromoted = isOn; this.calcAvatarBase(); })
        Slider({ value: this.curLevel, min: 1, max: this.avatarMaxLevel(), step: 1, style: SliderStyle.OutSet })
          .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .layoutWeight(1).blockColor($r('app.color.app_primary')).selectedColor($r('app.color.app_primary'))
          .onChange((level: number) => {
            const next: number = Math.round(level);
            if (next === this.curLevel) { return; }
            this.curLevel = next;
            this.calcAvatarBase();
          })
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph(this.baseExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(14).fontColor([$r('app.color.text_secondary')])
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width(40).height(40).padding(0).accessibilityText(this.baseExpanded ? $r('app.string.wiki_base_collapse') : $r('app.string.wiki_base_expand'))
          .onClick(() => { this.baseExpanded = !this.baseExpanded; })
      }.width('100%').padding({ left: 12, right: 8, top: 4, bottom: 4 })
      if (this.baseExpanded) {
        this.propCell(0)
        this.propCell(1)
        this.propCell(2)
        if (this.curBonusText.length > 0) {
          Text() {
            Span(WikiLabel.display(BaseValueService.fightPropName(this.bonusProperty)))
            Span(' ' + this.curBonusText)
          }.fontSize(12).fontColor($r('app.color.app_primary_text'))
            .width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 })
        }
        if (this.baseLoadFailed) {
          Button($r('app.string.common_error'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .onClick(() => { this.calcAvatarBase(); })
        } else if (this.baseDataMissing) {
          Text($r('app.string.wiki_missing_base'))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').padding(12)
        }
      }
    }.width('100%').attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
  }

  @Builder
  propCell(slot: number) {
    Row() {
      Text(slot === 0 ? $r('app.string.ui_stat_base_hp') :
        slot === 1 ? $r('app.string.ui_stat_base_atk') : $r('app.string.ui_stat_base_def')).fontSize(13).fontColor($r('app.color.text_primary'))
      Blank()
      Text(this.baseDataMissing || this.curHp === 0 ? '—' : String(this.propValueOf(slot)))
        .fontSize(13).fontColor($r('app.color.text_primary'))
    }.width('100%').padding({ left: 12, right: 12, top: 9, bottom: 9 })
      .border({ width: { top: 1 }, color: $r('app.color.divider') })
  }

  private propValueOf(slot: number): number {
    if (slot === 0) { return this.curHp; }
    if (slot === 1) { return this.curAtk; }
    return this.curDef;
  }


  private profileLabel(slot: number): ResourceStr {
    if (slot === 2 && this.current?.visionTitle) { return this.current.visionTitle; }
    const labels: Resource[] = [
      $r('app.string.wiki_birthday'), $r('app.string.wiki_country'), $r('app.string.wiki_vision'),
      $r('app.string.ui_character_constellation'), $r('app.string.wiki_cv_chinese'), $r('app.string.wiki_cv_japanese'),
      $r('app.string.wiki_cv_english'), $r('app.string.wiki_cv_korean'),
    ];
    return labels[slot];
  }

  private profileValue(slot: number): string {
    const avatar: WikiAvatarMeta | undefined = this.current;
    if (avatar === undefined) { return '—'; }
    if (slot === 0) { return avatar.birthText || avatar.birth || '—'; }
    if (slot === 1) { return avatar.native || '—'; }
    if (slot === 2) { return avatar.visionName || WikiMetaService.elementName(avatar.vision) || '—'; }
    if (slot === 3) { return avatar.constellation || '—'; }
    return this.cvOf(avatar, slot - 4) || '—';
  }

  @Builder
  profileFields() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach([0, 1, 2, 3, 4, 5, 6, 7], (slot: number) => {
        Column({ space: 4 }) {
          Text(this.profileLabel(slot)).fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_secondary'))
          Text(this.profileValue(slot)).fontSize(12).fontColor($r('app.color.text_primary'))
        }.alignItems(HorizontalAlign.Start).width(this.isWide ? '25%' : '50%')
          .padding({ right: 10, top: 8, bottom: 4 })
      }, (slot: number) => 'profile_' + this.selectedId + '_' + slot + '_' + this.appliedLocaleVersion)
    }.width('100%')
  }

  @Builder
  profileCard() {
    if (this.current !== undefined) {
      Column({ space: 12 }) {
        Row({ space: 16 }) {
          Column({ space: 8 }) {
            Text(WikiLabel.display(WikiMetaService.weaponTypeName(this.current.weapon))).fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            MetaIcon({ category: 'AvatarIcon', name: this.current.icon, iconSize: this.isWide ? 104 : 80,
              previewOnly: !this.detailReady })
            Text(WikiLabel.display(WikiMetaService.qualityName(this.current.quality))).fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }.width(this.isWide ? 112 : 88)
          Column({ space: 6 }) {
            Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
              Text(this.current.name).fontSize(21).fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary')).margin({ right: 12 })
              if (this.current.title.length > 0) {
                Text(this.current.title).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
              }
            }.width('100%')
            if (this.current.detail.length > 0) {
              Text(this.current.detail).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            }
            if (this.isWide) { this.profileFields() }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').alignItems(VerticalAlign.Top)
        if (!this.isWide) { this.profileFields() }
        if (this.current.cultivationItems.length > 0) {
          GridRow({ columns: this.isWide ? 3 : 2, gutter: { x: 8, y: 8 } }) {
            ForEach(this.current.cultivationItems, (id: number) => {
              GridCol() { this.materialItem(id) }
            }, (id: number): string => `material_${id}_${this.materials.get(id)?.r ?? 0}_${this.appliedLocaleVersion}`)
          }.width('100%')
        }
      }.width('100%').padding(14)
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
    }
  }


  /** 技能顺序、等级和倍率均使用同源参数服务。 */
  @Builder
  skillsCard() {
    if (this.skillsLoading) {
      Row({ space: 10 }) {
        LoadingProgress().width(24).height(24).color($r('app.color.app_primary'))
        Text($r('app.string.ui_common_loading')).fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding(14)
    } else if (this.skillLoadFailed) {
      Row({ space: 12 }) {
        Text($r('app.string.wiki_data_error')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.loadSkills(true); })
      }.width('100%').padding(14)
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
    } else if (this.skillItems.length > 0) {
      Column({ space: 12 }) {
        Scroll() {
          Row({ space: 4 }) {
            ForEach(this.skillItems, (skill: AvatarWikiSkill) => {
              Button({ type: ButtonType.Normal }) {
                Column({ space: 6 }) {
                  MetaIcon({ category: skill.icon.startsWith('UI_Talent_') ? 'Talent' : 'Skill', name: skill.icon, iconSize: 30, passive: true })
                  Text(skill.name).fontSize(11).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                    .fontColor(this.selectedSkillId === skill.id ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
                    .textAlign(TextAlign.Center)
                }.width('100%').constraintSize({ minHeight: 68 }).padding(6)
              }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                .width(this.skillTabWidth()).padding({ left: 4, right: 4 })
                .backgroundColor(this.selectedSkillId === skill.id ? $r('app.color.app_primary_bg') : Color.Transparent)
                .hoverEffect(HoverEffect.Highlight).accessibilityText(skill.name)
                .accessibilitySelected(this.selectedSkillId === skill.id).onClick(() => { this.selectSkill(skill.id); })
            }, (skill: AvatarWikiSkill) => 'skill_' + this.selectedId + '_' + skill.id + '_' +
              this.appliedLocaleVersion + '_' + this.skillTabWidth() + '_' + (this.selectedSkillId === skill.id))
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).width('100%')
          .fadingEdge(true, UiSurface.scrollEdge(true))
          .onAreaChange((_old: Area, area: Area): void => { this.updateSkillWidth(Number(area.width)); })
        Flex({ wrap: FlexWrap.Wrap }) {
          Column({ space: 8 }) {
            Text(this.selectedSkill()?.name ?? '').fontSize(15).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            WikiTermDescription({ raw: this.selectedSkill()?.description ?? '', source: this.termSource, textSize: 13, wide: this.isWide })
            if ((this.selectedSkill()?.specialDescription.length ?? 0) > 0) {
              WikiTermDescription({ raw: this.selectedSkill()?.specialDescription ?? '', source: this.termSource,
                textSize: 13, secondary: true, wide: this.isWide })
            }
          }.alignItems(HorizontalAlign.Start)
            .width(this.isWide && (this.selectedSkill()?.levels.length ?? 0) > 0 ? '50%' : '100%')
            .padding({ right: this.isWide ? 14 : 0, bottom: 12 })
          if ((this.selectedSkill()?.levels.length ?? 0) > 0) {
            this.skillParameters()
          }
        }.width('100%')
      }.width('100%').padding(14)
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel)).borderRadius(8)
    }
  }

  @Builder
  skillParameters() {
    Column() {
      Row({ space: 6 }) {
        Text($r('app.string.ui_base_value_slider_level')).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Select(this.skillLevelOptions()).selected(this.skillLevelIndex()).value('Lv. ' + this.selectedSkillLevel)
          .font({ size: 13 }).fontColor($r('app.color.text_primary'))
          .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .onSelect((index: number, _value: string): void => { this.selectSkillLevel(index); })
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph(this.parametersExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(14).fontColor([$r('app.color.text_secondary')])
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width(40).height(40).padding(0).accessibilityText(this.parametersExpanded ? $r('app.string.wiki_values_collapse') : $r('app.string.wiki_values_expand'))
          .onClick(() => { this.parametersExpanded = !this.parametersExpanded; })
      }.width('100%').padding({ left: 10, right: 4, top: 4, bottom: 4 })
      if (this.parametersExpanded) {
        ForEach(this.skillParameterRows(), (row: AvatarSkillParameterRow, index: number) => {
          Row({ space: 10 }) {
            Text(WikiMetaService.cleanText(row.label)).fontSize(12).fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Text(WikiMetaService.cleanText(row.value)).fontSize(12)
              .fontColor(row.isSpecial ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
              .textAlign(TextAlign.End).constraintSize({ maxWidth: '55%' })
          }.width('100%').alignItems(VerticalAlign.Top)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .border({ width: { top: 1 }, color: $r('app.color.divider') })
        }, (row: AvatarSkillParameterRow, index: number) => 'parameter_' + this.selectedId + '_' +
          this.selectedSkillId + '_' + this.selectedSkillLevel + '_' + index + '_' + this.appliedLocaleVersion)
      }
    }.width(this.isWide ? '50%' : '100%').border({ width: 1, color: $r('app.color.card_stroke') }).borderRadius(6)
  }

  /** 命座卡（无参：读 @State current） */
  @Builder
  talentsCard() {
    Column({ space: 8 }) {
      Text() {
        Span($r('app.string.ui_character_constellation'))
        Span(' · ' + (this.current?.constellation ?? ''))
      }
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      if (this.current !== undefined && this.current.talents.length > 0) {
        WikiAvatarConstellations({ avatarId: this.current.id, locale: this.contentLocale, talents: this.current.talents,
          termSource: this.termSource, wide: this.isWide })
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  /** 固定槽位，切换角色时从当前资料重新取料理 ID。 */
  private dishId(special: boolean): number {
    const dish: Record<string, number> | null | undefined = this.current?.cook;
    return Number(dish?.[special ? 'item' : 'origin'] ?? 0);
  }

  @Builder
  cookFoodCell(special: boolean) {
    Column({ space: 6 }) {
      Text(special ? $r('app.string.ui_wi_ki_avatar_special_food_title') :
        $r('app.string.ui_wi_ki_avatar_original_food_title'))
        .fontSize(12).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
      MetaIcon({ category: 'ItemIcon', name: this.matIcon(this.dishId(special)), iconSize: 48,
        previewOnly: true, remoteFallback: this.foodVisible })
      Text(this.matName(this.dishId(special))).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').textAlign(TextAlign.Center)
    }.width('100%').padding(8).attributeModifier(new InsetSurfaceModifier())
  }

  /** Keep the two dishes side by side. Move the full description below them in a narrow detail pane. */
  @Builder
  cookCard() {
    Column({ space: 12 }) {
      Text($r('app.string.ui_wi_ki_avatar_food_header'))
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      GridRow({ columns: 12, gutter: { x: 10, y: 12 },
        breakpoints: { value: ['520vp'], reference: BreakpointsReference.ComponentSize } }) {
        GridCol({ span: { xs: 6, sm: 3 } }) { this.cookFoodCell(true) }
        GridCol({ span: { xs: 6, sm: 3 } }) { this.cookFoodCell(false) }
        GridCol({ span: { xs: 12, sm: 6 } }) {
          Column({ space: 10 }) {
            if (this.matDesc(this.dishId(true)).length > 0) {
              Text(this.matDesc(this.dishId(true))).fontSize(14).fontColor($r('app.color.text_secondary')).width('100%')
            }
            if (this.matEffect(this.dishId(true)).length > 0) {
              Text(this.matEffect(this.dishId(true))).fontSize(14).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary')).width('100%')
            }
          }.width('100%')
        }
      }.width('100%')
    }
    .width('100%').padding(14)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .onVisibleAreaChange([0], (shown: boolean): void => { if (this.active) { this.foodVisible = shown; } })
  }

  /** 游迹卡（对齐 Windows WikiAvatarPage 游迹 Expander：图标 + 名称 + 描述；无游迹不渲染整卡） */
  @Builder
  traceEffectCard() {
    if (this.current !== undefined && this.current.traceEffect !== null) {
      Column({ space: 8 }) {
        Text($r('app.string.ui_wi_ki_avatar_trace_effect_header'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Row({ space: 16 }) {
          MetaIcon({ category: 'TraceEffectIcon', name: this.current.traceEffect!.icon, iconSize: 56,
            remoteFallback: this.traceVisible })
          Column({ space: 4 }) {
            Text(this.current.traceEffect!.name)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            if (this.current.traceEffect!.description.length > 0) {
              Text(this.current.traceEffect!.description)
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .padding(14)
      .borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .onVisibleAreaChange([0], (shown: boolean): void => { if (this.active) { this.traceVisible = shown; } })
    }
  }

  /** Windows SettingsExpander. Pass only the fixed slot and read current state inside the builder. */
  @Builder
  textsCard(stories: boolean) {
    if (this.deferredTexts || this.textRows(stories).length > 0) {
      Column({ space: 8 }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 10 }) {
            Text(stories ? $r('app.string.wiki_stories') : $r('app.string.wiki_voice'))
              .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .layoutWeight(1).textAlign(TextAlign.Start)
            if (!this.deferredTexts) {
              Text(String(this.textRows(stories).length)).fontSize(13).fontColor($r('app.color.text_secondary'))
            }
            SymbolGlyph(this.textOpen(stories) ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
              .fontSize(14).fontColor([$r('app.color.text_secondary')]).accessibilityLevel('no')
          }.width('100%')
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width('100%').constraintSize({ minHeight: 48 }).hoverEffect(HoverEffect.Highlight)
          .accessibilityDescription(this.textOpen(stories) ? $r('app.string.ui_info_bar_panel_contract_content') :
            $r('app.string.announcement_all'))
          .onClick((): void => this.toggleTexts(stories))
        if (this.textOpen(stories)) {
          if (this.deferredTexts) {
            Row({ space: 12 }) {
              if (this.textReadFailed) {
                Text($r('app.string.wiki_data_error')).fontSize(13)
                  .fontColor($r('app.color.text_secondary')).layoutWeight(1)
                Button($r('app.string.common_retry'), { type: ButtonType.Normal })
                  .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                  .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.loadTextRows(); })
              } else {
                LoadingProgress().width(22).height(22).color($r('app.color.app_primary'))
                Text($r('app.string.common_loading')).fontSize(13)
                  .fontColor($r('app.color.text_secondary')).layoutWeight(1)
              }
            }.width('100%').padding({ left: 8, right: 8 }).constraintSize({ minHeight: 48 })
          } else {
            List({ space: 8 }) {
              LazyForEach(this.textSource(stories), (entry: MetaText) => {
                ListItem() {
                  WikiTextRow({ heading: entry.t, bodyText: entry.c }).reuseId('WikiAvatarTextRow')
                }
              }, (_entry: MetaText, idx: number): string =>
                `tx_${this.selectedId}_${this.appliedLocaleVersion}_${stories}_${idx}`)
            }
            .width('100%').constraintSize({ maxHeight: this.textPanelHeight })
            .cachedCount(1).scrollBar(BarState.Auto)
            .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
            .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
            .transition(Motion.riseIn(6))
          }
        }
      }
      .width('100%').padding(8)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    }
  }

  /** 名片区块（对齐 Windows WikiAvatarPage NameCard Expander：胶囊横幅 + 大图卡） */
  @Builder
  nameCardBlock() {
    if (this.current !== undefined && (this.current.nameCardPic.length > 0 || this.current.nameCardIcon.length > 0)) {
      Column({ space: 8 }) {
        Text($r('app.string.ui_wi_ki_avatar_name_card_header'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        if (this.ncPicture.length > 0) {
          // 胶囊横幅：右侧大图 + 左侧头像圆框（对齐 Windows 90 高圆角 45 布局）
          Stack({ alignContent: Alignment.Start }) {
            NameCardImage({ picture: this.ncPicture, bannerHeight: 90 })
            Row() {
              MetaIcon({ category: 'AvatarIcon', name: this.current.icon, iconSize: 56, previewOnly: true })
            }
            .margin({ left: 12 })
          }
          .width('100%')
          .height(90)
          .borderRadius(45)
          .clip(true)
          .backgroundColor($r('app.color.page_background'))
          NameCardImage({ picture: this.ncPicture }).borderRadius(12).clip(true)
        }
        Row({ space: 12 }) {
          if (this.current.nameCardIcon.length > 0) {
            MetaIcon({ category: 'NameCardIcon', name: this.current.nameCardIcon, iconSize: 52, previewOnly: true })
              .accessibilityLevel('no')
          }
          Text(this.ncName.length > 0 ? this.ncName : $r('app.string.wiki_card_for', this.current.name))
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .layoutWeight(1).wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.InApp)
        }.width('100%')
        if (this.ncDesc.length > 0) {
          Text(this.ncDesc).fontSize(14).fontColor($r('app.color.text_secondary'))
            .width('100%').wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.InApp)
        }
      }
      .width('100%')
      .padding(14)
      .borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    }
  }



  /** 与资料相邻的外部攻略入口。 */
  @Builder
  strategyBlock() {
    if (this.current !== undefined) {
      GridRow({ columns: this.isWide ? (this.contentLocale === 'zh-Hans' ? 3 : 2) : 1, gutter: { x: 8, y: 6 } }) {
        GridCol() { this.strategyChip('mys') }
        if (this.contentLocale === 'zh-Hans') { GridCol() { this.strategyChip('bili') } }
        GridCol() { this.strategyChip('hoyolab') }
      }.width('100%')
    }
  }

  @Builder
  strategyChip(target: string) {
    Button({ type: ButtonType.Normal }) {
      Text(WikiAvatarGuide.label(target, this.contentLocale)).fontSize(13).fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.Start).width('100%')
    }
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .accessibilityText(WikiAvatarGuide.label(target, this.contentLocale))
      .onClick((): void => { this.openStrategy(target); })
  }



}

@Entry
@Component
struct WikiAvatarPageRoute {
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.backHandlers.consume(9); }

  build() {
    Stack() {
      WikiAvatarPage({ embeddedBack: this.backHandlers })
    }.width('100%').height('100%')
  }
}
