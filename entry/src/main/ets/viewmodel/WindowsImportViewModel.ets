import { GachaImportProgress } from '../model/GachaArchive';
import { RegionUtil } from '../common/Constants';
import { WindowsArchive, WindowsArchiveKind, WindowsCatalog, WindowsImportError, WindowsImportIssue,
  WindowsImportResult, WindowsPreview } from '../model/WindowsArchive';
import { WindowsImportService } from '../service/WindowsImportService';

@Observed
export class WindowsImportViewModel {
  archives: WindowsArchive[] = [];
  skipped: number = 0;
  selected: WindowsArchive | undefined = undefined;
  completed: number = 0;
  duplicates: number = 0;
  incoming: number = 0;
  present: number = 0;
  incomplete: number = 0;
  backpackUid: string = '';
  weapons: number = 0;
  relics: number = 0;
  materials: number = 0;
  furniture: number = 0;
  newProfiles: number = 0;
  newAssignments: number = 0;
  result: WindowsImportResult | undefined = undefined;
  issue: WindowsImportIssue = WindowsImportIssue.None;
  busy: boolean = false;
  saving: boolean = false;
  writeStatus: GachaImportProgress | undefined = undefined;
  stoppingWrite: boolean = false;

  canCancelWrite(): boolean {
    return this.writeStatus !== undefined && !this.writeStatus.committing && !this.stoppingWrite;
  }

  cancelImportWrite(): void {
    if (this.canCancelWrite()) { this.stoppingWrite = true; }
  }
  private attached: boolean = false;
  private sequence: number = 0;
  private uri: string = '';
  private stamp: string = '';
  private preview: WindowsPreview | undefined = undefined;

  activate(): void { this.attached = true; }

  detach(): void {
    this.attached = false;
    this.sequence++;
    this.busy = false;
    this.saving = false;
    this.writeStatus = undefined;
    this.stoppingWrite = false;
    this.clear();
  }

  private clear(): void {
    this.uri = '';
    this.stamp = '';
    this.archives = [];
    this.skipped = 0;
    this.result = undefined;
    this.dismissPreview();
  }

  private current(sequence: number): boolean { return this.attached && sequence === this.sequence; }

  dismissPreview(): void {
    if (this.saving) { return; }
    this.selected = undefined;
    this.preview = undefined;
    this.completed = 0;
    this.duplicates = 0;
    this.incoming = 0;
    this.present = 0;
    this.incomplete = 0;
    this.backpackUid = '';
    this.weapons = 0;
    this.relics = 0;
    this.materials = 0;
    this.furniture = 0;
    this.newProfiles = 0;
    this.newAssignments = 0;
    this.issue = WindowsImportIssue.None;
  }

  cancel(): void {
    if (!this.attached || this.saving) { return; }
    this.sequence++;
    this.busy = false;
    this.dismissPreview();
  }

  async choose(pick: () => Promise<string>): Promise<void> {
    if (!this.attached || this.busy || this.saving) { return; }
    const sequence: number = ++this.sequence;
    this.busy = true;
    this.issue = WindowsImportIssue.None;
    try {
      const uri: string = await pick();
      if (!this.current(sequence) || !uri) { return; }
      this.clear();
      const catalog: WindowsCatalog = await WindowsImportService.catalog(uri, (): boolean => this.current(sequence));
      if (!this.current(sequence)) { return; }
      this.skipped = catalog.skipped;
      if (catalog.archives.length === 0) { this.issue = WindowsImportIssue.Empty; return; }
      this.uri = uri;
      this.stamp = catalog.stamp;
      this.archives = catalog.archives;
    } catch (error) {
      if (this.current(sequence)) {
        this.issue = error instanceof WindowsImportError ? error.issue : WindowsImportIssue.File;
      }
    } finally { if (this.current(sequence)) { this.busy = false; } }
  }

  async prepare(key: string): Promise<void> {
    if (!this.attached || this.busy || this.saving || this.selected !== undefined) { return; }
    const archive: WindowsArchive | undefined = this.archives.find((item: WindowsArchive): boolean => item.key() === key);
    if (archive === undefined) { return; }
    const sequence: number = ++this.sequence;
    this.busy = true;
    this.result = undefined;
    this.issue = WindowsImportIssue.None;
    try {
      const prepared: WindowsPreview = await WindowsImportService.prepare(this.uri, this.stamp, archive,
        (): boolean => this.current(sequence));
      if (!this.current(sequence)) { return; }
      this.preview = prepared;
      this.completed = prepared.completed;
      this.duplicates = prepared.duplicates;
      this.incoming = prepared.incoming;
      this.present = prepared.present;
      this.incomplete = prepared.project?.incomplete ?? 0;
      this.weapons = prepared.backpack?.weaponCount ?? 0;
      this.relics = prepared.backpack?.reliquaryCount ?? 0;
      this.materials = prepared.backpack?.materialCount ?? 0;
      this.furniture = prepared.backpack?.furnitureCount ?? 0;
      this.newProfiles = prepared.scores?.additions ?? 0;
      this.newAssignments = prepared.scores?.assignments ?? 0;
      this.selected = archive;
    } catch (error) {
      if (this.current(sequence)) {
        const issue: WindowsImportIssue = error instanceof WindowsImportError ? error.issue : WindowsImportIssue.Data;
        if (issue === WindowsImportIssue.Changed || issue === WindowsImportIssue.File) { this.clear(); }
        this.issue = issue;
      }
    } finally { if (this.current(sequence)) { this.busy = false; } }
  }

  canConfirm(): boolean {
    return this.attached && !this.busy && !this.saving && this.preview !== undefined && this.selected !== undefined &&
      (this.selected.kind !== WindowsArchiveKind.Scores || this.newProfiles + this.newAssignments > 0) &&
      (this.selected.kind !== WindowsArchiveKind.Backpack || RegionUtil.isCnUid(this.backpackUid));
  }

  async confirm(): Promise<void> {
    if (!this.canConfirm() || this.preview === undefined || this.selected === undefined) { return; }
    const sequence: number = ++this.sequence;
    const key: string = this.selected.key();
    this.saving = true;
    this.stoppingWrite = false;
    this.issue = WindowsImportIssue.None;
    try {
      const check = (): void => {
        if (!this.current(sequence) || this.stoppingWrite) { throw new WindowsImportError(WindowsImportIssue.Cancelled); }
      };
      const result: WindowsImportResult = await WindowsImportService.commit(this.preview, this.backpackUid, check,
        (status: GachaImportProgress): void => { check(); this.writeStatus = status; });
      if (!this.current(sequence)) { return; }
      this.saving = false;
      this.dismissPreview();
      this.archives = this.archives.filter((item: WindowsArchive): boolean => item.key() !== key);
      this.result = result;
      if (this.archives.length === 0) { this.uri = ''; this.stamp = ''; }
    } catch (error) {
      if (this.current(sequence)) {
        const issue: WindowsImportIssue = error instanceof WindowsImportError ? error.issue : WindowsImportIssue.Write;
        if (issue === WindowsImportIssue.Changed || issue === WindowsImportIssue.LocalChanged ||
          issue === WindowsImportIssue.Conflict) {
          this.saving = false;
          this.dismissPreview();
        }
        this.issue = issue;
      }
    } finally {
      if (this.current(sequence)) { this.saving = false; this.writeStatus = undefined; this.stoppingWrite = false; }
    }
  }
}
