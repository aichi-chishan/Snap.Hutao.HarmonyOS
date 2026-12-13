import { UiafChanges, UiafImportStrategy, UiafReview } from '../model/AchievementData';
import { AppButtonModifier, CardSurfaceModifier } from '../common/UiSurface';

/** A read-only comparison. Only an explicit action returns a mode to the owner. */
@Component
export struct UiafImportPanel {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @State strategy: UiafImportStrategy = UiafImportStrategy.Lazy;
  review: UiafReview = new UiafReview();
  finish: (choice?: UiafImportStrategy) => void = (): void => {};

  private changes(): UiafChanges {
    return this.review.forStrategy(this.strategy);
  }

  private changed(): boolean {
    const changes: UiafChanges = this.changes();
    return changes.added + changes.updated + changes.removed > 0;
  }

  private exported(): ResourceStr {
    const seconds: number | undefined = this.review.source.exportedAt;
    if (seconds === undefined || seconds <= 0 || seconds >= 253402271999) {
      return $r('app.string.ui_update_unknown');
    }
    const date: Date = new Date(seconds * 1000);
    const pad = (value: number): string => value.toString().padStart(2, '0');
    return `${date.getFullYear()}.${pad(date.getMonth() + 1)}.${pad(date.getDate())} ` +
      `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
  }

  private modeLabel(mode: UiafImportStrategy): Resource {
    if (mode === UiafImportStrategy.Lazy) { return $r('app.string.ach_mode_add'); }
    if (mode === UiafImportStrategy.Aggressive) { return $r('app.string.ach_mode_update'); }
    return $r('app.string.ach_mode_replace');
  }

  private explanation(): Resource {
    if (this.strategy === UiafImportStrategy.Lazy) { return $r('app.string.ach_add_info'); }
    if (this.strategy === UiafImportStrategy.Aggressive) { return $r('app.string.ach_update_info'); }
    return $r('app.string.ach_replace_info');
  }

  private actionText(): Resource {
    if (!this.changed()) { return $r('app.string.ach_no_changes'); }
    if (this.strategy === UiafImportStrategy.Overwrite) { return $r('app.string.ach_replace_action'); }
    return $r('app.string.ui_action_import');
  }

  @Builder
  info(label: Resource, value: ResourceStr) {
    Column({ space: 2 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Text(value).fontSize(14).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
        .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  modeButton(mode: UiafImportStrategy) {
    Button(this.modeLabel(mode), { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.strategy === mode))
      .fontSize(13).constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
      .margin({ right: 6, bottom: 6 }).accessibilitySelected(this.strategy === mode)
      .onClick((): void => { this.strategy = mode; })
  }

  private value(slot: number): number {
    const counts: UiafChanges = this.changes();
    if (slot === 0) { return counts.added; }
    if (slot === 1) { return counts.updated; }
    if (slot === 2) { return counts.removed; }
    return counts.regressed;
  }

  @Builder
  change(label: Resource, slot: number) {
    Row({ space: 8 }) {
      Text(label).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Text(this.value(slot).toString()).fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor(slot >= 2 && this.value(slot) > 0 ? $r('app.color.danger') : $r('app.color.text_primary'))
    }.layoutWeight(1)
  }

  @Builder
  sourceInfo() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        this.info($r('app.string.ach_target'), this.review.archiveName)
        this.info($r('app.string.ach_file'), this.review.lazy.fileCount.toString())
      }.width('100%').alignItems(VerticalAlign.Top)
      Row({ space: 12 }) {
        this.info($r('app.string.ach_source_app'), this.review.source.app || $r('app.string.ui_update_unknown'))
        this.info($r('app.string.ach_source_ver'), this.review.source.appVersion || $r('app.string.ui_update_unknown'))
      }.width('100%').alignItems(VerticalAlign.Top)
      Row({ space: 12 }) {
        this.info($r('app.string.ach_source_time'), this.exported())
        this.info($r('app.string.ach_source_ui_version'), this.review.source.version)
      }.width('100%').alignItems(VerticalAlign.Top)
      if (this.review.lazy.unknownCount > 0) {
        Text($r('app.string.ach_unlisted', this.review.lazy.unknownCount)).fontSize(12)
          .fontColor($r('app.color.text_secondary')).width('100%')
      }
    }.width('100%').padding(12).borderRadius(14)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
  }

  @Builder
  summary() {
    Column({ space: 10 }) {
      Row({ space: 18 }) {
        this.change($r('app.string.ach_new'), 0)
        this.change($r('app.string.ach_updates'), 1)
      }.width('100%')
      Row({ space: 18 }) {
        this.change($r('app.string.ach_removed'), 2)
        this.change($r('app.string.ach_regressed'), 3)
      }.width('100%')
      Row({ space: 12 }) {
        Text($r('app.string.ach_done_after')).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(`${this.changes().visibleDone}/${this.changes().visibleTotal}`).fontSize(16)
          .fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
      }.width('100%')
    }.width('100%').padding(12).borderRadius(14)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel, false))
  }

  build() {
    Column({ space: 12 }) {
      Scroll() {
        Column({ space: 12 }) {
          this.sourceInfo()
          Text($r('app.string.ach_choose_mode')).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            this.modeButton(UiafImportStrategy.Lazy)
            this.modeButton(UiafImportStrategy.Aggressive)
            this.modeButton(UiafImportStrategy.Overwrite)
          }.width('100%')
          Text(this.explanation()).fontSize(13).width('100%')
            .fontColor(this.strategy === UiafImportStrategy.Overwrite ? $r('app.color.danger') : $r('app.color.text_secondary'))
          this.summary()
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 4, bottom: 6 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      Row({ space: 12 }) {
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .layoutWeight(1).height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.finish(); })
        Button(this.actionText(), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.changed()))
          .layoutWeight(1).height(44).hoverEffect(HoverEffect.Highlight).enabled(this.changed())
          .onClick((): void => { if (this.changed()) { this.finish(this.strategy); } })
      }.width('100%')
    }.width('100%').height('100%').padding({ left: 20, right: 20, bottom: 18 })
  }
}
