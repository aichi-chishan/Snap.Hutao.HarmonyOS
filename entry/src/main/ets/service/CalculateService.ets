/**
 * CalculateService.ets
 * 养成计算对齐上游 CalculateClient（Default 配置）：无 DS、无 1034 重试；
 * batch_compute = CookieToken|LToken、WebStatic/ActReferer；
 * 同步接口 = CookieToken、WebStatic/ActReferer；端点见 ApiEndpoints.csv（国服/海外分列）。
 * 注意：与 GameRecord 的 XRpc+DS 形态不同，计算器接口禁止加 DS 与风控重放。
 */
import { ApiClient } from '../data/network/ApiClient';
import { ApiResponse } from '../model/ApiResponse';
import { CalBatchResult, CalAvatarConsume } from '../model/Calculate';
import { UserService } from './UserService';
import { RegionUtil } from '../common/Constants';
import { Logger } from '../common/Logger';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { PromoteState } from '../model/PromoteState';
import { CharacterDetail } from '../model/CharacterData';
import { CharacterService } from './CharacterService';
import { SkillLevelService } from './SkillLevelService';
import { AvatarSkillReference } from '../model/AvatarSkillReference';
import { WikiMetaService, WikiWeaponMeta } from './WikiMetaService';

const TAG: string = 'CalculateService';

/** 计算器端点（ApiEndpoints.csv CalculateBatchCompute 国服/海外） */
function batchComputeUrl(isOversea: boolean): string {
  return isOversea
    ? 'https://sg-public-api.hoyolab.com/event/e20200928calculate/v3/batch_compute'
    : 'https://api-takumi.mihoyo.com/event/e20200928calculate/v3/batch_compute';
}

/** 批量计算单个角色的输入（对齐 Windows AvatarPromotionDelta） */
export class CalAvatarDelta {
  avatarId: number = 0;
  /** 当前等级 → 目标等级 */
  levelCurrent: number = 0;
  levelTarget: number = 1;
  /** 元素属性 id（角色接口 element_attr_id） */
  elementAttrId: number = 0;
  /** 技能（技能 id/当前/目标） */
  skills: CalSkillDelta[] = [];
  /** 武器（武器 id/当前/目标/突破） */
  weapon: CalWeaponDelta | undefined = undefined;
  /** 当前突破等级 */
  avatarPromoteLevel: number = 0;
  /** Optional explicit target ascension; legacy callers retain existing cap semantics. */
  avatarTargetPromoteLevel: number = -1;
}

/** 单个技能升级请求：id 是计算器 group_id，不是战绩 skill_id。 */
export class CalSkillDelta {
  id: number = 0;
  levelCurrent: number = 0;
  levelTarget: number = 1;
}

/** 武器升级请求 */
export class CalWeaponDelta {
  id: number = 0;
  levelCurrent: number = 0;
  levelTarget: number = 1;
  /** 武器突破等级 */
  weaponPromoteLevel: number = 0;
  weaponTargetPromoteLevel: number = -1;
}

export class CalculateInventoryCatalog {
  avatarIds: number[] = [];
  weaponIds: number[] = [];
}

export class CalculateService {
  private static instance: CalculateService = new CalculateService();

  static getInstance(): CalculateService {
    return CalculateService.instance;
  }

  /** 批量计算养成材料（对齐上游 BatchComputeAsync：Default 配置、无 DS、无 1034 分支；
   *  CookieType.CookieToken|LToken 以 Cookie 头拼装，Referer 按区服切换） */
  async batchCompute(deltas: CalAvatarDelta[], inventoryUid: string = ''): Promise<CalBatchResult> {
    const user = UserService.getInstance().getCurrentUser();
    if (user === undefined || !user.hasCookie()) {
      throw new Error('请先登录');
    }
    if (inventoryUid.length > 0 && !RegionUtil.isCnUid(inventoryUid)) { throw new Error('请选择有效的国服 UID'); }
    const data: string = CalculateService.buildBody(deltas, inventoryUid);
    const cookieParts: string[] = [];
    const tokenCookie: string = user.cookieTokenCookie();
    const ltokenCookie: string = user.lTokenCookie();
    if (tokenCookie.length > 0) { cookieParts.push(tokenCookie); }
    if (ltokenCookie.length > 0) { cookieParts.push(ltokenCookie); }
    const headers: Record<string, string> = {
      'Cookie': cookieParts.join('; '),
      'Referer': user.isOversea ? 'https://act.hoyolab.com/' : 'https://webstatic.mihoyo.com/',
    };
    const fp: string = PreferencesStore.getDeviceFp();
    if (fp.length > 0) { headers['x-rpc-device_fp'] = fp; }
    const resp: ApiResponse = await ApiClient.getInstance().postJson(batchComputeUrl(user.isOversea), data, headers);
    if (!resp.success || resp.data === undefined) {
      throw new Error(resp.userFriendlyMessage());
    }
    const result: CalBatchResult = CalBatchResult.fromJson(resp.data);
    Logger.info(TAG, `batchCompute items=${result.items.length} overall=${result.overallConsume.length}`);
    return result;
  }

