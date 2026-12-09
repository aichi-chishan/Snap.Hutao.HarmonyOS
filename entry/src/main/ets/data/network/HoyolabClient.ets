/**
 * HoyolabClient.ets
 * �?host 注入 x-rpc �?UA/Cookie，封装各端点：dailyNote / act_calendar / luna sign / genAuthKey / getActionTicket / getUserGameRoles�? */
import { ApiClient } from './ApiClient';
import { ApiResponse } from '../../model/ApiResponse';
import { HoyolabEndpoints } from '../../common/HoyolabEndpoints';
import { AppConstants } from '../../common/Constants';
import { DsSigner } from './DsSigner';
import { PreferencesStore } from '../prefs/PreferencesStore';
import { deviceInfo } from '@kit.BasicServicesKit';
import { Logger } from '../../common/Logger';
import { User } from '../../model/User';

const TAG: string = 'HoyolabClient';

export class HoyolabClient {
  private static client: ApiClient = ApiClient.getInstance();

  /** 通用 x-rpc + UA + device_fp（真实设备指纹，降风控；未获取到时不带该头） */
  private static baseHeaders(region: string = 'cn_gf01'): Record<string, string> {
    const isOversea: boolean = HoyolabEndpoints.isOverseaRegion(region);
    const deviceId: string = PreferencesStore.getDeviceId();
    const fp: string = PreferencesStore.getDeviceFp();
    const headers: Record<string, string> = {
      'x-rpc-app_version': isOversea ? AppConstants.OS_APP_VERSION : AppConstants.APP_VERSION,
      'x-rpc-client_type': AppConstants.GAMERECORD_CLIENT_TYPE,
      'x-rpc-device_id': deviceId,
      'x-rpc-language': AppConstants.X_RPC_LANGUAGE,
      'User-Agent': isOversea
        ? `Mozilla/5.0 (Windows NT 10.0; Win64; x64) miHoYoBBSOversea/${AppConstants.OS_APP_VERSION}`
        : AppConstants.UA_GAMERECORD,
      'Accept': 'application/json',
      'Referer': isOversea ? 'https://www.hoyolab.com/' : 'https://webstatic.mihoyo.com/',
    };
    if (!isOversea && fp.length > 0) {
      headers['x-rpc-device_fp'] = fp;
    }
    return headers;
  }

  /** 公开访问：通用 x-rpc 头（供其他 Service/页面构建请求复用） */
  static getBaseHeaders(region: string = 'cn_gf01'): Record<string, string> {
    return HoyolabClient.baseHeaders(region);
  }

  /** passport 系接口完整头（对齐参考项目 XRpc2 Configuration），供 Token 交换/登录类接口使用 */
  static passportHeaders(): Record<string, string> {
    const deviceId: string = PreferencesStore.getDeviceId();
    const fp: string = PreferencesStore.getDeviceFp();
    const deviceName: string = HoyolabClient.bbsDeviceName();
    const headers: Record<string, string> = {
      'User-Agent': AppConstants.UA_BBS,
      'Accept': 'application/json',
      'x-rpc-aigis': '',
      'x-rpc-app_id': AppConstants.PASSPORT_APP_ID,
      'x-rpc-app_version': AppConstants.APP_VERSION,
      'x-rpc-client_type': AppConstants.PASSPORT_CLIENT_TYPE,
      'x-rpc-device_id': deviceId,
      'x-rpc-device_name': deviceName,
      'x-rpc-game_biz': AppConstants.PASSPORT_GAME_BIZ,
      'x-rpc-sdk_version': AppConstants.PASSPORT_SDK_VERSION,
    };
    if (fp.length > 0) {
      headers['x-rpc-device_fp'] = fp;
    }
    return headers;
  }

  /** 读取当前设备名（如 MatePad Pro 11），用于 x-rpc-device_name 上报 */
  private static bbsDeviceName(): string {
    try {
      const name: string = deviceInfo.marketName;
      return name.length > 0 ? name : 'Huawei';
    } catch (e) {
      return 'Huawei';
    }
  }

