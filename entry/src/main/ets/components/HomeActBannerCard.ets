/**
 * HomeActBannerCard.ets
 * 主页活动横幅卡（对齐 Windows 主页活动卡：渊月螺旋/幽境危战·星芒之役 等）：
 * 名称与倒计时打开日历，首奖励按钮在原位展开四列奖励。
 */
import { CardSurfaceModifier } from '../common/UiSurface';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { ActivityLabels } from './ActivityLabels';
import { HomeActRewardButton } from './HomeActRewardButton';
import { ActCalendarEntry } from '../model/ActCalendarEntry';
import { NavIcon } from './NavIcon';

@Component
export struct HomeActBannerCard {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop entry: ActCalendarEntry = new ActCalendarEntry();
  @Prop nowMs: number = Date.now();
  @Prop offsetHours: number = GameCalendarRules.DEFAULT_OFFSET_HOURS;
  @Prop hasOffset: boolean = true;
  /** plain：无独立卡片壳（嵌入合框时用） */
  @Prop plain: boolean = false;
  /** plain 模式最小行高（0=按内容自适应），与左列池行等高 */
  @Prop rowHeight: number = 0;
  onTap: () => void = () => {
  };

  isOngoing(): boolean {
    return this.entry.isOngoing(this.nowMs);
  }

  private hasDates(): boolean {
    return this.hasOffset && this.entry.hasDates();
  }

  remainText(): Resource {
    return ActivityLabels.countdown(this.entry, this.nowMs);
  }

  build() {
    if (this.plain) {
      Column() {
        this.bannerBody()
      }
      .width('100%')
      .constraintSize({ minHeight: this.rowHeight > 0 ? this.rowHeight : 0 })
      .justifyContent(FlexAlign.Center)
      .padding({ top: 8, bottom: 8 })
    } else {
      Column() {
        this.bannerBody()
      }.width('100%').padding(12).borderRadius(12)
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    }
  }

  @Builder
  bannerBody() {
    Row({ space: 8 }) {
      Row({ space: 10 }) {
        if (this.entry.rewards.length === 0) {
          Stack({ alignContent: Alignment.Center }) {
            NavIcon({ name: 'Database', iconSize: 24 })
          }
          .width(40)
          .height(40)
          .borderRadius(8)
          .backgroundColor(this.isOngoing() ? $r('app.color.app_primary_bg') : $r('app.color.card_inner_tint'))
        }

        Column({ space: 5 }) {
          Row({ space: 6 }) {
            Text(this.entry.name)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(ActivityLabels.status(this.entry, this.nowMs))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isOngoing() ? $r('app.color.success_text') : $r('app.color.notice_text'))
              .constraintSize({ maxWidth: '48%' })
          }
          .width('100%')

          if (this.entry.hasCountdown(this.nowMs)) {
            Text(this.remainText()).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          }
          if (this.entry.hasProgress()) {
            Text(ActivityLabels.progress(this.entry)).fontSize(12).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.app_primary_text')).width('100%')
          }

          if (this.hasDates()) {
            Text(`${GameCalendarRules.formatMonthDay(this.entry.startTime, this.offsetHours)} – ` +
              GameCalendarRules.formatMonthDay(this.entry.endTime, this.offsetHours))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .layoutWeight(1).constraintSize({ minHeight: 44 }).focusable(true).hoverEffect(HoverEffect.Highlight)
      .onClick(() => this.onTap())
      if (this.entry.rewards.length > 0) {
        HomeActRewardButton({ activityName: this.entry.name, rewards: this.entry.rewards, usePopup: true })
      }
    }.width('100%')
  }
}
