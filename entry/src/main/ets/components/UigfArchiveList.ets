import { GachaArchive } from '../model/GachaArchive';
import { UigfArchivePreview } from '../model/UigfImportPreparation';
import { GachaLogViewModel } from '../viewmodel/GachaLogViewModel';
import { SimpleDataSource } from './SimpleDataSource';

/** One snapshot per open panel. A long export or multi-account preview mounts only the visible UID rows. */
@Component
export struct UigfArchiveList {
  @ObjectLink vm: GachaLogViewModel;
  @Prop importing: boolean = true;
  selectUid: (uid: string, selected: boolean) => void = (): void => {};
  private readonly rows: SimpleDataSource<UigfArchivePreview> = new SimpleDataSource<UigfArchivePreview>([]);

  aboutToAppear(): void {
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

  private selected(uid: string): boolean {
    return (this.importing ? this.vm.importUids : this.vm.exportUids).includes(uid);
  }

  private label(archive: UigfArchivePreview): Resource {
    return this.importing ? $r('app.string.uigf_import_uid', archive.uid, archive.totalCount)
      : $r('app.string.uigf_export_uid', archive.uid);
  }

  build() {
    List() {
      LazyForEach(this.rows, (archive: UigfArchivePreview) => {
        ListItem() {
          Row({ space: 8 }) {
            Checkbox({ name: (this.importing ? 'uigf_import_' : 'uigf_export_') + archive.uid })
              .select(this.selected(archive.uid)).width(44).height(44)
              .accessibilityText(this.label(archive)).hoverEffect(HoverEffect.Highlight)
              .enabled(!this.vm.isTransferring && !this.vm.isRefreshing)
              .onChange((checked: boolean): void => {
                if (this.selected(archive.uid) !== checked) { this.selectUid(archive.uid, checked); }
              })
            Text(this.importing ? $r('app.string.uigf_import_counts', archive.uid, archive.totalCount, archive.beyondCount)
              : archive.uid).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
              .constraintSize({ minHeight: 44 }).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              .accessibilityText(this.label(archive)).hoverEffect(HoverEffect.Highlight)
              .enabled(!this.vm.isTransferring && !this.vm.isRefreshing)
              .onClick((): void => { this.selectUid(archive.uid, !this.selected(archive.uid)); })
          }.width('100%').constraintSize({ minHeight: 44 })
        }
      }, (archive: UigfArchivePreview): string => `${archive.uid}_${archive.totalCount}_${archive.beyondCount}`)
    }.width('100%').height(Math.min(this.rows.totalCount(), 4) * 48).cachedCount(2).scrollBar(BarState.Auto)
      .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
  }
}