  /**
   * 实时便笺 dailyNote（GET，GameRecord）。DS Gen2/X4；Cookie: account_id/cookie_token。
   * @param extraHeaders 可选重放头（如 x-rpc-challenge，风控验证后使用）
   */
  static async fetchDailyNote(uid: string, region: string, cookie: string,
    extraHeaders: Record<string, string>): Promise<ApiResponse> {
    const query: Record<string, string> = { 'role_id': uid, 'server': region };
    const sorted: string = DsSigner.sortQuery(query);
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomNumber();
    const ds: string = await DsSigner.signGen2(HoyolabEndpoints.gameRecordSalt(region), t, r, '', sorted);
    const url: string = `${HoyolabEndpoints.gameRecordUrl('dailyNote', region)}?${sorted}`;
    const headers: Record<string, string> = {
      'DS': ds,
      'Cookie': cookie,
      'x-rpc-tool_verison': 'v5.0.1-ys',
    };
    const mergedExtra: Record<string, string> = HoyolabClient.merge(headers, extraHeaders);
    Logger.info(TAG, 'fetchDailyNote request');
    return HoyolabClient.client.get(url, HoyolabClient.merge(HoyolabClient.baseHeaders(region), mergedExtra));
  }

  /** 活动日历 act_calendar（POST，GameRecord，body=role_id/server）。DS Gen2/X4 */
  static async fetchActCalendar(uid: string, region: string, cookie: string, extraHeaders?: Record<string, string>,
    isCurrent?: () => boolean): Promise<ApiResponse> {
    const body: Record<string, string> = { 'role_id': uid, 'server': region };
    const bodyJson: string = JSON.stringify(body);
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomNumber();
    const ds: string = await DsSigner.signGen2(HoyolabEndpoints.gameRecordSalt(region), t, r, bodyJson, '');
    if (isCurrent !== undefined && !isCurrent()) {
      throw new Error('账号或日历查询已改变，请重试');
    }
    const url: string = HoyolabEndpoints.gameRecordUrl('act_calendar', region);
    const headers: Record<string, string> = { 'DS': ds, 'Cookie': cookie };
    return HoyolabClient.client.postJson(url, bodyJson,
      HoyolabClient.merge(HoyolabClient.baseHeaders(region), HoyolabClient.merge(headers, extraHeaders ?? {})));
  }

  /** 每日签到 sign（POST Luna）。DS Gen1/LK2；body 含 act_id/region/uid。
   *  @param extraHeaders 可选重放头（体内极验通过后的 x-rpc-challenge/validate/seccode） */
  static async signIn(uid: string, region: string, cookie: string,
    extraHeaders?: Record<string, string>): Promise<ApiResponse> {
    const body: Record<string, string> = { 'act_id': HoyolabEndpoints.signActId(region), 'region': region, 'uid': uid };
    const bodyJson: string = JSON.stringify(body);
    const t: number = DsSigner.nowTimestamp();
    // 对齐上游 SignInClient（国服）：Gen1/LK2 includeChars=true → r 为字母数字
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(HoyolabEndpoints.signSalt(region), t, r);
    const url: string = HoyolabEndpoints.signUrl('sign', region) +
      (HoyolabEndpoints.isOverseaRegion(region) ? '?lang=zh-cn' : '');
    const headers: Record<string, string> = HoyolabClient.signHeaders(region, cookie, ds);
    const mergedExtra: Record<string, string> = extraHeaders ?? {};
    Logger.info(TAG, 'signIn request');
    return HoyolabClient.client.postJson(url, bodyJson, HoyolabClient.merge(HoyolabClient.baseHeaders(region),
      HoyolabClient.merge(headers, mergedExtra)));
  }

  /** 签到活动信息 info（GET Luna：is_sign/total_sign_day）。DS Gen1/LK2 + x-rpc-signgame */
  static async fetchSignInfo(uid: string, region: string, cookie: string): Promise<ApiResponse> {
    const query: Record<string, string> = {
      'lang': AppConstants.X_RPC_LANGUAGE,
      'act_id': HoyolabEndpoints.signActId(region),
      'uid': uid,
      'region': region,
    };
    const sorted: string = DsSigner.sortQuery(query);
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(HoyolabEndpoints.signSalt(region), t, r);
    const url: string = `${HoyolabEndpoints.signUrl('info', region)}?${sorted}`;
    const headers: Record<string, string> = HoyolabClient.signHeaders(region, cookie, ds);
    return HoyolabClient.client.get(url, HoyolabClient.merge(HoyolabClient.baseHeaders(region), headers));
  }

