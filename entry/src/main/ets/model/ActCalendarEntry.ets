/**
 * ActCalendarEntry.ets
 * 活动日历条目：对齐米哈游 act_calendar 响应（act_list/fixed_act_list + 卡池列表）。
 */
export class ActCalendarType {
  static readonly ACTIVITY: number = 1;
  static readonly CARD_POOL: number = 2;
  static readonly SIGN_IN: number = 3;
  static readonly OTHER: number = 100;

  static nameOf(type: number): string {
    switch (type) {
      case ActCalendarType.ACTIVITY:
        return '活动';
      case ActCalendarType.CARD_POOL:
        return '卡池';
      case ActCalendarType.SIGN_IN:
        return '签到';
      default:
        return '其他';
    }
  }
}

/** 活动状态：1 未开始 / 2 进行中 */
export enum ActStatus {
  Upcoming = 1,
  Ongoing = 2,
}

/**
 * act_calendar 奖励项（对齐 Windows Web/Hoyolab/Takumi/GameRecord/ActCalendar/ActReward.cs）：
 * item_id / name / icon / wiki_url / num / rarity(QUALITY_* 字符串枚举) / homepage_show。
 */
export class ActRewardEntry {
  itemId: string = '';
  name: string = '';
  /** 图标 URL（webstatic） */
  icon: string = '';
  /** 数量（响应字段 num） */
  num: number = 0;
  /** 品质：1 白 2 绿 3 蓝 4 紫 5 橙（QUALITY_* 解析；失败 0） */
  rarity: number = 0;

