/**
 * Owner- and runtime-epoch-bound local snapshot. It contains no credentials.
 * 多账号条目：_entries 数组按 userId+uid 键存储（上限 6 条，当前账号条目优先保留）；
 * 旧单条目文件（顶层字段）读时自动迁移为单条目数组，写后统一新形态。
 * 发布侧（DailyNoteService.cardDataForCurrentOwner）逐条校验归属后才组装推送数据。
 */
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../../common/AppContext';

const FILE_NAME: string = 'form_snapshot.json';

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

  toRecord(): Record<string, string> {
    const record: Record<string, string> = {};
    record['nickname'] = this.nickname;
    record['resin'] = this.resin;
    record['maxResin'] = this.maxResin;
    record['expeditionText'] = this.expeditionText;
    record['dailyText'] = this.dailyText;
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
    nameCardPic: string = '', primaryUserId: number = 0, primaryUid: string = ''): void {
    const entry: FormSnapshotEntry = new FormSnapshotEntry();
    entry.nickname = nickname;
    entry.resin = resin;
    entry.maxResin = maxResin;
    entry.expeditionText = expeditionText;
    entry.dailyText = dailyText;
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
    const ownerId: number = Number(data['_ownerId'] ?? 0);
    const uid: string = String(data['_uid'] ?? '');
    const epoch: number = Number(data['_epoch'] ?? -1);
    if (!Number.isSafeInteger(ownerId) || ownerId <= 0 || uid.length === 0 ||
      !Number.isSafeInteger(epoch) || epoch < 0) {
      return undefined;
    }
    const entry: FormSnapshotEntry = new FormSnapshotEntry();
    entry.nickname = String(data['nickname'] ?? '--');
    entry.resin = String(data['resin'] ?? '--');
    entry.maxResin = String(data['maxResin'] ?? '--');
    entry.expeditionText = String(data['expeditionText'] ?? '暂无数据');
    entry.dailyText = String(data['dailyText'] ?? '刷新后展示');
    entry.homeCoinText = String(data['homeCoinText'] ?? '--');
    entry.refreshText = String(data['refreshText'] ?? '--');
    entry.refreshMs = Number(data['_refreshMs'] ?? 0);
    entry.resinRecoveryText = String(data['resinRecoveryText'] ?? '--');
    entry.tipText = String(data['tipText'] ?? '');
    entry.nameCardPic = String(data['nameCardPic'] ?? '');
    entry.userId = ownerId;
    entry.uid = uid;
    entry.epoch = epoch;
    return entry;
  }

  private static persistRecord(entries: FormSnapshotEntry[], primary: FormSnapshotEntry): Record<string, Object> {
    const list: Object[] = [];
    for (const e of entries) {
      const row: Record<string, Object> = {};
      row['nickname'] = e.nickname;
      row['resin'] = e.resin;
      row['maxResin'] = e.maxResin;
      row['expeditionText'] = e.expeditionText;
      row['dailyText'] = e.dailyText;
      row['homeCoinText'] = e.homeCoinText;
      row['refreshText'] = e.refreshText;
      row['_refreshMs'] = e.refreshMs;
      row['resinRecoveryText'] = e.resinRecoveryText;
      row['tipText'] = e.tipText;
      row['nameCardPic'] = e.nameCardPic;
      row['_ownerId'] = String(e.userId);
      row['_uid'] = e.uid;
      row['_epoch'] = String(e.epoch);
      list.push(row);
    }
    const root: Record<string, Object> = {};
    root['_entries'] = list;
    // 顶层镜像首条（旧读者兼容：owner()/load() 仍可读当前账号条目）
    root['nickname'] = primary.nickname;
    root['resin'] = primary.resin;
    root['maxResin'] = primary.maxResin;
    root['expeditionText'] = primary.expeditionText;
    root['dailyText'] = primary.dailyText;
    root['homeCoinText'] = primary.homeCoinText;
    root['refreshText'] = primary.refreshText;
    root['resinRecoveryText'] = primary.resinRecoveryText;
    root['tipText'] = primary.tipText;
    root['nameCardPic'] = primary.nameCardPic;
    root['_ownerId'] = String(primary.userId);
    root['_uid'] = primary.uid;
    root['_epoch'] = String(primary.epoch);
    return root;
  }

  static empty(tip: string = ''): Record<string, string> {
    const defaults: Record<string, string> = {
      'nickname': '--', 'resin': '--', 'maxResin': '--', 'expeditionText': '暂无数据',
      'dailyText': '刷新后展示', 'homeCoinText': '--', 'refreshText': '--', 'resinRecoveryText': '--', 'tipText': tip,
      'nameCardPic': '', 'entryCount': '0', 'extraPage': '0',
    };
    // The launcher may merge form updates. Explicitly erase every field from previously visible slots.
    const fields: string[] = ['nickname', 'resin', 'maxResin', 'expeditionText', 'dailyText',
      'homeCoinText', 'refreshText', 'resinRecoveryText'];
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
      return JSON.parse(fileIo.readTextSync(path)) as Record<string, Object>;
    } catch (e) { return {}; }
  }

  static owner(): FormSnapshotOwner {
    const data: Record<string, Object> = FormSnapshot.read();
    const owner: FormSnapshotOwner = new FormSnapshotOwner();
    owner.userId = Number(data['_ownerId'] ?? 0);
    owner.uid = String(data['_uid'] ?? '');
    owner.epoch = Number(data['_epoch'] ?? -1);
    if (!Number.isSafeInteger(owner.userId) || !Number.isSafeInteger(owner.epoch)) { return new FormSnapshotOwner(); }
    return owner;
  }

  /** Callers must validate owner/UID/epoch asynchronously before publishing this display-only payload. */
  static load(): Record<string, string> {
    const defaults: Record<string, string> = FormSnapshot.empty();
    const data: Record<string, Object> = FormSnapshot.read();
    const result: Record<string, string> = {};
    for (const key of Object.keys(defaults)) {
      result[key] = data[key] === undefined ? defaults[key] : String(data[key]);
    }
    return result;
  }

  private static formatTime(ms: number): string {
    if (ms <= 0) { return '--'; }
    const date: Date = new Date(ms);
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    return `${pad(date.getHours())}:${pad(date.getMinutes())}`;
  }
}
