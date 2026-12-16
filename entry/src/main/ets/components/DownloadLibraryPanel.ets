import { AppButtonModifier, ControlMaterialModifier, InsetSurfaceModifier, UiSurface } from '../common/UiSurface';
import { LibraryDownloadControls } from './LibraryDownloadControls';
import { StorageCleanupPanel } from './StorageCleanupPanel';
import { DownloadLibraryViewModel } from '../viewmodel/DownloadLibraryViewModel';

/** Windows-style storage rows. Keep the labels inside their host glass even over bright wallpaper. */
@Component
export struct DownloadLibraryPanel {
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @Prop @Watch('onUsageVisibilityChanged') usageVisible: boolean = false;
  @StorageProp('storageUsageVersion') @Watch('onUsageInvalidated') private usageVersion: number = 0;
  @StorageProp('materialMode') private mode: number = 0;
  @StorageProp('materialLevel') private level: number = -1;
  @State private vm: DownloadLibraryViewModel = new DownloadLibraryViewModel();
  onUsageChanged: () => void = (): void => {};
  private mounted: boolean = false;
  private visit: number = 0;

  aboutToAppear(): void { this.mounted = true; this.onActiveChanged(); }
  aboutToDisappear(): void { this.mounted = false; this.visit++; this.vm.detach(); }

  private onActiveChanged(): void {
    this.visit++;
    if (this.mounted && this.active) { this.vm.attach(this.usageVisible); } else { this.vm.detach(); }
  }

  private onUsageVisibilityChanged(): void {
    if (this.mounted && this.active) { this.vm.setUsageVisible(this.usageVisible); }
  }

  private onUsageInvalidated(): void {
    if (this.mounted && this.active && this.usageVisible) { this.vm.measure(); }
  }

