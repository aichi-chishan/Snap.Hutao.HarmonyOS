import { PreferencesStore } from '../data/prefs/PreferencesStore';

export enum SetupStage { HIDDEN = -1, WELCOME = 0, APPEARANCE = 1, IMAGES = 2, IMPORT = 3 }

/** Device-local progress. Existing installations do not get a first-run prompt after upgrading. */
export class FirstUseService {
  private static readonly KEY: string = 'setup.local.stage.v1';
  private static writing: Promise<boolean> | undefined = undefined;
  private static previous: SetupStage = SetupStage.HIDDEN;

  static pending(): Promise<boolean> | undefined { return FirstUseService.writing; }

  static stage(): SetupStage {
    // getSync already sees putSync while flush is pending. A newly mounted guide must wait for the commit.
    if (FirstUseService.writing !== undefined) { return FirstUseService.previous; }
    try {
      const first: boolean = PreferencesStore.getLaunchTimes() === 1;
      const step: number = PreferencesStore.getNumber(FirstUseService.KEY,
        first ? SetupStage.WELCOME : SetupStage.HIDDEN);
      if (step === SetupStage.WELCOME && first) { return SetupStage.WELCOME; }
      if (step === SetupStage.APPEARANCE || step === SetupStage.IMAGES || step === SetupStage.IMPORT) { return step; }
    } catch (_) { /* A preferences failure must not prevent using the home page. */ }
    return SetupStage.HIDDEN;
  }

  static async move(from: SetupStage, to: SetupStage): Promise<boolean> {
    // Another visible guide may have started the same transition. Resync after it commits, without replaying.
    const pending: Promise<boolean> | undefined = FirstUseService.writing;
    if (pending !== undefined) {
      await pending;
      return false;
    }
    if (from === SetupStage.HIDDEN || from !== FirstUseService.stage()) { return false; }
    if (to !== SetupStage.HIDDEN && (to < SetupStage.APPEARANCE || to > SetupStage.IMPORT ||
      Math.abs(to - from) !== 1)) { return false; }
    FirstUseService.previous = from;
    const writing: Promise<boolean> = PreferencesStore.saveLocalChoice(FirstUseService.KEY, to)
      .catch((): boolean => false)
      .finally((): void => { FirstUseService.writing = undefined; });
    FirstUseService.writing = writing;
    return writing;
  }
}
