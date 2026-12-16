/**
 * DailyNote.ets
 * 实时便笺快照：树脂/派遣/每日/周本折扣/洞天宝钱/参变仪/魔神任务 + JSON 映射 + 格式化辅助。
 * 文案与口径对齐 Windows Snap.Hutao（DailyNote.cs / Transformer.cs / Expedition.cs / SH.resx）：
 * 树脂「原粹树脂已完全恢复 / 将于 MM.dd HH:mm 全部恢复」、洞天宝钱「尚未解锁洞天 /
 * 洞天宝钱已达存储上限 / 将于 MM.dd HH:mm 达到存储上限」、每日委托奖励三态、
 * 周本折扣显示已消耗/上限、参变仪「X 天 X 时 X 分后可再次使用」。
 */
import { DateUtil } from '../common/DateUtil';

/** API durations are seconds at capture. Legacy caches may instead contain the absolute completion time. */
function secondsAtCapture(raw: string, captured: number, numeric: number = 0): number {
  const value: string = raw.trim();
  const n: number = numeric > 0 ? numeric : Number(value);
  let target: number = 0;
  if (Number.isFinite(n) && n > 0) {
    if (n < 1000000000) { return Math.ceil(n); }
    target = n >= 100000000000 ? n : n * 1000;
  } else if (/^\d{4}-\d{2}-\d{2}[ T]/.test(value)) {
    target = DateUtil.parseToMs(value);
  }
  if (!Number.isFinite(target) || target <= 0 || target > 8640000000000000) { return 0; }
  const anchor: number = captured > 0 ? captured : Date.now();
  return Math.max(0, Math.ceil((target - anchor) / 1000));
}

/** Snapshot durations are whole seconds. Refreshes re-anchor them, display ticks never edit the snapshot. */
function elapsedSeconds(refreshMs: number, now: number): number {
  return refreshMs > 0 && Number.isFinite(now) ? Math.max(0, Math.floor((now - refreshMs) / 1000)) : 0;
}

/** The labels drop a unit as soon as a whole minute becomes one second shorter. */
function countdownChange(refreshMs: number, seconds: number, now: number, showSeconds: boolean): number {
  const elapsed: number = elapsedSeconds(refreshMs, now);
  const remaining: number = seconds - elapsed;
  if (remaining <= 0) { return 0; }
  const delay: number = remaining >= 60 ? remaining % 60 + 1 : showSeconds ? 1 : remaining;
  return refreshMs + (elapsed + delay) * 1000;
}

function firstChange(now: number, current: number, at: number): number {
  return at > now && Number.isFinite(at) && (!current || at < current) ? at : current;
}

/** 魔神任务章节（archon_quest_progress.list 项） */
export class ArchonQuestChapter {
  /** 接口章节 ID，与 Snap.Metadata Chapter.Id 对应。旧缓存缺失时保持 0。 */
  id: number = 0;
  /** Ongoing / Finished / NotOpen（兼容 API 带 Status 前缀的形态） */
  status: string = '';
  /** 第X章 */
  chapterNum: string = '';
  chapterTitle: string = '';

  /** 归一化状态：Ongoing / Finished / NotOpen */
  normalizedStatus(): string {
    return this.status.replace('Status', '');
  }

  isFinished(): boolean {
    return this.normalizedStatus() === 'Finished';
  }

  /** 状态文案（对齐 Windows ArchonQuestStatus 本地化） */
  statusText(): string {
    const s: string = this.normalizedStatus();
    if (s === 'Finished') {
      return '全部完成';
    }
    if (s === 'NotOpen') {
      return '尚未开启';
    }
    return '进行中';
  }
}

/** 便笺展示需要的 AQ 元数据，顺序与上游 Chapter.json 一致。 */
export class DailyNoteChapterMetadata {
  id: number = 0;
  numberText: string = '';
  title: string = '';

  static fromJson(value: Object): DailyNoteChapterMetadata[] {
    if (!Array.isArray(value)) { throw new Error('魔神任务章节元数据格式不正确'); }
    const chapters: DailyNoteChapterMetadata[] = [];
    const ids: Set<number> = new Set<number>();
    for (const item of value as Object[]) {
      const row: Record<string, Object> = item as Record<string, Object>;
      if (row['QuestType'] !== 0) { continue; }
      const id: Object = row['Id'];
      if (typeof id !== 'number' || !Number.isSafeInteger(id) || id <= 0 || ids.has(id)) {
        throw new Error('魔神任务章节 ID 无效或重复');
      }
      const chapter: DailyNoteChapterMetadata = new DailyNoteChapterMetadata();
      chapter.id = id;
      chapter.numberText = typeof row['Number'] === 'string' ? row['Number'] as string : '';
      chapter.title = typeof row['Title'] === 'string' ? row['Title'] as string : '';
      ids.add(id);
      chapters.push(chapter);
    }
    return chapters;
  }
}

export class Expedition {
  avatarSideIcon: string = '';
  /** 服务器的派遣状态，常见取值为 Ongoing 和 Finished。 */
  status: string = '';
  /** 剩余秒数（字符串或时间戳） */
  remainedTime: string = '';

