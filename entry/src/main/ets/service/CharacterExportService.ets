/** Character text export shares exact identity/base+extra semantics with the character page. */
import { CharacterDetail, Reliquary } from '../model/CharacterData';
import { WikiAvatarMeta, WikiMetaService } from './WikiMetaService';
import { CharacterRelicNames } from './CharacterRelicDisplay';
import { SkillLevelLabels, SkillLevelService } from './SkillLevelService';
import { CharacterWeaponDisplay, CharacterWeaponService } from './CharacterWeaponService';
import { ReliquaryScore } from '../common/ReliquaryScore';
import { PromoteState } from '../model/PromoteState';

type CharacterPropertyLabel = (type: string, relic: boolean) => string;

export class CharacterExportLabels extends SkillLevelLabels {
  friendship: string = '好感度';
  weapon: string = '武器：';
  unequipped: string = '未装备';
  unknownEquipment: string = '装备信息未知';
  main: string = '主属性';
  secondary: string = '副属性';
  calculated: string = '按本地成长曲线计算';
  ascension: (stage: number) => string = (stage: number): string => PromoteState.label(stage);
  score: (amount: string) => string = (amount: string): string => `评分: ${amount} 分`;
}

/** One operation owns the metadata read, score settings and captured roster, up to the clipboard write. */
export class CharacterExportService {
  readonly current: () => boolean;
  private readonly weights: (id: number) => number[] | undefined;

  constructor(current: () => boolean, weights: (id: number) => number[] | undefined) {
    this.current = current;
    this.weights = weights;
  }

