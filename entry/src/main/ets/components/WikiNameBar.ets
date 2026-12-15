import { WikiNameToken } from '../model/WikiNameSearch';
import { AppButtonModifier, UiSurface } from '../common/UiSurface';
import { MetaIcon } from './MetaIcon';

export interface WikiNameBarOptions {
  surfaceMode: number;
  surfaceLevel: number;
  category: string;
  tokens: WikiNameToken[];
  suggestions: WikiNameToken[];
  onRemove: (key: string) => void;
  onPick: (id: number) => void;
}

/** 页面持有筛选状态，通过单个引用参数同步候选、已选项和材质。 */
@Builder
export function wikiNameBar($$: WikiNameBarOptions) {
  Column({ space: 4 }) {
    if ($$.tokens.length > 0) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach($$.tokens, (token: WikiNameToken) => {
            Button(`${token.label}${token.id > 0 ? ' #' + token.id : ''} ×`, { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier($$.surfaceMode, $$.surfaceLevel))
              .height(44).fontSize(12)
              .accessibilityText(`移除筛选 ${token.label} ${token.hint}`)
              .onClick((): void => { $$.onRemove(token.key); })
          }, (token: WikiNameToken): string => `${token.key}_${token.label}_${token.hint}`)
        }
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .fadingEdge(true, UiSurface.scrollEdge(true))
    }
    if ($$.suggestions.length > 0) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach($$.suggestions, (item: WikiNameToken) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                MetaIcon({ category: $$.category, name: item.icon, iconSize: 30, passive: true })
                Column({ space: 1 }) {
                  Text(item.label).fontSize(13).fontColor($r('app.color.text_primary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(item.hint).fontSize(10).fontColor($r('app.color.text_secondary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.alignItems(HorizontalAlign.Start).constraintSize({ maxWidth: 144 })
                Text('+').fontSize(16).fontColor($r('app.color.app_primary_text'))
              }
            }
            .attributeModifier(new AppButtonModifier($$.surfaceMode, $$.surfaceLevel))
            .height(44).accessibilityText(`添加筛选 ${item.label} ${item.hint}`)
            .onClick((): void => { $$.onPick(item.id); })
          }, (item: WikiNameToken): string => `${item.key}_${item.label}_${item.hint}_${item.icon}`)
        }
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(true))
    }
  }.alignItems(HorizontalAlign.Start).width('100%').margin({ top: 6 })
}
