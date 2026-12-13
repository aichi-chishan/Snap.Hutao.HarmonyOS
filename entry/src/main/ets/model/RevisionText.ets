import { RevisionFile, RevisionHistory } from './RevisionHistory';

export enum RevisionView { Patch, Context, Before, After }

/** Only two bounded snapshots of the currently selected file are retained. */
export class RevisionText {
  private static readonly MAX_LINES: number = 12000;
  private static readonly MAX_LINE: number = 8192;
  before: string[] = [];
  after: string[] = [];
  context: string[] = [];
  views: RevisionView[] = [RevisionView.Patch];

  static supported(file: RevisionFile, parent: string): boolean {
    if (!file.patch && !file.clipped) { return false; }
    if (file.status === 'added') { return true; }
    if (!RevisionHistory.sha(parent)) { return false; }
    if (file.status === 'renamed' || file.status === 'copied') { return !!file.previous; }
    return ['modified', 'changed', 'removed'].includes(file.status);
  }

  static parse(text: string): string[] | undefined {
    if (!text) { return []; }
    // Preserve indentation. Never render invisible direction changes, binary data or embedded controls as source.
    const normalized: string = text.replace(/\r\n/g, '\n');
    if (/[\x00-\x08\x0b-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(normalized)) { return undefined; }
    const lines: string[] = normalized.split('\n', RevisionText.MAX_LINES + 2);
    if (lines[lines.length - 1] === '') { lines.pop(); }
    if (lines.length > RevisionText.MAX_LINES || lines.some((line: string): boolean => line.length > RevisionText.MAX_LINE)) {
      return undefined;
    }
    return lines;
  }

  static from(file: RevisionFile, before: string[], after: string[]): RevisionText {
    const document: RevisionText = new RevisionText();
    document.before = before;
    document.after = after;
    if (file.status !== 'added' && file.status !== 'removed' && file.patch) {
      const expanded: string[] | undefined = new RevisionAlignment(before, after).expand(file.patch);
      if (expanded !== undefined) {
        document.context = expanded;
        document.views.push(RevisionView.Context);
      }
    }
    if (file.status !== 'removed') { document.views.push(RevisionView.After); }
    if (file.status !== 'added') { document.views.push(RevisionView.Before); }
    return document;
  }
}

/**
 * Walk the hunk ranges once and fill gaps with verified unchanged lines.
 * A clipped or inconsistent patch still allows the user to inspect the two original snapshots.
 */
class RevisionAlignment {
  private static readonly MAX_PATCH_LINES: number = 36000;
  private before: string[];
  private after: string[];
  private left: number = 0;
  private right: number = 0;
  private stopLeft: number = 0;
  private stopRight: number = 0;
  private output: string[] = [];

  constructor(before: string[], after: string[]) {
    this.before = before;
    this.after = after;
  }

  private fill(left: number, right: number): boolean {
    if (this.left !== this.stopLeft || this.right !== this.stopRight ||
      left < this.left || right < this.right || left > this.before.length || right > this.after.length ||
      left - this.left !== right - this.right) { return false; }
    while (this.left < left) {
      const value: string = this.before[this.left++];
      if (value !== this.after[this.right++]) { return false; }
      this.output.push(' ' + value);
    }
    return true;
  }

  private hunk(header: string): boolean {
    const match: RegExpExecArray | null = /^@@ -(\d{1,8})(?:,(\d{1,8}))? \+(\d{1,8})(?:,(\d{1,8}))? @@(?: |$)/.exec(header);
    if (match === null) { return false; }
    const oldCount: number = Number(match[2] ?? '1');
    const newCount: number = Number(match[4] ?? '1');
    const oldStart: number = Number(match[1]) - (oldCount === 0 ? 0 : 1);
    const newStart: number = Number(match[3]) - (newCount === 0 ? 0 : 1);
    if (!this.fill(oldStart, newStart)) { return false; }
    this.stopLeft = oldStart + oldCount;
    this.stopRight = newStart + newCount;
    return this.stopLeft <= this.before.length && this.stopRight <= this.after.length;
  }

  expand(patch: string): string[] | undefined {
    const rows: string[] = patch.split('\n', RevisionAlignment.MAX_PATCH_LINES + 1);
    if (rows.length > RevisionAlignment.MAX_PATCH_LINES || !rows[0].startsWith('@@ ')) { return undefined; }
    for (const row of rows) {
      if (row.startsWith('@@ ')) {
        if (!this.hunk(row)) { return undefined; }
        continue;
      }
      if (row === '\\ No newline at end of file') { this.output.push(row); continue; }
      const kind: string = row.charAt(0);
      if (kind !== ' ' && kind !== '-' && kind !== '+') { return undefined; }
      const body: string = row.slice(1);
      if (kind !== '+' && (this.left >= this.stopLeft || this.before[this.left++] !== body)) { return undefined; }
      if (kind !== '-' && (this.right >= this.stopRight || this.after[this.right++] !== body)) { return undefined; }
      this.output.push(row);
    }
    return this.fill(this.before.length, this.after.length) ? this.output : undefined;
  }
}
