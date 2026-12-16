/**
 * UigfService.ets
 * UIGF 本地导入导出；具体版本和可表示性由纯 codec 校验。
 * 页面通过 taskpool 预检一次，确认只提交保留的数据。归档操作无云依赖。
 */
import { GachaRepo } from '../data/repo/GachaRepo';
import { GachaItem, GachaRecordConflict } from '../model/GachaItem';
import { GachaArchive, GachaArchiveRowInfo, GachaExportPhase, GachaExportProgress, GachaImportCancelled, GachaImportChanged, GachaImportImpact, GachaImportProgress } from '../model/GachaArchive';
import { UigfImportPreparation } from '../model/UigfImportPreparation';
import { WishItemCatalog } from './WishItemCatalog';
import { UigfCodec, UigfImportDraft } from './UigfCodec';
import { UigfExportCodec } from './UigfExportCodec';
import { GachaItemIdentityService } from './GachaItemIdentityService';
import { AppConstants } from '../common/Constants';
import { Logger } from '../common/Logger';

/** 导入结果 */
export class UigfImportResult {
  ok: boolean = false;
  message: string = '';
  uid: string = '';
  inserted: number = 0;
  skipped: number = 0;
  archiveCount: number = 0;
  reviewChanged: boolean = false;
  cancelled: boolean = false;
}

export class UigfService {
  private static instance: UigfService = new UigfService();

  static getInstance(): UigfService {
    return UigfService.instance;
  }

  /** Select before reading records. A legacy export never silently drops another UID. */
  async buildExportJson(selectedUids?: string[], version: string = 'v4.2', reviewed?: GachaArchive[],
    current?: () => boolean, progress?: (status: GachaExportProgress) => void): Promise<string> {
    const requested: string[] | undefined = selectedUids?.slice();
    const check = (): void => {
      if (current !== undefined && !current()) { throw new Error('祈愿导出已取消'); }
    };
    check();
    const encoder: UigfExportCodec = new UigfExportCodec(version, AppConstants.APP_VERSION);
    const archives: GachaArchive[] = reviewed ?? await GachaRepo.getAllArchives();
    check();
    const selected: Set<string> = new Set<string>(UigfImportPreparation.selectedUids(
      archives.map((entry: GachaArchive): string => entry.uid), requested));
    if (!version.startsWith('v4.') && selected.size !== 1) { throw new Error(`${version} 只能导出单个 UID，请修改选择`); }
    if (selected.size > UigfImportPreparation.MAX_ARCHIVES) { throw new Error('UIGF 最多导出 1024 个归档'); }
    const targets: Map<string, GachaArchiveRowInfo> = new Map<string, GachaArchiveRowInfo>();
    for (const archive of archives) {
      if (!selected.has(archive.uid)) { continue; }
      if (targets.has(archive.uid) || !Number.isSafeInteger(archive.id) || archive.id < 1) {
        throw new Error('祈愿归档无效，请刷新后重试');
      }
      const target: GachaArchiveRowInfo = new GachaArchiveRowInfo();
      target.id = archive.id;
      target.uid = archive.uid;
      target.restoreVersion = archive.restoreVersion;
      targets.set(archive.uid, target);
    }
    const stamps: GachaArchiveRowInfo[] = [];
    for (const stamp of targets.values()) {
      const uid: string = stamp.uid;
      const index: number = stamps.length + 1;
      progress?.(new GachaExportProgress(GachaExportPhase.Reading, index, targets.size));
      check();
      const rows: GachaItem[] = await GachaRepo.getItemsByArchive(stamp.id, check, stamp);
      check();
      const items: GachaItem[] = await GachaItemIdentityService.resolveMissing(rows);
      check();
      await encoder.appendArchive(uid, items, check, (done: number): void => {
        progress?.(new GachaExportProgress(GachaExportPhase.Encoding, index, targets.size, done, items.length));
      });
      stamps.push(stamp);
      check();
    }
    progress?.(new GachaExportProgress(GachaExportPhase.Checking, targets.size, targets.size));
    check();
    await GachaRepo.verifyExport(stamps, check);
    check();
    const json: string = encoder.finish();
    Logger.info('UigfService', encoder.snapshot());
    return json;
  }

  /** Synchronous adapter for self-contained files. The native page resolves optional ranks in UigfImportJob. */
  prepareImport(text: string): UigfImportPreparation {
    return new UigfCodec().prepareImport(text);
  }

  async reviewImport(prepared: UigfImportPreparation, check: () => void): Promise<Map<string, GachaImportImpact>> {
    check();
    return await GachaRepo.reviewImports(prepared.select(), check);
  }

  /** Confirm the retained validated payload. No JSON parsing and no selection-dependent validation shortcut. */
  async importPrepared(prepared: UigfImportPreparation, selectedUids?: string[], checkCurrent?: () => void,
    fillGaps: boolean = false, reviews?: Map<string, GachaImportImpact>,
    progress?: (status: GachaImportProgress) => void): Promise<UigfImportResult> {
    const result: UigfImportResult = new UigfImportResult();
    try {
      checkCurrent?.();
      const pending: Map<string, GachaItem[]> = prepared.select(selectedUids);
      checkCurrent?.();
      const inserted: number = await GachaRepo.importArchives(pending, fillGaps, reviews, checkCurrent, progress);
      let total: number = 0;
      for (const items of pending.values()) { total += items.length; }
      result.inserted = inserted;
      result.skipped = total - inserted;
      result.archiveCount = pending.size;
      const uids: string[] = Array.from(pending.keys());
      result.uid = uids[uids.length - 1];
      result.ok = true;
      result.message = `导入完成：${result.archiveCount} 个归档，新增 ${result.inserted} 条，跳过 ${result.skipped} 条`;
    } catch (e) {
      result.cancelled = e instanceof GachaImportCancelled;
      result.reviewChanged = reviews !== undefined && (e instanceof GachaImportChanged || e instanceof GachaRecordConflict);
      result.message = `导入失败：${(e as Error).message}`;
    }
    return result;
  }

  /** Backwards-compatible one-shot entry; the page uses prepare + confirm instead. */
  async importFromText(text: string, selectedUids?: string[], fillGaps: boolean = false): Promise<UigfImportResult> {
    let prepared: UigfImportPreparation | undefined = undefined;
    try {
      const draft: UigfImportDraft = new UigfCodec().parseDraft(text);
      if (draft.missingRanks.length > 0) {
        await WishItemCatalog.restoreRanks(draft.missingRanks, (): void => {});
      }
      prepared = draft.prepare();
      return await this.importPrepared(prepared, selectedUids, undefined, fillGaps);
    } catch (e) {
      const result: UigfImportResult = new UigfImportResult();
      result.message = `导入失败：${(e as Error).message}`;
      return result;
    } finally { prepared?.dispose(); }
  }

  static timezoneOfUid(uid: string): number { return UigfCodec.timezoneOfUid(uid); }
  static normalizeTime(value: string, from: number, to: number): string {
    return UigfCodec.normalizeTime(value, from, to);
  }
}
