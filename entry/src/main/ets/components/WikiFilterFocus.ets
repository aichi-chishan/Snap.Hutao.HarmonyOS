import { KeyCode } from '@kit.InputKit';

/** The input keeps native focus. Only a plain Backspace in an empty input starts navigating chips. */
@Observed
export class WikiFilterFocus {
  readonly scroller: Scroller = new Scroller();
  selected: string = '';
  private hasRange: boolean = false;

  /** Keep the field focusable when all slots are used. TextInput accepts at most 2^31 - 1 characters. */
  static inputLength(full: boolean): number { return full ? 0 : 2147483647; }

  textSelection(start: number, end: number): void {
    this.hasRange = start !== end;
    if (this.hasRange) { this.clear(); }
  }

  clear(): boolean {
    if (!this.selected) { return false; }
    this.selected = '';
    return true;
  }

  reset(): void { this.clear(); this.hasRange = false; }

  handle(event: KeyEvent, keys: () => string[], remove: (key: string) => void): boolean {
    if (this.hasRange || event.type !== KeyType.Down || event.metaKey !== 0 || !event.getModifierKeyState) {
      return false;
    }
    const back: boolean = event.keyCode === KeyCode.KEYCODE_DEL;
    const forward: boolean = event.keyCode === KeyCode.KEYCODE_FORWARD_DEL;
    const left: boolean = event.keyCode === KeyCode.KEYCODE_DPAD_LEFT;
    const right: boolean = event.keyCode === KeyCode.KEYCODE_DPAD_RIGHT;
    if (!back && (!this.selected || (!forward && !left && !right))) { return false; }
    try {
      if (event.getModifierKeyState(['Ctrl']) || event.getModifierKeyState(['Shift']) ||
        event.getModifierKeyState(['Alt'])) { return false; }
    } catch (_) { return false; }

    const order: string[] = keys();
    const index: number = order.indexOf(this.selected);
    if (!order.length || (index < 0 && this.selected.length > 0)) {
      this.clear();
      return false;
    }
    if (index >= 0 && (back || forward)) {
      this.clear();
      remove(order[index]);
    } else {
      const next: number = index < 0 ? order.length - 1 : left ? Math.max(0, index - 1) : index + 1;
      this.selected = order[next] ?? '';
      if (this.selected) {
        try { this.scroller.scrollToIndex(next, false, ScrollAlign.CENTER); }
        catch (_) { /* A layout change can briefly detach the horizontal list. */ }
      }
    }
    event.stopPropagation();
    return true;
  }
}
