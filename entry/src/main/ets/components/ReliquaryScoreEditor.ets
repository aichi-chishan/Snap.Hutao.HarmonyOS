import { AppButtonModifier, ControlMaterialModifier, SelectMaterialModifier, FieldSurfaceModifier } from '../common/UiSurface';
import { BackpackScoreProfile } from '../model/BackpackScore';
import { BackpackLabels } from './BackpackLabels';

@Component
export struct ReliquaryScoreEditor {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @StorageProp('helpLocaleVersion') @Watch('refreshOptions') localeVersion: number = 0;
  @Prop initialProfile: BackpackScoreProfile = new BackpackScoreProfile();
  @Prop savedProfiles: BackpackScoreProfile[] = [];
  @Prop warning: string = '';
  onConfirm: (profile: BackpackScoreProfile, deletedIds: string[]) => void = () => {};
  onCancel: () => void = () => {};

  @State draft: BackpackScoreProfile = new BackpackScoreProfile();
  @State profiles: BackpackScoreProfile[] = [];
  @State selectedIndex: number = -1;
  @State nameText: string = '';
  @State private deletedIds: string[] = [];
  @State private profileOptions: SelectOption[] = [];
  @State private draftRevision: number = 0;
  @State private creatingProfile: boolean = false;

  aboutToAppear(): void {
    this.creatingProfile = false;
    this.deletedIds = [];
    this.profiles = this.savedProfiles.slice();
    this.refreshOptions();
    const savedIndex: number = this.profiles.findIndex((profile: BackpackScoreProfile): boolean =>
      profile.id.length > 0 && profile.id === this.initialProfile.id);
    this.selectedIndex = savedIndex >= 0 ? BackpackScoreProfile.CUSTOM_PRESET + savedIndex
      : this.initialProfile.preset < BackpackScoreProfile.CUSTOM_PRESET ? this.initialProfile.preset : -1;
    this.loadDraft(BackpackScoreProfile.clone(this.initialProfile));
  }

  aboutToDisappear(): void { this.draftRevision++; }

  private loadDraft(profile: BackpackScoreProfile): void {
    this.draftRevision++;
    this.draft = profile;
    // A localized preset is a placeholder only. Typing that exact name is still a deliberate rename.
    this.nameText = profile.name;
  }

  private refreshOptions(): void {
    const options: SelectOption[] = [];
    for (let i: number = 0; i < BackpackScoreProfile.CUSTOM_PRESET; i++) {
      options.push({ value: BackpackLabels.presetName(i) });
    }
    for (const profile of this.profiles) { options.push({ value: BackpackLabels.profileName(profile) }); }
    this.profileOptions = options;
  }

  private nameHint(): Resource {
    return this.draft.preset === BackpackScoreProfile.CUSTOM_PRESET ?
      $r('app.string.ui_backpack_reliquary_score_config_name_header') : BackpackLabels.presetName(this.draft.preset);
  }

  private selectProfile(index: number): void {
    if (this.warning || !Number.isInteger(index) || index < 0 || index >= this.profileOptions.length ||
      index === this.selectedIndex) { return; }
    if (index < BackpackScoreProfile.CUSTOM_PRESET) {
      const profile: BackpackScoreProfile = BackpackScoreProfile.create(index);
      // Windows replaces the currently edited saved profile when applying a built-in preset.
      profile.id = this.draft.id;
      this.loadDraft(profile);
    } else {
      this.creatingProfile = false;
      this.loadDraft(BackpackScoreProfile.clone(this.profiles[index - BackpackScoreProfile.CUSTOM_PRESET]));
    }
    this.selectedIndex = index;
  }

  private addProfile(): void {
    if (this.warning) { return; }
    this.creatingProfile = true;
    this.selectedIndex = -1;
    this.loadDraft(BackpackScoreProfile.create(BackpackScoreProfile.CUSTOM_PRESET));
  }

  private stageDelete(): void {
    const index: number = this.selectedIndex - BackpackScoreProfile.CUSTOM_PRESET;
    const id: string = this.profiles[index]?.id ?? '';
    if (this.warning || !id || id !== this.draft.id || this.deletedIds.includes(id)) { return; }
    this.deletedIds = this.deletedIds.concat([id]);
    this.creatingProfile = false;
    this.profiles = this.profiles.filter((profile: BackpackScoreProfile): boolean => profile.id !== id);
    this.refreshOptions();
    this.selectedIndex = 0;
    this.loadDraft(BackpackScoreProfile.create(0));
  }

  private rename(value: string): void {
    if (this.warning || value === this.nameText || value.length > 80) { return; }
    const profile: BackpackScoreProfile = BackpackScoreProfile.clone(this.draft);
    profile.name = value;
    this.nameText = value;
    this.draft = profile;
  }

  private setWeight(index: number, value: number): void {
    if (this.warning || !Number.isInteger(index) || index < 0 || index >= this.draft.weights.length ||
      !Number.isFinite(value) || value < 0 || value > 1) { return; }
    const weight: number = Math.round(value * 10) / 10;
    if (this.draft.weights[index] === weight) { return; }
    const profile: BackpackScoreProfile = BackpackScoreProfile.clone(this.draft);
    profile.weights[index] = weight;
    profile.preset = BackpackScoreProfile.CUSTOM_PRESET;
    this.draft = profile;
  }

  private renameAt(revision: number): (value: string) => void {
    return (value: string): void => { if (this.draftRevision === revision) { this.rename(value); } };
  }

  private selectAt(revision: number): (index: number) => void {
    return (index: number): void => { if (this.draftRevision === revision) { this.selectProfile(index); } };
  }

