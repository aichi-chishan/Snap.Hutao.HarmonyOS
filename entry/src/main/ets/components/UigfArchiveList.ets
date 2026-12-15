import { UiSurface } from '../common/UiSurface';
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
  selectUid: (uid: string, selected: boolean) => void = (): void => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.archive = params['archive'] as UigfArchivePreview;
    this.importing = params['importing'] as boolean;
    this.checked = params['checked'] as boolean;
    this.disabled = params['disabled'] as boolean;
    this.selectUid = params['selectUid'] as (uid: string, selected: boolean) => void;
  }

  private label(): Resource {
    return this.importing ? $r('app.string.uigf_import_uid', this.archive.uid, this.archive.totalCount)
      : $r('app.string.uigf_export_uid', this.archive.uid);
  }

  private select(checked: boolean): void {
    if (!this.disabled && this.checked !== checked) { this.selectUid(this.archive.uid, checked); }
  }

  build() {
    Row({ space: 8 }) {
      Checkbox({ name: (this.importing ? 'uigf_import_' : 'uigf_export_') + this.archive.uid })
        .select(this.checked).width(44).height(44).enabled(!this.disabled)
        .accessibilityText(this.label()).hoverEffect(HoverEffect.Highlight)
        .onChange((checked: boolean): void => this.select(checked))
      Column({ space: 3 }) {
        Text(this.importing ? $r('app.string.uigf_import_counts', this.archive.uid, this.archive.totalCount,
          this.archive.beyondCount) : this.archive.uid)
          .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
          .accessibilityText(this.label())
        if (this.importing) {
          if (this.archive.conflict) {
            Text($r('app.string.uigf_impact_conflict')).fontSize(12).fontColor($r('app.color.danger_text'))
          } else {
            Text($r('app.string.uigf_impact', this.archive.earlier, this.archive.missing, this.archive.present))
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
        .padding({ top: 5, bottom: 5 }).constraintSize({ minHeight: 44 })
        .hoverEffect(HoverEffect.Highlight).enabled(!this.disabled)
        .onClick((): void => this.select(!this.checked))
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
  selectUid: (uid: string, selected: boolean) => void = (): void => {};
  private readonly rows: SimpleDataSource<UigfArchivePreview> = new SimpleDataSource<UigfArchivePreview>([]);

  aboutToAppear(): void { this.applyMode(); }

  applyMode(): void {
    if (this.importing) {
      this.rows.notifyDataReload(this.vm.importPreview.archives);
    } else {
      this.rows.notifyDataReload(this.vm.archives.map((archive: GachaArchive): UigfArchivePreview => {
        const entry: UigfArchivePreview = new UigfArchivePreview();
        entry.uid = archive.uid;
        return entry;
      }));
    }
  }

  build() {
    List() {
      LazyForEach(this.rows, (archive: UigfArchivePreview) => {
        ListItem() {
          UigfArchiveRow({
            archive: archive, importing: this.importing,
            checked: this.importing ? this.vm.importSelection.checked[archive.uid] === true :
              this.vm.exportSelection.checked[archive.uid] === true,
            disabled: this.vm.isTransferring || this.vm.isRefreshing, selectUid: this.selectUid,
          }).reuseId(this.importing ? (archive.conflict ? 'wish-conflict' : 'wish-import') : 'wish-export')
        }
      }, (archive: UigfArchivePreview): string => `${this.revision}_${archive.uid}_${archive.totalCount}_${archive.beyondCount}`)
    }.width('100%').height('100%').cachedCount(2).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }
}
