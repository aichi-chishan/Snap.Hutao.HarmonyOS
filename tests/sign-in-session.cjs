// Run the page events, observed VM and ChallengeSession together. No live sign-in requests.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const flush = () => new Promise(resolve => setImmediate(resolve));
const A = '100000001', B = '100000002';

function load(name, deps = {}) {
  let source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
  if (name === 'pages/SignInPage') {
    source = source.slice(0, source.indexOf('  @Builder')).replace('struct SignInPage', 'export class SignInPage') + '}';
  }
  const code = ts.transpileModule(source, { reportDiagnostics: true, compilerOptions: {
    target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
  } });
  assert.equal(code.diagnostics.length, 0, name);
  const exports = {};
  vm.runInNewContext(code.outputText, {
    exports, require(id) {
      const key = path.basename(id);
      assert.ok(deps[key], `unexpected dependency ${id}`);
      return deps[key];
    },
    Entry: x => x, Component: x => x, Observed: x => x, Prop() {}, State() {},
    StorageProp: () => () => {}, Watch: () => () => {}, $r: key => key,
  });
  return exports;
}

const Constants = load('common/Constants');
const SignInInfo = load('model/SignInInfo');
const ApiResponse = load('model/ApiResponse', { Constants });
const response = (data, retcode = 0) => ApiResponse.ApiResponse.fromJson(JSON.stringify({ data, retcode }));

function fixture(client) {
  const listeners = new Set(), calls = [], dialogs = [], toasts = [], routes = [];
  const state = { uid: A, revision: 1, pending: false, user: {
    roles: [A, B].map(gameUid => ({ gameUid, region: 'cn_gf01' })),
    hasCookie: () => true, cookieToken: 'fixture', ltoken: 'fixture', gameRecordCookie: () => 'fixture',
  } };
  const users = {
    getCurrentUser: () => state.user, sessionRevision: () => state.revision,
    isSessionTransitionPending: () => state.pending,
    addSessionRevisionListener(fn) { listeners.add(fn); return () => listeners.delete(fn); },
  };
  const UserService = { UserService: {
    getInstance: () => users, isCookieAuthError: resp => resp.isAuthExpired(),
    retryWithRefreshedCookie: async (_, retry) => { calls.push(['refresh']); return retry(); },
  } };
  const ChallengeSession = load('service/ChallengeSession', { Constants, UserService,
    PreferencesStore: { PreferencesStore: { getCurrentUid: () => state.uid } } });
  const SignInService = load('service/SignInService', { Constants, UserService, ChallengeSession, SignInInfo,
    ApiResponse, HoyolabClient: { HoyolabClient: client }, RiskUiHelper: {}, RiskVerifier: {}, RiskVerifyService: {},
    Logger: { Logger: { info() {}, warn() {} } } });
  const service = SignInService.SignInService.getInstance();
  const quote = () => Object.assign(new SignInService.ResignInfo(), {
    missedDays: 1, limitCount: 3, usedCount: 1, coinCount: 200, coinCost: 50,
  });
  const result = () => Object.assign(new SignInService.SignInResult(), { ok: true, message: '成功', rewardText: '获得奖励' });
  if (!client) {
    service.fetchInfo = async uid => { calls.push(['info', uid]); return Object.assign(new SignInInfo.SignInInfo(), { uid }); };
    service.fetchResignInfo = async uid => { calls.push(['quote', uid]); return quote(); };
    service.sign = async uid => { calls.push(['sign', uid]); return result(); };
    service.resign = async uid => { calls.push(['resign', uid]); return result(); };
  }
  const SignInViewModel = load('viewmodel/SignInViewModel', { SignInService, UserService, ChallengeSession, SignInInfo });
  const { SignInPage } = load('pages/SignInPage', { SignInViewModel, UiSurface: { UiSurface: { dialogMaterial() {} } } });
  const page = new SignInPage();
  page.isLoggedIn = true;
  page.currentUid = A;
  page.getUIContext = () => ({
    getPromptAction: () => ({
      showDialog(options) {
        const dialog = Promise.withResolvers();
        dialogs.push({ options, ...dialog });
        return dialog.promise;
      },
      showToast: options => toasts.push(options.message),
    }),
    getRouter: () => ({ pushUrl: async options => { routes.push(options.url); } }),
  });
  function change(uid, pending = false) {
    state.pending = pending;
    page.currentUid = state.uid = uid;
    page.isLoggedIn = !!uid;
    state.revision++;
    for (const notify of listeners) notify(state.revision);
  }
  return { page, model: page.vm, service, change, calls, dialogs, toasts, routes, listeners, quote, result };
}

