import { DailyNote, Expedition } from '../model/DailyNote';
import { DateUtil } from '../common/DateUtil';

/** 首页和实时便笺共用同一套状态文案。显示时刻只由页面时钟提供，不更改快照。 */
export class DailyNoteLabels {
  /** 资源参数变化也要更新 ForEach 内按值传递的行。 */
  static key(value: ResourceStr): string {
    return typeof value === 'string' ? value : `${value.id}:${value.params?.join('|') ?? ''}`;
  }

  static block(slot: number): Resource {
    switch (slot) {
      case 0: return $r('app.string.widget_resin');
      case 1: return $r('app.string.note_currency');
      case 2: return $r('app.string.note_commissions');
      case 3: return $r('app.string.note_discounts');
      default: return $r('app.string.note_transformer');
    }
  }

  static refreshed(captured: number, now: number, detail: boolean): Resource {
    if (captured <= 0) { return $r('app.string.note_not_refreshed'); }
    const time: string = DateUtil.formatTimestamp(captured).substring(5).replace('-', '.');
    if (DateUtil.isNoteStale(captured, now)) { return $r('app.string.note_stale_at', time); }
    return detail ? $r('app.string.note_estimated_at', time) : $r('app.string.note_refreshed_at', time);
  }

  static quest(note: DailyNote): Resource {
    if (!note.hasArchonQuestProgress) { return $r('app.string.note_no_quest'); }
    if (note.archonQuestFinished() || note.archonQuests[0].isFinished()) {
      return $r('app.string.note_quest_finished');
    }
    return note.archonQuests[0].normalizedStatus() === 'NotOpen'
      ? $r('app.string.note_quest_locked') : $r('app.string.event_active');
  }

  static commission(note: DailyNote, now: number = note.refreshTime): Resource {
    switch (note.commissionState(now)) {
      case 'claimed': return $r('app.string.note_task_claimed');
      case 'claimable': return $r('app.string.note_task_unclaimed');
      case 'complete': return $r('app.string.widget_unverified');
      case 'progress': return $r('app.string.note_task_pending');
      case 'reset': return $r('app.string.widget_refresh');
      default: return $r('app.string.note_no_commissions');
    }
  }

  static resin(note: DailyNote, now: number): Resource {
    if (note.maxResin > 0 && note.currentResin >= note.maxResin) { return $r('app.string.note_resin_full'); }
    const target: number = note.resinRecoveryAt();
    if (target <= 0) { return $r('app.string.ui_calendar_time_pending'); }
    return target <= now ? $r('app.string.note_estimated_full') :
      $r('app.string.note_resin_at', DailyNote.targetClockText(target));
  }

  static coin(note: DailyNote): ResourceStr {
    return note.maxHomeCoin <= 0 ? $r('app.string.note_home_locked') : note.formattedHomeCoin();
  }

  static coinRecovery(note: DailyNote, now: number): Resource {
    if (note.maxHomeCoin <= 0) { return $r('app.string.note_home_locked'); }
    if (note.currentHomeCoin >= note.maxHomeCoin) { return $r('app.string.note_coin_full'); }
    const target: number = note.homeCoinRecoveryAt();
    if (target <= 0) { return $r('app.string.ui_calendar_time_pending'); }
    return target <= now ? $r('app.string.note_coin_estimate') :
      $r('app.string.note_coin_at', DailyNote.targetClockText(target));
  }

  static transformer(note: DailyNote, now: number): Resource {
    if (!note.transformer.hasTransformer()) { return $r('app.string.note_not_owned'); }
    if (note.transformer.isReady()) { return $r('app.string.note_usable'); }
    const left: number = note.transformerRemainingSeconds(now);
    if (left < 0) { return $r('app.string.note_no_cooldown'); }
    return left === 0 ? $r('app.string.note_estimated_ready') : $r('app.string.note_cooling');
  }

  static cooldown(note: DailyNote, now: number): Resource {
    if (!note.transformer.hasTransformer()) { return $r('app.string.note_no_transformer'); }
    if (note.transformer.isReady()) { return $r('app.string.note_ready'); }
    const left: number = note.transformerRemainingSeconds(now);
    if (left <= 0) { return $r('app.string.note_refresh_check'); }
    const days: number = Math.floor(left / 86400);
    const hours: number = Math.floor(left % 86400 / 3600);
    const minutes: number = Math.floor(left % 3600 / 60);
    if (days > 0) { return $r('app.string.note_cooldown_days', days, hours, minutes); }
    if (hours > 0) { return $r('app.string.note_cooldown_hours', hours, minutes); }
    if (minutes > 0) { return $r('app.string.note_cooldown_minutes', minutes); }
    return $r('app.string.note_cooldown_seconds', left);
  }

  static expedition(expedition: Expedition, captured: number, now: number): ResourceStr {
    if (expedition.isFinished()) { return $r('app.string.ui_web_daily_note_attendance_reward_status_finished_non_reward'); }
    const left: number = expedition.remainingSeconds(captured, now);
    if (left < 0) { return '--'; }
    if (left === 0) { return $r('app.string.note_estimated_done'); }
    if (left < 60) { return $r('app.string.note_short_minute'); }
    return $r('app.string.note_expedition_time', Math.floor(left / 3600), Math.floor(left % 3600 / 60));
  }
}
