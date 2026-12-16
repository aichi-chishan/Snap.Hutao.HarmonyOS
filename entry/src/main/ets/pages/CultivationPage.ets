/**
 * CultivationPage.ets（@Entry）
 * 养成计划：候选角色（角色列表）→ 勾选 + 目标等级 → 批量计算材料消耗 → 材料清单；
 * 计算结果可保存为持久化培养条目（多项目 + 材料勾选，对齐 Windows CultivationPage）。
 * 数据源：character/list（角色）+ batch_compute（材料）+ 本地计划库。
 */
import { CultivationDraftViewModel } from '../viewmodel/CultivationDraftViewModel';
import { CultivationDraftEditor } from '../components/CultivationDraftEditor';
import { CultivationService } from '../service/CultivationService';
import { CultivationDraft } from '../model/CultivationDraft';
import { CultivationFilterKind, CultivationFilterToken } from '../model/CultivationFilterToken';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { JsonDocument } from '../data/local/JsonDocument';
import { InventoryReviewDialog } from '../components/InventoryReviewDialog';
import { InventoryReview } from '../service/InventoryService';
import { AnnouncementClock } from '../viewmodel/AnnouncementClock';
import { CultivationRepairPanel } from '../components/CultivationRepairPanel';
import { CultivationViewModel, CultivateTarget, InventoryMaterialView, CultivationRepairReview } from '../viewmodel/CultivationViewModel';
import { CalItem } from '../model/Calculate';
import { CultivateEntry, CultivateEntryItem, CultivateProject } from '../data/repo/CultivationRepo';
import { ResinStatisticsService, ResinCategoryRow, ResinStatisticsResult } from '../service/ResinStatisticsService';
import { AppBackButton } from '../components/AppBackButton';
import { PageHeader } from '../components/PageHeader';
import { PageBackdrop } from '../components/PageBackdrop';
import { NavIcon } from '../components/NavIcon';
import { BackpackArchive } from '../model/BackpackData';
import { MetaIcon } from '../components/MetaIcon';
import { WikiMetaService } from '../service/WikiMetaService';
import { AppButtonModifier, CardSurfaceModifier, SelectMaterialModifier, UiSurface, FieldSurfaceModifier, InsetSurfaceModifier } from '../common/UiSurface';
import { DesktopNavigation, SearchFocus } from '../common/DesktopNavigation';
import { GameCalendarRules } from '../service/GameCalendarRules';
import { SimpleDataSource } from '../components/SimpleDataSource';