test('a superseded load cannot publish, start a quota request or stop the current spinner', async () => {
  const { page, model, service, change, calls } = fixture();
  const old = Promise.withResolvers(), next = Promise.withResolvers();
  service.fetchInfo = uid => uid === A ? old.promise : next.promise;
  page.aboutToAppear();
  change(A, true);
  assert.equal(model.currentSession(), undefined);
  change(B);
  old.resolve({ uid: A });
  await flush();
  assert.equal(model.loading, true);
  assert.equal(model.info, undefined);
  assert.deepEqual(calls, []);
  next.resolve({ uid: B, message: '' });
  await flush();
  assert.equal(model.info.uid, B);
  assert.deepEqual(calls, [['quote', B]]);
  change('');
  assert.equal(model.info, undefined);
  assert.equal(model.resign, undefined);
});

test('a delayed quota error cannot replace a later refresh for the same UID', async () => {
  const { page, model, service, quote } = fixture();
  const old = Promise.withResolvers();
  service.fetchResignInfo = () => old.promise;
  page.aboutToAppear();
  await flush();
  service.fetchResignInfo = async () => quote();
  page.onOfficialSignInClosed();
  await flush();
  old.reject(Error('stale'));
  await flush();
  assert.equal(model.canResign(), true);
  assert.equal(model.message, '');
});

test('hidden page ignores old results and reloads once when shown again', async () => {
  const { page, model, calls, service, toasts, routes, listeners } = fixture();
  const old = Promise.withResolvers();
  service.sign = () => old.promise;
  page.aboutToAppear();
  page.onPageShow();
  await flush();
  assert.equal(listeners.size, 1);
  const pending = page.signOnce();
  page.onPageHide();
  assert.equal(listeners.size, 0);
  page.onOfficialSignInClosed();
  page.onPageShow();
  await flush();
  old.reject(Error('hidden'));
  await pending;
  assert.deepEqual(calls, [['info', A], ['quote', A], ['info', A], ['quote', A]]);
  assert.equal(model.canSign(), true);
  assert.deepEqual(toasts, []);
  assert.deepEqual(routes, []);
  page.onPageHide();
  page.aboutToDisappear();
  assert.equal(listeners.size, 0);
});

test('a current sign-in failure still opens the official page when the toast is unavailable', async () => {
  const { page, service, routes } = fixture();
  const context = page.getUIContext();
  context.getPromptAction = () => ({ showToast() { throw Error('no toast window'); } });
  page.getUIContext = () => context;
  service.sign = async () => { throw Error('sign failed'); };
  page.aboutToAppear();
  await flush();
  await page.signOnce();
  assert.deepEqual(routes, ['pages/OfficialWebPage']);
});

test('confirmation is bound to the original role, revision, quote and page lifetime', async () => {
  const { page, model, dialogs, change, calls, toasts, listeners } = fixture();
  page.aboutToAppear();
  await flush();
  for (const invalidate of [() => change(B), () => { change(A); change(B); },
    () => page.onOfficialSignInClosed(), () => page.aboutToDisappear()]) {
    const review = page.confirmResign();
    const dialog = dialogs.at(-1);
    assert.ok(dialog.options.message.includes(page.currentUid));
    assert.match(dialog.options.message, /50 米游币/);
    invalidate();
    await flush();
    dialog.resolve({ index: 1 });
    await review;
  }
  assert.equal(listeners.size, 0);
  assert.equal(model.currentSession(), undefined);
  assert.ok(!calls.some(([kind]) => kind === 'resign'));
  assert.deepEqual(toasts, []);
});

test('cancel, repeated approval and competing sign-in cannot spend twice', async () => {
  const { page, model, service, dialogs, toasts, calls, result } = fixture();
  page.aboutToAppear();
  await flush();
  const cancel = page.confirmResign();
  dialogs[0].resolve({ index: 0 });
  await cancel;
  const pending = Promise.withResolvers();
  service.resign = uid => { calls.push(['resign', uid]); return pending.promise; };
  const first = page.confirmResign(), second = page.confirmResign();
  dialogs[1].resolve({ index: 1 });
  await flush();
  assert.equal(model.resigning, true);
  await page.signOnce();
  pending.resolve(result());
  await first;
  dialogs[2].resolve({ index: 1 });
  await second;
  assert.deepEqual(calls, [['info', A], ['quote', A], ['resign', A], ['info', A], ['quote', A]]);
  assert.deepEqual(toasts, ['成功，获得奖励']);
});

