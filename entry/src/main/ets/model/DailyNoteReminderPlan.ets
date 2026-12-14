import { DailyNote } from './DailyNote';

export class DailyNoteReminder {
  kind: number = 0;
  title: string = '';
  seconds: number = 0;
  targetMs: number = 0;
}

/** 基于最近快照预测恢复时刻。只安排尚未达标的状态，不伪造后台联网结果。 */
export class DailyNoteReminderPlan {
  /** 同账号、同角色、同类别重复刷新使用同一通知槽。估算提醒和实际达标通知各占五个槽。 */
  static notificationId(userId: number, uid: string, kind: number, estimated: boolean): number {
    const owner: string = `${userId}:${uid}`;
    let hash: number = 0;
    for (let i: number = 0; i < owner.length; i++) {
      hash = (hash * 31 + owner.charCodeAt(i)) % 200000000;
    }
    return 20000 + hash * 10 + kind + (estimated ? 5 : 0);
  }

  static build(note: DailyNote, flags: number, resinThreshold: number, homeThreshold: number,
    now: number = Date.now()): DailyNoteReminder[] {
    const result: DailyNoteReminder[] = [];
    if (!Number.isSafeInteger(note.refreshTime) || note.refreshTime <= 0 || !Number.isFinite(now)) { return result; }
    if ((flags & 1) !== 0 && note.currentResin < resinThreshold && resinThreshold <= note.maxResin) {
      DailyNoteReminderPlan.add(result, 0, `树脂预计达到 ${resinThreshold}`,
        note.resinRecoverySeconds() - (note.maxResin - resinThreshold) * 480);
    }
    if ((flags & 2) !== 0 && note.expeditions.length > 0 &&
      note.expeditions.length >= note.currentExpeditionNum && !note.allExpeditionsFinished()) {
      let seconds: number = 0;
      for (const expedition of note.expeditions) {
        if (!expedition.isFinished()) {
          const duration: number = expedition.secondsAtRefresh(note.refreshTime);
          if (duration <= 0) { seconds = 0; break; }
          seconds = Math.max(seconds, duration);
        }
      }
      DailyNoteReminderPlan.add(result, 1, '派遣预计全部完成', seconds);
    }
    if ((flags & 8) !== 0 && note.transformer.hasTransformer() && !note.transformer.isReady()) {
      DailyNoteReminderPlan.add(result, 3, '参量质变仪预计可使用', note.transformer.secondsAtRefresh());
    }
    if ((flags & 16) !== 0 && note.currentHomeCoin < homeThreshold && homeThreshold <= note.maxHomeCoin) {
      const remaining: number = note.maxHomeCoin - note.currentHomeCoin;
      if (remaining > 0) {
        DailyNoteReminderPlan.add(result, 4, `洞天宝钱预计达到 ${homeThreshold}`,
          note.homeCoinRecoverySeconds() * (homeThreshold - note.currentHomeCoin) / remaining);
      }
    }
    const anchor: number = Math.min(note.refreshTime, now);
    for (const reminder of result) {
      reminder.targetMs = anchor + reminder.seconds * 1000;
      reminder.seconds = Math.ceil((reminder.targetMs - now) / 1000);
    }
    return result.filter((reminder: DailyNoteReminder): boolean => reminder.seconds > 0);
  }

  private static add(result: DailyNoteReminder[], kind: number, title: string, seconds: number): void {
    if (!Number.isFinite(seconds) || seconds <= 0) { return; }
    const reminder: DailyNoteReminder = new DailyNoteReminder();
    reminder.kind = kind;
    reminder.title = title;
    reminder.seconds = seconds;
    result.push(reminder);
  }
}
