/**
 * CalendarPage.ets（@Entry）
 * 活动日历：周视图（生日角色 + 当日可刷天赋/武器材料，对齐 Windows CalendarCard）
 * + 按时间排序列表（活动/卡池/签到条目）；周视图与材料不依赖登录。
 */
import { LengthMetrics } from '@kit.ArkUI';
import { ActivityLabels } from '../components/ActivityLabels';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { CalendarViewModel } from '../viewmodel/CalendarViewModel';
import { ActCalendarEntry, ActCalendarType, ActRewardEntry } from '../model/ActCalendarEntry';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { CalendarWeekDay, CalendarWeekService, CalendarBirthday,
  CalendarWeekMaterial, CalendarMaterialConsumer } from '../service/CalendarWeekService';
import { Loading } from '../components/Loading';
import { EmptyState } from '../components/EmptyState';
import { ErrorHint } from '../components/ErrorHint';
import { PageHeader } from '../components/PageHeader';
import { NavIcon } from '../components/NavIcon';
import { MetaIcon } from '../components/MetaIcon';
import { PageBackdrop } from '../components/PageBackdrop';
import { calendarDateLabel, calendarDayDescription, calendarWeekdayLabel } from '../components/CalendarWeekdayLabel';
import { CalendarConsumerFilter, CalendarConsumerGrid } from '../components/CalendarConsumerGrid';
import { openCalendarWiki } from '../components/CalendarWikiNavigation';
import {AppButtonModifier, CardSurfaceModifier, SelectMaterialModifier, UiSurface} from '../common/UiSurface';

const OFFSET_OPTIONS: SelectOption[] = GameCalendarRules.OFFSET_HOURS.map((hours: number): SelectOption =>
  ({ value: GameCalendarRules.offsetLabel(hours) }));

