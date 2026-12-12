import { WikiNameToken } from '../model/WikiNameSearch';
import { AppButtonModifier } from '../common/UiSurface';
import { MetaIcon } from './MetaIcon';

/** 武器与怪物图鉴共用名称筛选条。已选最多五项，另展示少量可直接添加的候选。 */
@Component
export struct WikiNameBar {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop category: string = '';
  @Prop tokens: WikiNameToken[] = [];
  @Prop suggestions: WikiNameToken[] = [];
  onRemove: (key: string) => void = () => {};
  onPick: (id: number) => void = () => {};

  build() {
    Column({ space: 4 }) {
      if (this.tokens.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.tokens, (token: WikiNameToken) => {
              Button(`${token.label}${token.id > 0 ? ' #' + token.id : ''} ×`, { type: ButtonType.Normal })
                .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                .height(44).fontSize(12)
                .accessibilityText(`移除筛选 ${token.label} ${token.hint}`)
                .onClick((): void => { this.onRemove(token.key); })
            }, (token: WikiNameToken): string => `${token.key}_${token.label}_${token.hint}`)
          }
        }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      }
      if (this.suggestions.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.suggestions, (item: WikiNameToken) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 6 }) {
                  MetaIcon({ category: this.category, name: item.icon, iconSize: 30 })
                  Column({ space: 1 }) {
                    Text(item.label).fontSize(13).fontColor($r('app.color.text_primary'))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(item.hint).fontSize(10).fontColor($r('app.color.text_secondary'))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }.alignItems(HorizontalAlign.Start).constraintSize({ maxWidth: 144 })
                  Text('+').fontSize(16).fontColor($r('app.color.app_primary_text'))
                }
              }
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).accessibilityText(`添加筛选 ${item.label} ${item.hint}`)
              .onClick((): void => { this.onPick(item.id); })
            }, (item: WikiNameToken): string => `${item.key}_${item.label}_${item.hint}_${item.icon}`)
          }
        }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto)
      }
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ top: 6 })
  }
}
