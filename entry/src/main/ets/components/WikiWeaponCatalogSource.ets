import { WikiWeaponMeta } from '../service/WikiMetaService';

/** Both layouts keep stable weapon keys. Use only the batch notification API on this source. */
export class WikiWeaponCatalogSource implements IDataSource {
  private items: WikiWeaponMeta[] = [];
  private readonly listeners: DataChangeListener[] = [];

  totalCount(): number { return this.items.length; }
  getData(index: number): WikiWeaponMeta { return this.items[index]; }
  getItems(): WikiWeaponMeta[] { return this.items; }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) { this.listeners.push(listener); }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) { this.listeners.splice(index, 1); }
  }

  private publish(items: WikiWeaponMeta[], operation: DataOperation): void {
    this.items = items;
    for (const listener of this.listeners.slice()) { listener.onDatasetChange([operation]); }
  }

  notifyDataReload(items: WikiWeaponMeta[]): void {
    const reload: DataReloadOperation = { type: DataOperationType.RELOAD };
    this.publish(items, reload);
  }

  /** Filter results retain the original objects in sorted order. Only optimize a single change at one end. */
  updateFiltered(items: WikiWeaponMeta[]): void {
    const adding: boolean = items.length > this.items.length;
    const shorter: WikiWeaponMeta[] = adding ? this.items : items;
    const longer: WikiWeaponMeta[] = adding ? items : this.items;
    const count: number = longer.length - shorter.length;
    if (!longer.length) { return; }
    const start: number = shorter.length ? longer.indexOf(shorter[0]) : -1;
    if ((start !== 0 && start !== count) ||
      !shorter.every((item: WikiWeaponMeta, index: number): boolean => item === longer[start + index])) {
      this.notifyDataReload(items);
      return;
    }
    if (!count) { return; }
    const index: number = start === 0 ? shorter.length : 0;
    if (adding) {
      const add: DataAddOperation = { type: DataOperationType.ADD, index: index, count: count };
      this.publish(items, add);
    } else {
      const remove: DataDeleteOperation = { type: DataOperationType.DELETE, index: index, count: count };
      this.publish(items, remove);
    }
  }
}
