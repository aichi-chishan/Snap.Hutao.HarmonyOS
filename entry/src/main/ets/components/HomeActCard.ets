/** 手机首页活动和卡池。奖励入口与打开日历的区域分开，避免嵌套点击。 */
import { CardSurfaceModifier } from '../common/UiSurface';
import { ActCalendarEntry, ActCalendarType } from '../model/ActCalendarEntry';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { ActivityLabels } from './ActivityLabels';
import { HomeActRewardButton } from './HomeActRewardButton';
import { NavIcon } from './NavIcon';

@Component
export struct HomeActCard {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop entry: ActCalendarEntry = new ActCalendarEntry();
  @Prop nowMs: number = Date.now();
  @Prop offsetHours: number = GameCalendarRules.DEFAULT_OFFSET_HOURS;
  @Prop hasOffset: boolean = true;
  onTap: () => void = () => {};

  private isCardPool(): boolean {
    return this.entry.type === ActCalendarType.CARD_POOL;
  }

  private subtitle(): string {
    return this.isCardPool() ? this.entry.versionName : this.entry.desc;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Row({ space: 6 }) {
          if (this.entry.rewards.length === 0) {
            NavIcon({ name: this.isCardPool() ? 'GachaLog' : 'Database', iconSize: 20 })
              .width(28).height(32).padding(4).borderRadius(8)
              .backgroundColor(this.isCardPool() ? $r('app.color.app_primary_bg') : $r('app.color.notice_bg'))
          }
          Column({ space: 2 }) {
            Text(this.entry.name)
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            if (this.subtitle().length > 0) {
              Text(this.subtitle())
                .fontSize(12).fontColor($r('app.color.text_secondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        }.layoutWeight(1).constraintSize({ minHeight: 44 }).focusable(true).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.onTap())

        if (this.entry.rewards.length > 0) {
          HomeActRewardButton({ activityName: this.entry.name, rewards: this.entry.rewards })
        }
      }.width('100%')

      Column({ space: 6 }) {
        Row({ space: 4 }) {
          Text(ActivityLabels.status(this.entry, this.nowMs))
            .fontSize(12).fontWeight(FontWeight.Medium).layoutWeight(1)
            .fontColor(this.entry.isOngoing(this.nowMs) ? $r('app.color.success_text') : $r('app.color.notice_text'))
          if (this.hasOffset && this.entry.hasDates() && this.entry.endTime >= this.nowMs) {
            Text($r('app.string.event_last_day', GameCalendarRules.formatDate(this.entry.endTime, this.offsetHours, false)))
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }
        }.width('100%')

        if (this.entry.hasCountdown(this.nowMs)) {
          Text(ActivityLabels.countdown(this.entry, this.nowMs))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }
        if (this.entry.avatarIcons.length > 0 || this.entry.weaponIcons.length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.entry.poolIcons(), (icon: string) => {
              Image(icon).width(26).height(26).borderRadius(6).objectFit(ImageFit.Contain)
                .margin({ right: 4, bottom: 4 }).backgroundColor($r('app.color.app_primary_bg'))
            }, (icon: string, idx: number): string => `act_up_${idx}_${icon}`)
          }.width('100%')
        }
        if (this.entry.hasProgress()) {
          Text(ActivityLabels.progress(this.entry))
            .fontSize(12).fontColor($r('app.color.app_primary_text')).width('100%')
        }
      }.width('100%').constraintSize({ minHeight: 44 }).focusable(true).hoverEffect(HoverEffect.Highlight)
        .onClick(() => this.onTap())
    }
    .width('100%').padding(12).borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: this.isCardPool() ? $r('app.color.app_primary') : $r('app.color.card_stroke') })
  }
}
