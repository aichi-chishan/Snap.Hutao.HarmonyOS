import { DecorArt, DecorInstance } from '../model/DecorCard';
import { DecorCardService } from '../service/DecorCardService';

export enum GalleryResult { Idle, Updated, Pending, Failed, Removed, Changed }

@Observed
export class DesktopGalleryViewModel {
  instances: DecorInstance[] = [];
  choices: DecorArt[] = [];
  target: DecorInstance | undefined = undefined;
  art: DecorArt = new DecorArt();
  daily: boolean = false;
  artScale: number = 100;
  blurRadius: number = 0;
  loading: boolean = false;
  saving: boolean = false;
  instancesFailed: boolean = false;
  choicesFailed: boolean = false;
  picking: boolean = false;
  query: string = '';
  result: GalleryResult = GalleryResult.Idle;
  // Each mounted list, picker or editor owns a ticket. A queued event cannot edit its replacement.
  revision: number = 0;
  private active: boolean = false;
  private position: number = 0;
  private pending: Promise<boolean> | undefined = undefined;

  async activate(): Promise<void> {
    this.active = true;
    await this.reload();
  }

  suspend(): void {
    this.active = false;
    this.revision++;
    this.loading = false;
    this.picking = false;
    this.query = '';
  }

  private current(ticket: number): boolean {
    return this.active && this.revision === ticket;
  }

  async reload(): Promise<void> {
    if (!this.active) { return; }
    const ticket: number = ++this.revision;
    this.loading = true;
    this.picking = false;
    this.query = '';
    // A foreground refresh can race the write started before leaving the app.
    const pending: Promise<boolean> | undefined = this.pending;
    if (pending !== undefined) {
      try { await Promise.resolve(pending); } catch (_) { /* Read the durable state below. */ }
      if (!this.current(ticket)) { return; }
    }
    this.saving = false;
    await Promise.all([this.loadChoices(ticket), this.loadInstances(ticket)]);
    if (!this.current(ticket)) { return; }
    if (!this.instancesFailed) { this.restoreEditor(); }
    // Re-key rows even when the new list has the same length and order.
    this.revision++;
    this.loading = false;
  }

  private async loadChoices(ticket: number): Promise<void> {
    try {
      const entries: DecorArt[] = await DecorCardService.choices();
      if (!this.current(ticket)) { return; }
      if (entries.length > 0) { this.choices = entries; }
      this.choicesFailed = entries.length === 0;
    } catch (_) {
      if (!this.current(ticket)) { return; }
      this.choicesFailed = true;
    }
  }

  private async loadInstances(ticket: number): Promise<void> {
    try {
      const rows: DecorInstance[] = await DecorCardService.instances();
      if (!this.current(ticket)) { return; }
      const valid: DecorInstance[] = rows.filter((row: DecorInstance): boolean =>
        DecorInstance.KINDS.includes(row.kind) && (row.dimension === 2 || row.dimension === 3) &&
        DecorInstance.validId(row.formId) && Number.isSafeInteger(row.binding) && row.binding > 0);
      if (valid.length !== rows.length) {
        this.instancesFailed = true;
        return;
      }
      this.instances = valid;
      this.instancesFailed = false;
    } catch (_) {
      if (!this.current(ticket)) { return; }
      // Keep the last verified list visible but read-only until the next successful refresh.
      this.instancesFailed = true;
    }
  }

  private restoreEditor(): void {
    const old: DecorInstance | undefined = this.target;
    if (old === undefined) { return; }
    const target: DecorInstance | undefined = this.instances.find((row: DecorInstance): boolean =>
      row.formId === old.formId && row.binding === old.binding && row.kind === old.kind);
    if (target === undefined) {
      this.target = undefined;
      this.result = GalleryResult.Removed;
      return;
    }
    const external: boolean = old.art.avatarId !== target.art.avatarId || old.daily !== target.daily ||
      old.artScale !== target.artScale || old.blurRadius !== target.blurRadius;
    if (external || !this.changed()) {
      this.start(target);
      if (external) { this.result = GalleryResult.Changed; }
    } else {
      // Keep the local draft across a trip to the desktop if the same card is still unchanged.
      this.target = target;
      this.position = this.instances.indexOf(target) + 1;
      this.art = this.localized(this.art);
    }
  }

  localized(art: DecorArt): DecorArt {
    return this.choices.find((entry: DecorArt): boolean => entry.avatarId === art.avatarId) ?? art;
  }

  preview(now: Date): DecorArt {
    return this.daily && !this.birthday() ? this.localized(DecorArt.forDay(this.art, now)) : this.art;
  }

