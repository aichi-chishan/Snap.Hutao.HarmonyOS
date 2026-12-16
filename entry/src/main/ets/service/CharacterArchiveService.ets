import { DatabaseRestoreState } from '../data/db/DatabaseRestoreState';
import { CharacterArchiveRepo } from '../data/repo/CharacterArchiveRepo';
import { CharacterArchive, CharacterArchiveCodec, CharacterArchiveRow } from '../model/CharacterArchive';
import { CharacterListItem, CharacterDetail } from '../model/CharacterData';
import { CharacterService } from './CharacterService';

export class CharacterArchiveView {
  archive: CharacterArchive;
  items: CharacterListItem[] = [];
  details: Map<number, CharacterDetail> = new Map<number, CharacterDetail>();

  constructor(archive: CharacterArchive) { this.archive = archive; }
}

export class CharacterArchiveService {
  static version(): number { return DatabaseRestoreState.version(); }

  static list(): Promise<CharacterArchive[]> { return CharacterArchiveRepo.list(); }

  static remove(expected: CharacterArchive, current?: () => boolean): Promise<void> {
    return CharacterArchiveRepo.remove(expected, current);
  }

  /** Save a complete copy of the reviewed local roster, never older entries absent from the live list. */
  static async save(uid: string, ids: number[], current?: () => boolean): Promise<CharacterArchive> {
    const target: Set<number> = new Set<number>(ids);
    if (!target.size || target.size !== ids.length || target.size > CharacterArchiveCodec.MAX_ROWS) {
      throw new Error('角色列表不完整');
    }
    const service: CharacterService = CharacterService.getInstance();
    const records: Map<number, CharacterArchiveRow> = new Map<number, CharacterArchiveRow>();
    for (const value of service.currentDetailsForArchive(uid)) {
      if (current && !current()) { throw new Error('角色快照已取消'); }
      const raw: Record<string, Object> = value as Record<string, Object>;
      const base: Record<string, Object> | undefined = raw['base'] as Record<string, Object> | undefined;
      const id: number = Number(base?.['id'] ?? 0);
      if (!target.has(id)) { continue; }
      if (records.has(id) || service.parseDetail(raw).id !== id) { throw new Error('角色详情编号不一致'); }
      records.set(id, new CharacterArchiveRow(id, JSON.stringify(raw)));
      if (records.size % 8 === 0 && records.size < target.size) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
      }
    }
    if (target.size !== records.size) { throw new Error('角色详情尚未同步完整'); }
    const rows: CharacterArchiveRow[] = ids.map((id: number): CharacterArchiveRow => records.get(id)!);
    return CharacterArchiveRepo.create(uid, 'local', rows, current);
  }

  /** Decode using the same models as online results. Opening a snapshot never schedules a detail request. */
  static async open(archive: CharacterArchive, current: () => boolean): Promise<CharacterArchiveView | undefined> {
    const rows: CharacterArchiveRow[] = await CharacterArchiveRepo.read(archive, current);
    if (!current()) { return undefined; }
    const view: CharacterArchiveView = new CharacterArchiveView(archive);
    const parser: CharacterService = CharacterService.getInstance();
    for (let index: number = 0; index < rows.length; index++) {
      const row: CharacterArchiveRow = rows[index];
      const raw: Record<string, Object> = CharacterArchiveCodec.detail(row.json, archive.uid, row.avatarId);
      const detail: CharacterDetail = parser.parseDetail(raw);
      const entry: CharacterListItem = parser.parseListItem(raw['base']);
      if (detail.id !== entry.id || view.details.has(entry.id)) { throw new Error('角色快照明细不一致'); }
      if (!/^UI_AvatarIcon(?:Circle)?_[A-Za-z0-9_]+$/.test(entry.icon)) { entry.icon = ''; }
      detail.icon = entry.icon;
      if (detail.weapon.equipmentState !== 'unknown') {
        entry.weapon.id = detail.weapon.id;
        entry.weapon.type = detail.weapon.type;
        entry.weapon.level = detail.weapon.level;
        entry.weapon.rarity = detail.weapon.rarity;
        entry.weapon.affixLevel = detail.weapon.affixLevel;
      }
      if (entry.weaponType === 0) { entry.weaponType = entry.weapon.type; }
      view.items.push(entry);
      view.details.set(detail.id, detail);
      if (index % 8 === 7) {
        await new Promise<void>((resolve): void => { setTimeout((): void => resolve(), 0); });
        if (!current()) { return undefined; }
      }
    }
    return view;
  }
}
