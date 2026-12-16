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
  @StorageProp('appForeground') @Watch('onRouteVisibility') foreground: boolean = true;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('currentUid') @Watch('onUidChanged') currentUid: string = '';
  @StorageProp('currentUserId') @Watch('onSourcesChanged') ownerId: number = 0;
  @StorageProp('isLoggedIn') @Watch('onSourcesChanged') loggedIn: boolean = false;
  @StorageProp('currentUserName') @Watch('onSourcesChanged') profileName: string = '';
  @StorageProp('currentUserAvatar') @Watch('onSourcesChanged') profileAvatar: string = '';
  @StorageProp('helpLocaleVersion') @Watch('onSourcesChanged') localeVersion: number = 0;
  @StorageProp('gachaDataVersion') @Watch('onSourcesChanged') wishVersion: number = 0;
  @StorageProp('challengeDataVersion') @Watch('onSourcesChanged') challengeVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('onSourcesChanged') restoreVersion: number = 0;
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
  private refreshTimer: number = -1;
  private routeClosing: boolean = false;
  private workspaceStarted: boolean = false;
  private snapshotOwner: (() => boolean) | undefined = undefined;

  aboutToAppear(): void {
    if (this.active) { return; }
    this.active = true;
    this.visible = false;
    this.invalidated = false;
    this.routeClosing = false;
    this.insightUid = this.currentUid;
    this.onRouteVisibility();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.visible = false;
    this.cancelRead();
    if (this.workspaceStarted) { this.workspace.leave(); }
    this.workspaceStarted = false;
    this.insightUid = '';
  }

  private onRouteVisibility(): void {
    if (!this.active) { return; }
    if (this.routeVisible && this.foreground) { this.onPageShow(); } else { this.onPageHide(); }
  }

  onPageShow(): void {
    if (!this.active || this.visible || !this.routeVisible || !this.foreground || this.routeClosing) { return; }
    this.visible = true;
    if (this.invalidated) {
      this.closeRoute();
    } else {
      this.reload();
    }
  }

  onPageHide(): void {
    if (!this.visible) { return; }
    this.visible = false;
    this.cancelRead();
  }

  /** Leave conversations and drafts mounted while chart inputs change or the window is hidden. */
  private cancelRead(): void {
    this.sequence++;
    if (this.refreshTimer >= 0) { clearTimeout(this.refreshTimer); this.refreshTimer = -1; }
    this.loading = false;
    this.snapshotOwner = undefined;
    this.bundle = undefined;
    if (this.snapshot.length > 0) { this.workspace.setSnapshot('', ''); }
    this.snapshot = '';
  }

  private onSourcesChanged(): void {
    // The scheduled read has not captured any inputs yet and will see the entire batch of notifications.
    this.scheduleRead(true);
  }

  onUidChanged(): void {
    if (!this.active || this.invalidated || this.insightUid === this.currentUid) { return; }
    this.invalidated = true;
    this.cancelRead();
    if (this.workspaceStarted) { this.workspace.leave(); }
    this.workspaceStarted = false;
    this.insightUid = '';
    if (this.visible) { this.closeRoute(); }
  }

  private closeRoute(): void {
    if (this.embedMode || this.routeClosing) { return; }
    this.routeClosing = true;
    this.visible = false;
    this.getUIContext().getRouter().back();
  }

  private canRead(): boolean {
    return this.active && this.visible && this.routeVisible && this.foreground && !this.invalidated &&
      this.insightUid.length > 0 && this.insightUid === this.currentUid;
  }

  reload(): void { this.scheduleRead(false); }

  private scheduleRead(replace: boolean): void {
    if (!this.canRead() || this.refreshTimer >= 0 || (this.loading && !replace)) { return; }
    this.cancelRead();
    const sequence: number = this.sequence;
    this.loading = true;
    this.refreshTimer = setTimeout((): void => {
      if (this.sequence !== sequence) { return; }
      this.refreshTimer = -1;
      if (!this.canRead()) { this.loading = false; return; }
      this.readCharts(sequence);
    }, 0);
  }

  private async readCharts(sequence: number): Promise<void> {
    const uid: string = this.insightUid;
    const ownerId: number = this.ownerId;
    const loggedIn: boolean = this.loggedIn;
    const name: string = this.profileName;
    const avatar: string = this.profileAvatar;
    const locale: number = this.localeVersion;
    const wishes: number = this.wishVersion;
    const challenges: number = this.challengeVersion;
    const restored: number = this.restoreVersion;
    try {
      const source: () => boolean = AccountInsightsService.captureSource();
      const current: () => boolean = (): boolean => sequence === this.sequence && this.canRead() &&
        uid === this.insightUid && ownerId === this.ownerId && loggedIn === this.loggedIn &&
        name === this.profileName && avatar === this.profileAvatar &&
        locale === this.localeVersion && wishes === this.wishVersion && challenges === this.challengeVersion &&
        restored === this.restoreVersion && source();
      if (!current()) { return; }
      if (!this.workspaceStarted) {
        this.workspaceStarted = true;
        this.workspace.load(uid, '');
      }
      const bundle: InsightBundle = await AccountInsightsService.getInstance().build(uid, current);
      if (!current()) { return; }
      const full: string = bundle.series.length > 0 ? AccountInsightsService.anonymousJson(bundle) : '';
      const compact: string = full ? AccountInsightsService.anonymousJson(bundle, false) : '';
      if (!current()) { return; }
      this.bundle = bundle;
      this.snapshot = full;
      this.snapshotOwner = current;
      this.workspace.setSnapshot(full, compact);
    } catch (_) {
      if (sequence === this.sequence) { this.cancelRead(); }
    } finally {
      if (sequence === this.sequence) { this.loading = false; }
    }
  }

  private async copySnapshot(): Promise<void> {
    const current: (() => boolean) | undefined = this.snapshotOwner;
    if (!current || !current() || this.snapshot.length === 0) { return; }
    let message: ResourceStr = $r('app.string.ui_account_insights_copied_json');
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.snapshot);
      await pasteboard.getSystemPasteboard().setData(data);
    } catch (_) {
      message = $r('app.string.ui_ai_copy_error');
    }
    if (current()) {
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