  async text(details: CharacterDetail[], propLabelFn: CharacterPropertyLabel, labels: CharacterExportLabels): Promise<string> {
    if (details.length === 0 || !this.current()) { return ''; }
    await WikiMetaService.getAvatars(false).catch((): WikiAvatarMeta[] => []);
    if (!this.current()) { return ''; }
    const relics: CharacterRelicNames = new CharacterRelicNames();
    if (details.some((row: CharacterDetail): boolean => row.reliquaries.length > 0)) {
      await relics.load(this.current);
    }
    const weapons: CharacterWeaponService = new CharacterWeaponService();
    const texts: string[] = [];
    const names: Map<string, string> = new Map<string, string>();
    const label = (type: string, relic: boolean): string => {
      const key: string = `${relic}:${type}`;
      let name: string | undefined = names.get(key);
      if (name === undefined) { name = propLabelFn(type, relic); names.set(key, name); }
      return name;
    };
    for (const detail of details) {
      if (texts.length > 0 && texts.length % 16 === 0) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
      }
      if (!this.current()) { return ''; }
      const weapon: CharacterWeaponDisplay = await weapons.resolve(detail.weapon, this.current);
      if (!this.current()) { return ''; }
      texts.push(CharacterExportService.buildExportText(detail, label, this.weights(detail.id), labels, weapon, relics));
    }
    return texts.join('\n\n');
  }

  /**
   * 生成角色导出文本。
   * 属性名复用页面的本地化标签，区分面板属性与圣遗物词条。
   */
  static buildExportText(d: CharacterDetail, propLabelFn: CharacterPropertyLabel, weights?: number[],
    labels: CharacterExportLabels = new CharacterExportLabels(),
    weapon: CharacterWeaponDisplay = new CharacterWeaponDisplay(d.weapon), relicNames?: CharacterRelicNames): string {
    const lines: string[] = [];
    lines.push('// =====================');
    // Windows: // {Name} [{Level}, ☆{Quality}, C{已激活命座数}] [{技能等级, ...}]
    const avatar: WikiAvatarMeta | undefined = WikiMetaService.avatarOf(d.id);
    // Named travelers and custom names must not be overwritten by a generic catalog label.
    const display: string = avatar?.id === d.id && (!d.name || d.name === avatar.canonicalName) ?
      avatar.name || d.name : d.name;
    let head: string = `// ${display || '#' + d.id} [Lv.${d.level}, ☆${d.rarity}, C${d.activedConstellationNum >= 0 ? d.activedConstellationNum : '?'}, ${labels.friendship} ${d.fetter}]`;
    const skillText: string = SkillLevelService.formatDetail(d, labels);
    if (skillText.length > 0) {
      head += ` [${skillText}]`;
    }
    lines.push(head);
    if (weapon.id > 0) {
      lines.push('');
      lines.push('// ---------------------');
      const name: string = weapon.name || WikiMetaService.nameOfWeapon(weapon.id) || `#${weapon.id}`;
      lines.push(`// ${name} [Lv.${weapon.level || '?'}, ☆${weapon.rarity || '?'}, ❖${weapon.refinement || '?'}, ${labels.ascension(weapon.ascension)}]`);
      if (weapon.mainValue) {
        const main: string = weapon.mainType ? propLabelFn(weapon.mainType, false) : labels.main;
        lines.push(`// [${main}: ${weapon.mainValue}]${weapon.mainCalculated ? ' · ' + labels.calculated : ''}`);
      }
      if (weapon.subValue) {
        const sub: string = weapon.subType ? propLabelFn(weapon.subType, false) : labels.secondary;
        lines.push(`// [${sub}: ${weapon.subValue}]${weapon.subCalculated ? ' · ' + labels.calculated : ''}`);
      }
    } else {
      const state: string = d.weapon.equipmentState === 'unequipped' ? labels.unequipped : labels.unknownEquipment;
      lines.push(`// ${labels.weapon}${state}`);
    }
    if (d.selectedProperties.length > 0) {
      lines.push('');
      lines.push('// ---------------------');
      // Windows: // [属性名: 值 + 强化值]（逐行）
      for (const p of d.selectedProperties) {
        lines.push(`// [${propLabelFn(p.propertyType, false)}: ${p.displayValue}${p.displayAddition}]`);
      }
    }
    if (d.reliquaries.length > 0) {
      lines.push('');
      lines.push('// ---------------------');
      // Windows: // {部位emoji} {主词条名}: {值} [☆{品质} {等级} {套装名}] 评分: {分数}（+空行）
      //           // [副词条: 值 ❶][...]（次数含初始词条）
      for (const r of d.reliquaries) {
        lines.push('');
        const score: string = ReliquaryScore.forCharacter(r, d, weights).toFixed(1);
        const set: string = relicNames?.label(r) || r.setName || r.name;
        lines.push(`// ${CharacterExportService.posEmoji(r.pos)} ${propLabelFn(r.mainProperty.propertyType, true)}: ${r.mainProperty.value} [☆${r.rarity} +${r.level} ${set}] ${labels.score(score)}`);
        lines.push(`// ${CharacterExportService.formatSubProperties(r, propLabelFn)}`);
      }
    }
    lines.push('// =====================');
    return lines.join('\n');
  }

  /** 圣遗物部位 emoji（对齐 Windows ReliquaryEmoji：花/羽/沙/杯/冠） */
  private static posEmoji(pos: number): string {
    switch (pos) {
      case 1:
        return '🌷';
      case 2:
        return '🪶';
      case 3:
        return '⏳';
      case 4:
        return '🍷';
      case 5:
        return '👑';
      default:
        return '';
    }
  }

  /** 保留战绩中的数值和符号，Windows 的 ❶ 表示仅有初始词条。 */
  private static formatSubProperties(r: Reliquary, propLabelFn: CharacterPropertyLabel): string {
    let s: string = '';
    for (const sp of r.subProperties) {
      const rolls: string = sp.rollCount > 0 ? ` ${String.fromCharCode(0x2775 + sp.rollCount)}` : '';
      s += `[${propLabelFn(sp.propertyType, true)}: ${sp.value}${rolls}]`;
    }
    return s;
  }

}
