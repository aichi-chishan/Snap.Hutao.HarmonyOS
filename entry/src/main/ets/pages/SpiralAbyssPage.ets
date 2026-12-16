/**
 * SpiralAbyssPage.ets（@Entry）
 * 深境螺旋：总览（总星数/最深楼层/战斗场次）+ 层列表（每层星级、每半场出战角色）。
 */
import { EmbeddedBack } from '../common/DesktopNavigation';
import { SpiralAbyssViewModel } from '../viewmodel/SpiralAbyssViewModel';
import { ChallengePeriod } from '../model/ChallengePeriod';
import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengeArchiveViewModel } from '../viewmodel/ChallengeArchiveViewModel';
import { ChallengeArchivePicker } from '../components/ChallengeArchivePicker';
import { SpiralAbyssData, SpiralAbyssFloor, SpiralAbyssLevel, SpiralAbyssAvatar, SpiralAbyssBattle, SpiralAbyssRank } from '../model/SpiralAbyss';
import { RiskUiHelper } from '../common/RiskUiHelper';
import { PageToolbar } from '../components/PageToolbar';
import { ChallengePeriodActions, ChallengePeriodRail, ChallengePeriodTabs } from '../components/ChallengePeriodRail';
import { NavIcon } from '../components/NavIcon';
import { MetaIcon } from '../components/MetaIcon';
import { PageBackdrop } from '../components/PageBackdrop';
import { WikiMetaService } from '../service/WikiMetaService';
import { TowerMetadataService, TowerBuff, TowerEffect, TowerWaveView, ChamberWaves, TowerMonsterView } from '../service/TowerMetadataService';
import { AppButtonModifier, CardSurfaceModifier, UiSurface } from '../common/UiSurface';

@Component
export struct SpiralAbyssPage {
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
  @State vm: SpiralAbyssViewModel = new SpiralAbyssViewModel();
  @State isWide: boolean = false;
  @State private sourceRevision: number = 0;
  @State detailOpen: boolean = false;
  @State showStatistics: boolean = false;
  @State showPeriodStats: boolean = false;
  @State pendingPeriodId: number = 0;
  @State iconRevision: number = 0;
  private iconSequence: number = 0;
  private selectionVersion: number = 0;
  private feedbackVersion: number = 0;
  private readonly detailScroller: Scroller = new Scroller();
  private attached: boolean = false;
  private ownerTimer: number = -1;

  onOwnerChanged(): void {
    if (!this.attached) { return; }
    this.archives.refresh('abyss');
    this.changeSource();
  }

  private changeSource(archive?: ChallengeArchive): void {
    if (!this.attached) { return; }
    this.selectionVersion++;
    this.sourceRevision++;
    this.vm.invalidate();
    this.vm = new SpiralAbyssViewModel(archive);
    this.showPeriods();
    this.pendingPeriodId = 0;
    clearTimeout(this.ownerTimer);
    this.ownerTimer = setTimeout((): void => { this.vm.initialize(this.currentUid); }, 0);
  }

