/**
 * MiyoliveCode.ets
 * 前瞻直播兑换码（对齐 Windows Web\Hoyolab\Takumi\Event\Miyolive\CodeWrapper）。
 */
export class MiyoliveCode {
  title: string = '';
  code: string = '';
  img: string = '';
  /** 活动提供的秒级时间，不能据此判定兑换是否仍可用。 */
  toGetTime: number = 0;

  /** Decode display entities once, never treat the result as markup or transform the copyable code. */
  private static titleText(text: string): string {
    return text.replace(/&(?:amp|lt|gt|quot|apos|nbsp|#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6});/g, (entity: string): string => {
      switch (entity) {
        case '&amp;': return '&';
        case '&lt;': return '<';
        case '&gt;': return '>';
        case '&quot;': return '"';
        case '&apos;': return "'";
        case '&nbsp;': return '\u00a0';
      }
      const hex: boolean = entity.charAt(2).toLowerCase() === 'x';
      const value: number = Number.parseInt(entity.slice(hex ? 3 : 2, -1), hex ? 16 : 10);
      if (value < 32 || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff)) { return entity; }
      return String.fromCodePoint(value);
    });
  }

  static fromJson(obj: Object): MiyoliveCode {
    const rec = obj as Record<string, Object>;
    const c: MiyoliveCode = new MiyoliveCode();
    c.title = MiyoliveCode.titleText(String(rec['title'] ?? ''));
    c.code = String(rec['code'] ?? '');
    c.img = String(rec['img'] ?? '');
    c.toGetTime = Number(rec['to_get_time'] ?? 0);
    return c;
  }
}
