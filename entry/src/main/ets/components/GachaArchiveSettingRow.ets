import { AppButtonModifier } from '../common/UiSurface';
import { GachaArchiveRowInfo } from '../model/GachaArchive';

@Reusable
@Component
export struct GachaArchiveSettingRow {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop archive: GachaArchiveRowInfo = new GachaArchiveRowInfo();
  @Prop blocked: boolean = false;
  removeArchive: (item: GachaArchiveRowInfo) => void = (): void => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.archive = params['archive'] as GachaArchiveRowInfo;
    this.blocked = params['blocked'] as boolean;
    this.removeArchive = params['removeArchive'] as (item: GachaArchiveRowInfo) => void;
  }

  private requestRemoval(): void {
    if (!this.blocked) { this.removeArchive(this.archive); }
  }

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(`UID ${this.archive.uid}`).fontSize(14).fontColor($r('app.color.text_primary'))
        Text($r('app.string.uigf_archive_count', this.archive.count))
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Button($r('app.string.ui_account_insights_delete'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level))
        .fontSize(12).fontColor($r('app.color.danger_text')).height(44)
        .enabled(!this.blocked)
        .accessibilityText($r('app.string.uigf_archive_delete_label', this.archive.uid))
        .onClick((): void => this.requestRemoval())
    }.width('100%').constraintSize({ minHeight: 48 })
  }
}
