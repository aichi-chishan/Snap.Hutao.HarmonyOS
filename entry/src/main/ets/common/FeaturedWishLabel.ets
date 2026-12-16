import { gachaRecordPoolLabel } from './GachaPoolLabel';
import { WishHistoryInterval, WishHistoryItem, WishHistoryPool } from '../model/WishHistory';
import { WishHistoryService } from '../service/WishHistoryService';

/** Text for public banner history. Personal pulls and forecast estimates have no role in these labels. */
export class FeaturedWishLabel {
  static countdown(item: WishHistoryItem, now: number): Resource {
    const interval: WishHistoryInterval = WishHistoryService.interval(item, now);
    if (interval.days < 0) { return $r('app.string.featured_unknown_time'); }
    if (interval.active) {
      if (interval.days === 0) { return $r('app.string.featured_under_day'); }
      return interval.days === 1 ? $r('app.string.featured_last_day') :
        $r('app.string.featured_days_left', interval.days);
    }
    if (interval.days === 0) { return $r('app.string.featured_just_ended'); }
    return interval.days === 1 ? $r('app.string.featured_day_ago') :
      $r('app.string.featured_days_ago', interval.days);
  }

  static count(count: number): Resource {
    return count === 1 ? $r('app.string.featured_once') : $r('app.string.featured_times', count);
  }

  static period(pool?: WishHistoryPool): ResourceStr {
    if (!pool) { return $r('app.string.featured_unknown_time'); }
    if (!pool.version.trim()) {
      return pool.order > 0 ? $r('app.string.featured_unknown_phase', pool.order) :
        $r('app.string.featured_unknown_time');
    }
    if (pool.order === 1) { return $r('app.string.featured_first', pool.version); }
    if (pool.order === 2) { return $r('app.string.featured_second', pool.version); }
    return pool.order > 0 ? $r('app.string.featured_phase', pool.version, pool.order) : pool.version;
  }

  static poolType(type: number): ResourceStr {
    return type === 301 || type === 400 || type === 302 || type === 500 ? gachaRecordPoolLabel(type) :
      $r('app.string.featured_pool_other', type);
  }
}
