import { ReliquaryScale } from '../common/ReliquaryScale';

/** Blend two opaque resource colors. Both endpoints follow native theme changes without a per-cell color cache. */
@Component
export struct ReliquaryScaleMark {
  @Prop amount: number = -1;
  @Prop total: boolean = false;
  @Prop rolls: boolean = false;

  build() {
    Stack() {
      Row().width('100%').height('100%')
        .backgroundColor(this.rolls ? $r('app.color.reliquary_roll_high') : $r('app.color.reliquary_score_high'))
        .opacity(ReliquaryScale.ratio(this.amount, this.total, this.rolls))
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
    }.width(8).height(8).borderRadius(4).clip(true)
      .backgroundColor(this.rolls ? $r('app.color.reliquary_roll_low') : $r('app.color.reliquary_score_low'))
      .visibility(ReliquaryScale.known(this.amount, this.rolls) ? Visibility.Visible : Visibility.None)
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }
}
