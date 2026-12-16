/**
 * Owner- and runtime-epoch-bound local snapshot. It contains no credentials.
 * 多账号条目：_entries 数组按 userId+uid 键存储（上限 6 条，当前账号条目优先保留）；
 * 旧单条目文件（顶层字段）读时自动迁移为单条目数组，写后统一新形态。
 * 发布侧（DailyNoteService.cardDataForCurrentOwner）逐条校验归属后才组装推送数据。
 */
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../../common/AppContext';
import { DateUtil } from '../../common/DateUtil';
import { ServerTime } from '../../common/ServerTime';
import { DailyNoteCardFields } from '../../model/DailyNote';

const FILE_NAME: string = 'form_snapshot.json';
const DAY_MS: number = 86400000;

function unsignedField(raw: Object | undefined): number {
  if (typeof raw !== 'number' && (typeof raw !== 'string' || !/^\d+$/.test(raw))) { return -1; }
  const value: number = Number(raw);
  return Number.isSafeInteger(value) && value >= 0 ? value : -1;
}

function snapshotText(raw: Object | undefined, fallback: string): string {
  return typeof raw === 'string' ? raw : fallback;
}

function transformerLabel(raw: Object | undefined): string {
  if (typeof raw !== 'string') { return ''; }
  if (raw === 'ready' || raw === 'locked') { return raw; }
  if (!/^(0[1-9]|1[0-2])\.(0[1-9]|[12]\d|3[01]) ([01]\d|2[0-3]):[0-5]\d$/.test(raw)) {
    return '';
  }
  // The display format omits the year. A leap year accepts February 29 without accepting February 30.
  const month: number = Number(raw.substring(0, 2));
  const day: number = Number(raw.substring(3, 5));
  return new Date(Date.UTC(2000, month - 1, day)).getUTCMonth() === month - 1 ? raw : '';
}

export class FormSnapshotOwner {
  userId: number = 0;
  uid: string = '';
  epoch: number = -1;
}

/** 单条展示数据（与推送键一一对应；归属字段不进推送数据） */
export class FormSnapshotEntry {
  nickname: string = '--';
  resin: string = '--';
  maxResin: string = '--';
  expeditionText: string = '暂无数据';
  dailyText: string = '刷新后展示';
  taskState: string = 'unknown';
  weeklyText: string = '';
  transformerText: string = '';
  homeCoinText: string = '--';
  refreshText: string = '--';
  /** Local write identity. Never exposed to a form. */
  refreshMs: number = 0;
  resinRecoveryText: string = '--';
  tipText: string = '';
  /** 卡面背景名片图（NameCardPic 文件名去扩展名）；空串走纯色卡面（对齐上游 TileBackground） */
  nameCardPic: string = '';
  userId: number = 0;
  uid: string = '';
  epoch: number = -1;

  /** Older snapshots distinguish a claimed reward only by their check mark. */
  readProgress(daily: Object | undefined, task: Object | undefined, weekly: Object | undefined): void {
    this.dailyText = '每日 --';
    this.taskState = 'unknown';
    this.weeklyText = '';
    const counts: RegExpExecArray | null = /^(?:每日\s+)?(\d+)\/(\d+)(?:\s*([✔✓]))?$/.exec(snapshotText(daily, '').trim());
    if (counts !== null) {
      const completed: number = unsignedField(counts[1]);
      const total: number = unsignedField(counts[2]);
      if (completed >= 0 && total > 0 && completed <= total) {
        const claimed: boolean = !!counts[3];
        this.dailyText = '每日 ' + completed + '/' + total + (claimed ? ' ✔' : '');
        this.taskState = claimed ? 'claimed' : completed < total ? 'progress' :
          task === 'claimable' ? 'claimable' : 'complete';
      }
    }
    const discount: RegExpExecArray | null = /^(\d+)\/(\d+)$/.exec(snapshotText(weekly, ''));
    if (discount !== null) {
      const remaining: number = unsignedField(discount[1]);
      const limit: number = unsignedField(discount[2]);
      if (remaining >= 0 && limit > 0 && remaining <= limit) { this.weeklyText = String(remaining) + '/' + limit; }
    }
  }

