import { RevisionCommit, RevisionFile, RevisionFolderItem } from '../model/RevisionHistory';
import { RevisionView } from '../model/RevisionText';

@Reusable
@Component
export struct RevisionCommitRow {
  @Prop commit: RevisionCommit = new RevisionCommit();
  onChoose: (sha: string) => void = () => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.commit = params['commit'] as RevisionCommit;
    this.onChoose = params['onChoose'] as (sha: string) => void;
  }

  private choose(): void { this.onChoose(this.commit.sha); }

  build() {
    Column({ space: 5 }) {
      Text(this.commit.title).fontSize(15).fontColor($r('app.color.text_primary')).maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(`${this.commit.sha.slice(0, 8)}  ·  ${this.commit.author}  ·  ${this.commit.date}`)
        .fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2)
    }
    .alignItems(HorizontalAlign.Start).width('100%').padding(10)
    .borderRadius(8).hoverEffect(HoverEffect.Highlight).focusable(true)
    .onClick((): void => this.choose())
  }
}

@Reusable
@Component
export struct RevisionPathRow {
  @Prop entry: RevisionFolderItem = new RevisionFolderItem();
  onChoose: (path: string) => void = () => {};

  aboutToReuse(params: Record<string, ESObject>): void {
    this.entry = params['entry'] as RevisionFolderItem;
    this.onChoose = params['onChoose'] as (path: string) => void;
  }

  private choose(): void { this.onChoose(this.entry.path); }

  private status(file: RevisionFile): Resource {
    if (file.status === 'added') { return $r('app.string.revision_added'); }
    if (file.status === 'removed') { return $r('app.string.revision_removed'); }
    if (file.status === 'renamed') { return $r('app.string.revision_renamed'); }
    if (file.status === 'copied') { return $r('app.string.revision_copied'); }
    return $r('app.string.revision_changed');
  }

  build() {
    Row({ space: 8 }) {
      Text(this.entry.name).fontFamily('monospace').fontSize(14).layoutWeight(1)
        .fontColor(this.entry.file !== undefined ? $r('app.color.text_primary') : $r('app.color.app_primary_text'))
        .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.entry.file !== undefined) {
        Text(this.status(this.entry.file)).fontSize(12).fontColor($r('app.color.text_secondary'))
        Text(`+${this.entry.file.additions}`).fontSize(12).fontColor($r('app.color.success_text'))
        Text(`−${this.entry.file.deletions}`).fontSize(12).fontColor($r('app.color.danger_text'))
      } else {
        Text(`${this.entry.count}  ›`).fontSize(13).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').constraintSize({ minHeight: 44 }).padding(8)
      .borderRadius(8).focusable(true).hoverEffect(HoverEffect.Highlight)
      .onClick((): void => this.choose())
  }
}

@Reusable
@Component
export struct RevisionPatchLine {
  @Prop line: string = '';
  @Prop limited: boolean = false;
  @Prop view: RevisionView = RevisionView.Patch;

  aboutToReuse(params: Record<string, ESObject>): void {
    this.line = params['line'] as string;
    this.limited = params['limited'] === true;
    this.view = params['view'] as RevisionView;
  }

  private color(line: string): Resource {
    if (this.view === RevisionView.Before || this.view === RevisionView.After) { return $r('app.color.text_primary'); }
    if (line.startsWith('+')) { return $r('app.color.success_text'); }
    if (line.startsWith('-')) { return $r('app.color.danger_text'); }
    if (line.startsWith('@@')) { return $r('app.color.app_primary_text'); }
    return $r('app.color.text_primary');
  }

  build() {
    Text(this.limited ? $r('app.string.revision_limit') :
      (this.view === RevisionView.Patch && this.line.length > 2048 ? this.line.slice(0, 2048) + '…' : this.line || ' '))
      .fontSize(12).fontFamily('monospace').fontColor(this.color(this.line))
      .width('100%').padding({ left: 5, right: 5, top: 2, bottom: 2 })
      .copyOption(CopyOptions.LocalDevice)
  }
}
