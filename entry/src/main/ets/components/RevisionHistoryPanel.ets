import { common } from '@kit.AbilityKit';
import { AppButtonModifier, SelectMaterialModifier, UiSurface } from '../common/UiSurface';
import { RevisionView } from '../model/RevisionText';
import { RevisionCommit, RevisionFolderItem, RevisionMessage, RevisionMode, RevisionStage } from '../model/RevisionHistory';
import { RevisionCommitRow, RevisionPathRow, RevisionPatchLine } from './RevisionRows';
import { RevisionHistoryViewModel } from '../viewmodel/RevisionHistoryViewModel';
import { SimpleDataSource } from './SimpleDataSource';
import { AppBackButton } from './AppBackButton';

@Component
export struct RevisionHistoryPanel {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop @Watch('loadTag') tag: string = '';
  @State private vm: RevisionHistoryViewModel = new RevisionHistoryViewModel();
  @State private wide: boolean = false;
  private attached: boolean = false;
  private display: number = 0;
  private commits: SimpleDataSource<RevisionCommit> = new SimpleDataSource<RevisionCommit>([]);
  private entries: SimpleDataSource<RevisionFolderItem> = new SimpleDataSource<RevisionFolderItem>([]);
  private lineScroller: Scroller = new Scroller();
  private lines: SimpleDataSource<string> = new SimpleDataSource<string>([]);

  aboutToAppear(): void { this.attached = true; this.loadTag(); }
  aboutToDisappear(): void { this.attached = false; this.display++; this.vm.detach(); }

  private loadTag(): void {
    if (this.attached) { this.sync(this.vm.activate(this.tag)); }
  }

  private refreshSources(): void {
    if (this.commits.getItems() !== this.vm.commits) { this.commits.notifyDataReload(this.vm.commits); }
    if (this.entries.getItems() !== this.vm.entries) { this.entries.notifyDataReload(this.vm.entries); }
    if (this.lines.getItems() !== this.vm.lines) {
      const mounted: boolean = this.lines.totalCount() > 0 && this.vm.lines.length > 0;
      this.lines.notifyDataReload(this.vm.lines);
      if (mounted) {
        try { this.lineScroller.scrollToIndex(0, false, ScrollAlign.START); } catch (_) {}
      }
    }
  }

  private async sync(pending: Promise<void>): Promise<void> {
    const display: number = ++this.display;
    this.refreshSources();
    await pending;
    if (this.attached && display === this.display) { this.refreshSources(); }
  }

  private enter(path: string): void {
    this.vm.enter(path);
    this.refreshSources();
  }

  private back(): void {
    this.display++;
    this.vm.back();
    this.refreshSources();
  }

  private modeLabel(mode: RevisionMode): ResourceStr {
    if (mode === RevisionMode.Compare) { return `${this.vm.tag} → ${this.vm.build.slice(0, 8)}`; }
    if (mode === RevisionMode.SincePrevious) { return $r('app.string.revision_since_last'); }
    if (mode === RevisionMode.Previous) { return $r('app.string.revision_last_build', this.vm.previous.slice(0, 8)); }
    if (mode === RevisionMode.Build) { return $r('app.string.revision_build', this.vm.build.slice(0, 8)); }
    return $r('app.string.revision_release', this.vm.tag);
  }

  private modes(): SelectOption[] {
    return this.vm.modes().map((mode: RevisionMode): SelectOption => {
      const option: SelectOption = { value: this.modeLabel(mode) };
      return option;
    });
  }

  private selectMode(index: number): void {
    const modes: RevisionMode[] = this.vm.modes();
    if (Number.isInteger(index) && index >= 0 && index < modes.length && this.vm.mode !== modes[index]) {
      this.sync(this.vm.choose(modes[index]));
    }
  }

  private summary(): ResourceStr {
    if (this.vm.stage !== RevisionStage.Commits) {
      return `${this.vm.selected?.sha.slice(0, 8) ?? ''} · ${this.vm.selected?.title ?? ''}`;
    }
    const count: string = this.vm.isComparison() ? `${this.vm.commits.length} / ${this.vm.total}` :
      String(this.vm.commits.length);
    const range: string = this.vm.mode === RevisionMode.SincePrevious
      ? ` · ${this.vm.previous.slice(0, 8)} → ${this.vm.build.slice(0, 8)}` : '';
    return $r('app.string.revision_count', count + range);
  }

