import { DetailedWeapon } from '../model/CharacterData';
import { CharacterWeaponViewModel } from '../viewmodel/CharacterWeaponViewModel';
import { InsetSurfaceModifier, UiSurface } from '../common/UiSurface';
import { MetaIcon } from './MetaIcon';

@Component
export struct CharacterWeaponSheet {
  @Prop @Watch('reload') weapon: DetailedWeapon = new DetailedWeapon();
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @State private vm: CharacterWeaponViewModel = new CharacterWeaponViewModel();
  propertyLabel: (type: string) => ResourceStr = (type: string): ResourceStr => type;
  private active: boolean = false;

  aboutToAppear(): void { this.active = true; this.reload(); }
  aboutToDisappear(): void { this.active = false; this.vm.invalidate(); }
  private reload(): void {
    if (this.active) { this.vm.load(this.weapon); }
  }

  private statLabel(main: boolean): ResourceStr {
    const type: string = main ? this.vm.display.mainType : this.vm.display.subType;
    if (type) { return this.propertyLabel(type); }
    return main ? $r('app.string.character_weapon_main') : $r('app.string.wiki_secondary');
  }

  @Builder
  private stat(main: boolean) {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(this.statLabel(main)).fontSize(14).fontColor($r('app.color.text_primary'))
        if (main ? this.vm.display.mainCalculated : this.vm.display.subCalculated) {
          Text($r('app.string.character_weapon_curve')).fontSize(12).fontColor($r('app.color.text_secondary'))
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text((main ? this.vm.display.mainValue : this.vm.display.subValue) || '—')
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
        .constraintSize({ maxWidth: '46%' }).textAlign(TextAlign.End).wordBreak(WordBreak.BREAK_ALL)
    }.width('100%').constraintSize({ minHeight: 40 }).accessibilityGroup(true)
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Row({ space: 12 }) {
          if (this.vm.display.icon) {
            MetaIcon({ category: 'EquipIcon', name: this.vm.display.icon, iconSize: 64,
              remoteFallback: false, previewOnly: true, passive: true }).accessibilityLevel('no')
          }
          Column({ space: 6 }) {
            Text(this.vm.display.name || `#${this.vm.display.id}`).fontSize(20).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
            Text(this.vm.display.level > 0 ? `Lv. ${this.vm.display.level}` : $r('app.string.character_skill_unknown'))
              .fontSize(14).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').accessibilityGroup(true)
        Flex({ wrap: FlexWrap.Wrap }) {
          Text(this.vm.display.ascension >= 0 ? $r('app.string.bag_equipment_ascension', this.vm.display.ascension) :
            $r('app.string.character_weapon_unknown_ascension'))
            .fontSize(14).fontColor($r('app.color.text_secondary')).margin({ right: 16, bottom: 4 })
          if (this.vm.display.refinement > 0) {
            Text($r('app.string.wiki_refinement_rank', this.vm.display.refinement))
              .fontSize(14).fontColor($r('app.color.text_secondary')).margin({ bottom: 4 })
          }
        }.width('100%')
        Column({ space: 8 }) {
          this.stat(true)
          if (this.vm.display.subType || this.vm.display.subValue) {
            Divider().color($r('app.color.inset_stroke'))
            this.stat(false)
          }
        }.width('100%').padding(12).attributeModifier(new InsetSurfaceModifier())
        if (this.vm.loading) {
          LoadingProgress().width(28).height(28).color($r('app.color.app_primary'))
            .accessibilityText($r('app.string.common_loading'))
        } else if (this.vm.display.affixName || this.vm.display.affixText) {
          Column({ space: 8 }) {
            Text(this.vm.display.affixName || $r('app.string.wiki_refinement'))
              .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Text(this.vm.display.affixText || $r('app.string.character_weapon_missing_effect'))
              .fontSize(14).fontColor($r('app.color.text_secondary')).width('100%').copyOption(CopyOptions.InApp)
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
      }.width('100%').padding({ left: 20, right: 20, top: 12, bottom: 32 }).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
  }
}
