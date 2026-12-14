/**
 * ErrorHint.ets
 * 统一错误态组件（含重试）。
 */
import { NavIcon } from './NavIcon';
import { AppButtonModifier, CardSurfaceModifier } from '../common/UiSurface';

@Component
export struct ErrorHint {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop text: ResourceStr = '';
  @Prop icon: string = 'Warning';
  onRetry: () => void = () => {
  };

  private displayText(): ResourceStr {
    return typeof this.text === 'string' && this.text.length === 0 ? $r('app.string.common_error') : this.text;
  }

  build() {
    Column({ space: 10 }) {
      NavIcon({ name: this.icon, iconSize: 32, symbolColor: $r('app.color.danger') }).accessibilityLevel('no')
      Text(this.displayText())
        .fontSize(13)
        .fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.Center)
        .width('100%')
      Button({ type: ButtonType.Normal }) {
        Text($r('app.string.common_retry'))
          .fontSize(13)
          .fontColor($r('app.color.on_accent'))
          .textAlign(TextAlign.Center)
      }
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .constraintSize({ minHeight: 44 })
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.common_retry'))
        .onClick(() => {
          this.onRetry();
        })
    }
    .width('100%')
    .constraintSize({ maxWidth: 480 })
    .padding({ top: 24, bottom: 24, left: 18, right: 18 })
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
    .justifyContent(FlexAlign.Center)
  }
}
