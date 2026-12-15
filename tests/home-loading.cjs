const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.join(__dirname, '../entry/src/main/ets');
const flush = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => { let resolve; const promise = new Promise(done => { resolve = done; }); return { promise, resolve }; };

function harness() {
  const state = { owner: 1, pending: false, listeners: new Set(), uid: '100000001',
    archives: [{ id: 1, uid: '100000001', isSelected: true }], archiveReads: 0, reads: [], calls: [], logs: [] };
  const owners = new Map([[1, { id: 1, mid: 'initial' }], [2, { id: 2, mid: 'second' }]]);
  const records = [
    { gachaType: 301, rankType: 5, time: '2026-01-01 00:00:00' },
    { gachaType: 400, rankType: 4, time: '2026-01-01 00:00:01' },
    { gachaType: 301, rankType: 3, time: '2026-01-01 00:00:02' },
    { gachaType: 200, rankType: 3, time: '2026-01-01 00:00:03' },
    { gachaType: 20011, rankType: 5, time: '2026-01-01 00:00:04' },
  ];
  const repo = {
    getAllArchives: async () => {
      state.archiveReads++;
      const snapshot = state.archives.slice();
      if (state.archiveGate) await state.archiveGate.promise;
      return snapshot;
    },
    getOrCreateArchive: async uid => state.archives.find(a => a.uid === uid),
    getItemsByArchive: async id => { state.reads.push(id); return records.slice(); },
    getItemsByType() { assert.fail('Home must read an archive once rather than once per pool'); },
  };
  const remote = async (name, result) => { state.calls.push(name); const gate = state.gate; if (gate) await gate.promise; return result; };
  const announcementGroups = [
    { typeId: 2, label: '游戏公告', items: [] },
    { typeId: 1, label: '活动公告', items: [1, 2, 3, 4, 5].map(id => ({ id })) },
  ];
  const mocks = {
    GachaRepo: { GachaRepo: repo },
    WishRankService: { WishRankService: { read: async () => undefined } },
    UserService: { UserService: { getInstance: () => ({
      getCurrentUser: () => state.pending ? undefined : owners.get(state.owner),
      isSessionTransitionPending: () => state.pending,
      addSessionRevisionListener(listener) { state.listeners.add(listener); return () => state.listeners.delete(listener); },
    }) } },
    DailyNoteService: { DailyNoteService: { getInstance: () => ({ trackedEntries: async () => [] }) } },
    SignInService: { SignInService: { getInstance: () => ({ fetchInfo: () => remote('sign-in', { isSign: true, owner: state.owner }) }) } },
    CalendarService: { CalendarEntryOrder: { Home: 1 }, CalendarService: { getInstance: () => ({ fetchCalendar: () => remote('calendar', [{ id: 'activity' }]) }) } },
    RegionalContent: { AnnouncementContext: { forUid: () => ({ region: 'cn_gf01', level: 60, language: 'zh-cn' }) } },
    AnnouncementService: { AnnouncementService: { getInstance: () => ({ fetchGroups: (region, level, language) =>
      state.getNotices ? state.getNotices(language) : remote('announcement', announcementGroups) }) } },
    Logger: { Logger: { warn() {} } },
  };
  const cache = new Map();
  function load(name) {
    if (cache.has(name)) return cache.get(name);
    const text = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
    const code = ts.transpileModule(text, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true } }).outputText;
    const module = { exports: {} };
    vm.runInNewContext(code, { module, exports: module.exports, Observed: type => type, require: id => {
      const short = id.split('/').at(-1);
      if (short === 'GachaType') return load('model/GachaType');
      if (short === 'GachaHomeStatService') return load('service/GachaHomeStatService');
      return mocks[short] ?? {};
    } });
    cache.set(name, module.exports);
    return module.exports;
  }
  const home = new (load('viewmodel/HomeViewModel').HomeViewModel)();
  return { state, repo, home, index: () => loadIndex(home, state), replaceOwner: user => owners.set(user.id, user),
    publishSession: () => { for (const listener of [...state.listeners]) listener(); } };
}

