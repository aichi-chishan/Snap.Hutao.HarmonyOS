import { GachaItemCount } from '../model/GachaStatistics';
import { SimpleDataSource } from './SimpleDataSource';

class GachaCollectionBand {
  readonly start: number;
  readonly rank: number;
  count: number = 0;
  constructor(start: number, rank: number) { this.start = start; this.rank = rank; }
}

export class GachaCollectionRow {
  readonly key: string;
  readonly rank: number;
  readonly count: number;
  readonly columns: number;
  readonly start: number;
  readonly end: number;
  readonly first: boolean;
  readonly last: boolean;
  private readonly entries: GachaItemCount[];

  constructor(key: string, band: GachaCollectionBand, start: number, columns: number, entries: GachaItemCount[]) {
    this.key = key;
    this.rank = band.rank;
    this.count = band.count;
    this.columns = columns;
    this.start = start;
    this.end = Math.min(start + columns, band.start + band.count);
    this.first = start === band.start;
    this.last = this.end === band.start + band.count;
    this.entries = entries;
  }

  /** Called only for a row requested by LazyForEach. No item copies during resizing. */
  visibleItems(): GachaItemCount[] { return this.entries.slice(this.start, this.end); }
}

/** A single List owns the viewport, including its transfer notices and rank headers. */
export class GachaCollectionRows extends SimpleDataSource<GachaCollectionRow> {
  private readonly kind: string;
  private entries: GachaItemCount[] | undefined = undefined;
  private bands: GachaCollectionBand[] = [];
  private generation: number = 0;
  private language: number = -1;
  private columns: number = 4;

  constructor(kind: string) { super([]); this.kind = kind; }

  /** GachaCollectionService already sorts by rank and then count. Index only contiguous boundaries. */
  update(entries: GachaItemCount[], language: number): void {
    if (entries === this.entries && language === this.language) { return; }
    if (entries !== this.entries) {
      this.entries = entries;
      const bands: GachaCollectionBand[] = [];
      for (let i: number = 0; i < entries.length; i++) {
        const rank: number = entries[i].rankType;
        if (!bands.length || bands[bands.length - 1].rank !== rank) { bands.push(new GachaCollectionBand(i, rank)); }
        bands[bands.length - 1].count++;
      }
      if (!bands.length) { bands.push(new GachaCollectionBand(0, 0)); }
      this.bands = bands;
    }
    this.language = language;
    this.generation++;
    this.project();
  }

  resize(width: number): void {
    if (!Number.isFinite(width) || width <= 0) { return; }
    // The measured List already excludes card padding. Reserve room for localized names and badges.
    const next: number = Math.max(1, Math.min(24, Math.floor(width / 78)));
    if (this.columns === next) { return; }
    this.columns = next;
    this.project();
  }

  private project(): void {
    const entries: GachaItemCount[] | undefined = this.entries;
    if (entries === undefined) { return; }
    const rows: GachaCollectionRow[] = [];
    const prefix: string = this.kind + '_' + this.generation + '_' + this.columns + '_';
    for (const band of this.bands) {
      const end: number = band.start + Math.max(1, band.count);
      for (let start: number = band.start; start < end; start += this.columns) {
        rows.push(new GachaCollectionRow(prefix + start, band, start, this.columns, entries));
      }
    }
    this.notifyDataReload(rows);
  }
}
