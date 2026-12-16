import { CalendarMaterialConsumer, CalendarWeekMaterial } from '../service/CalendarWeekService';
import { AppButtonModifier } from '../common/UiSurface';
import { MetaIcon } from './MetaIcon';

export interface CalendarConsumerFilterOptions {
  material: CalendarWeekMaterial;
  planned: boolean;
  mode: number;
  level: number;
  toggle: () => void;
}

export interface CalendarConsumerGridOptions {
  rows: CalendarMaterialConsumer[];
  columns: number;
  revision: number;
  mode: number;
  level: number;
  choose: (consumer: CalendarMaterialConsumer) => () => void;
}

function qualityBorder(quality: number): Resource {
  if (quality >= 5) { return $r('app.color.five_star'); }
  if (quality === 4) { return $r('app.color.four_star'); }
  if (quality === 3) { return $r('app.color.three_star'); }
  return $r('app.color.divider');
}

@Builder
export function CalendarConsumerFilter($$: CalendarConsumerFilterOptions) {
  if ($$.material.plannedConsumers.length > 0 && $$.material.plannedConsumers.length < $$.material.consumers.length) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        if ($$.planned) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([$r('app.color.app_primary_text')])
            .accessibilityLevel('no')
        }
        Text($r('app.string.calendar_plan_only', $$.material.plannedConsumers.length, $$.material.consumers.length))
          .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .layoutWeight(1).textAlign(TextAlign.Center)
      }.width('100%')
    }
    .attributeModifier(new AppButtonModifier($$.mode, $$.level))
    .width('100%').constraintSize({ minHeight: 44 }).padding({ top: 6, bottom: 6, left: 8, right: 8 })
    .hoverEffect(HoverEffect.Highlight).accessibilitySelected($$.planned).onClick($$.toggle)
  } else if ($$.material.highlighted) {
    Text($r('app.string.calendar_in_plan')).fontSize(12).fontColor($r('app.color.app_primary_text')).width('100%')
  }
}

@Builder
export function CalendarConsumerGrid($$: CalendarConsumerGridOptions) {
  GridRow({ columns: $$.columns, gutter: { x: 6, y: 8 } }) {
    ForEach($$.rows, (item: CalendarMaterialConsumer) => {
      GridCol() {
        Button({ type: ButtonType.Normal }) {
          Column({ space: 5 }) {
            Stack({ alignContent: Alignment.BottomEnd }) {
              MetaIcon({ category: item.category, name: item.icon, iconSize: 40, passive: true, previewOnly: true })
                .border({ width: 1, color: qualityBorder(item.quality), radius: 8 })
              if (item.highlighted) {
                SymbolGlyph($r('sys.symbol.checkmark')).fontSize(12).fontColor([$r('app.color.on_accent')])
                  .padding(2).backgroundColor($r('app.color.app_primary')).borderRadius(10).accessibilityLevel('no')
              }
            }
            Text(item.name).fontSize(12).fontColor($r('app.color.text_primary')).width('100%')
              .maxLines(2).textAlign(TextAlign.Center).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').padding({ top: 6, bottom: 6, left: 2, right: 2 })
        }
        .attributeModifier(new AppButtonModifier($$.mode, $$.level))
        .width('100%').padding(0).hoverEffect(HoverEffect.Highlight)
        .accessibilityText(item.name)
        .accessibilityDescription(item.highlighted ? $r('app.string.calendar_in_plan') :
          (item.category === 'AvatarIcon' ? $r('app.string.ui_nav_wiki_avatar') : $r('app.string.ui_nav_wiki_weapon')))
        .onClick($$.choose(item))
      }
    }, (item: CalendarMaterialConsumer): string => `${$$.revision}_${item.category}_${item.id}`)
  }.width('100%')
}
