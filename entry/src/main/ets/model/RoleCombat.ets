/**
 * RoleCombat.ets
 * 幻想真境剧诗（role_combat 接口）模型。
 * 对齐 Windows RoleCombat.cs：data[] + is_unlock + links。
 * data[] 每项：detail（rounds_data / backup_avatars / fight_statisic）+ stat + schedule + has_data。
 */

/** 每回合出战角色 */
export class RoleCombatAvatar {
  avatarId: number = 0;
  avatarType: number = 0;
  name: string = '';
  element: string = '';
  image: string = '';
  level: number = 0;
  rarity: number = 0;
}

/** 敌方怪物 */
export class RoleCombatEnemy {
  name: string = '';
  icon: string = '';
  level: number = 0;
}

/** 卡牌/祝福 */
export class RoleCombatBuff {
  id: number = 0;
  icon: string = '';
  name: string = '';
  desc: string = '';
  isEnhanced: boolean = false;
  /** 辉彩祝福等级（对齐 Windows RoleCombatSplendourBuff.Level） */
  level: number = 0;

  canLoadIcon(imported: boolean): boolean {
    return !imported && (this.icon.startsWith('https://') || this.icon.startsWith('http://'));
  }
}

/** 单回合数据 */
export class RoleCombatRoundData {
  private static readonly TAROT_NUMBERS: string[] = ['', 'I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X'];
  roundId: number = 0;
  avatars: RoleCombatAvatar[] = [];
  choiceCards: RoleCombatBuff[] = [];
  buffs: RoleCombatBuff[] = [];
  enemies: RoleCombatEnemy[] = [];
  isGetMedal: boolean = false;
  isTarot: boolean = false;
  tarotSerialNo: number = 0;
  splendourSummary: string = '';
  splendourBuffs: RoleCombatBuff[] = [];
  finishTime: number = 0;

  label(): string {
    if (!this.isTarot) { return `第 ${this.roundId} 幕`; }
    const number: string = RoleCombatRoundData.TAROT_NUMBERS[this.tarotSerialNo] ?? String(this.tarotSerialNo);
    return number.length > 0 ? `圣牌挑战 ${number}` : '圣牌挑战';
  }
}

/** 战斗统计（最大伤害/最快通关等，对齐 Windows RoleCombatFightStatistics） */
export class RoleCombatAvatarStat {
  /** 角色 id（avatar_id；用于本地元数据图标映射，对齐 Windows IdAvatarMap） */
  avatarId: number = 0;
  /** 角色图标名（avatar_icon） */
  icon: string = '';
  /** 数值（value） */
  value: string = '';
}

/** 战斗统计（最大伤害/最快通关等，对齐 Windows RoleCombatFightStatistics） */
export class RoleCombatFightStatistics {
  /** 最多击破（max_defeat_avatar） */
  maxDefeat: RoleCombatAvatarStat = new RoleCombatAvatarStat();
  /** 最强一击（max_damage_avatar） */
  maxDamage: RoleCombatAvatarStat = new RoleCombatAvatarStat();
  /** 最多承伤（max_take_damage_avatar） */
  maxTakeDamage: RoleCombatAvatarStat = new RoleCombatAvatarStat();
  /** 消弭「幻剧之花」（total_coin_consumed） */
  totalCoinConsumed: RoleCombatAvatarStat = new RoleCombatAvatarStat();
  /** 最快演出角色列表（shortest_avatar_list：avatar_icon + value） */
  shortestAvatarList: RoleCombatAvatarStat[] = [];
  /** 演出总时长（秒） */
  totalUseTime: number = 0;
  /** 是否展示战斗统计（is_show_battle_stats） */
  isShowBattleStats: boolean = false;
}

/** 详情 */
export class RoleCombatDetail {
  roundsData: RoleCombatRoundData[] = [];
  backupAvatars: RoleCombatAvatar[] = [];
  fightStatistics: RoleCombatFightStatistics = new RoleCombatFightStatistics();
}

/** 难度/奖章 */
export class RoleCombatStat {
  difficultyId: number = 0;
  /** 独立的徽章等级。0 表示未获得，旧档未提供时不推断。 */
  heraldry: number | undefined = undefined;
  maxRoundId: number = 0;
  medalNumber: number = 0;
  /** 旧记录未提供的计数不按实际 0 次展示。 */
  hasMedalNumber: boolean = false;
  coinNumber: number | undefined = undefined;
  /** 场外声援（avatar_bonus_num） */
  avatarBonusNumber: number | undefined = undefined;
  /** 助演次数（rent_cnt） */
  rentCount: number | undefined = undefined;
  /** 塔罗完成数（tarot_finished_cnt） */
  tarotFinishedCount: number = 0;
  getMedalRoundList: number[] = [];

