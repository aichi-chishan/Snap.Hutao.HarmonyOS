import { taskpool } from '@kit.ArkTS';
import { encodeUiif } from '../data/taskpool/UiifExportWorker';
import { BackpackArchiveSnapshot, UiifExport } from '../model/BackpackData';
import { UIIFCodec } from '../model/UIIFCodec';

/** Cancellation covers cursor reads, the native task and a late worker result. */
export class UiifExportJob {
  private task: taskpool.Task | undefined = undefined;
  private cancelled: boolean = false;

  cancel(): void {
    this.cancelled = true;
    if (this.task !== undefined) {
      try { taskpool.cancel(this.task); } catch (_) { /* A settled task still has to pass check(). */ }
    }
  }

  check(): void {
    if (this.cancelled) { throw new Error('已取消背包导出'); }
  }

  async encode(snapshot: BackpackArchiveSnapshot): Promise<string> {
    this.check();
    try {
      this.task = new taskpool.Task(encodeUiif, snapshot.archive.documentJson, snapshot.items);
      const result: UiifExport = await taskpool.execute(this.task) as UiifExport;
      this.check();
      if (!result || result.total !== snapshot.items.length || typeof result.uid !== 'string' ||
        typeof result.text !== 'string' || !result.text.length || result.text.length > UIIFCodec.MAX_FILE_BYTES) {
        throw new Error('背包导出结果不完整');
      }
      if (result.uid && result.uid !== snapshot.archive.uid) { throw new Error('UIIF UID 与目标档案不一致'); }
      return result.text;
    } catch (error) {
      this.check();
      const message: string = (error as Error).message ?? '';
      throw new Error(message.length > 0 && message.length <= 160 ? message : '背包文件导出失败');
    } finally { this.task = undefined; }
  }
}