  /** 签到活动奖励列表 home（GET Luna：month/awards）。无 DS，带 x-rpc-signgame */
  static async fetchSignHome(region: string, cookie: string): Promise<ApiResponse> {
    const url: string = `${HoyolabEndpoints.signUrl('home', region)}?lang=${AppConstants.X_RPC_LANGUAGE}&act_id=${HoyolabEndpoints.signActId(region)}&region=${region}`;
    const headers: Record<string, string> = HoyolabClient.signHeaders(region, cookie, '');
    return HoyolabClient.client.get(url, HoyolabClient.merge(HoyolabClient.baseHeaders(region), headers));
  }

  /** 补签信息（GET Luna resign_info：漏签天数/配额/米游币余额与本次花费；对齐 Windows SignInRewardReSignInfo） */
  static async fetchResignInfo(uid: string, region: string, cookie: string): Promise<ApiResponse> {
    const query: Record<string, string> = {
      'lang': AppConstants.X_RPC_LANGUAGE,
      'act_id': HoyolabEndpoints.signActId(region),
      'uid': uid,
      'region': region,
    };
    const sorted: string = DsSigner.sortQuery(query);
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(HoyolabEndpoints.signSalt(region), t, r);
    const url: string = `${HoyolabEndpoints.signUrl('resign_info', region)}?${sorted}`;
    const headers: Record<string, string> = HoyolabClient.signHeaders(region, cookie, ds);
    return HoyolabClient.client.get(url, HoyolabClient.merge(HoyolabClient.baseHeaders(region), headers));
  }

  /** 补签（POST Luna resign：服务端自动补最近漏签日；body/DS 同 sign，对齐 Windows SignInClient.ReSignAsync）。
   *  @param extraHeaders 可选重放头（风控极验通过后的 x-rpc-challenge/validate/seccode） */
  static async resignSign(uid: string, region: string, cookie: string,
    extraHeaders?: Record<string, string>): Promise<ApiResponse> {
    const body: Record<string, string> = { 'act_id': HoyolabEndpoints.signActId(region), 'region': region, 'uid': uid };
    const bodyJson: string = JSON.stringify(body);
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(HoyolabEndpoints.signSalt(region), t, r);
    const url: string = HoyolabEndpoints.signUrl('resign', region) +
      (HoyolabEndpoints.isOverseaRegion(region) ? '?lang=zh-cn' : '');
    const headers: Record<string, string> = HoyolabClient.signHeaders(region, cookie, ds);
    return HoyolabClient.client.postJson(url, bodyJson, HoyolabClient.merge(HoyolabClient.baseHeaders(region),
      HoyolabClient.merge(headers, extraHeaders ?? {})));
  }

  private static signHeaders(region: string, cookie: string, ds: string): Record<string, string> {
    const headers: Record<string, string> = { 'Cookie': cookie };
    if (!HoyolabEndpoints.isOverseaRegion(region)) {
      headers['x-rpc-signgame'] = 'hk4e';
      if (ds.length > 0) { headers['DS'] = ds; }
    }
    return headers;
  }

  /** genAuthKey（POST，DS Gen1/LK2 + SToken Cookie；对齐 Windows BindingClient2.GenerateAuthenticationKeyAsync：
   *  XRpc 默认头 + SToken Cookie/fp + AppReferer，无 DS 之外的覆写（不发 client_type=2/bbs_cn）。 */
  static async genAuthKey(bodyJson: string, cookie: string): Promise<ApiResponse> {
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(AppConstants.DS_SALT_LK2, t, r);
    const url: string = 'https://api-takumi.mihoyo.com/binding/api/genAuthKey';
    const headers: Record<string, string> = HoyolabClient.baseHeaders();
    headers['DS'] = ds;
    headers['Cookie'] = cookie;
    headers['Referer'] = 'https://app.mihoyo.com';
    return HoyolabClient.client.postJson(url, bodyJson, headers);
  }

  /** getActionTicketBySToken（GET auth/api 端点，DS Gen1/K2 + SToken Cookie）。
   *  stoken/uid 走 query（reference: ApiEndpoints.csv AuthActionTicket）
   *  参考 AuthClient 的 Default 配置，已有设备指纹时随 Cookie 一并发送。 */
  static async getActionTicket(stokenCookie: string, stoken: string, uid: string,
    actionType: string = 'game_role'): Promise<ApiResponse> {
    const query: Record<string, string> = {
      'action_type': actionType,
      'stoken': encodeURIComponent(stoken),
      'uid': uid,
    };
    const sorted: string = DsSigner.sortQuery(query);
    const t: number = DsSigner.nowTimestamp();
    // 对齐上游 AuthClient：Gen1/K2 includeChars=true → r 为字母数字
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(AppConstants.DS_SALT_K2, t, r);
    const url: string = `https://api-takumi.mihoyo.com/auth/api/getActionTicketBySToken?${sorted}`;
    const headers: Record<string, string> = {
      'DS': ds,
      'Cookie': stokenCookie,
      'User-Agent': AppConstants.UA_MOBILE,
    };
    const fp: string = PreferencesStore.getDeviceFp();
    if (fp.length > 0) { headers['x-rpc-device_fp'] = fp; }
    return HoyolabClient.client.get(url, headers);
  }

