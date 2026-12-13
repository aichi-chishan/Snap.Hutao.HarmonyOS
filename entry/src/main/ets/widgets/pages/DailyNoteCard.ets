/**
 * DailyNoteCard.ets — 实时便笺桌面卡片（ArkTS 卡片, rootId: DailyNoteCard）
 * 版面按尺寸分形态：formDimension 推送键判定宽窄（'2'=2*2 / '3'=2*4；
 * 卡片不支持 onAreaChange，尺寸只能由提供方推送——见 DailyNoteService.publishCard）。
 *   2*2 紧凑竖排：环居中 + 数值 + 昵称 + 恢复/每日两行（昵称与数值不再同行挤压）；
 *   2*4 宽卡：主角色固定，右侧每页最多两个附加角色。翻页不请求数据。
 *
 * 数据链路（API 23+ V2 卡片，依据官方《卡片状态变量迁移》文档）：
 *   nickname / resin / maxResin / expeditionText / dailyText / homeCoinText
 *   / refreshText / resinRecoveryText / tipText（顶层 = 当前账号条目）
 *   entryCount + entry{1..5}_<同名键>（其余已追踪账号条目）
 *   formDimension（卡片尺寸枚举字符串，由提供方按 RunningFormInfo.dimension 注入）
 * 手动刷新：卡片右上角 ⟳ → postCardAction(message) → FormExtensionAbility.onFormEvent。
 * 卡片侧使用 @Entry @ComponentV2（无需 LocalStorage），@Local 变量名与推送键一一对应，
 * 系统按变量名匹配注入刷新数据。注意：@ComponentV2 不支持 LocalStorage 相关能力，
 * 严禁回退为 @Entry(storage) + storage.get('formData') 的写法。
 * @Builder 只用单参槽位（slot 为常量）+ 渲染期私有方法读 @Local，遵守多参不刷新规则。
 */
/** 卡片 → FormExtensionAbility 的 message 事件参数（ArkTS 禁止未类型化对象字面量） */
interface CardMessageParams {
  method: string;
}

interface CardMessageAction {
  action: string;
  abilityName: string;
  moduleName: string;
  params: CardMessageParams;
}

@Entry
@ComponentV2
struct DailyNoteCard {
  @Local nickname: string = '--';
  @Local resin: string = '--';
  @Local maxResin: string = '--';
  @Local expeditionText: string = '--';
  @Local dailyText: string = '--';
  @Local homeCoinText: string = '--';
  @Local refreshText: string = '--';
  @Local resinRecoveryText: string = '--';
  /** 卡片内状态提示（刷新中/失败原因），由提供方推送；空串表示无提示 */
  @Local tipText: string = '';
  /** 条目总数（含主条目，上限 6）；字符串由推送方给出，卡面解析 */
  @Local entryCount: string = '1';
  /** Fresh pushes start on the most recently updated secondary roles. */
  @Local extraPage: string = '0';
  /** 卡片尺寸枚举（'2'=2*2 / '3'=2*4），由提供方按 RunningFormInfo.dimension 注入 */
  @Local formDimension: string = '2';
  /** 卡面背景名片图（NameCardPic 文件名去扩展名）；空串走纯色卡面 */
  @Local nameCardPic: string = '';
  @Local entry1_nickname: string = '';
  @Local entry1_resin: string = '';
  @Local entry1_maxResin: string = '';
  @Local entry1_expeditionText: string = '';
  @Local entry1_dailyText: string = '';
  @Local entry1_homeCoinText: string = '';
  @Local entry1_refreshText: string = '';
  @Local entry1_resinRecoveryText: string = '';
  @Local entry2_nickname: string = '';
  @Local entry2_resin: string = '';
  @Local entry2_maxResin: string = '';
  @Local entry2_expeditionText: string = '';
  @Local entry2_dailyText: string = '';
  @Local entry2_homeCoinText: string = '';
  @Local entry2_refreshText: string = '';
  @Local entry2_resinRecoveryText: string = '';
  @Local entry3_nickname: string = '';
  @Local entry3_resin: string = '';
  @Local entry3_maxResin: string = '';
  @Local entry3_expeditionText: string = '';
  @Local entry3_dailyText: string = '';
  @Local entry3_homeCoinText: string = '';
  @Local entry3_refreshText: string = '';
  @Local entry3_resinRecoveryText: string = '';
  @Local entry4_nickname: string = '';
  @Local entry4_resin: string = '';
  @Local entry4_maxResin: string = '';
  @Local entry4_expeditionText: string = '';
  @Local entry4_dailyText: string = '';
  @Local entry4_homeCoinText: string = '';
  @Local entry4_refreshText: string = '';
  @Local entry4_resinRecoveryText: string = '';
  @Local entry5_nickname: string = '';
  @Local entry5_resin: string = '';
  @Local entry5_maxResin: string = '';
  @Local entry5_expeditionText: string = '';
  @Local entry5_dailyText: string = '';
  @Local entry5_homeCoinText: string = '';
  @Local entry5_refreshText: string = '';
  @Local entry5_resinRecoveryText: string = '';