  /** 15 小时短派遣角色（对齐 Windows Expedition.ShortExpeditionTimeAvatars） */
  private static readonly SHORT_EXPEDITION_AVATARS: string[] = [
    'UI_AvatarIcon_Side_Bennett',
    'UI_AvatarIcon_Side_Chongyun',
    'UI_AvatarIcon_Side_Fischl',
    'UI_AvatarIcon_Side_Keqing',
    'UI_AvatarIcon_Side_Sara',
  ];

  isFinished(): boolean {
    return this.status === 'Finished';
  }

  /** 派遣总时长秒数：短派遣角色 15h，其余 20h（对齐 Windows TotalTime） */
  totalSecond(): number {
    const hours: number = Expedition.isShortAvatar(this.avatarSideIcon) ? 15 : 20;
    return hours * 60 * 60;
  }

  secondsAtRefresh(refreshMs: number): number {
    return this.isFinished() ? 0 : secondsAtCapture(this.remainedTime, refreshMs);
  }

  /** -1 表示未知，0 仅表示预计已到期或服务器确认完成。 */
  remainingSeconds(refreshMs: number, now: number): number {
    if (this.isFinished()) { return 0; }
    const seconds: number = this.secondsAtRefresh(refreshMs);
    return seconds > 0 ? Math.max(0, seconds - elapsedSeconds(refreshMs, now)) : -1;
  }

  /** 已进行秒数（对齐 Windows PassedTime = TotalTime - RemainedTime） */
  passedSecond(refreshMs: number = 0, now: number = Date.now()): number {
    const remaining: number = this.remainingSeconds(refreshMs, now);
    return remaining < 0 ? 0 : Math.max(0, this.totalSecond() - remaining);
  }

  /** side icon 裸文件名：去掉 query/fragment 与 .png（哈希文件名保持原样） */
  private sideIconBaseName(): string {
    if (this.avatarSideIcon.length === 0) {
      return '';
    }
    let raw: string = this.avatarSideIcon;
    const query: number = raw.indexOf('?');
    const fragment: number = raw.indexOf('#');
    let cut: number = -1;
    if (query >= 0) {
      cut = query;
    }
    if (fragment >= 0 && (cut < 0 || fragment < cut)) {
      cut = fragment;
    }
    if (cut >= 0) {
      raw = raw.substring(0, cut);
    }
    const slash: number = raw.lastIndexOf('/');
    let name: string = slash >= 0 ? raw.substring(slash + 1) : raw;
    if (name.endsWith('.png')) {
      name = name.substring(0, name.length - 4);
    }
    return name;
  }

  /**
   * side icon → 本地 AvatarIcon 图标名（UI_AvatarIcon_Side_Xxx → UI_AvatarIcon_Xxx）。
   * 接口对部分角色返回不透明哈希文件名（如 8ae1c762...），本地 rawfile 与静态 CDN 都没有该图标，
   * 此时返回 ''，由 iconUrl() 直接使用接口给的远端 URL（对齐 Windows 直接绑定 AvatarSideIcon）。
   */
  iconName(): string {
    const name: string = this.sideIconBaseName();
    if (name.startsWith('UI_AvatarIcon_Side_')) {
      return name.replace('UI_AvatarIcon_Side_', 'UI_AvatarIcon_');
    }
    if (name.startsWith('UI_AvatarIcon_')) {
      return name;
    }
    return '';
  }

  /** 本地无对应图标时的远端图标 URL（仅接受 http(s)，其余一律返回 '' 走占位） */
  iconUrl(): string {
    if (this.iconName().length > 0 || !/^https?:\/\//.test(this.avatarSideIcon)) {
      return '';
    }
    return this.avatarSideIcon;
  }

  private static isShortAvatar(sideIcon: string): boolean {
    for (const a of Expedition.SHORT_EXPEDITION_AVATARS) {
      if (sideIcon.includes(a)) {
        return true;
      }
    }
    return false;
  }

  /** 剩余时间：已完成 → '已完成'；否则 'X 时 Y 分'（对齐 Windows RemainedTimeFormatted） */
  finishText(refreshMs: number = 0, now: number = Date.now()): string {
    if (this.isFinished()) {
      return '已完成';
    }
    const remainSec: number = this.remainingSeconds(refreshMs, now);
    if (remainSec < 0) { return '--'; }
    if (remainSec <= 0) { return '预计已完成，请刷新'; }
    if (remainSec < 60) { return '不足 1 分'; }
    const h: number = Math.floor(remainSec / 3600);
    const m: number = Math.floor((remainSec % 3600) / 60);
    return `${h} 时 ${m} 分`;
  }
}

export class TransformerRecovery {
  static readonly PERIOD_SECONDS: number = 7 * 86400;
  /** 是否已获得参变仪（obtained；旧缓存 JSON 无该字段时由 hasTransformer 推断） */
  obtained: boolean = false;
  day: number = 0;
  hour: number = 0;
  minute: number = 0;
  second: number = 0;
  reached: boolean = false;

  /** 是否拥有参变仪（兼容仅含冷却字段的旧缓存：有冷却数据/已就绪即视为已获得） */
  hasTransformer(): boolean {
    return this.obtained || this.reached || this.secondsAtRefresh() > 0;
  }

  isReady(): boolean {
    return this.reached;
  }

