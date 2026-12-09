// CalculateService 与上游 CalculateClient 形态对齐锁定测试。
// 上游（Remastered CalculateClient.cs）：Default 配置、无 DS、无 1034 重试；
// BatchCompute = CookieType.CookieToken|LToken（CN v2 三件套×2）、WebStaticReferer；
// 同步接口 = CookieToken、WebStaticReferer；端点见 ApiEndpoints.csv。
// 本测试执行真实 CalculateService（仅网络边界与 User 构造为 fixture）。
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const REAL_CACHE = new Map();

function loadRealModule(relative) {
  const file = path.resolve(root, relative.endsWith('.ets') ? relative : relative + '.ets');
  if (REAL_CACHE.has(file)) return REAL_CACHE.get(file).exports;
  const result = ts.transpileModule(fs.readFileSync(file, 'utf8'),
    { fileName: file.replace('.ets', '.ts'), compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true }, reportDiagnostics: true });
  assert.equal(result.diagnostics.length, 0, file);
  const module = { exports: {} };
  REAL_CACHE.set(file, module);
  vm.runInNewContext('(function(require,module,exports){' + result.outputText + '\n})',
    { Error, Date, Map, Set, Number, Array, JSON, console })(id => {
      if (id.startsWith('.')) {
        const dep = path.posix.normalize(path.posix.join(path.posix.dirname(relative), id));
        if (dep === 'model/UserGameRole' || dep === 'model/ApiResponse') return loadRealModule(dep);
        return {};
      }
      return {};
    }, module, module.exports);
  return module.exports;
}

function harness(options = {}) {
  const state = {
    sent: [],
    riskCalls: 0,
    response: options.response || (async () => ({ retcode: 0, success: true, data: { items: [], overall_consume: [] } })),
  };
  const { User } = loadRealModule('model/User');
  const user = new User();
  user.id = 1;
  user.isOversea = options.oversea === true;
  const cookieParts = options.oversea === true
    ? 'account_id= oversea-acc; cookie_token=oversea-ct; ltuid=oversea-lt; ltoken=oversea-ltk; stuid=1; stoken=st; mid=m1'
    : 'account_id_v2=acc42; account_mid_v2=mid42; cookie_token_v2=ctok42; ltuid_v2=lt42; ltmid_v2=ltmid42; ltoken_v2=ltok42; stuid_v2=1; stoken_v2=st42';
  user.applyCookie(cookieParts);
  if (options.oversea === true) {
    user.accountId = 'oversea-acc'; user.cookieToken = 'oversea-ct';
    user.ltuid = 'oversea-lt'; user.ltoken = 'oversea-ltk';
  }
  const sent = state.sent;
  const client = {
    async get(url, headers) { sent.push({ method: 'GET', url, headers, body: undefined }); return state.response(url, headers, undefined); },
    async postJson(url, body, headers) { sent.push({ method: 'POST', url, headers, body }); return state.response(url, headers, body); },
  };
  const risk = { calls: 0, async tryResolveRisk() { risk.calls++; state.riskCalls++; return ''; } };
  const mocks = {
    ApiClient: { getInstance: () => client },
    HoyolabClient: {
      merge: (a, b) => ({ ...a, ...b }),
      getBaseHeaders: () => ({ 'x-rpc-client_type': '5', 'x-rpc-app_version': 'test' }),
      passportHeaders: () => ({}),
    },
    DsSigner: {
      nowTimestamp: () => 1,
      randomNumber: () => '100001',
      sortQuery: () => '',
      signGen2: async () => '1,100001,fixture',
      signGen1: async () => '1,100001,fixture',
    },
    RiskVerifier: risk,
    RiskControlError: class extends Error {},
    UserService: { getInstance: () => ({ getCurrentUser: () => user }) },
    CharacterService: { getInstance: () => ({ async fetchDetail() { return []; } }) },
    SkillLevelService: { referenceSkills: () => [] },
    AvatarSkillReference: class {},
    WikiMetaService: { getWeapons: async () => [] },
    Logger: { info() {}, warn() {} },
    PreferencesStore: { getDeviceFp: () => 'fixture-fp', getDeviceId: () => 'fixture-device' },
  };
  const cache = new Map();
  function load(relative) {
    const file = path.resolve(root, relative.endsWith('.ets') ? relative : relative + '.ets');
    if (cache.has(file)) return cache.get(file).exports;
    const source = fs.readFileSync(file, 'utf8');
    const result = ts.transpileModule(source,
      { fileName: file.replace('.ets', '.ts'), compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true }, reportDiagnostics: true });
    assert.equal(result.diagnostics.length, 0, file);
    const module = { exports: {} };
    cache.set(file, module);
    function requireLocal(name) {
      if (mocks[name]) return mocks[name];
      const key = path.basename(name);
      if (mocks[key]) return { [key]: mocks[key] };
      if (name.endsWith('/Constants') || name.endsWith('common/Constants')) return loadRealModule('common/Constants');
      if (name.endsWith('/PromoteState')) return loadRealModule('model/PromoteState');
      if (name.endsWith('/Calculate')) return loadRealModule('model/Calculate');
      if (name.endsWith('/CharacterData')) return { CharacterDetail: class {} };
      if (name.endsWith('/User')) return loadRealModule('model/User');
      throw new Error('unmocked: ' + name);
    }
    vm.runInNewContext('(function(require,module,exports){' + result.outputText + '\n})',
      { Error, Date, Map, Set, Number, Array, JSON, console },
      )(requireLocal, module, module.exports);
    return module.exports;
  }
  const { CalculateService, CalAvatarDelta } = load('service/CalculateService');
  return { state, user, service: CalculateService.getInstance(), CalAvatarDelta, CalculateService, risk };
}

