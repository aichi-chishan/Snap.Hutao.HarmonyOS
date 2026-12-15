import { GameDataService, GameLanguageTableReader } from './GameDataService';
import { AppLocaleService } from './AppLocaleService';
import { GameTextCatalog, GameTextTokens } from '../model/GameTextCatalog';
import { Logger } from '../common/Logger';

/** One job per requested table, shared by the Wiki, achievement, and inventory projections.
 * A verified remote overlay remains eager and retains this very same bundled fallback. */
class LocalizedGameTables {
  readonly locale: string;
  readonly base: GameTextCatalog;
  catalog: GameTextCatalog;
  reader: GameLanguageTableReader | undefined = undefined;
  private requests: Map<string, Promise<void>> = new Map<string, Promise<void>>();

  constructor(locale: string, base: GameTextCatalog) {
    this.locale = locale;
    this.base = base;
    this.catalog = base;
  }

  private ensure(name: string, withTexts: boolean = true): Promise<void> {
    const read: GameLanguageTableReader | undefined = this.reader;
    if (read === undefined) { return Promise.resolve(); }
    const compact: boolean = name === 'avatar_meta.json' && !withTexts;
    const key: string = compact ? 'avatar:compact' : name;
    // A full read satisfies all callers. A full upgrade waits for any earlier compact job.
    const shared: Promise<void> | undefined = this.requests.get(name) ?? this.requests.get(key);
    if (shared !== undefined) { return shared; }
    const prior: Promise<void> | undefined = !compact && name === 'avatar_meta.json' ?
      this.requests.get('avatar:compact') : undefined;
    const job: Promise<void> = this.install(read, prior, name, compact).catch((error: Error): void => {
      this.requests.delete(key);
      throw error;
    });
    this.requests.set(key, job);
    return job;
  }

  private async install(read: GameLanguageTableReader, prior: Promise<void> | undefined,
    name: string, compact: boolean): Promise<void> {
    if (prior !== undefined) { await prior; }
    const text: string = await read(name, !compact);
    if (text.length > 0) { this.base.addTable(text, this.locale, name, prior !== undefined); }
  }

  async forTable(name: string, withTexts: boolean): Promise<GameTextCatalog> {
    if (this.reader !== undefined) {
      if (name === 'avatar_meta.json') {
        await Promise.all([this.ensure(name, withTexts), this.ensure('avatar_profile.json')]);
      } else {
        await this.ensure(name);
      }
    }
    return this.catalog;
  }
}

/** One language in memory; base game data remains pinned by GameDataService for this process. */
export class LocalizedGameDataService {
  private static locale: string = '';
  private static catalog: Promise<LocalizedGameTables> | undefined = undefined;
  private static resolved: GameTextCatalog | undefined = undefined;
  private static readonly fallbackTokens: GameTextTokens = new GameTextTokens();

  static current(): string { return AppLocaleService.current(); }

  static textTokens(): GameTextTokens {
    return LocalizedGameDataService.locale === LocalizedGameDataService.current()
      ? LocalizedGameDataService.resolved?.tokens ?? LocalizedGameDataService.fallbackTokens
      : LocalizedGameDataService.fallbackTokens;
  }

  static async names(table: string, locale: string = LocalizedGameDataService.current()): Promise<Map<number, string>> {
    return (await LocalizedGameDataService.display(table, locale, false)).names(table);
  }

  static async itemDescriptions(table: string, id: number, locale: string): Promise<string[]> {
    return (await LocalizedGameDataService.display(table, locale)).itemDescriptions(table, id);
  }

  private static load(locale: string): Promise<LocalizedGameTables> {
    // A superseded page may finish a captured-locale batch; it must not evict the active display catalog.
    if (locale !== LocalizedGameDataService.current()) { return LocalizedGameDataService.readCatalog(locale); }
    if (LocalizedGameDataService.locale !== locale || LocalizedGameDataService.catalog === undefined) {
      LocalizedGameDataService.locale = locale;
      LocalizedGameDataService.resolved = undefined;
      const loading: Promise<LocalizedGameTables> = LocalizedGameDataService.readCatalog(locale).then(
        (catalog: LocalizedGameTables): LocalizedGameTables => {
          if (LocalizedGameDataService.catalog === loading) { LocalizedGameDataService.resolved = catalog.catalog; }
          return catalog;
        });
      LocalizedGameDataService.catalog = loading;
    }
    return LocalizedGameDataService.catalog;
  }

  private static async readCatalog(locale: string): Promise<LocalizedGameTables> {
    let reader: GameLanguageTableReader | undefined = undefined;
    let tables: LocalizedGameTables | undefined = undefined;
    try {
      const layers: string[] = await GameDataService.readLanguageFiles(GameTextCatalog.fileName(locale),
        (read: GameLanguageTableReader): void => { reader = read; });
      for (let i: number = 0; i < layers.length; i++) {
        try {
          const layer: GameTextCatalog = GameTextCatalog.parse(layers[i], locale, tables?.catalog);
          if (tables === undefined) {
            tables = new LocalizedGameTables(locale, layer);
            if (i === 0) { tables.reader = reader; }
          } else {
            tables.catalog = layer;
          }
        } catch (error) {
          Logger.warn('LocalizedGameData', `language ${locale} invalid: ${(error as Error).message}`);
        }
      }
    } catch (error) {
      Logger.warn('LocalizedGameData', `language ${locale} unavailable: ${(error as Error).message}`);
    }
    return tables ?? new LocalizedGameTables(locale, new GameTextCatalog());
  }

  private static async display(table: string, locale: string, withTexts: boolean = true): Promise<GameTextCatalog> {
    return (await LocalizedGameDataService.load(locale)).forTable(table, withTexts);
  }

  static async readJson(name: string, locale: string = LocalizedGameDataService.current(),
    withAvatarTexts: boolean = true): Promise<Object> {
    // Await both branches together so either failure is observed, regardless of completion order.
    const results: Object[] = await Promise.all<Object>([
      LocalizedGameDataService.display(name, locale, withAvatarTexts), GameDataService.readMetadataFile(name, withAvatarTexts)
    ]);
    const document: Object = JSON.parse(results[1] as string) as Object;
    return (results[0] as GameTextCatalog).apply(name, document);
  }

  /** Use for display parsers; calculations/imports keep GameDataService.readMetadataFile. */
  static async readMetadataFile(name: string, locale: string = LocalizedGameDataService.current()): Promise<string> {
    return JSON.stringify(await LocalizedGameDataService.readJson(name, locale));
  }
}
