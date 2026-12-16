import { AvatarSkillReference } from '../model/AvatarSkillReference';
import { CultivationBatchField, CultivationBatchTargets, CultivationDraft, CultivationSkillDraft } from '../model/CultivationDraft';
import { CalAvatarDelta, CalSkillDelta, CalWeaponDelta, CalculateInventoryCatalog, CalculateService } from './CalculateService';
import { CharacterDetail, CharacterListItem } from '../model/CharacterData';
import { CalItem } from '../model/Calculate';
import { CharacterCachedRoster, CharacterService } from './CharacterService';
import { OfflineCultivationService } from './OfflineCultivationService';
import { ResolvedAvatarSkill, SkillLevelService } from './SkillLevelService';
import { WikiMetaService, WikiAvatarMeta, WikiWeaponMeta, MetaMaterial } from './WikiMetaService';
import { CultivateEntry, CultivateEntryItem, CultivateProject, CultivationExperienceRepair, CultivationPreparedEntry,
  CultivationRepo, CultivationSaveReport, CultivationSaveReview } from '../data/repo/CultivationRepo';
import { BackpackService } from './BackpackService';

export class CultivationProgressUpdate {
  entries: CultivationPreparedEntry[] = [];
  skipped: number = 0;
}

export class CultivationEquipmentDrafts {
  drafts: CultivationDraft[] = [];
  skippedNames: string[] = [];
}

/** Shared by character, wiki and saved-plan editors. No network operation mutates saved plans. */
export class CultivationService {
  static elementId(element: string): number {
    const ids: Record<string, number> = { 'Pyro': 1, 'Hydro': 2, 'Electro': 4, 'Dendro': 6, 'Cryo': 7, 'Anemo': 8, 'Geo': 9 };
    return ids[element] ?? 0;
  }

  static async fromCharacters(uid: string, characters: CharacterListItem[], weaponOnly: boolean = false,
    allowManualWeapon: boolean = true, isCurrent?: () => boolean): Promise<CultivationDraft[]> {
    if (uid.length === 0 || characters.length === 0) { throw new Error('请先选择角色与 UID'); }
    const promotes: Map<number, number> = weaponOnly ? new Map<number, number>() :
      await CalculateService.getInstance().fetchPromoteLevels(uid, isCurrent);
    const drafts: CultivationDraft[] = [];
    const weapons: WikiWeaponMeta[] = weaponOnly ? await WikiMetaService.getWeapons() : [];
    for (const character of characters) {
      if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
      if ((!weaponOnly && !promotes.has(character.id)) || character.level < 1) { throw new Error(`${character.name} 的当前进度不完整`); }
      const delta: CalAvatarDelta = new CalAvatarDelta();
      delta.avatarId = character.id; delta.levelCurrent = character.level;
      delta.avatarPromoteLevel = promotes.get(character.id) ?? -1;
      let manuallyConfirmWeapon: boolean = false;
      try {
        await CalculateService.getInstance().fillSyncedDetails(uid, delta, weaponOnly ? 0 : 10, weaponOnly ? 90 : 0, isCurrent);
      } catch (e) {
        if (isCurrent !== undefined && !isCurrent()) { throw new Error('已取消角色同步'); }
        if (!weaponOnly || !allowManualWeapon || character.weapon.id <= 0 || character.weapon.level < 1) { throw new Error(e instanceof Error ? e.message : '当前进度同步失败'); }
        const weapon: CalWeaponDelta = new CalWeaponDelta();
        weapon.id = character.weapon.id; weapon.levelCurrent = character.weapon.level; weapon.weaponPromoteLevel = -1;
        delta.weapon = weapon; manuallyConfirmWeapon = true;
      }
      const draft: CultivationDraft = new CultivationDraft();
      draft.avatarId = character.id; draft.itemId = character.id;
      draft.sourceUid = uid; draft.sourceAt = manuallyConfirmWeapon ? 0 : Date.now();
      draft.elementAttrId = CultivationService.elementId(character.element);
      if (weaponOnly) {
        const weapon: CalWeaponDelta | undefined = delta.weapon;
        if (weapon === undefined || weapon.id !== character.weapon.id) { throw new Error(`${character.name} 的当前武器未准确同步`); }
        const meta: WikiWeaponMeta | undefined = weapons.find((item: WikiWeaponMeta): boolean => item.id === weapon.id);
        if (meta === undefined) { throw new Error('缺少武器元数据'); }
        draft.kind = 'weapon'; draft.itemId = weapon.id; draft.name = meta.name; draft.icon = meta.icon;
        draft.current = weapon.levelCurrent; draft.promote = weapon.weaponPromoteLevel;
        draft.maxLevel = meta.rankLevel <= 2 ? 70 : 90; draft.target = draft.maxLevel;
        draft.targetPromote = CultivationDraft.promoteFor(draft.target, draft.maxLevel);
      } else {
        draft.name = character.name; draft.icon = WikiMetaService.iconOfAvatar(character.id) || character.icon || '';
        draft.current = character.level; draft.promote = delta.avatarPromoteLevel;
        draft.target = Math.max(character.level, 90); draft.targetPromote = CultivationDraft.promoteFor(draft.target, draft.maxLevel);
        const references: AvatarSkillReference[] = SkillLevelService.referenceSkills(character.id);
        for (const skill of delta.skills) {
          const input: CultivationSkillDraft = new CultivationSkillDraft();
          input.id = skill.id; input.groupId = skill.id;
          const reference: AvatarSkillReference | undefined = references.find((item: AvatarSkillReference): boolean => item.groupId === skill.id);
          input.label = reference?.kind === 'A' ? '普通攻击' : reference?.kind === 'E' ? '元素战技'
            : reference?.kind === 'Q' ? '元素爆发' : `天赋 ${skill.id}`;
          input.current = skill.levelCurrent; input.target = skill.levelTarget;
          draft.skills.push(input);
        }
      }
      if (!manuallyConfirmWeapon) { CultivationDraft.validate(draft); }
      drafts.push(draft);
    }
    return drafts;
  }

