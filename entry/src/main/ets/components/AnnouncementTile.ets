import { Announcement, AnnouncementCountdown, AnnouncementUnit } from '../model/Announcement';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { Motion } from '../common/Motion';
import { CardSurfaceModifier } from '../common/UiSurface';

/** The same official activity card on the home dashboard and the full list. */
@Reusable
@Component
export struct AnnouncementTile {
  @StorageProp('materialMode') mode: number = 0;
  @StorageProp('materialLevel') level: number = -1;
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  @StorageProp('appForeground') @Watch('onContextChanged') foreground: boolean = true;
  @Prop @Watch('onContextChanged') active: boolean = true;
  @Prop @Watch('onContextChanged') item: Announcement = new Announcement();
  @Prop showType: boolean = false;
  onOpen?: (item: Announcement) => void;
  @State private binding: number = 0;
  @State private badge: AnnouncementCountdown = new AnnouncementCountdown();
  @State private zoomed: boolean = false;
  private attached: boolean = false;
  private inView: boolean = false;
  private readonly clock: AnnouncementClock = new AnnouncementClock((): void => this.updateBadge());

  aboutToAppear(): void { this.attach(); }

  private attach(): void {
    this.binding++;
    this.attached = true;
    this.badge = AnnouncementCountdown.at(this.item, Date.now());
  }

  private detach(): void {
    this.clock.cancel();
    this.attached = false;
    this.inView = false;
    this.zoomed = false;
  }

  aboutToDisappear(): void { this.detach(); }
  aboutToRecycle(): void { this.detach(); this.onOpen = undefined; }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.detach();
    this.item = params['item'] as Announcement;
    this.active = params['active'] !== false;
    this.showType = params['showType'] === true;
    this.onOpen = params['onOpen'] as (item: Announcement) => void;
    this.attach();
  }

  private onContextChanged(): void {
    if (!this.attached) { return; }
    this.binding++;
    this.zoomed = false;
    this.updateBadge();
  }

  private setInView(visible: boolean): void {
    this.inView = visible;
    this.updateBadge();
  }

  private updateBadge(): void {
    if (!this.attached || !this.active || !this.foreground || !this.inView) {
      this.clock.cancel();
      return;
    }
    const badge: AnnouncementCountdown = AnnouncementCountdown.at(this.item, Date.now());
    this.badge = badge;
    this.clock.schedule(badge.nextAt);
  }

  private badgeText(): Resource {
    const b: AnnouncementCountdown = this.badge;
    if (b.unit === AnnouncementUnit.Days) {
      return b.pending ? $r('app.string.announcement_starts_days', b.amount) : $r('app.string.announcement_ends_days', b.amount);
    }
    if (b.unit === AnnouncementUnit.Hours) {
      return b.pending ? $r('app.string.announcement_starts_hours', b.amount) : $r('app.string.announcement_ends_hours', b.amount);
    }
    if (b.unit === AnnouncementUnit.Minutes) {
      return b.pending ? $r('app.string.announcement_starts_minutes', b.amount) : $r('app.string.announcement_ends_minutes', b.amount);
    }
    return b.pending ? $r('app.string.announcement_starts_soon') : $r('app.string.announcement_ends_soon');
  }

  /** Native events may arrive after this slot has been assigned another announcement. */
  private accepts(binding: number): boolean {
    return this.attached && this.binding === binding && this.active && this.foreground;
  }

  private openAction(binding: number): () => void {
    return (): void => { if (this.accepts(binding)) { this.onOpen?.(this.item); } };
  }

  private visibilityAction(binding: number): (visible: boolean) => void {
    return (visible: boolean): void => {
      if (this.attached && this.binding === binding) { this.setInView(visible); }
    };
  }

  private hoverAction(binding: number): (hovered: boolean) => void {
    return (hovered: boolean): void => {
      if (!this.accepts(binding)) { return; }
      if (this.reduceMotion || !this.item.banner) { this.zoomed = false; return; }
      this.getUIContext().animateTo(Motion.easeOut(180), (): void => {
        if (this.accepts(binding)) { this.zoomed = hovered && !this.reduceMotion; }
      });
    };
  }

  build() {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Column() {
        Stack({ alignContent: Alignment.Center }) {
          Image(this.item.banner || $r('app.media.nav_Announcement'))
            .alt($r('app.media.nav_Announcement'))
            .width(this.item.banner ? '100%' : 36).height(this.item.banner ? '100%' : 36)
            .objectFit(ImageFit.Cover).draggable(false)
            .scale({ x: this.zoomed && !this.reduceMotion ? 1.05 : 1, y: this.zoomed && !this.reduceMotion ? 1.05 : 1 })
          Row() {
            Text(this.badge.unit === AnnouncementUnit.None ? '' : this.badgeText())
              .fontSize(12).fontWeight(FontWeight.Medium).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '100%' })
              .fontColor(this.badge.pending ? $r('app.color.ann_time_blue') :
                this.badge.urgent ? $r('app.color.ann_time_red') : $r('app.color.image_foreground'))
              .padding({ left: 7, right: 7, top: 4, bottom: 4 })
              .backgroundColor($r('app.color.ann_time_surface')).borderRadius(6)
          }.width('100%').height('100%').justifyContent(FlexAlign.End)
            .alignItems(VerticalAlign.Bottom).padding(6)
            .visibility(this.badge.unit !== AnnouncementUnit.None ? Visibility.Visible : Visibility.None)
        }.width('100%').aspectRatio(1080 / 390).clip(true).backgroundColor($r('app.color.card_inner_tint'))
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(this.item.typeName).fontSize(11).fontColor($r('app.color.app_primary_text'))
              .visibility(this.showType && this.item.typeName.length > 0 ? Visibility.Visible : Visibility.None)
              .constraintSize({ maxWidth: '38%' }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.item.subtitle || this.item.title).fontSize(15).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%')
          Text(this.item.title).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            .visibility(this.item.subtitle && this.item.title !== this.item.subtitle ? Visibility.Visible : Visibility.None)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').constraintSize({ minHeight: 60 }).padding(9).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }
    .width('100%').padding(0)
    .attributeModifier(new CardSurfaceModifier(this.mode, this.level, false))
    .border({ width: 1, radius: 8, color: $r('app.color.card_stroke') }).borderRadius(8).clip(true)
    .accessibilityGroup(true).hoverEffect(HoverEffect.Highlight)
    .onVisibleAreaChange([0], this.visibilityAction(this.binding))
    .onHover(this.hoverAction(this.binding))
    .onClick(this.openAction(this.binding))
  }
}