  /** 优先识别 ItemIcon 文件名。返回空地址或散列地址时按素材编号匹配随包图标。 */
  iconName(): string {
    const fallback: string = /^[1-9]\d{0,9}$/.test(this.itemId) ? `UI_ItemIcon_${this.itemId}` : '';
    if (this.icon.length === 0) { return fallback; }
    if (this.icon.startsWith('http') || this.icon.startsWith('file://')) {
      const path: string = this.icon.split(/[?#]/)[0];
      const slash: number = path.lastIndexOf('/');
      const file: string = slash >= 0 ? path.substring(slash + 1) : path;
      const dot: number = file.lastIndexOf('.');
      const name: string = dot > 0 ? file.substring(0, dot) : file;
      return name.startsWith('UI_') || !fallback ? name : fallback;
    }
    return this.icon;
  }

  /** 同一活动可以多次发放同种奖励，序号区分内容相同的两项。 */
  displayKey(index: number): string {
    return `${index}_${this.itemId}_${this.num}_${this.rarity}_${this.icon}_${this.name}`;
  }
}

export class ActCalendarEntry {
  id: string = '';
  /** 展示类型（1 活动 2 卡池） */
  type: number = 0;
  typeName: string = '';
  /** 名称（活动 name / 卡池 pool_name） */
  name: string = '';
  /** 描述 */
  desc: string = '';
  /** 服务端活动类型（ActType 枚举） */
  actType: number = 0;
  /** 起止时间戳（毫秒） */
  startTime: number = 0;
  endTime: number = 0;
  /** 活动状态 1 未开始 2 进行中 */
  status: number = 0;
  finished: boolean = false;
  /** 倒计时秒 */
  countdownSeconds: number = 0;
  /** 卡池版本名 */
  versionName: string = '';
  /** 卡池内角色头像 URL 列表 */
  avatarIcons: string[] = [];
  /** 卡池内武器图标 URL 列表 */
  weaponIcons: string[] = [];
  /** 跳转链接 */
  jumpUrl: string = '';

  // ===== 进度详情（字段名对齐 Windows ActCalendar/*.cs 模型，optional 兜底） =====
  /** 奖励列表（act_list 项的 reward_list；卡池无） */
  rewards: ActRewardEntry[] = [];

  /** 深境螺旋 tower_detail：is_unlock / max_star / total_star / has_data（ActTowerDetail.cs） */
  hasTowerDetail: boolean = false;
  towerUnlocked: boolean = false;
  towerMaxStar: number = 0;
  towerTotalStar: number = 0;

  /** 幻想真境剧诗 role_combat_detail：is_unlock / max_round_id / has_data（ActRoleCombatDetail.cs） */
  hasRoleCombatDetail: boolean = false;
  roleCombatUnlocked: boolean = false;
  roleCombatMaxRound: number = 0;
  roleCombatHasData: boolean = false;

  /** 幽境危战 hard_challenge_detail：is_unlock / sub{x,y}（ActHardChallengeDetail.cs） */
  hasHardDetail: boolean = false;
  hardUnlocked: boolean = false;
  hardSubX: number = 0;
  hardSubY: number = 0;
  /** Exclusive end of the Disorder Outbreak phase, based on the server's seconds at receipt. */
  outbreakEnd: number = 0;

  /** 探索 explore_detail：explore_percent（ActExploreDetail.cs） */
  hasExploreDetail: boolean = false;
  explorePercent: number = 0;

  /** 是否进行中 */
  isOngoing(nowMs: number): boolean {
    return this.startTime > 0 && this.startTime <= nowMs && nowMs <= this.endTime;
  }

  hasDates(): boolean {
    return this.startTime > 0 && this.endTime >= this.startTime;
  }

  hasCountdown(nowMs: number): boolean {
    if (this.endTime > 0 && (this.endTime < this.startTime || this.endTime < nowMs)) { return false; }
    return this.hasDates() || (this.startTime <= nowMs && this.outbreakEnd > nowMs);
  }

  /** CardPool.CompositeItems 保留角色和武器的原始顺序。 */
  poolIcons(): string[] {
    return this.avatarIcons.concat(this.weaponIcons);
  }

  /** Next wall-clock instant at which a displayed countdown, start or inclusive end changes. */
  static nextChange(entries: ActCalendarEntry[], now: number): number {
    if (!Number.isFinite(now)) { return 0; }
    let next: number = 0;
    for (const entry of entries) {
      if (entry.startTime > 0 && entry.endTime > 0 && entry.endTime < entry.startTime) { continue; }
      if (entry.endTime > 0 && entry.endTime < now) { continue; }
      const before: boolean = entry.startTime > now;
      const outbreak: boolean = !before && entry.outbreakEnd > now;
      const target: number = before ? entry.startTime : (outbreak ? entry.outbreakEnd : entry.endTime);
      if (!Number.isFinite(target) || target < now || target <= 0) { continue; }
      if (!outbreak && (entry.startTime <= 0 || entry.endTime <= 0)) {
        const boundary: number = before ? target : target + 1;
        if (next === 0 || boundary < next) { next = boundary; }
        continue;
      }
      const remaining: number = target - now;
      const unit: number = remaining >= 86400000 ? 3600000 : (remaining >= 60000 ? 60000 : 1000);
      const change: number = Math.min(target + (before || outbreak ? 0 : 1), now + remaining % unit + 1);
      if (next === 0 || change < next) { next = change; }
    }
    return next;
  }

  /** 状态文案 */
  statusText(nowMs: number): string {
    if (this.endTime > 0 && this.endTime < this.startTime) { return '时间待定'; }
    if (this.startTime > nowMs) {
      return `${ActCalendarEntry.timeSpan(this.startTime - nowMs)}后开始`;
    }
    if (this.isOngoing(nowMs)) {
      return this.finished ? '已完成' : '进行中';
    }
    if (this.endTime > 0 && this.endTime < nowMs) { return '已结束'; }
    if (this.status === ActStatus.Upcoming) { return '未开始'; }
    if (this.status === ActStatus.Ongoing) { return this.finished ? '已完成' : '进行中'; }
    return '时间待定';
  }

  hasProgress(): boolean {
    return this.hasTowerDetail || this.hasRoleCombatDetail || this.hasHardDetail || this.hasExploreDetail;
  }

  /** 进度随活动名称展示。锁定、暂无数据和剧诗幕数由 ActivityLabels 本地化。 */
  progressLine(): string {
    if (this.hasTowerDetail) {
      return this.towerUnlocked ? `${this.towerMaxStar}/${this.towerTotalStar} ★` : '';
    }
    if (this.hasHardDetail) {
      return this.hardUnlocked ? `${this.hardSubX}/${this.hardSubY}` : '';
    }
    if (this.hasExploreDetail) {
      return `${this.explorePercent}%`;
    }
    return '';
  }

  /** 时间跨度文案（对齐 Windows "9 天 18 小时"；默认按天/时/分/秒降级） */
  static timeSpan(ms: number): string {
    const sec: number = ms > 0 ? Math.max(1, Math.floor(ms / 1000)) : 0;
    const day: number = Math.floor(sec / 3600 / 24);
    const hour: number = Math.floor(sec / 3600 % 24);
    const min: number = Math.floor(sec / 60 % 60);
    if (day > 0) {
      return `${day} 天 ${hour} 小时`;
    }
    if (hour > 0) {
      return `${hour} 小时 ${min} 分钟`;
    }
    if (min > 0) {
      return `${min} 分钟`;
    }
    return `${sec} 秒`;
  }

  /** 解析活动项（act_list/fixed_act_list 元素） */
  static fromAct(obj: Object, receivedAt: number = Date.now()): ActCalendarEntry {
    const item = obj as Record<string, Object>;
    const entry: ActCalendarEntry = new ActCalendarEntry();
    entry.id = String(item['id'] ?? '');
    entry.actType = ActCalendarEntry.activityType(item['type']);
    entry.type = entry.actType === 1 ? ActCalendarType.SIGN_IN : ActCalendarType.ACTIVITY;
    entry.typeName = ActCalendarType.nameOf(entry.type);
    entry.name = String(item['name'] ?? '');
    entry.desc = String(item['desc'] ?? '');
    entry.startTime = ActCalendarEntry.toMs(item['start_timestamp']);
    entry.endTime = ActCalendarEntry.toMs(item['end_timestamp']);
    entry.status = Number(item['status'] ?? 0);
    entry.finished = ActCalendarEntry.readBool(item['is_finished']) === true;
    entry.countdownSeconds = ActCalendarEntry.count(item['countdown_seconds']);
    entry.jumpUrl = String(item['strategy'] ?? '');
    // 奖励列表 + 各类型进度详情（optional 兜底，字段名对齐 Windows ActCalendar 模型）
    ActCalendarEntry.parseRewards(entry, item['reward_list']);
    const tower: Record<string, Object> | undefined = ActCalendarEntry.detail(item['tower_detail']);
    if (tower && (entry.actType === 5 || entry.actType === 0)) {
      const unlocked: boolean | undefined = ActCalendarEntry.readBool(tower['is_unlock']);
      const stars: number | undefined = ActCalendarEntry.readCount(tower['max_star']);
      entry.towerUnlocked = unlocked === true;
      entry.towerMaxStar = stars ?? 0;
      entry.towerTotalStar = ActCalendarEntry.count(tower['total_star']);
      entry.hasTowerDetail = unlocked === false || (unlocked === true && stars !== undefined &&
        entry.towerTotalStar > 0 && stars <= entry.towerTotalStar);
    }
    const roleCombat: Record<string, Object> | undefined = ActCalendarEntry.detail(item['role_combat_detail']);
    if (roleCombat && (entry.actType === 6 || entry.actType === 0)) {
      const unlocked: boolean | undefined = ActCalendarEntry.readBool(roleCombat['is_unlock']);
      const round: number | undefined = ActCalendarEntry.readCount(roleCombat['max_round_id']);
      entry.hasRoleCombatDetail = unlocked === false || (unlocked === true && round !== undefined);
      entry.roleCombatUnlocked = unlocked === true;
      entry.roleCombatMaxRound = round ?? 0;
      entry.roleCombatHasData = ActCalendarEntry.readBool(roleCombat['has_data']) === true;
    }
    const hard: Record<string, Object> | undefined = ActCalendarEntry.detail(item['hard_challenge_detail']);
    if (hard && (entry.actType === 10 || entry.actType === 0)) {
      const unlocked: boolean | undefined = ActCalendarEntry.readBool(hard['is_unlock']);
      entry.hasHardDetail = unlocked === false;
      entry.hardUnlocked = unlocked === true;
      const sub: Record<string, Object> | undefined = ActCalendarEntry.detail(hard['sub']);
      if (sub) {
        const progress: number | undefined = ActCalendarEntry.readCount(sub['x']);
        entry.hardSubX = progress ?? 0;
        entry.hardSubY = ActCalendarEntry.count(sub['y']);
        if (entry.hardUnlocked && progress !== undefined && entry.hardSubY > 0 && progress <= entry.hardSubY) {
          entry.hasHardDetail = true;
        }
        const seconds: number = ActCalendarEntry.count(sub['seconds']);
        if (seconds > 0 && Number.isSafeInteger(receivedAt) && receivedAt > 0 &&
          (entry.endTime <= 0 || receivedAt < entry.endTime)) {
          const until: number = receivedAt + seconds * 1000;
          if (Number.isSafeInteger(until)) {
            entry.outbreakEnd = entry.endTime > 0 ? Math.min(until, entry.endTime) : until;
          }
        }
      }
    }
    const explore: Record<string, Object> | undefined = ActCalendarEntry.detail(item['explore_detail']);
    if (explore && (entry.actType === 3 || entry.actType === 0)) {
      const percent: number | undefined = ActCalendarEntry.readCount(explore['explore_percent']);
      if (percent !== undefined && percent <= 100) {
        entry.hasExploreDetail = true;
        entry.explorePercent = percent;
      }
    }
    return entry;
  }

  /** 解析卡池项（*_card_pool_list 元素） */
  static fromCardPool(obj: Object): ActCalendarEntry {
    const item = obj as Record<string, Object>;
    const entry: ActCalendarEntry = new ActCalendarEntry();
    entry.id = String(item['pool_id'] ?? '');
    entry.type = ActCalendarType.CARD_POOL;
    entry.typeName = ActCalendarType.nameOf(entry.type);
    entry.name = String(item['pool_name'] ?? '');
    entry.versionName = String(item['version_name'] ?? '');
    entry.desc = String(item['version_name'] ?? '');
    entry.startTime = ActCalendarEntry.toMs(item['start_timestamp']);
    entry.endTime = ActCalendarEntry.toMs(item['end_timestamp']);
    entry.status = Number(item['pool_status'] ?? 0);
    entry.countdownSeconds = ActCalendarEntry.count(item['countdown_seconds']);
    entry.jumpUrl = String(item['jump_url'] ?? '');
    entry.avatarIcons = ActCalendarEntry.icons(item['avatars']);
    entry.weaponIcons = ActCalendarEntry.icons(item['weapon']);
    return entry;
  }

  private static icons(raw: Object): string[] {
    const icons: string[] = [];
    if (!Array.isArray(raw)) { return icons; }
    for (const value of raw as Object[]) {
      if (value === null || typeof value !== 'object' || Array.isArray(value)) { continue; }
      const icon: Object = (value as Record<string, Object>)['icon'];
      if (typeof icon === 'string' && icon.trim().length > 0) { icons.push(icon.trim()); }
    }
    return icons;
  }

  private static detail(raw: Object): Record<string, Object> | undefined {
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) { return undefined; }
    return raw as Record<string, Object>;
  }

  /** 区分有效的零进度与缺失或格式异常的字段。 */
  private static readCount(value: Object): number | undefined {
    if (typeof value !== 'number' && (typeof value !== 'string' || !/^\d+$/.test(value))) { return undefined; }
    const result: number = Number(value);
    return Number.isSafeInteger(result) && result >= 0 && result <= 2147483647 ? result : undefined;
  }

  private static count(value: Object): number {
    return ActCalendarEntry.readCount(value) ?? 0;
  }

  private static toMs(value: Object): number {
    if (typeof value !== 'number' && (typeof value !== 'string' || !/^\d+$/.test(value))) { return 0; }
    const stamp: number = Number(value);
    if (!Number.isSafeInteger(stamp) || stamp <= 0 || stamp > 253402300799999) { return 0; }
    return stamp > 100000000000 ? stamp : stamp * 1000;
  }

  private static activityType(raw: Object): number {
    switch (String(raw)) {
      case 'ActTypeSignIn': return 1;
      case 'ActTypeDouble': return 2;
      case 'ActTypeExplore': return 3;
      case 'ActTypeLiBen': return 4;
      case 'ActTypeTower': return 5;
      case 'ActTypeRoleCombat': return 6;
      case 'ActTypeHardChallenge': return 10;
      case 'ActTypeOther': return 100;
      default:
        const type: number = Number(raw);
        return Number.isInteger(type) ? type : 0;
    }
  }

  /** reward_list 数组解析（act_list 项；卡池无此字段） */
  private static parseRewards(entry: ActCalendarEntry, raw: Object): void {
    if (!Array.isArray(raw)) { return; }
    const list: Object[] = raw as Object[];
    for (let i = 0; i < list.length; i++) {
      if (list[i] === null || typeof list[i] !== 'object' || Array.isArray(list[i])) { continue; }
      const r = list[i] as Record<string, Object>;
      const reward: ActRewardEntry = new ActRewardEntry();
      const id: Object = r['item_id'];
      reward.itemId = typeof id === 'string' || typeof id === 'number' ? String(id).trim() : '';
      reward.name = typeof r['name'] === 'string' ? String(r['name']).trim() : '';
      reward.icon = typeof r['icon'] === 'string' ? String(r['icon']).trim() : '';
      reward.num = ActCalendarEntry.count(r['num']);
      reward.rarity = ActCalendarEntry.rarityOf(r['rarity']);
      if (reward.itemId || reward.icon || reward.name) { entry.rewards.push(reward); }
    }
  }

  /** 品质解析：QUALITY_* 字符串枚举（ActReward rarity，JsonStringEnumConverter）或数字 */
  private static rarityOf(v: Object): number {
    if (v === undefined || v === null) {
      return 0;
    }
    const s: string = String(v);
    if (s.indexOf('ORANGE_SP') >= 0) {
      return 105;
    }
    if (s.indexOf('ORANGE') >= 0) {
      return 5;
    }
    if (s.indexOf('PURPLE') >= 0) {
      return 4;
    }
    if (s.indexOf('BLUE') >= 0) {
      return 3;
    }
    if (s.indexOf('GREEN') >= 0) {
      return 2;
    }
    if (s.indexOf('WHITE') >= 0) {
      return 1;
    }
    const n: number = Number(s);
    return Number.isNaN(n) ? 0 : n;
  }

  /** 布尔字段兜底解析（响应 true/false 或 1/0） */
  private static readBool(v: Object): boolean | undefined {
    if (typeof v === 'boolean') { return v; }
    if (typeof v !== 'number' && typeof v !== 'string') { return undefined; }
    const s: string = String(v).toLowerCase();
    if (s === 'true' || s === '1') { return true; }
    if (s === 'false' || s === '0') { return false; }
    return undefined;
  }
}
