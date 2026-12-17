import { BackpackArchive, BackpackCategory, BackpackChange, BackpackFilter, BackpackFilterChoice, BackpackFilterKind, BackpackImport,
  BackpackItem, BackpackItemDetails, BackpackManualInput, UiifReview } from '../model/BackpackData';
import { BackpackCatalog, BackpackOrderIndex } from '../model/BackpackCatalog';
import { InventoryReview } from '../service/InventoryService';
import { UiifImportJob } from '../service/UiifImportJob';
import { UiifExportJob } from '../service/UiifExportJob';
import { BackpackService } from '../service/BackpackService';
import { CultivateProject } from '../data/repo/CultivationRepo';
import { BackpackScoreEdit, BackpackScoreProfile, BackpackScoreSettings, BackpackScoring } from '../model/BackpackScore';
import { BackpackScoreService } from '../service/BackpackScoreService';
import { WikiAvatarMeta } from '../service/WikiMetaService';

@Observed
export class BackpackViewModel {
  archives: BackpackArchive[] = [];
  projects: CultivateProject[] = [];
  currentId: number = 0;
  allItems: BackpackItem[] = [];
  categoryCounts: number[] = [];
  private readonly orderIndex: BackpackOrderIndex = new BackpackOrderIndex();
  items: BackpackItem[] = [];
  setChoices: BackpackFilterChoice[] = [];
  private owners: BackpackFilterChoice[] = [];
  private loadouts: Map<number, BackpackItem[]> = new Map<number, BackpackItem[]>();
  private weaponOwners: BackpackFilterChoice[] = [];
  private relicOwners: BackpackFilterChoice[] = [];
  details: BackpackItemDetails = new BackpackItemDetails();
  private detailRequest: number = 0;
  loading: boolean = false;
  message: string = '';
  filter: BackpackFilter = new BackpackFilter();
  scoreSettings: BackpackScoreSettings = new BackpackScoreSettings();
  private generation: number = 0;
  private archiveListRequest: number = 0;
  private projectRequest: number = 0;
  private displayRequest: number = 0;
  private displayPending: number = 0;
  private displayRevision: number = 0;
  private readonly searchIndex: Map<BackpackItem, string> = new Map<BackpackItem, string>();
  private readonly preparedGenerations: WeakMap<BackpackImport, number> = new WeakMap<BackpackImport, number>();
  private active: boolean = true;
  private importJob: UiifImportJob | undefined = undefined;
  private exportJob: UiifExportJob | undefined = undefined;

  activate(): void {
    this.active = true;
    if (this.categoryCounts.length === 0 && this.allItems.length > 0) {
      this.categoryCounts = this.orderIndex.reset(this.allItems);
    }
  }
  invalidate(): void {
    this.active = false;
    this.cancelFileJobs();
    this.generation++;
    this.archiveListRequest++;
    this.loading = false;
    this.searchIndex.clear();
    this.orderIndex.reset([]);
    this.categoryCounts = [];
  }

  private cancelFileJobs(): void {
    this.importJob?.cancel();
    this.importJob = undefined;
    this.exportJob?.cancel();
    this.exportJob = undefined;
  }

  /** A removed or replaced archive must stay unavailable even if loading its successor fails. */
  private clearArchiveData(): void {
    this.currentId = 0;
    this.archives = [];
    this.projects = [];
    this.allItems = [];
    this.items = [];
    this.searchIndex.clear();
    this.categoryCounts = this.orderIndex.reset([]);
    this.filter = new BackpackFilter();
    this.refreshEquipmentChoices([]);
    this.scoreSettings = new BackpackScoreSettings();
    this.details = new BackpackItemDetails();
    this.detailRequest++;
  }

