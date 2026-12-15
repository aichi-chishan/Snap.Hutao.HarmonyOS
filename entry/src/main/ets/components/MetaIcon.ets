/**
 * MetaIcon.ets
 * 元数据图标（优先级：远端更新图标 → 直接图片源(URL/file://) → rawfile 沙盒缓存 → 静态 CDN 按需缓存）。
 * 类别：AvatarIcon / EquipIcon / MonsterIcon / Skill / Talent / ItemIcon / AchievementIcon / IconElement。
 *
 * 注意：本项目构建下 $rawfile 动态模板路径不可用（见 NavIcon.ets 注释），
 * 因此 rawfile 图标通过 resourceManager.getRawFileContent 读入后落盘 cacheDir/rawicons/，
 * Image 以 file:// 引用；同一图标进程内缓存，避免重复读包。
 */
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
  private usingUpdate: boolean = false;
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

  constructor(publish: (frames: MetaIconFrame[]) => void) { this.publish = publish; }

  attach(category: string, name: string, size: number, circular: boolean, remote: boolean): void {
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

  resize(size: number, circular: boolean): void {
    this.iconSize = size;
    this.circular = circular;
    if (this.attached) { this.publishSource(this.src); }
  }

  private publishSource(source: string): void {
    this.src = source;
    this.publish(source.length > 0 ? [new MetaIconFrame(++this.nextFrameId, this.resolveToken,
      source, this.iconSize, this.circular)] : []);
  }

  onImageError(frame: MetaIconFrame): void {
    if (!this.attached || frame.token !== this.resolveToken || !this.src || this.nextFrameId !== frame.id) { return; }
    this.publishSource('');
    // 热更新资源只回退一次。直接 URI 不参与缓存恢复，受管图标在下次解析时校验。
    if (this.preview.length > 0) {
      this.publishSource(this.preview);
      this.preview = '';
    } else if (this.usingUpdate) {
      this.usingUpdate = false;
      this.resolveBundled(frame.token);
    } else if (/^[A-Za-z0-9_-]+$/.test(this.name)) {
      CachedImageProbe.report(frame.source);
    }
  }

  private resolve(): void {
    if (!this.attached) { return; }
    const token: number = ++this.resolveToken;
    this.usingUpdate = false;
    this.preview = '';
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
    this.loadRawfileCached(this.category, this.name, token).catch(() => {
      Logger.error(META_TAG, 'icon resolution failed');
    });
  }

  private async loadRawfileCached(category: string, name: string, token: number): Promise<void> {
    const current = (): boolean => this.attached && token === this.resolveToken;
    const path: string = await BundledIconCache.resolve(category, name, current);
    if (!current()) { return; }
    if (path.length > 0) {
      const preview: string = fileUri.getUriFromPath(path);
      this.publishSource(preview);
      // Small inline cells never trigger a large transfer. Keep the visible preview while a detail image loads.
      if (this.iconSize < 48) { return; }
      const frame: number = this.nextFrameId;
      const wanted = (): boolean => current() && this.nextFrameId === frame && this.iconSize >= 48;
      const original: string = await DownloadLibraryService.getInstance().image(category, name, wanted);
      if (original && wanted()) {
        this.preview = preview;
        this.publishSource(original);
      }
    } else if (this.remoteFallback) {
      await this.tryRemote(category, name, token);
    }
  }

  /** Raw assets absent from the package may use a static CDN when the caller enables it. */
  private async tryRemote(category: string, name: string, token: number): Promise<void> {
    const library: DownloadLibraryService = DownloadLibraryService.getInstance();
    const listed: boolean = await library.isListed(category, name);
    const current = (): boolean => this.attached && token === this.resolveToken && this.remoteFallback;
    if (!current()) { return; }
    if (listed) {
      const uri: string = await library.image(category, name, current, this.iconSize >= 48);
      if (current() && uri) { this.publishSource(uri); }
      return;
    }
    const found: string = await StandardIconService.ensure(category, name);
    if (!this.attached || token !== this.resolveToken || !this.remoteFallback) { return; }
    if (found.length > 0) {
      this.publishSource(fileUri.getUriFromPath(found));
    }
  }
}

export interface InlineIconOptions {
  frames: MetaIconFrame[];
  source: MetaIconSource;
  size: number;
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
        .copyOption(frame.source.startsWith('file://') ? CopyOptions.LocalDevice : CopyOptions.None)
        .onError(() => { $$.source.onImageError(frame); })
    }, (frame: MetaIconFrame) => `${frame.id}`)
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
  /** true 时随包资源缺失可使用静态 CDN。 */
  @Prop @Watch('onMetaChanged') remoteFallback: boolean = false;
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; });

  aboutToAppear(): void { this.source.attach(this.category, this.name, this.iconSize, this.circular, this.remoteFallback); }
  aboutToDisappear(): void { this.source.detach(); }
  onMetaChanged(): void { this.source.change(this.category, this.name, this.remoteFallback); }
  onRenderChanged(): void { this.source.resize(this.iconSize, this.circular); }

  build() {
    InlineMetaIcon({ frames: this.frames, source: this.source, size: this.iconSize })
  }
}
