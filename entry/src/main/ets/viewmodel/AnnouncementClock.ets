/** One wake-up for visible badges, calendars and Daily Note countdowns, released as soon as their last owner leaves. */
export class AnnouncementClock {
  private static readonly alarms: Map<AnnouncementClock, number> = new Map<AnnouncementClock, number>();
  private static timer: number = -1;
  private static deadline: number = 0;
  private static revision: number = 0;
  private static firing: boolean = false;
  private readonly refresh: () => void;

  constructor(refresh: () => void) { this.refresh = refresh; }

  schedule(at: number): void {
    if (at <= 0 || !Number.isFinite(at)) { this.cancel(); return; }
    const previous: number | undefined = AnnouncementClock.alarms.get(this);
    if (previous === at) { return; }
    AnnouncementClock.alarms.set(this, at);
    if (AnnouncementClock.timer < 0 || at < AnnouncementClock.deadline || previous === AnnouncementClock.deadline) {
      AnnouncementClock.plan();
    }
  }

  cancel(): void {
    const at: number | undefined = AnnouncementClock.alarms.get(this);
    if (at === undefined) { return; }
    AnnouncementClock.alarms.delete(this);
    if (at === AnnouncementClock.deadline || AnnouncementClock.alarms.size === 0) { AnnouncementClock.plan(); }
  }

  private static plan(): void {
    if (AnnouncementClock.firing) { return; }
    let first: number = 0;
    for (const at of AnnouncementClock.alarms.values()) {
      if (!first || at < first) { first = at; }
    }
    if (first === AnnouncementClock.deadline && AnnouncementClock.timer >= 0) { return; }
    if (AnnouncementClock.timer >= 0) { clearTimeout(AnnouncementClock.timer); }
    AnnouncementClock.timer = -1;
    AnnouncementClock.deadline = first;
    const ticket: number = ++AnnouncementClock.revision;
    if (first === 0) { return; }
    const delay: number = Math.min(86400000, Math.max(1, first - Date.now()));
    AnnouncementClock.timer = setTimeout((): void => AnnouncementClock.wake(ticket), delay);
  }

  private static wake(ticket: number): void {
    if (ticket !== AnnouncementClock.revision) { return; }
    AnnouncementClock.timer = -1;
    AnnouncementClock.deadline = 0;
    const now: number = Date.now();
    const ready: AnnouncementClock[] = [];
    AnnouncementClock.alarms.forEach((at: number, alarm: AnnouncementClock): void => {
      if (at <= now) { ready.push(alarm); }
    });
    AnnouncementClock.firing = true;
    try {
      for (const alarm of ready) {
        const at: number | undefined = AnnouncementClock.alarms.get(alarm);
        if (at === undefined || at > now) { continue; }
        AnnouncementClock.alarms.delete(alarm);
        alarm.refresh();
      }
    } finally {
      AnnouncementClock.firing = false;
      AnnouncementClock.plan();
    }
  }
}
