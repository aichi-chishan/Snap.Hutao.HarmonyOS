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
  private readonly ids: Map<number, ChallengeEnemyVisual | undefined> = new Map<number, ChallengeEnemyVisual | undefined>();
  private readonly bossIcons: Set<string> = new Set<string>();
  private readonly names: Map<string, ChallengeEnemyVisual> = new Map<string, ChallengeEnemyVisual>();
  private readonly icons: Map<string, ChallengeEnemyVisual> = new Map<string, ChallengeEnemyVisual>();

  constructor(monsters: WikiMonsterMeta[]) {
    for (const monster of monsters) {
      const icon: string = ChallengeEnemyIndex.identifier(monster.icon);
      if (!icon) { continue; }
      const item: ChallengeEnemyVisual = new ChallengeEnemyVisual(monster.name || monster.canonicalName, icon);
      if (Number.isSafeInteger(monster.id) && monster.id > 0) {
        const prior: ChallengeEnemyVisual | undefined = this.ids.get(monster.id);
        if (!this.ids.has(monster.id)) { this.ids.set(monster.id, item); }
        else if (prior?.icon !== icon) { this.ids.set(monster.id, undefined); }
      }
      if (monster.type === 2) { this.bossIcons.add(icon); }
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

  resolve(name: string, icon: string, id: number, boss: boolean): ChallengeEnemyVisual {
    const indexed: ChallengeEnemyVisual | undefined = this.ids.get(id);
    const explicit: ChallengeEnemyVisual | undefined = this.icons.get(icon);
    if (indexed && explicit && indexed.icon !== explicit.icon) { return new ChallengeEnemyVisual(name); }
    const specified: ChallengeEnemyVisual | undefined = indexed ?? explicit;
    let match: ChallengeEnemyVisual | undefined = this.names.get(name.toLowerCase());
    let suffix: string = '';
    if (match === undefined) {
      // Hard Challenge appends a title. Only a complete, unambiguous local boss name
      // can establish an icon after removing the final Chinese title. Retain it for display.
      const dot: number = name.lastIndexOf('·');
      const ending: string = dot > 0 ? name.slice(dot) : '';
      const ordinary: boolean = ending === '·常形';
      if (ordinary || (boss && /^·[\u3400-\u9fff]{2,12}$/.test(ending))) {
        const base: ChallengeEnemyVisual | undefined = this.names.get(name.slice(0, dot).trim().toLowerCase());
        if (base?.icon && (ordinary || this.bossIcons.has(base.icon))) {
          suffix = ending;
          match = base;
        }
      }
    }
    if (indexed && match?.icon && indexed.icon !== match.icon) { return new ChallengeEnemyVisual(name); }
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

  static resolve(recordedName: string, recordedIcon: string, localeVersion: number,
    monsterId: number = 0, boss: boolean = false): Promise<ChallengeEnemyVisual> {
    const name: string = recordedName.trim();
    const icon: string = ChallengeEnemyIndex.identifier(recordedIcon);
    const id: number = Number.isSafeInteger(monsterId) && monsterId > 0 && monsterId <= 4294967295 ? monsterId : 0;
    if ((!name && !icon && !id) || localeVersion < ChallengeEnemyService.version) {
      return Promise.resolve(new ChallengeEnemyVisual(name));
    }
    if (ChallengeEnemyService.index === undefined || ChallengeEnemyService.version !== localeVersion) {
      ChallengeEnemyService.version = localeVersion;
      ChallengeEnemyService.index = ChallengeEnemyService.load();
    }
    const task: Promise<ChallengeEnemyIndex> = ChallengeEnemyService.index;
    return task.then((index: ChallengeEnemyIndex): ChallengeEnemyVisual => {
      if (task !== ChallengeEnemyService.index) { return new ChallengeEnemyVisual(name); }
      return index.resolve(name, icon, id, boss);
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
