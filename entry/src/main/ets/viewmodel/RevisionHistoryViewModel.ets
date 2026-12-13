import { common } from '@kit.AbilityKit';
import { AppUpdatePolicy } from '../model/AppUpdate';
import { RevisionCommit, RevisionCommitPage, RevisionFile, RevisionFilePage, RevisionFolderItem,
  RevisionHistory, RevisionMessage, RevisionMode, RevisionStage } from '../model/RevisionHistory';
import { RevisionText, RevisionView } from '../model/RevisionText';
import { RevisionHistoryRequest, RevisionHistoryService, RevisionTextRequest } from '../service/RevisionHistoryService';

@Observed
export class RevisionHistoryViewModel {
  tag: string = '';
  build: string = '';
  previous: string = '';
  mode: RevisionMode = RevisionMode.Release;
  stage: RevisionStage = RevisionStage.Commits;
  commits: RevisionCommit[] = [];
  entries: RevisionFolderItem[] = [];
  selected: RevisionCommit | undefined = undefined;
  file: RevisionFile | undefined = undefined;
  source: RevisionText | undefined = undefined;
  view: RevisionView = RevisionView.Patch;
  lines: string[] = [];
  textMessage: RevisionMessage = RevisionMessage.None;
  private parentSha: string = '';
  private patchRows: string[] = [];
  private textRequest: RevisionTextRequest | undefined = undefined;
  directory: string = '';
  busy: boolean = false;
  opening: boolean = false;
  message: RevisionMessage = RevisionMessage.None;
  notice: RevisionMessage = RevisionMessage.None;
  more: boolean = false;
  total: number = 0;
  private files: RevisionFile[] = [];
  private baseSha: string = '';
  private nextCommitPage: number = 1;
  private nextFilePage: number = 1;
  private moreCommits: boolean = false;
  private commitNotice: RevisionMessage = RevisionMessage.None;
  private budget: number = RevisionHistory.PATCH_BUDGET;
  private sequence: number = 0;
  private attached: boolean = false;
  private request: RevisionHistoryRequest | undefined = undefined;

  async activate(tag: string): Promise<void> {
    this.detach();
    this.commits = [];
    this.moreCommits = false;
    this.commitNotice = RevisionMessage.None;
    this.returnToCommits();
    this.tag = '';
    this.build = '';
    this.previous = '';
    this.total = 0;
    if (tag && AppUpdatePolicy.parseVersion(tag) === undefined) { this.message = RevisionMessage.Missing; return; }
    this.attached = true;
    this.tag = tag;
    this.mode = RevisionMode.Release;
    this.nextCommitPage = 1;
    this.moreCommits = true;
    this.more = true;
    this.baseSha = '';
    this.message = RevisionMessage.None;
    this.busy = true;
    const sequence: number = this.sequence;
    const revision: string = await RevisionHistoryService.currentBuild();
    if (!this.current(sequence)) { return; }
    this.build = revision;
    this.previous = RevisionHistoryService.previousBuild(revision);
    const available: RevisionMode[] = this.modes();
    if (available.length === 0) {
      this.busy = false;
      this.more = false;
      this.message = RevisionMessage.Missing;
      return;
    }
    await this.choose(available[0]);
  }

  detach(): void { this.attached = false; this.cancel(); }

  cancel(): void {
    this.sequence++;
    this.request?.cancel();
    this.request = undefined;
    if (this.textRequest !== undefined) {
      this.textRequest.cancel();
      this.textRequest = undefined;
      if (this.attached) { this.textMessage = RevisionMessage.Cancelled; }
    } else if (this.busy && this.attached) { this.message = RevisionMessage.Cancelled; }
    this.busy = false;
    this.opening = false;
  }

  private current(sequence: number): boolean { return this.attached && sequence === this.sequence; }
  isComparison(): boolean { return this.mode === RevisionMode.Compare || this.mode === RevisionMode.SincePrevious; }

  modes(): RevisionMode[] {
    const available: RevisionMode[] = [];
    if (this.tag && this.build) { available.push(RevisionMode.Compare); }
    if (this.build && this.previous) { available.push(RevisionMode.SincePrevious); }
    if (this.build) { available.push(RevisionMode.Build); }
    if (this.previous) { available.push(RevisionMode.Previous); }
    if (this.tag) { available.push(RevisionMode.Release); }
    return available;
  }

