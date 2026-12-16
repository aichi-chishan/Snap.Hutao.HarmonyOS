import { DailyCardOptions, DailyCardOptionsService } from '../service/DailyCardOptionsService';
import { DailyNoteService } from '../service/DailyNoteService';

export enum DailyCardSaveResult { Idle, Updated, RefreshNeeded, Failed }
export enum DailyCardArtControl { Visibility, Blur, Scale }

@Observed
export class DailyCardOptionsViewModel {
  draft: DailyCardOptions = new DailyCardOptions();
  saving: boolean = false;
  result: DailyCardSaveResult = DailyCardSaveResult.Idle;
  private saved: DailyCardOptions = new DailyCardOptions();
  private active: boolean = false;
  private generation: number = 0;

  activate(): void {
    this.generation++;
    this.active = true;
    this.saved = DailyCardOptionsService.current();
    this.draft = DailyCardOptions.copy(this.saved);
    this.saving = false;
    this.result = DailyCardSaveResult.Idle;
  }

  dispose(): void {
    this.active = false;
    this.generation++;
    this.saving = false;
  }

  changed(): boolean { return !DailyCardOptions.same(this.saved, this.draft); }

  metric(first: boolean): string { return first ? this.draft.primary : this.draft.secondary; }

  choose(first: boolean, key: string): void {
    if (!this.active || this.saving || !DailyCardOptionsService.isMetric(key) || this.metric(first) === key) { return; }
    const next: DailyCardOptions = DailyCardOptions.copy(this.draft);
    if (first) {
      if (key !== 'none' && next.secondary === key) { next.secondary = next.primary; }
      next.primary = key;
    } else {
      if (key !== 'none' && next.primary === key) { next.primary = next.secondary; }
      next.secondary = key;
    }
    this.update(next);
  }

  toggle(nickname: boolean, enabled: boolean): void {
    if (!this.active || this.saving) { return; }
    const next: DailyCardOptions = DailyCardOptions.copy(this.draft);
    if (nickname) { next.showNickname = enabled; }
    else { next.showExtras = enabled; }
    this.update(next);
  }

  artValue(control: DailyCardArtControl): number {
    if (control === DailyCardArtControl.Visibility) { return this.draft.artVisibility; }
    if (control === DailyCardArtControl.Blur) { return this.draft.blurRadius; }
    return this.draft.artScale;
  }

  adjust(control: DailyCardArtControl, value: number): void {
    if (!this.active || this.saving || !Number.isFinite(value)) { return; }
    const next: DailyCardOptions = DailyCardOptions.copy(this.draft);
    if (control === DailyCardArtControl.Visibility) { next.artVisibility = value; }
    else if (control === DailyCardArtControl.Blur) { next.blurRadius = value; }
    else if (control === DailyCardArtControl.Scale) { next.artScale = value; }
    else { return; }
    DailyCardOptions.copyArtwork(next, next);
    this.update(next);
  }

  overlayOpacity(): number { return 1 - this.draft.artVisibility / 100; }

  defaults(artwork: boolean = false): void {
    if (!this.active || this.saving) { return; }
    const defaults: DailyCardOptions = new DailyCardOptions();
    if (artwork) {
      const next: DailyCardOptions = DailyCardOptions.copy(this.draft);
      DailyCardOptions.copyArtwork(defaults, next);
      this.update(next);
    } else {
      DailyCardOptions.copyArtwork(this.draft, defaults);
      this.update(defaults);
    }
  }

  private update(next: DailyCardOptions): void {
    if (DailyCardOptions.same(this.draft, next)) { return; }
    this.draft = next;
    this.result = DailyCardSaveResult.Idle;
  }

  async save(): Promise<void> {
    if (!this.active || this.saving || !this.changed()) { return; }
    const generation: number = this.generation;
    const next: DailyCardOptions = DailyCardOptions.copy(this.draft);
    this.saving = true;
    try {
      const updated: boolean = await DailyNoteService.getInstance().setCardOptions(next);
      if (!this.active || generation !== this.generation) { return; }
      this.saved = next;
      this.result = updated ? DailyCardSaveResult.Updated : DailyCardSaveResult.RefreshNeeded;
    } catch (_) {
      if (this.active && generation === this.generation) { this.result = DailyCardSaveResult.Failed; }
    } finally {
      if (this.active && generation === this.generation) { this.saving = false; }
    }
  }
}
