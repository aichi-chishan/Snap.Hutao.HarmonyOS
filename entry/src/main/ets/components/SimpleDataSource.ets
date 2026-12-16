/**
 * SimpleDataSource.ets
 * 通用 IDataSource 实现：供 LazyForEach 长列表使用，支持整体刷新通知。
 */
export class SimpleDataSource<T> implements IDataSource {
  private items: T[] = [];
  private listeners: DataChangeListener[] = [];

  constructor(initial: T[]) {
    this.items = initial;
  }

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): T {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.push(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx: number = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  /** 整体替换数据并通知刷新 */
  notifyDataReload(items: T[]): void {
    this.items = items;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  /** Replace only the requested slot. The data owner must provide a distinct key for changed content. */
  replaceAt(index: number, item: T): void {
    if (!Number.isInteger(index) || index < 0 || index >= this.items.length) { return; }
    // Selection and detail marks can change the rendered key without replacing the underlying model.
    if (this.items[index] !== item) { this.items[index] = item; }
    for (const listener of this.listeners.slice()) { listener.onDataChange(index); }
  }

  getItems(): T[] {
    return this.items;
  }
}

/** A new source is mounted for each immutable snapshot. Project data only on demand. */
export class LazyProjection<T, U> implements IDataSource {
  private readonly items: T[];
  private readonly project: (item: T) => U;

  constructor(items: T[], project: (item: T) => U) {
    this.items = items;
    this.project = project;
  }

  totalCount(): number { return this.items.length; }
  getData(index: number): U { return this.project(this.items[index]); }
  registerDataChangeListener(_listener: DataChangeListener): void {}
  unregisterDataChangeListener(_listener: DataChangeListener): void {}
}