  toRecord(now: number = Date.now()): Record<string, string> {
    const record: Record<string, string> = {};
    const timed: boolean = Number.isSafeInteger(this.refreshMs) && this.refreshMs > 0 &&
      Number.isSafeInteger(now) && this.refreshMs <= now;
    // The CN server day starts at 04:00. Day zero is a Thursday, so Monday starts week floor((day + 3) / 7).
    const shift: number = (ServerTime.offsetHours('cn_gf01') - 4) * 3600000;
    const captured: number = Math.floor((this.refreshMs + shift) / DAY_MS);
    const today: number = Math.floor((now + shift) / DAY_MS);
    const reset: boolean = timed && today > captured && this.taskState !== 'unknown';
    record['nickname'] = this.nickname;
    record['resin'] = this.resin;
    record['maxResin'] = this.maxResin;
    record['expeditionText'] = this.expeditionText;
    record['dailyText'] = reset ? this.dailyText.replace(' ✔', '') : this.dailyText;
    record['taskState'] = reset ? 'reset' : this.taskState;
    record['freshness'] = timed ? (DateUtil.isNoteStale(this.refreshMs, now) ? 'stale' : 'fresh') : 'unknown';
    record['weeklyText'] = timed && Math.floor((today + 3) / 7) === Math.floor((captured + 3) / 7) ? this.weeklyText : '';
    record['transformerText'] = this.transformerText;
    record['homeCoinText'] = this.homeCoinText;
    record['refreshText'] = this.refreshText;
    record['resinRecoveryText'] = this.resinRecoveryText;
    record['tipText'] = this.tipText;
    record['nameCardPic'] = this.nameCardPic;
    return record;
  }
}

export class FormSnapshot {
  /** 条目上限（2*4 宽卡多行渲染上限，超出按最近刷新淘汰尾部） */
  static readonly MAX_ENTRIES: number = 6;

  static save(resin: string, maxResin: string, expeditionText: string,
    dailyText: string, homeCoinText: string, nickname: string, refreshMs: number,
    resinRecoveryText: string, userId: number = 0, uid: string = '', epoch: number = -1,
    nameCardPic: string = '', primaryUserId: number = 0, primaryUid: string = '', fields?: DailyNoteCardFields): void {
    const entry: FormSnapshotEntry = new FormSnapshotEntry();
    entry.nickname = nickname;
    entry.resin = resin;
    entry.maxResin = maxResin;
    entry.expeditionText = expeditionText;
    entry.readProgress(dailyText, fields?.taskState, fields?.weeklyText);
    entry.transformerText = transformerLabel(fields?.transformerText);
    entry.homeCoinText = homeCoinText;
    entry.refreshText = FormSnapshot.formatTime(refreshMs);
    entry.refreshMs = refreshMs;
    entry.resinRecoveryText = resinRecoveryText;
    entry.tipText = '';
    entry.nameCardPic = nameCardPic;
    entry.userId = userId;
    entry.uid = uid;
    entry.epoch = epoch;
    FormSnapshot.upsert(entry, primaryUserId, primaryUid);
  }

  /** 按 userId+uid 键 upsert 并写回多条目文件；同键刷新置顶，其余保持既有顺序 */
  static upsert(entry: FormSnapshotEntry, primaryUserId: number = 0, primaryUid: string = ''): void {
    const entries: FormSnapshotEntry[] = FormSnapshot.entries().filter((e: FormSnapshotEntry): boolean =>
      !(e.userId === entry.userId && e.uid === entry.uid && entry.userId > 0 && entry.uid.length > 0));
    entries.unshift(entry);
    // Retain the selected role when more than six tracked roles refresh in the same round.
    const primary: number = entries.findIndex((row: FormSnapshotEntry): boolean => row.userId === primaryUserId &&
      row.uid === primaryUid && row.epoch === entry.epoch);
    if (primary > 0) { entries.unshift(entries.splice(primary, 1)[0]); }
    while (entries.length > FormSnapshot.MAX_ENTRIES) { entries.pop(); }
    FormSnapshot.write(FormSnapshot.persistRecord(entries, entries[0]));
  }