  private head(): string {
    if (this.mode === RevisionMode.Release) { return this.tag; }
    return this.mode === RevisionMode.Previous ? this.previous : this.build;
  }

  private base(): string {
    if (this.mode === RevisionMode.Compare) { return this.tag; }
    return this.mode === RevisionMode.SincePrevious ? this.previous : '';
  }

  async choose(mode: RevisionMode): Promise<void> {
    if (!this.attached || !this.modes().includes(mode)) { return; }
    this.cancel();
    this.mode = mode;
    this.commits = [];
    this.total = 0;
    this.baseSha = '';
    this.nextCommitPage = 1;
    this.moreCommits = true;
    this.commitNotice = RevisionMessage.None;
    this.returnToCommits();
    await this.next();
  }

  async selectCommit(sha: string): Promise<void> {
    if (!this.attached || this.stage !== RevisionStage.Commits) { return; }
    const commit: RevisionCommit | undefined = this.commits.find((row: RevisionCommit): boolean => row.sha === sha);
    if (commit === undefined) { return; }
    this.cancel();
    this.stage = RevisionStage.Files;
    this.selected = commit;
    this.parentSha = '';
    this.files = [];
    this.directory = '';
    this.entries = [];
    this.nextFilePage = 1;
    this.more = true;
    this.message = RevisionMessage.None;
    this.notice = RevisionMessage.None;
    this.budget = RevisionHistory.PATCH_BUDGET;
    await this.next();
  }

  private returnToCommits(): void {
    this.stage = RevisionStage.Commits;
    this.selected = undefined;
    this.resetFile();
    this.parentSha = '';
    this.files = [];
    this.entries = [];
    this.directory = '';
    this.more = this.moreCommits;
    this.message = RevisionMessage.None;
    this.notice = this.commitNotice;
  }

  async next(): Promise<void> {
    if (!this.attached || this.busy || this.opening || !this.more) { return; }
    const sequence: number = ++this.sequence;
    const request: RevisionHistoryRequest = new RevisionHistoryRequest();
    this.request = request;
    this.busy = true;
    this.message = RevisionMessage.None;
    try {
      if (this.selected !== undefined) {
        const result: RevisionFilePage | undefined = await request.files(this.selected.sha, this.nextFilePage, this.budget);
        if (!this.current(sequence)) { return; }
        if (result === undefined) { this.message = request.message; return; }
        this.appendFiles(result);
      } else {
        const result: RevisionCommitPage | undefined = await request.commits(this.head(), this.base(), this.nextCommitPage);
        if (!this.current(sequence)) { return; }
        if (result === undefined) { this.message = request.message; return; }
        this.appendCommits(result);
      }
    } catch (_) {
      if (this.current(sequence)) { this.message = RevisionMessage.Unavailable; }
    } finally {
      if (this.current(sequence)) { this.request = undefined; this.busy = false; }
    }
  }

  private appendCommits(result: RevisionCommitPage): void {
    if (this.baseSha && (this.baseSha !== result.baseSha || this.total !== result.total)) {
      this.message = RevisionMessage.RangeChanged;
      return;
    }
    this.baseSha = result.baseSha;
    this.total = result.total;
    const seen: Set<string> = new Set<string>(this.commits.map((row: RevisionCommit): string => row.sha));
    const unique: RevisionCommit[] = [];
    for (const row of result.rows) {
      if (!seen.has(row.sha)) { unique.push(row); seen.add(row.sha); }
    }
    this.commits = this.isComparison() ? unique.concat(this.commits) : this.commits.concat(unique);
    this.nextCommitPage++;
    this.moreCommits = result.more && this.nextCommitPage <= RevisionHistory.MAX_PAGES;
    this.more = this.moreCommits;
    this.commitNotice = result.relation === 'diverged' ? RevisionMessage.Diverged :
      result.relation === 'behind' ? RevisionMessage.Behind :
      result.relation === 'identical' ? RevisionMessage.Identical : RevisionMessage.None;
    if (result.more && !this.more) { this.commitNotice = RevisionMessage.Limit; }
    this.notice = this.commitNotice;
  }

