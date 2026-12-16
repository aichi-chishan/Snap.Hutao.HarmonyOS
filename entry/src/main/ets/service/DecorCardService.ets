import { common } from '@kit.AbilityKit';
import { formInfo, formProvider } from '@kit.FormKit';
import { AppContextProvider } from '../common/AppContext';
import { DecorCardStore, DecorFiles } from '../data/local/DecorCardStore';
import { DecorArt, DecorInstance } from '../model/DecorCard';
import { WikiAvatarMeta, WikiMetaService } from './WikiMetaService';

/** The settings page alone loads the localized roster. The form process uses the compact saved selection. */
export class DecorCardService {
  static async choices(): Promise<DecorArt[]> {
    const context: common.Context = AppContextProvider.getAppContext();
    const files: DecorFiles = await DecorCardStore.files(context);
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
    const choices: DecorArt[] = [];
    const seen: Set<number> = new Set<number>();
    for (const avatar of avatars) {
      if (seen.has(avatar.id)) { continue; }
      const art: DecorArt = new DecorArt();
      art.avatarId = avatar.id;
      art.name = avatar.name;
      art.title = avatar.title;
      art.icon = avatar.icon;
      art.picture = avatar.nameCardPic;
      art.birth = DecorArt.birthLabel(avatar.birth) ? avatar.birth : '';
      if (!files.accepts(art)) { continue; }
      seen.add(art.avatarId);
      choices.push(art);
    }
    if (!choices.length) { throw new Error('没有可用的随包角色图片'); }
    return choices;
  }

  static async instances(): Promise<DecorInstance[]> {
    try {
      const context: common.Context = AppContextProvider.getAppContext();
      const forms: formInfo.RunningFormInfo[] = await formProvider.getPublishedRunningFormInfos();
      const seen: Set<string> = new Set<string>();
      const rows: DecorInstance[] = [];
      for (const info of forms) {
        const target: DecorInstance | undefined = DecorCardStore.target(info);
        if (target === undefined || seen.has(target.formId)) { continue; }
        seen.add(target.formId);
        rows.push(await DecorCardStore.read(context, target, true));
      }
      return rows;
    } catch (_) { throw new Error('无法读取桌面卡片，请重试'); }
  }

  static async save(target: DecorInstance, art: DecorArt, daily: boolean,
    artScale: number = 100, blurRadius: number = 0): Promise<boolean> {
    const id: string = target.formId;
    const kind: string = target.kind;
    const binding: number = target.binding;
    const avatarId: number = art.avatarId;
    const icon: string = art.icon;
    const picture: string = art.picture;
    if (!DecorInstance.validId(id) || !DecorInstance.KINDS.includes(kind) ||
      !Number.isSafeInteger(binding) || binding < 1) { throw new Error('请重新选择桌面卡片'); }
    if (typeof daily !== 'boolean' || !DecorInstance.validScale(artScale) || !DecorInstance.validBlur(blurRadius)) {
      throw new Error('请检查装饰卡片的显示设置');
    }
    return DecorCardStore.serial(id, async (): Promise<boolean> => {
      // Never persist caller-supplied labels or arbitrary rawfile paths.
      const choices: DecorArt[] = await DecorCardService.choices();
      const selected: DecorArt | undefined = choices.find((choice: DecorArt): boolean =>
        choice.avatarId === avatarId && choice.icon === icon && choice.picture === picture);
      if (!selected || (kind === 'CharacterBirthday' && !selected.birth)) { throw new Error('所选角色资料不可用'); }
      const context: common.Context = AppContextProvider.getAppContext();
      try {
        const entry: DecorInstance = await DecorCardStore.current(id, kind);
        entry.binding = binding;
        entry.art = selected;
        entry.daily = daily && kind !== 'CharacterBirthday';
        if (entry.daily) {
          for (const presetKind of DecorInstance.KINDS) {
            const preset: DecorArt = DecorArt.preset(presetKind);
            if (preset.avatarId === selected.avatarId) { continue; }
            const localized: DecorArt | undefined = choices.find((item: DecorArt): boolean => item.avatarId === preset.avatarId);
            if (localized && (localized.name !== preset.name || localized.title !== preset.title)) {
              entry.rotationLabels[String(preset.avatarId)] = [localized.name, localized.title];
            }
          }
        }
        entry.artScale = artScale;
        entry.blurRadius = blurRadius;
        await DecorCardStore.write(context, entry);
      } catch (_) { throw new Error('无法保存，请重新选择桌面卡片'); }
      return DecorCardStore.publish(context, id, kind, (): boolean => true, binding);
    });
  }
}
