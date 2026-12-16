/**
 * DailyNoteRepo.ets
 * daily_notes 表 CRUD：按 user+uid 查询/upsert，阈值字段（树脂/洞天宝钱）与通知开关位读写。
 */
import { relationalStore } from '@kit.ArkData';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { DailyNote, Expedition } from '../../model/DailyNote';
import { Logger } from '../../common/Logger';

const TAG: string = 'DailyNoteRepo';

/** DB 行包装：便笺数据 + 阈值 + 开关位 */
export class DailyNoteRecord {
  note: DailyNote;

  constructor(note: DailyNote = new DailyNote()) { this.note = note; }

  resinNotifyThreshold: number = 120;
  homeCoinNotifyThreshold: number = 1800;
  /** 位：0=树脂 1=派遣 2=每日 3=参变仪 4=洞天宝钱 */
  notifyFlags: number = 31;
}

export class DailyNoteTrackedEntry {
  userId: number = 0;
  uid: string = '';
  nickname: string = '';
  region: string = '';
  level: number = 0;
  record: DailyNoteRecord | undefined = undefined;
}

/** 仅在当前结果集内复用，旧版独立列留到需要回退时再读取。 */
class NoteColumns {
  readonly raw: number;
  readonly time: number;
  readonly resin: number;
  readonly coin: number;
  readonly flags: number;

  constructor(rs: relationalStore.ResultSet) {
    this.raw = rs.getColumnIndex('raw_json');
    this.time = rs.getColumnIndex('refresh_time');
    this.resin = rs.getColumnIndex('resin_notify_threshold');
    this.coin = rs.getColumnIndex('home_coin_notify_threshold');
    this.flags = rs.getColumnIndex('notify_flags');
  }
}

export class DailyNoteRepo {
  /** upsert（存在则更新数据+刷新时间，保留阈值/开关） */
  static async upsert(userId: number, uid: string, note: DailyNote,
    isCurrent?: () => Promise<boolean>): Promise<void> {
    const values: relationalStore.ValuesBucket = {
      'user_id': userId,
      'uid': uid,
      'current_resin': note.currentResin,
      'max_resin': note.maxResin,
      'resin_recovery_time': note.resinRecoveryTime,
      'finished_task_num': note.finishedTaskNum,
      'total_task_num': note.totalTaskNum,
      'is_extra_task_reward_received': note.isExtraTaskRewardReceived ? 1 : 0,
      'remain_resin_discount_num': note.remainResinDiscountNum,
      'limit_resin_discount_num': note.resinDiscountNumLimit,
      'current_home_coin': note.currentHomeCoin,
      'max_home_coin': note.maxHomeCoin,
      'home_coin_recovery_time': note.homeCoinRecoveryTime,
      'current_expedition_num': note.currentExpeditionNum,
      'max_expedition_num': note.maxExpeditionNum,
      'expeditions_json': JSON.stringify(note.expeditions),
      'transformer_json': JSON.stringify(note.transformer),
      'archon_json': JSON.stringify(note.archonQuests),
      'raw_json': note.rawJson,
      'refresh_time': Number.isSafeInteger(note.refreshTime) && note.refreshTime > 0 ? note.refreshTime : Date.now(),
    };
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('daily_notes');
    pred.equalTo('user_id', userId);
    pred.equalTo('uid', uid);
    if (isCurrent !== undefined) {
      if (!await isCurrent()) { return; }
      // Serialize guarded native writes against account deletion/backup replacement in this DB.
      const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
      const transaction: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
      try {
        if (!await isCurrent()) { await transaction.rollback(); return; }
        const current: relationalStore.ResultSet = await transaction.query(pred);
        let exists: boolean = false;
        try { exists = current.goToFirstRow(); } finally { current.close(); }
        if (!await isCurrent()) { await transaction.rollback(); return; }
        if (exists) { await transaction.update(values, pred); }
        else { await transaction.insert('daily_notes', values); }
        if (!await isCurrent()) { await transaction.rollback(); return; }
        await transaction.commit();
      } catch (e) {
        await transaction.rollback();
        throw new Error('便笺缓存写入未完成');
      }
      return;
    }
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    let hasRow: boolean = false;
    try {
      hasRow = rs.goToFirstRow();
    } finally {
      rs.close();
    }
    if (hasRow) {
      const up: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('daily_notes');
      up.equalTo('user_id', userId);
      up.equalTo('uid', uid);
      await RelationalStoreHelper.update('daily_notes', values, up);
    } else {
      await RelationalStoreHelper.insert('daily_notes', values);
    }
    Logger.info(TAG, 'upsert daily note');
  }

