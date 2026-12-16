import { ChallengePeriod } from '../model/ChallengePeriod';
import { UiSurface } from '../common/UiSurface';
import { ChallengePeriodRows } from './ChallengePeriodRows';

/** 深渊、剧诗和幽战共用的期次列表。 */
@Component
export struct ChallengePeriodRail {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop @Watch('onPeriodsChanged') periods: ChallengePeriod[] = [];
  @Prop @Watch('onSelectedChanged') selectedId: number = 0;
  @Prop split: boolean = false;
  @Prop @Watch('onPeriodsChanged') showNames: boolean = false;
  onSelect: (scheduleId: number) => void = (_scheduleId: number): void => {};
  private readonly scroller: Scroller = new Scroller();
  private readonly rows: ChallengePeriodRows = new ChallengePeriodRows();
  private awaitingInitialSelection: boolean = false;

  aboutToAppear(): void {
    this.rows.select(this.selectedId);
    this.rows.publish(this.periods, this.showNames);
    this.awaitingInitialSelection = !this.rows.has(this.selectedId);
  }

  onPeriodsChanged(): void {
    this.rows.publish(this.periods, this.showNames);
    this.onSelectedChanged();
  }

  onSelectedChanged(): void {
    this.rows.select(this.selectedId);
    if (this.awaitingInitialSelection && this.rows.has(this.selectedId)) {
      this.awaitingInitialSelection = false;
      this.scroller.scrollToIndex(this.rows.firstVisible(), false, ScrollAlign.START);
    }
  }

  build() {
    List({ space: 2, initialIndex: this.rows.firstVisible(), scroller: this.scroller }) {
      LazyForEach(this.rows, (period: ChallengePeriod) => {
        ListItem() {
          ChallengePeriodCell({
            period: period, picked: this.selectedId === period.scheduleId, showNames: this.showNames,
            formatRange: (): string => this.rows.range(period),
            onChoose: (): void => { if (this.rows.has(period.scheduleId)) { this.onSelect(period.scheduleId); } }
          }).reuseId(this.rows.reuseGroup(period))
        }
      }, (period: ChallengePeriod): string => this.rows.key(period))
    }
    .width(this.split ? 230 : '100%')
    .height('100%')
    .cachedCount(4)
    .padding(4)
    .scrollBar(BarState.Auto)
    .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    .backgroundColor($r('app.color.card_inner_tint'))
  }
}

/** Recycled list rows own their binding only, never an archive or a database result set. */
@Reusable
@Component
struct ChallengePeriodCell {
  @Prop period: ChallengePeriod = new ChallengePeriod(0, 0, 0);
  @Prop picked: boolean = false;
  @Prop showNames: boolean = false;
  @State private dateRange: string = '';
  @State private binding: number = 0;
  private mounted: boolean = false;
  formatRange: () => string = (): string => '';
  onChoose: () => void = (): void => {};

  aboutToAppear(): void { this.bindRow(); }
  aboutToDisappear(): void { this.mounted = false; }
  aboutToRecycle(): void {
    this.mounted = false;
    this.onChoose = (): void => {};
    this.formatRange = (): string => '';
  }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.period = params['period'] as ChallengePeriod;
    this.picked = params['picked'] as boolean;
    this.showNames = params['showNames'] as boolean;
    this.formatRange = params['formatRange'] as () => string;
    this.onChoose = params['onChoose'] as () => void;
    this.bindRow();
  }

  private bindRow(): void {
    this.binding++;
    this.mounted = true;
    this.dateRange = this.formatRange();
  }

  private chooseAction(binding: number): () => void {
    return (): void => {
      if (this.mounted && this.binding === binding) { this.onChoose(); }
    };
  }

  private periodTitle(period: ChallengePeriod): Resource {
    const id: number = this.showNames ? ChallengePeriod.hardChallengeNumber(period.scheduleId) : period.scheduleId;
    return $r('app.string.insights_season', id);
  }

  build() {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 8 }) {
        Column()
          .width(3)
          .height(16)
          .borderRadius(2)
          .backgroundColor(this.picked ? $r('app.color.app_primary') : Color.Transparent)
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text() {
              Span(this.periodTitle(this.period))
              if (this.showNames && this.period.name.length > 0) { Span(' · ' + this.period.name) }
            }
              .layoutWeight(1)
              .fontSize(14)
              .fontWeight(this.picked ? FontWeight.Medium : FontWeight.Normal)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.period.summary.length > 0) {
              Text(this.period.summary)
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .maxLines(1)
            }
          }.width('100%')
          if (this.dateRange.length > 0) {
            Text(this.dateRange)
              .width('100%')
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 4, right: 8, top: 6, bottom: 6 })
    }
    .width('100%')
    .constraintSize({ minHeight: 50 })
    .padding(0)
    .borderRadius(6)
    .backgroundColor(this.picked ? $r('app.color.card_inner_tint') : Color.Transparent)
    .accessibilitySelected(this.picked)
    .accessibilityGroup(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(this.chooseAction(this.binding))
  }
}

