/**
 * GachaArchiveManageService.ets
 * 祈愿归档管理（设置页数据管理）：列举归档与计数、删除单个/清空全部。
 * 页面不直连 GachaRepo，统一经此服务（对齐分层 pages → service → repo）。
 */
import { GachaRepo } from '../data/repo/GachaRepo';
import { GachaArchive } from '../model/GachaArchive';

/** 归档行（含记录数，供设置页展示） */
export class GachaArchiveRowInfo extends GachaArchive {
  count: number = 0;
}

export class GachaArchiveManageService {
  private static instance: GachaArchiveManageService = new GachaArchiveManageService();

  static getInstance(): GachaArchiveManageService {
    return GachaArchiveManageService.instance;
  }

  /** 列举全部归档及其记录数 */
  async listRows(): Promise<GachaArchiveRowInfo[]> {
    const archives: GachaArchive[] = await GachaRepo.getAllArchives();
    const rows: GachaArchiveRowInfo[] = [];
    for (const archive of archives) {
      const row: GachaArchiveRowInfo = new GachaArchiveRowInfo();
      row.id = archive.id;
      row.uid = archive.uid;
      row.count = await GachaRepo.countAll(archive.id);
      rows.push(row);
    }
    return rows;
  }

  deleteReviewed(rows: GachaArchiveRowInfo[], all: boolean): void {
    GachaRepo.deleteArchives(rows, all);
    AppStorage.setOrCreate<number>('gachaDataVersion', Date.now());
  }
}
