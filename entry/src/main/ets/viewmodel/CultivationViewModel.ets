import { CultivationDraft, CultivationSkillDraft } from '../model/CultivationDraft';
import { AvatarSkillReference } from '../model/AvatarSkillReference';
import { SkillLevelService } from '../service/SkillLevelService';
import { CultivationProgressUpdate, CultivationService } from '../service/CultivationService';
import { CultivationExperienceRepair, CultivationPreparedEntry, CultivationSaveReport } from '../data/repo/CultivationRepo';
import { UserService } from '../service/UserService';
/**
 * CultivationViewModel.ets
 * 养成计划页状态容器：候选角色清单（来自角色接口）、目标等级输入、批量计算、结果展示；
 * 持久化计划（项目/条目/材料勾选，对齐 Windows CultivateProject/Entry/Item）。
 */
import { CharacterListItem } from '../model/CharacterData';
import { OfflineCultivationService } from '../service/OfflineCultivationService';
import { GachaEventMeta, MetaMaterial, WikiMetaService, WikiAvatarMeta, WikiWeaponMeta } from '../service/WikiMetaService';
import { CharacterCachedRoster, CharacterService } from '../service/CharacterService';
import { CalculateService, CalculateInventoryCatalog, CalAvatarDelta } from '../service/CalculateService';
import { CalBatchResult } from '../model/Calculate';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { CultivationRepo, CultivateProject, CultivateEntry, CultivateEntryItem, CultivationConflict } from '../data/repo/CultivationRepo';
import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { ExperienceBookBalance, ResinStatisticsService, ResinStatisticsResult, ResinDropDistribution } from '../service/ResinStatisticsService';
import { InventoryRepo, InventorySnapshot } from '../data/repo/InventoryRepo';
import { InventoryService, InventoryReview } from '../service/InventoryService';
import { InventoryImportJob } from '../service/InventoryImportJob';
import { InventoryFile } from '../model/InventoryFile';
import { BackpackService } from '../service/BackpackService';
import { BackpackArchive } from '../model/BackpackData';
import { Logger } from '../common/Logger';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { InventoryMaterialReference } from '../model/InventoryMaterialReference';
import { CultivationFilterKind, CultivationFilterToken } from '../model/CultivationFilterToken';

const TAG: string = 'CultivationViewModel';
/** 树脂统计世界等级偏好键（对齐 Windows SettingKeys.ResinStatisticsSelectedDropDistribution） */
const KEY_RESIN_WORLD_LEVEL: string = 'cultivation_resin_world_level';
const KEY_CURRENT_PROJECT: string = 'cultivation.current_project_id';

/** Distinguish an uninitialized or failed read from a successful empty result. */
export enum CultivationPlanState {
  Loading, Failed, NoProjects, NoGoals, Ready,
}

/** 养成候选角色 */
export class CultivateTarget {
  avatarId: number = 0;
  roster: number = 0;
  name: string = '';
  canonicalName: string = '';
  constellation: number = -1;
  friendship: number = 0;
  element: string = '';
  rarity: number = 0;
  level: number = 0;
  promoteLevel: number = 0;
  /** 本地图标名 */
  icon: string = '';
  /** 目标等级（可编辑） */
  targetLevel: number = 90;
  /** 目标突破 */
  targetPromote: number = 6;
  /** 武器 id（当前武器） */
  weaponId: number = 0;
  weaponName: string = '';
  weaponCanonicalName: string = '';
  weaponIcon: string = '';
  weaponLevel: number = 0;
  refinement: number = 0;
  weaponPromoteLevel: number = 0;
  selected: boolean = false;
  targetSkillLevel: number = 10;
  targetWeaponLevel: number = 90;
  offline: boolean = false;
}

/** Compatible with the previous array of full CultivateTarget objects. */
class CultivationSelection {
  avatarId: number;
  selected: boolean;
  targetLevel?: number;
  targetSkillLevel?: number;
  targetWeaponLevel?: number;

  constructor(item: CultivateTarget) {
    this.avatarId = item.avatarId;
    this.selected = item.selected;
    if (item.targetLevel !== 90) { this.targetLevel = item.targetLevel; }
    if (item.targetSkillLevel !== 10) { this.targetSkillLevel = item.targetSkillLevel; }
    if (item.targetWeaponLevel !== 90) { this.targetWeaponLevel = item.targetWeaponLevel; }
  }
}

export class InventoryMaterialView {
  /** A full catalog replacement invalidates old cell callbacks even if the values match. */
  catalogRevision: number = 0;
  itemId: number = 0;
  name: string = '';
  icon: string = '';
  quality: number = 0;
  planned: number = 0;
  required: number = 0;
  current: number = 0;
  shortfall: number = 0;
  experience: ExperienceBookBalance | undefined = undefined;
  known: boolean = false;
  availableToday: boolean = false;

  get stockReady(): boolean { return this.known && this.current >= this.planned; }
  get editTitle(): string {
    const id: string = `#${this.itemId}`;
    return this.name.length > 0 && this.name !== id ? `${this.name} · ${id}` : id;
  }
  get marked(): number { return this.planned - this.required; }
  get crafted(): number {
    return this.experience === undefined ? Math.max(0, this.required - this.current - this.shortfall) : 0;
  }

  get missingExperienceText(): string { return ResinStatisticsService.formatNumber(this.experience?.missing ?? 0); }
  get creditedExperienceText(): string { return ResinStatisticsService.formatNumber(this.experience?.credit ?? 0); }

  matchesDemand(shortfall: number, experience: ExperienceBookBalance | undefined): boolean {
    return this.shortfall === shortfall && this.experience?.credit === experience?.credit &&
      this.experience?.missing === experience?.missing;
  }

  withDemand(required: number, shortfall: number, experience: ExperienceBookBalance | undefined): InventoryMaterialView {
    const row: InventoryMaterialView = new InventoryMaterialView();
    row.catalogRevision = this.catalogRevision;
    row.itemId = this.itemId; row.name = this.name; row.icon = this.icon; row.quality = this.quality;
    row.known = this.known; row.current = this.current; row.availableToday = this.availableToday;
    row.planned = this.planned; row.required = required; row.shortfall = shortfall;
    row.experience = experience;
    return row;
  }
}

/** The dialog receives quantities only, never the writable draft or database snapshot. */
export class CultivationRepairRow {
  entryId: number = 0;
  icon: string = '';
  avatarId: number = 0;
  name: string = '';
  level: number = 0;
  targetLevel: number = 0;
  books: number = 0;
  mora: number = 0;
  resetMora: boolean = false;
}

export class CultivationRepairReview {
  projectName: string = '';
  bookIcon: string = '';
  moraIcon: string = '';
  rows: CultivationRepairRow[] = [];
  skipped: number = 0;
  books: number = 0;
  mora: number = 0;
  resetCount: number = 0;
}

/** Read a saved goal once, without assuming that the three skills were stored in A/E/Q order. */
export class CultivationEntryProgress {
  levels: string = '';
  talents: string[] = [];
  promoteOnly: boolean = false;
  hasDetails: boolean = false;

  constructor(entry: CultivateEntry) {
    if (entry.level > 0 || entry.targetLevel > 0) {
      this.levels = CultivationEntryProgress.range(entry.level, entry.targetLevel, 'Lv.');
    }
    if (!entry.inputJson) { return; }
    let draft: CultivationDraft;
    try {
      draft = CultivationDraft.decode(entry.inputJson);
    } catch (_) { return; }
    if (draft.itemId !== entry.avatarId || draft.current !== entry.level || draft.target !== entry.targetLevel ||
      (draft.kind === 'avatar') !== (entry.avatarId >= 10000000)) { return; }
    if (draft.kind === 'avatar') {
      if (draft.avatarId !== entry.avatarId) { return; }
      const references: AvatarSkillReference[] = SkillLevelService.referenceSkills(draft.avatarId);
      if (references.length !== 3) { return; }
      const changes: string[] = [];
      for (const reference of references) {
        const skill: CultivationSkillDraft | undefined = draft.skills.find((input: CultivationSkillDraft): boolean =>
          input.groupId === reference.groupId);
        if (skill === undefined) { return; }
        if (skill.current !== skill.target) {
          changes.push(`${reference.kind} ${CultivationEntryProgress.range(skill.current, skill.target, '')}`);
        }
      }
      this.talents = changes;
    }
    this.promoteOnly = draft.current === draft.target && draft.targetPromote > draft.promote;
    this.hasDetails = true;
  }