test('late sign failure cannot refresh, navigate or unlock a new role’s sign-in', async () => {
  const { page, model, service, change, toasts, routes, calls, result } = fixture();
  const old = Promise.withResolvers(), next = Promise.withResolvers();
  service.sign = uid => uid === A ? old.promise : next.promise;
  page.aboutToAppear();
  await flush();
  const first = page.signOnce();
  change(B);
  await flush();
  const second = page.signOnce();
  old.reject(Error('old account'));
  await first;
  assert.equal(model.signing, true);
  assert.deepEqual(calls, [['info', A], ['quote', A], ['info', B], ['quote', B]]);
  assert.deepEqual(toasts, []);
  assert.deepEqual(routes, []);
  next.resolve(result());
  await second;
  assert.equal(model.signing, false);
  assert.deepEqual(toasts, ['成功，获得奖励']);
});

test('partial failure keeps sign-in available, refresh failure revokes the previous quote', async () => {
  const { page, model, service, quote } = fixture();
  service.fetchResignInfo = async () => { throw Error('quota'); };
  page.aboutToAppear();
  await flush();
  assert.equal(model.canSign(), true);
  assert.equal(model.canResign(), false);
  assert.match(model.message, /补签/);
  service.fetchResignInfo = async () => quote();
  await model.load(A);
  assert.equal(model.canResign(), true);
  service.fetchInfo = async () => { throw Error('offline'); };
  await page.signOnce();
  assert.equal(model.message, 'offline');
  assert.equal(model.loading, false);
  assert.equal(model.info, undefined);
  assert.equal(model.resign, undefined);
});

test('a stale home response cannot start the status request, even after switching back', async () => {
  const home = Promise.withResolvers();
  let requests = 0;
  const { service, change } = fixture({
    fetchSignHome: () => home.promise,
    fetchSignInfo: async () => { requests++; return response({ is_sign: true }); },
  });
  const pending = service.fetchInfo(A);
  await flush();
  change(B);
  change(A);
  home.resolve(response({ awards: [] }));
  await assert.rejects(pending, /已切换/);
  assert.equal(requests, 0);
});

test('stale sign and resign responses never trigger a credential refresh or retry', async () => {
  for (const action of ['sign', 'resign']) {
    const pending = Promise.withResolvers();
    const send = uid => { calls.push([action, uid]); return pending.promise; };
    const { service, change, calls } = fixture({ signIn: send, resignSign: send });
    const request = service[action](A);
    await flush();
    change(B);
    pending.resolve(response(undefined, Constants.RetCodes.COOKIE_EXPIRED));
    await assert.rejects(request, /已切换/);
    assert.deepEqual(calls, [[action, A]]);
  }
});

test('an unavailable reward list preserves status, an unknown status never enables sign-in', async () => {
  let status = response({ is_sign: true, total_sign_day: 9 });
  const { page, model, service } = fixture({
    fetchSignHome: async () => { throw Error('offline'); },
    fetchSignInfo: async () => status,
    fetchResignInfo: async () => response(undefined),
  });
  const info = await service.fetchInfo(A);
  assert.equal(info.signedToday, true);
  assert.equal(info.signedDays, 9);
  assert.match(info.message, /奖励/);
  status = response({ total_sign_day: 0 });
  page.aboutToAppear();
  await flush();
  assert.equal(model.canSign(), false);
  assert.equal(model.info, undefined);
  assert.match(model.message, /签到状态/);
});

test('only an explicit valid quote can enable a free or paid resign', async () => {
  const data = { sign_cnt_missed: 1, resign_cnt_monthly: 0, resign_limit_monthly: 3, coin_cnt: '50' };
  const { service } = fixture({ fetchResignInfo: async () => response(data) });
  for (const invalid of [undefined, null, '', false, -1, 0.5, 'abc', Number.MAX_SAFE_INTEGER + 1]) {
    data.coin_cost = invalid;
    await assert.rejects(service.fetchResignInfo(A), /补签信息/);
  }
  for (const cost of [0, '50', 51]) {
    data.coin_cost = cost;
    const quote = await service.fetchResignInfo(A);
    assert.equal(quote.coinCost, Number(cost));
    assert.equal(quote.canResign(), Number(cost) <= 50);
  }
});
