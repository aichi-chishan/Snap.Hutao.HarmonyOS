import { AppButtonModifier, CardSurfaceModifier } from '../common/UiSurface';
import { GameDataService, GameDataUpdateStatus } from '../service/GameDataService';

/** 首页仅订阅共享任务。切走页面不打断更新，重试仍走完整快照校验。 */
@Component
export struct HomeGameDataNotice {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageLink('dismissedGameDataUpdate') dismissed: number = 0;
  @State private operation: number = 0;
  @State private message: string = '';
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

  private applyStatus(status: GameDataUpdateStatus): void {
    let message: string = '';
    if (status.state === 'preparing') {
      message = '正在检查游戏数据';
    } else if (status.state === 'downloading') {
      const percent: number = status.total > 0 ? Math.floor(100 * status.done / status.total) : 0;
      message = `正在更新游戏数据 · ${percent}%`;
    } else if (status.state === 'validating') {
      message = '正在校验游戏数据';
    } else if (status.state === 'cancelling') {
      message = '正在取消游戏数据更新';
    } else if (status.state === 'failed') {
      message = status.settled ? '游戏数据更新未完成，仍可使用本地数据' : '更新失败，正在结束下载';
    } else if (status.state === 'completed' && GameDataService.getInstance().pendingState() === 'remote') {
      message = '游戏数据已校验，下次启动生效';
    }
    // 更新器可为每个文件发出多次通知，只把可见变化发布给 ArkUI。
    const files: number = status.state === 'available' ? status.total : 0;
    if (files !== this.optionalFiles) { this.optionalFiles = files; }
    const retry: boolean = status.state === 'failed' && status.settled;
    if (this.operation !== status.id) { this.operation = status.id; }
    if (this.message !== message) { this.message = message; }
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
      this.message = '已有待生效的游戏数据，请重启应用后再试';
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
    if ((this.message.length > 0 || this.optionalFiles > 0) && this.dismissed !== this.operation) {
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