  aboutToAppear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = this.embeddedBack?.attach(6, (): boolean => this.onBackPress());
    this.attached = true;
    this.archives.refresh('abyss');
    this.loadIcons();
    this.vm.initialize(this.currentUid);
  }

  aboutToDisappear(): void {
    this.releaseEmbeddedBack?.();
    this.releaseEmbeddedBack = undefined;
    this.attached = false;
    this.archives.invalidate();
    this.iconSequence++;
    clearTimeout(this.ownerTimer);
    this.vm.invalidate();
  }

  private loadIcons(): void {
    if (!this.attached) { return; }
    const sequence: number = ++this.iconSequence;
    WikiMetaService.ensureIconMaps().catch((): void => {}).then((): void => {
      if (this.attached && this.iconSequence === sequence) { this.iconRevision++; }
    });
  }

  private avatarPortrait(id: number, fallback: string): string {
    const local: string = WikiMetaService.iconOfAvatar(id);
    if (local.length > 0 || this.iconRevision === 0) { return local; }
    if (this.vm.archive === undefined && fallback.startsWith('https://')) { return fallback; }
    return /^UI_AvatarIcon_[A-Za-z0-9_-]+(\.png)?$/.test(fallback) ? fallback.replace(/\.png$/, '') : '';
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

  private async refreshData(announce: boolean): Promise<void> {
    if (!this.attached || !this.routeVisible || this.vm.archive !== undefined || !this.isLoggedIn ||
      !this.currentUid || (announce && this.vm.loading)) { return; }
    const vm: SpiralAbyssViewModel = this.vm;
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
    if (this.vm.refreshPartial) { return $r('app.string.challenge_partial'); }
    return this.vm.hasRecord() ? $r('app.string.announcement_retained') : $r('app.string.widget_failed');
  }

  private retryRecord(): () => void {
    const vm: SpiralAbyssViewModel = this.vm;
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

  toast(msg: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1800 });
  }

  private shownPeriodId(): number {
    return this.pendingPeriodId > 0 ? this.pendingPeriodId : (this.vm.abyss?.scheduleId ?? 0);
  }

  private scrollDetailToTop(): void {
    if (this.isWide || this.detailOpen || this.vm.history.length === 0) {
      this.detailScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false });
    }
  }

  private selectPeriod(scheduleId: number): void {
    this.showPeriodStats = false;
    this.scrollDetailToTop();
    this.detailOpen = true;
    if (this.shownPeriodId() === scheduleId) { return; }
    this.pendingPeriodId = scheduleId;
    const selection: number = ++this.selectionVersion;
    const vm: SpiralAbyssViewModel = this.vm;
    vm.loadFromHistory(this.currentUid, scheduleId).then((): void => {
      if (!this.attached || this.vm !== vm || this.selectionVersion !== selection || this.pendingPeriodId !== scheduleId) { return; }
      this.pendingPeriodId = 0;
    });
  }

  private selectTab(statistics: boolean): void {
    this.showPeriodStats = false;
    this.scrollDetailToTop();
    this.showStatistics = statistics;
    if (statistics) { this.detailOpen = true; }
  }

  private showPeriods(): void {
    this.showPeriodStats = false;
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
      Text($r('app.string.ui_nav_abyss')).fontSize(16).fontWeight(FontWeight.Medium)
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
      NavIcon({ name: 'SpiralAbyss', iconSize: 60 })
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

  private overviewRange(): string {
    const abyss: SpiralAbyssData | undefined = this.vm.abyss;
    if (abyss === undefined) { return ''; }
    const period: ChallengePeriod | undefined = this.vm.history.find((row: ChallengePeriod): boolean =>
      row.scheduleId === abyss.scheduleId);
    return period === undefined ? ChallengePeriod.dateRange(abyss.startTime, abyss.endTime) :
      ChallengePeriod.dateRange(period.startTime, period.endTime);
  }

  @Builder
  overviewCard() {
    Column({ space: 10 }) {
      Row() {
        this.overviewCell(0)
        this.overviewCell(1)
        this.overviewCell(2)
      }
      .width('100%')
      if (this.vm.abyss !== undefined) {
        Text(this.overviewRange())
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(12)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /** 槽位单参：值/标签在渲染期读状态（多参 @Builder 传可变值内部 UI 不刷新，见 AGENTS.md） */
  @Builder
  overviewCell(slot: number) {
    Column({ space: 2 }) {
      Text(this.overviewValue(slot))
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.app_primary_text'))
      Text(this.overviewLabel(slot))
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
    }
    .alignItems(HorizontalAlign.Center)
    .layoutWeight(1)
  }

  private overviewValue(slot: number): string {
    const abyss: SpiralAbyssData | undefined = this.vm.abyss;
    if (abyss === undefined) { return ''; }
    if (slot === 0) { return `${abyss.totalStar}`; }
    if (slot === 1) { return abyss.maxFloor.length > 0 ? abyss.maxFloor : '--'; }
    return `${abyss.totalWinTimes}/${abyss.totalBattleTimes}`;
  }

  private overviewLabel(slot: number): string {
    return slot === 0 ? '总星数' : (slot === 1 ? '最深楼层' : '获胜/挑战');
  }

  @Builder
  floorSection(floor: SpiralAbyssFloor) {
    Column({ space: 10 }) {
      Row() {
        Text(`第 ${floor.index} 层`).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Blank()
        if (floor.hasRecord) {
          Text(`★ ${floor.star}`).fontSize(13).fontColor($r('app.color.notice_text'))
        }
      }.width('100%')

      if (this.disordersFor(floor.index).length > 0) {
        this.disorderTexts(floor.index, 0)
      } else if (this.disordersFor(floor.index, 1).length > 0 || this.disordersFor(floor.index, 2).length > 0) {
        if (this.isWide) {
          Row({ space: 12 }) {
            Column() { this.disorderTexts(floor.index, 1) }.layoutWeight(1)
            Column() { this.disorderTexts(floor.index, 2) }.layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top)
        } else {
          this.disorderTexts(floor.index, 1)
          this.disorderTexts(floor.index, 2)
        }
      }

      ForEach(floor.levels, (level: SpiralAbyssLevel) => {
        Divider().width('100%').color($r('app.color.divider'))
        this.chamberSection(level, TowerMetadataService.wavesOf(this.vm.abyss?.scheduleId ?? 0, floor.index, level.index))
      }, (level: SpiralAbyssLevel): string => `${this.vm.recordVersion}_${floor.index}_${level.index}`)
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('app.color.card_inner_tint'))
    .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
  }

  @Builder
  chamberSection(level: SpiralAbyssLevel, chamber: ChamberWaves) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(`第 ${level.index} 间`).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        if (chamber.monsterLevel > 0) {
          Text(`Lv. ${chamber.monsterLevel}`).fontSize(12).fontColor($r('app.color.text_secondary'))
        }
        Blank()
        if (level.hasRecord) {
          Text(`★ ${level.star}`).fontSize(13).fontColor($r('app.color.notice_text'))
        }
      }.width('100%')
      if (this.isWide) {
        Row({ space: 12 }) {
          Column() { this.battleHalf(level, chamber, 1) }.layoutWeight(1)
          Column() { this.battleHalf(level, chamber, 2) }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.battleHalf(level, chamber, 1)
        this.battleHalf(level, chamber, 2)
      }
    }.width('100%').padding({ top: 2, bottom: 4 })
  }

  @Builder
  disorderTexts(floorIndex: number, half: number) {
    if (this.disordersFor(floorIndex, half).length > 0) {
      Column({ space: 3 }) {
        if (half > 0) {
          Text(half === 1 ? '上半' : '下半').fontSize(12).fontColor($r('app.color.text_primary')).width('100%')
        }
        ForEach(this.disordersFor(floorIndex, half), (description: string) => {
          Text(description).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }, (description: string, index: number): string => `${index}_${description}`)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  private battleOf(level: SpiralAbyssLevel, half: number): SpiralAbyssBattle | undefined {
    return level.battles.find((battle: SpiralAbyssBattle): boolean => battle.index === half);
  }

  @Builder
  battleHalf(level: SpiralAbyssLevel, chamber: ChamberWaves, half: number) {
    Column({ space: 6 }) {
      Text(half === 1 ? '上半' : '下半').fontSize(12).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      if ((this.battleOf(level, half)?.avatars.length ?? 0) > 0) {
        Text($r('app.string.ui_spiral_abyss_record_battle_avatars')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.battleOf(level, half)?.avatars ?? [], (avatar: SpiralAbyssAvatar) => {
            this.avatarChip(avatar)
          }, (avatar: SpiralAbyssAvatar, index: number): string => `${index}_${avatar.id}_${this.iconRevision}`)
        }.width('100%')
      }
      if ((this.battleOf(level, half)?.timestamp ?? 0) > 0) {
        Text(SpiralAbyssPage.formatBattleTime(this.battleOf(level, half)?.timestamp ?? 0))
          .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
      }
      this.gadgetHint(half === 1 ? chamber.upperGadget : chamber.lowerGadget)
      ForEach(half === 1 ? chamber.upper : chamber.lower, (wave: TowerWaveView, index: number) => {
        Column({ space: 4 }) {
          Text(wave.label).fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(wave.monsters, (monster: TowerMonsterView, monsterIndex: number) => {
              this.waveMonster(monster, wave.monsterLevel)
            }, (monster: TowerMonsterView, monsterIndex: number): string => `${monsterIndex}_${monster.name}`)
          }.width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (wave: TowerWaveView, index: number): string => `${index}_${wave.label}`)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  gadgetHint(gadget: TowerEffect) {
    if (gadget.name.length > 0 && gadget.description.length > 0) {
      Button(gadget.name, { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .constraintSize({ minHeight: 44, maxWidth: '100%' })
        .hoverEffect(HoverEffect.Highlight)
        .onClick((): void => { this.showMechanism(gadget.name, gadget.description); })
    } else if (gadget.name.length > 0 || gadget.description.length > 0) {
      Text(gadget.name || gadget.description).fontSize(12).fontColor($r('app.color.text_secondary'))
    }
  }

  private showMechanism(title: string, description: string): void {
    try {
      this.getUIContext().getPromptAction().showDialog({
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        title: title, message: description,
        buttons: [{ text: $r('app.string.ui_action_close'), color: $r('app.color.text_primary') }]
      }).catch((): void => {});
    } catch (_) { /* Dialog host already removed. */ }
  }

  private showEnemy(monster: TowerMonsterView, level: number): void {
    const details: string[] = [level > 0 ? `Lv. ${level}  ×${monster.count}` : `×${monster.count}`];
    if (monster.attackMonolith) {
      try {
        const warning: string = this.getUIContext().getHostContext()?.resourceManager.getStringSync(
          $r('app.string.challenge_monolith').id) ?? '';
        if (warning.length > 0) { details.push(warning); }
      } catch (_) { /* Keep the remaining enemy details readable. */ }
    }
    for (const affix of monster.affixes) {
      details.push(`${affix.name}\n${affix.description}`.trim());
    }
    this.showMechanism(monster.name, details.join('\n\n'));
  }

  @Builder
  waveMonster(monster: TowerMonsterView, level: number) {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Stack() {
        if (monster.icon.length > 0) {
          MetaIcon({ category: 'MonsterIcon', name: monster.icon, iconSize: 38, circular: true, passive: true })
        } else {
          Text(monster.name.substring(0, 1)).fontSize(12).fontColor($r('app.color.text_primary'))
            .width(38).height(38).textAlign(TextAlign.Center).borderRadius(19).backgroundColor($r('app.color.notice_bg'))
        }
      }.width(44).height(44).border({ radius: 22, width: monster.attackMonolith || monster.affixes.length > 0 ? 2 : 0,
        color: monster.attackMonolith ? $r('app.color.notice_text') : $r('app.color.danger_text') })
      if (monster.count > 1) {
        Text(`×${monster.count}`).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.image_foreground'))
          .padding({ left: 3, right: 3 }).borderRadius(4).backgroundColor($r('app.color.image_scrim'))
      }
    }.margin({ right: 5, bottom: 2 }).borderRadius(8)
      .accessibilityText(`${monster.name} ×${monster.count}`)
      .focusable(true).hoverEffect(HoverEffect.Highlight)
      .onClick((): void => { this.showEnemy(monster, level); })
  }

  @Builder
  avatarChip(av: SpiralAbyssAvatar) {
    Column({ space: 2 }) {
      if (this.avatarPortrait(av.id, av.icon).length > 0) {
        MetaIcon({ category: 'AvatarIcon', name: this.avatarPortrait(av.id, av.icon), iconSize: 38 })
          .borderRadius(5).clip(true).accessibilityText(WikiMetaService.nameOfAvatarId(av.id))
      } else {
        NavIcon({ name: 'AvatarProperty', iconSize: 38 })
      }
      if (av.level > 0) {
        Text(`Lv.${av.level}`).fontSize(9).fontColor($r('app.color.text_secondary'))
      }
    }
    .padding(3)
    .backgroundColor($r('app.color.card_inner_tint'))
    .border({ width: 1, radius: 6, color: $r('app.color.divider') })
    .margin({ right: 5, bottom: 2 })
    .alignItems(HorizontalAlign.Center)
  }

  /** 单行排行：标签 + 角色头像 + 数值（对齐 Windows 统计弹层卡）
   *  槽位单参 + 渲染期读状态：多参 @Builder 传可变数组时内部 UI 不随数据刷新（见 AGENTS.md） */
  @Builder
  rankRow(slot: number) {
    if (this.rankListOf(slot).length > 0) {
      Row({ space: 8 }) {
        Text(this.rankLabelOf(slot))
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .width(52)
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.rankListOf(slot), (r: SpiralAbyssRank) => {
            Column({ space: 2 }) {
              if (this.avatarPortrait(r.avatarId, r.avatarIcon).length > 0) {
                MetaIcon({ category: 'AvatarIcon', name: this.avatarPortrait(r.avatarId, r.avatarIcon),
                  iconSize: 30, circular: true }).accessibilityText(WikiMetaService.nameOfAvatarId(r.avatarId))
              } else {
                NavIcon({ name: 'AvatarProperty', iconSize: 30 })
              }
              Text(`${r.value}`)
                .fontSize(9)
                .fontColor($r('app.color.text_secondary'))
            }.margin({ right: 6, bottom: 3 })
          }, (r: SpiralAbyssRank, ri: number): string =>
            `rank_${this.vm.recordVersion}_${slot}_${r.avatarId}_${ri}_${r.value}_${this.iconRevision}_${this.sourceRevision}`)
        }.layoutWeight(1)
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
    }
  }

  private rankLabelOf(slot: number): string {
    const labels: string[] = ['出战次数', '击败', '伤害', '承伤', '元素战技', '元素爆发'];
    return labels[slot] ?? '';
  }

  private rankListOf(slot: number): SpiralAbyssRank[] {
    const abyss: SpiralAbyssData | undefined = this.vm.abyss;
    if (abyss === undefined) { return []; }
    if (slot === 0) { return abyss.revealRank; }
    if (slot === 1) { return abyss.defeatRank; }
    if (slot === 2) { return abyss.damageRank; }
    if (slot === 3) { return abyss.takeDamageRank; }
    if (slot === 4) { return abyss.normalSkillRank; }
    return abyss.energySkillRank;
  }

  /** 深境统计卡（本期 6 项排行；对齐 Windows 分期详情右上统计弹层） */
  @Builder
  statsCard() {
    if (this.hasRanks()) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          NavIcon({ name: 'SpiralAbyss', iconSize: 16 })
          Text($r('app.string.ui_spiral_abyss_hutao_statistics'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Blank()
          Text(this.vm.abyss?.maxFloor ? `最深 ${this.vm.abyss.maxFloor}` : '')
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        this.rankRow(0)
        this.rankRow(1)
        this.rankRow(2)
        this.rankRow(3)
        this.rankRow(4)
        this.rankRow(5)
      }
      .width('100%')
      .padding(14)
      .borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .border({ width: 1, color: $r('app.color.card_stroke') })
    }
  }

  private hasRanks(): boolean {
    for (let slot: number = 0; slot < 6; slot++) {
      if (this.rankListOf(slot).length > 0) { return true; }
    }
    return false;
  }

  /** 渊月祝福（塔元数据优先，API 解析兜底） */
  abyssBuff(): TowerBuff {
    const tower: TowerBuff = TowerMetadataService.buffOf(this.vm.abyss !== undefined ? this.vm.abyss.scheduleId : 0);
    if (tower.name.length > 0) {
      return tower;
    }
    const out: TowerBuff = new TowerBuff();
    out.name = this.vm.abyss !== undefined ? this.vm.abyss.buffName : '';
    out.description = this.vm.abyss !== undefined ? this.vm.abyss.buffDesc : '';
    if (out.description.length > 0) {
      out.descriptions.push(out.description);
    }
    return out;
  }

  /** 本层地脉紊乱（塔元数据；无数据返回空集合） */
  disordersFor(floorIndex: number, half: number = 0): string[] {
    if (this.vm.abyss === undefined) {
      return [];
    }
    return TowerMetadataService.floorDisorders(this.vm.abyss.scheduleId, floorIndex, half);
  }

  /** 战斗时间使用国服时区。 */
  static formatBattleTime(ts: number): string {
    const d: Date = ChallengePeriod.serverDate(ts);
    return `${ChallengePeriod.dateTime(ts)}:${String(d.getUTCSeconds()).padStart(2, '0')}`;
  }

  @Builder
  periodPanels() {
    Row() {
      if (this.vm.history.length > 0 && (this.isWide || !this.detailOpen)) {
        ChallengePeriodRail({ periods: this.vm.history, selectedId: this.shownPeriodId(), split: this.isWide,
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
            onRetry: (): void => { this.archives.refresh('abyss'); }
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

  @Builder
  periodDetail() {
    if (this.vm.loading && (this.vm.abyss === undefined || this.pendingPeriodId > 0)) {
      Column({ space: 8 }) {
        LoadingProgress().width(32).height(32).color($r('app.color.app_primary'))
        Text($r('app.string.ui_common_loading')).fontSize(13).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding({ top: 48, bottom: 48 })
    } else {
      if (this.vm.abyss === undefined) {
        if (!this.vm.message) {
          Text(this.vm.archive === undefined ? '暂无本地战绩，点击刷新获取当期与上期' : $r('app.string.challenge_archive_empty'))
            .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%').padding({ top: 16 })
        }
      } else if (this.showStatistics) {
        if (!this.vm.publishedOnly && this.vm.abyss.isUnlock) {
          this.overviewCard()
          this.statsCard()
        } else if (!this.vm.message) {
          Text('该期暂无本地统计').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        }
      } else {
        this.blessingCard()
        if (this.vm.publishedOnly) {
          if (!this.vm.message) {
            Text('该期暂无本地战绩').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          }
        } else if (!this.vm.abyss.isUnlock) {
          Text('深境螺旋尚未解锁').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        }
        this.floorSelector()
        ForEach(this.vm.selectedFloors(), (floor: SpiralAbyssFloor) => {
          this.floorSection(floor)
        }, (floor: SpiralAbyssFloor): string => `${this.vm.recordVersion}_${floor.index}_${this.sourceRevision}`)
      }
    }
  }

  @Builder
  blessingCard() {
    if (this.abyssBuff().name.length > 0 || this.abyssBuff().descriptions.length > 0) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text(this.abyssBuff().name).fontSize(19).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          if (!this.vm.publishedOnly && this.vm.abyss?.isUnlock === true) {
            Button($r('app.string.ui_spiral_abyss_statistics'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(44).fontSize(12).fontColor($r('app.color.app_primary_text'))
              .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
              .onClick(() => { this.showPeriodStats = !this.showPeriodStats; })
              .bindPopup(this.showPeriodStats, {
                builder: (): void => { this.periodStatsPopup(); },
                width: this.isWide ? 410 : '90%', placement: Placement.BottomRight, autoCancel: true, focusable: true,
                backgroundBlurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
                systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
                popupColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
                onStateChange: (event: PopupStateChangeParam): void => { if (!event.isVisible) { this.showPeriodStats = false; } }
              })
          }
        }.width('100%')
        ForEach(this.abyssBuff().descriptions, (description: string) => {
          Text(description).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
        }, (description: string, index: number): string => `${index}_${description}`)
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('app.color.card_inner_tint'))
      .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
    }
  }

  @Builder
  periodStatsPopup() {
    if (this.vm.abyss !== undefined) {
      Scroll() {
        Column({ space: 6 }) {
          this.overviewCard()
          this.statsCard()
        }.width('100%').padding(8)
      }.width('100%').constraintSize({ maxHeight: 420 }).scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }
  }

  @Builder
  floorSelector() {
    if (this.vm.floors.length > 0) {
      if (this.isWide || this.vm.floors.length <= 4) {
        this.floorTabs()
      } else {
        Scroll() { this.floorTabs() }
          .width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
          .fadingEdge(true, UiSurface.scrollEdge(true))
      }
    }
  }

  private floorAction(index: number): () => void {
    const owner: SpiralAbyssViewModel = this.vm;
    const version: number = owner.recordVersion;
    const source: number = this.sourceRevision;
    return (): void => {
      if (this.attached && this.routeVisible && this.vm === owner && this.sourceRevision === source &&
        !owner.loading && owner.recordVersion === version && this.pendingPeriodId === 0) {
        owner.selectFloor(index);
      }
    };
  }

  @Builder
  floorTabs() {
    Row({ space: 2 }) {
      ForEach(this.vm.floors, (floor: SpiralAbyssFloor) => {
        Button(`第 ${floor.index} 层`, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .layoutWeight(this.isWide || this.vm.floors.length <= 4 ? 1 : 0)
          .height(44).fontSize(13).borderRadius(6)
          .fontColor(this.vm.selectedFloorIndex === floor.index ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
          .backgroundColor(this.vm.selectedFloorIndex === floor.index ? $r('app.color.app_primary_bg') : Color.Transparent)
          .accessibilitySelected(this.vm.selectedFloorIndex === floor.index)
          .hoverEffect(HoverEffect.Highlight)
          .onClick(this.floorAction(floor.index))
      }, (floor: SpiralAbyssFloor): string => `floor_${this.sourceRevision}_${this.vm.recordVersion}_${floor.index}`)
    }
    .width('100%')
    .padding(2)
    .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') })
  }
}

@Entry
@Component
struct SpiralAbyssPageRoute {
  private readonly backHandlers: EmbeddedBack = new EmbeddedBack();

  onBackPress(): boolean { return this.backHandlers.consume(6); }

  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      SpiralAbyssPage({ embeddedBack: this.backHandlers, routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
