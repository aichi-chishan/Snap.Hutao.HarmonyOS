/**
 * GachaArchive.ets
 * 祈愿归档（按 UID 独立）。
 */
export class GachaArchive {
  id: number = 0;
  uid: string = '';
  isSelected: boolean = false;
}

/** Settings shows logical pulls and retains the physical bounds only until confirmation. */
export class GachaArchiveRowInfo extends GachaArchive {
  count: number = 0;
  physicalCount: number = 0;
  lastRowId: number = 0;
}

export enum GachaImportAction { Earlier, Gap, Present }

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

  constructor(uid: string, archiveId: number, count: number) {
    this.uid = uid;
    this.archiveId = archiveId;
    this.actions = new Uint8Array(count);
  }
}
