import { DownloadLibraryService } from '../service/DownloadLibraryService';

/** Render the packaged preview at once. A missing or removed original must not blank a name card. */
@Component
export struct NameCardImage {
  @Prop @Watch('load') picture: string = '';
  @Prop bannerHeight: Length | undefined = undefined;
  @Prop decorative: boolean = false;
  @State private sources: string[] = [];
  private request: number = 0;
  private mounted: boolean = false;

  aboutToAppear(): void { this.mounted = true; this.load(); }
  aboutToDisappear(): void { this.mounted = false; this.request++; }

  private async load(): Promise<void> {
    const token: number = ++this.request;
    const name: string = this.picture;
    this.sources = [];
    if (!this.mounted || !name) { return; }
    const current = (): boolean => this.mounted && this.request === token && this.picture === name;
    const uri: string = await DownloadLibraryService.getInstance().image('NameCardPic', name, current);
    if (current() && uri) { this.sources = [uri]; }
  }

  build() {
    Stack() {
      Image($rawfile(`icons/NameCardPic/${this.picture}.png`))
        .width('100%').height(this.bannerHeight).objectFit(ImageFit.Cover).draggable(false)
        .accessibilityLevel(this.decorative ? 'no' : 'auto')
        .copyOption(this.decorative ? CopyOptions.None : CopyOptions.LocalDevice)
      ForEach(this.sources, (uri: string) => {
        Image(uri).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
          .position({ x: 0, y: 0 }).accessibilityLevel('no')
          .copyOption(this.decorative ? CopyOptions.None : CopyOptions.LocalDevice)
          .onError((): void => { if (this.sources[0] === uri) { this.sources = []; } })
      }, (uri: string): string => uri)
    }.width('100%').height(this.bannerHeight).clip(true)
  }
}
