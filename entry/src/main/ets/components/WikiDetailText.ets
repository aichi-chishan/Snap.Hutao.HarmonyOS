import { WikiDetailPart, WikiDetailStyle, WikiMetaService } from '../service/WikiMetaService';

export interface WikiDetailTextOptions {
  plainText: string;
  markupText: string;
}

/** One selectable paragraph. A single reference parameter keeps the spans in sync with rank and locale. */
@Builder
export function WikiDetailText($$: WikiDetailTextOptions) {
  Text() {
    ForEach(WikiMetaService.detailParts($$.plainText, $$.markupText), (part: WikiDetailPart) => {
      if (part.style === WikiDetailStyle.Emphasis) {
        Span(part.text).fontColor($r('app.color.app_primary_text')).fontWeight(FontWeight.Medium)
      } else if (part.style === WikiDetailStyle.Italic) {
        Span(part.text).fontStyle(FontStyle.Italic)
      } else {
        Span(part.text)
      }
    }, (part: WikiDetailPart, index: number): string => `${index}_${part.style}_${part.text}`)
  }
  .fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
  .width('100%').copyOption(CopyOptions.InApp)
}