  /** Windows imports add an independent archive. Keep the active rows and edits if their owner is unchanged. */
  async refreshArchiveList(): Promise<boolean> {
    const request: number = ++this.archiveListRequest;
    // A load in progress checks the request number before publishing its selection.
    if (!this.active || this.loading) { return true; }
    const owner: BackpackArchive | undefined = this.currentArchive();
    if (owner === undefined) { return false; }
    try {
      const archives: BackpackArchive[] = await BackpackService.getArchives();
      if (!this.active || request !== this.archiveListRequest) { return true; }
      // A local row edit may have committed while the list was being read.
      if (this.currentArchive() !== owner) { return this.refreshArchiveList(); }
      const index: number = archives.findIndex((archive: BackpackArchive): boolean => archive.id === owner.id);
      const current: BackpackArchive | undefined = archives[index];
      if (current === undefined || current.restoreVersion !== owner.restoreVersion ||
        current.uid !== owner.uid || current.name !== owner.name ||
        current.createdAt !== owner.createdAt || current.updatedAt !== owner.updatedAt ||
        current.source !== owner.source || current.documentJson !== owner.documentJson) { return false; }
      archives[index] = owner;
      this.archives = archives;
      return true;
    } catch (_) {
      return !this.active || request !== this.archiveListRequest;
    }
  }

  /** Keep the selected project only if this is the very same project in the same database. */
  private publishProjects(projects: CultivateProject[]): void {
    const previous: Map<number, CultivateProject> = new Map<number, CultivateProject>();
    for (const project of this.projects) { previous.set(project.id, project); }
    this.projects = projects.map((project: CultivateProject): CultivateProject => {
      const old: CultivateProject | undefined = previous.get(project.id);
      return old && old.restoreVersion === project.restoreVersion && old.createdAt === project.createdAt &&
        old.name === project.name && old.serverTimeZoneOffset === project.serverTimeZoneOffset ? old : project;
    });
  }

  /** Read only the destination headers. Never rebuild equipment, scores or search state for a plan change. */
  async refreshProjects(current: () => boolean): Promise<boolean> {
    if (!this.active || this.loading || !current()) { return false; }
    const request: number = ++this.projectRequest;
    const generation: number = this.generation;
    const archive: BackpackArchive | undefined = this.currentArchive();
    if (!archive || !BackpackService.currentArchive(archive)) { return false; }
    const projects: CultivateProject[] = await BackpackService.getProjects();
    if (!this.active || this.loading || request !== this.projectRequest || generation !== this.generation ||
      archive !== this.currentArchive() || !BackpackService.currentArchive(archive) || !current()) { return false; }
    this.publishProjects(projects);
    return true;
  }

  async load(preferredId: number = 0, discardPrevious: boolean = false): Promise<void> {
    if (!this.active) { return; }
    this.cancelFileJobs();
    const generation: number = ++this.generation;
    const listRequest: number = ++this.archiveListRequest;
    this.loading = true;
    this.message = '';
    if (discardPrevious) { this.clearArchiveData(); }
    try {
      const archives: BackpackArchive[] = await BackpackService.getArchives();
      if (generation !== this.generation) { return; }
      const projects: CultivateProject[] = await BackpackService.getProjects();
      const selected: BackpackArchive | undefined = archives.find((archive: BackpackArchive): boolean => archive.id === preferredId) ??
        archives.find((archive: BackpackArchive): boolean => archive.isSelected) ?? archives[0];
      if (generation !== this.generation) { return; }
      let items: BackpackItem[] = [];
      if (selected !== undefined) {
        // A locale notification can arrive before the new archive is published. Retry only its
        // display read, coalescing notifications and leaving the old archive visible until ready.
        let request: number;
        do {
          request = this.displayRequest;
          items = await BackpackService.getItems(selected.id);
          if (!this.active || generation !== this.generation) { return; }
        } while (request !== this.displayRequest);
      }
      if (!BackpackService.currentArchive(selected)) { throw new Error('档案已更改，请刷新后重试'); }
      if (listRequest !== this.archiveListRequest) {
        await this.load(preferredId);
        return;
      }
      if (this.currentId !== (selected?.id ?? 0)) { this.filter = new BackpackFilter(); }
      this.archives = archives;
      this.publishProjects(projects);
      this.currentId = selected?.id ?? 0;
      this.details = new BackpackItemDetails();
      this.scoreSettings = BackpackScoreService.load();
      this.recalculateScores(items);
    } catch (e) {
      if (generation === this.generation) {
        this.clearArchiveData();
        this.message = (e as Error).message || '读取背包档案失败，请重试';
      }
    } finally { if (generation === this.generation) { this.loading = false; } }
  }

