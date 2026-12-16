/** Public announcements, routed by the explicitly selected region and language. No credentials. */
import { ApiClient } from '../data/network/ApiClient';
import { ApiResponse } from '../model/ApiResponse';
import { Announcement, AnnouncementDetail, AnnouncementType, AnnouncementGroup } from '../model/Announcement';
import { AnnouncementContext } from '../model/RegionalContent';
import { ServerTime } from '../common/ServerTime';
import { AppConstants } from '../common/Constants';
import { HoyolabEndpoints } from '../common/HoyolabEndpoints';

class AnnouncementCache {
  /** An absent list permits a first direct detail lookup. A successful empty list permits none. */
  groups: AnnouncementGroup[] | undefined = undefined;
  groupsAt: number = 0;
  contents: Map<number, string> = new Map<number, string>();
  contentsAt: number = 0;
}

export class AnnouncementService {
  private static instance: AnnouncementService = new AnnouncementService();
  private static readonly TTL_MS: number = 30 * 60 * 1000;
  private static readonly BODY_LIMIT: number = 4 * 1024 * 1024;
  private cache: Map<string, AnnouncementCache> = new Map<string, AnnouncementCache>();
  private lists: Map<string, Promise<AnnouncementGroup[]>> = new Map<string, Promise<AnnouncementGroup[]>>();
  private bodies: Map<string, Promise<Map<number, string>>> = new Map<string, Promise<Map<number, string>>>();

  static getInstance(): AnnouncementService { return AnnouncementService.instance; }

  private static fresh(savedAt: number): boolean {
    const now: number = Date.now();
    return savedAt > 0 && now >= savedAt && now - savedAt < AnnouncementService.TTL_MS;
  }

  static query(context: AnnouncementContext): Record<string, string> {
    AnnouncementContext.create(context.region, context.language, context.level);
    const biz: string = HoyolabEndpoints.gameBiz(context.region);
    const params: Record<string, string> = {
      'game': 'hk4e', 'game_biz': biz, 'bundle_id': biz, 'lang': context.language,
      'platform': 'pc', 'region': context.region, 'level': String(context.level), 'uid': '100000000',
    };
    return params;
  }

  static buildQuery(params: Record<string, string>): string {
    return Object.keys(params).sort().map((key: string): string => `${key}=${encodeURIComponent(params[key])}`).join('&');
  }

  private async get(path: string, context: AnnouncementContext): Promise<Record<string, Object>> {
    const url: string = `${HoyolabEndpoints.announcementUrl(path, context.region)}?${AnnouncementService.buildQuery(AnnouncementService.query(context))}`;
    // Empty explicit Cookie suppresses ApiClient's automatic same-region session injection.
    const headers: Record<string, string> = { 'Cookie': '', 'User-Agent': AppConstants.UA_BBS, 'Accept': 'application/json' };
    const response: ApiResponse = await ApiClient.getInstance().get(url, headers);
    if (!response.success || response.data === undefined) { throw new Error(response.userFriendlyMessage()); }
    if (response.data === null || typeof response.data !== 'object' || Array.isArray(response.data)) { throw new Error('公告响应格式无效'); }
    return response.data as Record<string, Object>;
  }

  private entry(key: string): AnnouncementCache {
    let value: AnnouncementCache | undefined = this.cache.get(key);
    if (value !== undefined) { return value; }
    if (this.cache.size >= 8) {
      const oldest: string = Array.from(this.cache.keys())[0];
      this.cache.delete(oldest);
      this.bodies.delete(oldest);
    }
    value = new AnnouncementCache(); this.cache.set(key, value); return value;
  }

  private static retainListed(contents: Map<number, string>, groups: AnnouncementGroup[] | undefined): void {
    if (groups === undefined || contents.size === 0) { return; }
    const listed: Set<number> = new Set<number>();
    for (const group of groups) {
      for (const item of group.items) { listed.add(item.id); }
    }
    for (const id of contents.keys()) {
      if (!listed.has(id)) { contents.delete(id); }
    }
  }

  private static copy(groups: AnnouncementGroup[]): AnnouncementGroup[] {
    // Announcement models contain only data fields. Callers cannot mutate a cached region/language result.
    // ArkTS 无 structuredClone；逐字段显式拷贝（bad-deep-clone 豁免项，见 code-linter.json5 注释）
    const out: AnnouncementGroup[] = [];
    for (const group of groups) {
      const items: Announcement[] = [];
      for (const item of group.items) {
        const copy: Announcement = new Announcement();
        copy.sourceRegion = item.sourceRegion;
        copy.sourceLanguage = item.sourceLanguage;
        copy.sourceLevel = item.sourceLevel;
        copy.id = item.id;
        copy.type = item.type;
        copy.typeName = item.typeName;
        copy.title = item.title;
        copy.subtitle = item.subtitle;
        copy.startTime = item.startTime;
        copy.endTime = item.endTime;
        copy.url = item.url;
        copy.banner = item.banner;
        copy.content = item.content;
        items.push(copy);
      }
      const copied: AnnouncementGroup = new AnnouncementGroup();
      copied.typeId = group.typeId;
      copied.label = group.label;
      copied.items = items;
      out.push(copied);
    }
    return out;
  }

