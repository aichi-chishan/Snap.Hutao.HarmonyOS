import { PreferencesStore } from '../data/prefs/PreferencesStore';

/** One global, device-local choice. No account, role, or form identifiers. */
export class DailyCardOptions {
  primary: string = 'expedition';
  secondary: string = 'coin';
  showNickname: boolean = true;
  showExtras: boolean = true;

  static copy(source: DailyCardOptions): DailyCardOptions {
    const copy: DailyCardOptions = new DailyCardOptions();
    copy.primary = source.primary;
    copy.secondary = source.secondary;
    copy.showNickname = source.showNickname;
    copy.showExtras = source.showExtras;
    return copy;
  }

  static same(left: DailyCardOptions, right: DailyCardOptions): boolean {
    return left.primary === right.primary && left.secondary === right.secondary &&
      left.showNickname === right.showNickname && left.showExtras === right.showExtras;
  }
}

export class DailyCardOptionsService {
  private static pending: Promise<void> | undefined = undefined;
  private static beforeWrite: DailyCardOptions | undefined = undefined;

  static isMetric(key: string): boolean {
    return key === 'expedition' || key === 'coin' || key === 'weekly' || key === 'transformer' || key === 'none';
  }

  static current(): DailyCardOptions {
    // Preferences.putSync is visible before flush completes. Readers must only see confirmed settings.
    if (DailyCardOptionsService.beforeWrite !== undefined) {
      return DailyCardOptions.copy(DailyCardOptionsService.beforeWrite);
    }
    const options: DailyCardOptions = new DailyCardOptions();
    try {
      const text: string = PreferencesStore.getString(PreferencesStore.KEY_DAILY_CARD_OPTIONS, '');
      if (typeof text !== 'string' || text.length === 0 || text.length > 1024) { return options; }
      const value: DailyCardOptions = JSON.parse(text) as DailyCardOptions;
      if (!value || typeof value !== 'object' || Array.isArray(value)) { return options; }
      if (DailyCardOptionsService.isMetric(value.primary)) { options.primary = value.primary; }
      if (DailyCardOptionsService.isMetric(value.secondary)) { options.secondary = value.secondary; }
      if (options.primary === options.secondary) { options.secondary = 'none'; }
      if (typeof value.showNickname === 'boolean') { options.showNickname = value.showNickname; }
      if (typeof value.showExtras === 'boolean') { options.showExtras = value.showExtras; }
    } catch (_) {
      // The form process can start before PreferencesStore, and an older preference can be malformed.
    }
    return options;
  }

  static async save(options: DailyCardOptions): Promise<void> {
    if (!options || !DailyCardOptionsService.isMetric(options.primary) || !DailyCardOptionsService.isMetric(options.secondary) ||
      (options.primary !== 'none' && options.primary === options.secondary) ||
      typeof options.showNickname !== 'boolean' || typeof options.showExtras !== 'boolean') {
      throw new Error('无效的桌面卡片设置');
    }
    const text: string = JSON.stringify(DailyCardOptions.copy(options));
    // Serialize the single key across windows. Even after a failed flush the next edit can proceed.
    const previous: Promise<void> | undefined = DailyCardOptionsService.pending;
    const persist: () => Promise<void> = (): Promise<void> => DailyCardOptionsService.write(text);
    const task: Promise<void> = previous === undefined ? persist() : previous.then(persist, persist);
    DailyCardOptionsService.pending = task;
    try { await task; }
    finally { if (DailyCardOptionsService.pending === task) { DailyCardOptionsService.pending = undefined; } }
  }

  private static async write(text: string): Promise<void> {
    DailyCardOptionsService.beforeWrite = DailyCardOptionsService.current();
    try {
      await PreferencesStore.saveDailyCardOptions(text);
      if (PreferencesStore.getString(PreferencesStore.KEY_DAILY_CARD_OPTIONS, '') !== text) {
        throw new Error('桌面卡片设置已更改');
      }
    } finally { DailyCardOptionsService.beforeWrite = undefined; }
  }
}
