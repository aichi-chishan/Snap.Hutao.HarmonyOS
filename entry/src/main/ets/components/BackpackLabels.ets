import { BackpackCategory, BackpackFilterChoice, BackpackFilterKind, BackpackItem } from '../model/BackpackData';
import { BackpackScoreProfile, BackpackScoreResult } from '../model/BackpackScore';
import { WikiLabel } from './WikiDisplay';

/** Translate only the presentation. Filter codes, material classification and UIIF fields stay language-independent. */
export class BackpackLabels {
  static presetName(preset: number): Resource {
    switch (preset) {
      case 0: return $r('app.string.bag_score_general');
      case 1: return $r('app.string.bag_score_attack');
      case 2: return $r('app.string.bag_score_health');
      case 3: return $r('app.string.bag_score_defense');
      case 4: return $r('app.string.bag_score_mastery');
      default: return $r('app.string.bag_score_custom');
    }
  }

  static profileName(profile: BackpackScoreProfile): ResourceStr {
    return profile.name || BackpackLabels.presetName(profile.preset);
  }

  static scoreName(score: BackpackScoreResult): ResourceStr {
    return score.displayPreset >= 0 ? BackpackLabels.presetName(score.displayPreset) : score.profileName;
  }

  static scoreSummary(score: BackpackScoreResult): Resource {
    if (score.available) { return $r('app.string.bag_score_points', score.value.toFixed(1)); }
    if (score.unknownIds.length > 0) { return $r('app.string.bag_score_unknown', score.unknownIds.join(', ')); }
    return $r('app.string.bag_score_missing');
  }

  /** Defined substats already carry FightProperty values. Rolled affix IDs belong to a different table. */
  static definedProperties(ids: number[]): number[] {
    return Array.from(new Set<number>(ids));
  }

  static percentWeight(property: number): boolean {
    return property === 3 || property === 6 || property === 9;
  }

  static refinements(item: BackpackItem): ResourceStr {
    const ranks: string[] = [];
    item.affixMap.forEach((index: number, id: number): void => { ranks.push(`#${id} → ${index + 1}`); });
    if (ranks.length > 0) { return ranks.join(', '); }
    return item.refinementRank !== undefined ? String(item.refinementRank + 1) : $r('app.string.bag_score_not_provided');
  }

  static subStat(property: number): ResourceStr {
    return BackpackLabels.subStatResource(property) ?? `#${property}`;
  }

  static subStatResource(property: number): Resource | undefined {
    switch (property) {
      case 1:
      case 2:
      case 3: return $r('app.string.ui_stat_hp');
      case 4:
      case 5:
      case 6: return $r('app.string.ui_stat_atk');
      case 7:
      case 8:
      case 9: return $r('app.string.ui_stat_def');
      case 11: return $r('app.string.ui_stat_movement_speed');
      case 20: return $r('app.string.ui_stat_cr');
      case 22: return $r('app.string.ui_stat_c_dmg');
      case 23: return $r('app.string.ui_stat_ce');
      case 24: return $r('app.string.bag_stat_damage_bonus');
      case 25: return $r('app.string.bag_stat_resistance_bonus');
      case 26: return $r('app.string.ui_stat_hb');
      case 27: return $r('app.string.ui_stat_hdb');
      case 28: return $r('app.string.ui_stat_em');
      case 29: return $r('app.string.ui_stat_res_physical');
      case 30: return $r('app.string.ui_stat_db_physical');
      case 40: return $r('app.string.ui_stat_db_fire');
      case 41: return $r('app.string.ui_stat_db_elec');
      case 42: return $r('app.string.ui_stat_db_water');
      case 43: return $r('app.string.ui_stat_db_grass');
      case 44: return $r('app.string.ui_stat_db_wind');
      case 45: return $r('app.string.ui_stat_db_rock');
      case 46: return $r('app.string.ui_stat_db_ice');
      case 50: return $r('app.string.ui_stat_res_fire');
      case 51: return $r('app.string.ui_stat_res_elec');
      case 52: return $r('app.string.ui_stat_res_water');
      case 53: return $r('app.string.ui_stat_res_grass');
      case 54: return $r('app.string.ui_stat_res_wind');
      case 55: return $r('app.string.ui_stat_res_rock');
      case 56: return $r('app.string.ui_stat_res_ice');
      case 80: return $r('app.string.ui_stat_skill_cd_reduce');
      case 81: return $r('app.string.ui_stat_shield_strength');
      default: return undefined;
    }
  }