  private static range(current: number, target: number, prefix: string): string {
    if (current === target) { return `${prefix}${current}`; }
    // A sync may have passed the saved goal. Do not present it as a downgrade.
    const arrow: string = target > 0 && current > target ? '≥' : '→';
    return `${prefix}${current || '—'} ${arrow} ${prefix}${target || '—'}`;
  }
}

@Observed
export class CultivationViewModel {
  /** 候选（全部角色） */
  targets: CultivateTarget[] = [];
  /** 已选角色 */
  selectedCount: number = 0;
  selectionSaveFailed: boolean = false;
  loading: boolean = false;
  computing: boolean = false;
  message: string = '';
  loaded: boolean = false;
  /** 计算结果 */
  result: CalBatchResult | undefined = undefined;
  /** 养成计划：项目列表 / 当前项目 / 条目（含材料勾选） */
  projects: CultivateProject[] = [];
  currentProjectId: number = 0;
  planEntries: CultivateEntry[] = [];
  canCheckExperience: boolean = false;
  /** Includes display-only changes at the daily material reset. */
  planRevision: number = 0;
  /** Version at the start of the last successful read. A later notification still requires a refresh. */
  planDataVersion: number = -1;
  /** A material toggle does not alter ordering or filter membership. Other revisions replace the list. */
  changedPlanEntry: CultivateEntry | undefined = undefined;
  /** 计划写操作进行中（防连点） */
  planBusy: boolean = false;
  planLoading: boolean = false;
  planState: CultivationPlanState = CultivationPlanState.Loading;
  planMessage: string = '';
  materialLabelVersion: number = 0;
  inventoryRows: InventoryMaterialView[] = [];
  private inventorySnapshot: InventorySnapshot | undefined = undefined;
  inventoryRevision: number = 0;
  changedStock: Map<number, InventoryMaterialView> | undefined = undefined;
  planRestoreVersion: number = DatabaseRestoreState.version();
  private entryRequest: number = 0;
  private projectListRequest: number = 0;
  private bannerEvents: GachaEventMeta[] = [];
  private progressByEntry: Map<number, CultivationEntryProgress> = new Map<number, CultivationEntryProgress>();
  private rotationWeekday: number = -1;
  private todayMaterials: Set<number> = new Set<number>();
  private todayEntries: Set<number> = new Set<number>();
  private displayEntries: CultivateEntry[] = [];
  private avatarMetadata: Map<number, WikiAvatarMeta> = new Map<number, WikiAvatarMeta>();
  private weaponMetadata: Map<number, WikiWeaponMeta> = new Map<number, WikiWeaponMeta>();
  private materialNames: Map<number, string> = new Map<number, string>();
  private materialMetadata: Map<number, MetaMaterial> = new Map<number, MetaMaterial>();
  private materialRequirements: Map<number, number> = new Map<number, number>();
  private prepared: CultivationPreparedEntry[] = [];
  private revision: number = 0;
  private inventoryJob: InventoryImportJob | undefined = undefined;
  private loadedUid: string = '';
  private loadedAccount: number = -1;
  private rosterSession: number = -1;
  private rosterDatabase: number = -1;
  private rosterVersion: number = 0;
  showingCachedCandidates: boolean = false;
  candidateFailed: boolean = false;

  watchRoster(changed: () => void): () => void {
    return UserService.getInstance().addSessionRevisionListener(changed);
  }

  switchingOwner(): boolean { return UserService.getInstance().isSessionTransitionPending(); }

  invalidate(): void {
    this.revision++;
    this.inventoryJob?.cancel();
    this.inventoryJob = undefined;
    this.projectListRequest++;
    this.entryRequest++;
    this.loading = false;
    this.computing = false;
    this.planLoading = false;
    this.planBusy = false;
    this.result = undefined;
    this.prepared = [];
  }

  /** 树脂换算统计（当前项目聚合；对齐 Windows ResinStatistics） */
  resinStats: ResinStatisticsResult | undefined = undefined;
  /** 树脂统计世界等级（持久化，默认 9 对齐 Windows；偏好未就绪时回退默认） */
  resinWorldLevel: number = CultivationViewModel.loadResinWorldLevel();

  private static loadResinWorldLevel(): number {
    try {
      const lv: number = PreferencesStore.getNumber(KEY_RESIN_WORLD_LEVEL, 9);
      return Number.isInteger(lv) && lv >= 5 && lv <= 9 ? lv : 9;
    } catch (e) {
      return 9;
    }
  }

  clearCandidates(): void {
    this.targets = [];
    this.selectedCount = 0;
    this.selectionSaveFailed = false;
    this.showingCachedCandidates = false;
    this.candidateFailed = false;
  }

  private ownsRoster(): boolean {
    const users: UserService = UserService.getInstance();
    return !users.isSessionTransitionPending() && this.rosterSession === users.sessionRevision() &&
      DatabaseRestoreState.current(this.rosterDatabase) && this.loadedAccount === (users.getCurrentUser()?.id ?? 0) &&
      (this.loadedUid.length === 0 || (this.loadedAccount > 0 && this.loadedUid === (AppStorage.get<string>('currentUid') ?? '')));
  }

  canChoose(uid: string): boolean {
    return this.targets.length > 0 && (!this.loading || this.showingCachedCandidates) &&
      uid === this.loadedUid && this.ownsRoster();
  }

  selectionMatches(ids: number[], weapons: Map<number, number>): boolean {
    if (ids.length !== this.selectedCount) { return false; }
    const selected: Set<number> = new Set<number>(ids);
    for (const row of this.targets) {
      if (!row.selected) { continue; }
      if (!selected.delete(row.avatarId) || (weapons.size > 0 && weapons.get(row.avatarId) !== row.weaponId)) {
        return false;
      }
    }
    return selected.size === 0;
  }

  async load(uid: string, onCached?: () => void): Promise<void> {
    const users: UserService = UserService.getInstance();
    const account: number = users.getCurrentUser()?.id ?? 0;
    if (this.loadedUid !== uid || this.loadedAccount !== account || !this.ownsRoster()) { this.clearCandidates(); }
    this.invalidate();
    this.loadedUid = uid;
    this.loadedAccount = account;
    this.rosterSession = users.sessionRevision();
    this.rosterDatabase = DatabaseRestoreState.version();
    const revision: number = this.revision;
    const current = (): boolean => revision === this.revision && this.ownsRoster();
    if (!current()) { this.clearCandidates(); return; }
    this.loading = true; this.message = ''; this.candidateFailed = false;
    let confirmedEmpty: boolean = false;
    try {
      const saved: Map<number, CultivationSelection> = this.savedSelection();
      if (uid.length === 0) {
        const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
        if (!current()) { return; }
        const list: CultivateTarget[] = [];
        const seen: Set<number> = new Set<number>();
        for (const avatar of avatars) {
          if (avatar.cultivationItems.length < 6 || seen.has(avatar.id)) { continue; }
          seen.add(avatar.id);
          const target: CultivateTarget = new CultivateTarget();
          target.avatarId = avatar.id; target.name = avatar.name; target.icon = avatar.icon;
          target.canonicalName = avatar.canonicalName || avatar.name;
          target.level = 1; target.offline = true; target.rarity = avatar.quality;
          list.push(target);
        }
        this.publishCandidates(list, saved, false);
        return;
      }
      const service: CharacterService = CharacterService.getInstance();
      const cached: CharacterCachedRoster | undefined = service.getCachedRoster(uid);
      if (!current()) { return; }
      if (cached === undefined) { this.clearCandidates(); return; }
      confirmedEmpty = cached.confirmedEmpty;
      if (confirmedEmpty) {
        this.clearCandidates();
        onCached?.();
      } else if (cached.items.length > 0 && this.targets.length === 0) {
        const local: CultivateTarget[] = await this.candidateRows(cached.items, true);
        if (!current()) { return; }
        if (local.length > 0) {
          this.publishCandidates(local, saved, true);
          onCached?.();
        }
      }
      if (!current()) { return; }
      const details: CharacterListItem[] = await service.fetchList(uid, undefined, current);
      if (!current()) { return; }
      const list: CultivateTarget[] = await this.candidateRows(details, false);
      if (current()) { this.publishCandidates(list, saved, false); }
    } catch (_) {
      if (current()) {
        this.showingCachedCandidates = this.targets.length > 0 && uid.length > 0;
        this.candidateFailed = !confirmedEmpty && this.targets.length === 0;
      }
    } finally {
      if (revision === this.revision) {
        if (!current()) { this.clearCandidates(); }
        this.loading = false; this.loaded = true;
      }
    }
  }

