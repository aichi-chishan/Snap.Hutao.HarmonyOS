import { CultivationRepairReview, CultivationRepairRow } from '../viewmodel/CultivationViewModel';
import { AppButtonModifier, InsetSurfaceModifier, UiSurface } from '../common/UiSurface';
import { MetaIcon } from './MetaIcon';
import { SimpleDataSource } from './SimpleDataSource';

/** A single immutable review lives for one sheet. Keep the actions reachable when the list grows. */
@Component
export struct CultivationRepairPanel {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  summary: CultivationRepairReview = new CultivationRepairReview();
  decide: (summary: CultivationRepairReview, accepted: boolean) => void = (): void => {};
  private readonly rows: SimpleDataSource<CultivationRepairRow> = new SimpleDataSource<CultivationRepairRow>([]);

  aboutToAppear(): void { this.rows.notifyDataReload(this.summary.rows); }

  @Builder
  total(books: boolean) {
    Column({ space: 6 }) {
      Text(books ? $r('app.string.cultivate_repair_books') : $r('app.string.cultivate_repair_mora'))
        .fontSize(13).fontColor($r('app.color.text_secondary')).maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 4 }) {
        if (books ? this.summary.bookIcon.length > 0 : this.summary.moraIcon.length > 0) {
          MetaIcon({ category: 'ItemIcon', name: books ? this.summary.bookIcon : this.summary.moraIcon,
            iconSize: 24, previewOnly: true, passive: true })
        }
        Text('+' + String(books ? this.summary.books : this.summary.mora))
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.app_primary_text'))
          .maxLines(1).minFontSize(12).maxFontSize(20).layoutWeight(1)
      }.width('100%')
    }.layoutWeight(1).alignItems(HorizontalAlign.Start).accessibilityGroup(true)
  }

  @Builder
  overview() {
    Column({ space: 10 }) {
      Text(this.summary.projectName).fontSize(18).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text($r('app.string.cultivate_repair_why')).fontSize(13).fontColor($r('app.color.text_secondary'))
      Row({ space: 12 }) {
        this.total(true)
        this.total(false)
      }.width('100%').padding(12).alignItems(VerticalAlign.Bottom).attributeModifier(new InsetSurfaceModifier())
      if (this.summary.resetCount > 0) {
        Text($r('app.string.cultivate_repair_reset', this.summary.resetCount))
          .fontSize(13).fontColor($r('app.color.notice_text'))
      }
      Text($r('app.string.cultivate_repair_totals', this.summary.rows.length, this.summary.skipped))
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 4, bottom: 4 })
  }

  build() {
    Column({ space: 12 }) {
      List({ space: 8 }) {
        ListItem() { this.overview() }
        LazyForEach(this.rows, (item: CultivationRepairRow) => {
          ListItem() {
            CultivationRepairItem({ change: item })
              .reuseId(item.resetMora ? 'repair-reset' : 'repair-add')
          }
        }, (item: CultivationRepairRow): string => String(item.entryId))
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(2)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      Row({ space: 10 }) {
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(48).layoutWeight(1).labelStyle({ maxLines: 2, minFontSize: 12, maxFontSize: 15 })
          .hoverEffect(HoverEffect.Highlight).onClick((): void => this.decide(this.summary, false))
        Button($r('app.string.cultivate_repair_confirm', this.summary.rows.length), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .height(48).layoutWeight(1.25).labelStyle({ maxLines: 2, minFontSize: 12, maxFontSize: 15 })
          .enabled(this.summary.rows.length > 0).hoverEffect(HoverEffect.Highlight)
          .onClick((): void => this.decide(this.summary, true))
      }.width('100%').flexShrink(0)
    }.width('100%').height('100%').padding({ top: 4, bottom: 16, left: 16, right: 16 })
  }
}

@Reusable
@Component
struct CultivationRepairItem {
  @Prop change: CultivationRepairRow = new CultivationRepairRow();

  aboutToReuse(params: Record<string, ESObject>): void {
    this.change = params['change'] as CultivationRepairRow;
  }

  build() {
    Row({ space: 10 }) {
      if (this.change.icon) {
        MetaIcon({ category: 'AvatarIcon', name: this.change.icon, iconSize: 40, previewOnly: true, passive: true })
          .borderRadius(20).clip(true)
      }
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(this.change.name || String(this.change.avatarId)).fontWeight(FontWeight.Medium).fontSize(15)
            .fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(`Lv. ${this.change.level} → ${this.change.targetLevel}`).fontSize(13)
            .fontColor($r('app.color.app_primary_text'))
        }.width('100%')
        Text($r('app.string.cultivate_repair_delta', this.change.books, this.change.mora))
          .fontSize(13).fontColor($r('app.color.text_secondary'))
        if (this.change.resetMora) {
          Text($r('app.string.cultivate_repair_recheck')).fontSize(12).fontColor($r('app.color.notice_text'))
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%').padding(12).attributeModifier(new InsetSurfaceModifier()).accessibilityGroup(true)
  }
}
