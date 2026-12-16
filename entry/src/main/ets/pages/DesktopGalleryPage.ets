import { bundleManager, Want } from '@kit.AbilityKit';
import { formInfo, formProvider } from '@kit.FormKit';
import { AppButtonModifier, CardSurfaceModifier, ControlMaterialModifier, FieldSurfaceModifier, UiSurface } from '../common/UiSurface';
import { DesktopGalleryPreview } from '../components/DesktopGalleryPreview';
import { MetaIcon } from '../components/MetaIcon';
import { PageBackdrop } from '../components/PageBackdrop';
import { PageHeader } from '../components/PageHeader';
import { SimpleDataSource } from '../components/SimpleDataSource';
import { DecorArt, DecorInstance } from '../model/DecorCard';
import { DesktopGalleryViewModel, GalleryResult } from '../viewmodel/DesktopGalleryViewModel';

@Entry
@Component
struct DesktopGalleryPage {
  @StorageProp('topAvoidVp') private topAvoidVp: number = 0;
  @StorageProp('bottomAvoidVp') private bottomAvoidVp: number = 0;
  @StorageProp('materialMode') private surfaceMode: number = 0;
  @StorageProp('materialLevel') private surfaceLevel: number = -1;
  @StorageProp('appForeground') @Watch('visibilityChanged') private foreground: boolean = true;
  @StorageProp('helpLocaleVersion') @Watch('refresh') private localeVersion: number = 0;
  @State private vm: DesktopGalleryViewModel = new DesktopGalleryViewModel();
  @State private wide: boolean = false;
  @State private manage: boolean = false;
  @State private compact: string[] = [];
  @State private managerUnavailable: string = '';
  @State private now: number = Date.now();
  @State private count: number = 0;
  private source: SimpleDataSource<DecorArt> = new SimpleDataSource<DecorArt>([]);
  private list: Scroller = new Scroller();
  private shown: boolean = false;
  private active: boolean = false;
  private timer: number = -1;

  onPageShow(): void {
    this.shown = true;
    this.visibilityChanged();
  }

  onPageHide(): void {
    this.shown = false;
    this.visibilityChanged();
  }

  aboutToDisappear(): void { this.onPageHide(); }

  private visibilityChanged(): void {
    const active: boolean = this.shown && this.foreground;
    if (this.active === active) { return; }
    this.active = active;
    if (this.active) {
      this.updateDay();
      this.vm.activate();
    } else {
      clearTimeout(this.timer);
      this.vm.suspend();
      this.source.notifyDataReload([]);
    }
  }

  private updateDay(): void {
    if (!this.active) { return; }
    this.now = Date.now();
    const midnight: Date = new Date(this.now);
    midnight.setHours(24, 0, 0, 0);
    this.timer = setTimeout((): void => { this.updateDay(); }, midnight.getTime() - this.now);
  }

  private refresh(): void {
    if (this.active) { this.vm.reload(); }
  }

  onBackPress(): boolean { return this.vm.back(this.vm.revision); }

  private goBack(): void {
    if (!this.onBackPress()) { this.getUIContext().getRouter().back(); }
  }

  private label(kind: string): Resource {
    switch (kind) {
      case 'CharacterPortrait': return $r('app.string.desktop_gallery_portrait');
      case 'ScenicClock': return $r('app.string.desktop_gallery_clock');
      case 'CharacterBirthday': return $r('app.string.desktop_gallery_birthday');
      default: return $r('app.string.desktop_gallery_namecard');
    }
  }

  private feedback(): Resource {
    if (this.vm.saving) { return $r('app.string.widget_options_saving'); }
    switch (this.vm.result) {
      case GalleryResult.Updated: return $r('app.string.widget_options_saved');
      case GalleryResult.Pending: return $r('app.string.desktop_gallery_pending');
      case GalleryResult.Failed: return $r('app.string.widget_options_failed');
      case GalleryResult.Changed: return $r('app.string.desktop_gallery_changed');
      default: return $r('app.string.widget_options_unsaved');
    }
  }