  private statusLabel(code: RevisionMessage): ResourceStr {
    switch (code) {
      case RevisionMessage.NoText: return $r('app.string.revision_no_text');
      case RevisionMessage.TextFailed: return $r('app.string.revision_text_failed');
      case RevisionMessage.Missing: return $r('app.string.revision_unavailable');
      case RevisionMessage.Cancelled: return $r('app.string.ui_update_cancelled');
      case RevisionMessage.Unavailable: return $r('app.string.revision_load_failed');
      case RevisionMessage.Invalid: return $r('app.string.revision_invalid');
      case RevisionMessage.RangeChanged: return $r('app.string.revision_range_changed');
      case RevisionMessage.Diverged: return $r('app.string.revision_diverged');
      case RevisionMessage.Behind: return $r('app.string.revision_behind');
      case RevisionMessage.Identical: return $r('app.string.revision_identical');
      case RevisionMessage.Limit: return $r('app.string.revision_limit');
      case RevisionMessage.OpenFailed: return $r('app.string.revision_open_failed');
      case RevisionMessage.RateLimited: return $r('app.string.ui_update_rate_limit');
      default: return '';
    }
  }

  private github(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context !== undefined) { this.vm.open(context as common.UIAbilityContext); }
  }

  @Builder
  revisionToolbar() {
    Row({ space: 8 }) {
      if (this.vm.stage !== RevisionStage.Commits) {
        AppBackButton({ onBack: (): void => this.back(), accessibilityLabel: $r('app.string.revision_parent') })
      }
      if (this.vm.modes().length > 1 && this.vm.stage === RevisionStage.Commits) {
        Select(this.modes())
          .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .selected(this.vm.modes().indexOf(this.vm.mode)).value(this.modeLabel(this.vm.mode)).layoutWeight(1)
          .hoverEffect(HoverEffect.Highlight)
          .onSelect((index: number): void => this.selectMode(index))
      } else {
        Text(this.vm.stage === RevisionStage.Commits ? this.modeLabel(this.vm.mode) : this.vm.directory || $r('app.string.revision_files'))
          .layoutWeight(1).fontSize(14).fontColor($r('app.color.text_primary'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Button('GitHub', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(13).height(44).enabled(!this.vm.busy && !this.vm.opening).onClick((): void => this.github())
    }.width('100%')
    Text(this.summary()).fontSize(13).fontColor($r('app.color.text_secondary'))
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    if (this.vm.notice !== RevisionMessage.None) {
      Text(this.statusLabel(this.vm.notice)).fontSize(13).fontColor($r('app.color.text_secondary'))
    } else if (!this.vm.busy && this.vm.message === RevisionMessage.None &&
      (this.vm.stage === RevisionStage.Commits ? this.vm.commits.length === 0 : this.vm.entries.length === 0)) {
      Text($r('app.string.revision_empty')).fontSize(13).fontColor($r('app.color.text_secondary'))
    }
  }

  @Builder
  commitList() {
    List({ space: 4 }) {
      LazyForEach(this.commits, (commit: RevisionCommit) => {
        ListItem() {
          RevisionCommitRow({ commit: commit,
            onChoose: (sha: string): void => { this.sync(this.vm.selectCommit(sha)); } })
        }
      }, (commit: RevisionCommit): string => commit.sha)
    }.width('100%').layoutWeight(1).cachedCount(4)
      .fadingEdge(true, UiSurface.scrollEdge(true))
  }

  @Builder
  directoryList() {
    List({ space: 4 }) {
      LazyForEach(this.entries, (entry: RevisionFolderItem) => {
        ListItem() {
          RevisionPathRow({ entry: entry, onChoose: (path: string): void => this.enter(path) })
            .reuseId(entry.file === undefined ? 'directory' : 'file')
        }
      }, (entry: RevisionFolderItem): string => `${this.vm.selected?.sha}:${entry.path}:${entry.count}`)
    }.width('100%').layoutWeight(1).cachedCount(4)
      .fadingEdge(true, UiSurface.scrollEdge(true))
  }

  private viewTitle(view: RevisionView): Resource {
    if (view === RevisionView.Before) { return $r('app.string.revision_before'); }
    if (view === RevisionView.After) { return $r('app.string.revision_after'); }
    if (view === RevisionView.Context) { return $r('app.string.revision_context'); }
    return $r('app.string.revision_patch');
  }

  private views(): SelectOption[] {
    const views: RevisionView[] = this.vm.source?.views ?? [];
    return views.map((view: RevisionView): SelectOption => {
      const option: SelectOption = { value: this.viewTitle(view) };
      return option;
    });
  }

  private selectView(index: number): void {
    const views: RevisionView[] = this.vm.source?.views ?? [];
    if (!Number.isInteger(index) || index < 0 || index >= views.length || views[index] === this.vm.view) { return; }
    this.vm.changeView(views[index]);
    this.refreshSources();
  }

  @Builder
  textToolbar() {
    if (this.vm.source !== undefined) {
      Select(this.views())
        .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .selected(this.vm.source.views.indexOf(this.vm.view)).value(this.viewTitle(this.vm.view))
        .width('100%').height(44).hoverEffect(HoverEffect.Highlight)
        .onSelect((index: number): void => this.selectView(index))
      if (this.vm.source.views.includes(RevisionView.Before) && this.vm.source.views.includes(RevisionView.After) &&
        !this.vm.source.views.includes(RevisionView.Context)) {
        Text($r('app.string.revision_unaligned')).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
    } else if (this.vm.canReadText()) {
      if (this.vm.textMessage !== RevisionMessage.NoText) {
        Button($r('app.string.revision_load_text'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).enabled(!this.vm.busy && !this.vm.opening)
          .onClick((): void => { this.sync(this.vm.loadText()); })
      }
      if (this.vm.textMessage !== RevisionMessage.None) {
        Text(this.statusLabel(this.vm.textMessage)).fontSize(13).fontColor($r('app.color.text_secondary'))
      }
    }
  }

  @Builder
  patch() {
    Column({ space: 8 }) {
      if (this.vm.file !== undefined) {
        Text(this.vm.file.path).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .copyOption(CopyOptions.LocalDevice).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.vm.file.previous.length > 0) {
          Text($r('app.string.revision_previous', this.vm.file.previous))
            .fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2)
        }
        this.textToolbar()
        if (this.vm.lines.length > 0) {
          List({ scroller: this.lineScroller }) {
            LazyForEach(this.lines, (line: string, index: number) => {
              ListItem() {
                RevisionPatchLine({ line: line, view: this.vm.view,
                  limited: this.vm.view === RevisionView.Patch && index === 5000 })
              }
            }, (_line: string, index: number): string => `${this.vm.selected?.sha}:${this.vm.file?.path}:${this.vm.view}:${index}`)
          }.width('100%').layoutWeight(1).cachedCount(10)
            .fadingEdge(true, UiSurface.scrollEdge(true))
        } else if (this.vm.view !== RevisionView.Patch) {
          Text($r('app.string.revision_empty_file')).fontSize(14).fontColor($r('app.color.text_secondary'))
        } else {
          Text(this.vm.file.clipped ? $r('app.string.revision_limit') : $r('app.string.revision_no_diff'))
            .fontSize(14).fontColor($r('app.color.text_secondary'))
        }
      } else {
        Text($r('app.string.revision_pick')).fontSize(14).fontColor($r('app.color.text_secondary'))
      }
    }.height('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  actions() {
    if (this.vm.message !== RevisionMessage.None) {
      Text(this.statusLabel(this.vm.message)).fontSize(13).fontColor($r('app.color.danger_text'))
    }
    if (this.vm.busy) {
      Row({ space: 8 }) {
        LoadingProgress().height(22).width(22)
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).onClick((): void => { this.vm.cancel(); })
      }
    } else if (this.vm.more && (this.wide || this.vm.stage !== RevisionStage.Patch)) {
      Button(this.vm.message !== RevisionMessage.None ? $r('app.string.common_retry') :
        this.vm.stage === RevisionStage.Commits ? $r('app.string.revision_more_commits') :
          $r('app.string.revision_more_files'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(44).enabled(!this.vm.opening).onClick((): void => { this.sync(this.vm.next()); })
    }
  }

  build() {
    Column({ space: 10 }) {
      this.revisionToolbar()
      if (this.vm.stage === RevisionStage.Commits) {
        this.commitList()
      } else if (this.wide) {
        Row({ space: 14 }) {
          Column() { this.directoryList() }.width('38%').height('100%')
          Column() { this.patch() }.layoutWeight(1).height('100%')
        }.width('100%').layoutWeight(1)
      } else if (this.vm.stage === RevisionStage.Files) {
        this.directoryList()
      } else {
        Column() { this.patch() }.width('100%').layoutWeight(1)
      }
      this.actions()
    }.width('100%').height('100%').padding({ left: 16, right: 16, bottom: 20, top: 8 })
      .alignItems(HorizontalAlign.Start)
      .onAreaChange((_old: Area, area: Area): void => { this.wide = Number(area.width) >= 840; })
  }
}
