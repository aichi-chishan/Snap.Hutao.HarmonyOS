import { UIContext } from '@kit.ArkUI';
import { WikiMetaService } from '../service/WikiMetaService';
import { WikiLabel } from './WikiDisplay';

/** Use the catalog's translated quality names and theme-specific text colors, including the exclusive rank. */
export class WikiItemQuality {
  static known(rank: number): boolean {
    return rank === 105 || (Number.isInteger(rank) && rank >= 1 && rank <= 5);
  }

  static label(rank: number): ResourceStr {
    return WikiItemQuality.known(rank) ? WikiLabel.display(WikiMetaService.qualityName(rank)) : '';
  }

  static ink(rank: number): Resource {
    switch (rank) {
      case 105: return $r('app.color.danger_text');
      case 5: return $r('app.color.five_star_text');
      case 4: return $r('app.color.four_star_text');
      case 3: return $r('app.color.three_star_text');
      case 2: return $r('app.color.success_text');
      case 1: return $r('app.color.text_primary');
      default: return $r('app.color.text_secondary');
    }
  }

  static spoken(rank: number, context: UIContext): string {
    const label: ResourceStr = WikiItemQuality.label(rank);
    if (typeof label === 'string') { return label; }
    try { return context.getHostContext()?.resourceManager.getStringSync(label.id) ?? ''; }
    catch (_) { return ''; }
  }
}

export interface WikiMaterialLabelOptions {
  label: string;
  quality: number;
  context: UIContext;
}

@Builder
export function wikiMaterialLabel($$: WikiMaterialLabelOptions) {
  Column({ space: 3 }) {
    Text($$.label).fontSize(12).fontColor($r('app.color.text_primary')).width('100%')
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    if (WikiItemQuality.known($$.quality)) {
      Text(WikiItemQuality.label($$.quality)).fontSize(12).fontWeight(FontWeight.Medium)
        .fontColor(WikiItemQuality.ink($$.quality)).width('100%')
    }
  }.layoutWeight(1).alignItems(HorizontalAlign.Start).accessibilityGroup(true)
    .accessibilityText($$.label).accessibilityDescription(WikiItemQuality.spoken($$.quality, $$.context))
}
