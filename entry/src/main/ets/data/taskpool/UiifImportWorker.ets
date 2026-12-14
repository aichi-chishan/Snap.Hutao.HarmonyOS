import { taskpool } from '@kit.ArkTS';
import { UiifFile } from '../../model/BackpackData';
import { UIIFCodec } from '../../model/UIIFCodec';

/** Preserve unknown numbers as raw slices. No archive, UID from the device, picker URI or database handle is sent. */
@Concurrent
export function readUiif(text: string): UiifFile {
  const check = (): void => {
    if (taskpool.Task.isCanceled()) { throw new Error('已取消背包导入'); }
  };
  check();
  return UIIFCodec.inspect(text, check);
}
