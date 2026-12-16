import { CultivationBatchField, CultivationBatchTargets, CultivationDraft, CultivationSaveMode } from '../model/CultivationDraft';
import { CultivationEquipmentDrafts, CultivationService } from '../service/CultivationService';
import { CharacterService } from '../service/CharacterService';
import { CharacterDetail, CharacterListItem } from '../model/CharacterData';
import { CultivateEntry, CultivateProject, CultivationRepo, CultivationPreparedEntry, CultivationSaveReport, CultivationSaveReview } from '../data/repo/CultivationRepo';
import { UserService } from '../service/UserService';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';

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
  usingCachedProgress: boolean = false;
  selectionUnavailable: boolean = false;
  private selectionCurrent: (() => boolean) | undefined = undefined;
  private revision: number = 0;
  private groups: CultivationEditorGroup[] = [];
  groupIndex: number = 0;
  groupLabels: string[] = [];
  fieldVersion: number = 0;
  previewVersion: number = 0;
  hasRepeatedItems: boolean = false;
  private scope: string = '';
  private restoreVersion: number = DatabaseRestoreState.version();
  private equipmentPlanning: boolean = false;

  private static accountScope(): string {
    const users: UserService = UserService.getInstance();
    return `${users.sessionRevision()}:${users.getCurrentUser()?.id ?? 0}:${AppStorage.get<string>('currentUid') ?? ''}`;
  }

  cancel(): void {
    this.revision++;
    this.restoreVersion = DatabaseRestoreState.version();
    this.groups = []; this.groupLabels = []; this.groupIndex = 0; this.hasRepeatedItems = false; this.fieldVersion++;
    this.drafts = []; this.preview = []; this.busy = false; this.saved = false;
    this.projects = []; this.projectId = 0; this.message = '';
    this.usingCachedProgress = false; this.selectionUnavailable = false; this.selectionCurrent = undefined;
    this.batchTargets = undefined; this.batchSkipped = 0; this.equipmentPlanning = false; this.fromArchive = false;
  }

  private active(revision: number): boolean {
    return revision === this.revision && this.acceptsDatabase(this.restoreVersion) &&
      this.scope === CultivationDraftViewModel.accountScope();
  }

  private acceptsSelection(): boolean {
    if (!this.selectionCurrent || this.selectionCurrent()) { return true; }
    this.selectionUnavailable = true;
    this.preview = [];
    return false;
  }

  private acceptsDatabase(version: number): boolean {
    if (DatabaseRestoreState.current(version)) { return true; }
    this.message = DatabaseRestoreState.version() < 0 ? '正在还原备份，请稍后重试' : '备份已还原，请重新打开目标编辑';
    return false;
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

  async begin(drafts: CultivationDraft[], projectId: number = 0, selectionCurrent?: () => boolean,
    cachedProgress: boolean = false): Promise<void> {
    this.cancel();
    this.selectionCurrent = selectionCurrent;
    if (!this.acceptsSelection()) { return; }
    if (!this.acceptsDatabase(this.restoreVersion)) { return; }
    this.scope = CultivationDraftViewModel.accountScope();
    const revision: number = this.revision;
    this.busy = true; this.message = ''; this.saveMode = CultivationSaveMode.Preserve;
    try {
      const projects: CultivateProject[] = await CultivationRepo.getProjects();
      if (!this.active(revision) || !this.acceptsSelection()) { return; }
      if ((projectId > 0 && !projects.some((project: CultivateProject): boolean => project.id === projectId)) ||
        (selectionCurrent !== undefined && projectId === 0 && projects.length > 0)) {
        this.selectionUnavailable = true;
        return;
      }
      this.projects = projects;
      const preferredId: number = projectId > 0 ? projectId : PreferencesStore.getNumber('cultivation.current_project_id', 0);
      this.projectId = projects.some((project: CultivateProject): boolean => project.id === preferredId)
        ? preferredId : projects[0]?.id ?? 0;
      this.drafts = drafts.map((draft: CultivationDraft): CultivationDraft => CultivationDraft.copy(draft));
      this.usingCachedProgress = cachedProgress;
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
    projectId: number = 0, skipIncomplete: boolean = sharedTargets, selectionCurrent?: () => boolean): Promise<void> {
    this.cancel(); this.scope = CultivationDraftViewModel.accountScope();
    this.selectionCurrent = selectionCurrent;
    const revision: number = this.revision;
    this.busy = true; this.message = '正在读取角色与当前装备武器';
    try {
      if (uid !== (AppStorage.get<string>('currentUid') ?? '')) { throw new Error('角色所属 UID 已切换'); }
      const result: CultivationEquipmentDrafts = await CultivationService.fromEquippedCharacters(uid, characters, skipIncomplete,
        (): boolean => this.active(revision) && this.acceptsSelection());
      if (!this.active(revision) || !this.acceptsSelection()) { return; }
      if (result.drafts.length === 0) { throw new Error('没有可规划的角色，缺少准确的角色或武器进度'); }
      const targets: CultivationBatchTargets | undefined = sharedTargets
        ? CultivationBatchTargets.load(PreferencesStore.getString(BATCH_TARGET_KEY, '')) : undefined;
      const opening: Promise<void> = this.begin(result.drafts, projectId, selectionCurrent);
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
    } catch (e) {
      if (this.active(revision)) {
        if (selectionCurrent) { this.selectionUnavailable = true; this.message = ''; }
        else { this.message = (e as Error).message; }
      }
    }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  /** Selection order and equipment belong to the roster the user saw, never to a later response's order. */
  async selectedTargets(uid: string, ids: number[], projectId: number = 0,
    expectedWeapons?: Map<number, number>, cachedOnly: boolean = false, selectionCurrent?: () => boolean): Promise<void> {
    this.cancel(); this.scope = CultivationDraftViewModel.accountScope();
    this.selectionCurrent = selectionCurrent;
    const revision: number = this.revision;
    const current = (): boolean => this.active(revision) && this.acceptsSelection() &&
      !UserService.getInstance().isSessionTransitionPending();
    this.busy = true; this.message = '正在准备可编辑目标';
    try {
      if (!current()) { return; }
      const drafts: CultivationDraft[] = [];
      const ordered: number[] = ids.slice();
      const wanted: Set<number> = new Set<number>(ordered);
      const equipment: Map<number, number> | undefined = expectedWeapons === undefined ? undefined :
        new Map<number, number>(expectedWeapons);
      if (!ordered.length || wanted.size !== ordered.length ||
        ordered.some((id: number): boolean => !Number.isSafeInteger(id) || id <= 0) ||
        (equipment !== undefined && (equipment.size !== ordered.length ||
          ordered.some((id: number): boolean => !(equipment.get(id) ?? 0))))) { throw new Error('请重新选择角色'); }
      if (uid.length > 0) {
        if (uid !== (AppStorage.get<string>('currentUid') ?? '')) { throw new Error('角色所属 UID 已切换'); }
        const local: CultivationDraft[] | undefined = await CultivationService.cachedSelection(uid, ordered, equipment, current);
        if (!current()) { return; }
        if (local !== undefined) {
          const opening: Promise<void> = this.begin(local, projectId, selectionCurrent, true);
          const opened: number = this.revision;
          await opening;
          if (!this.active(opened) || !this.acceptsSelection() || !this.drafts.length) { return; }
          this.equipmentPlanning = equipment !== undefined;
          if (this.equipmentPlanning && ordered.length > 1) {
            this.batchTargets = CultivationBatchTargets.load(PreferencesStore.getString(BATCH_TARGET_KEY, ''));
          }
          return;
        }
        if (cachedOnly) { this.message = ''; this.selectionUnavailable = true; return; }
        const characters: CharacterListItem[] = await CharacterService.getInstance().fetchList(uid, undefined, current);
        if (!current()) { return; }
        const byId: Map<number, CharacterListItem> = new Map<number, CharacterListItem>();
        for (const character of characters) {
          if (!wanted.has(character.id)) { continue; }
          if (byId.has(character.id)) { throw new Error('本次角色数据重复，请刷新后重试'); }
          byId.set(character.id, character);
        }
        const selected: CharacterListItem[] = [];
        for (const id of ordered) {
          const character: CharacterListItem | undefined = byId.get(id);
          if (character === undefined) { throw new Error('本次角色数据不完整，未创建不完整草稿'); }
          if (equipment !== undefined &&
            (character.weapon.id <= 0 || equipment.get(id) !== character.weapon.id)) {
            throw new Error('装备已变化或缺失，请刷新角色后重新选择');
          }
          selected.push(character);
        }
        if (equipment !== undefined) {
          await this.prepareEquipped(uid, selected, selected.length > 1, projectId, false, selectionCurrent);
          return;
        }
        const synced: CultivationDraft[] = await CultivationService.fromCharacters(uid, selected, false, true, current);
        for (const draft of synced) { drafts.push(draft); }
      } else {
        for (const id of ordered) {
          if (!current()) { return; }
          drafts.push(await CultivationService.offlineAvatar(id));
        }
      }
      if (current()) { await this.begin(drafts, projectId, selectionCurrent); }
    } catch (_) {
      if (this.active(revision)) { this.message = ''; this.selectionUnavailable = true; }
    }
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
    if (!this.acceptsDatabase(entry.restoreVersion)) { return; }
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
    if (!this.acceptsDatabase(this.restoreVersion) || !this.acceptsSelection()) { return; }
    const revision: number = this.revision;
    this.busy = true; this.preview = [];
    try {
      const targets: CultivationBatchTargets | undefined = this.batchTargets;
      const drafts: CultivationDraft[] = targets === undefined ? this.drafts : CultivationService.applyBatchTargets(this.drafts, targets);
      const preview: CultivationPreparedEntry[] = await CultivationService.calculate(drafts);
      if (!this.active(revision) || !this.acceptsSelection()) { return; }
      this.previewVersion++;
      this.preview = preview;
      if (targets !== undefined) { PreferencesStore.setString(BATCH_TARGET_KEY, JSON.stringify(targets.levels)); }
      this.message = '材料预览已更新，确认项目与重复条目策略后保存';
    } catch (e) { if (this.active(revision)) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  canResync(uid: string): boolean {
    return !this.fromArchive && uid.length > 0 && this.drafts.length > 0 &&
      this.drafts.every((draft: CultivationDraft): boolean => draft.avatarId > 0 &&
        (!draft.sourceUid.length || draft.sourceUid === uid));
  }

  async sync(uid: string): Promise<void> {
    if (this.busy || this.saved || !this.canResync(uid) || !this.acceptsSelection()) { return; }
    const revision: number = this.revision;
    this.busy = true;
    try {
      if (uid !== (AppStorage.get<string>('currentUid') ?? '')) { throw new Error('角色所属 UID 已切换'); }
      const current = (): boolean => this.active(revision) && this.acceptsSelection();
      if (!current()) { return; }
      const updated: CultivationDraft[] = await CultivationService.refreshDrafts(uid, this.drafts,
        this.equipmentPlanning, current);
      if (!current()) { return; }
      this.drafts = updated; this.preview = []; this.fieldVersion++; this.usingCachedProgress = false;
      this.indexGroups();
      this.message = '已刷新当前进度，所选目标保持不变；计算预览并保存后才会更新计划';
    } catch (e) {
      if (this.active(revision)) {
        this.message = this.usingCachedProgress ? '' : `同步未应用：${(e as Error).message}`;
      }
    }
    finally { if (revision === this.revision) { this.busy = false; } }
  }

  async save(confirmOverwrite?: (review: CultivationSaveReview) => Promise<boolean>): Promise<boolean> {
    if (this.busy || this.saved || this.preview.length !== this.drafts.length || this.preview.length === 0) { return false; }
    if (!this.acceptsDatabase(this.restoreVersion) || !this.acceptsSelection()) { return false; }
    const revision: number = this.revision;
    if (!this.active(revision)) { this.message = '账号已切换，请重新打开目标编辑'; return false; }
    this.busy = true;
    try {
      const projectId: number = this.projectId;
      const mode: CultivationSaveMode = this.saveMode;
      const prepared: CultivationPreparedEntry[] = this.preview;
      const project: CultivateProject | undefined = this.projects.find((item: CultivateProject): boolean => item.id === projectId);
      if (projectId !== 0 && project === undefined) { throw new Error('请重新选择项目'); }
      const owns = (): boolean => this.active(revision) && this.acceptsSelection() && !UserService.getInstance().isSessionTransitionPending() &&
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
