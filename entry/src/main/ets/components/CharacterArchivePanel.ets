import { ShowDialogSuccessResponse } from '@kit.ArkUI';
import { AppButtonModifier, CardSurfaceModifier, UiSurface } from '../common/UiSurface';
import { CharacterArchive } from '../model/CharacterArchive';
import { CharacterArchiveView } from '../service/CharacterArchiveService';
import { CharacterArchiveStatus, CharacterArchiveViewModel } from '../viewmodel/CharacterArchiveViewModel';
import { SimpleDataSource } from './SimpleDataSource';

@Reusable
@Component
struct CharacterArchiveRowView {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop archive: CharacterArchive = new CharacterArchive();
  onChoose: (id: number) => void = (_id: number): void => {};
  onRemove: (id: number) => void = (_id: number): void => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.archive = params['archive'] as CharacterArchive;
    this.onChoose = params['onChoose'] as (id: number) => void;
    this.onRemove = params['onRemove'] as (id: number) => void;
  }

  build() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        Column({ space: 5 }) {
          Text(`UID ${this.archive.uid}`).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(new Date(this.archive.createdAt).toLocaleString()).fontSize(12).fontColor($r('app.color.text_secondary'))
          Row({ space: 10 }) {
            Text(this.archive.source === 'windows' ? 'Windows' : $r('app.string.roster_local'))
              .fontSize(12).fontColor($r('app.color.app_primary_text'))
            Text($r('app.string.roster_count', this.archive.count)).fontSize(12)
              .fontColor($r('app.color.text_secondary')).layoutWeight(1)
          }.width('100%')
        }.alignItems(HorizontalAlign.Start).width('100%')
      }
      .layoutWeight(1).constraintSize({ minHeight: 88 }).padding(8)
      .accessibilityGroup(true).hoverEffect(HoverEffect.Highlight)
      .onClick((): void => { this.onChoose(this.archive.id); })
      Button($r('app.string.ui_account_insights_delete'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level))
        .fontColor($r('app.color.danger_text')).height(44).onClick((): void => { this.onRemove(this.archive.id); })
    }.width('100%').padding({ left: 4, right: 10 }).borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.mode, this.level))
  }
}

@Component
export struct CharacterArchivePanel {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop liveUid: string = '';
  @Prop canSave: boolean = false;
  currentIds: () => number[] = (): number[] => [];
  onOpen: (view: CharacterArchiveView) => void = (_view: CharacterArchiveView): void => {};
  onDeleted: (id: number) => void = (_id: number): void => {};
  @State private vm: CharacterArchiveViewModel = new CharacterArchiveViewModel();
  @State private wide: boolean = false;
  private rows: SimpleDataSource<CharacterArchive> = new SimpleDataSource<CharacterArchive>([]);
  private attached: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void { this.attached = true; this.sync(this.vm.activate()); }

  aboutToDisappear(): void {
    this.attached = false;
    this.generation++;
    this.vm.detach();
  }

  private async sync(operation: Promise<void>): Promise<void> {
    const generation: number = this.generation;
    await operation;
    if (this.attached && this.generation === generation) { this.rows.notifyDataReload(this.vm.list); }
  }

  private async open(id: number): Promise<void> {
    const view: CharacterArchiveView | undefined = await this.vm.open(id);
    if (this.attached && view !== undefined) { this.onOpen(view); }
  }

  private async confirm(entry: CharacterArchive): Promise<boolean> {
    const dialog: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
      systemMaterial: UiSurface.dialogMaterial(this.mode, this.level),
      title: $r('app.string.roster_remove'),
      message: `UID ${entry.uid} · ${new Date(entry.createdAt).toLocaleString()} · #${entry.id}`,
      buttons: [
        { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
        { text: $r('app.string.ui_account_insights_delete'), color: $r('app.color.danger') },
      ]
    }).catch((): undefined => undefined);
    return this.attached && dialog?.index === 1;
  }

  private async remove(id: number): Promise<void> {
    if (await this.vm.remove(id, (archive: CharacterArchive): Promise<boolean> => this.confirm(archive)) && this.attached) {
      this.rows.notifyDataReload(this.vm.list);
      this.onDeleted(id);
    }
  }

  private status(): Resource {
    if (this.vm.status === CharacterArchiveStatus.Saved) { return $r('app.string.roster_saved'); }
    if (this.vm.status === CharacterArchiveStatus.Removed) { return $r('app.string.roster_removed'); }
    if (this.vm.status === CharacterArchiveStatus.RemoveFailed) { return $r('app.string.roster_remove_failed'); }
    if (this.vm.status === CharacterArchiveStatus.SaveFailed) { return $r('app.string.roster_save_failed'); }
    return $r('app.string.roster_read_failed');
  }

  build() {
    Column({ space: 12 }) {
      Text($r('app.string.roster_safe')).fontSize(14).fontColor($r('app.color.text_secondary'))
      if (this.liveUid) {
        Button($r('app.string.roster_save'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level, true))
          .enabled(this.canSave && !this.vm.busy).constraintSize({ minHeight: 44 })
          .onClick((): void => { this.sync(this.vm.save(this.liveUid, this.currentIds())); })
      }
      if (this.vm.busy) {
        LoadingProgress().height(26).width(26)
      } else if (this.vm.status !== CharacterArchiveStatus.None) {
        Text(this.status()).fontSize(14)
          .fontColor(this.vm.status === CharacterArchiveStatus.Saved || this.vm.status === CharacterArchiveStatus.Removed ?
            $r('app.color.success') : $r('app.color.danger'))
        if (this.vm.status === CharacterArchiveStatus.ReadFailed || this.vm.status === CharacterArchiveStatus.RemoveFailed) {
          Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level))
            .height(44).onClick((): void => { this.sync(this.vm.refresh()); })
        }
      } else if (this.vm.list.length === 0) {
        Text($r('app.string.roster_empty')).fontSize(14).fontColor($r('app.color.text_secondary'))
      }
      List({ space: 10 }) {
        LazyForEach(this.rows, (archive: CharacterArchive) => {
          ListItem() {
            CharacterArchiveRowView({ archive: archive, onChoose: (id: number): void => { this.open(id); },
              onRemove: (id: number): void => { this.remove(id); } })
          }
        }, (archive: CharacterArchive): string => `${archive.id}:${archive.uid}:${archive.createdAt}:${archive.count}:${archive.source}`)
      }.width('100%').layoutWeight(1).lanes(this.wide ? 2 : 1, 12).cachedCount(3).enabled(!this.vm.busy)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 8, bottom: 16 })
      .onAreaChange((_old: Area, area: Area): void => { this.wide = Number(area.width) >= 840; })
  }
}