  private setSize(kind: string, wide: boolean): void {
    if (wide) { this.compact = this.compact.filter((item: string): boolean => item !== kind); }
    else if (!this.compact.includes(kind)) { this.compact = this.compact.concat([kind]); }
  }

  private openManager(kind: string): void {
    if (!this.active || this.vm.saving || !DecorInstance.KINDS.includes(kind)) { return; }
    this.managerUnavailable = '';
    try {
      const bundle: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      const parameters: Record<string, Object> = {};
      parameters[formInfo.FormParam.NAME_KEY] = kind;
      parameters[formInfo.FormParam.MODULE_NAME_KEY] = 'entry';
      parameters[formInfo.FormParam.DIMENSION_KEY] = this.compact.includes(kind)
        ? formInfo.FormDimension.Dimension_2_2 : formInfo.FormDimension.Dimension_2_4;
      const request: Want = { bundleName: bundle.name, abilityName: 'DecorFormExtensionAbility', parameters: parameters };
      formProvider.openFormManager(request);
      this.manage = true;
    } catch (_) {
      this.managerUnavailable = kind;
    }
  }

  private openPicker(ticket: number): void {
    if (ticket !== this.vm.revision || this.vm.picking) { return; }
    this.vm.openPicker(ticket);
    if (this.vm.picking) { this.search(this.vm.revision, '', false); }
  }

  private search(ticket: number, text: string, scroll: boolean = true): void {
    if (ticket !== this.vm.revision || !this.vm.picking) { return; }
    const matches: DecorArt[] = this.vm.search(ticket, text);
    this.count = matches.length;
    this.source.notifyDataReload(matches);
    if (scroll) { this.list.scrollToIndex(0); }
  }

