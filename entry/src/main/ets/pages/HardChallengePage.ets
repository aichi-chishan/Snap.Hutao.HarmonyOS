/**
 * HardChallengePage.ets（@Entry）
 * 幽境危战：档位切换（单挑/多人）、难度档 Segmented、各挑战卡（名称/用时/队内角色/最佳角色/怪物、挑战项）。
 * 数据源：hard_challenge 接口（need_detail=true）。
 */
import { EmbeddedBack } from '../common/DesktopNavigation';
import { LengthMetrics } from '@kit.ArkUI';
import { HardChallengeViewModel } from '../viewmodel/HardChallengeViewModel';
import { HardChallengeChallenge, HardChallengeSimpleAvatar, HardChallengeBestAvatar, HardChallengeMonsterTag, HardChallengeTeam } from '../model/HardChallenge';
import { ChallengePeriod } from '../model/ChallengePeriod';
import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengeArchiveViewModel } from '../viewmodel/ChallengeArchiveViewModel';
import { ChallengeArchivePicker } from '../components/ChallengeArchivePicker';
import { ChallengeEnemyPortrait } from '../components/ChallengeEnemyPortrait';
import { RiskUiHelper } from '../common/RiskUiHelper';
import { PageToolbar } from '../components/PageToolbar';
import { ChallengePeriodActions, ChallengePeriodRail, ChallengePeriodTabs } from '../components/ChallengePeriodRail';
import { NavIcon } from '../components/NavIcon';
import { AssetIcon } from '../components/AssetIcon';
import { WikiMetaService } from '../service/WikiMetaService';
import { MetaIcon } from '../components/MetaIcon';
import { PageBackdrop } from '../components/PageBackdrop';
import { Logger } from '../common/Logger';
import { AppButtonModifier, CardSurfaceModifier, UiSurface } from '../common/UiSurface';

