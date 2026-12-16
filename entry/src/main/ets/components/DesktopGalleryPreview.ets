import { DecorArt } from '../model/DecorCard';

/** The preview uses only packaged art. Reuse the image source while dragging either slider. */
@Component
export struct DesktopGalleryPreview {
  @Prop kind: string = 'NameCardGallery';
  @Prop wide: boolean = true;
  @Prop @Watch('syncPicture') art: DecorArt = new DecorArt();
  @Prop artScale: number = 100;
  @Prop blurRadius: number = 0;
  @Prop now: number = Date.now();
  @State private picture: Resource | undefined = undefined;
  @State private icon: Resource | undefined = undefined;
  private loaded: string = '';
  private loadedIcon: string = '';

  aboutToAppear(): void { this.syncPicture(); }

  private syncPicture(): void {
    const name: string = /^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(this.art.picture)
      ? this.art.picture : DecorArt.preset(this.kind).picture;
    if (this.loaded !== name) {
      this.loaded = name;
      this.picture = $rawfile(`icons/NameCardPic/${name}.png`);
    }
    if (this.kind !== 'CharacterPortrait' && this.kind !== 'CharacterBirthday') { return; }
    const icon: string = /^UI_AvatarIcon_[A-Za-z0-9_-]+$/.test(this.art.icon)
      ? this.art.icon : DecorArt.preset(this.kind).icon;
    if (this.loadedIcon !== icon) {
      this.loadedIcon = icon;
      this.icon = $rawfile(`icons/AvatarIcon/${icon}.png`);
    }
  }

  private countdown(): ResourceStr {
    const days: string = DecorArt.daysLeft(this.art.birth, new Date(this.now));
    if (!days) { return ''; }
    return days === '0' ? $r('app.string.desktop_gallery_today') : $r('app.string.desktop_gallery_days', days);
  }

  private avatarSize(): number {
    return this.kind === 'CharacterBirthday' ? (this.wide ? 66 : 44) : (this.wide ? 92 : 72);
  }

  @Builder
  avatar() {
    if (this.icon !== undefined) {
      Image(this.icon).width(this.avatarSize()).height(this.avatarSize()).objectFit(ImageFit.Cover)
        .backgroundColor($r('app.color.decor_portrait_disc')).draggable(false)
        .border({ width: 1.5, radius: 52, color: $r('app.color.decor_rim') }).borderRadius(52).clip(true)
    }
  }

  @Builder
  caption() {
    Column({ space: 3 }) {
      Text(this.art.name).fontWeight(this.kind === 'CharacterBirthday' ? FontWeight.Medium : FontWeight.Bold)
        .fontColor($r('app.color.image_foreground')).maxFontSize(this.kind === 'CharacterBirthday' ? 15 : (this.wide ? 24 : 18))
        .minFontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.kind === 'CharacterPortrait' && this.art.title) {
        Text(this.art.title).maxFontSize(12).minFontSize(11).maxLines(2)
          .textAlign(this.wide ? TextAlign.Start : TextAlign.Center).fontColor($r('app.color.image_foreground'))
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.width('100%').alignItems(this.wide && this.kind === 'CharacterPortrait' ? HorizontalAlign.Start : HorizontalAlign.Center)
  }

  @Builder
  birthday() {
    Column({ space: 3 }) {
      Text(DecorArt.birthLabel(this.art.birth)).fontColor($r('app.color.image_foreground')).maxLines(1)
        .maxFontSize(this.wide ? 33 : 21).minFontSize(13).fontWeight(FontWeight.Bold)
      Text(this.countdown()).fontWeight(FontWeight.Medium).fontColor($r('app.color.image_foreground'))
        .maxFontSize(this.wide ? 16 : 13).minFontSize(11).maxLines(2).textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%')
  }

  @Builder
  character() {
    if (this.wide) {
      Row({ space: this.kind === 'CharacterBirthday' ? 8 : 16 }) {
        if (this.kind === 'CharacterBirthday') {
          Column({ space: 3 }) {
            this.avatar()
            this.caption()
          }.layoutWeight(9)
          Column() { this.birthday() }.layoutWeight(11)
            .padding({ left: 6, top: 13, right: 6, bottom: 13 }).backgroundColor($r('app.color.decor_calendar'))
            .borderRadius(15).border({ width: 1, color: $r('app.color.decor_rim') })
        } else {
          this.avatar()
          Column() { this.caption() }.layoutWeight(1)
        }
      }.width('100%').padding({ left: 14, right: 14 })
    } else {
      Column({ space: 5 }) {
        this.avatar()
        this.caption()
        if (this.kind === 'CharacterBirthday') { this.birthday() }
      }.width('100%').padding(8)
    }
  }

  build() {
    Stack() {
      if (this.picture !== undefined) {
        Image(this.picture)
          .width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
          .scale({ x: this.artScale / 100, y: this.artScale / 100 })
          .blur(this.blurRadius)
      }
      if (this.kind !== 'NameCardGallery') {
        Column().width('100%').height('100%').backgroundColor($r('app.color.decor_shade'))
        if (this.kind === 'ScenicClock') {
          Column({ space: 1 }) {
            TextClock().format('HH:mm').fontColor($r('app.color.image_foreground'))
              .fontWeight(FontWeight.Medium).fontSize(this.wide ? '56vp' : '39vp')
            TextClock().format('MM.dd  EEE').fontColor($r('app.color.image_foreground'))
              .fontWeight(FontWeight.Medium).fontSize(this.wide ? '16vp' : '13vp')
          }
        } else {
          this.character()
        }
      }
    }
    .width('100%').constraintSize({ maxWidth: this.wide ? 384 : 178 })
    .aspectRatio(this.wide ? 2 : 1).borderRadius(20).clip(true)
    .accessibilityGroup(true)
  }
}