  difficultyLabel(): string {
    const labels: string[] = ['', '轻简模式', '普通模式', '困难模式', '卓越模式', '月谕模式'];
    return labels[this.difficultyId] ?? '';
  }
}

/** 周期 */
export class RoleCombatSchedule {
  scheduleType: number = 0;
  scheduleId: number = 0;
  startTime: number = 0;
  endTime: number = 0;
  /** 'yyyy-MM-dd HH:mm:ss'（服务端 ISO） */
  startDateTime: string = '';
  endDateTime: string = '';
}

/** data[] 元素 */
export class RoleCombatDataItem {
  detail: RoleCombatDetail = new RoleCombatDetail();
  stat: RoleCombatStat = new RoleCombatStat();
  schedule: RoleCombatSchedule = new RoleCombatSchedule();
  hasData: boolean = false;
  hasDetailData: boolean = false;
}

/** 顶层 */
export class RoleCombatRoot {
  data: RoleCombatDataItem[] = [];
  isUnlock: boolean = false;
  /** 各期原始 JSON（与 data[] 下标一一对应，service 填充；期数历史入库用，仅内存） */
  itemRawJson: string[] = [];

  /** 单期数据重建（历史存档回看：入库的单期 raw JSON → RoleCombatDataItem） */
  static dataItemFromJson(obj: Object): RoleCombatDataItem {
    return RoleCombatRoot.parseDataItem(obj);
  }

  static historySummary(obj: Object): RoleCombatDataItem {
    return RoleCombatRoot.parseDataItem(obj, true);
  }

  static fromJson(obj: Object): RoleCombatRoot {
    const root: RoleCombatRoot = new RoleCombatRoot();
    const wrapper = obj as Record<string, Object>;
    root.isUnlock = RoleCombatRoot.bool(wrapper['is_unlock']);
    const list = wrapper['data'] as Array<Object>;
    if (list !== undefined && list !== null) {
      for (let i = 0; i < list.length; i++) {
        const item: RoleCombatDataItem = RoleCombatRoot.parseDataItem(list[i]);
        root.data.push(item);
      }
    }
    return root;
  }

  private static parseDataItem(obj: Object, summary: boolean = false): RoleCombatDataItem {
    const o = obj as Record<string, Object>;
    const item: RoleCombatDataItem = new RoleCombatDataItem();
    item.hasData = RoleCombatRoot.bool(o['has_data']);
    item.hasDetailData = RoleCombatRoot.bool(o['has_detail_data']);
    const detail = o['detail'] as Record<string, Object>;
    if (!summary && detail !== undefined && detail !== null) {
      const rounds = detail['rounds_data'] as Array<Object>;
      if (rounds !== undefined && rounds !== null) {
        for (let i = 0; i < rounds.length; i++) {
          item.detail.roundsData.push(RoleCombatRoot.parseRound(rounds[i]));
        }
      }
      const backups = detail['backup_avatars'] as Array<Object>;
      if (backups !== undefined && backups !== null) {
        for (let i = 0; i < backups.length; i++) {
          item.detail.backupAvatars.push(RoleCombatRoot.parseAvatar(backups[i]));
        }
      }
      const fight = detail['fight_statisic'] as Record<string, Object>;
      if (fight !== undefined && fight !== null) {
        item.detail.fightStatistics = RoleCombatRoot.parseFight(fight);
      }
    }
    const stat: Record<string, Object> = (o['stat'] ?? detail?.['detail_stat']) as Record<string, Object>;
    if (stat !== undefined && stat !== null) {
      item.stat.difficultyId = RoleCombatRoot.number(stat['difficulty_id'], 0);
      const heraldry: number | undefined = RoleCombatRoot.count(stat['heraldry']);
      if (heraldry !== undefined && heraldry <= 5) { item.stat.heraldry = heraldry; }
      item.stat.maxRoundId = RoleCombatRoot.number(stat['max_round_id'], 0);
      const medalsEarned: number | undefined = RoleCombatRoot.count(stat['medal_num']);
      item.stat.hasMedalNumber = medalsEarned !== undefined;
      item.stat.medalNumber = medalsEarned ?? 0;
      item.stat.coinNumber = RoleCombatRoot.count(stat['coin_num']);
      item.stat.avatarBonusNumber = RoleCombatRoot.count(stat['avatar_bonus_num']);
      item.stat.rentCount = RoleCombatRoot.count(stat['rent_cnt']);
      item.stat.tarotFinishedCount = RoleCombatRoot.number(stat['tarot_finished_cnt'], 0);
      const medals = stat['get_medal_round_list'] as Array<Object>;
      if (!summary && medals !== undefined && medals !== null) {
        for (let i = 0; i < medals.length; i++) {
          const roundId: number = RoleCombatRoot.count(medals[i]) ?? 0;
          if (roundId > 0) { item.stat.getMedalRoundList.push(roundId); }
        }
      }
    }
    const schedule = o['schedule'] as Record<string, Object>;
    if (schedule !== undefined && schedule !== null) {
      item.schedule.scheduleType = RoleCombatRoot.number(schedule['schedule_type'], 0);
      item.schedule.scheduleId = RoleCombatRoot.number(schedule['schedule_id'], 0);
      item.schedule.startTime = RoleCombatRoot.number(schedule['start_time'], 0);
      item.schedule.endTime = RoleCombatRoot.number(schedule['end_time'], 0);
      item.schedule.startDateTime = RoleCombatRoot.dtStr(schedule['start_date_time']);
      item.schedule.endDateTime = RoleCombatRoot.dtStr(schedule['end_date_time']);
    }
    return item;
  }

