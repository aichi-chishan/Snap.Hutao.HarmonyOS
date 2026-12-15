/** Warm only a neighbouring native slide within cachedCount(1). Never reads an archive or commits a selection. */
export class HomeArchiveSwiper {
  readonly controller: SwiperController = new SwiperController();

  async preload(from: number, target: number, displayed: number, count: number): Promise<void> {
    if (displayed !== from || !Number.isInteger(target) || target < 0 || target >= count ||
      Math.abs(from - target) !== 1) { return; }
    try {
      await this.controller.preloadItems([target]);
    } catch (_) {
      // A reload can unmount Swiper between the animation callback and the controller call.
    }
  }
}
