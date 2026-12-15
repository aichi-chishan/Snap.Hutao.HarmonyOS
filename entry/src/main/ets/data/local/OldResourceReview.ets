import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppContextProvider } from '../../common/AppContext';
import { BundledIconCache } from './BundledIconCache';
import { GameDataManifestPolicy, ItemType } from '../remote/GameDataManifestPolicy';
import { HarmonySnapshotIo } from '../remote/HarmonySnapshotIo';

const OLD_ICON_GROUPS: string[] = ['AchievementIcon', 'AvatarIcon', 'Bg', 'EquipIcon', 'GachaAvatarIcon', 'IconElement',
  'ItemIcon', 'Mark', 'MonsterIcon', 'NameCardIcon', 'NameCardPic', 'RelicIcon', 'Skill', 'Talent'];

class OldResourceFile {
  relative: string;
  stamp: string;
  size: number;
  staging: boolean;
  constructor(relative: string, info: fileIo.Stat, staging: boolean) {
    this.relative = relative;
    this.stamp = OldResourceFile.identity(info);
    this.size = info.size;
    this.staging = staging;
  }

  static identity(info: fileIo.Stat): string {
    return `${info.ino}:${info.size}:${info.mtimeNs ?? info.mtime}:${info.ctimeNs ?? info.ctime}`;
  }
}

export class OldResourceSummary {
  iconBytes: number = 0;
  stageBytes: number = 0;
  snapshotBytes: number = 0;
  versions: string[] = [];
  count: number = 0;
  skipped: number = 0;
  bytes(): number { return this.iconBytes + this.stageBytes + this.snapshotBytes; }
}

/** One review owns a bounded set of file identities. No directory is deleted, including an empty one. */
export class OldResourceReview {
  private readonly files: OldResourceFile[] = [];
  private readonly cache: string = AppContextProvider.getCacheDir();
  private readonly data: string = AppContextProvider.getFilesDir();
  private readonly staging: string = 'gamedata/cohort-v1/staging';
  private version: string = '';
  private remaining: number = 60000;
  private confirmed: boolean = false;
  private ready: boolean = false;

  private root(stage: boolean): string { return stage ? this.data : this.cache; }
  private prefix(stage: boolean): string { return stage ? this.staging : 'rawicons'; }

  private static directory(info: fileIo.Stat): boolean { return info.isDirectory() && !info.isSymbolicLink(); }

  /** Legacy releases wrote directly under Category/. Only current allow-listed categories participate. */
  private oldVersion(first: string): boolean {
    return first !== this.version && (/^[0-9]{1,12}-[0-9]{10,16}$/.test(first) ||
      (this.version.startsWith('assets-') && /^assets-[0-9a-f]{64}$/.test(first)));
  }

  private accepts(relative: string, stage: boolean, folder: boolean): boolean {
    if (relative.length > 400 || /[\s\\]/.test(relative)) { return false; }
    const parts: string[] = relative.split('/');
    if (parts.some((name: string): boolean => name === '' || name === '.' || name === '..' ||
      !/^[A-Za-z0-9_.-]+$/.test(name))) { return false; }
    if (!stage) {
      if (parts[0] === this.version) { return false; }
      const tagged: boolean = this.oldVersion(parts[0]);
      if (tagged && parts.length === 1) { return folder; }
      const category: number = tagged ? 1 : 0;
      if (!OLD_ICON_GROUPS.includes(parts[category])) { return false; }
      if (folder) { return parts.length === category + 1; }
      return parts.length === category + 2 && /^[A-Za-z0-9_-]{1,251}\.png$/.test(parts[category + 1]);
    }
    if (!GameDataManifestPolicy.validId(parts[0])) { return false; }
    if (folder) {
      return parts.length === 1 || (parts.length === 2 && (parts[1] === 'metadata' || parts[1] === 'icons')) ||
        (parts.length === 3 && parts[1] === 'icons' && /^[A-Za-z0-9_]+$/.test(parts[2]));
    }
    if (parts.length === 2 && parts[1] === 'complete.json') { return true; }
    const file: string = parts.slice(1).join('/');
    try { GameDataManifestPolicy.validatePath(file, parts[1] === 'icons' ? ItemType.Icon : ItemType.Text); }
    catch (_) { return false; }
    return true;
  }

  /** Walk parents explicitly, never following a substituted symlink. */
  private async checkedParent(stage: boolean, inner: string = ''): Promise<string> {
    let path: string = this.root(stage);
    if (!path || !OldResourceReview.directory(await fileIo.lstat(path))) { throw new Error('Storage unavailable'); }
    const suffix: string = this.prefix(stage) + (inner ? '/' + inner : '');
    for (const name of suffix.split('/')) {
      path += '/' + name;
      if (!OldResourceReview.directory(await fileIo.lstat(path))) { throw new Error('Unsafe directory'); }
    }
    return path;
  }