  private appendFiles(result: RevisionFilePage): void {
    if (this.nextFilePage > 1 && this.parentSha !== result.parentSha) {
      this.message = RevisionMessage.RangeChanged;
      return;
    }
    this.parentSha = result.parentSha;
    const seen: Set<string> = new Set<string>(this.files.map((f: RevisionFile): string => f.path));
    const unique: RevisionFile[] = [];
    for (const file of result.rows) {
      if (seen.has(file.path)) { continue; }
      seen.add(file.path);
      unique.push(file);
      this.budget -= file.patch.length;
    }
    this.files = this.files.concat(unique);
    this.entries = RevisionHistory.children(this.files, this.directory);
    this.nextFilePage++;
    this.more = result.more && this.nextFilePage <= RevisionHistory.MAX_PAGES;
    if (result.clipped || (result.more && !this.more)) { this.notice = RevisionMessage.Limit; }
  }

  canReadText(): boolean {
    return this.file !== undefined && RevisionText.supported(this.file, this.parentSha);
  }

  private resetFile(): void {
    this.file = undefined;
    this.source = undefined;
    this.textMessage = RevisionMessage.None;
    this.view = RevisionView.Patch;
    this.patchRows = [];
    this.lines = this.patchRows;
  }

  changeView(view: RevisionView): void {
    if (!this.attached || this.source === undefined || !this.source.views.includes(view)) { return; }
    this.view = view;
    if (view === RevisionView.Context) { this.lines = this.source.context; }
    else if (view === RevisionView.Before) { this.lines = this.source.before; }
    else if (view === RevisionView.After) { this.lines = this.source.after; }
    else { this.lines = this.patchRows; }
  }

  async loadText(): Promise<void> {
    if (!this.attached || this.busy || this.opening || this.stage !== RevisionStage.Patch ||
      this.file === undefined || this.selected === undefined || this.source !== undefined || !this.canReadText()) { return; }
    const sequence: number = ++this.sequence;
    const request: RevisionTextRequest = new RevisionTextRequest();
    this.textRequest = request;
    this.textMessage = RevisionMessage.None;
    this.busy = true;
    try {
      const source: RevisionText | undefined = await request.load(this.selected.sha, this.parentSha, this.file);
      if (!this.current(sequence)) { return; }
      if (source === undefined) { this.textMessage = request.message; return; }
      this.source = source;
      this.changeView(source.views[1]);
    } catch (_) {
      if (this.current(sequence)) { this.textMessage = RevisionMessage.TextFailed; }
    } finally {
      if (this.current(sequence)) { this.textRequest = undefined; this.busy = false; }
    }
  }

  enter(path: string): void {
    if (!this.attached || this.opening || (this.busy && this.textRequest === undefined) ||
      this.stage === RevisionStage.Commits) { return; }
    const entry: RevisionFolderItem | undefined = this.entries.find((row: RevisionFolderItem): boolean => row.path === path);
    if (entry === undefined || this.file?.path === path) { return; }
    this.cancel();
    this.resetFile();
    if (entry.file !== undefined) {
      this.file = entry.file;
      this.patchRows = entry.file.patch ? entry.file.patch.split('\n', 5001) : [];
      this.lines = this.patchRows;
      this.stage = RevisionStage.Patch;
    } else {
      this.stage = RevisionStage.Files;
      this.directory = entry.path;
      this.entries = RevisionHistory.children(this.files, this.directory);
    }
  }

  back(): void {
    if (!this.attached || this.stage === RevisionStage.Commits) { return; }
    this.cancel();
    this.message = RevisionMessage.None;
    if (this.stage === RevisionStage.Patch) {
      this.resetFile();
      this.stage = RevisionStage.Files;
    } else if (this.directory.length > 0) {
      const parent: string = this.directory.slice(0, -1);
      this.directory = parent.slice(0, parent.lastIndexOf('/') + 1);
      this.entries = RevisionHistory.children(this.files, this.directory);
    } else { this.returnToCommits(); }
  }

  async open(context: common.UIAbilityContext): Promise<void> {
    if (!this.attached || this.opening || this.busy) { return; }
    const sequence: number = this.sequence;
    this.opening = true;
    try {
      await RevisionHistoryService.open(context, this.head(), this.base(), this.selected?.sha ?? '');
    } catch (_) {
      if (this.current(sequence)) { this.message = RevisionMessage.OpenFailed; }
    } finally { if (this.current(sequence)) { this.opening = false; } }
  }
}
