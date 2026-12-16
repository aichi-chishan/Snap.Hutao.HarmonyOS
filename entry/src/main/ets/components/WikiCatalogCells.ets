import { InlineMetaIcon, MetaIconFrame, MetaIconSource } from './MetaIcon';
import { WikiItemQuality } from './WikiItemQuality';
import { AppButtonModifier, InsetSurfaceModifier, UiSurface } from '../common/UiSurface';

/** Take a snapshot of the callback when the menu opens. A recycled row must never retarget it. */
@Builder
function wikiPlanMenu(plan: () => void) {
  Menu() {
    MenuItem({ content: $r('app.string.ui_add_to_plan') })
      .hoverEffect(HoverEffect.Highlight).onClick(plan)
  }
}

/** Browsing a catalog uses bundled previews even for 48–56 vp tiles. Only detail views request originals. */
@Reusable
@Component
export struct WikiCatalogTile {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop label: string = '';
  @Prop quality: number = 0;
  @Prop @Watch('changeIcon') category: string = '';
  @Prop @Watch('changeIcon') icon: string = '';
  @Prop @Watch('resizeIcon') iconSize: number = 40;
  @Prop selected: boolean = false;
  onChoose: () => void = (): void => {};
  onPlan: (() => void) | undefined = undefined;
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; }, true);

  @State private binding: number = 0;
  private attached: boolean = false;

  aboutToAppear(): void { this.bind(); }
  aboutToDisappear(): void { this.attached = false; this.source.detach(); }
  aboutToRecycle(): void { this.attached = false; this.source.detach(); }
  private changeIcon(): void { this.source.change(this.category, this.icon, false); }
  private resizeIcon(): void { this.source.resize(this.iconSize, false); }

  private bind(): void {
    this.binding++;
    this.attached = true;
    this.source.attach(this.category, this.icon, this.iconSize, false, false);
  }

  private chooseAt(binding: number): () => void {
    return (): void => { if (this.attached && binding === this.binding) { this.onChoose(); } };
  }

  private planAt(binding: number): () => void {
    const plan: (() => void) | undefined = this.onPlan;
    return (): void => { if (this.attached && binding === this.binding) { plan?.(); } };
  }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.label = params['label'] as string;
    this.quality = (params['quality'] as number | undefined) ?? 0;
    this.category = params['category'] as string;
    this.icon = params['icon'] as string;
    this.iconSize = params['iconSize'] as number;
    this.selected = params['selected'] === true;
    this.onChoose = params['onChoose'] as () => void;
    this.onPlan = params['onPlan'] as (() => void) | undefined;
    this.bind();
  }

  @Builder
  private tileButton() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 4 }) {
        InlineMetaIcon({ frames: this.frames, source: this.source, size: this.iconSize, passive: true })
        Text(this.label).fontSize(13).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').textAlign(TextAlign.Center).minFontSize(11).maxFontSize(13)
          .fontColor($r('app.color.text_primary'))
        Text(WikiItemQuality.label(this.quality)).fontWeight(FontWeight.Medium)
          .fontColor(WikiItemQuality.ink(this.quality)).width('100%').textAlign(TextAlign.Center)
          .maxLines(2).minFontSize(11).maxFontSize(12).textOverflow({ overflow: TextOverflow.Ellipsis })
          .visibility(WikiItemQuality.known(this.quality) ? Visibility.Visible : Visibility.None)
      }.width('100%')
    }
    .attributeModifier(new AppButtonModifier(this.mode, this.level))
    .height(this.iconSize + (WikiItemQuality.known(this.quality) ? 82 : 52)).padding(6)
    .width('100%').borderRadius(8)
    .backgroundColor(this.selected ? $r('app.color.app_primary_bg') : Color.Transparent)
    .border({ width: this.selected ? 1.5 : 0.5, radius: 8,
      color: this.selected ? $r('app.color.app_primary') : $r('app.color.inset_stroke') })
    .accessibilityText(this.label).accessibilityGroup(true).accessibilitySelected(this.selected)
    .accessibilityDescription(WikiItemQuality.spoken(this.quality, this.getUIContext()))
    .hoverEffect(HoverEffect.Highlight)
    .bindTips(this.label, { systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) })
    .onClick(this.chooseAt(this.binding))
  }

  build() {
    if (this.binding > 0 && this.onPlan !== undefined) {
      Stack() { this.tileButton() }
        .width('100%')
        .bindContextMenuWithResponse((): void => { wikiPlanMenu(this.planAt(this.binding)); },
          { systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) })
    } else {
      this.tileButton()
    }
  }
}

/** Native list buttons preserve focus, hover and keyboard activation when reused. */
@Reusable
@Component
export struct WikiCatalogRow {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop label: string = '';
  @Prop @Watch('changeIcon') category: string = '';
  @Prop @Watch('changeIcon') icon: string = '';
  @Prop @Watch('resizeIcon') iconSize: number = 40;
  @Prop selected: boolean = false;
  @Prop compact: boolean = false;
  onChoose: () => void = (): void => {};
  onPlan: (() => void) | undefined = undefined;
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; }, true);

  @State private binding: number = 0;
  private attached: boolean = false;

  aboutToAppear(): void { this.bind(); }
  aboutToDisappear(): void { this.attached = false; this.source.detach(); }
  aboutToRecycle(): void { this.attached = false; this.source.detach(); }
  private changeIcon(): void { this.source.change(this.category, this.icon, false); }
  private resizeIcon(): void { this.source.resize(this.iconSize, false); }

  private bind(): void {
    this.binding++;
    this.attached = true;
    this.source.attach(this.category, this.icon, this.iconSize, false, false);
  }

  private chooseAt(binding: number): () => void {
    return (): void => { if (this.attached && binding === this.binding) { this.onChoose(); } };
  }

  private planAt(binding: number): () => void {
    const plan: (() => void) | undefined = this.onPlan;
    return (): void => { if (this.attached && binding === this.binding) { plan?.(); } };
  }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.label = params['label'] as string;
    this.category = params['category'] as string;
    this.icon = params['icon'] as string;
    this.iconSize = params['iconSize'] as number;
    this.selected = params['selected'] === true;
    this.compact = params['compact'] === true;
    this.onChoose = params['onChoose'] as () => void;
    this.onPlan = params['onPlan'] as (() => void) | undefined;
    this.bind();
  }

  @Builder
  private rowButton() {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: this.compact && !this.icon ? 0 : 10 }) {
        InlineMetaIcon({ frames: this.frames, source: this.source, size: this.compact && !this.icon ? 0 : this.iconSize, passive: true })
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
    .bindTips(this.label, { systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) })
    .onClick(this.chooseAt(this.binding))
  }

  build() {
    if (this.binding > 0 && this.onPlan !== undefined) {
      Stack() { this.rowButton() }
        .width('100%')
        .bindContextMenuWithResponse((): void => { wikiPlanMenu(this.planAt(this.binding)); },
          { systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) })
    } else {
      this.rowButton()
    }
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
