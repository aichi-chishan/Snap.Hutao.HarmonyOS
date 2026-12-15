import { fileIo } from '@kit.CoreFileKit';
import { taskpool } from '@kit.ArkTS';
import { AppContextProvider } from '../../common/AppContext';
import { OldResourceReview, OldResourceSummary } from '../local/OldResourceReview';
import { GameDataManifestPolicy } from './GameDataManifestPolicy';
import { prepareGameDataSnapshot } from './GameDataSnapshotWorker';
import { GameDataUpdater } from './GameDataUpdater';
import { HarmonySnapshotIo } from './HarmonySnapshotIo';

const HEADER: number = 8;

/** This review is separate from cache removal. It covers only inactive, fully verified versions. */
export class GameDataRetirementReview {
  private readonly filesDir: string = AppContextProvider.getFilesDir();
  private readonly io: HarmonySnapshotIo = new HarmonySnapshotIo(this.filesDir);
  private readonly receipts: string[][] = [];
  private selection: string = '';
  private consumed: boolean = false;
  private ready: boolean = false;
  private task: taskpool.Task | undefined = undefined;

  cancel(): void {
    this.consumed = true;
    const task: taskpool.Task | undefined = this.task;
    if (task !== undefined) {
      try { taskpool.cancel(task); } catch (_) { /* Late results still need a current review. */ }
    }
  }

  private async read(mode: string, id: string): Promise<string[]> {
    const task: taskpool.Task = new taskpool.Task(prepareGameDataSnapshot, this.filesDir, mode, id);
    this.task = task;
    try {
      const configs: taskpool.Configs = { timeout: 60000 };
      const words: string[] = await taskpool.execute(task, configs) as string[];
      if (!Array.isArray(words) || words[1] !== this.io.root) { throw new Error('Invalid review scope'); }
      return words;
    } finally { this.task = undefined; }
  }

  private validHeader(words: string[], id: string): boolean {
    return words.length >= HEADER && words[0] === 'retirement' && words[1] === this.io.root &&
      words[2] === id && GameDataManifestPolicy.validId(id) && /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(words[3]) &&
      /^[1-9][0-9]{0,4}$/.test(words[4]) && Number(words[4]) <= 10001 &&
      /^[1-9][0-9]{0,9}$/.test(words[5]) && Number(words[5]) <=
        GameDataManifestPolicy.MAX_SNAPSHOT_BYTES + GameDataManifestPolicy.MAX_MANIFEST_BYTES &&
      /^[0-9a-f]{64}$/.test(words[6]) && /^[0-9a-f]{64}$/.test(words[7]);
  }

  private check(current: () => boolean): void {
    if (!current() || this.filesDir !== AppContextProvider.getFilesDir() ||
      this.selection !== GameDataUpdater.selectionReview()) { throw new Error('Review expired'); }
  }

  private occupied(id: string): boolean {
    let pin: fileIo.File | undefined = undefined;
    try {
      pin = this.io.pin(id, true);
      return this.io.exists(`${this.io.root}/staging/${id}`);
    } catch (_) { return true; }
    finally { if (pin !== undefined) { this.io.release(pin); } }
  }

  async inspect(current: () => boolean): Promise<OldResourceSummary> {
    if (!current() || this.consumed || this.selection) { throw new Error('Review already used'); }
    await GameDataUpdater.initializeSnapshot();
    const result: OldResourceSummary = new OldResourceSummary();
    this.selection = GameDataUpdater.selectionReview();
    this.check(current);
    const keep: Set<string> = new Set<string>();
    const lock: fileIo.File = this.io.acquire();
    try {
      this.check(current);
      for (const id of GameDataUpdater.retainedSnapshots()) { keep.add(id); }
    } finally { this.io.release(lock); }
    const list: string[] = await this.read('retiredList', '');
    if (list[0] !== 'retiredList' || list.length > 4098) { throw new Error('Invalid snapshot list'); }
    for (const id of list.slice(2)) {
      this.check(current);
      if (keep.has(id) || !GameDataManifestPolicy.validId(id) || this.occupied(id)) { continue; }
      keep.add(id);
      try {
        const receipt: string[] = await this.read('retired', id);
        if (receipt.length !== HEADER || !this.validHeader(receipt, id)) { throw new Error('Invalid receipt'); }
        this.receipts.push(receipt);
        result.count += Number(receipt[4]);
        result.snapshotBytes += Number(receipt[5]);
        result.versions.push(receipt[3]);
      } catch (_) { result.skipped++; }
    }
    this.check(current);
    this.ready = true;
    return result;
  }

  private async confirmFiles(receipt: string[], id: string): Promise<string[]> {
    const records: string[] = await this.read('retiredFiles', id);
    if (!this.validHeader(records, id) || records.length !== HEADER + 3 * Number(receipt[4]) ||
      !receipt.every((value: string, index: number): boolean => value === records[index])) {
      throw new Error('Snapshot changed');
    }
    const files: string[] = records.slice(HEADER);
    const signature: string = await this.io.sha256Async(this.io.encode(files.join('\n')));
    if (signature !== receipt[6]) { throw new Error('Snapshot changed'); }
    return files;
  }

  private async retire(receipt: string[], current: () => boolean, result: OldResourceSummary): Promise<void> {
    const id: string = receipt[2];
    const from: string = `${this.io.root}/snapshots/${id}`;
    const to: string = `${this.io.root}/staging/${id}`;
    const files: string[] = await this.confirmFiles(receipt, id);
    this.check(current);
    const lock: fileIo.File = this.io.acquire();
    let pin: fileIo.File | undefined = undefined;
    try {
      this.check(current);
      if (GameDataUpdater.retainedSnapshots().includes(id) || this.io.exists(to)) { throw new Error('Version retained'); }
      pin = this.io.pin(id, true);
      this.io.rename(from, to);
      // Unfinished work stays in staging for a later explicit review. Never remove a directory recursively.
      const staged: OldResourceReview = new OldResourceReview();
      for (let i: number = 0; i < files.length; i += 3) {
        if (!current()) { break; }
        try {
          if (!await staged.removeRetired(id, files[i], files[i + 2], current)) { result.skipped++; continue; }
          result.snapshotBytes += Number(files[i + 1]);
          result.count++;
        } catch (_) { result.skipped++; }
      }
    } finally {
      try { if (pin !== undefined) { this.io.release(pin); } }
      finally { this.io.release(lock); }
    }
  }

  async execute(current: () => boolean): Promise<OldResourceSummary> {
    if (!this.ready || this.consumed) { throw new Error('Review expired'); }
    this.consumed = true;
    this.check(current);
    const result: OldResourceSummary = new OldResourceSummary();
    for (const receipt of this.receipts) {
      if (!current()) { break; }
      try { await this.retire(receipt, current, result); }
      catch (_) { result.skipped += Number(receipt[4]); }
    }
    return result;
  }
}