  private async collect(stage: boolean, current: () => boolean, result: OldResourceSummary): Promise<void> {
    const folders: string[] = [''];
    while (folders.length > 0) {
      if (!current()) { throw new Error('Scan cancelled'); }
      const inner: string = folders.pop() ?? '';
      let directory: string;
      let names: string[];
      try {
        directory = await this.checkedParent(stage, inner);
        names = await fileIo.listFile(directory, { recursion: false, listNum: this.remaining + 1 });
      } catch (error) {
        if ((error as BusinessError).code !== 13900002) { result.skipped++; }
        continue;
      }
      this.remaining -= names.length;
      if (this.remaining < 0) { throw new Error('Too many temporary files'); }
      for (const raw of names) {
        if (!current()) { throw new Error('Scan cancelled'); }
        const name: string = raw.startsWith('/') ? raw.slice(1) : raw;
        if (!name || name.includes('/')) { continue; }
        const relative: string = inner ? inner + '/' + name : name;
        const mayEnter: boolean = this.accepts(relative, stage, true);
        if (!mayEnter && !this.accepts(relative, stage, false)) { continue; }
        try {
          const info: fileIo.Stat = await fileIo.lstat(directory + '/' + name);
          if (info.isSymbolicLink()) { continue; }
          if (mayEnter && info.isDirectory()) { folders.push(relative); }
          else if (!mayEnter && info.isFile() && Number.isSafeInteger(info.size) && info.size >= 0) {
            this.files.push(new OldResourceFile(relative, info, stage));
            if (stage) { result.stageBytes += info.size; } else { result.iconBytes += info.size; }
            result.count++;
          }
        } catch (_) { result.skipped++; }
      }
    }
  }

  async inspect(current: () => boolean): Promise<OldResourceSummary> {
    if (this.version || this.confirmed) { throw new Error('Review already used'); }
    const result: OldResourceSummary = new OldResourceSummary();
    this.version = await BundledIconCache.installedBundle();
    if (!this.version.startsWith('run-')) { await this.collect(false, current, result); }
    else { result.skipped++; }
    await this.collect(true, current, result);
    if (!current()) { throw new Error('Review expired'); }
    this.ready = true;
    return result;
  }

  /** Only files already moved into staging and listed in the confirmed receipt are eligible. */
  async removeRetired(id: string, relative: string, stamp: string, current: () => boolean): Promise<boolean> {
    if (!GameDataManifestPolicy.validId(id) || this.data !== AppContextProvider.getFilesDir()) { return false; }
    return this.removeMatching(id + '/' + relative, stamp, true, current);
  }

  private async removeMatching(relative: string, stamp: string, stage: boolean, current: () => boolean): Promise<boolean> {
    if (!current() || !this.accepts(relative, stage, false)) { return false; }
    const slash: number = relative.lastIndexOf('/');
    if (slash < 1) { return false; }
    const folder: string = await this.checkedParent(stage, relative.slice(0, slash));
    const path: string = folder + relative.slice(slash);
    const info: fileIo.Stat = await fileIo.lstat(path);
    if (!current() || info.isSymbolicLink() || !info.isFile() || OldResourceFile.identity(info) !== stamp) { return false; }
    await fileIo.unlink(path);
    return true;
  }

  async execute(current: () => boolean): Promise<OldResourceSummary> {
    if (!this.ready || this.confirmed || !current()) { throw new Error('Review expired'); }
    this.confirmed = true;
    if (this.cache !== AppContextProvider.getCacheDir() || this.data !== AppContextProvider.getFilesDir() ||
      this.version !== await BundledIconCache.installedBundle() || !current()) { throw new Error('Application changed'); }
    const result: OldResourceSummary = new OldResourceSummary();
    const store: HarmonySnapshotIo = new HarmonySnapshotIo(this.data);
    let lock: fileIo.File | undefined = undefined;
    try {
      if (this.files.some((file: OldResourceFile): boolean => file.staging)) { lock = store.acquire(); }
      for (const file of this.files) {
        if (!current()) { break; }
        try {
          if (!await this.removeMatching(file.relative, file.stamp, file.staging, current)) { result.skipped++; continue; }
          result.count++;
          if (file.staging) { result.stageBytes += file.size; } else { result.iconBytes += file.size; }
        } catch (_) { result.skipped++; }
      }
    } finally {
      if (lock !== undefined) { store.release(lock); }
    }
    return result;
  }
}
