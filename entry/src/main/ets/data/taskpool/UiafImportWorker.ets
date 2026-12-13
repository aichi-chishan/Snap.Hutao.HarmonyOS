import { taskpool } from '@kit.ArkTS';
import { AchievementRecord, UiafCodec, UiafSource } from '../../model/AchievementData';

/** Native taskpool transfers simple fields and a flat buffer. No local archive identifiers. */
export class UiafTransfer {
  source: UiafSource = new UiafSource();
  rows: ArrayBuffer = new ArrayBuffer(0);
}

@Concurrent
export function readUiaf(text: string): UiafTransfer {
  const check = (): void => {
    if (taskpool.Task.isCanceled()) { throw new Error('已取消成就导入'); }
  };
  const result: UiafTransfer = new UiafTransfer();
  const rows: AchievementRecord[] = UiafCodec.parse(text, 0, check, result.source);
  const values: Float64Array = new Float64Array(1 + rows.length * 4);
  values[0] = rows.length;
  for (let i: number = 0; i < rows.length; i++) {
    if (i % 1024 === 0) { check(); }
    values[i * 4 + 1] = rows[i].achId;
    values[i * 4 + 2] = rows[i].current;
    values[i * 4 + 3] = rows[i].status;
    values[i * 4 + 4] = rows[i].timestamp;
  }
  result.rows = values.buffer as ArrayBuffer;
  return result;
}
