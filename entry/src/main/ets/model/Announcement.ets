/**
 * Announcement.ets
 * 公告分类/条目。
 */

/** 公告类型（对齐 Windows AnnouncementType：getAnnList type_list 元素） */
export class AnnouncementTypeEntry {
  id: number = 0;
  /** 中文名（API name） */
  name: string = '';
  /** 国际化名（mi18n_name，用于页签标题） */
  mi18nName: string = '';
}

/** 按类型分组的公告（对齐 Windows AnnouncementListWrapper：type_id + type_label + list） */
export class AnnouncementGroup {
  typeId: number = 0;
  label: string = '';
  items: Announcement[] = [];
}

export class AnnouncementType {
  static readonly ACTIVITY: number = 1;
  static readonly VERSION: number = 2;
  static readonly NEWS: number = 3;
  static readonly ALL: number = 0;

  static nameOf(type: number): string {
    switch (type) {
      case AnnouncementType.ACTIVITY:
        return '活动';
      case AnnouncementType.VERSION:
        return '版本';
      case AnnouncementType.NEWS:
        return '资讯';
      default:
        return '其他';
    }
  }
}

export class Announcement {
  /** Request-owned origin; never inferred from whichever account is selected later. */
  sourceRegion: string = 'cn_gf01';
  sourceLanguage: string = 'zh-cn';
  sourceLevel: number = 55;
  id: number = 0;
  type: number = 0;
  typeName: string = '';
  title: string = '';
  subtitle: string = '';
  startTime: number = 0;
  endTime: number = 0;
  url: string = '';
  /** 公告横幅图（米哈游官方 URL） */
  banner: string = '';
  /** 详情 HTML（getAnnContent，可选） */
  content: string = '';

  /** Group reusable nodes by the optional category, secondary line and activity badge. */
  static layoutId(item: Announcement, showType: boolean): string {
    const category: boolean = showType && item.typeName.length > 0;
    const secondLine: boolean = item.subtitle.length > 0 && item.title !== item.subtitle;
    return `notice_${category}_${secondLine}_${item.type === AnnouncementType.ACTIVITY}`;
  }

  /** 从 getAnnList 列表项解析 */
  static fromJson(obj: Object, offsetHours: number = 8): Announcement {
    const item = obj as Record<string, Object>;
    const a: Announcement = new Announcement();
    a.id = Number(item['ann_id'] ?? 0);
    a.type = Number(item['type'] ?? 0);
    a.typeName = AnnouncementType.nameOf(a.type);
    a.title = String(item['title'] ?? '');
    a.subtitle = String(item['subtitle'] ?? '');
    a.startTime = Announcement.parseTime(item['start_time'], offsetHours);
    a.endTime = Announcement.parseTime(item['end_time'], offsetHours);
    a.url = String(item['url'] ?? '');
    a.banner = String(item['banner'] ?? '');
    return a;
  }

  /** The wrapper owns unzoned times. Explicit offsets and Unix instants do not need another adjustment. */
  static parseTime(raw: Object | undefined, offsetHours: number = 8): number {
    if (typeof raw !== 'string' && typeof raw !== 'number') { return 0; }
    const text: string = String(raw).trim();
    if (/^\d{1,15}$/.test(text)) {
      const value: number = Number(text);
      const stamp: number = value >= 100000000000 ? value : value * 1000;
      return Number.isSafeInteger(stamp) && stamp > 0 && stamp <= 253402300799999 ? stamp : 0;
    }
    const parts: RegExpExecArray | null =
      /^(\d{4})-(\d\d)-(\d\d)[ T](\d\d):(\d\d):(\d\d)(?:\.(\d{1,9}))?(?: ?(Z|[+-]\d\d:?\d\d))?$/i.exec(text);
    if (!parts) { return 0; }
    const year: number = Number(parts[1]);
    const month: number = Number(parts[2]) - 1;
    const day: number = Number(parts[3]);
    const hour: number = Number(parts[4]);
    const minute: number = Number(parts[5]);
    const second: number = Number(parts[6]);
    if (year < 1970 || hour > 23 || minute > 59 || second > 59) { return 0; }
    const ms: number = Number(((parts[7] ?? '') + '000').slice(0, 3));
    const utc: number = Date.UTC(year, month, day, hour, minute, second, ms);
    const date: Date = new Date(utc);
    if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month || date.getUTCDate() !== day) { return 0; }
    const zone: string = (parts[8] ?? '').toUpperCase();
    let offset: number = offsetHours * 60;
    if (zone === 'Z') { offset = 0; }
    else if (zone) {
      const minutes: number = Number(zone.slice(-2));
      if (minutes > 59) { return 0; }
      offset = (Number(zone.slice(1, 3)) * 60 + minutes) * (zone.startsWith('-') ? -1 : 1);
    }
    if (!Number.isInteger(offset) || Math.abs(offset) > 840) { return 0; }
    const instant: number = utc - offset * 60000;
    return instant > 0 && instant <= 253402300799999 ? instant : 0;
  }
}

export enum AnnouncementUnit { None, Days, Hours, Minutes, Soon }

/** Only the label and color boundary need a wake-up. Distant and expired activity dates stay hidden. */
export class AnnouncementCountdown {
  amount: number = 0;
  unit: AnnouncementUnit = AnnouncementUnit.None;
  pending: boolean = false;
  urgent: boolean = false;
  nextAt: number = 0;

  static at(item: Announcement, now: number): AnnouncementCountdown {
    const badge: AnnouncementCountdown = new AnnouncementCountdown();
    if (item.type !== AnnouncementType.ACTIVITY || !Number.isFinite(now) ||
      (item.startTime > 0 && item.endTime > 0 && item.endTime <= item.startTime)) { return badge; }
    badge.pending = item.startTime > now;
    const target: number = badge.pending ? item.startTime : item.endTime;
    const left: number = target - now;
    if (!Number.isSafeInteger(target) || target <= 0 || left <= 0) { return badge; }
    const day: number = 86400000;
    if (left > 730 * day) { badge.nextAt = target - 730 * day; return badge; }
    badge.urgent = !badge.pending && left <= 10 * day;
    if (left < 60000) {
      badge.unit = AnnouncementUnit.Soon;
      badge.nextAt = target;
      return badge;
    }
    const step: number = left > day ? day : left >= 3600000 ? 3600000 : 60000;
    badge.unit = left > day ? AnnouncementUnit.Days :
      left >= 3600000 ? AnnouncementUnit.Hours : AnnouncementUnit.Minutes;
    badge.amount = Math.floor(left / step);
    badge.nextAt = target - badge.amount * step + 1;
    if (left > day) { badge.nextAt = Math.min(badge.nextAt, target - day); }
    if (!badge.pending && left > 10 * day) { badge.nextAt = Math.min(badge.nextAt, target - 10 * day); }
    return badge;
  }
}

export class AnnouncementDetail {
  annId: number = 0;
  content: string = '';

  static fromJson(obj: Object): AnnouncementDetail {
    const item = obj as Record<string, Object>;
    const d: AnnouncementDetail = new AnnouncementDetail();
    d.annId = Number(item['ann_id'] ?? 0);
    d.content = String(item['content'] ?? '');
    return d;
  }
}
