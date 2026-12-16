import { CharacterArchive } from '../model/CharacterArchive';
import { CharacterArchiveService, CharacterArchiveView } from '../service/CharacterArchiveService';

export enum CharacterArchiveStatus { None, ReadFailed, SaveFailed, RemoveFailed, Saved, Removed }

@Observed
export class CharacterArchiveViewModel {
  list: CharacterArchive[] = [];
  busy: boolean = false;
  status: CharacterArchiveStatus = CharacterArchiveStatus.None;
  private attached: boolean = false;
  private sequence: number = 0;
  private listedAt: number = -1;

  ready(): boolean {
    return this.attached && this.listedAt >= 0 && CharacterArchiveService.version() === this.listedAt;
  }

  async activate(): Promise<void> {
    this.attached = true;
    this.status = CharacterArchiveStatus.None;
    await this.refresh();
  }

  detach(): void {
    this.attached = false;
    this.sequence++;
    this.busy = false;
    this.listedAt = -1;
    this.list = [];
  }

  /** Filter headers only. Matching a snapshot number is exact, and UID searches retain database order. */
  filtered(query: string, source: number): CharacterArchive[] {
    const input: string = query.trim().replace(/^uid\s*/i, '');
    const exact: boolean = input.startsWith('#');
    const term: string = exact ? input.substring(1).trim() : input;
    if (!input && source === 0) { return this.list; }
    return this.list.filter((entry: CharacterArchive): boolean => {
      if (source === 1 && entry.source !== 'windows') { return false; }
      if (source === 2 && entry.source !== 'local') { return false; }
      return exact ? String(entry.id) === term : entry.uid.includes(term);
    });
  }

  private current(sequence: number): boolean { return this.attached && this.sequence === sequence; }

  private item(id: number): CharacterArchive | undefined {
    return this.list.find((entry: CharacterArchive): boolean => entry.id === id);
  }

  async refresh(): Promise<void> {
    if (!this.attached) { return; }
    const sequence: number = ++this.sequence;
    this.busy = true;
    this.status = CharacterArchiveStatus.None;
    try {
      const version: number = CharacterArchiveService.version();
      if (version < 0) { throw new Error('正在还原数据'); }
      const list: CharacterArchive[] = await CharacterArchiveService.list();
      if (version !== CharacterArchiveService.version()) { throw new Error('角色快照已变化'); }
      if (this.current(sequence)) { this.list = list; this.listedAt = version; }
    } catch (_) {
      if (this.current(sequence)) { this.list = []; this.listedAt = -1; this.status = CharacterArchiveStatus.ReadFailed; }
    } finally { if (this.current(sequence)) { this.busy = false; } }
  }

  async save(uid: string, ids: number[]): Promise<void> {
    if (!this.ready() || this.busy || !uid || !ids.length) { return; }
    const sequence: number = ++this.sequence;
    this.busy = true;
    this.status = CharacterArchiveStatus.None;
    try {
      const saved: CharacterArchive = await CharacterArchiveService.save(uid, ids, (): boolean => this.current(sequence) && this.ready());
      if (!this.current(sequence)) { return; }
      this.list = [saved].concat(this.list);
      this.status = CharacterArchiveStatus.Saved;
    } catch (_) {
      if (this.current(sequence)) { this.status = CharacterArchiveStatus.SaveFailed; }
    } finally { if (this.current(sequence)) { this.busy = false; } }
  }

  async open(id: number): Promise<CharacterArchiveView | undefined> {
    const archive: CharacterArchive | undefined = this.item(id);
    if (!this.ready() || this.busy || archive === undefined) { return undefined; }
    const sequence: number = ++this.sequence;
    this.busy = true;
    this.status = CharacterArchiveStatus.None;
    try {
      const view: CharacterArchiveView | undefined = await CharacterArchiveService.open(archive,
        (): boolean => this.current(sequence) && this.ready());
      return this.current(sequence) && this.ready() ? view : undefined;
    } catch (_) {
      if (this.current(sequence)) { this.status = CharacterArchiveStatus.ReadFailed; }
      return undefined;
    } finally { if (this.current(sequence)) { this.busy = false; } }
  }

  async remove(id: number, confirm: (entry: CharacterArchive) => Promise<boolean>): Promise<boolean> {
    const archive: CharacterArchive | undefined = this.item(id);
    if (!this.ready() || this.busy || archive === undefined) { return false; }
    const sequence: number = ++this.sequence;
    this.busy = true;
    this.status = CharacterArchiveStatus.None;
    try {
      if (!await confirm(archive) || !this.current(sequence) || !this.ready() || this.item(id) !== archive) { return false; }
      await CharacterArchiveService.remove(archive, (): boolean => this.current(sequence) && this.ready());
      if (!this.current(sequence)) { return false; }
      this.list = this.list.filter((entry: CharacterArchive): boolean => entry.id !== id);
      this.status = CharacterArchiveStatus.Removed;
      return true;
    } catch (_) {
      if (this.current(sequence)) { this.status = CharacterArchiveStatus.RemoveFailed; }
      return false;
    } finally { if (this.current(sequence)) { this.busy = false; } }
  }
}
