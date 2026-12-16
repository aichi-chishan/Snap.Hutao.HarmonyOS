/**
 * MetaIcon.ets
 * 元数据图标（优先级：远端更新图标 → 直接图片源(URL/file://) → rawfile 沙盒缓存 → 静态 CDN 按需缓存）。
 * 类别：AvatarIcon / EquipIcon / MonsterIcon / Skill / Talent / ItemIcon / AchievementIcon / IconElement。
 *
 * 注意：本项目构建下 $rawfile 动态模板路径不可用（见 NavIcon.ets 注释），
 * 因此 rawfile 图标通过 resourceManager.getRawFileContent 读入后落盘 cacheDir/rawicons/，
 * Image 以 file:// 引用；同一图标进程内缓存，避免重复读包。
 */
import { MediaCacheState } from '../data/local/MediaCacheState';
import { BundledIconCache } from '../data/local/BundledIconCache';
import { CachedImageProbe } from '../data/local/CachedImageProbe';
import { fileUri } from '@kit.CoreFileKit';
import { StandardIconService } from '../data/remote/StandardIconService';
import { DownloadLibraryService } from '../service/DownloadLibraryService';
import { GameDataService } from '../service/GameDataService';
import { Logger } from '../common/Logger';

const META_TAG: string = 'MetaIcon';

/** One immutable native Image request; source equality alone cannot identify retries. */
export class MetaIconFrame {
  readonly id: number;
  readonly token: number;
  readonly source: string;
  readonly size: number;
  readonly circular: boolean;

  constructor(id: number, token: number, source: string, size: number, circular: boolean) {
    this.id = id;
    this.token = token;
    this.source = source;
    this.size = size;
    this.circular = circular;
  }
}

/** One resolver per mounted image owner. Reusable cells own the native Image without a child component. */
export class MetaIconSource {
  private preview: string = '';
  private failedPreview: string = '';
  private previewOnly: boolean;
  private detailRevision: number = 0;
  private usingUpdate: boolean = false;
  private mediaGeneration: number = 0;
  private category: string = '';
  private name: string = '';
  private iconSize: number = 32;
  private circular: boolean = false;
  private remoteFallback: boolean = false;
  private nextFrameId: number = 0;
  private resolveToken: number = 0;
  private attached: boolean = false;
  private publish: (frames: MetaIconFrame[]) => void;
  src: string = '';

  constructor(publish: (frames: MetaIconFrame[]) => void, previewOnly: boolean = false) {
    this.publish = publish;
    this.previewOnly = previewOnly;
  }

  attach(category: string, name: string, size: number, circular: boolean, remote: boolean, previewOnly?: boolean): void {
    this.previewOnly = previewOnly ?? this.previewOnly;
    this.attached = true;
    this.iconSize = size;
    this.circular = circular;
    this.change(category, name, remote);
  }

  detach(): void {
    this.attached = false;
    this.resolveToken++;
  }

  change(category: string, name: string, remote: boolean): void {
    this.category = category;
    this.name = name;
    this.remoteFallback = remote;
    this.resolve();
  }

  private wantsDetail(): boolean { return !this.previewOnly && this.iconSize >= 48; }

  resize(size: number, circular: boolean, previewOnly?: boolean): void {
    const preview: boolean = previewOnly ?? this.previewOnly;
    if (size === this.iconSize && circular === this.circular && preview === this.previewOnly) { return; }
    const wasDetail: boolean = this.wantsDetail();
    this.previewOnly = preview;
    this.iconSize = size;
    this.circular = circular;
    if (!this.attached) { return; }
    const detail: boolean = this.wantsDetail();
    // A failed preview leaves no visible frame, but shrinking must still retire its pending original.
    if (detail !== wasDetail) { this.detailRevision++; }
    if (this.src) { this.publishSource(!detail && this.preview.length > 0 ? this.preview : this.src); }
    const canUpgrade: boolean = this.preview.length > 0 || (this.failedPreview.length > 0 && !this.src);
    if (detail && !wasDetail && canUpgrade) {
      this.loadOriginal(this.resolveToken).catch((): void => { Logger.warn(META_TAG, 'original unavailable'); });
    }
  }