function loadIndex(home, state) {
  const source = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8');
  const methods = ['aboutToAppear', 'aboutToDisappear', 'reloadHome', 'onGachaDataChanged'].map(name => {
    const start = source.indexOf(`    ${name}(`);
    const end = source.indexOf('\n    }', start);
    assert.ok(start >= 0 && end > start, name);
    return source.slice(start, end + 6);
  });
  for (const name of ['localPoolTap', 'localPoolSummaries', 'poolBanners', 'switchTo', 'switchPhoneTab', 'phoneTabToIndex']) {
    const prefix = name === 'phoneTabToIndex' ? '  private static ' : '  private ';
    const start = source.indexOf(prefix + name + '(');
    const end = source.indexOf('\n  }', start);
    assert.ok(start >= 0 && end > start, name);
    methods.push(source.slice(start, end + 4));
  }
  const code = ts.transpileModule(`class Index { static detectWideScreen() { return true; } static pickGreeting() { return ''; }
    loadDashCards() {} syncActivityClock() {} refreshActivityOffset() {} ${methods.join('\n')} } result = Index;`, {
    compilerOptions: { target: ts.ScriptTarget.ES2022 },
  }).outputText;
  const globals = {
    ActCalendarType: { CARD_POOL: 'pool' },
    AppStorage: { get: key => key === 'currentUid' ? state.uid : undefined, setOrCreate() {} },
    AppLocaleService: { initialize() {}, apiLanguageCode: () => 'zh-cn' }, AppUpdateService: { skippedTag: () => '', startupCheck() {} },
    PreferencesStore: { getBackgroundImageType: () => 'none', getHomeActCalendar: () => true,
      getHomeActPreview: () => false, getBackgroundFolderPath: () => '' },
    Logger: { info: (_, message) => state.logs.push(message), warn() {} },
    result: undefined,
  };
  vm.runInNewContext(code, globals);
  return Object.assign(new globals.result(), { homeVm: home, homeRequestSequence: 0, homeReloading: false,
    currentIndex: 0, phoneTab: 0, requestedArchiveUid: '', gachaDataVersion: 0, homeRouteVisible: true,
    reduceMotion: true, homeActCalendarShown: true, controller: { changeIndex: tab => { state.lastTab = tab; } },
    activityClock: {cancel() {}}, embeddedBack: {clear() {}}, offsetRequest: 0 });
}

test('Home publishes local statistics while network is pending and requests only displayed remote domains', async () => {
  const h = harness(); h.state.gate = deferred();
  const pending = h.home.load('100000001'); await flush();
  assert.equal(h.home.loading, true);
  assert.equal(h.home.gachaLoaded, true);
  assert.equal(h.home.gachaTotal, 4, 'beyond pools remain outside the ordinary home summary');
  assert.deepEqual(h.state.reads, [1]);
  const character = h.home.gachaPools.find(pool => pool.gachaType === 301);
  assert.equal(character.totalCount, 3, 'stored 400 records join pool 301');
  assert.equal(character.sinceLastFive, 2); assert.equal(character.sinceLastFour, 1);
  assert.deepEqual(h.state.calls, ['sign-in', 'calendar', 'announcement']);
  h.state.gate.resolve(); await pending;
  assert.equal(h.home.loading, false); assert.equal(h.home.signInfo.isSign, true);
  assert.deepEqual(Array.from(h.home.announcementGroups, group => group.typeId), [1, 2]);
  assert.equal(h.home.announcementGroups[0].items.length, 5);
});

test('returning to Home keeps current cards until refreshed and clears them immediately for another account', async () => {
  const h = harness(); await h.home.load('100000001');
  const signInfo = h.home.signInfo, activities = h.home.acts, announcements = h.home.announcementGroups;
  const older = deferred(); h.state.gate = older;
  const refreshing = h.home.load('100000001');
  assert.equal(h.home.signInfo, signInfo); assert.equal(h.home.acts, activities);
  assert.equal(h.home.announcementGroups, announcements);
  assert.equal(h.home.gachaTotal, 4);
  h.state.owner = 2; const newer = deferred(); h.state.gate = newer;
  const replacing = h.home.load('100000001');
  assert.equal(h.home.signInfo, undefined); assert.equal(h.home.acts.length, 0);
  assert.equal(h.home.announcementGroups.length, 0);
  assert.equal(h.home.gachaTotal, 0);
  older.resolve(); await refreshing;
  assert.equal(h.home.signInfo, undefined, 'older network results never fill a newer account');
  assert.equal(h.home.announcementGroups.length, 0);
  newer.resolve(); await replacing;
  assert.equal(h.home.signInfo.isSign, true);
});

