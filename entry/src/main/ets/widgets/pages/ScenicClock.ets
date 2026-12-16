/** A decorative ArkTS form. All art is supplied by the installed package. */
interface ScenicClockRoute {
  targetPage: string;
}

interface ScenicClockAction {
  action: string;
  abilityName: string;
  moduleName: string;
  params: ScenicClockRoute;
}

@Entry
@ComponentV2
struct ScenicClock {
  @Local formDimension: string = '2';
  @Local picture: string = 'UI_NameCardPic_Kazuha_P';
  @Local icon: string = 'UI_AvatarIcon_Kazuha';
  @Local characterName: string = '枫原万叶';
  @Local characterTitle: string = '红叶逐荒波';
  @Local birth: string = '10.29';
  @Local daysLeft: string = '';
  @Local artScale: string = '100';
  @Local blurRadius: string = '0';

  private artPath(): string {
    const file: string = /^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(this.picture) ?
      this.picture : 'UI_NameCardPic_Kazuha_P';
    return 'icons/NameCardPic/' + file + '.png';
  }

  private pictureZoom(): number {
    const value: number = Number(this.artScale);
    return Number.isInteger(value) && value >= 100 && value <= 160 ? value / 100 : 1;
  }

  private pictureBlur(): number {
    const value: number = Number(this.blurRadius);
    return Number.isInteger(value) && value >= 0 && value <= 24 ? value : 0;
  }

  private editCard(): void {
    const action: ScenicClockAction = {
      action: 'router', abilityName: 'EntryAbility', moduleName: 'entry', params: { targetPage: 'desktopGallery' }
    };
    postCardAction(this, action);
  }

  @Builder
  illustration() {
    Column({ space: 1 }) {
      TextClock()
        .format('HH:mm').fontSize(this.formDimension === '3' ? 56 : 39)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.image_foreground'))
      TextClock()
        .format('MM.dd  EEE').fontSize(this.formDimension === '3' ? 16 : 13)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.image_foreground'))
    }.alignItems(HorizontalAlign.Center).accessibilityGroup(true)
  }

  build() {
    Stack() {
      Image($rawfile(this.artPath())).width('100%').height('100%').objectFit(ImageFit.Cover)
        .scale({ x: this.pictureZoom(), y: this.pictureZoom() })
        .blur(this.pictureBlur())
      Column().width('100%').height('100%').backgroundColor($r('app.color.decor_shade'))
      this.illustration()
    }.width('100%').height('100%').borderRadius(20).clip(true)
      .backgroundColor($r('app.color.widget_face'))
      .onClick((): void => this.editCard())
  }
}
