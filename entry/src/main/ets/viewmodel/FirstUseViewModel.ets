import { FirstUseService, SetupStage } from '../service/FirstUseService';

export { SetupStage };

/** A hidden or replaced card cannot advance an active guide in another window. */
@Observed
export class FirstUseViewModel {
  step: SetupStage = SetupStage.HIDDEN;
  saving: boolean = false;
  failed: boolean = false;
  private active: boolean = false;
  private epoch: number = 0;
  private retryTarget: SetupStage = SetupStage.HIDDEN;

  attach(): void {
    const epoch: number = ++this.epoch;
    this.active = true;
    this.failed = false;
    this.step = FirstUseService.stage();
    const pending: Promise<boolean> | undefined = FirstUseService.pending();
    this.saving = pending !== undefined;
    if (pending !== undefined) {
      pending.then((): void => {
        if (!this.active || this.epoch !== epoch) { return; }
        this.step = FirstUseService.stage();
        this.saving = false;
      });
    }
  }

  detach(): void {
    this.epoch++;
    this.active = false;
    this.saving = false;
    this.failed = false;
  }

  async advance(): Promise<boolean> {
    switch (this.step) {
      case SetupStage.WELCOME: return this.move(SetupStage.APPEARANCE);
      case SetupStage.APPEARANCE: return this.move(SetupStage.IMAGES);
      case SetupStage.IMAGES: return this.move(SetupStage.IMPORT);
      case SetupStage.IMPORT: return this.finish();
      default: return false;
    }
  }

  async back(): Promise<boolean> {
    if (this.step === SetupStage.IMPORT) { return this.move(SetupStage.IMAGES); }
    if (this.step === SetupStage.IMAGES) { return this.move(SetupStage.APPEARANCE); }
    return false;
  }

  finish(): Promise<boolean> { return this.move(SetupStage.HIDDEN); }

  async retry(): Promise<boolean> {
    if (!this.failed) { return false; }
    return this.move(this.retryTarget);
  }

  private async move(to: SetupStage): Promise<boolean> {
    if (!this.active || this.saving || this.step === SetupStage.HIDDEN) { return false; }
    const epoch: number = this.epoch;
    const from: SetupStage = this.step;
    this.failed = false;
    this.saving = true;
    const saved: boolean = await FirstUseService.move(from, to);
    if (!this.active || this.epoch !== epoch) { return false; }
    this.step = FirstUseService.stage();
    this.saving = false;
    if (!saved && this.step === from) {
      this.retryTarget = to;
      this.failed = true;
    }
    return saved;
  }
}
