import { DownloadLibraryService } from '../service/DownloadLibraryService';

class NameCardOriginal {
  readonly uri: string;
  readonly token: number;

  constructor(uri: string, token: number) {
    this.uri = uri;
    this.token = token;
  }
}

/** Always render the packaged preview. Only a visible card asks for its verified original. */
@Component
export struct NameCardImage {
  @Prop @Watch('pictureChanged') picture: string = '';
  @Prop bannerHeight: Length | undefined = undefined;
  @Prop decorative: boolean = false;
  @StorageProp('appForeground') @Watch('syncOriginal') foreground: boolean = true;
  @State private sources: NameCardOriginal[] = [];
  private request: number = 0;
  private mounted: boolean = false;
  private visible: boolean = false;

  aboutToAppear(): void { this.mounted = true; this.pictureChanged(); }
  aboutToDisappear(): void { this.mounted = false; this.visible = false; this.request++; }

  private pictureChanged(): void {
    this.sources = [];
    this.syncOriginal();
  }

  private setVisible(visible: boolean): void {
    if (!this.mounted || this.visible === visible) { return; }
    this.visible = visible;
    this.syncOriginal();
  }

  private async syncOriginal(): Promise<void> {
    const token: number = ++this.request;
    const name: string = this.picture;
    if (!this.mounted || !this.visible || !this.foreground || !name || this.sources.length) { return; }
    const current = (): boolean => this.mounted && this.visible && this.foreground &&
      this.request === token && this.picture === name;
    try {
      const uri: string = await DownloadLibraryService.getInstance().image('NameCardPic', name, current);
      if (current() && uri) { this.sources = [new NameCardOriginal(uri, token)]; }
    } catch (_) { /* The preview remains readable. A future visit may retry. */ }
  }

  private decodeFailed(original: NameCardOriginal): void {
    if (this.mounted && this.sources[0]?.token === original.token) { this.sources = []; }
  }

  build() {
    Stack() {
      Image($rawfile(`icons/NameCardPic/${this.picture}.png`))
        .width('100%').height(this.bannerHeight).objectFit(ImageFit.Cover).draggable(false)
        .accessibilityLevel(this.decorative ? 'no' : 'auto')
        .copyOption(this.decorative ? CopyOptions.None : CopyOptions.LocalDevice)
      ForEach(this.sources, (original: NameCardOriginal) => {
        Image(original.uri).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
          .position({ x: 0, y: 0 }).accessibilityLevel('no')
          .copyOption(this.decorative ? CopyOptions.None : CopyOptions.LocalDevice)
          .onError((): void => { this.decodeFailed(original); })
      }, (original: NameCardOriginal): string => String(original.token))
    }.width('100%').height(this.bannerHeight).clip(true)
      .onVisibleAreaChange([0], (shown: boolean): void => this.setVisible(shown))
  }
}