@Component
export struct CultivationPage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  /** 宽屏内嵌模式：隐藏返回按钮、去除状态栏避让（由内容区统一处理） */
  @Prop embedMode: boolean = false;
  @Prop @Watch('requestFind') findRequest: number = 0;
  private readonly findFocus: SearchFocus = new SearchFocus();
  private planFieldFocused: boolean = false;
  private composingSearch: boolean = false;
  @Prop @Watch('syncMaterialClock') routeVisible: boolean = true;
  @StorageProp('appForeground') @Watch('syncMaterialClock') foreground: boolean = true;
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @StorageProp('currentUserId') @Watch('accountChanged') currentUserId: number = 0;
  @StorageLink('currentUid') @Watch('accountChanged') currentUid: string = '';
  @StorageLink('isLoggedIn') @Watch('accountChanged') isLoggedIn: boolean = false;
  @StorageProp('cultivationDataVersion') @Watch('refreshSavedPlan') cultivationDataVersion: number = 0;
  @StorageProp('restoredPreferencesVersion') @Watch('accountChanged') restoredVersion: number = 0;
  @StorageProp('helpLocaleVersion') @Watch('localeChanged') localeVersion: number = 0;
  @State vm: CultivationViewModel = new CultivationViewModel();
  /** 目标等级输入（临时） */
  @State showDraft: boolean = false;
  @State draftVm: CultivationDraftViewModel = new CultivationDraftViewModel();
  @State private targetQuery: string = '';
  @State private selectedOnly: boolean = false;
  @State private includeWeapons: boolean = false;
  @State private targetCount: number = 0;
  @State private targetViewport: number = 400;
  private readonly targetSource: SimpleDataSource<CultivateTarget> = new SimpleDataSource<CultivateTarget>([]);
  private accountReload: number = -1;
  @State showInventory: boolean = false;
  @State private showRepair: boolean = false;
  @State private checkingExperience: boolean = false;
  private repairSummary: CultivationRepairReview | undefined = undefined;
  private applyRepair: boolean = false;
  private resolveRepair: ((accepted: boolean) => void) | undefined = undefined;
  @State private inventoryReading: boolean = false;
  @State editInventory: boolean = false;
  @State materialQuery: string = '';
  @State materialRowCount: number = 0;
  @State incompleteFirst: boolean = false;
  @State inventoryEditId: number = 0;
  private editRevision: number = 0;
  @State inventoryCountText: string = '';
  @State showCreateProject: boolean = false;
  @State projectName: string = '';
  @State projectOffsetIndex: number = 0;
  @State planSearch: string = '';
  @State showPlanFilters: boolean = false;
  @State planTokens: CultivationFilterToken[] = [];
  private inventorySource: SimpleDataSource<InventoryMaterialView> = new SimpleDataSource<InventoryMaterialView>([]);
  private readonly materialClock: AnnouncementClock = new AnnouncementClock((): void => this.syncMaterialClock());
  private attached: boolean = false;
  private review: number = 0;
  private editingProject: number = 0;
  /** 内容区宽 >=840 双栏（对齐 WikiAvatarPage 断点写法） */
  @State isWide: boolean = false;

  private canFind(): boolean {
    return this.attached && this.foreground && this.routeVisible && !this.composingSearch &&
      !this.showInventory && !this.showCreateProject && !this.showDraft && !this.checkingExperience && !this.vm.loading;
  }

  private requestFind(): void {
    if (!this.canFind()) { return; }
    const plan: boolean = !this.planFieldFocused && this.vm.planEntries.length > 0 &&
      this.planTokens.length < CultivationFilterToken.LIMIT;
    this.findFocus.request((): void => {
      if (!this.canFind()) { return; }
      const visiblePlan: boolean = plan && this.vm.planEntries.length > 0 &&
        this.planTokens.length < CultivationFilterToken.LIMIT;
      try {
        this.getUIContext().getFocusController().requestFocus(visiblePlan ? 'cultivation-plan' : 'cultivation-candidates');
      } catch (_) { /* The page or search field was detached. */ }
    });
  }

  private onPlanKey(event: KeyEvent): void {
    if (!this.embedMode && this.canFind() && DesktopNavigation.isFind(event)) {
      this.requestFind();
      event.stopPropagation();
    }
  }

  private changeSearch(plan: boolean, text: string, preview?: PreviewText): void {
    this.composingSearch = (preview?.value.length ?? 0) > 0;
    if (this.composingSearch) { return; }
    if (plan) { this.planSearch = text; }
    else if (this.targetQuery !== text) { this.targetQuery = text; this.refreshTargetRows(); }
  }

  private escapeSearch(plan: boolean, event: KeyEvent): boolean {
    if (!this.canFind() || !DesktopNavigation.isEscape(event) || !(plan ? this.planSearch : this.targetQuery)) { return false; }
    this.findFocus.cancel();
    this.changeSearch(plan, '');
    event.stopPropagation();
    return true;
  }

  accountChanged(): void {
    if (this.resolveRepair) { this.finishRepair(true); }
    this.checkingExperience = false;
    this.findFocus.cancel();
    this.composingSearch = false;
    this.review++;
    this.editingProject = 0;
    this.showDraft = false;
    this.showInventory = false;
    this.draftVm.cancel();
    this.vm.invalidate();
    this.vm.clearCandidates();
    this.targetQuery = ''; this.selectedOnly = false; this.includeWeapons = false;
    this.refreshTargetRows();
    if (this.accountReload >= 0) { clearTimeout(this.accountReload); }
    if (this.attached) {
      // One account switch publishes login state, owner and UID separately.
      this.accountReload = setTimeout((): void => {
        this.accountReload = -1;
        if (this.attached) { this.loadData(); }
      }, 0);
    }
  }

  aboutToDisappear(): void {
    this.attached = false;
    if (this.resolveRepair) { this.finishRepair(true); }
    this.checkingExperience = false;
    this.findFocus.cancel();
    if (this.accountReload >= 0) { clearTimeout(this.accountReload); this.accountReload = -1; }
    this.materialClock.cancel();
    this.review++;
    this.editingProject = 0;
    this.draftVm.cancel();
    this.vm.invalidate();
  }

  private acceptReview(review: number, projectId: number): boolean {
    if (!this.attached || this.review !== review || projectId <= 0 || projectId !== this.vm.currentProjectId) { return false; }
    this.review++;
    return true;
  }

  @Builder
  draftSheet() {
    CultivationDraftEditor({ vm: this.draftVm, uid: this.isLoggedIn ? this.currentUid : '',
      onClose: (): void => { this.showDraft = false; this.draftVm.cancel(); } })
  }

  private async editSelected(): Promise<void> {
    const uid: string = this.isLoggedIn ? this.currentUid : '';
    if (!this.attached || this.showDraft || this.draftVm.busy || this.vm.planLoading || !this.vm.canChoose(uid)) { return; }
    const ids: number[] = [];
    const equipment: Map<number, number> = new Map<number, number>();
    const includeWeapons: boolean = this.includeWeapons && uid.length > 0;
    for (const target of this.vm.targets) {
      if (!target.selected) { continue; }
      ids.push(target.avatarId);
      if (includeWeapons) { equipment.set(target.avatarId, target.weaponId); }
    }
    if (ids.length === 0) { return; }
    this.showDraft = true;
    await this.draftVm.selectedTargets(uid, ids, this.vm.currentProjectId, equipment.size > 0 ? equipment : undefined);
  }

  private editEntry(entry: CultivateEntry): void {
    this.showDraft = true; this.draftVm.edit(entry).then(() => {});
  }

  aboutToAppear(): void {
    this.attached = true;
    this.loadData();
  }

  loadData(): void {
    this.vm.load(this.isLoggedIn ? this.currentUid : '').then((): void => this.refreshTargetRows());
    this.refreshTargetRows();
    this.refreshSavedPlan();
  }

  private refreshSavedPlan(): void {
    if (this.resolveRepair) { this.finishRepair(true); }
    if (this.attached) { this.vm.loadPlan().then((): void => this.planReady()); }
  }

  private localeChanged(): void {
    if (!this.attached) { return; }
    this.vm.refreshDisplay().then((): void => {
      this.refreshTargetRows();
      this.planReady();
    });
  }

  private planReady(): void {
    if (!this.attached) { return; }
    this.syncMaterialClock();
    this.refreshMaterials();
  }

  private syncMaterialClock(): void {
    if (this.checkingExperience && (!this.routeVisible || !this.foreground)) {
      this.review++;
      this.checkingExperience = false;
      this.finishRepair(true);
    }
    if (!this.attached || !this.foreground || !this.routeVisible || this.vm.planEntries.length === 0) {
      this.materialClock.cancel();
      return;
    }
    const now: number = Date.now();
    if (this.vm.refreshMaterialRotation(now) && !this.editInventory) { this.refreshMaterials(); }
    this.materialClock.schedule(this.vm.nextMaterialChange(now));
  }

  private openTargetSource(url: string): void {
    this.getUIContext().getRouter().pushUrl({ url: url }).catch((error: Error): void => this.toast(error.message));
  }

  private targetSources(): MenuElement[] {
    return [
      { value: $r('app.string.ui_nav_wiki_avatar'), action: (): void => this.openTargetSource('pages/WikiAvatarPage') },
      { value: $r('app.string.ui_nav_wiki_weapon'), action: (): void => this.openTargetSource('pages/WikiWeaponPage') },
      { value: $r('app.string.ui_nav_character'), action: (): void => this.openTargetSource('pages/CharacterPage') },
    ];
  }

  toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ systemMaterial: UiSurface.dialogMaterial(), message: msg, duration: 1800 });
  }

  /** 材料今日是否可刷（周一四/二五/三六轮换，周日全开；对齐 Windows Material.IsItemOfToday） */
  isTodayItem(itemId: number): boolean {
    return this.vm.isTodayItem(itemId);
  }

  private selectOptions(labels: ResourceStr[]): SelectOption[] {
    return labels.map((label: ResourceStr): SelectOption => ({ value: label }));
  }

  private planQualityLabels(): ResourceStr[] {
    return [$r('app.string.ui_model_intrinsic_item_quality_white'), $r('app.string.ui_model_intrinsic_item_quality_green'),
      $r('app.string.ui_model_intrinsic_item_quality_blue'), $r('app.string.ui_model_intrinsic_item_quality_purple'),
      $r('app.string.ui_model_intrinsic_item_quality_orange'), $r('app.string.ui_model_intrinsic_item_quality_red')];
  }

  private planVisionLabels(): ResourceStr[] {
    return [$r('app.string.ui_model_intrinsic_element_name_fire'), $r('app.string.ui_model_intrinsic_element_name_water'),
      $r('app.string.ui_model_intrinsic_element_name_elec'), $r('app.string.ui_model_intrinsic_element_name_grass'),
      $r('app.string.ui_model_intrinsic_element_name_ice'), $r('app.string.ui_model_intrinsic_element_name_wind'),
      $r('app.string.ui_model_intrinsic_element_name_rock')];
  }

  private planTokenLabel(token: CultivationFilterToken): ResourceStr {
    switch (token.kind) {
      case CultivationFilterKind.Target:
        return token.value === '1' ? $r('app.string.ui_gacha_pivot_avatar') : $r('app.string.ui_backpack_category_weapon');
      case CultivationFilterKind.Quality:
        return this.planQualityLabels()[CultivationFilterToken.options(token.kind).indexOf(token.value)] ?? token.value;
      case CultivationFilterKind.Weapon:
        return WikiMetaService.weaponTypeName(Number(token.value));
      case CultivationFilterKind.Element:
        return this.planVisionLabels()[CultivationFilterToken.options(token.kind).indexOf(token.value)] ?? token.value;
      default:
        return token.value;
    }
  }

  private async createProject(): Promise<void> {
    const offset: number = GameCalendarRules.OFFSET_HOURS[this.projectOffsetIndex];
    if (await this.vm.createProject(this.projectName, offset)) {
      this.showCreateProject = false;
      this.planReady();
    }
    this.toast(this.vm.planMessage);
  }

  /** 树脂统计行（Builder 内经方法读取，规避属性窄化与 @Builder 多参刷新问题） */
  resinRows(): ResinCategoryRow[] {
    const stats: ResinStatisticsResult | undefined = this.vm.resinStats;
    return stats !== undefined ? stats.rows : [];
  }

  hasResinRows(): boolean {
    return this.resinRows().length > 0;
  }

  resinTotalResin(): number {
    const stats: ResinStatisticsResult | undefined = this.vm.resinStats;
    return stats !== undefined ? stats.totalResin : 0;
  }

  resinTotalFragile(): number {
    const stats: ResinStatisticsResult | undefined = this.vm.resinStats;
    return stats !== undefined ? stats.totalFragile : 0;
  }

  resinTotalDays(): number {
    const stats: ResinStatisticsResult | undefined = this.vm.resinStats;
    return stats !== undefined ? stats.totalDays : 0;
  }

  @Builder
  header() {
    PageHeader({ title: $r('app.string.ui_nav_cultivation'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp }) {
      Row({ space: 6 }) {
        Button($r('app.string.cultivate_add_target'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
          .fontSize(13).height(44)
          .bindMenu(this.targetSources(), { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
        Button($r('app.string.common_refresh'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .fontSize(13).height(44)
          .onClick(() => this.loadData())
      }
    }
  }

  private refreshTargetRows(): void {
    if (!this.attached) { return; }
    const rows: CultivateTarget[] = this.vm.filteredTargets(this.targetQuery, this.selectedOnly);
    this.targetSource.notifyDataReload(rows);
    this.targetCount = rows.length;
  }

  private chooseTarget(target: CultivateTarget): void {
    if (!this.attached || this.showDraft || this.draftVm.busy ||
      !this.targetSource.getItems().some((item: CultivateTarget): boolean =>
        item.avatarId === target.avatarId && item.roster === target.roster)) { return; }
    if (this.vm.toggleCandidate(target.avatarId, target.roster)) { this.refreshTargetRows(); }
  }

  @Builder
  targetRow(target: CultivateTarget) {
    Row({ space: 10 }) {
      if (target.icon.length > 0) {
        MetaIcon({ category: 'AvatarIcon', name: target.icon, iconSize: 48, circular: true,
          previewOnly: true, passive: true })
      } else {
        Text(target.name.length > 0 ? target.name.substring(0, 1) : '◇')
          .width(48).height(48).textAlign(TextAlign.Center)
          .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
          .borderRadius(24).backgroundColor($r('app.color.app_primary_bg'))
      }
      Column({ space: 3 }) {
        Text(target.name || `#${target.avatarId}`)
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text() {
          Span(`Lv.${target.level}`)
          if (!target.offline && target.constellation >= 0 && target.constellation <= 6) {
            Span(`  ·  C${target.constellation}`)
          }
          if (target.friendship > 0 && target.friendship <= 10) {
            Span('  ·  ')
            Span($r('app.string.cultivate_friendship', target.friendship))
          }
        }.fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        if (target.weaponId > 0) {
          Row({ space: 4 }) {
            if (target.weaponIcon.length > 0) {
              MetaIcon({ category: 'EquipIcon', name: target.weaponIcon, iconSize: 22,
                previewOnly: true, passive: true })
            }
            Text() {
              Span(target.weaponName || `#${target.weaponId}`)
              if (target.weaponLevel > 0) { Span(`  Lv.${target.weaponLevel}`) }
              if (target.refinement >= 1 && target.refinement <= 5) { Span(`  R${target.refinement}`) }
            }.fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          }.width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(target.selected ? '✓' : '○')
        .fontSize(20).fontWeight(FontWeight.Medium)
        .fontColor(target.selected ? $r('app.color.app_primary_text') : $r('app.color.text_secondary'))
        .accessibilityLevel('no')
    }
    .width('100%').padding(10)
    .attributeModifier(new InsetSurfaceModifier(target.selected))
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityGroup(true).accessibilitySelected(target.selected)
    .onClick((): void => this.chooseTarget(target))
  }

  @Builder
  materialRow(item: CalItem) {
    Row({ space: 8 }) {
      Text(item.name.length > 0 ? item.name.substring(0, 1) : '◇')
        .fontSize(13)
        .width(30)
        .height(44)
        .textAlign(TextAlign.Center)
        .borderRadius(8)
        .backgroundColor($r('app.color.app_primary_bg'))
      Text(item.name)
        .fontSize(12)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(`× ${item.num}`)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.app_primary_text'))
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }

  /** 结果区附加：保存到养成计划（对齐 Windows 条目持久化） */
  @Builder
  savePlanBar() {
    if (this.vm.result !== undefined && this.vm.result.overallConsume.length > 0) {
      Button(this.vm.planBusy ? '保存中...' : '保存计算结果到养成计划', { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .width('100%')
        .height(44)
        .fontSize(14)
        .borderRadius(10)
        .onClick(() => {
          this.vm.saveResultToPlan().then((ok: boolean) => {
            this.toast(ok ? this.vm.message : (this.vm.message.length > 0 ? this.vm.message : '保存失败'));
          });
        })
    }
  }

  /** 项目切换条（chips + 新建/删除） */
  @Builder
  projectBar() {
    Row({ space: 6 }) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.vm.projects, (p: CultivateProject) => {
            Text(p.name)
              .fontSize(12)
              .fontColor(this.vm.currentProjectId === p.id ? $r('app.color.on_accent') : $r('app.color.text_primary'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.vm.currentProjectId === p.id
                ? $r('app.color.app_primary') : $r('app.color.card_inner_tint'))
              .border({ width: 1, color: this.vm.currentProjectId === p.id
                ? $r('app.color.app_primary') : $r('app.color.divider') })
              .constraintSize({ minWidth: 48 })
              .enabled(!this.vm.planBusy)
              .hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                this.review++;
                this.vm.selectProject(p.id).then((): void => this.planReady());
              })
          }, (p: CultivateProject) => `proj_${p.id}_${p.name}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .fadingEdge(true, UiSurface.scrollEdge(true))
      .layoutWeight(1)
      Text('＋')
        .fontSize(16)
        .fontColor($r('app.color.app_primary_text'))
        .width(30)
        .height(44)
        .textAlign(TextAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.app_primary_bg'))
        .enabled(!this.vm.planBusy && !this.vm.planLoading)
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText($r('app.string.cultivate_plan_new'))
        .accessibilityLevel('yes')
        .onClick(() => {
          this.projectName = '';
          this.projectOffsetIndex = 0;
          this.showCreateProject = true;
        })
      if (this.vm.currentProjectId > 0) {
        NavIcon({ name: 'Delete', iconSize: 16, symbolColor: $r('app.color.danger') })
          .width(30)
          .height(44)
          .borderRadius(15)
          .backgroundColor($r('app.color.card_inner_tint'))
          .enabled(!this.vm.planBusy && !this.vm.planLoading)
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText($r('app.string.cultivate_plan_remove'))
          .accessibilityLevel('yes')
          .onClick(() => {
            this.confirmDeleteProject();
          })
      }
    }
    .width('100%')
    .bindSheet($$this.showCreateProject, this.createProjectSheet(), { height: '65%', showClose: true,
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel), preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 480 : undefined,
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  createProjectSheet() {
    Scroll() {
      Column({ space: 14 }) {
        Text($r('app.string.cultivate_plan_new')).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
        TextInput({ text: this.projectName, placeholder: '项目名称' })
          .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).maxLength(80)
          .onChange((value: string) => this.projectName = value)
        Text($r('app.string.ui_server_time_zone')).fontSize(13).fontColor($r('app.color.text_secondary'))
        Select(this.selectOptions(GameCalendarRules.OFFSET_HOURS.map((offset: number): string => GameCalendarRules.offsetLabel(offset))))
          .attributeModifier(new SelectMaterialModifier(this.surfaceMode, this.surfaceLevel))
          .selected(this.projectOffsetIndex).value(GameCalendarRules.offsetLabel(GameCalendarRules.OFFSET_HOURS[this.projectOffsetIndex]))
          .width('100%').onSelect((index: number) => this.projectOffsetIndex = index)
        Button($r('app.string.ui_setting_create_desktop_shortcut_action'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .width('100%').height(44)
          .enabled(this.projectName.trim().length > 0 && !this.vm.planBusy).onClick(() => this.createProject())
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }
      .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
  }

  private confirmDeleteProject(): void {
    const projectId: number = this.vm.currentProjectId;
    const review: number = ++this.review;
    this.getUIContext().showAlertDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: '删除计划', message: '此项目的培养目标、备齐记录和库存将一并删除。',
      primaryButton: { value: $r('app.string.common_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.ui_account_insights_delete'), action: (): void => {
        if (!this.acceptReview(review, projectId)) { return; }
        this.vm.deleteCurrentProject(projectId).then((message: string) => this.finishPlanAction(message));
      } }
    });
  }

  private confirmRemoveEntry(entry: CultivateEntry): void {
    const review: number = ++this.review;
    this.getUIContext().showAlertDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: '删除培养目标', message: `从当前项目移除「${this.vm.entryName(entry)}」？`,
      primaryButton: { value: $r('app.string.common_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.ui_account_insights_delete'), action: (): void => {
        if (!this.acceptReview(review, entry.projectId)) { return; }
        this.vm.removeEntry(entry).then((message: string) => this.finishPlanAction(message));
      } }
    });
  }

  /** 条目内单个材料行（点击切换已备齐；已备齐划线置灰） */
  @Builder
  planItemRow(entry: CultivateEntry, item: CultivateEntryItem) {
    Row({ space: 8 }) {
      Text(item.finished ? '✓' : '○')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(item.finished ? $r('app.color.success_text') : $r('app.color.text_secondary'))
        .width(24)
      MetaIcon({ category: 'ItemIcon', name: item.icon, iconSize: 30, passive: true })
      Text(this.vm.materialName(item))
        .fontSize(12)
        .fontColor(item.finished ? $r('app.color.text_secondary') : $r('app.color.text_primary'))
        .decoration({ type: item.finished ? TextDecorationType.LineThrough : TextDecorationType.None })
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.isTodayItem(item.itemId)) {
        Text($r('app.string.ui_travelers_diary_today'))
          .fontSize(9)
          .fontColor($r('app.color.notice_text'))
          .backgroundColor($r('app.color.notice_bg'))
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(6)
      }
      Text(`× ${item.count}`)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(item.finished ? $r('app.color.text_secondary') : $r('app.color.app_primary'))
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
    .enabled(!this.vm.planBusy && !this.vm.planLoading)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => {
      this.vm.togglePlanItem(entry, item.id).then(() => {
      });
    })
  }

  @Builder
  planProgress(entry: CultivateEntry) {
    Flex({ wrap: FlexWrap.Wrap }) {
      if (this.vm.entryRotation(entry) >= 0) {
        Text($r('app.string.ui_cultivation_available_today'))
          .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.app_primary_text'))
          .margin({ right: 10, bottom: 3 })
      }
      if (this.vm.entryProgress(entry).levels.length > 0) {
        Text() {
          Span(this.vm.entryProgress(entry).levels)
          if (this.vm.entryProgress(entry).promoteOnly) {
            Span(' · ')
            Span($r('app.string.ui_cultivation_promote_only'))
          }
        }
        .fontSize(12).fontColor($r('app.color.text_primary'))
        .margin({ right: 10, bottom: 3 })
      }
      ForEach(this.vm.entryProgress(entry).talents, (talent: string) => {
        Text(talent).fontSize(12).fontColor($r('app.color.text_primary'))
          .margin({ right: 10, bottom: 3 })
      }, (talent: string): string => talent)
      if (!this.vm.entryProgress(entry).hasDetails) {
        Text($r('app.string.ui_cultivation_levels_unavailable'))
          .fontSize(11).fontColor($r('app.color.text_secondary'))
      }
    }
    .width('100%')
  }

  /** 单个培养条目卡（角色或武器、进度、材料勾选清单） */
  @Builder
  planEntryCard(entry: CultivateEntry) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (entry.icon.length > 0) {
            if (entry.icon.startsWith('http')) {
              Image(entry.icon)
                .width(40)
                .height(40)
                .objectFit(ImageFit.Cover)
                .borderRadius(20)
            } else {
              MetaIcon({ category: entry.avatarId >= 10000000 ? 'AvatarIcon' : 'EquipIcon', name: entry.icon, iconSize: 40 })
                .borderRadius(20)
                .clip(true)
            }
          } else if (WikiMetaService.iconOfAvatar(entry.avatarId).length > 0) {
            MetaIcon({ category: 'AvatarIcon', name: WikiMetaService.iconOfAvatar(entry.avatarId), iconSize: 40 })
              .borderRadius(20)
              .clip(true)
          } else {
            Text(entry.name.length > 0 ? entry.name.substring(0, 1) : '◇')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_accent'))
              .width(40)
              .height(40)
              .textAlign(TextAlign.Center)
              .borderRadius(20)
              .backgroundColor($r('app.color.app_primary'))
          }
        }
        Column({ space: 2 }) {
          Text(this.vm.entryName(entry))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          if (entry.items.length > 0) {
            Text($r('app.string.ui_cultivation_materials_ready', `${entry.finishedCount()}/${entry.items.length}`))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button($r('app.string.ui_action_edit'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).fontSize(12)
          .enabled(!this.vm.planBusy && !this.vm.planLoading)
          .onClick(() => this.editEntry(entry))
        Text($r('app.string.ui_account_insights_delete'))
          .fontSize(12)
          .fontColor($r('app.color.danger_text'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(9)
          .backgroundColor($r('app.color.card_inner_tint'))
          .enabled(!this.vm.planBusy && !this.vm.planLoading)
          .hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.confirmRemoveEntry(entry))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      this.planProgress(entry)
      Divider()
        .color($r('app.color.divider'))
      ForEach(entry.items, (item: CultivateEntryItem) => {
        this.planItemRow(entry, item)
      }, (item: CultivateEntryItem) => `pe_${item.id}_${item.itemId}_${item.count}_${item.finished}_t${this.isTodayItem(item.itemId) ? 1 : 0}_${this.vm.materialName(item)}`)
    }
    .width('100%')
    .padding(12)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /** 树脂统计表头（树脂图标已内置 rawfile；脆弱树脂无图标用文字） */
  @Builder
  resinHeaderRow() {
    Row({ space: 6 }) {
      Text('类别')
        .fontSize(10)
        .fontColor($r('app.color.text_secondary'))
        .layoutWeight(1)
        .textAlign(TextAlign.Start)
      Row({ space: 2 }) {
        MetaIcon({ category: 'ItemIcon', name: 'UI_ItemIcon_106', iconSize: 12 })
        Text('树脂')
          .fontSize(10)
          .fontColor($r('app.color.text_secondary'))
      }
      .width(58)
      Text('脆弱')
        .fontSize(10)
        .fontColor($r('app.color.text_secondary'))
        .width(44)
        .textAlign(TextAlign.Center)
      Text('天数')
        .fontSize(10)
        .fontColor($r('app.color.text_secondary'))
        .width(48)
        .textAlign(TextAlign.End)
    }
    .width('100%')
  }

  /** 树脂统计单行（单参数 @Builder，按引用传递可动态渲染） */
  @Builder
  resinRow(row: ResinCategoryRow) {
    Row({ space: 6 }) {
      Column({ space: 1 }) {
        Text(row.title)
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(row.demandText)
          .fontSize(9)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(`${row.totalResin}`)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.app_primary_text'))
        .width(58)
        .textAlign(TextAlign.Center)
      Text(row.fragileResin > 0 ? `${row.fragileResin}` : '—')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width(44)
        .textAlign(TextAlign.Center)
      Text(`${row.days}天`)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width(48)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
  }

  /** 树脂换算统计卡（对齐 Windows 统计区：分类 × 总树脂 × 脆弱树脂 × 自然恢复天数） */
  @Builder
  resinSection() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text('树脂统计')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text($r('app.string.ui_cultivation_material_list_world_level_title'))
          .fontSize(10)
          .fontColor($r('app.color.text_secondary'))
        ForEach([5, 6, 7, 8, 9], (lv: number) => {
          Text(`${lv}`)
            .fontSize(10)
            .fontColor(this.vm.resinWorldLevel === lv ? $r('app.color.on_accent') : $r('app.color.text_secondary'))
            .width(24)
            .height(20)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor(this.vm.resinWorldLevel === lv
              ? $r('app.color.app_primary') : $r('app.color.card_inner_tint'))
            .border({ width: 1, color: this.vm.resinWorldLevel === lv
              ? $r('app.color.app_primary') : $r('app.color.divider') })
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              this.vm.setResinWorldLevel(lv).then(() => {
              });
            })
        }, (lv: number) => `resin_wl_${lv}_${this.vm.resinWorldLevel === lv ? 1 : 0}`)
      }
      .width('100%')
      if (this.hasResinRows()) {
        Row({ space: 8 }) {
          Text(`共需树脂 ${this.resinTotalResin()}`)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.app_primary_text'))
          Text(`脆弱 ×${this.resinTotalFragile()}`)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
          Text(`自然恢复约 ${this.resinTotalDays()} 天`)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
          Blank()
        }
        .width('100%')
        this.resinHeaderRow()
        ForEach(this.resinRows(), (row: ResinCategoryRow) => {
          this.resinRow(row)
        }, (row: ResinCategoryRow) => `resin_row_${row.kind}_${row.totalResin}_${row.runs}`)
      } else {
        Text('当前计划无需额外树脂')
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 4, bottom: 4 })
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(10)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  private ownsInventoryRead(review: number, projectId: number): boolean {
    return this.attached && this.showInventory && this.editInventory && this.editingProject === projectId &&
      this.review === review && projectId > 0 && this.vm.currentProjectId === projectId;
  }

  private async confirmInventory(summary: InventoryReview): Promise<boolean> {
    return InventoryReviewDialog.show(this.getUIContext(), summary);
  }

  private async importInventoryFile(): Promise<void> {
    if (this.inventoryReading || this.vm.planBusy || this.vm.planLoading) { return; }
    const projectId: number = this.vm.currentProjectId;
    const version: number = this.vm.inventoryRevision;
    const review: number = ++this.review;
    const current = (): boolean => this.ownsInventoryRead(review, projectId) && version === this.vm.inventoryRevision;
    if (!current()) { return; }
    this.inventoryReading = true;
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (context === undefined) { throw new Error('页面尚未就绪'); }
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['JSON|.json'];
      const files: string[] = await documentPicker.select(options);
      if (files.length !== 1 || !current()) { return; }
      const text: string = await JsonDocument.read(files[0], 16 * 1024 * 1024, current);
      if (!current()) { return; }
      const message: string = await this.vm.importInventoryText(projectId, text,
        (summary: InventoryReview): Promise<boolean> => this.confirmInventory(summary), current);
      if (this.ownsInventoryRead(review, projectId)) { this.finishPlanAction(message); }
    } catch (e) { if (current()) { this.toast((e as Error).message); } }
    finally {
      if (this.attached && review === this.review) {
        this.inventoryReading = false;
        this.review++;
      }
    }
  }

  private openMaterialSheet(editable: boolean): void {
    this.review++;
    this.inventoryReading = false;
    this.editingProject = this.vm.currentProjectId;
    this.editInventory = editable;
    this.materialQuery = '';
    this.inventoryEditId = 0;
    this.inventoryCountText = '';
    this.showInventory = true;
    this.refreshMaterials();
  }

  private refreshMaterials(): void {
    if (!this.attached || !this.showInventory) { return; }
    const rows: InventoryMaterialView[] = this.vm.filteredMaterials(this.materialQuery, this.editInventory, this.incompleteFirst);
    this.materialRowCount = rows.length;
    this.inventorySource.notifyDataReload(rows);
  }

  private finishPlanAction(message: string): void {
    if (!this.attached || !message) { return; }
    if (this.editRevision !== this.vm.inventoryRevision) {
      this.inventoryEditId = 0;
      this.inventoryCountText = '';
    }
    this.planReady();
    this.toast(message);
  }

  private async saveInventoryCount(): Promise<void> {
    if (!this.attached || !this.showInventory || !this.editInventory || this.editingProject !== this.vm.currentProjectId) { return; }
    if (this.editRevision !== this.vm.inventoryRevision || this.inventoryEditId <= 0) {
      this.toast('库存已刷新，请重新选择材料');
      return;
    }
    if (!/^\d+$/.test(this.inventoryCountText.trim())) { this.toast('请输入非负整数数量'); return; }
    const message: string = await this.vm.setInventoryCount(
      this.editingProject, this.inventoryEditId, Number(this.inventoryCountText));
    this.finishPlanAction(message);
  }

  private repairMessage(updated: number): string {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context === undefined) { return ''; }
    return updated > 0 ? context.resourceManager.getStringSync($r('app.string.cultivate_repair_added').id, updated) :
      context.resourceManager.getStringSync($r('app.string.cultivate_repair_none').id);
  }

  private confirmRepair(summary: CultivationRepairReview): Promise<boolean> {
    if (!this.attached || !this.routeVisible || !this.foreground || this.resolveRepair || summary.rows.length === 0) {
      return Promise.resolve(false);
    }
    this.repairSummary = summary;
    this.applyRepair = false;
    return new Promise<boolean>((resolve: (accepted: boolean) => void): void => {
      this.resolveRepair = resolve;
      this.showRepair = true;
    });
  }

  private chooseRepair(summary: CultivationRepairReview, accepted: boolean): void {
    if (!this.showRepair || !this.resolveRepair || summary !== this.repairSummary) { return; }
    this.applyRepair = accepted;
    this.showRepair = false;
  }

  /** Only an explicit tap followed by dismissal of the current sheet may authorize the transaction. */
  private finishRepair(cancelled: boolean = false): void {
    const resolve: ((accepted: boolean) => void) | undefined = this.resolveRepair;
    const accepted: boolean = !cancelled && this.applyRepair && this.attached && this.routeVisible && this.foreground;
    this.resolveRepair = undefined;
    this.repairSummary = undefined;
    this.showRepair = false;
    this.applyRepair = false;
    resolve?.(accepted);
  }

  private async checkExperience(): Promise<void> {
    const id: number = this.vm.currentProjectId;
    if (!this.attached || !this.routeVisible || !this.foreground || id <= 0 || this.showDraft || this.showInventory ||
      this.showCreateProject || this.checkingExperience || !this.vm.canCheckExperience || this.vm.planBusy || this.vm.planLoading) {
      return;
    }
    this.findFocus.cancel();
    const review: number = ++this.review;
    const version: number = this.cultivationDataVersion;
    const current = (): boolean => this.attached && this.routeVisible && this.foreground &&
      this.review === review && this.vm.currentProjectId === id;
    this.checkingExperience = true;
    try {
      const message: string = await this.vm.repairLegacyExperience(id,
        (summary: CultivationRepairReview): Promise<boolean> =>
          current() ? this.confirmRepair(summary) : Promise.resolve(false), current,
        (updated: number): string => this.repairMessage(updated));
      if (current() && message) { this.finishPlanAction(message); }
      else if (current() && version !== this.cultivationDataVersion) { this.refreshSavedPlan(); }
    } catch (error) {
      if (current()) { this.toast((error as Error).message); }
    } finally {
      if (this.review === review) { this.checkingExperience = false; }
    }
  }

  @Builder
  repairSheet() {
    if (this.repairSummary !== undefined) {
      CultivationRepairPanel({ summary: this.repairSummary,
        decide: (summary: CultivationRepairReview, accepted: boolean): void => this.chooseRepair(summary, accepted) })
    }
  }

  @Builder
  inventorySection() {
    Flex({ wrap: FlexWrap.Wrap }) {
      Button($r('app.string.ui_cultivation_material_statistics'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
        .enabled(this.vm.currentProjectId > 0 && !this.vm.planLoading && !this.vm.planBusy)
        .hoverEffect(HoverEffect.Highlight).onClick(() => this.openMaterialSheet(false))
      Button($r('app.string.cultivate_manage_stock'), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
        .enabled(this.vm.currentProjectId > 0 && !this.vm.planLoading && !this.vm.planBusy)
        .hoverEffect(HoverEffect.Highlight).onClick(() => this.openMaterialSheet(true))
      if (this.vm.canCheckExperience) {
        Button($r('app.string.cultivate_repair_open'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).labelStyle({ maxLines: 2, minFontSize: 11, maxFontSize: 13 })
          .margin({ right: 6, bottom: 4 })
          .enabled(!this.checkingExperience && !this.vm.planBusy && !this.vm.planLoading)
          .hoverEffect(HoverEffect.Highlight).onClick((): void => { this.checkExperience(); })
      }
      if (this.isLoggedIn && this.vm.planEntries.length > 0) {
        Button($r('app.string.ui_character_sync'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .fontSize(12).height(44).margin({ bottom: 4 })
          .enabled(this.currentUid.length > 0 && !this.vm.planLoading && !this.vm.planBusy)
          .hoverEffect(HoverEffect.Highlight).onClick(() => this.vm.syncProjectProgress().then((message: string) => this.finishPlanAction(message)))
      }
    }
    .width('100%')
    .bindSheet($$this.showInventory, this.materialSheet(), {
      preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
      width: this.isWide ? 680 : undefined, height: '85%', showClose: true, dragBar: true,
      title: { title: this.editInventory ? $r('app.string.stock_title') : $r('app.string.ui_cultivation_material_statistics') },
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel), blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  inventoryMaterialRow(row: InventoryMaterialView) {
    Row({ space: 10 }) {
      MetaIcon({ category: 'ItemIcon', name: row.icon, iconSize: 36, passive: true })
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(row.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (row.availableToday && !this.editInventory) {
            Text($r('app.string.ui_cultivation_available_today')).fontSize(11).fontColor($r('app.color.app_primary_text'))
          }
        }
        .width('100%')
        Text(this.editInventory ? `#${row.itemId} · 持有 ${row.known ? row.current : '未知'}`
          : `总计 ${row.planned} · 持有 ${row.known ? row.current : '未知'} · 缺 ${row.shortfall}`)
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.editInventory) { Text($r('app.string.ui_action_edit')).fontSize(12).fontColor($r('app.color.app_primary_text')) }
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 10, right: 10, top: 7, bottom: 7 })
    .borderRadius(10)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .hoverEffect(this.editInventory ? HoverEffect.Highlight : HoverEffect.None)
    .onClick(() => {
      if (this.editInventory && !this.vm.planBusy && !this.inventoryReading) {
        this.editRevision = this.vm.inventoryRevision;
        this.inventoryEditId = row.itemId;
        this.inventoryCountText = row.known ? String(row.current) : '';
      }
    })
  }

  @Builder
  materialSheet() {
    Column({ space: 10 }) {
      if (this.editInventory) {
        Flex({ wrap: FlexWrap.Wrap }) {
          Button($r('app.string.ui_action_import'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
            .onClick(() => this.importInventoryFile())
          if (this.isLoggedIn) {
            Button($r('app.string.stock_from_calc'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
              .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
              .enabled(this.currentUid.length > 0)
              .onClick(() => this.vm.syncInventory().then((message: string) => this.finishPlanAction(message)))
          }
          Button($r('app.string.stock_from_bag'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .fontSize(12).height(44).margin({ right: 6, bottom: 4 })
            .onClick(() => this.chooseInventoryBackpack())
          Button($r('app.string.stock_clear'), { type: ButtonType.Normal })
            .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
            .fontSize(12).height(44).margin({ bottom: 4 })
            .fontColor($r('app.color.danger_text')).onClick(() => this.confirmClearInventory())
        }
        .width('100%')
        .enabled(!this.inventoryReading && !this.vm.planBusy && !this.vm.planLoading)
        if (this.inventoryReading) {
          Text($r('app.string.ui_settings_processing')).fontSize(12).fontColor($r('app.color.text_secondary'))
        }
        if (this.inventoryEditId > 0 && !this.inventoryReading) {
          Row({ space: 6 }) {
            Text(`#${this.inventoryEditId}`).fontSize(12).fontColor($r('app.color.text_secondary'))
            TextInput({ text: this.inventoryCountText, placeholder: '持有数量' })
              .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
              .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint')).type(InputType.Number).layoutWeight(1)
              .onChange((value: string) => this.inventoryCountText = value)
              .onSubmit(() => this.saveInventoryCount())
            Button($r('app.string.ui_action_save'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
              .height(44).fontSize(12).onClick(() => this.saveInventoryCount())
          }
          .width('100%')
          .enabled(!this.vm.planBusy)
        }
      } else {
        Row({ space: 5 }) {
          Checkbox({ name: 'cultivation-incomplete' }).select(this.incompleteFirst).onChange((value: boolean) => {
            this.incompleteFirst = value;
            this.refreshMaterials();
          })
          Text('未备齐优先').fontSize(13).fontColor($r('app.color.text_secondary'))
        }
      }
      Search({ value: this.materialQuery, placeholder: '搜索材料名称或 ID' })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .onChange((value: string) => { this.materialQuery = value; this.refreshMaterials(); })
      if (this.materialRowCount === 0) {
        Text(this.materialQuery.length > 0 ? '没有匹配的材料' : '当前项目暂无所需材料')
          .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
          .textAlign(TextAlign.Center).padding(20)
      } else {
        List({ space: 6 }) {
          LazyForEach(this.inventorySource, (row: InventoryMaterialView) => {
            ListItem() { this.inventoryMaterialRow(row) }
          }, (row: InventoryMaterialView): string =>
            `${row.itemId}:${row.planned}:${row.shortfall}:${row.known}:${row.current}:${row.availableToday}:${row.name}`)
        }
        .width('100%')
        .layoutWeight(1)
        .cachedCount(5)
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 18, right: 18, top: 14, bottom: 18 })
    .alignItems(HorizontalAlign.Start)
  }

  private confirmClearInventory(): void {
    const projectId: number = this.vm.currentProjectId;
    const version: number = this.vm.inventoryRevision;
    const review: number = ++this.review;
    this.getUIContext().showAlertDialog({ systemMaterial: UiSurface.dialogMaterial(),
      title: $r('app.string.stock_clear'), message: $r('app.string.stock_clear_confirm'),
      primaryButton: { value: $r('app.string.common_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.ui_action_clear'), action: (): void => {
        if (this.showInventory && this.editInventory && version === this.vm.inventoryRevision && this.acceptReview(review, projectId)) {
          this.vm.clearInventory(projectId).then((message: string) => this.finishPlanAction(message));
        }
      } }
    });
  }

  private async chooseInventoryBackpack(): Promise<void> {
    const projectId: number = this.vm.currentProjectId;
    const version: number = this.vm.inventoryRevision;
    const review: number = ++this.review;
    try {
      const archives: BackpackArchive[] = await this.vm.getBackpackArchives();
      if (!this.ownsInventoryRead(review, projectId) || version !== this.vm.inventoryRevision) { return; }
      if (archives.length === 0) { this.toast('请先创建背包档案'); return; }
      const sheets: SheetInfo[] = archives.map((archive: BackpackArchive): SheetInfo => {
        const sheet: SheetInfo = { title: `${archive.name} · ${archive.uid}`, action: (): void => {
          if (this.showInventory && this.editInventory && version === this.vm.inventoryRevision && this.acceptReview(review, projectId)) {
            const selected: number = this.review;
            const owns = (): boolean => this.ownsInventoryRead(selected, projectId) && version === this.vm.inventoryRevision;
            this.vm.syncBackpackInventory(archive, projectId,
              (summary: InventoryReview): Promise<boolean> => InventoryReviewDialog.show(this.getUIContext(), summary, true, true),
              owns).then((message: string): void => {
                if (this.ownsInventoryRead(selected, projectId)) { this.finishPlanAction(message); }
              });
          }
        } };
        return sheet;
      });
      this.getUIContext().showActionSheet({ systemMaterial: UiSurface.dialogMaterial(),
        title: $r('app.string.stock_from_bag'), message: $r('app.string.stock_choose_bag'),
        sheets: sheets, confirm: { value: $r('app.string.common_cancel'), action: (): void => {} }
      });
    } catch (e) { if (this.attached) { this.toast((e as Error).message); } }
  }

  private filteredPlanEntries(): CultivateEntry[] {
    return this.vm.filteredEntries(this.effectivePlanTokens());
  }

  private hasPlanToken(token: CultivationFilterToken): boolean {
    const key: string = token.key();
    return this.planTokens.some((selected: CultivationFilterToken): boolean => selected.key() === key);
  }

  private effectivePlanTokens(): CultivationFilterToken[] {
    if (this.planTokens.length >= CultivationFilterToken.LIMIT) { return this.planTokens; }
    const draft: CultivationFilterToken = new CultivationFilterToken(CultivationFilterKind.Name, this.planSearch);
    return draft.value.length > 0 && !this.hasPlanToken(draft) ? this.planTokens.concat([draft]) : this.planTokens;
  }

  private setPlanToken(token: CultivationFilterToken, selected: boolean): void {
    if (!selected) {
      const key: string = token.key();
      this.planTokens = this.planTokens.filter((item: CultivationFilterToken): boolean => item.key() !== key);
    } else if (this.effectivePlanTokens().length < CultivationFilterToken.LIMIT && !this.hasPlanToken(token)) {
      this.planTokens = this.planTokens.concat([token]);
    }
  }

  private commitPlanSearch(value: string): void {
    const token: CultivationFilterToken = new CultivationFilterToken(CultivationFilterKind.Name, value);
    if (token.value.length === 0) { return; }
    if (!this.hasPlanToken(token)) {
      if (this.planTokens.length >= CultivationFilterToken.LIMIT) { return; }
      this.planTokens = this.planTokens.concat([token]);
    }
    this.planSearch = '';
  }

  private clearPlanFilters(): void {
    this.planSearch = '';
    this.planTokens = [];
  }

  @Builder
  planTokenMenu(kind: CultivationFilterKind) {
    Menu() {
      ForEach(CultivationFilterToken.options(kind), (value: string) => {
        MenuItem({ content: this.planTokenLabel(new CultivationFilterToken(kind, value)) })
          .selected(this.hasPlanToken(new CultivationFilterToken(kind, value)))
          .selectIcon(true)
          .enabled(this.hasPlanToken(new CultivationFilterToken(kind, value)) ||
            this.effectivePlanTokens().length < CultivationFilterToken.LIMIT)
          .onChange((selected: boolean): void => this.setPlanToken(new CultivationFilterToken(kind, value), selected))
      }, (value: string): string => `${kind}_${value}`)
    }
  }

  @Builder
  planFilterMenuButton(kind: CultivationFilterKind, label: ResourceStr) {
    Button(label, { type: ButtonType.Normal })
      .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
      .height(44).margin({ right: 6, bottom: 6 })
      .bindMenu(() => { this.planTokenMenu(kind) }, { systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }

  @Builder
  planFilters() {
    Row({ space: 8 }) {
      Search({ value: this.planSearch, placeholder: '搜索培养目标' })
        .id('cultivation-plan')
        .onFocus((): void => { this.planFieldFocused = true; })
        .onBlur((): void => { this.planFieldFocused = false; this.composingSearch = false; })
        .onKeyPreIme((event: KeyEvent): boolean => this.escapeSearch(true, event))
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .layoutWeight(1)
        .enabled(this.planTokens.length < CultivationFilterToken.LIMIT)
        .searchButton($r('app.string.ui_settings_page_label_add_profile'),
          { fontSize: 13, fontColor: $r('app.color.app_primary_text') })
        .onChange((value: string, preview?: PreviewText): void => this.changeSearch(true, value, preview))
        .onSubmit((value: string): void => this.commitPlanSearch(value))
      Button(this.showPlanFilters ? $r('app.string.ui_info_bar_panel_contract_content') :
        (this.effectivePlanTokens().length > 0 ? $r('app.string.ui_filter_count', this.effectivePlanTokens().length)
          : $r('app.string.ui_filter')), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
        .fontSize(12).height(44)
        .onClick(() => this.showPlanFilters = !this.showPlanFilters)
    }.width('100%')
    if (this.effectivePlanTokens().length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.planTokens, (token: CultivationFilterToken) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              Text(this.planTokenLabel(token)).fontSize(12).fontColor($r('app.color.text_primary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
              Text('×').fontSize(13).fontColor($r('app.color.text_secondary')).accessibilityLevel('no')
            }
          }
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).constraintSize({ maxWidth: 240 }).margin({ right: 6, bottom: 6 })
          .accessibilityGroup(true).accessibilityDescription('移除此筛选条件')
          .onClick(() => this.setPlanToken(token, false))
        }, (token: CultivationFilterToken): string => token.key())
        Button($r('app.string.ui_clear_filters'), { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(44).fontSize(12).fontColor($r('app.color.app_primary_text')).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.Highlight).onClick(() => this.clearPlanFilters())
      }.width('100%')
    }
    if (this.showPlanFilters) {
      Flex({ wrap: FlexWrap.Wrap }) {
        this.planFilterMenuButton(CultivationFilterKind.Target, '目标类型')
        this.planFilterMenuButton(CultivationFilterKind.Quality, $r('app.string.ui_backpack_sort_quality'))
        this.planFilterMenuButton(CultivationFilterKind.Weapon, '武器类型')
        this.planFilterMenuButton(CultivationFilterKind.Element, '元素')
        Text(`${this.effectivePlanTokens().length}/${CultivationFilterToken.LIMIT}`)
          .height(44).fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%')
    }
  }

  /** 养成计划区（项目条 + 条目清单；置于计算区上方，可持续追踪） */
  @Builder
  planSection() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        NavIcon({ name: 'Cultivation', iconSize: 20 })
        Text($r('app.string.ui_nav_cultivation'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Text($r('app.string.cultivate_plan_count', this.vm.planEntries.length))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      this.projectBar()
      if (this.vm.currentProjectId > 0) {
        Text(GameCalendarRules.offsetLabel(this.vm.currentProjectOffset()))
          .fontSize(11).fontColor($r('app.color.text_secondary'))
        this.inventorySection()
        this.resinSection()
      }
      if (this.vm.message.length > 0) {
        Text(this.vm.message).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.vm.planMessage.length > 0) {
        Text(this.vm.planMessage).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.vm.planLoading || this.vm.planBusy) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color($r('app.color.app_primary'))
          Text(this.checkingExperience ? $r('app.string.cultivate_repair_checking') : $r('app.string.cultivate_plan_busy'))
            .fontSize(13).fontColor($r('app.color.text_secondary'))
        }.width('100%').accessibilityGroup(true)
      }
      if (this.vm.planEntries.length === 0 && !this.vm.planLoading) {
        Text($r('app.string.cultivate_plan_empty'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ top: 10, bottom: 10 })
          .textAlign(TextAlign.Center)
      } else if (this.vm.planEntries.length > 0) {
        this.planFilters()
        if (this.filteredPlanEntries().length === 0) {
          Text($r('app.string.cultivate_plan_no_matches')).fontSize(12).fontColor($r('app.color.text_secondary')).padding(8)
        }
        ForEach(this.filteredPlanEntries(), (entry: CultivateEntry) => {
          this.planEntryCard(entry)
        }, (entry: CultivateEntry) =>
          `plan_${entry.projectId}_${entry.id}_${entry.presentationRevision}_${this.vm.materialLabelVersion}_${this.vm.entryName(entry)}_t${this.vm.entryRotation(entry)}`)
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius($r('app.float.card_radius'))
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
    .border({ width: 1, color: $r('app.color.card_stroke') })
  }

  /** 计算结果材料汇总 */
  @Builder
  resultSection() {
    if (this.vm.result !== undefined && this.vm.result.overallConsume.length > 0) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          NavIcon({ name: 'Cultivation', iconSize: 20 })
          Text('所需材料汇总')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text(`${this.vm.selectedCount} 个角色`)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        ForEach(this.vm.result.overallConsume, (item: CalItem) => {
          this.materialRow(item)
        }, (item: CalItem) => `cal_item_${item.id}_${item.num}_${item.name}`)
      }
      .width('100%')
      .padding(14)
      .borderRadius($r('app.float.card_radius'))
      .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
      .border({ width: 1, color: $r('app.color.card_stroke') })
    }
  }

  /** 宽屏左栏：养成计划（项目/树脂统计/条目） */
  @Builder
  planColumn() {
    Column({ space: 10 }) {
      this.planSection()
    }
    .width('100%')
  }

  /** The candidate list scrolls independently and hands off at its edges to the outer plan. */
  @Builder
  computeColumn() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text($r('app.string.cultivate_candidates'))
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(`${this.targetCount} / ${this.vm.targets.length}`)
          .fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      Text(this.isLoggedIn && this.currentUid.length > 0 ?
        $r('app.string.cultivate_live_hint') : $r('app.string.cultivate_offline_hint'))
        .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      Search({ value: this.targetQuery, placeholder: this.isLoggedIn && this.currentUid.length > 0 ?
        $r('app.string.cultivate_search') : $r('app.string.cultivate_search_offline') })
        .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
        .id('cultivation-candidates')
        .onFocus((): void => { this.planFieldFocused = false; })
        .onBlur((): void => { this.composingSearch = false; })
        .onKeyPreIme((event: KeyEvent): boolean => this.escapeSearch(false, event))
        .onChange((value: string, preview?: PreviewText): void => this.changeSearch(false, value, preview))
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        Row({ space: 2 }) {
          Checkbox({ name: 'selected-candidates' }).select(this.selectedOnly)
            .accessibilityText($r('app.string.cultivate_selected_only'))
            .onChange((selected: boolean): void => { this.selectedOnly = selected; this.refreshTargetRows(); })
          Text($r('app.string.cultivate_selected_only')).fontSize(13).fontColor($r('app.color.text_primary'))
            .hoverEffect(HoverEffect.Highlight).constraintSize({ minHeight: 40 })
            .onClick((): void => { this.selectedOnly = !this.selectedOnly; this.refreshTargetRows(); })
        }.margin({ right: 12 })
        if (this.isLoggedIn && this.currentUid.length > 0) {
          Row({ space: 2 }) {
            Checkbox({ name: 'candidate-weapons' }).select(this.includeWeapons)
              .accessibilityText($r('app.string.cultivate_include_weapon'))
              .onChange((selected: boolean): void => { this.includeWeapons = selected; })
            Text($r('app.string.cultivate_include_weapon')).fontSize(13).fontColor($r('app.color.text_primary'))
              .hoverEffect(HoverEffect.Highlight).constraintSize({ minHeight: 40 })
              .onClick((): void => { this.includeWeapons = !this.includeWeapons; })
          }
        }
      }.width('100%')
      Button($r('app.string.cultivate_review', this.vm.selectedCount), { type: ButtonType.Normal })
        .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true))
        .constraintSize({ minHeight: 44 }).width('100%')
        .enabled(this.vm.selectedCount > 0 && !this.vm.loading && !this.vm.planLoading && !this.draftVm.busy)
        .onClick(() => this.editSelected())
      if (this.vm.selectionSaveFailed) {
        Text($r('app.string.cultivate_save_error')).fontSize(12).fontColor($r('app.color.danger_text'))
      }
      if (this.vm.loading) {
        Text($r('app.string.cultivate_refreshing')).fontSize(12).fontColor($r('app.color.text_secondary'))
      } else if (this.vm.targets.length === 0) {
        Text($r('app.string.cultivate_empty')).fontSize(12).fontColor($r('app.color.text_secondary'))
      } else if (this.targetCount === 0) {
        Text(this.selectedOnly && this.vm.selectedCount === 0 ?
          $r('app.string.cultivate_no_selection') : $r('app.string.cultivate_no_match'))
          .fontSize(13).fontColor($r('app.color.text_secondary'))
        Button($r('app.string.cultivate_reset'), { type: ButtonType.Normal })
          .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel))
          .height(44).onClick((): void => {
            this.targetQuery = ''; this.selectedOnly = false; this.refreshTargetRows();
          })
      }
      if (this.targetCount > 0) {
        List({ space: 6 }) {
          LazyForEach(this.targetSource, (target: CultivateTarget) => {
            ListItem() { this.targetRow(target) }
          }, (target: CultivateTarget): string =>
            `${target.roster}:${target.avatarId}:${target.selected}:${target.name}:${target.icon}:${target.weaponName}:${target.weaponIcon}`)
        }
        .width('100%').constraintSize({ maxHeight: this.targetViewport })
        .enabled(!this.vm.loading).cachedCount(2)
        .scrollBar(BarState.Auto)
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }.width('100%').padding(14).borderRadius(12)
    .attributeModifier(new CardSurfaceModifier(this.surfaceMode, this.surfaceLevel))
  }

  build() {
    Stack() {
      PageBackdrop({ embedMode: this.embedMode })
      Column() {
      this.header()
      if (this.vm.loading && this.vm.targets.length === 0 && this.vm.projects.length === 0) {
        Column({ space: 10 }) {
          LoadingProgress()
            .width(36)
            .height(36)
            .color($r('app.color.app_primary'))
          Text($r('app.string.ui_common_loading'))
            .fontSize(13)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding({ top: 80, bottom: 80 })
      } else {
        Scroll() {
          if (this.isWide) {
            // 宽屏双栏：左计划 / 右计算（内容区宽 >=840，对齐页面断点规范）
            Row({ space: 10 }) {
              Column() {
                this.planColumn()
              }
              .layoutWeight(1)

              Column() {
                this.computeColumn()
              }
              .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          } else {
            Column({ space: 10 }) {
              this.planColumn()
              this.computeColumn()
            }
            .width('100%')
          }
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .padding({ left: 16, right: 16, bottom: 16 })
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showDraft, this.draftSheet(), { height: '90%', showClose: true, dragBar: true,
      onDisappear: (): void => { this.draftVm.cancel(); }, backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM, width: this.isWide ? 680 : undefined,
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
    .backgroundColor(Color.Transparent)
    .onKeyEvent((event: KeyEvent): void => this.onPlanKey(event))
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width: number = Number(newValue.width);
      if (Number.isFinite(width) && width > 0) { this.isWide = width >= 840; }
      const height: number = Number(newValue.height);
      if (Number.isFinite(height) && height > 0) {
        this.targetViewport = Math.max(180, Math.min(640, Math.floor(height * 0.62)));
      }
    })
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showRepair, this.repairSheet(), {
      preferType: this.isWide ? SheetType.CENTER : SheetType.BOTTOM,
      width: this.isWide ? 580 : undefined, height: '82%', showClose: true, dragBar: true,
      title: { title: $r('app.string.cultivate_repair_title') },
      onWillDismiss: (action: DismissSheetAction): void => {
        if (this.showRepair) { this.applyRepair = false; this.showRepair = false; }
        action.dismiss();
      },
      onDisappear: (): void => { if (!this.showRepair) { this.finishRepair(); } },
      backgroundColor: UiSurface.overlayTint(this.surfaceMode, this.surfaceLevel),
      blurStyle: UiSurface.overlayBlur(this.surfaceMode, this.surfaceLevel),
      systemMaterial: UiSurface.dialogMaterial(this.surfaceMode, this.surfaceLevel) })
  }
}

@Entry
@Component
struct CultivationPageRoute {
  @State private routeVisible: boolean = true;

  onPageShow(): void { this.routeVisible = true; }
  onPageHide(): void { this.routeVisible = false; }

  build() {
    Stack() {
      CultivationPage({ routeVisible: this.routeVisible })
    }.width('100%').height('100%')
  }
}