  /** Official calculator catalog used to request inventory across all supported materials. */
  async fetchInventoryCatalog(): Promise<CalculateInventoryCatalog> {
    if (UserService.getInstance().getCurrentUser()?.isOversea === true) { throw new Error('计算器库存同步仅支持国服'); }
    const avatarFilter: Record<string, Object> = {
      'element_attr_ids': [], 'weapon_cat_ids': [], 'page': 1, 'size': 1000, 'is_all': true,
    };
    const weaponFilter: Record<string, Object> = {
      'weapon_cat_ids': [], 'weapon_levels': [4, 5], 'page': 1, 'size': 1000,
    };
    const catalog: CalculateInventoryCatalog = new CalculateInventoryCatalog();
    catalog.avatarIds = CalculateService.catalogIds(await this.requestCalculator('/v1/avatar/list', JSON.stringify(avatarFilter)));
    catalog.weaponIds = CalculateService.catalogIds(await this.requestCalculator('/v1/weapon/list', JSON.stringify(weaponFilter)));
    return catalog;
  }

  private static catalogIds(data: Record<string, Object>): number[] {
    if (!Array.isArray(data['list']) || (data['list'] as Object[]).length === 0) { throw new Error('计算器物品目录未返回数据'); }
    const ids: Set<number> = new Set<number>();
    for (const row of data['list'] as Record<string, Object>[]) {
      const id: number = Number(row?.['id']);
      if (!Number.isSafeInteger(id) || id <= 0) { throw new Error('计算器物品目录包含无效条目'); }
      ids.add(id);
    }
    return Array.from(ids);
  }

  /** 计算器补充战绩接口缺失的准确突破等级，绝不把未知突破当0。 */
  async fetchPromoteLevels(uid: string, isCurrent?: () => boolean): Promise<Map<number, number>> {
    const levels: Map<number, number> = new Map<number, number>();
    for (let page: number = 1; page <= 50; page++) {
      if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
      const body: Record<string, Object> = {
        'uid': uid, 'region': RegionUtil.regionOfUid(uid), 'page': page, 'size': 20,
        'element_attr_ids': [], 'weapon_cat_ids': []
      };
      const data: Record<string, Object> = await this.requestCalculator('/v1/sync/avatar/list', JSON.stringify(body));
      if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
      const list: Record<string, Object>[] = (data['list'] as Record<string, Object>[]) ?? [];
      for (const item of list) {
        const promote: number = PromoteState.parse(item['promote_level']);
        const id: number = Number(item['id']);
        if (Number.isSafeInteger(id) && id > 0 && Number.isInteger(promote) && promote >= 0 && promote <= 6) {
          levels.set(id, promote);
        }
      }
      if (list.length < 20) {
        return levels;
      }
    }
    throw new Error('计算器角色分页超出限制');
  }

  /** Calculator talents are base levels. Missing ascension requires a fresh, matching equipped weapon. */
  async fillSyncedDetails(uid: string, delta: CalAvatarDelta, skillTarget: number,
    weaponTarget: number = 0, isCurrent?: () => boolean): Promise<void> {
    if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
    if (!/^\d+$/.test(uid) || !Number.isSafeInteger(delta.avatarId) || delta.avatarId <= 0) {
      throw new Error('同步角色标识无效');
    }
    const path: string = `/v1/sync/avatar/detail?avatar_id=${delta.avatarId}&uid=${uid}&region=${RegionUtil.regionOfUid(uid)}`;
    const data: Record<string, Object> = await this.requestCalculator(path);
    if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
    const raw: Record<string, Object>[] = (data['skill_list'] as Record<string, Object>[]) ?? [];
    const skills: CalSkillDelta[] = [];
    const seen: Set<number> = new Set<number>();
    for (const item of raw) {
      const current: number = Number(item['level_current']);
      const id: number = Number(item['group_id']);
      if (!Number.isInteger(current) || current < 1 || current > 10 || !Number.isSafeInteger(id) || id <= 0 || seen.has(id)) {
        throw new Error('同步天赋等级或技能标识不完整，未修改养成输入');
      }
      seen.add(id);
      const skill: CalSkillDelta = new CalSkillDelta();
      skill.id = id;
      skill.levelCurrent = current;
      skill.levelTarget = Math.max(current, skillTarget);
      skills.push(skill);
    }
    const references: AvatarSkillReference[] = SkillLevelService.referenceSkills(delta.avatarId);
    if (skillTarget > 0 && (skills.length === 0 || references.some((reference: AvatarSkillReference): boolean => !seen.has(reference.groupId)))) {
      throw new Error('未能取得准确天赋等级，未计算不完整的养成材料');
    }
    let syncedWeapon: CalWeaponDelta | undefined = undefined;
    if (weaponTarget > 0) {
      const weapon: Record<string, Object> = data['weapon'] as Record<string, Object>;
      if (weapon === undefined || weapon === null) {
        throw new Error('未能取得当前装备武器，未修改养成输入');
      }
      const item: CalWeaponDelta = new CalWeaponDelta();
      item.id = Number(weapon['id']);
      item.levelCurrent = Number(weapon['level_current']);
      if (!Number.isSafeInteger(item.id) || item.id <= 0 || !Number.isInteger(item.levelCurrent) || item.levelCurrent < 1) {
        throw new Error('当前武器标识或等级无效');
      }
      const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
      const meta: WikiWeaponMeta | undefined = weapons.find((entry: WikiWeaponMeta): boolean => entry.id === item.id);
      const rarity: number = meta?.rankLevel ?? 0;
      const maxLevel: number = rarity > 0 ? (rarity <= 2 ? 70 : 90) : Number(weapon['max_level']);
      if ((maxLevel !== 70 && maxLevel !== 90) || item.levelCurrent > maxLevel) {
        throw new Error('当前武器等级上限未知或不一致');
      }
      item.levelTarget = Math.max(item.levelCurrent, Math.min(weaponTarget, maxLevel));
      item.weaponPromoteLevel = PromoteState.parse(weapon['promote_level']);
      const effectiveRarity: number = maxLevel === 70 ? 2 : rarity;
      if (!PromoteState.validWeapon(item.levelCurrent, item.weaponPromoteLevel, effectiveRarity)) {
        // No cached fallback: a level/weapon change or stale cache must not lend another item's ascension.
        if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
        const details: CharacterDetail[] = await CharacterService.getInstance().fetchDetail(uid, [delta.avatarId], undefined, isCurrent);
        const matching: CharacterDetail[] = details.filter((detail: CharacterDetail): boolean =>
          detail.id === delta.avatarId && detail.weapon.id === item.id && detail.weapon.level === item.levelCurrent);
        if (matching.length !== 1 || !PromoteState.validWeapon(item.levelCurrent, matching[0].weapon.promoteLevel, effectiveRarity)) {
          throw new Error('武器突破状态未知或装备已变化；请在养成草稿中手动确认本次突破状态');
        }
        item.weaponPromoteLevel = matching[0].weapon.promoteLevel;
      }
      syncedWeapon = item;
    }
    // Commit only after the entire response and optional fresh detail have been validated.
    if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
    delta.skills = skills;
    delta.weapon = syncedWeapon;
  }

