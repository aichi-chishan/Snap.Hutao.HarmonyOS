import { FirstUseService, SetupStage } from '../service/FirstUseService';

export { SetupStage };

/** A hidden or replaced card cannot advance an active guide in another window. */
@Observed
export class FirstUseViewModel {
  step: SetupStage = SetupStage.HIDDEN;
  private active: boolean = false;

  attach(): void {
    this.active = true;
    this.step = FirstUseService.stage();
  }

  detach(): void { this.active = false; }

  advance(): boolean {
    switch (this.step) {
      case SetupStage.WELCOME: return this.move(SetupStage.APPEARANCE);
      case SetupStage.APPEARANCE: return this.move(SetupStage.IMAGES);
      case SetupStage.IMAGES: return this.move(SetupStage.IMPORT);
      case SetupStage.IMPORT: return this.finish();
      default: return false;
    }
  }

  back(): boolean {
    if (this.step === SetupStage.IMPORT) { return this.move(SetupStage.IMAGES); }
    if (this.step === SetupStage.IMAGES) { return this.move(SetupStage.APPEARANCE); }
    return false;
  }

  finish(): boolean { return this.move(SetupStage.HIDDEN); }

  private move(to: SetupStage): boolean {
    if (!this.active || this.step === SetupStage.HIDDEN) { return false; }
    const saved: boolean = FirstUseService.move(this.step, to);
    this.step = saved ? to : FirstUseService.stage();
    return saved;
  }
}
