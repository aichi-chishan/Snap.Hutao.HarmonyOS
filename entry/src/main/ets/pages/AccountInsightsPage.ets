/**
 * AccountInsightsPage.ets（@Entry）
 * 账号洞察（对齐 Windows AccountInsightsWindow）：本地历史聚合图表——
 * 祈愿/颂愿按月与按池、深境螺旋每期星数、幻想真境剧诗每期勋章、幽境危战按难度最快通关。
 * 只读本地库；入口在祈愿/深渊/剧诗/幽战/设置五处（对齐 Windows）。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { AccountInsightsService } from '../service/AccountInsightsService';
import { InsightBundle, InsightSeries, InsightSource } from '../model/AccountInsights';
import { AccountInsightsChart, insightSourceName } from '../components/AccountInsightsChart';
import { PageHeader } from '../components/PageHeader';
import { PageBackdrop } from '../components/PageBackdrop';
import { AiWorkspace } from '../components/AiWorkspace';
import { AppButtonModifier, UiSurface } from '../common/UiSurface';
import { AiWorkspaceViewModel } from '../viewmodel/AiWorkspaceViewModel';

@Component
export struct AccountInsightsPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
  @Prop embedMode: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('currentUid') @Watch('onUidChanged') currentUid: string = '';
  @State insightUid: string = '';
  @State workspace: AiWorkspaceViewModel = new AiWorkspaceViewModel();
  @State loading: boolean = false;
  @State bundle: InsightBundle | undefined = undefined;
  @State showAi: boolean = false;
  @State isWide: boolean = false;
  @State snapshot: string = '';
  private active: boolean = false;
  private visible: boolean = false;
  private invalidated: boolean = false;
  private sequence: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.visible = this.routeVisible;
    this.insightUid = this.currentUid;
    this.workspace.load(this.insightUid, '');
    this.reload();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.visible = false;
    this.sequence++;
    this.workspace.leave();
  }

  private onRouteVisibility(): void {
    if (this.routeVisible) { this.onPageShow(); } else { this.onPageHide(); }
  }

  onPageShow(): void {
    this.visible = true;
    if (this.invalidated) {
      this.closeRoute();
    } else {
      this.reload();
    }
  }

  onPageHide(): void { this.visible = false; }

  onUidChanged(): void {
    if (!this.active || this.invalidated || this.insightUid === this.currentUid) { return; }
    this.invalidated = true;
    this.sequence++;
    this.workspace.leave();
    this.insightUid = '';
    this.loading = false;
    this.bundle = undefined;
    this.snapshot = '';
    if (this.visible) { this.closeRoute(); }
  }

  private closeRoute(): void {
    if (this.embedMode) { return; }
    this.visible = false;
    this.getUIContext().getRouter().back();
  }

  reload(): void {
    if (!this.active || this.loading || this.insightUid.length === 0) {
      return;
    }
    const sequence: number = ++this.sequence;
    this.loading = true;
    AccountInsightsService.getInstance().build(this.insightUid).then((bundle: InsightBundle): void => {
      if (this.active && sequence === this.sequence) {
        this.bundle = bundle;
        if (bundle.series.length > 0) {
          this.snapshot = AccountInsightsService.anonymousJson(bundle);
          this.workspace.setSnapshot(this.snapshot, AccountInsightsService.anonymousJson(bundle, false));
        } else {
          this.snapshot = '';
          this.workspace.setSnapshot('', '');
        }
        this.loading = false;
      }
    }).catch(() => {
      if (this.active && sequence === this.sequence) {
        this.loading = false;
      }
    });
  }

  private async copySnapshot(): Promise<void> {
    if (this.snapshot.length === 0) { return; }
    let message: ResourceStr = $r('app.string.ui_account_insights_copied_json');
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.snapshot);
      await pasteboard.getSystemPasteboard().setData(data);
    } catch (_) {
      message = $r('app.string.ui_ai_copy_error');
    }
    if (this.active && !this.invalidated) {
      this.getUIContext().getPromptAction().showToast({ message, systemMaterial: UiSurface.dialogMaterial() });
    }
  }

  @Builder
  sourceWarnings() {
    if (this.bundle !== undefined && this.bundle.failedSources.length > 0) {
      Column({ space: 4 }) {
        Text($r('app.string.insights_incomplete')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        ForEach(this.bundle!.failedSources, (source: InsightSource) => {
          Text(insightSourceName(source)).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
        }, (source: InsightSource): string => source)
      }.width('100%').accessibilityGroup(true)
    }
  }

  @Builder
  charts() {
    if (this.loading) {
      Column({ space: 10 }) {
        LoadingProgress().width(40).height(40).color($r('app.color.app_primary'))
        Text($r('app.string.ui_account_insights_loading')).fontColor($r('app.color.text_secondary'))
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column({ space: 10 }) {
          this.sourceWarnings()
          if (this.bundle === undefined || this.bundle.series.length === 0) {
            Text($r('app.string.ui_account_insights_no_records')).fontColor($r('app.color.text_secondary')).width('100%')
          } else {
            Text($r('app.string.insights_scope')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
            Button({ type: ButtonType.Normal }) {
              Text($r('app.string.ui_account_insights_copy_json')).fontSize(13)
                .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
            }
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .constraintSize({ minHeight: 44 }).width('100%').enabled(this.snapshot.length > 0).hoverEffect(HoverEffect.Highlight)
              .onClick((): void => { this.copySnapshot(); })
            ForEach(this.bundle!.charts(), (series: InsightSeries) => {
              AccountInsightsChart({ series: series })
            }, (series: InsightSeries): string => `${series.title}:${series.metric}:${series.difficulty}:${JSON.stringify(series.points)}`)
          }
        }.width('100%')
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column({ space: 10 }) {
        PageHeader({ title: $r('app.string.ui_ai_insights'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp }) {
          Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).enabled(!this.loading && this.insightUid.length > 0).hoverEffect(HoverEffect.Highlight)
            .onClick(() => { this.reload(); })
        }
        if (this.insightUid.length === 0) {
          Column({ space: 12 }) {
            Text($r('app.string.ui_account_insights_no_account')).fontColor($r('app.color.text_secondary'))
            Button($r('app.string.ui_spiral_abyss_upload_record_homa_not_login_primary_button_text'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44).hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                this.getUIContext().getRouter().pushUrl({ url: 'pages/LoginPage' }).catch(() => {
                });
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Row({ space: 8 }) {
            Text(`UID ${this.insightUid}`).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            if (!this.isWide) {
              Button({ type: ButtonType.Normal }) {
                Text(this.showAi ? $r('app.string.ui_history_charts') : $r('app.string.ui_ai_workspace'))
                  .fontSize(13).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
              }
                .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                .constraintSize({ minHeight: 44, maxWidth: '58%' }).hoverEffect(HoverEffect.Highlight)
                .onClick((): void => { this.showAi = !this.showAi; })
            }
          }.width('100%').padding({ left: 16, right: 16 })
          Row({ space: 12 }) {
            Column({ space: 10 }) {
              this.charts()
            }.layoutWeight(4).height('100%').alignItems(HorizontalAlign.Start)
              .visibility(this.isWide || !this.showAi ? Visibility.Visible : Visibility.None)
            Column() {
              AiWorkspace({ vm: this.workspace, hasSnapshot: this.snapshot.length > 0 })
            }.layoutWeight(6).height('100%').visibility(this.isWide || this.showAi ? Visibility.Visible : Visibility.None)
          }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_old: Area, area: Area) => { this.isWide = Number(area.width) >= 840; })
  }
}

@Entry
@Component
struct AccountInsightsPageRoute {
  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      AccountInsightsPage({ routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
