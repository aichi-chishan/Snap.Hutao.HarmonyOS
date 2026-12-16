import { AchievementRecord } from './AchievementData';
import { GachaImportImpact } from './GachaArchive';
import { GachaItem } from './GachaItem';
import { WindowsProject } from './WindowsProject';
import { BackpackImport } from './BackpackData';
import { CharacterArchiveRow } from './CharacterArchive';
import { WindowsScores } from './WindowsScores';

export enum WindowsArchiveKind { Wishes, Achievements, Cultivation, Backpack, Abyss, Theater, HardChallenge, Characters, Scores }

export enum WindowsImportIssue {
  None, File, Schema, Changed, Data, TooLarge, Metadata, Conflict, Write, Cancelled, Empty, LocalChanged
}

export class WindowsImportError extends Error {
  issue: WindowsImportIssue;

  constructor(issue: WindowsImportIssue) {
    super('Windows archive import ' + issue.toString());
    this.issue = issue;
  }
}

export class WindowsArchive {
  kind: WindowsArchiveKind = WindowsArchiveKind.Wishes;
  id: string = '';
  title: string = '';
  count: number = 0;
  extra: number = 0;
  timezone: number = 8;
  materials: number = 0;

  key(): string { return this.kind.toString() + ':' + this.id; }

  static isChallenge(kind: WindowsArchiveKind): boolean {
    return kind === WindowsArchiveKind.Abyss || kind === WindowsArchiveKind.Theater || kind === WindowsArchiveKind.HardChallenge;
  }

  challengeKind(): string {
    if (this.kind === WindowsArchiveKind.Abyss) { return 'abyss'; }
    if (this.kind === WindowsArchiveKind.Theater) { return 'role_combat'; }
    if (this.kind === WindowsArchiveKind.HardChallenge) { return 'hard_challenge'; }
    throw new WindowsImportError(WindowsImportIssue.Data);
  }

  matches(other: WindowsArchive): boolean {
    return this.key() === other.key() && this.title === other.title && this.count === other.count &&
      this.extra === other.extra && this.timezone === other.timezone && this.materials === other.materials;
  }
}

export class WindowsCatalog {
  stamp: string = '';
  archives: WindowsArchive[] = [];
  skipped: number = 0;
}

export class WindowsPeriod {
  scheduleId: number = 0;
  startTime: number = 0;
  endTime: number = 0;
  stars: number = 0;
  json: string = '';
}

export class WindowsPreview {
  archive: WindowsArchive;
  databaseVersion: number = -1;
  wishes: GachaItem[] = [];
  achievements: AchievementRecord[] = [];
  project: WindowsProject | undefined = undefined;
  backpack: BackpackImport | undefined = undefined;
  periods: WindowsPeriod[] = [];
  existingPeriods: Set<number> = new Set<number>();
  wishReview: Map<string, GachaImportImpact> | undefined = undefined;
  incoming: number = 0;
  present: number = 0;
  characters: CharacterArchiveRow[] = [];
  scores: WindowsScores | undefined = undefined;
  completed: number = 0;
  duplicates: number = 0;

  constructor(archive: WindowsArchive) { this.archive = archive; }
}

export class WindowsImportResult {
  title: string = '';
  kind: WindowsArchiveKind = WindowsArchiveKind.Wishes;
  inserted: number = 0;
  skipped: number = 0;
}

export class WindowsField {
  static number(value: string, min: number = 0, max: number = 4294967295): number {
    if (!/^(?:0|-?[1-9]\d{0,15})$/.test(value)) { throw new WindowsImportError(WindowsImportIssue.Data); }
    const parsed: number = Number(value);
    if (!Number.isSafeInteger(parsed) || parsed < min || parsed > max) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return parsed;
  }

  static guid(value: string): boolean {
    return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
  }

  static timezone(value: string): number {
    if (value === '08:00:00') { return 8; }
    if (value === '01:00:00') { return 1; }
    if (value === '-05:00:00') { return -5; }
    throw new WindowsImportError(WindowsImportIssue.Data);
  }
}

/** The reader passes exact decimal strings. No cursor crosses a JS number boundary. */
export interface WindowsArchiveSink {
  wish(id: string, type: string, query: string, item: string, time: string, schedule: string, beyond: boolean): void;
  achievement(id: string, current: string, status: string, time: string): void;
}

/** Microsoft.Data.Sqlite stores DateTimeOffset as yyyy-MM-dd HH:mm:ss.FFFFFFFzzz. */
export class WindowsArchiveTime {
  static seconds(text: string): number {
    const match: RegExpExecArray | null =
      /^(\d{4})-(\d\d)-(\d\d)[ T](\d\d):(\d\d):(\d\d)(?:\.\d{1,7})? ?(Z|[+-]\d\d:\d\d)$/.exec(text);
    if (match === null) { throw new WindowsImportError(WindowsImportIssue.Data); }
    const year: number = Number(match[1]);
    const month: number = Number(match[2]);
    const day: number = Number(match[3]);
    const hour: number = Number(match[4]);
    const minute: number = Number(match[5]);
    const second: number = Number(match[6]);
    const zone: string = match[7];
    const zoneHour: number = zone === 'Z' ? 0 : Number(zone.slice(1, 3));
    const zoneMinute: number = zone === 'Z' ? 0 : Number(zone.slice(4, 6));
    if (year < 1 || hour > 23 || minute > 59 || second > 59 ||
      zoneHour > 14 || zoneMinute > 59 || (zoneHour === 14 && zoneMinute !== 0)) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    // Date.UTC treats 1..99 as 1901..1999. setUTCFullYear preserves the year-1 achievement sentinel.
    const date: Date = new Date(0);
    date.setUTCFullYear(year, month - 1, day);
    if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    const offset: number = (zoneHour * 60 + zoneMinute) * (zone.startsWith('-') ? -1 : 1);
    const value: number = date.getTime() / 1000 + ((hour * 60 + minute) - offset) * 60 + second;
    if (value < -62135596800 || value > 253402300799) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return value;
  }

  static serverTime(text: string): string {
    const seconds: number = WindowsArchiveTime.seconds(text) + 8 * 3600;
    if (seconds < 0 || seconds > 253402300799) { throw new WindowsImportError(WindowsImportIssue.Data); }
    return new Date(seconds * 1000).toISOString().slice(0, 19).replace('T', ' ');
  }
}