  private static parseRound(obj: Object): RoleCombatRoundData {
    const o = obj as Record<string, Object>;
    const round: RoleCombatRoundData = new RoleCombatRoundData();
    round.roundId = RoleCombatRoot.number(o['round_id'], 0);
    round.isGetMedal = RoleCombatRoot.bool(o['is_get_medal']);
    round.isTarot = RoleCombatRoot.bool(o['is_tarot']);
    round.tarotSerialNo = RoleCombatRoot.number(o['tarot_serial_no'], 0);
    round.finishTime = RoleCombatRoot.number(o['finish_time'], 0);
    const avatars = o['avatars'] as Array<Object>;
    if (avatars !== undefined && avatars !== null) {
      for (let i = 0; i < avatars.length; i++) {
        round.avatars.push(RoleCombatRoot.parseAvatar(avatars[i]));
      }
    }
    const choices = o['choice_cards'] as Array<Object>;
    if (choices !== undefined && choices !== null) {
      for (const card of choices) {
        if (card !== undefined && card !== null) { round.choiceCards.push(RoleCombatRoot.parseBuff(card)); }
      }
    }
    const buffs = o['buffs'] as Array<Object>;
    if (buffs !== undefined && buffs !== null) {
      for (let i = 0; i < buffs.length; i++) {
        round.buffs.push(RoleCombatRoot.parseBuff(buffs[i]));
      }
    }
    const splendour: Record<string, Object> | undefined = o['splendour_buff'] as Record<string, Object> | undefined;
    if (splendour !== undefined && splendour !== null) {
      const summary: Record<string, Object> | undefined = splendour['summary'] as Record<string, Object> | undefined;
      round.splendourSummary = RoleCombatRoot.str(summary?.['desc']).replace(/\\n/g, '\n');
      const blessings: Object[] = Array.isArray(splendour['buffs']) ? splendour['buffs'] as Object[] : [];
      for (const raw of blessings) {
        if (raw === null || typeof raw !== 'object') { continue; }
        const blessing: RoleCombatBuff = RoleCombatRoot.parseBuff(raw);
        const effects: Object = (raw as Record<string, Object>)['level_effect'];
        const descriptions: string[] = [];
        if (Array.isArray(effects)) {
          for (const effect of effects as Object[]) {
            if (effect === null || typeof effect !== 'object') { continue; }
            const desc: Object = (effect as Record<string, Object>)['desc'];
            if (typeof desc !== 'string') { continue; }
            const text: string = desc.replace(/\\n/g, '\n').trim();
            if (text.length > 0) { descriptions.push(text); }
          }
        }
        blessing.desc = descriptions.length > 0 ? descriptions.join('\n') : blessing.desc.replace(/\\n/g, '\n');
        round.splendourBuffs.push(blessing);
      }
    }
    const enemies = o['enemies'] as Array<Object>;
    if (enemies !== undefined && enemies !== null) {
      for (let i = 0; i < enemies.length; i++) {
        round.enemies.push(RoleCombatRoot.parseEnemy(enemies[i]));
      }
    }
    return round;
  }

  private static parseAvatar(obj: Object): RoleCombatAvatar {
    const o = obj as Record<string, Object>;
    const a: RoleCombatAvatar = new RoleCombatAvatar();
    a.avatarId = RoleCombatRoot.number(o['avatar_id'], 0);
    a.avatarType = RoleCombatRoot.number(o['avatar_type'], 0);
    a.name = RoleCombatRoot.str(o['name']);
    a.element = RoleCombatRoot.str(o['element']);
    a.image = RoleCombatRoot.str(o['image']);
    a.level = RoleCombatRoot.number(o['level'], 0);
    a.rarity = RoleCombatRoot.number(o['rarity'], 0);
    return a;
  }

