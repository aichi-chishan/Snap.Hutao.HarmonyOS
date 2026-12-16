import { WikiMetaService, WikiMonsterMeta } from './WikiMetaService';

/** Only local catalog identities may reach the image component. */
export class ChallengeEnemyVisual {
  readonly name: string;
  readonly icon: string;

  constructor(name: string, icon: string = '') {
    this.name = name;
    this.icon = icon;
  }
}

class ChallengeEnemyIndex {
  private readonly names: Map<string, ChallengeEnemyVisual> = new Map<string, ChallengeEnemyVisual>();
  private readonly icons: Map<string, ChallengeEnemyVisual> = new Map<string, ChallengeEnemyVisual>();

  constructor(monsters: WikiMonsterMeta[]) {
    for (const monster of monsters) {
      const icon: string = ChallengeEnemyIndex.identifier(monster.icon);
      if (!icon) { continue; }
      const item: ChallengeEnemyVisual = new ChallengeEnemyVisual(monster.name || monster.canonicalName, icon);
      this.addName(monster.name, item);
      this.addName(monster.canonicalName, item);
      const other: ChallengeEnemyVisual | undefined = this.icons.get(icon);
      // Several enemies can share a portrait. Its identifier alone cannot establish a unique name.
      this.icons.set(icon, other !== undefined && other.name !== item.name ? new ChallengeEnemyVisual('', icon) : item);
    }
  }

  static identifier(value: string): string {
    return /^UI_MonsterIcon_[A-Za-z0-9_]{1,180}(?:\.png)?$/.test(value) ? value.replace(/\.png$/, '') : '';
  }

  private addName(name: string, item: ChallengeEnemyVisual): void {
    if (!name) { return; }
    const key: string = name.trim().toLowerCase();
    if (!key) { return; }
    const other: ChallengeEnemyVisual | undefined = this.names.get(key);
    // A name such as 无相之水·召唤物 can refer to multiple distinct portraits.
    this.names.set(key, other !== undefined && other.icon !== item.icon ? new ChallengeEnemyVisual('') : item);
  }

  resolve(name: string, icon: string): ChallengeEnemyVisual {
    const specified: ChallengeEnemyVisual | undefined = this.icons.get(icon);
    let match: ChallengeEnemyVisual | undefined = this.names.get(name.toLowerCase());
    let suffix: string = '';
    if (match === undefined && name.endsWith('·常形')) {
      suffix = '·常形';
      match = this.names.get(name.slice(0, -suffix.length).trim().toLowerCase());
    }
    if (match?.icon && (!specified || specified.icon === match.icon)) {
      return new ChallengeEnemyVisual(match.name + suffix, match.icon);
    }
    if (specified) { return new ChallengeEnemyVisual(name || specified.name, specified.icon); }
    return new ChallengeEnemyVisual(name);
  }
}

/** Reuse one in-flight catalog and one index for the active UI locale. No archive data is cached here. */
export class ChallengeEnemyService {
  private static version: number = -1;
  private static index: Promise<ChallengeEnemyIndex> | undefined = undefined;

  static resolve(recordedName: string, recordedIcon: string, localeVersion: number): Promise<ChallengeEnemyVisual> {
    const name: string = recordedName.trim();
    const icon: string = ChallengeEnemyIndex.identifier(recordedIcon);
    if ((!name && !icon) || localeVersion < ChallengeEnemyService.version) {
      return Promise.resolve(new ChallengeEnemyVisual(name));
    }
    if (ChallengeEnemyService.index === undefined || ChallengeEnemyService.version !== localeVersion) {
      ChallengeEnemyService.version = localeVersion;
      ChallengeEnemyService.index = ChallengeEnemyService.load();
    }
    const task: Promise<ChallengeEnemyIndex> = ChallengeEnemyService.index;
    return task.then((index: ChallengeEnemyIndex): ChallengeEnemyVisual => {
      if (task !== ChallengeEnemyService.index) { return new ChallengeEnemyVisual(name); }
      return index.resolve(name, icon);
    }).catch((error: Error): ChallengeEnemyVisual => {
      if (task === ChallengeEnemyService.index) { ChallengeEnemyService.index = undefined; }
      throw error;
    });
  }

  private static async load(): Promise<ChallengeEnemyIndex> {
    const monsters: WikiMonsterMeta[] = await WikiMetaService.getMonsters();
    if (!monsters.length) { throw new Error('Monster catalog unavailable'); }
    return new ChallengeEnemyIndex(monsters);
  }
}