  /** Read only role display fields and optional note data. Do not hydrate accounts or their credentials. */
  static async listTracked(include: (owner: number, uid: string, region: string) => boolean,
    selectedOnly: boolean = false): Promise<DailyNoteTrackedEntry[]> {
    // The read-only fallback must see an actual selected row. A preference by itself cannot establish ownership.
    const scope: string = selectedOnly ? 'AND u.is_selected=1 AND r.is_default=1 AND d.id IS NOT NULL ' +
      'AND (SELECT COUNT(*) FROM user_accounts WHERE is_selected=1)=1 ' +
      'AND (SELECT COUNT(*) FROM user_game_roles WHERE user_id=u.id AND is_default=1)=1 ' : '';
    const sql: string = "SELECT r.user_id AS owner_id, r.game_uid AS role_uid, r.region AS role_region, " +
      "COALESCE(r.nickname,'') AS role_name, COALESCE(r.level,0) AS role_level, " +
      'CASE WHEN d.id IS NULL THEN 0 ELSE 1 END AS has_note, d.* ' +
      'FROM user_accounts u JOIN user_game_roles r ON u.id=r.user_id ' +
      'LEFT JOIN daily_notes d ON d.id=(SELECT n.id FROM daily_notes n ' +
      'WHERE n.user_id=r.user_id AND n.uid=r.game_uid ORDER BY n.refresh_time DESC, n.id DESC LIMIT 1) ' +
      'WHERE u.is_oversea=0 ' + scope + 'ORDER BY u.created_at DESC, u.id DESC, r.is_default DESC, r.id';
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(sql);
    const entries: DailyNoteTrackedEntry[] = [];
    const seen: Set<string> = new Set<string>();
    try {
      const userColumn: number = rs.getColumnIndex('owner_id');
      const uidColumn: number = rs.getColumnIndex('role_uid');
      const regionColumn: number = rs.getColumnIndex('role_region');
      const nameColumn: number = rs.getColumnIndex('role_name');
      const levelColumn: number = rs.getColumnIndex('role_level');
      const noteColumn: number = rs.getColumnIndex('has_note');
      const columns: NoteColumns = new NoteColumns(rs);
      while (rs.goToNextRow()) {
        const userId: number = rs.getLong(userColumn);
        const uid: string = rs.getString(uidColumn);
        const region: string = rs.getString(regionColumn);
        const key: string = `${userId}:${uid}`;
        if (seen.has(key) || !include(userId, uid, region)) { continue; }
        seen.add(key);
        const entry: DailyNoteTrackedEntry = new DailyNoteTrackedEntry();
        entry.userId = userId;
        entry.uid = uid;
        entry.region = region;
        entry.nickname = rs.getString(nameColumn);
        entry.level = rs.getLong(levelColumn);
        if (rs.getLong(noteColumn) === 1) { entry.record = DailyNoteRepo.rowToRecord(rs, columns); }
        entries.push(entry);
      }
    } finally { rs.close(); }
    return entries;
  }

