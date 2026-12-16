import { CharacterConstellationReference } from './CharacterConstellationCatalog';

export interface WikiTermDefinition {
  name: string;
  description: string;
}

export class WikiTermTarget implements WikiTermDefinition {
  name: string;
  description: string;
  key: string;
  groupId: number = 0;
  canonical: string = '';
  icon: string = '';

  constructor(key: string, name: string, description: string) {
    this.key = key;
    this.name = name;
    this.description = description;
  }
}

/** Deliberately excludes the per-level parameter series and the rest of the avatar catalog. */
export class WikiTermSource {
  avatarId: number = 0;
  locale: string = '';
  skills: WikiTermTarget[] = [];
  talents: WikiTermTarget[] = [];

  static talent(source: WikiTermSource, key: string, references: CharacterConstellationReference[]): WikiTermTarget | undefined {
    const prefix: string = key.startsWith('TE') ? 'TE' : 'T';
    const index: number = references.findIndex((item: CharacterConstellationReference): boolean => prefix + item.id === key);
    const target: WikiTermTarget | undefined = source.talents[index];
    if (!target || target.icon !== references[index].icon || target.canonical !== references[index].name) { return undefined; }
    // A TE reference in an enhanced description needs the corresponding localized supplement, never the ordinary text.
    const text: string | undefined = prefix === 'TE' ? references[index].special?.[source.locale] : target.description;
    return text ? new WikiTermTarget(key, target.name, text) : undefined;
  }
}

export interface WikiTermFile {
  schema: number;
  upstreamRevision: string;
  parameters: Record<string, number[]>;
  terms: Record<string, Record<string, WikiTermDefinition>>;
}

export class WikiTermCatalog {
  static parse(text: string, revision: string): WikiTermFile {
    const file: WikiTermFile = JSON.parse(text) as WikiTermFile;
    if (!file || file.schema !== 1 || file.upstreamRevision !== revision || !file.parameters ||
      !file.terms || typeof file.terms !== 'object' || Array.isArray(file.terms) ||
      typeof file.parameters !== 'object' || Array.isArray(file.parameters) || Object.keys(file.terms).length === 0) {
      throw new Error('Invalid Wiki term catalog');
    }
    for (const id of Object.keys(file.parameters)) {
      const values: number[] = file.parameters[id];
      if (!/^[1-9]\d{0,9}$/.test(id) || !Array.isArray(values) || !values.length ||
        !values.every((value: number): boolean => Number.isFinite(value))) { throw new Error('Invalid Wiki parameters'); }
    }
    for (const id of Object.keys(file.terms)) {
      const pair: Record<string, WikiTermDefinition> = file.terms[id];
      if (!/^[1-9]\d{0,9}$/.test(id) || !pair) { throw new Error('Invalid Wiki term id'); }
      for (const locale of ['zh-Hans', 'en']) {
        const term: WikiTermDefinition = pair[locale];
        if (!term || typeof term.name !== 'string' || !term.name || typeof term.description !== 'string' ||
          !term.description) { throw new Error('Invalid Wiki term text'); }
      }
    }
    return file;
  }

  /** PARAM indexes start at 1. Both normal and innate talents can supply a proud skill group. */
  static lookup(source: WikiTermSource, key: string, file: WikiTermFile): WikiTermTarget | undefined {
    if (!/^N[1-9]\d{0,9}$/.test(key) || (source.locale !== 'zh-Hans' && source.locale !== 'en')) { return undefined; }
    const term: WikiTermDefinition | undefined = file.terms[key.substring(1)]?.[source.locale];
    if (!term) { return undefined; }
    let missing: boolean = false;
    const text: string = term.description.replace(/\{PARAM#P([1-9]\d{0,9})\|([1-9]\d{0,2})S(\d{1,6})(?::I)?\}/g,
      (_all: string, id: string, index: string, factor: string): string => {
        const groupId: number = Math.floor(Number(id) / 100);
        const value: number | undefined = file.parameters[id]?.[Number(index) - 1];
        if (value === undefined || !source.skills.some((skill: WikiTermTarget): boolean => skill.groupId === groupId)) {
          missing = true;
          return '';
        }
        return String(Number((value * Number(factor)).toPrecision(6)));
      });
    // Never display a plausible sentence with an omitted number.
    if (missing || text.includes('{PARAM#')) { return undefined; }
    return new WikiTermTarget(key, term.name, text);
  }
}
