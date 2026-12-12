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
    source = source.slice(0, source.indexOf('  @Builder')).replace('export struct', 'export class') + '}';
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

function fixture() {
  const listeners = new Set(), calls = [], dialogs = [], toasts = [], routes = [];
  const state = { uid: A, revision: 1, pending: false, user: {
    roles: [A, B].map(gameUid => ({ gameUid, region: 'cn_gf01' })),
  } };
  const users = {
    getCurrentUser: () => state.user, sessionRevision: () => state.revision,
    isSessionTransitionPending: () => state.pending,
    addSessionRevisionListener(fn) { listeners.add(fn); return () => listeners.delete(fn); },
  };
  const UserService = { UserService: { getInstance: () => users } };
  const ChallengeSession = load('service/ChallengeSession', { Constants, UserService,
    PreferencesStore: { PreferencesStore: { getCurrentUid: () => state.uid } } });
  const SignInService = load('service/SignInService', { Constants, UserService, ChallengeSession, SignInInfo,
    ApiResponse: {}, HoyolabClient: {}, RiskUiHelper: {}, RiskVerifier: {}, RiskVerifyService: {}, Logger: {} });
  const service = SignInService.SignInService.getInstance();
  const quote = () => Object.assign(new SignInService.ResignInfo(), {
    missedDays: 1, limitCount: 3, usedCount: 1, coinCount: 200, coinCost: 50,
  });
  const result = () => Object.assign(new SignInService.SignInResult(), { ok: true, message: '成功', rewardText: '获得奖励' });
  service.fetchInfo = async uid => { calls.push(['info', uid]); return Object.assign(new SignInInfo.SignInInfo(), { uid }); };
  service.fetchResignInfo = async uid => { calls.push(['quote', uid]); return quote(); };
  service.sign = async uid => { calls.push(['sign', uid]); return result(); };
  service.resign = async uid => { calls.push(['resign', uid]); return result(); };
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
  const { page, model, service } = fixture();
  service.fetchResignInfo = async () => { throw Error('quota'); };
  page.aboutToAppear();
  await flush();
  assert.equal(model.canSign(), true);
  assert.equal(model.canResign(), false);
  assert.match(model.message, /补签/);
  service.fetchInfo = async () => { throw Error('offline'); };
  await page.signOnce();
  assert.equal(model.message, 'offline');
  assert.equal(model.loading, false);
  assert.equal(model.info, undefined);
  assert.equal(model.resign, undefined);
});
