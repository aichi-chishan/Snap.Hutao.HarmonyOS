/** A decorative ArkTS form. All art is supplied by the installed package. */
interface CharacterPortraitRoute {
  targetPage: string;
}

interface CharacterPortraitAction {
  action: string;
  abilityName: string;
  moduleName: string;
  params: CharacterPortraitRoute;
}

@Entry
@ComponentV2
struct CharacterPortrait {
  @Local formDimension: string = '2';
  @Local picture: string = 'UI_NameCardPic_Ganyu_P';
  @Local icon: string = 'UI_AvatarIcon_Ganyu';
  @Local characterName: string = '甘雨';
  @Local characterTitle: string = '循循守月';
  @Local birth: string = '12.02';
  @Local daysLeft: string = '';
  @Local artScale: string = '100';
  @Local blurRadius: string = '0';

  private artPath(): string {
    const file: string = /^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(this.picture) ?
      this.picture : 'UI_NameCardPic_Ganyu_P';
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
    const action: CharacterPortraitAction = {
      action: 'router', abilityName: 'EntryAbility', moduleName: 'entry', params: { targetPage: 'desktopGallery' }
    };
    postCardAction(this, action);
  }

  private iconPath(): string {
    const file: string = /^UI_AvatarIcon_[A-Za-z0-9_-]+$/.test(this.icon) ? this.icon : 'UI_AvatarIcon_Ganyu';
    return 'icons/AvatarIcon/' + file + '.png';
  }

  @Builder
  portraitDisc() {
    Image($rawfile(this.iconPath()))
      .width(this.formDimension === '3' ? 92 : 72)
      .height(this.formDimension === '3' ? 92 : 72)
      .objectFit(ImageFit.Cover)
      .backgroundColor($r('app.color.decor_portrait_disc'))
      .border({ width: 1.5, radius: 52, color: $r('app.color.decor_rim') })
      .borderRadius(52).clip(true)
  }

  @Builder
  caption() {
    Column({ space: 3 }) {
      Text(this.characterName).fontColor($r('app.color.image_foreground')).fontWeight(FontWeight.Bold)
        .fontSize(this.formDimension === '3' ? 24 : 18).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.characterTitle) {
        Text(this.characterTitle).fontColor($r('app.color.image_foreground')).fontSize(12)
          .maxLines(2).textAlign(this.formDimension === '3' ? TextAlign.Start : TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.alignItems(this.formDimension === '3' ? HorizontalAlign.Start : HorizontalAlign.Center).width('100%')
  }

  @Builder
  illustration() {
    if (this.formDimension === '3') {
      Row({ space: 16 }) {
        this.portraitDisc()
        Column() { this.caption() }.layoutWeight(1)
      }.width('100%').padding({ left: 18, right: 16 }).accessibilityGroup(true)
    } else {
      Column({ space: 6 }) {
        this.portraitDisc()
        this.caption()
      }.width('100%').padding({ left: 8, right: 8 }).accessibilityGroup(true)
    }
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
