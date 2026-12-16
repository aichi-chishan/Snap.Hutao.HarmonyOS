// Real GachaRepo and in-memory SQLite. Pause native boundaries to exercise the page's request ownership.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const { harness, A, B, row, seedItems, plain } = require('./helpers/uigf-harness.cjs');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const turn = () => new Promise(resolve => setImmediate(resolve));

function fixture(t, count = 1) {
  const h = harness();
  t.after(() => h.db.close());
  const restore = h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const state = { locale: 'zh-Hans', calls: [], reads: [], gates: new Map(), warnings: [], checks: 0,
    timers: new Map(), serial: 0, loads: [], left: 0, snapshots: [], backs: 0, copies: [], toasts: 0 };
  const pause = stage => {
    let release;
    const promise = new Promise(resolve => { release = resolve; });
    const gate = { promise, release, entered: false };
    state.gates.set(stage, gate);
    return gate;
  };
  const step = async stage => {
    state.calls.push(stage);
    const gate = state.gates.get(stage);
    if (gate) {
      gate.entered = true;
      state.gates.delete(stage);
      await gate.promise;
    }
  };
  const flush = async () => {
    const batch = [...state.timers.values()];
    state.timers.clear();
    for (const invoke of batch) invoke();
    await turn();
  };
  h.db.prepare('INSERT INTO gacha_archives(id,uid,is_selected) VALUES(?,?,?)').run(7, A, 0);
  h.db.prepare('INSERT INTO gacha_archives(id,uid,is_selected) VALUES(?,?,?)').run(8, B, 1);
  const { GachaItem } = h.load('model/GachaItem');
  const items = Array.from({ length: count }, (_, index) => {
    const item = GachaItem.fromServer(row(String(index + 1), { uid: A, item_id: 10000046, name: '胡桃' }));
    item.archiveId = 7;
    return item;
  });
  seedItems(h.db, items);
  const modules = {
    'data/repo/GachaRepo': { GachaRepo: {
      async findArchive(uid) {
        const archive = await h.repo.findArchive(uid);
        await step('lookup');
        return state.override ?? archive;
      },
      async getItemsByArchive(id, check, stamp, expectedUid) {
        state.reads.push([id, stamp.id, stamp.uid, stamp.restoreVersion, expectedUid]);
        await step('items');
        const result = await h.repo.getItemsByArchive(id, () => {
          state.checks++;
          state.onCheck?.();
          check();
        }, stamp, expectedUid);
        if (state.otherRow) result[0].archiveId = 8;
        return result;
      }
    } },
    'service/LocalizedGameDataService': { LocalizedGameDataService: { current: () => state.locale } },
    'service/GachaItemIdentityService': { GachaItemIdentityService: {
      async forDisplay(rows) { await step('identity'); return rows; }
    } },
    'service/WikiMetaService': { WikiMetaService: {
      async getGachaEvents() {
        await step('events');
        return [{ type: 400, from: Date.parse('2026-10-04T00:00:00Z'), to: Date.parse('2026-10-06T00:00:00Z'),
          upOrange: [10000046], upPurple: [] }];
      },
      async getAvatars() {
        const name = state.locale === 'en' ? 'Hu Tao' : '胡桃';
        await step('avatar');
        return [{ id: 10000046, name }];
      }
    } },
    'service/GachaHistoryService': { GachaHistoryService: { getInstance: () => ({
      async buildFromItems(_items, _events, _timezone, _empty, _drops, _index, current) {
        state.bannerOwner = current;
        await step('history');
        return [];
      }
    }) } },
    'service/WishHistoryService': { WishHistoryService: { dateText: () => '2026-10-05' } },
    'data/repo/SpiralAbyssRepo': { SpiralAbyssRepo: { async listHistory() { await step('abyss'); return []; } } },
    'data/repo/RoleCombatRepo': { RoleCombatRepo: {
      async visitHistory(uid, region, visit, current) { await step('theater'); }
    } },
    'data/repo/HardChallengeRepo': { HardChallengeRepo: {
      async visitHistory(uid, region, visit, current) { await step('hard'); }
    } },
    'common/Constants': { RegionUtil: { regionOfUid: () => 'cn_gf01' } },
    'common/Logger': { Logger: { warn(_tag, message) { state.warnings.push(message); } } },
    'common/UiSurface': { UiSurface: { dialogMaterial: () => undefined } },
    'viewmodel/AiWorkspaceViewModel': { AiWorkspaceViewModel: class {
      async load(uid, snapshot) { state.loads.push([uid, snapshot]); }
      setSnapshot(full, compact) { state.snapshots.push([full, compact]); }
      leave() { state.left++; }
    } },
    '@kit.BasicServicesKit': { pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain', createData: (_mime, data) => data,
      getSystemPasteboard: () => ({ setData: async data => { state.copies.push(data); await step('copy'); } }) } }
  };
  function load(name) {
    if (modules[name]) return modules[name];
    if (!['pages/AccountInsightsPage', 'service/AccountInsightsService'].includes(name)) return h.load(name);
    let source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
    if (name === 'pages/AccountInsightsPage') {
      source = source.slice(0, source.indexOf('  @Builder')).replace('@Component\nexport struct', 'export class') + '}';
    }
    const out = ts.transpileModule(source, { compilerOptions: {
      module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true
    }, reportDiagnostics: true });
    assert.equal(out.diagnostics.length, 0, name);
    const exports = modules[name] = {};
    vm.runInNewContext(out.outputText, { exports,
      require: id => load(id.startsWith('.') ? path.posix.join(path.posix.dirname(name), id) : id),
      State() {}, Prop() {}, Watch: () => () => {}, StorageProp: () => () => {}, $r: key => key,
      setTimeout(callback) { state.timers.set(++state.serial, callback); return state.serial; },
      clearTimeout(id) { state.timers.delete(id); }
    }, { filename: name + '.ets' });
    return exports;
  }
  const service = load('service/AccountInsightsService').AccountInsightsService.getInstance();
  const page = new (load('pages/AccountInsightsPage').AccountInsightsPage)();
  page.currentUid = A;
  page.ownerId = 1;
  page.loggedIn = true;
  page.getUIContext = () => ({ getRouter: () => ({ back: () => { state.backs++; } }),
    getPromptAction: () => ({ showToast: () => { state.toasts++; } }) });
  return { h, page, state, service, restore, pause, flush };
}

