/**
 * HomeActCard.ets
 * 主页活动/卡池卡（Windows：活动网格 + 卡池横幅）：
 * 名称、类型标记、状态（进行中/剩 N 天）、卡池显示角色头像行；
 * 活动卡显示首奖励图标（对齐 Windows AnnouncementPage.xaml:202-251 首奖励按钮），
 * 点击奖励区弹出奖励网格半窗（Windows 同位置 Flyout，UniformGridColumns4）；
 * 卡片底部按活动类型显示进度行（深境螺旋星数/剧诗最高回合/幽境危战/探索度）。
 * 可点击 → 活动日历。
 */
import { GameCalendarRules } from '../service/GameCalendarRules';
import { ActivityLabels } from './ActivityLabels';
import { ActCalendarEntry, ActCalendarType, ActRewardEntry } from '../model/ActCalendarEntry';
import { NavIcon } from './NavIcon';
import { MetaIcon } from './MetaIcon';
import {CardSurfaceModifier, UiSurface} from '../common/UiSurface';

@Component
export struct HomeActCard {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop entry: ActCalendarEntry = new ActCalendarEntry();
  @Prop nowMs: number = Date.now();
  @Prop offsetHours: number = GameCalendarRules.DEFAULT_OFFSET_HOURS;
  @State showRewardSheet: boolean = false;
  onTap: () => void = () => {
  };

  isCardPool(): boolean {
    return this.entry.type === ActCalendarType.CARD_POOL;
  }

  statusText(): Resource {
    return this.entry.outbreakEnd > this.nowMs || (this.entry.startTime > this.nowMs && this.entry.endTime >= this.entry.startTime)
      ? ActivityLabels.countdown(this.entry, this.nowMs) : ActivityLabels.status(this.entry, this.nowMs);
  }

  /** 首奖励（Windows RewardList[0]） */
  firstReward(): ActRewardEntry | undefined {
    return this.entry.rewards.length > 0 ? this.entry.rewards[0] : undefined;
  }

  @Builder
  rewardCell(reward: ActRewardEntry) {
    Column({ space: 4 }) {
      Stack({ alignContent: Alignment.Bottom }) {
        MetaIcon({ category: 'ItemIcon', name: reward.iconName(), iconSize: 48, previewOnly: true, remoteFallback: true })
        Text(reward.num > 0 ? `×${reward.num}` : '')
          .fontSize(10)
          .fontColor($r('app.color.image_foreground'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.reward_badge_scrim'))
          .padding({ top: 1, bottom: 1 })
      }
      .width(56)
      .height(56)
      Text(reward.name)
        .fontSize(11)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding(6)
    .borderRadius(8)
    .backgroundColor($r('app.color.card_inner_tint'))
  }

  /** 奖励网格半窗（对齐 Windows 活动卡 Flyout：UniformGridColumns4Spacing6，图标 + 数量角标） */
  @Builder
  rewardSheet() {
    Column({ space: 10 }) {
      Text(this.entry.name)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(`共 ${this.entry.rewards.length} 项奖励`)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      Scroll() {
        Grid() {
          ForEach(this.entry.rewards, (reward: ActRewardEntry) => {
            GridItem() {
              this.rewardCell(reward)
            }
          }, (reward: ActRewardEntry) => `rw_${reward.itemId}_${reward.name}_${reward.num}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr')
        .columnsGap(8)
        .rowsGap(8)
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge())
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(16)
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Row({ space: 6 }) {
          NavIcon({ name: this.isCardPool() ? 'GachaLog' : 'Database', iconSize: 20 })
            .width(28).height(32).padding(4).borderRadius(8)
            .backgroundColor(this.isCardPool() ? $r('app.color.app_primary_bg') : $r('app.color.notice_bg'))
          Column({ space: 2 }) {
            Text(this.entry.name)
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            Text(this.isCardPool() ? this.entry.versionName : this.entry.desc)
              .fontSize(12).fontColor($r('app.color.text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        }.layoutWeight(1).constraintSize({ minHeight: 44 }).focusable(true).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.onTap())

        if (this.firstReward() !== undefined) {
          Button() {
            Stack({ alignContent: Alignment.Bottom }) {
              MetaIcon({ category: 'ItemIcon', name: this.firstReward()!.iconName(), iconSize: 28, remoteFallback: true, passive: true })
              Text(this.firstReward()!.num > 0 ? `×${this.firstReward()!.num}` : '')
                .fontSize(10).fontColor($r('app.color.image_foreground')).width('100%').textAlign(TextAlign.Center)
                .backgroundColor($r('app.color.reward_badge_scrim'))
            }.width(30).height(30).borderRadius(7).clip(true)
          }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('查看活动奖励').hoverEffect(HoverEffect.Highlight)
            .onClick(() => { this.showRewardSheet = true; })
        }
      }.width('100%')

      Column({ space: 6 }) {
        Row({ space: 4 }) {
          Text(this.statusText())
            .fontSize(12).fontWeight(FontWeight.Medium).layoutWeight(1)
            .fontColor(this.entry.isOngoing(this.nowMs) ? $r('app.color.success_text') : $r('app.color.notice_text'))
          if (this.entry.endTime > 0 && this.entry.outbreakEnd <= this.nowMs) {
            Text($r('app.string.event_last_day', GameCalendarRules.formatDate(this.entry.endTime, this.offsetHours, false)))
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }
        }.width('100%')

        if (this.entry.avatarIcons.length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.entry.avatarIcons, (icon: string) => {
              Image(icon).width(26).height(26).borderRadius(13).objectFit(ImageFit.Cover)
                .margin({ right: 4, bottom: 4 }).backgroundColor($r('app.color.app_primary_bg'))
            }, (icon: string, idx: number) => `act_av_${idx}_${icon}`)
          }.width('100%')
        }

        if (this.entry.progressLine().length > 0) {
          Text(this.entry.progressLine())
            .fontSize(11).fontColor($r('app.color.notice_text'))
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.width('100%').focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.onTap())
    }
    .width('100%').padding(12).borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: this.isCardPool() ? $r('app.color.app_primary') : $r('app.color.card_stroke') })
    .bindSheet($$this.showRewardSheet, this.rewardSheet(), {
      title: { title: '活动奖励' },
      showClose: true,
      dragBar: true,
      height: 420,
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
    })
  }
}
