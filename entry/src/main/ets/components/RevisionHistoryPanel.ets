import { common } from '@kit.AbilityKit';
import { AppButtonModifier, SelectMaterialModifier } from '../common/UiSurface';
import { RevisionCommit, RevisionFolderItem, RevisionMode, RevisionStage } from '../model/RevisionHistory';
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
  private lines: SimpleDataSource<string> = new SimpleDataSource<string>([]);

  aboutToAppear(): void { this.attached = true; this.loadTag(); }
  aboutToDisappear(): void { this.attached = false; this.display++; this.vm.detach(); }

  private loadTag(): void {
    if (this.attached) { this.sync(this.vm.activate(this.tag)); }
  }

  private refreshSources(): void {
    this.commits.notifyDataReload(this.vm.commits);
    this.entries.notifyDataReload(this.vm.entries);
    const patch: string = this.vm.file?.patch ?? '';
    this.lines.notifyDataReload(patch.length > 0 ? patch.split('\n', 5001) : []);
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

  private modes(): SelectOption[] {
    const options: SelectOption[] = [
      { value: `从 ${this.vm.tag} 到构建 ${this.vm.build.slice(0, 8)}` },
      { value: `当前构建 · ${this.vm.build.slice(0, 8)}` },
      { value: `发布版 · ${this.vm.tag}` }
    ];
    return options;
  }

  private summary(): string {
    if (this.vm.stage !== RevisionStage.Commits) {
      return `${this.vm.selected?.sha.slice(0, 8) ?? ''} · ${this.vm.selected?.title ?? ''}`;
    }
    return this.vm.mode === RevisionMode.Compare ? `已显示 ${this.vm.commits.length} / ${this.vm.total} 个提交` :
      `已显示 ${this.vm.commits.length} 个提交`;
  }

  private github(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context !== undefined) { this.vm.open(context as common.UIAbilityContext); }
  }

  @Builder
  revisionToolbar() {
    Row({ space: 8 }) {
      if (this.vm.stage !== RevisionStage.Commits) {
        AppBackButton({ onBack: (): void => this.back(), accessibilityLabel: '返回上一级' })
      }
      if (this.vm.build.length > 0 && this.vm.stage === RevisionStage.Commits) {
        Select(this.modes())
          .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .selected(this.vm.mode).value(this.modes()[this.vm.mode].value).layoutWeight(1)
          .hoverEffect(HoverEffect.Highlight)
          .onSelect((index: number): void => {
            if (index !== this.vm.mode && index >= 0 && index <= 2) { this.sync(this.vm.choose(index as RevisionMode)); }
          })
      } else {
        Text(this.vm.stage === RevisionStage.Commits ? this.tag : this.vm.directory || '变更文件')
          .layoutWeight(1).fontSize(14).fontColor($r('app.color.text_primary'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Button('GitHub', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(13).height(44).enabled(!this.vm.busy && !this.vm.opening).onClick((): void => this.github())
    }.width('100%')
    Text(this.summary()).fontSize(13).fontColor($r('app.color.text_secondary'))
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    if (this.vm.notice.length > 0) {
      Text(this.vm.notice).fontSize(13).fontColor($r('app.color.text_secondary'))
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
  }

  @Builder
  patch() {
    Column({ space: 8 }) {
      if (this.vm.file !== undefined) {
        Text(this.vm.file.path).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .copyOption(CopyOptions.LocalDevice).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.vm.file.previous.length > 0) {
          Text(`原路径 · ${this.vm.file.previous}`).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2)
        }
        if (this.vm.file.patch.length > 0) {
          List() {
            LazyForEach(this.lines, (line: string, index: number) => {
              ListItem() {
                RevisionPatchLine({ line: line, limited: index === 5000 })
              }
            }, (_line: string, index: number): string => `${this.vm.selected?.sha}:${this.vm.file?.path}:${index}`)
          }.width('100%').layoutWeight(1).cachedCount(10)
        } else {
          Text(this.vm.file.clipped ? '补丁过大，可在 GitHub 查看完整提交' :
            '没有可预览的文本差异。二进制文件、仅重命名或 GitHub 未提供补丁时会出现此情况。')
            .fontSize(14).fontColor($r('app.color.text_secondary'))
        }
      } else {
        Text('选择一个文件查看差异').fontSize(14).fontColor($r('app.color.text_secondary'))
      }
    }.height('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  actions() {
    if (this.vm.message.length > 0) {
      Text(this.vm.message).fontSize(13).fontColor($r('app.color.danger'))
    }
    if (this.vm.busy) {
      Row({ space: 8 }) {
        LoadingProgress().height(22).width(22)
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).onClick((): void => { this.vm.cancel(); })
      }
    } else if (this.vm.more && (this.wide || this.vm.stage !== RevisionStage.Patch)) {
      Button(this.vm.message.length > 0 ? $r('app.string.common_retry') :
        this.vm.stage === RevisionStage.Commits ? '加载更多提交' : '加载更多文件', { type: ButtonType.Normal })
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
