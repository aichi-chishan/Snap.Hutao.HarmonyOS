/**
 * Keep raw JSON values, including unknown extension numbers, losslessly. Parsing a ulong
 * with JSON.parse and re-stringifying it would silently destroy its final digits.
 * Syntax is checked first; the bounded structural walk also rejects duplicate keys.
 */
export class InterchangeJson {
  static byteLength(text: string): number {
    let bytes: number = 0;
    for (let i: number = 0; i < text.length; i++) {
      const code: number = text.charCodeAt(i);
      if (code < 128) { bytes++; }
      else if (code < 2048) { bytes += 2; }
      else if (code >= 55296 && code <= 56319 && i + 1 < text.length &&
        text.charCodeAt(i + 1) >= 56320 && text.charCodeAt(i + 1) <= 57343) { bytes += 4; i++; }
      else { bytes += 3; }
    }
    return bytes;
  }

  static fields(text: string): Map<string, string> {
    const raw: string = text.trim();
    if (raw[0] !== '{' || raw[raw.length - 1] !== '}') { throw new Error('应为 JSON 对象'); }
    const result: Map<string, string> = new Map<string, string>();
    let pos: number = 1;
    while (pos < raw.length - 1) {
      while (/\s/.test(raw[pos])) { pos++; }
      if (raw[pos] === '}') { break; }
      const keyEnd: number = InterchangeJson.stringEnd(raw, pos);
      const key: string = JSON.parse(raw.substring(pos, keyEnd)) as string;
      if (result.has(key)) { throw new Error(`JSON 字段重复：${key}`); }
      pos = keyEnd;
      while (/\s/.test(raw[pos])) { pos++; }
      if (raw[pos++] !== ':') { throw new Error('JSON 字段缺少冒号'); }
      const end: number = InterchangeJson.valueEnd(raw, pos);
      result.set(key, raw.substring(pos, end).trim());
      pos = end;
      if (raw[pos] === ',') { pos++; }
    }
    return result;
  }

  static elements(text: string, limit: number = Number.MAX_SAFE_INTEGER): string[] {
    const result: string[] = [];
    InterchangeJson.forEachElement(text, (value: string): void => { result.push(value); }, limit);
    return result;
  }

  static forEachElement(text: string, visit: (value: string, index: number) => void,
    limit: number = Number.MAX_SAFE_INTEGER): void {
    const raw: string = text.trim();
    if (raw[0] !== '[' || raw[raw.length - 1] !== ']') { throw new Error('应为 JSON 数组'); }
    let index: number = 0;
    let pos: number = 1;
    while (pos < raw.length - 1) {
      while (/\s/.test(raw[pos])) { pos++; }
      if (raw[pos] === ']') { break; }
      if (index >= limit) { throw new Error(`文件条目超过 ${limit} 项`); }
      const end: number = InterchangeJson.valueEnd(raw, pos);
      visit(raw.substring(pos, end).trim(), index++);
      pos = end;
      if (raw[pos] === ',') { pos++; }
    }
  }

  static object(fields: Map<string, string>): string {
    const pairs: string[] = [];
    fields.forEach((value: string, key: string) => pairs.push(`${JSON.stringify(key)}:${value}`));
    return `{${pairs.join(',')}}`;
  }

  static validate(text: string, depth: number = 0): void {
    if (depth > 64) { throw new Error('JSON 嵌套超过 64 层'); }
    if (depth === 0) { JSON.parse(text); }
    const raw: string = text.trim();
    if (raw[0] === '{') {
      InterchangeJson.fields(raw).forEach((value: string) => InterchangeJson.validate(value, depth + 1));
    } else if (raw[0] === '[') {
      InterchangeJson.forEachElement(raw, (value: string): void => InterchangeJson.validate(value, depth + 1));
    }
  }

  private static stringEnd(text: string, start: number): number {
    if (text[start] !== '"') { throw new Error('JSON 字段名应为字符串'); }
    let pos: number = start + 1;
    while (pos < text.length) {
      if (text[pos] === '\\') { pos += 2; continue; }
      if (text[pos++] === '"') { return pos; }
    }
    throw new Error('JSON 字符串未结束');
  }

  private static valueEnd(text: string, start: number): number {
    let depth: number = 0;
    for (let pos: number = start; pos < text.length; pos++) {
      const char: string = text[pos];
      if (char === '"') { pos = InterchangeJson.stringEnd(text, pos) - 1; continue; }
      if (char === '{' || char === '[') { depth++; }
      if (char === '}' || char === ']') {
        if (depth === 0) { return pos; }
        depth--;
      }
      if (char === ',' && depth === 0) { return pos; }
    }
    throw new Error('JSON 数据未结束');
  }
}
