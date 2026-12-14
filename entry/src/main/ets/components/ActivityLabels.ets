import { ActCalendarEntry, ActStatus } from '../model/ActCalendarEntry';

/** All visible countdowns for a response use the same observation time. */
export class ActivityLabels {
  static status(entry: ActCalendarEntry, now: number): Resource {
    if (entry.endTime > 0 && entry.endTime < entry.startTime) { return $r('app.string.ui_calendar_time_pending'); }
    if (entry.startTime > now) { return $r('app.string.event_upcoming'); }
    if (entry.isOngoing(now)) {
      return entry.finished ? $r('app.string.ach_done') : $r('app.string.event_active');
    }
    if (entry.endTime > 0 && entry.endTime < now) { return $r('app.string.event_ended'); }
    if (entry.status === ActStatus.Upcoming) { return $r('app.string.event_upcoming'); }
    if (entry.status === ActStatus.Ongoing) {
      return entry.finished ? $r('app.string.ach_done') : $r('app.string.event_active');
    }
    return $r('app.string.ui_calendar_time_pending');
  }

  static countdown(entry: ActCalendarEntry, now: number): Resource {
    if (entry.endTime > 0 && entry.endTime < entry.startTime) { return $r('app.string.ui_calendar_time_pending'); }
    if (entry.endTime > 0 && entry.endTime < now) { return $r('app.string.event_ended'); }
    const upcoming: boolean = entry.startTime > now;
    const outbreak: boolean = !upcoming && entry.outbreakEnd > now;
    if (!outbreak && (entry.startTime <= 0 || entry.endTime <= 0)) { return $r('app.string.ui_calendar_time_pending'); }
    const target: number = outbreak ? entry.outbreakEnd : (upcoming ? entry.startTime : entry.endTime);
    const seconds: number = Math.floor((target - now) / 1000);
    const hours: number = Math.floor(seconds / 3600);
    const minutes: number = Math.floor(seconds / 60) % 60;
    if (hours >= 24) {
      const days: number = Math.floor(hours / 24);
      if (outbreak) { return $r('app.string.event_outbreak_days', days, hours % 24); }
      return upcoming ? $r('app.string.event_start_days', days, hours % 24) : $r('app.string.event_end_days', days, hours % 24);
    }
    if (hours > 0) {
      if (outbreak) { return $r('app.string.event_outbreak_hours', hours, minutes); }
      return upcoming ? $r('app.string.event_start_hours', hours, minutes) : $r('app.string.event_end_hours', hours, minutes);
    }
    if (minutes > 0) {
      if (outbreak) { return $r('app.string.event_outbreak_minutes', minutes); }
      return upcoming ? $r('app.string.announcement_starts_minutes', minutes) : $r('app.string.announcement_ends_minutes', minutes);
    }
    if (outbreak) { return $r('app.string.event_outbreak_seconds', Math.max(1, seconds)); }
    return upcoming ? $r('app.string.event_start_seconds', seconds) : $r('app.string.event_end_seconds', seconds);
  }
}
