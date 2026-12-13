import { taskpool } from '@kit.ArkTS';
import { readUiaf, UiafTransfer } from '../data/taskpool/UiafImportWorker';
import { AchievementRecord, UiafCodec, UiafImportStrategy, UiafSource } from '../model/AchievementData';

/** Hold a single slot until the native job finishes. File and clipboard paths share the same decoder. */
export class UiafImportJob {
  private static occupied: boolean = false;
  source: UiafSource = new UiafSource();
  private task: taskpool.Task | undefined = undefined;
  private cancelled: boolean = false;

  cancel(): void {
    this.cancelled = true;
    if (this.task !== undefined) {
      try { taskpool.cancel(this.task); } catch (_) { /* Already settled. Ownership is checked separately. */ }
    }
  }

  async prepare(text: string, id: number, current: () => boolean): Promise<AchievementRecord[]> {
    if (!text || text.length > UiafCodec.MAX_BYTES) { throw new Error('UIAF 文件为空或超过限制'); }
    if (UiafImportJob.occupied) { throw new Error('正在解析成就档案，请稍候'); }
    const check = (): void => {
      if (this.cancelled || !current()) { throw new Error('已取消成就导入'); }
    };
    check();
    UiafImportJob.occupied = true;
    try {
      this.task = new taskpool.Task(readUiaf, text);
      const result: UiafTransfer = await taskpool.execute(this.task) as UiafTransfer;
      check();
      const source: UiafSource = result.source;
      if (!source || source.version !== 'v1.1' || typeof source.app !== 'string' || source.app.length > 160 ||
        typeof source.appVersion !== 'string' || source.appVersion.length > 160 ||
        (source.exportedAt !== undefined && (!Number.isSafeInteger(source.exportedAt) ||
          source.exportedAt < -62135596800 || source.exportedAt > 253402300799))) {
        throw new Error('成就文件信息不完整');
      }
      const bytes: ArrayBuffer = result.rows;
      if (!(bytes instanceof ArrayBuffer) || bytes.byteLength > UiafCodec.MAX_BYTES || bytes.byteLength < 8 || (bytes.byteLength - 8) % 32 !== 0) {
        throw new Error('成就解析结果不完整');
      }
      const values: Float64Array = new Float64Array(bytes);
      if (values[0] !== (values.length - 1) / 4) { throw new Error('成就解析结果不完整'); }
      const incoming: AchievementRecord[] = [];
      for (let i: number = 1; i < values.length; i += 4) {
        if (i > 1 && (i - 1) % 4096 === 0) {
          await new Promise<void>((resolve): void => { setTimeout(resolve, 0); });
          check();
        }
        const row: AchievementRecord = new AchievementRecord();
        row.archiveId = id;
        row.achId = values[i];
        row.current = values[i + 1];
        row.status = values[i + 2];
        row.timestamp = values[i + 3];
        incoming.push(row);
      }
      UiafCodec.validateRecords(id, incoming, UiafImportStrategy.Lazy);
      this.source = source;
      return incoming;
    } catch (error) {
      const message: string = (error as Error).message ?? '';
      throw new Error(message.length > 0 && message.length <= 120 ? message : '成就文件解析失败');
    } finally {
      this.task = undefined;
      UiafImportJob.occupied = false;
    }
  }
}
