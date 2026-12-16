import { AppButtonModifier, UiSurface } from '../common/UiSurface';
import { ChallengeArchive } from '../model/ChallengeArchive';
import { ChallengeArchiveViewModel } from '../viewmodel/ChallengeArchiveViewModel';

/** The role list is disclosed only after opening this menu. It never switches the signed-in role. */
@Component
export struct ChallengeArchivePicker {
  @ObjectLink options: ChallengeArchiveViewModel;
  @Prop @Watch('invalidateActions') selectedUid: string = '';
  @Prop @Watch('invalidateActions') routeVisible: boolean = true;
  @Prop @Watch('invalidateActions') sourceRevision: number = 0;
  @State private actionVersion: number = 0;
  private attached: boolean = false;
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  onSelect: (archive?: ChallengeArchive) => void = (): void => {};
  onRetry: () => void = (): void => {};

  aboutToAppear(): void { this.attached = true; this.invalidateActions(); }
  aboutToDisappear(): void { this.attached = false; }
  private invalidateActions(): void { this.actionVersion++; }

  private action(handler: () => void): () => void {
    const version: number = this.actionVersion;
    const revision: number = this.options.revision;
    return (): void => {
      if (this.attached && this.routeVisible && this.actionVersion === version && this.options.revision === revision) {
        handler();
      }
    };
  }

  private menu(): MenuElement[] {
    const revision: number = this.options.revision;
    return this.options.rows.map((row: ChallengeArchive): MenuElement => {
      const item: MenuElement = {
        value: $r('app.string.challenge_archive_item', row.uid, row.count),
        action: this.action((): void => {
          const selected: ChallengeArchive | undefined = this.options.select(row, revision);
          if (selected !== undefined && selected.uid !== this.selectedUid) { this.onSelect(selected); }
        })
      };
      return item;
    });
  }

  build() {
    Row({ space: 8 }) {
      if (this.options.failed) {
        Text($r('app.string.challenge_archive_failed')).fontSize(13)
          .fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Button($r('app.string.common_retry'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight).onClick(this.action(this.onRetry))
      } else {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            Text(this.selectedUid ? $r('app.string.challenge_archive_readonly', this.selectedUid) :
              $r('app.string.challenge_archive_browse')).fontSize(14).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).layoutWeight(1).textAlign(TextAlign.Start)
            SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(13).fontColor([$r('app.color.text_secondary')])
              .accessibilityLevel('no')
          }.width('100%')
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .layoutWeight(1).constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
          .enabled(this.options.rows.length > 0)
          .bindMenu(this.menu(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
      }
      if (this.selectedUid.length > 0) {
        Button($r('app.string.challenge_archive_exit'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .constraintSize({ minHeight: 44, maxWidth: '36%' }).hoverEffect(HoverEffect.Highlight)
          .onClick(this.action((): void => this.onSelect()))
      }
    }.width('100%')
  }
}
