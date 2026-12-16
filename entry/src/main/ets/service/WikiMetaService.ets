/**
 * WikiMetaService.ets
 * 本地图鉴元数据（rawfile/metadata/*.json，提取自 Snap.Metadata 公开仓库，无运行时云依赖）：
 * 角色（技能/命座/养成材料/语音/故事/CV）、武器（精炼/材料）、怪物、材料与曲线表。
 */
import { GameDataService } from './GameDataService';
import { LocalizedGameDataService } from './LocalizedGameDataService';
import { GameTextTokens } from '../model/GameTextCatalog';
import { Logger } from '../common/Logger';
import { Curve3 } from './BaseValueService';

const TAG: string = 'WikiMetaService';
const MAX_DETAIL_MARKUP_LENGTH: number = 8192;

/** 技能/命座条目 */
export class MetaSkill {
  n: string = '';
  canonicalName: string = '';
  d: string = '';
  /** Original text for local links and styled constellation descriptions. */
  linked?: string;
  i: string = '';
  /** A普攻 E战技 Q爆发 P被动 X其他 */
  k: string = '';
}

/** Clean only text requested by a visible row. Keep the original language even if the system
 * changes locale while this list is leaving the screen. Replace each raw string on first use. */
export class MetaText {
  private title: string;
  private content: string;
  private tokens: GameTextTokens | undefined;

  constructor(title: string, content: string, tokens: GameTextTokens) {
    this.title = title;
    this.content = content;
    this.tokens = tokens;
  }

  private prepare(): void {
    if (this.tokens === undefined) { return; }
    this.title = WikiMetaService.formatText(this.title, this.tokens);
    this.content = WikiMetaService.formatText(this.content, this.tokens);
    this.tokens = undefined;
  }

  get t(): string { this.prepare(); return this.title; }
  get c(): string { this.prepare(); return this.content; }
}

/** 角色元数据 */
export class WikiAvatarMeta {
  id: number = 0;
  name: string = '';
  /** Original Chinese name for saved records, official CN APIs and external links. */
  canonicalName: string = '';
  icon: string = '';
  sideIcon: string = '';
  quality: number = 0;
  weapon: number = 0;
  /** 基础属性曲线（数值滑条卡；1 级基础值 + 突破组 + 成长曲线） */
  hpBase: number = 0;
  attackBase: number = 0;
  defenseBase: number = 0;
  promoteId: number = 0;
  growCurves: Curve3[] = [];
  /** 名片（我的角色详情专属背景） */
  nameCardIcon: string = '';
  nameCardPic: string = '';
  sort: number = 0;
  begin: string = '';
  title: string = '';
  detail: string = '';
  native: string = '';
  association: number = 0;
  birth: string = '';
  birthText: string = '';
  constellation: string = '';
  vision: string = '';
  visionName: string = '';
  visionTitle: string = '';
  cv: string[] = [];
  skills: MetaSkill[] = [];
  talents: MetaSkill[] = [];
  cultivationItems: number[] = [];
  cook: Record<string, number> | null = null;
  foodEffect: string = '';
  textsDeferred: boolean = false;
  fetters: MetaText[] = [];
  stories: MetaText[] = [];
  /** 体型（BodyType：0 未知/1 少年/2 少女/3 成女/4 成男/5 萝莉；旧元数据缺省为 0） */
  body: number = 0;
  /** 服装（默认款在前；默认款无 frontIcon，用默认立绘呈现） */
  costumes: AvatarCostumeMeta[] = [];
  /** 游迹（绘想游迹；无游迹的角色为 null，对齐上游 Avatar.TraceEffect 可空） */
  traceEffect: TraceEffectMeta | null = null;
}

/** 绘想游迹（对齐 Snap.Metadata Avatar.TraceEffect：Id/Name/Description/Icon） */
export class TraceEffectMeta {
  id: number = 0;
  name: string = '';
  description: string = '';
  /** 图标名（TraceEffectIcon 类目，如 UI_TraceEffectIcon_Ayaka）；旧元数据缺省为空 */
  icon: string = '';
}

/** 角色服装（对齐 Snap.Metadata Avatar.Costumes） */
export class AvatarCostumeMeta {
  id: number = 0;
  name: string = '';
  canonicalName: string = '';
  description: string = '';
  isDefault: boolean = false;
  /** 皮肤正面图标名（UI_AvatarIcon_XxxCostumeYyy；默认款为空串） */
  frontIcon: string = '';
}

export enum WikiDetailStyle {
  Plain,
  Emphasis,
  Italic,
}

/** Only semantic emphasis reaches the renderer. Source colors are never UI colors. */
export class WikiDetailPart {
  readonly text: string;
  readonly style: WikiDetailStyle;

  constructor(text: string, style: WikiDetailStyle = WikiDetailStyle.Plain) {
    this.text = text;
    this.style = style;
  }
}

/** 武器元数据 */
export class WikiWeaponMeta {
  id: number = 0;
  name: string = '';
  canonicalName: string = '';
  icon: string = '';
  awakenIcon: string = '';
  weaponType: number = 0;
  secondaryProperty: number = 0;
  rankLevel: number = 0;
  promoteId: number = 0;
  growCurves: Curve3[] = [];
  sort: number = 0;
  description: string = '';
  affixName: string = '';
  affixDesc: string[] = [];
  affixMarkup: string[] = [];
  cultivationItems: number[] = [];
}

/** 怪物元数据 */
export class WikiMonsterMeta {
  id: number = 0;
  describeId: number = 0;
  name: string = '';
  canonicalName: string = '';
  title: string = '';
  icon: string = '';
  type: number = 0;
  arkhe: number = 0;
  description: string = '';
  descriptionMarkup: string = '';
  affixes: string[] = [];
  drops: number[] = [];
  hpBase: number = 0;
  attackBase: number = 0;
  defenseBase: number = 0;
  /** 基础属性成长曲线（数值滑条卡） */
  growCurves: Curve3[] = [];
  /** 8 项抗性比例，供视图按火/水/草/雷/冰/岩/风/物理渲染。 */
  subHurts: number[] = [];
}

/** 材料条目 */
export class MetaMaterial {
  n: string = '';
  canonicalName: string = '';
  i: string = '';
  r: number = 0;
  /** 本地化材料描述，食物对应上游 Material.Description。 */
  d: string = '';
  /** 食用效果（仅料理条目回填；对齐上游 Material.EffectDescription） */
  e: string = '';
}

/** NameCard.Picture can refer to the banner (_Alpha) while an avatar refers to the full image (_P). */
export class NameCardMeta {
  name: string = '';
  canonicalName: string = '';
  description: string = '';
  icon: string = '';
  picture: string = '';
}

/** 祈愿卡池期次（对齐 Snap.Metadata GachaEvent，时间已转 epoch ms） */
export class GachaEventMeta {
  name: string = '';
  canonicalName: string = '';
  version: string = '';
  order: number = 0;
  /** 起始 epoch ms */
  from: number = 0;
  /** 结束 epoch ms */
  to: number = 0;
  /** 卡池类型（301 角色 / 400 角色二 UP / 302 武器 / 500 集录） */
  type: number = 0;
  /** 卡池横幅图 URL（对齐 Windows HistoryWish.BannerImage；旧数据无此字段为空串） */
  banner: string = '';
  upOrange: number[] = [];
  upPurple: number[] = [];
}

