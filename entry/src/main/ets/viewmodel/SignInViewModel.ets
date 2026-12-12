/**
 * SignInViewModel.ets
 * 签到页状态容器。
 */
import { SignInService, SignInResult, ResignInfo } from '../service/SignInService';
import { ChallengeSession } from '../service/ChallengeSession';
import { UserService } from '../service/UserService';
import { SignInInfo } from '../model/SignInInfo';

@Observed
export class SignInViewModel {
  info: SignInInfo | undefined = undefined;
  loading: boolean = false;
  signing: boolean = false;
  /** 补签信息（随 info 一起刷新；失败为 undefined，补签卡不显示） */
  resign: ResignInfo | undefined = undefined;
  /** 补签执行中 */
  resigning: boolean = false;
  message: string = '';
  private unsubscribe: (() => void) | undefined = undefined;
  private owner: ChallengeSession | undefined = undefined;

  activate(reload: () => void): void {
    if (this.unsubscribe !== undefined) { return; }
    const users: UserService = UserService.getInstance();
    this.unsubscribe = users.addSessionRevisionListener((): void => {
      // 切换开始即撤销旧请求与补签确认。等用户、UID 和偏好全部提交后再读取。
      this.clear();
      if (!users.isSessionTransitionPending()) { reload(); }
    });
    reload();
  }

  dispose(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.clear();
  }

  private clear(): void {
    this.owner = undefined;
    this.info = undefined;
    this.resign = undefined;
    this.message = '';
    this.loading = false;
    this.signing = false;
    this.resigning = false;
  }

  // 每次加载捕获新实例，同一 UID 的旧请求也不能覆盖最新结果。
  owns(owner: ChallengeSession): boolean {
    return this.owner === owner && owner.isCurrent();
  }

  currentSession(): ChallengeSession | undefined {
    const owner: ChallengeSession | undefined = this.owner;
    return owner !== undefined && owner.isCurrent() ? owner : undefined;
  }

  async load(uid: string): Promise<void> {
    if (this.unsubscribe === undefined || this.signing || this.resigning) { return; }
    this.clear();
    if (uid.length === 0 || UserService.getInstance().isSessionTransitionPending()) { return; }
    const owner: ChallengeSession | undefined = ChallengeSession.capture(uid);
    if (owner === undefined) {
      this.message = '请先登录并选择国服角色';
      return;
    }
    this.owner = owner;
    await this.refresh(owner);
  }

  private async refresh(owner: ChallengeSession): Promise<void> {
    const service: SignInService = SignInService.getInstance();
    this.loading = true;
    this.resign = undefined;
    this.message = '';
    try {
      const info: SignInInfo = await service.fetchInfo(owner.uid);
      if (!this.owns(owner)) { return; }
      this.info = info;
      this.message = info.message;
      try {
        const resign: ResignInfo = await service.fetchResignInfo(owner.uid);
        if (this.owns(owner)) { this.resign = resign; }
      } catch (e) {
        if (this.owns(owner) && this.message.length === 0) { this.message = '补签信息加载失败'; }
      }
    } catch (e) {
      if (this.owns(owner)) {
        this.info = undefined;
        this.message = (e as Error).message || '签到信息加载失败';
      }
    } finally {
      if (this.owns(owner)) { this.loading = false; }
    }
  }

  canSign(): boolean {
    return !this.loading && !this.signing && !this.resigning && this.info !== undefined && !this.info.signedToday;
  }

  canResign(): boolean {
    return !this.loading && !this.signing && !this.resigning && this.resign !== undefined && this.resign.canResign();
  }

  async doSign(owner: ChallengeSession): Promise<SignInResult | undefined> {
    if (!this.owns(owner) || !this.canSign()) { return undefined; }
    return this.execute(owner, false);
  }

  async doResign(owner: ChallengeSession, confirmed: ResignInfo): Promise<SignInResult | undefined> {
    // 同一会话刷新后，弹窗中的消耗和剩余次数也可能已经失效。
    if (!this.owns(owner) || this.resign !== confirmed || !this.canResign()) { return undefined; }
    return this.execute(owner, true);
  }

  private async execute(owner: ChallengeSession, resign: boolean): Promise<SignInResult | undefined> {
    this.signing = !resign;
    this.resigning = resign;
    const service: SignInService = SignInService.getInstance();
    try {
      let result: SignInResult = new SignInResult();
      try {
        result = resign ? await service.resign(owner.uid) : await service.sign(owner.uid);
      } catch (e) {
        result.message = (e as Error).message || (resign ? '补签失败' : '签到失败');
      }
      if (!this.owns(owner)) { return undefined; }
      await this.refresh(owner);
      return this.owns(owner) ? result : undefined;
    } finally {
      if (this.owns(owner)) {
        this.signing = false;
        this.resigning = false;
      }
    }
  }
}
