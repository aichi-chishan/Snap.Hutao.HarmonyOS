import { GachaItem } from '../model/GachaItem';
import { GachaEventMeta } from './WikiMetaService';
import { UigfService } from './UigfService';

/** 同一原始池号内按开始时间排列。前缀最晚结束时间单调，允许期次重叠或嵌套。 */
class GachaEventWindow {
  readonly event: GachaEventMeta;
  readonly latestEnd: number;

  constructor(event: GachaEventMeta, latestEnd: number) {
    this.event = event;
    this.latestEnd = latestEnd;
  }
}

/** 总览和期次列表共用归属规则。301/400 分开匹配，一条记录最多归入一个期次。 */
export class GachaEventIndex {
  private readonly groups: Map<number, GachaEventMeta[]> = new Map<number, GachaEventMeta[]>();
  private readonly timezone: number;
  private readonly windows: Map<number, GachaEventWindow[]> = new Map<number, GachaEventWindow[]>();

  constructor(events: GachaEventMeta[], timezone: number) {
    this.timezone = timezone;
    for (const event of events) {
      if (!Number.isFinite(event.from) || !Number.isFinite(event.to) || event.from > event.to) { continue; }
      const group: GachaEventMeta[] | undefined = this.groups.get(event.type);
      if (group === undefined) { this.groups.set(event.type, [event]); }
      else { group.push(event); }
    }
  }

  private forType(type: number): GachaEventWindow[] {
    const cached: GachaEventWindow[] | undefined = this.windows.get(type);
    if (cached !== undefined) { return cached; }
    const events: GachaEventMeta[] = this.groups.get(type) ?? [];
    this.groups.delete(type);
    events.sort((left: GachaEventMeta, right: GachaEventMeta): number => left.from - right.from);
    const result: GachaEventWindow[] = [];
    let latest: number = Number.NEGATIVE_INFINITY;
    for (const event of events) {
      latest = Math.max(latest, event.to);
      result.push(new GachaEventWindow(event, latest));
    }
    this.windows.set(type, result);
    return result;
  }

  find(item: GachaItem): GachaEventMeta | undefined {
    const rows: GachaEventWindow[] = this.forType(item.gachaType);
    if (rows.length === 0) { return undefined; }
    let time: number;
    try {
      const utc: string = UigfService.normalizeTime(item.time, this.timezone, 0);
      time = Date.parse(utc.replace(' ', 'T') + 'Z');
    } catch (_) {
      return undefined;
    }
    if (!Number.isFinite(time)) { return undefined; }
    // 找到第一个结束时间不早于记录的期次。若它还未开始，记录落在空档。
    let low: number = 0;
    let high: number = rows.length;
    while (low < high) {
      const mid: number = Math.floor((low + high) / 2);
      if (rows[mid].latestEnd < time) { low = mid + 1; }
      else { high = mid; }
    }
    return low < rows.length && rows[low].event.from <= time ? rows[low].event : undefined;
  }
}