@Component
export struct CalendarPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
  @Prop embedMode: boolean = false;
  @Prop @Watch('onRouteVisibility') routeVisible: boolean = true;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('currentUid') @Watch('onOwnerChanged') currentUid: string = '';
  @StorageProp('currentUserId') @Watch('onOwnerChanged') currentUserId: number = 0;
  @StorageProp('isLoggedIn') @Watch('onOwnerChanged') isLoggedIn: boolean = false;
  @StorageProp('calendarSettingsVersion') @Watch('onCalendarSettingsChanged') calendarVersion: number = 0;
  @StorageProp('cultivationDataVersion') @Watch('onCalendarSettingsChanged') cultivationVersion: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('onCalendarSettingsChanged') localeVersion: number = 0;
  @State vm: CalendarViewModel = new CalendarViewModel();
  @State now: number = Date.now();
  @State isWide: boolean = false;
  /** 材料详情弹层（点击材料图标打开，展示消费者角色/武器） */
  @State selectedMat: CalendarWeekMaterial | undefined = undefined;
  @State showMatSheet: boolean = false;
  @State private materialColumns: number = 3;
  private attached: boolean = false;
  private activitiesPending: boolean = false;
  private openingCultivation: boolean = false;
  @StorageProp('appForeground') @Watch('tick') foreground: boolean = true;
  private visible: boolean = true;
  private readonly clock: AnnouncementClock = new AnnouncementClock((): void => this.tick());

  aboutToAppear(): void {
    this.attached = true;
    this.visible = this.routeVisible;
    this.vm.activateActivities();
    this.refresh();
    this.planNextTick();
  }

  private onRouteVisibility(): void {
    if (this.routeVisible) { this.onPageShow(); } else { this.onPageHide(); }
  }

  onPageShow(): void { if (this.routeVisible && !this.visible) { this.visible = true; this.tick(); } }
  onPageHide(): void {
    this.visible = false;
    this.clock.cancel();
    this.vm.suspendWeek();
    this.closeMaterial();
  }

  private planNextTick(): void {
    if (!this.attached || !this.visible || !this.foreground) { this.clock.cancel(); return; }
    const now: number = Date.now();
    this.now = now;
    const next: number = ActCalendarEntry.nextChange(this.vm.entries, now);
    if (!this.vm.week) { this.clock.schedule(next); return; }
    const offset: number = this.vm.week.offsetHours;
    const tomorrow: number = GameCalendarRules.startOfServerDay(GameCalendarRules.serverDay(now, offset) + 1, offset);
    this.clock.schedule(next > 0 ? Math.min(tomorrow, next) : tomorrow);
  }

  private tick(): void {
    this.planNextTick();
    if (!this.attached) { return; }
    if (!this.visible || !this.foreground) {
      this.vm.suspendWeek();
      this.closeMaterial();
      return;
    }
    if (this.activitiesPending) { this.loadData(); }
    if (this.vm.needsWeek(this.now)) { this.loadWeek(); }
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.activitiesPending = false;
    this.closeMaterial();
    this.clock.cancel();
    this.vm.dispose();
  }

  onOwnerChanged(): void {
    this.vm.clearActivities();
    this.planNextTick();
    this.loadData();
  }

  onCalendarSettingsChanged(): void {
    if (this.attached) { this.loadWeek(); }
  }

  private refresh(): void {
    this.loadWeek();
    this.loadData();
  }

  async loadWeek(): Promise<void> {
    if (!this.attached) { return; }
    if (!this.visible || !this.foreground) {
      this.vm.invalidateWeek();
      this.closeMaterial();
      return;
    }
    const requestedAt: number = Date.now();
    const project: number | undefined = this.vm.week?.projectId;
    const selected: number = this.vm.selectedDateMs;
    const offset: number | undefined = this.vm.week?.offsetHours;
    this.now = requestedAt;
    const accepted: boolean = await this.vm.loadWeek(requestedAt);
    if (!accepted || !this.attached || !this.visible || !this.foreground || this.vm.weekLoading) { return; }
    this.planNextTick();
    if (!this.vm.weekFailed &&
      GameCalendarRules.serverDay(this.now, this.displayOffset()) !== GameCalendarRules.serverDay(requestedAt, this.displayOffset())) {
      this.clock.schedule(this.now + 1);
    }
    if (!this.showMatSheet || this.selectedMat === undefined) { return; }
    const material: CalendarWeekMaterial | undefined = this.vm.selectedDay()?.material(this.selectedMat.id);
    if (material === undefined || selected !== this.vm.selectedDateMs || project !== this.vm.week?.projectId ||
      offset !== this.vm.week?.offsetHours) {
      this.closeMaterial();
    } else { this.selectedMat = material; }
  }

  private selectDate(dateMs: number): void {
    if (this.canNavigate() && this.vm.chooseDay(dateMs)) { this.closeMaterial(); }
  }

  private openMaterial(id: number): void {
    if (!this.canNavigate()) { return; }
    const material: CalendarWeekMaterial | undefined = this.vm.selectMaterial(id);
    if (material === undefined) { return; }
    this.selectedMat = material;
    this.showMatSheet = true;
  }

  private closeMaterial(): void {
    this.showMatSheet = false;
    this.selectedMat = undefined;
  }

  private projectLabel(): Resource {
    const name: string = this.vm.week?.projectName?.trim() ?? '';
    return (this.vm.week?.projectId ?? 0) > 0 && name.length > 0 ?
      $r('app.string.calendar_plan', name) : $r('app.string.ui_nav_cultivation');
  }

  /** Push from the calendar so Back returns to the selected server date, including on wide windows. */
  private async openCultivation(): Promise<void> {
    if (!this.attached || !this.visible || !this.routeVisible || !this.foreground || this.showMatSheet ||
      this.openingCultivation || this.vm.week === undefined || this.vm.weekFailed) { return; }
    this.openingCultivation = true;
    try {
      await this.getUIContext().getRouter().pushUrl({ url: 'pages/CultivationPage' });
    } catch (_) {
      if (!this.attached || !this.visible) { return; }
      try {
        this.getUIContext().getPromptAction().showToast({
          message: $r('app.string.ui_open_failed'), systemMaterial: UiSurface.dialogMaterial()
        });
      } catch (_) { /* The window may already have closed. */ }
    } finally { this.openingCultivation = false; }
  }

  private canNavigate(): boolean {
    return this.attached && this.visible && this.routeVisible && this.foreground && !this.vm.weekLoading && !this.vm.weekFailed;
  }

  private async openBirthday(id: number): Promise<void> {
    if (!this.canNavigate() || !this.vm.selectedDay()?.hasBirthday(id)) { return; }
    await openCalendarWiki(this.getUIContext(), id, true, (): boolean => this.canNavigate());
  }

  private toggleAction(id: number): () => void {
    const revision: number = this.vm.materialRevision;
    return (): void => {
      if (this.canNavigate() && this.showMatSheet && this.selectedMat?.id === id) {
        this.vm.togglePlanned(id, revision);
      }
    };
  }

  private consumerAction(consumer: CalendarMaterialConsumer): () => void {
    const revision: number = this.vm.materialRevision;
    return (): void => { this.openConsumer(consumer, revision); };
  }

  private async openConsumer(consumer: CalendarMaterialConsumer, revision: number = this.vm.materialRevision): Promise<void> {
    if (!this.canNavigate() || !this.showMatSheet || this.selectedMat === undefined) { return; }
    const material: CalendarWeekMaterial | undefined = this.vm.selectedDay()?.material(this.selectedMat.id);
    if (!material || !this.vm.acceptsConsumer(material.id, consumer, revision)) { return; }
    this.closeMaterial();
    await openCalendarWiki(this.getUIContext(), consumer.id, material.isTalent, (): boolean => this.canNavigate());
  }

  loadData(): void {
    this.activitiesPending = false;
    if (!this.attached || !this.isLoggedIn || this.currentUserId <= 0 || this.currentUid.length === 0) { return; }
    if (!this.visible || !this.foreground) { this.activitiesPending = true; return; }
    const uid: string = this.currentUid;
    const userId: number = this.currentUserId;
    this.vm.load(uid, userId, (): boolean => this.attached && this.isLoggedIn &&
      this.currentUid === uid && this.currentUserId === userId).then((): void => this.planNextTick());
    this.planNextTick();
  }

  private localPoolIcon(url: string): string {
    const path: string = url.split(/[?#]/, 1)[0];
    const name: string = path.substring(path.lastIndexOf('/') + 1).replace(/\.png$/i, '');
    return /^UI_(AvatarIcon|EquipIcon)_[A-Za-z0-9_]+$/.test(name) ? name : '';
  }

  private displayOffset(): number {
    return this.vm.week?.offsetHours ?? GameCalendarRules.DEFAULT_OFFSET_HOURS;
  }

  private changeGlobalOffset(index: number): void {
    const hours: number | undefined = GameCalendarRules.OFFSET_HOURS[index];
    if (hours === undefined || hours === this.vm.globalOffsetHours) { return; }
    CalendarWeekService.setGlobalOffset(hours);
    const version: number = AppStorage.get<number>('calendarSettingsVersion') ?? 0;
    AppStorage.setOrCreate<number>('calendarSettingsVersion', version + 1);
  }

  @Builder
  header() {
    PageHeader({ title: $r('app.string.ui_section_calendar'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp }) {
      Button($r('app.string.ui_daily_note_refresh'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(12)
        .height(44)
        .onClick(() => {
          this.refresh();
        })
    }
  }

  @Builder
  loginGuide() {
    Column({ space: 14 }) {
      NavIcon({ name: 'Database', iconSize: 60 })
      Text($r('app.string.ui_settings_not_logged_in'))
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Button($r('app.string.ui_spiral_abyss_upload_record_homa_not_login_primary_button_text'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
        .onClick(() => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/LoginPage' });
        })
    }
    .width('100%')
    .padding({ top: 40, bottom: 40 })
  }

  @Builder
  calendarRow(entry: ActCalendarEntry) {
    Row({ space: 10 }) {
      Column() {
        Text(entry.type === ActCalendarType.SIGN_IN ? $r('app.string.ui_section_sign_in') : entry.typeName)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(entry.type === ActCalendarType.CARD_POOL ? $r('app.color.on_accent') : $r('app.color.notice_text'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(entry.type === ActCalendarType.CARD_POOL ? $r('app.color.app_primary') : $r('app.color.notice_bg'))
        Text(this.vm.showingSaved && entry.endTime <= 0 && entry.startTime <= this.now
          ? $r('app.string.ui_calendar_time_pending') : ActivityLabels.status(entry, this.now))
          .fontSize(10)
          .fontColor(entry.isOngoing(this.now) ? $r('app.color.success_text') : $r('app.color.text_secondary'))
          .margin({ top: 4 })
      }
      .width(72)
      .alignItems(HorizontalAlign.Center)

      Column({ space: 3 }) {
        Text(entry.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (entry.type === ActCalendarType.CARD_POOL && entry.versionName.length > 0) {
          Text(entry.versionName)
            .fontSize(11)
            .fontColor($r('app.color.app_primary_text'))
        }
        if (entry.hasDates() && this.vm.week !== undefined && !this.vm.weekFailed && !this.vm.weekLoading) {
          Text(`${GameCalendarRules.formatMonthDay(entry.startTime, this.displayOffset())} ~ ` +
            GameCalendarRules.formatMonthDay(entry.endTime, this.displayOffset()))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        if (entry.hasCountdown(this.now)) {
          Text(ActivityLabels.countdown(entry, this.now))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        if (entry.desc.length > 0 && entry.type !== ActCalendarType.CARD_POOL) {
          Text(entry.desc)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (entry.hasProgress()) {
          Text(ActivityLabels.progress(entry)).fontSize(12).fontColor($r('app.color.app_primary_text'))
        }
        if (entry.avatarIcons.length > 0 || entry.weaponIcons.length > 0) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(4), cross: LengthMetrics.vp(4) } }) {
            ForEach(entry.poolIcons(), (icon: string) => {
              if (!this.vm.showingSaved) {
                Image(icon)
                  .width(32)
                  .height(32)
                  .borderRadius(8)
                  .objectFit(ImageFit.Contain)
                  .backgroundColor($r('app.color.app_primary_bg'))
              } else if (this.localPoolIcon(icon).length > 0) {
                MetaIcon({ category: this.localPoolIcon(icon).startsWith('UI_EquipIcon_') ? 'EquipIcon' : 'AvatarIcon',
                  name: this.localPoolIcon(icon), iconSize: 32, previewOnly: true, passive: true, remoteFallback: false })
              }
            }, (icon: string, idx: number) => `${idx}_${icon}`)
          }
          .margin({ top: 4 })
        }
        if (entry.rewards.length > 0 && (entry.endTime <= 0 || entry.endTime >= this.now)) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(4) } }) {
            ForEach(entry.rewards, (reward: ActRewardEntry) => {
              Row({ space: 2 }) {
                if (reward.iconName().length > 0 && (!this.vm.showingSaved || reward.iconName().startsWith('UI_'))) {
                  MetaIcon({ category: 'ItemIcon', name: reward.iconName(), iconSize: 22, remoteFallback: !this.vm.showingSaved,
                    previewOnly: this.vm.showingSaved, passive: true,
                    fallbackSymbol: $r('sys.symbol.gift') })
                } else {
                  Text(reward.name || reward.itemId).fontSize(11).fontColor($r('app.color.text_primary'))
                }
                if (reward.num > 0) {
                  Text(`×${reward.num}`).fontSize(10).fontColor($r('app.color.text_secondary'))
                }
              }
              .accessibilityText(reward.num > 0 ? `${reward.name} ×${reward.num}` : reward.name)
            }, (reward: ActRewardEntry, idx: number): string => reward.displayKey(idx))
          }
          .margin({ top: 4 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(14)
    .borderRadius(12)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /** 周条（7 天切换；生日角色有角标，对齐 Windows CalendarCard 周历） */
  @Builder
  weekStrip() {
    if (this.vm.week !== undefined) {
      Row({ space: 6 }) {
        ForEach(this.vm.week.days, (day: CalendarWeekDay) => {
          Column({ space: 2 }) {
            Text(calendarWeekdayLabel(day.weekday))
              .fontSize(10)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontColor(this.vm.selectedDateMs === day.dateMs ? $r('app.color.app_primary_text') : $r('app.color.text_secondary'))
            Text(day.monthDay)
              .fontSize(13)
              .fontWeight(day.isToday ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.vm.selectedDateMs === day.dateMs ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
            Text(day.birthdays.length > 0 ? '🎂' : (day.isToday ? '·' : ''))
              .fontSize(10)
              .height(14)
          }
          .layoutWeight(1)
          .padding({ top: 8, bottom: 6 })
          .borderRadius(10)
          .backgroundColor(this.vm.selectedDateMs === day.dateMs ? $r('app.color.app_primary_bg') : $r('app.color.card_inner_tint'))
          .border({
            width: 1,
            color: this.vm.selectedDateMs === day.dateMs ? $r('app.color.app_primary') : $r('app.color.card_stroke')
          })
          .focusable(true)
          .accessibilitySelected(this.vm.selectedDateMs === day.dateMs)
          .accessibilityText(calendarDayDescription(this.getUIContext(), day))
          .hoverEffect(HoverEffect.Highlight)
          .onClick(() => {
            this.selectDate(day.dateMs);
          })
        }, (day: CalendarWeekDay) => `wd_${day.dateMs}_${day.isToday}_${day.birthdays.length}_${this.localeVersion}`)
      }
      .width('100%')
    }
  }

  /** 生日头像（MetaIcon 本地图标；头像+名字区加高亮底色，对齐 Windows 本周生日高亮） */
  @Builder
  birthdayCell(b: CalendarBirthday) {
    Column({ space: 2 }) {
      if (b.icon.length > 0) {
        MetaIcon({ category: 'AvatarIcon', name: b.icon, iconSize: 36, remoteFallback: true, passive: true })
          .border({ width: 1.5, color: CalendarPage.matColor(b.quality), radius: 18 })
          .borderRadius(18)
          .clip(true)
      } else {
        Text(b.name.substring(0, 1))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.on_accent'))
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .borderRadius(18)
          .backgroundColor($r('app.color.app_primary'))
      }
      Text(b.name)
        .fontSize(9)
        .fontColor($r('app.color.text_secondary'))
        .maxLines(1)
    }
    .width(52)
    .padding(4)
    .borderRadius(10)
    .backgroundColor($r('app.color.cultivate_highlight'))
    .focusable(true)
    .accessibilityText(b.name)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => { this.openBirthday(b.id); })
  }

  /** 品质描边色（对齐 Windows ItemIcon Quality：金/紫/灰） */
  private static matColor(rank: number): Resource {
    if (rank >= 5) {
      return $r('app.color.five_star');
    }
    if (rank === 4) {
      return $r('app.color.four_star');
    }
    return $r('app.color.text_secondary');
  }

  /** 材料图标格（品质描边 + 名称；养成计划命中加高亮底色，对齐 Windows CalendarMaterial.Highlight） */
  @Builder
  matCell(mat: CalendarWeekMaterial) {
    Column({ space: 3 }) {
      MetaIcon({ category: 'ItemIcon', name: mat.icon, iconSize: 34, remoteFallback: true, passive: true })
        .padding(3)
        .border({ width: 1.5, color: CalendarPage.matColor(mat.rank) })
        .borderRadius(8)
        .backgroundColor($r('app.color.card_inner_tint'))
      Text(mat.name)
        .fontSize(9)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)
    }
    .width(56)
    .padding(4)
    .borderRadius(8)
    .backgroundColor(mat.highlighted ? $r('app.color.cultivate_highlight') : $r('app.color.card_inner_tint'))
    .focusable(true)
    .accessibilityText(mat.name)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => {
      this.openMaterial(mat.id);
    })
  }

  /** 材料图标网格（一类材料一段） */
  @Builder
  matGrid(talent: boolean) {
    Flex({
      wrap: FlexWrap.Wrap,
      justifyContent: FlexAlign.Start,
      space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) }
    }) {
      ForEach((talent ? this.vm.selectedDay()?.talentMats : this.vm.selectedDay()?.weaponMats) ?? [], (mat: CalendarWeekMaterial) => {
        this.matCell(mat)
      }, (mat: CalendarWeekMaterial) => `m_${mat.id}_${mat.name}_${mat.icon}_${mat.highlighted}_${mat.rank}`)
    }
    .width('100%')
  }

  /** 材料详情弹层：图标+名称+类型描述 + 需要该材料的角色/武器（对齐 Windows Flyout） */
  @Builder
  matSheet() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        MetaIcon({
          category: 'ItemIcon',
          name: this.selectedMat !== undefined ? this.selectedMat.icon : '',
          iconSize: 48,
          remoteFallback: true
        })
          .padding(3)
          .border({ width: 1.5, color: this.selectedMat !== undefined ? CalendarPage.matColor(this.selectedMat.rank) : $r('app.color.divider') })
          .borderRadius(10)
        Column({ space: 3 }) {
          Text(this.selectedMat !== undefined ? this.selectedMat.name : '')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text(this.selectedMat !== undefined
            ? (this.selectedMat.isTalent ? $r('app.string.calendar_talent_materials') : $r('app.string.ui_model_metadata_material_weapon_ascension_material'))
            : '')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.selectedMat !== undefined) {
        CalendarConsumerFilter({ material: this.selectedMat, planned: this.vm.onlyPlanned,
          mode: this.surfaceMode, level: this.surfaceLevel, toggle: this.toggleAction(this.selectedMat.id) })
        if (this.selectedMat.consumers.length === 0) {
          Text($r('app.string.common_empty')).fontSize(13).fontColor($r('app.color.text_secondary'))
            .width('100%').padding({ top: 12 })
        } else {
          Text(this.selectedMat.isTalent ? $r('app.string.ui_nav_wiki_avatar') : $r('app.string.ui_nav_wiki_weapon'))
            .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          Scroll() {
            CalendarConsumerGrid({ rows: this.selectedMat.visibleConsumers(this.vm.onlyPlanned),
              columns: this.materialColumns, revision: this.vm.materialRevision, mode: this.surfaceMode, level: this.surfaceLevel,
              choose: (item: CalendarMaterialConsumer): () => void => this.consumerAction(item) })
          }
          .width('100%').layoutWeight(1).scrollBar(BarState.Auto).align(Alignment.Top)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .onAreaChange((_old: Area, area: Area): void => {
            const width: number = Number(area.width);
            if (Number.isFinite(width) && width > 0) {
              const columns: number = Math.max(1, Math.min(6, Math.floor((width + 6) / 82)));
              if (columns !== this.materialColumns) { this.materialColumns = columns; }
            }
          })
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding(16)
  }

  /** 选中日详情：生日角色 + 当日可刷材料（天赋/武器两段，对齐 Windows CalendarCard 内容） */
  @Builder
  weekDetail() {
    if (this.vm.selectedDay() !== undefined) {
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Text(calendarDateLabel(this.getUIContext(), this.vm.selectedDay()))
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          if ((this.vm.selectedDay()?.birthdays.length ?? 0) > 0) {
            Text($r('app.string.calendar_birthday_count', this.vm.selectedDay()?.birthdays.length ?? 0))
              .fontSize(11)
              .fontColor($r('app.color.notice_text'))
              .constraintSize({ maxWidth: '50%' })
          }
        }
        .width('100%')

        if ((this.vm.selectedDay()?.birthdays.length ?? 0) > 0) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
            ForEach(this.vm.selectedDay()?.birthdays ?? [], (b: CalendarBirthday) => {
              this.birthdayCell(b)
            }, (b: CalendarBirthday) => `bd_${b.id}_${b.name}_${b.icon}_${b.quality}`)
          }
          .width('100%')
        } else if (!this.vm.weekFailed) {
          Text($r('app.string.calendar_no_birthdays'))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }

        if (this.vm.selectedDay()?.allMaterialsOpen === true) {
          Text($r('app.string.ui_card_calendar_all_materials_hint'))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        } else if ((this.vm.selectedDay()?.talentMats.length ?? 0) === 0 &&
          (this.vm.selectedDay()?.weaponMats.length ?? 0) === 0) {
          Text($r('app.string.calendar_rotation_unavailable'))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        } else {
          if ((this.vm.selectedDay()?.talentMats.length ?? 0) > 0) {
            Text($r('app.string.calendar_talent_materials')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            this.matGrid(true)
          }
          if ((this.vm.selectedDay()?.weaponMats.length ?? 0) > 0) {
            Text($r('app.string.ui_model_metadata_material_weapon_ascension_material'))
              .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
            this.matGrid(false)
          }
        }
      }
      .width('100%')
      .padding(12)
      .borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .border({ width: 1, color: $r('app.color.card_stroke') })
    }
  }

  @Builder
  weekPanel() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text($r('app.string.calendar_default_zone'))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .layoutWeight(1)
        Select(OFFSET_OPTIONS)
          .selected(GameCalendarRules.OFFSET_HOURS.indexOf(this.vm.globalOffsetHours))
          .value(GameCalendarRules.offsetLabel(this.vm.globalOffsetHours))
          .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .hoverEffect(HoverEffect.Highlight)
          .onSelect((index: number) => this.changeGlobalOffset(index))
      }
      .width('100%')
      if (this.vm.week !== undefined && !this.vm.weekFailed) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            NavIcon({ name: 'Cultivation', iconSize: 20 })
            Text(this.projectLabel()).fontSize(14).fontColor($r('app.color.text_primary'))
              .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            if ((this.vm.week?.projectId ?? 0) > 0) {
              Text(GameCalendarRules.offsetLabel(this.displayOffset()))
                .fontSize(12).fontColor($r('app.color.text_secondary')).constraintSize({ maxWidth: '35%' })
            }
            Text('›').fontSize(18).fontColor($r('app.color.app_primary_text')).accessibilityLevel('no')
          }.width('100%')
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .hoverEffect(HoverEffect.Highlight).accessibilityText(this.projectLabel())
          .accessibilityDescription(GameCalendarRules.offsetLabel(this.displayOffset()))
          .onClick((): void => { this.openCultivation(); })
      }
      if (this.vm.weekFailed) {
        ErrorHint({ text: $r('app.string.common_error'), onRetry: () => this.loadWeek() })
      }
      if (this.vm.week !== undefined) {
        this.weekStrip()
        this.weekDetail()
      } else if (!this.vm.weekFailed) {
        Loading()
      }
    }
    .width('100%')
  }

  @Builder
  activityPanel() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text($r('app.string.ui_home_recent'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        if (this.isLoggedIn && this.currentUid.length > 0 && this.vm.week !== undefined && !this.vm.weekFailed && !this.vm.weekLoading) {
          Text(GameCalendarRules.offsetLabel(this.displayOffset()))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
      }
      .width('100%')
      if (!this.isLoggedIn) {
        this.loginGuide()
      } else if (this.currentUid.length === 0) {
        Column({ space: 14 }) {
          Text($r('app.string.ui_account_insights_no_account'))
            .fontSize(15)
            .fontColor($r('app.color.text_secondary'))
          Button($r('app.string.ui_cultivation_navigate_action'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
            .onClick(() => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/UserPage' });
            })
        }
        .width('100%')
        .padding({ top: 40, bottom: 40 })
      } else if (this.vm.loading && !this.vm.hasActivityResult) {
        Loading()
      } else {
        if (this.vm.activityFailed) {
          ErrorHint({ text: $r('app.string.common_error'), onRetry: () => this.loadData() })
        } else if (this.vm.entries.length === 0) {
          EmptyState({
            icon: 'Calendar', text: $r('app.string.ui_home_no_events')
          })
        }
        ForEach(this.vm.entries, (entry: ActCalendarEntry) => {
          this.calendarRow(entry)
        }, (entry: ActCalendarEntry, index: number): string => `${this.vm.activityRevision}_${index}_${entry.type}_${entry.id}_${this.vm.showingSaved}`)
      }
    }
    .width('100%')
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
        this.header()
        Scroll() {
          GridRow({ columns: 2, gutter: 16 }) {
            GridCol({ span: this.isWide ? 1 : 2 }) {
              this.weekPanel()
            }
            GridCol({ span: this.isWide ? 1 : 2 }) {
              this.activityPanel()
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 16 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
      .width('100%')
      .height('100%')
      .onAreaChange((_oldValue: Area, area: Area) => {
        const width: number = Number(area.width);
        if (Number.isFinite(width) && width > 0) { this.isWide = width >= 840; }
      })
      .bindSheet($$this.showMatSheet, this.matSheet(), {
        title: { title: $r('app.string.calendar_material_title') },
        showClose: true,
        dragBar: true,
        height: '70%',
        blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
        preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 680 : undefined,
        systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
        backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      })
    }
    .width('100%')
    .height('100%')
  }
}

@Entry
@Component
struct CalendarPageRoute {
  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      CalendarPage({ routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
