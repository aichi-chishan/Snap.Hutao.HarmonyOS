import { AppButtonModifier, ControlMaterialModifier, InsetSurfaceModifier, UiSurface } from '../common/UiSurface';
import { StorageCleanupPanel } from './StorageCleanupPanel';
import { DownloadLibraryViewModel } from '../viewmodel/DownloadLibraryViewModel';

/** Windows-style storage rows. Keep the labels inside their host glass even over bright wallpaper. */
@Component
export struct DownloadLibraryPanel {
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @StorageProp('materialMode') private mode: number = 0;
  @StorageProp('materialLevel') private level: number = -1;
  @State private vm: DownloadLibraryViewModel = new DownloadLibraryViewModel();
  @State private reviewing: boolean = false;
  onUsageChanged: () => void = (): void => {};
  private epoch: number = 0;
  private mounted: boolean = false;

  aboutToAppear(): void { this.mounted = true; this.onActiveChanged(); }
  aboutToDisappear(): void { this.mounted = false; this.epoch++; this.vm.detach(); }

  private onActiveChanged(): void {
    this.epoch++;
    this.reviewing = false;
    if (this.mounted && this.active) { this.vm.attach(); } else { this.vm.detach(); }
  }

  private actionLabel(): Resource {
    if (this.vm.status.savedCount <= 0) { return $r('app.string.library_download'); }
    if (this.vm.status.savedCount === this.vm.status.total) { return $r('app.string.library_verify'); }
    return $r('app.string.library_resume');
  }

  private async confirm(clear: boolean): Promise<void> {
    if (!this.active || !this.mounted || this.reviewing || this.vm.status.busy || !this.vm.status.total) { return; }
    const token: number = ++this.epoch;
    const path: string = this.vm.status.path;
    this.reviewing = true;
    try {
      const action: Resource = clear ? $r('app.string.ui_action_clear_cache') : this.actionLabel();
      const prompt = this.getUIContext().getPromptAction();
      const choice = await prompt.showDialog({
        title: action,
        message: this.vm.status.shared ? path + ' / ' + (clear ? '缓存' : '数据') + '\n' +
          this.vm.size(clear ? this.vm.status.cacheBytes : this.vm.status.bytes) : $r('app.string.library_private'),
        systemMaterial: UiSurface.dialogMaterial(this.mode, this.level),
        buttons: [
          { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
          { text: action, color: clear ? $r('app.color.danger') : $r('app.color.app_primary_text') }
        ]
      });
      if (choice.index !== 1 || token !== this.epoch || !this.active || !this.mounted ||
        this.vm.status.path !== path || this.vm.status.busy) { return; }
      this.reviewing = false;
      await this.vm.manage(clear);
    } catch (_) {
      if (token === this.epoch && this.mounted && this.active) {
        this.getUIContext().getPromptAction().showToast({ message: $r('app.string.library_partial'),
          systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) });
      }
    } finally { if (token === this.epoch) { this.reviewing = false; } }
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
    Row({ space: 12 }) {
      Text(saved ? $r('app.string.library_data') : $r('app.string.library_cache'))
        .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
      Text(saved ? `${this.vm.status.savedCount} / ${this.vm.status.total}` : String(this.vm.status.cacheCount))
        .fontSize(12).fontColor($r('app.color.text_secondary'))
      Text('≈ ' + this.vm.size(saved ? this.vm.status.savedBytes : this.vm.status.cacheBytes))
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.End).constraintSize({ minWidth: 72 })
    }.width('100%').constraintSize({ minHeight: 36 }).accessibilityGroup(true)
  }

  build() {
    Column({ space: 10 }) {
      this.systemUsage()
      StorageCleanupPanel({ active: this.active, onChanged: (): void => { this.vm.measure(); this.onUsageChanged(); } })
      Divider().color($r('app.color.inset_stroke'))
      Row({ space: 12 }) {
        Column({ space: 5 }) {
          Text($r('app.string.library_title')).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text(this.vm.status.phase === 'opening' ? $r('app.string.common_loading') :
            this.vm.status.shared ? this.vm.status.path : $r('app.string.library_private'))
            .fontSize(13).fontColor($r('app.color.text_secondary')).wordBreak(WordBreak.BREAK_ALL)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
          .enabled(!this.vm.status.busy && !this.reviewing && this.active)
          .onClick((): void => this.vm.refresh())
      }.width('100%')
      Divider().color($r('app.color.inset_stroke'))
      if (this.vm.status.total > 0) {
        this.metric(true)
        this.metric(false)
        Text($r('app.string.library_hint')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        if (this.vm.status.busy && this.vm.status.planned > 0) {
          Row({ space: 10 }) {
            Progress({ value: this.vm.status.processed, total: this.vm.status.planned, type: ProgressType.Linear })
              .color($r('app.color.app_primary')).layoutWeight(1)
            Text(`${this.vm.status.processed} / ${this.vm.status.planned}`)
              .fontSize(12).fontColor($r('app.color.text_primary'))
            Button($r('app.string.library_stop'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
              .enabled(!this.vm.status.stopped).onClick((): void => this.vm.stop())
          }.width('100%')
        } else {
          Flex({ wrap: FlexWrap.Wrap }) {
            Button(this.actionLabel(), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
            .margin({ right: 8, bottom: 4 }).enabled(this.active && !this.reviewing && !this.vm.status.busy)
            .onClick((): void => { this.confirm(false); })
            Button($r('app.string.ui_action_clear_cache'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
              .margin({ bottom: 4 }).enabled(this.active && !this.reviewing && this.vm.status.cacheCount > 0)
              .onClick((): void => { this.confirm(true); })
          }.width('100%')
        }
      }
      if (this.vm.status.phase === 'partial' || this.vm.status.phase === 'unavailable') {
        Text($r('app.string.library_partial')).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
      } else if (this.vm.status.phase === 'stopped') {
        Text($r('app.string.library_paused')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      }
      Divider().color($r('app.color.inset_stroke'))
      Row({ space: 12 }) {
        Text($r('app.string.library_exports')).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.vm.exportEnabled })
          .attributeModifier(new ControlMaterialModifier(this.mode, this.level)).hoverEffect(HoverEffect.Highlight)
          .constraintSize({ minWidth: 44, minHeight: 44 }).accessibilityText($r('app.string.library_exports'))
          .enabled(this.active && (this.vm.status.shared || this.vm.exportEnabled))
          .onChange((value: boolean): void => {
            if (!this.vm.chooseExport(value)) {
              this.getUIContext().getPromptAction().showToast({ message: $r('app.string.media_save_failed'),
                systemMaterial: UiSurface.dialogMaterial(this.mode, this.level) });
            }
          })
      }.width('100%')
      Text($r('app.string.library_privacy')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
    }.padding(14).width('100%').alignItems(HorizontalAlign.Start)
      .attributeModifier(new InsetSurfaceModifier())
  }
}
