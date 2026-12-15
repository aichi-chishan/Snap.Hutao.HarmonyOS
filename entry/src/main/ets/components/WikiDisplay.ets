/** Only display text is localized. Existing filter tokens keep their canonical labels. */
export class WikiLabel {
  static display(value: string): ResourceStr {
    switch (value) {
      case '攻击力': return $r('app.string.ui_stat_atk');
      case '基础攻击力': return $r('app.string.ui_stat_base_atk');
      case '基础防御力': return $r('app.string.ui_stat_base_def');
      case '基础生命值': return $r('app.string.ui_stat_base_hp');
      case '暴击伤害': return $r('app.string.ui_stat_c_dmg');
      case '元素充能效率': return $r('app.string.ui_stat_ce');
      case '暴击率': return $r('app.string.ui_stat_cr');
      case '当前生命值': return $r('app.string.ui_stat_current_hp');
      case '雷元素伤害加成': return $r('app.string.ui_stat_db_elec');
      case '火元素伤害加成': return $r('app.string.ui_stat_db_fire');
      case '草元素伤害加成': return $r('app.string.ui_stat_db_grass');
      case '冰元素伤害加成': return $r('app.string.ui_stat_db_ice');
      case '物理伤害加成': return $r('app.string.ui_stat_db_physical');
      case '岩元素伤害加成': return $r('app.string.ui_stat_db_rock');
      case '水元素伤害加成': return $r('app.string.ui_stat_db_water');
      case '风元素伤害加成': return $r('app.string.ui_stat_db_wind');
      case '防御力': return $r('app.string.ui_stat_def');
      case '元素精通': return $r('app.string.ui_stat_em');
      case '治疗加成': return $r('app.string.ui_stat_hb');
      case '受治疗加成': return $r('app.string.ui_stat_hdb');
      case '生命值': return $r('app.string.ui_stat_hp');
      case '生命值上限': return $r('app.string.ui_stat_max_hp');
      case '移动速度': return $r('app.string.ui_stat_movement_speed');
      case '雷元素抗性': return $r('app.string.ui_stat_res_elec');
      case '火元素抗性': return $r('app.string.ui_stat_res_fire');
      case '草元素抗性': return $r('app.string.ui_stat_res_grass');
      case '冰元素抗性': return $r('app.string.ui_stat_res_ice');
      case '物理抗性': return $r('app.string.ui_stat_res_physical');
      case '岩元素抗性': return $r('app.string.ui_stat_res_rock');
      case '水元素抗性': return $r('app.string.ui_stat_res_water');
      case '风元素抗性': return $r('app.string.ui_stat_res_wind');
      case '冷却缩减': return $r('app.string.ui_stat_skill_cd_reduce');
      case '雷': return $r('app.string.ui_model_intrinsic_element_name_elec');
      case '火': return $r('app.string.ui_model_intrinsic_element_name_fire');
      case '草': return $r('app.string.ui_model_intrinsic_element_name_grass');
      case '冰': return $r('app.string.ui_model_intrinsic_element_name_ice');
      case '岩': return $r('app.string.ui_model_intrinsic_element_name_rock');
      case '水': return $r('app.string.ui_model_intrinsic_element_name_water');
      case '风': return $r('app.string.ui_model_intrinsic_element_name_wind');
      case '三星': return $r('app.string.ui_model_intrinsic_item_quality_blue');
      case '二星': return $r('app.string.ui_model_intrinsic_item_quality_green');
      case '五星': return $r('app.string.ui_model_intrinsic_item_quality_orange');
      case '四星': return $r('app.string.ui_model_intrinsic_item_quality_purple');
      case '限定五星': return $r('app.string.ui_model_intrinsic_item_quality_red');
      case '一星': return $r('app.string.ui_model_intrinsic_item_quality_white');
      case '单手剑': return $r('app.string.wiki_one_hand');
      case '双手剑': return $r('app.string.wiki_claymore');
      case '弓': return $r('app.string.wiki_bow');
      case '长柄武器': return $r('app.string.wiki_pole');
      case '法器': return $r('app.string.wiki_catalyst');
      default: return value;
    }
  }
}

export interface WikiResultOptions {
  count: number;
  wide: boolean;
}

@Builder
export function WikiResults($$: WikiResultOptions) {
  Row({ space: 4 }) {
    Text($r('app.string.wiki_results', $$.count)).fontSize(12)
      .fontColor($r('app.color.text_secondary')).layoutWeight(1)
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    if ($$.wide) {
      Text('Ctrl+F').fontSize(11).fontColor($r('app.color.text_secondary'))
    }
  }.width('100%').padding({ left: 6, right: 6, bottom: 6 })
}

/** A compact attribution stays legible over any wallpaper at the end of a catalog. */
@Builder
export function WikiSourceNote() {
  Row() {
    Text($r('app.string.wiki_source')).fontSize(11).fontColor($r('app.color.image_foreground'))
      .padding({ left: 10, right: 10, top: 4, bottom: 4 })
      .textAlign(TextAlign.Center).backgroundColor($r('app.color.image_scrim')).borderRadius(8)
  }.width('100%').justifyContent(FlexAlign.Center).padding({ bottom: 6 })
}
