import { ChallengeEnemyService, ChallengeEnemyVisual } from '../service/ChallengeEnemyService';
import { InlineMetaIcon, MetaIconFrame, MetaIconSource } from './MetaIcon';
import { NavIcon } from './NavIcon';

/** Shared by theater rounds and boss headers. Only visible enemies need the local catalog. */
@Reusable
@Component
export struct ChallengeEnemyPortrait {
  @Prop @Watch('resetEnemy') recordedName: string = '';
  @Prop @Watch('resetEnemy') recordedIcon: string = '';
  @Prop fallbackName: string = '';
  @Prop @Watch('resetEnemy') monsterId: number = 0;
  @Prop monsterLevel: number = 0;
  @Prop @Watch('resetEnemy') boss: boolean = false;
  @Prop @Watch('syncEnemy') routeVisible: boolean = true;
  @StorageProp('appForeground') @Watch('syncEnemy') foreground: boolean = true;
  @StorageProp('helpLocaleVersion') @Watch('resetEnemy') localeVersion: number = 0;
  @State private visual: ChallengeEnemyVisual | undefined = undefined;
  @State private frames: MetaIconFrame[] = [];
  private source: MetaIconSource = new MetaIconSource((frames: MetaIconFrame[]): void => { this.frames = frames; }, true);
  private attached: boolean = false;
  private visible: boolean = false;
  private request: number = 0;

  aboutToAppear(): void { this.attached = true; this.resetEnemy(); }
  aboutToDisappear(): void { this.detach(); }
  aboutToRecycle(): void { this.detach(); }

  private detach(): void {
    this.attached = false;
    this.visible = false;
    this.source.detach();
    this.request++;
  }

  aboutToReuse(params: Record<string, ESObject>): void {
    this.detach();
    this.recordedName = (params['recordedName'] as string) ?? '';
    this.recordedIcon = (params['recordedIcon'] as string) ?? '';
    this.fallbackName = (params['fallbackName'] as string) ?? '';
    this.monsterId = (params['monsterId'] as number) ?? 0;
    this.monsterLevel = (params['monsterLevel'] as number) ?? 0;
    this.boss = params['boss'] === true;
    this.routeVisible = params['routeVisible'] !== false;
    this.attached = true;
    this.resetEnemy();
  }

  private resetEnemy(): void {
    this.source.detach();
    if (this.frames.length) { this.frames = []; }
    this.visual = undefined;
    this.syncEnemy();
  }

  private setVisible(shown: boolean): void {
    if (!this.attached || this.visible === shown) { return; }
    this.visible = shown;
    this.syncEnemy();
  }

  private syncEnemy(): void {
    const token: number = ++this.request;
    if (!this.attached || !this.visible || !this.foreground || !this.routeVisible || this.visual !== undefined) { return; }
    const name: string = this.recordedName;
    const icon: string = this.recordedIcon;
    const version: number = this.localeVersion;
    const id: number = this.monsterId;
    const boss: boolean = this.boss;
    ChallengeEnemyService.resolve(name, icon, version, id, boss).then((visual: ChallengeEnemyVisual): void => {
      if (this.attached && this.visible && this.foreground && this.routeVisible && token === this.request &&
        name === this.recordedName && icon === this.recordedIcon && version === this.localeVersion &&
        id === this.monsterId && boss === this.boss) {
        this.visual = visual;
        if (visual.icon) { this.source.attach('MonsterIcon', visual.icon, this.boss ? 64 : 32, false, false); }
      }
    }).catch((): void => { /* Keep the full recorded name. A later appearance may retry. */ });
  }

  private displayName(): ResourceStr {
    return this.visual?.name || this.recordedName || this.fallbackName || $r('app.string.challenge_enemy_unknown');
  }

  build() {
    Row({ space: 8 }) {
      if (this.visual?.icon) {
        InlineMetaIcon({ frames: this.frames, source: this.source, size: this.boss ? 64 : 32, passive: true })
      } else {
        Image(NavIcon.resolve(this.boss ? 'HardChallenge' : 'WikiMonster'))
          .width(this.boss ? 44 : 28).height(this.boss ? 44 : 28).objectFit(ImageFit.Contain)
          .draggable(false).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      }
      Column({ space: 3 }) {
        Text(this.displayName()).fontSize(this.boss ? 14 : 12).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_WORD)
        if (this.monsterLevel > 0) {
          Text(`Lv. ${this.monsterLevel}`).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').constraintSize({ minHeight: this.boss ? 66 : 44 })
      .onVisibleAreaChange([0], (shown: boolean): void => this.setVisible(shown))
  }
}
