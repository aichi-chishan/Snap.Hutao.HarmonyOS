import { webview } from '@kit.ArkWeb';
import { AnnouncementService } from '../service/AnnouncementService';
import { ErrorHint } from './ErrorHint';

/** Public article links have an isolated controller, with no account bridge or injected session. */
@Component
export struct AnnouncementOriginal {
  @Prop url: string = '';
  @State private failed: boolean = false;
  @State private loading: boolean = true;
  private controller: webview.WebviewController = new webview.WebviewController();
  private attached: boolean = false;

  aboutToDisappear(): void {
    this.attached = false;
    try { this.controller.stop(); } catch (_) {}
  }

  private load(): void {
    if (!this.attached) { return; }
    const target: string = AnnouncementService.officialUrl(this.url);
    this.failed = !target;
    this.loading = !this.failed;
    if (!target) { return; }
    try { this.controller.loadUrl(target); }
    catch (_) { this.fail(); }
  }

  private fail(): void {
    if (!this.attached) { return; }
    this.failed = true;
    this.loading = false;
  }

  build() {
    Stack() {
      Web({ src: 'about:blank', controller: this.controller, incognitoMode: true })
        .javaScriptAccess(true).domStorageAccess(true).fileAccess(false).mixedMode(MixedMode.None)
        .width('100%').height('100%')
        .visibility(this.failed ? Visibility.Hidden : Visibility.Visible)
        .onControllerAttached((): void => { this.attached = true; this.load(); })
        .onLoadIntercept((event: OnLoadInterceptEvent): boolean => {
          if (!event.data.isMainFrame()) { return false; }
          const target: string = event.data.getRequestUrl();
          if (target === 'about:blank') { return false; }
          if (!this.attached || !AnnouncementService.officialUrl(target)) {
            if (this.loading) { this.fail(); }
            return true;
          }
          return false;
        })
        .onPageEnd((event: OnPageEndEvent): void => {
          if (this.attached && event && event.url !== 'about:blank') { this.loading = false; }
        })
        .onErrorReceive((event: OnErrorReceiveEvent): void => {
          if (event && event.request.isMainFrame() && event.request.getRequestUrl() !== 'about:blank') { this.fail(); }
        })
        .onHttpErrorReceive((event: OnHttpErrorReceiveEvent): void => {
          if (event && event.request.isMainFrame()) { this.fail(); }
        })
      if (this.failed) {
        ErrorHint({ text: $r('app.string.announcement_source_error'), onRetry: (): void => this.load() })
      } else if (this.loading) {
        LoadingProgress().width(32).height(32).hitTestBehavior(HitTestMode.None)
      }
    }.width('100%').height('100%')
  }
}
