import { AppButtonModifier, ControlMaterialModifier, UiSurface } from '../common/UiSurface';
import { DownloadLibraryViewModel, LibraryAction, LibraryPack } from '../viewmodel/DownloadLibraryViewModel';

/** Shared by first use and storage settings. Only explicit confirmation starts a transfer. */
@Component
export struct LibraryDownloadControls {
  @ObjectLink vm: DownloadLibraryViewModel;
  @Prop @Watch('invalidate') active: boolean = false;
  @Prop allowClear: boolean = false;
  @StorageProp('materialMode') private mode: number = 0;
  @StorageProp('materialLevel') private level: number = -1;
  @State private reviewing: boolean = false;
  private epoch: number = 0;
  private mounted: boolean = false;

  aboutToAppear(): void { this.mounted = true; }
  aboutToDisappear(): void { this.mounted = false; this.invalidate(); }
  private invalidate(): void { this.epoch++; this.reviewing = false; }

  private packLabel(pack: LibraryPack): Resource {
    if (pack === LibraryPack.ICONS) { return $r('app.string.library_icons'); }
    if (pack === LibraryPack.ART) { return $r('app.string.library_art'); }
    return $r('app.string.common_all');
  }

  private downloadLabel(): Resource {
    if (this.vm.selected().savedCount > 0) { return $r('app.string.library_resume'); }
    return this.vm.status.pack === LibraryPack.ALL ? $r('app.string.library_download') :
      $r('app.string.ui_settings_download_verify');
  }

