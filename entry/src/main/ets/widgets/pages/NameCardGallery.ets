/** A decorative ArkTS form. All art is supplied by the installed package. */
interface NameCardGalleryRoute {
  targetPage: string;
}

interface NameCardGalleryAction {
  action: string;
  abilityName: string;
  moduleName: string;
  params: NameCardGalleryRoute;
}

@Entry
@ComponentV2
struct NameCardGallery {
  @Local formDimension: string = '3';
  @Local picture: string = 'UI_NameCardPic_Hutao_P';
  @Local icon: string = 'UI_AvatarIcon_Hutao';
  @Local characterName: string = '胡桃';
  @Local characterTitle: string = '雪霁梅香';
  @Local birth: string = '07.15';
  @Local daysLeft: string = '';
  @Local artScale: string = '100';
  @Local blurRadius: string = '0';

  private artPath(): string {
    const file: string = /^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(this.picture) ?
      this.picture : 'UI_NameCardPic_Hutao_P';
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
    const action: NameCardGalleryAction = {
      action: 'router', abilityName: 'EntryAbility', moduleName: 'entry', params: { targetPage: 'desktopGallery' }
    };
    postCardAction(this, action);
  }

  build() {
    Stack() {
      Image($rawfile(this.artPath())).width('100%').height('100%').objectFit(ImageFit.Cover)
        .scale({ x: this.pictureZoom(), y: this.pictureZoom() })
        .blur(this.pictureBlur())
        .accessibilityText(this.characterName)
    }.width('100%').height('100%').borderRadius(20).clip(true)
      .backgroundColor($r('app.color.widget_face'))
      .onClick((): void => this.editCard())
  }
}