/** 千星奇域（颂愿）专属物品（对齐 Windows BeyondItem：Id/Name/Icon/Type/RankLevel） */
export class BeyondItemMeta {
  id: number = 0;
  name: string = '';
  canonicalName: string = '';
  /** 图标名（UI_ItemIcon_{id}，走 BeyondItemIcon 静态 CDN，对齐 Windows BeyondItemNameIconConverter） */
  icon: string = '';
  /** 物品内部分类 */
  type: number = 0;
  /** 品质等级 1-5 */
  rank: number = 0;
}

/** 幻想真境剧诗期次元数据（对齐 Snap.Metadata RoleCombatSchedule，时间已转 epoch ms） */
export class RoleCombatScheduleMeta {
  id: number = 0;
  begin: number = 0;
  end: number = 0;
  /** 本期限定元素（ElementType 数字，见 elementNameById） */
  elements: number[] = [];
  /** 特邀角色 */
  specialAvatars: number[] = [];
  /** 初始可选角色 */
  initialAvatars: number[] = [];
}

class WikiMetadataCache {
  locale: string;
  avatars: WikiAvatarMeta[] | undefined = undefined;
  avatarTexts: boolean = false;
  weapons: WikiWeaponMeta[] | undefined = undefined;
  monsters: WikiMonsterMeta[] | undefined = undefined;
  materials: Map<number, MetaMaterial> | undefined = undefined;
  monsterDrops: Map<number, MetaMaterial> | undefined = undefined;
  nameCards: NameCardMeta[] | undefined = undefined;
  nameCardByPic: Map<string, NameCardMeta> = new Map<string, NameCardMeta>();
  gachaEvents: GachaEventMeta[] | undefined = undefined;
  roleCombatSchedules: RoleCombatScheduleMeta[] | undefined = undefined;
  beyondLoaded: boolean = false;
  beyondDisplayName: Map<string, string> = new Map<string, string>();
  beyondIconByName: Map<string, string> = new Map<string, string>();
  beyondById: Map<number, BeyondItemMeta> = new Map<number, BeyondItemMeta>();
  avatarById: Map<number, WikiAvatarMeta> = new Map<number, WikiAvatarMeta>();
  weaponById: Map<number, WikiWeaponMeta> = new Map<number, WikiWeaponMeta>();
  avatarByName: Map<string, WikiAvatarMeta> = new Map<string, WikiAvatarMeta>();
  weaponByName: Map<string, WikiWeaponMeta> = new Map<string, WikiWeaponMeta>();
  avatarNameMap: Map<string, string> = new Map<string, string>();
  weaponNameMap: Map<string, string> = new Map<string, string>();
  monsterNameMap: Map<string, string> = new Map<string, string>();
  avatarNameCardPicMap: Map<string, string> = new Map<string, string>();
  private pending: Map<string, Promise<void>> = new Map<string, Promise<void>>();

  /** 同一语言快照共享正在执行的读取。加载失败后释放任务，让下次访问可重试。 */
  loadOnce(key: string, load: (cache: WikiMetadataCache) => Promise<void>): Promise<void> {
    const pending: Promise<void> | undefined = this.pending.get(key);
    if (pending !== undefined) { return pending; }
    const request: Promise<void> = load(this).finally((): void => { this.pending.delete(key); });
    this.pending.set(key, request);
    return request;
  }

  constructor(locale: string) { this.locale = locale; }
}

export class WikiMetaService {
  private static activeCache: WikiMetadataCache | undefined = undefined;

  private static cache(): WikiMetadataCache {
    const locale: string = LocalizedGameDataService.current();
    if (WikiMetaService.activeCache === undefined || WikiMetaService.activeCache.locale !== locale) {
      WikiMetaService.activeCache = new WikiMetadataCache(locale);
    }
    return WikiMetaService.activeCache;
  }

  // Snap.Metadata FetterInfo.Association, named as in the Windows localized association tokens.
  private static readonly ASSOCIATIONS: string[] = ['', '蒙德', '璃月', '', '愚人众', '稻妻', '游侠', '须弥',
    '枫丹', '纳塔', '至冬', '寰宇劫灭', '挪德卡莱', '', '魔女会', '愚人众'];
  static readonly WEAPON_TYPES: string[] = ['单手剑', '双手剑', '长柄武器', '法器', '弓'];
  static readonly BODY_TYPES: string[] = ['少年', '少女', '成女', '成男', '萝莉'];

  private static async readRawJson(name: string, locale: string): Promise<Record<string, Object> | Object[]> {
    return await LocalizedGameDataService.readJson(name, locale) as Record<string, Object> | Object[];
  }

