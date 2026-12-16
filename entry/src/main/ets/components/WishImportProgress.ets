import { GachaExportPhase, GachaExportProgress, GachaImportProgress } from '../model/GachaArchive';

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

interface WishExportDisplay {
  status: GachaExportProgress;
  stopping: boolean;
}

@Builder
export function WishExportProgress($$: WishExportDisplay) {
  Column({ space: 6 }) {
    if (!$$.stopping && $$.status.phase === GachaExportPhase.Encoding && $$.status.total > 0) {
      Text($r('app.string.uigf_export_encoding', $$.status.archive, $$.status.archives, $$.status.processed, $$.status.total))
        .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
      Progress({ value: $$.status.processed, total: $$.status.total, type: ProgressType.Linear })
        .color($r('app.color.app_primary')).width('100%')
    } else {
      Row({ space: 8 }) {
        LoadingProgress().width(20).height(20).color($r('app.color.app_primary'))
        Text($$.stopping ? $r('app.string.uigf_export_stopping') :
          $$.status.phase === GachaExportPhase.Saving ? $r('app.string.uigf_export_saving') :
          $$.status.phase === GachaExportPhase.Checking ? $r('app.string.uigf_export_checking') :
          $r('app.string.uigf_export_reading', $$.status.archive, $$.status.archives))
          .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
      }.width('100%')
    }
  }.width('100%').padding({ top: 6, bottom: 6 }).accessibilityGroup(true)
}
