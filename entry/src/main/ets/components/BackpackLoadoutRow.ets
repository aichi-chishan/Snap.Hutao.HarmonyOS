import { MetaIcon } from './MetaIcon';
import { AppButtonModifier } from '../common/UiSurface';

/** Keep raw UIIF, scores and per-item maps out of the reusable row's props. */
@Reusable
@Component
export struct BackpackLoadoutRow {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop itemName: string = '';
  @Prop iconName: string = '';
  @Prop iconCategory: string = '';
  @Prop levelText: string = '';
  @Prop subtitle: string = '';
  @Prop activeItem: boolean = false;
  @Prop blocked: boolean = false;
  onInspect: () => void = (): void => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.itemName = params['itemName'] as string;
    this.iconName = params['iconName'] as string;
    this.iconCategory = params['iconCategory'] as string;
    this.levelText = params['levelText'] as string;
    this.subtitle = params['subtitle'] as string;
    this.activeItem = params['activeItem'] as boolean;
    this.blocked = params['blocked'] as boolean;
    this.onInspect = params['onInspect'] as () => void;
  }

  private selectItem(): void {
    if (!this.blocked && !this.activeItem) { this.onInspect(); }
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        MetaIcon({ category: this.iconCategory, name: this.iconName, iconSize: 40, passive: true, previewOnly: true })
        Column({ space: 4 }) {
          Text(this.itemName).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subtitle).fontSize(12).fontColor($r('app.color.text_secondary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text(this.levelText).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(this.activeItem ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
      }.width('100%')
    }
    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
    .width('100%').padding(8).constraintSize({ minHeight: 64 })
    .border({ width: 1, color: this.activeItem ? $r('app.color.app_primary') : $r('app.color.inset_stroke') })
    .accessibilityGroup(true).accessibilitySelected(this.activeItem)
    .enabled(!this.blocked).onClick((): void => this.selectItem())
  }
}
