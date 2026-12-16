/**
 * HomeCalendarCard.ets
 * 主页日历卡（对齐 Windows CalendarCard）：
 * 七日周历及活动结束标记，支持在首页查看所选日的轮换材料和角色生日。
 */
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { CalendarViewModel } from '../viewmodel/CalendarViewModel';
import { PressCard } from './PressCard';
import { NavIcon } from './NavIcon';
import { MetaIcon } from './MetaIcon';
import { calendarDateLabel, calendarWeekdayLabel } from './CalendarWeekdayLabel';
import { CalendarWeekDay, CalendarWeekMaterial,
  CalendarBirthday, CalendarMaterialConsumer } from '../service/CalendarWeekService';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { AppButtonModifier, UiSurface } from '../common/UiSurface';
import { openCalendarWiki } from './CalendarWikiNavigation';

@Component
export struct HomeCalendarCard {
  /** 活动或卡池结束时间戳，按周历时区归入对应日期。 */
  @Prop eventDays: number[] = [];
  /** 上层共享的活动时钟在活动开始或结束时更新名单。 */
  @Prop todayActs: string[] = [];
  onTap: () => void = () => {
  };
  onOpenCultivation: () => void = (): void => {};
  /** This instance owns only the local week. The dashboard supplies its activity data separately. */
  @State private calendar: CalendarViewModel = new CalendarViewModel();
  @State private popupMaterial: CalendarWeekMaterial | undefined = undefined;
  @State private popupWidth: number = 320;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('calendarSettingsVersion') @Watch('loadWeek') calendarVersion: number = 0;
  @StorageProp('cultivationDataVersion') @Watch('loadWeek') cultivationVersion: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('loadWeek') localeVersion: number = 0;
  private attached: boolean = false;
  @StorageProp('appForeground') @Watch('syncDay') foreground: boolean = true;
  @Prop @Watch('syncDay') active: boolean = true;
  private readonly dayAlarm: AnnouncementClock = new AnnouncementClock((): void => this.syncDay());

  aboutToAppear(): void {
    this.attached = true;
    this.loadWeek();
  }

  private syncDay(): void {
    if (!this.attached || !this.active || !this.foreground) {
      this.dayAlarm.cancel();
      this.calendar.suspendWeek();
      this.popupMaterial = undefined;
      return;
    }
    if (this.calendar.needsWeek(Date.now())) { this.loadWeek(); }
    else { this.scheduleDay(); }
  }

  private scheduleDay(): void {
    if (!this.attached || !this.active || !this.foreground || this.calendar.weekLoading || !this.calendar.week) {
      this.dayAlarm.cancel();
      return;
    }
    const offset: number = this.calendar.week.offsetHours;
    const now: number = Date.now();
    const day: number = GameCalendarRules.serverDay(now, offset);
    const shown: CalendarWeekDay | undefined = this.calendar.week.days.find((item: CalendarWeekDay): boolean => item.isToday);
    this.dayAlarm.schedule(shown && GameCalendarRules.serverDay(shown.dateMs, offset) !== day
      ? now + 1 : GameCalendarRules.startOfServerDay(day + 1, offset));
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.calendar.dispose();
    this.popupMaterial = undefined;
    this.dayAlarm.cancel();
  }

  async loadWeek(): Promise<void> {
    if (!this.attached) { return; }
    if (!this.active || !this.foreground) {
      this.calendar.invalidateWeek();
      this.popupMaterial = undefined;
      return;
    }
    const project: number | undefined = this.calendar.week?.projectId;
    const offset: number | undefined = this.calendar.week?.offsetHours;
    const selected: number = this.calendar.selectedDateMs;
    const accepted: boolean = await this.calendar.loadWeek(Date.now());
    if (!accepted || !this.attached || !this.active || !this.foreground || this.calendar.weekLoading) { return; }
    this.scheduleDay();
    if (this.popupMaterial !== undefined) {
      this.popupMaterial = project === this.calendar.week?.projectId && offset === this.calendar.week?.offsetHours &&
        selected === this.calendar.selectedDateMs ? this.materialOnDay(this.popupMaterial.id) : undefined;
    }
  }

  private selectedDay(): CalendarWeekDay | undefined {
    return this.calendar.selectedDay();
  }

  private projectLabel(): Resource {
    const name: string = this.calendar.week?.projectName?.trim() ?? '';
    return (this.calendar.week?.projectId ?? 0) > 0 && name.length > 0 ?
      $r('app.string.calendar_plan', name) : $r('app.string.ui_nav_cultivation');
  }

