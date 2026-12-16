/**
 * HarmonyOS V2 desktop form. Strings are injected by field name. Slot 0 is always the selected role.
 * The provider supplies the size, privacy choices and clock-sensitive values. This view never opens storage.
 */
interface CardMessageParams {
  method: string;
}

interface CardMessageAction {
  action: string;
  abilityName: string;
  moduleName: string;
  params: CardMessageParams;
}

interface DailyCardRouteParams {
  targetPage: string;
}

interface DailyCardRouteAction {
  action: string;
  abilityName: string;
  moduleName: string;
  params: DailyCardRouteParams;
}

@Entry
@ComponentV2
struct DailyNoteCard {
  @Local formDimension: string = '2';
  @Local entryCount: string = '0';
  @Local extraPage: string = '0';
  @Local nameCardPic: string = '';
  @Local tipText: string = '';
  @Local artVisibility: string = '68';
  @Local blurRadius: string = '0';
  @Local artScale: string = '100';
  @Local primaryDetail: string = 'expedition';
  @Local secondaryDetail: string = 'coin';
  @Local showNickname: string = '1';
  @Local showExtras: string = '1';
  @Local nickname: string = '';
  @Local nicknameSource: string = '';
  @Local resin: string = '--';
  @Local maxResin: string = '--';
  @Local expeditionText: string = '';
  @Local dailyText: string = '';
  @Local homeCoinText: string = '';
  @Local refreshText: string = '--';
  @Local resinRecoveryText: string = '';
  @Local taskState: string = 'unknown';
  @Local freshness: string = 'unknown';
  @Local weeklyText: string = '';
  @Local transformerText: string = '';
  @Local entry1_nickname: string = '';
  @Local entry1_resin: string = '';
  @Local entry1_maxResin: string = '';
  @Local entry1_expeditionText: string = '';
  @Local entry1_dailyText: string = '';
  @Local entry1_homeCoinText: string = '';
  @Local entry1_refreshText: string = '';
  @Local entry1_resinRecoveryText: string = '';
  @Local entry1_taskState: string = '';
  @Local entry1_freshness: string = '';
  @Local entry1_weeklyText: string = '';
  @Local entry1_transformerText: string = '';
  @Local entry2_nickname: string = '';
  @Local entry2_resin: string = '';
  @Local entry2_maxResin: string = '';
  @Local entry2_expeditionText: string = '';
  @Local entry2_dailyText: string = '';
  @Local entry2_homeCoinText: string = '';
  @Local entry2_refreshText: string = '';
  @Local entry2_resinRecoveryText: string = '';
  @Local entry2_taskState: string = '';
  @Local entry2_freshness: string = '';
  @Local entry2_weeklyText: string = '';
  @Local entry2_transformerText: string = '';
  @Local entry3_nickname: string = '';
  @Local entry3_resin: string = '';
  @Local entry3_maxResin: string = '';
  @Local entry3_expeditionText: string = '';
  @Local entry3_dailyText: string = '';
  @Local entry3_homeCoinText: string = '';
  @Local entry3_refreshText: string = '';
  @Local entry3_resinRecoveryText: string = '';
  @Local entry3_taskState: string = '';
  @Local entry3_freshness: string = '';
  @Local entry3_weeklyText: string = '';
  @Local entry3_transformerText: string = '';
  @Local entry4_nickname: string = '';
  @Local entry4_resin: string = '';
  @Local entry4_maxResin: string = '';
  @Local entry4_expeditionText: string = '';
  @Local entry4_dailyText: string = '';
  @Local entry4_homeCoinText: string = '';
  @Local entry4_refreshText: string = '';
  @Local entry4_resinRecoveryText: string = '';
  @Local entry4_taskState: string = '';
  @Local entry4_freshness: string = '';
  @Local entry4_weeklyText: string = '';
  @Local entry4_transformerText: string = '';
  @Local entry5_nickname: string = '';
  @Local entry5_resin: string = '';
  @Local entry5_maxResin: string = '';
  @Local entry5_expeditionText: string = '';
  @Local entry5_dailyText: string = '';
  @Local entry5_homeCoinText: string = '';
  @Local entry5_refreshText: string = '';
  @Local entry5_resinRecoveryText: string = '';
  @Local entry5_taskState: string = '';
  @Local entry5_freshness: string = '';
  @Local entry5_weeklyText: string = '';
  @Local entry5_transformerText: string = '';