  /** 手动刷新：message 事件 → FormExtensionAbility.onFormEvent（拉取最新便笺并回推卡片）。
   *  先本地置"刷新中…"给即时反馈，提供方回推的数据/提示会覆盖它。 */
  private requestRefresh(): void {
    this.tipText = '刷新中…';
    const action: CardMessageAction = {
      action: 'message',
      abilityName: 'DailyNoteFormExtensionAbility',
      moduleName: 'entry',
      params: { method: 'refresh' },
    };
    postCardAction(this, action);
  }

  /** 条目槽位取值（渲染期读 @Local；slot 0=主条目，1..5=其余追踪账号） */
  private entryField(slot: number, field: string): string {
    if (slot === 1) {
      if (field === 'nickname') { return this.entry1_nickname; }
      if (field === 'resin') { return this.entry1_resin; }
      if (field === 'maxResin') { return this.entry1_maxResin; }
      if (field === 'expeditionText') { return this.entry1_expeditionText; }
      if (field === 'dailyText') { return this.entry1_dailyText; }
      if (field === 'homeCoinText') { return this.entry1_homeCoinText; }
      if (field === 'refreshText') { return this.entry1_refreshText; }
      if (field === 'resinRecoveryText') { return this.entry1_resinRecoveryText; }
      return '';
    }
    if (slot === 2) {
      if (field === 'nickname') { return this.entry2_nickname; }
      if (field === 'resin') { return this.entry2_resin; }
      if (field === 'maxResin') { return this.entry2_maxResin; }
      if (field === 'expeditionText') { return this.entry2_expeditionText; }
      if (field === 'dailyText') { return this.entry2_dailyText; }
      if (field === 'homeCoinText') { return this.entry2_homeCoinText; }
      if (field === 'refreshText') { return this.entry2_refreshText; }
      if (field === 'resinRecoveryText') { return this.entry2_resinRecoveryText; }
      return '';
    }
    if (slot === 3) {
      if (field === 'nickname') { return this.entry3_nickname; }
      if (field === 'resin') { return this.entry3_resin; }
      if (field === 'maxResin') { return this.entry3_maxResin; }
      if (field === 'expeditionText') { return this.entry3_expeditionText; }
      if (field === 'dailyText') { return this.entry3_dailyText; }
      if (field === 'homeCoinText') { return this.entry3_homeCoinText; }
      if (field === 'refreshText') { return this.entry3_refreshText; }
      if (field === 'resinRecoveryText') { return this.entry3_resinRecoveryText; }
      return '';
    }
    if (slot === 4) {
      if (field === 'nickname') { return this.entry4_nickname; }
      if (field === 'resin') { return this.entry4_resin; }
      if (field === 'maxResin') { return this.entry4_maxResin; }
      if (field === 'expeditionText') { return this.entry4_expeditionText; }
      if (field === 'dailyText') { return this.entry4_dailyText; }
      if (field === 'homeCoinText') { return this.entry4_homeCoinText; }
      if (field === 'refreshText') { return this.entry4_refreshText; }
      if (field === 'resinRecoveryText') { return this.entry4_resinRecoveryText; }
      return '';
    }
    if (slot === 5) {
      if (field === 'nickname') { return this.entry5_nickname; }
      if (field === 'resin') { return this.entry5_resin; }
      if (field === 'maxResin') { return this.entry5_maxResin; }
      if (field === 'expeditionText') { return this.entry5_expeditionText; }
      if (field === 'dailyText') { return this.entry5_dailyText; }
      if (field === 'homeCoinText') { return this.entry5_homeCoinText; }
      if (field === 'refreshText') { return this.entry5_refreshText; }
      if (field === 'resinRecoveryText') { return this.entry5_resinRecoveryText; }
      return '';
    }
    if (field === 'nickname') { return this.nickname; }
    if (field === 'resin') { return this.resin; }
    if (field === 'maxResin') { return this.maxResin; }
    if (field === 'expeditionText') { return this.expeditionText; }
    if (field === 'dailyText') { return this.dailyText; }
    if (field === 'homeCoinText') { return this.homeCoinText; }
    if (field === 'refreshText') { return this.refreshText; }
    if (field === 'resinRecoveryText') { return this.resinRecoveryText; }
    return '';
  }