  static async offlineAvatar(id: number): Promise<CultivationDraft> {
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
    const avatar: WikiAvatarMeta | undefined = avatars.find((item: WikiAvatarMeta): boolean => item.id === id);
    if (avatar === undefined) { throw new Error('角色元数据不可用'); }
    const draft: CultivationDraft = new CultivationDraft();
    draft.itemId = id; draft.avatarId = id; draft.name = avatar.name; draft.icon = avatar.icon;
    const skills = SkillLevelService.referenceSkills(id);
    for (const skill of skills) {
      const input: CultivationSkillDraft = new CultivationSkillDraft();
      input.id = skill.groupId; input.groupId = skill.groupId;
      input.label = skill.kind === 'A' ? '普通攻击' : skill.kind === 'E' ? '元素战技' : '元素爆发';
      draft.skills.push(input);
    }
    CultivationDraft.validate(draft);
    return draft;
  }

  static async offlineWeapon(id: number): Promise<CultivationDraft> {
    const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
    const weapon: WikiWeaponMeta | undefined = weapons.find((item: WikiWeaponMeta): boolean => item.id === id);
    if (weapon === undefined) { throw new Error('武器元数据不可用'); }
    const draft: CultivationDraft = new CultivationDraft();
    draft.kind = 'weapon'; draft.itemId = id; draft.name = weapon.name; draft.icon = weapon.icon;
    draft.maxLevel = weapon.rankLevel <= 2 ? 70 : 90; draft.target = draft.maxLevel;
    draft.targetPromote = CultivationDraft.promoteFor(draft.target, draft.maxLevel);
    return draft;
  }

  /** One verified avatar and its current weapon per role. Batch callers can skip incomplete pairs. */
  static async fromEquippedCharacters(uid: string, characters: CharacterListItem[], skipIncomplete: boolean,
    isCurrent: () => boolean): Promise<CultivationEquipmentDrafts> {
    if (!/^\d{9,10}$/.test(uid) || characters.length === 0) { throw new Error('请先选择角色与 UID'); }
    const byId: Map<number, CharacterListItem> = new Map<number, CharacterListItem>();
    for (const character of characters) { byId.set(character.id, character); }
    const details: Map<number, CharacterDetail> = await CultivationService.fetchProgressDetails(uid, Array.from(byId.keys()), isCurrent);
    const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
    const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
    let promotes: Map<number, number> = new Map<number, number>();
    if (Array.from(details.values()).some((detail: CharacterDetail): boolean => detail.promoteLevel < 0)) {
      if (!isCurrent()) { throw new Error('账号已切换，请重新选择角色'); }
      promotes = await CalculateService.getInstance().fetchPromoteLevels(uid, isCurrent);
    }

    const result: CultivationEquipmentDrafts = new CultivationEquipmentDrafts();
    for (const character of byId.values()) {
      try {
        const detail: CharacterDetail | undefined = details.get(character.id);
        const avatar: WikiAvatarMeta | undefined = avatars.find((item: WikiAvatarMeta): boolean => item.id === character.id);
        if (detail === undefined || avatar === undefined || avatar.cultivationItems.length < 6) {
          throw new Error('角色进度或养成元数据不完整');
        }
        if (detail.weapon.equipmentState !== 'equipped' || detail.weapon.id <= 0 ||
          (character.weapon.id > 0 && detail.weapon.id !== character.weapon.id)) {
          throw new Error('当前装备武器未同步或已变化');
        }
        const weapon: WikiWeaponMeta | undefined = weapons.find((item: WikiWeaponMeta): boolean => item.id === detail.weapon.id);
        if (weapon === undefined || weapon.rankLevel < 1) { throw new Error('武器养成元数据不可用'); }
        const promote: number = detail.promoteLevel >= 0 ? detail.promoteLevel : (promotes.get(detail.id) ?? -1);
        const pair: CultivationDraft[] = CultivationService.equipmentDrafts(uid, detail, avatar, weapon, promote);
        for (const draft of pair) { result.drafts.push(draft); }
      } catch (e) {
        if (!skipIncomplete) { throw new Error(`${character.name}：${(e as Error).message}`); }
        result.skippedNames.push(character.name || String(character.id));
      }
    }
    return result;
  }

