import { AppButtonModifier, CardSurfaceModifier } from '../common/UiSurface';
import { FirstUseViewModel, SetupStage } from '../viewmodel/FirstUseViewModel';
import lazy { AppLanguageChoice, MaterialChoice } from './AppearanceChoices';
import lazy { DownloadLibraryViewModel } from '../viewmodel/DownloadLibraryViewModel';
import lazy { LibraryDownloadControls } from './LibraryDownloadControls';

/** Subscribe only while the images step is visible. The service owns any confirmed transfer. */
@Component
struct SetupImages {
  @State private library: DownloadLibraryViewModel = new DownloadLibraryViewModel();
  @StorageProp('materialMode') private mode: number = 0;
  @StorageProp('materialLevel') private level: number = -1;

  aboutToAppear(): void { this.library.attach(false); }
  aboutToDisappear(): void { this.library.detach(); }

  build() {
    Column({ space: 8 }) {
      if (this.library.status.phase !== 'unavailable' || this.library.status.shared) {
        Text(this.library.status.phase === 'opening' ? $r('app.string.common_loading') :
          this.library.status.shared ? this.library.status.path : $r('app.string.library_private'))
          .fontSize(13).fontColor($r('app.color.text_secondary')).wordBreak(WordBreak.BREAK_ALL).width('100%')
      }
      LibraryDownloadControls({ vm: this.library, active: true })
      if (this.library.status.phase === 'unavailable') {
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
          .enabled(!this.library.status.locked()).hoverEffect(HoverEffect.Highlight)
          .onClick((): void => this.library.retryUnavailable())
      }
    }.width('100%')
  }
}

/** Optional, inline first use. The home page remains usable without a network or an account. */
@Component
export struct FirstUseGuide {
  @Prop @Watch('activeChanged') active: boolean = false;
  @Prop showImport: boolean = false;
  @Prop importRevision: number = 0;
  onImport: (revision: number) => void = (_revision: number): void => {};
  @StorageProp('materialMode') private mode: number = 0;
  @StorageProp('materialLevel') private level: number = -1;
  @State private vm: FirstUseViewModel = new FirstUseViewModel();
  @State private wide: boolean = false;
  private mounted: boolean = false;
  private activation: number = 0;

  aboutToAppear(): void { this.mounted = true; this.activeChanged(); }
  aboutToDisappear(): void { this.mounted = false; this.activeChanged(); }

  private activeChanged(): void {
    this.activation++;
    if (this.mounted && this.active) { this.vm.attach(); }
    else { this.vm.detach(); }
  }

  private resize(measured: number): void {
    if (!Number.isFinite(measured) || measured <= 0) { return; }
    const wide: boolean = measured >= 840;
    if (wide !== this.wide) { this.wide = wide; }
  }

  /** The home shell owns the sheet. An outgoing card cannot reopen it after a resize or account change. */
  private importAction(revision: number): () => void {
    const activation: number = this.activation;
    return (): void => {
      if (!this.canContinue() || activation !== this.activation || revision !== this.importRevision ||
        this.vm.step !== SetupStage.IMPORT) { return; }
      this.onImport(revision);
    };
  }

  private canContinue(): boolean {
    return this.active && this.mounted && !this.showImport && !this.vm.saving;
  }

  private heading(): Resource {
    if (this.vm.step === SetupStage.APPEARANCE) { return $r('app.string.ui_section_appearance'); }
    if (this.vm.step === SetupStage.IMAGES) { return $r('app.string.library_data'); }
    if (this.vm.step === SetupStage.IMPORT) { return $r('app.string.win_import'); }
    return $r('app.string.setup_title');
  }

  private primary(): Resource {
    if (this.vm.step === SetupStage.WELCOME) { return $r('app.string.setup_begin'); }
    if (this.vm.step === SetupStage.IMPORT) { return $r('app.string.setup_done'); }
    return $r('app.string.setup_next');
  }

  @Builder
  private transfer() {
    Text($r('app.string.win_guide')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
    ForEach([this.importRevision], (revision: number) => {
      Button($r('app.string.win_import'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
        .enabled(!this.showImport && !this.vm.saving).hoverEffect(HoverEffect.Highlight)
        .onClick(this.importAction(revision))
    }, (revision: number): string => String(revision))
  }

  @Builder
  private actions() {
    if (this.vm.failed) {
      Row({ space: 8 }) {
        Text($r('app.string.ui_save_failed')).fontSize(13).fontColor($r('app.color.danger_text')).layoutWeight(1)
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
          .enabled(!this.showImport && !this.vm.saving).onClick((): void => { if (this.canContinue()) { this.vm.retry(); } })
      }.width('100%')
    }
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End }) {
      if (this.vm.step !== SetupStage.IMPORT) {
        Button($r('app.string.setup_skip'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level))
          .constraintSize({ minHeight: 44 }).margin({ left: 6, top: 4 })
          .onClick((): void => { if (this.canContinue()) { this.vm.finish(); } })
      }
      if (this.vm.step === SetupStage.IMAGES || this.vm.step === SetupStage.IMPORT) {
        Button($r('app.string.setup_back'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level))
          .constraintSize({ minHeight: 44 }).margin({ left: 6, top: 4 })
          .onClick((): void => { if (this.canContinue()) { this.vm.back(); } })
      }
      Button(this.vm.saving ? $r('app.string.common_loading') : this.primary(), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level, true))
        .constraintSize({ minHeight: 44 }).margin({ left: 6, top: 4 })
        .onClick((): void => { if (this.canContinue()) { this.vm.advance(); } })
    }.width('100%').enabled(!this.showImport && !this.vm.saving)
  }

  build() {
    if (this.active && this.vm.step !== SetupStage.HIDDEN) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Text(this.heading()).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          if (this.vm.step !== SetupStage.WELCOME) {
            Text(this.vm.step + ' / 3').fontSize(13).fontColor($r('app.color.text_secondary'))
          }
        }.width('100%').accessibilityGroup(true)
        if (this.vm.step === SetupStage.WELCOME) {
          Text($r('app.string.setup_intro')).fontSize(14).fontColor($r('app.color.text_secondary')).width('100%')
        } else if (this.vm.step === SetupStage.APPEARANCE) {
          AppLanguageChoice({ wide: this.wide })
          MaterialChoice()
        } else if (this.vm.step === SetupStage.IMAGES) {
          Text($r('app.string.setup_images')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          SetupImages()
        } else if (this.vm.step === SetupStage.IMPORT) {
          this.transfer()
        }
        this.actions()
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
        .attributeModifier(new CardSurfaceModifier(this.mode, this.level))
        .onAreaChange((_previous: Area, area: Area): void => { this.resize(Number(area.width)); })
    }
  }
}