  private async loadGroups(context: AnnouncementContext): Promise<AnnouncementGroup[]> {
    const obj: Record<string, Object> = await this.get('getAnnList', context);
    if (!Array.isArray(obj['list'])) { throw new Error('公告列表格式无效'); }
    const zone: Object | undefined = obj['timezone'];
    const offset: number = (typeof zone === 'number' || typeof zone === 'string') && /^[+-]?\d{1,2}$/.test(String(zone)) &&
      Math.abs(Number(zone)) <= 14 ? Number(zone) : ServerTime.offsetHours(context.region);
    const typeNames: Map<number, string> = new Map<number, string>();
    if (Array.isArray(obj['type_list'])) {
      for (const entry of obj['type_list'] as Object[]) {
        const type: Record<string, Object> = entry as Record<string, Object>;
        if (type !== null && typeof type === 'object') {
          typeNames.set(Number(type['id']), String(type['mi18n_name'] || type['name'] || ''));
        }
      }
    }
    const groups: AnnouncementGroup[] = [];
    for (const raw of obj['list'] as Object[]) {
      if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) { throw new Error('公告分组格式无效'); }
      const wrapper: Record<string, Object> = raw as Record<string, Object>;
      if (!Array.isArray(wrapper['list'])) { throw new Error('公告分组缺少列表'); }
      const group: AnnouncementGroup = new AnnouncementGroup();
      group.typeId = Number(wrapper['type_id']);
      if (!Number.isSafeInteger(group.typeId) || group.typeId < 0) { throw new Error('公告分组编号无效'); }
      const seen: Set<number> = new Set<number>();
      group.label = typeNames.get(group.typeId) || String(wrapper['type_label'] ?? AnnouncementType.nameOf(group.typeId));
      for (const record of wrapper['list'] as Object[]) {
        if (!record || typeof record !== 'object' || Array.isArray(record)) { throw new Error('公告条目无效'); }
        const item: Announcement = Announcement.fromJson(record, offset);
        if (!Number.isSafeInteger(item.id) || item.id < 1) { throw new Error('公告 ID 无效'); }
        if (seen.has(item.id)) { continue; }
        seen.add(item.id);
        if (item.type === 0) { item.type = group.typeId; }
        item.typeName = group.label; item.sourceRegion = context.region;
        item.sourceLanguage = context.language; item.sourceLevel = context.level;
        group.items.push(item);
      }
      group.items.sort((a: Announcement, b: Announcement): number => b.startTime - a.startTime);
      groups.push(group);
    }
    return groups;
  }

  async fetchGroups(region: string, level: number = 55, language: string = 'zh-cn', force: boolean = false): Promise<AnnouncementGroup[]> {
    const context: AnnouncementContext = AnnouncementContext.create(region, language, level);
    const key: string = context.key();
    const cached: AnnouncementCache | undefined = this.cache.get(key);
    if (!force && cached?.groups !== undefined && AnnouncementService.fresh(cached.groupsAt)) {
      return AnnouncementService.copy(cached.groups);
    }
    const existing: Promise<AnnouncementGroup[]> | undefined = this.lists.get(key);
    let pending: Promise<AnnouncementGroup[]>;
    if (existing === undefined) { pending = this.loadGroups(context); this.lists.set(key, pending); }
    else { pending = existing; }
    try {
      const groups: AnnouncementGroup[] = await pending;
      if (existing === undefined && this.lists.get(key) === pending) {
        const entry: AnnouncementCache = this.entry(key);
        // Revalidate bodies after the next open. Only still-listed IDs may fall back on failure.
        AnnouncementService.retainListed(entry.contents, groups);
        entry.contentsAt = 0;
        this.bodies.delete(key);
        entry.groups = groups;
        entry.groupsAt = Date.now();
      }
      return AnnouncementService.copy(groups);
    } catch (error) {
      const saved: AnnouncementGroup[] | undefined = this.cache.get(key)?.groups;
      if (saved !== undefined && saved.some((group: AnnouncementGroup): boolean => group.items.length > 0)) {
        return AnnouncementService.copy(saved);
      }
      throw error as Error;
    } finally { if (this.lists.get(key) === pending) { this.lists.delete(key); } }
  }

  async fetchList(region: string, level: number = 55, language: string = 'zh-cn'): Promise<Announcement[]> {
    const groups: AnnouncementGroup[] = await this.fetchGroups(region, level, language);
    const items: Announcement[] = [];
    for (const group of groups) { for (const item of group.items) { items.push(item); } }
    return items.sort((a: Announcement, b: Announcement): number => b.startTime - a.startTime);
  }

  private async loadContents(context: AnnouncementContext): Promise<Map<number, string>> {
    const obj: Record<string, Object> = await this.get('getAnnContent', context);
    if (!Array.isArray(obj['list'])) { throw new Error('公告正文格式无效'); }
    const contents: Map<number, string> = new Map<number, string>();
    for (const record of obj['list'] as Object[]) {
      if (record === null || typeof record !== 'object' || Array.isArray(record)) { throw new Error('公告正文条目无效'); }
      const raw: Object | undefined = (record as Record<string, Object>)['content'];
      if (raw !== undefined && raw !== null && typeof raw !== 'string') { throw new Error('公告正文格式无效'); }
      const detail: AnnouncementDetail = AnnouncementDetail.fromJson(record);
      if (!Number.isSafeInteger(detail.annId) || detail.annId < 1) { throw new Error('公告正文 ID 无效'); }
      if (!contents.has(detail.annId) && detail.content.trim().length > 0) {
        contents.set(detail.annId, detail.content);
      }
    }
    return contents;
  }

  async fetchContent(annId: number, region: string, level: number = 55, language: string = 'zh-cn'): Promise<string> {
    if (!Number.isSafeInteger(annId) || annId < 1) { throw new Error('公告 ID 无效'); }
    const context: AnnouncementContext = AnnouncementContext.create(region, language, level);
    const key: string = context.key();
    const cached: AnnouncementCache | undefined = this.cache.get(key);
    const listing: AnnouncementGroup[] | undefined = cached?.groups;
    if (listing !== undefined && !listing.some((group: AnnouncementGroup): boolean =>
      group.items.some((item: Announcement): boolean => item.id === annId))) {
      throw new Error('所选公告已不在当前列表中');
    }
    if (cached !== undefined && AnnouncementService.fresh(cached.contentsAt) && cached.contents.has(annId)) {
      return cached.contents.get(annId)!;
    }
    const existing: Promise<Map<number, string>> | undefined = this.bodies.get(key);
    let pending: Promise<Map<number, string>>;
    if (existing === undefined) { pending = this.loadContents(context); this.bodies.set(key, pending); }
    else { pending = existing; }
    try {
      let contents: Map<number, string>;
      try {
        contents = await pending;
      } catch (error) {
        // Consult the current cache, never the pre-request snapshot. A newer list may have removed this ID.
        const fallback: string | undefined = this.cache.get(key)?.contents.get(annId);
        if (fallback !== undefined) { return fallback; }
        throw error as Error;
      }
      const current: AnnouncementCache | undefined = this.cache.get(key);
      if (current?.groups !== listing) {
        // A fetch started under the old listing cannot publish stale text to either the page or the cache.
        const newer: string | undefined = current?.contents.get(annId);
        if (current && current.contentsAt > 0 && newer !== undefined) { return newer; }
        throw new Error('公告列表已更新，请重新打开');
      }
      if (existing === undefined && this.bodies.get(key) === pending) {
        let units: number = 0;
        for (const body of contents.values()) { units += body.length; }
        if (units <= AnnouncementService.BODY_LIMIT) {
          const entry: AnnouncementCache = this.entry(key);
          AnnouncementService.retainListed(contents, listing);
          entry.contents = contents;
          entry.contentsAt = Date.now();
        } else if (current !== undefined) {
          // An uncached successful response still supersedes the previous complete content table.
          current.contents.clear();
          current.contentsAt = 0;
        }
      }
      const content: string | undefined = contents.get(annId);
      if (content === undefined || content.length === 0) { throw new Error('服务器未返回所选公告的正文'); }
      return content;
    } finally { if (this.bodies.get(key) === pending) { this.bodies.delete(key); } }
  }

  static officialUrl(url: string): string {
    if (typeof url !== 'string' || url.length > 4096 || /[\s\\@\x00-\x1f\x7f]/.test(url)) { return ''; }
    return /^https:\/\/(?:(?:www\.|m\.)?(?:miyoushe\.com|hoyolab\.com)|(?:webstatic|act|ys|bbs)\.mihoyo\.com)\//i
      .test(url) ? url : '';
  }
}