  /** 与定时提醒共用校验，未知时长或已确认就绪不会生成新的截止时间。 */
  secondsAtRefresh(): number {
    if (this.reached || !Number.isSafeInteger(this.day) || !Number.isSafeInteger(this.hour) ||
      !Number.isSafeInteger(this.minute) || !Number.isSafeInteger(this.second) ||
      this.day < 0 || this.hour < 0 || this.minute < 0 || this.second < 0) { return 0; }
    const total: number = this.day * 86400 + this.hour * 3600 + this.minute * 60 + this.second;
    return total <= TransformerRecovery.PERIOD_SECONDS ? total : 0;
  }

  text(seconds: number = this.secondsAtRefresh()): string {
    if (this.reached) { return '已就绪'; }
    if (seconds <= 0) { return ''; }
    if (seconds < 60) { return `${seconds} 秒`; }
    const parts: string[] = [];
    const days: number = Math.floor(seconds / 86400);
    const hours: number = Math.floor(seconds % 86400 / 3600);
    const minutes: number = Math.floor(seconds % 3600 / 60);
    if (days > 0) { parts.push(`${days} 天`); }
    if (hours > 0) { parts.push(`${hours} 时`); }
    if (minutes > 0) { parts.push(`${minutes} 分`); }
    return parts.join(' ');
  }
}

/** Windows AttendanceRewardStatus 的顺序与接口数字表示一致。未知状态不能按进度推断。 */
export enum AttendanceStatus {
  Unknown = -1,
  Invalid = 0,
  TakenAward = 1,
  WaitTaken = 2,
  Unfinished = 3,
  FinishedNonReward = 4,
  Forbid = 5
}

function nonnegativeAmount(raw: Object): number {
  if (typeof raw !== 'number' && (typeof raw !== 'string' || !/^\d+(\.\d+)?$/.test(raw.trim()))) { return -1; }
  const value: number = Number(raw);
  return Number.isFinite(value) && value >= 0 && value <= Number.MAX_SAFE_INTEGER ? value : -1;
}

export class AttendanceReward {
  static readonly MAX_PROGRESS: number = 2000;
  status: AttendanceStatus = AttendanceStatus.Unknown;
  progress: number = -1;

  static fromJson(data: Object): AttendanceReward {
    const reward: AttendanceReward = new AttendanceReward();
    if (!data || typeof data !== 'object' || Array.isArray(data)) { return reward; }
    const row: Record<string, Object> = data as Record<string, Object>;
    const value: number = nonnegativeAmount(row['progress']);
    if (Number.isInteger(value) && value <= AttendanceReward.MAX_PROGRESS) { reward.progress = value; }
    const status: string = str(row['status']).replace(/^AttendanceRewardStatus/, '');
    switch (status) {
      case '0': case 'Invalid': reward.status = AttendanceStatus.Invalid; break;
      case '1': case 'TakenAward': reward.status = AttendanceStatus.TakenAward; break;
      case '2': case 'WaitTaken': reward.status = AttendanceStatus.WaitTaken; break;
      case '3': case 'Unfinished': reward.status = AttendanceStatus.Unfinished; break;
      case '4': case 'FinishedNonReward': reward.status = AttendanceStatus.FinishedNonReward; break;
      case '5': case 'Forbid': reward.status = AttendanceStatus.Forbid; break;
      default: break;
    }
    return reward;
  }
}

export class DailyTaskStatus {
  finishedTaskNum: number = 0;
  totalTaskNum: number = 0;
  isExtraTaskRewardReceived: boolean = false;
  status: number = 0;
  attendanceVisible: boolean = false;
  storedAttendance: number = -1;
  // The server can express an unspecified reset as the time remaining until UINT32_MAX.
  private static readonly NO_RESET_EPOCH: number = 0xFFFFFFFF;
  private static readonly CAPTURE_TOLERANCE: number = 300;
  storedAttendanceRefreshCountdown: number = 0;
  attendanceRewards: AttendanceReward[] = [];

  readAttendance(data: Record<string, Object>): void {
    this.attendanceVisible = bool(data['attendance_visible']);
    this.storedAttendance = nonnegativeAmount(data['stored_attendance']);
    const seconds: number = nonnegativeAmount(data['stored_attendance_refresh_countdown']);
    this.storedAttendanceRefreshCountdown = Number.isInteger(seconds) && seconds > 0 && seconds <= 8640000000000
      ? seconds : 0;
    const rewards: Object = data['attendance_rewards'];
    this.attendanceRewards = Array.isArray(rewards)
      ? (rewards as Object[]).map((value: Object): AttendanceReward => AttendanceReward.fromJson(value)) : [];
  }

  /** -1 未提供，0 已到预计重置时间。保持长效点数和领取状态不变。 */
  remainingResetSeconds(captured: number, now: number): number {
    if (!this.attendanceVisible || !Number.isSafeInteger(captured) || captured <= 0 || !Number.isFinite(now) ||
      this.storedAttendanceRefreshCountdown <= 0) { return -1; }
    // Compare against the capture time, never the time of reopening a cached snapshot.
    const target: number = Math.floor(captured / 1000) + this.storedAttendanceRefreshCountdown;
    if (target >= DailyTaskStatus.NO_RESET_EPOCH - DailyTaskStatus.CAPTURE_TOLERANCE) { return -1; }
    return Math.max(0, this.storedAttendanceRefreshCountdown - elapsedSeconds(captured, now));
  }

