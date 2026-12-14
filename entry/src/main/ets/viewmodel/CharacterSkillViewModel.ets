import { AvatarWikiSkill, AvatarSkillParameterRow } from '../model/AvatarWikiSkill';
import { AvatarSkillParameterService } from '../service/AvatarSkillParameterService';
import { WikiMetaService } from '../service/WikiMetaService';

/** 角色名片上的倍率取战绩显示等级（含加成）。缺映射或等级时不能用图鉴默认等级替代。 */
@Observed
export class CharacterSkillViewModel {
  name: string = '';
  description: string = '';
  specialDescription: string = '';
  rows: AvatarSkillParameterRow[] = [];
  loading: boolean = false;
  failed: boolean = false;
  private revision: number = 0;

  invalidate(): void {
    this.revision++;
    this.loading = false;
    this.failed = false;
    this.name = '';
    this.description = '';
    this.specialDescription = '';
    this.rows = [];
  }

  async load(avatarId: number, skillId: number, groupId: number, icon: string, displayLevel: number): Promise<void> {
    this.invalidate();
    if (!Number.isSafeInteger(avatarId) || avatarId <= 0 || !Number.isSafeInteger(skillId) || skillId <= 0 ||
      !Number.isSafeInteger(groupId) || groupId <= 0 || !icon) { return; }
    const owner: number = this.revision;
    this.loading = true;
    try {
      const skills: AvatarWikiSkill[] = await AvatarSkillParameterService.forAvatar(avatarId);
      if (owner !== this.revision) { return; }
      const skill: AvatarWikiSkill | undefined = skills.find((entry: AvatarWikiSkill): boolean =>
        entry.id === skillId && entry.groupId === groupId && entry.icon === icon);
      if (skill === undefined) { return; }
      this.name = skill.name;
      this.description = WikiMetaService.cleanText(skill.description);
      this.specialDescription = WikiMetaService.cleanText(skill.specialDescription);
      if (!Number.isSafeInteger(displayLevel) || displayLevel < 1 || displayLevel > 15 || !skill.levels.includes(displayLevel)) { return; }
      this.rows = AvatarSkillParameterService.rows(skill, displayLevel).map((row: AvatarSkillParameterRow): AvatarSkillParameterRow =>
        new AvatarSkillParameterRow(WikiMetaService.cleanText(row.label), WikiMetaService.cleanText(row.value), row.isSpecial));
    } catch (_) {
      if (owner === this.revision) { this.failed = true; }
    } finally {
      if (owner === this.revision) { this.loading = false; }
    }
  }
}
