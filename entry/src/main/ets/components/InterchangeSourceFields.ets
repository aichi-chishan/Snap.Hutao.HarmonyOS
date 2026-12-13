import { InterchangeSource } from '../model/InterchangeJson';

export interface InterchangeFieldOptions {
  title: ResourceStr;
  value: ResourceStr;
}

export interface InterchangeSourceOptions {
  source: InterchangeSource;
  versionLabel: ResourceStr;
}

function exportDate(source: InterchangeSource): ResourceStr {
  const seconds: number | undefined = source.exportedAt;
  if (seconds === undefined || seconds <= 0 || seconds >= 253402271999) {
    return source.exportTime || $r('app.string.ui_update_unknown');
  }
  const date: Date = new Date(seconds * 1000);
  const pad = (value: number): string => value.toString().padStart(2, '0');
  return `${date.getFullYear()}.${pad(date.getMonth() + 1)}.${pad(date.getDate())} ` +
    `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
}

@Builder
export function InterchangeField($$: InterchangeFieldOptions) {
  Column({ space: 2 }) {
    Text($$.title).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
    Text($$.value).fontSize(14).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
      .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
}

@Builder
export function InterchangeSourceFields($$: InterchangeSourceOptions) {
  Column({ space: 10 }) {
    Row({ space: 12 }) {
      InterchangeField({ title: $r('app.string.ach_source_app'), value: $$.source.app || $r('app.string.ui_update_unknown') })
      InterchangeField({ title: $r('app.string.ach_source_ver'), value: $$.source.appVersion || $r('app.string.ui_update_unknown') })
    }.width('100%').alignItems(VerticalAlign.Top)
    Row({ space: 12 }) {
      InterchangeField({ title: $r('app.string.ach_source_time'), value: exportDate($$.source) })
      InterchangeField({ title: $$.versionLabel, value: $$.source.version })
    }.width('100%').alignItems(VerticalAlign.Top)
  }.width('100%').alignItems(HorizontalAlign.Start)
}
