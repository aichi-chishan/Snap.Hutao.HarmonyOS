import { ReliquaryScale } from '../common/ReliquaryScale';

export interface ReliquaryScaleOptions {
  amount: number;
  total?: boolean;
  rolls?: boolean;
}

/** A passive inline marker. A single reference keeps the scale reactive without a component per stat. */
@Builder
export function ReliquaryScaleMark($$: ReliquaryScaleOptions) {
  Stack() {
    Row().width('100%').height('100%')
      .backgroundColor($$.rolls ? $r('app.color.reliquary_roll_high') : $r('app.color.reliquary_score_high'))
      .opacity(ReliquaryScale.ratio($$.amount, $$.total, $$.rolls))
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }.width(8).height(8).borderRadius(4).clip(true)
    .backgroundColor($$.rolls ? $r('app.color.reliquary_roll_low') : $r('app.color.reliquary_score_low'))
    .visibility(ReliquaryScale.known($$.amount, $$.rolls) ? Visibility.Visible : Visibility.None)
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
}