  isAllFinished(): boolean {
    return this.totalTaskNum > 0 && this.finishedTaskNum >= this.totalTaskNum;
  }
}

/** daily_notes.notify_flags 的逐角色开关，首页和本地通知共用。 */
export class NotifyFlags {
  static readonly RESIN: number = 1 << 0;
  static readonly EXPEDITION: number = 1 << 1;
  static readonly DAILY_TASK: number = 1 << 2;
  static readonly TRANSFORMER: number = 1 << 3;
  static readonly HOME_COIN: number = 1 << 4;
  static readonly ALL: number = 31;
}

/** Derived card fields contain neither the API payload nor any owner information. */
export class DailyNoteCardFields {
  resin: string = '--';
  maxResin: string = '--';
  resinRecoveryText: string = '--';
  expeditionText: string = '派遣 --';
  dailyText: string = '每日 --';
  homeCoinText: string = '';
  taskState: string = 'unknown';
  weeklyText: string = '';
  transformerText: string = '';
}

export class DailyNote {
  /** 完整 API data，持久化以免新字段及子对象在缓存过程中丢失。 */
  rawJson: string = '';
  currentResin: number = 0;
  maxResin: number = 160;
  /** 采集时的剩余秒数。历史快照也可能保存绝对时间。 */
  resinRecoveryTime: string = '';
  /** 树脂恢复剩余秒数（部分接口） */
  resinRecoverySecond: number = 0;

  finishedTaskNum: number = 0;
  totalTaskNum: number = 0;
  isExtraTaskRewardReceived: boolean = false;

  remainResinDiscountNum: number = 0;
  resinDiscountNumLimit: number = 0;

  currentHomeCoin: number = 0;
  maxHomeCoin: number = 0;
  homeCoinRecoveryTime: string = '';

  currentExpeditionNum: number = 0;
  maxExpeditionNum: number = 0;
  expeditions: Expedition[] = [];

  transformer: TransformerRecovery = new TransformerRecovery();
  dailyTask: DailyTaskStatus = new DailyTaskStatus();
  /** 区分接口明确返回空列表与未提供任务数据。 */
  hasArchonQuestProgress: boolean = false;
  /** 魔神任务进度（接口明确返回空列表 = 全部完成）。 */
  archonQuests: ArchonQuestChapter[] = [];

  /** 刷新时间戳（本地） */
  refreshTime: number = 0;

  // Numeric defaults in older note views are not evidence of an observed zero.
  private cardResin: boolean = false;
  private cardResinLimit: boolean = false;
  private cardResinDuration: boolean = false;
  private cardTasks: boolean = false;
  private cardReward: boolean | undefined = undefined;
  private cardWeekly: boolean = false;
  private cardCoin: boolean = false;
  private cardExpeditions: boolean = false;
  private cardTransformerLocked: boolean = false;
  private cardTransformerRecovery: boolean = false;

  /** 从 dailyNote API data 解析 */
  static fromJson(data: Object): DailyNote {
    return DailyNote.decode(data, JSON.stringify(data));
  }

  /** 缓存保留原始字节对应的字符串，不再将已解析的数据重新序列化。 */
  static fromStoredJson(raw: string): DailyNote {
    const data: Object = JSON.parse(raw) as Object;
    if (data === null || typeof data !== 'object' || Array.isArray(data) || Object.keys(data).length === 0) {
      throw new Error('便笺缓存缺少快照');
    }
    return DailyNote.decode(data, raw);
  }