  private requestRefresh(): void {
    this.tipText = 'loading';
    const action: CardMessageAction = {
      action: 'message', abilityName: 'DailyNoteFormExtensionAbility', moduleName: 'entry', params: { method: 'refresh' }
    };
    postCardAction(this, action);
  }

  private openNote(): void {
    const action: DailyCardRouteAction = {
      action: 'router', abilityName: 'EntryAbility', moduleName: 'entry', params: { targetPage: 'dailyNote' }
    };
    postCardAction(this, action);
  }

  /** Read @Local values during rendering. Only constant slot numbers pass through builders. */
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
      if (field === 'taskState') { return this.entry1_taskState; }
      if (field === 'freshness') { return this.entry1_freshness; }
      if (field === 'weeklyText') { return this.entry1_weeklyText; }
      if (field === 'transformerText') { return this.entry1_transformerText; }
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
      if (field === 'taskState') { return this.entry2_taskState; }
      if (field === 'freshness') { return this.entry2_freshness; }
      if (field === 'weeklyText') { return this.entry2_weeklyText; }
      if (field === 'transformerText') { return this.entry2_transformerText; }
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
      if (field === 'taskState') { return this.entry3_taskState; }
      if (field === 'freshness') { return this.entry3_freshness; }
      if (field === 'weeklyText') { return this.entry3_weeklyText; }
      if (field === 'transformerText') { return this.entry3_transformerText; }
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
      if (field === 'taskState') { return this.entry4_taskState; }
      if (field === 'freshness') { return this.entry4_freshness; }
      if (field === 'weeklyText') { return this.entry4_weeklyText; }
      if (field === 'transformerText') { return this.entry4_transformerText; }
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
      if (field === 'taskState') { return this.entry5_taskState; }
      if (field === 'freshness') { return this.entry5_freshness; }
      if (field === 'weeklyText') { return this.entry5_weeklyText; }
      if (field === 'transformerText') { return this.entry5_transformerText; }
      return '';
    }
    if (slot !== 0) { return ''; }
    if (field === 'nickname') { return this.nickname; }
    if (field === 'resin') { return this.resin; }
    if (field === 'maxResin') { return this.maxResin; }
    if (field === 'expeditionText') { return this.expeditionText; }
    if (field === 'dailyText') { return this.dailyText; }
    if (field === 'homeCoinText') { return this.homeCoinText; }
    if (field === 'refreshText') { return this.refreshText; }
    if (field === 'resinRecoveryText') { return this.resinRecoveryText; }
    if (field === 'taskState') { return this.taskState; }
    if (field === 'freshness') { return this.freshness; }
    if (field === 'weeklyText') { return this.weeklyText; }
    if (field === 'transformerText') { return this.transformerText; }
    return '';
  }

  private validNumber(text: string): boolean {
    return /^\d{1,6}$/.test(text);
  }

  private resinValue(slot: number): string {
    const text: string = this.entryField(slot, 'resin');
    return this.validNumber(text) ? text : '--';
  }

  private resinLimit(slot: number): string {
    const text: string = this.entryField(slot, 'maxResin');
    return this.validNumber(text) && Number(text) > 0 ? text : '--';
  }

  private resinRatio(slot: number): number {
    if (this.resinValue(slot) === '--' || this.resinLimit(slot) === '--') { return 0; }
    return Math.min(100, Number(this.resinValue(slot)) * 100 / Number(this.resinLimit(slot)));
  }

  private entryCountNum(): number {
    const n: number = Number(this.entryCount);
    return Number.isInteger(n) && n > 0 ? Math.min(this.showExtras === '1' ? 6 : 1, n) : 0;
  }

  private hasEntry(slot: number): boolean {
    if (slot < 0 || slot >= this.entryCountNum()) { return false; }
    return this.resinValue(slot) !== '--' || this.quantity(slot, 'dailyText') !== '--' ||
      this.entryField(slot, 'freshness') === 'fresh' || this.entryField(slot, 'freshness') === 'stale';
  }

  private isWideCard(): boolean { return this.formDimension === '3'; }

  private multipleRoles(): boolean { return this.isWideCard() && this.hasEntry(1); }

  private pageCount(): number {
    return Math.max(1, Math.ceil((this.entryCountNum() - 1) / 2));
  }

  private pageIndex(): number {
    const page: number = Number(this.extraPage);
    return Number.isInteger(page) && page >= 0 && page < this.pageCount() ? page : 0;
  }

  private nextEntries(): void {
    if (this.multipleRoles()) { this.extraPage = String((this.pageIndex() + 1) % this.pageCount()); }
  }

  private roleLabel(slot: number): ResourceStr {
    // A restored legacy payload has no source marker and may carry an account name.
    if (this.showNickname === '1' && this.nicknameSource === 'role' && (slot === 0 || this.multipleRoles())) {
      const name: string = this.entryField(slot, 'nickname').trim();
      if (name && name !== '--' && !/^[0-9０-９]+$/.test(name)) { return name; }
    }
    return slot === 0 ? $r('app.string.daily_note_form_name') : $r('app.string.widget_role', slot + 1);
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

  private commissionCount(slot: number): string {
    if (this.entryField(slot, 'taskState') === 'reset') { return '--'; }
    const raw: string = this.quantity(slot, 'dailyText').replace(' ✔', '');
    if (!/^\d{1,3}\/\d{1,3}$/.test(raw)) { return '--'; }
    const counts: string[] = raw.split('/');
    return Number(counts[1]) > 0 && Number(counts[0]) <= Number(counts[1]) ? raw : '--';
  }

  private commissionState(slot: number): string {
    const state: string = this.entryField(slot, 'taskState');
    if (state === 'reset') { return 'reset'; }
    const value: string = this.commissionCount(slot);
    if (value === '--') { return 'unknown'; }
    if (state === 'claimed' || this.quantity(slot, 'dailyText').endsWith(' ✔')) { return 'claimed'; }
    const counts: string[] = value.split('/');
    if (Number(counts[0]) < Number(counts[1])) { return 'progress'; }
    return state === 'claimable' ? 'claimable' : 'complete';
  }

  private rewardLabel(slot: number): Resource {
    const state: string = this.commissionState(slot);
    if (state === 'claimable') { return $r('app.string.widget_claimable'); }
    if (state === 'claimed') { return $r('app.string.widget_claimed'); }
    if (state === 'progress') { return $r('app.string.widget_progress'); }
    if (state === 'complete') { return $r('app.string.widget_unverified'); }
    if (state === 'reset') { return $r('app.string.widget_refresh'); }
    return $r('app.string.widget_unknown');
  }

  private rewardColor(slot: number): ResourceColor {
    const state: string = this.commissionState(slot);
    if (state === 'claimed') { return $r('app.color.success_text'); }
    if (state === 'claimable') { return $r('app.color.widget_due_text'); }
    return $r('app.color.app_primary_text');
  }

  private rewardBackground(slot: number): ResourceColor {
    const state: string = this.commissionState(slot);
    if (state === 'claimed') { return $r('app.color.widget_done'); }
    if (state === 'claimable') { return $r('app.color.widget_due'); }
    return $r('app.color.widget_chip');
  }

  private detailKey(index: number): string {
    const key: string = index === 0 ? this.primaryDetail : this.secondaryDetail;
    if (index === 1 && key === this.primaryDetail) { return 'none'; }
    return key === 'expedition' || key === 'coin' || key === 'weekly' || key === 'transformer' ? key : 'none';
  }

  private detailLabel(index: number): Resource {
    const key: string = this.detailKey(index);
    if (key === 'coin') { return $r('app.string.widget_coin_short'); }
    if (key === 'weekly') { return $r('app.string.widget_weekly'); }
    if (key === 'transformer') { return $r('app.string.widget_transformer'); }
    return $r('app.string.widget_dispatch');
  }

  private detailValue(index: number): ResourceStr {
    const key: string = this.detailKey(index);
    if (key === 'coin') { return this.quantity(0, 'homeCoinText'); }
    if (key === 'expedition') { return this.quantity(0, 'expeditionText'); }
    if (key === 'weekly') { return this.quantity(0, 'weeklyText'); }
    if (key === 'transformer') {
      if (this.transformerText === 'ready') { return $r('app.string.widget_ready'); }
      if (this.transformerText === 'locked') { return $r('app.string.widget_locked'); }
      if (/^\d{2}\.\d{2} \d{2}:\d{2}$/.test(this.transformerText)) { return this.transformerText; }
    }
    return '--';
  }

  private numberOption(text: string, low: number, high: number, fallback: number): number {
    const value: number = Number(text);
    return /^\d{1,3}$/.test(text) && Number.isInteger(value) && value >= low && value <= high ? value : fallback;
  }

  private pictureName(): string {
    return /^UI_NameCardPic_[A-Za-z0-9_-]+_P$/.test(this.nameCardPic) ? this.nameCardPic : 'UI_NameCardPic_Hutao_P';
  }

  private overlayAlpha(): number {
    return 1 - this.numberOption(this.artVisibility, 0, 100, 68) / 100;
  }

  private zoomFactor(): number { return this.numberOption(this.artScale, 100, 160, 100) / 100; }
  private softness(): number { return this.numberOption(this.blurRadius, 0, 24, 0); }

  private tipLabel(): Resource {
    if (this.tipText === 'loading' || this.tipText === '刷新中…') { return $r('app.string.widget_loading'); }
    if (this.tipText === 'login_required') { return $r('app.string.widget_login'); }
    if (this.tipText === 'timeout') { return $r('app.string.widget_timeout'); }
    if (this.tipText === 'cooldown') { return $r('app.string.widget_busy'); }
    if (this.tipText === 'manual' || this.tipText === 'captcha') { return $r('app.string.widget_open'); }
    return $r('app.string.widget_failed');
  }

  @Builder
  cardHeader() {
    Row({ space: 5 }) {
      Row() {
        Text(this.isWideCard() && this.tipText.length > 0 ? this.tipLabel() : this.roleLabel(0))
          .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '100%' }).height(26).padding({ left: 8, right: 8 })
          .backgroundColor($r('app.color.widget_glass')).borderRadius(13)
      }.layoutWeight(1).height(30).onClick((): void => this.openNote())
      if (this.isWideCard()) {
        if (this.pageCount() > 1 && this.multipleRoles()) {
          Text(`${this.pageIndex() + 1}/${this.pageCount()}  ›`)
            .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
            .width(54).height(30).textAlign(TextAlign.Center).borderRadius(15)
            .backgroundColor($r('app.color.widget_chip'))
            .accessibilityText($r('app.string.widget_next'))
            .onClick((): void => this.nextEntries())
        }
      }
      Text('↻')
        .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
        .width(30).height(30).textAlign(TextAlign.Center).borderRadius(15)
        .backgroundColor($r('app.color.widget_chip'))
        .accessibilityText($r('app.string.ui_daily_note_refresh'))
        .onClick((): void => this.requestRefresh())
    }.width('100%').height(30)
  }

  @Builder
  resinBlock() {
    Column({ space: 3 }) {
      Row({ space: 4 }) {
        Image($rawfile('icons/ItemIcon/UI_ItemIcon_106.png'))
          .width(this.isWideCard() ? 26 : 23).height(this.isWideCard() ? 26 : 23)
          .objectFit(ImageFit.Contain).accessibilityText($r('app.string.widget_resin'))
        Text(this.resinValue(0))
          .fontSize(this.isWideCard() ? 31 : 27).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary')).maxLines(1).flexShrink(1)
        Text('/ ' + this.resinLimit(0)).fontSize(14).fontColor($r('app.color.text_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').height(this.isWideCard() ? 34 : 29)
      Progress({ value: this.resinRatio(0), total: 100, type: ProgressType.Linear })
        .width('100%').height(5).style({ strokeWidth: 5 })
        .color(this.resinRatio(0) >= 100 ? $r('app.color.success_text') : $r('app.color.app_primary'))
        .backgroundColor($r('app.color.widget_track'))
      Text(this.recoveryLabel(0))
        .fontSize(12).fontColor($r('app.color.app_primary_text')).width('100%')
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').alignItems(HorizontalAlign.Start).accessibilityGroup(true)
  }

  @Builder
  commissionLine(slot: number) {
    Row({ space: 3 }) {
      Text($r('app.string.widget_daily', this.commissionCount(slot)))
        .fontSize(slot === 0 ? 13 : 12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      Text(this.rewardLabel(slot))
        .fontSize(slot === 0 ? 12 : 11).fontWeight(FontWeight.Medium).fontColor(this.rewardColor(slot))
        .padding({ left: 6, right: 6 }).height(slot === 0 ? 23 : 20)
        .constraintSize({ maxWidth: '55%' }).textAlign(TextAlign.Center)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .backgroundColor(this.rewardBackground(slot)).borderRadius(9)
    }.width('100%').accessibilityGroup(true)
  }

  @Builder
  metric(index: number) {
    Row({ space: 4 }) {
      Text(this.detailLabel(index)).fontSize(12).fontColor($r('app.color.text_secondary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
      Text(this.detailValue(index)).fontSize(12).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(1)
    }.width('100%').justifyContent(FlexAlign.SpaceBetween)
      .accessibilityGroup(true)
  }

  @Builder
  noSnapshot() {
    Column({ space: 5 }) {
      Image($rawfile('icons/ItemIcon/UI_ItemIcon_106.png')).width(30).height(30).objectFit(ImageFit.Contain)
      Text($r('app.string.widget_empty')).fontSize(14).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text($r('app.string.widget_open')).fontSize(12).fontColor($r('app.color.app_primary_text'))
        .textAlign(TextAlign.Center).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.widget_glass')).borderRadius(13).accessibilityGroup(true)
  }

  @Builder
  compactBlock() {
    Column() {
      if (this.hasEntry(0)) {
        this.resinBlock()
        this.commissionLine(0)
        if (this.tipText.length > 0) {
          Text(this.tipLabel()).fontSize(12).fontColor($r('app.color.app_primary_text')).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        } else if (this.detailKey(0) !== 'none') {
          this.metric(0)
        }
      } else if (this.tipText.length > 0) {
        Text(this.tipLabel()).fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
          .maxLines(3).textAlign(TextAlign.Center)
      } else {
        this.noSnapshot()
      }
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.SpaceEvenly)
      .margin({ top: 3 }).padding({ left: 7, right: 7 })
      .backgroundColor($r('app.color.widget_glass')).borderRadius(13)
      .onClick((): void => this.openNote())
  }

  @Builder
  singleWide() {
    Row({ space: 6 }) {
      if (this.hasEntry(0)) {
        Column({ space: 5 }) {
          Text($r('app.string.widget_resin')).fontSize(13).fontColor($r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          this.resinBlock()
        }.alignItems(HorizontalAlign.Start).layoutWeight(9).height('100%').justifyContent(FlexAlign.Center)
          .padding({ left: 9, right: 9 }).backgroundColor($r('app.color.widget_glass')).borderRadius(13)
        Column() {
          this.commissionLine(0)
          if (this.detailKey(0) !== 'none') {
            Row() { this.metric(0) }.width('100%')
          }
          if (this.detailKey(1) !== 'none') {
            Row() { this.metric(1) }.width('100%')
          }
        }.layoutWeight(11).height('100%').padding({ left: 9, right: 9 })
          .justifyContent(FlexAlign.SpaceEvenly).alignItems(HorizontalAlign.Start)
          .backgroundColor($r('app.color.widget_panel')).borderRadius(13)
      } else {
        this.noSnapshot()
      }
    }.width('100%').layoutWeight(1).margin({ top: 4 })
      .onClick((): void => this.openNote())
  }

  @Builder
  entryBlock(slot: number) {
    Column({ space: 2 }) {
      Row({ space: 4 }) {
        Text(this.roleLabel(slot)).fontSize(12).fontColor($r('app.color.text_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Text(this.resinValue(slot) + '/' + this.resinLimit(slot))
          .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).maxLines(1)
      }.width('100%')
      this.commissionLine(slot)
      if (this.entryCountNum() === 2 + this.pageIndex() * 2) {
        Text(this.recoveryLabel(slot)).fontSize(11).fontColor($r('app.color.text_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Start).accessibilityGroup(true)
  }

  @Builder
  multiWide() {
    Row({ space: 8 }) {
      Column() {
        if (this.hasEntry(0)) {
          this.resinBlock()
          this.commissionLine(0)
          if (this.detailKey(0) !== 'none') { this.metric(0) }
        } else { this.noSnapshot() }
      }.layoutWeight(10).height('100%').justifyContent(FlexAlign.SpaceEvenly).alignItems(HorizontalAlign.Start)
        .padding({ left: 7, right: 7 }).backgroundColor($r('app.color.widget_glass')).borderRadius(13)
      Column({ space: 2 }) {
        if (this.pageIndex() === 0) {
          this.entryBlock(1)
          if (this.hasEntry(2)) { this.entryBlock(2) }
        } else if (this.pageIndex() === 1) {
          if (this.hasEntry(3)) { this.entryBlock(3) }
          if (this.hasEntry(4)) { this.entryBlock(4) }
        } else if (this.hasEntry(5)) {
          this.entryBlock(5)
        }
      }.layoutWeight(11).height('100%').padding({ left: 8, right: 8 })
        .backgroundColor($r('app.color.widget_panel')).borderRadius(13)
    }.width('100%').layoutWeight(1).margin({ top: 3 })
      .onClick((): void => this.openNote())
  }

  @Builder
  backgroundLayer() {
    Image($rawfile(`icons/NameCardPic/${this.pictureName()}.png`))
      .width('100%').height('100%').objectFit(ImageFit.Cover)
      .scale({ x: this.zoomFactor(), y: this.zoomFactor() })
      .blur(this.softness())
    Column().width('100%').height('100%').backgroundColor($r('app.color.widget_overlay'))
      .opacity(this.overlayAlpha())
  }

  build() {
    Stack() {
      this.backgroundLayer()
      Column() {
        this.cardHeader()
        if (!this.isWideCard()) { this.compactBlock() }
        else if (this.multipleRoles()) { this.multiWide() }
        else { this.singleWide() }
      }.width('100%').height('100%')
        .padding({ top: 5, bottom: 6, left: this.isWideCard() ? 9 : 6, right: this.isWideCard() ? 9 : 6 })
    }
    .width('100%').height('100%')
    .backgroundColor($r('app.color.widget_face'))
    .borderRadius(20).clip(true)
  }
}
