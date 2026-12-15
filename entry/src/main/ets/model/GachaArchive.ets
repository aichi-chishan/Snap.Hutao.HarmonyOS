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
