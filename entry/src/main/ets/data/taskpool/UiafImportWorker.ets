import { taskpool } from '@kit.ArkTS';
import { AchievementRecord, UiafCodec } from '../../model/AchievementData';

/** The worker never sees the target archive. Four exact numeric fields per row, no document or local IDs. */
@Concurrent
export function readUiaf(text: string): ArrayBuffer {
  const check = (): void => {
    if (taskpool.Task.isCanceled()) { throw new Error('已取消成就导入'); }
  };
  const rows: AchievementRecord[] = UiafCodec.parse(text, 0, check);
  const values: Float64Array = new Float64Array(1 + rows.length * 4);
  values[0] = rows.length;
  for (let i: number = 0; i < rows.length; i++) {
    if (i % 1024 === 0) { check(); }
    values[i * 4 + 1] = rows[i].achId;
    values[i * 4 + 2] = rows[i].current;
    values[i * 4 + 3] = rows[i].status;
    values[i * 4 + 4] = rows[i].timestamp;
  }
  return values.buffer as ArrayBuffer;
}
