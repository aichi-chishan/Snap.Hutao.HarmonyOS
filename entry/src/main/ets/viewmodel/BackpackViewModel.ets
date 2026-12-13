import { BackpackArchive, BackpackFilter, BackpackFilterChoice, BackpackFilterKind, BackpackImport,
  BackpackItem, BackpackItemDetails, BackpackManualInput } from '../model/BackpackData';
import { BackpackCatalog } from '../model/BackpackCatalog';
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
  items: BackpackItem[] = [];
  setChoices: BackpackFilterChoice[] = [];
  details: BackpackItemDetails = new BackpackItemDetails();
  private detailRequest: number = 0;
  loading: boolean = false;
  message: string = '';
  filter: BackpackFilter = new BackpackFilter();
  scoreSettings: BackpackScoreSettings = new BackpackScoreSettings();
  private generation: number = 0;
  private displayRequest: number = 0;
  private displayRevision: number = 0;
  private readonly searchIndex: Map<BackpackItem, string> = new Map<BackpackItem, string>();
  private active: boolean = true;

  activate(): void { this.active = true; }
  invalidate(): void { this.active = false; this.generation++; this.loading = false; this.searchIndex.clear(); }

  async load(preferredId: number = 0): Promise<void> {
    if (!this.active) { return; }
    const generation: number = ++this.generation;
    this.loading = true;
    this.message = '';
    try {
      const archives: BackpackArchive[] = await BackpackService.getArchives();
      const projects: CultivateProject[] = await BackpackService.getProjects();
      const selected: BackpackArchive | undefined = archives.find((archive: BackpackArchive): boolean => archive.id === preferredId) ??
        archives.find((archive: BackpackArchive): boolean => archive.isSelected) ?? archives[0];
      const items: BackpackItem[] = selected === undefined ? [] : await BackpackService.getItems(selected.id);
      if (generation !== this.generation) { return; }
      this.archives = archives;
      this.projects = projects;
      this.currentId = selected?.id ?? 0;
      this.scoreSettings = BackpackScoreService.load();
      this.recalculateScores(items);
    } catch (e) {
      if (generation === this.generation) { this.message = (e as Error).message; }
    } finally { if (generation === this.generation) { this.loading = false; } }
  }

  /** Reload labels and keep the current archive, filter and active editor generations. */
  async refreshDisplay(): Promise<boolean> {
    const request: number = ++this.displayRequest;
    const generation: number = this.generation;
    const id: number = this.currentId;
    if (!this.active || id <= 0) { return false; }
    try {
      const items: BackpackItem[] = await BackpackService.getItems(id);
      if (request !== this.displayRequest || generation !== this.generation || id !== this.currentId) { return false; }
      this.recalculateScores(items);
      return true;
    } catch (e) { return false; }
  }

  beginScoreEdit(): BackpackScoreEdit {
    if (!this.active || this.loading || this.currentId <= 0) { throw new Error('请先选择背包档案'); }
    this.scoreSettings = BackpackScoreService.load();
    const edit: BackpackScoreEdit = new BackpackScoreEdit();
    edit.archiveId = this.currentId;
    edit.generation = this.generation;
    edit.settingsRevision = this.scoreSettings.revision;
    edit.profile = BackpackScoreService.active(this.scoreSettings);
    return edit;
  }

  saveScore(edit: BackpackScoreEdit, profile: BackpackScoreProfile, deletedIds: string[] = []): void {
    this.verifyScoreOwner(edit);
    this.scoreSettings = BackpackScoreService.save(profile, edit.settingsRevision, deletedIds);
    this.recalculateScores(this.allItems.slice());
  }

  private verifyScoreOwner(edit: BackpackScoreEdit): void {
    if (!this.active || this.loading || edit.archiveId !== this.currentId || edit.generation !== this.generation) {
      throw new Error('背包档案或页面已改变，请重新打开评分设置');
    }
  }

  private recalculateScores(items: BackpackItem[]): void {
    const profile: BackpackScoreProfile = BackpackScoreService.active(this.scoreSettings);
    const sets: Map<number, string> = new Map<number, string>();
    for (const item of items) {
      if (item.kind === 'reliquary') {
        item.score = BackpackScoring.calculate(item.appendPropIds, profile, item.definiteAppendPropIds);
      }
      if (item.setId > 0 && item.setName.length > 0) { sets.set(item.setId, item.setName); }
    }
    this.setChoices = Array.from(sets.keys()).sort((left: number, right: number): number => left - right)
      .map((id: number): BackpackFilterChoice => new BackpackFilterChoice(BackpackFilterKind.Set, id, sets.get(id) ?? ''));
    this.displayRevision++;
    this.searchIndex.clear();
    this.allItems = items;
    this.applyFilter();
  }

  /** Replacement snapshots can reuse an instance ID while changing lock, affixes or other details. */
  itemKey(item: BackpackItem): string {
    return `${this.displayRevision}:${item.archiveId}:${item.instanceId}`;
  }

  async inspect(item: BackpackItem | undefined): Promise<void> {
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

  equippedAvatarIcon(avatarId: number | undefined): string {
    if (avatarId === undefined || avatarId === 0) { return ''; }
    const avatar: WikiAvatarMeta | undefined = BackpackService.equippedAvatar(avatarId);
    return avatar?.sideIcon || avatar?.icon || '';
  }

  purchasedStatNames(ids: number[]): string[] {
    return BackpackService.purchasedStatNames(ids);
  }

  applyFilter(): void { this.items = BackpackCatalog.filter(this.allItems, this.filter, this.searchIndex); }
  private async reloadAfter(generation: number, preferredId: number = 0): Promise<void> {
    if (this.active && generation === this.generation) { await this.load(preferredId); }
  }

  async select(id: number): Promise<void> {
    if (!this.active || this.loading) { return; }
    const generation: number = this.generation;
    await BackpackService.selectArchive(id);
    await this.reloadAfter(generation, id);
  }

  async create(name: string, uid: string): Promise<void> {
    if (!this.active || this.loading) { return; }
    const generation: number = this.generation;
    const id: number = await BackpackService.createArchive(name, uid);
    await this.reloadAfter(generation, id);
  }

  async remove(archive: BackpackArchive): Promise<void> {
    if (!this.active || this.loading || archive.id !== this.currentId) { throw new Error('背包档案已改变，请重新确认'); }
    const generation: number = this.generation;
    await BackpackService.deleteArchive(archive.id, archive);
    await this.reloadAfter(generation);
  }
  async prepare(text: string): Promise<BackpackImport> {
    const archive: BackpackArchive | undefined = this.currentArchive();
    const generation: number = this.generation;
    if (archive === undefined || !this.active) { throw new Error('请先选择背包档案'); }
    const prepared: BackpackImport = await BackpackService.prepareImport(text);
    if (!this.active || generation !== this.generation || archive.id !== this.currentId) {
      throw new Error('档案选择已改变，请重新导入');
    }
    prepared.targetArchiveId = archive.id;
    prepared.targetUid = archive.uid;
    prepared.targetCreatedAt = archive.createdAt;
    prepared.targetUpdatedAt = archive.updatedAt;
    return prepared;
  }
  async importSnapshot(id: number, prepared: BackpackImport): Promise<void> {
    if (!this.active || this.loading || id !== this.currentId) { throw new Error('目标档案已更改，请重新导入'); }
    const generation: number = this.generation;
    await BackpackService.importSnapshot(id, prepared);
    await this.reloadAfter(generation, id);
  }
  async addManual(input: BackpackManualInput): Promise<void> {
    const generation: number = this.generation;
    const archive: BackpackArchive | undefined = this.currentArchive();
    if (!this.active || this.loading || archive === undefined) { throw new Error('请选择背包档案'); }
    const id: number = archive.id;
    await BackpackService.addManual(id, input, archive,
      (): boolean => this.active && this.generation === generation && id === this.currentId);
    await this.reloadAfter(generation, id);
  }
  exportArchive(id: number): Promise<string> { return BackpackService.exportArchive(id); }
  async syncMaterials(archive: BackpackArchive, project: CultivateProject, replace: boolean): Promise<number> {
    if (!this.active || this.loading || archive.id !== this.currentId) { throw new Error('背包档案已改变，请重新确认'); }
    return BackpackService.syncMaterials(archive.id, project.id, replace, archive, project);
  }
  private requireItemArchive(item: BackpackItem): number {
    if (!this.active || this.loading || item.archiveId !== this.currentId) {
      throw new Error('背包档案已改变，请重新选择物品');
    }
    return item.archiveId;
  }
  async categorize(item: BackpackItem, category: number): Promise<void> {
    const id: number = this.requireItemArchive(item);
    const generation: number = this.generation;
    await BackpackService.categorize(id, item.instanceId, category, item.rawJson);
    await this.reloadAfter(generation, id);
  }
  async updateCount(item: BackpackItem, count: string): Promise<void> {
    const id: number = this.requireItemArchive(item);
    const generation: number = this.generation;
    await BackpackService.updateCount(id, item.instanceId, count, item.rawJson);
    await this.reloadAfter(generation, id);
  }
  async removeItem(item: BackpackItem): Promise<void> {
    const id: number = this.requireItemArchive(item);
    const generation: number = this.generation;
    await BackpackService.removeItem(id, item.instanceId, item.rawJson);
    await this.reloadAfter(generation, id);
  }
}
