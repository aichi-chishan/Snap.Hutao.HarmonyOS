/** Public game art only. Neither a character's game ID nor a form ID is part of a widget payload. */
export class DecorArt {
  avatarId: number = 0;
  name: string = '';
  title: string = '';
  picture: string = '';
  icon: string = '';
  birth: string = '';

  private static fromPreset(id: number, name: string, title: string, key: string, birth: string): DecorArt {
    const art: DecorArt = new DecorArt();
    art.avatarId = id;
    art.name = name;
    art.title = title;
    art.picture = 'UI_NameCardPic_' + key + '_P';
    art.icon = 'UI_AvatarIcon_' + key;
    art.birth = birth;
    return art;
  }

  /** These four pairs are packaged previews. Adding a card is synchronous and needs no database. */
  static preset(kind: string): DecorArt {
    switch (kind) {
      case 'CharacterPortrait': return DecorArt.fromPreset(10000037, '甘雨', '循循守月', 'Ganyu', '12/2');
      case 'ScenicClock': return DecorArt.fromPreset(10000047, '枫原万叶', '红叶逐荒波', 'Kazuha', '10/29');
      case 'CharacterBirthday': return DecorArt.fromPreset(10000089, '芙宁娜', '不休独舞', 'Furina', '10/13');
      default: return DecorArt.fromPreset(10000046, '胡桃', '雪霁梅香', 'Hutao', '7/15');
    }
  }

  static birthLabel(birth: string): string {
    if (typeof birth !== 'string' || !/^\d{1,2}\/\d{1,2}$/.test(birth)) { return ''; }
    const parts: string[] = birth.split('/');
    const month: number = Number(parts[0]);
    const day: number = Number(parts[1]);
    const limits: number[] = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    if (month < 1 || month > 12 || day < 1 || day > limits[month - 1]) { return ''; }
    return String(month).padStart(2, '0') + '.' + String(day).padStart(2, '0');
  }

  static validLabels(name: string, title: string): boolean {
    return typeof name === 'string' && name.trim().length > 0 && name.length <= 128 &&
      typeof title === 'string' && title.length <= 256;
  }

  /** Represent the local calendar date at UTC midnight so DST never shifts a day count. */
  private static day(now: Date): number {
    return Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()) / 86400000;
  }

  static daysLeft(birth: string, now: Date = new Date()): string {
    const label: string = DecorArt.birthLabel(birth);
    if (!label || !Number.isFinite(now.getTime())) { return ''; }
    const month: number = Number(label.substring(0, 2)) - 1;
    const day: number = Number(label.substring(3));
    const today: number = DecorArt.day(now);
    const year: number = now.getFullYear();
    // A skipped century leap day can leave eight years between two February 29ths.
    for (let candidate: number = year; candidate <= year + 8; candidate++) {
      const date: Date = new Date(Date.UTC(candidate, month, day));
      if (date.getUTCMonth() !== month) { continue; }
      const delta: number = date.getTime() / 86400000 - today;
      if (delta >= 0) { return String(delta); }
    }
    return '';
  }

  /** The saved choice and the small preset pool appear once each in a deterministic local-day cycle. */
  static forDay(art: DecorArt, now: Date = new Date()): DecorArt {
    const pool: DecorArt[] = [art];
    for (const kind of DecorInstance.KINDS) {
      const candidate: DecorArt = DecorArt.preset(kind);
      if (candidate.avatarId !== art.avatarId) { pool.push(candidate); }
    }
    const index: number = DecorArt.day(now) % pool.length;
    return pool[(index + pool.length) % pool.length] ?? art;
  }
}

export class DecorInstance {
  static readonly KINDS: string[] = ['NameCardGallery', 'CharacterPortrait', 'ScenicClock', 'CharacterBirthday'];
  formId: string = '';
  kind: string = '';
  dimension: number = 2;
  art: DecorArt = new DecorArt();
  daily: boolean = false;
  artScale: number = 100;
  blurRadius: number = 0;
  /** Local database row identity. A deleted and re-added form must reject the old editor. */
  binding: number = 0;
  /** Only optional translations for the four bundled presets, captured in the editor's language. */
  rotationLabels: Record<string, string[]> = {};

  static validId(id: string): boolean {
    return typeof id === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(id);
  }

  static validScale(value: number): boolean { return Number.isInteger(value) && value >= 100 && value <= 160; }
  static validBlur(value: number): boolean { return Number.isInteger(value) && value >= 0 && value <= 24; }

  static initial(kind: string, dimension: number): DecorInstance {
    const entry: DecorInstance = new DecorInstance();
    entry.kind = kind;
    entry.dimension = dimension === 3 ? 3 : 2;
    entry.art = DecorArt.preset(kind);
    return entry;
  }

  /** All form fields are explicitly overwritten, including empty values on a reused instance. */
  payload(now: Date = new Date()): Record<string, string> {
    const birthday: boolean = this.kind === 'CharacterBirthday';
    const art: DecorArt = this.daily && !birthday ? DecorArt.forDay(this.art, now) : this.art;
    const labels: string[] | undefined = this.rotationLabels[String(art.avatarId)];
    const data: Record<string, string> = {
      'formDimension': this.dimension === 3 ? '3' : '2',
      'picture': art.picture,
      'icon': art.icon,
      'characterName': labels?.[0] ?? art.name,
      'characterTitle': labels?.[1] ?? art.title,
      'birth': DecorArt.birthLabel(art.birth),
      'daysLeft': birthday ? DecorArt.daysLeft(art.birth, now) : '',
      'artScale': String(this.artScale),
      'blurRadius': String(this.blurRadius)
    };
    return data;
  }
}
