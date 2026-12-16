const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const UID_A = '100000001';
const UID_B = '100000002';
const ALPHA = 10000021;
const BETA = 10000046;
const GAMMA = 10000049;

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((success, failure) => { resolve = success; reject = failure; });
  return { promise, resolve, reject };
}

const turn = () => new Promise(resolve => setImmediate(resolve));

function harness() {
  const listCache = new Map();
  const detailCache = new Map();
  const lists = [];
  const batches = [];
  const individual = [];
  const cacheReads = [];
  const account = {
    id: 1,
    isOversea: false,
    hasCookie: () => true,
    roles: [UID_A, UID_B].map(gameUid => ({ gameUid, region: 'cn_gf01', userId: 1 })),
  };
  const session = { revision: 1, pending: false, account };
  const sessionListeners = new Set();
  const users = {
    sessionRevision: () => session.revision,
    isSessionTransitionPending: () => session.pending,
    getCurrentUser: () => session.pending ? undefined : session.account,
    addSessionRevisionListener(listener) {
      sessionListeners.add(listener);
      return () => { sessionListeners.delete(listener); };
    },
  };
  const service = {
    getCachedRoster(uid) {
      cacheReads.push(uid);
      if (session.pending || !session.account?.roles.some(row=>row.gameUid===uid)) return undefined;
      return {items:listCache.get(uid)??[], details:new Map((detailCache.get(uid)??[]).map(detail=>[detail.id,detail]))};
    },
    fetchList(uid, _challenge, isCurrent) {
      const result = deferred();
      lists.push({ uid, isCurrent, ...result });
      return result.promise;
    },
    fetchDetailBatches(uid, ids, onBatch, isCurrent) {
      const result = deferred();
      batches.push({ uid, ids: Array.from(ids), onBatch, isCurrent, ...result });
      return result.promise;
    },
    async fetchDetail(uid, ids) {
      individual.push({ uid, ids: Array.from(ids) });
      return [];
    },
  };
  const dependencies = {
    GameDataService: { GameDataService: {} },
    LocalizedGameDataService: { LocalizedGameDataService: {} },
    ItemReferenceService: { ItemReferenceService: {} },
    CharacterService: { CharacterService: { getInstance: () => service } },
    UserService: { UserService: { getInstance: () => users } },
    BackpackScoreService: { BackpackScoreService: { characterOptions: () => [] } },
    WikiMetaService: { WikiMetaService: { avatarOf: () => undefined, weaponOf: () => undefined } },
    RiskVerifier: { RiskControlError: class extends Error {} },
    RiskUiHelper: { RiskUiHelper: { consumePendingChallenge: () => '' } },
    Logger: { Logger: { info() {}, warn() {} } },
  };
  const modules = new Map();
  function load(file) {
    if (modules.has(file)) return modules.get(file).exports;
    const result = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
      fileName: file.replace(/\.ets$/, '.ts'),
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true },
      reportDiagnostics: true,
    });
    assert.equal(result.diagnostics.length, 0, file);
    const module = { exports: {} };
    modules.set(file, module);
    const requireLocal = id => dependencies[id.split('/').at(-1)] ??
      load(path.resolve(path.dirname(file), id + '.ets'));
    vm.runInNewContext(`(function(require,module,exports){${result.outputText}\n})`, { Observed: value => value })(
      requireLocal, module, module.exports);
    return module.exports;
  }

  const { CharacterViewModel } = load(path.join(root, 'viewmodel/CharacterViewModel.ets'));
  const { CharacterListItem, CharacterDetail } = load(path.join(root, 'model/CharacterData.ets'));
  const model = new CharacterViewModel();
  return {
    model, listCache, detailCache, lists, batches, individual, cacheReads, session,
    item: id => Object.assign(new CharacterListItem(), { id }),
    detail: (id, name) => Object.assign(new CharacterDetail(), { id, name }),
    transition(pending) {
      session.pending = pending;
      session.revision++;
      for (const listener of Array.from(sessionListeners)) { listener(session.revision); }
    },
    activate() {
      const updates = [];
      model.activate(() => updates.push({
        roster: Array.from(model.items, item => item.id),
        selected: model.selectedId,
        detail: model.detailOfSelected()?.name,
      }));
      return updates;
    },
  };
}

