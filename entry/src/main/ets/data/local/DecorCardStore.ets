import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { DecorArt, DecorInstance } from '../../model/DecorCard';

/** The extension reads two packaged directory listings, never the role or language tables. */
export class DecorFiles {
  readonly pictures: Set<string> = new Set<string>();
  readonly icons: Set<string> = new Set<string>();

  accepts(art: DecorArt): boolean {
    return Number.isSafeInteger(art.avatarId) && art.avatarId > 0 &&
      DecorArt.validLabels(art.name, art.title) &&
      this.pictures.has(art.picture) && this.icons.has(art.icon);
  }

  static async read(context: common.Context): Promise<DecorFiles> {
    const files: DecorFiles = new DecorFiles();
    const rows: string[][] = await Promise.all([
      context.resourceManager.getRawFileList('icons/NameCardPic'),
      context.resourceManager.getRawFileList('icons/AvatarIcon')
    ]);
    for (const file of rows[0]) {
      const path: string = file.replace(/^icons\/NameCardPic\//, '');
      if (/^UI_NameCardPic_[A-Za-z0-9_-]{1,128}_P\.png$/.test(path)) { files.pictures.add(path.slice(0, -4)); }
    }
    for (const file of rows[1]) {
      const path: string = file.replace(/^icons\/AvatarIcon\//, '');
      if (/^UI_AvatarIcon_[A-Za-z0-9_-]{1,128}\.png$/.test(path)) { files.icons.add(path.slice(0, -4)); }
    }
    if (!files.pictures.size || !files.icons.size) { throw new Error('无法读取随包卡片图片'); }
    return files;
  }
}

/** The durable value deliberately omits the form identity, host size and computed date. */
class DecorSelection {
  art: DecorArt;
  daily: boolean;
  artScale: number;
  blurRadius: number;
  rotationLabels?: Record<string, string[]>;

  constructor(entry: DecorInstance) {
    this.art = entry.art;
    this.daily = entry.daily;
    this.artScale = entry.artScale;
    this.blurRadius = entry.blurRadius;
    if (entry.daily && Object.keys(entry.rotationLabels).length > 0) { this.rotationLabels = entry.rotationLabels; }
  }
}

/** Both the UI and FormExtension use the entry module's databaseDir/rdb/hutao_decor.
 * Keep this device-local store separate from the application's business database and backup. */
export class DecorCardStore {
  private static database: Promise<relationalStore.RdbStore> | undefined = undefined;
  private static assets: Promise<DecorFiles> | undefined = undefined;
  private static readonly pending: Map<string, Promise<boolean>> = new Map<string, Promise<boolean>>();

  private static async open(context: common.Context): Promise<relationalStore.RdbStore> {
    const config: relationalStore.StoreConfig = {
      name: 'decor_cards.db', customDir: 'hutao_decor', securityLevel: relationalStore.SecurityLevel.S1
    };
    const db: relationalStore.RdbStore = await relationalStore.getRdbStore(context, config);
    await db.executeSql('CREATE TABLE IF NOT EXISTS decor_cards (' +
      'binding INTEGER PRIMARY KEY AUTOINCREMENT, form_id TEXT NOT NULL, kind TEXT NOT NULL, ' +
      'settings TEXT NOT NULL DEFAULT \'\', UNIQUE(form_id,kind))');
    return db;
  }

  private static db(context: common.Context): Promise<relationalStore.RdbStore> {
    if (!DecorCardStore.database) {
      DecorCardStore.database = DecorCardStore.open(context).catch((): relationalStore.RdbStore => {
        DecorCardStore.database = undefined;
        throw new Error('无法打开装饰卡片设置');
      });
    }
    return DecorCardStore.database;
  }

  static files(context: common.Context): Promise<DecorFiles> {
    if (!DecorCardStore.assets) {
      DecorCardStore.assets = DecorFiles.read(context).catch((): DecorFiles => {
        DecorCardStore.assets = undefined;
        throw new Error('无法读取随包卡片图片');
      });
    }
    return DecorCardStore.assets;
  }

  /** Queue before the first asynchronous lookup. Separate cards do not block each other. */
  static async serial(id: string, work: () => Promise<boolean>): Promise<boolean> {
    const previous: Promise<boolean> = DecorCardStore.pending.get(id) ?? Promise.resolve(true);
    const task: Promise<boolean> = previous.then(work, work);
    DecorCardStore.pending.set(id, task);
    try { return await task; }
    finally {
      if (DecorCardStore.pending.get(id) === task) { DecorCardStore.pending.delete(id); }
    }
  }

  static target(info: formInfo.RunningFormInfo): DecorInstance | undefined {
    if (!DecorInstance.validId(info.formId) || !DecorInstance.KINDS.includes(info.formName) ||
      (info.dimension !== 2 && info.dimension !== 3) || info.moduleName !== 'entry' ||
      info.abilityName !== 'DecorFormExtensionAbility') { return undefined; }
    const entry: DecorInstance = DecorInstance.initial(info.formName, info.dimension);
    entry.formId = info.formId;
    return entry;
  }

  static async current(id: string, kind: string): Promise<DecorInstance> {
    const info: formInfo.RunningFormInfo = await formProvider.getPublishedRunningFormInfoById(id);
    const target: DecorInstance | undefined = DecorCardStore.target(info);
    if (!target || target.formId !== id || (kind && kind !== target.kind)) {
      throw new Error('桌面卡片已变更，请重新选择');
    }
    return target;
  }

  /** Only the editor needs a stable binding. Previewing a temporary widget never creates a row. */
  static async read(context: common.Context, target: DecorInstance, bind: boolean): Promise<DecorInstance> {
    const db: relationalStore.RdbStore = await DecorCardStore.db(context);
    if (bind) {
      await db.executeSql('INSERT INTO decor_cards(form_id,kind) SELECT ?,? WHERE NOT EXISTS ' +
        '(SELECT 1 FROM decor_cards WHERE form_id=? AND kind=?)', [target.formId, target.kind, target.formId, target.kind]);
    }
    const entry: DecorInstance = DecorInstance.initial(target.kind, target.dimension);
    entry.formId = target.formId;
    const rs: relationalStore.ResultSet = await db.querySql('SELECT binding,settings FROM decor_cards WHERE form_id=? AND kind=?',
      [entry.formId, entry.kind]);
    let raw: string = '';
    try {
      if (!rs.goToFirstRow()) { return entry; }
      entry.binding = rs.getLong(rs.getColumnIndex('binding'));
      raw = rs.getString(rs.getColumnIndex('settings'));
    } finally { rs.close(); }
    if (!raw || raw.length > 8192) { return entry; }
    let saved: DecorSelection;
    try { saved = JSON.parse(raw) as DecorSelection; }
    catch (_) { return entry; }
    if (!saved || !saved.art || !(await DecorCardStore.files(context)).accepts(saved.art)) { return entry; }
    const art: DecorArt = new DecorArt();
    art.avatarId = saved.art.avatarId;
    art.name = saved.art.name;
    art.title = saved.art.title;
    art.icon = saved.art.icon;
    art.picture = saved.art.picture;
    art.birth = DecorArt.birthLabel(saved.art.birth) ? saved.art.birth : '';
    entry.art = art;
    entry.daily = saved.daily === true && entry.kind !== 'CharacterBirthday';
    if (entry.daily && saved.rotationLabels) {
      for (const kind of DecorInstance.KINDS) {
        const id: string = String(DecorArt.preset(kind).avatarId);
        const pair: string[] | undefined = saved.rotationLabels[id];
        if (Array.isArray(pair) && pair.length === 2 && DecorArt.validLabels(pair[0], pair[1])) {
          entry.rotationLabels[id] = [pair[0], pair[1]];
        }
      }
    }
    if (DecorInstance.validScale(saved.artScale)) { entry.artScale = saved.artScale; }
    if (DecorInstance.validBlur(saved.blurRadius)) { entry.blurRadius = saved.blurRadius; }
    return entry;
  }

  static async write(context: common.Context, entry: DecorInstance): Promise<void> {
    const db: relationalStore.RdbStore = await DecorCardStore.db(context);
    const where: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('decor_cards');
    where.equalTo('binding', entry.binding);
    where.equalTo('form_id', entry.formId);
    where.equalTo('kind', entry.kind);
    const values: relationalStore.ValuesBucket = { 'settings': JSON.stringify(new DecorSelection(entry)) };
    if (await db.update(values, where) !== 1) { throw new Error('桌面卡片已变更，请重新选择'); }
  }

  static async remove(context: common.Context, id: string): Promise<void> {
    await DecorCardStore.serial(id, async (): Promise<boolean> => {
      const db: relationalStore.RdbStore = await DecorCardStore.db(context);
      await db.executeSql('DELETE FROM decor_cards WHERE form_id=?', [id]);
      return true;
    });
  }

  /** Re-read after an OS write. A slower publisher in another process cannot restore superseded artwork. */
  static async publish(context: common.Context, id: string, kind: string, live: () => boolean,
    expectedBinding: number = 0): Promise<boolean> {
    try {
      if (!live()) { return false; }
      let target: DecorInstance = await DecorCardStore.current(id, kind);
      if (!live()) { return false; }
      let entry: DecorInstance = await DecorCardStore.read(context, target, false);
      if (expectedBinding && entry.binding !== expectedBinding) { return false; }
      while (live()) {
        const payload: Record<string, string> = entry.payload();
        await formProvider.updateForm(id, formBindingData.createFormBindingData(payload));
        if (!live()) { return false; }
        target = await DecorCardStore.current(id, target.kind);
        if (!live()) { return false; }
        entry = await DecorCardStore.read(context, target, false);
        if (JSON.stringify(entry.payload()) === JSON.stringify(payload)) {
          return live() && (!expectedBinding || entry.binding === expectedBinding);
        }
      }
    } catch (_) { /* The editor keeps the saved preference for a later system update. */ }
    return false;
  }
}