  private async loadOriginal(token: number): Promise<void> {
    const revision: number = this.detailRevision;
    const generation: number = this.mediaGeneration;
    // The original belongs to the detail request, independent of whether its preview can decode.
    const wanted = (): boolean => this.attached && token === this.resolveToken && revision === this.detailRevision &&
      this.wantsDetail() && MediaCacheState.isCurrent(generation);
    if (!wanted()) { return; }
    const original: string = await DownloadLibraryService.getInstance().image(this.category, this.name, wanted);
    if (original && original !== this.failedPreview && wanted()) { this.publishSource(original); }
  }

  private publishSource(source: string): void {
    this.src = source;
    this.publish(source.length > 0 ? [new MetaIconFrame(++this.nextFrameId, this.resolveToken,
      source, this.iconSize, this.circular)] : []);
  }

  onImageError(frame: MetaIconFrame): void {
    if (!this.attached || frame.token !== this.resolveToken || !this.src || this.nextFrameId !== frame.id) { return; }
    this.publishSource('');
    if (!MediaCacheState.isCurrent(this.mediaGeneration)) {
      this.preview = '';
      this.failedPreview = '';
      this.usingUpdate = false;
      return;
    }
    // 热更新资源只回退一次。直接 URI 不参与缓存恢复，受管图标在下次解析时校验。
    if (this.preview && this.preview !== frame.source) {
      this.publishSource(this.preview);
    } else if (this.usingUpdate) {
      this.usingUpdate = false;
      this.resolveBundled(frame.token);
    } else if (/^[A-Za-z0-9_-]+$/.test(this.name)) {
      if (this.preview === frame.source) { this.failedPreview = frame.source; }
      this.preview = '';
      CachedImageProbe.report(frame.source);
    }
  }

  private resolve(): void {
    if (!this.attached) { return; }
    const token: number = ++this.resolveToken;
    this.mediaGeneration = MediaCacheState.generation();
    this.usingUpdate = false;
    this.preview = '';
    this.failedPreview = '';
    this.publishSource('');
    if (this.name.length === 0) {
      return;
    }
    if (this.name.startsWith('https://') || this.name.startsWith('http://') || this.name.startsWith('file://')) {
      this.publishSource(this.name);
      return;
    }
    // Metadata names are path segments, never arbitrary relative filesystem paths.
    if (!/^[A-Za-z0-9_-]+$/.test(this.category) || !/^[A-Za-z0-9_-]+$/.test(this.name)) { return; }
    // 1) 远端更新图标优先（GitHub 数据更新后即用新版，未下载时不命中）
    try {
      const remote: string = GameDataService.getInstance().readIcon(this.category, this.name);
      if (remote.length > 0) {
        this.usingUpdate = true;
        this.publishSource(remote);
        return;
      }
    } catch (e) {
      Logger.warn(META_TAG, 'updated icon lookup failed');
    }
    this.resolveBundled(token);
  }

  private resolveBundled(token: number): void {
    const generation: number = this.mediaGeneration;
    if (!MediaCacheState.isCurrent(generation)) { return; }
    this.loadRawfileCached(this.category, this.name, token, generation).catch((): void => {
      if (this.attached && this.resolveToken === token && MediaCacheState.isCurrent(generation)) {
        Logger.warn(META_TAG, 'icon resolution failed');
      }
    });
  }

  private async loadRawfileCached(category: string, name: string, token: number, generation: number): Promise<void> {
    const current = (): boolean => this.attached && token === this.resolveToken && MediaCacheState.isCurrent(generation);
    const path: string = await BundledIconCache.resolve(category, name, current);
    if (!current()) { return; }
    if (path.length > 0) {
      this.preview = fileUri.getUriFromPath(path);
      this.publishSource(this.preview);
      if (this.wantsDetail()) { await this.loadOriginal(token); }
    } else if (this.remoteFallback) {
      await this.tryRemote(category, name, current);
    }
  }

