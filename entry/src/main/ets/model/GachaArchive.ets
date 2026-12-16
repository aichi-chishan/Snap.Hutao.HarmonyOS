/**
 * GachaArchive.ets
 * 祈愿归档（按 UID 独立）。
 */
export class GachaArchive {
  id: number = 0;
  uid: string = '';
  isSelected: boolean = false;
  /** In-memory database generation at read time. Never exported to UIGF. */
  restoreVersion?: number;
}

/** Settings shows logical pulls and retains the physical bounds only until confirmation. */
export class GachaArchiveRowInfo extends GachaArchive {
  count: number = 0;
  physicalCount: number = 0;
  lastRowId: number = 0;
}

export enum GachaImportAction { Earlier, Gap, Present }

export class GachaImportCancelled extends Error {
  constructor() { super('已取消祈愿导入'); }
}

export class GachaImportChanged extends Error {
  constructor() { super('本地祈愿记录已变化，请重新核对预览'); }
}

/** One byte per verified incoming record, in preparation order. No names or rows are duplicated. */
export class GachaImportImpact {
  readonly uid: string;
  readonly archiveId: number;
  readonly actions: Uint8Array;
  earlier: number = 0;
  gaps: number = 0;
  present: number = 0;
  conflict: boolean = false;
  restoreVersion: number = -1;

  constructor(uid: string, archiveId: number, count: number) {
    this.uid = uid;
    this.archiveId = archiveId;
    this.actions = new Uint8Array(count);
  }
}

/** Processed rows include overlaps. Insert counts are published only after commitment. */
export class GachaImportProgress {
  readonly processed: number;
  readonly total: number;
  readonly committing: boolean;

  constructor(processed: number, total: number, committing: boolean = false) {
    this.processed = processed;
    this.total = total;
    this.committing = committing;
  }
}

export enum GachaExportPhase { Reading, Encoding, Checking, Saving }

/** Progress within one selected archive. No extra count pass over the database is needed. */
export class GachaExportProgress {
  readonly phase: GachaExportPhase;
  readonly archive: number;
  readonly archives: number;
  readonly processed: number;
  readonly total: number;

  constructor(phase: GachaExportPhase, archive: number, archives: number, processed: number = 0, total: number = 0) {
    this.phase = phase;
    this.archive = archive;
    this.archives = archives;
    this.processed = processed;
    this.total = total;
  }
}
