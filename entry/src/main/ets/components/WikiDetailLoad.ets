import { FrameCallback, UIContext } from '@kit.ArkUI';

class WikiDetailFrame extends FrameCallback {
  private readonly start: () => void;
  constructor(start: () => void) { super(); this.start = start; }
  onIdle(_remaining: number): void { this.start(); }
}

/** One detail per catalog. A hidden selection keeps its data but never starts a read. */
export class WikiDetailLoad {
  private revision: number = 0;
  private queued: boolean = false;
  private visible: boolean = false;
  private started: boolean = false;
  private pending: (() => void) | undefined = undefined;
  private completions: Array<() => void> = [];

  isVisible(): boolean { return this.visible; }

  /** Reuse an already scheduled frame for the final selection, never its previous results. */
  replace(): void {
    this.pending = undefined;
    this.started = false;
    this.completions = [];
  }

  detach(): void {
    this.replace();
    this.visible = false;
    this.revision++;
    this.queued = false;
  }

  /** Call only after checking the request's identity and sequence. */
  publish(update: () => void): void {
    if (this.visible) { update(); }
    else { this.completions.push(update); }
  }

  sync(visible: boolean, context: UIContext, start: () => void): void {
    this.visible = visible;
    if (!visible) { this.pending = undefined; return; }
    const completions: Array<() => void> = this.completions;
    this.completions = [];
    for (const update of completions) { update(); }
    if (this.started) { return; }
    this.pending = start;
    if (this.queued) { return; }
    this.queued = true;
    const revision: number = this.revision;
    const run = (): void => {
      if (revision !== this.revision) { return; }
      this.queued = false;
      const task: (() => void) | undefined = this.pending;
      this.pending = undefined;
      if (!this.visible || !task || this.started) { return; }
      this.started = true;
      task();
    };
    try { context.postFrameCallback(new WikiDetailFrame(run)); }
    catch (_) { run(); }
  }
}
