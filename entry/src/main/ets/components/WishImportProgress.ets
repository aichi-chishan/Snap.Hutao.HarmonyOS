import { GachaImportProgress } from '../model/GachaArchive';

interface WishImportDisplay {
  status: GachaImportProgress;
  stopping: boolean;
}

/** Only the transaction's final receipt represents saved changes. */
@Builder
export function WishImportProgress($$: WishImportDisplay) {
  Column({ space: 6 }) {
    Text($$.stopping ? $r('app.string.uigf_stopping') : $$.status.committing ? $r('app.string.uigf_committing') :
      $r('app.string.uigf_writing', $$.status.processed, $$.status.total))
      .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
    Progress({ value: $$.status.processed, total: Math.max(1, $$.status.total), type: ProgressType.Linear })
      .color($r('app.color.app_primary')).width('100%')
  }.width('100%').padding({ top: 6, bottom: 6 }).accessibilityGroup(true)
}
