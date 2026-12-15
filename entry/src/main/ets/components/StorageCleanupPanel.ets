import { AppButtonModifier, UiSurface } from '../common/UiSurface';
import { StorageCleanupViewModel } from '../viewmodel/StorageCleanupViewModel';
import { DownloadLibraryViewModel } from '../viewmodel/DownloadLibraryViewModel';

@Component
export struct StorageCleanupPanel {
  @Prop @Watch('activeChanged') active: boolean = false;
  @Prop snapshots: boolean = false;
  @StorageProp('materialMode') private mode: number = 0;
  @StorageProp('materialLevel') private level: number = -1;
  @State private vm: StorageCleanupViewModel = new StorageCleanupViewModel();
  onChanged: () => void = (): void => {};
  private attached: boolean = false;

  aboutToAppear(): void { this.attached = true; }
  aboutToDisappear(): void { this.attached = false; this.vm.abandon(); }
  private activeChanged(): void { if (!this.active) { this.vm.abandon(); } }

  private title(): Resource {
    return this.snapshots ? $r('app.string.storage_old_versions') : $r('app.string.storage_review');
  }

  private preview(): Resource {
    const versions: string[] = this.vm.result.versions;
    if (this.snapshots) {
      const names: string = versions.slice(0, 4).join(' · ') + (versions.length > 4 ? ' …' : '');
      return $r('app.string.storage_old_preview', versions.length,
        DownloadLibraryViewModel.formatSize(this.vm.result.snapshotBytes), names);
    }
    return $r('app.string.storage_candidates', DownloadLibraryViewModel.formatSize(this.vm.result.iconBytes),
      DownloadLibraryViewModel.formatSize(this.vm.result.stageBytes), this.vm.result.count);
  }

  private statusText(): Resource {
    if (this.vm.status === 'retained') { return $r('app.string.storage_old_skipped'); }
    if (this.vm.status === 'empty') {
      return this.snapshots ? $r('app.string.storage_old_empty') : $r('app.string.storage_empty');
    }
    return this.snapshots ? $r('app.string.storage_old_unavailable') : $r('app.string.storage_busy');
  }

  private async review(): Promise<void> {
    if (!this.attached || !this.active || this.vm.busy || this.vm.reviewing) { return; }
    const token: number = await this.vm.inspect(this.snapshots);
    if (token === 0 || !this.attached || !this.active) { return; }
    let confirmed: boolean = false;
    try {
      const response = await this.getUIContext().getPromptAction().showDialog({
        title: this.title(), message: this.preview(),
        systemMaterial: UiSurface.dialogMaterial(this.mode, this.level),
        buttons: [
          { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
          { text: $r('app.string.ui_action_clear'), color: $r('app.color.danger_text') }
        ]
      });
      confirmed = response.index === 1;
    } catch (_) { confirmed = false; }
    const done: boolean = await this.vm.decide(token, confirmed && this.active && this.attached);
    if (done && this.attached && this.active) { this.onChanged(); }
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 12 }) {
        Column({ space: 5 }) {
          Text(this.title()).fontSize(14).fontColor($r('app.color.text_primary'))
          Text(this.snapshots ? $r('app.string.storage_old_versions_hint') : $r('app.string.storage_review_hint'))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.vm.busy) {
          LoadingProgress().width(24).height(24).color($r('app.color.app_primary'))
            .accessibilityText($r('app.string.ui_settings_processing'))
          Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
            .onClick((): void => { this.vm.abandon(); this.onChanged(); })
        } else {
          Button($r('app.string.storage_scan'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.mode, this.level)).constraintSize({ minHeight: 44 })
            .enabled(this.active && !this.vm.reviewing)
            .onClick((): void => { this.review(); })
        }
      }.width('100%')
      if (this.vm.status === 'done') {
        Text($r('app.string.storage_freed', DownloadLibraryViewModel.formatSize(this.vm.result.bytes())))
          .fontSize(13).fontColor($r('app.color.success_text'))
        if (this.vm.result.skipped > 0) {
          Text(this.snapshots ? $r('app.string.storage_old_skipped') : $r('app.string.media_unchecked', this.vm.result.skipped))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }
      } else if (this.vm.status.length > 0) {
        Text(this.statusText())
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
