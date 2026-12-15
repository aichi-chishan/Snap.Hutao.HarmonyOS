import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { Logger } from '../common/Logger';

/** Windows LayoutSwitch stores one explicit layout choice across achievement archives. */
export class AchievementLayoutService {
  private static readonly KEY: string = 'Control.PanelSelector.AchievementPage.AchievementGoals';

  static useGrid(): boolean {
    try {
      return PreferencesStore.isReady() && PreferencesStore.getString(AchievementLayoutService.KEY, 'List') === 'Grid';
    } catch (_) {
      Logger.warn('AchievementLayout', 'Could not read the saved achievement view');
      return false;
    }
  }

  static save(grid: boolean): void {
    if (!PreferencesStore.isReady()) { return; }
    try {
      PreferencesStore.setString(AchievementLayoutService.KEY, grid ? 'Grid' : 'List');
    } catch (_) {
      Logger.warn('AchievementLayout', 'Could not save the achievement view');
    }
  }
}