test('Index shares primary and pager reads, prioritizes the active UID and keeps archive order', async () => {
  const h = harness();
  const index = h.index();
  h.state.uid = '100000002';
  h.state.archives.push({ id: 2, uid: h.state.uid }, { id: 3, uid: '' }, { id: 4, uid: 'oops' }, { id: 0, uid: '100000003' });
  h.repo.getOrCreateArchive = () => assert.fail('archive pager is read-only');
  const second = deferred(), read = h.repo.getItemsByArchive;
  h.repo.getItemsByArchive = async id => {
    const rows = await read(id);
    if (id === 1) await second.promise;
    return rows;
  };
  index.aboutToAppear();
  await flush();
  assert.equal(h.home.gachaUid, h.state.uid);
  assert.equal(h.home.gachaTotal, 4);
  assert.equal(h.home.gachaPages.length, 0);
  second.resolve();
  await flush();
  const pages = h.home.gachaPages;
  assert.equal(h.state.archiveReads, 1);
  assert.deepEqual(h.state.reads, [2, 1]);
  assert.deepEqual(Array.from(pages, p => p.uid), ['100000001', h.state.uid]);
  assert.equal(pages[1].pools, h.home.gachaPools);
  assert.equal(pages.length, 2); assert.equal(pages[0].totalCount(), 4);
  const character = pages[0].pools.find(pool => pool.gachaType === 301);
  assert.equal(character.totalCount, 3); assert.equal(character.sinceLastFive, 2); assert.equal(character.sinceLastFour, 1);
  h.state.archives = h.state.archives.slice(0, 1);
  index.onGachaDataChanged();
  await flush();
  assert.equal(h.home.gachaPages.length, 0);
  assert.equal(h.home.gachaUid, '100000001');
  assert.deepEqual(h.state.reads, [2, 1, 1]);
  assert.equal(h.state.archiveReads, 2);
  index.aboutToDisappear();
});

test('both wide local summary targets open the primary UID even when another archive is selected', async () => {
  const h = harness(), index = h.index();
  const selected = h.state.archives[0].uid;
  h.state.uid = '100000002';
  h.state.archives.push({ id: 2, uid: h.state.uid });
  const read = h.repo.getItemsByArchive;
  h.repo.getItemsByArchive = async id => (await read(id)).slice(0, id);
  index.aboutToAppear(); await flush();
  assert.equal(index.localPoolSummaries()[0].totalCount, 2);
  assert.equal(h.home.gachaUid, h.state.uid);
  assert.equal(h.home.gachaPages[0].uid, selected);
  const reads = h.state.archiveReads, requests = h.state.calls.slice();
  const first = index.localPoolTap(), second = index.localPoolTap();
  for (const tap of [first, second]) {
    index.currentIndex = 0; index.requestedArchiveUid = '';
    tap();
    assert.equal(index.currentIndex, 1);
    assert.equal(index.requestedArchiveUid, h.state.uid);
    assert.equal(h.state.archives.find(row => row.isSelected).uid, selected);
  }
  assert.equal(h.state.archiveReads, reads); assert.deepEqual(h.state.calls, requests);
  // The pager can still open a different UID on either shell, without changing the local summary's owner.
  index.switchTo(1, selected); assert.equal(index.requestedArchiveUid, selected);
  index.switchPhoneTab(1, selected); assert.equal(index.requestedArchiveUid, selected);
  index.switchPhoneTab(1); assert.equal(index.requestedArchiveUid, ''); assert.equal(h.state.lastTab, 1);
  index.aboutToDisappear();
});

test('stale local rows cannot redirect navigation after equal-count owner changes, deletion or detach', async () => {
  const h = harness(), index = h.index();
  h.state.archives.push({ id: 2, uid: '100000002' });
  index.aboutToAppear(); await flush();
  const old = index.localPoolTap();
  h.state.uid = '100000002'; index.reloadHome(true); await flush();
  old(); assert.equal(index.currentIndex, 0);
  const removed = index.localPoolTap();
  const gate = deferred(); h.state.archiveGate = gate;
  h.state.archives.pop(); index.gachaDataVersion++; index.onGachaDataChanged();
  assert.equal(index.localPoolSummaries().length, 0);
  removed(); index.localPoolTap()(); assert.equal(index.currentIndex, 0);
  gate.resolve(); await flush();
  assert.equal(h.home.gachaUid, '100000001');
  old(); removed(); assert.equal(index.currentIndex, 0);
  const remaining = index.localPoolTap();
  remaining(); assert.equal(index.requestedArchiveUid, '100000001');
  index.currentIndex = 0; index.requestedArchiveUid = '';
  h.state.archives = []; index.gachaDataVersion++; index.onGachaDataChanged(); await flush();
  assert.equal(index.localPoolSummaries().length, 0);
  remaining(); index.localPoolTap()(); assert.equal(index.currentIndex, 0);
  h.state.archives = [{ id: 4, uid: h.state.uid }]; index.gachaDataVersion++; index.onGachaDataChanged(); await flush();
  const detached = index.localPoolTap();
  index.aboutToDisappear(); detached();
  assert.equal(index.currentIndex, 0); assert.equal(index.requestedArchiveUid, '');
});