  static async get(userId: number, uid: string): Promise<DailyNoteRecord | undefined> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('daily_notes');
    pred.equalTo('user_id', userId);
    pred.equalTo('uid', uid);
    pred.orderByDesc('refresh_time').orderByDesc('id').limitAs(1);
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    let rec: DailyNoteRecord | undefined = undefined;
    try {
      if (rs.goToFirstRow()) {
        rec = DailyNoteRepo.rowToRecord(rs);
      }
    } finally {
      rs.close();
    }
    return rec;
  }

  private static rowToRecord(rs: relationalStore.ResultSet, columns: NoteColumns = new NoteColumns(rs)): DailyNoteRecord {
    const raw: string = rs.getString(columns.raw);
    let note: DailyNote | undefined = undefined;
    if (raw.length > 0) {
      try {
        note = DailyNote.fromStoredJson(raw);
      } catch (_) {
        Logger.warn(TAG, 'daily note payload invalid, falling back to legacy columns');
      }
    }
    const rec: DailyNoteRecord = new DailyNoteRecord(note ?? DailyNoteRepo.readLegacyNote(rs));
    rec.note.refreshTime = rs.getLong(columns.time);
    rec.resinNotifyThreshold = rs.getLong(columns.resin);
    rec.homeCoinNotifyThreshold = rs.getLong(columns.coin);
    rec.notifyFlags = rs.getLong(columns.flags);
    return rec;
  }

  private static readLegacyNote(rs: relationalStore.ResultSet): DailyNote {
    const note: DailyNote = new DailyNote();
    note.currentResin = rs.getLong(rs.getColumnIndex('current_resin'));
    note.maxResin = rs.getLong(rs.getColumnIndex('max_resin'));
    note.resinRecoveryTime = rs.getString(rs.getColumnIndex('resin_recovery_time'));
    const resinSec: number = Number(note.resinRecoveryTime);
    note.resinRecoverySecond = Number.isNaN(resinSec) ? 0 : resinSec;
    note.finishedTaskNum = rs.getLong(rs.getColumnIndex('finished_task_num'));
    note.totalTaskNum = rs.getLong(rs.getColumnIndex('total_task_num'));
    note.isExtraTaskRewardReceived = rs.getLong(rs.getColumnIndex('is_extra_task_reward_received')) === 1;
    // 表里没有 daily_task 独立列：用顶层每日委托字段还原子对象，
    // 否则便笺页「每日委托」从库里读出来恒为 0/0（与主页卡不一致）
    note.dailyTask.finishedTaskNum = note.finishedTaskNum;
    note.dailyTask.totalTaskNum = note.totalTaskNum;
    note.dailyTask.isExtraTaskRewardReceived = note.isExtraTaskRewardReceived;
    note.remainResinDiscountNum = rs.getLong(rs.getColumnIndex('remain_resin_discount_num'));
    note.resinDiscountNumLimit = rs.getLong(rs.getColumnIndex('limit_resin_discount_num'));
    note.currentHomeCoin = rs.getLong(rs.getColumnIndex('current_home_coin'));
    note.maxHomeCoin = rs.getLong(rs.getColumnIndex('max_home_coin'));
    note.homeCoinRecoveryTime = rs.getString(rs.getColumnIndex('home_coin_recovery_time'));
    note.currentExpeditionNum = rs.getLong(rs.getColumnIndex('current_expedition_num'));
    note.maxExpeditionNum = rs.getLong(rs.getColumnIndex('max_expedition_num'));
    // JSON 反序列化
    const expJson: string = rs.getString(rs.getColumnIndex('expeditions_json'));
    if (expJson.length > 0) {
      try {
        const arr = JSON.parse(expJson) as Array<Object>;
        if (!Array.isArray(arr)) { throw new Error('派遣记录格式错误'); }
        for (let i = 0; i < arr.length; i++) {
          const e = arr[i] as Record<string, Object>;
          const exp: Expedition = new Expedition();
          if (!e || typeof e !== 'object') { note.expeditions.push(exp); continue; }
          exp.avatarSideIcon = String(e['avatarSideIcon'] ?? '');
          exp.status = String(e['status'] ?? '');
          exp.remainedTime = String(e['remainedTime'] ?? '');
          note.expeditions.push(exp);
        }
      } catch (e) {
        Logger.warn(TAG, 'expeditions json parse fail');
      }
    }
    const trJson: string = rs.getString(rs.getColumnIndex('transformer_json'));
    if (trJson.length > 0) {
      try {
        const t = JSON.parse(trJson) as Record<string, Object>;
        note.transformer.obtained = t['obtained'] === true;
        note.transformer.day = Number(t['day'] ?? 0);
        note.transformer.hour = Number(t['hour'] ?? 0);
        note.transformer.minute = Number(t['minute'] ?? 0);
        note.transformer.second = Number(t['second'] ?? 0);
        note.transformer.reached = t['reached'] === true;
      } catch (e) {
        Logger.warn(TAG, 'transformer json parse fail');
      }
    }
    note.archonQuests = DailyNote.archonListFromJson(rs.getString(rs.getColumnIndex('archon_json')));
    // 旧列中的空数组也可能来自缺失字段；完成状态需由原始接口中的显式空列表确认。
    note.hasArchonQuestProgress = note.archonQuests.length > 0;
    return note;
  }

  static async updateThresholds(userId: number, uid: string,
    resinTh: number, homeTh: number, flags: number): Promise<void> {
    const values: relationalStore.ValuesBucket = {
      'resin_notify_threshold': resinTh,
      'home_coin_notify_threshold': homeTh,
      'notify_flags': flags,
    };
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('daily_notes');
    pred.equalTo('user_id', userId);
    pred.equalTo('uid', uid);
    const affected: number = await RelationalStoreHelper.update('daily_notes', values, pred);
    if (affected < 1) { throw new Error('便笺记录已变化，请重新刷新后设置通知'); }
  }
}
