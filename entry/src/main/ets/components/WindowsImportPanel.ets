import { picker } from '@kit.CoreFileKit';
import { UiSurface, AppButtonModifier, CardSurfaceModifier, FieldSurfaceModifier } from '../common/UiSurface';
import { DesktopNavigation } from '../common/DesktopNavigation';
import { WindowsArchive, WindowsArchiveKind, WindowsImportIssue } from '../model/WindowsArchive';
import { WindowsImportViewModel } from '../viewmodel/WindowsImportViewModel';
import { WishImportProgress } from './WishImportProgress';
import { SimpleDataSource } from './SimpleDataSource';

interface WindowsArchiveCountsOptions {
  archive: WindowsArchive;
}

/** 复用列表行时整个 archive 会被换掉，标题、数量和点击目标必须跟随同一份引用。 */
@Builder
function WindowsArchiveCounts($$: WindowsArchiveCountsOptions) {
  Column({ space: 5 }) {
    Text($$.archive.kind === WindowsArchiveKind.Scores ? $r('app.string.win_scores') : $$.archive.title)
      .fontSize(16).fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_primary')).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
    if ($$.archive.kind === WindowsArchiveKind.Scores) {
      Text($r('app.string.win_profiles', $$.archive.count)).fontSize(13).fontColor($r('app.color.text_secondary'))
      Text($r('app.string.win_choices', $$.archive.extra)).fontSize(13).fontColor($r('app.color.text_secondary'))
    } else if ($$.archive.kind === WindowsArchiveKind.Wishes) {
      Text($r('app.string.win_wishes', $$.archive.count)).fontSize(13).fontColor($r('app.color.text_secondary'))
      Text($r('app.string.win_beyond', $$.archive.extra)).fontSize(13).fontColor($r('app.color.text_secondary'))
    } else if ($$.archive.kind === WindowsArchiveKind.Cultivation) {
      Text($r('app.string.win_goals', $$.archive.count)).fontSize(13).fontColor($r('app.color.text_secondary'))
      Text($r('app.string.win_materials', $$.archive.materials)).fontSize(13).fontColor($r('app.color.text_secondary'))
      Text($r('app.string.win_stock', $$.archive.extra)).fontSize(13).fontColor($r('app.color.text_secondary'))
      Text(`UTC${$$.archive.timezone >= 0 ? '+' : ''}${$$.archive.timezone}`).fontSize(13).fontColor($r('app.color.text_secondary'))
    } else if ($$.archive.kind === WindowsArchiveKind.Backpack) {
      Text($r('app.string.win_bag_items', $$.archive.count)).fontSize(13).fontColor($r('app.color.text_secondary'))
    } else if ($$.archive.kind === WindowsArchiveKind.Characters) {
      Text($r('app.string.roster_archives')).fontSize(14).fontColor($r('app.color.text_primary'))
      Text($r('app.string.roster_count', $$.archive.count)).fontSize(13).fontColor($r('app.color.text_secondary'))
    } else if (WindowsArchive.isChallenge($$.archive.kind)) {
      Text($$.archive.kind === WindowsArchiveKind.Abyss ? $r('app.string.ui_nav_abyss') :
        $$.archive.kind === WindowsArchiveKind.Theater ? $r('app.string.ui_nav_theater') : $r('app.string.ui_nav_challenge'))
        .fontSize(14).fontColor($r('app.color.text_primary'))
      Text($r('app.string.win_seasons', $$.archive.count)).fontSize(13).fontColor($r('app.color.text_secondary'))
    } else {
      Text($r('app.string.win_achievements', $$.archive.count)).fontSize(13).fontColor($r('app.color.text_secondary'))
    }
  }.alignItems(HorizontalAlign.Start).width('100%')
}

