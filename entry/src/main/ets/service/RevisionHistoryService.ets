import { common } from '@kit.AbilityKit';
import { http } from '@kit.NetworkKit';
import { AppContextProvider } from '../common/AppContext';
import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { RevisionCommitPage, RevisionFilePage, RevisionHistory, RevisionMessage } from '../model/RevisionHistory';

/** One cancellable public GitHub request. Never use the game client, cookies or a response-supplied URL. */
export class RevisionHistoryRequest {
  private handle: http.HttpRequest | undefined = undefined;
  private cancelled: boolean = false;
  private started: boolean = false;
  message: RevisionMessage = RevisionMessage.None;

  cancel(): void {
    this.cancelled = true;
    const handle: http.HttpRequest | undefined = this.handle;
    this.handle = undefined;
    if (handle !== undefined) { try { handle.destroy(); } catch (_) {} }
  }

  async commits(head: string, base: string, page: number): Promise<RevisionCommitPage | undefined> {
    const text: string = await this.get(RevisionHistory.commitUrl(head, base, page));
    if (!text || this.cancelled) { return undefined; }
    try {
      const result: RevisionCommitPage = RevisionHistory.commits(text, base.length > 0, page);
      if (RevisionHistory.sha(base) && base !== result.baseSha) { throw new Error('Unexpected comparison'); }
      return result;
    } catch (_) { this.message = RevisionMessage.Invalid; return undefined; }
  }

  async files(sha: string, page: number, budget: number): Promise<RevisionFilePage | undefined> {
    const text: string = await this.get(RevisionHistory.filesUrl(sha, page));
    if (!text || this.cancelled) { return undefined; }
    try { return RevisionHistory.files(text, sha, budget); }
    catch (_) { this.message = RevisionMessage.Invalid; return undefined; }
  }

  private async get(url: string): Promise<string> {
    if (this.cancelled || this.started) { return ''; }
    this.started = true;
    if (!url) { this.message = RevisionMessage.Missing; return ''; }
    try {
      const handle: http.HttpRequest = http.createHttp();
      this.handle = handle;
      const response: http.HttpResponse = await handle.request(url, {
        method: http.RequestMethod.GET,
        header: { 'Accept': 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28', 'User-Agent': 'Snap.Hutao.HarmonyOS' },
        connectTimeout: 15000, readTimeout: 15000, expectDataType: http.HttpDataType.STRING,
        maxLimit: 6 * 1024 * 1024, maxRedirects: 0, usingCache: false
      });
      if (this.cancelled) { return ''; }
      if (response.responseCode === 403 || response.responseCode === 429) {
        this.message = RevisionMessage.RateLimited;
      } else if (response.responseCode === 404) {
        this.message = RevisionMessage.Missing;
      } else if (response.responseCode === 200 && typeof response.result === 'string' && response.result.length > 0) {
        return response.result;
      } else { this.message = RevisionMessage.Invalid; }
    } catch (_) {
      if (!this.cancelled) { this.message = RevisionMessage.Unavailable; }
    } finally {
      const active: http.HttpRequest | undefined = this.handle;
      this.handle = undefined;
      if (active !== undefined) { try { active.destroy(); } catch (_) {} }
    }
    return '';
  }
}

export class RevisionHistoryService {
  private static readonly RANGE_KEY: string = 'app.update.launched_builds_v1';
  private static launch: Promise<string> | undefined = undefined;

  // Store the pair together. Relaunching the same binary preserves the previous distinct build.
  static observeLaunch(): void {
    if (RevisionHistoryService.launch === undefined) {
      RevisionHistoryService.launch = RevisionHistoryService.recordLaunch();
    }
  }

  static currentBuild(): Promise<string> {
    return RevisionHistoryService.launch ?? RevisionHistoryService.buildRevision();
  }

  private static savedRange(): string[] {
    try {
      const value: string = PreferencesStore.getString(RevisionHistoryService.RANGE_KEY, '');
      const pair: string[] = value.split(':');
      if (pair.length === 2 && RevisionHistory.sha(pair[0]) &&
        (!pair[1] || (RevisionHistory.sha(pair[1]) && pair[1] !== pair[0]))) { return pair; }
    } catch (_) {}
    return ['', ''];
  }

  private static async recordLaunch(): Promise<string> {
    const build: string = await RevisionHistoryService.buildRevision();
    if (!build) { return ''; }
    const previous: string = RevisionHistoryService.savedRange()[0];
    if (previous !== build) {
      try { PreferencesStore.setString(RevisionHistoryService.RANGE_KEY, build + ':' + previous); }
      catch (_) { /* An unavailable preference store cannot block update checks. */ }
    }
    return build;
  }

  static previousBuild(build: string): string {
    const pair: string[] = RevisionHistoryService.savedRange();
    return pair[0] === build ? pair[1] : '';
  }

  /** Missing in a locally signed build without the CI stamp. A release tag remains usable on its own. */
  static async buildRevision(): Promise<string> {
    try {
      const bytes: Uint8Array = await AppContextProvider.getResourceManager().getRawFileContent('build-revision.txt');
      if (bytes.length !== 41 || bytes[40] !== 10) { return ''; }
      let value: string = '';
      for (let index: number = 0; index < 40; index++) { value += String.fromCharCode(bytes[index]); }
      return RevisionHistory.sha(value) ? value : '';
    } catch (_) { return ''; }
  }

  static async open(context: common.UIAbilityContext, head: string, base: string, sha: string): Promise<void> {
    const url: string = RevisionHistory.webUrl(head, base, sha);
    if (!url) { throw new Error('Invalid revision'); }
    await context.openLink(url);
  }
}
