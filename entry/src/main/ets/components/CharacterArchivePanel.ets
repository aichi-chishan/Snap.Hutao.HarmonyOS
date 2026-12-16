import { ShowDialogSuccessResponse } from '@kit.ArkUI';
import { AppButtonModifier, CardSurfaceModifier, FieldSurfaceModifier, SelectMaterialModifier, UiSurface } from '../common/UiSurface';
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
  @Prop revision: number = 0;
  @Prop opened: boolean = false;
  onAction: (id: number, revision: number, remove: boolean) => void = (): void => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.archive = params['archive'] as CharacterArchive;
    this.revision = params['revision'] as number;
    this.opened = params['opened'] as boolean;
    this.onAction = params['onAction'] as (id: number, revision: number, remove: boolean) => void;
  }

  private action(id: number, revision: number, remove: boolean): () => void {
    return (): void => {
      if (this.revision === revision && this.archive.id === id) { this.onAction(id, revision, remove); }
    };
  }

  build() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        Column({ space: 5 }) {
          Text(`UID ${this.archive.uid}`).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor(this.opened ? $r('app.color.app_primary_text') : $r('app.color.text_primary'))
            .maxLines(1).minFontSize(12).maxFontSize(16).width('100%')
          Text(new Date(this.archive.createdAt).toLocaleString()).fontSize(12).fontColor($r('app.color.text_secondary'))
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            Text(`#${this.archive.id}`).fontSize(12).fontColor($r('app.color.text_secondary')).margin({ right: 8 })
            Text(this.archive.source === 'windows' ? 'Windows' : $r('app.string.roster_local'))
              .fontSize(12).fontColor($r('app.color.app_primary_text')).margin({ right: 8 })
            Text($r('app.string.roster_count', this.archive.count)).fontSize(12)
              .fontColor($r('app.color.text_secondary')).margin({ right: 8 })
            Text($r('app.string.roster_active')).fontSize(12).fontColor($r('app.color.success_text'))
              .visibility(this.opened ? Visibility.Visible : Visibility.None)
          }.width('100%')
        }.alignItems(HorizontalAlign.Start).width('100%')
      }
      .layoutWeight(1).constraintSize({ minHeight: 88 }).padding(8)
      .accessibilityGroup(true).accessibilitySelected(this.opened).hoverEffect(HoverEffect.Highlight)
      .onClick(this.action(this.archive.id, this.revision, false))
      Button($r('app.string.ui_account_insights_delete'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level))
        .fontColor($r('app.color.danger_text')).height(44).constraintSize({ maxWidth: '34%' })
        .labelStyle({ maxLines: 2, minFontSize: 11, maxFontSize: 14 }).hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.roster_remove_hint', this.archive.id))
        .onClick(this.action(this.archive.id, this.revision, true))
    }.width('100%').padding({ left: 4, right: 10 }).borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.mode, this.level))
  }
}

@Component
export struct CharacterArchivePanel {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @StorageProp('characterArchiveVersion') @Watch('changed') dataVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('changed') restoreVersion: number = 0;
  @Prop openedId: number = 0;
  @Prop liveUid: string = '';
  @Prop canSave: boolean = false;
  currentIds: () => number[] = (): number[] => [];
  onOpen: (view: CharacterArchiveView) => void = (_view: CharacterArchiveView): void => {};
  onDeleted: (id: number) => void = (_id: number): void => {};
  @State private vm: CharacterArchiveViewModel = new CharacterArchiveViewModel();
  @State private wide: boolean = false;
  @State private query: string = '';
  @State private origin: number = 0;
  @State private matches: number = 0;
  private rowRevision: number = 0;
  private readonly scroller: Scroller = new Scroller();
  private readonly act: (id: number, revision: number, remove: boolean) => void =
    (id: number, revision: number, remove: boolean): void => {
      if (!this.attached || this.vm.busy || this.rowRevision !== revision ||
        !this.rows.getItems().some((entry: CharacterArchive): boolean => entry.id === id)) { return; }
      if (remove) { this.remove(id); } else { this.open(id); }
    };
  private rows: SimpleDataSource<CharacterArchive> = new SimpleDataSource<CharacterArchive>([]);
  private attached: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void { this.attached = true; this.sync(this.vm.activate()); }

  aboutToDisappear(): void {
    this.attached = false;
    this.generation++;
    this.vm.detach();
    this.rowRevision++;
    this.rows.notifyDataReload([]);
  }

  private changed(): void {
    if (!this.attached) { return; }
    this.generation++;
    this.rowRevision++;
    this.rows.notifyDataReload([]);
    this.matches = 0;
    this.sync(this.vm.refresh());
  }

  private filter(query: string, origin: number): void {
    if (!this.attached || this.vm.busy || !Number.isInteger(origin) || origin < 0 || origin > 2) { return; }
    if (this.query === query && this.origin === origin) { return; }
    this.query = query;
    this.origin = origin;
    this.rebuild(true);
  }

  private rebuild(reset: boolean): void {
    const items: CharacterArchive[] = this.vm.filtered(this.query, this.origin);
    this.rowRevision++;
    this.matches = items.length;
    this.rows.notifyDataReload(items);
    if (reset) {
      try { this.scroller.scrollToIndex(0, false, ScrollAlign.START); } catch (_) { /* List may be remounting. */ }
    }
  }

