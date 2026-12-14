/**
 * UserRepo.ets
 * user_accounts / user_game_roles 表 CRUD + 当前账号/默认 UID 读写 + Token 密文存储(TokenVault)。
 */
import { relationalStore } from '@kit.ArkData';
import { RelationalStoreHelper } from '../db/RelationalStoreHelper';
import { PreferencesStore } from '../prefs/PreferencesStore';
import { TokenVault } from '../local/TokenVault';
import { User } from '../../model/User';
import { UserGameRole } from '../../model/UserGameRole';
import { Logger } from '../../common/Logger';

const TAG: string = 'UserRepo';

export class UserRepo {
  // ================= 账号 CRUD =================

  /** 插入账号，返回自增 id */
  static async insertUser(user: User): Promise<number> {
    const values: relationalStore.ValuesBucket = {
      'mid': user.mid,
      'aid': user.aid,
      'is_oversea': user.isOversea ? 1 : 0,
      // Token 密文走 TokenVault，表内仅存占位（不明文落库）
      'cookie_account_token': '',
      'cookie_ltoken_ltuid': '',
      'cookie_stoken_stuid': '',
      'display_nickname': user.displayName,
      'avatar': user.avatar,
      'is_selected': user.isSelected ? 1 : 0,
      'created_at': user.createdAt > 0 ? user.createdAt : Date.now(),
    };
    const id: number = await RelationalStoreHelper.insert('user_accounts', values);
    user.id = id;
    return id;
  }

  /** 更新账号展示信息 */
  static async updateUser(user: User): Promise<void> {
    const values: relationalStore.ValuesBucket = {
      'mid': user.mid,
      'is_oversea': user.isOversea ? 1 : 0,
      'aid': user.aid,
      'display_nickname': user.displayName,
      'avatar': user.avatar,
      'is_selected': user.isSelected ? 1 : 0,
    };
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('user_accounts');
    predicates.equalTo('id', user.id);
    await RelationalStoreHelper.update('user_accounts', values, predicates);
  }

  static async deleteUser(id: number): Promise<void> {
    const previousCookie: string = await TokenVault.loadCookie(id, true);
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const transaction: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    let credentialRemoved: boolean = false;
    try {
      for (const table of ['user_game_roles', 'daily_notes', 'sign_in_info']) {
        const child: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(table);
        child.equalTo('user_id', id);
        await transaction.delete(child);
      }
      const account: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('user_accounts');
      account.equalTo('id', id);
      await transaction.delete(account);
      await TokenVault.removeCookie(id, true);
      credentialRemoved = true;
      await transaction.commit();
    } catch (e) {
      await transaction.rollback();
      if (credentialRemoved && previousCookie.length > 0) { await TokenVault.saveCookie(id, previousCookie); }
      if (e instanceof Error) { throw e; }
      throw new Error('删除账号失败，请重试');
    }
    Logger.info(TAG, 'deleted user');
    // 若删除的是当前账号，清 prefer
    if (PreferencesStore.getCurrentUserId() === id) {
      PreferencesStore.setCurrentUserId(0);
      PreferencesStore.setCurrentUid('');
    }
  }

