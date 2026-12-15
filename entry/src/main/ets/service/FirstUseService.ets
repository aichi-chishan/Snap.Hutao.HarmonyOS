import { PreferencesStore } from '../data/prefs/PreferencesStore';

export enum SetupStage { HIDDEN = -1, WELCOME = 0, APPEARANCE = 1, IMAGES = 2, IMPORT = 3 }

/** Device-local progress. Existing installations do not get a first-run prompt after upgrading. */
export class FirstUseService {
  private static readonly KEY: string = 'setup.local.stage.v1';

  static stage(): SetupStage {
    try {
      const first: boolean = PreferencesStore.getLaunchTimes() === 1;
      const step: number = PreferencesStore.getNumber(FirstUseService.KEY,
        first ? SetupStage.WELCOME : SetupStage.HIDDEN);
      if (step === SetupStage.WELCOME && first) { return SetupStage.WELCOME; }
      if (step === SetupStage.APPEARANCE || step === SetupStage.IMAGES || step === SetupStage.IMPORT) { return step; }
    } catch (_) { /* A preferences failure must not prevent using the home page. */ }
    return SetupStage.HIDDEN;
  }

  static move(from: SetupStage, to: SetupStage): boolean {
    if (from === SetupStage.HIDDEN || from !== FirstUseService.stage()) { return false; }
    if (to !== SetupStage.HIDDEN && (to < SetupStage.APPEARANCE || to > SetupStage.IMPORT ||
      Math.abs(to - from) !== 1)) { return false; }
    try {
      PreferencesStore.setNumber(FirstUseService.KEY, to);
      return FirstUseService.stage() === to;
    } catch (_) { return false; }
  }
}
