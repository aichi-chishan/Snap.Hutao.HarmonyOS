/**
 * AppBackButton.ets
 * 全局统一返回按钮：左上角气泡 + 箭头。
 * 供各页面 header 复用，风格统一。
 */
import { router } from '@kit.ArkUI';
import { CardSurfaceModifier } from '../common/UiSurface';

@Component
export struct AppBackButton {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  /** 图标按钮必须提供可读名称；调用方可传入自己的本地化文案。 */
  @Prop accessibilityLabel: ResourceStr = $r('app.string.ui_plugin_setting_back_button');
  /** 自定义返回动作（默认 router.back） */
  onBack: (() => void) = () => {
    router.back();
  };

  private spokenLabel(): string {
    const label: ResourceStr = this.accessibilityLabel;
    if (typeof label === 'string') { return label; }
    try {
      return this.getUIContext().getHostContext()?.resourceManager.getStringSync(label.id) ?? '返回';
    } catch (_) { return '返回'; }
  }

  build() {
    Button() {
      Image($r('app.media.hutao_back'))
        .width(24)
        .height(24)
        .objectFit(ImageFit.Contain)
        .fillColor($r('app.color.text_primary'))
        .draggable(false)
        .accessibilityLevel('no')
    }
    .type(ButtonType.Circle)
    .width(44)
    .height(44)
    .accessibilityText(this.spokenLabel())
    .hoverEffect(HoverEffect.Highlight)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .shadow({
      radius: 10,
      color: $r('app.color.card_shadow'),
      offsetX: 0,
      offsetY: 2,
    })
    .border({ width: 1, color: $r('app.color.card_stroke') })
    .onClick(() => {
      this.onBack();
    })
  }
}