  private async candidateRows(details: CharacterListItem[], cached: boolean): Promise<CultivateTarget[]> {
    const list: CultivateTarget[] = [];
    const seen: Set<number> = new Set<number>();
    for (const detail of details) {
      if (!Number.isSafeInteger(detail.id) || detail.id <= 0 || seen.has(detail.id) ||
        !Number.isInteger(detail.level) || detail.level < 1 || detail.level > 100) {
        if (cached) { continue; }
        throw new Error('角色数据不完整，已保留上次列表');
      }
      seen.add(detail.id);
      const target: CultivateTarget = new CultivateTarget();
      target.avatarId = detail.id; target.name = detail.name; target.canonicalName = detail.name;
      if (/^UI_AvatarIcon(?:Circle)?_[A-Za-z0-9_]+$/.test(detail.icon ?? '')) { target.icon = detail.icon; }
      target.level = detail.level; target.element = detail.element; target.rarity = detail.rarity;
      target.constellation = detail.activedConstellationNum;
      target.friendship = detail.fetter;
      target.weaponId = detail.weapon.id; target.weaponLevel = detail.weapon.level;
      target.refinement = detail.weapon.affixLevel;
      list.push(target);
    }
    if (list.length > 0) {
      try { await this.applyTargetNames(list); } catch (_) { /* Keep the role names if optional labels are missing. */ }
    }
    return list;
  }

  private publishCandidates(list: CultivateTarget[], saved: Map<number, CultivationSelection>, cached: boolean): void {
    // A user may change the local selection while the fresh roster is still on its way.
    for (const previous of this.targets) { saved.set(previous.avatarId, new CultivationSelection(previous)); }
    const roster: number = ++this.rosterVersion;
    for (const target of list) {
      target.roster = roster;
      const old: CultivationSelection | undefined = saved.get(target.avatarId);
      if (old === undefined) { continue; }
      target.selected = old.selected === true;
      const level: number = old.targetLevel ?? 90;
      const skill: number = old.targetSkillLevel ?? 10;
      const weapon: number = old.targetWeaponLevel ?? 90;
      if (Number.isInteger(level) && level >= 1 && level <= 100) { target.targetLevel = level; }
      if (Number.isInteger(skill) && skill >= 1 && skill <= 10) { target.targetSkillLevel = skill; }
      if (Number.isInteger(weapon) && weapon >= 1 && weapon <= 90) { target.targetWeaponLevel = weapon; }
    }
    this.targets = list;
    this.showingCachedCandidates = cached;
    this.updateSelected();
  }

  private savedSelection(): Map<number, CultivationSelection> {
    const saved: Map<number, CultivationSelection> = new Map<number, CultivationSelection>();
    try {
      const text: string = PreferencesStore.getString(`cultivation.selection.${this.loadedUid || 'offline'}`, '[]');
      const rows: CultivationSelection[] = JSON.parse(text) as CultivationSelection[];
      if (Array.isArray(rows)) {
        for (const row of rows) {
          if (row !== null && Number.isSafeInteger(row.avatarId) && row.avatarId > 0) { saved.set(row.avatarId, row); }
        }
      }
    } catch (_) { /* Irregular legacy preferences should not hide a valid roster. */ }
    return saved;
  }

  private async applyTargetNames(targets: CultivateTarget[]): Promise<void> {
    const names: Map<number, WikiAvatarMeta> = new Map<number, WikiAvatarMeta>();
    const equipment: Map<number, WikiWeaponMeta> = new Map<number, WikiWeaponMeta>();
    for (const avatar of await WikiMetaService.getAvatars(false)) { names.set(avatar.id, avatar); }
    if (targets.some((target: CultivateTarget): boolean => target.weaponId > 0)) {
      for (const weapon of await WikiMetaService.getWeapons()) { equipment.set(weapon.id, weapon); }
    }
    for (const target of targets) {
      const avatar: WikiAvatarMeta | undefined = names.get(target.avatarId);
      target.name = avatar?.name || target.name;
      target.canonicalName = avatar?.canonicalName || target.canonicalName;
      target.icon = avatar?.icon || target.icon;
      const weapon: WikiWeaponMeta | undefined = equipment.get(target.weaponId);
      target.weaponName = weapon?.name ?? '';
      target.weaponCanonicalName = weapon?.canonicalName ?? '';
      target.weaponIcon = weapon?.icon ?? '';
    }
  }

  async refreshDisplay(): Promise<void> {
    const revision: number = this.revision;
    await this.applyTargetNames(this.targets);
    if (revision !== this.revision) { return; }
    this.targets = this.targets.slice();
    await this.loadPlan();
  }

  filteredTargets(query: string, selectedOnly: boolean): CultivateTarget[] {
    const term: string = query.trim().toLowerCase();
    return this.targets.filter((target: CultivateTarget): boolean => {
      if (selectedOnly && !target.selected) { return false; }
      return !term || target.name.toLowerCase().includes(term) || target.canonicalName.toLowerCase().includes(term) ||
        String(target.avatarId).includes(term) || (target.weaponId > 0 && (String(target.weaponId).includes(term) ||
          target.weaponName.toLowerCase().includes(term) || target.weaponCanonicalName.toLowerCase().includes(term)));
    });
  }

  toggleCandidate(avatarId: number, roster: number): boolean {
    if (!this.canChoose(this.loadedUid)) { return false; }
    const index: number = this.targets.findIndex((row: CultivateTarget): boolean =>
      row.avatarId === avatarId && row.roster === roster);
    if (index < 0) { return false; }
    this.toggle(index);
    return true;
  }

  toggle(index: number): void {
    if (index >= 0 && index < this.targets.length) {
      this.result = undefined;
      this.targets[index].selected = !this.targets[index].selected;
      this.targets = this.targets.slice();
      this.updateSelected();
      this.persistSelection();
    }
  }

  /** Keep only identity and non-default goal fields. Do not persist roster or equipment snapshots. */
  persistSelection(): void {
    if (!DatabaseRestoreState.current(this.planRestoreVersion)) { this.selectionSaveFailed = true; return; }
    const selected: CultivationSelection[] = [];
    for (const row of this.targets) {
      if (row.selected) { selected.push(new CultivationSelection(row)); }
    }
    try {
      PreferencesStore.setString(`cultivation.selection.${this.loadedUid || 'offline'}`, JSON.stringify(selected));
      this.selectionSaveFailed = false;
    } catch (_) { this.selectionSaveFailed = true; }
  }

  setTargetLevel(index: number, level: number): void {
    if (index >= 0 && index < this.targets.length) {
      this.result = undefined;
      this.targets[index].targetLevel = Math.max(this.targets[index].level, Math.min(100, level));
      this.targets = this.targets.slice();
      this.persistSelection();
    }
  }

  updateSelected(): void {
    let count: number = 0;
    for (let i = 0; i < this.targets.length; i++) {
      if (this.targets[i].selected) {
        count++;
      }
    }
    this.selectedCount = count;
  }

  /** Compatibility calculation path; saved inputs are identical to the reviewed result snapshot. */
  async compute(uid: string): Promise<void> {
    if (this.computing) { return; }
    const revision: number = this.revision;
    this.computing = true; this.result = undefined; this.prepared = [];
    try {
      const restoreVersion: number = CultivationRepo.requireCurrent(this.planRestoreVersion);
      const selected: CultivateTarget[] = this.targets.filter((target: CultivateTarget): boolean => target.selected);
      if (selected.length === 0) { throw new Error('请先选择角色'); }
      let drafts: CultivationDraft[] = [];
      if (uid.length > 0) {
        const characters: CharacterListItem[] = await CharacterService.getInstance().fetchList(uid);
        const chosen: CharacterListItem[] = characters.filter((item: CharacterListItem): boolean => selected.some((target: CultivateTarget): boolean => target.avatarId === item.id));
        if (chosen.length !== selected.length) { throw new Error('角色同步不完整'); }
        drafts = await CultivationService.fromCharacters(uid, chosen);
      } else {
        for (const target of selected) { drafts.push(await CultivationService.offlineAvatar(target.avatarId)); }
      }
      for (const draft of drafts) {
        const target: CultivateTarget | undefined = selected.find((item: CultivateTarget): boolean => item.avatarId === draft.itemId);
        if (target !== undefined) {
          draft.target = target.targetLevel; draft.targetPromote = CultivationDraft.promoteFor(draft.target);
          for (const skill of draft.skills) { skill.target = target.targetSkillLevel; }
        }
      }
      const prepared: CultivationPreparedEntry[] = await CultivationService.calculate(drafts);
      if (revision !== this.revision) { return; }
      CultivationRepo.requireCurrent(restoreVersion);
      this.prepared = prepared;
      this.message = '已完成计算，请在目标编辑器确认保存';
    } catch (e) { if (revision === this.revision) { this.message = (e as Error).message; } }
    finally { if (revision === this.revision) { this.computing = false; } }
  }

