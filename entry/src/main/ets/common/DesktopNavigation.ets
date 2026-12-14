import { KeyCode } from '@kit.InputKit';

/** 只处理当前焦点路径上的快捷键。Tab、Enter、空格和输入法仍由原生控件处理。 */
export class DesktopNavigation {
  static readonly CONTENT: string = 'shell-content';
  // 顺序对应 Index.sideNav，含滚动区域后的账号按钮与设置。
  private static readonly ORDER: number[] = [0, 16, 14, 1, 2, 3, 4, 17, 5, 6, 7, 8, 9, 10, 11, 12, 13];

  static id(index: number): string {
    // 旅行札记、祈愿历史由页内入口打开，侧栏没有独立按钮。
    return 'shell-nav-' + (DesktopNavigation.ORDER.includes(index) ? index : 0).toString();
  }

  static movement(index: number): FocusMovement {
    const position: number = DesktopNavigation.ORDER.indexOf(index);
    const step: FocusMovement = {};
    if (position > 0) { step.up = DesktopNavigation.id(DesktopNavigation.ORDER[position - 1]); }
    if (position >= 0 && position + 1 < DesktopNavigation.ORDER.length) {
      step.down = DesktopNavigation.id(DesktopNavigation.ORDER[position + 1]);
    }
    return step;
  }

  private static matches(event: KeyEvent, code: KeyCode, ctrl: boolean): boolean {
    if (event.type !== KeyType.Down || event.keyCode !== code || event.metaKey !== 0 ||
      event.getModifierKeyState === undefined) { return false; }
    try {
      return event.getModifierKeyState(['Ctrl']) === ctrl && !event.getModifierKeyState(['Alt']) &&
        !event.getModifierKeyState(['Shift']);
    } catch (_) { return false; }
  }

  static isPaneChange(event: KeyEvent): boolean {
    return DesktopNavigation.matches(event, KeyCode.KEYCODE_F6, false);
  }

  static isEscape(event: KeyEvent): boolean {
    return DesktopNavigation.matches(event, KeyCode.KEYCODE_ESCAPE, false);
  }

  static isFind(event: KeyEvent): boolean {
    return DesktopNavigation.matches(event, KeyCode.KEYCODE_F, true);
  }

  static isRefresh(event: KeyEvent): boolean {
    return DesktopNavigation.matches(event, KeyCode.KEYCODE_F5, false) ||
      DesktopNavigation.matches(event, KeyCode.KEYCODE_R, true);
  }
}

/** Focus after the narrow detail view has returned to its list. Cancel on detach or a newer request. */
export class SearchFocus {
  private timer: number = -1;
  private generation: number = 0;

  cancel(): void {
    if (this.timer >= 0) { clearTimeout(this.timer); }
    this.timer = -1;
    this.generation++;
  }

  request(activate: () => void): void {
    this.cancel();
    const generation: number = this.generation;
    this.timer = setTimeout((): void => {
      if (this.generation !== generation) { return; }
      this.timer = -1;
      activate();
    }, 0);
  }
}

/** Local to one Index instance. A late detach must never remove a newer page's handler. */
export class EmbeddedBack {
  private readonly handlers: Map<number, () => boolean> = new Map<number, () => boolean>();

  attach(index: number, handler: () => boolean): () => void {
    this.handlers.set(index, handler);
    return (): void => {
      if (this.handlers.get(index) === handler) { this.handlers.delete(index); }
    };
  }

  consume(index: number): boolean {
    const handler: (() => boolean) | undefined = this.handlers.get(index);
    return handler !== undefined && handler();
  }

  clear(): void { this.handlers.clear(); }
}
