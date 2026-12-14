/**
 * AnnouncementDetailPage.ets（@Entry）
 * 公告详情：Web 组件渲染完整 HTML 正文（对齐 Windows AnnouncementWebView2ContentProvider.GenerateHtml）：
 * - 剥离 vertical-align 内联样式、rem 尺寸放大 10 倍（米哈游正文按移动端 rem 排版）
 * - 深色模式按 Windows DarkLightReverts 表反色
 * - 正文顶部 banner 图 + 标题
 * - baseUrl 用 https 米游社域，避免 data: 文档源下图片加载受 CORS 限制
 * getAnnContent 失败时回退提示 + 「打开原文」（官方页面）。
 */
import { webview } from '@kit.ArkWeb';
import { AnnouncementDetailParams } from '../model/RouteParams';
import { AnnouncementService } from '../service/AnnouncementService';
import { AnnouncementContext } from '../model/RegionalContent';
import { Logger } from '../common/Logger';
import { AnnouncementOriginal } from '../components/AnnouncementOriginal';
import { AppBackButton } from '../components/AppBackButton';
import { AppButtonModifier } from '../common/UiSurface';
import { Loading } from '../components/Loading';
import { ErrorHint } from '../components/ErrorHint';

const TAG: string = 'AnnDetail';

/** 深色模式反色表（对齐 Windows DarkLightReverts） */
const DARK_LIGHT_REVERTS: string[][] = [
  ['color:rgba(0,0,0,1)', 'color:rgba(255,255,255,1)'],
  ['color:rgba(17,17,17,1)', 'color:rgba(238,238,238,1)'],
  ['color:rgba(51,51,51,1)', 'color:rgba(204,204,204,1)'],
  ['color:rgba(57,59,64,1)', 'color:rgba(198,196,191,1)'],
  ['color:rgba(73,73,73,1)', 'color:rgba(182,182,182,1)'],
  ['color:rgba(85,85,85,1)', 'color:rgba(170,170,170,1)'],
  ['background-color: rgb(255, 215, 185)', 'background-color: rgb(0,40,70)'],
  ['background-color: rgb(254, 245, 231)', 'background-color: rgb(1,40,70)'],
  ['background-color:rgb(244, 244, 245)', 'background-color:rgba(11, 11, 10)'],
];

@Entry
@Component
struct AnnouncementDetailPage {
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('isDarkMode') @Watch('onDarkChanged') isDark: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @State title: string = '';
  /** 渲染就绪的完整 HTML（内容拉取成功后置位） */
  @State htmlReady: boolean = false;
  private html: string = '';
  private renderedHtml: string = '';
  @State isLoading: boolean = true;
  /** 官方原文链接（Web 兜底） */
  @State officialUrl: string = '';
  /** Web 模式开关（打开原文时切换） */
  @State showWeb: boolean = false;
  @State webUrl: string = '';
  private annId: number = 0;
  private banner: string = '';
  @State context: AnnouncementContext = new AnnouncementContext();
  @State private invalidSource: boolean = false;
  private attached: boolean = false;
  private controllerReady: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void {
    this.attached = true;
    const params: AnnouncementDetailParams = this.getUIContext().getRouter().getParams() as AnnouncementDetailParams;
    this.title = typeof params?.title === 'string' ? params.title : '';
    this.annId = params?.annId ?? 0;
    this.banner = typeof params?.banner === 'string' ? params.banner : '';
    this.officialUrl = AnnouncementService.officialUrl(params?.url ?? '');
    try {
      this.context = AnnouncementContext.create(params?.region ?? 'cn_gf01', params?.language ?? 'zh-cn', params?.level ?? 55);
      this.invalidSource = !Number.isSafeInteger(this.annId) || this.annId < 1;
    } catch (_) { this.invalidSource = true; }
    if (this.invalidSource) { this.isLoading = false; return; }
    this.loadAndRender();
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.generation++;
    this.controllerReady = false;
    this.renderedHtml = '';
    try { this.controller.stop(); } catch (_) {}
  }

  onDarkChanged(): void {
    if (this.attached && this.htmlReady && this.lastContent.length > 0) {
      this.html = AnnouncementDetailPage.buildDocument(this.lastContent, this.title, this.banner, this.isDark);
      this.loadDocument();
    }
  }

  private lastContent: string = '';

  async loadAndRender(): Promise<void> {
    if (!this.attached || this.invalidSource) { return; }
    const generation: number = ++this.generation;
    this.isLoading = true;
    this.htmlReady = false;
    this.controllerReady = false;
    this.renderedHtml = '';
    try {
      const content: string = await AnnouncementService.getInstance()
        .fetchContent(this.annId, this.context.region, this.context.level, this.context.language);
      if (!this.attached || generation !== this.generation || !content.trim()) { return; }
      this.lastContent = content;
      this.html = AnnouncementDetailPage.buildDocument(content, this.title, this.banner, this.isDark);
      this.htmlReady = true;
    } catch (_) {
      if (this.attached && generation === this.generation) { Logger.warn(TAG, 'public announcement unavailable'); }
    } finally {
      if (this.attached && generation === this.generation) { this.isLoading = false; }
    }
  }

  private loadDocument(): void {
    if (!this.attached || !this.controllerReady || !this.htmlReady || this.showWeb || this.renderedHtml === this.html) { return; }
    const base: string = this.context.region.startsWith('os_') ? 'https://www.hoyolab.com/' : 'https://www.miyoushe.com/';
    try {
      this.controller.loadData(this.html, 'text/html', 'UTF-8', base, base);
      this.renderedHtml = this.html;
    } catch (_) {
      this.controllerReady = false;
      this.htmlReady = false;
      Logger.warn(TAG, 'public announcement rendering failed');
    }
  }

