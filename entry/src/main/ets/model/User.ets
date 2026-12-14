/**
 * User.ets
 * 米游社账号实体 + Cookie 五件套（account_id/cookie_token、ltoken/ltuid、stoken/stuid/mid）。
 * 提供 Cookie 字符串解析 / 组装 / 序列化。落库时 Token 部分走 TokenVault 密文存储。
 */
import { UserGameRole } from './UserGameRole';

export class User {
  id: number = 0;
  isOversea: boolean = false;
  /** 米游社 mid（用户唯一标识） */
  mid: string = '';
  /** account_id（较短 ID） */
  aid: string = '';

  /* ---- Cookie 五件套原始字段（内存态明文） ---- */
  accountId: string = '';
  cookieToken: string = '';
  accountMidV2: string = '';
  accountIdV2: string = '';
  cookieTokenV2: string = '';
  ltuidV2: string = '';
  ltmidV2: string = '';
  ltokenV2: string = '';
  ltuid: string = '';
  ltoken: string = '';
  stuid: string = '';
  stoken: string = '';
  /** v2 体系原始键值（2023+ bbs 迁移后 stoken_v2/stuid_v2），交换接口优先使用 */
  stuidV2: string = '';
  stokenV2: string = '';

  displayName: string = '';
  avatar: string = '';
  isSelected: boolean = false;
  createdAt: number = 0;
  roles: UserGameRole[] = [];

  /** 是否已具备有效 Cookie 态 */
  hasCookie(): boolean {
    return (this.accountId.length > 0 || this.accountMidV2.length > 0 || this.stuid.length > 0 || this.ltuid.length > 0) &&
      (this.stoken.length > 0 || this.cookieToken.length > 0 || this.ltoken.length > 0);
  }

  hasCookieToken(): boolean {
    return this.accountId.length > 0 && this.cookieToken.length > 0;
  }

  hasLToken(): boolean {
    return this.ltuid.length > 0 && this.ltoken.length > 0;
  }

  /** 战绩类接口所需 Cookie：对齐 Windows CookieType.Cookie = CookieToken | LToken = account_id+cookie_token+ltuid+ltoken。
   *  注意：account_id 与 cookie_token 必须同组携带，缺失 account_id 时米哈游返回 10001 Please login。 */
  gameRecordCookie(): string {
    const pairs: string[] = [];
    if (this.accountId.length > 0) {
      pairs.push(`account_id=${this.accountId}`);
    }
    if (this.cookieToken.length > 0) {
      pairs.push(`cookie_token=${this.cookieToken}`);
    }
    if (this.ltuid.length > 0) {
      pairs.push(`ltuid=${this.ltuid}`);
    }
    if (this.ltoken.length > 0) {
      pairs.push(`ltoken=${this.ltoken}`);
    }
    if (pairs.length === 0) {
      return '';
    }
    this.appendV2Cookies(pairs);
    return pairs.join('; ');
  }

  /** SToken 类接口所需 Cookie：stoken=..; stuid=..; mid=..（v2 键存在时优先用 v2 键名；v1 兜底） */
  stokenCookie(): string {
    let s: string = '';
    // 优先使用 v2 键名（2023+ 后 stoken_v2 体系），Windows 参考实现仅 v1 键需在持久化阶段处理，
    // 此处防御式兼容：若来源是 v2（stoken_v2/stuid_v2），交换接口更认 v2 键名
    if (this.stuidV2.length > 0 && this.stokenV2.length > 0) {
      s += `stoken_v2=${this.stokenV2}; stuid_v2=${this.stuidV2}`;
    } else if (this.stoken.length > 0) {
      s += `stoken=${this.stoken}; stuid=${this.stuid}`;
    }
    if (this.mid.length > 0) {
      if (s.length > 0) {
        s += '; ';
      }
      s += `mid=${this.mid}`;
    }
    return s;
  }