  /** 旧单条目顶层字段（_ownerId/_uid）兼容读出 */
  private static legacyEntry(data: Record<string, Object>): FormSnapshotEntry | undefined {
    const ownerId: number = unsignedField(data['_ownerId']);
    const role: Object = data['_uid'];
    const uid: string = typeof role === 'number' && Number.isSafeInteger(role) ? String(role) : snapshotText(role, '');
    const epoch: number = unsignedField(data['_epoch']);
    if (ownerId <= 0 || !/^\d{9,10}$/.test(uid) || epoch < 0) {
      return undefined;
    }
    const entry: FormSnapshotEntry = new FormSnapshotEntry();
    entry.nickname = snapshotText(data['nickname'], '--');
    const resin: number = unsignedField(data['resin']);
    const limit: number = unsignedField(data['maxResin']);
    entry.resin = resin >= 0 ? String(resin) : '--';
    entry.maxResin = limit > 0 ? String(limit) : '--';
    entry.expeditionText = snapshotText(data['expeditionText'], '暂无数据');
    entry.readProgress(data['dailyText'], data['taskState'], data['weeklyText']);
    entry.transformerText = transformerLabel(data['transformerText']);
    entry.homeCoinText = snapshotText(data['homeCoinText'], '--');
    entry.refreshText = snapshotText(data['refreshText'], '--');
    entry.refreshMs = Math.max(0, unsignedField(data['_refreshMs']));
    entry.resinRecoveryText = resin >= 0 && limit > 0 ? snapshotText(data['resinRecoveryText'], '--') : '--';
    entry.tipText = snapshotText(data['tipText'], '');
    entry.nameCardPic = snapshotText(data['nameCardPic'], '');
    entry.userId = ownerId;
    entry.uid = uid;
    entry.epoch = epoch;
    return entry;
  }

  /** Persist facts, not a previous render's freshness or daily reset status. */
  private static stored(entry: FormSnapshotEntry): Record<string, Object> {
    const row: Record<string, Object> = {};
    row['nickname'] = entry.nickname;
    row['resin'] = entry.resin;
    row['maxResin'] = entry.maxResin;
    row['expeditionText'] = entry.expeditionText;
    row['dailyText'] = entry.dailyText;
    row['taskState'] = entry.taskState;
    row['weeklyText'] = entry.weeklyText;
    row['transformerText'] = entry.transformerText;
    row['homeCoinText'] = entry.homeCoinText;
    row['refreshText'] = entry.refreshText;
    row['_refreshMs'] = entry.refreshMs;
    row['resinRecoveryText'] = entry.resinRecoveryText;
    row['tipText'] = entry.tipText;
    row['nameCardPic'] = entry.nameCardPic;
    row['_ownerId'] = String(entry.userId);
    row['_uid'] = entry.uid;
    row['_epoch'] = String(entry.epoch);
    return row;
  }

  private static persistRecord(entries: FormSnapshotEntry[], primary: FormSnapshotEntry): Record<string, Object> {
    const root: Record<string, Object> = FormSnapshot.stored(primary);
    root['_entries'] = entries.map((entry: FormSnapshotEntry): Record<string, Object> => FormSnapshot.stored(entry));
    return root;
  }

  static empty(tip: string = ''): Record<string, string> {
    const defaults: Record<string, string> = {
      'nickname': '--', 'resin': '--', 'maxResin': '--', 'expeditionText': '暂无数据',
      'dailyText': '刷新后展示', 'homeCoinText': '--', 'refreshText': '--', 'resinRecoveryText': '--', 'tipText': tip,
      'nameCardPic': '', 'entryCount': '0', 'extraPage': '0', 'formDimension': '2',
      'taskState': 'unknown', 'freshness': 'unknown', 'weeklyText': '', 'transformerText': '',
      'primaryDetail': 'expedition', 'secondaryDetail': 'coin', 'showNickname': '1', 'showExtras': '1',
      'artVisibility': '68', 'blurRadius': '0', 'artScale': '100',
    };
    // The launcher may merge form updates. Explicitly erase every field from previously visible slots.
    const fields: string[] = ['nickname', 'resin', 'maxResin', 'expeditionText', 'dailyText',
      'homeCoinText', 'refreshText', 'resinRecoveryText', 'taskState', 'freshness', 'weeklyText', 'transformerText'];
    for (let slot: number = 1; slot < FormSnapshot.MAX_ENTRIES; slot++) {
      for (const field of fields) { defaults[`entry${slot}_${field}`] = ''; }
    }
    return defaults;
  }

  static clear(): void { FormSnapshot.write(FormSnapshot.empty()); }