  private static decode(data: Object, raw: string): DailyNote {
    const obj = data as Record<string, Object>;
    const note: DailyNote = new DailyNote();
    note.rawJson = raw;
    note.currentResin = number(obj['current_resin'], 0);
    note.maxResin = number(obj['max_resin'], 160);
    note.cardResin = validCardCount(obj['current_resin']);
    note.cardResinLimit = validCardCount(obj['max_resin']) && note.maxResin > 0;
    // 注意：resin_recovery_time 是「距树脂回满的秒数」（对齐 Windows DailyNote.ResinRecoveryTime:int），
    // 不是 Unix 时间戳；home_coin_recovery_time 同理。锚点为本次拉取时间 refreshTime。
    note.resinRecoveryTime = str(obj['resin_recovery_time']);
    note.resinRecoverySecond = number(obj['resin_recovery_time'], 0);
    note.cardResinDuration = validCardCount(obj['resin_recovery_time']) ||
      (typeof obj['resin_recovery_time'] === 'string' && /^\d{4}-\d{2}-\d{2}[ T]/.test(note.resinRecoveryTime));
    note.remainResinDiscountNum = number(obj['remain_resin_discount_num'], 0);
    note.resinDiscountNumLimit = number(obj['resin_discount_num_limit'], 0);
    note.cardWeekly = validCardCount(obj['remain_resin_discount_num']) && validCardCount(obj['resin_discount_num_limit']) &&
      note.resinDiscountNumLimit > 0 && note.remainResinDiscountNum <= note.resinDiscountNumLimit;
    note.currentHomeCoin = number(obj['current_home_coin'], 0);
    note.maxHomeCoin = number(obj['max_home_coin'], 0);
    note.cardCoin = validCardCount(obj['current_home_coin']) && validCardCount(obj['max_home_coin']) &&
      note.maxHomeCoin > 0 && note.currentHomeCoin <= note.maxHomeCoin;
    note.homeCoinRecoveryTime = str(obj['home_coin_recovery_time']);
    note.currentExpeditionNum = number(obj['current_expedition_num'], 0);
    note.maxExpeditionNum = number(obj['max_expedition_num'], 0);

    const exps = obj['expeditions'] as Array<Object>;
    if (Array.isArray(exps)) {
      for (let i = 0; i < exps.length; i++) {
        const e = exps[i] as Record<string, Object>;
        const exp: Expedition = new Expedition();
        // 保留缺失的派遣槽，避免其余条目均已完成时误报「全部完成」。
        if (!e || typeof e !== 'object') { note.expeditions.push(exp); continue; }
        exp.avatarSideIcon = str(e['avatar_side_icon']);
        exp.status = str(e['status']);
        exp.remainedTime = str(e['remained_time']);
        note.expeditions.push(exp);
      }
    }
    const expeditionCount: Object = obj['current_expedition_num'];
    const listed: number = note.expeditions.length;
    note.cardExpeditions = validCardCount(obj['max_expedition_num']) && note.maxExpeditionNum > 0 &&
      listed <= note.maxExpeditionNum && (Array.isArray(exps) || (exps === undefined && validCardCount(expeditionCount))) &&
      (expeditionCount === undefined || (validCardCount(expeditionCount) && note.currentExpeditionNum === listed)) &&
      note.expeditions.every((entry: Expedition): boolean => entry.status === 'Finished' || entry.status === 'Ongoing');
    // transformer
    const tr = obj['transformer'] as Record<string, Object>;
    if (tr !== undefined && tr !== null) {
      note.transformer.obtained = bool(tr['obtained']);
      note.cardTransformerLocked = cardFlag(tr['obtained']) === false;
      const rec = tr['recovery_time'] as Record<string, Object>;
      if (rec !== undefined && rec !== null && (tr['obtained'] === undefined || note.transformer.obtained)) {
        note.transformer.day = durationPart(rec['Day'] ?? rec['day']);
        note.transformer.hour = durationPart(rec['Hour'] ?? rec['hour']);
        note.transformer.minute = durationPart(rec['Minute'] ?? rec['minute']);
        note.transformer.second = durationPart(rec['Second'] ?? rec['second']);
        note.transformer.reached = bool(rec['reached']);
        note.cardTransformerRecovery = rec['reached'] === undefined || cardFlag(rec['reached']) !== undefined;
      }
    }
    // Windows 以顶层字段显示委托。部分历史快照只有 daily_task，逐字段补齐后同步两个视图。
    const dt = obj['daily_task'] as Record<string, Object>;
    const finished: Object = obj['finished_task_num'] ?? dt?.['finished_num'] ?? dt?.['finished_task_num'];
    const total: Object = obj['total_task_num'] ?? dt?.['total_num'] ?? dt?.['total_task_num'];
    const reward: Object = obj['is_extra_task_reward_received'] ?? dt?.['is_extra_task_reward_received'];
    note.finishedTaskNum = number(finished, 0);
    note.totalTaskNum = number(total, 0);
    note.isExtraTaskRewardReceived = bool(reward);
    note.cardTasks = validCardCount(finished) && validCardCount(total) &&
      note.totalTaskNum > 0 && note.finishedTaskNum <= note.totalTaskNum;
    note.cardReward = cardFlag(reward);
    if (dt !== undefined && dt !== null) {
      note.dailyTask.status = number(dt['status'], 0);
      note.dailyTask.readAttendance(dt);
    }
    note.dailyTask.finishedTaskNum = note.finishedTaskNum;
    note.dailyTask.totalTaskNum = note.totalTaskNum;
    note.dailyTask.isExtraTaskRewardReceived = note.isExtraTaskRewardReceived;
    // archon quest progress（魔神任务章节）
    const aqp = obj['archon_quest_progress'] as Record<string, Object>;
    if (aqp !== undefined && aqp !== null) {
      const list = aqp['list'] as Array<Object>;
      if (Array.isArray(list)) {
        note.hasArchonQuestProgress = true;
        for (let i = 0; i < list.length; i++) {
          const q = list[i] as Record<string, Object>;
          if (!q || typeof q !== 'object') {
            note.hasArchonQuestProgress = false;
            note.archonQuests = [];
            break;
          }
          const chapter: ArchonQuestChapter = new ArchonQuestChapter();
          chapter.id = number(q['id'], 0);
          chapter.status = str(q['status']);
          chapter.chapterNum = str(q['chapter_num']);
          chapter.chapterTitle = str(q['chapter_title']);
          note.archonQuests.push(chapter);
        }
      }
    }
    return note;
  }

