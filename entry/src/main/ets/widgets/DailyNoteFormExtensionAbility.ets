/** Cached form updates never sign in. Only an explicit refresh tap starts one bounded read-only request. */
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { AppContextProvider } from '../common/AppContext';
import { FormSnapshot } from '../data/local/FormSnapshot';
import { BackgroundTaskService } from '../service/BackgroundTaskService';
import { DailyNoteService } from '../service/DailyNoteService';
import { BackgroundTaskResult } from '../model/BackgroundTask';

const CARD_REFRESH_TIMEOUT_MS: number = 15000;

export default class DailyNoteFormExtensionAbility extends FormExtensionAbility {
  private refreshing: Set<string> = new Set();
  private nextGeneration: number = 0;
  private generations: Map<string, number> = new Map();
  /** formId → 卡片尺寸枚举（onAddForm/onUpdateForm 带维度参数时记录；手动刷新回推时复用） */
  private dimensions: Map<string, number> = new Map();

  private injectContext(): void {
    try { AppContextProvider.getAppContext(); } catch (e) { AppContextProvider.init(this.context); }
  }

  private async ensureRuntime(): Promise<void> {
    this.injectContext();
    await BackgroundTaskService.init(this.context);
  }

  private async publishCached(formId: string, formDimension: number = 0): Promise<void> {
    if (!formId || formId.length > 256 || this.refreshing.has(formId)) { return; }
    const generation: number = ++this.nextGeneration;
    this.generations.set(formId, generation);
    const live = (): boolean => this.generations.get(formId) === generation;
    try {
      await this.ensureRuntime();
      if (live()) { await DailyNoteService.getInstance().publishCard(formId, '', undefined, formDimension, live); }
    } catch (e) {
      // No account/session fallback and no raw form identifier or Want logging.
    } finally {
      if (live()) { this.generations.delete(formId); }
    }
  }

  private async refreshCard(formId: string): Promise<void> {
    if (this.refreshing.has(formId)) { return; }
    this.refreshing.add(formId);
    const generation: number = ++this.nextGeneration;
    this.generations.set(formId, generation);
    const cancelled = (): boolean => this.generations.get(formId) !== generation;
    const live = (): boolean => !cancelled();
    const publish = async (tip: string): Promise<void> => {
      let size: number;
      do {
        size = this.dimensions.get(formId) ?? 0;
        await DailyNoteService.getInstance().publishCard(formId, tip, undefined, size, live);
        // A system resize can arrive during the last OS write without requiring another network request.
      } while (live() && size !== (this.dimensions.get(formId) ?? 0));
    };
    try {
      await this.ensureRuntime();
      if (cancelled()) { return; }
      await publish('loading');
      if (cancelled()) { return; }
      const result: BackgroundTaskResult = await BackgroundTaskService.refreshWidget(CARD_REFRESH_TIMEOUT_MS, cancelled);
      if (!cancelled()) {
        const status: string = result.status;
        // Never put a raw service error, account identifier or request detail on the desktop.
        const tip: string = status === 'success' ? '' :
          (status === 'timeout' || status === 'cooldown' || status === 'login_required' ||
            status === 'manual' || status === 'captcha' ? status : 'failed');
        await publish(tip);
      }
    } catch (e) {
      if (!cancelled()) {
        try { await publish('failed'); } catch (ignored) {}
      }
    } finally {
      if (this.generations.get(formId) === generation) {
        this.refreshing.delete(formId);
        this.generations.delete(formId);
      }
    }
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    this.injectContext();
    // Synchronous construction cannot validate persisted ownership; return safe placeholders first.
    const formId: string = String(want.parameters?.[formInfo.FormParam.IDENTITY_KEY] ?? '');
    const formDimension: number = Number(want.parameters?.[formInfo.FormParam.DIMENSION_KEY] ?? 0);
    const initial: Record<string, string> = FormSnapshot.empty();
    initial['formDimension'] = '2';
    if (formId.length > 0 && formId.length <= 256) {
      if (formDimension === 2 || formDimension === 3) {
        this.dimensions.set(formId, formDimension);
        initial['formDimension'] = String(formDimension);
      }
      this.publishCached(formId, this.dimensions.get(formId) ?? 0);
    }
    return formBindingData.createFormBindingData(initial);
  }

  onUpdateForm(formId: string, wantParams?: Record<string, Object>): void {
    if (!formId || formId.length > 256) { return; }
    const dimensionValue: Object | undefined = wantParams?.[formInfo.FormParam.DIMENSION_KEY];
    if (dimensionValue !== undefined) {
      const formDimension: number = Number(dimensionValue);
      if (formDimension === 2 || formDimension === 3) { this.dimensions.set(formId, formDimension); }
    }
    this.publishCached(formId, this.dimensions.get(formId) ?? 0);
  }

  onFormEvent(formId: string, message: string): void {
    if (message.length > 1024 || formId.length === 0 || formId.length > 256) { return; }
    let method: string = message;
    try {
      const object: Record<string, Object> = JSON.parse(message) as Record<string, Object>;
      method = String(object['method'] ?? '');
    } catch (e) {}
    if (method === 'refresh') { this.refreshCard(formId); }
  }

  onCastToNormalForm(formId: string): void {}

  onRemoveForm(formId: string): void {
    this.generations.delete(formId);
    this.refreshing.delete(formId);
    this.dimensions.delete(formId);
  }
}
