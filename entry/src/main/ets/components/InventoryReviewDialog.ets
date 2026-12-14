import { ShowDialogSuccessResponse, UIContext } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { UiSurface } from '../common/UiSurface';
import { InventoryReview } from '../service/InventoryService';

/** Counts describe the same source and project snapshot that the repository will recheck. */
export class InventoryReviewDialog {
  static async show(ui: UIContext, summary: InventoryReview, backpack: boolean = false,
    replace: boolean = false): Promise<boolean> {
    const context: common.Context | undefined = ui.getHostContext();
    if (!context) { return false; }
    const label = (resource: Resource): string => context.resourceManager.getStringSync(resource.id);
    const row = (resource: Resource, count: number): string => label(resource) + ' · ' + count;
    const details: string[] = [
      summary.project, summary.origin,
      row($r('app.string.stock_new'), summary.added),
      row($r('app.string.stock_changed'), summary.changed),
      row($r('app.string.stock_same'), summary.unchanged),
    ];
    if (backpack) {
      if (!replace) { details.push(row($r('app.string.stock_zero'), summary.zero)); }
      details.push(row(replace ? $r('app.string.stock_removed') : $r('app.string.stock_bag_kept'), summary.kept));
      details.push(label(replace ? $r('app.string.stock_replace_note') : $r('app.string.stock_bag_note')));
    } else {
      details.push(row($r('app.string.stock_zero'), summary.zero));
      details.push(row($r('app.string.stock_kept'), summary.kept));
      details.push(row($r('app.string.stock_skipped'), summary.skipped));
    }
    const choice: ShowDialogSuccessResponse | undefined = await ui.getPromptAction().showDialog({
      systemMaterial: UiSurface.dialogMaterial(), title: $r('app.string.stock_preview'),
      message: details.join('\n'),
      buttons: [
        { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
        { text: replace ? $r('app.string.stock_replace') : $r('app.string.stock_merge'),
          color: replace ? $r('app.color.danger') : $r('app.color.app_primary') },
      ],
    }).catch((): undefined => undefined);
    return choice?.index === 1;
  }
}
