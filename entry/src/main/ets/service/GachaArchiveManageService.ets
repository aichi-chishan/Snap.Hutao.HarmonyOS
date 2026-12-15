/**
 * GachaArchiveManageService.ets
 * 祈愿归档管理（设置页数据管理）：列举归档与计数、删除单个/清空全部。
 * 页面不直连 GachaRepo，统一经此服务（对齐分层 pages → service → repo）。
 */
import { GachaRepo } from '../data/repo/GachaRepo';
import { GachaArchiveRowInfo } from '../model/GachaArchive';
export { GachaArchiveRowInfo } from '../model/GachaArchive';

export class GachaArchiveManageService {
  private static instance: GachaArchiveManageService = new GachaArchiveManageService();

  static getInstance(): GachaArchiveManageService {
    return GachaArchiveManageService.instance;
  }

  /** 列举全部归档及其记录数 */
  async listRows(): Promise<GachaArchiveRowInfo[]> {
    return await GachaRepo.archiveSummaries();
  }

  deleteReviewed(rows: GachaArchiveRowInfo[], all: boolean): void {
    GachaRepo.deleteArchives(rows, all, true);
    AppStorage.setOrCreate<number>('gachaDataVersion', Date.now());
  }
}
