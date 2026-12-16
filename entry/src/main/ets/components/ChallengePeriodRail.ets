import { ChallengePeriod } from '../model/ChallengePeriod';
import { UiSurface } from '../common/UiSurface';
import { ChallengePeriodRows } from './ChallengePeriodRows';

/** 深渊、剧诗和幽战共用的期次列表。 */
@Component
export struct ChallengePeriodRail {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop routeVisible: boolean = true;
  @Prop @Watch('onSourceChanged') sourceRevision: number = 0;
  @Prop @Watch('onPeriodsChanged') periods: ChallengePeriod[] = [];
  @Prop @Watch('onSelectedChanged') selectedId: number = 0;
  @Prop split: boolean = false;
  @Prop @Watch('onPeriodsChanged') showNames: boolean = false;
  onSelect: (scheduleId: number) => void = (_scheduleId: number): void => {};
  private readonly scroller: Scroller = new Scroller();
  private readonly rows: ChallengePeriodRows = new ChallengePeriodRows();
  private awaitingInitialSelection: boolean = false;

  aboutToAppear(): void {
    this.rows.onChoose = (period: ChallengePeriod, revision: number): void => {
      if (this.routeVisible && revision === this.sourceRevision && this.rows.owns(period)) {
        this.onSelect(period.scheduleId);
      }
    };
    this.rows.select(this.selectedId);
    this.rows.publish(this.periods, this.showNames, this.sourceRevision);
    this.awaitingInitialSelection = !this.rows.has(this.selectedId);
  }

  onSourceChanged(): void {
    this.awaitingInitialSelection = true;
    this.onPeriodsChanged();
  }

  onPeriodsChanged(): void {
    this.rows.publish(this.periods, this.showNames, this.sourceRevision);
    this.onSelectedChanged();
  }

  onSelectedChanged(): void {
    this.rows.select(this.selectedId);
    if (this.awaitingInitialSelection && this.rows.has(this.selectedId)) {
      this.awaitingInitialSelection = false;
      this.scroller.scrollToIndex(this.rows.firstVisible(), false, ScrollAlign.START);
    }
  }

  aboutToDisappear(): void { this.rows.onChoose = undefined; }

