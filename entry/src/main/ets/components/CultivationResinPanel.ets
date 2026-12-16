import { CultivationViewModel } from '../viewmodel/CultivationViewModel';
import { ResinCategoryKind, ResinCategoryRow, ResinStatisticsService } from '../service/ResinStatisticsService';
import { AppButtonModifier, InsetSurfaceModifier, UiSurface } from '../common/UiSurface';
import { MetaIcon } from './MetaIcon';

/** The six categories share a world level. All figures come from the same project and inventory snapshot. */
@Component
export struct CultivationResinPanel {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @ObjectLink vm: CultivationViewModel;

  private category(kind: number): Resource {
    switch (kind) {
      case ResinCategoryKind.WEALTH: return $r('app.string.cultivate_resin_wealth');
      case ResinCategoryKind.REVELATION: return $r('app.string.cultivate_resin_revelation');
      case ResinCategoryKind.TALENT: return $r('app.string.cultivate_resin_talent');
      case ResinCategoryKind.WEAPON: return $r('app.string.cultivate_resin_weapon');
      case ResinCategoryKind.NORMAL_BOSS: return $r('app.string.cultivate_resin_world');
      default: return $r('app.string.cultivate_resin_weekly');
    }
  }

  private demand(row: ResinCategoryRow): Resource {
    if (row.kind === ResinCategoryKind.WEALTH) { return $r('app.string.cultivate_resin_mora', row.demand); }
    if (row.kind === ResinCategoryKind.REVELATION) { return $r('app.string.cultivate_resin_exp', row.demand); }
    if (row.kind === ResinCategoryKind.TALENT || row.kind === ResinCategoryKind.WEAPON) {
      return $r('app.string.cultivate_resin_green', row.demand);
    }
    return $r('app.string.cultivate_resin_drops', row.demand);
  }

  @Builder
  worldSelector() {
    Column({ space: 8 }) {
      Text($r('app.string.cultivate_resin_level', this.vm.resinWorldLevel))
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Row({ space: 6 }) {
        ForEach([5, 6, 7, 8, 9], (level: number) => {
          Button(String(level), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.vm.resinWorldLevel === level))
            .layoutWeight(1).height(44).fontSize(15).padding(0)
            .accessibilityText($r('app.string.cultivate_resin_level', level))
            .accessibilitySelected(this.vm.resinWorldLevel === level)
            .enabled(!this.vm.planBusy && !this.vm.planLoading && this.vm.resinStats !== undefined)
            .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.vm.setResinWorldLevel(level); })
        }, (level: number): string => String(level))
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  total() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        MetaIcon({ category: 'ItemIcon', name: 'UI_ItemIcon_106', iconSize: 28, passive: true, previewOnly: true })
        Text($r('app.string.cultivate_resin_value')).fontSize(14).fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Text(ResinStatisticsService.formatNumber(this.vm.resinStats?.totalResin ?? 0))
          .fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.app_primary_text'))
          .maxLines(1).minFontSize(13).maxFontSize(24).constraintSize({ maxWidth: '52%' })
      }.width('100%')
      Text($r('app.string.cultivate_resin_equivalent', this.vm.resinStats?.totalFragile ?? 0, this.vm.resinStats?.totalDays ?? 0))
        .fontSize(13).fontColor($r('app.color.text_secondary'))
    }.alignItems(HorizontalAlign.Start).width('100%').padding(14)
      .attributeModifier(new InsetSurfaceModifier(true)).accessibilityGroup(true)
  }

  @Builder
  categoryRow(row: ResinCategoryRow) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(this.category(row.kind)).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(ResinStatisticsService.formatNumber(row.totalResin)).fontSize(17).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.app_primary_text'))
      }.width('100%')
      Progress({ value: row.totalResin, total: Math.max(1, this.vm.resinStats?.totalResin ?? 0), type: ProgressType.Linear })
        .width('100%').color($r('app.color.app_primary')).backgroundColor($r('app.color.divider'))
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        Text(this.demand(row)).fontSize(13).fontColor($r('app.color.text_primary')).margin({ right: 8 })
        Text($r('app.string.cultivate_resin_runs', row.runs, row.resinPerBlossom))
          .fontSize(13).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      Text($r('app.string.cultivate_resin_cost', row.fragileResin, row.days))
        .fontSize(12).fontColor($r('app.color.text_secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(12)
      .attributeModifier(new InsetSurfaceModifier()).accessibilityGroup(true)
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        this.worldSelector()
        if (this.vm.resinStats?.incomplete) {
          Text($r('app.string.cultivate_resin_unclassified', this.vm.resinStats?.unclassifiedBossIds.join(' · ') ?? ''))
            .fontSize(14).fontColor($r('app.color.text_primary')).width('100%').padding(12)
            .attributeModifier(new InsetSurfaceModifier())
        }
        if ((this.vm.resinStats?.totalResin ?? 0) > 0) {
          this.total()
          ForEach(this.vm.resinStats?.rows ?? [], (row: ResinCategoryRow) => {
            this.categoryRow(row)
          }, (row: ResinCategoryRow): string =>
            `${this.vm.resinWorldLevel}:${row.kind}:${row.demand}:${row.runs}:${this.vm.resinStats?.totalResin}`)
        } else if (!this.vm.resinStats?.incomplete) {
          Text($r('app.string.cultivate_resin_none')).fontSize(15)
            .fontColor($r('app.color.text_primary')).width('100%').padding({ top: 16, bottom: 16 })
        }
        Text($r('app.string.cultivate_resin_hint')).fontSize(13).fontColor($r('app.color.text_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 8, bottom: 20 })
    }.height('100%').width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }
}