  private openCalendar(cultivation: boolean): void {
    if (!this.attached || !this.active || !this.foreground || this.popupMaterial !== undefined) { return; }
    if (cultivation) { this.onOpenCultivation(); } else { this.onTap(); }
  }

  private selectedMaterials(): CalendarWeekMaterial[] {
    const day: CalendarWeekDay | undefined = this.selectedDay();
    return day === undefined ? [] : day.talentMats.concat(day.weaponMats);
  }

  private selectDate(dateMs: number): void {
    if (dateMs !== this.calendar.selectedDateMs) {
      this.popupMaterial = undefined;
      this.calendar.selectedDateMs = dateMs;
    }
  }

  private materialOnDay(id: number): CalendarWeekMaterial | undefined {
    return this.selectedDay()?.material(id);
  }

  private openMaterial(id: number): void {
    if (this.attached && this.active && this.foreground) { this.popupMaterial = this.materialOnDay(id); }
  }

  private dismissMaterial(id: number): void {
    if (this.popupMaterial?.id === id) { this.popupMaterial = undefined; }
  }

  private async openConsumer(materialId: number, consumer: CalendarMaterialConsumer): Promise<void> {
    const material: CalendarWeekMaterial | undefined = this.popupMaterial;
    if (!this.attached || material === undefined || material.id !== materialId) { return; }
    const listed: boolean = material.consumers.some((item: CalendarMaterialConsumer): boolean =>
      item.id === consumer.id && item.category === consumer.category);
    if (!listed) { return; }
    this.popupMaterial = undefined;
    await openCalendarWiki(this.getUIContext(), consumer.id, material.isTalent, (): boolean => this.attached);
  }

  private async openBirthday(id: number): Promise<void> {
    if (!this.attached || !this.selectedDay()?.hasBirthday(id)) { return; }
    await openCalendarWiki(this.getUIContext(), id, true, (): boolean => this.attached);
  }

  private qualityColor(rank: number): Resource {
    if (rank >= 5) { return $r('app.color.five_star'); }
    if (rank === 4) { return $r('app.color.four_star'); }
    if (rank === 3) { return $r('app.color.three_star'); }
    return $r('app.color.divider');
  }

  private hasEvent(day: CalendarWeekDay): boolean {
    const offset: number = this.calendar.week?.offsetHours ?? GameCalendarRules.DEFAULT_OFFSET_HOURS;
    const ordinal: number = GameCalendarRules.serverDay(day.dateMs, offset);
    return this.eventDays.some((endMs: number): boolean => GameCalendarRules.serverDay(endMs, offset) === ordinal);
  }

  /** 是否撑满 Grid 单元格高度（行内等高） */
  @Prop fillHeight: boolean = false;

