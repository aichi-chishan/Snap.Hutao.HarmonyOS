import { Want } from '@kit.AbilityKit';
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { DecorCardStore } from '../data/local/DecorCardStore';
import { DecorInstance } from '../model/DecorCard';

/** No application bootstrap is needed to render or update these offline forms. */
export default class DecorFormExtensionAbility extends FormExtensionAbility {
  private sequence: number = 0;
  private readonly active: Map<string, number> = new Map<string, number>();

  onAddForm(want: Want): formBindingData.FormBindingData {
    const name: Object | undefined = want.parameters?.[formInfo.FormParam.NAME_KEY];
    const id: Object | undefined = want.parameters?.[formInfo.FormParam.IDENTITY_KEY];
    const size: Object | undefined = want.parameters?.[formInfo.FormParam.DIMENSION_KEY];
    const kind: string = typeof name === 'string' && DecorInstance.KINDS.includes(name) ? name : '';
    const dimension: number = size === 3 || size === '3' ? 3 : 2;
    if (kind && typeof id === 'string') { this.refresh(id, kind); }
    const preview: DecorInstance = DecorInstance.initial(kind, dimension);
    return formBindingData.createFormBindingData(preview.payload());
  }

  onUpdateForm(formId: string, wantParams?: Record<string, Object>): void {
    const name: Object | undefined = wantParams?.[formInfo.FormParam.NAME_KEY];
    if (name !== undefined && (typeof name !== 'string' || !DecorInstance.KINDS.includes(name))) { return; }
    this.refresh(formId, typeof name === 'string' ? name : '');
  }

  private async refresh(id: string, kind: string): Promise<void> {
    if (!DecorInstance.validId(id)) { return; }
    const revision: number = ++this.sequence;
    this.active.set(id, revision);
    const live = (): boolean => this.active.get(id) === revision;
    try {
      await DecorCardStore.serial(id, (): Promise<boolean> => DecorCardStore.publish(this.context, id, kind, live));
    } finally {
      if (live()) { this.active.delete(id); }
    }
  }

  onRemoveForm(formId: string): void {
    if (!DecorInstance.validId(formId)) { return; }
    this.active.delete(formId);
    DecorCardStore.remove(this.context, formId).catch((): void => {});
  }
}
