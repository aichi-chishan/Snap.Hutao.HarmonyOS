import { AppButtonModifier, InsetSurfaceModifier } from '../common/UiSurface';
import { MetaSkill, WikiMetaService } from '../service/WikiMetaService';
import { WikiAvatarConstellationViewModel } from '../viewmodel/WikiAvatarConstellationViewModel';
import { WikiTermSource } from '../model/WikiTerm';
import { WikiTermDescription } from './WikiTermDescription';
import { MetaIcon } from './MetaIcon';

/** WikiAvatarPage's SkillPivot for constellations. Keep the selected rank when the language changes. */
@Component
export struct WikiAvatarConstellations {
  @Prop @Watch('resetSelection') avatarId: number = 0;
  @Prop locale: string = '';
  @Prop termSource: WikiTermSource = new WikiTermSource();
  @Prop wide: boolean = false;
  @Prop @Watch('reconcileTalents') talents: MetaSkill[] = [];
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @State private vm: WikiAvatarConstellationViewModel = new WikiAvatarConstellationViewModel();
  @State private selectedIndex: number = 0;
  private active: boolean = false;

  aboutToAppear(): void { this.active = true; }
  aboutToDisappear(): void { this.active = false; this.vm.invalidate(); }

  private resetSelection(): void { this.selectedIndex = 0; }

  private reconcileTalents(): void {
    if (this.selectedIndex >= this.talents.length) { this.resetSelection(); }
  }

  private selectTalent(index: number, talent: MetaSkill): void {
    const current: MetaSkill | undefined = this.talents[index];
    if (!this.active || current === undefined || current.i !== talent.i || current.n !== talent.n) { return; }
    this.selectedIndex = index;
  }

  private currentTalent(): MetaSkill | undefined {
    return this.talents[this.selectedIndex];
  }

  private currentSpecial(): string {
    return this.vm.specialDescription(this.avatarId, this.selectedIndex, this.currentTalent(), this.locale);
  }

  private reveal(shown: boolean): void {
    if (this.active && shown && !this.vm.failed) { this.vm.load(); }
  }

  build() {
    Column({ space: 12 }) {
      GridRow({ columns: { xs: 3, sm: 6 }, gutter: { x: 6, y: 6 },
        breakpoints: { value: ['480vp'], reference: BreakpointsReference.ComponentSize } }) {
        ForEach(this.talents, (talent: MetaSkill, index: number) => {
          GridCol() {
            Button({ type: ButtonType.Normal }) {
              Column({ space: 4 }) {
                Row() {
                  MetaIcon({ category: 'Talent', name: talent.i, iconSize: 30, passive: true })
                }.padding(3).borderRadius(8).backgroundColor($r('app.color.icon_dark_chip'))
                Text(`${index + 1} · ${talent.n}`).fontSize(11).maxLines(2).textAlign(TextAlign.Center)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(this.selectedIndex === index ? $r('app.color.on_accent') : $r('app.color.text_primary'))
              }.width('100%').padding({ left: 3, right: 3 })
            }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.selectedIndex === index))
              .width('100%').height(80).padding(0).hoverEffect(HoverEffect.Highlight)
              .accessibilityText(`${index + 1} · ${talent.n}`).accessibilitySelected(this.selectedIndex === index)
              .onClick((): void => this.selectTalent(index, talent))
          }
        }, (talent: MetaSkill, index: number): string =>
          `${this.avatarId}:${this.locale}:${index}:${talent.i}:${talent.n}:${index === this.selectedIndex}`)
      }.width('100%')
      Text(this.currentTalent()?.n ?? '').fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      if (this.currentTalent()?.linked !== undefined) {
        WikiTermDescription({ raw: this.currentTalent()?.linked ?? '', source: this.termSource, wide: this.wide })
      } else {
        Text(this.currentTalent()?.d ?? '').fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
      }
      if (this.currentSpecial().length > 0) {
        Column({ space: 6 }) {
          Text($r('app.string.character_skill_special')).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.app_primary_text')).width('100%')
          if (WikiMetaService.hasTermMarkup(this.vm.rawSpecial(this.avatarId, this.selectedIndex, this.currentTalent(), this.locale))) {
            WikiTermDescription({ raw: this.vm.rawSpecial(this.avatarId, this.selectedIndex, this.currentTalent(), this.locale),
              source: this.termSource, wide: this.wide })
          } else {
            Text(this.currentSpecial()).fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
          }
        }.width('100%').padding(12).attributeModifier(new InsetSurfaceModifier()).borderRadius(8)
      } else if (this.vm.loading) {
        LoadingProgress().width(24).height(24).color($r('app.color.app_primary'))
          .accessibilityText($r('app.string.common_loading'))
      } else if (this.vm.failed) {
        Row({ space: 12 }) {
          Text($r('app.string.wiki_data_error')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Button($r('app.string.common_retry'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.vm.load(); })
        }.width('100%')
      }
    }.width('100%').onVisibleAreaChange([0], (shown: boolean): void => this.reveal(shown))
  }
}
