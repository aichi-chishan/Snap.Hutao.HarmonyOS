import { fileUri } from '@kit.CoreFileKit';
import { AppButtonModifier } from '../common/UiSurface';
import { CachedImageService } from '../service/CachedImageService';

class WishBannerFrame {
  readonly id: number;
  readonly source: string;
  readonly repaired: boolean;

  constructor(id: number, source: string, repaired: boolean) {
    this.id = id;
    this.source = source;
    this.repaired = repaired;
  }
}

/** Only visible rows request images. An error or a cache clear never hides the pool's text. */
@Component
export struct WishBannerImage {
  @Prop @Watch('sourceChanged') url: string = '';
  @Prop compact: boolean = false;
  @Prop cacheOnly: boolean = false;
  @StorageProp('isDarkMode') isDark: boolean = false;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('mediaCacheVersion') @Watch('cacheCleared') cacheVersion: number = 0;
  @State private frames: WishBannerFrame[] = [];
  @State private failed: boolean = false;
  @State private loading: boolean = false;
  private attached: boolean = false;
  private visible: boolean = false;
  private sequence: number = 0;

  aboutToAppear(): void { this.attached = true; this.sourceChanged(); }
  aboutToDisappear(): void { this.attached = false; this.visible = false; this.sequence++; }

  private sourceChanged(): void {
    this.sequence++;
    this.frames = [];
    this.failed = false;
    this.loading = false;
    if (this.attached && this.visible) { this.load(false); }
  }

  private cacheCleared(): void {
    this.sequence++;
    this.frames = [];
    this.loading = false;
    this.failed = true;
  }

  private updateVisibleArea(ratio: number): void {
    if (!this.attached || this.visible === (ratio > 0)) { return; }
    this.visible = ratio > 0;
    if (!this.visible) {
      this.sequence++;
      this.loading = false;
    } else if (this.frames.length === 0 && !this.failed) {
      this.load(false);
    }
  }

  private async load(repair: boolean): Promise<void> {
    if (!this.attached || !this.visible || this.loading || !this.url) { return; }
    const id: number = ++this.sequence;
    const url: string = this.url;
    const wanted = (): boolean => this.attached && this.visible && id === this.sequence && url === this.url;
    this.loading = true;
    this.failed = false;
    try {
      const path: string = await CachedImageService.fetchToCache(url, wanted, this.cacheOnly && !repair, repair);
      if (wanted() && path.length > 0) {
        this.frames = [new WishBannerFrame(id, fileUri.getUriFromPath(path), repair)];
      }
    } catch (_) {
      // A picker or media cache path must never be shown in a UI error.
    } finally {
      if (wanted()) {
        this.loading = false;
        this.failed = this.frames.length === 0;
      }
    }
  }

  private decodeFailed(frame: WishBannerFrame): void {
    if (!this.attached || this.frames[0]?.id !== frame.id) { return; }
    this.frames = [];
    if (this.visible && !frame.repaired && !this.cacheOnly) { this.load(true); }
    else { this.failed = true; }
  }

  build() {
    Stack() {
      if (this.frames.length > 0) {
        ForEach(this.frames, (frame: WishBannerFrame) => {
          Image(frame.source).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
            .copyOption(CopyOptions.LocalDevice)
            .onError((): void => this.decodeFailed(frame))
        }, (frame: WishBannerFrame): string => String(frame.id))
        if (this.isDark) {
          Column().width('100%').height('100%').backgroundColor($r('app.color.wallpaper_mask'))
            .hitTestBehavior(HitTestMode.None)
        }
      } else if (this.failed) {
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .constraintSize({ minHeight: 44 }).accessibilityDescription('重新加载祈愿横幅')
          .onClick((): void => { this.load(true); })
      } else if (this.loading) {
        LoadingProgress().width(24).height(24).color($r('app.color.app_primary'))
      }
    }
    .width('100%').aspectRatio(1080 / 533)
    .constraintSize({ minHeight: this.compact ? 118 : 44, maxHeight: this.compact ? 118 : 260 })
    .borderRadius(8).clip(true)
    .onVisibleAreaChange([0, 1], (_visible: boolean, ratio: number): void => this.updateVisibleArea(ratio))
  }
}
