import { DailyNote, Expedition, NotifyFlags } from '../model/DailyNote';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { HomeNoteEntry } from '../viewmodel/HomeViewModel';
import { CardSurfaceModifier } from '../common/UiSurface';
import { DateUtil } from '../common/DateUtil';
import { DailyNoteLabels } from './DailyNoteLabels';
import { MetaIcon } from './MetaIcon';
import { NavIcon } from './NavIcon';

@Component
export struct HomeDailyNoteCard {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  @Prop @Watch('onEntriesChanged') entries: HomeNoteEntry[] = [];
  @StorageProp('appForeground') @Watch('syncNoteClock') foreground: boolean = true;
  @Prop @Watch('syncNoteClock') active: boolean = true;
  @Prop @Watch('syncNoteClock') loaded: boolean = false;
  @Prop refreshing: boolean = false;
  @Prop canRefresh: boolean = false;
  @Prop fillHeight: boolean = false;
  onTap: () => void = () => {};
  onRefresh: () => void = () => {};

  @State pageIndex: number = 0;
  @State private pagerRevision: number = 0;
  @State cardWidth: number = 0;
  @State displayNow: number = Date.now();
  private displayedKey: string = '';
  private attached: boolean = false;
  private inViewport: boolean = false;
  private readonly displayClock: AnnouncementClock = new AnnouncementClock((): void => this.syncNoteClock());

  private static readonly ICONS: string[] = ['UI_ItemIcon_106', 'UI_ItemIcon_204',
    'UI_MarkQuest_Events_Proce', 'UI_MarkTower', 'UI_ItemIcon_220021'];

  aboutToAppear(): void {
    this.attached = true;
    this.onEntriesChanged();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.pagerRevision++;
    this.inViewport = false;
    this.displayClock.cancel();
  }

  private updateViewport(visible: boolean): void {
    this.inViewport = visible;
    this.syncNoteClock();
  }

  syncNoteClock(): void {
    if (!this.attached || !this.inViewport || !this.foreground || !this.active || !this.loaded) {
      this.displayClock.cancel();
      return;
    }
    const now: number = Date.now();
    this.displayNow = now;
    this.displayClock.schedule(this.currentEntry()?.note?.nextDisplayChange(now, false) ?? 0);
  }

  onEntriesChanged(): void {
    this.pagerRevision++;
    if (this.entries.length === 0) {
      this.pageIndex = 0;
      this.displayClock.cancel();
      return;
    }
    const displayedKey: string = this.displayedKey;
    const index: number = this.entries.findIndex((entry: HomeNoteEntry): boolean =>
      HomeDailyNoteCard.ownerKey(entry) === displayedKey);
    this.selectPage(Math.max(0, index));
  }

  /** A delayed native swipe belongs to the list that was on screen when it began. */
  private changePage(revision: number): (index: number) => void {
    return (index: number): void => {
      if (!this.attached || !this.active || !this.foreground || !this.inViewport || !this.loaded ||
        this.pagerRevision !== revision || !Number.isInteger(index) || index < 0 || index >= this.entries.length ||
        index === this.pageIndex) { return; }
      this.selectPage(index);
    };
  }

  private selectPage(index: number): void {
    const entry: HomeNoteEntry | undefined = this.entries[index];
    if (entry === undefined) { return; }
    this.pageIndex = index;
    this.displayedKey = HomeDailyNoteCard.ownerKey(entry);
    this.syncNoteClock();
  }

  private static ownerKey(entry: HomeNoteEntry): string {
    return `${entry.userId}:${entry.uid}`;
  }

  private static value(entry: HomeNoteEntry, slot: number, now: number = Date.now()): ResourceStr {
    const note: DailyNote | undefined = entry.note;
    if (note === undefined) { return ''; }
    switch (slot) {
      case 0: return `${note.currentResin}/${note.maxResin}`;
      case 1: return DailyNoteLabels.coin(note);
      case 2: return note.displayedTasks(now);
      case 3: return note.weeklyAvailable(now) ? note.formattedResinDiscount() : '—';
      default: return DailyNoteLabels.transformer(note, now);
    }
  }

  private static hasDot(entry: HomeNoteEntry, slot: number, now: number = Date.now()): boolean {
    const note: DailyNote | undefined = entry.note;
    if (note === undefined) { return false; }
    switch (slot) {
      case 0: return note.matchesNotification(NotifyFlags.RESIN, entry.notifyFlags, entry.resinThreshold);
      case 1: return note.matchesNotification(NotifyFlags.HOME_COIN, entry.notifyFlags, entry.homeCoinThreshold);
      case 2: return note.commissionState(now) !== 'reset' && note.matchesNotification(NotifyFlags.DAILY_TASK, entry.notifyFlags);
      case 4: return note.matchesNotification(NotifyFlags.TRANSFORMER, entry.notifyFlags);
      default: return false;
    }
  }