  /** Read one authorized roster for the entire selection. Never mix partial local pairs with a live batch. */
  static async cachedSelection(uid: string, ids: number[], equipment: Map<number, number> | undefined,
    current: () => boolean): Promise<CultivationDraft[] | undefined> {
    if (!current()) { return undefined; }
    const roster: CharacterCachedRoster | undefined = CharacterService.getInstance().getCachedRoster(uid);
    if (!roster || roster.confirmedEmpty) { throw new Error('角色归属或名单已变化'); }
    if (!roster.items.length || !roster.details.size) { return undefined; }
    const wanted: Set<number> = new Set<number>(ids);
    const byId: Map<number, CharacterListItem> = new Map<number, CharacterListItem>();
    for (const role of roster.items) {
      if (!wanted.has(role.id)) { continue; }
      if (byId.has(role.id)) { return undefined; }
      byId.set(role.id, role);
    }
    const selected: CharacterListItem[] = [];
    for (const id of ids) {
      const role: CharacterListItem | undefined = byId.get(id);
      const detail: CharacterDetail | undefined = roster.details.get(id);
      if (!role || !detail || detail.id !== id || detail.level !== role.level ||
        (role.element && detail.element && role.element !== detail.element) ||
        (role.activedConstellationNum >= 0 && detail.activedConstellationNum >= 0 &&
          role.activedConstellationNum !== detail.activedConstellationNum)) { return undefined; }
      if (equipment !== undefined) {
        const expected: number = equipment.get(id) ?? 0;
        if (expected <= 0 || expected !== role.weapon.id || expected !== detail.weapon.id ||
          detail.weapon.equipmentState !== 'equipped' ||
          (role.weapon.level > 0 && role.weapon.level !== detail.weapon.level) ||
          (role.weapon.affixLevel > 0 && detail.weapon.affixLevel > 0 &&
            role.weapon.affixLevel !== detail.weapon.affixLevel)) { return undefined; }
      }
      selected.push(role);
    }
    // Strict batch validation also applies to a single explicit selection. Missing ascension and
    // uncertain bonus levels never become inferred input. Manual archives retain their own editor.
    const result: CultivationEquipmentDrafts = await CultivationService.fromArchive(uid, selected, roster.details,
      equipment === undefined ? 'avatar' : 'both', true);
    if (!current() || result.skippedNames.length || result.drafts.length !== ids.length * (equipment ? 2 : 1)) {
      return undefined;
    }
    return result.drafts;
  }

  /** Historical levels are never refreshed here. Keep the source UID for later explicit sync ownership checks. */
  static async fromArchive(uid: string, characters: CharacterListItem[], details: Map<number, CharacterDetail>,
    target: string, batch: boolean): Promise<CultivationEquipmentDrafts> {
    if (!/^1?[1-5]\d{8}$/.test(uid) || !characters.length || !['avatar', 'weapon', 'both'].includes(target)) {
      throw new Error('请选择快照中的角色');
    }
    const avatars: Map<number, WikiAvatarMeta> = new Map<number, WikiAvatarMeta>();
    const weapons: Map<number, WikiWeaponMeta> = new Map<number, WikiWeaponMeta>();
    if (target !== 'weapon') {
      for (const meta of await WikiMetaService.getAvatars(false)) { avatars.set(meta.id, meta); }
    }
    if (target !== 'avatar') {
      for (const meta of await WikiMetaService.getWeapons()) { weapons.set(meta.id, meta); }
    }
    const seen: Set<number> = new Set<number>();
    const result: CultivationEquipmentDrafts = new CultivationEquipmentDrafts();
    for (const character of characters) {
      if (seen.has(character.id)) { continue; }
      seen.add(character.id);
      try {
        const detail: CharacterDetail | undefined = details.get(character.id);
        if (detail === undefined || detail.id !== character.id) { throw new Error('快照缺少角色详情'); }
        const goals: CultivationDraft[] = [];
        if (target !== 'weapon') {
          const avatar: WikiAvatarMeta | undefined = avatars.get(detail.id);
          if (avatar === undefined || avatar.cultivationItems.length < 6) { throw new Error('角色养成资料不完整'); }
          goals.push(CultivationService.avatarDraft(uid, detail, avatar, detail.promoteLevel, 0, !batch));
        }
        if (target !== 'avatar') {
          const weapon: WikiWeaponMeta | undefined = weapons.get(detail.weapon.id);
          if (detail.weapon.equipmentState !== 'equipped' || weapon === undefined ||
            (character.weapon.id > 0 && character.weapon.id !== detail.weapon.id)) { throw new Error('快照缺少准确的武器资料'); }
          goals.push(CultivationService.weaponDraft(uid, detail, weapon, 0));
        }
        for (const goal of goals) {
          if (batch) { CultivationDraft.validate(goal); }
          else {
            const minimum: number = CultivationDraft.promoteFor(goal.current - 1, goal.maxLevel);
            const maximum: number = CultivationDraft.promoteFor(goal.current, goal.maxLevel);
            if (!Number.isInteger(goal.promote) || goal.promote < minimum || goal.promote > maximum) { goal.promote = -1; }
          }
        }
        // A missing weapon in batch mode skips the entire pair.
        for (const goal of goals) { result.drafts.push(goal); }
      } catch (error) {
        if (!batch) { throw new Error(`${character.name}：${(error as Error).message}`); }
        result.skippedNames.push(character.name || String(character.id));
      }
    }
    return result;
  }

  private static equipmentDrafts(uid: string, detail: CharacterDetail, avatar: WikiAvatarMeta, weapon: WikiWeaponMeta,
    avatarPromote: number): CultivationDraft[] {
    const now: number = Date.now();
    const role: CultivationDraft = CultivationService.avatarDraft(uid, detail, avatar, avatarPromote, now, false);
    const equipped: CultivationDraft = CultivationService.weaponDraft(uid, detail, weapon, now);
    CultivationDraft.validate(role);
    CultivationDraft.validate(equipped);
    return [role, equipped];
  }

