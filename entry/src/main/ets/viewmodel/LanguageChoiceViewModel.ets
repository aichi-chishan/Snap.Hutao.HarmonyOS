import { LocalePolicy } from '../model/LocalePolicy';
import { AppLocaleService } from '../service/AppLocaleService';
import { CommonOutcome, CommonOutcomeId } from '../model/CommonOutcome';
import { CommonOutcomeText } from '../model/CommonOutcomeText';

@Observed
export class LanguageChoiceViewModel {
  private readonly locales: string[] = ['system'].concat(LocalePolicy.locales());
  readonly languages: string[] = this.locales.map((locale: string): string =>
    locale === 'system' ? '' : LocalePolicy.nativeName(locale));
  selected: number = 0;
  restartRequired: boolean = false;

  sync(): void {
    this.selected = Math.max(0, this.locales.indexOf(AppLocaleService.preference()));
    this.restartRequired = AppLocaleService.restartRequired();
  }

  select(index: number): boolean {
    const locale: string | undefined = this.locales[index];
    if (locale === undefined || !AppLocaleService.select(locale)) { return false; }
    this.sync();
    return true;
  }

  failure(): string {
    return CommonOutcomeText.text(new CommonOutcome(CommonOutcomeId.LocaleFailed), AppLocaleService.current());
  }
}
