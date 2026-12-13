import { BackpackScoreProfile } from './BackpackScore';

export class WindowsScoreChoice {
  avatarId: number;
  option: string;

  constructor(avatarId: number, option: string) {
    this.avatarId = avatarId;
    this.option = option;
  }
}

/** Explicitly selected scoring preferences, isolated from the Windows settings and account tables. */
export class WindowsScores {
  static readonly SEED: string = '01d3d65e-56db-4730-9474-575f65133fba';
  profiles: BackpackScoreProfile[] = [];
  choices: WindowsScoreChoice[] = [];
  active: string = '';
  expected: string = '';
  additions: number = 0;
  assignments: number = 0;
  values: Record<string, string> = {};

  static localId(sourceId: string): string { return 'windows_' + sourceId.toLowerCase(); }

  static defaultSeed(profile: BackpackScoreProfile): boolean {
    if (profile.id !== WindowsScores.localId(WindowsScores.SEED) || profile.name || profile.preset !== 0) { return false; }
    const standard: BackpackScoreProfile = BackpackScoreProfile.create(0);
    return profile.weights.every((weight: number, index: number): boolean => weight === standard.weights[index]);
  }
}
