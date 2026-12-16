import { AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier } from '../common/UiSurface';
import { DailyCardArtControl, DailyCardOptionsViewModel, DailyCardSaveResult } from '../viewmodel/DailyCardOptionsViewModel';

/** Content is a draft shared by the two tabs until Save is pressed. */
@Component
export struct DailyCardContentSettings {
  @ObjectLink vm: DailyCardOptionsViewModel;
  @Prop artwork: boolean = false;
  @Prop @Watch('syncPicture') picture: string = '';
  @State private artSource: Resource | undefined = undefined;
  private loadedPicture: string = '';
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  private readonly metrics: string[] = ['expedition', 'coin', 'weekly', 'transformer', 'none'];

  aboutToAppear(): void { this.syncPicture(); }

  /** The picker supplies a verified bundled picture. Slider changes never open or replace the resource. */
  private syncPicture(): void {
    if (!this.artwork) { return; }
    const name: string = /^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(this.picture) ? this.picture : 'UI_NameCardPic_Hutao_P';
    if (this.loadedPicture === name) { return; }
    this.loadedPicture = name;
    this.artSource = $rawfile(`icons/NameCardPic/${name}.png`);
  }

  private artLabel(control: DailyCardArtControl): Resource {
    if (control === DailyCardArtControl.Visibility) { return $r('app.string.widget_options_visibility'); }
    if (control === DailyCardArtControl.Blur) { return $r('app.string.widget_options_blur'); }
    return $r('app.string.widget_options_scale');
  }

  private artNumber(control: DailyCardArtControl): string {
    return String(this.vm.artValue(control)) + (control === DailyCardArtControl.Blur ? '' : '%');
  }

  private metricName(key: string): Resource {
    switch (key) {
      case 'expedition': return $r('app.string.note_expeditions');
      case 'coin': return $r('app.string.note_currency');
      case 'weekly': return $r('app.string.widget_options_weekly');
      case 'transformer': return $r('app.string.note_transformer');
      default: return $r('app.string.widget_options_hidden');
    }
  }

  private feedback(): Resource {
    if (this.vm.saving) { return $r('app.string.widget_options_saving'); }
    switch (this.vm.result) {
      case DailyCardSaveResult.Updated: return $r('app.string.widget_options_saved');
      case DailyCardSaveResult.RefreshNeeded: return $r('app.string.widget_options_pending');
      case DailyCardSaveResult.Failed: return $r('app.string.widget_options_failed');
      default: return $r('app.string.widget_options_unsaved');
    }
  }

