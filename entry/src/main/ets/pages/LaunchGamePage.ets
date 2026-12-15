import { UiSurface, AppButtonModifier, FieldSurfaceModifier } from '../common/UiSurface';
import { GameLauncherService, GamePackage, GameLaunchResult } from '../service/GameLauncherService';
import { PageHeader } from '../components/PageHeader';
import { RegionUtil } from '../common/Constants';

/** In-app display hint only. This is never a part of the saved package, URI or launch request. */
export class NoteLaunchParams {
  noteUid: string;
  constructor(uid: string) { this.noteUid = uid; }
}

@Component
export struct LaunchGamePage {
  @StorageProp('materialMode') surfaceMode: number = 0;
  @StorageProp('materialLevel') surfaceLevel: number = -1;
  @Prop embedMode: boolean = false;
  @Prop @Watch('clearHint') sourceNoteUid: string = '';
  @StorageProp('currentUserId') @Watch('clearHint') viewerId: number = 0;
  @StorageProp('currentUid') @Watch('clearHint') viewerUid: string = '';
  @State noteHint: string = '';
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @State gameName: string = '原神';
  @State bundleName: string = '';
  @State abilityName: string = '';
  @State launchUri: string = '';
  @State message: string = '';
  @State launching: boolean = false;
  private active: boolean = false;
  private generation: number = 0;
  private launchPending: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.generation++;
    this.launching = this.launchPending;
    this.loadHint();
    this.loadTarget();
  }

  aboutToDisappear(): void { this.active = false; this.generation++; }

  private clearHint(): void { this.noteHint = ''; }

  private loadHint(): void {
    let uid: string = this.sourceNoteUid;
    if (!this.embedMode) {
      try {
        const params: NoteLaunchParams | undefined = this.getUIContext().getRouter().getParams() as NoteLaunchParams | undefined;
        uid = params?.noteUid ?? '';
      } catch (_) { uid = ''; }
    }
    this.noteHint = this.viewerId > 0 && typeof uid === 'string' && RegionUtil.isCnUid(uid) ? uid : '';
  }

  private loadTarget(): void {
    const target: GamePackage = GameLauncherService.getTarget();
    this.gameName = target.displayName;
    this.bundleName = target.packageName;
    this.abilityName = target.abilityName;
    this.launchUri = target.uri;
    this.message = GameLauncherService.targetStatus(target);
  }

  private save(): boolean {
    if (this.launchPending) { return false; }
    const target: GamePackage = new GamePackage();
    target.displayName = this.gameName;
    target.packageName = this.bundleName;
    target.abilityName = this.abilityName;
    target.uri = this.launchUri;
    const error: string = GameLauncherService.saveTarget(target);
    this.message = error.length > 0 ? error : GameLauncherService.targetStatus(target);
    return error.length === 0;
  }

  private async launch(): Promise<void> {
    if (!this.active || this.launchPending || !this.save()) {
      return;
    }
    const generation: number = this.generation;
    this.launchPending = true;
    this.launching = true;
    try {
      const result: GameLaunchResult = await GameLauncherService.launch();
      if (this.active && generation === this.generation) { this.message = result.message; }
    } catch (_) {
      if (this.active && generation === this.generation) { this.message = '无法发送启动请求，请稍后重试'; }
    } finally {
      this.launchPending = false;
      if (this.active) { this.launching = false; }
    }
  }

  private clear(): void {
    if (this.launchPending) { return; }
    GameLauncherService.clearTarget();
    this.loadTarget();
  }

  build() {
    Column() {
      PageHeader({ title: $r('app.string.ui_nav_launch'), embedMode: this.embedMode, topAvoidVp: this.topAvoidVp })
      Scroll() {
        Column({ space: 16 }) {
          Text('配置游戏入口')
            .fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          if (this.noteHint.length > 0) {
            Text(`来自便笺 · UID ${this.noteHint}。请在游戏内核对角色，启动时不会自动切号。`)
              .fontSize(14).fontColor($r('app.color.app_primary_text')).width('100%')
          }
          Text('填写游戏提供的公开启动链接，或已确认的 HarmonyOS 应用入口。配置后可从主页一键启动。')
            .fontSize(14).fontColor($r('app.color.text_secondary'))
          TextInput({ text: this.gameName, placeholder: '游戏名称' })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
            .maxLength(80).enabled(!this.launching)
            .onChange((value: string) => { this.gameName = value; })
          TextInput({ text: this.launchUri, placeholder: '公开启动链接（优先使用）' })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
            .maxLength(2048).enabled(!this.launching)
            .onChange((value: string) => { this.launchUri = value; })
          Text('没有启动链接时，填写应用提供的 Bundle 与 Ability 名称。')
            .fontSize(13).fontColor($r('app.color.text_secondary'))
          TextInput({ text: this.bundleName, placeholder: 'HarmonyOS Bundle 名称' })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
            .maxLength(255).enabled(!this.launching)
            .onChange((value: string) => { this.bundleName = value; })
          TextInput({ text: this.abilityName, placeholder: '公开 Ability 名称' })
            .attributeModifier(new FieldSurfaceModifier(this.surfaceMode, this.surfaceLevel))
            .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_hint'))
            .maxLength(255).enabled(!this.launching)
            .onChange((value: string) => { this.abilityName = value; })
          Row({ space: 12 }) {
            Button($r('app.string.ui_action_save'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).constraintSize({ minHeight: 44 })
              .enabled(!this.launching).onClick(() => { this.save(); })
            Button(this.launching ? $r('app.string.ui_common_loading') : $r('app.string.ui_nav_launch'), { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel, true)).constraintSize({ minHeight: 44 })
              .enabled(!this.launching).onClick(() => { this.launch(); })
            Button('清除', { type: ButtonType.Normal })
              .attributeModifier(new AppButtonModifier(this.surfaceMode, this.surfaceLevel)).constraintSize({ minHeight: 44 })
              .enabled(!this.launching).onClick(() => { this.clear(); })
          }
          Text(this.message).fontSize(14).fontColor($r('app.color.text_secondary'))
          Text('游戏安装、更新和游戏内账号切换由游戏或应用市场管理。')
            .fontSize(13).fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start).width('100%').padding(20)
      }.layoutWeight(1).width('100%')
        .fadingEdge(true, UiSurface.scrollEdge(false, this.surfaceMode, this.surfaceLevel))
    }
    .width('100%').height('100%')
    .backgroundColor(this.embedMode ? Color.Transparent : $r('app.color.page_background'))
  }
}

@Entry
@Component
struct LaunchGamePageRoute {
  build() {
    Stack() {
      LaunchGamePage()
    }.width('100%').height('100%')
  }
}