  static category(id: number): Resource {
    switch (id) {
      case -1: return $r('app.string.ach_all_categories');
      case BackpackCategory.Weapon: return $r('app.string.ui_backpack_category_weapon');
      case BackpackCategory.Reliquary: return $r('app.string.ui_backpack_category_reliquary');
      case BackpackCategory.UpgradeItem: return $r('app.string.bag_upgrade');
      case BackpackCategory.Food: return $r('app.string.bag_food');
      case BackpackCategory.Material: return $r('app.string.bag_material');
      case BackpackCategory.Gadget: return $r('app.string.bag_gadget');
      case BackpackCategory.Quest: return $r('app.string.bag_quest');
      case BackpackCategory.PreciousItem: return $r('app.string.bag_precious');
      case BackpackCategory.Furniture: return $r('app.string.bag_furniture');
      default: return $r('app.string.bag_uncategorized');
    }
  }

  static sort(key: string): ResourceStr {
    switch (key) {
      case 'id': return $r('app.string.bag_item_id');
      case 'rarity': return $r('app.string.ui_backpack_sort_quality');
      case 'level': return $r('app.string.ui_base_value_slider_level');
      case 'count': return $r('app.string.ui_backpack_sort_count');
      case 'name': return $r('app.string.bag_name');
      case 'refinement': return $r('app.string.wiki_refinement');
      case 'weaponType': return $r('app.string.wiki_weapon_type');
      case 'lock': return $r('app.string.bag_lock');
      case 'score': return $r('app.string.bag_score');
      case 'equipType': return $r('app.string.bag_equip_type');
      case 'set': return $r('app.string.bag_set_name');
      case 'mark': return $r('app.string.bag_mark');
      default: return key;
    }
  }

  static choice(choice: BackpackFilterChoice): ResourceStr {
    const code: number = choice.code;
    let labels: Resource[] = [];
    let first: number = 0;
    switch (choice.kind) {
      case BackpackFilterKind.Rarity:
        first = 1;
        labels = [$r('app.string.ui_model_intrinsic_item_quality_white'), $r('app.string.ui_model_intrinsic_item_quality_green'),
          $r('app.string.ui_model_intrinsic_item_quality_blue'), $r('app.string.ui_model_intrinsic_item_quality_purple'),
          $r('app.string.ui_model_intrinsic_item_quality_orange')];
        break;
      case BackpackFilterKind.WeaponType: return WikiLabel.display(choice.label);
      case BackpackFilterKind.EquipType:
        first = 1;
        labels = [$r('app.string.bag_slot_flower'), $r('app.string.bag_slot_plume'), $r('app.string.bag_slot_sands'),
          $r('app.string.bag_slot_goblet'), $r('app.string.bag_slot_circlet')];
        break;
      case BackpackFilterKind.FoodType:
        first = 1;
        labels = [$r('app.string.bag_food_heal'), $r('app.string.bag_food_attack'),
          $r('app.string.bag_food_utility'), $r('app.string.bag_food_defense')];
        break;
      case BackpackFilterKind.FoodQuality:
        labels = [$r('app.string.bag_food_low'), $r('app.string.bag_food_standard'), $r('app.string.bag_food_great')];
        break;
      case BackpackFilterKind.Lock:
        labels = [$r('app.string.bag_unlocked'), $r('app.string.bag_locked'), $r('app.string.bag_unknown_lock')];
        break;
      case BackpackFilterKind.Mark:
        labels = [$r('app.string.bag_unmarked'), $r('app.string.bag_marked'), $r('app.string.bag_unknown_mark')];
        break;
      case BackpackFilterKind.Equipped:
        labels = [$r('app.string.bag_unequipped'), $r('app.string.bag_equipped'), $r('app.string.bag_unknown_equipped')];
        break;
      case BackpackFilterKind.Purchased:
        labels = [$r('app.string.bag_not_purchased'), $r('app.string.bag_purchased'), $r('app.string.bag_unknown_defined')];
        break;
      default: return choice.label;
    }
    return labels[code - first] ?? choice.label;
  }
}