  /** Anchor both recovery times to capture. The launcher can retain the same strings for hours. */
  cardFields(): DailyNoteCardFields {
    const fields: DailyNoteCardFields = new DailyNoteCardFields();
    const anchored: boolean = Number.isSafeInteger(this.refreshTime) && this.refreshTime > 0;
    if (this.cardResin) { fields.resin = String(this.currentResin); }
    if (this.cardResinLimit) { fields.maxResin = String(this.maxResin); }
    if (this.cardResin && this.cardResinLimit) {
      if (this.currentResin >= this.maxResin) { fields.resinRecoveryText = '树脂已满'; }
      else if (anchored && this.cardResinDuration) {
        const at: number = this.resinRecoveryAt();
        if (at > this.refreshTime && at <= 8640000000000000) {
          fields.resinRecoveryText = '回满 ' + DailyNote.targetClockText(at);
        }
      }
    }
    if (this.cardTasks) {
      fields.taskState = this.commissionState(this.refreshTime);
      fields.dailyText = '每日 ' + this.formattedTask() + (fields.taskState === 'claimed' ? ' ✔' : '');
    }
    if (this.cardWeekly) { fields.weeklyText = String(this.remainResinDiscountNum) + '/' + this.resinDiscountNumLimit; }
    if (this.cardCoin) { fields.homeCoinText = '洞天宝钱 ' + this.currentHomeCoin + '/' + this.maxHomeCoin; }
    if (this.cardExpeditions) { fields.expeditionText = '派遣 ' + this.finishedExpeditionCount() + '/' + this.maxExpeditionNum; }
    if (this.cardTransformerLocked) { fields.transformerText = 'locked'; }
    else if (this.cardTransformerRecovery) {
      const seconds: number = this.transformer.secondsAtRefresh();
      const target: number = this.refreshTime + seconds * 1000;
      if (this.transformer.isReady()) { fields.transformerText = 'ready'; }
      else if (anchored && seconds > 0 && target <= 8640000000000000) {
        fields.transformerText = DailyNote.targetClockText(target);
      }
    }
    return fields;
  }

  /** 从 archon_json / 旧版 prefs 还原章节，缺 ID 的旧记录不按标题猜测身份。 */
  static archonListFromJson(text: string): ArchonQuestChapter[] {
    const list: ArchonQuestChapter[] = [];
    if (text.length === 0) {
      return list;
    }
    try {
      const arr = JSON.parse(text) as Array<Object>;
      for (let i = 0; i < arr.length; i++) {
        const q = arr[i] as Record<string, Object>;
        const chapter: ArchonQuestChapter = new ArchonQuestChapter();
        chapter.id = Number(q['id'] ?? 0);
        chapter.status = String(q['status'] ?? '');
        chapter.chapterNum = String(q['chapterNum'] ?? '');
        chapter.chapterTitle = String(q['chapterTitle'] ?? '');
        list.push(chapter);
      }
    } catch (e) {
      return list;
    }
    return list;
  }

  // ---- 魔神任务（对齐 Windows DailyNoteArchonQuestView / DailyNote.IsArchonQuestFinished）----

  /** 只有接口明确返回空列表，才可确认全部完成。 */
  archonQuestFinished(): boolean {
    return this.hasArchonQuestProgress && this.archonQuests.length === 0;
  }

  /** 主文本：任务状态文案（全部完成/进行中/尚未开启） */
  archonQuestMainText(): string {
    if (!this.hasArchonQuestProgress) {
      return '暂无任务进度';
    }
    if (this.archonQuests.length === 0) {
      return '全部完成';
    }
    return this.archonQuests[0].statusText();
  }

  /** 副文本：'第X章 章节名' / '所有魔神任务已完成'（对齐 Windows FormattedChapter） */
  archonQuestSubText(): string {
    if (!this.hasArchonQuestProgress) {
      return '';
    }
    if (this.archonQuests.length === 0) {
      return '所有魔神任务已完成';
    }
    const c: ArchonQuestChapter = this.archonQuests[0];
    return `${c.chapterNum} ${c.chapterTitle}`.trim();
  }

  // ---- 文本格式化（对齐 Windows DailyNote.cs FormattedX 属性）----

  /** 主文本 '160/160'（对齐 Windows FormattedResin） */
  formattedResin(): string {
    return `${this.currentResin}/${this.maxResin}`;
  }

  /**
   * 树脂副文本（对齐 Windows ResinRecoveryTargetTime）：
   * 只把明确达上限的数值标为已满，超时的旧快照需提示用户复核。
   */
  resinRecoveryTargetText(now: number = Date.now()): string {
    if (this.maxResin > 0 && this.currentResin >= this.maxResin) { return '原粹树脂已完全恢复'; }
    const target: number = this.resinRecoveryAt();
    if (target <= 0) { return '--'; }
    return target <= now ? '预计已回满，请刷新' : `将于 ${DailyNote.targetClockText(target)} 全部恢复`;
  }

  /** 洞天宝钱主文本（对齐 Windows FormattedHomeCoin）：未解锁 '尚未解锁洞天'；否则 'X/Y' */
  formattedHomeCoin(): string {
    return this.maxHomeCoin <= 0 ? '尚未解锁洞天' : `${this.currentHomeCoin}/${this.maxHomeCoin}`;
  }