test('clipboard ownership follows the active roster, score settings and live account transition',()=>{
  const h=harness();
  const current=()=>h.model.beginTextExport(()=>true).current;
  const first=current();assert.equal(first(),true);
  h.transition(true);assert.equal(first(),false);assert.equal(current()(),false);
  h.transition(false);const next=current();assert.equal(next(),true);
  const view={archive:{id:3,uid:UID_A,createdAt:1,count:1},
    items:[h.item(ALPHA)],details:new Map([[ALPHA,h.detail(ALPHA,'saved')]])};
  h.model.openArchive(view);assert.equal(next(),false);
  const offline=current();h.transition(true);assert.equal(offline(),true);
  h.model.scoreSettings.revision++;assert.equal(offline(),false);
  const prior=current();h.model.openArchive(view);assert.equal(prior(),false,'even a reopened archive owns a new request');
  const leaving=current();h.model.dispose();assert.equal(leaving(),false);
});

test('a selected offline snapshot ignores late detail and session callbacks, including same-UID responses',async()=>{
  const h=harness();h.activate();
  const pending=h.model.load(UID_A);
  assert.equal(h.lists.length,1);
  const view={archive:{id:5,uid:UID_A,createdAt:100,count:2},
    items:[h.item(ALPHA),h.item(BETA)],details:new Map([[ALPHA,h.detail(ALPHA,'saved')],[BETA,h.detail(BETA,'second')]])};
  h.model.openArchive(view);assert.equal(h.model.archiveId,5);assert.equal(h.model.detail.name,'saved');
  assert.equal(h.lists[0].isCurrent(),false);
  h.lists[0].resolve([h.item(BETA)]);await pending;assert.equal(h.model.detail.name,'saved');
  h.transition(true);h.transition(false);h.model.resetRiskAndReload(UID_A);
  await h.model.loadAllDetails(UID_A);await h.model.select(UID_A,999);await h.model.select(UID_B,BETA);
  assert.equal(h.model.selectedId,ALPHA);await h.model.select(UID_A,BETA);assert.equal(h.model.detail.name,'second');
  assert.equal(h.individual.length,0);assert.equal(h.batches.length,0);assert.equal(h.lists.length,1);
  const next=h.model.load(UID_B);assert.equal(h.model.archiveId,0);assert.equal(h.model.archiveUid,'');
  assert.equal(h.lists.length,2);h.lists[1].resolve([]);await next;
  assert.equal(h.model.detail,undefined);h.model.dispose();
});

test('cached roster and selected detail publish before fetchList; same-UID refresh prioritizes the selected ID', async () => {
  const h = harness();
  const roster = [h.item(ALPHA), h.item(BETA)];
  h.listCache.set(UID_A, roster);
  h.detailCache.set(UID_A, [h.detail(ALPHA, 'cached alpha'), h.detail(BETA, 'cached beta')]);
  const updates = h.activate();
  const firstLoad = h.model.load(UID_A);
  await turn();
  assert.equal(h.lists.length, 1);
  assert.ok(updates.some(update => update.selected === ALPHA && update.detail === 'cached alpha' &&
    update.roster.join(',') === `${ALPHA},${BETA}`));
  await h.model.select(UID_A, BETA);
  assert.equal(h.model.detailOfSelected()?.name, 'cached beta');
  assert.deepEqual(h.individual, []);
  h.lists[0].resolve(roster);
  await turn();
  assert.deepEqual(h.batches[0].ids, [BETA, ALPHA]);
  h.batches[0].onBatch([h.detail(BETA, 'fresh beta')]);
  h.batches[0].resolve();
  await firstLoad;

  const refresh = h.model.load(UID_A);
  await turn();
  assert.equal(h.model.selectedId, BETA);
  assert.ok(h.model.detailOfSelected());
  h.lists[1].resolve(roster);
  await turn();
  assert.deepEqual(h.batches[1].ids, [BETA, ALPHA]);
  h.batches[1].onBatch([h.detail(BETA, 'refreshed beta')]);
  h.batches[1].resolve();
  await refresh;
  assert.equal(h.model.detailOfSelected()?.name, 'refreshed beta');
});

