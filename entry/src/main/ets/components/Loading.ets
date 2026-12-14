/**
 * Loading.ets
 * 统一加载态组件。
 */
import { CardSurfaceModifier } from '../common/UiSurface';

@Component
export struct Loading {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop text: ResourceStr = '';

  private displayText(): ResourceStr {
    return typeof this.text === 'string' && this.text.length === 0 ? $r('app.string.common_loading') : this.text;
  }

  build() {
    Column({ space: 10 }) {
      LoadingProgress()
        .width(40)
        .height(40)
        .color($r('app.color.app_primary'))
        .accessibilityLevel('no')
      Text(this.displayText())
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .constraintSize({ maxWidth: 480 })
    .padding({ top: 24, bottom: 24, left: 18, right: 18 })
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
    .justifyContent(FlexAlign.Center)
  }
}
