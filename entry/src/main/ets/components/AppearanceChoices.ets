import { InsetSurfaceModifier, MaterialLevel, MaterialMode, SelectMaterialModifier, UiSurface } from '../common/UiSurface';
import { LanguageChoiceViewModel } from '../viewmodel/LanguageChoiceViewModel';

@Component
export struct AppLanguageChoice {
  @Prop wide: boolean = false;
  @State private vm: LanguageChoiceViewModel = new LanguageChoiceViewModel();
  @StorageProp('helpLocaleVersion') @Watch('syncLocale') private localeVersion: number = 0;
  @StorageProp('materialMode') private materialModeNum: number = 0;
  @StorageProp('materialLevel') private materialLevelNum: number = -1;

  aboutToAppear(): void { this.syncLocale(); }
  private syncLocale(): void { this.vm.sync(); }

  private localeOptions(): SelectOption[] {
    return this.vm.languages.map((name: string): SelectOption => ({
      value: name ? name : $r('app.string.ui_language_system')
    }));
  }

  private selectLocale(index: number): void {
    if (!this.vm.select(index)) {
      try {
        this.getUIContext().getPromptAction().showToast({
          message: this.vm.failure(), systemMaterial: UiSurface.dialogMaterial(this.materialModeNum, this.materialLevelNum)
        });
      } catch (_) { /* The window may have closed. */ }
    }
  }

  @Builder
  localeSelect() {
    Select(this.localeOptions()).selected(this.vm.selected).value(this.localeOptions()[this.vm.selected].value)
      .width(this.wide ? 208 : '100%').constraintSize({ minHeight: 44 })
      .font({ size: 14 })
      .attributeModifier(new SelectMaterialModifier(this.materialModeNum, this.materialLevelNum))
      .accessibilityText($r('app.string.ui_section_language'))
      .onSelect((index: number) => this.selectLocale(index))
  }

  build() {
    Column({ space: 6 }) {
      if (this.wide) {
        Row({ space: 12 }) {
          Text($r('app.string.ui_section_language'))
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          this.localeSelect()
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .attributeModifier(new InsetSurfaceModifier())
      } else {
        Text($r('app.string.ui_section_language')).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 6, bottom: 2 })
        this.localeSelect()
      }
      if (this.vm.restartRequired) {
        Text($r('app.string.ui_language_restart_system')).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

/** Same live preview in setup and Settings. The app surface owns persistence and native fallback. */
@Component
export struct MaterialChoice {
  @State private stacked: boolean = true;
  @StorageProp('materialMode') private materialModeNum: number = 0;
  @StorageProp('materialLevel') private materialLevelNum: number = -1;

  @Builder
  materialModeChip(value: number, label: Resource, desc: Resource) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Column({ space: 4 }) {
        Text(label).fontSize(14).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
          .fontColor(this.materialModeNum === value ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
        Text(desc).fontSize(12).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
      }.width('100%')
    }
    .padding({ left: 8, right: 8, top: 10, bottom: 10 })
    .attributeModifier(new InsetSurfaceModifier(this.materialModeNum === value))
    .width(this.stacked ? '100%' : '49%').constraintSize({ minHeight: 64 })
    .margin({ top: this.stacked && value === 1 ? 8 : 0 })
    .hoverEffect(HoverEffect.Highlight).accessibilityGroup(true)
    .accessibilityText(label).accessibilityDescription(desc).accessibilitySelected(this.materialModeNum === value)
    .onClick(() => {
      if (this.materialModeNum !== value) {
        UiSurface.setMode(value === 1 ? MaterialMode.IMMERSIVE : MaterialMode.NORMAL);
      }
    })
  }

  @Builder
  materialLevelChip(value: number, label: Resource) {
    Button(label, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
      .fontSize(13)
      .fontColor(this.materialLevelNum === value ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
      .padding({ left: 12, right: 12, top: 6, bottom: 6 }).margin({ right: 6, bottom: 4 })
      .constraintSize({ minHeight: 44, minWidth: 48 })
      .attributeModifier(new InsetSurfaceModifier(this.materialLevelNum === value))
      .hoverEffect(HoverEffect.Highlight).accessibilitySelected(this.materialLevelNum === value)
      .onClick(() => { if (this.materialLevelNum !== value) { UiSurface.setLevel(value as MaterialLevel); } })
  }

  build() {
    Column({ space: 8 }) {
      Text($r('app.string.ui_section_material')).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 6, bottom: 2 })
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Stretch }) {
        this.materialModeChip(0, $r('app.string.ui_settings_normal_material'), $r('app.string.ui_material_frosted'))
        this.materialModeChip(1, $r('app.string.ui_settings_immersive_material'), $r('app.string.ui_material_system_glass'))
      }
      .width('100%')
      .onAreaChange((_old: Area, area: Area): void => {
        const width: number = Number(area.width);
        if (width > 0 && this.stacked !== (width < 400)) { this.stacked = width < 400; }
      })

      if (this.materialModeNum === 1) {
        Column({ space: 8 }) {
          Text($r('app.string.ui_settings_material_level'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            this.materialLevelChip(-1, $r('app.string.ui_language_system'))
            this.materialLevelChip(0, $r('app.string.ui_settings_page_option_reasoning_effort_low'))
            this.materialLevelChip(1, $r('app.string.ui_settings_page_option_reasoning_effort_medium'))
            this.materialLevelChip(2, $r('app.string.ui_settings_page_option_reasoning_effort_high'))
          }
          .width('100%')
        }
        .width('100%')
        .padding({ top: 4 })
      }
      Text($r('app.string.ui_settings_material_scope')).fontSize(12).fontColor($r('app.color.text_secondary'))
        .width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