test('each successful batch publishes before bulk completion; selecting an uncached row joins bulk loading', async () => {
  const h = harness();
  const updates = h.activate();
  const load = h.model.load(UID_A);
  await turn();
  h.lists[0].resolve([h.item(ALPHA), h.item(BETA), h.item(GAMMA)]);
  await turn();
  const bulk = h.batches[0];
  bulk.onBatch([h.detail(ALPHA, 'first batch')]);
  await turn();
  assert.ok(updates.some(update => update.selected === ALPHA && update.detail === 'first batch'));

  const selecting = h.model.select(UID_A, BETA);
  await turn();
  assert.equal(h.model.selectedId, BETA);
  assert.deepEqual(h.individual, []);
  bulk.onBatch([h.detail(BETA, 'second batch')]);
  await turn();
  assert.ok(updates.some(update => update.selected === BETA && update.detail === 'second batch'));

  bulk.reject(new Error('fixture later batch failed'));
  await Promise.all([load, selecting]);
  await turn();
  assert.equal(h.model.message, '');
  assert.equal(h.model.retryRoster, false);
  assert.equal(h.model.detailOfSelected()?.name, 'second batch');
  assert.deepEqual(h.individual, []);
});

test('offline refresh keeps the current roster and detail without surfacing transport errors',async()=>{
  const h=harness();h.activate();
  const alpha=h.detail(ALPHA,'Local A'),beta=h.detail(BETA,'Local B');
  h.listCache.set(UID_A,[h.item(ALPHA),h.item(BETA)]);
  h.detailCache.set(UID_A,[alpha,beta]);
  const load=h.model.load(UID_A);
  assert.equal(h.model.detail,alpha);await h.model.select(UID_A,BETA);
  h.lists[0].reject(Error('server unavailable: private diagnostic'));await load;
  assert.equal(h.model.detail,beta);assert.equal(h.model.selectedId,BETA);
  assert.equal(h.model.message,'');assert.equal(h.model.retryRoster,false);
  assert.equal(h.model.loading,false);assert.equal(h.model.loadingDetail,false);
  assert.deepEqual(h.individual,[]);assert.deepEqual(h.batches,[]);
  const fresh=h.model.load(UID_A);
  h.lists[1].resolve([h.item(ALPHA)]);await turn();
  assert.equal(h.model.detail,alpha);assert.equal(h.model.detailMap.has(BETA),false);
  h.batches[0].reject(Error('later failure'));await fresh;
  assert.equal(h.model.detail,alpha);assert.equal(h.model.message,'');
  await h.model.select(UID_A,BETA);
  assert.equal(h.model.selectedId,ALPHA);assert.deepEqual(h.individual,[]);
  const empty=h.model.load(UID_A);h.lists[2].resolve([]);await empty;
  assert.equal(h.model.detailMap.size,0);assert.equal(h.model.selectedId,0);assert.equal(h.model.detail,undefined);
  assert.equal(h.model.items.length,0);assert.equal(h.model.retryRoster,false);
  assert.equal(h.batches.length,1);
});

