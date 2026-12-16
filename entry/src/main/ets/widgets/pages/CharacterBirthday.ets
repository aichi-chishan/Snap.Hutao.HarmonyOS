/** A decorative ArkTS form. All art is supplied by the installed package. */
interface CharacterBirthdayRoute {
  targetPage: string;
}

interface CharacterBirthdayAction {
  action: string;
  abilityName: string;
  moduleName: string;
  params: CharacterBirthdayRoute;
}

@Entry
@ComponentV2
struct CharacterBirthday {
  @Local formDimension: string = '2';
  @Local picture: string = 'UI_NameCardPic_Furina_P';
  @Local icon: string = 'UI_AvatarIcon_Furina';
  @Local characterName: string = '芙宁娜';
  @Local characterTitle: string = '不休独舞';
  @Local birth: string = '10.13';
  @Local daysLeft: string = '';
  @Local artScale: string = '100';
  @Local blurRadius: string = '0';

  private artPath(): string {
    const file: string = /^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(this.picture) ?
      this.picture : 'UI_NameCardPic_Furina_P';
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
    const action: CharacterBirthdayAction = {
      action: 'router', abilityName: 'EntryAbility', moduleName: 'entry', params: { targetPage: 'desktopGallery' }
    };
    postCardAction(this, action);
  }

  private iconPath(): string {
    const file: string = /^UI_AvatarIcon_[A-Za-z0-9_-]+$/.test(this.icon) ? this.icon : 'UI_AvatarIcon_Furina';
    return 'icons/AvatarIcon/' + file + '.png';
  }

  @Builder
  portraitDisc() {
    Image($rawfile(this.iconPath()))
      .width(this.formDimension === '3' ? 66 : 44)
      .height(this.formDimension === '3' ? 66 : 44)
      .objectFit(ImageFit.Cover)
      .backgroundColor($r('app.color.decor_portrait_disc'))
      .border({ width: 1.5, radius: 52, color: $r('app.color.decor_rim') })
      .borderRadius(52).clip(true)
  }

  private countdown(): ResourceStr {
    if (this.daysLeft === '0') { return $r('app.string.desktop_gallery_today'); }
    if (/^[1-9]\d{0,3}$/.test(this.daysLeft)) { return $r('app.string.desktop_gallery_days', this.daysLeft); }
    return $r('app.string.desktop_gallery_birthday');
  }

  @Builder
  dateBlock() {
    Column({ space: 3 }) {
      Text(this.birth).fontColor($r('app.color.image_foreground'))
        .fontWeight(FontWeight.Bold).fontSize(this.formDimension === '3' ? 33 : 21).maxLines(1)
      Text(this.countdown()).fontSize(this.formDimension === '3' ? 16 : 13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.image_foreground')).maxLines(2).textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }.alignItems(HorizontalAlign.Center).width('100%')
  }

  @Builder
  illustration() {
    if (this.formDimension === '3') {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          this.portraitDisc()
          Text(this.characterName).fontColor($r('app.color.image_foreground')).fontWeight(FontWeight.Medium)
            .fontSize(15).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(9)
        Column() { this.dateBlock() }.layoutWeight(11)
          .padding({ left: 6, top: 13, right: 6, bottom: 13 }).backgroundColor($r('app.color.decor_calendar'))
          .borderRadius(15).border({ width: 1, color: $r('app.color.decor_rim') })
      }.width('100%').padding(12).accessibilityGroup(true)
    } else {
      Column({ space: 4 }) {
        this.portraitDisc()
        Text(this.characterName).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.image_foreground')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        this.dateBlock()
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