  private entryResinNum(slot: number): number {
    const n: number = Number(this.entryField(slot, 'resin'));
    return Number.isNaN(n) ? 0 : n;
  }

  private entryMaxResinNum(slot: number): number {
    const n: number = Number(this.entryField(slot, 'maxResin'));
    return Number.isNaN(n) || n <= 0 ? 160 : n;
  }

  private entryCountNum(): number {
    const n: number = Number(this.entryCount);
    if (Number.isNaN(n)) { return 1; }
    return Math.max(1, Math.min(6, Math.floor(n)));
  }

  private hasEntry(slot: number): boolean {
    return this.entryCountNum() > slot && this.entryField(slot, 'resin').length > 0;
  }

  /** 宽卡判定：仅看尺寸键（卡片不支持 onAreaChange 实测） */
  private isWideCard(): boolean {
    return this.formDimension === '3';
  }

  private pageCount(): number {
    return Math.max(1, Math.ceil((this.entryCountNum() - 1) / 2));
  }

  private pageIndex(): number {
    const page: number = Number(this.extraPage);
    return Number.isInteger(page) && page >= 0 && page < this.pageCount() ? page : 0;
  }

  private nextEntries(): void {
    if (this.isWideCard()) { this.extraPage = String((this.pageIndex() + 1) % this.pageCount()); }
  }

  private recoveryLabel(slot: number): ResourceStr {
    const text: string = this.entryField(slot, 'resinRecoveryText');
    if (text === '树脂已满') { return $r('app.string.widget_full'); }
    if (text === '预计已回满，请刷新') { return $r('app.string.widget_check'); }
    if (text.startsWith('回满 ')) { return $r('app.string.widget_full_at', text.slice(3)); }
    return text || '--';
  }

  private quantity(slot: number, field: string): string {
    const text: string = this.entryField(slot, field);
    const value: string = text.replace(/^(每日|派遣|洞天宝钱) /, '');
    return /^\d+\/\d+( ✔)?$/.test(value) ? value : '--';
  }

  @Builder
  activityLine(slot: number) {
    Row({ space: 3 }) {
      Text($r('app.string.widget_daily', this.quantity(slot, 'dailyText')))
        .fontSize(10).fontColor($r('app.color.text_tertiary')).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
      Text('·').fontSize(10).fontColor($r('app.color.text_tertiary'))
      Text($r('app.string.widget_expedition', this.quantity(slot, 'expeditionText')))
        .fontSize(10).fontColor($r('app.color.text_tertiary')).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }
  }