  /** The score notification can also cover character-only choices, which do not change backpack scores. */
  refreshScores(): boolean {
    if (!this.active || this.loading || this.currentId <= 0) { return false; }
    const settings: BackpackScoreSettings = BackpackScoreService.load();
    if (settings.revision === this.scoreSettings.revision && settings.activeId === this.scoreSettings.activeId &&
      settings.warning === this.scoreSettings.warning) { return false; }
    this.scoreSettings = settings;
    this.recalculateScores(this.allItems.slice());
    return true;
  }

  /** Reload labels and keep the current archive, filter and active editor generations. */
  async refreshDisplay(): Promise<boolean> {
    const request: number = ++this.displayRequest;
    const generation: number = this.generation;
    const id: number = this.currentId;
    if (!this.active || this.loading || id <= 0) { return false; }
    this.displayPending++;
    try {
      const items: BackpackItem[] = await BackpackService.getItems(id);
      if (request !== this.displayRequest || generation !== this.generation || id !== this.currentId ||
        !BackpackService.currentArchive(this.currentArchive())) { return false; }
      this.recalculateScores(items);
      return true;
    } catch (e) { return false; }
    finally { this.displayPending--; }
  }

  beginScoreEdit(): BackpackScoreEdit {
    if (!this.active || this.loading || this.currentId <= 0) { throw new Error('请先选择背包档案'); }
    this.refreshScores();
    const edit: BackpackScoreEdit = new BackpackScoreEdit();
    edit.archiveId = this.currentId;
    edit.generation = this.generation;
    edit.settingsRevision = this.scoreSettings.revision;
    edit.profile = BackpackScoreService.active(this.scoreSettings);
    return edit;
  }

  async saveScore(edit: BackpackScoreEdit, profile: BackpackScoreProfile, deletedIds: string[] = []): Promise<boolean> {
    this.verifyScoreOwner(edit);
    await BackpackScoreService.save(profile, edit.settingsRevision, deletedIds);
    // The storage watcher may have already refreshed this window synchronously.
    return edit.archiveId === this.currentId && edit.generation === this.generation && this.refreshScores();
  }

  private verifyScoreOwner(edit: BackpackScoreEdit): void {
    if (!this.active || this.loading || edit.archiveId !== this.currentId || edit.generation !== this.generation ||
      !BackpackService.currentArchive(this.currentArchive())) {
      throw new Error('背包档案或页面已改变，请重新打开评分设置');
    }
  }

  private recalculateScores(items: BackpackItem[]): void {
    const profile: BackpackScoreProfile = BackpackScoreService.active(this.scoreSettings);
    const revision: number = ++this.displayRevision;
    for (const item of items) {
      // A restore can reuse the archive ID, instance ID and raw JSON of a previous row.
      item.displayVersion = revision;
      if (item.kind === 'reliquary') {
        item.score = BackpackScoring.calculate(item.appendPropIds, profile, item.definiteAppendPropIds);
      }
    }
    this.refreshEquipmentChoices(items);
    this.searchIndex.clear();
    this.allItems = items;
    this.categoryCounts = this.orderIndex.reset(items);
    this.applyFilter();
  }

  /** All equipment for this owner, independent of the current category and visible filters. */
  equipment(owner: number): BackpackItem[] {
    if (!this.active || owner <= 0) { return []; }
    return this.loadouts.get(owner) ?? [];
  }

  ownerChoices(category: number): BackpackFilterChoice[] {
    if (category === BackpackCategory.Weapon) { return this.weaponOwners; }
    if (category === BackpackCategory.Reliquary) { return this.relicOwners; }
    return category < 0 ? this.owners : [];
  }

