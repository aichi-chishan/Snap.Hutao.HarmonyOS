import { CultivationBatchField, CultivationBatchTargets, CultivationDraft, CultivationSaveMode } from '../model/CultivationDraft';
import { CultivationEquipmentDrafts, CultivationService } from '../service/CultivationService';
import { CharacterService } from '../service/CharacterService';
import { CharacterDetail, CharacterListItem } from '../model/CharacterData';
import { CultivateEntry, CultivateProject, CultivationRepo, CultivationPreparedEntry, CultivationSaveReport, CultivationSaveReview } from '../data/repo/CultivationRepo';
import { UserService } from '../service/UserService';
import { PreferencesStore } from '../data/prefs/PreferencesStore';

const BATCH_TARGET_KEY: string = 'cultivation.batch_targets.v1';

/** One visible editor page per character. Keep the adjacent equipped weapon with its owner. */
class CultivationEditorGroup {
  label: string;
  slots: number[];

  constructor(label: string, first: number) {
    this.label = label;
    this.slots = [first];
  }
}

@Observed
export class CultivationDraftViewModel {
  drafts: CultivationDraft[] = [];
  projects: CultivateProject[] = [];
  projectId: number = 0;
  saveMode: CultivationSaveMode = CultivationSaveMode.Preserve;
  batchTargets: CultivationBatchTargets | undefined = undefined;
  batchSkipped: number = 0;
  busy: boolean = false;
  message: string = '';
  preview: CultivationPreparedEntry[] = [];
  saved: boolean = false;
  fromArchive: boolean = false;
  private revision: number = 0;
  private groups: CultivationEditorGroup[] = [];
  groupIndex: number = 0;
  groupLabels: string[] = [];
  fieldVersion: number = 0;
  previewVersion: number = 0;
  hasRepeatedItems: boolean = false;
  private scope: string = '';
  private equipmentPlanning: boolean = false;

  private static accountScope(): string {
    const users: UserService = UserService.getInstance();
    return `${users.sessionRevision()}:${users.getCurrentUser()?.id ?? 0}:${AppStorage.get<string>('currentUid') ?? ''}`;
  }

  cancel(): void {
    this.revision++;
    this.groups = []; this.groupLabels = []; this.groupIndex = 0; this.hasRepeatedItems = false; this.fieldVersion++;
    this.drafts = []; this.preview = []; this.busy = false; this.saved = false;
    this.batchTargets = undefined; this.batchSkipped = 0; this.equipmentPlanning = false; this.fromArchive = false;
  }

  private active(revision: number): boolean {
    return revision === this.revision && this.scope === CultivationDraftViewModel.accountScope();
  }

  private indexGroups(): void {
    const groups: CultivationEditorGroup[] = [];
    const drafts: CultivationDraft[] = this.drafts;
    const seen: Set<number> = new Set<number>();
    for (let index: number = 0; index < drafts.length; index++) {
      const draft: CultivationDraft = drafts[index];
      const previous: CultivationDraft | undefined = index > 0 ? drafts[index - 1] : undefined;
      if (draft.kind === 'weapon' && previous?.kind === 'avatar' && previous.avatarId === draft.avatarId) {
        groups[groups.length - 1].slots.push(index);
      } else {
        groups.push(new CultivationEditorGroup(draft.name || `#${draft.itemId}`, index));
      }
      seen.add(draft.itemId);
    }
    this.groups = groups;
    this.hasRepeatedItems = seen.size < drafts.length;
    this.groupLabels = groups.map((item: CultivationEditorGroup, index: number): string =>
      `${index + 1} / ${groups.length} · ${item.label}`);
  }

  get groupCount(): number { return this.groups.length; }

  showGroup(index: number): void {
    if (this.busy || this.saved || !Number.isInteger(index) || index < 0 || index >= this.groups.length ||
      index === this.groupIndex) { return; }
    this.groupIndex = index;
    this.fieldVersion++;
  }

  visibleSlots(): number[] {
    return this.groups[this.groupIndex]?.slots ?? [];
  }