  build() {
    List({ space: 2, initialIndex: this.rows.firstVisible(), scroller: this.scroller }) {
      LazyForEach(this.rows, (period: ChallengePeriod) => {
        ListItem() {
          ChallengePeriodCell({
            item: period, picked: this.selectedId === period.scheduleId, showNames: this.showNames,
            controller: this.rows, sourceRevision: this.sourceRevision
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
  item?: ChallengePeriod;
  controller?: ChallengePeriodRows;
  sourceRevision: number = 0;
  @State private period: ChallengePeriod = new ChallengePeriod(0, 0, 0);
  @Prop picked: boolean = false;
  @Prop showNames: boolean = false;
  @State private dateRange: string = '';
  @State private binding: number = 0;
  private mounted: boolean = false;

  aboutToAppear(): void { this.bindRow(); }
  aboutToDisappear(): void { this.mounted = false; }
  aboutToRecycle(): void {
    this.mounted = false;
    this.controller = undefined;
    this.item = undefined;
  }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.item = params['item'] as ChallengePeriod;
    this.controller = params['controller'] as ChallengePeriodRows;
    this.sourceRevision = params['sourceRevision'] as number;
    this.picked = params['picked'] as boolean;
    this.showNames = params['showNames'] as boolean;
    this.bindRow();
  }

  private bindRow(): void {
    this.binding++;
    this.mounted = this.item !== undefined && this.controller !== undefined;
    if (this.item && this.controller) {
      this.period = this.item;
      this.dateRange = this.controller.range(this.item);
    }
  }

  private chooseAction(binding: number): () => void {
    return (): void => {
      if (this.mounted && this.binding === binding && this.item) {
        this.controller?.onChoose?.(this.item, this.sourceRevision);
      }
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
              Span(this.showNames && this.period.name.length > 0 ? ' · ' + this.period.name : '')
            }
              .layoutWeight(1)
              .fontSize(14)
              .fontWeight(this.picked ? FontWeight.Medium : FontWeight.Normal)
              .fontColor($r('app.color.text_primary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.period.summary)
              .visibility(this.period.summary.length > 0 ? Visibility.Visible : Visibility.None)
              .constraintSize({ maxWidth: '46%' })
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(2)
              .textAlign(TextAlign.End)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%')
          Text(this.dateRange)
            .visibility(this.dateRange.length > 0 ? Visibility.Visible : Visibility.None)
            .width('100%')
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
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
      Column({ space: 5 }) {
        Text(statistics ? $r('app.string.ui_spiral_abyss_hutao_statistics') : $r('app.string.challenge_archive_period'))
          .fontSize(14)
          .fontWeight(this.statistics === statistics ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.statistics === statistics ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
          .maxLines(2)
          .textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Divider().width(32).strokeWidth(2)
          .color(this.statistics === statistics ? $r('app.color.app_primary') : Color.Transparent)
      }.justifyContent(FlexAlign.Center)
    }
    .constraintSize({ minHeight: 44 })
    .layoutWeight(1)
    .padding({ left: 4, right: 4, top: 4, bottom: 4 })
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
    }.width('100%').constraintSize({ maxWidth: 320 })
  }
}

@Component
export struct ChallengePeriodActions {
  @Prop @Watch('invalidateActions') split: boolean = false;
  @Prop @Watch('invalidateActions') refreshEnabled: boolean = false;
  @Prop @Watch('invalidateActions') imported: boolean = false;
  @Prop @Watch('invalidateActions') detailOpen: boolean = false;
  @Prop @Watch('invalidateActions') statistics: boolean = false;
  @Prop @Watch('invalidateActions') routeVisible: boolean = true;
  @Prop @Watch('invalidateActions') sourceRevision: number = 0;
  @Prop @Watch('invalidateActions') recordVersion: number = 0;
  @Prop @Watch('invalidateActions') selectedId: number = 0;
  @State private actionVersion: number = 0;
  private attached: boolean = false;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  onInsights: () => void = () => {};
  onRefresh: () => void = () => {};
  onSwitchTab: () => void = () => {};

  aboutToAppear(): void { this.attached = true; this.invalidateActions(); }
  aboutToDisappear(): void { this.attached = false; }

  private invalidateActions(): void { this.actionVersion++; }

  /** A system menu may outlive the narrow toolbar that opened it. */
  private action(handler: () => void): () => void {
    const version: number = this.actionVersion;
    return (): void => {
      if (this.attached && this.routeVisible && this.actionVersion === version) { handler(); }
    };
  }

  private actions(): MenuElement[] {
    const items: MenuElement[] = [];
    if (!this.imported) {
      items.push({ value: $r('app.string.ui_account_insights_open'), action: this.action(this.onInsights) });
    }
    if (!this.imported && this.refreshEnabled) {
      items.push({ value: $r('app.string.common_refresh'), action: this.action(this.onRefresh) });
    }
    if (this.detailOpen) {
      items.push({
        value: this.statistics ? $r('app.string.challenge_archive_period') : $r('app.string.ui_spiral_abyss_hutao_statistics'),
        action: this.action(this.onSwitchTab),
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
          .onClick(this.action(this.onInsights))
        Button($r('app.string.common_refresh'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(44).fontSize(13).fontColor($r('app.color.text_primary')).borderRadius(6)
          .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
          .enabled(this.refreshEnabled).onClick(this.action(this.onRefresh))
      } else if (!this.split && (!this.imported || this.detailOpen)) {
        Button('⋯', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .width(44).height(44).fontSize(20).fontColor($r('app.color.text_primary')).borderRadius(6)
          .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.challenge_actions'))
          .bindMenu(this.actions(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
      }
    }
  }
}