  /** 宽卡小行（槽位 1..5）：小环 + 昵称/数值行 + 恢复行 + 每日·派遣行 */
  @Builder
  entryBlock(slot: number) {
    Row({ space: 8 }) {
      Progress({ value: this.entryResinNum(slot), total: this.entryMaxResinNum(slot), type: ProgressType.Ring })
        .width(32)
        .height(32)
        .color($r('app.color.app_primary'))
        .style({ strokeWidth: 5 })
      Column({ space: 0 }) {
        Row() {
          Text(this.entryField(slot, 'nickname'))
            .fontSize(10)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(`${this.entryField(slot, 'resin')}/ ${this.entryField(slot, 'maxResin')}`)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
        }.width('100%')
        Text(this.recoveryLabel(slot))
          .fontSize(10)
          .fontColor($r('app.color.app_primary_text'))
          .maxLines(1)
        this.activityLine(slot)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
  }

  /** 宽卡主条目大块（slot 恒 0）：大环 + 大字号数值 + 昵称 + 恢复/每日两行 */
  @Builder
  heroBlock(slot: number) {
    Row({ space: 12 }) {
      Progress({ value: this.entryResinNum(slot), total: this.entryMaxResinNum(slot), type: ProgressType.Ring })
        .width(60)
        .height(60)
        .color($r('app.color.app_primary'))
        .style({ strokeWidth: 7 })
      Column({ space: 2 }) {
        Row() {
          Text(this.entryField(slot, 'nickname'))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(`${this.entryField(slot, 'resin')}/ ${this.entryField(slot, 'maxResin')}`)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
        }.width('100%')
        Text(this.recoveryLabel(slot))
          .fontSize(10)
          .fontColor($r('app.color.app_primary_text'))
          .maxLines(1)
        this.activityLine(slot)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
  }

  /** 2*2 紧凑竖排（slot 恒 0）：环居中 + 数值 + 昵称 + 恢复/每日两行，居中分布到标题与底栏之间 */
  @Builder
  compactBlock(slot: number) {
    Column({ space: 1 }) {
      Progress({ value: this.entryResinNum(slot), total: this.entryMaxResinNum(slot), type: ProgressType.Ring })
        .width(40)
        .height(40)
        .color($r('app.color.app_primary'))
        .style({ strokeWidth: 5 })
      Text(`${this.entryField(slot, 'resin')}/ ${this.entryField(slot, 'maxResin')}`)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
      Text(this.entryField(slot, 'nickname'))
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.recoveryLabel(slot))
        .fontSize(10)
        .fontColor($r('app.color.app_primary_text'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      this.activityLine(slot)
    }
    .alignItems(HorizontalAlign.Center)
    .width('100%')
  }

  /** 背景层：名片图全幅铺底 + 半透明遮罩保可读（键空/非法时不渲染，走纯色卡面） */
  @Builder
  backgroundLayer() {
    if (this.nameCardPic.length > 0 && /^[A-Za-z0-9_-]+$/.test(this.nameCardPic)) {
      Image($rawfile(`icons/NameCardPic/${this.nameCardPic}.png`))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
      Column() {}
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.wallpaper_mask'))
    }
  }

  build() {
    Stack() {
      this.backgroundLayer()
      Column() {
      // 标题行（昵称已在主条目块内展示，此处只留标题与手动刷新）
      Row() {
        Text($r('app.string.widget_resin'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.isWideCard() && this.pageCount() > 1) {
          Text(`${this.pageIndex() + 1}/${this.pageCount()}  ›`)
            .fontSize(12).fontColor($r('app.color.app_primary_text'))
            .width(54).height(24).textAlign(TextAlign.Center).borderRadius(12)
            .backgroundColor($r('app.color.app_primary_bg')).hoverEffect(HoverEffect.Highlight)
            .accessibilityText($r('app.string.widget_next'))
            .onClick((): void => this.nextEntries())
        }
        // 手动刷新按钮（对齐系统卡片交互：点击触发提供方拉取最新数据）
        Text('⟳')
          .fontSize(13)
          .fontColor($r('app.color.app_primary_text'))
          .width(32)
          .height(24)
          .textAlign(TextAlign.Center)
          .borderRadius(11)
          .backgroundColor($r('app.color.app_primary_bg'))
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.ui_daily_note_refresh'))
          .margin({ left: 6 })
          .onClick(() => {
            this.requestRefresh();
          })
      }
      .width('100%')
      .height(24)

      if (this.isWideCard() && this.hasEntry(1)) {
        Row({ space: 8 }) {
          Column() { this.compactBlock(0) }.layoutWeight(9)
          Column({ space: 6 }) {
            if (this.pageIndex() === 0) {
              this.entryBlock(1)
              if (this.hasEntry(2)) { this.entryBlock(2) }
            } else if (this.pageIndex() === 1) {
              if (this.hasEntry(3)) { this.entryBlock(3) }
              if (this.hasEntry(4)) { this.entryBlock(4) }
            } else if (this.hasEntry(5)) {
              this.entryBlock(5)
            }
          }.layoutWeight(11)
        }.width('100%').layoutWeight(1)
      } else if (this.isWideCard()) {
        this.heroBlock(0)
      } else {
        // 2*2：紧凑竖排单条目
        this.compactBlock(0)
      }

      // 洞天 / 状态提示 + 更新时间（根列 SpaceBetween 保证贴底）
      Row() {
        if (this.tipText.length > 0) {
          Text(this.tipText === '刷新中…' ? $r('app.string.ui_common_loading') : this.tipText)
            .fontSize(11)
            .fontColor($r('app.color.app_primary_text'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Text($r('app.string.widget_currency', this.quantity(0, 'homeCoinText')))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Text($r('app.string.widget_updated', this.refreshText))
          .fontSize(11)
          .fontColor($r('app.color.text_hint'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '52%' })
      }
      .width('100%')
      .height(18)
    }
    .width('100%')
    .height('100%')
    .padding(8)
    .justifyContent(FlexAlign.SpaceBetween)
    .borderRadius(16)
    .clip(true)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.card_background'))
    .borderRadius(16)
    .clip(true)
  }
}