@Reusable
@Component
export struct WindowsArchiveRow {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop archive: WindowsArchive = new WindowsArchive();
  onChoose: (key: string) => void = (_key: string): void => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.archive = params['archive'] as WindowsArchive;
    this.onChoose = params['onChoose'] as (key: string) => void;
  }

  private choose(): void { this.onChoose(this.archive.key()); }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Column() { WindowsArchiveCounts({ archive: this.archive }) }.layoutWeight(1)
        Text('›').fontSize(20).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
      }.width('100%')
    }
    .attributeModifier(new AppButtonModifier(this.mode, this.level))
    .padding(14).width('100%').constraintSize({ minHeight: 70 }).accessibilityGroup(true)
    .onClick((): void => this.choose())
  }
}

@Component
export struct WindowsImportPanel {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @State private vm: WindowsImportViewModel = new WindowsImportViewModel();
  @State private wide: boolean = false;
  private attached: boolean = false;
  private generation: number = 0;
  private scroller: Scroller = new Scroller();
  private rows: SimpleDataSource<WindowsArchive> = new SimpleDataSource<WindowsArchive>([]);

  aboutToAppear(): void {
    this.attached = true;
    this.vm.activate();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.generation++;
    this.vm.detach();
    this.rows.notifyDataReload([]);
  }

  private async pick(): Promise<string> {
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['SQLite|.db'];
    const files: string[] = await new picker.DocumentViewPicker().select(options);
    return files.length === 1 ? files[0] : '';
  }

  private async sync(operation: () => Promise<void>): Promise<void> {
    // 连点被忽略时不能抢走在途操作的列表刷新权。
    if (!this.attached || this.vm.busy || this.vm.saving) { return; }
    const generation: number = ++this.generation;
    await operation();
    if (!this.attached || generation !== this.generation) { return; }
    this.rows.notifyDataReload(this.vm.archives);
    if (!this.wide || this.vm.selected !== undefined || this.vm.result !== undefined || this.vm.archives.length > 0) {
      try { this.scroller.scrollToIndex(0, false, ScrollAlign.START); } catch (_) {}
    }
  }

  private cancel(): void {
    if (!this.attached) { return; }
    if (this.vm.saving) { this.vm.cancelImportWrite(); return; }
    this.generation++;
    this.vm.cancel();
    this.rows.notifyDataReload(this.vm.archives);
  }

  private split(): boolean {
    return this.wide && (this.vm.archives.length > 0 || this.vm.result !== undefined);
  }

  private issue(): Resource {
    switch (this.vm.issue) {
      case WindowsImportIssue.File: return $r('app.string.win_file_error');
      case WindowsImportIssue.Schema: return $r('app.string.win_schema_error');
      case WindowsImportIssue.Changed: return $r('app.string.win_changed');
      case WindowsImportIssue.LocalChanged: return $r('app.string.uigf_local_change');
      case WindowsImportIssue.TooLarge: return $r('app.string.win_large');
      case WindowsImportIssue.Metadata: return $r('app.string.win_metadata');
      case WindowsImportIssue.Conflict: return $r('app.string.win_conflict');
      case WindowsImportIssue.Write: return $r('app.string.win_write_error');
      case WindowsImportIssue.Empty: return $r('app.string.win_none');
      case WindowsImportIssue.Cancelled: return this.vm.selected !== undefined ?
        $r('app.string.uigf_stopped') : $r('app.string.ui_update_cancelled');
      default: return $r('app.string.win_invalid');
    }
  }