  private static avatarDraft(uid: string, detail: CharacterDetail, avatar: WikiAvatarMeta, avatarPromote: number,
    time: number, allowManual: boolean): CultivationDraft {
    const role: CultivationDraft = new CultivationDraft();
    role.avatarId = detail.id; role.itemId = detail.id; role.name = avatar.name; role.icon = avatar.icon;
    role.sourceUid = uid; role.sourceAt = time;
    role.current = detail.level; role.promote = avatarPromote; role.target = Math.max(90, role.current);
    role.targetPromote = CultivationDraft.promoteFor(role.target, role.maxLevel);
    role.elementAttrId = CultivationService.elementId(detail.element);
    const skills: ResolvedAvatarSkill[] = SkillLevelService.resolve(detail);
    const kinds: string[] = ['A', 'E', 'Q'];
    const labels: string[] = ['普通攻击', '元素战技', '元素爆发'];
    for (let i: number = 0; i < kinds.length; i++) {
      const resolved: ResolvedAvatarSkill | undefined = skills.find((skill: ResolvedAvatarSkill): boolean => skill.kind === kinds[i]);
      if (resolved === undefined || (!allowManual && resolved.baseLevel < 1)) { throw new Error('三项天赋的基础等级不完整'); }
      const skill: CultivationSkillDraft = new CultivationSkillDraft();
      skill.id = resolved.groupId; skill.groupId = resolved.groupId; skill.label = labels[i];
      skill.current = Math.max(0, resolved.baseLevel);
      role.skills.push(skill);
    }
    return role;
  }

  private static weaponDraft(uid: string, detail: CharacterDetail, weapon: WikiWeaponMeta, time: number): CultivationDraft {
    const equipped: CultivationDraft = new CultivationDraft();
    equipped.kind = 'weapon'; equipped.avatarId = detail.id; equipped.itemId = weapon.id;
    equipped.name = weapon.name; equipped.icon = weapon.icon; equipped.sourceUid = uid; equipped.sourceAt = time;
    equipped.current = detail.weapon.level; equipped.promote = detail.weapon.promoteLevel;
    equipped.maxLevel = weapon.rankLevel <= 2 ? 70 : 90; equipped.target = equipped.maxLevel;
    equipped.targetPromote = CultivationDraft.promoteFor(equipped.target, equipped.maxLevel);
    return equipped;
  }

  static applyBatchTargets(drafts: CultivationDraft[], targets: CultivationBatchTargets): CultivationDraft[] {
    CultivationBatchTargets.validate(targets);
    return drafts.map((draft: CultivationDraft): CultivationDraft => {
      const result: CultivationDraft = CultivationDraft.copy(draft);
      if (result.kind === 'weapon') {
        result.target = Math.min(result.maxLevel, targets.levels[CultivationBatchField.WeaponLevel]);
      } else {
        result.target = targets.levels[CultivationBatchField.AvatarLevel];
        const references: AvatarSkillReference[] = SkillLevelService.referenceSkills(result.avatarId);
        for (const skill of result.skills) {
          const reference: AvatarSkillReference | undefined = references.find((item: AvatarSkillReference): boolean => item.groupId === skill.groupId);
          if (reference === undefined) { throw new Error(`${result.name} 的天赋映射已变更`); }
          if (reference.kind === 'A') { skill.target = targets.levels[CultivationBatchField.SkillA]; }
          else if (reference.kind === 'E') { skill.target = targets.levels[CultivationBatchField.SkillE]; }
          else if (reference.kind === 'Q') { skill.target = targets.levels[CultivationBatchField.SkillQ]; }
          else { throw new Error(`${result.name} 的天赋类型未知`); }
        }
      }
      result.targetPromote = CultivationDraft.promoteFor(result.target, result.maxLevel);
      CultivationDraft.validate(result);
      return result;
    });
  }