  private refreshEquipmentChoices(items: BackpackItem[]): void {
    // Windows BackpackFilterTokenBuilder visits the lowest SortOrder first. The same set can
    // have several orders by rarity, including zero. Keep equal orders in source order.
    const sets: Map<number, BackpackItem> = new Map<number, BackpackItem>();
    const owners: Map<number, string> = new Map<number, string>();
    const loadouts: Map<number, BackpackItem[]> = new Map<number, BackpackItem[]>();
    const weapons: Set<number> = new Set<number>();
    const relics: Set<number> = new Set<number>();
    for (const item of items) {
      const owner: number = item.equippedAvatarId ?? 0;
      if (owner > 0 && (item.kind === 'weapon' || item.kind === 'reliquary')) {
        if (!owners.has(owner)) { owners.set(owner, item.equippedName || `#${owner}`); }
        const equipment: BackpackItem[] = loadouts.get(owner) ?? [];
        equipment.push(item);
        loadouts.set(owner, equipment);
        if (item.kind === 'weapon') { weapons.add(owner); } else { relics.add(owner); }
      }
      if (item.kind !== 'reliquary' || item.setId <= 0 || !item.setName) { continue; }
      const picked: BackpackItem | undefined = sets.get(item.setId);
      if (picked !== undefined) {
        if ((picked.relicOrder ?? Number.MAX_SAFE_INTEGER) <= (item.relicOrder ?? Number.MAX_SAFE_INTEGER)) { continue; }
        sets.delete(item.setId);
      }
      sets.set(item.setId, item);
    }
    const names: Map<string, number> = new Map<string, number>();
    for (const item of sets.values()) { names.set(item.setName, (names.get(item.setName) ?? 0) + 1); }
    this.setChoices = Array.from(sets.values()).sort((left: BackpackItem, right: BackpackItem): number =>
      (left.relicOrder ?? Number.MAX_SAFE_INTEGER) - (right.relicOrder ?? Number.MAX_SAFE_INTEGER))
      .map((item: BackpackItem): BackpackFilterChoice => new BackpackFilterChoice(BackpackFilterKind.Set, item.setId,
        (names.get(item.setName) ?? 0) > 1 ? `${item.setName} · #${item.setId}` : item.setName));

    const ownerNames: Map<string, number> = new Map<string, number>();
    for (const name of owners.values()) { ownerNames.set(name, (ownerNames.get(name) ?? 0) + 1); }
    const choices: BackpackFilterChoice[] = [];
    for (const pair of owners) {
      const label: string = (ownerNames.get(pair[1]) ?? 0) > 1 ? `${pair[1]} · #${pair[0]}` : pair[1];
      choices.push(new BackpackFilterChoice(BackpackFilterKind.Owner, pair[0], label));
    }
    choices.sort((left: BackpackFilterChoice, right: BackpackFilterChoice): number =>
      left.label === right.label ? left.code - right.code : left.label < right.label ? -1 : 1);
    this.loadouts = loadouts;
    this.owners = choices;
    this.weaponOwners = choices.filter((choice: BackpackFilterChoice): boolean => weapons.has(choice.code));
    this.relicOwners = choices.filter((choice: BackpackFilterChoice): boolean => relics.has(choice.code));

    // Preserve unrelated filters. Rebind translated labels by ID and remove choices absent in the new archive.
    const selected: BackpackFilterChoice[] = [];
    const availableOwners: BackpackFilterChoice[] = this.ownerChoices(this.filter.category);
    for (const choice of this.filter.choices) {
      if (choice.kind !== BackpackFilterKind.Set && choice.kind !== BackpackFilterKind.Owner) {
        selected.push(choice);
        continue;
      }
      const source: BackpackFilterChoice[] = choice.kind === BackpackFilterKind.Set ? this.setChoices : availableOwners;
      const current: BackpackFilterChoice | undefined = source.find((candidate: BackpackFilterChoice): boolean =>
        candidate.code === choice.code);
      if (current !== undefined) { selected.push(current); }
    }
    this.filter.choices = selected;
  }

