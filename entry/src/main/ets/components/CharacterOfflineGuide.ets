import lazy { WindowsImportPanel } from './WindowsImportPanel';
import { NavIcon } from './NavIcon';
import { AppButtonModifier, CardSurfaceModifier, UiSurface } from '../common/UiSurface';

/** No account or detail request is needed to browse or import a saved roster. */
@Component
export struct CharacterOfflineGuide {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @Prop @Watch('visibilityChanged') active: boolean = true;
  onBrowse: () => void = (): void => {};
  @State private wide: boolean = false;
  @State private importWidth: number = 0;
  @State private showImport: boolean = false;

  private visibilityChanged(): void {
    if (!this.active) { this.showImport = false; }
  }

  aboutToDisappear(): void { this.showImport = false; }

  @Builder
  importSheet() {
    WindowsImportPanel()
  }

  @Builder
  offline() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        NavIcon({ name: 'AvatarProperty', iconSize: 36 })
        Text($r('app.string.roster_offline_access')).fontSize(19).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
      }.width('100%')
      Text($r('app.string.roster_offline_description')).fontSize(14).fontColor($r('app.color.text_secondary'))
      Button($r('app.string.roster_offline_open'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level, true))
        .width('100%').constraintSize({ minHeight: 48 }).labelStyle({ maxLines: 2, maxFontSize: 15, minFontSize: 12 })
        .enabled(this.active && !this.showImport).hoverEffect(HoverEffect.Highlight)
        .onClick((): void => { if (this.active && !this.showImport) { this.onBrowse(); } })
      Divider().color($r('app.color.inset_stroke'))
      Text($r('app.string.roster_import_here')).fontSize(13).fontColor($r('app.color.text_secondary'))
      Button($r('app.string.win_import'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level))
        .width('100%').constraintSize({ minHeight: 46 }).labelStyle({ maxLines: 2, maxFontSize: 15, minFontSize: 12 })
        .enabled(this.active && !this.showImport).hoverEffect(HoverEffect.Highlight)
        .onClick((): void => { if (this.active) { this.showImport = true; } })
    }.width('100%').alignItems(HorizontalAlign.Start).padding(18)
      .attributeModifier(new CardSurfaceModifier(this.mode, this.level))
  }

  @Builder
  online() {
    Column({ space: 12 }) {
      Text($r('app.string.roster_online_title')).fontSize(18).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text($r('app.string.roster_online_description')).fontSize(14).fontColor($r('app.color.text_secondary'))
      Button($r('app.string.common_go_login'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.mode, this.level))
        .width('100%').constraintSize({ minHeight: 46 }).labelStyle({ maxLines: 2, maxFontSize: 15, minFontSize: 12 })
        .enabled(this.active && !this.showImport).hoverEffect(HoverEffect.Highlight)
        .onClick((): void => {
          if (this.active && !this.showImport) { this.getUIContext().getRouter().pushUrl({ url: 'pages/LoginPage' }); }
        })
    }.width('100%').alignItems(HorizontalAlign.Start).padding(18)
      .attributeModifier(new CardSurfaceModifier(this.mode, this.level))
  }

  build() {
    Scroll() {
      if (this.wide) {
        Row({ space: 16 }) {
          Column() { this.offline() }.layoutWeight(1.1)
          Column() { this.online() }.layoutWeight(1)
        }.width('100%').constraintSize({ maxWidth: 1040 }).alignItems(VerticalAlign.Top)
          .padding({ left: 20, right: 20, top: 20, bottom: 24 })
      } else {
        Column({ space: 12 }) {
          this.offline()
          this.online()
        }.width('100%').constraintSize({ maxWidth: 580 })
          .padding({ left: 16, right: 16, top: 12, bottom: 24 })
      }
    }.width('100%').height('100%').scrollBar(BarState.Auto).align(Alignment.Top)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.mode, this.level))
      .onAreaChange((_old: Area, area: Area): void => {
        const width: number = Number(area.width);
        if (width > 0 && Number.isFinite(width)) {
          this.wide = width >= 840;
          this.importWidth = Math.min(1040, Math.max(0, width - 32));
        }
      })
      .bindSheet($$this.showImport, this.importSheet(), {
        width: this.wide ? this.importWidth : undefined, height: '90%', showClose: true, dragBar: true,
        title: { title: $r('app.string.win_import') },
        preferType: this.wide ? SheetType.CENTER : SheetType.BOTTOM,
        systemMaterial: UiSurface.dialogMaterial(this.mode, this.level),
        backgroundColor: UiSurface.overlayTint(this.mode, this.level),
        blurStyle: UiSurface.overlayBlur(this.mode, this.level),
      })
  }
}
