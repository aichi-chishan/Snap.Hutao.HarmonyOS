import { DailyCardBackgroundViewModel } from '../viewmodel/DailyCardBackgroundViewModel';
import { DailyCardBackground } from '../service/DailyCardBackgroundService';
import { AppButtonModifier } from '../common/UiSurface';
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

  @Builder
  pictureRow(item: DailyCardBackground) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 10 }) {
        MetaIcon({ category: 'AvatarIcon', name: item.icon, iconSize: 36, circular: true })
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

  build() {
    Column({ space: 10 }) {
      Text('所有实时便笺桌面卡片共用一张背景，无需拥有对应角色。')
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: this.vm.query, placeholder: '输入角色名、英文代号或 ID' })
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
        if (this.vm.query.trim().length > 0) {
          Text('没有匹配的角色').fontSize(13).fontColor($r('app.color.text_secondary'))
        } else {
          Button($r('app.string.common_retry'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).height(44)
            .onClick((): void => { this.reload(); })
        }
      } else {
        List({ space: 4 }) {
          LazyForEach(this.source, (item: DailyCardBackground) => {
            ListItem() { this.pictureRow(item) }
          }, (item: DailyCardBackground): string => `${item.avatarId}:${item.name}:${item.icon}:${item.picture}`)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).cachedCount(2)
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16, bottom: 12 })
  }
}