  /** Refresh one reviewed batch. Resolve the roster before starting any calculator pages. */
  static async refreshDrafts(uid: string, saved: CultivationDraft[], equipped: boolean,
    current: () => boolean): Promise<CultivationDraft[]> {
    const ids: Set<number> = new Set<number>();
    const roleIds: Set<number> = new Set<number>();
    const weaponIds: Set<number> = new Set<number>();
    for (const draft of saved) {
      if (draft.avatarId <= 0 || (draft.sourceUid.length > 0 && draft.sourceUid !== uid)) {
        throw new Error('请切换回此计划所属 UID 后同步');
      }
      ids.add(draft.avatarId);
      if (draft.kind === 'weapon') { weaponIds.add(draft.avatarId); }
      else { roleIds.add(draft.avatarId); }
    }
    if (!current()) { throw new Error('已取消角色同步'); }
    const roster: CharacterListItem[] = await CharacterService.getInstance().fetchList(uid, undefined, current);
    const characters: Map<number, CharacterListItem> = new Map<number, CharacterListItem>();
    for (const character of roster) {
      if (!ids.has(character.id)) { continue; }
      if (characters.has(character.id)) { throw new Error('本次角色数据重复，请刷新后重试'); }
      characters.set(character.id, character);
    }
    if (characters.size !== ids.size) { throw new Error('本次角色数据不完整，原计划保持不变'); }
    for (const draft of saved) {
      if (draft.kind === 'weapon' && characters.get(draft.avatarId)?.weapon?.id !== draft.itemId) {
        throw new Error(`${draft.name} 已更换或缺失，原计划保持不变`);
      }
    }
    if (!current()) { throw new Error('已取消角色同步'); }
    const fresh: Map<string, CultivationDraft> = new Map<string, CultivationDraft>();
    const items: CharacterListItem[] = Array.from(characters.values());
    if (equipped) {
      const result: CultivationEquipmentDrafts = await CultivationService.fromEquippedCharacters(uid, items, false, current);
      for (const draft of result.drafts) { fresh.set(`${draft.kind}:${draft.avatarId}`, draft); }
    } else {
      for (const weaponOnly of [false, true]) {
        const wanted: Set<number> = weaponOnly ? weaponIds : roleIds;
        if (wanted.size === 0) { continue; }
        if (!current()) { throw new Error('已取消角色同步'); }
        const batch: CharacterListItem[] = items.filter((item: CharacterListItem): boolean => wanted.has(item.id));
        const drafts: CultivationDraft[] = await CultivationService.fromCharacters(uid, batch, weaponOnly, false, current);
        for (const draft of drafts) { fresh.set(`${draft.kind}:${draft.avatarId}`, draft); }
      }
    }
    if (!current()) { throw new Error('已取消角色同步'); }
    return saved.map((draft: CultivationDraft): CultivationDraft => {
      const progress: CultivationDraft | undefined = fresh.get(`${draft.kind}:${draft.avatarId}`);
      if (progress === undefined) { throw new Error(`${draft.name} 的角色或武器进度不完整`); }
      return CultivationService.mergeCurrent(draft, progress);
    });
  }

  /** Strict ID merge: changed equipment or missing talents aborts the whole refresh. Targets never move. */
  static mergeCurrent(saved: CultivationDraft, current: CultivationDraft): CultivationDraft {
    // Legacy edits can have unknown current values. Validate the complete result before publishing it.
    CultivationDraft.validate(current);
    if (saved.itemId !== current.itemId || saved.avatarId !== current.avatarId || saved.kind !== current.kind
      || (saved.sourceUid.length > 0 && saved.sourceUid !== current.sourceUid)) {
      throw new Error('同步角色、装备或 UID 与原计划不符；原目标保持不变');
    }
    const result: CultivationDraft = CultivationDraft.copy(saved);
    result.current = current.current; result.promote = current.promote;
    result.sourceUid = current.sourceUid; result.sourceAt = current.sourceAt;
    for (const skill of result.skills) {
      const latest: CultivationSkillDraft | undefined = current.skills.find((item: CultivationSkillDraft): boolean =>
        item.id === skill.id && item.groupId === skill.groupId);
      if (latest === undefined) { throw new Error('同步天赋不完整或映射已变更，未覆盖原计划'); }
      skill.current = latest.current;
    }
    CultivationDraft.validate(result);
    return result;
  }

  /** Refresh current progress for the project's avatar entries from the game record. */
  static async prepareProjectProgress(uid: string, entries: CultivateEntry[],
    isCurrent?: () => boolean): Promise<CultivationProgressUpdate> {
    if (!/^\d{9,10}$/.test(uid)) { throw new Error('请先登录并选择游戏 UID'); }
    const version: number = CultivationRepo.requireCurrent();
    const update: CultivationProgressUpdate = new CultivationProgressUpdate();
    const saved: CultivationDraft[] = [];
    const ids: Set<number> = new Set<number>();
    for (const entry of entries) {
      CultivationRepo.requireCurrent(entry.restoreVersion);
      if (entry.avatarId < 10000000) { continue; }
      try {
        const draft: CultivationDraft = CultivationDraft.decode(entry.inputJson);
        if (draft.kind !== 'avatar' || draft.itemId !== entry.avatarId || draft.avatarId !== entry.avatarId
          || (draft.sourceUid.length > 0 && draft.sourceUid !== uid)) {
          update.skipped++;
          continue;
        }
        draft.entryId = entry.id;
        draft.expectedInput = entry.inputJson;
        saved.push(draft);
        ids.add(draft.avatarId);
      } catch (e) { update.skipped++; }
    }
    const details: Map<number, CharacterDetail> = await CultivationService.fetchProgressDetails(uid, Array.from(ids), isCurrent);
    CultivationRepo.requireCurrent(version);
    const changed: CultivationDraft[] = [];
    for (const draft of saved) {
      const detail: CharacterDetail | undefined = details.get(draft.avatarId);
      const next: CultivationDraft | undefined = detail !== undefined
        ? CultivationService.progressFromDetail(draft, detail, uid) : undefined;
      if (next === undefined) { update.skipped++; }
      else { changed.push(next); }
    }
    update.entries = await CultivationService.calculate(changed);
    return update;
  }

  private static async fetchProgressDetails(uid: string, ids: number[], isCurrent?: () => boolean): Promise<Map<number, CharacterDetail>> {
    const details: Map<number, CharacterDetail> = new Map<number, CharacterDetail>();
    const duplicates: Set<number> = new Set<number>();
    for (let i: number = 0; i < ids.length; i += 20) {
      if (isCurrent !== undefined && !isCurrent()) { throw new Error('账号已切换，请重新选择角色'); }
      const batch: number[] = ids.slice(i, i + 20);
      const records: CharacterDetail[] = await CharacterService.getInstance().fetchDetail(uid, batch, undefined, isCurrent);
      if (isCurrent !== undefined && !isCurrent()) { throw new Error('账号已切换，请重新选择角色'); }
      for (const detail of records) {
        if (!batch.includes(detail.id) || duplicates.has(detail.id)) { continue; }
        if (details.has(detail.id)) { details.delete(detail.id); duplicates.add(detail.id); }
        else { details.set(detail.id, detail); }
      }
    }
    return details;
  }