  setSkillTarget(level: number): void {
    for (const target of this.targets) {
      if (target.selected) {
        target.targetSkillLevel = level;
      }
    }
    this.targets = this.targets.slice();
    this.result = undefined;
  }

  setWeaponTarget(level: number): void {
    for (const target of this.targets) {
      if (target.selected) {
        target.targetWeaponLevel = level;
      }
    }
    this.targets = this.targets.slice();
    this.result = undefined;
  }

  /** 元素 → element_attr_id（米游社计算 API 约定）：火1 水2 雷4 草6 冰7 风8 岩9 */
  static elementAttrIdOf(element: string): number {
    switch (element) {
      case 'Pyro':
        return 1;
      case 'Hydro':
        return 2;
      case 'Electro':
        return 4;
      case 'Dendro':
        return 6;
      case 'Cryo':
        return 7;
      case 'Anemo':
        return 8;
      case 'Geo':
        return 9;
      default:
        return 0;
    }
  }

  // ================= 持久化计划 =================

  /** The page has invalidated previous requests. Do not persist an intermediate empty selection. */
  restorePlanPreferences(): void {
    this.planState = CultivationPlanState.Loading;
    this.projects = [];
    this.setActiveProject(0, false);
    this.planDataVersion = -1;
    this.resinWorldLevel = CultivationViewModel.loadResinWorldLevel();
  }

  async loadPlan(): Promise<void> {
    if (this.planBusy) { return; }
    await this.readPlan();
  }

  private async readPlan(): Promise<void> {
    const request: number = ++this.projectListRequest;
    this.entryRequest++;
    if (this.planState === CultivationPlanState.Failed) { this.planMessage = ''; }
    this.planState = CultivationPlanState.Loading;
    this.planLoading = true;
    try {
      const restoreVersion: number = CultivationRepo.requireCurrent();
      const projects: CultivateProject[] = await CultivationRepo.getProjects();
      if (request !== this.projectListRequest) { return; }
      CultivationRepo.requireCurrent(restoreVersion);
      if (this.planRestoreVersion !== restoreVersion) {
        // Another window may finish restoration before this page receives its preference notification.
        this.setActiveProject(0, false);
        this.prepared = [];
        this.result = undefined;
        this.planRestoreVersion = restoreVersion;
      }
      this.projects = projects;
      const preferred: number = this.currentProjectId || PreferencesStore.getNumber(KEY_CURRENT_PROJECT, 0);
      const current: number = projects.some((project: CultivateProject): boolean => project.id === preferred)
        ? preferred : (projects[0]?.id ?? 0);
      this.setActiveProject(current);
      await this.reloadEntries();
    } catch (e) {
      if (request === this.projectListRequest) {
        this.planLoading = false;
        this.planState = CultivationPlanState.Failed;
        this.planMessage = `读取计划失败：${(e as Error).message}`;
      }
    }
  }

  private setActiveProject(id: number, persist: boolean = true): void {
    if (this.currentProjectId !== id) {
      this.currentProjectId = id;
      this.planEntries = [];
      this.canCheckExperience = false;
      this.displayEntries = [];
      this.changedPlanEntry = undefined;
      this.planRevision++;
      this.progressByEntry.clear();
      this.todayEntries.clear();
      this.todayMaterials.clear();
      this.rotationWeekday = -1;
      this.inventoryRows = [];
      this.inventorySnapshot = undefined;
      this.changedStock = undefined;
      this.inventoryRevision++;
      this.materialNames = new Map<number, string>();
      this.materialRequirements = new Map<number, number>();
      this.resinStats = undefined;
      this.planMessage = '';
    }
    if (persist && PreferencesStore.getNumber(KEY_CURRENT_PROJECT, 0) !== id) {
      PreferencesStore.setNumber(KEY_CURRENT_PROJECT, id);
      const version: number = AppStorage.get<number>('calendarSettingsVersion') ?? 0;
      AppStorage.setOrCreate<number>('calendarSettingsVersion', version + 1);
    }
  }

  currentProjectOffset(): number {
    const current: CultivateProject | undefined = this.projects.find((project: CultivateProject): boolean => project.id === this.currentProjectId);
    return current?.serverTimeZoneOffset ?? GameCalendarRules.DEFAULT_OFFSET_HOURS;
  }

  /** 周日及活动全开时沿用周日规则，非轮换材料仍不标记。 */
  private materialWeekday(now: number): number {
    const offset: number = this.currentProjectOffset();
    const weekday: number = new Date(now + (offset - 4) * 3600000).getUTCDay();
    return weekday === 0 || GameCalendarRules.allMaterialsOpen(now, this.bannerEvents, offset) ? 0 : weekday;
  }

  /** Banner dates change at server midnight, rotating domains at 04:00. */
  nextMaterialChange(now: number): number {
    const offset: number = this.currentProjectOffset();
    const midnight: number = GameCalendarRules.startOfServerDay(GameCalendarRules.serverDay(now, offset) + 1, offset);
    const reset: number = GameCalendarRules.startOfServerDay(GameCalendarRules.serverDay(now, offset - 4) + 1, offset - 4);
    return Math.min(midnight, reset);
  }

  /** Display-only rollover keeps pending inventory edits and their optimistic concurrency snapshot valid. */
  refreshMaterialRotation(now: number): boolean {
    const weekday: number = this.materialWeekday(now);
    if (weekday === this.rotationWeekday) { return false; }
    this.applyMaterialRotation(weekday, this.inventoryRows.slice());
    return true;
  }

  private applyMaterialRotation(weekday: number, rows: InventoryMaterialView[]): void {
    const materials: Set<number> = new Set<number>();
    for (const row of rows) {
      row.availableToday = ResinStatisticsService.isItemOfToday(row.itemId, weekday);
      if (row.availableToday) { materials.add(row.itemId); }
    }
    // Windows CultivateEntryView.IsToday includes checked items. Keep repository order within each group.
    const today: CultivateEntry[] = [];
    const other: CultivateEntry[] = [];
    const ids: Set<number> = new Set<number>();
    for (const entry of this.planEntries) {
      if (entry.items.some((item: CultivateEntryItem): boolean => materials.has(item.itemId))) {
        today.push(entry);
        ids.add(entry.id);
      } else {
        other.push(entry);
      }
    }
    this.rotationWeekday = weekday;
    this.todayMaterials = materials;
    this.todayEntries = ids;
    this.inventoryRows = rows;
    this.displayEntries = today.concat(other);
    this.changedPlanEntry = undefined;
    this.planRevision++;
  }

  isTodayItem(itemId: number): boolean {
    return this.todayMaterials.has(itemId);
  }

  /** Mixed-family entries can stay at the top while a different item inside becomes available. */
  entryRotation(entry: CultivateEntry): number {
    return this.todayEntries.has(entry.id) ? this.rotationWeekday : -1;
  }

  entryProgress(entry: CultivateEntry): CultivationEntryProgress {
    return this.progressByEntry.get(entry.id) ?? new CultivationEntryProgress(entry);
  }

  private materialStats(required: Map<number, number>, counts: Map<number, number>): ResinStatisticsResult {
    const dist: ResinDropDistribution = ResinStatisticsService.distributionOf(this.resinWorldLevel);
    return ResinStatisticsService.fromRequirements(required, dist, counts, this.materialMetadata);
  }