test('only a failed empty roster requests a page retry, and an interrupted detail lookup stops spinning',async()=>{
  const h=harness();h.activate();
  const first=h.model.load(UID_A);h.lists[0].reject(Error('network diagnostic'));await first;
  assert.equal(h.model.retryRoster,true);assert.equal(h.model.message,'');
  h.listCache.set(UID_A,[h.item(ALPHA),h.item(BETA)]);h.detailCache.set(UID_A,[h.detail(ALPHA,'Alpha')]);
  const second=h.model.load(UID_A);assert.equal(h.model.retryRoster,false);
  await h.model.select(UID_A,BETA);assert.equal(h.model.loadingDetail,true);
  h.lists[1].reject(Error('offline'));await second;
  assert.equal(h.model.loadingDetail,false);assert.equal(h.model.retryRoster,false);
  assert.equal(h.model.message,'');assert.equal(h.model.selectedId,BETA);
  await h.model.select(UID_A,BETA);
  assert.deepEqual(h.individual.map(call=>[call.uid,...call.ids]),[[UID_A,BETA]]);
  const page=fs.readFileSync(path.join(root,'pages/CharacterPage.ets'),'utf8');
  assert.match(page,/else if \(!this\.vm\.archiveId && this\.selectedId > 0\)[\s\S]*?this\.selectCharacter\(this\.selectedId\)/);
  assert.match(page,/if \(this\.vm\.items\.length === 0\)[\s\S]*?this\.vm\.retryRoster[\s\S]*?this\.reload\(\)/);
  assert.doesNotMatch(page,/正在同步角色数据/);
});

test('same-UID account changes hide old data until the new owner is confirmed; guest archives remain independent',async()=>{
  const h=harness();h.activate();
  const alpha=h.detail(ALPHA,'first owner'),item=h.item(ALPHA);
  h.listCache.set(UID_A,[item]);h.detailCache.set(UID_A,[alpha]);
  const pending=h.model.load(UID_A);assert.equal(h.model.detail,alpha);
  h.transition(true);assert.equal(h.model.detail,undefined);assert.equal(h.model.items.length,0);
  assert.deepEqual(h.cacheReads,[UID_A]);
  h.session.account=undefined;h.transition(false);
  assert.equal(h.model.items.length,0);assert.equal(h.lists.length,1);
  h.lists[0].resolve([item]);await pending;assert.equal(h.batches.length,0);
  await h.model.load('');
  const offline=h.detail(ALPHA,'guest archive');
  h.model.openArchive({archive:{id:9,uid:UID_A,createdAt:1,count:1},items:[item],details:new Map([[ALPHA,offline]])});
  h.transition(true);h.transition(false);await h.model.select(UID_A,ALPHA);
  assert.equal(h.model.detail,offline);assert.equal(h.lists.length,1);assert.equal(h.individual.length,0);
});

test('an old live batch cannot change the weapon of an offline grid cell with the same avatar ID', async () => {
  const h=harness();h.activate();
  const pending=h.model.load(UID_A);
  h.lists[0].resolve([h.item(ALPHA)]);await turn();
  const live=h.batches[0],late=h.detail(ALPHA,'late');
  Object.assign(late.weapon,{equipmentState:'equipped',id:11501,level:80,affixLevel:1});
  const saved=h.detail(ALPHA,'saved'),item=h.item(ALPHA);
  Object.assign(saved.weapon,{equipmentState:'equipped',id:11502,level:80,affixLevel:4});
  h.model.openArchive({archive:{id:9,uid:UID_A,createdAt:44,count:1},items:[item],details:new Map([[ALPHA,saved]])});
  const summary=h.model.gridSummary(item,0);
  assert.equal(summary.weaponId,11502);assert.equal(summary.refinement,'4');
  live.onBatch([late]);live.resolve();await pending;
  assert.equal(h.model.gridSummary(item,0),summary);
  assert.equal(h.model.detailOfSelected(),saved);
  assert.equal(h.lists.length,1);assert.equal(h.batches.length,1);assert.equal(h.individual.length,0);
  h.model.dispose();
});

