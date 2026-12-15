import { AppButtonModifier, CardSurfaceModifier, UiSurface } from '../common/UiSurface';
/**
 * SignInPage.ets（@Entry）
 * 每日签到：奖励日历/列表、本月累计天数、签到按钮、已签状态、未登录引导。
 */
import { ShowDialogSuccessResponse } from '@kit.ArkUI';
import { SignInViewModel } from '../viewmodel/SignInViewModel';
import { SignInReward } from '../model/SignInInfo';
import { SignInResult, ResignInfo } from '../service/SignInService';
import { ChallengeSession } from '../service/ChallengeSession';
import { PageHeader } from '../components/PageHeader';
import { NavIcon } from '../components/NavIcon';

@Entry
@Component
struct SignInPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('currentUid') currentUid: string = '';
  @StorageProp('isLoggedIn') isLoggedIn: boolean = false;
  @StorageProp('officialSignInVersion') @Watch('onOfficialSignInClosed') officialSignInVersion: number = 0;
  @State vm: SignInViewModel = new SignInViewModel();
  /** 内容区宽度驱动断点：>=840 双栏（汇总+补签并排、奖励格加密列），读组件自身宽度 */
  @State isWide: boolean = false;
  @State contentW: number = 0;

  aboutToAppear(): void { this.activate(); }
  onPageShow(): void { this.activate(); }
  onPageHide(): void { this.vm.dispose(); }
  aboutToDisappear(): void { this.vm.dispose(); }

  private activate(): void {
    this.vm.activate((): void => { this.loadData(); });
  }

  onOfficialSignInClosed(): void { this.loadData(); }

  private async signOnce(): Promise<void> {
    const owner: ChallengeSession | undefined = this.vm.currentSession();
    if (owner === undefined) { return; }
    const result: SignInResult | undefined = await this.vm.doSign(owner);
    if (result === undefined || !this.vm.owns(owner)) { return; }
    const reward: string = result.rewardText.length > 0 ? `，${result.rewardText}` : '';
    this.toast(result.alreadySigned ? '今日已签到' : `${result.message}${reward}`);
    if (result.shouldOpenOfficialPage()) {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/OfficialWebPage', params: { kind: 'sign-in' } }).catch(() => {
        if (this.vm.owns(owner)) { this.toast('无法打开米游社官方签到'); }
      });
    }
  }

  loadData(): void {
    this.vm.load(this.isLoggedIn ? this.currentUid : '');
  }

  private async confirmResign(): Promise<void> {
    const owner: ChallengeSession | undefined = this.vm.currentSession();
    const resign: ResignInfo | undefined = this.vm.resign;
    if (owner === undefined || resign === undefined || !this.vm.canResign()) { return; }
    let dlg: ShowDialogSuccessResponse;
    try {
      dlg = await this.getUIContext().getPromptAction().showDialog({ systemMaterial: UiSurface.dialogMaterial(),
        title: '确认补签',
        message: `将为 UID ${owner.uid} 补签最近漏签的一天，消耗 ${resign.coinCost} 米游币（剩余补签次数 ${resign.leftCount()}）。是否继续？`,
        buttons: [
          { text: '取消', color: $r('app.color.text_secondary') },
          { text: '补签', color: $r('app.color.app_primary') },
        ],
      });
    } catch (e) {
      return;
    }
    if (dlg.index !== 1) { return; }
    const result: SignInResult | undefined = await this.vm.doResign(owner, resign);
    if (result === undefined || !this.vm.owns(owner)) { return; }
    this.toast(result.rewardText.length > 0 ? `${result.message}，${result.rewardText}` : result.message);
  }

  toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1800 });
    } catch (e) {
      // 窗口已不可用时，不让提示失败中断签到结果处理。
    }
  }

  @Builder
  header() {
    PageHeader({ title: $r('app.string.page_title_sign'), topAvoidVp: this.topAvoidVp })
  }

  @Builder
  loginGuide() {
    Column({ space: 14 }) {
      NavIcon({ name: 'CheckIn', iconSize: 60 })
      Text('需登录后签到')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Button($r('app.string.common_go_login'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
        .onClick(() => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/LoginPage' });
        })
    }
    .width('100%')
    .padding({ top: 80, bottom: 80 })
  }

  @Builder
  summaryCard() {
    Row() {
      Column({ space: 2 }) {
        Text(`${this.vm.info?.signedDays ?? 0}`)
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.app_primary_text'))
        Text('本月已签')
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Center)
      .layoutWeight(1)
      Column({ space: 2 }) {
        Text(`${this.vm.info?.rewards.length ?? 0}`)
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text('奖励天数')
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Center)
      .layoutWeight(1)
      Column({ space: 2 }) {
        Text(this.vm.info?.signedToday ? '已签' : '未签')
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.vm.info?.signedToday ? $r('app.color.success_text') : $r('app.color.notice_text'))
        Text('今日状态')
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Center)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(14)
    .borderRadius(12)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /**
   * 补签卡（对齐 Windows ClaimResignInRewardCommand：漏签/配额/米游币确认后补签；
   * 服务端自动补最近漏签日，无需选日期）。信息拉取失败时不显示。
   */
  @Builder
  resignCard() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text($r('app.string.ui_card_sign_in_claim_re_sign_in_action'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text(`本月漏签 ${this.vm.resign?.missedDays} 天 · 配额 ${this.vm.resign?.usedCount}/${this.vm.resign?.limitCount}`)
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      Text(`每次补签消耗 米游币 ${this.vm.resign?.coinCost}（当前 ${this.vm.resign?.coinCount}），自动补最近漏签的一天`)
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      Button(this.vm.resigning ? '补签中...' : '补签一天', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .width('100%')
        .height(44)
        .enabled(this.vm.canResign())
        .onClick(() => {
          this.confirmResign();
        })
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  @Builder
  rewardCell(reward: SignInReward) {
    Column({ space: 4 }) {
      if (reward.icon.length > 0) {
        Image(reward.icon)
          .width(44)
          .height(44)
          .objectFit(ImageFit.Contain)
          .backgroundColor($r('app.color.app_primary_bg'))
          .borderRadius(8)
      } else {
        Column() {
          NavIcon({ name: 'CheckIn', iconSize: 26 })
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .borderRadius(8)
        .backgroundColor($r('app.color.app_primary_bg'))
      }
      Text(reward.name.length > 6 ? reward.name.substring(0, 6) : reward.name)
        .fontSize(10)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(`×${reward.count}`)
        .fontSize(10)
        .fontColor($r('app.color.text_secondary'))
      if (this.isSignedDay(reward.day)) {
        Text('已签')
          .fontSize(11).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.success_text'))
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .borderRadius(6)
          .backgroundColor($r('app.color.success_bg'))
      } else {
        Text('未签')
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius(12)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, !this.isSignedDay(reward.day)))
    .border({ width: 1, color: this.isSignedDay(reward.day) ? $r('app.color.success') : $r('app.color.card_stroke') })
  }

  isSignedDay(day: number): boolean {
    if (this.vm.info === undefined) {
      return false;
    }
    return this.vm.info.isSigned(day);
  }

  build() {
    Column() {
      this.header()
      if (!this.isLoggedIn) {
        this.loginGuide()
      } else if (this.currentUid.length === 0) {
        Column({ space: 14 }) {
          Text('请先在「账号与数据」选择默认 UID')
            .fontSize(15)
            .fontColor($r('app.color.text_secondary'))
          Button($r('app.string.ui_cultivation_navigate_action'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
            .onClick(() => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/UserPage' });
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 12 }) {
            if (this.vm.loading || this.vm.message.length > 0) {
              Column({ space: 12 }) {
                if (this.vm.loading) {
                  LoadingProgress()
                    .width(40)
                    .height(40)
                    .color($r('app.color.app_primary'))
                  Text($r('app.string.common_loading'))
                    .fontSize(13)
                    .fontColor($r('app.color.text_secondary'))
                } else {
                  Text(this.vm.message)
                    .fontSize(13)
                    .fontColor($r('app.color.danger_text'))
                  Button($r('app.string.common_retry'), { type: ButtonType.Normal })
                    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
                    .fontSize(13)
                    .onClick(() => { this.loadData(); })
                }
              }
              .width('100%')
              .padding({ top: this.vm.info === undefined ? 60 : 8, bottom: 8 })
            }
            if (this.vm.info !== undefined) {
              if (this.isWide && this.vm.resign !== undefined) {
                Row({ space: 12 }) {
                  Column() { this.summaryCard() }.layoutWeight(1)
                  Column() { this.resignCard() }.layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              } else {
                this.summaryCard()
                if (this.vm.resign !== undefined) {
                  this.resignCard()
                }
              }
              Text('每日奖励')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
                .margin({ top: 2 })
              Grid() {
                ForEach(this.vm.info.rewards, (reward: SignInReward) => {
                  GridItem() {
                    this.rewardCell(reward)
                  }
                }, (reward: SignInReward): string => `${reward.day}:${reward.name}:${reward.count}:${reward.icon}`)
              }
              .columnsTemplate(this.contentW >= 1200 ? '1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr' : (this.isWide ? '1fr 1fr 1fr 1fr 1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr'))
              .columnsGap(8)
              .rowsGap(8)
              .width('100%')

              Button(this.vm.info.signedToday ? '今日已签到' : (this.vm.signing ? '签到中...' : '立即签到'),
                { type: ButtonType.Normal })
                .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel,
                  !this.vm.info.signedToday))
                .width('100%')
                .height(46)
                .fontWeight(FontWeight.Medium)
                .enabled(this.vm.canSign())
                .onClick(() => { this.signOnce(); })
            }
          }
          .width('100%')
          .padding(16)
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldA: Area, newA: Area): void => {
      const w: number = Number(newA.width);
      this.contentW = w;
      this.isWide = w >= 840;
    })
    .backgroundColor($r('app.color.page_background'))
  }
}