@Component
export struct HardChallengePage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('helpLocaleVersion') @Watch('loadIcons') localeVersion: number = 0;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
  @Prop embedMode: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  embeddedBack: EmbeddedBack | undefined = undefined;
  private releaseEmbeddedBack: (() => void) | undefined = undefined;
  @StorageProp('currentUid') @Watch('onOwnerChanged') currentUid: string = '';
  @StorageProp('currentUserId') @Watch('onOwnerChanged') ownerId: number = 0;
  @StorageProp('isLoggedIn') @Watch('onOwnerChanged') isLoggedIn: boolean = false;
  @StorageProp('challengeDataVersion') @Watch('onOwnerChanged') historyVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('onOwnerChanged') restoreVersion: number = 0;
  @State private archives: ChallengeArchiveViewModel = new ChallengeArchiveViewModel();
  @State vm: HardChallengeViewModel = new HardChallengeViewModel();
  @State isWide: boolean = false;
  @State challengeColumns: number = 1;
  @State iconRevision: number = 0;
  @State private sourceRevision: number = 0;
  @State detailOpen: boolean = false;
  @State showStatistics: boolean = false;
  @State pendingPeriodId: number = 0;
  private selectionVersion: number = 0;
  private feedbackVersion: number = 0;
  private readonly detailScroller: Scroller = new Scroller();
  private attached: boolean = false;
  private ownerTimer: number = -1;
  private iconSequence: number = 0;

  onOwnerChanged(): void {
    if (!this.attached) { return; }
    this.archives.refresh('hard_challenge');
    this.changeSource();
  }

  private changeSource(archive?: ChallengeArchive): void {
    if (!this.attached) { return; }
    this.selectionVersion++;
    this.sourceRevision++;
    this.vm.invalidate();
    this.vm = new HardChallengeViewModel(archive);
    this.showPeriods();
    this.pendingPeriodId = 0;
    clearTimeout(this.ownerTimer);
    this.ownerTimer = setTimeout((): void => { this.loadData(); }, 0);
  }

  aboutToAppear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = this.embeddedBack?.attach(8, (): boolean => this.onBackPress());
    this.attached = true;
    this.archives.refresh('hard_challenge');
    this.loadData();
  }

  aboutToDisappear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = undefined;
    this.attached = false;
    this.archives.invalidate();
    clearTimeout(this.ownerTimer);
    this.iconSequence++;
    this.vm.invalidate();
  }

  /** 页面显示：风控已由 service 层统一验证窗消化（tryResolveRisk），此处仅保留兜底重放 */
  private onRouteVisibility(): void {
    if (this.routeVisible) { this.onPageShow(); }
    else { this.feedbackVersion++; }
  }

  onPageShow(): void {
    if (this.vm.archive === undefined && RiskUiHelper.hasPendingChallenge()) {
      this.refreshData(false);
    }
  }

  loadData(): void {
    this.loadIcons();
    const vm: HardChallengeViewModel = this.vm;
    if (this.showStatistics && vm.archive === undefined) { vm.loadPopularity(this.currentUid, false); }
    vm.initialize(this.currentUid);
  }

  private loadIcons(): void {
    if (!this.attached) { return; }
    const vm: HardChallengeViewModel = this.vm;
    const sequence: number = ++this.iconSequence;
    WikiMetaService.ensureIconMaps().then((): void => {
      if (this.attached && this.vm === vm && sequence === this.iconSequence) { this.iconRevision++; }
    }).catch((): void => { Logger.warn('HardChallengePage', 'local avatar icons unavailable'); });
  }

  private onChallengeAreaChange(width: number): void {
    if (Number.isFinite(width) && width > 0) { this.challengeColumns = Math.min(3, Math.max(1, Math.floor((width + 10) / 270))); }
  }

  private monsterHint(challenge: HardChallengeChallenge): string {
    if (!challenge.monster.desc.trim()) { return ''; }
    try { return this.getUIContext().getHostContext()?.resourceManager.getStringSync($r('app.string.challenge_enemy_details').id) ?? ''; }
    catch (_) { return ''; }
  }

  private showMonsterDetails(challenge: HardChallengeChallenge): void {
    const description: string = WikiMetaService.cleanText(challenge.monster.desc);
    if (description.length === 0) { return; }
    this.getUIContext().getPromptAction().showDialog({ systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
      title: challenge.monster.name || challenge.name, message: description,
      buttons: [{ text: $r('app.string.ui_action_close'), color: $r('app.color.text_primary') }],
    }).catch((): void => {});
  }

  private damageIcon(best: HardChallengeBestAvatar): string {
    return WikiMetaService.sideIconOfAvatar(best.avatarId) || (this.vm.archive === undefined ? best.image : '') ||
      WikiMetaService.iconOfAvatar(best.avatarId) || WikiMetaService.iconOfAvatarName(best.name);
  }

  private async refreshData(announce: boolean): Promise<void> {
    if (!this.attached || !this.routeVisible || this.vm.archive !== undefined || !this.isLoggedIn ||
      !this.currentUid || (announce && this.vm.loading)) { return; }
    const vm: HardChallengeViewModel = this.vm;
    const selection: number = this.selectionVersion;
    const feedback: number = ++this.feedbackVersion;
    await vm.load(this.currentUid);
    if (!this.attached || this.vm !== vm || this.selectionVersion !== selection) { return; }
    if (announce && this.routeVisible && feedback === this.feedbackVersion && vm.refreshFailed && vm.hasRecord()) {
      this.toast(this.failureLabel());
    }
  }

  private failureLabel(): Resource {
    if (!this.vm.refreshFailed) { return $r('app.string.challenge_read_failed'); }
    if (this.vm.needRiskVerify) { return $r('app.string.challenge_verify_retry'); }
    return this.vm.hasRecord() ? $r('app.string.announcement_retained') : $r('app.string.widget_failed');
  }

  private retryRecord(): () => void {
    const vm: HardChallengeViewModel = this.vm;
    const feedback: number = this.feedbackVersion;
    const selection: number = this.selectionVersion;
    return (): void => {
      if (!this.attached || !this.routeVisible || this.vm !== vm || feedback !== this.feedbackVersion ||
        selection !== this.selectionVersion || vm.loading || vm.hasRecord() || !vm.message) { return; }
      if (vm.refreshFailed) { this.refreshData(true); }
      else {
        this.feedbackVersion++;
        vm.initialize(this.currentUid);
      }
    };
  }

  @Builder
  failureNotice() {
    if (!this.vm.loading && this.vm.message.length > 0 && (!this.vm.refreshFailed || !this.vm.hasRecord())) {
      Row({ space: 8 }) {
        Text(this.failureLabel()).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        if (!this.vm.hasRecord()) {
          Button($r('app.string.common_retry'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .constraintSize({ minHeight: 44, maxWidth: '45%' }).hoverEffect(HoverEffect.Highlight)
            .enabled(this.routeVisible).onClick(this.retryRecord())
        }
      }.width('100%')
    }
  }

  /** Bind each tap to the displayed archive and record, including same-period replacements. */
  private modeAction(index: number): () => void {
    const owner: HardChallengeViewModel = this.vm;
    const version: number = owner.recordVersion;
    const source: number = this.sourceRevision;
    return (): void => {
      if (this.attached && this.routeVisible && this.sourceRevision === source &&
        this.vm === owner && this.pendingPeriodId === 0) {
        owner.selectMode(index, version);
      }
    };
  }

  @Builder
  modeChip(index: number) {
    Button(index === 0 ? '单人挑战' : '联机挑战', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
      .layoutWeight(1).height(44).fontSize(13).borderRadius(6)
      .fontColor(this.vm.modeIndex === index ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
      .backgroundColor(this.vm.modeIndex === index && this.vm.single.hasData && this.vm.mp.hasData
        ? $r('app.color.app_primary_bg') : Color.Transparent)
      .accessibilitySelected(this.vm.modeIndex === index)
      .enabled(!this.vm.loading && this.pendingPeriodId === 0)
      .hoverEffect(HoverEffect.Highlight)
      .onClick(this.modeAction(index))
  }

  @Builder
  modeSelector() {
    Row({ space: 2 }) {
      if (this.vm.single.hasData) { this.modeChip(0) }
      if (this.vm.mp.hasData) { this.modeChip(1) }
    }
    .width('100%')
    .padding(2)
    .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
  }

  toast(msg: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1800 });
  }

  private shownPeriodId(): number {
    return this.pendingPeriodId > 0 ? this.pendingPeriodId : (this.vm.scheduleId);
  }

  private scrollDetailToTop(): void {
    if (this.isWide || this.detailOpen || this.vm.history.length === 0) {
      this.detailScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false });
    }
  }

  private selectPeriod(scheduleId: number): void {
    this.scrollDetailToTop();
    this.detailOpen = true;
    if (this.shownPeriodId() === scheduleId) { return; }
    this.pendingPeriodId = scheduleId;
    const selection: number = ++this.selectionVersion;
    const vm: HardChallengeViewModel = this.vm;
    vm.loadFromHistory(this.currentUid, scheduleId).then((): void => {
      if (!this.attached || this.vm !== vm || this.selectionVersion !== selection || this.pendingPeriodId !== scheduleId) { return; }
      this.pendingPeriodId = 0;
    });
  }

  private selectTab(statistics: boolean): void {
    this.scrollDetailToTop();
    this.showStatistics = statistics;
    if (statistics) {
      this.detailOpen = true;
      if (this.vm.archive === undefined) { this.vm.loadPopularity(this.currentUid, false); }
    }
  }

  private showPeriods(): void {
    this.detailOpen = false;
    this.showStatistics = false;
  }

  onBackPress(): boolean {
    if (!this.isWide && this.detailOpen && this.vm.history.length > 0) {
      this.showPeriods();
      return true;
    }
    if (this.vm.archive !== undefined) {
      this.changeSource();
      return true;
    }
    return false;
  }

  @Builder
  toolbarLeading() {
    if (!this.isLoggedIn && this.vm.archive === undefined) {
      Text($r('app.string.ui_nav_challenge')).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(1)
    } else if (!this.isWide && this.detailOpen && this.vm.history.length > 0) {
      Button($r('app.string.challenge_archive_seasons'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
        .height(44).fontSize(13).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
        .padding({ left: 6, right: 6 }).hoverEffect(HoverEffect.Highlight).accessibilityText($r('app.string.challenge_back_to_seasons'))
        .onClick(() => this.showPeriods())
      Text(this.showStatistics ? $r('app.string.ui_spiral_abyss_hutao_statistics') : $r('app.string.challenge_archive_period'))
        .layoutWeight(1)
        .fontSize(13).fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    } else {
      ChallengePeriodTabs({ statistics: this.showStatistics,
        onSelect: (value: boolean): void => { this.selectTab(value); } })
    }
  }

  @Builder
  toolbarActions() {
    if (this.isLoggedIn || this.vm.archive !== undefined) {
      ChallengePeriodActions({ split: this.isWide, imported: this.vm.archive !== undefined,
        routeVisible: this.routeVisible, sourceRevision: this.sourceRevision,
        recordVersion: this.vm.recordVersion, selectedId: this.shownPeriodId(),
        refreshEnabled: this.vm.archive === undefined && this.currentUid.length > 0 && !this.vm.loading,
        detailOpen: this.detailOpen && this.vm.history.length > 0, statistics: this.showStatistics,
        onInsights: (): void => { this.getUIContext().getRouter().pushUrl({ url: 'pages/AccountInsightsPage' }).catch(() => {}); },
        onRefresh: (): void => { this.refreshData(true); },
        onSwitchTab: (): void => { this.selectTab(!this.showStatistics); } })
    }
  }

  @Builder
  loginGuide() {
    Column({ space: 14 }) {
      NavIcon({ name: 'HardChallenge', iconSize: 60 })
      Text($r('app.string.challenge_archive_login'))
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

  private avatarPortrait(avatar: HardChallengeSimpleAvatar): string {
    return WikiMetaService.iconOfAvatar(avatar.avatarId) || WikiMetaService.iconOfAvatarName(avatar.name) ||
      (this.vm.archive === undefined && avatar.image.startsWith('https://') ? avatar.image : '');
  }

  @Builder
  avatarCircle(avatar: HardChallengeSimpleAvatar, period: boolean) {
    Column({ space: 4 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack() {
          if (this.avatarPortrait(avatar).length > 0) {
            MetaIcon({ category: 'AvatarIcon', name: this.avatarPortrait(avatar), iconSize: 48, previewOnly: true, circular: true })
          } else if (AssetIcon.elemName(avatar.element).length > 0) {
            AssetIcon({ name: AssetIcon.elemName(avatar.element), iconSize: 36 })
          } else {
            NavIcon({ name: 'AvatarProperty', iconSize: 36 })
          }
        }.width(48).height(48).opacity(period && avatar.isPlus === false ? 0.4 : 1)
        if (period && avatar.isPlus === true) {
          Text('★').fontSize(12).fontColor($r('app.color.on_accent'))
            .width(18).height(18).borderRadius(9).textAlign(TextAlign.Center)
            .backgroundColor($r('app.color.app_primary'))
            .accessibilityText($r('app.string.challenge_ranked'))
        }
      }
      Text(WikiMetaService.nameOfAvatarId(avatar.avatarId) || avatar.name)
        .fontSize(11).fontColor($r('app.color.text_secondary'))
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
    }.width(66)
  }

  @Builder
  challengeCard(challenge: HardChallengeChallenge) {
    Column({ space: 9 }) {
      Row() {
        ChallengeEnemyPortrait({ recordedName: challenge.monster.name, recordedIcon: challenge.monster.icon,
          monsterId: challenge.monster.monsterId, monsterLevel: challenge.monster.level,
          fallbackName: challenge.name, boss: true,
          routeVisible: this.routeVisible }).reuseId('HardChallengeEnemy')
      }
      .width('100%')
      .constraintSize({ minHeight: 66 })
      .focusable(challenge.monster.desc.trim().length > 0).hoverEffect(HoverEffect.Highlight)
      .accessibilityDescription(this.monsterHint(challenge))
      .onClick(() => this.showMonsterDetails(challenge))

      Row() {
        Text($r('app.string.ui_hard_challenge_time')).fontSize(12).fontColor($r('app.color.text_secondary'))
        Blank()
        Text(HardChallengePage.formatSeconds(challenge.second)).fontSize(13).fontColor($r('app.color.text_primary'))
      }
      .width('100%')
      .padding(8)
      .border({ width: 1, radius: 6, color: $r('app.color.card_stroke') })

      ForEach(challenge.teams, (team: HardChallengeTeam) => {
        GridRow({ columns: 4, gutter: 4 }) {
          ForEach(team.avatars, (avatar: HardChallengeSimpleAvatar) => {
            GridCol() { this.teamAvatar(avatar) }
          }, (avatar: HardChallengeSimpleAvatar, index: number): string => `${index}_${avatar.avatarId}`)
        }.width('100%')
      }, (team: HardChallengeTeam, index: number): string => `${index}_${team.avatars[0]?.avatarId ?? 0}`)

      ForEach(challenge.bestAvatars, (best: HardChallengeBestAvatar) => {
        this.damageRow(best)
      }, (best: HardChallengeBestAvatar, index: number): string => `${index}_${best.avatarId}_${best.type}`)

      if (challenge.monster.tags.length > 0) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(4), cross: LengthMetrics.vp(4) } }) {
          ForEach(challenge.monster.tags, (tag: HardChallengeMonsterTag) => {
            Text(WikiMetaService.cleanText(tag.desc)).fontSize(10).fontColor($r('app.color.notice_text'))
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .border({ width: 1, radius: 5, color: $r('app.color.divider') })
          }, (tag: HardChallengeMonsterTag): string => `${tag.type}_${tag.desc}`)
        }.width('100%')
      }
    }
    .width('100%')
    .padding(10)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  teamAvatar(avatar: HardChallengeSimpleAvatar) {
    Column({ space: 2 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        if (WikiMetaService.iconOfAvatar(avatar.avatarId).length > 0) {
          MetaIcon({ category: 'AvatarIcon', name: WikiMetaService.iconOfAvatar(avatar.avatarId), iconSize: 48, previewOnly: true })
        } else if (this.vm.archive === undefined && avatar.image.startsWith('https://')) {
          Image(avatar.image).width(48).height(48).objectFit(ImageFit.Cover)
        } else {
          NavIcon({ name: 'AvatarProperty', iconSize: 28 })
        }
        if (avatar.rank >= 0) {
          Text(String(avatar.rank)).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.image_foreground')).padding({ left: 3, right: 3 })
            .borderRadius(4).backgroundColor($r('app.color.image_scrim'))
        }
      }.width(48).height(48).borderRadius(5).clip(true)
        .backgroundColor(avatar.rarity >= 5 ? $r('app.color.five_star') : $r('app.color.four_star'))
      Text(WikiMetaService.nameOfAvatarId(avatar.avatarId) || avatar.name).fontSize(10).width('100%').textAlign(TextAlign.Center)
        .fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (avatar.level > 0) {
        Text(`Lv. ${avatar.level}`).fontSize(10).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Center)
  }

  @Builder
  damageRow(best: HardChallengeBestAvatar) {
    Row({ space: 5 }) {
      if (this.damageIcon(best).length > 0) {
        MetaIcon({ category: 'AvatarIcon', name: this.damageIcon(best), iconSize: 36 })
      }
      Text(HardChallengePage.bestTypeLabel(best.type))
        .fontSize(11).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(`${best.value}`).fontSize(13).fontColor($r('app.color.text_primary'))
    }
    .width('100%')
    .padding(7)
    .border({ width: 1, radius: 6, color: $r('app.color.card_stroke') })
  }

  private difficultyIcon(): string {
    const parts: string[] = this.vm.currentEntry().best.icon.split(',');
    return parts[parts.length - 1].trim();
  }

  @Builder
  difficultyView() {
    Row({ space: 8 }) {
      if (this.vm.archive === undefined && this.difficultyIcon().startsWith('https://')) {
        Image(this.difficultyIcon()).width(38).height(38).objectFit(ImageFit.Contain)
      } else {
        NavIcon({ name: 'HardChallenge', iconSize: 36 })
      }
      Column({ space: 3 }) {
        Text(this.difficultyTitle()).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
        if (this.vm.currentEntry().best.second > 0) {
          Text(HardChallengePage.formatSeconds(this.vm.currentEntry().best.second))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(10)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
  }

  @Builder
  blingSection() {
    if (this.vm.blings.length > 0) {
      Column({ space: 8 }) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
          space: { main: LengthMetrics.vp(10), cross: LengthMetrics.vp(4) } }) {
          Text($r('app.string.challenge_featured')).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          if (this.hasRankedAvatar()) {
            Row({ space: 4 }) {
              Text('★').fontSize(12).fontColor($r('app.color.app_primary_text'))
              Text($r('app.string.challenge_ranked')).fontSize(12).fontColor($r('app.color.text_secondary'))
            }
          }
        }.width('100%')
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(4), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.vm.blings, (avatar: HardChallengeSimpleAvatar) => {
            this.avatarCircle(avatar, true)
          }, (avatar: HardChallengeSimpleAvatar, index: number): string =>
            `hc_bling_${this.vm.recordVersion}_${index}_${avatar.avatarId}_${avatar.isPlus}_${this.iconRevision}_${this.sourceRevision}`)
        }.width('100%')
      }
      .width('100%')
      .padding(10)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
      .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
      .alignItems(HorizontalAlign.Start)
    }
  }

  private hasRankedAvatar(): boolean {
    return this.vm.blings.some((avatar: HardChallengeSimpleAvatar): boolean => avatar.isPlus === true);
  }

  @Builder
  popularityCard() {
    Column({ space: 8 }) {
      Row() {
        Text('当前人气角色')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Button(this.vm.popularityLoading ? $r('app.string.ui_common_loading') : $r('app.string.common_refresh'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).constraintSize({ minHeight: 44 })
          .fontSize(12)
          .enabled(this.currentUid.length > 0 && !this.vm.popularityLoading)
          .hoverEffect(HoverEffect.Highlight)
          .onClick(() => { this.vm.loadPopularity(this.currentUid); })
      }.width('100%')
      if (this.vm.popularityError.length > 0 && this.vm.popularity.length === 0) {
        Text($r('app.string.widget_failed')).fontSize(12).fontColor($r('app.color.text_secondary'))
      } else if (!this.vm.popularityLoading && this.vm.popularity.length === 0) {
        Text('暂无人气角色数据').fontSize(12).fontColor($r('app.color.text_secondary'))
      }
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
        ForEach(this.vm.popularity, (avatar: HardChallengeSimpleAvatar) => {
          this.avatarCircle(avatar, false)
        }, (avatar: HardChallengeSimpleAvatar) => `hc_pop_${avatar.avatarId}_${avatar.name}_${avatar.image}_${this.iconRevision}_${this.sourceRevision}`)
      }.width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(10)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  @Builder
  periodPanels() {
    Row() {
      if (this.vm.history.length > 0 && (this.isWide || !this.detailOpen)) {
        ChallengePeriodRail({ periods: this.vm.history, selectedId: this.shownPeriodId(), split: this.isWide, showNames: true,
          routeVisible: this.routeVisible, sourceRevision: this.sourceRevision,
          onSelect: (scheduleId: number): void => { this.selectPeriod(scheduleId); } })
      }
      if (this.isWide || this.detailOpen || this.vm.history.length === 0) {
        Scroll(this.detailScroller) {
          Column({ space: 10 }) {
            this.periodDetail()
          }
          .width('100%')
          .padding(12)
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .height('100%')
        .align(Alignment.TopStart)
        .scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(VerticalAlign.Top)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
    .clip(true)
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column({ space: 10 }) {
        PageToolbar({ embedMode: this.embedMode, leading: (): void => this.toolbarLeading(), trailing: (): void => this.toolbarActions() })
        if (this.archives.rows.length > 0 || this.archives.failed || this.vm.archive !== undefined) {
          ChallengeArchivePicker({
            routeVisible: this.routeVisible, sourceRevision: this.sourceRevision,
            options: this.archives, selectedUid: this.vm.archive?.uid ?? '',
            onSelect: (archive?: ChallengeArchive): void => {
              if (this.routeVisible) { this.changeSource(archive); }
            },
            onRetry: (): void => { this.archives.refresh('hard_challenge'); }
          })
        }
        if (!this.isLoggedIn && this.vm.archive === undefined) {
          this.loginGuide()
        } else {
          this.failureNotice()
          this.periodPanels()
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 12, right: 12, top: this.embedMode ? 8 : 0, bottom: 12 })
      .onAreaChange((_old: Area, area: Area): void => {
        const width: number = Number(area.width);
        if (Number.isFinite(width) && width > 0) { this.isWide = width >= 840; }
      })
    }
    .width('100%')
    .height('100%')
  }

  private static bestTypeLabel(type: string): string {
    switch (type) {
      case 'oneAttack':
        return '最强一击';
      case 'allAttack':
        return '最高总伤害';
      default:
        return '最佳';
    }
  }

  @Builder
  periodDetail() {
    if (this.vm.loading && (this.vm.scheduleId === 0 || this.pendingPeriodId > 0)) {
      Column({ space: 8 }) {
        LoadingProgress().width(32).height(32).color($r('app.color.app_primary'))
        Text($r('app.string.ui_common_loading')).fontSize(13).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding({ top: 48, bottom: 48 })
    } else {
      if (!this.showStatistics) { this.blingSection() }
      if (this.vm.single.hasData || this.vm.mp.hasData) {
        ForEach([this.vm.recordVersion], (version: number) => {
          this.modeSelector()
        }, (version: number): string => `hc_modes_${this.sourceRevision}_${version}`)
        this.difficultyView()
        if (!this.showStatistics) {
          GridRow({ columns: this.challengeColumns, gutter: 10 }) {
            ForEach(this.vm.currentEntry().challenges, (challenge: HardChallengeChallenge) => {
              GridCol() { this.challengeCard(challenge) }
            }, (challenge: HardChallengeChallenge, index: number): string =>
              `hc_${this.vm.recordVersion}_${this.vm.modeIndex}_${index}_${this.iconRevision}_${this.sourceRevision}`)
          }.width('100%').constraintSize({ maxWidth: 960 })
            .onAreaChange((_old: Area, area: Area): void => { this.onChallengeAreaChange(Number(area.width)); })
        }
      } else if (!this.vm.message) {
        Text(this.vm.archive !== undefined ? $r('app.string.challenge_archive_empty') :
          (this.vm.scheduleId > 0 ? '该期暂无本地战绩' : '暂无本地战绩，点击刷新获取'))
          .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%').padding({ top: 12 })
      }
      if (this.showStatistics && this.vm.archive === undefined) {
        this.popularityCard()
      }
    }
  }

  private difficultyTitle(): string {
    const difficulty: string = this.vm.currentEntry().best.difficultyLabel();
    return difficulty || (this.vm.modeIndex === 0 ? '单人挑战' : '联机挑战');
  }

  private static formatSeconds(sec: number): string {
    if (sec <= 0) {
      return '--';
    }
    return `${sec} 秒`;
  }
}

@Entry
@Component
struct HardChallengePageRoute {
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.backHandlers.consume(8); }

  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      HardChallengePage({ embeddedBack: this.backHandlers, routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
