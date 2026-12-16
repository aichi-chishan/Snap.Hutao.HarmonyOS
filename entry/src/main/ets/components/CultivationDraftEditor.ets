import { ShowDialogSuccessResponse } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { CultivationDraftViewModel } from '../viewmodel/CultivationDraftViewModel';
import { CultivationBatchField, CultivationBatchTargets, CultivationDraft, CultivationSaveMode, CultivationSkillDraft } from '../model/CultivationDraft';
import { CultivateProject, CultivationPreparedEntry, CultivationSaveReview } from '../data/repo/CultivationRepo';
import { CalItem } from '../model/Calculate';
import { UiSurface, AppButtonModifier, CardSurfaceModifier, SelectMaterialModifier, FieldSurfaceModifier } from '../common/UiSurface';

/** The same review surface is used before first save, on edit, and after current-progress sync. */
@Component
export struct CultivationDraftEditor {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @ObjectLink vm: CultivationDraftViewModel;
  @Prop uid: string = '';
  @State expandedPreview: string = '';
  onClose: () => void = (): void => {};
  onSaved: () => void = (): void => {};

  private fieldText(index: number, field: string, skill: number): string {
    const draft: CultivationDraft | undefined = this.vm.drafts[index];
    if (draft === undefined) { return ''; }
    let value: number = -1;
    if (skill >= 0) {
      if (skill >= draft.skills.length) { return ''; }
      value = field === 'current' ? draft.skills[skill].current : draft.skills[skill].target;
      if (value < 1) { return ''; }
    } else if (field === 'current') { value = draft.current; }
    else if (field === 'target') { value = draft.target; }
    else if (field === 'promote') { value = draft.promote; }
    else { value = draft.targetPromote; }
    return value >= 0 ? `${value}` : '';
  }

  private sourceLabel(index: number): Resource {
    const draft: CultivationDraft | undefined = this.vm.drafts[index];
    if (draft === undefined || draft.sourceUid.length === 0) { return $r('app.string.cultivate_source_offline'); }
    if (this.vm.fromArchive) { return $r('app.string.cultivate_source_archive'); }
    return draft.sourceAt === 0 ? $r('app.string.cultivate_source_manual') : $r('app.string.cultivate_source_live');
  }

  private skillLabel(label: string): ResourceStr {
    if (label === '普通攻击') { return $r('app.string.cultivate_basic'); }
    if (label === '元素战技') { return $r('app.string.cultivate_skill'); }
    if (label === '元素爆发') { return $r('app.string.cultivate_burst'); }
    return label;
  }

  private saveOptions(): SelectOption[] {
    return [
      { value: $r('app.string.cultivate_preserve') },
      { value: $r('app.string.cultivate_overwrite_choice') },
      { value: $r('app.string.cultivate_new') },
    ];
  }

