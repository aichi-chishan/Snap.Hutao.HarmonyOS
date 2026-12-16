import { bundleManager, Want } from '@kit.AbilityKit';
import { formInfo, formProvider } from '@kit.FormKit';
import { DailyCardBackgroundResult, DailyCardBackgroundViewModel } from '../viewmodel/DailyCardBackgroundViewModel';
import { DailyCardOptionsViewModel } from '../viewmodel/DailyCardOptionsViewModel';
import { DailyCardContentSettings } from './DailyCardContentSettings';
import { DailyCardBackground } from '../service/DailyCardBackgroundService';
import { UiSurface, AppButtonModifier, FieldSurfaceModifier } from '../common/UiSurface';
import { SimpleDataSource } from './SimpleDataSource';
import { MetaIcon } from './MetaIcon';

/** Content opens first. Load bundled namecards only when their tab is requested. */
@Component
export struct DailyCardBackgroundPicker {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('helpLocaleVersion') @Watch('reload') localeVersion: number = 0;
  @State vm: DailyCardBackgroundViewModel = new DailyCardBackgroundViewModel();
  @State private options: DailyCardOptionsViewModel = new DailyCardOptionsViewModel();
  @State private backgroundTab: boolean = false;
  @State private count: number = 0;
  @State private managerUnavailable: boolean = false;
  @State private galleryOpening: boolean = false;
  @State private galleryUnavailable: boolean = false;
  private source: SimpleDataSource<DailyCardBackground> = new SimpleDataSource<DailyCardBackground>([]);
  private active: boolean = false;
  private loaded: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.loaded = false;
    this.backgroundTab = false;
    this.managerUnavailable = false;
    this.galleryOpening = false;
    this.galleryUnavailable = false;
    this.options.activate();
    this.vm.activate();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.options.dispose();
    this.vm.dispose();
    this.source.notifyDataReload([]);
    this.count = 0;
  }

  private changeTab(background: boolean): void {
    if (!this.active || this.backgroundTab === background || this.options.saving || this.vm.saving) { return; }
    this.backgroundTab = background;
    if (background && !this.loaded) { this.reload(); }
  }

  private async reload(): Promise<void> {
    this.loaded = false;
    if (!this.active || !this.backgroundTab || this.vm.saving) { return; }
    const locale: number = this.localeVersion;
    if (await this.vm.load() && this.active && locale === this.localeVersion) {
      this.loaded = !this.vm.loadFailed;
      this.updateList();
    }
  }

  private updateList(): void {
    const rows: DailyCardBackground[] = this.vm.visible();
    this.count = rows.length;
    this.source.notifyDataReload(rows);
  }

  private async chooseBackground(picture: string): Promise<void> {
    if (!this.active || !this.backgroundTab || this.vm.saving || this.options.saving || this.vm.loading) { return; }
    const locale: number = this.localeVersion;
    await this.vm.select(picture);
    if (this.active && locale !== this.localeVersion) { this.reload(); }
  }

  private backgroundMessage(): Resource {
    if (this.vm.saving) { return $r('app.string.widget_options_saving'); }
    switch (this.vm.result) {
      case DailyCardBackgroundResult.LoadFailed: return $r('app.string.widget_options_load_failed');
      case DailyCardBackgroundResult.Cleared: return $r('app.string.widget_options_cleared');
      case DailyCardBackgroundResult.RefreshNeeded: return $r('app.string.widget_options_pending');
      case DailyCardBackgroundResult.Failed: return $r('app.string.widget_options_failed');
      default: return $r('app.string.widget_options_saved');
    }
  }

  private async openGallery(): Promise<void> {
    if (!this.active || this.galleryOpening || this.options.saving || this.vm.saving) { return; }
    this.galleryOpening = true;
    this.galleryUnavailable = false;
    try {
      await this.getUIContext().getRouter().pushUrl({ url: 'pages/DesktopGalleryPage' });
    } catch (_) {
      if (this.active) { this.galleryUnavailable = true; }
    } finally { this.galleryOpening = false; }
  }

  /** 仅打开系统卡片管理页。由桌面确认添加，不在 Want 中传入账户或便笺数据。 */
  private openManager(wide: boolean): void {
    this.managerUnavailable = false;
    try {
      const bundle: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      const parameters: Record<string, Object> = {};
      parameters[formInfo.FormParam.NAME_KEY] = 'DailyNoteCard';
      parameters[formInfo.FormParam.MODULE_NAME_KEY] = 'entry';
      parameters[formInfo.FormParam.DIMENSION_KEY] = wide
        ? formInfo.FormDimension.Dimension_2_4 : formInfo.FormDimension.Dimension_2_2;
      const request: Want = { bundleName: bundle.name, abilityName: 'DailyNoteFormExtensionAbility', parameters: parameters };
      formProvider.openFormManager(request);
    } catch (_) {
      this.managerUnavailable = true;
    }
  }

  @Builder
  pictureRow(item: DailyCardBackground) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 10 }) {
        MetaIcon({ category: 'AvatarIcon', name: item.icon, iconSize: 36, circular: true, passive: true })
        Text(item.name).fontSize(14).fontColor($r('app.color.text_primary'))
          .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Image($rawfile(`icons/NameCardPic/${item.picture}.png`))
          .width('38%').height(50).objectFit(ImageFit.Cover).borderRadius(6).draggable(false)
        Text(this.vm.selected === item.picture ? '✓' : '').fontSize(16).width(18)
          .fontColor($r('app.color.app_primary_text'))
      }.width('100%')
    }
    .height(66).width('100%').borderRadius(8).padding({ left: 8, right: 8 })
    .backgroundColor(this.vm.selected === item.picture ? $r('app.color.app_primary_bg') : Color.Transparent)
    .enabled(!this.vm.saving && !this.options.saving && !this.vm.loading)
    .accessibilitySelected(this.vm.selected === item.picture).accessibilityText(item.name)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => { this.chooseBackground(item.picture); })
  }

  @Builder
  tabButton(background: boolean) {
    Button({ type: ButtonType.Normal }) {
      Text(background ? $r('app.string.widget_options_background') : $r('app.string.widget_options_content'))
        .fontSize(14).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .fontColor(this.backgroundTab === background ? $r('app.color.on_accent') : $r('app.color.text_primary'))
    }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.backgroundTab === background))
      .constraintSize({ minHeight: 44 }).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
      .accessibilitySelected(this.backgroundTab === background).enabled(!this.vm.saving && !this.options.saving)
      .onClick((): void => { this.changeTab(background); })
  }

  @Builder
  managerButton(wide: boolean) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 2 }) {
        Text(wide ? '2×4' : '2×2').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
        Text(wide ? $r('app.string.widget_options_wide') : $r('app.string.widget_options_compact'))
          .fontSize(13).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
      }.width('100%').padding({ top: 8, bottom: 8 })
    }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .constraintSize({ minHeight: 52 }).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
      .enabled(!this.options.saving).accessibilityGroup(true)
      .onClick((): void => { this.openManager(wide); })
  }

  @Builder
  content() {
    Scroll() {
      Column({ space: 14 }) {
        DailyCardContentSettings({ vm: this.options })
        Divider().color($r('app.color.divider'))
        Text($r('app.string.widget_options_add')).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%')
        Row({ space: 8 }) {
          this.managerButton(false)
          this.managerButton(true)
        }.width('100%')
        if (this.managerUnavailable) {
          Text($r('app.string.widget_options_unavailable')).fontSize(13)
            .fontColor($r('app.color.text_secondary')).width('100%')
        }
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            Text($r('app.string.desktop_gallery_title')).layoutWeight(1).fontSize(14).fontColor($r('app.color.text_primary'))
            Text('›').fontSize(20).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
          }.width('100%')
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .constraintSize({ minHeight: 44 }).width('100%').hoverEffect(HoverEffect.Highlight)
          .enabled(!this.galleryOpening && !this.options.saving).accessibilityText($r('app.string.desktop_gallery_title'))
          .onClick((): void => { this.openGallery(); })
        if (this.galleryUnavailable) {
          Text($r('app.string.ui_open_failed')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        }
      }.width('100%').padding({ left: 16, right: 16, bottom: 16 })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  controls() {
    Column({ space: 10 }) {
      Text($r('app.string.widget_options_namecard')).fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Text($r('app.string.widget_options_background_note'))
        .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: this.vm.query, placeholder: $r('app.string.widget_options_search') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .height(44).fontSize(14)
        .onChange((text: string): void => { this.vm.query = text; this.updateList(); })
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          if (this.vm.selected.length === 0) {
            Text('✓').fontSize(14).fontColor($r('app.color.app_primary_text')).accessibilityLevel('no')
          }
          Text($r('app.string.widget_options_no_background')).fontSize(14).fontColor($r('app.color.text_primary'))
            .textAlign(TextAlign.Center)
        }
      }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .constraintSize({ minHeight: 44 }).width('100%').hoverEffect(HoverEffect.Highlight)
        .enabled(!this.vm.saving && !this.options.saving && !this.vm.loading).accessibilitySelected(this.vm.selected.length === 0)
        .onClick((): void => { this.chooseBackground(''); })
      if (this.vm.result !== DailyCardBackgroundResult.Idle || this.vm.saving) {
        Text(this.backgroundMessage()).width('100%').fontSize(13).fontColor($r('app.color.text_secondary'))
      }
      if (this.vm.loading) {
        LoadingProgress().width(32).height(32).color($r('app.color.app_primary'))
      } else if (this.count === 0) {
        if (!this.vm.loadFailed && this.vm.query.trim().length > 0) {
          Text($r('app.string.widget_options_no_match')).fontSize(13).fontColor($r('app.color.text_secondary'))
        } else {
          Button($r('app.string.common_retry'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .hoverEffect(HoverEffect.Highlight).enabled(!this.vm.saving)
            .onClick((): void => { this.reload(); })
        }
      }
    }.width('100%').padding({ bottom: 6 })
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        this.tabButton(false)
        this.tabButton(true)
      }.width('100%').padding({ left: 16, right: 16 })
      if (this.backgroundTab) {
        List({ space: 4 }) {
          if (this.vm.pictureReady) {
            ListItem() {
              DailyCardContentSettings({ vm: this.options, artwork: true, picture: this.vm.selected })
                .enabled(!this.vm.saving).margin({ bottom: 16 })
            }
          }
          ListItem() { this.controls() }
          if (!this.vm.loading && this.count > 0) {
            LazyForEach(this.source, (item: DailyCardBackground) => {
              ListItem() { this.pictureRow(item) }
            }, (item: DailyCardBackground): string => `${item.avatarId}:${item.name}:${item.icon}:${item.picture}`)
          }
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(2)
          .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
          .padding({ left: 16, right: 16, bottom: 12 })
      } else {
        this.content()
      }
    }.width('100%').height('100%')
  }
}