  @Builder
  guide() {
    Column({ space: 10 }) {
      Text($r('app.string.win_guide')).fontSize(14).fontColor($r('app.color.text_primary'))
      Text($r('app.string.win_privacy')).fontSize(13).fontColor($r('app.color.text_secondary'))
      if (this.vm.selected === undefined) {
        Button($r('app.string.win_pick'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level, this.vm.archives.length === 0))
          .constraintSize({ minHeight: 44 }).enabled(!this.vm.busy && !this.vm.saving)
          .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.sync((): Promise<void> => this.vm.choose((): Promise<string> => this.pick())); })
      }
      if (this.vm.skipped > 0) {
        Text($r('app.string.win_skipped_archives', this.vm.skipped)).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  preview() {
    Column({ space: 12 }) {
      if (this.vm.selected !== undefined) {
        WindowsArchiveCounts({ archive: this.vm.selected })
        if (this.vm.selected.kind === WindowsArchiveKind.Scores) {
          Text($r('app.string.win_score_new')).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.win_profiles', this.vm.newProfiles)).fontSize(13).fontColor($r('app.color.text_secondary'))
          Text($r('app.string.win_choices', this.vm.newAssignments)).fontSize(13).fontColor($r('app.color.text_secondary'))
          Text($r('app.string.win_score_note')).fontSize(14).fontColor($r('app.color.text_primary'))
        } else if (this.vm.selected.kind === WindowsArchiveKind.Characters) {
          if (this.vm.duplicates > 0) {
            Text($r('app.string.win_duplicates', this.vm.duplicates)).fontSize(13).fontColor($r('app.color.text_secondary'))
          }
          Text($r('app.string.roster_import_hint')).fontSize(14).fontColor($r('app.color.text_primary'))
        } else if (this.vm.selected.kind === WindowsArchiveKind.Wishes || WindowsArchive.isChallenge(this.vm.selected.kind)) {
          if (this.vm.duplicates > 0) {
            Text($r('app.string.win_duplicates', this.vm.duplicates)).fontSize(13).fontColor($r('app.color.text_secondary'))
          }
          Text($r('app.string.uigf_merge_counts', this.vm.incoming, this.vm.present))
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.vm.selected.kind === WindowsArchiveKind.Wishes ?
            $r('app.string.win_merge') : $r('app.string.win_challenge_merge'))
            .fontSize(14).fontColor($r('app.color.text_primary'))
        } else {
          if (this.vm.selected.kind === WindowsArchiveKind.Backpack) {
            Text($r('app.string.win_bag_weapons', this.vm.weapons)).fontSize(13).fontColor($r('app.color.text_secondary'))
            Text($r('app.string.win_bag_relics', this.vm.relics)).fontSize(13).fontColor($r('app.color.text_secondary'))
            Text($r('app.string.win_materials', this.vm.materials)).fontSize(13).fontColor($r('app.color.text_secondary'))
            Text($r('app.string.win_bag_furniture', this.vm.furniture)).fontSize(13).fontColor($r('app.color.text_secondary'))
            Text($r('app.string.win_bag_owner')).fontSize(14).fontColor($r('app.color.text_primary'))
            TextInput({ text: this.vm.backpackUid, placeholder: $r('app.string.win_bag_uid') })
              .attributeModifier(new FieldSurfaceModifier(this.mode, this.level))
              .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
              .accessibilityText($r('app.string.win_bag_uid')).type(InputType.Number).width('100%')
              .onChange((uid: string): void => { this.vm.backpackUid = uid.trim(); })
            if (this.vm.backpackUid.length > 0 && !this.vm.canConfirm()) {
              Text($r('app.string.win_bag_uid')).fontSize(13).fontColor($r('app.color.danger_text'))
            }
          } else {
            Text($r('app.string.win_completed', this.vm.completed)).fontSize(13).fontColor($r('app.color.text_secondary'))
          }
          if (this.vm.incomplete > 0) {
            Text($r('app.string.win_partial_goals', this.vm.incomplete)).fontSize(14).fontColor($r('app.color.text_primary'))
          }
          Text($r('app.string.win_copy')).fontSize(14).fontColor($r('app.color.text_primary'))
        }
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level)).layoutWeight(1).height(44)
            .enabled(!this.vm.saving).hoverEffect(HoverEffect.Highlight).onClick((): void => this.cancel())
          Button($r('app.string.ui_action_import'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level, true)).layoutWeight(1).height(44)
            .enabled(this.vm.canConfirm()).hoverEffect(HoverEffect.Highlight).onClick((): void => { this.sync((): Promise<void> => this.vm.confirm()); })
        }.width('100%')
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(14).borderRadius(12)
      .attributeModifier(new CardSurfaceModifier(this.mode, this.level))
  }

  /** A long guide or a scrolled archive list must never push cancellation outside the visible panel. */
  @Builder
  operationStatus() {
    Column({ space: 16 }) {
      Scroll() {
        Column({ space: 12 }) {
          LoadingProgress().width(32).height(32).color($r('app.color.app_primary'))
            .accessibilityText($r('app.string.common_loading'))
          if (this.vm.selected !== undefined) {
            Text(this.vm.selected.kind === WindowsArchiveKind.Scores ? $r('app.string.win_scores') : this.vm.selected.title)
              .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (this.vm.writeStatus !== undefined) {
            WishImportProgress({ status: this.vm.writeStatus, stopping: this.vm.stoppingWrite })
          } else {
            Text($r('app.string.common_loading')).fontSize(14).fontColor($r('app.color.text_secondary'))
          }
        }.width('100%').padding(16).attributeModifier(new CardSurfaceModifier(this.mode, this.level))
      }.layoutWeight(1).width('100%').align(Alignment.Center)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
      if (!this.vm.saving || this.vm.canCancelWrite()) {
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).width('100%').height(48)
          .flexShrink(0).hoverEffect(HoverEffect.Highlight).onClick((): void => this.cancel())
      }
    }.width('100%').height('100%').constraintSize({ maxWidth: 540 })
  }

  @Builder
  contents() {
    List({ space: 12, scroller: this.scroller }) {
      if (!this.split()) {
        ListItem() { this.guide() }
      }
      if (this.vm.issue !== WindowsImportIssue.None) {
        ListItem() {
          Text(this.issue()).fontSize(14)
            .fontColor(this.vm.issue === WindowsImportIssue.Empty ? $r('app.color.text_secondary') : $r('app.color.danger_text'))
        }
      }
      if (this.vm.selected !== undefined) {
        ListItem() { this.preview() }
      } else {
        if (this.vm.result !== undefined) {
          ListItem() {
            Column({ space: 4 }) {
              Text(this.vm.result.kind === WindowsArchiveKind.Scores ? $r('app.string.win_scores') : this.vm.result.title)
                .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              Text($r('app.string.win_inserted', this.vm.result.inserted)).fontSize(14).fontColor($r('app.color.success_text'))
              if (this.vm.result.skipped > 0) {
                Text(this.vm.result.kind === WindowsArchiveKind.Scores ? $r('app.string.win_score_ignored', this.vm.result.skipped) :
                  $r('app.string.win_skipped', this.vm.result.skipped)).fontSize(13).fontColor($r('app.color.text_secondary'))
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
        }
        LazyForEach(this.rows, (archive: WindowsArchive) => {
          ListItem() {
            WindowsArchiveRow({
              archive: archive, onChoose: (key: string): void => { this.sync((): Promise<void> => this.vm.prepare(key)); }
            }).reuseId(archive.kind.toString())
          }
        }, (archive: WindowsArchive): string =>
          `${archive.key()}:${archive.title}:${archive.count}:${archive.extra}:${archive.timezone}:${archive.materials}`)
      }
    }.width('100%').height('100%').cachedCount(4)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
  }

  build() {
    Column() {
      if (this.vm.busy || this.vm.saving) {
        this.operationStatus()
      } else if (this.split()) {
        Row({ space: 24 }) {
          Scroll() { this.guide() }.width('35%').height('100%').align(Alignment.Top)
            .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
          Column() { this.contents() }.layoutWeight(1).height('100%')
        }.alignItems(VerticalAlign.Top).width('100%').height('100%')
      } else {
        this.contents()
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16, top: 8, bottom: 16 })
      .onAreaChange((_old: Area, area: Area): void => { this.wide = Number(area.width) >= 840; })
      .onKeyEvent((event: KeyEvent): void => {
        if ((!this.vm.saving || this.vm.canCancelWrite()) && (this.vm.busy || this.vm.selected !== undefined) &&
          DesktopNavigation.isEscape(event)) {
          event.stopPropagation();
          this.cancel();
        }
      })
  }
}
