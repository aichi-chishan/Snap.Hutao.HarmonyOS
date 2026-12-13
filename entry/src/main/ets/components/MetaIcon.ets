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
import { GameDataService } from '../service/GameDataService';
import { Logger } from '../common/Logger';

const META_TAG: string = 'MetaIcon';

/** One immutable native Image request; source equality alone cannot identify retries. */
class MetaIconFrame {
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

@Component
export struct MetaIcon {
  private usingUpdate: boolean = false;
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
  /** 当前图源 */
  @State src: string = '';
  @State private frames: MetaIconFrame[] = [];
  private nextFrameId: number = 0;
  /** 异步解析令牌：name/category 变化后丢弃过期结果 */
  private resolveToken: number = 0;

  private attached: boolean = false;

  aboutToAppear(): void {
    this.attached = true;
    this.resolve();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.resolveToken++;
  }

  /** @Prop 变化（切换角色/物品）时重新解析图源 */
  onMetaChanged(): void {
    this.resolve();
  }

  /** Resizing/reclipping owns a fresh Image node without rereading or downloading its source. */
  onRenderChanged(): void {
    if (this.attached) { this.publishSource(this.src); }
  }

  private publishSource(source: string): void {
    this.src = source;
    this.frames = source.length > 0 ? [new MetaIconFrame(++this.nextFrameId, this.resolveToken,
      source, this.iconSize, this.circular)] : [];
  }

  private onImageError(frame: MetaIconFrame): void {
    if (!this.attached || frame.token !== this.resolveToken || this.frames.length !== 1 ||
      this.frames[0].id !== frame.id) { return; }
    this.publishSource('');
    // 热更新资源只回退一次。直接 URI 不参与缓存恢复，受管图标在下次解析时校验。
    if (this.usingUpdate) {
      this.usingUpdate = false;
      this.resolveBundled(frame.token);
    } else if (/^[A-Za-z0-9_-]+$/.test(this.name)) {
      CachedImageProbe.report(frame.source);
    }
  }

  resolve(): void {
    if (!this.attached) { return; }
    const token: number = ++this.resolveToken;
    this.usingUpdate = false;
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
      Logger.warn(META_TAG, `readIcon fail: ${(e as Error).message}`);
    }
    this.resolveBundled(token);
  }

  private resolveBundled(token: number): void {
    this.loadRawfileCached(this.category, this.name, token).catch((e: Error) => {
      Logger.error(META_TAG, `loadRawfileCached rejected: ${e.message}`);
    });
  }

  private async loadRawfileCached(category: string, name: string, token: number): Promise<void> {
    const current = (): boolean => this.attached && token === this.resolveToken;
    const path: string = await BundledIconCache.resolve(category, name, current);
    if (!current()) { return; }
    if (path.length > 0) {
      this.publishSource(fileUri.getUriFromPath(path));
    } else if (this.remoteFallback) {
      await this.tryRemote(category, name, token);
    }
  }

  /** Raw assets absent from the package may use a static CDN when the caller enables it. */
  private async tryRemote(category: string, name: string, token: number): Promise<void> {
    const found: string = await StandardIconService.ensure(category, name);
    if (!this.attached || token !== this.resolveToken || !this.remoteFallback) { return; }
    if (found.length > 0) {
      this.publishSource(fileUri.getUriFromPath(found));
    }
  }

  build() {
    if (this.name.length > 0 && this.src !== '') {
      ForEach(this.frames, (frame: MetaIconFrame) => {
        Image(frame.source)
          .width(frame.size)
          .height(frame.size)
          .objectFit(frame.circular ? ImageFit.Cover : ImageFit.Contain)
          .borderRadius(frame.circular ? frame.size / 2 : 0)
          // ArkUI derives the decode size from layout/density and fit, preserving non-square sources.
          .autoResize(true)
          .draggable(false)
          .copyOption(frame.source.startsWith('file://') ? CopyOptions.LocalDevice : CopyOptions.None)
          .onError(() => { this.onImageError(frame); })
      }, (frame: MetaIconFrame) => `${frame.id}`)
    } else {
      // 缺图/加载中：中性半透明底板（勿用 page_background——深色主题下即纯黑，看起来像黑块）
      Column()
        .width(this.iconSize)
        .height(this.iconSize)
        .borderRadius(this.iconSize / 6)
        .backgroundColor($r('app.color.icon_placeholder'))
    }
  }
}
