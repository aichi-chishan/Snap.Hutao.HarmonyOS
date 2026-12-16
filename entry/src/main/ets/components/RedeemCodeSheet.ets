import { pasteboard } from '@kit.BasicServicesKit';
import { DesktopNavigation } from '../common/DesktopNavigation';
import { AppButtonModifier, InsetSurfaceModifier, UiSurface } from '../common/UiSurface';
import { MiyoliveCode } from '../model/MiyoliveCode';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';

/** A zero or unknown end time never disables a code. The public feed uses Unix seconds. */
export class RedeemCodeRow {
  readonly title: string;
  readonly code: string;
  readonly deadline: number;
  readonly revision: number;

  constructor(source: MiyoliveCode, revision: number) {
    this.title = source.title.trim();
    this.code = source.code.trim();
    this.deadline = source.toGetTime > 0 && Number.isSafeInteger(source.toGetTime * 1000) ?
      source.toGetTime * 1000 : 0;
    this.revision = revision;
  }

  expired(now: number): boolean { return this.deadline > 0 && now >= this.deadline; }

  static list(codes: MiyoliveCode[], revision: number): RedeemCodeRow[] {
    const rows: Map<string, RedeemCodeRow> = new Map<string, RedeemCodeRow>();
    for (const source of codes) {
      const row: RedeemCodeRow = new RedeemCodeRow(source, revision);
      const previous: RedeemCodeRow | undefined = rows.get(row.code);
      if (row.code.length > 0 && (previous === undefined || previous.deadline < row.deadline)) {
        rows.set(row.code, row);
      }
    }
    return Array.from(rows.values());
  }
}

/** Both entry points use a native modal sheet. Only the visible sheet owns its timer and copy feedback. */
@Component
export struct RedeemCodeSheet {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('appForeground') @Watch('resetRows') foreground: boolean = true;
  @Prop @Watch('resetRows') active: boolean = true;
  @Prop @Watch('resetRows') loading: boolean = false;
  @Prop @Watch('resetRows') codes: MiyoliveCode[] = [];
  onClose: () => void = (): void => {};
  @State private rows: RedeemCodeRow[] = [];
  @State private now: number = Date.now();
  @State private feedback: Resource | undefined = undefined;
  private attached: boolean = false;
  @State private copying: boolean = false;
  private revision: number = 0;
  private readonly clock: AnnouncementClock = new AnnouncementClock((): void => this.tick());

  aboutToAppear(): void { this.attached = true; this.resetRows(); }
  aboutToDisappear(): void {
    this.attached = false;
    this.revision++;
    this.clock.cancel();
  }

  private ready(): boolean { return this.attached && this.active && this.foreground && !this.loading; }

  private resetRows(): void {
    this.revision++;
    this.copying = false;
    this.feedback = undefined;
    this.clock.cancel();
    if (!this.ready()) { return; }
    this.rows = RedeemCodeRow.list(this.codes, this.revision);
    this.tick();
  }

  private tick(): void {
    if (!this.ready()) { return; }
    const now: number = Date.now();
    this.now = now;
    let next: number = 0;
    for (const row of this.rows) {
      if (row.deadline > now && (!next || row.deadline < next)) { next = row.deadline; }
    }
    this.clock.schedule(next);
  }

  private async copy(row: RedeemCodeRow): Promise<void> {
    if (!this.ready() || this.copying || row.revision !== this.revision) { return; }
    // The feed timestamp is a refresh hint, not proof that a non-empty code is unusable.
    this.tick();
    this.copying = true;
    this.feedback = undefined;
    let copied: boolean = false;
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, row.code);
      await pasteboard.getSystemPasteboard().setData(data);
      copied = true;
    } catch (_) {
      // A denied or unavailable clipboard can throw before returning a promise.
    }
    if (!this.ready() || row.revision !== this.revision) { return; }
    this.copying = false;
    this.tick();
    this.feedback = copied ? $r('app.string.ui_code_copied') : $r('app.string.announcement_copy_error');
  }

  private close(): void {
    if (!this.attached || !this.active) { return; }
    this.attached = false;
    this.revision++;
    this.clock.cancel();
    this.onClose();
  }

  private onKey(event: KeyEvent): void {
    if (!this.attached || !this.active || !DesktopNavigation.isEscape(event)) { return; }
    event.stopPropagation();
    this.close();
  }

  build() {
    Column({ space: 10 }) {
      Scroll() {
        Column({ space: 10 }) {
          if (this.loading) {
            LoadingProgress().width(24).height(24)
            Text($r('app.string.ui_common_loading')).fontColor($r('app.color.text_secondary'))
          } else if (this.rows.length === 0) {
            Text($r('app.string.ui_home_no_codes')).fontColor($r('app.color.text_secondary'))
          } else {
            ForEach(this.rows, (row: RedeemCodeRow) => {
              Column({ space: 6 }) {
                if (row.title.length > 0) {
                  Text(row.title).fontSize(13).fontColor($r('app.color.text_secondary'))
                    .width('100%').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
                }
                Text(row.code).fontSize(18).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
                  .copyOption(CopyOptions.LocalDevice)
                if (row.expired(this.now)) {
                  Text($r('app.string.redeem_code_check_expiry')).fontSize(12)
                    .fontColor($r('app.color.notice_text')).width('100%')
                }
                Button($r('app.string.ui_settings_page_label_copy_profile'), { type: ButtonType.Normal })
                  .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                  .width('100%').height(44).hoverEffect(HoverEffect.Highlight)
                  .enabled(!this.copying).accessibilityDescription(row.code)
                  .onClick((): void => { this.copy(row); })
              }
              .width('100%').padding(12).attributeModifier(new InsetSurfaceModifier())
            }, (row: RedeemCodeRow, index: number): string => `${row.revision}_${index}_${row.expired(this.now)}`)
          }
        }.width('100%')
      }
      .width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      if (this.feedback !== undefined) {
        Text(this.feedback).fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
      }
      Button($r('app.string.ui_action_close'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .width('100%').height(44).hoverEffect(HoverEffect.Highlight).defaultFocus(true)
        .onClick((): void => this.close())
    }
    .width('100%').height('100%').padding({ left: 16, right: 16, bottom: 16 })
    .onKeyEvent((event: KeyEvent): void => this.onKey(event))
  }
}
