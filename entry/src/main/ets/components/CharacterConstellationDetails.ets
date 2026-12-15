import { InsetSurfaceModifier } from '../common/UiSurface';
import { CharacterNameCardConstellation } from '../viewmodel/CharacterConstellationViewModel';
import { MetaIcon } from './MetaIcon';

export function constellationStatusLabel(entry: CharacterNameCardConstellation | undefined): Resource {
  if (entry === undefined || !entry.known) { return $r('app.string.character_constellation_unknown'); }
  return entry.active ? $r('app.string.character_constellation_unlocked') : $r('app.string.character_constellation_locked');
}

/** Shared by the name-card sheet and the expanded talent list. */
@Component
export struct CharacterConstellationDetails {
  @Prop entry: CharacterNameCardConstellation = new CharacterNameCardConstellation();

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        if (this.entry.icon) {
          MetaIcon({ category: 'Talent', name: this.entry.icon, iconSize: 36 })
            .opacity(this.entry.active ? 1 : 0.56).accessibilityLevel('no')
        }
        Column({ space: 4 }) {
          Text($r('app.string.character_constellation_rank', this.entry.pos))
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          if (this.entry.name) {
            Text(this.entry.name).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).width('100%')
          }
        }.layoutWeight(1)
        Text(constellationStatusLabel(this.entry)).fontSize(13)
          .fontColor(this.entry.active ? $r('app.color.app_primary_text') : $r('app.color.text_secondary'))
          .textAlign(TextAlign.End).constraintSize({ maxWidth: '38%' })
      }.width('100%').accessibilityGroup(true)
      Text(this.entry.description || $r('app.string.character_constellation_missing'))
        .fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
      if (this.entry.specialDescription.length > 0) {
        Column({ space: 6 }) {
          Text($r('app.string.character_skill_special')).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.app_primary_text')).width('100%')
          Text(this.entry.specialDescription).fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
        }.width('100%').padding(12).attributeModifier(new InsetSurfaceModifier()).borderRadius(8)
      }
    }.width('100%')
  }
}
