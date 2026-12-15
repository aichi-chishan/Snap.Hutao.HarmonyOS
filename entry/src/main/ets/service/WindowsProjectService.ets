import { CultivationDraft } from '../model/CultivationDraft';
import { WindowsImportError, WindowsImportIssue } from '../model/WindowsArchive';
import { WindowsGoal, WindowsProject } from '../model/WindowsProject';
import { CultivationService } from './CultivationService';
import { BackpackService } from './BackpackService';
import { GameDataService } from './GameDataService';
import { MetaMaterial, WikiAvatarMeta, WikiMetaService, WikiWeaponMeta } from './WikiMetaService';

export class WindowsProjectService {
  static async prepare(project: WindowsProject, current: () => boolean): Promise<void> {
    if (project.goals.length === 0) { return; }
    const version: string = GameDataService.getInstance().remoteVersion();
    const materials: Map<number, MetaMaterial> = await WikiMetaService.getMaterials();
    let inventory: Map<number, MetaMaterial> | undefined = undefined;
    for (const goal of project.goals) {
      if (!current()) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
      for (const material of goal.materials) {
        if (!materials.has(material.id) && inventory === undefined) {
          inventory = await BackpackService.cultivationMaterialMetadata()
            .catch((): Map<number, MetaMaterial> => new Map<number, MetaMaterial>());
        }
        const meta: MetaMaterial | undefined = materials.get(material.id) ?? inventory?.get(material.id);
        material.name = meta?.canonicalName || meta?.n || `ID ${material.id}`;
        material.icon = meta?.i ?? '';
      }
      if (goal.current === 0 || goal.target === 0 || (goal.avatar && goal.talents.includes(0))) {
        // Older projects did not store enough level inputs. Preserve the original rows and use the legacy editor.
        await WindowsProjectService.legacy(goal);
        project.incomplete++;
      } else {
        await WindowsProjectService.resolve(goal);
      }
    }
    if (version !== GameDataService.getInstance().remoteVersion()) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
  }

  private static async legacy(goal: WindowsGoal): Promise<void> {
    const id: number = goal.itemId;
    if (goal.avatar) {
      const avatar: WikiAvatarMeta | undefined = (await WikiMetaService.getAvatars(false))
        .find((row: WikiAvatarMeta): boolean => row.id === id);
      goal.name = avatar?.canonicalName || avatar?.name || `ID ${id}`;
      goal.icon = avatar?.icon ?? '';
    } else {
      const weapon: WikiWeaponMeta | undefined = (await WikiMetaService.getWeapons())
        .find((row: WikiWeaponMeta): boolean => row.id === id);
      goal.name = weapon?.canonicalName || weapon?.name || `ID ${id}`;
      goal.icon = weapon?.icon ?? '';
    }
  }

  private static async resolve(goal: WindowsGoal): Promise<void> {
    let draft: CultivationDraft;
    try {
      draft = goal.avatar ? await CultivationService.offlineAvatar(goal.itemId) : await CultivationService.offlineWeapon(goal.itemId);
    } catch (_) { throw new WindowsImportError(WindowsImportIssue.Metadata); }
    if (goal.promoting && ![20, 40, 50, 60, 70, 80].includes(goal.current)) {
      throw new WindowsImportError(WindowsImportIssue.Data);
    }
    draft.current = goal.current;
    draft.target = goal.target;
    // Windows LevelInformation.From stores the negation of GetPromoted at the current ascension boundary.
    draft.promote = CultivationDraft.promoteFor(goal.promoting ? goal.current - 1 : goal.current, draft.maxLevel);
    draft.targetPromote = CultivationDraft.promoteFor(goal.target, draft.maxLevel);
    if (goal.avatar) {
      if (goal.talents.length !== 6 || draft.skills.length !== 3) { throw new WindowsImportError(WindowsImportIssue.Data); }
      for (let index: number = 0; index < draft.skills.length; index++) {
        draft.skills[index].current = goal.talents[index * 2];
        draft.skills[index].target = goal.talents[index * 2 + 1];
      }
    }
    try { goal.input = CultivationDraft.encode(draft); }
    catch (_) { throw new WindowsImportError(WindowsImportIssue.Data); }
    goal.name = draft.name;
    goal.icon = draft.icon;
  }
}
