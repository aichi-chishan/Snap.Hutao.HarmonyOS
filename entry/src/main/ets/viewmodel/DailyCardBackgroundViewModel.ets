import { DailyCardBackground, DailyCardBackgroundService } from '../service/DailyCardBackgroundService';
import { DailyNoteService } from '../service/DailyNoteService';

export enum DailyCardBackgroundResult { Idle, LoadFailed, Applied, Cleared, RefreshNeeded, Failed }

@Observed
export class DailyCardBackgroundViewModel {
  selected: string = '';
  query: string = '';
  loading: boolean = false;
  pictureReady: boolean = false;
  loadFailed: boolean = false;
  saving: boolean = false;
  result: DailyCardBackgroundResult = DailyCardBackgroundResult.Idle;
  private rows: DailyCardBackground[] = [];
  private active: boolean = false;
  private revision: number = 0;
  private generation: number = 0;

  activate(): void {
    this.generation++;
    this.active = true;
    this.saving = false;
    this.loading = false;
    this.pictureReady = false;
    this.selected = '';
    this.query = '';
    this.result = DailyCardBackgroundResult.Idle;
  }

  dispose(): void {
    this.active = false;
    this.generation++;
    this.revision++;
  }

  async load(): Promise<boolean> {
    if (!this.active) { return false; }
    const revision: number = ++this.revision;
    this.loading = true;
    this.loadFailed = false;
    this.result = DailyCardBackgroundResult.Idle;
    try {
      // Resolve the selected picture independently of the translated picker rows.
      if (!this.pictureReady) {
        const selected: string = await DailyCardBackgroundService.current();
        if (!this.active || revision !== this.revision) { return false; }
        this.selected = selected;
        this.pictureReady = true;
      }
      const rows: DailyCardBackground[] = await DailyCardBackgroundService.choices();
      if (!this.active || revision !== this.revision) { return false; }
      this.rows = rows;
    } catch (_) {
      if (!this.active || revision !== this.revision) { return false; }
      this.rows = [];
      this.loadFailed = true;
      this.result = DailyCardBackgroundResult.LoadFailed;
    } finally {
      if (this.active && revision === this.revision) { this.loading = false; }
    }
    return true;
  }

  visible(): DailyCardBackground[] {
    const term: string = this.query.trim().toLowerCase();
    return term.length === 0 ? this.rows : this.rows.filter((row: DailyCardBackground): boolean => row.search.includes(term));
  }

  async select(picture: string): Promise<void> {
    if (!this.active || this.loading || this.saving) { return; }
    if (picture.length > 0 && !this.rows.some((row: DailyCardBackground): boolean => row.picture === picture)) { return; }
    const generation: number = this.generation;
    this.saving = true;
    try {
      const published: boolean = await DailyNoteService.getInstance().setCardBackground(picture);
      if (!this.active || generation !== this.generation) { return; }
      this.selected = picture;
      this.result = !published ? DailyCardBackgroundResult.RefreshNeeded :
        (picture.length === 0 ? DailyCardBackgroundResult.Cleared : DailyCardBackgroundResult.Applied);
    } catch (_) {
      if (this.active && generation === this.generation) { this.result = DailyCardBackgroundResult.Failed; }
    } finally {
      if (this.active && generation === this.generation) { this.saving = false; }
    }
  }
}
