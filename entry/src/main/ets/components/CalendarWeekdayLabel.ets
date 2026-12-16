import { UIContext } from '@kit.ArkUI';
import { CalendarWeekDay } from '../service/CalendarWeekService';

const WEEKDAY_LABELS: Resource[] = [
  $r('app.string.ui_weekday_sunday'), $r('app.string.ui_weekday_monday'),
  $r('app.string.ui_weekday_tuesday'), $r('app.string.ui_weekday_wednesday'),
  $r('app.string.ui_weekday_thursday'), $r('app.string.ui_weekday_friday'),
  $r('app.string.ui_weekday_saturday')
];

export function calendarWeekdayLabel(weekday: number): Resource {
  return WEEKDAY_LABELS[weekday];
}

export function calendarDayDescription(context: UIContext, day: CalendarWeekDay, eventEnds: boolean = false): string {
  const parts: string[] = [calendarDateLabel(context, day)];
  const resources = context.getHostContext()?.resourceManager;
  if (resources && day.birthdays.length > 0) {
    parts.push(resources.getStringSync($r('app.string.calendar_birthday_count').id, day.birthdays.length));
  }
  if (resources && eventEnds) { parts.push(resources.getStringSync($r('app.string.calendar_event_ends').id)); }
  return parts.join(' · ');
}

export function calendarDateLabel(context: UIContext, day: CalendarWeekDay | undefined): string {
  if (day === undefined) { return ''; }
  const resources = context.getHostContext()?.resourceManager;
  const weekday: string = resources?.getStringSync(calendarWeekdayLabel(day.weekday).id) ?? '';
  const dateLabel: string = weekday.length > 0 ? `${weekday} ${day.monthDay}` : day.monthDay;
  if (!day.isToday) { return dateLabel; }
  const today: string = resources?.getStringSync($r('app.string.ui_travelers_diary_today').id) ?? '';
  return today.length > 0 ? `${dateLabel} · ${today}` : dateLabel;
}