@Component
export struct ChallengePeriodTabs {
  @Prop statistics: boolean = false;
  onSelect: (statistics: boolean) => void = (_statistics: boolean): void => {};

  @Builder
  tab(statistics: boolean) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Column({ space: 6 }) {
        Text(statistics ? $r('app.string.ui_spiral_abyss_hutao_statistics') : $r('app.string.challenge_archive_period'))
          .fontSize(14)
          .fontWeight(this.statistics === statistics ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.statistics === statistics ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Divider().width(32).strokeWidth(2)
          .color(this.statistics === statistics ? $r('app.color.app_primary') : Color.Transparent)
      }.justifyContent(FlexAlign.Center)
    }
    .height(44)
    .padding({ left: 8, right: 8 })
    .borderRadius(6)
    .backgroundColor(Color.Transparent)
    .accessibilitySelected(this.statistics === statistics)
    .accessibilityGroup(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => this.onSelect(statistics))
  }

  build() {
    Row({ space: 2 }) {
      this.tab(false)
      this.tab(true)
    }
  }
}

@Component
export struct ChallengePeriodActions {
  @Prop split: boolean = false;
  @Prop refreshEnabled: boolean = false;
  @Prop imported: boolean = false;
  @Prop detailOpen: boolean = false;
  @Prop statistics: boolean = false;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  onInsights: () => void = () => {};
  onRefresh: () => void = () => {};
  onSwitchTab: () => void = () => {};

  private actions(): MenuElement[] {
    const items: MenuElement[] = [];
    if (!this.imported) {
      items.push({ value: $r('app.string.ui_account_insights_open'), action: (): void => {
        if (!this.imported) { this.onInsights(); }
      } });
    }
    if (!this.imported && this.refreshEnabled) {
      items.push({ value: $r('app.string.common_refresh'), action: (): void => { this.onRefresh(); } });
    }
    if (this.detailOpen) {
      items.push({
        value: this.statistics ? $r('app.string.challenge_archive_period') : $r('app.string.ui_spiral_abyss_hutao_statistics'),
        action: (): void => { this.onSwitchTab(); },
      });
    }
    return items;
  }

  build() {
    Row({ space: 4 }) {
      if (this.split && !this.imported) {
        Button($r('app.string.ui_account_insights_open'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(44).fontSize(13).fontColor($r('app.color.text_primary')).borderRadius(6)
          .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.onInsights())
        Button($r('app.string.common_refresh'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(44).fontSize(13).fontColor($r('app.color.text_primary')).borderRadius(6)
          .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
          .enabled(this.refreshEnabled).onClick(() => this.onRefresh())
      } else if (!this.split && (!this.imported || this.detailOpen)) {
        Button('⋯', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .width(44).height(44).fontSize(20).fontColor($r('app.color.text_primary')).borderRadius(6)
          .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
          .accessibilityText('战绩操作')
          .bindMenu(this.actions(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
      }
    }
  }
}