  private async confirmOverwrite(review: CultivationSaveReview): Promise<boolean> {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context === undefined) { return false; }
    const label = (resource: Resource): string => context.resourceManager.getStringSync(resource.id);
    const lines: string[] = [];
    if (review.project !== undefined) { lines.push(review.project.name); }
    if (review.existing.length > 0) {
      const names: Set<string> = new Set<string>();
      for (const entry of review.existing) { names.add(entry.name || `#${entry.avatarId}`); }
      lines.push(Array.from(names).slice(0, 4).join(' · ') + (names.size > 4 ? ' …' : ''));
      lines.push(label($r('app.string.cultivate_updated')) + ' · ' + review.updated);
      lines.push(label($r('app.string.cultivate_removed')) + ' · ' + review.removed);
      lines.push(label($r('app.string.cultivate_overwrite_note')));
    }
    if (review.repeated > 0) { lines.push(label($r('app.string.cultivate_duplicate_note'))); }
    const choice: ShowDialogSuccessResponse | undefined = await this.getUIContext().getPromptAction().showDialog({
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel),
      title: $r('app.string.cultivate_overwrite_header'), message: lines.join('\n'),
      buttons: [
        { text: $r('app.string.common_cancel'), color: $r('app.color.text_secondary') },
        { text: $r('app.string.cultivate_overwrite'), color: $r('app.color.danger') },
      ],
    }).catch((): undefined => undefined);
    return choice?.index === 1;
  }

  private async save(): Promise<void> {
    if (await this.vm.save((review: CultivationSaveReview): Promise<boolean> => this.confirmOverwrite(review))) {
      this.onSaved();
    }
  }

  private showGroup(index: number): void {
    this.vm.showGroup(index);
    this.expandedPreview = '';
  }

  @Builder
  groupPicker() {
    if (this.vm.groupCount > 1) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Button('‹', { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .width(44).height(44).fontSize(24)
            .accessibilityText($r('app.string.cultivate_prev'))
            .enabled(!this.vm.busy && this.vm.groupIndex > 0)
            .onClick((): void => this.showGroup(this.vm.groupIndex - 1))
          Select(this.vm.groupLabels.map((label: string): SelectOption => ({ value: label })))
            .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
            .layoutWeight(1).height(44).selected(this.vm.groupIndex)
            .value(this.vm.groupLabels[this.vm.groupIndex])
            .accessibilityDescription($r('app.string.cultivate_group'))
            .enabled(!this.vm.busy)
            .onSelect((index: number): void => this.showGroup(index))
          Button('›', { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .width(44).height(44).fontSize(24)
            .accessibilityText($r('app.string.cultivate_next'))
            .enabled(!this.vm.busy && this.vm.groupIndex + 1 < this.vm.groupCount)
            .onClick((): void => this.showGroup(this.vm.groupIndex + 1))
        }.width('100%')
        Text($r('app.string.cultivate_whole_batch', this.vm.drafts.length))
          .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }.width('100%')
    }
  }

  private batchFieldText(field: CultivationBatchField): string {
    const level: number = this.vm.batchTargets?.levels[field] ?? -1;
    return level > 0 ? String(level) : '';
  }

  private previewKey(entry: CultivationPreparedEntry): string {
    return `${entry.draft.kind}_${entry.draft.avatarId}_${entry.draft.itemId}_${entry.draft.entryId}`;
  }

  private previewTitle(entry: CultivationPreparedEntry): string {
    if (entry.draft.kind !== 'weapon') { return entry.draft.name; }
    const role: CultivationDraft | undefined = this.vm.drafts.find((draft: CultivationDraft): boolean =>
      draft.kind === 'avatar' && draft.avatarId === entry.draft.avatarId);
    return role === undefined ? entry.draft.name : `${entry.draft.name} · ${role.name}`;
  }

  @Builder
  batchField(field: CultivationBatchField, label: ResourceStr) {
    Column({ space: 4 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary'))
      TextInput({ text: this.batchFieldText(field), placeholder: `1–${CultivationBatchTargets.maxLevel(field)}` })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .type(InputType.Number).height(44).fontSize(14)
        .enabled(!this.vm.busy && !this.vm.saved).onChange((text: string) => this.vm.changeBatchTarget(field, text))
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  batchFields() {
    Column({ space: 10 }) {
      Text($r('app.string.cultivate_batch_avatars', this.vm.groupCount))
        .fontSize(13).fontColor($r('app.color.text_primary')).width('100%')
      if (this.vm.usingCachedProgress) {
        ForEach(this.vm.visibleSlots(), (slot: number) => {
          Text() {
            Span(`${this.vm.drafts[slot].name} · Lv.${this.vm.drafts[slot].current} · `)
            Span($r('app.string.cultivate_current_p', this.vm.drafts[slot].maxLevel === 70 ? 4 : 6))
            Span(` ${this.vm.drafts[slot].promote}`)
            if (this.vm.drafts[slot].skills.length === 3) {
              Span(` · A ${this.vm.drafts[slot].skills[0].current} · E ${this.vm.drafts[slot].skills[1].current} · Q ${this.vm.drafts[slot].skills[2].current}`)
            }
          }.fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }, (slot: number): string => `cached_${this.vm.fieldVersion}_${slot}`)
      }
      if (this.vm.batchSkipped > 0) {
        Text($r('app.string.cultivate_omitted', this.vm.batchSkipped))
          .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      Row({ space: 8 }) {
        this.batchField(CultivationBatchField.AvatarLevel, $r('app.string.cultivate_role_goal'))
        this.batchField(CultivationBatchField.WeaponLevel, $r('app.string.cultivate_weapon_goal'))
      }.width('100%')
      Row({ space: 8 }) {
        this.batchField(CultivationBatchField.SkillA, $r('app.string.cultivate_basic'))
        this.batchField(CultivationBatchField.SkillE, $r('app.string.cultivate_skill'))
        this.batchField(CultivationBatchField.SkillQ, $r('app.string.cultivate_burst'))
      }.width('100%')
    }.width('100%').padding(14).borderRadius(12).attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  @Builder
  levelField(index: number, version: number, field: string, label: ResourceStr, skill: number = -1) {
    Column({ space: 4 }) {
      Text(label).fontSize(11).fontColor($r('app.color.text_secondary'))
      TextInput({ text: this.fieldText(index, field, skill), placeholder: $r('app.string.cultivate_unknown') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .type(InputType.Number).height(44).fontSize(14)
        .enabled(!this.vm.busy && !this.vm.saved)
        .onChange((text: string) => this.vm.change(index, field, text, skill, version))
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  draftCard(draft: CultivationDraft, index: number, version: number) {
    Column({ space: 10 }) {
      Text() {
        Span(`${draft.name} · `)
        Span(draft.kind === 'weapon' ? $r('app.string.cultivate_weapon_title') : $r('app.string.cultivate_role_title'))
      }.fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      if (!this.vm.usingCachedProgress) {
        Text() {
          if (draft.sourceUid.length > 0) { Span(`UID ${draft.sourceUid} · `) }
          Span(this.sourceLabel(index))
        }.fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
      }
      Row({ space: 8 }) {
        this.levelField(index, version, 'current', $r('app.string.cultivate_current_lv'))
        this.levelField(index, version, 'target', $r('app.string.cultivate_goal_lv', draft.maxLevel))
      }.width('100%')
      Row({ space: 8 }) {
        this.levelField(index, version, 'promote', $r('app.string.cultivate_current_p', draft.maxLevel === 70 ? 4 : 6))
        this.levelField(index, version, 'targetPromote', $r('app.string.cultivate_target_p', draft.maxLevel === 70 ? 4 : 6))
      }.width('100%')
      ForEach(draft.skills, (skill: CultivationSkillDraft, skillIndex: number) => {
        Column({ space: 4 }) {
          Text() {
            Span(this.skillLabel(skill.label))
            Span(' · ')
            Span($r('app.string.cultivate_talent_hint'))
          }.fontSize(12).fontColor($r('app.color.text_primary')).width('100%')
          Row({ space: 8 }) {
            this.levelField(index, version, 'current', $r('app.string.cultivate_skill_current'), skillIndex)
            this.levelField(index, version, 'target', $r('app.string.cultivate_skill_target'), skillIndex)
          }.width('100%')
        }
      }, (skill: CultivationSkillDraft) => `${skill.id}`)
    }.width('100%').padding(14).borderRadius(12).attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(this.vm.saved ? $r('app.string.cultivate_result') : this.vm.batchTargets === undefined ?
          $r('app.string.cultivate_title') : $r('app.string.cultivate_batch'))
          .fontSize(18).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button(this.vm.saved ? $r('app.string.cultivate_done') : $r('app.string.common_cancel'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44)
          .enabled(!this.vm.busy).onClick(() => this.onClose())
      }.width('100%')
      if (this.vm.busy) { LoadingProgress().height(32).width(32) }
      if (!this.vm.saved) { this.groupPicker() }
      Scroll() {
        Column({ space: 12 }) {
          if (this.vm.selectionUnavailable) {
            Text($r('app.string.cultivate_candidate_unavailable')).fontSize(12)
              .fontColor($r('app.color.text_secondary')).width('100%')
          } else if (this.vm.message.length > 0) {
            Text(this.vm.message).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          } else if (this.vm.usingCachedProgress && !this.vm.saved && !this.vm.busy) {
            Text($r('app.string.cultivate_cached_draft')).fontSize(12)
              .fontColor($r('app.color.text_secondary')).width('100%')
          }
          if (!this.vm.saved && !this.vm.selectionUnavailable) {
            Text($r('app.string.cultivate_save_to')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            if (this.vm.projects.length === 0) {
              Text($r('app.string.cultivate_no_project')).fontSize(13).fontColor($r('app.color.text_primary'))
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.vm.projects, (project: CultivateProject) => {
                  Button(project.name, { type: ButtonType.Normal })
                    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, this.vm.projectId === project.id))
                    .height(44).margin({ right: 8, bottom: 8 }).enabled(!this.vm.busy && this.vm.drafts[0]?.entryId === 0)
                    .onClick(() => { this.vm.projectId = project.id; })
                }, (project: CultivateProject) => `${project.id}_${this.vm.projectId}`)
              }.width('100%')
            }
            if (this.vm.drafts.length > 0 && this.vm.drafts[0].entryId === 0) {
              Row({ space: 8 }) {
                Text($r('app.string.cultivate_conflicts')).fontSize(12).fontColor($r('app.color.text_secondary'))
                Select(this.saveOptions()).layoutWeight(1)
                  .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
                  .selected(this.vm.saveMode).value(this.saveOptions()[this.vm.saveMode].value)
                  .enabled(!this.vm.busy).onSelect((index: number) => {
                    this.vm.saveMode = index === 1 ? CultivationSaveMode.Overwrite
                      : index === 2 ? CultivationSaveMode.CreateNew : CultivationSaveMode.Preserve;
                  })
              }.width('100%')
              if (this.vm.hasRepeatedItems && this.vm.saveMode !== CultivationSaveMode.CreateNew) {
                Text(this.vm.saveMode === CultivationSaveMode.Overwrite ?
                  $r('app.string.cultivate_duplicate_note') : $r('app.string.cultivate_preserve_note'))
                  .width('100%').fontSize(12).fontColor($r('app.color.text_secondary'))
              }
            }
            if (this.vm.batchTargets !== undefined) {
              this.batchFields()
            } else {
              ForEach(this.vm.visibleSlots(), (index: number) => {
                this.draftCard(this.vm.drafts[index], index, this.vm.fieldVersion)
              }, (index: number): string => `${this.vm.fieldVersion}_${index}`)
            }
            ForEach(this.vm.visiblePreview(), (entry: CultivationPreparedEntry) => {
              Column({ space: 4 }) {
                Text() {
                  Span(`${this.previewTitle(entry)} · `)
                  Span($r('app.string.cultivate_material_preview'))
                }.fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
                if (this.vm.batchTargets !== undefined) {
                  Text(`Lv.${entry.draft.current} ${entry.draft.target < entry.draft.current ? '≥' : '→'} Lv.${entry.draft.target}`)
                    .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
                }
                if (entry.items.length === 0) {
                  Text($r('app.string.cultivate_reached')).fontSize(12).fontColor($r('app.color.text_secondary'))
                } else if (this.vm.batchTargets !== undefined) {
                  Button(this.expandedPreview === this.previewKey(entry) ?
                    $r('app.string.cultivate_fold') : $r('app.string.cultivate_expand', entry.items.length), { type: ButtonType.Normal })
                    .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
                    .height(44).fontSize(12)
                    .onClick(() => this.expandedPreview = this.expandedPreview === this.previewKey(entry) ? '' : this.previewKey(entry))
                }
                if (this.vm.batchTargets === undefined || this.expandedPreview === this.previewKey(entry)) {
                  ForEach(entry.items, (item: CalItem) => {
                    Text(`${item.name} × ${item.num}`).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
                  }, (item: CalItem, index: number) => `${item.id}_${index}`)
                }
              }.width('100%')
            }, (entry: CultivationPreparedEntry) => `${this.vm.groupIndex}_${this.vm.previewVersion}_${this.previewKey(entry)}`)
          }
        }.width('100%')
      }.layoutWeight(1).width('100%')
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      if (!this.vm.saved && !this.vm.selectionUnavailable) {
        if (this.vm.canResync(this.uid)) {
          Button($r('app.string.cultivate_resync'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).width('100%').enabled(!this.vm.busy)
            .onClick(() => this.vm.sync(this.uid))
        }
        Row({ space: 8 }) {
          Button($r('app.string.cultivate_preview'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .height(44).layoutWeight(1).enabled(!this.vm.busy && this.vm.drafts.length > 0)
            .onClick(() => this.vm.calculate())
          Button($r('app.string.cultivate_save'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
            .height(44).layoutWeight(1)
            .enabled(!this.vm.busy && this.vm.preview.length > 0)
            .onClick(() => this.save())
        }.width('100%')
      }
    }.width('100%').height('100%').padding(16)
  }
}