  async reloadEntries(): Promise<void> {
    const request: number = ++this.entryRequest;
    const projectId: number = this.currentProjectId;
    const restoreVersion: number = this.planRestoreVersion;
    const version: number = AppStorage.get<number>('cultivationDataVersion') ?? 0;
    this.planLoading = projectId > 0;
    if (projectId <= 0) {
      this.planState = CultivationPlanState.NoProjects;
      this.planDataVersion = version;
      return;
    }
    this.planState = CultivationPlanState.Loading;
    try {
      CultivationRepo.requireCurrent(restoreVersion);
      const entries: CultivateEntry[] = await CultivationRepo.getEntries(projectId);
      if (request !== this.entryRequest) { return; }
      const stockVersion: number = InventoryService.stockVersion(projectId);
      const counts: Map<number, number> = await InventoryRepo.getInventory(projectId, restoreVersion);
      if (request !== this.entryRequest) { return; }
      CultivationRepo.requireCurrent(restoreVersion);
      const materials: Map<number, MetaMaterial> = await ResinStatisticsService.planningMaterials();
      const avatars: WikiAvatarMeta[] = await WikiMetaService.getAvatars(false);
      const weapons: WikiWeaponMeta[] = await WikiMetaService.getWeapons();
      const events: GachaEventMeta[] = await WikiMetaService.getGachaEvents().catch((): GachaEventMeta[] => []);
      if (request !== this.entryRequest || projectId !== this.currentProjectId) { return; }
      CultivationRepo.requireCurrent(restoreVersion);

      this.bannerEvents = events;
      this.materialMetadata = materials;
      this.avatarMetadata = new Map<number, WikiAvatarMeta>();
      this.weaponMetadata = new Map<number, WikiWeaponMeta>();
      for (const avatar of avatars) { this.avatarMetadata.set(avatar.id, avatar); }
      for (const weapon of weapons) { this.weaponMetadata.set(weapon.id, weapon); }
      const rows: Map<number, InventoryMaterialView> = new Map<number, InventoryMaterialView>();
      const ids: Set<number> = new Set<number>(InventoryMaterialReference.itemIds());
      for (const id of counts.keys()) { ids.add(id); }
      for (const id of ids) {
        const row: InventoryMaterialView = new InventoryMaterialView();
        const meta: MetaMaterial | undefined = materials.get(id);
        row.itemId = id;
        row.name = meta?.n || '';
        row.icon = meta?.i ?? '';
        row.quality = meta?.r ?? 0;
        rows.set(id, row);
      }
      const required: Map<number, number> = new Map<number, number>();
      for (const entry of entries) {
        for (const item of entry.items) {
          let row: InventoryMaterialView | undefined = rows.get(item.itemId);
          if (row === undefined) {
            row = new InventoryMaterialView();
            const meta: MetaMaterial | undefined = materials.get(item.itemId);
            row.itemId = item.itemId; row.name = meta?.n || item.name; row.icon = meta?.i || item.icon;
            row.quality = meta?.r ?? 0;
            rows.set(item.itemId, row);
          }
          if (!row.name && item.name) { row.name = item.name; }
          row.planned += item.count;
          if (!item.finished && (item.itemId > 0 || item.name.length > 0)) {
            row.required += item.count;
            required.set(item.itemId, row.required);
          }
        }
      }
      const materialRows: InventoryMaterialView[] = Array.from(rows.values());
      const stats: ResinStatisticsResult = this.materialStats(required, counts);
      this.materialRequirements = required;
      const names: Map<number, string> = new Map<number, string>();
      for (const row of materialRows) {
        row.catalogRevision = request;
        if (!row.name) { row.name = `#${row.itemId}`; }
        row.known = counts.has(row.itemId);
        row.current = counts.get(row.itemId) ?? 0;
        row.shortfall = stats.materialShortfalls.get(row.itemId) ?? 0;
        row.experience = stats.experienceBooks.get(row.itemId);
        names.set(row.itemId, row.name);
      }
      this.materialNames = names;
      const previous: Map<number, CultivateEntry> = new Map<number, CultivateEntry>();
      const progress: Map<number, CultivationEntryProgress> = new Map<number, CultivationEntryProgress>();
      for (const old of this.planEntries) { previous.set(old.id, old); }
      for (const entry of entries) {
        const old: CultivateEntry | undefined = previous.get(entry.id);
        if (old !== undefined && entry.sameContent(old)) {
          entry.presentationRevision = old.presentationRevision;
          progress.set(entry.id, this.entryProgress(old));
        } else {
          entry.presentationRevision = request;
          progress.set(entry.id, new CultivationEntryProgress(entry));
        }
      }
      this.progressByEntry = progress;
      this.planEntries = entries;
      // A cheap hint keeps the recovery action out of unaffected projects. Only the full review authorizes changes.
      this.canCheckExperience = entries.some((entry: CultivateEntry): boolean =>
        entry.avatarId >= 10000000 && entry.level < 90 && entry.targetLevel > 90 && entry.inputJson.length > 0 &&
        !entry.items.some((item: CultivateEntryItem): boolean => item.itemId === 104003));
      const project: CultivateProject | undefined = this.projects.find((value: CultivateProject): boolean => value.id === projectId);
      this.inventorySnapshot = project === undefined ? undefined :
        new InventorySnapshot(project.id, project.name, project.createdAt, project.serverTimeZoneOffset, counts, restoreVersion, stockVersion);
      this.changedStock = undefined;
      this.inventoryRevision++;
      this.resinStats = stats;
      this.materialLabelVersion = AppStorage.get<number>('helpLocaleVersion') ?? 0;
      this.applyMaterialRotation(this.materialWeekday(Date.now()), materialRows);
      this.planDataVersion = version;
      this.planState = entries.length > 0 ? CultivationPlanState.Ready : CultivationPlanState.NoGoals;
    } catch (e) {
      if (request === this.entryRequest) {
        this.planState = CultivationPlanState.Failed;
        throw new Error((e as Error).message);
      }
    } finally { if (request === this.entryRequest) { this.planLoading = false; } }
  }

  entryName(entry: CultivateEntry): string {
    return this.avatarMetadata.get(entry.avatarId)?.name ?? this.weaponMetadata.get(entry.avatarId)?.name ?? entry.name;
  }

  materialName(item: CultivateEntryItem): string { return this.materialNames.get(item.itemId) ?? item.name; }

  /** Windows MaterialIdComparer places Mora, experience books and enhancement ores before other materials. */
  private static materialOrder(id: number): number {
    if (id === 202) { return 0; }
    if (id >= 104001 && id <= 104003) { return id - 104000; }
    if (id >= 104011 && id <= 104013) { return id - 104007; }
    return id;
  }

  filteredMaterials(query: string, editInventory: boolean, incompleteFirst: boolean,
    missingOnly: boolean = false): InventoryMaterialView[] {
    const search: string = query.trim().toLocaleLowerCase();
    const rows: InventoryMaterialView[] = this.inventoryRows.filter((row: InventoryMaterialView): boolean =>
      (editInventory || (row.planned > 0 && (!missingOnly || row.shortfall > 0))) &&
      (!search || row.name.toLocaleLowerCase().includes(search) || String(row.itemId).includes(search)));
    return rows.sort((left: InventoryMaterialView, right: InventoryMaterialView): number => {
      if (!editInventory && incompleteFirst) {
        if ((left.shortfall > 0) !== (right.shortfall > 0)) { return left.shortfall > 0 ? -1 : 1; }
        if (left.availableToday !== right.availableToday) { return left.availableToday ? -1 : 1; }
      }
      return CultivationViewModel.materialOrder(left.itemId) - CultivationViewModel.materialOrder(right.itemId);
    });
  }

  private static filterValues(tokens: CultivationFilterToken[], kind: CultivationFilterKind): string[] {
    const options: string[] = CultivationFilterToken.options(kind);
    return tokens.filter((token: CultivationFilterToken): boolean => token.kind === kind &&
      (kind === CultivationFilterKind.Name ? token.value.length > 0 : options.includes(token.value)))
      .map((token: CultivationFilterToken): string => token.value);
  }