  /** 计算器同步/目录接口（对齐上游 GetAvatarsAsync/GetAvatarDetailAsync/GetAllAvatarsAsync/
   *  GetAllWeaponsAsync：Default 配置、CookieType.CookieToken、无 DS、无 1034 分支；
   *  Referer 按区服切换，fp 头随 Cookie 一并发送） */
  private async requestCalculator(path: string, body?: string): Promise<Record<string, Object>> {
    const user = UserService.getInstance().getCurrentUser();
    if (user === undefined || !user.hasCookie()) {
      throw new Error('同步养成等级需要登录');
    }
    const host: string = user.isOversea ? 'https://sg-public-api.hoyolab.com/event/e20200928calculate'
      : 'https://api-takumi.mihoyo.com/event/e20200928calculate';
    const url: string = host + path;
    const headers: Record<string, string> = {
      'Cookie': user.cookieTokenCookie(),
      'Referer': user.isOversea ? 'https://act.hoyolab.com/' : 'https://webstatic.mihoyo.com/',
    };
    const fp: string = PreferencesStore.getDeviceFp();
    if (fp.length > 0) { headers['x-rpc-device_fp'] = fp; }
    const response: ApiResponse = body === undefined ? await ApiClient.getInstance().get(url, headers)
      : await ApiClient.getInstance().postJson(url, body, headers);
    if (!response.success || response.data === undefined) {
      throw new Error(response.userFriendlyMessage());
    }
    return response.data as Record<string, Object>;
  }

  /** 构建 batch_compute 请求体 JSON */
  private static buildBody(deltas: CalAvatarDelta[], inventoryUid: string): string {
    const items: string[] = [];
    for (let i = 0; i < deltas.length; i++) {
      const d: CalAvatarDelta = deltas[i];
      const skills: string[] = [];
      for (let j = 0; j < d.skills.length; j++) {
        const s: CalSkillDelta = d.skills[j];
        skills.push(`{"id":${s.id},"level_current":${s.levelCurrent},"level_target":${s.levelTarget}}`);
      }
      let weapon: string = 'null';
      if (d.weapon !== undefined) {
        const w: CalWeaponDelta = d.weapon;
        weapon = `{"id":${w.id},"level_current":${w.levelCurrent},"level_target":${w.levelTarget},"weapon_promote_level":${w.weaponPromoteLevel}}`;
      }
      items.push('{"avatar_id":' + d.avatarId +
        ',"avatar_level_current":' + d.levelCurrent +
        ',"avatar_level_target":' + d.levelTarget +
        ',"element_attr_id":' + d.elementAttrId +
        ',"skill_list":[' + skills.join(',') + ']' +
        ',"weapon":' + weapon +
        ',"from_user_sync":true' +
        ',"avatar_promote_level":' + d.avatarPromoteLevel + '}');
    }
    const scope: string = inventoryUid.length > 0
      ? `,"uid":${JSON.stringify(inventoryUid)},"region":${JSON.stringify(RegionUtil.regionOfUid(inventoryUid))}` : '';
    return `{"items":[${items.join(',')}]${scope}}`;
  }
}