test('a UID lookup is read-only, uses only the requested archive and carries its restore stamp through iteration', async t => {
  const { h, service, state } = fixture(t);
  const before = h.snapshot();
  assert.equal(await h.repo.findArchive(''), undefined);
  assert.equal(await h.repo.findArchive('100000003'), undefined);
  assert.equal((await service.build('')).series.length, 0);
  assert.equal((await service.build(A, () => false)).series.length, 0);
  assert.deepEqual(state.calls, []);
  const data = await service.build(A);
  assert.equal(data.featuredChart.points[0].period, '胡桃');
  assert.deepEqual(state.reads, [[7, 7, A, 0, A]]);
  assert.deepEqual(h.state.readIds, [7]);
  assert.equal(typeof state.bannerOwner, 'function');
  assert.deepEqual(h.snapshot(), before);
  assert.equal(h.state.resultSets, h.state.closedSets);
  assert.deepEqual(state.warnings, []);
});

test('wrong headers, row owners and a reused ID never become chart or anonymous data', async t => {
  const { h, state, service, pause } = fixture(t);
  for (const override of [{ id: 7, uid: B, restoreVersion: 0 }, { id: 7, uid: A, restoreVersion: 9 }]) {
    state.override = override;
    const data = await service.build(A);
    assert.deepEqual(plain(data.failedSources), ['祈愿']);
    assert.equal(data.series.length, 0);
    assert.equal(data.wishStatistics, undefined);
    assert.equal(state.reads.length, 0);
  }
  state.override = undefined;
  state.otherRow = true;
  assert.equal((await service.build(A)).series.length, 0);
  state.otherRow = false;
  const gate = pause('items');
  const pending = service.build(A);
  await turn();
  assert.ok(gate.entered);
  h.db.prepare('UPDATE gacha_archives SET uid=? WHERE id=?').run('100000003', 7);
  gate.release();
  const result = await pending;
  assert.equal(result.series.length, 0);
  assert.equal(result.wishStatistics, undefined);
  assert.deepEqual(plain(result.failedSources), ['祈愿']);
  assert.equal(h.state.resultSets, h.state.closedSets);
  assert.ok(state.warnings.every(text => !text.includes(A) && !text.includes(B)));
});