test('online banners and ordinary navigation cannot inherit an unconsumed local archive request', async () => {
  const h = harness(), index = h.index();
  index.aboutToAppear(); await flush();
  const local = index.localPoolTap();
  h.home.acts = [{ type: 'pool' }];
  local(); assert.equal(index.currentIndex, 0);
  index.requestedArchiveUid = h.state.uid;
  index.switchTo(1); assert.equal(index.currentIndex, 1); assert.equal(index.requestedArchiveUid, '');
  index.switchTo(14, h.state.uid);
  assert.equal(index.launchNoteUid, h.state.uid); assert.equal(index.requestedArchiveUid, '');
  index.aboutToDisappear();
  const source = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8');
  const start = source.indexOf('ForEach(this.poolBanners(),');
  const split = source.indexOf('ForEach(this.localPoolSummaries(),', start);
  const end = source.indexOf('this.emptyWideCard(', split);
  assert.ok(start > 0 && split > start && end > split);
  assert.equal(source.slice(start, split).match(/this\.switchTo\(1\)/g)?.length, 2);
  const fallback = source.slice(split, end);
  assert.match(fallback, /onTap: this\.localPoolTap\(\)/);
  assert.match(fallback, /\.onClick\(this\.localPoolTap\(\)\)/);
  assert.match(fallback, /lpool_\$\{this\.homeVm\.gachaUid\}_\$\{this\.gachaDataVersion\}/);
});

test('same-owner refresh supersedes late records and stops obsolete secondary archive reads', async () => {
  const h = harness(), old = deferred();
  h.state.archives.push({ id: 2, uid: '100000002' });
  const read = h.repo.getItemsByArchive;
  h.repo.getItemsByArchive = async id => {
    const rows = await read(id);
    if (h.state.reads.length === 1) return old.promise;
    return rows;
  };
  const initial = h.home.load(h.state.uid);
  await flush();
  await h.home.reloadGacha(h.state.uid);
  old.resolve([]);
  await initial;
  assert.deepEqual(h.state.reads, [1, 1, 2]);
  assert.equal(h.home.gachaTotal, 4);
  assert.equal(h.home.gachaPages[0].totalCount(), 4);
});

test('a failed secondary archive cannot discard the current summary or leave stale pages', async () => {
  const h = harness();
  h.state.archives.push({ id: 2, uid: '100000002' });
  await h.home.reloadGacha(h.state.uid);
  assert.equal(h.home.gachaPages.length, 2);
  const read = h.repo.getItemsByArchive;
  h.repo.getItemsByArchive = async id => {
    if (id === 2) throw Error('failed secondary read');
    return (await read(id)).slice(0, 1);
  };
  await h.home.reloadGacha(h.state.uid);
  assert.equal(h.home.gachaTotal, 1);
  assert.equal(h.home.gachaPages.length, 0);
  assert.equal(h.home.gachaLoaded, true);
});

test('Index waits for committed identity and reloads the same UID even while the prior account is in flight', async () => {
  const h = harness(), index = h.index();
  const old = deferred(), current = deferred();
  h.state.gate = old;
  index.aboutToAppear();
  await flush();
  assert.equal(h.state.listeners.size, 1);
  assert.equal(index.homeReloading, true);
  assert.equal(h.home.gachaLoaded, true, 'local data is visible before authenticated sources finish');
  assert.deepEqual(h.state.calls, ['sign-in', 'calendar', 'announcement']);

  h.state.pending = true;
  h.publishSession();
  assert.equal(await h.home.load(h.state.uid), false);
  assert.equal(h.state.calls.length, 3, 'an identity still being published cannot start Home requests');
  h.state.owner = 2;
  h.state.gate = current;
  h.state.pending = false;
  h.publishSession();
  assert.equal(h.home.signInfo, undefined);
  assert.equal(h.state.calls.length, 6, 'a committed account reloads even at the same UID');
  old.resolve();
  await flush();
  assert.equal(h.home.signInfo, undefined);
  assert.equal(index.homeReloading, true);
  assert.deepEqual(h.state.logs, []);
  current.resolve();
  await flush();
  assert.equal(h.home.signInfo.owner, 2);
  assert.equal(index.homeReloading, false);
  assert.deepEqual(h.state.logs, ['home data loaded']);
  index.aboutToDisappear();
  assert.equal(h.state.listeners.size, 0);
});