  /** 全部条目（新 _entries 优先；旧单条目文件迁移为单元素数组；无归属返回空） */
  static entries(): FormSnapshotEntry[] {
    const data: Record<string, Object> = FormSnapshot.read();
    const raw: Object | undefined = data['_entries'];
    if (Array.isArray(raw)) {
      const out: FormSnapshotEntry[] = [];
      for (const row of raw as Object[]) {
        if (out.length >= FormSnapshot.MAX_ENTRIES) { break; }
        if (row === null || typeof row !== 'object') { continue; }
        const entry: FormSnapshotEntry | undefined = FormSnapshot.legacyEntry(row as Record<string, Object>);
        if (entry !== undefined && !out.some((e: FormSnapshotEntry): boolean =>
          e.userId === entry.userId && e.uid === entry.uid)) { out.push(entry); }
      }
      return out;
    }
    if (raw !== undefined) { return []; }
    const legacy: FormSnapshotEntry | undefined = FormSnapshot.legacyEntry(data);
    return legacy === undefined ? [] : [legacy];
  }

  /** 按键删除条目（账号删除/取消追踪时调用）；无变化时不写文件 */
  static remove(userId: number, uid: string, epoch: number = -1, refreshMs: number = -1): void {
    const entries: FormSnapshotEntry[] = FormSnapshot.entries();
    const kept: FormSnapshotEntry[] = entries.filter((e: FormSnapshotEntry): boolean =>
      !(e.userId === userId && e.uid === uid && (epoch < 0 || e.epoch === epoch) &&
        (refreshMs < 0 || e.refreshMs === refreshMs)));
    if (kept.length === entries.length) { return; }
    if (kept.length === 0) {
      FormSnapshot.write(FormSnapshot.empty());
      return;
    }
    FormSnapshot.write(FormSnapshot.persistRecord(kept, kept[0]));
  }

  private static write(snapshot: Record<string, Object>): void {
    const root: string = AppContextProvider.getFilesDir();
    if (!root) { throw new Error('卡片目录不可用'); }
    const path: string = `${root}/${FILE_NAME}`;
    const staging: string = `${path}.${util.generateRandomUUID()}.tmp`;
    const bytes: Uint8Array = util.TextEncoder.create().encodeInto(JSON.stringify(snapshot));
    let created: boolean = false;
    try {
      const file: fileIo.File = fileIo.openSync(staging,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.NOFOLLOW);
      created = true;
      try {
        if (fileIo.writeSync(file.fd, bytes.buffer as ArrayBuffer) !== bytes.byteLength) {
          throw new Error('卡片数据写入不完整');
        }
        fileIo.fsyncSync(file.fd);
      } finally { fileIo.closeSync(file); }
      fileIo.renameSync(staging, path);
      created = false;
    } finally {
      if (created) { try { fileIo.unlinkSync(staging); } catch (_) {} }
    }
  }

  private static read(): Record<string, Object> {
    try {
      const root: string = AppContextProvider.getFilesDir();
      if (!root) { return {}; }
      const path: string = `${root}/${FILE_NAME}`;
      const data: Object = JSON.parse(fileIo.readTextSync(path)) as Object;
      if (!data || typeof data !== 'object' || Array.isArray(data)) { return {}; }
      return data as Record<string, Object>;
    } catch (e) { return {}; }
  }

  static owner(): FormSnapshotOwner {
    const entry: FormSnapshotEntry | undefined = FormSnapshot.entries()[0];
    const owner: FormSnapshotOwner = new FormSnapshotOwner();
    if (entry !== undefined) {
      owner.userId = entry.userId;
      owner.uid = entry.uid;
      owner.epoch = entry.epoch;
    }
    return owner;
  }

  /** Only the validated primary row supplies legacy display values. Never forward raw prefixed keys. */
  static load(): Record<string, string> {
    const result: Record<string, string> = FormSnapshot.empty();
    const entry: FormSnapshotEntry | undefined = FormSnapshot.entries()[0];
    if (entry !== undefined) {
      const record: Record<string, string> = entry.toRecord();
      for (const key of Object.keys(record)) { result[key] = record[key]; }
    }
    return result;
  }

  private static formatTime(ms: number): string {
    if (!Number.isSafeInteger(ms) || ms <= 0 || ms > 8640000000000000) { return '--'; }
    const date: Date = new Date(ms);
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    return `${pad(date.getHours())}:${pad(date.getMinutes())}`;
  }
}