  private static expeditionSummary(note: DailyNote): Resource {
    const finished: number = note.expeditions.filter((entry: Expedition): boolean => entry.isFinished()).length;
    return $r('app.string.note_expedition_summary', note.currentExpeditionNum, note.maxExpeditionNum, finished);
  }

  private static entryKey(entry: HomeNoteEntry): string {
    const note: DailyNote | undefined = entry.note;
    if (note === undefined) { return HomeDailyNoteCard.ownerKey(entry); }
    const blocks: string[] = HomeDailyNoteCard.ICONS.map((_icon: string, slot: number): string =>
      `${DailyNoteLabels.key(HomeDailyNoteCard.value(entry, slot, note.refreshTime))}:${HomeDailyNoteCard.hasDot(entry, slot, note.refreshTime)}:` +
      DailyNoteLabels.key(HomeDailyNoteCard.blockDescription(entry, slot, note.refreshTime)));
    return `${HomeDailyNoteCard.ownerKey(entry)}_${note.refreshTime}_${blocks.join('|')}_` +
      DailyNoteLabels.key(HomeDailyNoteCard.expeditionSummary(note));
  }

  private currentEntry(): HomeNoteEntry | undefined {
    return this.entries[this.pageIndex] ?? this.entries[0];
  }

  private heading(): ResourceStr {
    return this.currentEntry()?.uid ?? $r('app.string.card_daily_note_title');
  }

  private refreshTimeText(): ResourceStr {
    if (!this.currentEntry()?.note) { return $r('app.string.note_not_refreshed'); }
    if (!this.stale()) { return ''; }
    return this.canRefresh ? $r('app.string.note_refresh_check') : $r('app.string.cultivate_unknown');
  }

  private stale(): boolean {
    return DateUtil.isNoteStale(this.currentEntry()?.note?.refreshTime ?? 0, this.displayNow);
  }

  private blockText(entry: HomeNoteEntry, slot: number): string {
    const label: Resource = DailyNoteLabels.block(slot);
    const value: ResourceStr = HomeDailyNoteCard.value(entry, slot, this.displayNow);
    const manager = this.getUIContext().getHostContext()?.resourceManager;
    if (!manager) { return typeof value === 'string' ? value : ''; }
    return manager.getStringSync(label.id) + ' ' + (typeof value === 'string' ? value : manager.getStringSync(value.id));
  }

  private static blockDescription(entry: HomeNoteEntry, slot: number, now: number): Resource {
    if (!entry.note) { return $r('app.string.note_not_refreshed'); }
    if (slot === 0) { return DailyNoteLabels.resin(entry.note, now); }
    if (slot === 1) { return DailyNoteLabels.coinRecovery(entry.note, now); }
    if (slot === 2) { return DailyNoteLabels.commission(entry.note, now); }
    if (slot === 3) { return entry.note.weeklyAvailable(now) ? $r('app.string.note_discount_used') : $r('app.string.widget_refresh'); }
    return DailyNoteLabels.cooldown(entry.note, now);
  }

  @Builder
  noteBlock(entry: HomeNoteEntry, slot: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column({ space: slot === 0 ? 5 : 2 }) {
        MetaIcon({ category: slot === 2 || slot === 3 ? 'Mark' : 'ItemIcon', passive: true, previewOnly: true,
          name: HomeDailyNoteCard.ICONS[slot], iconSize: slot === 0 ? 64 : 24, remoteFallback: this.canRefresh })
        Text(HomeDailyNoteCard.value(entry, slot, this.displayNow))
          .fontSize(slot === 0 ? 15 : 12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .minFontSize(10).maxFontSize(slot === 0 ? 15 : 12)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
          .width('100%')
      }.width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      if (HomeDailyNoteCard.hasDot(entry, slot, this.displayNow)) {
        Row().width(6).height(6).borderRadius(3).backgroundColor($r('app.color.app_primary')).margin(5)
      }
    }
    .width('100%').height(slot === 0 ? '100%' : undefined).layoutWeight(slot === 0 ? 0 : 1)
    .padding({ left: 4, right: 4, top: 3, bottom: 3 })
    .backgroundColor($r('app.color.card_inner_tint'))
    .border({ width: 1, radius: 6, color: $r('app.color.card_stroke') })
    .accessibilityGroup(true)
    .accessibilityText(this.blockText(entry, slot))
    .accessibilityDescription(HomeDailyNoteCard.blockDescription(entry, slot, this.displayNow))
  }

