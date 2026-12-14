import { BackpackCategory, BackpackFilterChoice, BackpackFilterKind } from '../model/BackpackData';
import { WikiLabel } from './WikiDisplay';

/** Translate only the presentation. Filter codes, material classification and UIIF fields stay language-independent. */
export class BackpackLabels {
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