  @Builder
  metricChoices(first: boolean) {
    Column({ space: 8 }) {
      Text(first ? $r('app.string.widget_options_first') : $r('app.string.widget_options_second'))
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.metrics, (key: string) => {
          Button({ type: ButtonType.Normal }) {
            Text() {
              if (this.vm.metric(first) === key) { Span('✓ ') }
              Span(this.metricName(key))
            }.fontSize(13).textAlign(TextAlign.Center)
              .fontColor(this.vm.metric(first) === key ? $r('app.color.on_accent') : $r('app.color.text_primary'))
          }
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.vm.metric(first) === key))
          .constraintSize({ minHeight: 44, maxWidth: '100%' }).margin({ right: 6, bottom: 6 })
          .enabled(!this.vm.saving).hoverEffect(HoverEffect.Highlight)
          .accessibilityText(this.metricName(key)).accessibilitySelected(this.vm.metric(first) === key)
          .onClick((): void => { this.vm.choose(first, key); })
        }, (key: string): string => key)
      }.width('100%')
    }.width('100%')
  }

  @Builder
  displaySwitch(nickname: boolean) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(nickname ? $r('app.string.widget_options_nickname') : $r('app.string.widget_options_others'))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
        if (nickname) {
          Text($r('app.string.widget_options_numbered')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }
      }.layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: nickname ? this.vm.draft.showNickname : this.vm.draft.showExtras })
        .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .enabled(!this.vm.saving).hoverEffect(HoverEffect.Highlight)
        .accessibilityText(nickname ? $r('app.string.widget_options_nickname') : $r('app.string.widget_options_others'))
        .onChange((checked: boolean): void => { this.vm.toggle(nickname, checked); })
    }.width('100%').constraintSize({ minHeight: 44 })
  }

  @Builder
  action(save: boolean) {
    Button({ type: ButtonType.Normal }) {
      Text(save ? $r('app.string.ui_action_save') : $r('app.string.widget_options_defaults'))
        .fontSize(14).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .fontColor(save ? $r('app.color.on_accent') : $r('app.color.text_primary'))
    }
    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, save))
    .constraintSize({ minHeight: 44 }).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
    .enabled(!this.vm.saving && (!save || this.vm.changed()))
    .onClick((): void => {
      if (save) { this.vm.save(); }
      else { this.vm.defaults(this.artwork); }
    })
  }

  @Builder
  previewMetric(resin: boolean) {
    Column({ space: 5 }) {
      Text(resin ? $r('app.string.widget_resin') : $r('app.string.note_commissions'))
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(resin ? '128 / 200' : '3 / 4').fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
        .maxFontSize(20).minFontSize(12).maxLines(1).width('100%')
      Progress({ value: resin ? 64 : 75, total: 100, type: ProgressType.Linear })
        .width('100%').height(4).style({ strokeWidth: 4 })
        .color($r('app.color.app_primary')).backgroundColor($r('app.color.widget_track'))
    }.layoutWeight(1).padding(10).backgroundColor($r('app.color.widget_panel')).borderRadius(13)
  }

  @Builder
  preview() {
    Stack() {
      if (this.artSource !== undefined) {
        Image(this.artSource)
          .width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
          .scale({ x: this.vm.draft.artScale / 100, y: this.vm.draft.artScale / 100 })
          .blur(this.vm.draft.blurRadius)
      }
      Column().width('100%').height('100%').backgroundColor($r('app.color.widget_overlay'))
        .opacity(this.vm.overlayOpacity())
      Column() {
        Text($r('app.string.widget_options_preview')).fontColor($r('app.color.text_primary'))
          .fontSize(12).fontWeight(FontWeight.Medium).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 10, right: 10, top: 5, bottom: 5 }).borderRadius(12)
          .backgroundColor($r('app.color.widget_panel'))
        Blank()
        Row({ space: 8 }) {
          this.previewMetric(true)
          this.previewMetric(false)
        }.width('100%')
      }.width('100%').height('100%').padding(10).alignItems(HorizontalAlign.Start)
    }.width('100%').constraintSize({ maxWidth: 400 }).height(156).borderRadius(20).clip(true)
      .backgroundColor($r('app.color.widget_face')).accessibilityGroup(true)
      .accessibilityText($r('app.string.widget_options_preview'))
  }

  @Builder
  artSlider(control: DailyCardArtControl) {
    Column() {
      Row({ space: 8 }) {
        Text(this.artLabel(control)).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.artNumber(control)).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.app_primary_text'))
      }.width('100%')
      Slider({ value: this.vm.artValue(control), min: control === DailyCardArtControl.Scale ? 100 : 0,
        max: control === DailyCardArtControl.Scale ? 160 : (control === DailyCardArtControl.Blur ? 24 : 100), step: 1 })
        .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .width('100%').height(44).showTips(true).enabled(!this.vm.saving).hoverEffect(HoverEffect.Highlight)
        .selectedColor($r('app.color.app_primary')).trackColor($r('app.color.widget_track'))
        .accessibilityText(this.artLabel(control)).accessibilityDescription(this.artNumber(control))
        .onChange((value: number, _mode: SliderChangeMode): void => { this.vm.adjust(control, value); })
    }.width('100%')
  }

  @Builder
  artworkControls() {
    Column({ space: 10 }) {
      this.preview()
      Text($r('app.string.widget_options_art_note')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      Column({ space: 4 }) {
        this.artSlider(DailyCardArtControl.Visibility)
        this.artSlider(DailyCardArtControl.Blur)
        this.artSlider(DailyCardArtControl.Scale)
      }.width('100%').padding(12).borderRadius($r('app.float.card_radius'))
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
    }.width('100%')
  }

  @Builder
  contentControls() {
    Column({ space: 12 }) {
      Text($r('app.string.widget_options_scope')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      Column({ space: 8 }) {
        this.metricChoices(true)
        this.metricChoices(false)
        Text($r('app.string.widget_options_swap')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }.width('100%').padding(12).borderRadius($r('app.float.card_radius'))
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
      Column({ space: 8 }) {
        this.displaySwitch(true)
        Divider().color($r('app.color.divider'))
        this.displaySwitch(false)
      }.width('100%').padding(12).borderRadius($r('app.float.card_radius'))
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
    }.width('100%')
  }

  build() {
    Column({ space: 12 }) {
      if (this.artwork) { this.artworkControls() }
      else { this.contentControls() }
      if (this.vm.changed() || this.vm.saving || this.vm.result !== DailyCardSaveResult.Idle) {
        Text(this.feedback()).fontSize(13).width('100%')
          .fontColor(this.vm.result === DailyCardSaveResult.Failed && !this.vm.saving
            ? $r('app.color.danger_text') : $r('app.color.text_secondary'))
      }
      Row({ space: 8 }) {
        this.action(false)
        this.action(true)
      }.width('100%')
    }.width('100%')
  }
}
