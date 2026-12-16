/** Visual feedback only. ArkUI owns the click, including keyboard and accessibility activation. */
export enum PressChange { None, Down, Release }

export class PressFeedback {
  private pointer: number | undefined = undefined;
  private startX: number = 0;
  private startY: number = 0;
  private static readonly DRAG_VP: number = 8;

  reset(): void { this.pointer = undefined; }

  private release(): PressChange {
    if (this.pointer === undefined) { return PressChange.None; }
    this.reset();
    return PressChange.Release;
  }

  update(event: TouchEvent): PressChange {
    if (event.type === TouchType.Cancel || event.touches.length > 1 || event.changedTouches.length > 1) {
      return this.release();
    }
    const touch: TouchObject | undefined = event.changedTouches.length > 0 ? event.changedTouches[0] :
      (event.touches.length > 0 ? event.touches[0] : undefined);
    if (!touch) { return this.release(); }
    if (event.type === TouchType.Down) {
      if (this.pointer !== undefined) {
        return this.pointer === touch.id ? PressChange.None : this.release();
      }
      if (!Number.isFinite(touch.windowX) || !Number.isFinite(touch.windowY)) { return PressChange.None; }
      this.pointer = touch.id;
      this.startX = touch.windowX;
      this.startY = touch.windowY;
      return PressChange.Down;
    }
    if (this.pointer === undefined || this.pointer !== touch.id) { return PressChange.None; }
    if (event.type === TouchType.Up) { return this.release(); }
    if (event.type !== TouchType.Move) { return PressChange.None; }

    // Local coordinates can shift when the card scales. Measure drag distance in window vp.
    const dx: number = touch.windowX - this.startX;
    const dy: number = touch.windowY - this.startY;
    if (!Number.isFinite(dx) || !Number.isFinite(dy) ||
      dx * dx + dy * dy >= PressFeedback.DRAG_VP * PressFeedback.DRAG_VP) {
      return this.release();
    }
    const width: number = Number(event.target.area.width);
    const height: number = Number(event.target.area.height);
    if (touch.x < 0 || touch.y < 0 || (width > 0 && touch.x >= width) || (height > 0 && touch.y >= height)) {
      return this.release();
    }
    return PressChange.None;
  }
}