  /**
   * 洞天宝钱副文本（对齐 Windows FormattedHomeCoinRecoveryTargetTime）：
   * 未解锁 = '尚未解锁洞天'；已满 = '洞天宝钱已达存储上限'；否则 = '将于 MM.dd HH:mm 达到存储上限'
   */
  homeCoinRecoveryTargetText(now: number = Date.now()): string {
    if (this.maxHomeCoin <= 0) { return '尚未解锁洞天'; }
    if (this.currentHomeCoin >= this.maxHomeCoin) { return '洞天宝钱已达存储上限'; }
    const target: number = this.homeCoinRecoveryAt();
    if (target <= 0) { return '--'; }
    return target <= now ? '预计已达上限，请刷新' : `将于 ${DailyNote.targetClockText(target)} 达到存储上限`;
  }

  homeCoinRecoveryAt(): number {
    const sec: number = this.homeCoinRecoverySeconds();
    if (sec <= 0 || this.maxHomeCoin <= 0) { return 0; }
    return (this.refreshTime > 0 ? this.refreshTime : Date.now()) + sec * 1000;
  }

  /** 每日委托主文本 'X/Y'（对齐 Windows FormattedTask） */
  formattedTask(): string {
    return `${this.finishedTaskNum}/${this.totalTaskNum}`;
  }

  /** Count completion and reward collection are independent facts in older snapshots. */
  commissionState(now: number): string {
    if (!this.cardTasks) { return 'unknown'; }
    if (this.refreshTime > 0 && now >= DateUtil.nextNoteReset(this.refreshTime)) { return 'reset'; }
    if (this.cardReward === true) { return 'claimed'; }
    if (this.finishedTaskNum < this.totalTaskNum) { return 'progress'; }
    return this.cardReward === false ? 'claimable' : 'complete';
  }

  displayedTasks(now: number): string {
    const state: string = this.commissionState(now);
    return state === 'reset' || state === 'unknown' ? '—' : this.formattedTask();
  }

  weeklyAvailable(now: number): boolean {
    return this.cardWeekly && !(this.refreshTime > 0 && now >= DateUtil.nextNoteReset(this.refreshTime, true));
  }

  /** 每日委托奖励副文本（对齐 Windows ExtraTaskRewardDescription） */
  extraTaskRewardDescription(): string {
    if (this.isExtraTaskRewardReceived) {
      return '「每日委托」奖励已领取';
    }
    if (!this.cardTasks) { return '暂无委托进度'; }
    if (this.commissionState(this.refreshTime) === 'complete') { return '请核对领取状态'; }
    return this.finishedTaskNum >= this.totalTaskNum
      ? '「每日委托」奖励未领取' : '今日完成委托数量不足';
  }

  /** 周本折扣已消耗次数（对齐 Windows ResinDiscountUsedNum = Limit - Remain） */
  resinDiscountUsedNum(): number {
    return Math.max(0, this.resinDiscountNumLimit - this.remainResinDiscountNum);
  }

  /** 周本折扣主文本 '已消耗/上限'（对齐 Windows FormattedResinDiscount；方向与旧版 remain/limit 相反） */
  formattedResinDiscount(): string {
    return `${this.resinDiscountUsedNum()}/${this.resinDiscountNumLimit}`;
  }

  transformerRemainingSeconds(now: number): number {
    if (this.transformer.isReady()) { return 0; }
    const seconds: number = this.transformer.secondsAtRefresh();
    return seconds > 0 ? Math.max(0, seconds - elapsedSeconds(this.refreshTime, now)) : -1;
  }

  /** 参变仪主文本（对齐 Windows Transformer.ObtainedAndReachedFormatted） */
  transformerMainText(now: number = Date.now()): string {
    if (!this.transformer.hasTransformer()) { return '尚未获得'; }
    if (this.transformer.isReady()) { return '可使用'; }
    const remaining: number = this.transformerRemainingSeconds(now);
    if (remaining < 0) { return '暂无冷却时间'; }
    return remaining === 0 ? '预计已就绪' : '冷却中';
  }

  transformerSubText(now: number = Date.now()): string {
    if (!this.transformer.hasTransformer()) { return '尚未获得参量质变仪'; }
    if (this.transformer.isReady()) { return '已准备完成'; }
    const remaining: number = this.transformerRemainingSeconds(now);
    if (remaining < 0) { return '请刷新便笺以确认'; }
    if (remaining <= 0) { return '预计已就绪，请刷新'; }
    return `${this.transformer.text(remaining)}后可再次使用`;
  }

  hasTransformerProgress(): boolean {
    return this.transformer.isReady() || this.transformer.secondsAtRefresh() > 0;
  }

  transformerElapsedSecond(now: number = Date.now()): number {
    const remaining: number = this.transformerRemainingSeconds(now);
    return remaining < 0 ? 0 : TransformerRecovery.PERIOD_SECONDS - remaining;
  }