  /** Compact callers need identity, combat, and cultivation fields, but no voice or story text. */
  static async getAvatars(withTexts: boolean = true): Promise<WikiAvatarMeta[]> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.avatars === undefined) {
      await cache.loadOnce('avatars', (active: WikiMetadataCache): Promise<void> => WikiMetaService.loadAvatars(active, withTexts));
    }
    if (cache !== WikiMetaService.cache()) { return WikiMetaService.getAvatars(withTexts); }
    if (withTexts && cache.avatars !== undefined && !cache.avatarTexts) {
      await cache.loadOnce('avatarTexts', WikiMetaService.loadAvatarTexts);
    }
    return cache === WikiMetaService.cache() ? cache.avatars ?? [] : WikiMetaService.getAvatars(withTexts);
  }

  private static async loadAvatarTexts(cache: WikiMetadataCache): Promise<void> {
    const rows: Record<string, Object>[] =
      await LocalizedGameDataService.readJson('avatar_meta.json', cache.locale) as Record<string, Object>[];
    if (cache !== WikiMetaService.cache()) { return; }
    // Preserve the roster and all references held by other pages.
    for (const row of rows) {
      const avatar: WikiAvatarMeta | undefined = cache.avatarById.get(Number(row['id']));
      if (avatar === undefined) { continue; }
      avatar.fetters = WikiMetaService.readTexts(row['fetters']);
      avatar.stories = WikiMetaService.readTexts(row['stories']);
      avatar.textsDeferred = false;
    }
    cache.avatarTexts = true;
  }

  private static async loadAvatars(cache: WikiMetadataCache, withTexts: boolean): Promise<void> {
    try {
      const arr: Object[] = await LocalizedGameDataService.readJson('avatar_meta.json', cache.locale, withTexts) as Object[];
      const associations = JSON.parse(await GameDataService.readMetadataFile('avatar_associations.json')) as Record<string, Object>;
      const list: WikiAvatarMeta[] = [];
      for (const raw of arr) {
        const o: Record<string, Object> = raw as Record<string, Object>;
        const a: WikiAvatarMeta = new WikiAvatarMeta();
        a.id = Number(o['id'] ?? 0);
        a.name = String(o['name'] ?? '');
        a.canonicalName = String(o['canonicalName'] ?? a.name);
        a.icon = String(o['icon'] ?? '');
        a.sideIcon = String(o['sideIcon'] ?? '');
        a.quality = Number(o['quality'] ?? 0);
        a.weapon = Number(o['weapon'] ?? 0);
        a.sort = Number(o['sort'] ?? 0);
        a.hpBase = Number(o['hpBase'] ?? 0);
        a.attackBase = Number(o['attackBase'] ?? 0);
        a.defenseBase = Number(o['defenseBase'] ?? 0);
        a.promoteId = Number(o['promoteId'] ?? 0);
        a.nameCardIcon = String(o['nameCardIcon'] ?? '');
        a.nameCardPic = String(o['nameCardPic'] ?? '');
        const gcs = (o['growCurves'] as Object[]) ?? [];
        for (const g of gcs) {
          const go = g as Record<string, Object>;
          const c: Curve3 = new Curve3();
          c.i = Number(go['i'] ?? 0);
          c.t = Number(go['t'] ?? 0);
          c.v = Number(go['v'] ?? 0);
          a.growCurves.push(c);
        }
        a.begin = String(o['begin'] ?? '');
        a.title = String(o['title'] ?? '');
        a.detail = WikiMetaService.cleanText(String(o['detail'] ?? ''));
        a.native = String(o['native'] ?? '');
        a.association = Number(o['association'] ?? associations[String(a.id)] ?? 0);
        a.birth = String(o['birth'] ?? '');
        a.birthText = String(o['birthText'] ?? a.birth);
        a.constellation = String(o['profileConstellation'] ?? o['constellation'] ?? '');
        a.vision = String(o['vision'] ?? '');
        a.visionName = String(o['profileVision'] ?? o['visionName'] ?? a.vision);
        a.visionTitle = String(o['visionTitle'] ?? '');
        const cv = (o['cv'] as Object[]) ?? [];
        for (const c of cv) {
          a.cv.push(String(c));
        }
        a.skills = WikiMetaService.readSkills(o['skills']);
        a.talents = WikiMetaService.readSkills(o['talents'], true);
        const items = (o['cultivationItems'] as Object[]) ?? [];
        for (const it of items) {
          a.cultivationItems.push(Number(it));
        }
        a.cook = (o['cook'] as Record<string, number>) ?? null;
        a.foodEffect = WikiMetaService.cleanText(String(o['foodEffect'] ?? ''));
        const te = o['traceEffect'] as Record<string, Object> | undefined;
        if (te !== undefined && te !== null) {
          const tm: TraceEffectMeta = new TraceEffectMeta();
          tm.id = Number(te['id'] ?? 0);
          tm.name = String(te['name'] ?? '');
          tm.description = WikiMetaService.cleanText(String(te['description'] ?? ''));
          tm.icon = String(te['icon'] ?? '');
          a.traceEffect = tm;
        }
        a.textsDeferred = !withTexts;
        if (withTexts) {
          a.fetters = WikiMetaService.readTexts(o['fetters']);
          a.stories = WikiMetaService.readTexts(o['stories']);
        }
        a.body = Number(o['body'] ?? 0);
        const costumes = (o['costumes'] as Object[]) ?? [];
        for (const c of costumes) {
          const co = c as Record<string, Object>;
          const cm: AvatarCostumeMeta = new AvatarCostumeMeta();
          cm.id = Number(co['id'] ?? 0);
          cm.name = String(co['name'] ?? '');
          cm.canonicalName = String(co['canonicalName'] ?? cm.name);
          cm.description = WikiMetaService.cleanText(String(co['description'] ?? ''));
          cm.isDefault = co['isDefault'] === true;
          cm.frontIcon = String(co['frontIcon'] ?? '');
          a.costumes.push(cm);
        }
        // 默认款在前、皮肤按 id 升序（对齐 Windows CostumesView 默认页居首）
        a.costumes.sort((x: AvatarCostumeMeta, y: AvatarCostumeMeta): number =>
          (Number(x.isDefault === true) - Number(y.isDefault === true)) * -1 || x.id - y.id);
        list.push(a);
      }
      for (const avatar of list) {
        cache.avatarById.set(avatar.id, avatar);
        for (const name of [avatar.name, avatar.canonicalName]) {
          // 同名旅行者：显示名和技能沿用原先首个匹配，图标仍以最后一项为准。
          if (!cache.avatarByName.has(name)) { cache.avatarByName.set(name, avatar); }
          cache.avatarNameMap.set(name, avatar.icon);
          if (avatar.nameCardPic.length > 0) { cache.avatarNameCardPicMap.set(name, avatar.nameCardPic); }
        }
      }
      cache.avatars = list;
      cache.avatarTexts = withTexts;
      Logger.info(TAG, `avatars loaded: ${list.length}`);
    } catch (e) {
      Logger.warn(TAG, `load avatars fail: ${(e as Error).message}`);
    }
  }

  private static readSkills(raw: Object | undefined, constellation: boolean = false): MetaSkill[] {
    const list: MetaSkill[] = [];
    const arr = (raw as Object[]) ?? [];
    for (const r of arr) {
      const o: Record<string, Object> = r as Record<string, Object>;
      const s: MetaSkill = new MetaSkill();
      s.n = String(o['n'] ?? '');
      s.canonicalName = String(o['canonicalName'] ?? s.n);
      const description: string = String(o['d'] ?? '');
      s.d = WikiMetaService.cleanText(description);
      if (WikiMetaService.hasTermMarkup(description, constellation)) {
        s.linked = description;
      }
      s.i = String(o['i'] ?? '');
      s.k = String(o['k'] ?? '');
      list.push(s);
    }
    return list;
  }

  /**
   * 清洗米哈游富文本/特殊名标记（对齐 Windows SpecialNameHandling.Handle + MiHoYoSyntaxLexer 语法，
   * 纯文本渲染无法还原斜体/内联图标/参数注入，一律剥离标记保留内容）：
   * - <color=#xxx>…</color> → 内容（Windows 按色渲染，浅色模式还会调亮）
   * - <i>…</i> 及其余 HTML 标签 → 内容
   * - {LINK#id}…{/LINK} / (/LINK) → 内容（Windows 渲染为可点 Flyout）
   * - {M#X}{F#Y} / {F#Y}{M#X} → "X/Y"（Windows 渲染为蓝/粉双色的性别代词对）
   * - {PLAYERAVATAR#SEXPRO[…HE|…SHE]} → "他/她"；{MATEAVATAR#…BOYFIRST} → "我"；{MATEAVATAR#…BOYD} → "王子/公主"
   * - {NICKNAME} / {REALNAME[ID(1)]} / {TIMEZONE} → Windows SH 当前语言的专名
   * - {LAYOUT_MOBILE#A}{LAYOUT_PC#B}{LAYOUT_PS#C} → B（Windows 取 PC 版）
   * - {SPRITE_PRESET#}/{PARAM#}/{SPELL#} 及其余 {XXX#…} → 剥离（内联元素图标/参数注入无法纯文本表达）
   * - 首字符 # 剥离（Windows Handle 对首字符为 # 的元数据描述剥离后再处理）
   */
  static cleanText(t: string): string {
    return WikiMetaService.formatText(t, LocalizedGameDataService.textTokens());
  }

  static linkedText(t: string): string {
    return WikiMetaService.formatText(t, LocalizedGameDataService.textTokens(), true);
  }

  static hasTermMarkup(raw: string, styled: boolean = true): boolean {
    return raw.includes('{LINK#') || (styled && WikiMetaService.hasTermStyle(raw));
  }

  private static hasTermStyle(raw: string): boolean {
    return raw.length <= MAX_DETAIL_MARKUP_LENGTH && (raw.includes('<color=#') || raw.includes('<i>'));
  }

  /** Only for matching styles to already cleaned text. Never send markup directly to the UI. */
  static termMarkup(raw: string): string {
    if (!WikiMetaService.hasTermStyle(raw)) { return ''; }
    if (!raw.includes('{') && !raw.startsWith('#') && !raw.includes('(/LINK)') && !raw.includes('\n\n\n')) {
      return raw.trim();
    }
    const markup: string = WikiMetaService.formatText(raw, LocalizedGameDataService.textTokens(), false, true);
    return markup.length <= MAX_DETAIL_MARKUP_LENGTH ? markup : '';
  }

  /** Retain markup only for short descriptions with styles used in the packaged Wiki. */
  private static detailMarkup(raw: string): string {
    if (raw.length > MAX_DETAIL_MARKUP_LENGTH || !/<color=#99FFFFFF>|<i>/i.test(raw)) { return ''; }
    return raw.includes('{') ? WikiMetaService.expandTokens(raw, LocalizedGameDataService.textTokens()) : raw;
  }

  /** Split only the displayed refinement or monster. The cleaned text remains authoritative. */
  static detailParts(plain: string, markup: string): WikiDetailPart[] {
    if (!markup || markup.length > MAX_DETAIL_MARKUP_LENGTH) { return [new WikiDetailPart(plain)]; }
    const text: string = markup.trim();
    const pattern: RegExp = /<color=#99FFFFFF>([^<>]+)<\/color>|<i>([^<>]+)<\/i>/gi;
    const parts: WikiDetailPart[] = [];
    let start: number = 0;
    let match: RegExpExecArray | null = pattern.exec(text);
    while (match !== null) {
      if (parts.length >= 128) { return [new WikiDetailPart(plain)]; }
      if (match.index > start) { parts.push(new WikiDetailPart(text.substring(start, match.index))); }
      if (match[1] !== undefined) {
        parts.push(new WikiDetailPart(match[1], WikiDetailStyle.Emphasis));
      } else {
        parts.push(new WikiDetailPart(match[2], WikiDetailStyle.Italic));
      }
      start = pattern.lastIndex;
      match = pattern.exec(text);
    }
    if (start < text.length) { parts.push(new WikiDetailPart(text.substring(start))); }
    // Unknown, nested and malformed tags must not lose words, invent values or bleed into the next span.
    return parts.map((part: WikiDetailPart): string => part.text).join('') === plain
      ? parts : [new WikiDetailPart(plain)];
  }

  private static expandTokens(t: string, tokens: GameTextTokens): string {
    let s: string = t;
    // 性别代词对（必须先于通用 {XXX#…} 剥离，否则连内容一起丢）
    s = s.replace(/\{M#([^}]*)\}\{F#([^}]*)\}/g, '$1/$2');
    s = s.replace(/\{F#([^}]*)\}\{M#([^}]*)\}/g, '$1/$2');
    // SEXPRO 与专名使用当前语言的 Windows 资源词条。
    s = s.replace(/\{PLAYERAVATAR#SEXPRO\[INFO_MALE_PRONOUN_HE\|INFO_FEMALE_PRONOUN_SHE\]\}/g, tokens.heShe);
    s = s.replace(/\{MATEAVATAR#SEXPRO\[INFO_MALE_PRONOUN_BOYFIRST\|INFO_FEMALE_PRONOUN_GIRLFIRST\]\}/g, tokens.firstPerson);
    s = s.replace(/\{MATEAVATAR#SEXPRO\[INFO_MALE_PRONOUN_BOYD\|INFO_FEMALE_PRONOUN_GIRLD\]\}/g, tokens.princePrincess);
    s = s.replace(/\{(PLAYERAVATAR|MATEAVATAR)#SEXPRO\[[^}]*\]\}/g, '');
    s = s.replace(/\{NICKNAME\}/g, tokens.nickname);
    s = s.replace(/\{REALNAME\[ID\(1\)(\|HOSTONLY\(true\))?\]\}/g, tokens.realName);
    s = s.replace(/\{TIMEZONE\}/g, tokens.timeZone);
    s = s.replace(/\{NON_BREAK_SPACE\}/g, '\u00A0');
    // 布局选择取 PC 版
    s = s.replace(/\{LAYOUT_MOBILE#(.+?)\}\{LAYOUT_PC#(.+?)\}\{LAYOUT_PS#(.+?)\}/g, '$2');
    return s;
  }

  static formatText(t: string, tokens: GameTextTokens, keepLinks: boolean = false, keepStyle: boolean = false): string {
    if (t.length === 0) { return t; }
    if (!t.startsWith('#') && !t.includes('{') && !t.includes('<') && !t.includes('(/LINK)') &&
      !t.includes('\n\n\n')) {
      return t.trim();
    }
    let s: string = WikiMetaService.expandTokens(t, tokens);
    if (!keepStyle) {
      s = s.replace(/<color[^>]*>/g, '');
      s = s.replace(/<\/color>/g, '');
      s = s.replace(/<\/?[a-z]+[^>]*>/gi, '');
    }
    // {LINK#xxx} 与 {/LINK}（新数据闭合格式）与 (/LINK) → 剥离标记保留内容
    if (!keepLinks) {
      s = s.replace(/\{LINK#[^}]*\}/g, '');
      s = s.replace(/\{\/LINK\}/g, '');
      s = s.replace(/\(\/LINK\)/g, '');
    }
    // 内联元素图标 / 参数注入 / 残余 {XXX#…} 标记 → 整体剥离
    s = s.replace(/\{SPRITE_PRESET#[^}]*\}/g, '');
    s = s.replace(/\{PARAM#[^}]*\}/g, '');
    s = s.replace(/\{SPELL#[^}]*\}/g, '');
    s = s.replace(/\{(?!LINK#)[A-Za-z_]+#[^}]*\}/g, '');
    s = s.replace(/\{SPACE\}/g, ' ');
    // 尾部未闭合标记兜底（源数据偶见在标记中间截断的描述）
    s = s.replace(/<[^>]*$/, '');
    s = s.replace(/\{[A-Za-z_]+#[^}]*$/, '');
    // 首字符 # 标记剥离（对齐 Windows Handle）
    if (s.startsWith('#')) {
      s = s.substring(1);
    }
    // 剥离后可能残留连续空行，压缩
    s = s.replace(/\n{3,}/g, '\n\n');
    // 剥离多余空白首尾
    return s.trim();
  }

  private static readTexts(raw: Object | undefined): MetaText[] {
    const list: MetaText[] = [];
    const tokens: GameTextTokens = LocalizedGameDataService.textTokens();
    const arr: Object[] = (raw as Object[]) ?? [];
    for (const r of arr) {
      const o: Record<string, Object> = r as Record<string, Object>;
      list.push(new MetaText(String(o['t'] ?? ''), String(o['c'] ?? ''), tokens));
    }
    return list;
  }

  /** 武器列表 */
  static async getWeapons(): Promise<WikiWeaponMeta[]> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.weapons === undefined) {
      await cache.loadOnce('weapons', WikiMetaService.loadWeapons);
    }
    return cache === WikiMetaService.cache() ? cache.weapons ?? [] : WikiMetaService.getWeapons();
  }

  private static async loadWeapons(cache: WikiMetadataCache): Promise<void> {
    try {
      const arr = await WikiMetaService.readRawJson('weapon_meta.json', cache.locale) as Object[];
      const list: WikiWeaponMeta[] = [];
      for (const raw of arr) {
        const o: Record<string, Object> = raw as Record<string, Object>;
        const w: WikiWeaponMeta = new WikiWeaponMeta();
        w.id = Number(o['id'] ?? 0);
        w.name = String(o['name'] ?? '');
        w.canonicalName = String(o['canonicalName'] ?? w.name);
        w.icon = String(o['icon'] ?? '');
        w.awakenIcon = String(o['awakenIcon'] ?? '');
        w.weaponType = Number(o['weaponType'] ?? 0);
        w.promoteId = Number(o['promoteId'] ?? 0);
        const curves: Object[] = (o['growCurves'] as Object[]) ?? [];
        for (const rawCurve of curves) {
          const curve = rawCurve as Record<string, Object>;
          const g: Curve3 = new Curve3();
          g.i = Number(curve['i'] ?? 0);
          g.t = Number(curve['t'] ?? 0);
          g.v = Number(curve['v'] ?? 0);
          w.growCurves.push(g);
        }
        w.secondaryProperty = w.growCurves[1]?.t ?? 0;
        w.rankLevel = Number(o['rankLevel'] ?? 0);
        w.sort = Number(o['sort'] ?? 0);
        w.description = WikiMetaService.cleanText(String(o['description'] ?? ''));
        w.affixName = String(o['affixName'] ?? '');
        const affixes = (o['affixDesc'] as Object[]) ?? [];
        for (const ad of affixes) {
          const rawDescription: string = String(ad);
          w.affixDesc.push(WikiMetaService.cleanText(rawDescription));
          w.affixMarkup.push(WikiMetaService.detailMarkup(rawDescription));
        }
        const items = (o['cultivationItems'] as Object[]) ?? [];
        for (const it of items) {
          w.cultivationItems.push(Number(it));
        }
        list.push(w);
      }
      for (const weapon of list) {
        cache.weaponById.set(weapon.id, weapon);
        for (const name of [weapon.name, weapon.canonicalName]) {
          if (!cache.weaponByName.has(name)) { cache.weaponByName.set(name, weapon); }
          cache.weaponNameMap.set(name, weapon.icon);
        }
      }
      cache.weapons = list;
      Logger.info(TAG, `weapons loaded: ${list.length}`);
    } catch (e) {
      Logger.warn(TAG, `load weapons fail: ${(e as Error).message}`);
    }
  }

  /** 怪物列表（按 DescribeId 升序，对齐 Windows 排序） */
  static async getMonsters(): Promise<WikiMonsterMeta[]> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.monsters === undefined) {
      await cache.loadOnce('monsters', WikiMetaService.loadMonsters);
    }
    return cache === WikiMetaService.cache() ? cache.monsters ?? [] : WikiMetaService.getMonsters();
  }

  private static async loadMonsters(cache: WikiMetadataCache): Promise<void> {
    try {
      const arr = await WikiMetaService.readRawJson('monster_meta.json', cache.locale) as Object[];
      const list: WikiMonsterMeta[] = [];
      for (const raw of arr) {
        const o: Record<string, Object> = raw as Record<string, Object>;
        const m: WikiMonsterMeta = new WikiMonsterMeta();
        m.id = Number(o['id'] ?? 0);
        m.describeId = Number(o['describeId'] ?? 0);
        m.name = String(o['name'] ?? '');
        m.canonicalName = String(o['canonicalName'] ?? m.name);
        m.title = String(o['title'] ?? '');
        m.icon = String(o['icon'] ?? '');
        m.type = Number(o['type'] ?? 0);
        m.arkhe = Number(o['arkhe'] ?? 0);
        const rawDescription: string = String(o['description'] ?? '');
        m.description = WikiMetaService.cleanText(rawDescription);
        m.descriptionMarkup = WikiMetaService.detailMarkup(rawDescription);
        const affixes = (o['affixes'] as Object[]) ?? [];
        for (const af of affixes) {
          m.affixes.push(String(af));
        }
        const drops = (o['drops'] as Object[]) ?? [];
        for (const dr of drops) {
          m.drops.push(Number(dr));
        }
        const mgs = (o['growCurves'] as Object[]) ?? [];
        for (const g of mgs) {
          const go = g as Record<string, Object>;
          const c: Curve3 = new Curve3();
          c.i = Number(go['i'] ?? 0);
          c.t = Number(go['t'] ?? 0);
          c.v = Number(go['v'] ?? 0);
          m.growCurves.push(c);
        }
        m.hpBase = Number(o['hpBase'] ?? 0);
        m.attackBase = Number(o['attackBase'] ?? 0);
        m.defenseBase = Number(o['defenseBase'] ?? 0);
        const hurts = (o['subHurts'] as Object[]) ?? [];
        // Compact files (including older remote cohorts) store wind before ice and rock.
        if (hurts.length >= 8) {
          const displayOrder: number[] = [0, 1, 2, 3, 5, 6, 4, 7];
          for (const index of displayOrder) { m.subHurts.push(Number(hurts[index])); }
        }
        list.push(m);
      }
      cache.monsters = list;
      for (const mo of list) {
        cache.monsterNameMap.set(mo.name, mo.icon);
        cache.monsterNameMap.set(mo.canonicalName, mo.icon);
      }
      Logger.info(TAG, `monsters loaded: ${list.length}`);
    } catch (e) {
      Logger.warn(TAG, `load monsters fail: ${(e as Error).message}`);
    }
  }

  /** 材料表（id → 名称/图标/品质） */
  static async getMaterials(): Promise<Map<number, MetaMaterial>> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.materials === undefined) {
      await cache.loadOnce('materials', WikiMetaService.loadMaterials);
    }
    return cache === WikiMetaService.cache() ? cache.materials ?? new Map<number, MetaMaterial>() : WikiMetaService.getMaterials();
  }

  private static async loadMaterials(cache: WikiMetadataCache): Promise<void> {
    try {
      const root = await WikiMetaService.readRawJson('material_meta.json', cache.locale) as Record<string, Object>;
      const map: Map<number, MetaMaterial> = new Map<number, MetaMaterial>();
      const keys = Object.keys(root);
      for (const key of keys) {
        const o: Record<string, Object> = root[key] as Record<string, Object>;
        const m: MetaMaterial = new MetaMaterial();
        m.n = String(o['n'] ?? '');
        m.canonicalName = String(o['canonicalName'] ?? m.n);
        m.i = String(o['i'] ?? '');
        m.r = Number(o['r'] ?? 0);
        m.d = WikiMetaService.cleanText(String(o['d'] ?? ''));
        m.e = WikiMetaService.cleanText(String(o['e'] ?? ''));
        map.set(Number(key), m);
      }
      cache.materials = map;
      Logger.info(TAG, `materials loaded: ${map.size}`);
    } catch (e) {
      Logger.warn(TAG, `load materials fail: ${(e as Error).message}`);
    }
  }

  /** Monster drops also include DisplayItem relic sets; keep these out of the material catalog. */
  static async getMonsterDrops(): Promise<Map<number, MetaMaterial>> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.monsterDrops === undefined) {
      await cache.loadOnce('monsterDrops', WikiMetaService.loadMonsterDrops);
    }
    if (cache !== WikiMetaService.cache()) { return WikiMetaService.getMonsterDrops(); }
    return cache.monsterDrops ?? new Map<number, MetaMaterial>(cache.materials);
  }

  private static async loadMonsterDrops(cache: WikiMetadataCache): Promise<void> {
    await WikiMetaService.getMaterials();
    if (cache !== WikiMetaService.cache() || cache.materials === undefined) { return; }
    const map: Map<number, MetaMaterial> = new Map<number, MetaMaterial>(cache.materials);
    try {
      const rows: Object[] = await WikiMetaService.readRawJson('monster_drop_meta.json', cache.locale) as Object[];
      const names: Map<number, string> = await LocalizedGameDataService.names('ReliquarySet.json', cache.locale);
      for (const raw of rows) {
        const row: Record<string, Object> = raw as Record<string, Object>;
        const id: number = Number(row['Id'] ?? 0);
        if (id <= 0 || map.has(id)) { continue; }
        const item: MetaMaterial = new MetaMaterial();
        item.canonicalName = String(row['Name'] ?? '');
        item.n = names.get(Number(row['SetId'] ?? 0)) ?? item.canonicalName;
        item.i = String(row['Icon'] ?? '');
        item.r = Number(row['RankLevel'] ?? 0);
        map.set(id, item);
      }
      cache.monsterDrops = map;
    } catch (error) {
      Logger.warn(TAG, `monster display items unavailable: ${(error as Error).message}`);
    }
  }

  /** 武器类型数字 → 中文 */
  static weaponTypeName(t: number): string {
    switch (t) {
      case 1: return '单手剑';
      case 11: return '双手剑';
      case 13: return '长柄武器';
      case 10: return '法器';
      case 12: return '弓';
      default: return `类型${t}`;
    }
  }

  static qualityName(quality: number): string {
    const names: string[] = ['', '一星', '二星', '三星', '四星', '五星'];
    return quality === 105 ? '限定五星' : names[quality] ?? '';
  }

  static associationName(association: number): string {
    return WikiMetaService.ASSOCIATIONS[association] ?? '';
  }

  static associationOptions(): string[] {
    return Array.from(new Set(WikiMetaService.ASSOCIATIONS.filter((name: string): boolean => name.length > 0)));
  }

  // ============ id → 图标名映射（祈愿/深渊等页面头像真图标）============


  /** 预载 id→icon 映射（轻量，页面 aboutToAppear 调用一次） */
  static async ensureIconMaps(): Promise<void> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.avatars !== undefined && cache.weapons !== undefined) { return; }
    await Promise.all([WikiMetaService.getAvatars(false), WikiMetaService.getWeapons()]);
    if (cache !== WikiMetaService.cache()) { await WikiMetaService.ensureIconMaps(); }
  }

  /** 角色 item_id(avatarId) → 头像图标名（未命中返回空）。
   *  兼容 item_id 风格（如 1015=七七）与 Enka avatarId 风格（10000035）：低位数字 id + 1e7 换算 */
  static iconOfAvatar(id: number): string {
    const avatars: Map<number, WikiAvatarMeta> = WikiMetaService.cache().avatarById;
    let n: string | undefined = avatars.get(id)?.icon;
    if (n === undefined && id > 0 && id < 1000000) {
      n = avatars.get(id + 10000000)?.icon;
    }
    if (n === undefined && id > 1000) {
      n = avatars.get(id - 10000000)?.icon;
    }
    return n !== undefined ? n : '';
  }

  /** 角色 item_id(avatarId) → 侧脸图标名（未命中返回空；幽境/剧诗最强一击等用） */
  static sideIconOfAvatar(id: number): string {
    const n: string | undefined = WikiMetaService.cache().avatarById.get(id)?.sideIcon;
    return n !== undefined ? n : '';
  }

  /** 角色 id → 名称（未命中返回空；剧期限定角色行用） */
  static nameOfAvatarId(id: number): string {
    return WikiMetaService.avatarOf(id)?.name ?? '';
  }

  static avatarOf(id: number): WikiAvatarMeta | undefined {
    return WikiMetaService.cache().avatarById.get(id);
  }

  /** 武器 item_id → 图标名（未命中返回空） */
  static iconOfWeapon(id: number): string {
    const n: string | undefined = WikiMetaService.cache().weaponById.get(id)?.icon;
    return n !== undefined ? n : '';
  }

  /** 角色中文名 → 头像图标名（未命中返回空；容忍全角空格/首尾空白） */
  /** 体型中文名（对齐 Windows BodyType 本地化：少年/少女/成女/成男/萝莉） */
  static bodyTypeName(body: number): string {
    if (body === 1) { return '少年'; }
    if (body === 2) { return '少女'; }
    if (body === 3) { return '成女'; }
    if (body === 4) { return '成男'; }
    if (body === 5) { return '萝莉'; }
    return '未知体型';
  }

  /** 皮肤立绘 CDN 图名：FrontIcon(UI_AvatarIcon_X) → Costume 类目 UI_Costume_X（对齐 Windows CostumeConverter） */
  static costumeArtName(frontIcon: string): string {
    if (frontIcon.startsWith('UI_AvatarIcon_')) {
      return `UI_Costume_${frontIcon.slice('UI_AvatarIcon_'.length)}`;
    }
    return '';
  }

  static iconOfAvatarName(name: string): string {
    if (name.length === 0) {
      return '';
    }
    let n: string | undefined = WikiMetaService.cache().avatarNameMap.get(name);
    if (n === undefined) {
      // 尝试去除空格（部分接口返回" 七七"或"七七 "）
      n = WikiMetaService.cache().avatarNameMap.get(name.trim());
      if (n === undefined) {
        const trimmed: string = name.replace(/\s+/g, '');
        for (const key of WikiMetaService.cache().avatarNameMap.keys()) {
          if (key.replace(/\s+/g, '') === trimmed) {
            n = WikiMetaService.cache().avatarNameMap.get(key);
            break;
          }
        }
      }
    }
    return n !== undefined ? n : '';
  }

  /** 武器中文名 → 图标名（未命中返回空） */
  static iconOfWeaponName(name: string): string {
    const n: string | undefined = WikiMetaService.cache().weaponNameMap.get(name);
    return n !== undefined ? n : '';
  }

  /** 角色名 → 名片大图名（NameCardPic，我的角色专属背景；未命中返回空） */
  static nameCardPicOf(avatarName: string): string {
    const n: string | undefined = WikiMetaService.cache().avatarNameCardPicMap.get(avatarName);
    return n !== undefined ? n : '';
  }

  /** 角色名 → 天赋/技能列表（我的角色详情天赋区用；未命中返回空数组） */
  static skillsOfAvatar(name: string): MetaSkill[] {
    return WikiMetaService.cache().avatarByName.get(name)?.skills ?? [];
  }

  /** 名片列表（懒加载 metadata/NameCard.json；description 经富文本清洗） */
  static async getNameCards(): Promise<NameCardMeta[]> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.nameCards === undefined) {
      await cache.loadOnce('nameCards', WikiMetaService.loadNameCards);
    }
    return cache === WikiMetaService.cache() ? cache.nameCards ?? [] : WikiMetaService.getNameCards();
  }

  private static async loadNameCards(cache: WikiMetadataCache): Promise<void> {
    try {
      const arr = await WikiMetaService.readRawJson('NameCard.json', cache.locale) as Object[];
      const list: NameCardMeta[] = [];
      for (const raw of arr) {
        const o: Record<string, Object> = raw as Record<string, Object>;
        const c: NameCardMeta = new NameCardMeta();
        c.name = String(o['Name'] ?? '');
        c.canonicalName = String(o['canonicalName'] ?? c.name);
        c.description = WikiMetaService.cleanText(String(o['Description'] ?? ''));
        c.icon = String(o['Icon'] ?? '');
        c.picture = String(o['Picture'] ?? '');
        list.push(c);
      }
      for (const card of list) {
        if (card.picture.length > 0) { cache.nameCardByPic.set(card.picture, card); }
      }
      cache.nameCards = list;
      Logger.info(TAG, `namecards loaded: ${list.length}`);
    } catch (e) {
      Logger.warn(TAG, `load namecards fail: ${(e as Error).message}`);
    }
  }

  /** 名片大图名 → 名片条目（名称/描述/图标；未命中返回 undefined） */
  static async getNameCardByPic(pic: string, icon: string = ''): Promise<NameCardMeta | undefined> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.nameCards === undefined) {
      await WikiMetaService.getNameCards();
    }
    if (cache !== WikiMetaService.cache()) { return WikiMetaService.getNameCardByPic(pic, icon); }
    const exact: NameCardMeta | undefined = cache.nameCardByPic.get(pic);
    if (exact !== undefined) { return !icon || exact.icon === icon ? exact : undefined; }
    if (!/^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(pic)) { return undefined; }
    const stem: string = pic.substring(0, pic.length - 2);
    const banner: NameCardMeta | undefined = cache.nameCardByPic.get(stem + '_Alpha');
    const expected: string = icon || stem.replace('UI_NameCardPic_', 'UI_NameCardIcon_');
    return banner?.icon === expected ? banner : undefined;
  }

  /** 祈愿卡池期次列表（懒加载 metadata/GachaEvent.json，按开始时间升序） */
  static async getGachaEvents(): Promise<GachaEventMeta[]> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.gachaEvents === undefined) {
      await cache.loadOnce('gachaEvents', WikiMetaService.loadGachaEvents);
    }
    return cache === WikiMetaService.cache() ? cache.gachaEvents ?? [] : WikiMetaService.getGachaEvents();
  }

  private static async loadGachaEvents(cache: WikiMetadataCache): Promise<void> {
    try {
      const arr = await WikiMetaService.readRawJson('GachaEvent.json', cache.locale) as Object[];
      const list: GachaEventMeta[] = [];
      for (const raw of arr) {
        const o: Record<string, Object> = raw as Record<string, Object>;
        const e: GachaEventMeta = new GachaEventMeta();
        e.name = String(o['Name'] ?? '');
        e.canonicalName = String(o['canonicalName'] ?? e.name);
        e.version = String(o['Version'] ?? '');
        e.order = Number(o['Order'] ?? 0);
        // ISO8601 含时区（+08:00），Date.parse 直接解析
        e.from = Date.parse(String(o['From'] ?? ''));
        e.to = Date.parse(String(o['To'] ?? ''));
        e.type = Number(o['Type'] ?? 0);
        e.banner = String(o['Banner'] ?? '');
        const upsO = (o['UpOrangeList'] as Object[]) ?? [];
        for (const id of upsO) {
          e.upOrange.push(Number(id));
        }
        const upsP = (o['UpPurpleList'] as Object[]) ?? [];
        for (const id of upsP) {
          e.upPurple.push(Number(id));
        }
        if (e.from > 0 && e.to > 0) {
          list.push(e);
        }
      }
      list.sort((a: GachaEventMeta, b: GachaEventMeta) => a.from - b.from);
      // A transient empty resource must not poison later manual retries for this locale.
      if (list.length > 0) { cache.gachaEvents = list; }
      Logger.info(TAG, `gacha events loaded: ${list.length}`);
    } catch (e) {
      Logger.warn(TAG, `load gacha events fail: ${(e as Error).message}`);
    }
  }

  /** 千星奇域专属物品映射（懒加载 metadata/BeyondItem.json；祈愿颂愿模式渲染前调用） */
  static async ensureBeyondItemMaps(): Promise<void> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (!cache.beyondLoaded) { await cache.loadOnce('beyond', WikiMetaService.loadBeyondItems); }
    if (cache !== WikiMetaService.cache()) { await WikiMetaService.ensureBeyondItemMaps(); }
  }

  private static async loadBeyondItems(cache: WikiMetadataCache): Promise<void> {
    try {
      const arr = await WikiMetaService.readRawJson('BeyondItem.json', cache.locale) as Object[];
      const list: BeyondItemMeta[] = [];
      for (const raw of arr) {
        const o: Record<string, Object> = raw as Record<string, Object>;
        const b: BeyondItemMeta = new BeyondItemMeta();
        b.id = Number(o['Id'] ?? 0);
        b.name = String(o['Name'] ?? '');
        b.canonicalName = String(o['canonicalName'] ?? b.name);
        b.icon = String(o['Icon'] ?? '');
        b.type = Number(o['Type'] ?? 0);
        b.rank = Number(o['RankLevel'] ?? 0);
        if (b.id <= 0 || b.name.length === 0 || b.icon.length === 0) {
          continue;
        }
        list.push(b);
      }
      for (const item of list) {
        cache.beyondById.set(item.id, item);
        for (const name of [item.name, item.canonicalName]) {
          cache.beyondIconByName.set(name, item.icon);
          if (!cache.beyondDisplayName.has(name)) { cache.beyondDisplayName.set(name, item.name); }
        }
      }
      cache.beyondLoaded = true;
      Logger.info(TAG, `beyond items loaded: ${list.length}`);
    } catch (e) {
      Logger.warn(TAG, `load beyond items fail: ${(e as Error).message}`);
    }
  }

  /** 千星奇域专属物品名 → 图标名（未命中返回空；与角色/武器名空间互斥） */
  static iconOfBeyondName(name: string): string {
    if (name.length === 0) {
      return '';
    }
    let n: string | undefined = WikiMetaService.cache().beyondIconByName.get(name);
    if (n === undefined && name.trim() !== name) {
      n = WikiMetaService.cache().beyondIconByName.get(name.trim());
    }
    return n !== undefined ? n : '';
  }

  /** 千星奇域专属物品 id → 名称（未命中返回空） */
  static nameOfBeyondId(id: number): string {
    const n: string | undefined = WikiMetaService.cache().beyondById.get(id)?.name;
    return n !== undefined ? n : '';
  }

  /** 千星奇域专属物品 id → 图标名（未命中返回空） */
  static iconOfBeyondId(id: number): string {
    const n: string | undefined = WikiMetaService.cache().beyondById.get(id)?.icon;
    return n !== undefined ? n : '';
  }

  /** 怪物中文名 → MonsterIcon 图标名（未命中返回空；剧诗/幽境敌人头像用） */
  static iconOfMonsterName(name: string): string {
    const n: string | undefined = WikiMetaService.cache().monsterNameMap.get(name);
    if (n !== undefined) {
      return n;
    }
    // API 名可能带词缀后缀或截断：前缀互含兜底
    let found: string = '';
    WikiMetaService.cache().monsterNameMap.forEach((icon: string, key: string) => {
      if (found.length === 0 && name.length > 0 && (key.startsWith(name) || name.startsWith(key))) {
        found = icon;
      }
    });
    return found;
  }

  /** 武器 id → 武器名（我的角色武器行显示；未命中返回空） */
  static nameOfWeapon(id: number): string {
    return WikiMetaService.weaponOf(id)?.name ?? '';
  }

  static weaponOf(id: number): WikiWeaponMeta | undefined {
    return WikiMetaService.cache().weaponById.get(id);
  }

  /** Display projection for saved CN wish records. Never change GachaItem.name or its export shape. */
  static displayNameOfItem(id: number, originalName: string, itemType: string): string {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    const beyond: string | undefined = cache.beyondById.get(id)?.name;
    if (beyond !== undefined) { return beyond; }
    if (id > 0) {
      return cache.weaponById.get(id)?.name ?? cache.avatarById.get(id)?.name ?? originalName;
    }
    const weapon: WikiWeaponMeta | undefined = cache.weaponByName.get(originalName);
    const avatar: WikiAvatarMeta | undefined = cache.avatarByName.get(originalName);
    if (itemType === '武器') {
      if (weapon !== undefined) { return weapon.name; }
    }
    if (avatar !== undefined) { return avatar.name; }
    if (weapon !== undefined) { return weapon.name; }
    return cache.beyondDisplayName.get(originalName) ?? originalName;
  }

  /**
   * 抽卡记录条目 → 图标名（角色走 AvatarIcon、武器走 EquipIcon、千星奇域专属物品走 BeyondItemIcon）。
   * 颂愿记录 item_type 服务端不固定（对齐 Windows：不按 item_type 判定专属物品），
   * 名称未命中角色/武器映射时按专属物品映射兜底；未命中返回空。
   */
  static iconOfItemName(name: string, itemType: string): string {
    if (itemType === '武器') {
      const w: string | undefined = WikiMetaService.cache().weaponNameMap.get(name);
      if (w !== undefined) {
        return w;
      }
      return WikiMetaService.iconOfBeyondName(name);
    }
    const a: string | undefined = WikiMetaService.cache().avatarNameMap.get(name);
    if (a !== undefined) {
      return a;
    }
    return WikiMetaService.iconOfBeyondName(name);
  }

  /** 抽卡记录条目 → MetaIcon 类目（与 iconOfItemName 同一判定链；未命中按常规类目兜底占位） */
  static categoryOfItemName(name: string, itemType: string): string {
    if (itemType === '武器') {
      const w: string | undefined = WikiMetaService.cache().weaponNameMap.get(name);
      if (w !== undefined) {
        return 'EquipIcon';
      }
      return WikiMetaService.iconOfBeyondName(name).length > 0 ? 'BeyondItemIcon' : 'EquipIcon';
    }
    const a: string | undefined = WikiMetaService.cache().avatarNameMap.get(name);
    if (a !== undefined) {
      return 'AvatarIcon';
    }
    return WikiMetaService.iconOfBeyondName(name).length > 0 ? 'BeyondItemIcon' : 'AvatarIcon';
  }

  /** 元素英文 → 中文 */
  static elementName(e: string): string {
    // 大小写归一（元数据与 API 大小写可能不一致）
    const key: string = e.length > 0 ? e.charAt(0).toUpperCase() + e.slice(1).toLowerCase() : e;
    switch (key) {
      case 'Pyro': return '火';
      case 'Hydro': return '水';
      case 'Anemo': return '风';
      case 'Electro': return '雷';
      case 'Dendro': return '草';
      case 'Cryo': return '冰';
      case 'Geo': return '岩';
      default: return e;
    }
  }

  /** 幻想真境剧诗期次元数据（懒加载 metadata/RoleCombatSchedule.json，按 Id 匹配 API scheduleId） */
  static async getRoleCombatSchedules(): Promise<RoleCombatScheduleMeta[]> {
    const cache: WikiMetadataCache = WikiMetaService.cache();
    if (cache.roleCombatSchedules === undefined) {
      await cache.loadOnce('roleCombatSchedules', WikiMetaService.loadRoleCombatSchedules);
    }
    return cache === WikiMetaService.cache() ? cache.roleCombatSchedules ?? [] : WikiMetaService.getRoleCombatSchedules();
  }

  private static async loadRoleCombatSchedules(cache: WikiMetadataCache): Promise<void> {
    try {
      const arr = await WikiMetaService.readRawJson('RoleCombatSchedule.json', cache.locale) as Object[];
      const list: RoleCombatScheduleMeta[] = [];
      for (const raw of arr) {
        const o: Record<string, Object> = raw as Record<string, Object>;
        const m: RoleCombatScheduleMeta = new RoleCombatScheduleMeta();
        m.id = Number(o['Id'] ?? 0);
        m.begin = Date.parse(String(o['Begin'] ?? ''));
        m.end = Date.parse(String(o['End'] ?? ''));
        const els = (o['Elements'] as Object[]) ?? [];
        for (const e of els) {
          m.elements.push(Number(e));
        }
        const sp = (o['SpecialAvatars'] as Object[]) ?? [];
        for (const e of sp) {
          m.specialAvatars.push(Number(e));
        }
        const ini = (o['InitialAvatars'] as Object[]) ?? [];
        for (const e of ini) {
          m.initialAvatars.push(Number(e));
        }
        list.push(m);
      }
      cache.roleCombatSchedules = list;
      Logger.info(TAG, `role combat schedules loaded: ${list.length}`);
    } catch (e) {
      Logger.warn(TAG, `load role combat schedules fail: ${(e as Error).message}`);
    }
  }

  /** 剧期限定元素数字 → 元素中文名（对齐 Windows ElementType 枚举） */
  static elementNameById(n: number): string {
    switch (n) {
      case 1: return '火';
      case 2: return '水';
      case 3: return '草';
      case 4: return '雷';
      case 5: return '冰';
      case 7: return '风';
      case 8: return '岩';
      default: return `${n}`;
    }
  }

  /** 剧期限定元素数字 → IconElement 图标名（rawfile/icons/IconElement） */
  static elementIconById(n: number): string {
    switch (n) {
      case 1: return 'UI_Icon_Element_Pyro';
      case 2: return 'UI_Icon_Element_Hydro';
      case 3: return 'UI_Icon_Element_Dendro';
      case 4: return 'UI_Icon_Element_Electro';
      case 5: return 'UI_Icon_Element_Cryo';
      case 7: return 'UI_Icon_Element_Anemo';
      case 8: return 'UI_Icon_Element_Geo';
      default: return '';
    }
  }
}