  private static progressFromDetail(saved: CultivationDraft, detail: CharacterDetail, uid: string): CultivationDraft | undefined {
    const next: CultivationDraft = CultivationDraft.copy(saved);
    next.current = detail.level;
    next.promote = detail.promoteLevel;
    const skills: ResolvedAvatarSkill[] = SkillLevelService.resolve(detail);
    let changed: boolean = next.current !== saved.current || next.promote !== saved.promote;
    for (const input of next.skills) {
      const skill: ResolvedAvatarSkill | undefined = skills.find((value: ResolvedAvatarSkill): boolean => value.groupId === input.groupId);
      if (skill === undefined || skill.baseLevel < 1) { return undefined; }
      changed = changed || input.current !== skill.baseLevel;
      input.current = skill.baseLevel;
    }
    if (!changed) { return undefined; }
    next.sourceUid = uid;
    next.sourceAt = Date.now();
    try { CultivationDraft.validate(next); } catch (e) { return undefined; }
    return next;
  }

  /** Use the calculator's available catalog so inventory sync also works with an empty project. */
  static async inventoryCalculatorInputs(catalog: CalculateInventoryCatalog): Promise<CalAvatarDelta[]> {
    const deltas: CalAvatarDelta[] = [];
    for (const avatar of await WikiMetaService.getAvatars(false)) {
      if (!catalog.avatarIds.includes(avatar.id) || avatar.cultivationItems.length < 6) { continue; }
      const skills: AvatarSkillReference[] = SkillLevelService.referenceSkills(avatar.id);
      if (skills.length !== 3) { continue; }
      const delta: CalAvatarDelta = new CalAvatarDelta();
      delta.avatarId = avatar.id;
      delta.levelCurrent = 1;
      delta.levelTarget = 90;
      for (const reference of skills) {
        const skill: CalSkillDelta = new CalSkillDelta();
        skill.id = reference.groupId;
        skill.levelCurrent = 1;
        skill.levelTarget = 10;
        delta.skills.push(skill);
      }
      deltas.push(delta);
    }
    let weaponIndex: number = 0;
    for (const meta of await WikiMetaService.getWeapons()) {
      if (!catalog.weaponIds.includes(meta.id) || meta.rankLevel < 4 || meta.rankLevel > 5) { continue; }
      const weapon: CalWeaponDelta = new CalWeaponDelta();
      weapon.id = meta.id;
      weapon.levelCurrent = 1;
      weapon.levelTarget = 90;
      if (weaponIndex >= deltas.length) {
        const delta: CalAvatarDelta = new CalAvatarDelta();
        delta.levelTarget = 0;
        deltas.push(delta);
      }
      deltas[weaponIndex].weapon = weapon;
      weaponIndex++;
    }
    if (deltas.length === 0) { throw new Error('没有可用于同步库存的计算器目录'); }
    return deltas;
  }

  static calculatorInputs(drafts: CultivationDraft[], uid: string): CalAvatarDelta[] {
    const deltas: CalAvatarDelta[] = [];
    for (const draft of drafts) {
      CultivationDraft.validate(draft);
      if (draft.kind !== 'avatar' || draft.sourceUid !== uid || uid.length === 0) { continue; }
      const delta: CalAvatarDelta = new CalAvatarDelta();
      delta.avatarId = draft.avatarId; delta.levelCurrent = draft.current;
      delta.levelTarget = Math.max(draft.current, draft.target); delta.avatarPromoteLevel = draft.promote;
      delta.elementAttrId = draft.elementAttrId;
      for (const input of draft.skills) {
        const skill: CalSkillDelta = new CalSkillDelta();
        skill.id = input.groupId; skill.levelCurrent = input.current; skill.levelTarget = Math.max(input.current, input.target);
        delta.skills.push(skill);
      }
      const weapon: CultivationDraft | undefined = drafts.find((item: CultivationDraft): boolean =>
        item.kind === 'weapon' && item.avatarId === draft.avatarId && item.sourceUid === uid);
      if (weapon !== undefined) {
        const target: CalWeaponDelta = new CalWeaponDelta();
        target.id = weapon.itemId; target.levelCurrent = weapon.current;
        target.levelTarget = Math.max(weapon.current, weapon.target); target.weaponPromoteLevel = weapon.promote;
        delta.weapon = target;
      }
      deltas.push(delta);
    }
    if (deltas.length === 0) { throw new Error('当前项目没有此 UID 的完整角色计划；请先从角色页同步并保存目标'); }
    return deltas;
  }

