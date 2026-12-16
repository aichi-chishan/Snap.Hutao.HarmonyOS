import { CharacterConstellationReference } from '../model/CharacterConstellationCatalog';
import { WikiTermCatalog, WikiTermFile, WikiTermSource, WikiTermTarget } from '../model/WikiTerm';
import { CharacterConstellationService } from '../service/CharacterConstellationService';
import { WikiMetaService } from '../service/WikiMetaService';
import { WikiTermService } from '../service/WikiTermService';

export class WikiTermPart {
  text: string;
  key: string;
  constructor(text: string, key: string = '') { this.text = text; this.key = key; }
}

export class WikiTermDocument {
  revision: number;
  target: WikiTermTarget;
  parts: WikiTermPart[] = [];
  links: WikiTermPart[] = [];
  needsTerms: boolean = false;
  needsTalents: boolean = false;

  constructor(revision: number, target: WikiTermTarget) {
    this.revision = revision;
    this.target = target;
  }
}

/** One visible block owns its local navigation stack. No definition changes the selected avatar, skill or level. */
@Observed
export class WikiTermViewModel {
  private static readonly LIMIT: number = 8;
  private serial: number = 0;
  private source: WikiTermSource = new WikiTermSource();
  private names?: WikiTermFile;
  private talents?: CharacterConstellationReference[];
  private history: WikiTermDocument[] = [];
  root: WikiTermDocument = new WikiTermDocument(0, new WikiTermTarget('', '', ''));
  detail: WikiTermDocument | undefined = undefined;
  failed: boolean = false;
  private pending: number = -1;

  reset(source: WikiTermSource, raw: string): void {
    this.close();
    this.source = source;
    this.talents = undefined;
    this.root = this.render(new WikiTermTarget('', '', raw));
  }

  close(): void {
    this.history = [];
    this.detail = undefined;
    this.failed = false;
    this.pending = -1;
  }

  private resolve(key: string): WikiTermTarget | undefined {
    if (!/^(?:[NSP]|TE?)[1-9]\d{0,9}$/.test(key)) { return undefined; }
    if (key.startsWith('N')) {
      return this.names ? WikiTermCatalog.lookup(this.source, key, this.names) : undefined;
    }
    if (key.startsWith('T')) {
      return this.talents ? WikiTermSource.talent(this.source, key, this.talents) : undefined;
    }
    return this.source.skills.find((entry: WikiTermTarget): boolean => entry.key === key);
  }

  private addLink(doc: WikiTermDocument, key: string, label: string): void {
    if (label.trim().length === 0 || this.history.length >= WikiTermViewModel.LIMIT || key === doc.target.key ||
      this.history.some((prev: WikiTermDocument): boolean => prev.target.key === key)) {
      doc.parts.push(new WikiTermPart(label));
      return;
    }
    if (/^N[1-9]\d{0,9}$/.test(key) && !this.names &&
      (this.source.locale === 'zh-Hans' || this.source.locale === 'en')) { doc.needsTerms = true; }
    if (/^TE?[1-9]\d{0,9}$/.test(key) && !this.talents) { doc.needsTalents = true; }
    const item: WikiTermTarget | undefined = this.resolve(key);
    if (!item || !item.name || !item.description || (doc.target.key.length > 0 && item.description === this.root.target.description) ||
      (key.startsWith('TE') && label.trim() !== WikiMetaService.cleanText(item.name)) ||
      item.description === doc.target.description) {
      doc.parts.push(new WikiTermPart(label));
      return;
    }
    doc.parts.push(new WikiTermPart(label, key));
    if (!doc.links.some((part: WikiTermPart): boolean => part.key === key)) {
      doc.links.push(new WikiTermPart(WikiMetaService.cleanText(item.name), key));
    }
  }

  private render(target: WikiTermTarget): WikiTermDocument {
    const doc: WikiTermDocument = new WikiTermDocument(++this.serial, target);
    const raw: string = target.description;
    if (!raw.includes('{LINK#')) {
      doc.parts.push(new WikiTermPart(WikiMetaService.cleanText(raw)));
      return doc;
    }
    // Clean the whole description before splitting. Trimming individual spans loses English word boundaries.
    const text: string = WikiMetaService.linkedText(raw);
    const pattern: RegExp = /\{LINK#([^{}]*)\}|\{\/LINK\}|\(\/LINK\)/g;
    let start: number = 0;
    let key: string = '';
    let match: RegExpExecArray | null = pattern.exec(text);
    while (match !== null) {
      const label: string = text.substring(start, match.index);
      const opens: boolean = match[1] !== undefined;
      if (label.length > 0) {
        if (key && !opens) { this.addLink(doc, key, label); }
        else { doc.parts.push(new WikiTermPart(label)); }
      }
      key = opens ? match[1] : '';
      start = pattern.lastIndex;
      match = pattern.exec(text);
    }
    if (start < text.length) { doc.parts.push(new WikiTermPart(text.substring(start))); }
    return doc;
  }

  /** Defer supplemental reads until the description is visible and actually references N or T. */
  async enrich(): Promise<void> {
    const doc: WikiTermDocument = this.detail ?? this.root;
    if (this.pending === doc.revision || (!doc.needsTerms && !doc.needsTalents)) { return; }
    const avatarId: number = this.source.avatarId;
    const current = (): boolean => (this.detail ?? this.root).revision === doc.revision && this.pending === doc.revision;
    this.pending = doc.revision;
    this.failed = false;
    try {
      if (doc.needsTerms) {
        const names: WikiTermFile = await WikiTermService.load();
        if (!current()) { return; }
        this.names = names;
      }
      if (doc.needsTalents) {
        const refs: Record<string, CharacterConstellationReference[]> = await CharacterConstellationService.load();
        if (!current()) { return; }
        this.talents = refs[String(avatarId)] ?? [];
      }
    } catch (_) {
      if (current()) { this.failed = true; }
    } finally {
      if (current()) {
        this.pending = -1;
        if (this.detail) { this.detail = this.render(doc.target); }
        else { this.root = this.render(doc.target); }
      }
    }
  }

  open(revision: number, key: string): boolean {
    const doc: WikiTermDocument = this.detail ?? this.root;
    if (revision !== doc.revision || !doc.links.some((part: WikiTermPart): boolean => part.key === key) ||
      this.history.length >= WikiTermViewModel.LIMIT) { return false; }
    const target: WikiTermTarget | undefined = this.resolve(key);
    if (!target) { return false; }
    if (this.detail) { this.history = this.history.concat(this.detail); }
    this.failed = false;
    this.pending = -1;
    this.detail = this.render(target);
    return true;
  }

  hasBack(): boolean { return this.history.length > 0; }

  back(): void {
    if (!this.hasBack()) { return; }
    const previous: WikiTermDocument = this.history[this.history.length - 1];
    this.history = this.history.slice(0, -1);
    this.failed = false;
    this.pending = -1;
    this.detail = this.render(previous.target);
  }
}