  filteredEntries(tokens: CultivationFilterToken[]): CultivateEntry[] {
    if (tokens.length === 0) { return this.displayEntries; }
    const names: string[] = CultivationViewModel.filterValues(tokens, CultivationFilterKind.Name)
      .map((name: string): string => name.toLocaleLowerCase());
    const targets: string[] = CultivationViewModel.filterValues(tokens, CultivationFilterKind.Target);
    const qualities: string[] = CultivationViewModel.filterValues(tokens, CultivationFilterKind.Quality);
    const weaponTypes: string[] = CultivationViewModel.filterValues(tokens, CultivationFilterKind.Weapon);
    const elements: string[] = CultivationViewModel.filterValues(tokens, CultivationFilterKind.Element);
    const hasSharedGroup: boolean = names.length > 0 || targets.length > 0 || qualities.length > 0 || weaponTypes.length > 0;

    return this.displayEntries.filter((entry: CultivateEntry): boolean => {
      const isAvatar: boolean = entry.avatarId >= 10000000;
      // Windows ignores the element group for a weapon, but an entry must match at least one applicable group.
      const checkElement: boolean = isAvatar && elements.length > 0;
      if (!hasSharedGroup && !checkElement) { return false; }
      const avatar: WikiAvatarMeta | undefined = this.avatarMetadata.get(entry.avatarId);
      const weapon: WikiWeaponMeta | undefined = this.weaponMetadata.get(entry.avatarId);
      if (targets.length > 0 && !targets.includes(isAvatar ? '1' : '2')) { return false; }
      if (qualities.length > 0 && !qualities.includes(String(avatar?.quality ?? weapon?.rankLevel ?? 0))) { return false; }
      if (weaponTypes.length > 0 && !weaponTypes.includes(String(avatar?.weapon ?? weapon?.weaponType ?? 0))) { return false; }
      if (checkElement && !elements.includes(avatar?.vision ?? '')) { return false; }
      if (names.length === 0) { return true; }
      const savedName: string = entry.name.toLocaleLowerCase();
      const canonical: string = (avatar?.canonicalName || weapon?.canonicalName || '').toLocaleLowerCase();
      const displayName: string = this.entryName(entry).toLocaleLowerCase();
      const id: string = String(entry.avatarId);
      return names.some((name: string): boolean => savedName.includes(name) || displayName.includes(name) ||
        canonical.includes(name) || id.includes(name));
    });
  }

  private async writePlan(projectId: number, action: () => Promise<string>, reload?: () => boolean): Promise<string> {
    if (projectId <= 0 || projectId !== this.currentProjectId) { return '养成项目已切换，请重新操作'; }
    if (this.planBusy || this.planLoading) { return '养成项目正在更新，请稍候'; }
    const owner: number = this.revision;
    const restoreVersion: number = this.planRestoreVersion;
    this.planBusy = true;
    try {
      CultivationRepo.requireCurrent(restoreVersion);
      const message: string = await action();
      if (owner !== this.revision || message.length === 0) { return ''; }
      CultivationRepo.requireCurrent(restoreVersion);
      this.planMessage = message;
      if (reload !== undefined && !reload()) { return message; }
      try { await this.reloadEntries(); }
      catch (e) { if (owner === this.revision) { this.planMessage += `，列表刷新失败：${(e as Error).message}`; } }
    } catch (e) {
      if (owner === this.revision) {
        this.planMessage = (e as Error).message;
        if (e instanceof CultivationConflict) {
          // The previous checkbox is stale. Never replay it against the refreshed project.
          await this.readPlan();
          if (owner === this.revision && !this.planMessage) { this.planMessage = e.message; }
        }
      }
    }
    finally { if (owner === this.revision) { this.planBusy = false; } }
    return owner === this.revision ? this.planMessage : '';
  }

  private repairReview(project: CultivateProject, total: number, repairs: CultivationExperienceRepair[]): CultivationRepairReview {
    const review: CultivationRepairReview = new CultivationRepairReview();
    review.projectName = project.name;
    review.skipped = total - repairs.length;
    const first: CultivationExperienceRepair | undefined = repairs[0];
    review.bookIcon = first?.books.icon ?? '';
    review.moraIcon = first?.mora.icon ?? '';
    for (const repair of repairs) {
      const entry: CultivateEntry = repair.entry;
      const avatar: WikiAvatarMeta | undefined = this.avatarMetadata.get(entry.avatarId);
      const row: CultivationRepairRow = new CultivationRepairRow();
      row.entryId = entry.id;
      row.avatarId = entry.avatarId;
      row.name = avatar?.name || avatar?.canonicalName || entry.name;
      const icon: string = avatar?.icon || entry.icon;
      if (/^UI_AvatarIcon_[A-Za-z0-9_-]+$/.test(icon)) { row.icon = icon; }
      row.level = entry.level;
      row.targetLevel = entry.targetLevel;
      row.books = repair.books.num;
      row.mora = repair.mora.num - (repair.previousMora?.count ?? 0);
      row.resetMora = repair.previousMora?.finished ?? false;
      review.books += row.books;
      review.mora += row.mora;
      if (row.resetMora) { review.resetCount++; }
      review.rows.push(row);
    }
    return review;
  }

  async repairLegacyExperience(projectId: number, confirm: (review: CultivationRepairReview) => Promise<boolean>,
    current: () => boolean, describe: (updated: number) => string): Promise<string> {
    const owner: number = this.revision;
    const request: number = this.entryRequest;
    const restored: number = AppStorage.get<number>('restoredPreferencesVersion') ?? 0;
    const restoreVersion: number = this.planRestoreVersion;
    const version: number = AppStorage.get<number>('cultivationDataVersion') ?? 0;
    const displayed: CultivateEntry[] = this.planEntries;
    const owns = (): boolean => owner === this.revision && request === this.entryRequest &&
      DatabaseRestoreState.current(restoreVersion) &&
      this.currentProjectId === projectId && this.planEntries === displayed &&
      restored === (AppStorage.get<number>('restoredPreferencesVersion') ?? 0) &&
      version === (AppStorage.get<number>('cultivationDataVersion') ?? 0) && current();
    let updated: number = -1;
    return this.writePlan(projectId, async (): Promise<string> => {
      const snapshot: InventorySnapshot = this.reviewedInventory(projectId);
      const project: CultivateProject = new CultivateProject();
      project.restoreVersion = snapshot.restoreVersion;
      project.id = snapshot.id; project.name = snapshot.name;
      project.createdAt = snapshot.createdAt; project.serverTimeZoneOffset = snapshot.offset;
      updated = await CultivationService.repairLegacyExperience(project, displayed,
        (repairs: CultivationExperienceRepair[]): Promise<boolean> =>
          confirm(this.repairReview(project, displayed.length, repairs)), owns);
      return updated < 0 ? '' : describe(updated);
    }, (): boolean => updated > 0);
  }

  private reviewedInventory(projectId: number): InventorySnapshot {
    const snapshot: InventorySnapshot | undefined = this.inventorySnapshot;
    if (snapshot === undefined || snapshot.id !== projectId) { throw new Error('养成项目已变更，请刷新后重试'); }
    InventoryRepo.requireCurrent(snapshot.restoreVersion);
    return snapshot;
  }

  /** Low-tier stock may close several higher-tier gaps. Keep every unaffected row and all goal objects. */
  private applyStock(snapshot: InventorySnapshot): boolean {
    const counts: Map<number, number> = snapshot.counts;
    const stats: ResinStatisticsResult = this.materialStats(this.materialRequirements, counts);
    const rows: InventoryMaterialView[] = this.inventoryRows.slice();
    const changed: Map<number, InventoryMaterialView> = new Map<number, InventoryMaterialView>();
    let seen: number = 0;
    for (let i: number = 0; i < rows.length; i++) {
      const row: InventoryMaterialView = rows[i];
      const known: boolean = counts.has(row.itemId);
      if (known) { seen++; }
      // A custom material can enter or leave the catalog through another window's replacement.
      if (row.known && !known && row.planned === 0 && !InventoryMaterialReference.includes(row.itemId)) { return false; }
      const current: number = counts.get(row.itemId) ?? 0;
      const shortfall: number = stats.materialShortfalls.get(row.itemId) ?? 0;
      const experience: ExperienceBookBalance | undefined = stats.experienceBooks.get(row.itemId);
      if (row.known === known && row.current === current && row.matchesDemand(shortfall, experience)) { continue; }
      const next: InventoryMaterialView = row.withDemand(row.required, shortfall, experience);
      next.known = known;
      next.current = current;
      rows[i] = next;
      changed.set(next.itemId, next);
    }
    if (seen !== counts.size) { return false; }
    this.inventorySnapshot = snapshot;
    this.inventoryRows = rows;
    this.resinStats = stats;
    this.changedStock = changed;
    this.inventoryRevision++;
    return true;
  }

