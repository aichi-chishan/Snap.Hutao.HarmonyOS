import { taskpool } from '@kit.ArkTS';
import { InventoryFile, InventoryFileCodec } from '../../model/InventoryFile';

/** No database, UI, account or network dependency in the worker. */
@Concurrent
export function prepareInventoryFile(text: string): InventoryFile {
  const check = (): void => {
    if (taskpool.Task.isCanceled()) { throw new Error('已取消库存导入'); }
  };
  check();
  return InventoryFileCodec.read(text, check);
}