  /** 完整 Cookie 串（五件套全量，用于 TokenVault 落库/再解析） */
  fullCookie(): string {
    const pairs: string[] = [];
    if (this.accountId.length > 0) {
      pairs.push(`account_id=${this.accountId}`);
    }
    if (this.cookieToken.length > 0) {
      pairs.push(`cookie_token=${this.cookieToken}`);
    }
    if (this.ltuid.length > 0) {
      pairs.push(`ltuid=${this.ltuid}`);
    }
    if (this.ltoken.length > 0) {
      pairs.push(`ltoken=${this.ltoken}`);
    }
    if (this.stuid.length > 0) {
      pairs.push(`stuid=${this.stuid}`);
    }
    if (this.stoken.length > 0) {
      pairs.push(`stoken=${this.stoken}`);
    }
    if (this.mid.length > 0) {
      pairs.push(`mid=${this.mid}`);
    }
    // v2 原始键值（保留原键名以便重启后 applyCookie 仍能恢复 v2 链路）
    if (this.stuidV2.length > 0) {
      pairs.push(`stuid_v2=${this.stuidV2}`);
    }
    if (this.stokenV2.length > 0) {
      pairs.push(`stoken_v2=${this.stokenV2}`);
    }
    this.appendV2Cookies(pairs);
    return pairs.join('; ');
  }

  /** LToken 类接口所需 Cookie（对齐上游 Cookie.FromLToken）：国服优先 v2 三件套
   *  （ltuid_v2/ltmid_v2/ltoken_v2），存在 v2 时只发 v2；无 v2 体系时发 v1 ltuid/ltoken；
   *  海外发 v1。供 getUserGameRoles 两跳第二跳使用，不得混用 gameRecord/fullCookie。 */
  lTokenCookie(): string {
    if (!this.isOversea && (this.ltuidV2.length > 0 || this.ltokenV2.length > 0)) {
      const pairs: string[] = [];
      if (this.ltuidV2.length > 0) { pairs.push(`ltuid_v2=${this.ltuidV2}`); }
      if (this.ltmidV2.length > 0) { pairs.push(`ltmid_v2=${this.ltmidV2}`); }
      if (this.ltokenV2.length > 0) { pairs.push(`ltoken_v2=${this.ltokenV2}`); }
      return pairs.join('; ');
    }
    const pair: string[] = [];
    if (this.ltuid.length > 0) { pair.push(`ltuid=${this.ltuid}`); }
    if (this.ltoken.length > 0) { pair.push(`ltoken=${this.ltoken}`); }
    return pair.join('; ');
  }

  /** CookieToken 类接口所需 Cookie（对齐上游 CookieExtension.TryGetCookieToken）：
   *  国服 v2 三件套（account_id_v2/account_mid_v2/cookie_token_v2，值取解析后的归一字段，
   *  与 applyCookie 的版本选择一致）；无 v2 token 时回退 v1（account_id/cookie_token）；
   *  海外发 v1。供计算器同步接口使用。 */
  cookieTokenCookie(): string {
    if (!this.isOversea && this.cookieTokenV2.length > 0) {
      const pairs: string[] = [];
      if (this.accountId.length > 0) { pairs.push(`account_id_v2=${this.accountId}`); }
      if (this.accountMidV2.length > 0) { pairs.push(`account_mid_v2=${this.accountMidV2}`); }
      pairs.push(`cookie_token_v2=${this.cookieTokenV2}`);
      return pairs.join('; ');
    }
    const pair: string[] = [];
    if (this.accountId.length > 0) { pair.push(`account_id=${this.accountId}`); }
    if (this.cookieToken.length > 0) { pair.push(`cookie_token=${this.cookieToken}`); }
    return pair.join('; ');
  }