  /** 一次查询固定账号与角色的同一份快照，不在打开的游标上等待凭据读取。 */
  private static async readUsers(id: number, strict: boolean): Promise<User[]> {
    const sql: string =
      "SELECT u.id, COALESCE(u.mid,'') AS mid, COALESCE(u.aid,'') AS aid, u.is_oversea, " +
      "COALESCE(u.display_nickname,'') AS display_nickname, COALESCE(u.avatar,'') AS avatar, " +
      "u.is_selected, u.created_at, COALESCE(r.id,0) AS role_id, r.game_uid, r.region, " +
      "COALESCE(r.nickname,'') AS nickname, r.level, r.is_default, r.is_chosen " +
      'FROM user_accounts u LEFT JOIN user_game_roles r ON r.user_id=u.id ' +
      (id > 0 ? 'WHERE u.id=? ' : '') +
      'ORDER BY u.created_at DESC, u.id DESC, r.is_default DESC, r.id';
    const args: number[] = id > 0 ? [id] : [];
    const rows: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(sql, args);
    const users: User[] = [];
    try {
      const ownerId: number = rows.getColumnIndex('id');
      const mid: number = rows.getColumnIndex('mid');
      const aid: number = rows.getColumnIndex('aid');
      const oversea: number = rows.getColumnIndex('is_oversea');
      const name: number = rows.getColumnIndex('display_nickname');
      const avatar: number = rows.getColumnIndex('avatar');
      const selected: number = rows.getColumnIndex('is_selected');
      const created: number = rows.getColumnIndex('created_at');
      const roleId: number = rows.getColumnIndex('role_id');
      const uid: number = rows.getColumnIndex('game_uid');
      const region: number = rows.getColumnIndex('region');
      const nickname: number = rows.getColumnIndex('nickname');
      const level: number = rows.getColumnIndex('level');
      const primary: number = rows.getColumnIndex('is_default');
      const chosen: number = rows.getColumnIndex('is_chosen');
      let owner: User | undefined = undefined;
      while (rows.goToNextRow()) {
        const userId: number = rows.getLong(ownerId);
        if (owner === undefined || owner.id !== userId) {
          owner = new User();
          owner.id = userId;
          owner.mid = rows.getString(mid);
          owner.aid = rows.getString(aid);
          owner.isOversea = rows.getLong(oversea) === 1;
          owner.displayName = rows.getString(name);
          owner.avatar = rows.getString(avatar);
          owner.isSelected = rows.getLong(selected) === 1;
          owner.createdAt = rows.getLong(created);
          users.push(owner);
        }
        const rowId: number = rows.getLong(roleId);
        if (rowId <= 0) { continue; }
        const role: UserGameRole = new UserGameRole();
        role.id = rowId;
        role.userId = userId;
        role.gameUid = rows.getString(uid);
        role.region = rows.getString(region);
        role.nickname = rows.getString(nickname);
        role.level = rows.getLong(level);
        role.isDefault = rows.getLong(primary) === 1;
        role.isChosen = rows.getLong(chosen) === 1;
        owner.roles.push(role);
      }
    } catch (_) {
      throw new Error('读取本地账号和角色失败，请重试');
    } finally {
      rows.close();
    }
    for (const user of users) {
      user.applyCookie(await TokenVault.loadCookie(user.id, strict));
    }
    return users;
  }

  static async getAllUsers(): Promise<User[]> {
    return await UserRepo.readUsers(0, false);
  }

  static async getUserById(id: number, strict: boolean = false): Promise<User | undefined> {
    if (!Number.isSafeInteger(id) || id <= 0) { return undefined; }
    const users: User[] = await UserRepo.readUsers(id, strict);
    return users[0];
  }

  /** 将某账号设为当前（清除其他账号 is_selected） */
  static async selectUser(id: number): Promise<void> {
    await RelationalStoreHelper.getStore().executeSql(
      'UPDATE user_accounts SET is_selected = CASE WHEN id = ? THEN 1 ELSE 0 END', [id]);
    PreferencesStore.setCurrentUserId(id);
  }