  private deleteAt(revision: number): () => void {
    return (): void => { if (this.draftRevision === revision) { this.stageDelete(); } };
  }

  private weightAt(index: number, revision: number): (value: number) => void {
    return (value: number): void => { if (this.draftRevision === revision) { this.setWeight(index, value); } };
  }

  private full(): boolean {
    return this.profiles.length >= 100 && !this.draft.id && !BackpackScoreProfile.isTransientDefault(this.draft);
  }

  private confirm(): void {
    if (this.warning || this.full()) { return; }
    this.onConfirm(BackpackScoreProfile.clone(this.draft), this.deletedIds.slice());
  }

  @Builder
  weightRow(index: number) {
    Row({ space: 8 }) {
      Text() {
        Span(BackpackLabels.subStat(BackpackScoreProfile.PROPERTIES[index]))
        if (BackpackLabels.percentWeight(BackpackScoreProfile.PROPERTIES[index])) { Span('%') }
      }.fontSize(13).fontColor($r('app.color.text_primary')).width('38%')
      Slider({ value: this.draft.weights[index], min: 0, max: 1, step: 0.1 })
        .attributeModifier(new ControlMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .layoutWeight(1).height(44).enabled(!this.warning).hoverEffect(HoverEffect.Highlight)
        .accessibilityText(BackpackLabels.subStatResource(BackpackScoreProfile.PROPERTIES[index]) ??
          $r('app.string.bag_score_weights'))
        .accessibilityDescription(BackpackLabels.percentWeight(BackpackScoreProfile.PROPERTIES[index]) ?
          $r('app.string.bag_score_percent') : $r('app.string.bag_score_weights'))
        .onChange(this.weightAt(index, this.draftRevision))
      Text(this.draft.weights[index].toFixed(1)).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).textAlign(TextAlign.End).width(36)
    }.width('100%').constraintSize({ minHeight: 44 })
  }

  build() {
    Column({ space: 12 }) {
      Text($r('app.string.bag_score_title')).fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
      Select(this.profileOptions).attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
        .selected(this.selectedIndex).value(this.profileOptions[this.selectedIndex]?.value ?? $r('app.string.bag_score_custom'))
        .width('100%').constraintSize({ minHeight: 44 }).hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.bag_score_preset')).enabled(!this.warning)
        .onSelect(this.selectAt(this.draftRevision))
      Row({ space: 8 }) {
        Button($r('app.string.ui_backpack_reliquary_score_config_new_config'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).layoutWeight(1).labelStyle({ maxLines: 2, minFontSize: 11, maxFontSize: 14 })
          .hoverEffect(HoverEffect.Highlight).enabled(!this.warning)
          .onClick(() => this.addProfile())
        if (this.selectedIndex >= BackpackScoreProfile.CUSTOM_PRESET) {
          Button($r('app.string.bag_score_delete'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).fontColor($r('app.color.danger_text'))
            .height(44).layoutWeight(1).labelStyle({ maxLines: 2, minFontSize: 11, maxFontSize: 14 })
            .hoverEffect(HoverEffect.Highlight).enabled(!this.warning)
            .onClick(this.deleteAt(this.draftRevision))
        }
      }.width('100%')
      if (this.draft.id.length > 0 && this.selectedIndex < BackpackScoreProfile.CUSTOM_PRESET) {
        Text($r('app.string.bag_score_replace_hint')).fontSize(13).fontColor($r('app.color.notice_text'))
      } else if (this.creatingProfile && BackpackScoreProfile.isTransientDefault(this.draft)) {
        Text($r('app.string.bag_score_new_general_hint')).fontSize(13).fontColor($r('app.color.notice_text'))
      }
      if (this.deletedIds.length > 0) {
        Text($r('app.string.bag_score_pending_delete', this.deletedIds.length))
          .fontSize(13).fontColor($r('app.color.notice_text'))
      }
      Column({ space: 5 }) {
        Text($r('app.string.ui_backpack_reliquary_score_config_name_header'))
          .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        TextInput({ text: this.nameText, placeholder: this.nameHint() })
          .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).maxLength(80).width('100%')
          .height(44).enabled(!this.warning).hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.ui_backpack_reliquary_score_config_name_header'))
          .onChange(this.renameAt(this.draftRevision))
      }.width('100%').alignItems(HorizontalAlign.Start)
      Column({ space: 2 }) {
        Text($r('app.string.bag_score_weights')).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        this.weightRow(0)
        this.weightRow(1)
        this.weightRow(2)
        this.weightRow(3)
        this.weightRow(4)
        this.weightRow(5)
        this.weightRow(6)
      }.width('100%').alignItems(HorizontalAlign.Start)
      Text($r('app.string.bag_score_flat_hint')).fontSize(13).fontColor($r('app.color.text_secondary'))
      if (this.warning.length > 0) {
        Text($r('app.string.bag_score_damaged')).fontSize(13).fontColor($r('app.color.danger_text'))
      } else if (this.full()) {
        Text($r('app.string.bag_score_limit')).fontSize(13).fontColor($r('app.color.danger_text'))
      }
      Row({ space: 8 }) {
        Button($r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).layoutWeight(1).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.onCancel())
        Button($r('app.string.common_confirm'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .height(44).layoutWeight(1).enabled(!this.warning && !this.full()).hoverEffect(HoverEffect.Highlight)
          .onClick((): void => this.confirm())
      }.width('100%')
    }.width('100%').constraintSize({ maxWidth: 520 }).alignItems(HorizontalAlign.Start)
  }
}
