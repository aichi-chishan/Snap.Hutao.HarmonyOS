import { Motion } from '../common/Motion';
import { gachaPoolLabel } from '../common/GachaPoolLabel';
import { AppButtonModifier, OverlaySurfaceModifier, UiSurface } from '../common/UiSurface';
import { WishPreviewItem, WishRefreshFrame } from '../model/RefreshProgress';
import { MetaIcon } from './MetaIcon';

/** One response at a time. Keep the overlay stable while individual icons arrive. */
@Component
export struct WishRefreshDialog {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('reduceMotion') quiet: boolean = false;
  @Prop @Watch('bindFrame') frame: WishRefreshFrame = new WishRefreshFrame();
  onAction: (action: string, ticket: number) => void = (): void => {};
  @State private items: WishPreviewItem[] = [];
  @State private cellSize: number = 54;
  private attached: boolean = false;
  private updateNumber: number = 0;

  aboutToAppear(): void { this.attached = true; this.items = this.frame.items; }
  aboutToDisappear(): void { this.attached = false; this.updateNumber++; }

  private bindFrame(): void {
    const update: number = ++this.updateNumber;
    const next: WishPreviewItem[] = this.frame.items;
    if (next.length === this.items.length &&
      next.every((item: WishPreviewItem, index: number): boolean => item.key === this.items[index].key)) { return; }
    if (!this.attached || this.quiet || !next.length) { this.items = next; return; }
    this.getUIContext().animateTo(Motion.easeOut(150), (): void => {
      if (this.attached && update === this.updateNumber) { this.items = next; }
    });
  }

  private resize(width: number): void {
    if (!Number.isFinite(width) || width <= 0) { return; }
    const size: number = Math.max(20, Math.min(60, Math.floor(width / 5) - 6));
    if (size !== this.cellSize) { this.cellSize = size; }
  }

  private contentHeight(): number {
    const rows: number = Math.ceil(this.items.length / 5);
    return 62 + rows * (this.cellSize + 29) + (this.frame.stage === 'failure' ? 120 : 0);
  }

  private tint(rank: number): ResourceColor {
    if (rank === 5 || rank === 105) { return $r('app.color.five_star'); }
    if (rank === 4) { return $r('app.color.four_star'); }
    if (rank === 3) { return $r('app.color.three_star'); }
    if (rank === 2) { return $r('app.color.success'); }
    return $r('app.color.divider');
  }

  private title(): ResourceStr {
    if (this.frame.stage === 'stopping') { return $r('app.string.pull_stopping'); }
    if (this.frame.stage === 'cancelled') { return $r('app.string.pull_cancelled'); }
    if (this.frame.stage === 'success') {
      if (this.frame.saved <= 0) { return $r('app.string.gacha_no_new'); }
      return this.frame.full ? $r('app.string.pull_updated', this.frame.saved) :
        $r('app.string.gacha_inserted', this.frame.saved);
    }
    if (this.frame.stage === 'failure') { return $r('app.string.pull_incomplete'); }
    return this.frame.pool > 0 ? gachaPoolLabel(this.frame.pool) : $r('app.string.wish_progress');
  }

  private failureHint(): Resource {
    if (this.frame.failure === 'metadata') { return $r('app.string.pull_needs_data'); }
    if (this.frame.failure === 'owner') { return $r('app.string.pull_wrong_role'); }
    if (this.frame.failure === 'link') { return $r('app.string.pull_link_error'); }
    return this.frame.saved > 0 ? $r('app.string.pull_partial') : $r('app.string.pull_kept');
  }

  private command(action: string, ticket: number): () => void {
    return (): void => {
      if (this.attached && ticket === this.frame.ticket) { this.onAction(action, ticket); }
    };
  }

  @Builder
  itemCell(item: WishPreviewItem) {
    Column({ space: 3 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column().width('100%').height('100%').backgroundColor(this.tint(item.rank)).opacity(0.18)
        if (item.icon) {
          MetaIcon({ category: item.category, name: item.icon, iconSize: this.cellSize,
            remoteFallback: true, previewOnly: true, passive: true })
        } else {
          Text(item.initial).fontSize(18).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
            .width('100%').height('100%').fontColor($r('app.color.text_primary'))
        }
        if (item.count > 1) {
          Text('×' + String(item.count)).fontSize(11).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.image_foreground')).backgroundColor($r('app.color.image_scrim'))
            .padding({ left: 5, right: 5, top: 1, bottom: 1 }).borderRadius(6)
        }
      }.width(this.cellSize).height(this.cellSize).borderRadius(10).clip(true)
        .border({ width: item.rank >= 4 ? 2 : 1, color: this.tint(item.rank) })
      Text(item.title).fontSize(11).fontColor($r('app.color.text_primary')).width('100%')
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
    }.width('20%').padding({ left: 2, right: 2, top: 4, bottom: 4 })
      .alignItems(HorizontalAlign.Center).accessibilityGroup(true)
      .accessibilityText(item.title + (item.count > 1 ? ' ×' + String(item.count) : ''))
      .bindTips(item.title, { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
      .transition(Motion.batchItem(this.quiet))
  }

  @Builder
  content() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        if (!this.quiet && (this.frame.stage === 'loading' || this.frame.stage === 'stopping')) {
          LoadingProgress().width(21).height(21).color($r('app.color.app_primary'))
        }
        Text(this.title()).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%')
      if (this.items.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.items, (item: WishPreviewItem) => {
            this.itemCell(item)
          }, (item: WishPreviewItem): string => item.key)
        }.width('100%')
          .onAreaChange((_old: Area, current: Area): void => this.resize(Number(current.width)))
      }
      if (this.frame.stage === 'failure') {
        if (this.frame.pool > 0) {
          Text(gachaPoolLabel(this.frame.pool)).width('100%').fontSize(14).fontColor($r('app.color.text_primary'))
        }
        Text(this.failureHint()).fontSize(14).width('100%').fontColor($r('app.color.text_secondary'))
      } else if (this.frame.stage === 'cancelled' && this.frame.saved > 0) {
        Text($r('app.string.pull_partial')).fontSize(14).width('100%').fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 12 }) {
        Scroll() { this.content() }
          .width('100%').constraintSize({ maxHeight: this.contentHeight() })
          .align(Alignment.Top).scrollBar(BarState.Auto).flexShrink(1)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
        if (this.frame.stage === 'loading' || this.frame.stage === 'stopping') {
          Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .width('100%').constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
            .enabled(this.frame.stage === 'loading').onClick(this.command('cancel', this.frame.ticket))
        } else if (this.frame.stage === 'failure') {
          Row({ space: 10 }) {
            Button($r('app.string.ui_action_close'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .layoutWeight(1).constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
              .onClick(this.command('close', this.frame.ticket))
            Button(this.frame.manual ? $r('app.string.wish_url_menu') :
              (this.frame.pool > 0 ? $r('app.string.gacha_retry_pool') : $r('app.string.common_retry')),
              { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .layoutWeight(1).constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
              .onClick(this.command('retry', this.frame.ticket))
          }.width('100%')
        }
      }.width('100%').constraintSize({ maxWidth: 370, maxHeight: '100%' })
        .padding(18).borderRadius(22)
        .attributeModifier(new OverlaySurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .border({ width: 1, color: $r('app.color.card_stroke') })
    }.width('100%').height('100%').padding({ left: 14, right: 14, top: 32, bottom: 32 })
      .backgroundColor($r('app.color.overlay_scrim'))
  }
}
