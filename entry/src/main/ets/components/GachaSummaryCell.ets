import { resourceManager } from '@kit.LocalizationKit';
import { UiSurface } from '../common/UiSurface';
import { InlineMetaIcon, MetaIconFrame, MetaIconSource } from './MetaIcon';

/** Build this projection only when LazyForEach asks for a visible row. */
export class GachaSummaryCellData {
  key: string = '';
  list: boolean = false;
  rowLayout: string = '';
  tileLayout: string = '';
  name: string = '';
  iconName: string = '';
  category: string = '';
  rank: number = 0;
  time: string = '';
  count: number = 0;
  threshold: number = 0;
  guarantee: boolean = false;
  up: boolean = false;
  lost: boolean = false;
}

@Reusable
@Component
export struct GachaSummaryCell {
  @Prop item: GachaSummaryCellData = new GachaSummaryCellData();
  @StorageProp('isDarkMode') dark: boolean = false;
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; });

  aboutToAppear(): void { this.bindIcon(); }
  aboutToDisappear(): void { this.source.detach(); }
  aboutToRecycle(): void { this.source.detach(); }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.item = params['item'] as GachaSummaryCellData;
    this.bindIcon();
  }

  private bindIcon(): void {
    this.source.attach(this.item.category, this.item.iconName, 40, false, true);
  }

  private tone(): Resource {
    if (this.item.rank === 5) { return $r('app.color.five_star'); }
    return this.item.rank === 4 ? $r('app.color.four_star') : $r('app.color.three_star');
  }

  private rankText(): Resource {
    if (this.item.rank === 5) { return $r('app.color.five_star_text'); }
    return this.item.rank === 4 ? $r('app.color.four_star_text') : $r('app.color.three_star_text');
  }

  private static channel(from: number, to: number, shift: number, ratio: number): number {
    const start: number = (from >>> shift) & 255;
    const end: number = (to >>> shift) & 255;
    return Math.round(start + (end - start) * ratio) << shift;
  }

  /** Reading the theme state in build invalidates interpolated values when the system palette changes. */
  private progressColor(_dark: boolean, text: boolean = false): ResourceColor {
    if (this.item.threshold <= 0) { return text ? this.rankText() : this.tone(); }
    const ratio: number = Math.max(0, Math.min(1, this.item.count / this.item.threshold));
    try {
      const manager: resourceManager.ResourceManager | undefined = this.getUIContext().getHostContext()?.resourceManager;
      if (manager === undefined) { return text ? this.rankText() : this.tone(); }
      const from: number = manager.getColorSync(text ? $r('app.color.success_text').id : $r('app.color.success').id);
      const to: number = manager.getColorSync(text ? $r('app.color.danger_text').id : $r('app.color.danger').id);
      return ((255 << 24) | GachaSummaryCell.channel(from, to, 16, ratio) |
        GachaSummaryCell.channel(from, to, 8, ratio) | GachaSummaryCell.channel(from, to, 0, ratio)) >>> 0;
    } catch (_) { return text ? this.rankText() : this.tone(); }
  }

  private displayedCount(): string {
    return this.item.count > 0 ? String(this.item.count) : '—';
  }

  private tip(): string {
    return this.item.time.length > 0 ? `${this.item.name} · ${this.item.time}` : this.item.name;
  }

  @Builder
  icon() {
    Stack() {
      Column().width(40).height(40).backgroundColor(this.tone()).opacity(0.18)
      if (this.item.iconName.length > 0) {
        InlineMetaIcon({ frames: this.frames, source: this.source, size: 40, passive: true })
      } else {
        Text(this.item.name.slice(0, 1) || '★').fontSize(15).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary')).width(40).height(40).textAlign(TextAlign.Center)
      }
    }.width(40).height(40).borderRadius(6).clip(true)
  }

  @Builder
  row() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.item.threshold > 0) {
        Progress({ value: Math.min(this.item.count, this.item.threshold), total: this.item.threshold, type: ProgressType.Linear })
          .width('100%').height(40).color(this.progressColor(this.dark))
          .opacity(0.2).borderRadius(4).style({ strokeWidth: 40 })
      }
      Row({ space: 6 }) {
        this.icon()
        Text(this.item.name).fontSize(13).fontColor(this.rankText()).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.item.guarantee) {
          Text($r('app.string.gacha_guaranteed')).fontSize(11).fontColor($r('app.color.app_primary_text'))
            .maxLines(1).constraintSize({ maxWidth: '28%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.item.up) { Text('UP').fontSize(11).fontColor($r('app.color.five_star_text')) }
        Text(this.displayedCount()).fontSize(12).fontColor($r('app.color.text_primary'))
          .constraintSize({ minWidth: 24 }).textAlign(TextAlign.Center)
      }.width('100%').height(40).padding({ left: 4, right: 8 }).alignItems(VerticalAlign.Center)
    }.width('100%').height(40).borderRadius(4).clip(true)
      .backgroundColor($r('app.color.card_inner_tint')).border({ width: 1, color: $r('app.color.card_stroke') })
  }

  @Builder
  tile() {
    Column({ space: 1 }) {
      this.icon()
      Text(this.displayedCount()).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.progressColor(this.dark, true))
        .maxLines(1).textAlign(TextAlign.Center).width('100%')
    }.width(44).height(64).padding({ top: 1, bottom: 3 }).borderRadius(4)
      .backgroundColor(this.item.lost ? $r('app.color.danger_bg') : $r('app.color.card_inner_tint'))
      .border({ width: 1, color: $r('app.color.card_stroke') }).alignItems(HorizontalAlign.Center)
  }

  build() {
    Column() {
      if (this.item.list) { this.row() }
      else { this.tile() }
    }.width('100%').alignItems(HorizontalAlign.Center)
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true).accessibilityText(`${this.tip()} · ${this.displayedCount()}${this.item.up ? ' UP' : ''}`)
      .bindTips(this.tip(), { systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) })
  }
}
