import { taskpool } from '@kit.ArkTS';
import { readUiif } from '../data/taskpool/UiifImportWorker';
import { UiifFile } from '../model/BackpackData';
import { UIIFCodec } from '../model/UIIFCodec';

/** One native decoder at a time, including the interval between cancel and task settlement. */
export class UiifImportJob {
  private static occupied: boolean = false;
  private task: taskpool.Task | undefined = undefined;
  private cancelled: boolean = false;

  cancel(): void {
    this.cancelled = true;
    if (this.task !== undefined) {
      try { taskpool.cancel(this.task); } catch (_) { /* A settled task is still checked against its owner. */ }
    }
  }

  async read(text: string, check: () => void): Promise<UiifFile> {
    check();
    if (this.cancelled) { throw new Error('已取消背包导入'); }
    if (!text || text.length > UIIFCodec.MAX_FILE_BYTES) { throw new Error('UIIF 文件为空或超过 16 MiB'); }
    if (UiifImportJob.occupied) { throw new Error('背包文件仍在处理中，请稍后重试'); }
    UiifImportJob.occupied = true;
    try {
      this.task = new taskpool.Task(readUiif, text);
      const result: UiifFile = await taskpool.execute(this.task) as UiifFile;
      check();
      if (this.cancelled) { throw new Error('已取消背包导入'); }
      return result;
    } catch (error) {
      const message: string = (error as Error).message ?? '';
      throw new Error(message.length > 0 && message.length <= 160 ? message : '背包文件解析失败');
    } finally {
      this.task = undefined;
      UiifImportJob.occupied = false;
    }
  }
}
