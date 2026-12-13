import { taskpool } from '@kit.ArkTS';
import { prepareInventoryFile } from '../data/taskpool/InventoryFileWorker';
import { InventoryFile } from '../model/InventoryFile';
import { UIIFCodec } from '../model/UIIFCodec';

/** Keep the admission slot until the native task settles, including after the user leaves. */
export class InventoryImportJob {
  private static occupied: boolean = false;
  private task: taskpool.Task | undefined = undefined;
  private cancelled: boolean = false;

  cancel(): void {
    this.cancelled = true;
    if (this.task !== undefined) {
      try { taskpool.cancel(this.task); } catch (_) { /* Completion is fenced independently. */ }
    }
  }

  async read(text: string): Promise<InventoryFile> {
    if (this.cancelled) { throw new Error('已取消库存导入'); }
    if (InventoryImportJob.occupied) { throw new Error('正在解析库存文件，请稍候'); }
    if (!text || text.length > UIIFCodec.MAX_FILE_BYTES) { throw new Error('库存文件为空或超过 16 MiB'); }
    InventoryImportJob.occupied = true;
    try {
      this.task = new taskpool.Task(prepareInventoryFile, text);
      const parsed: Object = await taskpool.execute(this.task);
      if (this.cancelled) { throw new Error('已取消库存导入'); }
      return parsed as InventoryFile;
    } catch (error) {
      if (this.cancelled) { throw new Error('已取消库存导入'); }
      const message: string = (error as Error).message ?? '';
      throw new Error(message.length > 0 && message.length <= 96 ? message : '库存文件解析失败，请检查格式');
    } finally {
      this.task = undefined;
      InventoryImportJob.occupied = false;
    }
  }
}