  visiblePreview(): CultivationPreparedEntry[] {
    if (!this.preview.length) { return []; }
    const prepared: CultivationPreparedEntry[] = this.preview;
    return this.visibleSlots().map((index: number): CultivationPreparedEntry => prepared[index]);
  }

  async begin(drafts: CultivationDraft[], projectId: number = 0): Promise<void> {
    this.cancel();
    this.scope = CultivationDraftViewModel.accountScope();
    const revision: number = this.revision;
    this.busy = true; this.message = ''; this.saveMode = CultivationSaveMode.Preserve;
    try {
      const projects: CultivateProject[] = await CultivationRepo.getProjects();
      if (!this.active(revision)) { return; }
      this.projects = projects;
      const preferredId: number = projectId > 0 ? projectId : PreferencesStore.getNumber('cultivation.current_project_id', 0);
      this.projectId = projects.some((project: CultivateProject): boolean => project.id === preferredId)
        ? preferredId : projects[0]?.id ?? 0;
      this.drafts = drafts.map((draft: CultivationDraft): CultivationDraft => CultivationDraft.copy(draft));
      this.indexGroups();
    } catch (e) { if (this.active(revision)) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async characters(uid: string, characters: CharacterListItem[], weaponOnly: boolean = false): Promise<void> {
    this.cancel(); this.scope = CultivationDraftViewModel.accountScope();
    const revision: number = this.revision;
    this.busy = true; this.message = '正在同步准确的当前进度';
    try {
      const drafts: CultivationDraft[] = await CultivationService.fromCharacters(uid, characters, weaponOnly, true,
        (): boolean => this.active(revision));
      if (!this.active(revision)) { return; }
      await this.begin(drafts);
    } catch (e) { if (this.active(revision)) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async archived(uid: string, characters: CharacterListItem[], details: Map<number, CharacterDetail>,
    target: string, batch: boolean): Promise<void> {
    this.cancel();
    this.scope = CultivationDraftViewModel.accountScope();
    const revision: number = this.revision;
    this.busy = true;
    this.message = '';
    try {
      const result: CultivationEquipmentDrafts = await CultivationService.fromArchive(uid, characters, details, target, batch);
      if (!this.active(revision)) { return; }
      if (!result.drafts.length) { throw new Error('快照没有可规划的完整目标'); }
      const opening: Promise<void> = this.begin(result.drafts);
      const opened: number = this.revision;
      await opening;
      if (!this.active(opened) || !this.drafts.length) { return; }
      this.fromArchive = true;
      this.batchTargets = batch ? CultivationBatchTargets.load(PreferencesStore.getString(BATCH_TARGET_KEY, '')) : undefined;
      this.batchSkipped = result.skippedNames.length;
      this.message = '已读取离线快照，请核对历史进度并补全未知等级';
      if (this.batchSkipped > 0) { this.message += `。已跳过 ${this.batchSkipped} 个进度不完整的角色`; }
    } catch (error) { if (this.active(revision)) { this.message = (error as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async characterAndWeapon(uid: string, character: CharacterListItem): Promise<void> {
    await this.prepareEquipped(uid, [character], false);
  }

  async batchCharacters(uid: string, characters: CharacterListItem[]): Promise<void> {
    await this.prepareEquipped(uid, characters, true);
  }

  private async prepareEquipped(uid: string, characters: CharacterListItem[], sharedTargets: boolean,
    projectId: number = 0, skipIncomplete: boolean = sharedTargets): Promise<void> {
    this.cancel(); this.scope = CultivationDraftViewModel.accountScope();
    const revision: number = this.revision;
    this.busy = true; this.message = '正在读取角色与当前装备武器';
    try {
      if (uid !== (AppStorage.get<string>('currentUid') ?? '')) { throw new Error('角色所属 UID 已切换'); }
      const result: CultivationEquipmentDrafts = await CultivationService.fromEquippedCharacters(uid, characters, skipIncomplete,
        (): boolean => this.active(revision));
      if (!this.active(revision)) { return; }
      if (result.drafts.length === 0) { throw new Error('没有可规划的角色，缺少准确的角色或武器进度'); }
      const targets: CultivationBatchTargets | undefined = sharedTargets
        ? CultivationBatchTargets.load(PreferencesStore.getString(BATCH_TARGET_KEY, '')) : undefined;
      const opening: Promise<void> = this.begin(result.drafts, projectId);
      const openedRevision: number = this.revision;
      await opening;
      if (!this.active(openedRevision) || this.drafts.length === 0) { return; }
      this.equipmentPlanning = true;
      this.batchTargets = targets;
      this.batchSkipped = result.skippedNames.length;
      if (result.skippedNames.length > 0) {
        this.message = `已跳过 ${result.skippedNames.length} 个进度不完整的角色：${result.skippedNames.slice(0, 6).join('、')}`;
        if (result.skippedNames.length > 6) { this.message += '等'; }
      }
    } catch (e) { if (this.active(revision)) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  /** Selection order and equipment belong to the roster the user saw, never to a later response's order. */
  async selectedTargets(uid: string, ids: number[], projectId: number = 0,
    expectedWeapons?: Map<number, number>): Promise<void> {
    this.cancel(); this.scope = CultivationDraftViewModel.accountScope();
    const revision: number = this.revision;
    const current = (): boolean => this.active(revision);
    this.busy = true; this.message = '正在准备可编辑目标';
    try {
      const drafts: CultivationDraft[] = [];
      const wanted: Set<number> = new Set<number>(ids);
      if (!ids.length || wanted.size !== ids.length) { throw new Error('请重新选择角色'); }
      if (uid.length > 0) {
        if (uid !== (AppStorage.get<string>('currentUid') ?? '')) { throw new Error('角色所属 UID 已切换'); }
        const characters: CharacterListItem[] = await CharacterService.getInstance().fetchList(uid, undefined, current);
        if (!current()) { return; }
        const byId: Map<number, CharacterListItem> = new Map<number, CharacterListItem>();
        for (const character of characters) {
          if (!wanted.has(character.id)) { continue; }
          if (byId.has(character.id)) { throw new Error('本次角色数据重复，请刷新后重试'); }
          byId.set(character.id, character);
        }
        const selected: CharacterListItem[] = [];
        for (const id of ids) {
          const character: CharacterListItem | undefined = byId.get(id);
          if (character === undefined) { throw new Error('本次角色数据不完整，未创建不完整草稿'); }
          if (expectedWeapons !== undefined &&
            (character.weapon.id <= 0 || expectedWeapons.get(id) !== character.weapon.id)) {
            throw new Error('装备已变化或缺失，请刷新角色后重新选择');
          }
          selected.push(character);
        }
        if (expectedWeapons !== undefined) {
          await this.prepareEquipped(uid, selected, selected.length > 1, projectId, false);
          return;
        }
        const synced: CultivationDraft[] = await CultivationService.fromCharacters(uid, selected, false, true, current);
        for (const draft of synced) { drafts.push(draft); }
      } else {
        for (const id of ids) {
          if (!current()) { return; }
          drafts.push(await CultivationService.offlineAvatar(id));
        }
      }
      if (current()) { await this.begin(drafts, projectId); }
    } catch (e) { if (current()) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async offline(kind: string, id: number): Promise<void> {
    this.cancel(); this.scope = CultivationDraftViewModel.accountScope();
    const revision: number = this.revision; this.busy = true; this.message = '';
    try {
      const draft: CultivationDraft = kind === 'weapon' ? await CultivationService.offlineWeapon(id) : await CultivationService.offlineAvatar(id);
      if (this.active(revision)) { await this.begin([draft]); }
    } catch (e) { if (this.active(revision)) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async edit(entry: CultivateEntry): Promise<void> {
    try {
      const draft: CultivationDraft = CultivationDraft.decode(entry.inputJson);
      draft.entryId = entry.id; draft.expectedInput = entry.inputJson;
      await this.begin([draft], entry.projectId);
      this.message = '保存后仅保留数量未变材料的备齐标记；数量变化的材料需要重新确认';
    } catch (e) {
      this.cancel(); this.scope = CultivationDraftViewModel.accountScope();
      if (entry.inputJson.length > 0) { this.message = (e as Error).message; return; }
      const revision: number = this.revision;
      this.busy = true;
      try {
        const draft: CultivationDraft = entry.avatarId >= 10000000
          ? await CultivationService.offlineAvatar(entry.avatarId) : await CultivationService.offlineWeapon(entry.avatarId);
        if (!this.active(revision)) { return; }
        draft.entryId = entry.id; draft.expectedInput = entry.inputJson;
        draft.current = entry.level; draft.target = entry.targetLevel;
        draft.promote = -1; draft.targetPromote = CultivationDraft.promoteFor(entry.targetLevel, draft.maxLevel);
        for (const skill of draft.skills) { skill.current = 0; skill.target = 0; }
        await this.begin([draft], entry.projectId);
        this.message = '旧计划缺少完整输入。请确认当前突破与每项天赋当前/目标等级；未知值留空，原计划仍保留';
      } catch (failure) { if (this.active(revision)) { this.message = (failure as Error).message; } }
      finally { if (revision === this.revision) { this.busy = false; } }
    }
  }

  change(index: number, field: string, text: string, skillIndex: number = -1, fieldVersion?: number): void {
    if (fieldVersion !== undefined && (fieldVersion !== this.fieldVersion || !this.visibleSlots().includes(index))) { return; }
    if (this.busy || this.saved || index < 0 || index >= this.drafts.length) { return; }
    const value: number = /^\d+$/.test(text) ? Number(text) : -1;
    const draft: CultivationDraft = CultivationDraft.copy(this.drafts[index]);
    if (skillIndex >= draft.skills.length || skillIndex < -1) { return; }
    if (skillIndex >= 0) {
      if (field === 'current') { draft.skills[skillIndex].current = value; }
      else { draft.skills[skillIndex].target = value; }
    } else if (field === 'current') { draft.current = value; }
    else if (field === 'target') { draft.target = value; draft.targetPromote = CultivationDraft.promoteFor(value, draft.maxLevel); }
    else if (field === 'promote') { draft.promote = value; }
    else if (field === 'targetPromote') { draft.targetPromote = value; }
    if (field === 'current' || field === 'promote') { draft.sourceAt = 0; }
    this.drafts[index] = draft; this.drafts = this.drafts.slice(); this.preview = [];
  }

  changeBatchTarget(field: CultivationBatchField, text: string): void {
    if (this.busy || this.saved || this.batchTargets === undefined) { return; }
    const targets: CultivationBatchTargets = new CultivationBatchTargets();
    targets.levels = this.batchTargets.levels.slice();
    targets.levels[field] = /^\d+$/.test(text) ? Number(text) : -1;
    this.batchTargets = targets;
    this.preview = [];
  }

  async calculate(): Promise<void> {
    if (this.busy || this.saved || this.drafts.length === 0) { return; }
    const revision: number = this.revision;
    this.busy = true; this.preview = [];
    try {
      const targets: CultivationBatchTargets | undefined = this.batchTargets;
      const drafts: CultivationDraft[] = targets === undefined ? this.drafts : CultivationService.applyBatchTargets(this.drafts, targets);
      const preview: CultivationPreparedEntry[] = await CultivationService.calculate(drafts);
      if (!this.active(revision)) { return; }
      this.previewVersion++;
      this.preview = preview;
      if (targets !== undefined) { PreferencesStore.setString(BATCH_TARGET_KEY, JSON.stringify(targets.levels)); }
      this.message = '材料预览已更新，确认项目与重复条目策略后保存';
    } catch (e) { if (this.active(revision)) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async sync(uid: string): Promise<void> {
    if (this.fromArchive || this.busy || this.saved || uid.length === 0 || this.drafts.length === 0) { return; }
    const revision: number = this.revision;
    this.busy = true;
    try {
      if (uid !== (AppStorage.get<string>('currentUid') ?? '')) { throw new Error('角色所属 UID 已切换'); }
      const current = (): boolean => this.active(revision);
      if (!current()) { return; }
      const characters: CharacterListItem[] = await CharacterService.getInstance().fetchList(uid, undefined, current);
      if (!this.active(revision)) { return; }
      let equippedDrafts: CultivationDraft[] | undefined = undefined;
      if (this.equipmentPlanning) {
        const ids: Set<number> = new Set<number>(this.drafts.map((draft: CultivationDraft): number => draft.avatarId));
        const selected: CharacterListItem[] = characters.filter((character: CharacterListItem): boolean => ids.has(character.id));
        const result: CultivationEquipmentDrafts = await CultivationService.fromEquippedCharacters(uid, selected, false,
          (): boolean => this.active(revision));
        equippedDrafts = result.drafts;
      }
      const updated: CultivationDraft[] = [];
      for (const draft of this.drafts) {
        if (draft.sourceUid.length > 0 && draft.sourceUid !== uid) { throw new Error('请切换回此计划所属 UID 后同步'); }
        if (equippedDrafts !== undefined) {
          const paired: CultivationDraft | undefined = equippedDrafts.find((item: CultivationDraft): boolean =>
            item.avatarId === draft.avatarId && item.kind === draft.kind);
          if (paired === undefined) { throw new Error(`${draft.name} 的角色或武器进度不完整`); }
          updated.push(CultivationService.mergeCurrent(draft, paired));
          continue;
        }
        const character: CharacterListItem | undefined = characters.find((item: CharacterListItem): boolean => item.id === draft.avatarId);
        if (character === undefined) { throw new Error(`${draft.name} 不在本次完整角色数据中，原计划保持不变`); }
        const fresh: CultivationDraft[] = await CultivationService.fromCharacters(uid, [character],
          draft.kind === 'weapon', false, current);
        updated.push(CultivationService.mergeCurrent(draft, fresh[0]));
      }
      if (!this.active(revision)) { return; }
      this.drafts = updated; this.preview = []; this.fieldVersion++;
      this.indexGroups();
      this.message = '已刷新当前进度，所选目标保持不变；计算预览并保存后才会更新计划';
    } catch (e) { if (this.active(revision)) { this.message = `同步未应用：${(e as Error).message}`; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async save(confirmOverwrite?: (review: CultivationSaveReview) => Promise<boolean>): Promise<boolean> {
    if (this.busy || this.saved || this.preview.length !== this.drafts.length || this.preview.length === 0) { return false; }
    const revision: number = this.revision;
    if (!this.active(revision)) { this.message = '账号已切换，请重新打开目标编辑'; return false; }
    this.busy = true;
    try {
      const projectId: number = this.projectId;
      const mode: CultivationSaveMode = this.saveMode;
      const prepared: CultivationPreparedEntry[] = this.preview;
      const project: CultivateProject | undefined = this.projects.find((item: CultivateProject): boolean => item.id === projectId);
      if (projectId !== 0 && project === undefined) { throw new Error('请重新选择项目'); }
      const owns = (): boolean => this.active(revision) && !UserService.getInstance().isSessionTransitionPending() &&
        this.projectId === projectId && this.saveMode === mode && this.preview === prepared;
      let review: CultivationSaveReview = new CultivationSaveReview();
      review.project = project;
      if (mode === CultivationSaveMode.Overwrite && prepared.some((entry: CultivationPreparedEntry): boolean =>
        entry.draft.entryId === 0)) {
        review = await CultivationService.reviewOverwrite(project, prepared);
        if (!owns()) { return false; }
        if (review.existing.length > 0 || review.repeated > 0) {
          if (confirmOverwrite === undefined || !await confirmOverwrite(review)) { return false; }
        }
      }
      if (!owns()) { return false; }
      const report: CultivationSaveReport = await CultivationService.save(projectId, prepared,
        mode === CultivationSaveMode.Overwrite, mode === CultivationSaveMode.CreateNew, review);
      if (!this.active(revision)) { return false; }
      this.saved = true;
      this.message = `新增 ${report.added} · 更新 ${report.updated} · 移除 ${report.removed} · 跳过 ${report.skipped}\n${report.details.join('\n')}`;
      if (this.batchSkipped > 0) { this.message += `\n另有 ${this.batchSkipped} 个角色缺少准确进度，未纳入本批`; }
      return true;
    } catch (e) {
      if (this.active(revision)) { this.message = `保存失败，原计划未修改：${(e as Error).message}`; }
      return false;
    } finally { if (revision === this.revision) { this.busy = false; } }
  }
}
