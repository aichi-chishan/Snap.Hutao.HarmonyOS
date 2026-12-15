import { bundleManager, Want } from '@kit.AbilityKit';
import { formInfo, formProvider } from '@kit.FormKit';
import { DailyCardBackgroundViewModel } from '../viewmodel/DailyCardBackgroundViewModel';
import { DailyCardBackground } from '../service/DailyCardBackgroundService';
import { UiSurface, AppButtonModifier, FieldSurfaceModifier } from '../common/UiSurface';
import { SimpleDataSource } from './SimpleDataSource';
import { MetaIcon } from './MetaIcon';

/** 仅在便笺页的背景选择面板展开时加载候选，预览复用桌面卡片的随包大图。 */
@Component
export struct DailyCardBackgroundPicker {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('helpLocaleVersion') @Watch('reload') localeVersion: number = 0;
  @State vm: DailyCardBackgroundViewModel = new DailyCardBackgroundViewModel();
  @State private count: number = 0;
  @State private managerUnavailable: boolean = false;
  private source: SimpleDataSource<DailyCardBackground> = new SimpleDataSource<DailyCardBackground>([]);

  aboutToAppear(): void {
    this.vm.activate();
    this.reload();
  }

  aboutToDisappear(): void { this.vm.dispose(); }

  private async reload(): Promise<void> {
    if (await this.vm.load()) { this.updateList(); }
  }

  private updateList(): void {
    const rows: DailyCardBackground[] = this.vm.visible();
    this.count = rows.length;
    this.source.notifyDataReload(rows);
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
    .enabled(!this.vm.saving && !this.vm.loading)
    .accessibilitySelected(this.vm.selected === item.picture).accessibilityText(item.name)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => { this.vm.select(item.picture); })
  }

  @Builder
  controls() {
    Column({ space: 10 }) {
      Text('添加到桌面').fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Row({ space: 8 }) {
        Button('2×2 紧凑卡片', { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).layoutWeight(1).onClick((): void => { this.openManager(false); })
        Button('2×4 宽卡片', { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).layoutWeight(1).onClick((): void => { this.openManager(true); })
      }.width('100%')
      if (this.managerUnavailable) {
        Text('无法打开系统卡片管理，可尝试从桌面添加「实时便笺」。')
          .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      Text('名片背景').fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Text('所有实时便笺桌面卡片共用一张背景，无需拥有对应角色。')
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: this.vm.query, placeholder: '输入角色名、英文代号或 ID' })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .height(44).fontSize(14)
        .onChange((text: string): void => { this.vm.query = text; this.updateList(); })
      Button(this.vm.selected.length === 0 ? '无背景  ✓' : '无背景', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44).width('100%')
        .enabled(!this.vm.saving && !this.vm.loading).accessibilitySelected(this.vm.selected.length === 0)
        .onClick((): void => { this.vm.select(''); })
      if (this.vm.message.length > 0 || this.vm.saving) {
        Text(this.vm.saving ? '正在更新卡片…' : this.vm.message)
          .width('100%').fontSize(13).fontColor($r('app.color.text_secondary'))
      }
      if (this.vm.loading) {
        LoadingProgress().width(32).height(32).color($r('app.color.app_primary'))
      } else if (this.count === 0) {
        if (!this.vm.loadFailed && this.vm.query.trim().length > 0) {
          Text('没有匹配的角色').fontSize(13).fontColor($r('app.color.text_secondary'))
        } else {
          Button($r('app.string.common_retry'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .onClick((): void => { this.reload(); })
        }
      }
    }.width('100%').padding({ bottom: 6 })
  }

  build() {
    List({ space: 4 }) {
      ListItem() { this.controls() }
      if (!this.vm.loading && this.count > 0) {
        LazyForEach(this.source, (item: DailyCardBackground) => {
          ListItem() { this.pictureRow(item) }
        }, (item: DailyCardBackground): string => `${item.avatarId}:${item.name}:${item.icon}:${item.picture}`)
      }
    }.width('100%').height('100%').scrollBar(BarState.Auto).cachedCount(2)
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      .padding({ left: 16, right: 16, bottom: 12 })
  }
}
