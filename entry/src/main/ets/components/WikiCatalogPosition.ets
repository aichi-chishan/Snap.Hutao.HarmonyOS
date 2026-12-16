import { FrameCallback, UIContext } from '@kit.ArkUI';

class WikiSelectionFrame extends FrameCallback {
  private readonly position: () => void;
  constructor(position: () => void) { super(); this.position = position; }
  onIdle(_remaining: number): void { this.position(); }
}

/** List and Grid never share a scroller. Resolve the current selection after a layout or filter change. */
export class WikiCatalogPosition {
  readonly list: Scroller = new Scroller();
  readonly grid: Scroller = new Scroller();
  private visible: Scroller | undefined = undefined;
  private revision: number = 0;
  private queued: boolean = false;
  private readonly indexOf: (grid: boolean) => number;

  constructor(indexOf: (grid: boolean) => number) { this.indexOf = indexOf; }

  detach(): void {
    this.revision++;
    this.visible = undefined;
    this.queued = false;
  }

  visibility(scroller: Scroller, shown: boolean, context: UIContext): void {
    if (!shown) {
      if (this.visible === scroller) { this.detach(); }
      return;
    }
    if (this.visible === scroller) { return; }
    this.detach();
    this.visible = scroller;
    this.reveal(context);
  }

  reveal(context: UIContext): void {
    const target: Scroller | undefined = this.visible;
    if (this.queued || !target) { return; }
    const revision: number = this.revision;
    this.queued = true;
    try {
      context.postFrameCallback(new WikiSelectionFrame((): void => {
        if (this.revision !== revision || this.visible !== target) { return; }
        this.queued = false;
        const index: number = this.indexOf(target === this.grid);
        if (index < 0) { return; }
        if (index === 0) {
          // A freshly mounted List/Grid is often already at the first row. Avoid restarting its idle prefetch.
          try {
            const rect: RectResult = target.getItemRect(0);
            if (rect.width > 0 && rect.height > 0 && rect.y === 0) { return; }
          } catch (_) { /* Missing layout information falls back to the ordinary reveal. */ }
        }
        try { target.scrollToIndex(index, false, ScrollAlign.CENTER); }
        catch (_) { /* The destination can be unmounted during a window transition. */ }
      }));
    } catch (_) { this.queued = false; }
  }
}