  build() {
    PressCard({
      fillHeight: this.fillHeight,
      onTap: (): void => this.openCalendar(false),
      radius: 12,
    }) {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Row({ space: 6 }) {
            NavIcon({ name: 'Database', iconSize: 20 })
            Text($r('app.string.ui_section_calendar'))
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            Text('›').fontSize(18).fontColor($r('app.color.app_primary_text')).accessibilityLevel('no')
          }.layoutWeight(1).height(44).focusable(true).hoverEffect(HoverEffect.Highlight)
            .accessibilityGroup(true).accessibilityText($r('app.string.ui_section_calendar'))
            .onClick((): void => this.openCalendar(false))
          Button({ type: ButtonType.Normal }) {
            Row({ space: 5 }) {
              NavIcon({ name: 'Cultivation', iconSize: 16 })
              Text(this.projectLabel()).fontSize(12).fontColor($r('app.color.text_primary'))
                .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%')
          }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .width('50%').height(44).padding({ left: 8, right: 8 }).hoverEffect(HoverEffect.Highlight)
            .accessibilityText(this.projectLabel()).onClick((): void => this.openCalendar(true))
        }
        .width('100%')
        .height(44)
        .flexShrink(0)

        // 子日期按钮优先响应点击，卡片其他区域继续打开活动日历页。
        Row({ space: 4 }) {
          if (this.calendar.weekFailed) {
            Button($r('app.string.common_error'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).width('100%').hoverEffect(HoverEffect.Highlight)
              .onClick((): void => { this.loadWeek(); })
          } else if (!this.calendar.week) {
            LoadingProgress().height(24).width(24)
          }
          ForEach(this.calendar.week?.days ?? [], (day: CalendarWeekDay) => {
            Button({ type: ButtonType.Normal }) {
              Column({ space: 2 }) {
                Text(calendarWeekdayLabel(day.weekday))
                  .fontSize(10)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(this.calendar.selectedDateMs === day.dateMs ? $r('app.color.app_primary_text') : $r('app.color.text_secondary'))
                Text(`${day.dayInMonth}${this.hasEvent(day) ? '·' : ''}`)
                  .fontSize(14)
                  .fontWeight(day.isToday ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.calendar.selectedDateMs === day.dateMs ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
              }
            }
            .layoutWeight(1)
            .height(44)
            .padding(0)
            .borderRadius(8)
            .backgroundColor(this.calendar.selectedDateMs === day.dateMs ? $r('app.color.app_primary_bg') : $r('app.color.card_inner_tint'))
            .hoverEffect(HoverEffect.Highlight)
            .accessibilitySelected(this.calendar.selectedDateMs === day.dateMs)
            .accessibilityText(`${calendarDateLabel(this.getUIContext(), day)}${this.hasEvent(day) ? ' 有活动结束' : ''}`)
            .onClick(() => {
              this.selectDate(day.dateMs);
            })
          }, (day: CalendarWeekDay) => `wk_${day.dateMs}_${day.isToday}_${this.localeVersion}_${this.hasEvent(day)}`)
        }
        .width('100%')
        .height(48)
        .justifyContent(FlexAlign.Center)
        .padding(2)
        .borderRadius(10)
        .backgroundColor($r('app.color.card_inner_tint'))


        // 正文独立纵向视口兜底；每行横滚保留完整名称，不截掉材料、生日或活动。
        Scroll() {
          Column({ space: 4 }) {
            if (this.selectedDay()?.allMaterialsOpen === true) {
              Text($r('app.string.ui_card_calendar_all_materials_hint'))
                .fontSize(12).fontColor($r('app.color.text_secondary'))
            }
            if (this.selectedMaterials().length > 0) {
              Row({ space: 6 }) {
                Text($r('app.string.calendar_rotation'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .constraintSize({ maxWidth: '32%' }).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                Scroll() {
                  Row({ space: 10 }) {
                    ForEach(this.selectedMaterials(), (m: CalendarWeekMaterial) => {
                      this.materialButton(m.id)
                    }, (m: CalendarWeekMaterial) => `dm_${this.calendar.selectedDateMs}_${m.id}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .fadingEdge(true, UiSurface.scrollEdge(true))
                .layoutWeight(1)
                .height(44)
                .align(Alignment.Start)
              }
              .width('100%')
              .height(44)
            }
            if ((this.selectedDay()?.birthdays.length ?? 0) > 0) {
              Row({ space: 6 }) {
                Text($r('app.string.calendar_birthdays'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .constraintSize({ maxWidth: '32%' }).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                Scroll() {
                  Row({ space: 10 }) {
                    ForEach(this.selectedDay()?.birthdays ?? [], (b: CalendarBirthday) => {
                      Row({ space: 3 }) {
                        MetaIcon({ category: 'AvatarIcon', name: b.icon, iconSize: 22, circular: true, passive: true })
                          .border({ width: 1, color: this.qualityColor(b.quality), radius: 11 })
                        Text(b.name)
                          .fontSize(12)
                          .fontColor($r('app.color.text_primary'))
                          .maxLines(1)
                      }
                      .constraintSize({ minWidth: 44, minHeight: 44 })
                      .focusable(true)
                      .accessibilityText(b.name)
                      .hoverEffect(HoverEffect.Highlight)
                      .onClick(() => { this.openBirthday(b.id); })
                    }, (b: CalendarBirthday) => `bd_${b.id}_${b.name}_${b.icon}_${b.quality}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .fadingEdge(true, UiSurface.scrollEdge(true))
                .layoutWeight(1)
                .height(44)
                .align(Alignment.Start)
              }
              .width('100%')
              .height(44)
            } else if (this.selectedDay() !== undefined) {
              Text($r('app.string.calendar_no_birthdays')).fontSize(12).fontColor($r('app.color.text_secondary'))
                .width('100%').textAlign(TextAlign.Start)
            }
            if (this.selectedDay()?.isToday === true && this.todayActs.length > 0) {
              Scroll() {
                Text($r('app.string.event_today', this.todayActs.join(' / ')))
                  .fontSize(12)
                  .fontColor($r('app.color.app_primary_text'))
                  .maxLines(1)
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .fadingEdge(true, UiSurface.scrollEdge(true))
              .width('100%')
              .height(24)
              .align(Alignment.Start)
            }
          }
          .width('100%')
        }
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Auto)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .width('100%')
        .height(this.fillHeight ? 92 : undefined)
        .align(Alignment.TopStart)
      }
      .width('100%')
      .height(this.fillHeight ? '100%' : undefined)
      // The wide dashboard cell is 204 vp: two 44/48 vp controls, two 4 vp gaps and a 92 vp scroll area.
      .padding({ left: 12, right: 12, top: this.fillHeight ? 6 : 12, bottom: this.fillHeight ? 6 : 12 })
      .onAreaChange((_old: Area, area: Area): void => {
        this.popupWidth = Math.min(320, Math.floor(Number(area.width)));
      })
    }
  }

  @Builder
  materialButton(id: number) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 4 }) {
        MetaIcon({ category: 'ItemIcon', name: this.materialOnDay(id)?.icon ?? '', iconSize: 24, remoteFallback: true, passive: true })
        Text(this.materialOnDay(id)?.name ?? '').fontSize(12).fontColor($r('app.color.text_primary')).maxLines(1)
      }
    }
    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
    .height(44).padding({ left: 6, right: 6 })
    .backgroundColor(this.materialOnDay(id)?.highlighted ? $r('app.color.cultivate_highlight') : Color.Transparent)
    .accessibilityText(this.materialOnDay(id)?.name ?? '')
    .onClick(() => { this.openMaterial(id); })
    .bindPopup(this.popupMaterial?.id === id, {
      builder: (): void => { this.materialPopup(id); },
      width: this.popupWidth,
      placement: Placement.Bottom,
      focusable: true,
      autoCancel: true,
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
      backgroundBlurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      popupColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      onStateChange: (event: PopupStateChangeParam): void => {
        if (!event.isVisible) { this.dismissMaterial(id); }
      }
    })
  }

  @Builder
  materialPopup(materialId: number) {
    if (this.popupMaterial !== undefined && this.popupMaterial.id === materialId) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          MetaIcon({ category: 'ItemIcon', name: this.popupMaterial.icon, iconSize: 44 })
            .border({ width: 1, color: this.qualityColor(this.popupMaterial.rank), radius: 6 })
          Column({ space: 2 }) {
            Text(this.popupMaterial.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Text(this.popupMaterial.isTalent ? $r('app.string.ui_wi_ki_avatar_ascension_materials_header') :
              $r('app.string.ui_model_metadata_material_weapon_ascension_material'))
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            NavIcon({ name: 'Close', iconSize: 16, symbolColor: $r('app.color.text_secondary') })
          }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).width(44).height(44).padding(0)
            .accessibilityText($r('app.string.ui_action_close')).onClick(() => { this.popupMaterial = undefined; })
        }.width('100%')
        Text(this.popupMaterial.isTalent ? $r('app.string.ui_nav_wiki_avatar') : $r('app.string.ui_nav_wiki_weapon'))
          .width('100%').fontSize(12).fontColor($r('app.color.text_secondary'))
        if (this.popupMaterial.consumers.length === 0) {
          Text($r('app.string.common_empty')).width('100%').fontSize(12).fontColor($r('app.color.text_secondary'))
        } else {
          Scroll() {
            GridRow({ columns: this.popupWidth >= 280 ? 4 : 3, gutter: { x: 4, y: 6 } }) {
              ForEach(this.popupMaterial.consumers, (consumer: CalendarMaterialConsumer) => {
                GridCol() {
                  Button({ type: ButtonType.Normal }) {
                    Column({ space: 3 }) {
                      MetaIcon({ category: consumer.category, name: consumer.icon, iconSize: 40, passive: true })
                        .border({ width: 1, color: this.qualityColor(consumer.quality), radius: 6 })
                      Text(consumer.name).fontSize(11).fontColor($r('app.color.text_primary')).maxLines(2)
                        .textAlign(TextAlign.Center).textOverflow({ overflow: TextOverflow.Ellipsis })
                    }.width('100%').padding(3)
                  }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).padding(0).width('100%')
                    .backgroundColor(consumer.highlighted ? $r('app.color.cultivate_highlight') : Color.Transparent)
                    .accessibilityText(consumer.name)
                    .onClick(() => { this.openConsumer(materialId, consumer); })
                }
              }, (consumer: CalendarMaterialConsumer): string =>
                `${consumer.category}_${consumer.id}_${consumer.name}_${consumer.highlighted}`)
            }.width('100%')
          }.width('100%').constraintSize({ maxHeight: 224 }).scrollBar(BarState.Auto)
            .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        }
      }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
    }
  }

}