test('a UID change discards a late roster and never starts bulk loading for the old UID', async () => {
  const h = harness();
  h.listCache.set(UID_B, [h.item(BETA)]);
  h.detailCache.set(UID_B, [h.detail(BETA, 'cached replacement')]);
  const updates = h.activate();
  const old = h.model.load(UID_A);
  await turn();
  const current = h.model.load(UID_B);
  await turn();
  assert.equal(h.lists[0].isCurrent(), false);
  assert.equal(h.lists[1].isCurrent(), true);
  const updatesBefore = updates.length;
  h.lists[0].resolve([h.item(ALPHA)]);
  await old;
  assert.equal(updates.length, updatesBefore);
  assert.deepEqual(h.batches, []);
  assert.equal(h.model.detailOfSelected()?.name, 'cached replacement');

  h.lists[1].resolve([h.item(BETA)]);
  await turn();
  assert.deepEqual(h.batches.map(request => request.uid), [UID_B]);
  h.batches[0].onBatch([h.detail(BETA, 'fresh replacement')]);
  h.batches[0].resolve();
  await current;
  assert.equal(h.model.detailOfSelected()?.name, 'fresh replacement');
});

test('re-entering the same UID discards late callbacks from the previous attachment', async () => {
  const h = harness();
  const priorUpdates = h.activate();
  const old = h.model.load(UID_A);
  await turn();
  h.lists[0].resolve([h.item(ALPHA)]);
  await turn();
  const prior = h.batches[0];
  h.model.dispose();
  const currentUpdates = h.activate();
  const current = h.model.load(UID_A);
  await turn();
  h.lists[1].resolve([h.item(ALPHA)]);
  await turn();
  const recent = h.batches[1];
  recent.onBatch([h.detail(ALPHA, 'current attachment')]);
  await turn();

  assert.equal(prior.isCurrent(), false);
  assert.equal(recent.isCurrent(), true);
  const oldCount = priorUpdates.length;
  const newCount = currentUpdates.length;
  prior.onBatch([h.detail(ALPHA, 'old attachment')]);
  prior.resolve();
  await old;
  assert.equal(priorUpdates.length, oldCount);
  assert.equal(currentUpdates.length, newCount);
  assert.equal(h.model.detailOfSelected()?.name, 'current attachment');

  recent.resolve();
  await current;
});

test('disposing during a roster request prevents follow-up HTTP and late notifications', async () => {
  const h = harness();
  const updates = h.activate();
  const pending = h.model.load(UID_A);
  await turn();
  h.model.dispose();
  const count = updates.length;
  assert.equal(h.lists[0].isCurrent(), false);
  h.lists[0].resolve([h.item(ALPHA)]);
  await pending;
  assert.equal(updates.length, count);
  assert.deepEqual(h.batches, []);

  const detached = h.model.load(UID_A);
  await turn();
  assert.equal(h.lists.length, 1);
  await detached;
  await h.model.select(UID_A, ALPHA);
  h.transition(false);
  await turn();
  assert.equal(h.lists.length, 1);
  assert.deepEqual(h.individual, []);
});

test('an account transition fences the same UID until the committed session can refresh', async () => {
  const h = harness();
  const updates = h.activate();
  const pending = h.model.load(UID_A);
  await turn();
  h.transition(true);
  const count = updates.length;
  assert.equal(h.lists[0].isCurrent(), false);
  h.lists[0].resolve([h.item(ALPHA)]);
  await pending;
  assert.equal(updates.length, count);
  assert.deepEqual(h.batches, []);

  const waiting = h.model.load(UID_A);
  await turn();
  assert.equal(h.lists.length, 1);
  await waiting;
  h.transition(false);
  await turn();
  assert.deepEqual(h.lists.map(request => request.uid), [UID_A, UID_A]);
  h.lists[1].resolve([h.item(ALPHA)]);
  await turn();
  h.batches[0].onBatch([h.detail(ALPHA, 'committed session')]);
  h.batches[0].resolve();
  await turn();
  assert.equal(h.model.detailOfSelected()?.name, 'committed session');
});
