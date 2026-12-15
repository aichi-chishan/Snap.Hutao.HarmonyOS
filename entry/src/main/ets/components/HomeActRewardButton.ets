import { AppButtonModifier, UiSurface } from '../common/UiSurface';
import { ActRewardEntry } from '../model/ActCalendarEntry';
import { MetaIcon } from './MetaIcon';
import { NavIcon } from './NavIcon';

/** Windows 活动模板的首奖励按钮。宽屏就地展开，手机用半窗容纳四列奖励。 */
@Component
export struct HomeActRewardButton {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop activityName: string = '';
  @Prop rewards: ActRewardEntry[] = [];
  @Prop usePopup: boolean = false;
  @State private showPopup: boolean = false;
  @State private showSheet: boolean = false;

  aboutToDisappear(): void {
    this.showPopup = false;
    this.showSheet = false;
  }

  private openRewards(): void {
    if (this.rewards.length === 0) { return; }
    this.showPopup = this.usePopup;
    this.showSheet = !this.usePopup;
  }

  private qualityColor(rarity: number): Resource {
    if (rarity >= 5) { return $r('app.color.five_star'); }
    if (rarity === 4) { return $r('app.color.four_star'); }
    if (rarity === 3) { return $r('app.color.three_star'); }
    return $r('app.color.divider');
  }

  @Builder
  rewardBadge(slot: number, iconSize: number) {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.rewards[slot].iconName().length > 0) {
        MetaIcon({ category: 'ItemIcon', name: this.rewards[slot].iconName(), iconSize: iconSize,
          previewOnly: true, remoteFallback: true, passive: true })
      } else {
        NavIcon({ name: 'Database', iconSize: iconSize })
      }
      if (this.rewards[slot].num > 0) {
        Text(`×${this.rewards[slot].num}`)
          .fontSize(11).minFontSize(8).maxFontSize(11).maxLines(1)
          .fontColor($r('app.color.image_foreground')).textAlign(TextAlign.Center)
          .width('100%').backgroundColor($r('app.color.reward_badge_scrim'))
      }
    }
    .width(iconSize).height(iconSize).clip(true)
    .border({ width: 1, radius: 6, color: this.qualityColor(this.rewards[slot].rarity) })
  }

  @Builder
  rewardGrid() {
    GridRow({ columns: 4, gutter: { x: 6, y: 10 } }) {
      ForEach(this.rewards, (reward: ActRewardEntry, index: number) => {
        GridCol() {
          Column({ space: 4 }) {
            this.rewardBadge(index, 48)
            Text(reward.name || reward.itemId)
              .fontSize(11).fontColor($r('app.color.text_primary')).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center).width('100%')
          }.width('100%')
        }
      }, (reward: ActRewardEntry, index: number): string => reward.displayKey(index))
    }.width('100%')
  }

  @Builder
  rewardDetails() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text(this.activityName).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Text(`(${this.rewards.length})`).fontSize(12).fontColor($r('app.color.text_secondary'))
        if (this.usePopup) {
          Button({ type: ButtonType.Normal }) {
            NavIcon({ name: 'Close', iconSize: 16, symbolColor: $r('app.color.text_secondary') })
          }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).width(44).height(44).padding(0)
            .hoverEffect(HoverEffect.Highlight)
            .accessibilityText($r('app.string.ui_action_close')).onClick(() => { this.showPopup = false; })
        }
      }.width('100%')
      Scroll() {
        this.rewardGrid()
      }.width('100%').constraintSize({ maxHeight: this.usePopup ? 250 : 288 })
        .scrollBar(BarState.Auto).fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(12)
  }

  build() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        if (this.rewards.length > 0) {
          this.rewardBadge(0, 36)
        }
      }
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .padding(0).width(44).height(44).hoverEffect(HoverEffect.Highlight)
      .accessibilityText($r('app.string.event_rewards'))
      .onClick(() => { this.openRewards(); })
      .bindPopup(this.showPopup, {
        builder: (): void => { this.rewardDetails(); },
        width: 312,
        placement: Placement.Bottom,
        focusable: true,
        autoCancel: true,
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        backgroundBlurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        popupColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
        onStateChange: (event: PopupStateChangeParam): void => {
          if (!event.isVisible) { this.showPopup = false; }
        }
      })
    }
    .width(44).height(44)
    .bindSheet($$this.showSheet, this.rewardDetails(), {
      title: { title: $r('app.string.event_rewards') },
      showClose: true,
      dragBar: true,
      height: 420,
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel)
    })
  }
}
