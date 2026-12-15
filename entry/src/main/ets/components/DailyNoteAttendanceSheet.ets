import { UiSurface } from '../common/UiSurface';
import { AttendanceReward, AttendanceStatus, DailyTaskStatus } from '../model/DailyNote';
import { DateUtil } from '../common/DateUtil';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';

/** 实时便笺 → 每日委托。按当前快照展示长效历练点与各档领取状态。 */
@Component
export struct DailyNoteAttendanceSheet {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop @Watch('syncCountdown') task: DailyTaskStatus = new DailyTaskStatus();
  @Prop @Watch('syncCountdown') captured: number = 0;
  @Prop @Watch('syncCountdown') active: boolean = false;
  @Prop role: string = '';
  @State private remaining: number = -1;
  private attached: boolean = false;
  private readonly clock: AnnouncementClock = new AnnouncementClock((): void => this.syncCountdown());

  aboutToAppear(): void {
    this.attached = true;
    this.syncCountdown();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.clock.cancel();
  }

  syncCountdown(): void {
    if (!this.attached || !this.active) { this.clock.cancel(); return; }
    const now: number = Date.now();
    this.remaining = this.task.remainingResetSeconds(this.captured, now);
    if (this.remaining <= 0) { this.clock.cancel(); return; }
    // 与抓取时间的毫秒相位保持一致，回到前台时直接跳到当前剩余时间。
    const elapsed: number = Math.max(0, Math.floor((now - this.captured) / 1000));
    this.clock.schedule(this.captured + (elapsed + 1) * 1000);
  }

  /** Windows 使用 TimeSpan 的 c 格式，天数为零时省略。 */
  private countdownText(): string {
    const days: number = Math.floor(this.remaining / 86400);
    const hours: number = Math.floor(this.remaining % 86400 / 3600);
    const minutes: number = Math.floor(this.remaining % 3600 / 60);
    const time: string = `${DateUtil.pad2(hours)}:${DateUtil.pad2(minutes)}:${DateUtil.pad2(this.remaining % 60)}`;
    return days > 0 ? `${days}.${time}` : time;
  }

  private statusText(status: AttendanceStatus): Resource {
    switch (status) {
      case AttendanceStatus.Invalid: return $r('app.string.note_points_invalid');
      case AttendanceStatus.TakenAward: return $r('app.string.note_points_claimed');
      case AttendanceStatus.WaitTaken: return $r('app.string.note_points_pending');
      case AttendanceStatus.Unfinished: return $r('app.string.note_points_unfinished');
      case AttendanceStatus.FinishedNonReward: return $r('app.string.ui_web_daily_note_attendance_reward_status_finished_non_reward');
      case AttendanceStatus.Forbid: return $r('app.string.note_points_forbidden');
      default: return $r('app.string.ui_update_unknown');
    }
  }

  @Builder
  rewardRow(reward: AttendanceReward) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(this.statusText(reward.status))
          .fontColor(reward.status === AttendanceStatus.WaitTaken ? $r('app.color.app_primary') : $r('app.color.text_primary'))
          .fontSize(14).layoutWeight(1)
        Text(reward.progress < 0 ? '--' : `${reward.progress} / ${AttendanceReward.MAX_PROGRESS}`)
          .fontSize(13).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      if (reward.progress >= 0) {
        Progress({ value: reward.progress, total: AttendanceReward.MAX_PROGRESS, type: ProgressType.Linear })
          .width('100%').color($r('app.color.app_primary')).backgroundColor($r('app.color.card_inner_tint'))
          .accessibilityLevel('no')
      }
    }.width('100%').padding({ top: 8, bottom: 8 }).accessibilityGroup(true)
  }

  build() {
    Scroll() {
      Column({ space: 8 }) {
        Text(this.role).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        Row({ space: 12 }) {
          Text($r('app.string.note_points_stored')).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          Text(this.task.storedAttendance < 0 ? '--' : this.task.storedAttendance.toString())
            .fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.app_primary'))
        }.width('100%').accessibilityGroup(true)
        if (this.remaining >= 0) {
          Text(this.remaining === 0 ? $r('app.string.note_points_refresh') :
            $r('app.string.note_points_reset', this.countdownText()))
            .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        }
        Divider().color($r('app.color.card_stroke')).margin({ top: 4 })
        if (this.task.attendanceRewards.length === 0) {
          Text($r('app.string.common_empty')).fontSize(14).fontColor($r('app.color.text_secondary')).padding(20)
        } else {
          ForEach(this.task.attendanceRewards, (reward: AttendanceReward) => {
            this.rewardRow(reward)
          }, (reward: AttendanceReward, index: number): string => `${index}_${reward.status}_${reward.progress}`)
        }
      }.width('100%').padding({ top: 12, left: 20, right: 20, bottom: 32 })
    }.width('100%').height('100%').align(Alignment.Top)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }
}