test('cancellation at every async boundary stops later families and discards partial results', async t => {
  const { h, service, state, pause } = fixture(t);
  const stages = ['lookup', 'items', 'identity', 'events', 'avatar', 'history', 'abyss', 'theater', 'hard'];
  for (const [index, stage] of stages.entries()) {
    state.calls = [];
    let active = true;
    const gate = pause(stage);
    const pending = service.build(A, () => active);
    await turn();
    assert.ok(gate.entered, stage);
    active = false;
    gate.release();
    const bundle = await pending;
    assert.deepEqual(state.calls, stages.slice(0, index + 1), stage);
    assert.equal(bundle.series.length, 0);
    assert.equal(bundle.wishStatistics, undefined);
    assert.equal(bundle.featuredChart, undefined);
    assert.deepEqual(plain(bundle.failedSources), []);
    if (stage === 'history') assert.equal(state.bannerOwner(), false);
  }
  assert.deepEqual(state.warnings, []);
  assert.equal(h.state.resultSets, h.state.closedSets);
});

test('a hidden 2048-pull read stops at the first yield and closes the native cursor', async t => {
  const { h, state, service } = fixture(t, 2048);
  let active = true;
  state.onCheck = () => { if (state.checks === 2) active = false; };
  const result = await service.build(A, () => active);
  assert.equal(state.checks, 2);
  assert.equal(result.series.length, 0);
  assert.deepEqual(state.calls, ['lookup', 'items']);
  assert.equal(h.state.resultSets, h.state.closedSets);
  assert.deepEqual(state.warnings, []);
});

test('background and hidden routes defer work and coalesce notifications on return without resetting AI drafts', async t => {
  const { page, state, flush } = fixture(t);
  page.foreground = false;
  page.aboutToAppear();
  page.onPageShow();page.reload();
  assert.equal(state.timers.size, 0);
  page.routeVisible = false;page.foreground = true;page.onRouteVisibility();
  page.localeVersion++;page.onSourcesChanged();page.wishVersion++;page.onSourcesChanged();
  assert.deepEqual(state.loads, []);assert.deepEqual(state.calls, []);
  page.routeVisible = true;page.onRouteVisibility();page.onPageShow();
  page.ownerId++;page.onSourcesChanged();page.challengeVersion++;page.onSourcesChanged();
  assert.equal(state.timers.size, 1);
  await flush();
  assert.equal(page.bundle.featuredChart.points[0].period, '胡桃');
  assert.deepEqual(state.loads, [[A, '']]);
  const initial = state.calls.length;
  page.foreground = false;page.onRouteVisibility();
  assert.equal(page.snapshot, '');assert.equal(page.bundle, undefined);
  assert.deepEqual(state.snapshots.at(-1), ['', '']);
  state.locale = 'en';
  page.localeVersion++;page.onSourcesChanged();page.restoreVersion++;page.onSourcesChanged();page.reload();
  await flush();
  assert.equal(state.calls.length, initial);
  page.foreground = true;page.onRouteVisibility();page.onPageShow();await flush();
  assert.equal(state.calls.length, initial * 2);
  assert.equal(page.bundle.featuredChart.points[0].period, 'Hu Tao');
  assert.equal(state.left, 0);assert.equal(state.loads.length, 1);
  page.aboutToDisappear();assert.equal(state.left, 1);
});