  /** Raw assets absent from the package may use a static CDN when the caller enables it. */
  private async tryRemote(category: string, name: string, owner: () => boolean): Promise<void> {
    const library: DownloadLibraryService = DownloadLibraryService.getInstance();
    const listed: boolean | undefined = await library.isListed(category, name);
    const current = (): boolean => owner() && this.remoteFallback;
    if (!current()) { return; }
    if (listed !== false) {
      const uri: string = await library.image(category, name, current, this.wantsDetail());
      if (current() && uri) { this.publishSource(uri); }
      return;
    }
    const found: string = await StandardIconService.ensure(category, name);
    if (!current()) { return; }
    if (found.length > 0) {
      this.publishSource(fileUri.getUriFromPath(found));
    }
  }
}

export interface InlineIconOptions {
  frames: MetaIconFrame[];
  source: MetaIconSource;
  size: number;
  passive?: boolean;
}

@Builder
export function InlineMetaIcon($$: InlineIconOptions) {
  if ($$.frames.length > 0) {
    ForEach($$.frames, (frame: MetaIconFrame) => {
      Image(frame.source)
        .width(frame.size)
        .height(frame.size)
        .objectFit(frame.circular ? ImageFit.Cover : ImageFit.Contain)
        .borderRadius(frame.circular ? frame.size / 2 : 0)
        .autoResize(true)
        .draggable(false)
        .copyOption(!$$.passive && frame.source.startsWith('file://') ? CopyOptions.LocalDevice : CopyOptions.None)
        .hitTestBehavior($$.passive ? HitTestMode.None : HitTestMode.Default)
        .onError(() => { $$.source.onImageError(frame); })
    }, (frame: MetaIconFrame) => ($$.passive ? `passive_${frame.id}` : `${frame.id}`))
  } else {
    Column()
      .width($$.size)
      .height($$.size)
      .borderRadius($$.size / 6)
      .backgroundColor($r('app.color.icon_placeholder'))
  }
}

@Component
export struct MetaIcon {
  /** 图标类别目录 */
  @Prop @Watch('onMetaChanged') category: string = 'ItemIcon';
  /** 图标名（不含扩展名，如 UI_AvatarIcon_Ayaka）；也兼容 http/file:// 完整源 */
  @Prop @Watch('onMetaChanged') name: string = '';
  /** 显示尺寸（vp） */
  @Prop @Watch('onRenderChanged') iconSize: number = 32;
  /** true 时按圆形裁剪（头像场景，objectFit Cover） */
  @Prop @Watch('onRenderChanged') circular: boolean = false;
  /** 列表和战绩阵容在大尺寸下仍只显示本地预览，避免滚动触发原图下载。 */
  @Prop @Watch('onRenderChanged') previewOnly: boolean = false;
  /** Decorative image inside an action. Native image-copy gestures would consume a tap at the center. */
  @Prop passive: boolean = false;
  /** true 时随包资源缺失可使用静态 CDN。 */
  @Prop @Watch('onMetaChanged') remoteFallback: boolean = false;
  /** Static placeholder selected by the caller. Keep native image gestures off decorative symbols. */
  fallbackSymbol: Resource | undefined = undefined;
  fallbackBottom: number = 0;
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; });

  aboutToAppear(): void { this.source.attach(this.category, this.name, this.iconSize, this.circular, this.remoteFallback, this.previewOnly); }
  aboutToDisappear(): void { this.source.detach(); }
  onMetaChanged(): void { this.source.change(this.category, this.name, this.remoteFallback); }
  onRenderChanged(): void { this.source.resize(this.iconSize, this.circular, this.previewOnly); }

  build() {
    if (this.frames.length === 0 && this.fallbackSymbol !== undefined) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(this.fallbackSymbol)
          .fontSize(Math.max(1, Math.floor((this.iconSize - this.fallbackBottom) * 0.74)))
          .fontColor([$r('app.color.text_secondary')])
      }.width(this.iconSize).height(this.iconSize)
        .padding({ bottom: this.fallbackBottom })
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no')
    } else {
      InlineMetaIcon({ frames: this.frames, source: this.source, size: this.iconSize, passive: this.passive })
    }
  }
}