  birthday(): boolean { return this.target?.kind === 'CharacterBirthday'; }

  ordinal(): number {
    return this.position;
  }

  private start(target: DecorInstance): void {
    this.target = target;
    this.position = this.instances.indexOf(target) + 1;
    this.art = this.localized(target.art);
    this.daily = target.daily && !this.birthday();
    this.artScale = target.artScale;
    this.blurRadius = target.blurRadius;
    this.result = GalleryResult.Idle;
  }

  private ready(ticket: number): boolean {
    return this.current(ticket) && !this.loading && !this.saving && !this.instancesFailed;
  }

  edit(ticket: number, target: DecorInstance): void {
    if (!this.ready(ticket) || this.target !== undefined || !this.instances.includes(target)) { return; }
    this.revision++;
    this.start(target);
  }

  back(ticket: number): boolean {
    if (!this.current(ticket) || this.target === undefined) { return false; }
    if (this.saving) { return true; }
    if (!this.loading) { this.revision++; }
    if (this.picking) {
      this.picking = false;
      this.query = '';
    } else {
      this.target = undefined;
      this.result = GalleryResult.Idle;
    }
    return true;
  }

  private editable(ticket: number): boolean {
    return this.ready(ticket) && this.target !== undefined && !this.picking;
  }

  openPicker(ticket: number): void {
    if (!this.editable(ticket) || this.choices.length === 0) { return; }
    this.revision++;
    this.picking = true;
    this.query = '';
  }

  private allowed(art: DecorArt): boolean {
    return !this.birthday() || DecorArt.birthLabel(art.birth).length > 0;
  }

  search(ticket: number, text: string): DecorArt[] {
    if (!this.ready(ticket) || !this.picking) { return []; }
    this.query = text;
    const key: string = text.trim().toLowerCase();
    return this.choices.filter((art: DecorArt): boolean => this.allowed(art) &&
      (!key || art.name.toLowerCase().includes(key) || art.title.toLowerCase().includes(key) ||
        art.icon.toLowerCase().includes(key) || String(art.avatarId).includes(key)));
  }

  choose(ticket: number, art: DecorArt): void {
    if (!this.ready(ticket) || !this.picking || !this.choices.includes(art) || !this.allowed(art)) { return; }
    this.art = art;
    this.result = GalleryResult.Idle;
    this.back(ticket);
  }

  rotate(ticket: number, daily: boolean): void {
    if (!this.editable(ticket) || this.birthday() || daily === this.daily) { return; }
    this.daily = daily;
    this.result = GalleryResult.Idle;
  }

  adjust(ticket: number, scale: boolean, value: number): void {
    if (!this.editable(ticket) || !Number.isFinite(value)) { return; }
    const rounded: number = Math.round(value);
    const next: number = scale ? Math.max(100, Math.min(160, rounded)) : Math.max(0, Math.min(24, rounded));
    if (next === (scale ? this.artScale : this.blurRadius)) { return; }
    if (scale) { this.artScale = next; } else { this.blurRadius = next; }
    this.result = GalleryResult.Idle;
  }

  defaults(ticket: number): void {
    this.adjust(ticket, true, 100);
    this.adjust(ticket, false, 0);
  }

  changed(): boolean {
    const target: DecorInstance | undefined = this.target;
    return target !== undefined && (this.art.avatarId !== target.art.avatarId ||
      this.daily !== target.daily || this.artScale !== target.artScale || this.blurRadius !== target.blurRadius);
  }

  canSave(): boolean {
    return this.editable(this.revision) && this.changed() && this.allowed(this.art) &&
      this.choices.includes(this.art) && DecorInstance.validScale(this.artScale) && DecorInstance.validBlur(this.blurRadius);
  }

  async save(ticket: number): Promise<void> {
    const target: DecorInstance | undefined = this.target;
    if (!this.current(ticket) || target === undefined || !this.canSave()) { return; }
    this.saving = true;
    try {
      // The original instance carries the binding checked by the service on every write.
      const saving: Promise<boolean> = DecorCardService.save(target, this.art, this.daily, this.artScale, this.blurRadius);
      this.pending = saving;
      const pushed: boolean = await saving;
      if (!this.current(ticket)) { return; }
      target.art = this.art;
      target.daily = this.daily;
      target.artScale = this.artScale;
      target.blurRadius = this.blurRadius;
      this.instances = this.instances.slice();
      this.result = pushed ? GalleryResult.Updated : GalleryResult.Pending;
    } catch (_) {
      if (this.current(ticket)) { this.result = GalleryResult.Failed; }
    } finally {
      this.pending = undefined;
      if (this.current(ticket)) { this.saving = false; }
    }
  }
}
