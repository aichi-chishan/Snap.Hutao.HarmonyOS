import { WikiLabel } from './WikiDisplay';
import { CardSurfaceModifier } from '../common/UiSurface';

@Component
export struct WikiFilterGroup {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop title: ResourceStr = '';
  @Prop options: string[] = [];
  @Prop selected: string[] = [];
  onChange: (selection: string[]) => void = () => {};

  private toggle(option: string): void {
    this.onChange(this.selected.includes(option)
      ? this.selected.filter((value: string): boolean => value !== option)
      : this.selected.concat(option));
  }

  build() {
    Column({ space: 6 }) {
      Text(this.title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.options, (option: string) => {
          Button(WikiLabel.display(option), { type: ButtonType.Normal }).height(44).fontSize(13).buttonStyle(ButtonStyleMode.NORMAL)
            .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
            .fontColor(this.selected.includes(option) ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
            .border({ width: 1, radius: 10,
              color: this.selected.includes(option) ? $r('app.color.app_primary') : $r('app.color.card_stroke') })
            .margin({ right: 8, bottom: 8 }).hoverEffect(HoverEffect.Highlight)
            .accessibilityDescription(this.selected.includes(option) ? $r('app.string.ui_option_selected') : $r('app.string.ui_option_unselected'))
            .onClick(() => this.toggle(option))
        }, (option: string): string => option)
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
