import { AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier } from '../common/UiSurface';
import { DailyCardOptionsViewModel, DailyCardSaveResult } from '../viewmodel/DailyCardOptionsViewModel';

/** Content is a draft shared by the two tabs until Save is pressed. */
@Component
export struct DailyCardContentSettings {
  @ObjectLink vm: DailyCardOptionsViewModel;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  private readonly metrics: string[] = ['expedition', 'coin', 'weekly', 'transformer', 'none'];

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
      else { this.vm.defaults(); }
    })
  }

  build() {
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