test('a late old language or data read cannot replace a fresh same-UID chart, snapshots or busy state', async t => {
  const { page, state, flush, pause } = fixture(t);
  const stale = pause('avatar');
  page.aboutToAppear();await flush();
  assert.ok(stale.entered);assert.equal(page.loading, true);
  state.locale = 'en';page.localeVersion++;page.onSourcesChanged();
  page.profileName = 'fixture profile';page.onSourcesChanged();
  page.profileAvatar = 'fixture portrait';page.onSourcesChanged();
  page.wishVersion++;page.onSourcesChanged();
  const fresh = pause('history');await flush();
  assert.ok(fresh.entered);
  stale.release();await turn();
  assert.equal(page.loading, true);assert.equal(page.bundle, undefined);assert.equal(state.snapshots.length, 0);
  fresh.release();await turn();
  assert.equal(page.loading, false);assert.equal(page.bundle.featuredChart.points[0].period, 'Hu Tao');
  assert.equal(state.snapshots.length, 1);
  const [full, compact] = state.snapshots[0];
  assert.equal(full, page.snapshot);
  assert.ok(!full.includes(A) && !full.includes('fixture profile') && !full.includes('fixture portrait'));
  assert.ok(JSON.parse(full).series.every(s => s.periods));
  assert.ok(JSON.parse(compact).series.every(s => !s.periods));
  const old = pause('abyss');page.reload();await flush();assert.ok(old.entered);
  page.challengeVersion++;page.onSourcesChanged();await flush();
  const published = page.bundle;
  const snapshots = state.snapshots.length;
  old.release();await turn();
  assert.equal(page.bundle, published);assert.equal(state.snapshots.length, snapshots);
});

test('restore and locale changes before notification block publication and copying, including a same-ID replacement', async t => {
  const { page, state, restore, flush, pause } = fixture(t);
  const gate = pause('history');page.aboutToAppear();await flush();
  assert.ok(gate.entered);restore.begin();restore.finish(true);gate.release();await turn();
  assert.equal(page.bundle, undefined);assert.equal(page.snapshot, '');assert.equal(page.loading, false);
  page.restoreVersion++;page.onSourcesChanged();await flush();
  assert.equal(state.reads.at(-1)[3], 1);assert.ok(page.snapshot);
  state.locale = 'en';await page.copySnapshot();assert.deepEqual(state.copies, []);
  page.localeVersion++;page.onSourcesChanged();await flush();
  const copy = pause('copy');const pending = page.copySnapshot();await turn();assert.ok(copy.entered);
  page.onPageHide();copy.release();await pending;
  assert.equal(state.toasts, 0);assert.equal(state.copies.length, 1);
  page.onPageShow();await flush();restore.begin();await page.copySnapshot();
  assert.equal(state.copies.length, 1);restore.finish(false);
  await page.copySnapshot();assert.equal(state.copies.length, 2);assert.equal(state.toasts, 1);
});

test('UID replacement and detach cancel old callbacks, close once and never load a missing UID', async t => {
  const { page, state, flush, pause } = fixture(t);
  page.currentUid = '';page.aboutToAppear();await flush();
  assert.deepEqual(state.calls, []);assert.deepEqual(state.loads, []);page.aboutToDisappear();
  page.currentUid = A;page.aboutToAppear();
  const timer = [...state.timers.values()][0];
  page.aboutToDisappear();page.aboutToAppear();timer();assert.equal(state.timers.size, 1);
  const gate = pause('events');await flush();assert.ok(gate.entered);
  page.routeVisible = false;page.onRouteVisibility();page.currentUid = B;page.onUidChanged();
  assert.equal(state.backs, 0);assert.equal(state.left, 1);
  gate.release();await turn();
  assert.equal(page.bundle, undefined);assert.equal(page.snapshot, '');assert.equal(state.snapshots.length, 0);
  page.routeVisible = true;page.onRouteVisibility();page.onPageShow();await flush();
  assert.equal(state.backs, 1);assert.equal(state.loads.length, 1);
  page.aboutToDisappear();page.aboutToAppear();await flush();
  assert.equal(page.insightUid, B);assert.equal(state.loads.at(-1)[0], B);
  assert.equal(page.bundle.series.length, 0);assert.equal(page.loading, false);
});
