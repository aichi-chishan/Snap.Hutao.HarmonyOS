import { CharacterNameCardSkill } from './CharacterNameCard';
import { CharacterSkillViewModel } from '../viewmodel/CharacterSkillViewModel';
import { AvatarSkillParameterRow } from '../model/AvatarWikiSkill';
import { UiSurface, AppButtonModifier, InsetSurfaceModifier } from '../common/UiSurface';
import { MetaIcon } from './MetaIcon';

/** 名片天赋详情只使用已验证的等级；独立图鉴中的等级选择不会改动角色快照。 */
@Component
export struct CharacterSkillSheet {
  @Prop @Watch('reload') skill: CharacterNameCardSkill = new CharacterNameCardSkill();
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @State vm: CharacterSkillViewModel = new CharacterSkillViewModel();
  private active: boolean = false;

  aboutToAppear(): void { this.active = true; this.reload(); }
  aboutToDisappear(): void { this.active = false; this.vm.invalidate(); }

  reload(): void {
    if (!this.active) { return; }
    this.vm.load(this.skill.avatarId, this.skill.id, this.skill.groupId, this.skill.icon, this.skill.displayLevel);
  }

  private specialLabel(): string {
    try { return this.getUIContext().getHostContext()?.resourceManager.getStringSync($r('app.string.character_skill_special').id) ?? ''; }
    catch (_) { return ''; }
  }

  @Builder
  parameter(row: AvatarSkillParameterRow) {
    Row({ space: 12 }) {
      Text(row.label).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Text(row.value).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(row.isSpecial ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
        .textAlign(TextAlign.End).constraintSize({ maxWidth: '55%' })
    }.width('100%').constraintSize({ minHeight: 40 })
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .backgroundColor(row.isSpecial ? $r('app.color.app_primary_bg') : Color.Transparent)
      .borderRadius(6).accessibilityGroup(true)
      .accessibilityDescription(row.isSpecial ? this.specialLabel() : '')
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 12 }) {
          MetaIcon({ category: 'Skill', name: this.skill.icon, iconSize: 42 })
          Text(this.vm.name || this.skill.name).fontSize(18).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          Text(this.skill.displayLevel > 0 ? this.skill.levelText : $r('app.string.character_skill_unknown'))
            .fontSize(13).fontColor($r('app.color.text_secondary')).constraintSize({ maxWidth: '42%' })
        }.width('100%').accessibilityGroup(true)
        if (this.vm.description.length > 0 || this.skill.description.length > 0) {
          Text(this.vm.description || this.skill.description).fontSize(14)
            .fontColor($r('app.color.text_primary')).width('100%')
        }
        if (this.vm.specialDescription.length > 0) {
          Column({ space: 6 }) {
            Text($r('app.string.character_skill_special')).fontSize(14).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.app_primary_text')).width('100%')
            Text(this.vm.specialDescription).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
          }.width('100%').padding(12)
            .attributeModifier(new InsetSurfaceModifier()).borderRadius(8)
        }
        if (this.vm.loading) {
          LoadingProgress().width(28).height(28).color($r('app.color.app_primary'))
            .accessibilityText($r('app.string.common_loading'))
        } else if (this.vm.failed) {
          Row({ space: 12 }) {
            Text($r('app.string.wiki_data_error')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            Button($r('app.string.common_retry'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.mode, this.level))
              .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => this.reload())
          }.width('100%')
        } else if (this.vm.rows.length > 0) {
          Text($r('app.string.character_skill_level', this.skill.displayLevel))
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
          Column({ space: 2 }) {
            ForEach(this.vm.rows, (row: AvatarSkillParameterRow) => {
              this.parameter(row)
            }, (row: AvatarSkillParameterRow, index: number): string =>
              `${index}_${row.label}_${row.value}_${row.isSpecial}`)
          }.width('100%').padding(6)
            .attributeModifier(new InsetSurfaceModifier()).borderRadius(8)
        } else {
          Text($r('app.string.character_skill_missing')).fontSize(13)
            .fontColor($r('app.color.text_secondary')).width('100%')
        }
      }.width('100%').padding({ left: 20, right: 20, top: 10, bottom: 32 })
    }.width('100%').height('100%').align(Alignment.Top)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
  }
}
