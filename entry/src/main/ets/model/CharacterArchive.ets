/** An explicitly saved local roster. It is independent of credentials, the live selection and HTTP caches. */
export class CharacterArchive {
  id: number = 0;
  uid: string = '';
  createdAt: number = 0;
  count: number = 0;
  source: string = '';

  matches(other: CharacterArchive): boolean {
    return this.id === other.id && this.createdAt === other.createdAt && this.uid === other.uid &&
      this.count === other.count && this.source === other.source;
  }
}

export class CharacterArchiveRow {
  avatarId: number;
  json: string;

  constructor(avatarId: number, json: string) {
    this.avatarId = avatarId;
    this.json = json;
  }
}

/** Both Windows import and application backup restore validate the same persisted DetailedCharacter shape. */
export class CharacterArchiveCodec {
  static readonly MAX_ROWS: number = 512;
  static readonly MAX_ROW_BYTES: number = 512 * 1024;
  static readonly MAX_BYTES: number = 16 * 1024 * 1024;

  static cnUid(uid: string): boolean { return /^1?[1-5]\d{8}$/.test(uid); }

  static byteLength(value: string): number {
    let bytes: number = 0;
    for (let i: number = 0; i < value.length; i++) {
      const code: number = value.charCodeAt(i);
      if (code < 128) { bytes++; }
      else if (code < 2048) { bytes += 2; }
      else if (code >= 55296 && code <= 56319 && i + 1 < value.length &&
        value.charCodeAt(i + 1) >= 56320 && value.charCodeAt(i + 1) <= 57343) { bytes += 4; i++; }
      else { bytes += 3; }
    }
    return bytes;
  }

  private static tree(value: Object | undefined, depth: number): void {
    if (value === undefined || value === null || typeof value !== 'object') { return; }
    if (depth > 24) { throw new Error('角色详情层数过多'); }
    if (Array.isArray(value)) {
      const items: Object[] = value as Object[];
      if (items.length > 1024) { throw new Error('角色详情列表过长'); }
      for (const item of items) { CharacterArchiveCodec.tree(item, depth + 1); }
      return;
    }
    const record: Record<string, Object> = value as Record<string, Object>;
    for (const key of Object.keys(record)) {
      if (/^(length|__proto__|constructor|prototype|cookie|authkey|stoken|ltoken|cookie_token|password|access_token)$/i.test(key)) {
        throw new Error('角色详情包含不支持的字段');
      }
      CharacterArchiveCodec.tree(record[key], depth + 1);
    }
  }

  static detail(json: string, uid: string, avatarId: number = 0): Record<string, Object> {
    if (!CharacterArchiveCodec.cnUid(uid) || !json || json.length > CharacterArchiveCodec.MAX_ROW_BYTES ||
      CharacterArchiveCodec.byteLength(json) > CharacterArchiveCodec.MAX_ROW_BYTES) { throw new Error('角色详情大小或归属无效'); }
    const item: Record<string, Object> = JSON.parse(json) as Record<string, Object>;
    if (!item || typeof item !== 'object' || Array.isArray(item)) { throw new Error('角色详情格式无效'); }
    CharacterArchiveCodec.tree(item, 0);
    const base: Record<string, Object> = item['base'] as Record<string, Object>;
    if (!base || typeof base !== 'object' || Array.isArray(base)) { throw new Error('缺少角色基础资料'); }
    for (const row of [item, base]) {
      for (const key of ['uid', 'role_id', 'game_uid']) {
        if (row[key] !== undefined && String(row[key]) !== uid) { throw new Error('角色详情 UID 不一致'); }
      }
    }
    const id: string = String(base['id']);
    const level: string = String(base['level']);
    if (!/^1\d{7}$/.test(id) || (avatarId !== 0 && Number(id) !== avatarId) ||
      !/^[1-9]\d{0,2}$/.test(level) || Number(level) > 100 ||
      typeof base['name'] !== 'string' || !String(base['name']).trim() || String(base['name']).length > 128) {
      throw new Error('角色编号、等级或名称无效');
    }
    for (const field of ['skills', 'relics', 'constellations', 'costumes', 'selected_properties']) {
      const list: Object = item[field];
      if (list === undefined || list === null) { continue; }
      if (!Array.isArray(list) || (list as Object[]).some((row: Object): boolean =>
        !row || typeof row !== 'object' || Array.isArray(row))) { throw new Error('角色详情列表无效'); }
    }
    return item;
  }
}