  hasNewStock(): boolean {
    const snapshot: InventorySnapshot | undefined = this.inventorySnapshot;
    return snapshot !== undefined && snapshot.id === this.currentProjectId &&
      DatabaseRestoreState.current(snapshot.restoreVersion) &&
      InventoryService.stockVersion(snapshot.id) !== snapshot.stockVersion;
  }

  /** Apply only a stock change. An in-flight owner, language or plan change supersedes this read. */
  async refreshStock(current: () => boolean): Promise<boolean> {
    const snapshot: InventorySnapshot | undefined = this.inventorySnapshot;
    if (!snapshot || !this.hasNewStock() || this.planState === CultivationPlanState.Failed) { return false; }
    const request: number = this.entryRequest;
    const revision: number = this.revision;
    const owns: () => boolean = (): boolean => current() && !this.planBusy && !this.planLoading &&
      revision === this.revision && request === this.entryRequest && this.inventorySnapshot === snapshot &&
      this.currentProjectId === snapshot.id && DatabaseRestoreState.current(snapshot.restoreVersion) &&
      this.planDataVersion === (AppStorage.get<number>('cultivationDataVersion') ?? 0) &&
      this.materialLabelVersion === (AppStorage.get<number>('helpLocaleVersion') ?? 0);
    if (!owns()) { return false; }
    try {
      const next: InventorySnapshot = await InventoryService.readStock(snapshot);
      if (!owns() || next.stockVersion !== InventoryService.stockVersion(snapshot.id)) { return false; }
      if (this.applyStock(next)) { return true; }
    } catch (_) {
      if (!owns()) { return false; }
    }
    // A new custom material changes the catalog. Use the normal read path, never replay a committed write.
    await this.loadPlan();
    return current() && this.currentProjectId === snapshot.id && this.inventorySnapshot !== snapshot;
  }

  async setInventoryCount(projectId: number, itemId: number, count: number,
    describe?: (confirmed: number | undefined) => string): Promise<string> {
    const owner: number = this.revision;
    const request: number = this.entryRequest;
    const version: number = this.planDataVersion;
    let applied: boolean = false;
    return this.writePlan(projectId, async (): Promise<string> => {
      if (version !== (AppStorage.get<number>('cultivationDataVersion') ?? 0)) { throw new CultivationConflict(); }
      const expected: InventorySnapshot = this.reviewedInventory(projectId);
      const next: InventorySnapshot | undefined = await InventoryService.saveCount(expected, itemId, count);
      if (owner !== this.revision || projectId !== this.currentProjectId) { return ''; }
      CultivationRepo.requireCurrent(expected.restoreVersion);
      if (next !== undefined && request === this.entryRequest && this.inventorySnapshot === expected &&
        version === (AppStorage.get<number>('cultivationDataVersion') ?? 0) &&
        this.materialLabelVersion === (AppStorage.get<number>('helpLocaleVersion') ?? 0)) {
        applied = this.applyStock(next);
      }
      return next === undefined ? '已更新库存' : describe?.(next.counts.get(itemId)) ?? '已更新库存';
    }, (): boolean => !applied);
  }

  getBackpackArchives(): Promise<BackpackArchive[]> { return BackpackService.getArchives(); }

  async clearInventory(projectId: number): Promise<string> {
    return this.writePlan(projectId, async (): Promise<string> => {
      await InventoryService.clear(projectId, this.reviewedInventory(projectId));
      return '已清空项目库存';
    });
  }

  async syncBackpackInventory(archive: BackpackArchive, projectId: number,
    confirm: (summary: InventoryReview) => Promise<boolean>, current: () => boolean): Promise<string> {
    const owner: number = this.revision;
    return this.writePlan(projectId, async (): Promise<string> => {
      const project: CultivateProject | undefined = this.projects.find((item: CultivateProject): boolean => item.id === projectId);
      if (!project) { throw new Error('养成项目已变更'); }
      const snapshot: InventorySnapshot = this.reviewedInventory(projectId);
      const owns = (): boolean => owner === this.revision && this.inventorySnapshot === snapshot &&
        DatabaseRestoreState.current(snapshot.restoreVersion) && this.currentProjectId === projectId && current();
      const count: number | undefined = await BackpackService.syncReviewed(archive, project, true, confirm, owns, snapshot);
      return count === undefined ? '' : `已从背包同步 ${count} 种养成材料`;
    });
  }

  async importInventoryText(projectId: number, text: string, confirm: (summary: InventoryReview) => Promise<boolean>,
    current: () => boolean): Promise<string> {
    const owner: number = this.revision;
    return this.writePlan(projectId, async (): Promise<string> => {
      const expected: InventorySnapshot = this.reviewedInventory(projectId);
      const owns = (): boolean => owner === this.revision && this.inventorySnapshot === expected &&
        DatabaseRestoreState.current(expected.restoreVersion) && this.currentProjectId === projectId && current();
      if (!owns()) { return ''; }
      const job: InventoryImportJob = new InventoryImportJob();
      this.inventoryJob = job;
      try {
        const file: InventoryFile = await job.read(text);
        const count: number = await InventoryService.mergeReviewed(file, expected, confirm, owns);
        return count === 0 ? '' : `已合并导入 ${count} 种材料`;
      } finally { if (this.inventoryJob === job) { this.inventoryJob = undefined; } }
    });
  }

  /** One session owns every batch, including retries and the final write after local calculation. */
  private syncOwner(): () => boolean {
    const revision: number = this.revision;
    const restoreVersion: number = this.planRestoreVersion;
    const projectId: number = this.currentProjectId;
    const uid: string = this.loadedUid;
    const users: UserService = UserService.getInstance();
    const accountId: number = users.getCurrentUser()?.id ?? 0;
    const session: number = users.sessionRevision();
    return (): boolean => revision === this.revision && projectId === this.currentProjectId &&
      DatabaseRestoreState.current(restoreVersion) &&
      uid === (AppStorage.get<string>('currentUid') ?? '') && !users.isSessionTransitionPending() &&
      session === users.sessionRevision() && accountId === (users.getCurrentUser()?.id ?? 0);
  }

  private requireAccount(isCurrent: () => boolean): void {
    if (!isCurrent()) { throw new Error('账号已切换，请重新同步'); }
  }

  async syncInventory(): Promise<string> {
    const uid: string = this.loadedUid;
    const projectId: number = this.currentProjectId;
    const isCurrent: () => boolean = this.syncOwner();
    return this.writePlan(projectId, async (): Promise<string> => {
      if (uid.length === 0) { throw new Error('请先登录并选择游戏 UID'); }
      this.requireAccount(isCurrent);
      const expected: InventorySnapshot = this.reviewedInventory(projectId);
      const calculator: CalculateService = CalculateService.getInstance();
      const catalog: CalculateInventoryCatalog = await calculator.fetchInventoryCatalog();
      const deltas: CalAvatarDelta[] = await CultivationService.inventoryCalculatorInputs(catalog);
      this.requireAccount(isCurrent);
      const result: CalBatchResult = await calculator.batchCompute(deltas, uid);
      this.requireAccount(isCurrent);
      const count: number = await InventoryService.syncFromCalculator(projectId, result, expected);
      return `已同步计算器返回的 ${count} 种材料库存`;
    });
  }

  async syncProjectProgress(): Promise<string> {
    const projectId: number = this.currentProjectId;
    const isCurrent: () => boolean = this.syncOwner();
    return this.writePlan(projectId, async (): Promise<string> => {
      const update: CultivationProgressUpdate = await CultivationService.prepareProjectProgress(
        this.loadedUid, this.planEntries, isCurrent);
      this.requireAccount(isCurrent);
      if (update.entries.length === 0) { return `没有可更新的角色进度，跳过 ${update.skipped} 项`; }
      const report: CultivationSaveReport = await CultivationService.save(projectId, update.entries, true);
      return `已同步 ${report.updated} 个角色目标的当前进度，跳过 ${update.skipped} 项`;
    });
  }

