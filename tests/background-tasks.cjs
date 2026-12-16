// Production ArkTS + OS/network mocks and a real SQLite operational database. No device/account/network use.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { DatabaseSync } = require('node:sqlite');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
let now = Date.UTC(2026, 9, 5, 10);
class Clock extends Date { static now() { return now; } }
const db = new DatabaseSync(':memory:');
let opened = 0, selected = 1, selectedUid = '100000001', autoSign = true, interval = 10, supported = true;
let revision = 0, transitionPending = false;
let journal = '';
let failInit = false;
let registrationError = false, getCount = 0, postCount = 0, refreshCount = 0, uiCalls = 0;
let infoResponse, signResponse, fetchHook, noteHook, renewHook, noteVerification;
let silentSolved, silentChallenge, signPosts = [], signQueue = [], silentChallengeInput;
let webhookUrl = '', allowNotifications = false;
const budgetTimers = new Map();
const dailySignTimers = new Map(), signGets = [];
let dailySignTimerId = 0;
const tasks = new Map(), starts = [], stops = [], appStorage = new Map(), users = new Map(), cache = new Map();
const trackedByUser = new Map(), noteGets = [], webhookCalls = [], notificationCalls = [];
const noteRequests = [], trackedNoteRecords = new Map(), thresholdWrites = [];
let keepTrackedNoteRecords = false;
const renewals = [];
function resultSet(rows) {
  let index = -1;
  return { goToFirstRow() { index = 0; return rows.length > 0; }, goToNextRow() { return ++index < rows.length; },
    getColumnIndex(name) { return name; }, getString(name) { return String(rows[index][name] ?? ''); },
    getLong(name) { return Number(rows[index][name] ?? 0); }, close() {} };
}
const store = {
  get version() { return db.prepare('PRAGMA user_version').get().user_version; },
  set version(v) { db.exec('PRAGMA user_version=' + v); },
  async executeSql(sql, binds = []) { db.prepare(sql).run(...binds); },
  async querySql(sql, binds = []) { return resultSet(db.prepare(sql).all(...binds)); },
  async createTransaction() {
    db.exec('BEGIN IMMEDIATE');
    return { execute: async (sql, args) => { if (failInit) throw new Error('fixture init failure'); return store.executeSql(sql, args); }, querySql: store.querySql, async commit() { db.exec('COMMIT'); },
      async rollback() { db.exec('ROLLBACK'); } };
  },
};
const userService = { getCurrentUser: () => users.get(selected), sessionRevision: () => revision, isSessionTransitionPending: () => transitionPending,
  completeTokenChainPublic() { uiCalls++; throw new Error('No interactive credential refresh'); },
  async refreshCookieTokenForced(user, active) {
    renewals.push(user.id);
    if (renewHook) await renewHook(user);
    if (!await active()) return false;
    user.cookieToken = 'renewed-fixture';
    return true;
  },
};
const repos = { UserRepo: {
  getCurrentUser: async () => users.get(selected), getUserById: async id => users.get(id),
  getAllUsers: async () => [...users.values()],
  getSelectedUserId: async () => selected,
  getCardRoles: async ids => [...new Set(ids)].flatMap(id => users.get(id)?.isOversea ? [] :
    (users.get(id)?.roles ?? []).map(role => ({ ...role, userId:id, isDefault:role.gameUid===selectedUid }))),
  getDefaultRole: async id => users.get(id)?.roles.find(role => role.gameUid === selectedUid),
} };
const scheduler = {
  NetworkType: { NETWORK_TYPE_ANY: 0 },
  async obtainAllWorks() { return [...tasks.values()]; },
  startWork(work) { if (registrationError) throw new Error('OS rejected');
    if (work.isRepeat && work.repeatCycleTime < 7200000) throw new Error('invalid repeat cycle');
    if (tasks.has(work.workId)) throw new Error('duplicate task');
    tasks.set(work.workId, work); starts.push(work); },
  stopWork(work, cancel) { stops.push({ work, cancel }); if (cancel) tasks.delete(work.workId); },
};
const mocks = new Map([
  ['@kit.ArkData', { relationalStore: { getRdbStore: async () => { opened++; return store; }, SecurityLevel: { S1: 1 }, TransactionType: { IMMEDIATE: 1 } } }],
  ['@kit.AbilityKit', {}], ['@kit.BackgroundTasksKit', { workScheduler: scheduler, WorkSchedulerExtensionAbility: class {} }],
  ['common/AppContext', { AppContextProvider: { init() {}, getAppContext: () => ({}), getFilesDir: () => '/fixture/private' } }],
  ['common/Logger', { Logger: { info() {}, warn() {}, error() {} } }],
  ['data/db/RelationalStoreHelper', { RelationalStoreHelper: { init: async () => {} } }],
  ['data/prefs/PreferencesStore', { PreferencesStore: { KEY_DAILY_CARD_OPTIONS:'widget.options.v1',
    init: async () => {}, getCurrentUid: () => selectedUid, getCurrentUserId: () => selected,
    getAutoSignInEnabled: () => autoSign, getBackupJournal: () => journal, getRefreshIntervalMinutes: () => interval,
    getTrackedUids: id => trackedByUser.get(id) ?? [], getString: (key, fallback) => key === 'dailynote.webhook_url' ? webhookUrl : fallback } }],
  ['data/repo/UserRepo', repos], ['service/UserService', { UserService: { getInstance: () => userService } }],
  ['data/network/HoyolabClient', { HoyolabClient: {
    fetchSignInfo: async uid => { getCount++; signGets.push(uid); if (fetchHook) await fetchHook(uid); return infoResponse; },
    signIn: async (uid, region, cookie, extra) => { postCount++; signPosts.push(extra ?? null); if (signQueue.length > 0) return signQueue.shift(); return signResponse; },
    fetchDailyNote: async (uid, region, cookie, headers) => {
      refreshCount++; noteGets.push(uid); noteRequests.push({ uid, cookie, headers:{...headers} });
      if (noteHook) await noteHook(uid, cookie);
      return infoResponse;
    },
  } }],
]);
function load(relative) {
  const name = relative.replace(/\.ets$/, '');
  if (mocks.has(name)) return mocks.get(name);
  if (cache.has(name)) return cache.get(name).exports;
  const file = path.join(root, name + '.ets');
  const output = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
    fileName: file.replace(/\.ets$/, '.ts'),
  });
  assert.equal(output.diagnostics.filter(d => d.category === ts.DiagnosticCategory.Error).length, 0, name);
  const module = { exports: {} }; cache.set(name, module);
  const requireMock = id => id.startsWith('.') ? load(path.posix.normalize(path.posix.join(path.posix.dirname(name), id))) :
    (mocks.get(id) || (() => { throw new Error('Unexpected dependency ' + id); })());
  const AppStorage = { get: key => appStorage.get(key), setOrCreate: (key, val) => appStorage.set(key, val) };
  vm.runInNewContext(`(function(require,module,exports){${output.outputText}\n})`, {
    Date: Clock, setTimeout: (callback, delay) => {
      if (name === 'service/AutoSignInService') {
        const id = ++dailySignTimerId;
        dailySignTimers.set(id, { callback, at: now + delay });
        return id;
      }
      const timer = setTimeout(callback, delay); if (delay === 80000) budgetTimers.set(timer, callback); return timer;
    }, clearTimeout: timer => {
      if (name === 'service/AutoSignInService') { dailySignTimers.delete(timer); return; }
      budgetTimers.delete(timer); clearTimeout(timer);
    }, AppStorage, Observed: value => value, canIUse: () => supported, console,
  })(requireMock, module, module.exports);
  return module.exports;
}
const { User } = load('model/User');
const { UserGameRole } = load('model/UserGameRole');
const { ApiResponse } = load('model/ApiResponse');
const { BackgroundTaskKind: K, BackgroundTaskPolicy: Policy, BackgroundTaskResult: Outcome } = load('model/BackgroundTask');
function response(code = 0, data = {}) { return ApiResponse.fromJson(JSON.stringify({ retcode: code, data })); }
function account(id, uid) {
  const u = new User(); u.id = id; u.aid = 'fixture-' + id; u.mid = 'fixture-mid-' + id;
  u.createdAt = id; u.accountId = 'fixture'; u.cookieToken = 'fixture';
  const role = new UserGameRole(); role.gameUid = uid; role.region = 'cn_gf01'; u.roles = [role]; return u;
}
users.set(1, account(1, selectedUid)); users.set(2, account(2, '100000002'));
// Load the actual noninteractive DailyNote method; mock unrelated foreground-only imports.
for (const [name, value] of [
  ['@kit.FormKit', { formProvider: {}, formBindingData: {}, formInfo: {} }],
  ['data/repo/DailyNoteRepo', { DailyNoteRepo: { get: async (id, uid) => trackedNoteRecords.get(`${id}:${uid}`),
    listTracked: async include => [...users.values()].filter(user=>!user.isOversea).flatMap(user=>
      user.roles.filter(role=>include(user.id,role.gameUid,role.region)).map(role=>({
        userId:user.id,uid:role.gameUid,region:role.region,nickname:role.nickname,level:role.level,
        record:trackedNoteRecords.get(`${user.id}:${role.gameUid}`)
      }))),
    upsert: async (id, uid, note, guard) => {
      if (guard !== undefined && !await guard()) return;
      persisted.push({ id, uid, note });
      if (keepTrackedNoteRecords) trackedNoteRecords.set(`${id}:${uid}`, {
        note, resinNotifyThreshold: 120, homeCoinNotifyThreshold: 1800, notifyFlags: 31,
      });
    },
    updateThresholds: async (id, uid, resin, home, flags) => {
      const record = trackedNoteRecords.get(`${id}:${uid}`);
      Object.assign(record, { resinNotifyThreshold: resin, homeCoinNotifyThreshold: home, notifyFlags: flags });
      thresholdWrites.push({ id, uid, resin, home });
    },
  } }],
  ['data/local/NotificationHelper', { NotificationHelper: {
    isEnabled: () => allowNotifications, publish: async (title, text, id) => { notificationCalls.push({ title, text, id }); },
  } }],
  ['@kit.ArkTS', { util: {} }],
  ['service/WikiMetaService', { WikiMetaService: { avatarOf: () => undefined, nameCardPicOf: () => '' } }],
  ['data/local/FormSnapshot', { FormSnapshot: {} }],
  ['data/network/DailyNoteWebhookClient', { DailyNoteWebhookClient: { send: async (...args) => { webhookCalls.push(args); } } }],
  ['data/network/RiskVerifier', { RiskVerifier: { tryResolveRisk() { uiCalls++;return noteVerification?.(); } } }],
  ['service/RiskVerifyService', { GeetestSilentInput: class {}, GeetestSolveResult: class { challenge=''; validate=''; }, RiskCheckInput: class {}, RiskVerifyService: { getInstance: () => ({ solveGtSilently: async input => silentSolved, checkRiskChallenge: async input => { silentChallengeInput = input; return silentChallenge; } }) } }],
  ['common/RiskUiHelper', { RiskUiHelper: { riskReplayHeaders: (challenge, validate) => validate ? { 'x-rpc-challenge': challenge, 'x-rpc-validate': validate, 'x-rpc-seccode': validate + '|jordan' } : { 'x-rpc-challenge': challenge } } }],
  ['common/HoyolabEndpoints', { HoyolabEndpoints: { signUrl: (path, region) => 'https://api-takumi.mihoyo.com/event/luna/' + path, gameRecordUrl: (path, region) => 'https://api-takumi-record.mihoyo.com/game_record/app/genshin/api/' + path, isOverseaRegion: region => String(region).startsWith('os_') } }],
  ['service/DailyNoteReminderService', { DailyNoteReminderService: { sync: async () => {} } }],
  ['service/LocalizedGameDataService', { LocalizedGameDataService: { current: () => 'zh-Hans', readJson: async () => [] } }],
]) mocks.set(name, value);
const persisted = [], cards = [];
const { DailyNoteService } = load('service/DailyNoteService');
const originalSnapshotUpdate = DailyNoteService.getInstance().updateCardSnapshot;
DailyNoteService.getInstance().updateCardSnapshot = async note => cards.push(note);
const { BackgroundTaskRepo: Repo } = load('data/repo/BackgroundTaskRepo');
const { BackgroundTaskService: Service } = load('service/BackgroundTaskService');
const { AutoSignInService } = load('service/AutoSignInService');
const work = kind => tasks.get(kind === K.DAILY_NOTE ? 19001 : 20001);
const tick = () => new Promise(resolve => setImmediate(resolve));
async function setup(kind = K.SIGN_IN) {
  await Service.reset(); selected = 1; selectedUid = '100000001'; autoSign = true;
  silentSolved = undefined; silentChallenge = ''; signPosts = []; signQueue = []; silentChallengeInput = undefined;
  infoResponse = response(0, { is_sign: false, today: Policy.day('cn_gf01').split(':')[1] });
  signResponse = response(); fetchHook = undefined; noteHook = undefined; registrationError = false; supported = true;
  await Service.setEnabled(kind, true);
}
(async () => {
  failInit = true;
  const failedInits = await Promise.allSettled([Service.init({}), Service.init({})]);
  assert.ok(failedInits.every(result => result.status === 'rejected'));
  assert.equal(opened, 1); assert.equal(Repo.store, undefined); assert.equal(store.version, 0);
  assert.equal(db.prepare("SELECT count(*) AS n FROM sqlite_master WHERE type='table'").get().n, 0);
  failInit = false;
  await Promise.all([Service.init({}), Service.init({})]);
  assert.equal(opened, 2); assert.equal(store.version, 1);
  for (const kind of [K.DAILY_NOTE, K.SIGN_IN]) {
    const state = await Service.getState(kind); assert.equal(state.enabled, false); assert.equal(state.queued, false);
  }
  assert.equal(tasks.size, 0, 'init never registers default opt-in');
  assert.equal(Policy.interval(2), 20); assert.equal(Policy.interval(NaN), 30);
  assert.equal(Policy.day('cn_gf01', Date.UTC(2026, 9, 4, 15, 59)), 'cn_gf01:2026-10-04');
  assert.equal(Policy.day('cn_gf01', Date.UTC(2026, 9, 4, 16)), 'cn_gf01:2026-10-05');
  assert.equal(Policy.day('os_usa', Date.UTC(2026, 9, 5, 4, 59)), 'os_usa:2026-10-04');
  await setup(K.DAILY_NOTE);
  assert.equal(work(K.DAILY_NOTE).repeatCycleTime, 7200000);
  assert.equal(work(K.DAILY_NOTE).isPersisted, true);
  assert.deepEqual(Object.keys(work(K.DAILY_NOTE).parameters), ['epoch']);
  const initialStarts = starts.length;
  await Promise.all([Service.reconcile(), Service.reconcile()]);
  assert.equal(starts.length, initialStarts, 'startup reconciliation is idempotent');
  infoResponse = response(0, { current_resin: 80, max_resin: 200 });
  await Service.onWorkStart(work(K.DAILY_NOTE));
  assert.equal(persisted.length, 1); assert.equal(cards.length, 1);
  assert.equal((await Service.getState(K.DAILY_NOTE)).status, 'success');
  await Service.onWorkStart(work(K.DAILY_NOTE));
  assert.equal(persisted.length, 1, 'interval cooldown prevents duplicate cache refresh');

  await setup();
  const gets = getCount, posts = postCount;
  let release; fetchHook = () => new Promise(resolve => { release = resolve; });
  const first = Service.onWorkStart(work(K.SIGN_IN));
  while (!release) await tick();
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(getCount, gets + 1, 'duplicate native starts share persistent lease');
  const foreground = AutoSignInService.getInstance().runOnce(selectedUid);
  await foreground;
  assert.equal(getCount, gets + 1, 'foreground auto sign shares same per-UID operation lease');
  release(); await first;
  assert.equal(postCount, posts + 1);
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'success');
  fetchHook = undefined;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(postCount, posts + 1, 'one successful sign per server day');
  now += 86400000; infoResponse = response(0, { is_sign: false, today: Policy.day('cn_gf01').split(':')[1] });
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(postCount, posts + 2, 'new server day is eligible without process restart');

  await setup(); infoResponse = response(0, { is_sign: true });
  const signedPosts = postCount;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(postCount, signedPosts, 'server idempotency check skips already signed POST');
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'already_signed');

  // 静默过验：体内极验仅自定义通道解题后重放一次（对齐上游后台链路）
  await setup();
  signQueue = [response(0, { success: 1, gt: 'fixture-gt', challenge: 'fixture-ch' }), response()];
  silentSolved = { challenge: 'solved-ch', validate: 'solved-val' };
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'success', 'silent in-body solve replays once');
  assert.equal(signPosts.length, 2); assert.equal(signPosts[0], null);
  assert.deepEqual(signPosts[1], { 'x-rpc-challenge': 'solved-ch', 'x-rpc-validate': 'solved-val', 'x-rpc-seccode': 'solved-val|jordan' });

  // 静默过验：1034 经注册链换 challenge 后重放；换取失败仍落 captcha
  await setup();
  signQueue = [response(1034), response()];
  silentChallenge = 'reg-challenge';
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'success', 'silent 1034 replay');
  assert.equal(silentChallengeInput.path, 'https://api-takumi.mihoyo.com/event/luna/sign');
  assert.deepEqual(signPosts[1], { 'x-rpc-challenge': 'reg-challenge' });
  await setup();
  signQueue = [response(1034)];
  silentChallenge = '';
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'captcha', 'silent failure falls back to manual captcha');

  await setup(); signResponse = response(0, { gt: 'fixture', challenge: 'fixture' });
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'captcha');
  const blockedGets = getCount;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(getCount, blockedGets, 'captcha remains blocked for the current server day until explicit retry');
  await Service.retryBlocked(K.SIGN_IN); signResponse = response(); infoResponse = response(0, { is_sign: true });
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(getCount, blockedGets + 1);

  await setup(); signResponse = response(0, { gt: 'fixture', challenge: 'fixture' });
  await Service.onWorkStart(work(K.SIGN_IN)); const previousDayGets = getCount;
  now += 86400000; infoResponse = response(0, { is_sign: true });
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(getCount, previousDayGets + 1, 'manual block is per server day, not permanent');

  await setup(); infoResponse = response(-100);
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'login_required');
  const retried = await AutoSignInService.getInstance().retryCurrent();
  assert.equal(retried.status, 'login_required', 'typed explicit startup retry does not imply success');
  await setup(); transitionPending = true; const pendingGets = getCount;
  await Service.onWorkStart(work(K.SIGN_IN)); assert.equal(getCount, pendingGets);
  assert.equal((await Service.getState(K.SIGN_IN)).enabled, true, 'in-progress cold restore pauses but does not erase consent');
  transitionPending = false;
  await setup(); journal = 'fixture-pending-restore'; const restoreGets = getCount;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(getCount, restoreGets, 'pending backup journal blocks background network');
  journal = '';
  await setup(); infoResponse = response(0, {}); const malformedPosts = postCount;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(postCount, malformedPosts, 'unknown sign state never authorizes another POST');
  await setup(); infoResponse = response(0, { is_sign: false, today: '2020-01-01' });
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'manual');

  await setup(); const oldWork = work(K.SIGN_IN); const beforeCancelPosts = postCount;
  release = undefined; fetchHook = () => new Promise(resolve => { release = resolve; });
  const cancelled = Service.onWorkStart(oldWork); while (!release) await tick();
  await Service.setEnabled(K.SIGN_IN, false); release(); await cancelled;
  assert.equal(postCount, beforeCancelPosts, 'disable during GET prevents sign mutation');
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'disabled');
  assert.equal(tasks.has(20001), false);

  await setup(K.DAILY_NOTE); release = undefined;
  noteHook = () => new Promise(resolve => { release = resolve; });
  const beforeNotes = persisted.length;
  const cancelRefresh = Service.onWorkStart(work(K.DAILY_NOTE)); while (!release) await tick();
  await Service.reset(); release(); await cancelRefresh;
  assert.equal(persisted.length, beforeNotes, 'reset fences late native refresh persistence');
  assert.equal(db.prepare('SELECT count(*) AS n FROM background_operations').get().n, 0);

  await setup(); release = undefined;
  fetchHook = () => new Promise(resolve => { release = resolve; });
  const timeoutPosts = postCount;
  const timedOut = Service.onWorkStart(work(K.SIGN_IN)); while (!release) await tick();
  assert.equal(budgetTimers.size, 1); [...budgetTimers.values()][0](); await timedOut;
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'timeout');
  release(); await tick(); await tick();
  assert.equal(postCount, timeoutPosts, 'expired bounded task cannot resume mutation after late GET');

  await setup(); selected = 2; selectedUid = '100000002';
  const otherGets = getCount;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(getCount, otherGets, 'binding never follows another selected account');
  assert.equal((await Service.getState(K.SIGN_IN)).enabled, false);
  await setup(); users.get(1).roles = [];
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(getCount, otherGets, 'removed UID fails closed before network');
  users.get(1).roles = account(1, '100000001').roles;

  await setup();
  const binding = Service.captureBinding(); selected = 2; selectedUid = '100000002'; revision++;
  await assert.rejects(() => Service.setEnabled(K.DAILY_NOTE, true, binding), /已变化/);
  selected = 1; selectedUid = '100000001'; revision++;
  await assert.rejects(() => Service.setEnabled(K.DAILY_NOTE, true, binding), /已变化/, 'A-to-B-to-A cannot reuse old consent');
  const savedGet = Repo.get;
  let finishAdmission;
  Repo.get = async kind => { await new Promise(resolve => { finishAdmission = resolve; }); return savedGet.call(Repo, kind); };
  const admission = Service.setEnabled(K.DAILY_NOTE, true);
  const admissionRejected = assert.rejects(() => admission, /已变化/);
  while (!finishAdmission) await tick();
  selected = 2; selectedUid = '100000002'; revision++; finishAdmission();
  await admissionRejected; Repo.get = savedGet;
  assert.equal((await Service.getState(K.DAILY_NOTE)).enabled, false, 'switch during admission cannot bind the new account');

  await setup(); const state = await Repo.get(K.SIGN_IN);
  assert.equal(await Repo.claim(state, 'old-process', now), true);
  now += Policy.BUDGET_MS + 1;
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'interrupted', 'expired process is not presented as running');
  assert.equal(await Repo.claim(state, 'new-process', now), true);
  await Repo.finish(state, 'old-process', Outcome.of('success', 'stale', Policy.day('cn_gf01')));
  assert.equal((await Repo.get(K.SIGN_IN)).lease, 'new-process', 'stale process cannot finish replacement lease');
  const staleEpoch = state.epoch;
  await Service.setEnabled(K.SIGN_IN, false); await Service.setEnabled(K.SIGN_IN, true);
  const newer = await Repo.get(K.SIGN_IN); assert.ok(newer.epoch > staleEpoch);
  const beforeOld = getCount; await Service.onWorkStart({ ...work(K.SIGN_IN), parameters: { epoch: staleEpoch } });
  assert.equal(getCount, beforeOld, 'stale persisted OS generation is ignored');

  await Service.reset(); registrationError = true;
  await Service.setEnabled(K.SIGN_IN, true);
  const rejected = await Service.getState(K.SIGN_IN);
  assert.equal(rejected.enabled, true, 'intent retained separately from OS acceptance');
  assert.equal(rejected.queued, false); assert.equal(rejected.status, 'blocked');
  registrationError = false; await Service.retryBlocked(K.SIGN_IN);
  assert.equal((await Service.getState(K.SIGN_IN)).queued, true);
  const opted = await Service.getState(K.SIGN_IN);
  await Service.stopAndInvalidate();
  const fenced = await Service.getState(K.SIGN_IN);
  assert.equal(fenced.enabled, true, 'cold-start/session fence preserves original opt-in');
  assert.equal(fenced.uid, opted.uid); assert.ok(fenced.epoch > opted.epoch); assert.equal(fenced.queued, false);
  await Service.reconcile(); assert.equal((await Service.getState(K.SIGN_IN)).queued, true);
  supported = false;
  await assert.rejects(() => Service.setEnabled(K.DAILY_NOTE, true), /不支持/);
  supported = true; await Service.invalidateAccount(1);
  assert.equal((await Service.getState(K.SIGN_IN)).enabled, false);
  assert.equal((await Service.getState(K.SIGN_IN)).uid, '', 'account invalidation clears stale binding identity');
  assert.equal(uiCalls, 0, 'no background verification, interactive login or permission request');

  // Pending extension initialization cannot resurrect a task after onWorkStop.
  const Extension = load('background/HutaoWorkSchedulerExtensionAbility').default;
  const extension = new Extension(); extension.context = {};
  const originalInit = Service.init, originalStart = Service.onWorkStart, originalStop = Service.onWorkStop;
  let finishInit, extensionStarts = 0;
  Service.init = () => new Promise(resolve => { finishInit = resolve; });
  Service.onWorkStart = async () => { extensionStarts++; };
  Service.onWorkStop = () => {};
  const extensionWork = { workId: 20001, bundleName: 'com.example.snaphutaoharmonyos',
    abilityName: 'HutaoWorkSchedulerExtensionAbility', parameters: { epoch: 50 } };
  extension.onWorkStart(extensionWork); extension.onWorkStop(extensionWork); finishInit(); await tick();
  assert.equal(extensionStarts, 0);
  extension.onWorkStart({ ...extensionWork, parameters: { epoch: 51 } });
  extension.onWorkStop(extensionWork); finishInit(); await tick();
  assert.equal(extensionStarts, 1, 'stale extension-stop callback cannot cancel newer configuration');
  const initializations = [];
  Service.init = () => new Promise(resolve => initializations.push(resolve));
  const dailyExtensionWork = { ...extensionWork, workId: 19001, parameters: { epoch: 52 } };
  const signExtensionWork = { ...extensionWork, parameters: { epoch: 52 } };
  extension.onWorkStart(dailyExtensionWork); extension.onWorkStart(signExtensionWork);
  extension.onWorkStop(dailyExtensionWork);
  for (const initialized of initializations) initialized(); await tick();
  assert.equal(extensionStarts, 2, 'different work IDs have independent pending initialization/stop fences');
  Service.init = originalInit; Service.onWorkStart = originalStart; Service.onWorkStop = originalStop;

  // An expired process lease and a rolled-back device clock cannot suppress future jobs forever.
  const operation = await Repo.operation(K.SIGN_IN, 1, '100000001', 'cn_gf01');
  operation.lease = 'dead-process'; operation.leaseUntil = now - 1;
  operation.retryAt = now - 1; operation.status = ''; operation.completedDay = '';
  assert.equal(Policy.due(operation, Policy.day('cn_gf01'), now, true), true);
  operation.leaseUntil = now + 2 * 86400000;
  assert.equal(Policy.due(operation, Policy.day('cn_gf01'), now, true), true);
  operation.lease = ''; operation.retryAt = now + 2 * 86400000;
  assert.equal(Policy.due(operation, Policy.day('cn_gf01'), now, true), true);
  operation.retryAt = now + 600000;
  assert.equal(Policy.due(operation, Policy.day('cn_gf01'), now, true), false);

  // Explicit widget reads share operation leases/epoch fences, without periodic consent or session restoration.
  await Service.reset(); selected = 1; selectedUid = '100000001';
  infoResponse = response(0, { current_resin: 80, max_resin: 200 }); noteHook = undefined;
  const widgetPosts = postCount, widgetTasks = tasks.size;
  const widgetResult = await Service.refreshWidget();
  assert.equal(widgetResult.status, 'success'); assert.equal(postCount, widgetPosts); assert.equal(tasks.size, widgetTasks);
  assert.equal((await Service.getState(K.DAILY_NOTE)).enabled, false);
  release = undefined; noteHook = () => new Promise(resolve => { release = resolve; });
  const widgetPending = Service.refreshWidget(); while (!release) await tick();
  assert.equal((await Service.refreshWidget()).status, 'cooldown', 'simultaneous widgets share durable read lease');
  const widgetSaved = persisted.length; await Service.reset(); release(); await widgetPending;
  assert.equal(persisted.length, widgetSaved, 'reset fences widget response before persistence'); noteHook = undefined;

  // Run actual file snapshot and publication code with an in-memory file boundary and delayed OS update.
  let snapshotText = '', failSnapshotWrite = false, closeCount = 0, nextStage = 0, writeFault = '';
  const stages = new Map(), openStages = new Set();
  mocks.get('@kit.ArkTS').util = {
    generateRandomUUID:()=>String(++nextStage),
    TextEncoder:{create:()=>({encodeInto:text=>new TextEncoder().encode(text)})}
  };
  mocks.set('@kit.CoreFileKit', { fileIo: { OpenMode: { WRITE_ONLY: 1, CREATE: 2, NOFOLLOW: 4 },
    openSync: (name, mode) => {
      assert.match(name,/\/form_snapshot\.json\.\d+\.tmp$/);assert.equal(mode,7);
      assert.equal(stages.has(name),false);stages.set(name,'');openStages.add(name);return {fd:name};
    },
    writeSync: (fd, buffer) => {
      assert.ok(openStages.has(fd));if(failSnapshotWrite)throw new Error('fixture storage failure');
      stages.set(fd,Buffer.from(buffer).toString('utf8'));return buffer.byteLength-(writeFault==='short'?1:0);
    },
    fsyncSync:fd=>{assert.ok(openStages.has(fd));if(writeFault==='sync')throw Error('sync failed');},
    renameSync:(name,dest)=>{
      assert.equal(openStages.has(name),false);assert.equal(dest,'/fixture/private/form_snapshot.json');
      if(writeFault==='rename')throw Error('rename failed');
      snapshotText=stages.get(name);stages.delete(name);
    },
    unlinkSync:name=>{assert.ok(stages.delete(name));},
    readTextSync: () => snapshotText, closeSync: file => {assert.ok(openStages.delete(file.fd));closeCount++;} } });
  const snapshotExports = mocks.get('data/local/FormSnapshot'); mocks.delete('data/local/FormSnapshot');
  const actualSnapshot = load('data/local/FormSnapshot'); Object.assign(snapshotExports, actualSnapshot);
  mocks.set('data/local/FormSnapshot', snapshotExports);
  const Snapshot = actualSnapshot.FormSnapshot;
  const kit = mocks.get('@kit.FormKit'); const published = [];
  let releasePublish, delayFirstPublish = false;
  kit.formBindingData.createFormBindingData = data => JSON.parse(JSON.stringify(data));
  kit.formProvider.getPublishedRunningFormInfos = async () => [{formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'fixture-form' }];
  kit.formProvider.updateForm = async (id, data) => {
    if (delayFirstPublish) { delayFirstPublish = false; await new Promise(resolve => { releasePublish = resolve; }); }
    published.push(data);
  };
  DailyNoteService.getInstance().updateCardSnapshot = originalSnapshotUpdate;
  await Service.reset(); infoResponse = response(0, { current_resin: 80, max_resin: 200 });
  assert.equal((await Service.refreshWidget()).status, 'success');
  assert.equal((await DailyNoteService.getInstance().cardDataForCurrentOwner()).resin, '80');
  assert.equal(published.at(-1)._uid, undefined, 'local ownership metadata is never sent in form display data');
  assert.equal(published.at(-1).formDimension,'2','unknown dimensions default to a compact card');
  assert.deepEqual(['primaryDetail','secondaryDetail','showNickname','showExtras'].map(k=>published.at(-1)[k]),
    ['expedition','coin','1','1']);
  const prefs = mocks.get('data/prefs/PreferencesStore').PreferencesStore;
  const oldGetString = prefs.getString;
  const picture = 'UI_NameCardPic_Hutao_P';
  let background = '';
  prefs.KEY_DAILY_CARD_BACKGROUND = 'dailynote.card_background_pic';
  prefs.getString = (key, fallback) => key === prefs.KEY_DAILY_CARD_BACKGROUND ? background : oldGetString(key, fallback);
  prefs.saveDailyCardBackground = async value => { background = value; };
  mocks.get('common/AppContext').AppContextProvider.getResourceManager = () => ({
    getRawFileList: async dir => { assert.equal(dir, 'icons/NameCardPic'); return [picture + '.png']; },
  });
  const beforeBackground = refreshCount;
  assert.equal(await DailyNoteService.getInstance().setCardBackground(picture), true);
  assert.equal(published.at(-1).nameCardPic, picture);
  assert.equal(published.at(-1).resin, '80');
  const running = kit.formProvider.getPublishedRunningFormInfos;
  const publish = kit.formProvider.updateForm;
  kit.formProvider.getPublishedRunningFormInfos = async () => [{formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'failed'}, {formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'fixture-form', dimension:3}];
  kit.formProvider.updateForm = async (id, data) => {
    if (id === 'failed') throw Error('removed form');
    return publish(id, data);
  };
  assert.equal(await DailyNoteService.getInstance().setCardBackground(''), false);
  assert.equal(background, '');
  assert.equal(published.at(-1).nameCardPic, '', 'clearing repaints other forms even if one OS form is gone');
  assert.equal(published.at(-1).formDimension, '3');
  assert.equal(refreshCount, beforeBackground, 'background changes do not fetch account data');
  kit.formProvider.getPublishedRunningFormInfos = running;
  kit.formProvider.updateForm = publish;
  const owner = Snapshot.owner(); assert.equal(owner.userId, 1); assert.equal(owner.uid, selectedUid);
  {
    const {DailyNote}=load('model/DailyNote');
    const base={finished_task_num:4,total_task_num:4};
    const fields=input=>DailyNote.fromJson(input).cardFields();
    for(const [value,expected] of [[true,'claimed'],['true','claimed'],[1,'claimed'],['1','claimed'],
      [false,'claimable'],['false','claimable'],[0,'claimable'],['0','claimable'],[null,'complete'],
      [undefined,'complete'],['','complete'],['invalid','complete'],[{},'complete']]){
      const display=fields({...base,is_extra_task_reward_received:value});
      assert.equal(display.taskState,expected,String(value));
      assert.equal(display.dailyText,expected==='claimed'?'每日 4/4 ✔':'每日 4/4');
    }
    const nested={finished_num:'4',total_num:'4',is_extra_task_reward_received:true};
    assert.equal(fields({daily_task:nested}).taskState,'claimed');
    assert.equal(fields({daily_task:nested,is_extra_task_reward_received:false}).taskState,'claimable');
    assert.equal(fields({daily_task:nested,is_extra_task_reward_received:'broken'}).taskState,'complete');
    const mixed=fields({finished_task_num:0,is_extra_task_reward_received:false,daily_task:nested});
    assert.deepEqual([mixed.dailyText,mixed.taskState],['每日 0/4','progress']);
    const old=DailyNote.fromStoredJson(JSON.stringify({daily_task:{finished_task_num:'4',total_task_num:4}}));
    assert.equal(old.cardFields().taskState,'complete');
    for(const bad of [undefined,null,false,'',' ',[],{},-1,'0x0',1.2,5,Number.MAX_SAFE_INTEGER+1]){
      const value=fields({total_task_num:4,finished_task_num:bad,is_extra_task_reward_received:true});
      assert.deepEqual([value.taskState,value.dailyText],['unknown','每日 --']);
    }
    for(const bad of [undefined,null,false,'',{},-1,0,1.2]){
      assert.equal(fields({total_task_num:bad,finished_task_num:0}).taskState,'unknown');
      assert.equal(fields({remain_resin_discount_num:0,resin_discount_num_limit:bad}).weeklyText,'');
    }
    for(const bad of [undefined,null,false,'',{},-1,1.2,4]){
      assert.equal(fields({remain_resin_discount_num:bad,resin_discount_num_limit:3}).weeklyText,'');
    }
    assert.equal(fields({remain_resin_discount_num:'0',resin_discount_num_limit:'3'}).weeklyText,'0/3');
    assert.equal(fields({max_home_coin:2400}).homeCoinText,'');
    assert.equal(fields({max_home_coin:2400,current_home_coin:0}).homeCoinText,'洞天宝钱 0/2400');
    assert.equal(fields({max_expedition_num:5}).expeditionText,'派遣 --');
    assert.equal(fields({max_expedition_num:5,current_expedition_num:0}).expeditionText,'派遣 0/5');
    assert.equal(fields({max_expedition_num:5,current_expedition_num:2,expeditions:[{status:'Finished'}]}).expeditionText,'派遣 --');
    const incomplete=DailyNote.fromJson({max_resin:200,resin_recovery_time:60});
    incomplete.refreshTime=now;
    assert.deepEqual([incomplete.cardFields().resin,incomplete.cardFields().resinRecoveryText],['--','--']);
    const noCap=DailyNote.fromJson({current_resin:170,resin_recovery_time:60});
    assert.deepEqual([noCap.currentResin,noCap.maxResin],[170,160],'existing in-app defaults are unchanged');
    assert.deepEqual([noCap.cardFields().resin,noCap.cardFields().maxResin,noCap.cardFields().resinRecoveryText],['170','--','--']);
    assert.equal(fields({current_resin:200,max_resin:200}).resinRecoveryText,'树脂已满');
    assert.equal(fields({current_resin:0,max_resin:200,resin_recovery_time:60}).resinRecoveryText,'--','no invented capture time');
    const captured=Math.floor(now/1000)*1000,target=captured+600000;
    for(const duration of [600,'600',String(target/1000),target,new Date(target).toISOString()]){
      const sample=DailyNote.fromStoredJson(JSON.stringify({current_resin:198,max_resin:200,resin_recovery_time:duration}));
      sample.refreshTime=captured;
      assert.equal(sample.cardFields().resinRecoveryText,'回满 '+DailyNote.targetClockText(target));
    }
    for(const bad of [true,false,{},null,' ',[],1.2,-1]){
      assert.equal(fields({current_resin:bad,max_resin:200}).resin,'--');
    }
    assert.equal(fields({transformer:{obtained:false,recovery_time:{reached:true}}}).transformerText,'locked');
    assert.equal(fields({transformer:{obtained:true,recovery_time:{reached:true}}}).transformerText,'ready');
    assert.equal(fields({transformer:{recovery_time:{reached:true}}}).transformerText,'ready');
    for(const transformer of [undefined,null,{}, {obtained:true}, {obtained:'broken'}, {obtained:true,recovery_time:{}},
      {obtained:true,recovery_time:{Day:8}}, {obtained:true,recovery_time:{Hour:2,Minute:'bad'}},
      {obtained:true,recovery_time:{Day:1,reached:'maybe'}}]){
      const candidate=DailyNote.fromJson({transformer});candidate.refreshTime=now;
      assert.equal(candidate.cardFields().transformerText,'');
    }
  }
  {
    const {DailyNote}=load('model/DailyNote');
    const savedText=snapshotText,clock=now,service=DailyNoteService.getInstance();
    const sunday=Date.parse('2026-10-04T03:59:59+08:00');
    const monday=Date.parse('2026-10-05T04:00:00+08:00');
    const raw={current_resin:0,max_resin:200,resin_recovery_time:'96000',
      finished_task_num:4,total_task_num:4,is_extra_task_reward_received:true,
      remain_resin_discount_num:2,resin_discount_num_limit:3,current_home_coin:0,max_home_coin:2400,
      expeditions:[{status:'Finished'},{status:'Ongoing'}],current_expedition_num:2,max_expedition_num:5,
      transformer:{obtained:true,recovery_time:{Day:1,Hour:1,Minute:1,Second:2}},unrelated:'not-for-the-form'};
    now=sunday;
    const note=DailyNote.fromJson(raw);note.refreshTime=now;
    await service.updateCardSnapshot(note,1,selectedUid,{isActive:async()=>true},true);
    const stamp=JSON.parse(snapshotText),display=published.at(-1);
    assert.equal(stamp._refreshMs,now);assert.equal(stamp._entries[0]._refreshMs,now);
    assert.equal(stamp._entries[0].taskState,'claimed');assert.equal(stamp.dailyText,'每日 4/4 ✔');
    assert.ok(!snapshotText.includes('not-for-the-form'));
    assert.deepEqual([display.resin,display.maxResin,display.resinRecoveryText],['0','200','回满 '+DailyNote.targetClockText(now+96000000)]);
    assert.deepEqual([display.taskState,display.freshness,display.weeklyText,display.transformerText],
      ['claimed','fresh','2/3',DailyNote.targetClockText(now+90062000)]);
    assert.deepEqual([display.expeditionText,display.homeCoinText],['派遣 1/5','洞天宝钱 0/2400']);
    assert.ok(!Object.keys(display).some(key=>key.startsWith('_')||['userId','uid','epoch','refreshMs','rawJson'].includes(key)));
    const persisted=snapshotText;
    for(const [time,age,task,weekly] of [[sunday+999,'fresh','claimed','2/3'],[sunday+1000,'fresh','reset','2/3'],
      [sunday+7200000,'fresh','reset','2/3'],[sunday+7200001,'stale','reset','2/3'],
      [monday-1,'stale','reset','2/3'],[monday,'stale','reset',''],[monday+86400000,'stale','reset','']]){
      now=time;
      const row=await service.cardDataForCurrentOwner();
      assert.deepEqual([row.freshness,row.taskState,row.weeklyText],[age,task,weekly]);
      assert.equal(row.dailyText,task==='reset'?'每日 4/4':'每日 4/4 ✔');
      assert.deepEqual([row.resin,row.resinRecoveryText,row.transformerText],['0',display.resinRecoveryText,display.transformerText]);
      assert.equal(snapshotText,persisted);
    }
    assert.equal(note.rawJson,JSON.stringify(raw));
    now=clock;snapshotText=savedText;
  }
  {
    const previous=snapshotText,service=DailyNoteService.getInstance();
    const legacy={_ownerId:'1',_uid:selectedUid,_epoch:String(owner.epoch),nickname:'legacy',resin:'0',
      maxResin:'200',dailyText:'每日 4/4',entry1_nickname:'unverified',entry1_taskState:'claimed'};
    snapshotText=JSON.stringify({...legacy,_uid:Number(selectedUid)});
    assert.equal(Snapshot.owner().uid,selectedUid);assert.equal(Snapshot.load().taskState,'complete');
    assert.equal(Snapshot.load().nickname,'');assert.equal(Snapshot.load().nicknameSource,'');
    assert.equal(Object.hasOwn(Snapshot.entries()[0],'nickname'),false);
    for(const [text,state] of [['每日 4/4','complete'],['每日 4/4 ✔','claimed'],['4/4 ✓','claimed'],
      ['每日 0/4','progress'],['每日 4/0 ✔','unknown'],['每日 8/4','unknown'],['','unknown']]){
      snapshotText=JSON.stringify({...legacy,dailyText:text});
      const row=await service.cardDataForCurrentOwner();
      assert.deepEqual([row.resin,row.taskState,row.freshness,row.weeklyText,row.transformerText],['0',state,'unknown','','']);
      assert.equal(row.entry1_nickname,'');assert.equal(Snapshot.load().entry1_taskState,'');
    }
    snapshotText=JSON.stringify({...legacy,taskState:'claimable',_refreshMs:now,weeklyText:'0/3',transformerText:'locked'});
    Snapshot.save('3','200','派遣 --','每日 1/4','',now,'--',2,'100000002',owner.epoch,'',1,selectedUid);
    const copy=JSON.parse(snapshotText);
    for(const prop of ['taskState','weeklyText','transformerText','_refreshMs','dailyText']){
      assert.equal(copy[prop],copy._entries[0][prop],prop);
    }
    assert.equal(copy._entries.length,2);assert.equal(Object.hasOwn(copy,'nickname'),false);
    assert.ok(copy._entries.every(entry=>!Object.hasOwn(entry,'nickname')));
    assert.doesNotMatch(snapshotText,/legacy|unverified/);
    assert.deepEqual([Snapshot.load().taskState,Snapshot.load().weeklyText,Snapshot.load().transformerText],['claimable','0/3','locked']);
    for(const overrides of [{_refreshMs:'bad'},{_refreshMs:true},{_refreshMs:now+1},{_refreshMs:0}]){
      snapshotText=JSON.stringify({...legacy,...overrides,weeklyText:'2/3',freshness:'fresh'});
      const fields=await service.cardDataForCurrentOwner();
      assert.equal(fields.freshness,'unknown');assert.equal(fields.weeklyText,'');
    }
    for(const [weekly,transformer] of [['9/3','02.30 12:00'],['0/0','13.01 12:00'],['1/a','01.01 24:00'],
      [false,{}],[{id:1},'ready now'],['-1/4','11.30 23:60']]){
      snapshotText=JSON.stringify({...legacy,_refreshMs:now,taskState:'bogus',weeklyText:weekly,transformerText:transformer,
        resin:false,maxResin:[],resinRecoveryText:'树脂已满',unknown:'must-not-appear'});
      const row=await service.cardDataForCurrentOwner();
      assert.deepEqual([row.resin,row.maxResin,row.resinRecoveryText,row.taskState,row.weeklyText,row.transformerText],
        ['--','--','--','complete','','']);
      assert.ok(!JSON.stringify(row).includes('must-not-appear'));
    }
    for(const invalid of ['null','[]','{malformed',JSON.stringify({...legacy,_ownerId:true}),
      JSON.stringify({...legacy,_uid:[selectedUid]}),JSON.stringify({...legacy,_epoch:[owner.epoch]}),
      JSON.stringify({...legacy,_entries:'broken'}),JSON.stringify({...legacy,_entries:[null,{}]})]){
      snapshotText=invalid;assert.equal(Snapshot.entries().length,0);
      assert.equal((await service.cardDataForCurrentOwner()).entryCount,'0');
    }
    snapshotText=JSON.stringify({...legacy,_epoch:String(owner.epoch+1)});
    assert.equal((await service.cardDataForCurrentOwner()).entryCount,'0');
    snapshotText=previous;
  }
  const slotFields=['nickname','resin','maxResin','expeditionText','dailyText','homeCoinText','refreshText',
    'resinRecoveryText','taskState','freshness','weeklyText','transformerText'];
  const expectedSlots=Array.from({length:5},(_,i)=>slotFields.map(field=>'entry'+(i+1)+'_'+field)).flat();
  {
    const previous=snapshotText,service=DailyNoteService.getInstance(),roles=users.get(1).roles;
    const roleCount=roles.length,priorTracking=trackedByUser.get(1),beforeJournal=journal,beforeSwitch=transitionPending;
    const extra=Array.from({length:5},(_,i)=>String(100000041+i));
    const {DailyNote}=load('model/DailyNote');
    try{
      trackedByUser.set(1,extra);
      for(const [i,uid] of extra.entries()){
        roles.push(UserGameRole.of(uid,'cn_gf01','role '+i,1));
        const note=DailyNote.fromJson({current_resin:i,max_resin:200,finished_task_num:4,total_task_num:4,
          is_extra_task_reward_received:i%2===0,remain_resin_discount_num:i%4,resin_discount_num_limit:3,
          transformer:{obtained:true,recovery_time:{reached:true}}});
        note.refreshTime=now;
        const f=note.cardFields();
        Snapshot.save(f.resin,f.maxResin,f.expeditionText,f.dailyText,f.homeCoinText,now,
          f.resinRecoveryText,1,uid,owner.epoch,'',1,selectedUid,f);
      }
      const full=await service.cardDataForCurrentOwner();
      assert.equal(full.entryCount,'6');
      assert.deepEqual(Object.keys(full).filter(k=>/^entry\d+_/.test(k)).sort(),expectedSlots.slice().sort());
      for(let slot=1;slot<=5;slot++){
        const prefix='entry'+slot+'_',i=5-slot;
        assert.deepEqual(['taskState','freshness','weeklyText','transformerText'].map(k=>full[prefix+k]),
          [i%2===0?'claimed':'claimable','fresh',String(i%4)+'/3','ready']);
        assert.equal(full[prefix+'resin'],String(i));assert.equal(full[prefix+'nickname'],'role '+i);
      }
      for(const block of ['transition','restore']){
        journal=block==='restore'?'pending':'';transitionPending=block==='transition';
        const empty=await service.cardDataForCurrentOwner();
        assert.equal(empty.entryCount,'0');assert.equal(empty.taskState,'unknown');assert.equal(empty.freshness,'unknown');
        for(const key of expectedSlots)assert.equal(empty[key],'',block+' '+key);
      }
    }finally{
      snapshotText=previous;roles.splice(roleCount);journal=beforeJournal;transitionPending=beforeSwitch;
      if(priorTracking===undefined)trackedByUser.delete(1);else trackedByUser.set(1,priorTracking);
    }
  }
  for(const fault of ['short','sync','rename']){
    writeFault=fault;const previous=snapshotText;
    assert.throws(()=>Snapshot.save('90','200','派遣','每日','洞天',1,'恢复',1,selectedUid,owner.epoch));
    assert.equal(snapshotText,previous);assert.equal(openStages.size,0);assert.equal(stages.size,0);
  }
  writeFault='';
  {
    const daily=DailyNoteService.getInstance(),oldText=snapshotText;
    const secondary='100000009';
    const write=(id,uid,resin,stamp=1000)=>Snapshot.save(String(resin),'200','exp','每日 4/4','coin',
      stamp,'time',id,uid,owner.epoch,'',1,selectedUid,
      {taskState:'claimable',weeklyText:'2/3',transformerText:id===1?'locked':'ready'});
    for(let i=0;i<10;i++)write(2,String(100000010+i),i);
    assert.equal(Snapshot.entries().length,6);
    assert.equal(Snapshot.owner().uid,selectedUid,'the selected role is not evicted by later secondary refreshes');
    assert.equal(Snapshot.entries()[0].resin,'80');
    write(1,secondary,70);write(1,secondary,65,2000);
    Snapshot.remove(1,secondary,owner.epoch,1000);
    assert.equal(Snapshot.entries().find(row=>row.uid===secondary).resin,'65','an expired write cannot erase newer data');
    users.get(1).roles.push(UserGameRole.of(secondary,'cn_gf01','secondary role',1));
    write(1,secondary,65,now);
    write(2,'100000002',30,now);
    trackedByUser.set(1,[secondary]);trackedByUser.set(2,['100000002']);
    const sent=new Map(),project=repos.UserRepo.getCardRoles,readUser=repos.UserRepo.getUserById;
    let queries=0,credentialReads=0;
    repos.UserRepo.getCardRoles=async ids=>{queries++;return project(ids);};
    repos.UserRepo.getUserById=async id=>{credentialReads++;return readUser(id);};
    kit.formProvider.getPublishedRunningFormInfos=async()=>[
      {formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'small',dimension:2},{formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'wide',dimension:3},{formName:'DailyNoteCard',abilityName:'DailyNoteFormExtensionAbility',formId:'second-wide',dimension:3}];
    kit.formProvider.updateForm=async(id,data)=>sent.set(id,{...sent.get(id),...data});
    await daily.pushAllCards(undefined,true);
    assert.equal(queries,2,'three cards share a before and after ownership query');
    assert.equal(credentialReads,0,'form data never reads saved tokens');
    assert.equal(sent.get('small').entryCount,'1');assert.equal(sent.get('small').entry1_resin,'');
    assert.equal(sent.get('wide').entryCount,'3');assert.equal(sent.get('wide').resin,'80');
    assert.equal(sent.get('wide').entry1_resin,'30');assert.equal(sent.get('wide').entry2_resin,'65');
    assert.equal(sent.get('wide').entry2_nickname,'secondary role');
    for(const key of expectedSlots)assert.equal(sent.get('small')[key],'',key);
    assert.deepEqual([sent.get('wide').entry1_transformerText,sent.get('wide').entry2_transformerText],['ready','locked']);
    assert.deepEqual([sent.get('wide').entry2_taskState,sent.get('wide').entry2_freshness,sent.get('wide').entry2_weeklyText],
      ['claimable','fresh','2/3']);
    assert.equal(Object.keys(sent.get('wide')).some(key=>key.startsWith('_') || key.endsWith('_tipText')),false);
    const cleanSnapshot=snapshotText,legacy=JSON.parse(snapshotText);
    legacy.nickname='private account';legacy.nicknameSource='role';
    for(const row of legacy._entries)row.nickname='private account';
    snapshotText=JSON.stringify(legacy);
    for(const name of ['', '   ', '--', '12345', '１２３４５６７８９', 'UID：100 000 001', 'Name 100000002']){
      repos.UserRepo.getCardRoles=async ids=>(await project(ids)).map(role=>({...role,nickname:name}));
      await daily.pushAllCards(undefined,true);
      for(const packet of sent.values()){
        assert.equal(packet.nickname,'');
        for(let n=1;n<=5;n++)assert.equal(packet['entry'+n+'_nickname'],'');
        assert.doesNotMatch(JSON.stringify(packet),/private account/);
      }
    }
    repos.UserRepo.getCardRoles=async ids=>(await project(ids)).map(role=>({...role,
      nickname:role.gameUid===selectedUid?'  Updated role  ':role.userId===2?'Other role':'Role B'}));
    await daily.pushAllCards(undefined,true);
    assert.equal(sent.get('small').nickname,'Updated role');
    assert.equal(sent.get('small').entry1_nickname,'');
    assert.deepEqual([sent.get('wide').nicknameSource,sent.get('wide').nickname,
      sent.get('wide').entry1_nickname,sent.get('wide').entry2_nickname],['role','Updated role','Other role','Role B']);
    assert.equal(credentialReads,0);
    snapshotText=cleanSnapshot;repos.UserRepo.getCardRoles=project;
    trackedByUser.set(2,[]);assert.equal(await daily.removeCardEntry(2,'100000002'),true);
    assert.equal(sent.get('wide').entryCount,'2');assert.equal(sent.get('wide').entry1_resin,'65');
    assert.equal(sent.get('wide').entry2_nickname,'');assert.equal(sent.get('wide').entry2_resin,'');
    assert.equal(sent.get('wide').entry1_transformerText,'locked');
    for(const field of slotFields)assert.equal(sent.get('wide')['entry2_'+field],'',field);
    Snapshot.remove(1,selectedUid);await daily.pushAllCards(undefined,true);
    assert.equal(sent.get('small').resin,'--','unrelated tracked data cannot become the compact card');
    assert.equal(sent.get('wide').entry1_resin,'65');
    await daily.clearCardSnapshot();
    assert.equal(sent.get('wide').entryCount,'0');
    const widget=fs.readFileSync(path.join(root,'widgets/pages/DailyNoteCard.ets'),'utf8');
    const slots=Array.from(widget.matchAll(/@Local (entry[1-5]_\w+):/g),m=>m[1]);
    assert.equal(slots.length,60);assert.deepEqual(slots.sort(),expectedSlots.slice().sort());
    for(const key of slots)assert.equal(sent.get('wide')[key],'',key);
    assert.deepEqual(['taskState','freshness','weeklyText','transformerText'].map(k=>sent.get('wide')[k]),
      ['unknown','unknown','','']);
    repos.UserRepo.getCardRoles=project;repos.UserRepo.getUserById=readUser;
    users.get(1).roles.pop();trackedByUser.delete(1);trackedByUser.delete(2);
    kit.formProvider.getPublishedRunningFormInfos=running;kit.formProvider.updateForm=publish;
    snapshotText=oldText;
  }
  delayFirstPublish = true;
  const latePublish = DailyNoteService.getInstance().publishCard('fixture-form');
  while (!releasePublish) await tick();
  await Service.stopAndInvalidate(); await DailyNoteService.getInstance().clearCardSnapshot();
  releasePublish(); await latePublish;
  assert.equal(published.at(-1).resin, '--', 'a late old OS form publication is corrected after reset');
  assert.equal(Snapshot.owner().userId, 0);
  snapshotText = '{"nickname":"old-unowned-cache","resin":"200"}';
  assert.equal((await DailyNoteService.getInstance().cardDataForCurrentOwner()).resin, '--', 'legacy unbound snapshots cannot display');
  failSnapshotWrite = true;
  await assert.rejects(() => DailyNoteService.getInstance().clearCardSnapshot(), /storage failure/);
  assert.ok(closeCount > 0, 'file handle closes even when write fails'); failSnapshotWrite = false;

  // System widget update is cache-only; repeated taps and removal never launch a second or detached refresh.
  kit.FormExtensionAbility = class {}; kit.formInfo.FormParam = { IDENTITY_KEY: 'fixture-id-key', DIMENSION_KEY:'size' };
  const Widget = load('widgets/DailyNoteFormExtensionAbility').default;
  const widget = new Widget(); widget.context = {};
  const widgetInit = Service.init, widgetRefresh = Service.refreshWidget, cardPublish = DailyNoteService.getInstance().publishCard;
  let tappedReads = 0, widgetPublished = 0, finishWidget;
  Service.init = async () => {};
  const widgetCalls=[];
  DailyNoteService.getInstance().publishCard = async (id,tip,guard,size,live) => {
    assert.equal(live(),true);widgetCalls.push({id,size,live});widgetPublished++;
  };
  Service.refreshWidget = async (timeout, cancelled) => {
    tappedReads++; await new Promise(resolve => { finishWidget = resolve; });
    return Outcome.of(cancelled() ? 'cancelled' : 'success', '');
  };
  assert.equal(widget.onAddForm({ parameters: { private: 'fixture' } }).resin, '--');
  {
    const loads=[];
    Service.init=async()=>new Promise(resolve=>loads.push(resolve));
    const first=widget.onAddForm({parameters:{'fixture-id-key':'repeat','size':3}});
    assert.equal(first.formDimension,'3');assert.equal(first.resin,'--');
    widget.onRemoveForm('repeat');
    widget.onAddForm({parameters:{'fixture-id-key':'repeat','size':2}});
    loads[0]();await tick();assert.equal(widgetPublished,0);
    loads[1]();await tick();assert.equal(widgetPublished,1);
    assert.equal(widgetCalls[0].size,2);assert.equal(widgetCalls[0].live(),false);
    widget.onUpdateForm('repeat',{size:3});widget.onRemoveForm('repeat');loads[2]();await tick();
    assert.equal(widgetPublished,1,'removed cached refresh cannot republish');
    assert.equal(widget.generations.size,0);assert.equal(widget.dimensions.size,0);
    Service.init=async()=>{};
  }
  widget.onUpdateForm('fixture-form'); await tick(); assert.equal(tappedReads, 0);
  widget.onFormEvent('fixture-form', '{"method":"refresh"}');
  widget.onFormEvent('fixture-form', '{"method":"refresh"}');
  while (!finishWidget) await tick(); assert.equal(tappedReads, 1);
  const beforeSystemUpdate=widgetPublished;
  widget.onUpdateForm('fixture-form',{size:3});await tick();
  assert.equal(widgetPublished,beforeSystemUpdate,'system cache update cannot clobber an active manual refresh');
  widget.onRemoveForm('fixture-form'); const beforeDetached = widgetPublished; finishWidget(); await tick();
  assert.equal(widgetPublished, beforeDetached, 'removed form cannot republish a late response');
  const widgetFinishes = [];
  Service.refreshWidget = async (timeout, cancelled) => {
    tappedReads++; await new Promise(resolve => widgetFinishes.push(resolve));
    return Outcome.of(cancelled() ? 'cancelled' : 'success', '');
  };
  widget.onFormEvent('reused-form', 'refresh'); while (widgetFinishes.length < 1) await tick();
  widget.onRemoveForm('reused-form'); widget.onFormEvent('reused-form', 'refresh');
  while (widgetFinishes.length < 2) await tick();
  const readdedReads = tappedReads; widgetFinishes[0](); await tick();
  widget.onFormEvent('reused-form', 'refresh'); await tick();
  assert.equal(tappedReads, readdedReads, 'old cleanup cannot release a reused form ID newer refresh');
  widgetFinishes[1](); await tick();
  assert.equal(widget.generations.size, 0, 'completed/removed IDs are not retained');
  widget.onFormEvent('fixture-form', 'x'.repeat(1025)); await tick();
  assert.equal(tappedReads, readdedReads, 'oversize events are dropped before parsing');
  Service.init = widgetInit; Service.refreshWidget = widgetRefresh; DailyNoteService.getInstance().publishCard = cardPublish;
  const widgetSource = fs.readFileSync(path.join(root, 'widgets/DailyNoteFormExtensionAbility.ets'), 'utf8');
  assert.doesNotMatch(widgetSource, /restoreSession|completeTokenChain|refreshForCard|Logger|JSON.stringify\(want/);

  // Foreground startup signs only the selected role. The daily timer handles all saved mainland roles.
  await setup(K.SIGN_IN);
  const signService = AutoSignInService.getInstance();
  const selectedAccount = users.get(1);
  const extraRole = UserGameRole.of('500000001', 'cn_qd01', '', 1);
  selectedAccount.roles.push(extraRole);
  const overseas = account(3, '600000001');
  overseas.isOversea = true;
  overseas.roles[0].region = 'os_usa';
  assert.equal(Policy.owns(overseas, '600000001', 'os_usa'), false, 'legacy background bindings cannot send overseas requests');
  users.set(3, overseas);
  now = Date.UTC(2026, 9, 11, 15, 59);
  infoResponse = response(0, { is_sign: false });
  let start = signGets.length;
  await signService.bootstrapAutoSignIn();
  assert.deepEqual(signGets.slice(start), ['100000001']);
  signService.setForeground(true);
  const expectedMidnight = Date.UTC(2026, 9, 11, 16);
  const deadline = [...dailySignTimers.values()][0].at;
  assert.ok(deadline >= expectedMidnight && deadline < expectedMidnight + 60000);
  signService.setForeground(false);
  assert.equal(dailySignTimers.size, 0);
  now = deadline;
  signService.setForeground(true);
  async function fireDailySignIn() {
    const [[id, timer]] = dailySignTimers.entries();
    dailySignTimers.delete(id);
    now = timer.at;
    timer.callback();
    await tick();
  }
  start = signGets.length;
  await fireDailySignIn();
  assert.deepEqual(signGets.slice(start), ['100000001', '500000001', '100000002']);
  assert.equal(selected, 1);
  assert.equal(selectedUid, '100000001');
  assert.equal((await Repo.operation(K.SIGN_IN, 2, '100000002', 'cn_gf01')).completedDay, 'cn_gf01:2026-10-12');

  start = signGets.length;
  const postsBeforeDisable = postCount;
  fetchHook = async () => { autoSign = false; };
  await fireDailySignIn();
  assert.deepEqual(signGets.slice(start), ['100000001']);
  assert.equal(postCount, postsBeforeDisable, 'disabling during status fetch cancels the claim and remaining roles');

  start = signGets.length;
  autoSign = true;
  fetchHook = async () => { users.delete(1); revision++; };
  await fireDailySignIn();
  assert.deepEqual(signGets.slice(start), ['100000001']);
  assert.equal(postCount, postsBeforeDisable, 'a removed account cannot continue an in-flight sweep');
  signService.setForeground(false);
  assert.equal(dailySignTimers.size, 0);
  users.set(1, selectedAccount);

  // Explicitly expanding the saved scope still registers one job per kind and retains the current selection.
  await Service.reset();
  autoSign = true; fetchHook = undefined;
  trackedByUser.set(1, [selectedUid, extraRole.gameUid]);
  trackedByUser.set(2, ['100000002']);
  trackedByUser.set(3, ['600000001']);
  const untrackedRole = UserGameRole.of('100000004', 'cn_gf01', '', 1);
  users.get(2).roles.push(untrackedRole);
  await Service.setEnabled(K.DAILY_NOTE, true, Service.captureBinding(true));
  assert.equal((await Service.getState(K.DAILY_NOTE)).allAccounts(), true);
  assert.equal(tasks.size, 1);
  webhookUrl = 'https://fixture.example/note';
  allowNotifications = true;
  infoResponse = response(0, { current_resin: 190, max_resin: 200 });
  const updatedCards = [];
  const batchVersion=appStorage.get('dailyNoteVersion')??0;
  const batchPublications=published.length;
  DailyNoteService.getInstance().updateCardSnapshot = async function (...args) {
    updatedCards.push(args[2]);
    return originalSnapshotUpdate.apply(this,args);
  };
  let before = noteGets.length;
  await Service.onWorkStart(work(K.DAILY_NOTE));
  assert.deepEqual(noteGets.slice(before).sort(), ['100000001', '100000002', '500000001']);
  assert.deepEqual([...updatedCards].sort(), ['100000001', '100000002', '500000001'], 'tracked entries each refresh their own card slot');
  assert.equal(appStorage.get('dailyNoteVersion'),batchVersion+1,'one background batch notification');
  assert.equal(published.length,batchPublications+1,'one publication for one installed card');
  assert.equal(published.at(-1).resin,'190');
  DailyNoteService.getInstance().updateCardSnapshot = async (note, ownerId, uid) => { updatedCards.push(uid); };
  assert.deepEqual(webhookCalls.map(call => call[1]).sort(), ['100000001', '100000002', '500000001']);
  assert.ok(webhookCalls.every(call => call[0] === webhookUrl && JSON.parse(call[2]).current_resin === 190));
  assert.ok(notificationCalls.some(call => call.title.includes('UID 100000002')));
  assert.match((await Service.getState(K.DAILY_NOTE)).message, /已处理 3 个/);

  // Fencing a selection change requeues the same global scope with a new epoch.
  const oldGlobalWork = work(K.DAILY_NOTE);
  await Service.stopAndInvalidate();
  selected = 2; selectedUid = '100000002'; revision++;
  await Service.reconcile();
  assert.notEqual(work(K.DAILY_NOTE).parameters.epoch, oldGlobalWork.parameters.epoch);
  assert.equal((await Service.getState(K.DAILY_NOTE)).allAccounts(), true);
  assert.equal(tasks.size, 1);
  before = noteGets.length;
  await Service.onWorkStart(oldGlobalWork);
  assert.equal(noteGets.length, before, 'stale epoch cannot send new requests');

  await Service.setEnabled(K.SIGN_IN, true, Service.captureBinding(true));
  assert.equal(tasks.size, 2);
  fetchHook = async uid => { infoResponse = uid === '100000002' ? response(1034) : response(0, { is_sign: false }); };
  start = signGets.length;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.deepEqual(signGets.slice(start).sort(), ['100000001', '100000002', '100000004', '500000001']);
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'partial');
  assert.equal(selected, 2);
  assert.equal(selectedUid, '100000002');

  now += 86400000;
  let releaseAll;
  fetchHook = async () => { await new Promise(resolve => { releaseAll = resolve; }); };
  start = signGets.length;
  const pendingAll = Service.onWorkStart(work(K.SIGN_IN));
  while (!releaseAll) await tick();
  await Service.setEnabled(K.SIGN_IN, false);
  releaseAll();
  await pendingAll;
  assert.equal(signGets.length, start + 1, 'closing a running global task stops remaining roles');
  assert.equal(tasks.size, 1);
  fetchHook = undefined;

  // With a saved token, expired credentials renew once and the retry checks the server state first.
  await setup(K.SIGN_IN);
  selectedAccount.stoken = 'fixture-stored-token';
  infoResponse = response(-100);
  renewHook = async () => { infoResponse = response(0, { is_sign: false }); };
  let getsBeforeRenewal = getCount;
  let postsBeforeRenewal = postCount;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.deepEqual(renewals, [1]);
  assert.equal(getCount, getsBeforeRenewal + 2);
  assert.equal(postCount, postsBeforeRenewal + 1);
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'success');

  await setup(K.SIGN_IN);
  signResponse = response(-100);
  renewHook = async () => { infoResponse = response(0, { is_sign: true }); };
  getsBeforeRenewal = getCount;
  postsBeforeRenewal = postCount;
  await Service.onWorkStart(work(K.SIGN_IN));
  assert.equal(renewals.length, 2);
  assert.equal(getCount, getsBeforeRenewal + 2);
  assert.equal(postCount, postsBeforeRenewal + 1, 'a retry never posts again once the server reports success');
  assert.equal((await Service.getState(K.SIGN_IN)).status, 'already_signed');

  await setup(K.SIGN_IN);
  infoResponse = response(-100);
  let releaseRenewal;
  renewHook = () => new Promise(resolve => { releaseRenewal = resolve; });
  getsBeforeRenewal = getCount;
  postsBeforeRenewal = postCount;
  const pendingRenewal = Service.onWorkStart(work(K.SIGN_IN));
  while (!releaseRenewal) await tick();
  await Service.setEnabled(K.SIGN_IN, false);
  releaseRenewal();
  await pendingRenewal;
  assert.equal(getCount, getsBeforeRenewal + 1);
  assert.equal(postCount, postsBeforeRenewal);
  selectedAccount.stoken = '';
  renewHook = undefined;

  const daily = DailyNoteService.getInstance();
  DailyNoteService.delay = async () => {};
  keepTrackedNoteRecords = true;
  selected = 1;
  selectedUid = '100000001';
  users.get(1).ltoken = 'note-ltoken-1';
  users.get(2).ltoken = 'note-ltoken-2';
  users.get(2).roles.push(UserGameRole.of(selectedUid, 'cn_gf01', '另一账号的角色', 1));
  trackedByUser.set(2, ['100000002', selectedUid]);
  infoResponse = response(0, { current_resin: 75, max_resin: 200, max_home_coin: 2400 });
  const fullUsers=repos.UserRepo.getAllUsers;
  repos.UserRepo.getAllUsers=()=>{throw Error('display must not load account credentials');};
  const initialTracked = await daily.trackedEntries();
  repos.UserRepo.getAllUsers=fullUsers;
  assert.deepEqual(Array.from(initialTracked, row => `${row.userId}:${row.uid}`).sort(),
    ['1:100000001', '1:500000001', '2:100000001', '2:100000002']);
  assert.ok(initialTracked.every(row => row.record === undefined));
  for (const entry of initialTracked) {
    const role = users.get(entry.userId).roles.find(role => role.gameUid === entry.uid);
    assert.deepEqual([entry.nickname, entry.region, entry.level], [role.nickname, role.region, role.level],
      'tracked card metadata comes from its owning game role, including equal UIDs in different accounts');
  }

  const readsBefore=noteRequests.length, savedCount=persisted.length;
  await assert.rejects(daily.refresh('100000099'),/国服角色/);
  const delayed=daily.refresh(selectedUid);selected=2;revision++;
  await assert.rejects(delayed,/角色已切换/);
  assert.equal(noteRequests.length,readsBefore,'switching before dispatch cannot send the old UID as the new user');
  selected=1;revision++;
  noteHook=async()=>{selected=2;revision++;};
  await assert.rejects(daily.refresh(selectedUid),/账号已变化/);
  assert.equal(persisted.length,savedCount,'foreground requests are cancelled when their presenting session ends');
  selected=1;revision++;
  noteHook = undefined;
  await daily.refresh(selectedUid);
  assert.equal(persisted.at(-1).id,1);assert.equal(persisted.at(-1).uid,selectedUid);
  const requested=noteRequests.length,priorUi=uiCalls;
  noteVerification=async()=>{infoResponse=response(0,{current_resin:75,max_resin:200,max_home_coin:2400});return 'fixture-resolution';};
  infoResponse=response(1034);await daily.refresh(selectedUid);
  assert.equal(uiCalls,priorUi+1);assert.equal(noteRequests.length,requested+2);
  assert.deepEqual(noteRequests.at(-2).headers,{});
  assert.deepEqual(noteRequests.at(-1).headers,{'x-rpc-challenge':'fixture-resolution'});
  infoResponse=response(1034);
  noteVerification=async()=>{selected=2;revision++;return 'late-resolution';};
  await assert.rejects(daily.refresh(selectedUid),/已变化|切换/);
  assert.equal(noteRequests.length,requested+3,'old verification must not retry in the next account');
  selected=1;revision++;noteVerification=undefined;
  infoResponse=response(0,{current_resin:75,max_resin:200,max_home_coin:2400});
  noteHook = async () => { selected = 2; revision++; };
  await daily.refreshTrackedEntry(1, selectedUid);
  assert.equal(persisted.at(-1).id, 1, 'switching accounts mid-request retains the originating cache owner');
  assert.match(noteRequests.at(-1).cookie, /ltoken=note-ltoken-1/);
  assert.equal(trackedNoteRecords.has('2:100000001'), false);

  noteHook = undefined;
  const trackedStart = noteRequests.length;
  const total = await daily.refreshTrackedList();
  assert.equal(total.total, 4);
  assert.equal(total.succeeded, 4);
  assert.deepEqual(noteRequests.slice(trackedStart).map(request =>
    `${request.uid}:${request.cookie.includes('note-ltoken-1') ? 1 : 2}`).sort(),
    ['100000001:1', '100000001:2', '100000002:2', '500000001:1']);
  assert.ok((await daily.trackedEntries()).every(row => row.record !== undefined));
  assert.equal(selected, 2);
  assert.equal(selectedUid, '100000001');

  const { DailyNoteViewModel } = load('viewmodel/DailyNoteViewModel');
  const noteView = new DailyNoteViewModel();
  assert.equal(await noteView.openUidSettings(2, selectedUid), true);
  assert.equal(noteView.settingsResinMax, 200);
  assert.equal(noteView.settingsHomeMax, 2400);
  selected = 1; revision++;
  await Promise.all([noteView.setUidResinThreshold(0), noteView.setUidHomeThreshold(2400)]);
  await noteView.setUidResinThreshold(201);
  await noteView.setUidHomeThreshold(-1);
  assert.equal(thresholdWrites.length, 2);
  assert.deepEqual(thresholdWrites.at(-1), { id: 2, uid: '100000001', resin: 0, home: 2400 });
  assert.equal(trackedNoteRecords.get('1:100000001').resinNotifyThreshold, 120);

  const savedBeforeUntrack = persisted.length;
  noteHook = async () => { trackedByUser.set(1, [extraRole.gameUid]); };
  await assert.rejects(daily.refreshTrackedEntry(1, selectedUid), /已停止追踪/);
  assert.equal(persisted.length, savedBeforeUntrack);
  noteHook = undefined;

  // OS identifiers and parameters remain opaque; no service/module privileged background mode.
  for (const task of starts) {
    assert.equal(JSON.stringify(task).includes('100000001'), false);
    assert.equal(JSON.stringify(task).includes('fixture'), false);
  }
  const moduleText = fs.readFileSync(path.join(root, '../module.json5'), 'utf8');
  assert.match(moduleText, /"type": "workScheduler"/); assert.doesNotMatch(moduleText, /KEEP_BACKGROUND_RUNNING/);
  console.log('background-tasks: PASS (scheduler, owned tracked refresh and per-role thresholds)');
})().catch(error => { console.error(error); process.exitCode = 1; });