  private static escape(text: string): string {
    return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }

  /**
   * 生成完整 HTML 文档（对齐 Windows GenerateHtml）：
   * style 剥离 + rem 放大 + 深色反色 + banner 顶部展示
   */
  private static buildDocument(content: string, title: string, banner: string, isDark: boolean): string {
    let c: string = content;
    // 剥离 vertical-align:middle 内联样式（Windows StyleRegex 意图）
    c = c.replace(/\s?style="[^"]*vertical-align:middle;"/gi, '');
    // rem 尺寸放大 10 倍（Windows RemRegex → calc($0 * 10)；$& 为 JS 整匹配）
    c = c.replace(/[0-9]+\.[0-9]+rem/g, 'calc($& * 10)');
    // 深色模式反色
    if (isDark) {
      for (let i = 0; i < DARK_LIGHT_REVERTS.length; i++) {
        c = c.split(DARK_LIGHT_REVERTS[i][0]).join(DARK_LIGHT_REVERTS[i][1]);
      }
    }
    const bodyColor: string = isDark ? 'color:rgba(255,255,255,1)' : 'color:rgba(0,0,0,1)';
    const bannerPart: string = /^https:\/\//i.test(banner) ? `<img src="${AnnouncementDetailPage.escape(banner)}"/>` : '';
    const safeTitle: string = AnnouncementDetailPage.escape(title);
    return `<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: data:; style-src 'unsafe-inline'; font-src https: data:; media-src https:; script-src 'none'; frame-src 'none'">
<title>${safeTitle}</title>
<style>
  body::-webkit-scrollbar { display: none; }
  img { border: none; vertical-align: middle; width: 100%; }
</style>
</head>
<body style="${bodyColor}; background-color: transparent;">
<h3>${safeTitle}</h3>
${bannerPart}
<br>
${c}
</body>
</html>`;
  }

  private openOriginal(url: string): void {
    const target: string = AnnouncementService.officialUrl(url);
    if (!this.attached || !target || this.showWeb) { return; }
    this.webUrl = target;
    this.showWeb = true;
  }

  onBackPress(): boolean {
    if (!this.showWeb) { return false; }
    this.showWeb = false;
    this.webUrl = '';
    this.loadDocument();
    return true;
  }

  private back(): void {
    if (!this.onBackPress()) { this.getUIContext().getRouter().back(); }
  }

  private interceptArticle(event: OnLoadInterceptEvent): boolean {
    if (!event.data.isMainFrame()) { return false; }
    const url: string = event.data.getRequestUrl();
    if (event.data.isRequestGesture()) {
      this.openOriginal(url);
      return true;
    }
    return url !== 'about:blank' && url !== 'https://www.miyoushe.com/' && url !== 'https://www.hoyolab.com/' &&
      !url.startsWith('data:text/html');
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        AppBackButton({ onBack: (): void => this.back() })
        Text(this.title || $r('app.string.page_title_announcement'))
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.showWeb || this.officialUrl.length > 0) {
          Button(this.showWeb ? $r('app.string.announcement_back_to_text') : $r('app.string.announcement_open_source'),
            { type: ButtonType.Normal })
            .height(44).fontSize(13).constraintSize({ maxWidth: '42%' })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .onClick((): void => {
              if (this.showWeb) { this.onBackPress(); } else { this.openOriginal(this.officialUrl); }
            })
        }
      }.width('100%').padding({ left: 12, right: 12, top: this.topAvoidVp + 8, bottom: 8 })
      Row({ space: 6 }) {
        Text($r('app.string.announcement_official')).fontSize(12).fontColor($r('app.color.text_secondary'))
        Text(this.context.region === 'cn_qd01' ? $r('app.string.announcement_cn_bilibili') :
          this.context.region === 'cn_gf01' ? $r('app.string.announcement_cn_official') : this.context.region)
          .fontSize(12).fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.context.language).fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding({ left: 16, right: 16, bottom: 8 })
      Column() {
        if (this.isLoading) {
          Loading()
        } else if (this.htmlReady) {
          Web({ src: 'about:blank', controller: this.controller, incognitoMode: true })
            .javaScriptAccess(false).domStorageAccess(false).fileAccess(false).mixedMode(MixedMode.None)
            .darkMode(this.isDark ? WebDarkMode.On : WebDarkMode.Off)
            .forceDarkAccess(this.isDark)
            .width('100%').layoutWeight(1)
            .onLoadIntercept((event: OnLoadInterceptEvent): boolean => this.interceptArticle(event))
            .onControllerAttached((): void => {
              if (this.attached) { this.controllerReady = true; this.loadDocument(); }
            })
        } else if (this.invalidSource) {
          Text($r('app.string.announcement_open_error')).fontSize(14).fontColor($r('app.color.text_secondary')).padding(24)
        } else {
          ErrorHint({ text: $r('app.string.announcement_body_error'), onRetry: (): void => { this.loadAndRender(); } })
        }
      }.width('100%').layoutWeight(1).visibility(this.showWeb ? Visibility.None : Visibility.Visible)
      if (this.showWeb) {
        AnnouncementOriginal({ url: this.webUrl }).width('100%').layoutWeight(1)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.page_background'))
  }
}
