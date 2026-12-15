import { GachaImportProgress } from '../model/GachaArchive';

/** Counts are checks completed inside the pending transaction, not a claim of persistence. */
@Component
export struct WishImportProgress {
  @Prop status: GachaImportProgress = new GachaImportProgress(0, 0);
  @Prop stopping: boolean = false;

  private label(): Resource {
    if (this.stopping) { return $r('app.string.uigf_stopping'); }
    if (this.status.committing) { return $r('app.string.uigf_committing'); }
    return $r('app.string.uigf_writing', this.status.processed, this.status.total);
  }

  build() {
    Column({ space: 6 }) {
      Text(this.label()).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
      Progress({ value: this.status.processed, total: Math.max(1, this.status.total), type: ProgressType.Linear })
        .color($r('app.color.app_primary')).width('100%')
    }.width('100%').padding({ top: 6, bottom: 6 }).accessibilityGroup(true)
  }
}