  /**
   * 两跳第二跳（对齐上游 BindingClient.GetUserGameRolesByActionTicketAsync）：
   * Default 配置头 + LToken Cookie（国服 v2 三件套，见 User.lTokenCookie），无 DS。
   * 旧实现曾发空 Cookie 头，第二跳在服务端必失败；空 ticket 直接走原样请求不额外拦截。
   */
  static async getUserGameRoles(actionTicket: string, user: User): Promise<ApiResponse> {
    const url: string = 'https://api-takumi.mihoyo.com/binding/api/getUserGameRoles' +
      `?action_ticket=${actionTicket}&game_biz=${AppConstants.GAME_BIZ}`;
    const headers: Record<string, string> = {
      'Cookie': user.lTokenCookie(),
      'User-Agent': AppConstants.UA_MOBILE,
    };
    const fp: string = PreferencesStore.getDeviceFp();
    if (fp.length > 0) { headers['x-rpc-device_fp'] = fp; }
    return HoyolabClient.client.get(url, headers);
  }

  /**
   * 当前账号完整信息（对齐上游 UserClient.GetUserFullInfoAsync，国服）：
   * 端点 bbs-api.miyoushe.com/user/api/getUserFullInfo?uid={aid}（非旧 wapi/gids=2）；
   * XRpc 默认头 + SToken Cookie/fp，覆写 UA 为移动端、client_type=2、Referer=bbs；
   * DS Gen1/K2 includeChars=true。调用方须保证 aid 非空（上游空 aid 抛参）。
   */
  static async getUserFullInfo(user: User): Promise<ApiResponse> {
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(AppConstants.DS_SALT_K2, t, r);
    const url: string = `https://bbs-api.miyoushe.com/user/api/getUserFullInfo?uid=${user.aid}`;
    const headers: Record<string, string> = HoyolabClient.baseHeaders();
    headers['DS'] = ds;
    headers['Cookie'] = user.stokenCookie();
    headers['User-Agent'] = AppConstants.UA_MOBILE;
    headers['x-rpc-client_type'] = '2';
    headers['Referer'] = 'https://bbs.mihoyo.com/';
    return HoyolabClient.client.get(url, headers);
  }

  /**
   * 国服角色单跳（对齐 Windows BindingClient2.GetUserGameRolesBySTokenAsync）：
   * 端点域名为 api-takumi.miyoushe.com（上游 ApiEndpoints.csv 唯一 miyoushe 特例，
   * mihoyo.com 同路径返回 -10001）；头走 XRpc 默认配置（UA=桌面 miHoYoBBS/{CNVersion}、
   * app_version、client_type=5、device_id、Accept）后覆写 client_type=2 + Referer(app.mihoyo.com)；
   * Gen1 K2 签名（includeChars=true → r 为字母数字）。返回 data.list 原样供调用方过滤。
   */
  static async getUserGameRolesByStoken(stokenCookie: string): Promise<ApiResponse> {
    const t: number = DsSigner.nowTimestamp();
    const r: string = DsSigner.randomLowerAlphaNumeric();
    const ds: string = await DsSigner.signGen1(AppConstants.DS_SALT_K2, t, r);
    const headers: Record<string, string> = HoyolabClient.baseHeaders();
    headers['DS'] = ds;
    headers['Cookie'] = stokenCookie;
    headers['x-rpc-client_type'] = '2';
    headers['Referer'] = 'https://app.mihoyo.com';
    return HoyolabClient.client.get('https://api-takumi.miyoushe.com/binding/api/getUserGameRolesByStoken', headers);
  }

  /** 合并两个 header Record */
  static merge(base: Record<string, string>, extra: Record<string, string>): Record<string, string> {
    const merged: Record<string, string> = {};
    for (const k of Object.keys(base)) {
      merged[k] = base[k];
    }
    for (const k of Object.keys(extra)) {
      merged[k] = extra[k];
    }
    return merged;
  }
}
