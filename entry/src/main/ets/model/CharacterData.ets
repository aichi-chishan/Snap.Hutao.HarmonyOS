/**
 * CharacterData.ets
 * 角色资料数据模型（对齐米哈游 character/list + character/detail 接口字段）。
 */

/** 角色武器（列表） */
export class ListWeapon {
  id: number = 0;
  type: number = 0;
  rarity: number = 0;
  level: number = 0;
  affixLevel: number = 0;
}

/** 角色列表项 */
export class CharacterListItem {
  id: number = 0;
  name: string = '';
  element: string = '';
  fetter: number = 0;
  level: number = 0;
  rarity: number = 0;
  weaponType: number = 0;
  activedConstellationNum: number = -1;
  /** 官方头像 URL（character/list avatar_icon 字段，米哈游 CDN） */
  icon: string = '';
  weapon: ListWeapon = new ListWeapon();
}

/** 圣遗物属性 */
export class RelicProperty {
  propertyType: string = '';
  value: string = '';
  /** 战绩 times 只计强化，-1 表示没有可靠的次数。 */
  times: number = -1;

  /** 角色页与导出均包含初始词条，未知时不显示次数。 */
  get rollCount(): number {
    return this.times < 0 ? 0 : this.times + 1;
  }
}

/** 圣遗物 */
export class Reliquary {
  id: number = 0;
  name: string = '';
  icon: string = '';
  pos: number = 0;
  rarity: number = 0;
  level: number = 0;
  posName: string = '';
  setId: number = 0;
  setName: string = '';
  mainProperty: RelicProperty = new RelicProperty();
  subProperties: RelicProperty[] = [];
}

/** 命座 */
export class Constellation {
  id: number = 0;
  name: string = '';
  icon: string = '';
  effect: string = '';
  isActived: boolean = false;
  activationKnown: boolean = false;
  pos: number = 0;
}

/** 面板属性 */
export class BaseProperty {
  propertyType: string = '';
  base: string = '';
  add: string = '';
  final: string = '';

  /** 战绩优先显示基础值和加成。仅有总值的旧快照不能再叠加一次加成。 */
  get displayValue(): string {
    return this.base || this.final || '—';
  }

  get displayAddition(): string {
    if (!this.add || (!this.base && this.final)) { return ''; }
    const signed: boolean = this.add.startsWith('+') || this.add.startsWith('-');
    const amount: string = signed ? this.add.substring(1).trim() : this.add;
    if (!amount) { return ''; }
    return (this.add.startsWith('-') ? ' - ' : ' + ') + amount;
  }
}

/** 推荐圣遗物属性（API recommend_relic_property） */
export class RecommendRelic {
  sandMainProperties: string[] = [];
  gobletMainProperties: string[] = [];
  circletMainProperties: string[] = [];
  /** 推荐词条（FightProperty 名） */
  subProperties: string[] = [];
  /** 能量类型（NONE/MAVUIKA/SKIRK，用于充能权重） */
  energyType: string = '';
}

/** 技能等级（character/detail 的 skills 数组项，对齐 Windows GameRecord Avatar.Skill：
 *  skill_type 1=战斗天赋（普攻/战技/爆发） 2=固有天赋；固有天赋不升级，level 恒为 0） */
export class AvatarSkill {
  skillId: number = 0;
  skillType: number = 0;
  level: number = 0;
}

/** 角色详情 */
export class CharacterDetail {
  /** 0 means the source has not provided a depot identity. */
  skillDepotId: number = 0;
  id: number = 0;
  name: string = '';
  element: string = '';
  level: number = 0;
  rarity: number = 0;
  fetter: number = 0;
  activedConstellationNum: number = -1;
  /** 官方头像 URL（detail 接口 avatar_icon 字段） */
  icon: string = '';
  weapon: DetailedWeapon = new DetailedWeapon();
  reliquaries: Reliquary[] = [];
  constellations: Constellation[] = [];
  selectedProperties: BaseProperty[] = [];
  /** 技能等级（detail 接口 skills 数组；战斗天赋 A/E/Q 有等级，固有天赋恒 0） */
  skills: AvatarSkill[] = [];
  promoteLevel: number = -1;
  /** 推荐圣遗物词条（Window 评分权重依据） */
  recommend: RecommendRelic = new RecommendRelic();
}

/** 详情武器 */
export class DetailedWeapon {
  /** Missing weapon payload differs from explicitly unequipped. */
  equipmentState: string = 'unknown';
  name: string = '';
  mainProperty: RelicProperty = new RelicProperty();
  subProperty: RelicProperty = new RelicProperty();
  id: number = 0;
  type: number = 0;
  rarity: number = 0;
  level: number = 0;
  affixLevel: number = 0;
  promoteLevel: number = -1;
}

/** 头像 URL（Enka 公开源，非胡桃云；规则 UI_AvatarIcon_{id}.png） */
export function avatarIconUrl(avatarId: number): string {
  return `https://enka.network/ui/UI_AvatarIcon_${avatarId}.png`;
}

/** 圆形头像 URL */
export function avatarCircleUrl(avatarId: number): string {
  return `https://enka.network/ui/UI_AvatarIconCircle_${avatarId}.png`;
}

/** 元素中文名 */
export function elementName(element: string): string {
  switch (element) {
    case 'Pyro': return '火';
    case 'Hydro': return '水';
    case 'Dendro': return '草';
    case 'Electro': return '雷';
    case 'Cryo': return '冰';
    case 'Anemo': return '风';
    case 'Geo': return '岩';
    default: return element;
  }
}

/** 元素 emoji */
export function elementIcon(element: string): string {
  switch (element) {
    case 'Pyro': return '🔥';
    case 'Hydro': return '💧';
    case 'Dendro': return '🌿';
    case 'Electro': return '⚡';
    case 'Cryo': return '❄';
    case 'Anemo': return '🌪';
    case 'Geo': return '⛰';
    default: return '❓';
  }
}
