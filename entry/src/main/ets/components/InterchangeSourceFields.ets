import { InterchangeSource } from '../model/InterchangeJson';

/** Common source information in the local UIAF and UIGF previews. */
@Component
export struct InterchangeSourceFields {
  @Prop source: InterchangeSource = new InterchangeSource();
  @Prop versionLabel: ResourceStr = 'UIGF';

  private exported(): ResourceStr {
    const seconds: number | undefined = this.source.exportedAt;
    if (seconds === undefined || seconds <= 0 || seconds >= 253402271999) {
      return this.source.exportTime || $r('app.string.ui_update_unknown');
    }
    const date: Date = new Date(seconds * 1000);
    const pad = (value: number): string => value.toString().padStart(2, '0');
    return `${date.getFullYear()}.${pad(date.getMonth() + 1)}.${pad(date.getDate())} ` +
      `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        InterchangeField({ title: $r('app.string.ach_source_app'), value: this.source.app || $r('app.string.ui_update_unknown') })
        InterchangeField({ title: $r('app.string.ach_source_ver'), value: this.source.appVersion || $r('app.string.ui_update_unknown') })
      }.width('100%').alignItems(VerticalAlign.Top)
      Row({ space: 12 }) {
        InterchangeField({ title: $r('app.string.ach_source_time'), value: this.exported() })
        InterchangeField({ title: this.versionLabel, value: this.source.version })
      }.width('100%').alignItems(VerticalAlign.Top)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct InterchangeField {
  @Prop title: ResourceStr = '';
  @Prop value: ResourceStr = '';

  build() {
    Column({ space: 2 }) {
      Text(this.title).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Text(this.value).fontSize(14).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
        .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }
}