  private static parseEnemy(obj: Object): RoleCombatEnemy {
    const o = obj as Record<string, Object>;
    const e: RoleCombatEnemy = new RoleCombatEnemy();
    e.name = RoleCombatRoot.str(o['name']);
    e.icon = RoleCombatRoot.str(o['icon']);
    e.level = RoleCombatRoot.number(o['level'], 0);
    return e;
  }

  private static parseBuff(obj: Object): RoleCombatBuff {
    const o = obj as Record<string, Object>;
    const b: RoleCombatBuff = new RoleCombatBuff();
    b.id = RoleCombatRoot.number(o['id'], 0);
    b.icon = RoleCombatRoot.str(o['icon']);
    b.name = RoleCombatRoot.str(o['name']);
    b.desc = RoleCombatRoot.str(o['desc']);
    b.isEnhanced = RoleCombatRoot.bool(o['is_enhanced']);
    b.level = RoleCombatRoot.count(o['level']) ?? 0;
    return b;
  }

  private static parseFight(obj: Object): RoleCombatFightStatistics {
    const o = obj as Record<string, Object>;
    const f: RoleCombatFightStatistics = new RoleCombatFightStatistics();
    f.totalUseTime = RoleCombatRoot.count(o['total_use_time']) ?? 0;
    // 总用时独立于角色战斗统计。旧档没有开关时仅根据有效角色记录回显。
    const flag: Object = o['is_show_battle_stats'];
    if (flag !== undefined && !RoleCombatRoot.bool(flag)) { return f; }
    f.maxDefeat = RoleCombatRoot.parseAvatarStat(o['max_defeat_avatar']);
    f.maxDamage = RoleCombatRoot.parseAvatarStat(o['max_damage_avatar']);
    f.maxTakeDamage = RoleCombatRoot.parseAvatarStat(o['max_take_damage_avatar']);
    f.totalCoinConsumed = RoleCombatRoot.parseAvatarStat(o['total_coin_consumed']);
    const shortest = o['shortest_avatar_list'] as Array<Object>;
    if (shortest !== undefined && shortest !== null) {
      for (let i = 0; i < shortest.length; i++) {
        const avatar: RoleCombatAvatarStat = RoleCombatRoot.parseAvatarStat(shortest[i]);
        if (avatar.avatarId > 0) { f.shortestAvatarList.push(avatar); }
      }
    }
    f.isShowBattleStats = RoleCombatRoot.bool(flag) || f.maxDefeat.avatarId > 0 || f.maxDamage.avatarId > 0 ||
      f.maxTakeDamage.avatarId > 0 || f.shortestAvatarList.length > 0;
    return f;
  }

  private static parseAvatarStat(obj: Object): RoleCombatAvatarStat {
    const s: RoleCombatAvatarStat = new RoleCombatAvatarStat();
    if (obj === undefined || obj === null) {
      return s;
    }
    const o = obj as Record<string, Object>;
    s.avatarId = RoleCombatRoot.count(o['avatar_id']) ?? 0;
    s.icon = RoleCombatRoot.str(o['avatar_icon']);
    s.value = RoleCombatRoot.str(o['value']);
    return s;
  }

  private static count(v: Object): number | undefined {
    if (typeof v !== 'number' && (typeof v !== 'string' || v.trim().length === 0)) { return undefined; }
    const n: number = Number(v);
    return Number.isSafeInteger(n) && n >= 0 ? n : undefined;
  }

  private static number(v: Object, def: number): number {
    if (v === undefined || v === null) {
      return def;
    }
    const n: number = Number(v);
    return Number.isNaN(n) ? def : n;
  }

  private static str(v: Object | undefined): string {
    if (v === undefined || v === null) {
      return '';
    }
    return String(v);
  }

  /** 米哈游日期对象 {year,month,day,...} → "YYYY/MM/DD"；字符串原样返回 */
  private static dtStr(v: Object): string {
    if (v === undefined || v === null) {
      return '';
    }
    if (typeof v === 'string') {
      return String(v);
    }
    const o = v as Record<string, Object>;
    const y: number = Number(o['year'] ?? 0);
    const mo: number = Number(o['month'] ?? 0);
    const d: number = Number(o['day'] ?? 0);
    if (y <= 0) {
      return '';
    }
    return `${y}/${mo}/${d}`;
  }

  private static bool(v: Object): boolean {
    if (v === undefined || v === null) {
      return false;
    }
    return v === true || v === 1 || v === '1' || v === 'true';
  }
}