  private static avatarItems(draft: CultivationDraft, meta: WikiAvatarMeta): CalItem[] {
    const delta: CalAvatarDelta = new CalAvatarDelta();
    delta.avatarId = draft.itemId; delta.levelCurrent = draft.current;
    delta.levelTarget = Math.max(draft.current, draft.target); delta.elementAttrId = draft.elementAttrId;
    delta.avatarPromoteLevel = draft.promote;
    delta.avatarTargetPromoteLevel = Math.max(draft.promote, draft.targetPromote);
    for (const input of draft.skills) {
      const skill: CalSkillDelta = new CalSkillDelta();
      skill.id = input.id; skill.levelCurrent = input.current; skill.levelTarget = Math.max(input.current, input.target);
      delta.skills.push(skill);
    }
    return OfflineCultivationService.avatarItems(delta, meta);
  }

  static async calculate(drafts: CultivationDraft[]): Promise<CultivationPreparedEntry[]> {
    if (drafts.length === 0) { return []; }
    const version: number = CultivationRepo.requireCurrent();
    // Freeze the reviewed inputs before the first asynchronous metadata read.
    const rows: CultivationDraft[] = drafts.map((draft: CultivationDraft): CultivationDraft => {
      CultivationDraft.validate(draft);
      return CultivationDraft.copy(draft);
    });
    const avatars: Map<number, WikiAvatarMeta> = new Map<number, WikiAvatarMeta>();
    const weapons: Map<number, WikiWeaponMeta> = new Map<number, WikiWeaponMeta>();
    if (rows.some((draft: CultivationDraft): boolean => draft.kind === 'avatar')) {
      for (const avatar of await WikiMetaService.getAvatars(false)) { avatars.set(avatar.id, avatar); }
    }
    if (rows.some((draft: CultivationDraft): boolean => draft.kind === 'weapon')) {
      for (const weapon of await WikiMetaService.getWeapons()) { weapons.set(weapon.id, weapon); }
    }
    const results: CultivationPreparedEntry[] = [];
    CultivationRepo.requireCurrent(version);
    for (const draft of rows) {
      const entry: CultivationPreparedEntry = new CultivationPreparedEntry();
      entry.draft = draft;
      if (draft.kind === 'weapon') {
        const meta: WikiWeaponMeta | undefined = weapons.get(draft.itemId);
        if (meta === undefined) { throw new Error('武器元数据不可用'); }
        const weapon: CalWeaponDelta = new CalWeaponDelta();
        weapon.id = draft.itemId; weapon.levelCurrent = draft.current;
        weapon.levelTarget = Math.max(draft.current, draft.target);
        weapon.weaponPromoteLevel = draft.promote;
        weapon.weaponTargetPromoteLevel = Math.max(draft.promote, draft.targetPromote);
        entry.items = OfflineCultivationService.weaponItems(weapon, meta);
      } else {
        const meta: WikiAvatarMeta | undefined = avatars.get(draft.itemId);
        if (meta === undefined) { throw new Error('角色养成材料结果不完整'); }
        entry.items = CultivationService.avatarItems(draft, meta);
      }
      results.push(entry);
    }
    await CultivationService.decorateMaterials(results.map((entry: CultivationPreparedEntry): CalItem[] => entry.items));
    CultivationRepo.requireCurrent(version);
    return results;
  }

  private static async decorateMaterials(groups: CalItem[][]): Promise<void> {
    const materials: Map<number, MetaMaterial> = await WikiMetaService.getMaterials();
    let inventory: Map<number, MetaMaterial> | undefined = undefined;
    for (const group of groups) {
      for (const item of group) {
        if (!materials.has(item.id) && inventory === undefined) {
          inventory = await BackpackService.cultivationMaterialMetadata()
            .catch((): Map<number, MetaMaterial> => new Map<number, MetaMaterial>());
        }
        const meta: MetaMaterial | undefined = materials.get(item.id) ?? inventory?.get(item.id);
        item.name = meta?.n ?? `材料 ${item.id}`;
        item.icon = meta?.i ?? '';
      }
    }
  }

  /** Accept only the historical omission, never a general difference against newer metadata. */
  private static missingExperience(entry: CultivateEntry, avatar: WikiAvatarMeta): CultivationExperienceRepair | undefined {
    if (!Number.isSafeInteger(entry.id) || entry.id <= 0 || entry.avatarId < 10000000 ||
      entry.level >= 90 || entry.targetLevel <= 90 || !entry.inputJson) { return undefined; }
    const draft: CultivationDraft = CultivationDraft.decode(entry.inputJson);
    if (draft.kind !== 'avatar' || draft.itemId !== entry.avatarId || draft.avatarId !== entry.avatarId ||
      draft.current !== entry.level || draft.target !== entry.targetLevel || draft.entryId !== 0 || draft.expectedInput !== '' ||
      draft.name !== entry.name || draft.icon !== entry.icon || !Number.isSafeInteger(draft.elementAttrId) ||
      draft.elementAttrId < 0 || (draft.sourceUid.length > 0 && !/^\d{9,10}$/.test(draft.sourceUid))) { return undefined; }
    const skills: AvatarSkillReference[] = SkillLevelService.referenceSkills(draft.avatarId);
    if (skills.length !== 3 || !skills.every((skill: AvatarSkillReference): boolean =>
      draft.skills.some((input: CultivationSkillDraft): boolean =>
        input.id === skill.groupId && input.groupId === skill.groupId))) { return undefined; }
    const saved: Map<number, number> = new Map<number, number>();
    for (const item of entry.items) {
      if (!Number.isSafeInteger(item.id) || item.id <= 0 || item.itemId === 104003 || saved.has(item.itemId) ||
        !Number.isSafeInteger(item.count) || item.count <= 0) {
        return undefined;
      }
      saved.set(item.itemId, item.count);
    }
    const items: CalItem[] = CultivationService.avatarItems(draft, avatar);
    const books: CalItem | undefined = items.find((item: CalItem): boolean => item.id === 104003);
    const mora: CalItem | undefined = items.find((item: CalItem): boolean => item.id === 202);
    if (books === undefined || mora === undefined || mora.num - (saved.get(202) ?? 0) !== books.num * 4000) {
      return undefined;
    }
    saved.delete(202);
    for (const item of items) {
      if (item.id === 104003 || item.id === 202) { continue; }
      if (saved.get(item.id) !== item.num) { return undefined; }
      saved.delete(item.id);
    }
    return saved.size === 0 ? new CultivationExperienceRepair(entry, books, mora) : undefined;
  }

