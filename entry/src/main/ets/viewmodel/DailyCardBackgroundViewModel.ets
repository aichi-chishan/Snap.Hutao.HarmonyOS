import { DailyCardBackground, DailyCardBackgroundService } from '../service/DailyCardBackgroundService';
import { DailyNoteService } from '../service/DailyNoteService';

@Observed
export class DailyCardBackgroundViewModel {
  selected: string = '';
  query: string = '';
  loading: boolean = false;
  loadFailed: boolean = false;
  saving: boolean = false;
  message: string = '';
  private rows: DailyCardBackground[] = [];
  private active: boolean = false;
  private revision: number = 0;

  activate(): void { this.active = true; }

  dispose(): void {
    this.active = false;
    this.revision++;
  }

  async load(): Promise<boolean> {
    if (!this.active) { return false; }
    const revision: number = ++this.revision;
    this.loading = true;
    this.loadFailed = false;
    this.message = '';
    try {
      const rows: DailyCardBackground[] = await DailyCardBackgroundService.choices();
      const selected: string = await DailyCardBackgroundService.current();
      if (!this.active || revision !== this.revision) { return false; }
      this.rows = rows;
      this.selected = selected;
    } catch (_) {
      if (!this.active || revision !== this.revision) { return false; }
      this.rows = [];
      this.loadFailed = true;
      this.message = '无法读取随包名片，请重试';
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
    this.saving = true;
    try {
      const published: boolean = await DailyNoteService.getInstance().setCardBackground(picture);
      if (!this.active) { return; }
      this.selected = picture;
      this.message = !published ? '已保存，部分桌面卡片将在下次刷新时更新' :
        (picture.length === 0 ? '已清除卡片背景' : '已设置卡片背景');
    } catch (_) {
      if (this.active) { this.message = '背景保存失败，请重试'; }
    } finally {
      if (this.active) { this.saving = false; }
    }
  }
}
