import { DetailedWeapon } from '../model/CharacterData';
import { PromoteState } from '../model/PromoteState';
import { BaseValueService, WeaponBaseValues } from './BaseValueService';
import { WikiMetaService, WikiWeaponMeta } from './WikiMetaService';

/** A display copy. A value supplied by the roster always takes precedence over a curve. */
export class CharacterWeaponDisplay {
  id: number = 0;
  name: string = '';
  icon: string = '';
  level: number = 0;
  rarity: number = 0;
  ascension: number = -1;
  refinement: number = 0;
  mainType: string = '';
  mainValue: string = '';
  mainCalculated: boolean = false;
  subType: string = '';
  subValue: string = '';
  subCalculated: boolean = false;
  affixName: string = '';
  affixText: string = '';

  constructor(weapon?: DetailedWeapon) {
    if (weapon === undefined || weapon.equipmentState !== 'equipped' || weapon.id <= 0) { return; }
    this.id = weapon.id;
    this.name = weapon.name;
    this.level = weapon.level;
    this.rarity = weapon.rarity;
    if (PromoteState.validWeapon(weapon.level, weapon.promoteLevel, weapon.rarity)) {
      this.ascension = weapon.promoteLevel;
    }
    if (Number.isInteger(weapon.affixLevel) && weapon.affixLevel >= 1 && weapon.affixLevel <= 5) {
      this.refinement = weapon.affixLevel;
    }
    this.mainType = weapon.mainProperty.propertyType;
    this.mainValue = weapon.mainProperty.value;
    this.subType = weapon.subProperty.propertyType;
    this.subValue = weapon.subProperty.value;
  }
}

/** Share a single table read across a sheet or a sorted batch of exported characters. */
export class CharacterWeaponService {
  private weapons: Promise<WikiWeaponMeta[]> | undefined = undefined;

  private weaponTable(): Promise<WikiWeaponMeta[]> {
    if (this.weapons === undefined) { this.weapons = WikiMetaService.getWeapons(); }
    return this.weapons;
  }

  /** The game record accepts numeric IDs or symbols. Localized labels cannot identify a property. */
  private static secondaryMatches(recorded: string, id: number): boolean {
    if (!recorded || recorded === String(id)) { return true; }
    switch (id) {
      case 3: return recorded === 'FIGHT_PROP_HP_PERCENT';
      case 6: return recorded === 'FIGHT_PROP_ATTACK_PERCENT';
      case 9: return recorded === 'FIGHT_PROP_DEFENSE_PERCENT';
      case 20: return recorded === 'FIGHT_PROP_CRITICAL';
      case 22: return recorded === 'FIGHT_PROP_CRITICAL_HURT';
      case 23: return recorded === 'FIGHT_PROP_CHARGE_EFFICIENCY';
      case 28: return recorded === 'FIGHT_PROP_ELEMENT_MASTERY';
      case 30: return recorded === 'FIGHT_PROP_PHYSICAL_ADD_HURT';
      default: return false;
    }
  }

  async resolve(weapon: DetailedWeapon, current: () => boolean): Promise<CharacterWeaponDisplay> {
    const next: CharacterWeaponDisplay = new CharacterWeaponDisplay(weapon);
    if (!next.id || !current()) { return next; }
    try {
      await this.weaponTable();
      if (!current()) { return next; }
      const meta: WikiWeaponMeta | undefined = WikiMetaService.weaponOf(next.id);
      if (meta === undefined || meta.id !== next.id) { return next; }
      next.name = meta.name || next.name;
      next.icon = meta.icon;
      next.affixName = meta.affixName;
      if (next.refinement > 0) { next.affixText = meta.affixDesc[next.refinement - 1] ?? ''; }
      await this.fillMissingStats(next, meta);
    } catch (_) {
      // A missing table must not discard the recorded values or fabricate an ascension.
    }
    return next;
  }

  private async fillMissingStats(row: CharacterWeaponDisplay, meta: WikiWeaponMeta): Promise<void> {
    const main: boolean = !row.mainValue && (!row.mainType || row.mainType === '4' || row.mainType === 'FIGHT_PROP_BASE_ATTACK');
    const secondary: number = meta.secondaryProperty;
    const sub: boolean = !row.subValue && secondary > 0 &&
      CharacterWeaponService.secondaryMatches(row.subType, secondary);
    if ((!main && !sub) || !meta.growCurves.length || meta.rankLevel <= 0 ||
      (row.rarity > 0 && row.rarity !== meta.rankLevel) ||
      !PromoteState.validWeapon(row.level, row.ascension, meta.rankLevel)) { return; }
    const cap: number = BaseValueService.weaponMaxLevel(meta.rankLevel);
    // At 20/40/50/60/70/80, the same level is legal on both sides of ascension.
    const promoted: boolean = BaseValueService.promoteLevel(row.level, cap, false) !== row.ascension;
    if (BaseValueService.promoteLevel(row.level, cap, promoted) !== row.ascension) { return; }
    const values: WeaponBaseValues = await BaseValueService.weaponBaseValues(meta.growCurves, meta.promoteId,
      cap, row.level, promoted);
    if (main && Number.isFinite(values.attack) && values.attack > 0) {
      row.mainType = '4';
      row.mainValue = String(values.attack);
      row.mainCalculated = true;
    }
    // BaseValueService returns a formatted secondary line. The sheet localizes the property separately.
    const prefix: string = BaseValueService.fightPropName(secondary) + ' ';
    if (sub && values.secondary.startsWith(prefix)) {
      const amount: string = values.secondary.substring(prefix.length);
      if (Number.parseFloat(amount) > 0) {
        row.subType = String(secondary);
        row.subValue = amount;
        row.subCalculated = true;
      }
    }
  }
}