  /** 从 Cookie 字符串解析五件套并填充（返回是否解析到关键字段） */
  applyCookie(raw: string): boolean {
    const parts: string[] = raw.split(';');
    const map: Record<string, string> = {};
    for (let i = 0; i < parts.length; i++) {
      const seg: string = parts[i].trim();
      const idx: number = seg.indexOf('=');
      if (idx <= 0) {
        continue;
      }
      const key: string = seg.substring(0, idx).trim();
      let val: string = seg.substring(idx + 1).trim();
      map[key] = val;
    }
    const get = (k: string): string => {
      const v: string = map[k];
      return v === undefined ? '' : v;
    };
    this.accountMidV2 = get('account_mid_v2');
    this.accountIdV2 = get('account_id_v2');
    this.cookieTokenV2 = get('cookie_token_v2');
    this.ltuidV2 = get('ltuid_v2');
    this.ltmidV2 = get('ltmid_v2');
    this.ltokenV2 = get('ltoken_v2');
    // Choose each token and ID from the same version, retaining the original v2 keys for export.
    const accountId: string = get('account_id');
    const cookieToken: string = get('cookie_token');
    const ltuid: string = get('ltuid');
    const ltoken: string = get('ltoken');
    const useCookieV2: boolean = (accountId.length === 0 && cookieToken.length === 0) ||
      ((accountId.length === 0 || cookieToken.length === 0) && this.accountIdV2.length > 0 && this.cookieTokenV2.length > 0);
    const useLTokenV2: boolean = (ltuid.length === 0 && ltoken.length === 0) ||
      ((ltuid.length === 0 || ltoken.length === 0) && this.ltuidV2.length > 0 && this.ltokenV2.length > 0);
    this.accountId = useCookieV2 ? this.accountIdV2 : accountId;
    this.cookieToken = useCookieV2 ? this.cookieTokenV2 : cookieToken;
    this.ltuid = useLTokenV2 ? this.ltuidV2 : ltuid;
    this.ltoken = useLTokenV2 ? this.ltokenV2 : ltoken;
    this.stuid = get('stuid').length > 0 ? get('stuid') : get('stuid_v2');
    this.stoken = get('stoken').length > 0 ? get('stoken') : get('stoken_v2');
    // v2 原始键值单独保存（交换接口/某些域可能需要原键名）
    this.stuidV2 = get('stuid_v2');
    this.stokenV2 = get('stoken_v2');
    this.mid = get('mid').length > 0 ? get('mid')
      : (this.accountMidV2.length > 0 ? this.accountMidV2 : this.ltmidV2);
    const stuidRaw: string = get('stuid_v2');
    if (this.stuid.length === 0 && stuidRaw.length > 0) {
      this.stuid = stuidRaw;
    }
    return this.hasCookie();
  }

  private appendV2Cookies(pairs: string[]): void {
    if (this.accountIdV2.length > 0) { pairs.push(`account_id_v2=${this.accountIdV2}`); }
    if (this.accountMidV2.length > 0) { pairs.push(`account_mid_v2=${this.accountMidV2}`); }
    if (this.cookieTokenV2.length > 0) { pairs.push(`cookie_token_v2=${this.cookieTokenV2}`); }
    if (this.ltuidV2.length > 0) { pairs.push(`ltuid_v2=${this.ltuidV2}`); }
    if (this.ltmidV2.length > 0) { pairs.push(`ltmid_v2=${this.ltmidV2}`); }
    if (this.ltokenV2.length > 0) { pairs.push(`ltoken_v2=${this.ltokenV2}`); }
  }

  /** 由 Cookie 字符串构造 User（用于 WebView/manual 登录） */
  static fromCookie(raw: string, mid: string, aid: string): User {
    const u: User = new User();
    u.applyCookie(raw);
    if (u.mid.length === 0) {
      u.mid = mid;
    }
    u.aid = aid;
    return u;
  }

  /** 拷贝自身（避免引用共享） */
  clone(): User {
    const u: User = new User();
    u.id = this.id;
    u.isOversea = this.isOversea;
    // 原样复制所有版本字段，避免重新构造和解析凭据，且不把空字段补成其他版本的值。
    u.accountMidV2 = this.accountMidV2;
    u.accountIdV2 = this.accountIdV2;
    u.cookieTokenV2 = this.cookieTokenV2;
    u.ltuidV2 = this.ltuidV2;
    u.ltmidV2 = this.ltmidV2;
    u.ltokenV2 = this.ltokenV2;
    u.stuidV2 = this.stuidV2;
    u.stokenV2 = this.stokenV2;
    u.mid = this.mid;
    u.aid = this.aid;
    u.accountId = this.accountId;
    u.cookieToken = this.cookieToken;
    u.ltuid = this.ltuid;
    u.ltoken = this.ltoken;
    u.stuid = this.stuid;
    u.stoken = this.stoken;
    u.displayName = this.displayName;
    u.avatar = this.avatar;
    u.isSelected = this.isSelected;
    u.createdAt = this.createdAt;
    u.roles = this.roles.map((role: UserGameRole): UserGameRole => {
      const copy: UserGameRole = UserGameRole.of(role.gameUid, role.region, role.nickname, role.level);
      copy.id = role.id;
      copy.userId = role.userId;
      copy.isDefault = role.isDefault;
      copy.isChosen = role.isChosen;
      return copy;
    });
    return u;
  }
}