  @Builder
  tab(manage: boolean) {
    Button({ type: ButtonType.Normal }) {
      Text(manage ? $r('app.string.desktop_gallery_manage') : $r('app.string.desktop_gallery_add'))
        .fontSize(14).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .fontColor(this.manage === manage ? $r('app.color.on_accent') : $r('app.color.text_primary'))
    }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.manage === manage))
      .constraintSize({ minHeight: 44 }).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
      .accessibilitySelected(this.manage === manage)
      .onClick((): void => { this.manage = manage; })
  }

  @Builder
  sizeButton(kind: string, compact: boolean) {
    Button(compact ? '2×2' : '2×4', { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.compact.includes(kind) === compact))
      .height(44).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
      .accessibilitySelected(this.compact.includes(kind) === compact)
      .onClick((): void => { this.setSize(kind, !compact); })
  }

  @Builder
  sample(kind: string) {
    Column({ space: 10 }) {
      Text(this.label(kind)).fontSize(17).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      DesktopGalleryPreview({ kind: kind, wide: !this.compact.includes(kind),
        art: this.vm.localized(DecorArt.preset(kind)), now: this.now })
      Row({ space: 8 }) {
        this.sizeButton(kind, true)
        this.sizeButton(kind, false)
      }.width('100%')
      Button({ type: ButtonType.Normal }) {
        Text($r('app.string.widget_options_add')).fontSize(14).fontWeight(FontWeight.Medium)
          .textAlign(TextAlign.Center).fontColor($r('app.color.text_primary'))
      }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .constraintSize({ minHeight: 44 }).width('100%').hoverEffect(HoverEffect.Highlight)
        .enabled(!this.vm.saving).onClick((): void => { this.openManager(kind); })
      if (this.managerUnavailable === kind) {
        Text($r('app.string.desktop_gallery_help')).fontSize(13).width('100%').fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').padding(14).borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  catalog() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.wide) {
          Text($r('app.string.desktop_gallery_add')).fontSize(18).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary')).width('100%')
        }
        ForEach(DecorInstance.KINDS, (kind: string) => {
          this.sample(kind)
        }, (kind: string): string => kind)
      }.width('100%').constraintSize({ maxWidth: 560 }).padding(14)
    }.width('100%').height('100%').align(Alignment.Top)
      .scrollBar(BarState.Auto).fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  instance(ticket: number, item: DecorInstance, index: number) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Image($rawfile(`icons/NameCardPic/${item.art.picture}.png`)).width('30%').height(64)
          .objectFit(ImageFit.Cover).draggable(false).borderRadius(10)
        Column({ space: 3 }) {
          Text($r('app.string.desktop_gallery_number', index + 1)).fontSize(13).fontColor($r('app.color.app_primary_text'))
          Text(this.label(item.kind)).fontWeight(FontWeight.Medium).fontSize(16).fontColor($r('app.color.text_primary'))
          Text(this.vm.localized(item.art).name + (item.dimension === 3 ? ' · 2×4' : ' · 2×2'))
            .fontSize(14).fontColor($r('app.color.text_secondary'))
          if (item.daily && item.kind !== 'CharacterBirthday') {
            Text($r('app.string.desktop_gallery_daily')).fontSize(13).fontColor($r('app.color.text_secondary'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding({ top: 10, bottom: 10 })
    }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .width('100%').constraintSize({ minHeight: 84 }).hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true).enabled(!this.vm.loading && !this.vm.instancesFailed)
      .onClick((): void => {
        this.vm.edit(ticket, item);
        if (this.vm.target !== undefined) { this.manage = true; }
      })
  }

  @Builder
  choicesRow(ticket: number, art: DecorArt) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 8 }) {
        MetaIcon({ category: 'AvatarIcon', name: art.icon, iconSize: 36, circular: true, passive: true, previewOnly: true })
        Column({ space: 3 }) {
          Text(art.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          if (this.vm.birthday()) {
            Text(DecorArt.birthLabel(art.birth)).fontSize(13).fontColor($r('app.color.text_secondary'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Image($rawfile(`icons/NameCardPic/${art.picture}.png`))
          .width('32%').height(50).objectFit(ImageFit.Cover).borderRadius(8).draggable(false)
        Text(this.vm.art.avatarId === art.avatarId ? '✓' : '').width(17).fontSize(15)
          .fontColor($r('app.color.app_primary_text'))
      }.width('100%').padding(8)
    }.width('100%').borderRadius(10).constraintSize({ minHeight: 66 })
      .backgroundColor(this.vm.art.avatarId === art.avatarId ? $r('app.color.app_primary_bg') : Color.Transparent)
      .hoverEffect(HoverEffect.Highlight).accessibilitySelected(this.vm.art.avatarId === art.avatarId)
      .accessibilityGroup(true)
      .onClick((): void => {
        if (this.source.getItems().includes(art)) { this.vm.choose(ticket, art); }
      })
  }

  @Builder
  picker(ticket: number) {
    Column({ space: 8 }) {
      List({ scroller: this.list, space: 4 }) {
        ListItem() {
          Column({ space: 8 }) {
            Text($r('app.string.desktop_gallery_choose')).fontSize(17).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).width('100%')
            TextInput({ text: this.vm.query, placeholder: $r('app.string.widget_options_search') })
              .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
              .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).height(44).fontSize(14)
              .onChange((value: string): void => { this.search(ticket, value); })
            if (this.count === 0) {
              Text($r('app.string.widget_options_no_match')).fontSize(14).fontColor($r('app.color.text_secondary'))
            }
          }.width('100%')
        }
        LazyForEach(this.source, (art: DecorArt) => {
          ListItem() { this.choicesRow(ticket, art) }
        }, (art: DecorArt): string => ticket + '_' + art.avatarId)
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(2)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .height(44).width('100%').hoverEffect(HoverEffect.Highlight)
        .onClick((): void => { this.vm.back(ticket); })
    }.width('100%').height('100%').padding(12)
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .borderRadius($r('app.float.card_radius'))
  }

  @Builder
  rotation(ticket: number, daily: boolean) {
    Button({ type: ButtonType.Normal }) {
      Text(daily ? $r('app.string.desktop_gallery_daily') : $r('app.string.desktop_gallery_fixed'))
        .fontColor(this.vm.daily === daily ? $r('app.color.on_accent') : $r('app.color.text_primary'))
        .fontSize(14).textAlign(TextAlign.Center)
    }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.vm.daily === daily))
      .layoutWeight(1).constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
      .accessibilitySelected(this.vm.daily === daily)
      .onClick((): void => { this.vm.rotate(ticket, daily); })
  }

  @Builder
  slider(ticket: number, scale: boolean) {
    Column() {
      Row({ space: 8 }) {
        Text(scale ? $r('app.string.widget_options_scale') : $r('app.string.widget_options_blur'))
          .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(scale ? this.vm.artScale + '%' : String(this.vm.blurRadius))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
      }.width('100%')
      Slider({ value: scale ? this.vm.artScale : this.vm.blurRadius,
        min: scale ? 100 : 0, max: scale ? 160 : 24, step: 1 })
        .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .width('100%').height(44).showTips(true).hoverEffect(HoverEffect.Highlight)
        .selectedColor($r('app.color.app_primary')).trackColor($r('app.color.widget_track'))
        .accessibilityText(scale ? $r('app.string.widget_options_scale') : $r('app.string.widget_options_blur'))
        .onChange((value: number, _mode: SliderChangeMode): void => { this.vm.adjust(ticket, scale, value); })
    }.width('100%')
  }

  @Builder
  editorAction(ticket: number, save: boolean) {
    Button({ type: ButtonType.Normal }) {
      Text(save ? $r('app.string.ui_action_save') : $r('app.string.widget_options_defaults'))
        .fontSize(14).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .fontColor(save ? $r('app.color.on_accent') : $r('app.color.text_primary'))
    }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, save))
      .constraintSize({ minHeight: 44 }).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
      .enabled(save ? this.vm.canSave() : (this.vm.artScale !== 100 || this.vm.blurRadius !== 0))
      .onClick((): void => {
        if (save) { this.vm.save(ticket); } else { this.vm.defaults(ticket); }
      })
  }

  @Builder
  editor(ticket: number) {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text($r('app.string.desktop_gallery_number', this.vm.ordinal())).fontSize(13)
            .fontColor($r('app.color.app_primary_text'))
          Text(this.label(this.vm.target?.kind ?? '')).fontSize(17).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button(this.vm.changed() ? $r('app.string.common_cancel') : $r('app.string.ui_action_close'),
          { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).constraintSize({ maxWidth: '48%' }).hoverEffect(HoverEffect.Highlight)
          .enabled(!this.vm.saving && !this.vm.loading)
          .onClick((): void => { this.vm.back(ticket); })
      }.width('100%')
      DesktopGalleryPreview({ kind: this.vm.target?.kind ?? '', wide: this.vm.target?.dimension === 3,
        art: this.vm.preview(new Date(this.now)), now: this.now,
        artScale: this.vm.artScale, blurRadius: this.vm.blurRadius })
      Column({ space: 10 }) {
        this.slider(ticket, true)
        this.slider(ticket, false)
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            MetaIcon({ category: 'AvatarIcon', name: this.vm.art.icon, iconSize: 36,
              circular: true, passive: true, previewOnly: true })
            Text(this.vm.art.name).layoutWeight(1).fontSize(15).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.desktop_gallery_choose')).constraintSize({ maxWidth: '45%' }).fontSize(14)
              .fontColor($r('app.color.app_primary_text')).textAlign(TextAlign.End)
          }.width('100%').padding({ top: 6, bottom: 6 })
        }.attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width('100%').constraintSize({ minHeight: 48 }).hoverEffect(HoverEffect.Highlight)
          .accessibilityGroup(true).enabled(this.vm.choices.length > 0)
          .onClick((): void => { this.openPicker(ticket); })
        if (!this.vm.birthday()) {
          Row({ space: 8 }) {
            this.rotation(ticket, false)
            this.rotation(ticket, true)
          }.width('100%')
          if (this.vm.daily) {
            Text($r('app.string.desktop_gallery_daily_note')).width('100%').fontSize(13)
              .fontColor($r('app.color.text_secondary'))
          }
        }
        Row({ space: 8 }) {
          this.editorAction(ticket, false)
          this.editorAction(ticket, true)
        }.width('100%')
      }.width('100%').enabled(!this.vm.loading && !this.vm.saving && !this.vm.instancesFailed)
      if (this.vm.saving || this.vm.result !== GalleryResult.Idle) {
        Text(this.feedback()).fontSize(13).width('100%')
          .fontColor(this.vm.result === GalleryResult.Failed && !this.vm.saving
            ? $r('app.color.danger_text') : $r('app.color.text_secondary'))
      }
    }.width('100%').padding(14).borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  manager(ticket: number) {
    Scroll() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text($r('app.string.desktop_gallery_manage')).fontSize(18).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          Button(this.vm.instancesFailed || this.vm.choicesFailed ? $r('app.string.common_retry') :
            $r('app.string.common_refresh'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).constraintSize({ maxWidth: '45%' }).hoverEffect(HoverEffect.Highlight)
            .enabled(!this.vm.loading && !this.vm.saving)
            .onClick((): void => { this.refresh(); })
        }.width('100%')
        if (!this.vm.loading && (this.vm.instancesFailed || this.vm.choicesFailed)) {
          Text(this.vm.instancesFailed ? $r('app.string.desktop_gallery_failed') : $r('app.string.widget_options_load_failed'))
            .fontSize(14).fontColor($r('app.color.danger_text')).width('100%')
        }
        if (this.vm.target !== undefined) {
          this.editor(ticket)
        } else {
          if (this.vm.result === GalleryResult.Removed) {
            Text($r('app.string.desktop_gallery_removed')).fontSize(14).fontColor($r('app.color.text_secondary')).width('100%')
          }
          if (this.vm.instances.length > 0) {
            ForEach(this.vm.instances, (item: DecorInstance, index: number) => {
              this.instance(ticket, item, index)
            }, (_item: DecorInstance, index: number): string => ticket + '_' + index)
          } else if (this.vm.loading) {
            LoadingProgress().width(36).height(36).color($r('app.color.app_primary'))
          } else if (!this.vm.instancesFailed) {
            Text($r('app.string.desktop_gallery_empty')).fontSize(15).width('100%')
              .fontColor($r('app.color.text_secondary'))
            if (!this.wide) {
              Button($r('app.string.desktop_gallery_add'), { type: ButtonType.Normal })
                .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
                .height(44).width('100%').hoverEffect(HoverEffect.Highlight)
                .onClick((): void => { this.manage = false; })
            }
          }
        }
      }.width('100%').padding(14).constraintSize({ maxWidth: 620 })
    }.width('100%').height('100%').align(Alignment.Top)
      .scrollBar(BarState.Auto).fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  management() {
    ForEach([this.vm.revision], (ticket: number) => {
      if (this.vm.picking) {
        this.picker(ticket)
      } else {
        this.manager(ticket)
      }
    }, (ticket: number): string => String(ticket))
  }

  build() {
    Stack() {
      PageBackdrop()
      Column() {
        PageHeader({ title: $r('app.string.desktop_gallery_title'), topAvoidVp: this.topAvoidVp,
          onBack: (): void => { this.goBack(); } })
        if (!this.wide && this.vm.target === undefined) {
          Row({ space: 8 }) {
            this.tab(false)
            this.tab(true)
          }.width('100%').padding({ left: 14, right: 14, bottom: 4 })
        }
        Row() {
          if (this.wide || (!this.manage && this.vm.target === undefined)) {
            Column() { this.catalog() }.layoutWeight(1).height('100%')
          }
          if (this.wide || this.manage || this.vm.target !== undefined) {
            Column() { this.management() }.layoutWeight(1).height('100%')
          }
        }.width('100%').layoutWeight(1)
      }.width('100%').height('100%').padding({ bottom: this.bottomAvoidVp })
        .onAreaChange((_previous: Area, area: Area): void => { this.wide = Number(area.width) >= 840; })
    }.width('100%').height('100%')
  }
}
