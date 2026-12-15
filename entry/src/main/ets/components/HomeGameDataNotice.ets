import { AppButtonModifier, CardSurfaceModifier } from '../common/UiSurface';
import { GameDataService, GameDataUpdateStatus } from '../service/GameDataService';

/** 首页仅订阅共享任务。切走页面不打断更新，重试仍走完整快照校验。 */
@Component
export struct HomeGameDataNotice {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageLink('dismissedGameDataUpdate') dismissed: number = 0;
  @State private operation: number = 0;
  @State private phase: string = '';
  @State private percent: number = 0;
  @State private optionalFiles: number = 0;
  @State private canRetry: boolean = false;
  @State private canCancel: boolean = false;
  @State private settled: boolean = true;
  private unsubscribe: (() => void) | undefined = undefined;
  private generation: number = 0;

  aboutToAppear(): void {
    if (this.unsubscribe !== undefined) { return; }
    const generation: number = ++this.generation;
    this.unsubscribe = GameDataService.subscribeUpdate((status: GameDataUpdateStatus): void => {
      if (this.generation === generation && status.id >= this.operation) { this.applyStatus(status); }
    });
  }

  aboutToDisappear(): void {
    this.generation++;
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  private get message(): ResourceStr {
    switch (this.phase) {
      case 'preparing': return $r('app.string.ui_update_checking');
      case 'downloading': return $r('app.string.pack_loading', this.percent + '%');
      case 'validating': return $r('app.string.pack_validating');
      case 'cancelling': return $r('app.string.ui_settings_cancelling');
      case 'draining': return $r('app.string.pack_draining');
      case 'failed': return $r('app.string.pack_failed');
      case 'rejected': return $r('app.string.pack_incompatible');
      case 'completed': return $r('app.string.pack_saved');
      case 'pending': return $r('app.string.ui_settings_data_next_launch');
      default: return '';
    }
  }

  private applyStatus(status: GameDataUpdateStatus): void {
    let phase: string = status.state;
    if (phase === 'failed') {
      phase = GameDataService.isIncompatibleError(status.error) ? 'rejected' : status.settled ? 'failed' : 'draining';
    } else if (phase === 'completed' && GameDataService.getInstance().pendingState() !== 'remote') {
      phase = '';
    }
    // Keep a known incompatible automatic offer quiet. A manual rejection explains the cause once.
    if (phase !== this.phase) { this.phase = phase; }
    const percent: number = phase === 'downloading' && status.total > 0 ? Math.floor(100 * status.done / status.total) : 0;
    if (percent !== this.percent) { this.percent = percent; }
    const files: number = status.state === 'available' ? status.total : 0;
    if (files !== this.optionalFiles) { this.optionalFiles = files; }
    const retry: boolean = phase === 'failed' && status.settled;
    if (this.operation !== status.id) { this.operation = status.id; }
    if (this.canRetry !== retry) { this.canRetry = retry; }
    if (this.canCancel !== status.canCancel) { this.canCancel = status.canCancel; }
    if (this.settled !== status.settled) { this.settled = status.settled; }
  }

  private async retry(): Promise<void> {
    if (this.unsubscribe === undefined || !this.canRetry) { return; }
    const status: GameDataUpdateStatus = GameDataService.updateStatus();
    if (status.id !== this.operation || status.state !== 'failed' || !status.settled) { return; }
    const service: GameDataService = GameDataService.getInstance();
    if (service.pendingState() !== 'none') {
      this.phase = 'pending';
      this.canRetry = false;
      return;
    }
    const generation: number = this.generation;
    this.canRetry = false;
    try { await service.updateAll(undefined, status.automatic); }
    catch (_) {
      if (this.generation === generation) { this.applyStatus(GameDataService.updateStatus()); }
    }
  }

  private async cancel(): Promise<void> {
    if (this.unsubscribe === undefined || !this.canCancel) { return; }
    const generation: number = this.generation;
    try { await GameDataService.cancelUpdate(this.operation); }
    catch (_) {
      if (this.generation === generation) { this.applyStatus(GameDataService.updateStatus()); }
    }
  }

  build() {
    if ((this.message !== '' || this.optionalFiles > 0) && this.dismissed !== this.operation) {
      Row({ space: 8 }) {
        Text(this.optionalFiles > 0 ? $r('app.string.library_optional', this.optionalFiles) : this.message).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
        if (this.canRetry) {
          Button($r('app.string.common_retry'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(44).onClick((): void => { this.retry(); })
        }
        if (this.canCancel) {
          Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).onClick((): void => { this.cancel(); })
        } else if (this.settled) {
          Button('×', { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .padding(0).width(44).height(44).accessibilityText($r('app.string.ui_action_close'))
            .onClick((): void => { this.dismissed = this.operation; })
        }
      }.width('100%').padding(10).borderRadius($r('app.float.card_radius'))
        .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    }
  }
}