  private async chooseExport(value: boolean): Promise<void> {
    if (!this.mounted || !this.active || this.vm.exportSaving || this.vm.exportEnabled === value) { return; }
    const visit: number = this.visit;
    if (!await this.vm.chooseExport(value) && this.mounted && this.active && visit === this.visit) {
      this.getUIContext().getPromptAction().showToast({ message: $r('app.string.ui_save_failed'),
        systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) });
    }
  }

  @Builder
  private systemUsage() {
    if (this.vm.usage !== undefined) {
      Column({ space: 8 }) {
        Row({ space: 12 }) {
          Text($r('app.string.library_app_space')).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          Text(this.vm.size(this.vm.usage.total)).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
        }.width('100%').accessibilityGroup(true)
        if (this.vm.usage.total > 0) {
          Row() {
            if (this.vm.usage.app > 0) {
              Row().layoutWeight(this.vm.usage.app / this.vm.usage.total * 100)
                .height(6).backgroundColor($r('app.color.app_primary'))
            }
            if (this.vm.usage.data > this.vm.usage.cache) {
              Row().layoutWeight((this.vm.usage.data - this.vm.usage.cache) / this.vm.usage.total * 100)
                .height(6).backgroundColor($r('app.color.three_star'))
            }
            if (this.vm.usage.cache > 0) {
              Row().layoutWeight(this.vm.usage.cache / this.vm.usage.total * 100)
                .height(6).backgroundColor($r('app.color.five_star'))
            }
          }.width('100%').borderRadius(3).clip(true).accessibilityLevel('no')
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          this.storageLabel(0)
          this.storageLabel(1)
          this.storageLabel(2)
        }.width('100%')
      }.width('100%')
      Divider().color($r('app.color.inset_stroke'))
    }
  }

  @Builder
  private storageLabel(slot: number) {
    if (this.vm.usage !== undefined) {
      Row({ space: 6 }) {
        Circle({ width: 8, height: 8 }).fill(slot === 0 ? $r('app.color.app_primary') :
          slot === 1 ? $r('app.color.three_star') : $r('app.color.five_star')).accessibilityLevel('no')
        Text(slot === 0 ? $r('app.string.library_package') :
          slot === 1 ? $r('app.string.library_user_data') : $r('app.string.library_local_cache'))
          .fontSize(12).fontColor($r('app.color.text_secondary'))
        Text(this.vm.size(slot === 0 ? this.vm.usage.app :
          slot === 1 ? this.vm.usage.data - this.vm.usage.cache : this.vm.usage.cache))
          .fontSize(12).fontColor($r('app.color.text_primary'))
      }.margin({ right: 18, top: 4 }).accessibilityGroup(true)
    }
  }

  @Builder
  private metric(saved: boolean) {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
      Text(saved ? $r('app.string.library_data') : $r('app.string.library_cache'))
        .fontSize(14).fontColor($r('app.color.text_primary')).margin({ right: 12 })
      Text((saved ? `${this.vm.status.savedCount} / ${this.vm.status.total}` : String(this.vm.status.cacheCount)) +
        '  ·  ≈ ' + this.vm.size(saved ? this.vm.status.savedBytes : this.vm.status.cacheBytes))
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
    }.width('100%').constraintSize({ minHeight: 36 }).accessibilityGroup(true)
  }

  build() {
    Column({ space: 10 }) {
      this.systemUsage()
      StorageCleanupPanel({ active: this.active, onChanged: (): void => { this.vm.measure(); this.onUsageChanged(); } })
      Divider().color($r('app.color.inset_stroke'))
      StorageCleanupPanel({ active: this.active, snapshots: true,
        onChanged: (): void => { this.vm.measure(); this.onUsageChanged(); } })
      Divider().color($r('app.color.inset_stroke'))
      Row({ space: 12 }) {
        Text($r('app.string.library_title')).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
          .enabled(!this.vm.status.locked() && this.active).hoverEffect(HoverEffect.Highlight)
          .onClick((): void => this.vm.refresh())
      }.width('100%')
      Text(this.vm.status.phase === 'opening' ? $r('app.string.common_loading') :
        this.vm.status.shared ? this.vm.status.path : this.vm.status.phase === 'unavailable' ?
          $r('app.string.library_location_unknown') : $r('app.string.library_private'))
        .width('100%').fontSize(13).fontColor($r('app.color.text_secondary')).wordBreak(WordBreak.BREAK_ALL)
        .copyOption(this.vm.status.shared && this.vm.status.phase !== 'opening' ? CopyOptions.LocalDevice : CopyOptions.None)
      Divider().color($r('app.color.inset_stroke'))
      if (this.vm.status.total > 0) {
        this.metric(true)
        this.metric(false)
      }
      LibraryDownloadControls({ vm: this.vm, active: this.active, allowClear: true })
      Divider().color($r('app.color.inset_stroke'))
      Row({ space: 12 }) {
        Text($r('app.string.library_exports')).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.vm.exportEnabled })
          .attributeModifier(new ControlMaterialModifier(this.mode, this.level)).hoverEffect(HoverEffect.Highlight)
          .constraintSize({ minWidth: 44, minHeight: 44 }).accessibilityText($r('app.string.library_exports'))
          .enabled(this.active && !this.vm.exportSaving && (this.vm.status.shared || this.vm.exportEnabled))
          .onChange((value: boolean): void => { this.chooseExport(value); })
      }.width('100%')
      if (this.vm.exportSaving) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color($r('app.color.app_primary'))
          Text($r('app.string.library_export_in_progress')).fontSize(13)
            .fontColor($r('app.color.text_secondary')).layoutWeight(1)
        }.width('100%').accessibilityGroup(true)
      } else if (this.vm.exportFolder().length > 0) {
        Column({ space: 5 }) {
          Text(this.vm.latestExport() ? $r('app.string.library_export_latest') : $r('app.string.library_export_folder'))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
          Text(this.vm.latestExport() || this.vm.exportFolder())
            .width('100%').fontSize(14).fontColor($r('app.color.text_primary'))
            .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
        }.width('100%').alignItems(HorizontalAlign.Start)
      } else {
        Text(!this.vm.exportEnabled ? $r('app.string.library_export_pick') :
          this.vm.status.phase === 'opening' ? $r('app.string.common_loading') : $r('app.string.library_export_fallback'))
          .width('100%').fontSize(13).fontColor($r('app.color.text_secondary'))
      }
      Text($r('app.string.library_privacy')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
    }.padding(14).width('100%').alignItems(HorizontalAlign.Start)
      .attributeModifier(new InsetSurfaceModifier())
  }
}