  private sourceName(index: number): ResourceStr {
    return index === 0 ? $r('app.string.roster_filter_all') : index === 1 ? 'Windows' : $r('app.string.roster_local');
  }

  private sourceOptions(): SelectOption[] {
    return [0, 1, 2].map((index: number): SelectOption => ({ value: this.sourceName(index) }));
  }

  private async sync(operation: Promise<void>): Promise<void> {
    const generation: number = this.generation;
    await operation;
    if (!this.attached || this.generation !== generation) { return; }
    // A read error empties the rows for safety. Retain the query so a retry restores the same view.
    const fresh: boolean = this.vm.status === CharacterArchiveStatus.Saved ||
      (this.vm.status === CharacterArchiveStatus.None && this.vm.list.length < 2);
    if (fresh) { this.query = ''; this.origin = 0; }
    this.rebuild(fresh);
  }

  private async open(id: number): Promise<void> {
    const generation: number = this.generation;
    const view: CharacterArchiveView | undefined = await this.vm.open(id);
    if (this.attached && this.generation === generation && view !== undefined) { this.onOpen(view); }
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
    const generation: number = this.generation;
    if (await this.vm.remove(id, (archive: CharacterArchive): Promise<boolean> => this.confirm(archive)) &&
      this.attached && generation === this.generation) {
      if (this.vm.list.length < 2) { this.query = ''; this.origin = 0; }
      this.rebuild(false);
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

  @Builder
  private headerContent() {
    Column({ space: 12 }) {
      Text($r('app.string.roster_sheet_hint')).fontSize(14).fontColor($r('app.color.text_secondary'))
      if (this.liveUid) {
        Button($r('app.string.roster_save'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level, true))
          .hoverEffect(HoverEffect.Highlight).enabled(this.canSave && this.vm.ready() && !this.vm.busy).constraintSize({ minHeight: 44 })
          .onClick((): void => { this.sync(this.vm.save(this.liveUid, this.currentIds())); })
      }
      if (this.vm.busy) {
        LoadingProgress().height(26).width(26)
      } else if (this.vm.status !== CharacterArchiveStatus.None) {
        Text(this.status()).fontSize(14)
          .fontColor(this.vm.status === CharacterArchiveStatus.Saved || this.vm.status === CharacterArchiveStatus.Removed ?
            $r('app.color.success_text') : $r('app.color.danger_text'))
        if (this.vm.status === CharacterArchiveStatus.ReadFailed || this.vm.status === CharacterArchiveStatus.RemoveFailed) {
          Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level))
            .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.sync(this.vm.refresh()); })
        }
      } else if (this.vm.list.length === 0) {
        Text($r('app.string.roster_empty')).fontSize(14).fontColor($r('app.color.text_secondary'))
      }
      if (this.vm.list.length > 1) {
        Search({ value: this.query, placeholder: $r('app.string.roster_filter_uid') })
          .height(44).width('100%').attributeModifier(new FieldSurfaceModifier(this.mode, this.level))
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
          .accessibilityText($r('app.string.roster_filter_uid')).enabled(!this.vm.busy)
          .onChange((value: string, preview?: PreviewText): void => {
            if (!preview?.value) { this.filter(value, this.origin); }
          })
        Row({ space: 8 }) {
          Select(this.sourceOptions()).selected(this.origin).value(this.sourceName(this.origin))
            .attributeModifier(new SelectMaterialModifier(this.mode, this.level))
            .constraintSize({ minHeight: 44, maxWidth: '56%' }).enabled(!this.vm.busy)
            .accessibilityText($r('app.string.roster_filter_source')).hoverEffect(HoverEffect.Highlight)
            .onSelect((index: number): void => this.filter(this.query, index))
          Text($r('app.string.roster_filter_matches', this.matches, this.vm.list.length)).layoutWeight(1)
            .fontSize(13).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.End)
        }.width('100%')
        if (!this.matches && !this.vm.busy) {
          Text($r('app.string.roster_filter_empty')).fontSize(14).fontColor($r('app.color.text_secondary'))
          Button($r('app.string.roster_search_reset'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level))
            .height(44).hoverEffect(HoverEffect.Highlight).onClick((): void => this.filter('', 0))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 8, bottom: 10 })
  }

  build() {
    List({ scroller: this.scroller }) {
      ListItemGroup({ header: this.headerContent(), space: 10 }) {
        LazyForEach(this.rows, (archive: CharacterArchive) => {
          ListItem() {
            CharacterArchiveRowView({ archive: archive, opened: archive.id === this.openedId,
              revision: this.rowRevision, onAction: this.act })
          }.enabled(!this.vm.busy)
        }, (archive: CharacterArchive): string => `${this.rowRevision}:${archive.id}`)
      }
    }.width('100%').height('100%').lanes(this.wide ? 2 : 1, 12).cachedCount(3)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
      .padding({ left: 16, right: 16, bottom: 16 })
      .onAreaChange((_old: Area, area: Area): void => {
        const width: number = Number(area.width);
        if (width > 0 && Number.isFinite(width)) { this.wide = width >= 840; }
      })
  }
}
