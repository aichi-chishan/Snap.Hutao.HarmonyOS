import { LengthMetrics } from '@kit.ArkUI';
import { AppButtonModifier, UiSurface } from '../common/UiSurface';
import { WikiTermSource } from '../model/WikiTerm';
import { WikiMetaService } from '../service/WikiMetaService';
import { WikiTermDocument, WikiTermPart, WikiTermTone, WikiTermViewModel } from '../viewmodel/WikiTermViewModel';

/** Underlined terms open a native sheet. The button row also exposes each unique term to keyboard and screen readers. */
@Component
export struct WikiTermDescription {
  @Prop @Watch('reset') source: WikiTermSource = new WikiTermSource();
  @Prop @Watch('reset') raw: string = '';
  @Prop wide: boolean = false;
  @Prop secondary: boolean = false;
  @Prop textSize: number = 14;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @State private vm: WikiTermViewModel = new WikiTermViewModel();
  @State @Watch('sheetChanged') private shown: boolean = false;
  private active: boolean = false;
  private visible: boolean = false;
  private detailScroll: Scroller = new Scroller();

  aboutToAppear(): void { this.active = true; this.reset(); }

  aboutToDisappear(): void {
    this.active = false;
    this.visible = false;
    this.shown = false;
    this.vm.close();
  }

  private reset(): void {
    if (!this.active) { return; }
    this.shown = false;
    this.vm.reset(this.source, this.raw);
    if (this.visible) { this.vm.enrich(); }
  }

  private sheetChanged(): void {
    if (!this.shown) {
      this.vm.close();
      if (this.active && this.visible) { this.vm.enrich(); }
    }
  }

  private reveal(visible: boolean): void {
    this.visible = visible;
    if (this.active && visible && !this.vm.failed) { this.vm.enrich(); }
  }

  private open(revision: number, key: string): void {
    if (!this.active || !this.vm.open(revision, key)) { return; }
    if (this.shown) { this.detailScroll.scrollEdge(Edge.Top); }
    this.shown = true;
    this.vm.enrich();
  }

  private back(): void {
    if (!this.active || !this.shown || !this.vm.hasBack()) { return; }
    this.vm.back();
    this.detailScroll.scrollEdge(Edge.Top);
    this.vm.enrich();
  }

  /** Hardware Back / Escape should follow the same history as the header's Back button. */
  private requestDismiss(action: DismissSheetAction): void {
    if (action.reason === DismissReason.PRESS_BACK && this.active && this.shown && this.vm.hasBack()) {
      this.back();
      return;
    }
    action.dismiss();
  }

  private toneColor(tone: WikiTermTone): Resource {
    switch (tone) {
      case WikiTermTone.Pyro: return $r('app.color.wiki_pyro_text');
      case WikiTermTone.Hydro: return $r('app.color.wiki_hydro_text');
      case WikiTermTone.Anemo: return $r('app.color.wiki_anemo_text');
      case WikiTermTone.Electro: return $r('app.color.wiki_electro_text');
      case WikiTermTone.Dendro: return $r('app.color.wiki_dendro_text');
      case WikiTermTone.Cryo: return $r('app.color.wiki_cryo_text');
      case WikiTermTone.Geo: return $r('app.color.wiki_geo_text');
      case WikiTermTone.Emphasis: return $r('app.color.notice_text');
      // Unstyled links use the usual accent. Ordinary text inherits the paragraph color.
      default: return $r('app.color.app_primary_text');
    }
  }

  @Builder
  private article(doc: WikiTermDocument, sheet: boolean) {
    Text() {
      ForEach(doc.parts, (part: WikiTermPart) => {
        if (part.key.length > 0) {
          Span(part.text).fontColor(this.toneColor(part.tone)).fontWeight(FontWeight.Medium)
            .decoration({ type: TextDecorationType.Underline })
            .onClick((): void => this.open(doc.revision, part.key))
            .fontStyle(part.italic ? FontStyle.Italic : FontStyle.Normal)
        } else if (part.tone !== WikiTermTone.Plain) {
          Span(part.text).fontColor(this.toneColor(part.tone))
            .fontWeight(part.tone === WikiTermTone.Emphasis ? FontWeight.Bold : FontWeight.Medium)
            .fontStyle(part.italic ? FontStyle.Italic : FontStyle.Normal)
        } else {
          Span(part.text).fontStyle(part.italic ? FontStyle.Italic : FontStyle.Normal)
        }
      }, (_part: WikiTermPart, index: number): string => doc.revision + '_' + index)
    }.fontSize(sheet ? 15 : this.textSize).lineSpacing(LengthMetrics.fp(sheet ? 4 : 2))
      .fontColor(!sheet && this.secondary ? $r('app.color.text_secondary') : $r('app.color.text_primary'))
      .width('100%').copyOption(CopyOptions.LocalDevice)
    if (doc.links.length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(doc.links, (link: WikiTermPart) => {
          Button({ type: ButtonType.Normal }) {
            Text(link.text).fontSize(13).fontColor($r('app.color.app_primary_text')).textAlign(TextAlign.Center)
          }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .constraintSize({ minHeight: 44, maxWidth: '100%' }).padding({ top: 6, bottom: 6, left: 12, right: 12 })
            .margin({ right: 6, bottom: 6 }).hoverEffect(HoverEffect.Highlight).accessibilityText(link.text)
            .onClick((): void => this.open(doc.revision, link.key))
        }, (link: WikiTermPart): string => doc.revision + '_' + link.key)
      }.width('100%')
    }
  }

  @Builder
  private retry() {
    Row({ space: 8 }) {
      Text($r('app.string.wiki_data_error')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button($r('app.string.common_retry'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.vm.enrich(); })
    }.width('100%')
  }

  @Builder
  private explanation() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        if (this.vm.hasBack()) {
          Button($r('app.string.ui_plugin_setting_back_button'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => this.back())
        }
        Text(WikiMetaService.cleanText(this.vm.detail?.target.name ?? '')).layoutWeight(1)
          .fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
      }.width('100%').constraintSize({ minHeight: 44 }).padding({ right: 48 })
      Scroll(this.detailScroll) {
        Column({ space: 12 }) {
          if (this.vm.detail !== undefined) {
            ForEach([this.vm.detail], (doc: WikiTermDocument) => {
              this.article(doc, true)
            }, (doc: WikiTermDocument): string => 'detail_' + doc.revision)
          }
          if (this.vm.failed) { this.retry() }
        }.width('100%').padding({ bottom: 24 })
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }.width('100%').height('100%').padding({ top: 16, left: 20, right: 20 })
  }

  build() {
    Column({ space: 8 }) {
      ForEach([this.vm.root], (doc: WikiTermDocument) => {
        this.article(doc, false)
      }, (doc: WikiTermDocument): string => 'root_' + doc.revision)
      if (!this.shown && this.vm.failed) { this.retry() }
    }.width('100%').onVisibleAreaChange([0], (visible: boolean): void => this.reveal(visible))
      .bindSheet($$this.shown, this.explanation(), {
        preferType: this.wide ? SheetType.CENTER : SheetType.BOTTOM, width: this.wide ? 520 : undefined,
        height: this.wide ? '78%' : '76%', showClose: true, dragBar: true,
        onWillDismiss: (action: DismissSheetAction): void => this.requestDismiss(action),
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel)
      })
  }
}
