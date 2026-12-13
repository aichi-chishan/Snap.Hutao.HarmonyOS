import { AppUpdatePolicy } from './AppUpdate';

export enum RevisionMode { Compare, Build, Release, SincePrevious, Previous }
export enum RevisionMessage {
  None, Missing, Cancelled, Unavailable, Invalid, RangeChanged, Diverged, Behind, Identical, Limit, OpenFailed, RateLimited,
  NoText, TextFailed
}
export enum RevisionStage { Commits, Files, Patch }

export class RevisionCommit {
  sha: string = '';
  title: string = '';
  author: string = '';
  date: string = '';
}

export class RevisionFile {
  path: string = '';
  previous: string = '';
  status: string = '';
  additions: number = 0;
  deletions: number = 0;
  patch: string = '';
  clipped: boolean = false;
}

export class RevisionFolderItem {
  path: string = '';
  name: string = '';
  count: number = 0;
  file: RevisionFile | undefined = undefined;
}

export class RevisionCommitPage {
  rows: RevisionCommit[] = [];
  more: boolean = false;
  total: number = 0;
  relation: string = '';
  baseSha: string = '';
}

export class RevisionFilePage {
  parentSha: string = '';
  rows: RevisionFile[] = [];
  more: boolean = false;
  clipped: boolean = false;
}

/** Links are reconstructed from the fixed project, checked refs and individually encoded path segments. */
export class RevisionHistory {
  static readonly API: string = `https://api.github.com/repos/${AppUpdatePolicy.REPOSITORY}`;
  static readonly WEB: string = `https://github.com/${AppUpdatePolicy.REPOSITORY}`;
  static readonly PAGE_SIZE: number = 30;
  static readonly COMPARE_SIZE: number = 100;
  static readonly FILE_PAGE_SIZE: number = 100;
  static readonly MAX_PAGES: number = 30;
  static readonly MAX_PATCH: number = 256 * 1024;
  static readonly PATCH_BUDGET: number = 1024 * 1024;
  static readonly MAX_SOURCE_BYTES: number = 256 * 1024;

  static sha(value: string): boolean { return /^[a-f0-9]{40}$/.test(value); }
  static ref(value: string): boolean {
    return RevisionHistory.sha(value) || AppUpdatePolicy.parseVersion(value) !== undefined;
  }

  static commitUrl(head: string, base: string, page: number): string {
    if (!RevisionHistory.ref(head) || !RevisionHistory.page(page)) { return ''; }
    if (!base) {
      return `${RevisionHistory.API}/commits?sha=${encodeURIComponent(head)}&per_page=${RevisionHistory.PAGE_SIZE}&page=${page}`;
    }
    if (!RevisionHistory.ref(base)) { return ''; }
    return `${RevisionHistory.API}/compare/${encodeURIComponent(base)}...${encodeURIComponent(head)}` +
      `?per_page=${RevisionHistory.COMPARE_SIZE}&page=${page}`;
  }

  static filesUrl(sha: string, page: number): string {
    return RevisionHistory.sha(sha) && RevisionHistory.page(page)
      ? `${RevisionHistory.API}/commits/${sha}?per_page=${RevisionHistory.FILE_PAGE_SIZE}&page=${page}` : '';
  }

  static contentUrl(sha: string, path: string): string {
    if (!RevisionHistory.sha(sha)) { return ''; }
    try {
      const encoded: string = RevisionHistory.filePath(path).split('/')
        .map((part: string): string => encodeURIComponent(part)).join('/');
      return `${RevisionHistory.API}/contents/${encoded}?ref=${sha}`;
    } catch (_) { return ''; }
  }

  static webUrl(head: string, base: string, sha: string): string {
    if (sha) { return RevisionHistory.sha(sha) ? `${RevisionHistory.WEB}/commit/${sha}` : ''; }
    if (!RevisionHistory.ref(head)) { return ''; }
    if (!base) { return `${RevisionHistory.WEB}/commits/${encodeURIComponent(head)}`; }
    return RevisionHistory.ref(base)
      ? `${RevisionHistory.WEB}/compare/${encodeURIComponent(base)}...${encodeURIComponent(head)}` : '';
  }

  private static page(n: number): boolean {
    return Number.isSafeInteger(n) && n >= 1 && n <= RevisionHistory.MAX_PAGES;
  }

  private static record(value: Object | undefined): Record<string, Object> {
    if (!value || typeof value !== 'object' || Array.isArray(value)) { throw new Error('Invalid history object'); }
    return value as Record<string, Object>;
  }

  private static line(value: Object | undefined, limit: number): string {
    return typeof value === 'string' ? value.split('\n', 1)[0].slice(0, limit).replace(/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g, '').trim() : '';
  }