test('batchCompute: no DS header, CookieToken+LToken CN v2 cookie, webstatic referer, CN endpoint without inventory scope', async () => {
  const h = harness();
  const delta = new h.CalAvatarDelta();
  delta.avatarId = 10000002; delta.levelCurrent = 1; delta.levelTarget = 90;
  delta.elementAttrId = 1; delta.avatarPromoteLevel = 0;
  await h.service.batchCompute([delta]);
  assert.equal(h.state.sent.length, 1);
  const req = h.state.sent[0];
  assert.equal(req.method, 'POST');
  assert.equal(req.url, 'https://api-takumi.mihoyo.com/event/e20200928calculate/v3/batch_compute');
  assert.equal(req.headers.DS, undefined);
  assert.equal(req.headers['x-rpc-challenge'], undefined);
  assert.equal(h.state.riskCalls, 0);
  // CookieType.Cookie = CookieToken | LToken（CN v2 三件套 ×2），无 v1 键
  const cookie = req.headers.Cookie;
  assert.equal(cookie, 'account_id_v2=acc42; account_mid_v2=mid42; cookie_token_v2=ctok42; ltuid_v2=lt42; ltmid_v2=ltmid42; ltoken_v2=ltok42');
  assert.equal(req.headers.Referer, 'https://webstatic.mihoyo.com/');
  assert.equal(req.headers['x-rpc-device_fp'], 'fixture-fp');
  const body = JSON.parse(req.body);
  assert.equal(body.items.length, 1);
  assert.equal('uid' in body, false);
  assert.equal('region' in body, false);
});

test('batchCompute with inventoryUid keeps explicit uid/region scope and still sends no DS', async () => {
  const h = harness();
  const delta = new h.CalAvatarDelta();
  delta.avatarId = 10000002; delta.levelCurrent = 1; delta.levelTarget = 90;
  await h.service.batchCompute([delta], '100000001');
  const req = h.state.sent[0];
  assert.equal(req.headers.DS, undefined);
  const body = JSON.parse(req.body);
  assert.equal(body.uid, '100000001');
  assert.equal(body.region, 'cn_gf01');
});

test('batchCompute oversea user uses oversea endpoint and act referer', async () => {
  const h = harness({ oversea: true });
  const delta = new h.CalAvatarDelta();
  delta.avatarId = 10000002; delta.levelCurrent = 1; delta.levelTarget = 90;
  await h.service.batchCompute([delta]);
  const req = h.state.sent[0];
  assert.equal(req.url, 'https://sg-public-api.hoyolab.com/event/e20200928calculate/v3/batch_compute');
  assert.equal(req.headers.Referer, 'https://act.hoyolab.com/');
  assert.equal(req.headers.DS, undefined);
  // 海外 CookieToken = account_id+cookie_token（v1），LToken = ltuid+ltoken（v1）
  assert.equal(req.headers.Cookie, 'account_id=oversea-acc; cookie_token=oversea-ct; ltuid=oversea-lt; ltoken=oversea-ltk');
});

test('batchCompute 1034 surfaces as error without risk verification or replay (upstream has no retry branch)', async () => {
  const h = harness({ response: async () => ({ retcode: 1034, success: false, message: 'risk control', data: undefined }) });
  const delta = new h.CalAvatarDelta();
  delta.avatarId = 10000002; delta.levelCurrent = 1; delta.levelTarget = 90;
  await assert.rejects(h.service.batchCompute([delta]));
  assert.equal(h.state.sent.length, 1);
  assert.equal(h.state.riskCalls, 0);
});

test('fetchPromoteLevels sync list uses CookieToken-only cookie and no risk replay', async () => {
  const h = harness({
    response: async () => ({ retcode: 0, success: true, data: { list: [{ id: 10000002, promote_level: 3 }] } }),
  });
  const levels = await h.service.fetchPromoteLevels('100000001');
  assert.equal(levels.get(10000002), 3);
  assert.equal(h.state.sent.length, 1);
  const req = h.state.sent[0];
  assert.equal(req.method, 'POST');
  assert.equal(req.url, 'https://api-takumi.mihoyo.com/event/e20200928calculate/v1/sync/avatar/list');
  // CookieType.CookieToken only（CN v2 三件套中的 cookie_token 组）
  assert.equal(req.headers.Cookie, 'account_id_v2=acc42; account_mid_v2=mid42; cookie_token_v2=ctok42');
  assert.equal(req.headers.DS, undefined);
  assert.equal(h.state.riskCalls, 0);
});

test('fetchPromoteLevels 1034 surfaces as error without replay', async () => {
  const h = harness({ response: async () => ({ retcode: 1034, success: false, message: 'risk', data: undefined }) });
  await assert.rejects(h.service.fetchPromoteLevels('100000001'));
  assert.equal(h.state.sent.length, 1);
  assert.equal(h.state.riskCalls, 0);
});
