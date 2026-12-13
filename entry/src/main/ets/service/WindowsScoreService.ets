import { PreferencesStore } from '../data/prefs/PreferencesStore';
import { BackpackScoreProfile, BackpackScoreSettings } from '../model/BackpackScore';
import { WindowsImportError, WindowsImportIssue } from '../model/WindowsArchive';
import { WindowsScores } from '../model/WindowsScores';
import { BackpackScoreService } from './BackpackScoreService';

export class WindowsScoreService {
  private static assigned(avatarId: number): boolean {
    return PreferencesStore.getString(BackpackScoreService.characterKey(avatarId), '').length > 0 ||
      PreferencesStore.getNumber(`relic.score.algorithm.${avatarId}`, -1) !== -1;
  }

  private static same(left: BackpackScoreProfile, right: BackpackScoreProfile): boolean {
    return left.preset === right.preset && left.name === right.name &&
      left.weights.every((weight: number, index: number): boolean => weight === right.weights[index]);
  }

  /** No writes during preview. Existing profiles and per-character choices take precedence. */
  static plan(scores: WindowsScores): void {
    const raw: string = PreferencesStore.getString(BackpackScoreService.KEY, '');
    const settings: BackpackScoreSettings = BackpackScoreService.load();
    if (settings.warning) { throw new WindowsImportError(WindowsImportIssue.Conflict); }
    scores.expected = raw;
    scores.additions = 0;
    scores.assignments = 0;
    scores.values = {};
    const options: Map<string, string> = new Map<string, string>();
    for (const profile of scores.profiles) {
      const option: string = 'saved:' + profile.id;
      if (WindowsScores.defaultSeed(profile)) { options.set(option, 'preset:0'); continue; }
      const existing: BackpackScoreProfile | undefined = settings.profiles.find(
        (p: BackpackScoreProfile): boolean => p.id === profile.id);
      if (existing !== undefined && !WindowsScoreService.same(existing, profile)) {
        throw new WindowsImportError(WindowsImportIssue.Conflict);
      }
      options.set(option, option);
      if (existing !== undefined) { continue; }
      if (settings.profiles.length >= 100) { throw new WindowsImportError(WindowsImportIssue.TooLarge); }
      settings.profiles.push(BackpackScoreProfile.clone(profile));
      if (!raw && scores.active === profile.id) { settings.activeId = profile.id; }
      scores.additions++;
    }
    if (scores.additions > 0) {
      settings.revision++;
      const encoded: string = JSON.stringify(settings);
      if (encoded.length > 65536 || !Number.isSafeInteger(settings.revision)) {
        throw new WindowsImportError(WindowsImportIssue.TooLarge);
      }
      scores.values[BackpackScoreService.KEY] = encoded;
    }
    for (const choice of scores.choices) {
      if (WindowsScoreService.assigned(choice.avatarId)) { continue; }
      // A deleted Windows profile can leave a dangling option. Never bind it to a similarly named local profile.
      const option: string = choice.option.startsWith('saved:') ? (options.get(choice.option) ?? '') : choice.option;
      if (!option) { continue; }
      scores.values[BackpackScoreService.characterKey(choice.avatarId)] = option;
      scores.assignments++;
    }
  }

  static async commit(scores: WindowsScores): Promise<number> {
    if (PreferencesStore.getString(BackpackScoreService.KEY, '') !== scores.expected) {
      throw new WindowsImportError(WindowsImportIssue.Changed);
    }
    for (const choice of scores.choices) {
      const key: string = BackpackScoreService.characterKey(choice.avatarId);
      if (scores.values[key] && WindowsScoreService.assigned(choice.avatarId)) {
        throw new WindowsImportError(WindowsImportIssue.Changed);
      }
    }
    const count: number = scores.additions + scores.assignments;
    if (count > 0) {
      try { await PreferencesStore.saveImportedScores(scores.values); }
      catch (_) { throw new WindowsImportError(WindowsImportIssue.Write); }
    }
    return count;
  }
}
