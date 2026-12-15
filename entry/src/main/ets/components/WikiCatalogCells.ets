import { InlineMetaIcon, MetaIconFrame, MetaIconSource } from './MetaIcon';
import { AppButtonModifier, InsetSurfaceModifier } from '../common/UiSurface';

/** Browsing a catalog uses bundled previews even for 48–56 vp tiles. Only detail views request originals. */
@Reusable
@Component
export struct WikiCatalogTile {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop label: string = '';
  @Prop category: string = '';
  @Prop @Watch('changeIcon') icon: string = '';
  @Prop iconSize: number = 40;
  @Prop selected: boolean = false;
  onChoose: () => void = (): void => {};
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; }, true);

  aboutToAppear(): void { this.source.attach(this.category, this.icon, this.iconSize, false, false); }
  aboutToDisappear(): void { this.source.detach(); }
  aboutToRecycle(): void { this.source.detach(); }
  private changeIcon(): void { this.source.change(this.category, this.icon, false); }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.label = params['label'] as string;
    this.category = params['category'] as string;
    this.icon = params['icon'] as string;
    this.iconSize = params['iconSize'] as number;
    this.selected = params['selected'] === true;
    this.onChoose = params['onChoose'] as () => void;
    this.source.attach(this.category, this.icon, this.iconSize, false, false);
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 4 }) {
        InlineMetaIcon({ frames: this.frames, source: this.source, size: this.iconSize, passive: true })
        Text(this.label).fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.text_primary'))
      }.width('100%')
    }
    .attributeModifier(new AppButtonModifier(this.mode, this.level))
    .height(this.iconSize === 56 ? 98 : 84).padding(6)
    .width('100%').borderRadius(8)
    .backgroundColor(this.selected ? $r('app.color.app_primary_bg') : Color.Transparent)
    .border({ width: this.selected ? 1.5 : 0.5, radius: 8,
      color: this.selected ? $r('app.color.app_primary') : $r('app.color.inset_stroke') })
    .accessibilityText(this.label).accessibilityGroup(true).accessibilitySelected(this.selected)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.onChoose())
  }
}

/** Native list buttons preserve focus, hover and keyboard activation when reused. */
@Reusable
@Component
export struct WikiCatalogRow {
  @Prop label: string = '';
  @Prop category: string = '';
  @Prop @Watch('changeIcon') icon: string = '';
  @Prop iconSize: number = 40;
  @Prop selected: boolean = false;
  @Prop compact: boolean = false;
  onChoose: () => void = (): void => {};
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; }, true);

  aboutToAppear(): void { this.source.attach(this.category, this.icon, this.iconSize, false, false); }
  aboutToDisappear(): void { this.source.detach(); }
  aboutToRecycle(): void { this.source.detach(); }
  private changeIcon(): void { this.source.change(this.category, this.icon, false); }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.label = params['label'] as string;
    this.category = params['category'] as string;
    this.icon = params['icon'] as string;
    this.iconSize = params['iconSize'] as number;
    this.selected = params['selected'] === true;
    this.compact = params['compact'] === true;
    this.onChoose = params['onChoose'] as () => void;
    this.source.attach(this.category, this.icon, this.iconSize, false, false);
  }

  build() {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 10 }) {
        if (!this.compact || this.icon.length > 0) {
          InlineMetaIcon({ frames: this.frames, source: this.source, size: this.iconSize, passive: true })
        }
        Text(this.label).fontSize(this.compact ? 13 : 14).fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.text_primary')).maxLines(this.compact ? 1 : 2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }.width('100%')
    }
    .constraintSize({ minHeight: this.compact ? 44 : 56 }).padding({ left: 10, right: 8, top: 6, bottom: 6 })
    .width('100%').borderRadius(8)
    .backgroundColor(this.selected ? $r('app.color.app_primary_bg') : Color.Transparent)
    .border({ width: this.selected ? 1.5 : 0.5, radius: 8,
      color: this.selected ? $r('app.color.app_primary') : $r('app.color.inset_stroke') })
    .accessibilityText(this.label).accessibilityGroup(true).accessibilitySelected(this.selected)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.onChoose())
  }
}

/** Variable-height rows carry no selection or layout state between articles. */
@Reusable
@Component
export struct WikiTextRow {
  @Prop heading: string = '';
  @Prop bodyText: string = '';

  aboutToReuse(params: Record<string, ESObject>): void {
    this.heading = params['heading'] as string;
    this.bodyText = params['bodyText'] as string;
  }

  build() {
    Column({ space: 6 }) {
      Text(this.heading).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Text(this.bodyText).fontSize(14).lineHeight(22).fontColor($r('app.color.text_secondary'))
        .width('100%').copyOption(CopyOptions.LocalDevice)
    }.width('100%').padding(12).attributeModifier(new InsetSurfaceModifier())
  }
}
