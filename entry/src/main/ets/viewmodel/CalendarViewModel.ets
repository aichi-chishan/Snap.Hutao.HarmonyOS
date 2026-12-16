/**
 * CalendarViewModel.ets
 * 活动日历页状态容器。
 */
import { CalendarService } from '../service/CalendarService';
import { CalendarMaterialConsumer, CalendarWeekData, CalendarWeekDay, CalendarWeekMaterial, CalendarWeekService } from '../service/CalendarWeekService';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { ActCalendarEntry } from '../model/ActCalendarEntry';

@Observed
export class CalendarViewModel {
  entries: ActCalendarEntry[] = [];
  activityRevision: number = 0;
  loading: boolean = false;
  message: string = '';
  week: CalendarWeekData | undefined = undefined;
  globalOffsetHours: number = GameCalendarRules.DEFAULT_OFFSET_HOURS;
  weekFailed: boolean = false;
  weekLoading: boolean = false;
  selectedDateMs: number = 0;
  materialRevision: number = 0;
  onlyPlanned: boolean = false;
  private activityGeneration: number = 0;
  private weekGeneration: number = 0;
  private weekDirty: boolean = true;
  private pickedProject: number = 0;
  private pickedOffset: number = 0;
  private pickedDate: number = 0;

  clearActivities(): void {
    this.activityGeneration++;
    this.entries = [];
    this.activityRevision++;
    this.message = '';
    this.loading = false;
  }

  dispose(): void {
    this.suspendWeek();
    this.activityGeneration++;
  }

  selectedDay(): CalendarWeekDay | undefined {
    return this.week?.days.find((day: CalendarWeekDay): boolean => day.dateMs === this.selectedDateMs);
  }

  resetMaterial(): void {
    this.onlyPlanned = false;
    this.materialRevision++;
  }

  chooseDay(dateMs: number): boolean {
    if (this.weekLoading || this.weekFailed || this.selectedDateMs === dateMs ||
      !this.week?.days.some((day: CalendarWeekDay): boolean => day.dateMs === dateMs)) { return false; }
    this.resetMaterial();
    this.selectedDateMs = dateMs;
    return true;
  }

  selectMaterial(id: number): CalendarWeekMaterial | undefined {
    if (this.weekLoading || this.weekFailed) { return undefined; }
    const material: CalendarWeekMaterial | undefined = this.selectedDay()?.material(id);
    if (material !== undefined) { this.resetMaterial(); }
    return material;
  }

  togglePlanned(id: number, revision: number): void {
    if (revision !== this.materialRevision || this.weekLoading || this.weekFailed) { return; }
    const material: CalendarWeekMaterial | undefined = this.selectedDay()?.material(id);
    if (!material || !material.plannedConsumers.length || material.plannedConsumers.length === material.consumers.length) { return; }
    this.onlyPlanned = !this.onlyPlanned;
    this.materialRevision++;
  }

  acceptsConsumer(id: number, consumer: CalendarMaterialConsumer, revision: number): boolean {
    if (revision !== this.materialRevision || this.weekLoading || this.weekFailed) { return false; }
    const material: CalendarWeekMaterial | undefined = this.selectedDay()?.material(id);
    return material !== undefined && material.visibleConsumers(this.onlyPlanned).some((entry: CalendarMaterialConsumer): boolean =>
      entry.id === consumer.id && entry.category === consumer.category);
  }

  /** Preserve a manual date across a retry, without retaining unverified materials or project labels. */
  private rememberSelection(): void {
    if (!this.week) { return; }
    this.pickedProject = this.week.projectId;
    this.pickedOffset = this.week.offsetHours;
    this.pickedDate = this.selectedDay()?.isToday === false ? this.selectedDateMs : 0;
  }

  /** Multiple changes while hidden require a single read after the owner becomes visible. */
  invalidateWeek(): void {
    this.weekGeneration++;
    this.weekLoading = false;
    this.weekDirty = true;
    this.resetMaterial();
    this.rememberSelection();
    this.week = undefined;
    this.selectedDateMs = 0;
  }

  suspendWeek(): void {
    if (this.weekLoading) { this.invalidateWeek(); }
  }

  needsWeek(nowMs: number): boolean {
    if (this.weekLoading) { return false; }
    if (this.weekDirty) { return true; }
    if (!this.week) { return !this.weekFailed; }
    const offset: number = this.week.offsetHours;
    const today: CalendarWeekDay | undefined = this.week.days.find((day: CalendarWeekDay): boolean => day.isToday);
    return !today || GameCalendarRules.serverDay(nowMs, offset) !== GameCalendarRules.serverDay(today.dateMs, offset);
  }

  /** The caller updates its alarm and any open material details only for the winning request. */
  async loadWeek(nowMs: number): Promise<boolean> {
    const generation: number = ++this.weekGeneration;
    this.weekLoading = true;
    this.weekDirty = false;
    this.weekFailed = false;
    try {
      // The manual setting remains available even if the project query cannot determine the active zone.
      this.globalOffsetHours = CalendarWeekService.getGlobalOffset();
      const week: CalendarWeekData | undefined = await CalendarWeekService.loadWeek(nowMs,
        (): boolean => generation === this.weekGeneration, this.globalOffsetHours);
      if (generation !== this.weekGeneration) { return false; }
      if (week === undefined) { this.invalidateWeek(); return false; }
      this.rememberSelection();
      const keepSelection: boolean = this.pickedDate !== 0 && this.pickedProject === week.projectId &&
        this.pickedOffset === week.offsetHours;
      const day: CalendarWeekDay | undefined = keepSelection
        ? week.days.find((item: CalendarWeekDay): boolean => item.dateMs === this.pickedDate) : undefined;
      this.resetMaterial();
      this.week = week;
      this.selectedDateMs = day?.dateMs ?? week.days.find((item: CalendarWeekDay): boolean => item.isToday)?.dateMs ?? 0;
    } catch (_) {
      if (generation !== this.weekGeneration) { return false; }
      this.rememberSelection();
      this.week = undefined;
      this.selectedDateMs = 0;
      this.weekFailed = true;
    }
    this.weekLoading = false;
    return true;
  }

  async load(uid: string, isCurrent: () => boolean): Promise<void> {
    const generation: number = ++this.activityGeneration;
    const owns: () => boolean = (): boolean => generation === this.activityGeneration && isCurrent();
    this.loading = true;
    this.message = '';
    try {
      const entries: ActCalendarEntry[] = await CalendarService.getInstance().fetchCalendar(uid, owns);
      if (owns()) { this.entries = entries; this.activityRevision++; }
    } catch (e) {
      if (owns()) { this.message = (e as Error).message; }
    } finally {
      if (owns()) { this.loading = false; }
    }
  }
}