test('Index detach rejects old callbacks and an older archive pager read cannot overwrite a newer result', async () => {
  const h = harness(), index = h.index();
  h.state.archives.push({ id: 2, uid: '100000002' });
  index.aboutToAppear();
  await flush();
  assert.equal(h.home.gachaPages.length, 2);

  const oldArchive = deferred();
  h.state.archiveGate = oldArchive;
  index.onGachaDataChanged();
  h.state.archives.pop();
  h.state.archiveGate = undefined;
  index.onGachaDataChanged();
  await flush();
  assert.equal(h.home.gachaPages.length, 0);
  oldArchive.resolve();
  await flush();
  assert.equal(h.home.gachaPages.length, 0);

  h.state.archives.push({ id: 2, uid: '100000002' });
  h.state.archiveGate = deferred();
  h.state.gate = deferred();
  index.reloadHome(true);
  const copied = [...h.state.listeners];
  const loads = h.state.calls.length;
  index.aboutToDisappear();
  for (const listener of copied) listener();
  h.state.archiveGate.resolve();
  h.state.gate.resolve();
  await flush();
  assert.equal(h.state.listeners.size, 0);
  assert.equal(h.state.calls.length, loads);
  assert.equal(h.home.gachaPages.length, 0);
  assert.deepEqual(h.state.logs, ['home data loaded']);
});

test('Home clears prior cards when a backup replaces the User at the same row ID and UID', async () => {
  const h = harness(), index = h.index();
  index.aboutToAppear();
  await flush();
  assert.ok(h.home.signInfo);
  assert.ok(h.home.acts.length > 0);
  h.state.pending = true;
  h.publishSession();
  h.replaceOwner({ id: 1, mid: 'replaced' });
  h.state.gate = deferred();
  h.state.pending = false;
  h.publishSession();
  assert.equal(h.state.owner, 1);
  assert.equal(h.home.currentUid, h.state.uid);
  assert.equal(h.home.signInfo, undefined);
  assert.equal(h.home.acts.length, 0);
  h.state.gate.resolve();
  await flush();
  assert.ok(h.home.signInfo);
  index.aboutToDisappear();
});

test('deleting the last offline archive publishes an empty result for the same signed-out owner', async () => {
  const h = harness();
  h.state.owner = 0;
  await h.home.load('');
  assert.equal(h.home.gachaTotal, 4);
  h.state.archives = [];
  await h.home.reloadGacha('');
  assert.equal(h.home.gachaLoaded, true);
  assert.equal(h.home.gachaTotal, 0);
  assert.equal(h.home.gachaPools.length, 0);
  assert.equal(h.home.signLoaded, true);
  assert.equal(h.home.signInfo, undefined);
  assert.ok(!h.state.calls.includes('sign-in'));
});
test('home follows display locale without refreshing unrelated sources or accepting older language results',async()=>{
  const {home,state}=harness();const languages=[];const wait=deferred();
  state.getNotices=async language=>{
    languages.push(language);if(language==='en-us')await wait.promise;
    return [{typeId:1,label:language,items:[]}];
  };
  await home.load(state.uid,'ja-jp');const calls=state.calls.slice();const reads=state.reads.slice();
  assert.equal(home.announcementGroups[0].label,'ja-jp');
  const pending=home.reloadAnnouncements('en-us');await flush();
  assert.equal(home.announcementsLoaded,false);assert.equal(home.announcementGroups.length,0);
  await home.reloadAnnouncements('zh-tw');await home.reloadAnnouncements('zh-tw');
  wait.resolve();await pending;
  assert.equal(home.announcementGroups[0].label,'zh-tw');
  assert.deepEqual(languages,['ja-jp','en-us','zh-tw']);assert.deepEqual(calls,state.calls);
  assert.deepEqual(state.reads,reads);
});
