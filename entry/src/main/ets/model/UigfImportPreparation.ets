import { InterchangeSource } from './InterchangeJson';
import { UigfError } from './UigfError';
/** Pure, owned preparation for the confirmation screen; no database or account dependencies. */
import { GachaItem } from './GachaItem';
import { GachaType } from './GachaType';

export class UigfArchivePreview {
  uid: string = '';
  totalCount: number = 0;
  standardCount: number = 0;
  beyondCount: number = 0;
  earlier: number = 0;
  missing: number = 0;
  present: number = 0;
  conflict: boolean = false;
}

export class UigfImpactTotals {
  earlier: number = 0;
  missing: number = 0;
  present: number = 0;
  blocked: number = 0;
}

export class UigfImportPreview {
  source: InterchangeSource = new InterchangeSource();
  version: string = '';
  archiveCount: number = 0;
  restoredRanks: number = 0;
  totalCount: number = 0;
  archives: UigfArchivePreview[] = [];
  uids: string[] = [];
}

export class UigfImportPreparation {
  static readonly MAX_TEXT_CODE_UNITS: number = 32 * 1024 * 1024;
  static readonly MAX_ARCHIVES: number = 1024;
  private archives: Map<string, GachaItem[]>;
  private readonly source: InterchangeSource;
  private disposed: boolean = false;
  private cachedPreview: UigfImportPreview | undefined = undefined;

  constructor(version: string, archives: Map<string, GachaItem[]>, preview?: UigfImportPreview, source?: InterchangeSource) {
    if (archives.size === 0) { throw new UigfError('UIGF 没有可导入的原神归档'); }
    if (archives.size > UigfImportPreparation.MAX_ARCHIVES) { throw new UigfError('UIGF 最多预览 1024 个归档，请拆分文件'); }
    this.source = InterchangeSource.copy(source ?? preview?.source ?? new InterchangeSource());
    this.source.version = version;
    this.archives = archives;
    this.cachedPreview = preview;
  }

  /** The worker needs only the header. Counting every row again here would duplicate the hydration pass. */
  header(): InterchangeSource {
    this.checkActive();
    return InterchangeSource.copy(this.source);
  }

  /** Fresh summaries cannot mutate the prepared records or expand the selected UID set. */
  preview(): UigfImportPreview {
    this.checkActive();
    if (this.cachedPreview !== undefined) { return this.copyPreview(this.cachedPreview); }
    const result: UigfImportPreview = new UigfImportPreview();
    result.version = this.source.version;
    for (const uid of this.archives.keys()) {
      const archive: UigfArchivePreview = new UigfArchivePreview();
      archive.uid = uid;
      for (const item of this.archives.get(uid) ?? []) {
        if (GachaType.isBeyond(item.gachaType)) { archive.beyondCount++; } else { archive.standardCount++; }
      }
      archive.totalCount = archive.standardCount + archive.beyondCount;
      result.archives.push(archive);
      result.uids.push(uid);
      result.totalCount += archive.totalCount;
    }
    result.archiveCount = result.archives.length;
    this.cachedPreview = result;
    return this.copyPreview(result);
  }

  private copyPreview(source: UigfImportPreview): UigfImportPreview {
    const result: UigfImportPreview = new UigfImportPreview();
    result.version = this.source.version;
    result.source = this.header();
    result.totalCount = source.totalCount;
    result.archiveCount = source.archiveCount;
    result.restoredRanks = source.restoredRanks;
    result.uids = source.uids.slice();
    result.archives = source.archives.map((entry: UigfArchivePreview): UigfArchivePreview => {
      const copy: UigfArchivePreview = new UigfArchivePreview();
      copy.uid = entry.uid;
      copy.totalCount = entry.totalCount;
      copy.standardCount = entry.standardCount;
      copy.beyondCount = entry.beyondCount;
      return copy;
    });
    return result;
  }

  /** Repository owns value copies. It must not mutate the prepared records during retries. */
  select(selectedUids?: string[]): Map<string, GachaItem[]> {
    this.checkActive();
    const selected: string[] = UigfImportPreparation.selectedUids(Array.from(this.archives.keys()), selectedUids);
    const result: Map<string, GachaItem[]> = new Map<string, GachaItem[]>();
    for (const uid of selected) { result.set(uid, (this.archives.get(uid) ?? []).slice()); }
    return result;
  }

  dispose(): void {
    this.disposed = true;
    this.archives.clear();
    this.cachedPreview = undefined;
  }

  private checkActive(): void {
    if (this.disposed) { throw new UigfError('UIGF 预览已失效，请重新选择文件'); }
  }

  /** undefined means all; explicit empty/unknown selection must never fall back to all. */
  static selectedUids(available: string[], selectedUids?: string[]): string[] {
    const source: string[] = selectedUids === undefined ? available : selectedUids;
    if (source.length === 0) { throw new UigfError('请至少选择一个 UID'); }
    const valid: Set<string> = new Set<string>(available);
    const selected: Set<string> = new Set<string>();
    for (const uid of source) {
      if (!/^[1-9][0-9]{8,9}$/.test(uid) || !valid.has(uid)) { throw new UigfError(`未找到有效的所选 UID：${uid}`); }
      selected.add(uid);
    }
    return Array.from(selected);
  }
}
