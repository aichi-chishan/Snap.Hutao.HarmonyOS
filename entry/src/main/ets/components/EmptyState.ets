/**
 * EmptyState.ets
 * 统一空态组件。
 */
import { NavIcon } from './NavIcon';
import { CardSurfaceModifier } from '../common/UiSurface';

@Component
export struct EmptyState {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop icon: string = '';
  @Prop text: ResourceStr = '';

  private displayText(): ResourceStr {
    return typeof this.text === 'string' && this.text.length === 0 ? $r('app.string.common_empty') : this.text;
  }

  build() {
    Column({ space: 10 }) {
      if (this.icon.length > 0) {
        NavIcon({ name: this.icon, iconSize: 36 }).accessibilityLevel('no')
      } else {
        SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(28)
          .fontColor([$r('app.color.text_secondary')]).accessibilityLevel('no')
      }
      Text(this.displayText())
        .fontSize(14)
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