  private toast(message: Resource): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message, systemMaterial: UiSurface.dialogMaterial(this.mode, this.level)
      });
    } catch (_) { /* The window may have closed. */ }
  }

  private async choose(value: LibraryPack | boolean): Promise<void> {
    if (!this.mounted || !this.active || this.vm.status.locked() || this.reviewing) { return; }
    const token: number = ++this.epoch;
    const saved: boolean = typeof value === 'boolean' ? await this.vm.selectOnDemand(value) : await this.vm.selectPack(value);
    if (!saved && this.active && this.mounted && token === this.epoch) { this.toast($r('app.string.ui_save_failed')); }
  }

  private async run(action: LibraryAction): Promise<void> {
    const clear: boolean = action === LibraryAction.CLEAR_CACHE;
    if (!this.active || !this.mounted || this.reviewing || this.vm.status.locked() || !this.vm.status.total ||
      (clear && !this.allowClear)) { return; }
    const token: number = ++this.epoch;
    const revision: number = this.vm.status.revision;
    this.reviewing = true;
    try {
      if (action !== LibraryAction.VERIFY) {
        const resources = this.getUIContext().getHostContext()?.resourceManager;
        if (!resources) { return; }
        const label: Resource = clear ? $r('app.string.ui_action_clear_cache') : this.downloadLabel();
        const place: string = this.vm.status.shared ? this.vm.status.path + ' / ' + (clear ? '缓存' : '数据') :
          resources.getStringSync($r('app.string.library_private').id);
        const summary: string = clear ? this.vm.size(this.vm.status.cacheBytes) :
          resources.getStringSync(this.packLabel(this.vm.status.pack).id) + ' · ' +
          resources.getStringSync($r('app.string.library_estimate').id, this.vm.selected().savedCount,
            this.vm.selected().total, this.vm.size(this.vm.selected().networkBytes));
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title: label, message: place + '\n' + summary,
          systemMaterial: UiSurface.dialogMaterial(this.mode, this.level),
          buttons: [
            { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
            { text: label, color: clear ? $r('app.color.danger_text') : $r('app.color.app_primary_text') }
          ]
        });
        if (choice.index !== 1 || token !== this.epoch || !this.active || !this.mounted) { return; }
      }
      this.reviewing = false;
      const started: boolean = await this.vm.manage(action, revision);
      if (!started && token === this.epoch && this.mounted && this.active) { this.toast($r('app.string.storage_busy')); }
    } catch (_) {
      if (token === this.epoch && this.mounted && this.active) { this.toast($r('app.string.library_partial')); }
    } finally { if (token === this.epoch) { this.reviewing = false; } }
  }

  @Builder
  private option(pack: LibraryPack) {
    if (this.vm.status.totals(pack).total > 0) {
      Button(this.packLabel(pack), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level, this.vm.status.pack === pack))
        .constraintSize({ minHeight: 44 }).margin({ right: 8, bottom: 4 })
        .accessibilitySelected(this.vm.status.pack === pack)
        .enabled(this.active && !this.vm.status.locked() && !this.reviewing)
        .onClick((): void => {
          this.choose(pack);
        })
    }
  }

  @Builder
  private progressRow() {
    Row({ space: 10 }) {
      Progress({ value: this.vm.status.processed, total: this.vm.status.planned, type: ProgressType.Linear })
        .color($r('app.color.app_primary')).layoutWeight(1)
      Text(this.vm.status.processed + ' / ' + this.vm.status.planned)
        .fontSize(12).fontColor($r('app.color.text_primary'))
      Button($r('app.string.library_stop'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
        .enabled(this.active && !this.vm.status.stopped).onClick((): void => this.vm.stop())
    }.width('100%')
  }

  @Builder
  private actions() {
    Flex({ wrap: FlexWrap.Wrap }) {
      if (this.vm.selected().savedCount < this.vm.selected().total) {
        Button(this.downloadLabel(), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
          .margin({ right: 8, bottom: 4 })
          .onClick((): void => { this.run(LibraryAction.DOWNLOAD); })
      }
      if (this.vm.selected().savedCount > 0) {
        Button($r('app.string.library_verify'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
          .margin({ right: 8, bottom: 4 })
          .onClick((): void => { this.run(LibraryAction.VERIFY); })
      }
      if (this.allowClear) {
        Button($r('app.string.ui_action_clear_cache'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
          .margin({ bottom: 4 }).enabled(this.vm.status.cacheCount > 0)
          .onClick((): void => { this.run(LibraryAction.CLEAR_CACHE); })
      }
    }.width('100%').enabled(this.active && !this.reviewing && !this.vm.status.locked())
  }

  build() {
    Column({ space: 8 }) {
      if (this.vm.status.total > 0) {
        Row({ space: 12 }) {
          Text($r('app.string.library_on_demand')).fontSize(14)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.vm.status.onDemand })
            .attributeModifier(new ControlMaterialModifier(this.mode, this.level)).hoverEffect(HoverEffect.Highlight)
            .constraintSize({ minWidth: 44, minHeight: 44 }).accessibilityText($r('app.string.library_on_demand'))
            .enabled(this.active && !this.reviewing && !this.vm.status.locked())
            .onChange((value: boolean): void => {
              if (this.vm.status.onDemand !== value) { this.choose(value); }
            })
        }.width('100%')
        Text($r('app.string.library_hint')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          this.option(LibraryPack.ALL)
          this.option(LibraryPack.ICONS)
          this.option(LibraryPack.ART)
        }.width('100%')
        Text($r('app.string.library_estimate', this.vm.selected().savedCount, this.vm.selected().total,
          this.vm.size(this.vm.selected().networkBytes))).fontSize(13)
          .fontColor($r('app.color.text_primary')).width('100%')
        if (this.vm.status.busy && this.vm.status.planned > 0) {
          this.progressRow()
        } else {
          this.actions()
        }
      }
      if (this.vm.status.phase === 'partial' || this.vm.status.phase === 'unavailable') {
        Text(this.vm.status.phase === 'partial' && this.vm.status.action !== LibraryAction.DOWNLOAD ?
          $r('app.string.library_skipped', this.vm.status.failed) : $r('app.string.library_partial'))
          .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
      } else if (this.vm.status.phase === 'stopped') {
        Text($r('app.string.library_paused')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.vm.status.phase === 'done') {
        Text($r('app.string.win_completed', this.vm.status.processed)).fontSize(13)
          .fontColor($r('app.color.success_text')).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
