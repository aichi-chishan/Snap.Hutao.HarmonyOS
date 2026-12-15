import { taskpool } from '@kit.ArkTS';
import { BackpackStoredItem, UiifExport } from '../../model/BackpackData';
import { UIIFCodec } from '../../model/UIIFCodec';

/** The local archive, database cursor and destination stay on the caller's thread. */
@Concurrent
export function encodeUiif(documentJson: string, items: BackpackStoredItem[]): UiifExport {
  return UIIFCodec.encodeStored(documentJson, items, (): void => {
    if (taskpool.Task.isCanceled()) { throw new Error('已取消背包导出'); }
  });
}
