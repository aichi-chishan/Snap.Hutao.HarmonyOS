import { AppButtonModifier, FieldSurfaceModifier, UiSurface } from '../common/UiSurface';
import { GachaArchive } from '../model/GachaArchive';
import { UigfArchivePreview } from '../model/UigfImportPreparation';
import { GachaLogViewModel } from '../viewmodel/GachaLogViewModel';
import { SimpleDataSource } from './SimpleDataSource';

@Reusable
@Component
export struct UigfArchiveRow {
  @Prop archive: UigfArchivePreview = new UigfArchivePreview();
  @Prop importing: boolean = true;
  @Prop checked: boolean = false;
  @Prop disabled: boolean = false;
  @Prop requestKey: string = '';
  selectUid: (uid: string, selected: boolean, key: string) => void = (): void => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.archive = params['archive'] as UigfArchivePreview;
    this.importing = params['importing'] as boolean;
    this.checked = params['checked'] as boolean;
    this.disabled = params['disabled'] as boolean;
    this.requestKey = params['requestKey'] as string;
    this.selectUid = params['selectUid'] as (uid: string, selected: boolean, key: string) => void;
  }

  private label(): Resource {
    return this.importing ? $r('app.string.uigf_import_uid', this.archive.uid, this.archive.totalCount)
      : $r('app.string.uigf_export_uid', this.archive.uid);
  }

  private select(checked: boolean): void {
    if (!this.disabled && this.checked !== checked) { this.selectUid(this.archive.uid, checked, this.requestKey); }
  }

  private checkboxFor(key: string): (checked: boolean) => void {
    return (checked: boolean): void => { if (this.requestKey === key) { this.select(checked); } };
  }

  private toggleFor(key: string): () => void {
    return (): void => { if (this.requestKey === key) { this.select(!this.checked); } };
  }

  build() {
    Row({ space: 8 }) {
      Checkbox({ name: (this.importing ? 'uigf_import_' : 'uigf_export_') + this.archive.uid })
        .select(this.checked).width(44).height(44).enabled(!this.disabled)
        .accessibilityText(this.label()).hoverEffect(HoverEffect.Highlight)
        .onChange(this.checkboxFor(this.requestKey))
      Column({ space: 3 }) {
        Text(this.importing ? $r('app.string.uigf_import_counts', this.archive.uid, this.archive.totalCount,
          this.archive.beyondCount) : this.archive.uid)
          .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
          .accessibilityText(this.label())
        if (this.importing) {
          if (this.archive.conflict) {
            Text(this.checked ? $r('app.string.uigf_impact_conflict') : $r('app.string.uigf_conflict_excluded'))
              .fontSize(12).fontColor(this.checked ? $r('app.color.danger_text') : $r('app.color.text_secondary'))
          } else {
            Text($r('app.string.uigf_impact', this.archive.earlier, this.archive.missing, this.archive.present))
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
        .padding({ top: 5, bottom: 5 }).constraintSize({ minHeight: 44 })
        .hoverEffect(HoverEffect.Highlight).enabled(!this.disabled)
        .onClick(this.toggleFor(this.requestKey))
    }.width('100%').constraintSize({ minHeight: 44 })
  }
}

/** One snapshot per open panel. A long export or multi-account preview mounts only the visible UID rows. */
@Component
export struct UigfArchiveList {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @ObjectLink vm: GachaLogViewModel;
  @Prop @Watch('applyMode') importing: boolean = true;
  @Prop @Watch('applyMode') revision: number = 0;
  @State private uidQuery: string = '';
  @State private conflictsOnly: boolean = false;
  @State private conflictCount: number = 0;
  @State private matchCount: number = 0;
  selectUid: (uid: string, selected: boolean, importing: boolean) => void = (): void => {};
  private readonly rows: SimpleDataSource<UigfArchivePreview> = new SimpleDataSource<UigfArchivePreview>([]);
  private readonly scroller: Scroller = new Scroller();
  private snapshot: UigfArchivePreview[] = [];
  private exportSource: GachaArchive[] = [];
  private generation: number = 0;
  private attached: boolean = false;

  aboutToAppear(): void {
    this.attached = true;
    this.applyMode();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.generation++;
  }

  applyMode(): void {
    // A new comparison can change conflicts without changing the UID or wish count.
    this.uidQuery = '';
    this.conflictsOnly = false;
    this.exportSource = this.importing ? [] : this.vm.archives;
    this.snapshot = this.importing ? this.vm.importPreview.archives :
      this.exportSource.map((archive: GachaArchive): UigfArchivePreview => {
        const entry: UigfArchivePreview = new UigfArchivePreview();
        entry.uid = archive.uid;
        return entry;
      });
    this.conflictCount = this.snapshot.filter((entry: UigfArchivePreview): boolean => entry.conflict).length;
    this.refreshRows();
  }

  private editable(): boolean {
    return this.attached && !this.vm.isTransferring && !this.vm.isRefreshing && !this.vm.isPreparingImport &&
      this.revision === this.vm.importRevision && (this.importing ?
      this.snapshot === this.vm.importPreview.archives : this.exportSource === this.vm.archives);
  }

  private refreshRows(): void {
    const query: string = this.uidQuery.trim();
    const conflicts: boolean = this.importing && this.conflictsOnly;
    const visible: UigfArchivePreview[] = query.length === 0 && !conflicts ? this.snapshot :
      this.snapshot.filter((entry: UigfArchivePreview): boolean =>
        (!conflicts || entry.conflict) && entry.uid.indexOf(query) >= 0);
    this.generation++;
    this.matchCount = visible.length;
    this.rows.notifyDataReload(visible);
    if (this.attached && this.generation > 1) {
      try { this.scroller.scrollToIndex(0, false, ScrollAlign.START); } catch (_) { /* List is mounting. */ }
    }
  }

  private filterUids(text: string, conflicts: boolean): void {
    if (!this.editable()) { return; }
    const only: boolean = this.importing && this.conflictCount > 0 && conflicts;
    if (text === this.uidQuery && only === this.conflictsOnly) { return; }
    this.uidQuery = text;
    this.conflictsOnly = only;
    this.refreshRows();
  }

  /** Recycled rows may deliver a late callback after a filter, recheck or mode change. */
  private readonly chooseRow: (uid: string, selected: boolean, key: string) => void =
    (uid: string, selected: boolean, key: string): void => {
      if (key !== `${this.generation}_${uid}` || !this.editable()) { return; }
      this.selectUid(uid, selected, this.importing);
    };

  private bindDeselectConflicts(revision: number): () => void {
    return (): void => {
      if (revision === this.revision && this.importing && this.editable()) { this.vm.deselectImportConflicts(revision); }
    };
  }

  /** Scroll the controls with the archives so a short sheet never loses its entire row viewport. */
  @Builder
  archiveFilters() {
    Column({ space: 6 }) {
      if ((this.importing ? this.vm.importPreview.archiveCount : this.vm.archives.length) > 1) {
        Row({ space: 8 }) {
          Search({ value: this.uidQuery, placeholder: $r('app.string.uigf_uid_search') })
            .type(SearchType.NUMBER).height(44).layoutWeight(1)
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
            .accessibilityText($r('app.string.uigf_uid_search')).hoverEffect(HoverEffect.Highlight)
            .enabled(this.editable())
            .onChange((text: string, preview?: PreviewText): void => {
              if (!preview?.value) { this.filterUids(text, this.conflictsOnly); }
            })
          Text($r('app.string.uigf_uid_matches', this.matchCount))
            .fontSize(12).fontColor($r('app.color.text_secondary')).constraintSize({ maxWidth: '40%' })
        }.width('100%')
        if (this.importing && this.conflictCount > 0) {
          Row({ space: 6 }) {
            Checkbox({ name: 'uigf_conflicts_only' })
              .select(this.conflictsOnly).width(44).height(44).enabled(this.editable())
              .accessibilityText($r('app.string.uigf_conflicts_only', this.conflictCount))
              .hoverEffect(HoverEffect.Highlight)
              .onChange((checked: boolean): void => this.filterUids(this.uidQuery, checked))
            Text($r('app.string.uigf_conflicts_only', this.conflictCount))
              .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1).constraintSize({ minHeight: 44 })
              .hoverEffect(HoverEffect.Highlight).enabled(this.editable())
              .onClick((): void => this.filterUids(this.uidQuery, !this.conflictsOnly))
            Button($r('app.string.uigf_deselect_conflicts'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .height(44).layoutWeight(1.3).labelStyle({ minFontSize: 11, maxFontSize: 13, maxLines: 2 })
              .hoverEffect(HoverEffect.Highlight).enabled(this.editable() && this.vm.importTotals.blocked > 0)
              .accessibilityText($r('app.string.uigf_deselect_conflicts'))
              .onClick(this.bindDeselectConflicts(this.revision))
          }.width('100%')
        }
      }
    }.width('100%')
  }

  build() {
    List({ scroller: this.scroller }) {
      ListItemGroup({ header: this.archiveFilters() }) {
        if (this.matchCount === 0) {
          ListItem() {
            Row({ space: 8 }) {
              Text($r('app.string.uigf_no_uid_match'))
                .fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
              Button($r('app.string.uigf_clear_filters'), { type: ButtonType.Normal })
                .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                .height(44).layoutWeight(1).labelStyle({ minFontSize: 11, maxFontSize: 13, maxLines: 2 })
                .hoverEffect(HoverEffect.Highlight).enabled(this.editable())
                .accessibilityText($r('app.string.uigf_clear_filters')).onClick((): void => this.filterUids('', false))
            }.width('100%').padding({ top: 8, bottom: 8 })
          }
        } else {
          LazyForEach(this.rows, (archive: UigfArchivePreview) => {
            ListItem() {
              UigfArchiveRow({
                archive: archive, importing: this.importing,
                checked: this.importing ? this.vm.importSelection.checked[archive.uid] === true :
                  this.vm.exportSelection.checked[archive.uid] === true,
                requestKey: `${this.generation}_${archive.uid}`,
                disabled: this.vm.isTransferring || this.vm.isRefreshing || this.vm.isPreparingImport, selectUid: this.chooseRow,
              }).reuseId(this.importing ? (archive.conflict ? 'wish-conflict' : 'wish-import') : 'wish-export')
            }
          }, (archive: UigfArchivePreview): string => `${this.generation}_${archive.uid}`)
        }
      }
    }.width('100%').height('100%').cachedCount(2).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }
}