  /** Replacement snapshots can reuse an instance ID while changing lock, affixes or other details. */
  itemKey(item: BackpackItem): string {
    return `${item.archiveId}:${item.instanceId}:${item.displayVersion}`;
  }

  async inspect(item: BackpackItem | undefined): Promise<void> {
    if (item !== undefined && !this.ownsItem(item)) { return; }
    const request: number = ++this.detailRequest;
    const generation: number = this.generation;
    const display: number = this.displayRevision;
    this.details = new BackpackItemDetails();
    if (!this.active || item === undefined || item.archiveId !== this.currentId) { return; }
    try {
      const result: BackpackItemDetails = await BackpackService.describe(item);
      if (this.active && this.generation === generation && request === this.detailRequest &&
        display === this.displayRevision && item.archiveId === this.currentId) {
        this.details = result;
      }
    } catch (_) {
      // Optional text never blocks access to the underlying UIIF record.
    }
  }

  currentArchive(): BackpackArchive | undefined {
    return this.archives.find((archive: BackpackArchive): boolean => archive.id === this.currentId);
  }

  equippedAvatarLabel(avatarId: number | undefined): string {
    if (avatarId === undefined) { return '装备状态未知'; }
    if (avatarId === 0) { return '未装备'; }
    const name: string = BackpackService.equippedAvatar(avatarId)?.name ?? '';
    return `已装备 · ${name || `角色 ID ${avatarId}`}`;
  }

  equippedAvatarName(avatarId: number | undefined): string {
    if (avatarId === undefined || avatarId <= 0) { return ''; }
    return BackpackService.equippedAvatar(avatarId)?.name || `#${avatarId}`;
  }

  equippedAvatarIcon(avatarId: number | undefined): string {
    if (avatarId === undefined || avatarId === 0) { return ''; }
    const avatar: WikiAvatarMeta | undefined = BackpackService.equippedAvatar(avatarId);
    return avatar?.sideIcon || avatar?.icon || '';
  }

  purchasedStatNames(ids: number[]): string[] {
    return BackpackService.purchasedStatNames(ids);
  }

  applyFilter(): void { this.items = this.orderIndex.matches(this.filter, this.searchIndex); }
  private async reloadAfter(generation: number, preferredId: number = 0): Promise<void> {
    if (this.active && generation === this.generation) { await this.load(preferredId); }
  }

  async select(id: number): Promise<void> {
    if (!this.active || this.loading) { return; }
    const generation: number = this.generation;
    const target: BackpackArchive | undefined = this.archives.find((row: BackpackArchive): boolean => row.id === id);
    if (target === undefined) { throw new Error('背包档案已改变，请重新选择'); }
    await BackpackService.selectArchive(id, target);
    await this.reloadAfter(generation, id);
  }

  async create(name: string, uid: string): Promise<void> {
    if (!this.active || this.loading) { return; }
    const generation: number = this.generation;
    const id: number = await BackpackService.createArchive(name, uid);
    await this.reloadAfter(generation, id);
  }

  async remove(archive: BackpackArchive): Promise<void> {
    if (!this.active || this.loading || archive !== this.currentArchive()) { throw new Error('背包档案已改变，请重新确认'); }
    const generation: number = this.generation;
    await BackpackService.deleteArchive(archive.id, archive);
    if (this.active && generation === this.generation) { await this.load(0, true); }
  }
  async reviewFile(archive: BackpackArchive, text: string, confirm: (summary: UiifReview) => Promise<boolean>,
    current: () => boolean): Promise<number | undefined> {
    if (!this.active || this.loading || archive !== this.currentArchive() || !current()) { return undefined; }
    const generation: number = this.generation;
    const owner: BackpackArchive = new BackpackArchive();
    owner.restoreVersion = archive.restoreVersion;
    owner.id = archive.id;
    owner.uid = archive.uid;
    owner.name = archive.name;
    owner.createdAt = archive.createdAt;
    owner.updatedAt = archive.updatedAt;
    this.cancelFileJobs();
    const job: UiifImportJob = BackpackService.createImportJob();
    this.importJob = job;
    const owns = (): boolean => this.active && this.generation === generation && this.currentId === owner.id &&
      this.importJob === job && current();
    const check = (): void => {
      if (!owns()) { throw new Error('背包预览已取消'); }
    };
    try {
      const total: number | undefined = await BackpackService.reviewFile(owner, text, job, check, confirm);
      if (total === undefined || !owns()) { return undefined; }
      this.importJob = undefined;
      await this.reloadAfter(generation, owner.id);
      return total;
    } catch (error) {
      if (!owns()) { return undefined; }
      if (error instanceof Error) { throw error; }
      throw new Error((error as Error).message ?? '背包导入失败');
    } finally {
      if (this.importJob === job) { this.importJob = undefined; }
    }
  }