  private static count(value: Object | undefined): number {
    if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 0) { throw new Error('Invalid count'); }
    return value;
  }

  private static identity(value: Object | undefined): string {
    if (typeof value !== 'string' || !RevisionHistory.sha(value)) { throw new Error('Invalid commit'); }
    return value;
  }

  static commits(text: string, comparison: boolean, page: number): RevisionCommitPage {
    const result: RevisionCommitPage = new RevisionCommitPage();
    const data: Object = JSON.parse(text) as Object;
    let rows: Object = data;
    if (comparison) {
      const response: Record<string, Object> = RevisionHistory.record(data);
      result.total = RevisionHistory.count(response['total_commits']);
      result.baseSha = RevisionHistory.identity(RevisionHistory.record(response['base_commit'])['sha']);
      result.relation = RevisionHistory.line(response['status'], 16);
      if (!['ahead', 'behind', 'diverged', 'identical'].includes(result.relation)) { throw new Error('Invalid comparison'); }
      rows = response['commits'];
    }
    const limit: number = comparison ? RevisionHistory.COMPARE_SIZE : RevisionHistory.PAGE_SIZE;
    if (!RevisionHistory.page(page) || !Array.isArray(rows) || rows.length > limit) { throw new Error('Invalid commit page'); }
    const date: Date = new Date(0);
    for (const value of rows as Object[]) {
      const row: Record<string, Object> = RevisionHistory.record(value);
      const commit: Record<string, Object> = RevisionHistory.record(row['commit']);
      const author: Record<string, Object> = RevisionHistory.record(commit['author']);
      const item: RevisionCommit = new RevisionCommit();
      item.sha = RevisionHistory.identity(row['sha']);
      item.title = RevisionHistory.line(commit['message'], 240) || item.sha.slice(0, 8);
      item.author = RevisionHistory.line(author['name'], 80);
      const timestamp: number = Date.parse(RevisionHistory.line(author['date'], 48));
      if (Number.isFinite(timestamp)) { date.setTime(timestamp); item.date = date.toLocaleDateString(); }
      result.rows.push(item);
    }
    if (comparison) {
      const remaining: number = Math.max(0, result.total - (page - 1) * limit);
      if (result.rows.length !== Math.min(remaining, limit)) { throw new Error('Incomplete comparison'); }
      result.rows.reverse();
      result.more = page * limit < result.total;
    } else { result.more = result.rows.length === limit; }
    return result;
  }

  private static filePath(value: Object | undefined): string {
    if (typeof value !== 'string' || !value || value.length > 1024 ||
      /[\\\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(value) ||
      value.split('/').some((part: string): boolean => !part || part === '.' || part === '..')) {
      throw new Error('Invalid file name');
    }
    return value;
  }

  static files(text: string, sha: string, budget: number): RevisionFilePage {
    const result: RevisionFilePage = new RevisionFilePage();
    const response: Record<string, Object> = RevisionHistory.record(JSON.parse(text) as Object);
    const rows: Object = response['files'];
    if (RevisionHistory.identity(response['sha']) !== sha || !Array.isArray(rows) || rows.length > RevisionHistory.FILE_PAGE_SIZE) {
      throw new Error('Unexpected file list');
    }
    const parents: Object = response['parents'];
    if (parents !== undefined) {
      if (!Array.isArray(parents)) { throw new Error('Invalid parents'); }
      if (parents.length > 0) {
        result.parentSha = RevisionHistory.identity(RevisionHistory.record((parents as Object[])[0])['sha']);
        if (result.parentSha === sha) { throw new Error('Invalid parent commit'); }
      }
    }
    for (const value of rows as Object[]) {
      const row: Record<string, Object> = RevisionHistory.record(value);
      const file: RevisionFile = new RevisionFile();
      file.path = RevisionHistory.filePath(row['filename']);
      file.status = RevisionHistory.line(row['status'], 16);
      if (row['previous_filename'] !== undefined) { file.previous = RevisionHistory.filePath(row['previous_filename']); }
      file.additions = RevisionHistory.count(row['additions']);
      file.deletions = RevisionHistory.count(row['deletions']);
      const patch: Object = row['patch'];
      if (typeof patch === 'string') {
        if (patch.length > RevisionHistory.MAX_PATCH || patch.length > budget) {
          file.clipped = true;
          result.clipped = true;
        } else {
          file.patch = patch.replace(/[\x00-\x08\x0b-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g, '');
          budget -= patch.length;
        }
      }
      result.rows.push(file);
    }
    result.more = result.rows.length === RevisionHistory.FILE_PAGE_SIZE;
    return result;
  }

  static children(files: RevisionFile[], directory: string): RevisionFolderItem[] {
    const items: Map<string, RevisionFolderItem> = new Map<string, RevisionFolderItem>();
    for (const file of files) {
      if (!file.path.startsWith(directory)) { continue; }
      const rest: string = file.path.slice(directory.length);
      const slash: number = rest.indexOf('/');
      const name: string = slash < 0 ? rest : rest.slice(0, slash + 1);
      let row: RevisionFolderItem | undefined = items.get(name);
      if (row === undefined) {
        row = new RevisionFolderItem();
        row.name = name;
        row.path = directory + name;
        if (slash < 0) { row.file = file; }
        items.set(name, row);
      }
      row.count++;
    }
    return Array.from(items.values()).sort((a: RevisionFolderItem, b: RevisionFolderItem): number =>
      Number(a.file !== undefined) - Number(b.file !== undefined) || a.name.localeCompare(b.name));
  }
}
