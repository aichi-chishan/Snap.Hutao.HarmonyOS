import { CharacterDetail, CharacterListItem, DetailedWeapon, ListWeapon } from '../model/CharacterData';
import { ResolvedAvatarConstellation, SkillLevelService } from '../service/SkillLevelService';
import { WikiMetaService, WikiWeaponMeta } from '../service/WikiMetaService';

/** Only display values travel to a grid cell. Missing and explicitly unequipped weapons differ. */
export class CharacterGridSummary {
  friendship: string = '—';
  constellation: string = '?';
  weaponId: number = 0;
  weaponName: string = '';
  weaponIcon: string = '';
  weaponLevel: string = '—';
  refinement: string = '—';
  unequipped: boolean = false;
  normal: string = '—';
  skill: string = '—';
  burst: string = '—';
  key: string = '';

  constructor(item: CharacterListItem, detail: CharacterDetail | undefined, localized: boolean) {
    const friendship: number = detail?.fetter || item.fetter;
    if (Number.isInteger(friendship) && friendship >= 1 && friendship <= 10) { this.friendship = String(friendship); }
    this.constellation = CharacterGridSummary.constellationCount(item, detail);
    this.readWeapon(item.weapon, detail?.weapon, localized);
    if (detail !== undefined) {
      for (const talent of SkillLevelService.resolve(detail)) {
        if (talent.displayLevel < 1) { continue; }
        if (talent.kind === 'A') { this.normal = String(talent.displayLevel); }
        else if (talent.kind === 'E') { this.skill = String(talent.displayLevel); }
        else if (talent.kind === 'Q') { this.burst = String(talent.displayLevel); }
      }
    }
    this.key = JSON.stringify([this.friendship, this.constellation, String(this.weaponId), this.weaponName,
      this.weaponIcon, this.weaponLevel, this.refinement, String(this.unequipped), this.normal, this.skill, this.burst]);
  }

  private static constellationCount(item: CharacterListItem, detail?: CharacterDetail): string {
    let count: number = item.activedConstellationNum;
    if (detail !== undefined) {
      if (detail.constellations.length > 0) {
        const states: ResolvedAvatarConstellation[] = SkillLevelService.constellationStates(detail);
        if (states.length > 0) {
          if (states.some((entry: ResolvedAvatarConstellation): boolean => entry.state < 0)) { return '?'; }
          return String(states.filter((entry: ResolvedAvatarConstellation): boolean => entry.state === 1).length);
        }
      }
      // Explicit counts remain usable on unverified depots. Never guess a rank from an array position.
      if (detail.activedConstellationNum >= 0) { count = detail.activedConstellationNum; }
    }
    return Number.isInteger(count) && count >= 0 && count <= 6 ? String(count) : '?';
  }

  private readWeapon(list: ListWeapon, detail: DetailedWeapon | undefined, localized: boolean): void {
    this.unequipped = detail?.equipmentState === 'unequipped';
    if (this.unequipped) { return; }
    const equipped: DetailedWeapon | undefined = detail?.equipmentState === 'equipped' ? detail : undefined;
    const weapon: ListWeapon | DetailedWeapon = equipped ?? list;
    if (weapon.id <= 0) { return; }
    this.weaponId = weapon.id;
    const meta: WikiWeaponMeta | undefined = localized ? WikiMetaService.weaponOf(weapon.id) : undefined;
    this.weaponName = meta?.name || equipped?.name || `#${weapon.id}`;
    this.weaponIcon = meta?.icon ?? '';
    if (Number.isInteger(weapon.level) && weapon.level > 0) { this.weaponLevel = String(weapon.level); }
    if (Number.isInteger(weapon.affixLevel) && weapon.affixLevel >= 1 && weapon.affixLevel <= 5) {
      this.refinement = String(weapon.affixLevel);
    }
  }
}

export class CharacterGridSnapshot {
  detail: CharacterDetail | undefined;
  locale: number;
  summary: CharacterGridSummary;

  constructor(item: CharacterListItem, detail: CharacterDetail | undefined, locale: number) {
    this.detail = detail;
    this.locale = locale;
    this.summary = new CharacterGridSummary(item, detail, locale >= 0);
  }
}