  @Builder
  notePage(entry: HomeNoteEntry) {
    Column({ space: 6 }) {
      if (entry.note !== undefined) {
        Row({ space: 6 }) {
          Column() { this.noteBlock(entry, 0) }.layoutWeight(1).height('100%')
          Column({ space: 6 }) {
            this.noteBlock(entry, 1)
            this.noteBlock(entry, 2)
          }.layoutWeight(1).height('100%')
          Column({ space: 6 }) {
            this.noteBlock(entry, 3)
            this.noteBlock(entry, 4)
          }.layoutWeight(1).height('100%')
        }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
        if (!this.fillHeight) {
          Text(HomeDailyNoteCard.expeditionSummary(entry.note!)).fontSize(11)
            .fontColor($r('app.color.text_secondary')).width('100%')
        }
      } else {
        Text($r('app.string.note_not_refreshed')).fontSize(12).fontColor($r('app.color.text_secondary'))
          .width('100%').layoutWeight(1).textAlign(TextAlign.Center)
      }
    }.width('100%').height('100%').padding({ bottom: this.entries.length > 1 ? 16 : 0 })
      .focusable(true).hoverEffect(HoverEffect.Highlight).onClick(() => this.onTap())
  }

  @Builder
  header() {
    Row({ space: 4 }) {
      Row({ space: 6 }) {
        NavIcon({ name: 'DailyNote', iconSize: 22 })
        if (this.cardWidth >= 320) {
          Text(this.heading()).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.stale()) {
            Text(this.refreshTimeText()).fontSize(11).fontColor($r('app.color.text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).textAlign(TextAlign.End)
          }
        } else {
          Column({ space: 1 }) {
            Text(this.heading()).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.stale()) {
              Text(this.refreshTimeText()).fontSize(11).fontColor($r('app.color.text_secondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }
      }
      .layoutWeight(1).height(44).padding({ left: 8, right: 2 })
      .focusable(true).hoverEffect(HoverEffect.Highlight).accessibilityGroup(true)
      .accessibilityDescription($r('app.string.note_open')).onClick(() => this.onTap())
      if (this.canRefresh) {
        Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
          if (this.refreshing) {
            LoadingProgress().width(18).height(18).color($r('app.color.app_primary'))
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(18).fontColor([$r('app.color.text_primary')])
          }
        }
        .width(44).height(44).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight).enabled(this.entries.length > 0 && !this.refreshing)
        .accessibilityText(this.refreshing ? $r('app.string.note_refreshing') : $r('app.string.note_refresh_all'))
        .onClick(() => { if (this.canRefresh && this.active && this.attached) { this.onRefresh(); } })
      }
    }
    .width('100%').height(44).flexShrink(0)
    .backgroundColor($r('app.color.card_inner_tint'))
    .border({ width: 1, radius: 6, color: $r('app.color.card_stroke') })
  }

  build() {
    Column({ space: 6 }) {
      this.header()

      if (!this.loaded) {
        Column({ space: 8 }) {
          LoadingProgress().width(24).height(24).color($r('app.color.app_primary'))
          Text($r('app.string.note_loading')).fontSize(12).fontColor($r('app.color.text_secondary'))
        }.width('100%').height(this.fillHeight ? undefined : 120)
          .layoutWeight(this.fillHeight ? 1 : 0).justifyContent(FlexAlign.Center)
      } else if (this.entries.length === 0) {
        Text($r('app.string.note_track_hint')).fontSize(12).fontColor($r('app.color.text_secondary'))
          .width('100%').height(this.fillHeight ? undefined : 120)
          .layoutWeight(this.fillHeight ? 1 : 0).textAlign(TextAlign.Center)
      } else {
        Swiper() {
          ForEach(this.entries, (entry: HomeNoteEntry) => {
            this.notePage(entry)
          }, (entry: HomeNoteEntry): string => HomeDailyNoteCard.entryKey(entry))
        }
        .index(this.pageIndex).loop(false).indicator(this.entries.length > 1)
        .displayArrow(this.entries.length > 1, true).disableSwipe(this.entries.length < 2)
        .duration(this.reduceMotion ? 0 : 240)
        .effectMode(this.reduceMotion ? EdgeEffect.None : EdgeEffect.Spring)
        .onChange(this.changePage(this.pagerRevision))
        .width('100%').height(this.fillHeight ? undefined : 162).layoutWeight(this.fillHeight ? 1 : 0)
      }
    }.width('100%').height(this.fillHeight ? '100%' : undefined).padding(12).borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .onVisibleAreaChange([0], (visible: boolean): void => this.updateViewport(visible))
      .onAreaChange((_old: Area, area: Area): void => {
        const width: number = Number(area.width);
        if (Number.isFinite(width) && width > 0) { this.cardWidth = width; }
      })
  }
}
