import { AppNameCardService } from '../service/AppNameCardService';
import { NameCardPictureService } from '../service/NameCardPictureService';
import { DownloadLibraryService } from '../service/DownloadLibraryService';

class NameCardOriginal {
  readonly uri: string;
  readonly token: number;

  readonly updated: boolean;

  constructor(uri: string, token: number, updated: boolean = false) {
    this.updated = updated;
    this.uri = uri;
    this.token = token;
  }
}

/** Use a packaged preview only when present. The current game-data snapshot precedes managed originals. */
@Component
export struct NameCardImage {
  @Prop @Watch('pictureChanged') picture: string = '';
  @Prop bannerHeight: Length | undefined = undefined;
  @Prop decorative: boolean = false;
  @StorageProp('appForeground') @Watch('syncOriginal') foreground: boolean = true;
  @State private sources: NameCardOriginal[] = [];
  @State private preview: boolean = false;
  private request: number = 0;
  private mounted: boolean = false;
  private visible: boolean = false;

  aboutToAppear(): void { this.mounted = true; this.pictureChanged(); }
  aboutToDisappear(): void { this.mounted = false; this.visible = false; this.request++; }

  private pictureChanged(): void {
    this.preview = NameCardPictureService.hasPreview(this.picture);
    this.sources = [];
    this.syncOriginal();
  }

  private setVisible(visible: boolean): void {
    if (!this.mounted || this.visible === visible) { return; }
    this.visible = visible;
    this.syncOriginal();
  }

  private syncOriginal(): void { this.loadSource(true); }

  private async loadSource(preferUpdate: boolean): Promise<void> {
    const token: number = ++this.request;
    const name: string = this.picture;
    if (!this.mounted || !this.visible || !this.foreground || !name || this.sources.length) { return; }
    const current = (): boolean => this.mounted && this.visible && this.foreground &&
      this.request === token && this.picture === name;
    const updated: string = preferUpdate ? AppNameCardService.updated(name) : '';
    if (updated) {
      this.sources = [new NameCardOriginal(updated, token, true)];
      return;
    }
    if (!this.preview) { return; }
    try {
      const uri: string = await DownloadLibraryService.getInstance().image('NameCardPic', name, current);
      if (current() && uri) { this.sources = [new NameCardOriginal(uri, token)]; }
    } catch (_) { /* The preview remains readable. A future visit may retry. */ }
  }

  private decodeFailed(original: NameCardOriginal): void {
    if (!this.mounted || this.sources[0]?.token !== original.token) { return; }
    this.sources = [];
    if (original.updated) { this.loadSource(false); }
  }

  build() {
    Stack() {
      if (this.preview) {
        Image($rawfile(`icons/NameCardPic/${this.picture}.png`))
          .width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
          .accessibilityLevel(this.decorative ? 'no' : 'auto')
          .copyOption(this.decorative ? CopyOptions.None : CopyOptions.LocalDevice)
      }
      ForEach(this.sources, (original: NameCardOriginal) => {
        Image(original.uri).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
          .position({ x: 0, y: 0 }).accessibilityLevel('no')
          .copyOption(this.decorative ? CopyOptions.None : CopyOptions.LocalDevice)
          .onError((): void => { this.decodeFailed(original); })
      }, (original: NameCardOriginal): string => String(original.token))
    }.width('100%').height(this.bannerHeight).aspectRatio(this.bannerHeight === undefined ? 2.1 : undefined).clip(true)
      .onVisibleAreaChange([0], (shown: boolean): void => this.setVisible(shown))
  }
}
