import { WikiDetailPart, WikiDetailStyle, WikiMetaService } from '../service/WikiMetaService';

/** Keep the detail as one selectable paragraph, including translated spaces and line breaks. */
@Component
export struct WikiDetailText {
  @Prop plainText: string = '';
  @Prop markupText: string = '';

  build() {
    Text() {
      ForEach(WikiMetaService.detailParts(this.plainText, this.markupText), (part: WikiDetailPart) => {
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
}
