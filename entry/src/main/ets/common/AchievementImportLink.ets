/** The external link carries no archive ID, payload or redirect target. */
export class AchievementImportLink {
  static readonly PAGE: string = 'pages/AchievementPage';
  static readonly EVENT: string = 'hutao.achievement.offerPaste';
  readonly offerUiafPaste: boolean = true;

  static accepts(action: string | undefined, uri: string | undefined): boolean {
    return action === 'ohos.want.action.viewData' && uri === 'hutao://achievement/import';
  }
}