  async prepare(text: string): Promise<BackpackImport> {
    const archive: BackpackArchive | undefined = this.currentArchive();
    const generation: number = this.generation;
    if (archive === undefined || !this.active || this.loading) { throw new Error('请先选择背包档案'); }
    const prepared: BackpackImport = await BackpackService.prepareImport(text);
    if (!this.active || generation !== this.generation || archive.id !== this.currentId) {
      throw new Error('档案选择已改变，请重新导入');
    }
    prepared.restoreVersion = archive.restoreVersion;
    prepared.targetArchiveId = archive.id;
    prepared.targetUid = archive.uid;
    prepared.targetCreatedAt = archive.createdAt;
    prepared.targetUpdatedAt = archive.updatedAt;
    this.preparedGenerations.set(prepared, generation);
    return prepared;
  }
  async importSnapshot(id: number, prepared: BackpackImport): Promise<void> {
    if (!this.active || this.loading || id !== this.currentId || this.preparedGenerations.get(prepared) !== this.generation) {
      throw new Error('目标档案已更改，请重新导入');
    }
    const generation: number = this.generation;
    await BackpackService.importSnapshot(id, prepared);
    await this.reloadAfter(generation, id);
  }
  async addManual(input: BackpackManualInput): Promise<void> {
    const generation: number = this.generation;
    const archive: BackpackArchive | undefined = this.currentArchive();
    if (!this.active || this.loading || archive === undefined) { throw new Error('请选择背包档案'); }
    const id: number = archive.id;
    const change: BackpackChange = await BackpackService.addManual(id, input, archive,
      (): boolean => this.active && this.generation === generation && id === this.currentId);
    await this.publishChange(generation, change);
  }
  async exportArchive(id: number): Promise<string> {
    const archive: BackpackArchive | undefined = this.currentArchive();
    if (!this.active || this.loading || archive === undefined || archive.id !== id) {
      throw new Error('背包档案已改变，请重新选择');
    }
    this.cancelFileJobs();
    const generation: number = this.generation;
    const job: UiifExportJob = BackpackService.createExportJob();
    this.exportJob = job;
    try {
      const text: string = await BackpackService.exportArchive(id, job, archive);
      if (!this.active || generation !== this.generation || this.currentId !== id || this.exportJob !== job) {
        throw new Error('已取消背包导出');
      }
      return text;
    } finally {
      if (this.exportJob === job) { this.exportJob = undefined; }
    }
  }
  async syncMaterials(archive: BackpackArchive, project: CultivateProject, replace: boolean,
    confirm: (summary: InventoryReview) => Promise<boolean>, current: () => boolean): Promise<number | undefined> {
    if (!this.active || this.loading || archive !== this.currentArchive()) { throw new Error('背包档案已改变，请重新确认'); }
    if (!this.projects.includes(project)) { throw new Error('养成项目已改变，请重新确认'); }
    const generation: number = this.generation;
    const owns = (): boolean => this.active && !this.loading && generation === this.generation &&
      archive.id === this.currentId && current();
    return BackpackService.syncReviewed(archive, project, replace, confirm, owns);
  }
  ownsItem(item: BackpackItem, visibleOnly: boolean = false): boolean {
    const rows: BackpackItem[] = visibleOnly ? this.items : this.allItems;
    return this.active && !this.loading && this.currentId > 0 && item.archiveId === this.currentId &&
      rows.some((row: BackpackItem): boolean => row.instanceId === item.instanceId &&
        row.displayVersion === item.displayVersion && row.rawJson === item.rawJson);
  }