  /** One local review owns the snapshot through confirmation. Cancellation never starts a transaction. */
  static async repairLegacyExperience(project: CultivateProject, displayed: CultivateEntry[],
    confirm: (repairs: CultivationExperienceRepair[]) => Promise<boolean>, current: () => boolean): Promise<number> {
    if (!current()) { return -1; }
    CultivationRepo.requireCurrent(project.restoreVersion);
    const expected: CultivateEntry[] = await CultivationRepo.reviewEntries(project.id, displayed);
    if (!current()) { return -1; }
    const avatars: Map<number, WikiAvatarMeta> = new Map<number, WikiAvatarMeta>();
    for (const avatar of await WikiMetaService.getAvatars(false)) { avatars.set(avatar.id, avatar); }
    const repairs: CultivationExperienceRepair[] = [];
    for (const entry of expected) {
      const meta: WikiAvatarMeta | undefined = avatars.get(entry.avatarId);
      if (meta === undefined) { continue; }
      try {
        const repair: CultivationExperienceRepair | undefined = CultivationService.missingExperience(entry, meta);
        if (repair !== undefined) { repairs.push(repair); }
      } catch (_) { /* Unsupported snapshots or incomplete local material tables are never reconstructed. */ }
    }
    if (!current()) { return -1; }
    if (repairs.length === 0) { return 0; }
    await CultivationService.decorateMaterials(repairs.map((repair: CultivationExperienceRepair): CalItem[] =>
      [repair.books, repair.mora]));
    if (!current() || (await confirm(repairs)) !== true || !current()) { return -1; }
    await CultivationRepo.repairExperience(project, expected, repairs);
    CultivationService.notifyEntriesChanged();
    return repairs.length;
  }

  /** Windows resolves replacement by item ID. One copy survives only if the final goal still needs materials. */
  static async reviewOverwrite(project: CultivateProject | undefined,
    prepared: CultivationPreparedEntry[]): Promise<CultivationSaveReview> {
    const version: number = CultivationRepo.requireCurrent(project?.restoreVersion);
    const review: CultivationSaveReview = new CultivationSaveReview();
    review.project = project;
    review.overwrite = true;
    const needed: Map<number, boolean> = new Map<number, boolean>();
    for (const entry of prepared) {
      CultivationRepo.requireCurrent(entry.restoreVersion);
      if (entry.draft.entryId > 0) { continue; }
      const id: number = entry.draft.itemId;
      if (needed.has(id)) { review.repeated++; }
      needed.set(id, entry.items.some((item: CalItem): boolean => item.num > 0));
    }
    if (project === undefined || needed.size === 0) { return review; }
    review.existing = await CultivationRepo.matchingEntries(project.id, Array.from(needed.keys()));
    CultivationRepo.requireCurrent(version);
    for (const entry of review.existing) {
      if (needed.get(entry.avatarId)) {
        review.updated++;
        needed.set(entry.avatarId, false);
      } else { review.removed++; }
    }
    return review;
  }

  static async save(projectId: number, prepared: CultivationPreparedEntry[], overwrite: boolean,
    createNew: boolean = false, review?: CultivationSaveReview): Promise<CultivationSaveReport> {
    const report: CultivationSaveReport = await CultivationRepo.saveDrafts(projectId, prepared, overwrite, createNew, review);
    if (report.added + report.updated + report.removed > 0) { CultivationService.notifyEntriesChanged(); }
    return report;
  }

  static async createProject(name: string, offset: number, restoreVersion: number): Promise<CultivateProject> {
    const project: CultivateProject = await CultivationRepo.createProject(name, offset, restoreVersion);
    CultivationService.notifyEntriesChanged();
    return project;
  }

  static async deleteProject(project: CultivateProject): Promise<void> {
    await CultivationRepo.deleteProject(project.id, project);
    CultivationService.notifyEntriesChanged();
  }

  static async toggleItem(entry: CultivateEntry, item: CultivateEntryItem, project: CultivateProject): Promise<number> {
    await CultivationRepo.toggleItem(entry, item, project);
    return CultivationService.notifyEntriesChanged();
  }

  static async removeEntry(entryId: number, expected?: CultivateEntry): Promise<void> {
    await CultivationRepo.removeEntry(entryId, expected);
    CultivationService.notifyEntriesChanged();
  }

  /** 目标和材料清单提交后，通知养成页及两处周历刷新。 */
  private static notifyEntriesChanged(): number {
    const version: number = AppStorage.get<number>('cultivationDataVersion') ?? 0;
    AppStorage.setOrCreate<number>('cultivationDataVersion', version + 1);
    return version + 1;
  }
}