  /** 最近一次可见文案变化。主页只显示派遣的确认数量，不为单项派遣驱动计时器。 */
  nextDisplayChange(now: number, detail: boolean): number {
    const ms: number = this.refreshTime;
    if (!Number.isFinite(ms) || ms <= 0 || !Number.isFinite(now)) { return 0; }
    let next: number = firstChange(now, 0, ms + DateUtil.NOTE_STALE_MS + 1);
    if (this.cardTasks) { next = firstChange(now, next, DateUtil.nextNoteReset(ms)); }
    if (this.cardWeekly) { next = firstChange(now, next, DateUtil.nextNoteReset(ms, true)); }
    if (this.currentResin < this.maxResin) { next = firstChange(now, next, this.resinRecoveryAt()); }
    if (this.currentHomeCoin < this.maxHomeCoin) { next = firstChange(now, next, this.homeCoinRecoveryAt()); }
    next = firstChange(now, next, countdownChange(ms, this.transformer.secondsAtRefresh(), now, true));
    if (detail) {
      for (const expedition of this.expeditions) {
        next = firstChange(now, next, countdownChange(ms, expedition.secondsAtRefresh(ms), now, false));
      }
    }
    return next;
  }

  /** 树脂环形进度 0~1 */
  resinProgress(): number {
    if (this.maxResin <= 0) {
      return 0;
    }
    return Math.min(1, this.currentResin / this.maxResin);
  }

  /** 树脂是否达到恢复阈值 */
  resinReached(threshold: number): boolean {
    return threshold > 0 && this.currentResin >= threshold;
  }

  /** 树脂恢复剩余可读文本 */
  resinRecoveryText(): string {
    if (this.maxResin > 0 && this.currentResin >= this.maxResin) { return '树脂已满'; }
    const target: number = this.resinRecoveryAt();
    if (target <= 0) { return '--'; }
    // Cards retain this text between system updates. A fixed clock time cannot become a stale duration.
    return target <= Date.now() ? '预计已回满，请刷新' : `回满 ${DailyNote.targetClockText(target)}`;
  }

  /** Absolute local target, formatted as MM.dd HH:mm. */
  static targetClockText(targetMs: number): string {
    const d: Date = new Date(targetMs);
    return `${DateUtil.pad2(d.getMonth() + 1)}.${DateUtil.pad2(d.getDate())} ` +
      `${DateUtil.pad2(d.getHours())}:${DateUtil.pad2(d.getMinutes())}`;
  }

  /** 回满剩余秒数（resin_recovery_time；兼容历史库里存的字符串形态） */
  resinRecoverySeconds(): number {
    return secondsAtCapture(this.resinRecoveryTime, this.refreshTime, this.resinRecoverySecond);
  }

  homeCoinRecoverySeconds(): number {
    return secondsAtCapture(this.homeCoinRecoveryTime, this.refreshTime);
  }

  resinRecoveryAt(): number {
    const sec: number = this.resinRecoverySeconds();
    if (sec <= 0 || this.maxResin <= 0) { return 0; }
    const anchor: number = this.refreshTime > 0 ? this.refreshTime : Date.now();
    return anchor + sec * 1000;
  }

  /** currentExpeditionNum 是已派出人数，不代表完成；完成按每项状态判定。 */
  finishedExpeditionCount(): number {
    return this.expeditions.filter((exp: Expedition): boolean => exp.isFinished()).length;
  }

  allExpeditionsFinished(): boolean {
    return this.expeditions.length > 0 && this.expeditions.length >= this.currentExpeditionNum &&
      this.expeditions.every((exp: Expedition): boolean => exp.isFinished());
  }

  /** 洞天宝钱是否达到阈值 */
  homeCoinReached(threshold: number): boolean {
    return threshold > 0 && this.currentHomeCoin >= threshold;
  }

  /** 仅按角色设置和快照判断红点。系统通知权限、跨日和去重由发送方处理。 */
  matchesNotification(flag: number, enabledFlags: number, threshold: number = 0): boolean {
    if ((enabledFlags & flag) === 0) { return false; }
    switch (flag) {
      case NotifyFlags.RESIN: return this.resinReached(threshold);
      case NotifyFlags.EXPEDITION: return this.allExpeditionsFinished();
      case NotifyFlags.DAILY_TASK: return this.cardTasks && this.cardReward === false;
      case NotifyFlags.TRANSFORMER: return this.transformer.isReady();
      case NotifyFlags.HOME_COIN: return this.maxHomeCoin > 0 && this.homeCoinReached(threshold);
      default: return false;
    }
  }
}

function validCardCount(value: Object | undefined): boolean {
  if (typeof value === 'number') { return Number.isSafeInteger(value) && value >= 0; }
  return typeof value === 'string' && /^\d+$/.test(value.trim()) && Number.isSafeInteger(Number(value));
}

function cardFlag(value: Object | undefined): boolean | undefined {
  if (value === true || value === 'true' || value === 1 || value === '1') { return true; }
  if (value === false || value === 'false' || value === 0 || value === '0') { return false; }
  return undefined;
}

function durationPart(v: Object): number {
  if (v === undefined || v === null) { return 0; }
  if (typeof v === 'number') { return v; }
  return typeof v === 'string' && /^\d+$/.test(v) ? Number(v) : -1;
}

function number(v: Object, def: number): number {
  if (v === undefined || v === null) {
    return def;
  }
  const n: number = Number(v);
  return Number.isFinite(n) ? n : def;
}

function str(v: Object): string {
  if (v === undefined || v === null) {
    return '';
  }
  return String(v);
}

function bool(v: Object): boolean {
  if (v === undefined || v === null) {
    return false;
  }
  return v === true || v === 'true' || v === 1 || v === '1';
}