  private requireItemArchive(item: BackpackItem): BackpackArchive {
    const archive: BackpackArchive | undefined = this.currentArchive();
    if (!this.active || this.loading || archive === undefined || item.archiveId !== archive.id) {
      throw new Error('背包档案已改变，请重新选择物品');
    }
    if (!this.ownsItem(item)) { throw new Error('此物品已被删除或替换，请重新选择'); }
    return archive;
  }

  /** A single-row edit preserves the other display objects, cached keywords and list keys. */
  private async publishChange(generation: number, change: BackpackChange, previous?: BackpackItem): Promise<void> {
    const id: number = change.archive.id;
    if (!this.active || generation !== this.generation || id !== this.currentId) { return; }
    const request: number = this.displayRequest;
    const revision: number = this.displayRevision;
    const item: BackpackItem | undefined = change.item;
    if (item !== undefined) {
      try { await BackpackService.displayChange(item); }
      catch (_) { await this.reloadAfter(generation, id); return; }
    }
    if (!this.active || generation !== this.generation || id !== this.currentId) { return; }
    if (!BackpackService.currentArchive(change.archive)) { return; }
    if (this.displayPending > 0 || request !== this.displayRequest || revision !== this.displayRevision ||
      (item === undefined && previous === undefined)) {
      await this.reloadAfter(generation, id);
      return;
    }
    const rows: BackpackItem[] = this.allItems.slice();
    const instanceId: string = previous?.instanceId ?? item?.instanceId ?? '';
    const index: number = rows.findIndex((entry: BackpackItem): boolean => entry.instanceId === instanceId);
    if (previous === undefined ? index >= 0 : index < 0 || rows[index].rawJson !== previous.rawJson) {
      await this.reloadAfter(generation, id);
      return;
    }
    this.generation++;
    this.detailRequest++;
    this.details = new BackpackItemDetails();
    if (index >= 0) { this.searchIndex.delete(rows[index]); }
    if (item === undefined) {
      rows.splice(index, 1);
    } else {
      item.displayVersion = ++this.displayRevision;
      if (item.kind === 'reliquary') {
        item.score = BackpackScoring.calculate(item.appendPropIds, BackpackScoreService.active(this.scoreSettings),
          item.definiteAppendPropIds);
      }
      if (index >= 0) { rows[index] = item; } else { rows.push(item); }
    }
    if (item?.kind === 'reliquary' || previous?.kind === 'reliquary' ||
      (previous?.equippedAvatarId ?? 0) > 0 || (item?.equippedAvatarId ?? 0) > 0) {
      this.refreshEquipmentChoices(rows);
    }
    this.archives = this.archives.map((archive: BackpackArchive): BackpackArchive =>
      archive.id === id ? change.archive : archive);
    this.allItems = rows;
    this.categoryCounts = this.orderIndex.reset(rows);
    this.applyFilter();
  }

  async categorize(item: BackpackItem, category: number): Promise<void> {
    const archive: BackpackArchive = this.requireItemArchive(item);
    const generation: number = this.generation;
    const change: BackpackChange = await BackpackService.categorize(archive.id, item.instanceId, category, item.rawJson, archive);
    await this.publishChange(generation, change, item);
  }
  async updateCount(item: BackpackItem, count: string): Promise<void> {
    const archive: BackpackArchive = this.requireItemArchive(item);
    const generation: number = this.generation;
    const change: BackpackChange = await BackpackService.updateCount(archive.id, item.instanceId, count, item.rawJson, archive);
    await this.publishChange(generation, change, item);
  }
  async removeItem(item: BackpackItem): Promise<void> {
    const archive: BackpackArchive = this.requireItemArchive(item);
    const generation: number = this.generation;
    const change: BackpackChange = await BackpackService.removeItem(archive.id, item.instanceId, item.rawJson, archive);
    await this.publishChange(generation, change, item);
  }
}