  static async getSelectedUserId(): Promise<number> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('user_accounts');
    pred.equalTo('is_selected', 1);
    pred.limitAs(1);
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    let id: number = 0;
    try {
      if (rs.goToFirstRow()) {
        id = rs.getLong(rs.getColumnIndex('id'));
      }
    } finally {
      rs.close();
    }
    if (id === 0) {
      id = PreferencesStore.getCurrentUserId();
    }
    return id;
  }

  // ================= 角色 CRUD =================

  /** Display-only form projection. Do not load cookies, decrypt credentials or open a game session. */
  static async getCardRoles(userIds: number[]): Promise<UserGameRole[]> {
    const ids: number[] = Array.from(new Set<number>(userIds.filter((id: number): boolean =>
      Number.isSafeInteger(id) && id > 0)));
    if (ids.length === 0) { return []; }
    const parameters: string = ids.map((_id: number): string => '?').join(',');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.getStore().querySql(
      "SELECT r.user_id, r.game_uid, r.region, COALESCE(r.nickname, '') AS nickname, r.is_default FROM user_game_roles r " +
      `JOIN user_accounts u ON r.user_id = u.id WHERE u.is_oversea = 0 AND r.user_id IN (${parameters})`, ids);
    const roles: UserGameRole[] = [];
    try {
      while (rs.goToNextRow()) {
        const role: UserGameRole = new UserGameRole();
        role.userId = rs.getLong(rs.getColumnIndex('user_id'));
        role.gameUid = rs.getString(rs.getColumnIndex('game_uid'));
        role.region = rs.getString(rs.getColumnIndex('region'));
        role.nickname = rs.getString(rs.getColumnIndex('nickname'));
        role.isDefault = rs.getLong(rs.getColumnIndex('is_default')) === 1;
        roles.push(role);
      }
    } finally { rs.close(); }
    return roles;
  }

  static async upsertRoles(userId: number, roles: UserGameRole[]): Promise<void> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('user_game_roles');
    pred.equalTo('user_id', userId);
    const options: relationalStore.TransactionOptions = { transactionType: relationalStore.TransactionType.IMMEDIATE };
    const transaction: relationalStore.Transaction = await RelationalStoreHelper.getStore().createTransaction(options);
    try {
      await transaction.delete(pred);
      for (const role of roles) {
        const values: relationalStore.ValuesBucket = {
          'user_id': userId,
          'game_uid': role.gameUid,
          'region': role.region,
          'nickname': role.nickname,
          'level': role.level,
          'is_default': role.isDefault ? 1 : 0,
          'is_chosen': role.isChosen ? 1 : 0,
        };
        await transaction.insert('user_game_roles', values);
      }
      await transaction.commit();
    } catch (e) {
      await transaction.rollback();
      if (e instanceof Error) { throw e; }
      throw new Error('保存角色列表失败，请重试');
    }
  }

  static async getRolesByUserId(userId: number): Promise<UserGameRole[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('user_game_roles');
    pred.equalTo('user_id', userId);
    pred.orderByDesc('is_default');
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    const list: UserGameRole[] = [];
    try {
      while (rs.goToNextRow()) {
        const role: UserGameRole = new UserGameRole();
        role.id = rs.getLong(rs.getColumnIndex('id'));
        role.userId = rs.getLong(rs.getColumnIndex('user_id'));
        role.gameUid = rs.getString(rs.getColumnIndex('game_uid'));
        role.region = rs.getString(rs.getColumnIndex('region'));
        role.nickname = rs.getString(rs.getColumnIndex('nickname'));
        role.level = rs.getLong(rs.getColumnIndex('level'));
        role.isDefault = rs.getLong(rs.getColumnIndex('is_default')) === 1;
        role.isChosen = rs.getLong(rs.getColumnIndex('is_chosen')) === 1;
        list.push(role);
      }
    } finally {
      rs.close();
    }
    return list;
  }

  // 默认角色选择由 UserService.setDefaultUid 校验归属并在同一事务中保存。
  static async getDefaultRole(userId: number): Promise<UserGameRole | undefined> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('user_game_roles');
    pred.equalTo('user_id', userId);
    pred.equalTo('is_default', 1);
    pred.limitAs(1);
    const rs: relationalStore.ResultSet = await RelationalStoreHelper.query(pred);
    let role: UserGameRole | undefined = undefined;
    try {
      if (rs.goToFirstRow()) {
        role = new UserGameRole();
        role.id = rs.getLong(rs.getColumnIndex('id'));
        role.userId = rs.getLong(rs.getColumnIndex('user_id'));
        role.gameUid = rs.getString(rs.getColumnIndex('game_uid'));
        role.region = rs.getString(rs.getColumnIndex('region'));
        role.nickname = rs.getString(rs.getColumnIndex('nickname'));
        role.level = rs.getLong(rs.getColumnIndex('level'));
        role.isDefault = true;
        role.isChosen = rs.getLong(rs.getColumnIndex('is_chosen')) === 1;
      }
    } finally {
      rs.close();
    }
    return role;
  }

  /** 当前已登录用户（Preferences 记录的 id → 装载） */
  static async getCurrentUser(): Promise<User | undefined> {
    const id: number = PreferencesStore.getCurrentUserId();
    if (id <= 0) {
      return undefined;
    }
    return UserRepo.getUserById(id, true);
  }

  // ================= Token 密文存储 =================

  static async saveCookieFor(userId: number, cookie: string): Promise<void> {
    await TokenVault.saveCookie(userId, cookie);
  }

  static async loadCookieFor(userId: number): Promise<string> {
    return TokenVault.loadCookie(userId, true);
  }

  static async removeCookieFor(userId: number): Promise<void> {
    await TokenVault.removeCookie(userId, true);
  }
}