  async setResinWorldLevel(worldLevel: number): Promise<void> {
    const stats: ResinStatisticsResult | undefined = this.resinStats;
    if (!DatabaseRestoreState.current(this.planRestoreVersion) || stats === undefined ||
      this.currentProjectId <= 0 || !Number.isInteger(worldLevel) ||
      worldLevel < 5 || worldLevel > 9 || worldLevel === this.resinWorldLevel || this.planBusy || this.planLoading) { return; }
    try {
      const next: ResinStatisticsResult = ResinStatisticsService.forWorldLevel(stats, worldLevel);
      PreferencesStore.setNumber(KEY_RESIN_WORLD_LEVEL, worldLevel);
      this.resinWorldLevel = worldLevel;
      this.resinStats = next;
    } catch (e) { this.planMessage = `刷新树脂统计失败：${(e as Error).message}`; }
  }

  async selectProject(id: number, restoreVersion?: number): Promise<void> {
    if (this.planBusy || id === this.currentProjectId) { return; }
    try {
      CultivationRepo.requireCurrent(restoreVersion ?? this.planRestoreVersion);
      this.projectListRequest++;
      this.setActiveProject(id);
      await this.reloadEntries();
    } catch (e) { this.planMessage = `读取计划失败：${(e as Error).message}`; }
  }

  async createProject(name: string, serverTimeZoneOffset: number, expectedVersion?: number): Promise<boolean> {
    if (this.planBusy || this.planLoading) { return false; }
    const owner: number = this.revision;
    const restoreVersion: number = expectedVersion ?? this.planRestoreVersion;
    this.planBusy = true;
    this.projectListRequest++;
    try {
      const project: CultivateProject = await CultivationService.createProject(name, serverTimeZoneOffset, restoreVersion);
      if (owner !== this.revision) { return false; }
      CultivationRepo.requireCurrent(restoreVersion);
      this.projects = this.projects.concat([project]);
      this.setActiveProject(project.id);
      this.planMessage = `已创建「${project.name}」`;
      try { await this.reloadEntries(); }
      catch (e) { if (owner === this.revision) { this.planMessage += `，列表刷新失败：${(e as Error).message}`; } }
      return owner === this.revision && DatabaseRestoreState.current(restoreVersion);
    } catch (e) {
      if (owner === this.revision) { this.planMessage = (e as Error).message; }
      return false;
    } finally { if (owner === this.revision) { this.planBusy = false; } }
  }

  async deleteCurrentProject(projectId: number, expectedVersion?: number): Promise<string> {
    const owner: number = this.revision;
    const restoreVersion: number = expectedVersion ?? this.planRestoreVersion;
    return this.writePlan(projectId, async (): Promise<string> => {
      CultivationRepo.requireCurrent(restoreVersion);
      const project: CultivateProject | undefined = this.projects.find((item: CultivateProject): boolean => item.id === projectId);
      if (project === undefined) { throw new Error('养成项目已变更'); }
      this.projectListRequest++;
      await CultivationService.deleteProject(project);
      if (owner !== this.revision) { return ''; }
      CultivationRepo.requireCurrent(restoreVersion);
      this.projects = this.projects.filter((project: CultivateProject): boolean => project.id !== projectId);
      this.setActiveProject(this.projects[0]?.id ?? 0);
      return '已删除养成项目';
    });
  }

  /** The legacy calculation path still commits the exact reviewed inputs. */
  async saveResultToPlan(): Promise<boolean> {
    if (this.planBusy || this.prepared.length === 0) { this.message = '请先计算并确认目标'; return false; }
    const owner: number = this.revision;
    const restoreVersion: number = this.planRestoreVersion;
    this.planBusy = true;
    try {
      CultivationRepo.requireCurrent(restoreVersion);
      const report: CultivationSaveReport = await CultivationService.save(this.currentProjectId, this.prepared, false);
      if (owner !== this.revision || !DatabaseRestoreState.current(restoreVersion)) { return false; }
      this.prepared = []; this.result = undefined;
      await this.reloadEntries();
      if (owner !== this.revision || !DatabaseRestoreState.current(restoreVersion)) { return false; }
      this.message = `新增 ${report.added} · 更新 ${report.updated} · 跳过 ${report.skipped}`;
      return true;
    } catch (e) {
      if (owner === this.revision) { this.message = `保存失败：${(e as Error).message}`; }
      return false;
    } finally { if (owner === this.revision) { this.planBusy = false; } }
  }

  async removeEntry(entry: CultivateEntry): Promise<string> {
    return this.writePlan(entry.projectId, async (): Promise<string> => {
      await CultivationService.removeEntry(entry.id, entry);
      return '已移除培养目标';
    });
  }

  /** Reproject the material catalog, not every goal. One tier can release stock for a higher tier. */
  private applyItemToggle(entry: CultivateEntry, item: CultivateEntryItem, snapshot: InventorySnapshot,
    version: number): boolean {
    const index: number = this.planEntries.findIndex((row: CultivateEntry): boolean => row.id === entry.id);
    const visible: number = this.displayEntries.findIndex((row: CultivateEntry): boolean => row.id === entry.id);
    const material: number = this.inventoryRows.findIndex((row: InventoryMaterialView): boolean => row.itemId === item.itemId);
    if (index < 0 || visible < 0 || material < 0 || this.inventorySnapshot !== snapshot ||
      this.materialLabelVersion !== (AppStorage.get<number>('helpLocaleVersion') ?? 0)) { return false; }
    const rows: InventoryMaterialView[] = this.inventoryRows.slice();
    const old: InventoryMaterialView = rows[material];
    const required: number = old.required + (item.finished ? item.count : -item.count);
    if (!Number.isSafeInteger(required) || required < 0 || required > old.planned) { return false; }
    const requirements: Map<number, number> = new Map<number, number>(this.materialRequirements);
    if (required > 0) { requirements.set(item.itemId, required); } else { requirements.delete(item.itemId); }
    const stats: ResinStatisticsResult = this.materialStats(requirements, snapshot.counts);
    for (let i: number = 0; i < rows.length; i++) {
      const row: InventoryMaterialView = rows[i];
      const shortfall: number = stats.materialShortfalls.get(row.itemId) ?? 0;
      const experience: ExperienceBookBalance | undefined = stats.experienceBooks.get(row.itemId);
      if (i === material || !row.matchesDemand(shortfall, experience)) {
        rows[i] = row.withDemand(i === material ? required : row.required, shortfall, experience);
      }
    }
    const changed: CultivateEntry = entry.withToggledItem(item, ++this.entryRequest);
    const entries: CultivateEntry[] = this.planEntries.slice();
    const ordered: CultivateEntry[] = this.displayEntries.slice();
    entries[index] = changed;
    ordered[visible] = changed;
    this.planEntries = entries;
    this.displayEntries = ordered;
    this.inventoryRows = rows;
    this.materialRequirements = requirements;
    this.changedStock = undefined;
    this.inventoryRevision++;
    this.resinStats = stats;
    this.planDataVersion = version;
    this.changedPlanEntry = changed;
    this.planRevision++;
    return true;
  }

  async togglePlanItem(entry: CultivateEntry, itemId: number): Promise<string> {
    const owner: number = this.revision;
    const request: number = this.entryRequest;
    let applied: boolean = false;
    return this.writePlan(entry.projectId, async (): Promise<string> => {
      const current: CultivateEntry | undefined = this.planEntries.find((row: CultivateEntry): boolean => row.id === entry.id);
      if (current === undefined || current.presentationRevision !== entry.presentationRevision ||
        !current.sameContent(entry)) { return ''; }
      const item: CultivateEntryItem | undefined = current.items.find((row: CultivateEntryItem): boolean => row.id === itemId);
      const project: CultivateProject | undefined = this.projects.find((row: CultivateProject): boolean => row.id === entry.projectId);
      const version: number = this.planDataVersion;
      if (item === undefined || project === undefined || version !== (AppStorage.get<number>('cultivationDataVersion') ?? 0)) {
        throw new CultivationConflict();
      }
      const snapshot: InventorySnapshot = this.reviewedInventory(entry.projectId);
      const committed: number = await CultivationService.toggleItem(current, item, project);
      if (owner !== this.revision || entry.projectId !== this.currentProjectId ||
        !DatabaseRestoreState.current(current.restoreVersion)) { return ''; }
      if (request === this.entryRequest && committed === version + 1 &&
        committed === AppStorage.get<number>('cultivationDataVersion')) {
        applied = this.applyItemToggle(current, item, snapshot, committed);
      }
      return item.finished ? '已取消备齐标记' : '已标记为备齐';
    }, (): boolean => !applied);
  }
}
