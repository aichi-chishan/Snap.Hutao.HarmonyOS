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
    calendarShown: true, preview: false, now: Date.parse('2026-11-09T15:40:00Z'), alarm: 0,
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
    DailyNoteCacheService: { DailyNoteCacheService: { readSelected: async () => [] } },
    SignInService: { SignInService: { getInstance: () => ({ fetchInfo: () => remote('sign-in', { isSign: true, owner: state.owner }) }) } },
    CalendarService: { CalendarEntryOrder: { Home: 1 }, CalendarService: { getInstance: () => ({
      fetchCalendar: (uid, current, order) => state.fetchCalendar ? state.fetchCalendar(uid, current, order)
        : remote('calendar', [{ id: 'activity' }]),
    }) } },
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
      if (short === 'ActCalendarEntry') return load('model/ActCalendarEntry');
      if (short === 'GachaType') return load('model/GachaType');
      if (short === 'GachaHomeStatService') return load('service/GachaHomeStatService');
      return mocks[short] ?? {};
    } });
    cache.set(name, module.exports);
    return module.exports;
  }
  const home = new (load('viewmodel/HomeViewModel').HomeViewModel)();
  const calendar = load('model/ActCalendarEntry');
  return { state, repo, home, calendar, index: () => loadIndex(home, state, calendar), replaceOwner: user => owners.set(user.id, user),
    publishSession: () => { for (const listener of [...state.listeners]) listener(); } };
}

function loadIndex(home, state, calendar) {
  const source = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8');
  const methods = ['aboutToAppear', 'aboutToDisappear', 'reloadHome', 'onGachaDataChanged',
    'private onActivitySettingsChanged', 'private activityVisible', 'private syncActivityClock'].map(name => {
    const start = source.indexOf(`    ${name}(`);
    const end = source.indexOf('\n    }', start);
    assert.ok(start >= 0 && end > start, name);
    return source.slice(start, end + 6);
  });
  for (const name of ['openHomeGacha', 'localPoolTap', 'localPoolSummaries', 'switchTo', 'switchPhoneTab', 'phoneTabToIndex']) {
    const prefix = name === 'phoneTabToIndex' ? '  private static ' : '  private ';
    const start = source.indexOf(prefix + name + '(');
    const end = source.indexOf('\n  }', start);
    assert.ok(start >= 0 && end > start, name);
    methods.push(source.slice(start, end + 4));
  }
  const code = ts.transpileModule(`class Index { static detectWideScreen() { return true; } static pickGreeting() { return ''; }
    loadDashCards() {} refreshActivityOffset() {} ${methods.join('\n')} } result = Index;`, {
    compilerOptions: { target: ts.ScriptTarget.ES2022 },
  }).outputText;
  const globals = {
    ActCalendarEntry: calendar.ActCalendarEntry,
    Date: class extends Date { static now() { return state.now; } },
    AppStorage: { get: key => key === 'currentUid' ? state.uid : undefined, setOrCreate() {} },
    AppLocaleService: { initialize() {}, apiLanguageCode: () => 'zh-cn' }, AppUpdateService: { skippedTag: () => '', startupCheck() {} },
    PreferencesStore: { getBackgroundImageType: () => 'none', getHomeActCalendar: () => state.calendarShown,
      getHomeActPreview: () => state.preview, getBackgroundFolderPath: () => '' },
    Logger: { info: (_, message) => state.logs.push(message), warn() {} },
    result: undefined,
  };
  vm.runInNewContext(code, globals);
  return Object.assign(new globals.result(), { homeVm: home, homeRequestSequence: 0, homeReloading: false,
    currentIndex: 0, phoneTab: 0, requestedArchiveUid: '', gachaDataVersion: 0, homeRouteVisible: true,
    reduceMotion: true, homeActCalendarShown: state.calendarShown, homeActPreview: state.preview,
    activityForeground: true, controller: { changeIndex: tab => { state.lastTab = tab; } },
    activityClock: { cancel() { state.alarm = 0; }, schedule(at) { state.alarm = at; } },
    embeddedBack: {clear() {}}, offsetRequest: 0 });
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

test('the preview setting filters only unscheduled events and reuses one response for both layouts and the week', async () => {
  const h = harness(), index = h.index();
  const { home, state } = h, Entry = h.calendar.ActCalendarEntry;
  const now = state.now;
  const act = (name, start, end) => Entry.fromAct({ name, start_timestamp: start, end_timestamp: end });
  const entries = [
    act('Fixed', now - 5000, now + 64000), act('Unscheduled', 0, 0), act('Partial', 0, now + 50),
    act('Upcoming', now + 94000, now + 180000), act('Past', now - 720000, now - 5000),
    Entry.fromCardPool({ pool_name: 'Pool', start_timestamp: now - 5000, end_timestamp: now + 128000 }),
    Entry.fromCardPool({ pool_name: 'Unscheduled pool' }),
  ];
  const names = rows => Array.from(rows, item => item.name);
  let requests = 0;
  state.fetchCalendar = async () => { requests++; return entries; };
  index.aboutToAppear(); await flush();
  assert.equal(home.acts, entries);
  assert.deepEqual(names(home.activityCards.events), ['Fixed', 'Upcoming', 'Past']);
  assert.deepEqual(names(home.activityCards.pools), ['Pool', 'Unscheduled pool']);
  assert.deepEqual(names(home.activityCards.phone), ['Pool', 'Unscheduled pool', 'Fixed', 'Upcoming', 'Past']);
  assert.deepEqual(Array.from(home.activityCards.endDays), [now + 64000, now + 180000, now - 5000, now + 128000]);
  assert.deepEqual(Array.from(home.activityNames), ['Fixed', 'Pool']);
  assert.equal(state.alarm, now + 4001, 'the hidden partial date cannot schedule a tick');
  index.homeActPreview = true; index.onActivitySettingsChanged();
  assert.deepEqual(names(home.activityCards.events), ['Fixed', 'Unscheduled', 'Partial', 'Upcoming', 'Past']);
  assert.equal(home.activityCards.endDays.includes(now + 50), true);
  assert.equal(state.alarm, now + 51);
  index.homeActPreview = false; index.onActivitySettingsChanged();
  const cards = home.activityCards, active = home.activityNames;
  state.now += 4001; index.syncActivityClock();
  assert.equal(home.activityCards, cards);
  assert.equal(home.activityNames, active, 'a minute tick leaves the week badge intact');
  index.activityForeground = false; index.syncActivityClock(); assert.equal(state.alarm, 0);
  state.now = now + 94000;
  index.activityForeground = true; index.syncActivityClock();
  assert.deepEqual(Array.from(home.activityNames), ['Upcoming', 'Pool']);
  state.now = now; index.syncActivityClock();
  assert.deepEqual(Array.from(home.activityNames), ['Fixed', 'Pool'], 'clock corrections refresh the active window');
  assert.equal(requests, 1);
  index.aboutToDisappear();
  const source = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8');
  for (const setting of ['homeActCalendarShown', 'homeActPreview']) {
    assert.ok(source.includes(`@StorageProp('${setting}') @Watch('onActivitySettingsChanged')`));
  }
  assert.match(source, /eventDays: this\.homeVm\.activityCards\.endDays,\s*todayActs: this\.homeVm\.activityNames/);
});

test('the Home calendar switch skips requests, invalidates late reads and resumes only the visible calendar', async () => {
  const h = harness(), { state, home } = h;
  state.calendarShown = false;
  const index = h.index(), reads = [];
  state.fetchCalendar = (uid, current, order) => {
    const gate = deferred();
    reads.push({ uid, current, order, gate });
    return gate.promise;
  };
  const setEnabled = shown => { index.homeActCalendarShown = shown; index.onActivitySettingsChanged(); };
  const response = name => [h.calendar.ActCalendarEntry.fromAct({
    name, start_timestamp: state.now - 5000, end_timestamp: state.now + 35000,
  })];
  index.aboutToAppear(); await flush();
  assert.equal(reads.length, 0);
  assert.deepEqual(state.calls, ['sign-in', 'announcement']);
  assert.equal(state.alarm, 0);
  assert.ok(home.gachaPools.length > 0);
  const archiveReads = state.archiveReads;
  index.homeRouteVisible = false;
  setEnabled(true); await flush();
  assert.equal(reads.length, 0);
  index.activityForeground = false; index.homeRouteVisible = true; index.syncActivityClock(); await flush();
  assert.equal(reads.length, 0);
  index.activityForeground = true; index.syncActivityClock(); index.syncActivityClock(); await flush();
  assert.equal(reads.length, 1);
  assert.equal(reads[0].uid, state.uid); assert.equal(reads[0].order, 1); assert.equal(reads[0].current(), true);
  setEnabled(false); assert.equal(reads[0].current(), false);
  setEnabled(true); await flush(); assert.equal(reads.length, 2);
  reads[0].gate.resolve(response('Obsolete')); await flush();
  assert.equal(home.actsLoaded, false); assert.equal(home.acts.length, 0);
  reads[1].gate.resolve(response('Current')); await flush();
  assert.equal(home.actsLoaded, true);
  assert.deepEqual(Array.from(home.activityNames), ['Current']);
  assert.equal(home.activityCards.endDays.length, 1); assert.ok(state.alarm > state.now);
  setEnabled(false);
  assert.equal(state.alarm, 0);
  assert.equal(home.acts.length + home.activityCards.phone.length + home.activityCards.endDays.length + home.activityNames.length, 0);
  index.homeActPreview = true; index.onActivitySettingsChanged();
  setEnabled(true); index.aboutToDisappear(); await flush();
  assert.equal(reads.length, 2, 'detaching before a queued resume cannot start a new request');
  assert.equal(state.archiveReads, archiveReads); assert.deepEqual(state.calls, ['sign-in', 'announcement']);
});

test('an account change or aggregate Home refresh owns the calendar request queued by re-enabling it', async () => {
  const h = harness(), { state, home } = h, index = h.index();
  const reads = [];
  state.fetchCalendar = (uid, current) => {
    const gate = deferred();
    reads.push({ uid, owner: state.owner, current, gate });
    return gate.promise;
  };
  const setEnabled = shown => { index.homeActCalendarShown = shown; index.onActivitySettingsChanged(); };
  index.aboutToAppear(); await flush();
  assert.equal(reads.length, 1);
  state.pending = true; h.publishSession();
  setEnabled(false); setEnabled(true); await flush();
  assert.equal(reads.length, 1, 'a session transition cannot start a calendar-only read');
  state.owner = 2; state.pending = false; h.publishSession(); await flush();
  assert.deepEqual(reads.map(read => [read.uid, read.owner]), [[state.uid, 1], [state.uid, 2]]);
  assert.equal(reads[0].current(), false);
  reads[1].gate.resolve([{ id: 'owner-2' }]); await flush();
  reads[0].gate.resolve([{ id: 'owner-1' }]); await flush();
  assert.equal(home.acts[0].id, 'owner-2');
  setEnabled(false); setEnabled(true); index.reloadHome(true); await flush();
  assert.equal(reads.length, 3, 'switching to Home in the same turn must not fetch twice');
  index.aboutToDisappear();
  assert.equal(reads[2].current(), false);
  reads[2].gate.resolve([{ id: 'detached' }]); await flush();
  assert.equal(home.acts.length, 0);
});

test('switching to an overseas or signed-out owner clears Home activity data before reaching the CN endpoint', async () => {
  const h = harness();
  await h.home.load(h.state.uid);
  assert.equal(h.home.acts.length, 1);
  h.replaceOwner({ id: 1, isOversea: true });
  await h.home.load('800000001');
  assert.equal(h.home.acts.length, 0);
  h.state.owner = 0;
  await h.home.load(h.state.uid);
  assert.equal(h.state.calls.filter(call => call === 'calendar').length, 1);
  assert.equal(h.home.activityCards.phone.length, 0);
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

function wishPager(home) {
  const source = fs.readFileSync(path.join(root,'components/HomeGachaCard.ets'),'utf8');
  const data = fs.readFileSync(path.join(root,'components/SimpleDataSource.ets'),'utf8');
  const controller = fs.readFileSync(path.join(root,'components/HomeArchiveSwiper.ets'),'utf8');
  const events = { changed: [], reloads: 0, preloaded: [] };
  const component = source.slice(source.indexOf('export struct HomeGachaCard'),source.indexOf('  build() {'))
    .replace('export struct','export class') + '\n}';
  const code = ts.transpileModule(data+'\n'+controller+'\n'+component, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators:true },
    reportDiagnostics:true,
  });
  assert.equal(code.diagnostics.length,0);
  const exports = {};
  vm.runInNewContext(code.outputText,{exports, StorageProp:()=>()=>{}, Watch:()=>()=>{}, State(){}, Prop(){},
    SwiperController:class{async preloadItems(indices){events.preloaded.push(...indices);}}});
  const pager = Object.assign(new exports.HomeGachaCard(),{
    uid:home.gachaUid,pages:home.gachaPages,loadPage:(page,current)=>home.readGachaPage(page,current),
  });
  pager.pageSource.registerDataChangeListener({
    onDataReloaded(){events.reloads++;},onDataChange(index){events.changed.push(index);},
  });
  pager.aboutToAppear();pager.markVisible(true);
  return {pager,events,source};
}

test('a 1024-archive home reads only the primary, then one visible archive per new swipe',async()=>{
  const h=harness();
  h.state.archives=Array.from({length:1024},(_,index)=>({id:index+1,uid:String(100000001+index)}));
  h.state.uid=h.state.archives[1001].uid;
  await h.home.reloadGacha(h.state.uid);
  assert.deepEqual(h.state.reads,[1002]);assert.equal(h.state.archiveReads,1);
  assert.equal(h.home.gachaPages.length,1024);
  assert.equal(h.home.gachaPages.filter(page=>page.ready).length,1);
  const {pager,events,source}=wishPager(h.home), swipe=pager.changePage(pager.pagerRevision);
  assert.match(source,/LazyForEach\(this\.pageSource/);assert.match(source,/\.maxDisplayCount\(7\)/);
  assert.equal(pager.pageIndex,1001);assert.equal(pager.visibleUid(),h.state.uid);
  await pager.slides.preload(1001,1000,pager.pageIndex,pager.pageSource.totalCount());
  for(const [from,target] of [[1000,1001],[1001,999],[1001,1001],[0,-1],[1023,1024],[1001,1000.5]]){
    await pager.slides.preload(from,target,from===1000?1001:from,pager.pageSource.totalCount());
  }
  assert.deepEqual(events.preloaded,[1000]);assert.deepEqual(h.state.reads,[1002]);
  assert.equal(pager.visibleUid(),h.state.uid,'preloading never changes the tap destination');
  swipe(500);await flush();assert.deepEqual(h.state.reads,[1002,501]);
  assert.deepEqual(events.changed,[500]);assert.equal(events.reloads,1);
  assert.equal(pager.pageSource.getData(500).totalCount(),4);
  assert.equal(h.home.gachaPages[500].ready,false,'the UI source cannot mutate the header passed by the parent');
  swipe(1001);swipe(500);swipe(500);swipe(-1);swipe(1024);swipe(2.5);await flush();
  assert.deepEqual(h.state.reads,[1002,501]);assert.equal(pager.pageIndex,500);
  pager.refreshLabels();assert.equal(events.reloads,2);assert.deepEqual(h.state.reads,[1002,501]);
  assert.equal(pager.pageSource.getData(500).totalCount(),4);
  console.log('HOST_HOME_WISH_PAGER',JSON.stringify({archives:h.home.gachaPages.length,initial:1,
    afterSwipeAndReturn:h.state.reads.length,updatedSlots:events.changed.length}));
  pager.aboutToDisappear();
});

test('lazy wish pages protect the selected UID through rapid swipes, hidden cards, failures and replacement',async()=>{
  const h=harness();h.state.archives.push({id:2,uid:'100000002'},{id:3,uid:'100000003'});
  await h.home.reloadGacha(h.state.uid);
  const {pager,events}=wishPager(h.home), swipe=pager.changePage(pager.pagerRevision);
  const read=h.repo.getItemsByArchive;let gate=deferred(),fail=false;
  h.repo.getItemsByArchive=async(id,check)=>{
    const rows=await read(id);
    if(id===2){await gate.promise;check();if(fail)throw Error('bad archive');}
    return rows.slice(0,id);
  };
  swipe(1);await flush();swipe(2);await flush();gate.resolve();await flush();
  assert.deepEqual(events.changed,[2]);assert.equal(pager.visibleUid(),'100000003');
  assert.equal(pager.pageSource.getData(1).ready,false);
  gate=deferred();swipe(1);await flush();pager.markVisible(false);gate.resolve();await flush();
  assert.deepEqual(events.changed,[2]);assert.equal(pager.pageSource.getData(1).ready,false);
  pager.foreground=false;pager.markVisible(true);await flush();
  const count=h.state.reads.length;
  pager.active=false;pager.foreground=true;pager.observePage();swipe(2);await flush();
  assert.equal(h.state.reads.length,count);assert.equal(pager.pageIndex,1);
  fail=true;pager.active=true;pager.observePage();await flush();
  assert.equal(pager.pageSource.getData(1).failed,true);assert.equal(h.home.gachaTotal,4);
  fail=false;swipe(2);swipe(1);await flush();assert.equal(pager.pageSource.getData(1).ready,true);
  assert.equal(pager.pageSource.getData(1).totalCount(),2);
  const header=h.home.gachaPages[1];h.state.archives.reverse();await h.home.reloadGacha(h.state.uid);
  pager.pages=h.home.gachaPages;pager.replacePages();await flush();
  swipe(0);assert.equal(pager.visibleUid(),'100000002','old Swiper event cannot redirect a new set');
  assert.equal(await h.home.readGachaPage(header,()=>true),undefined);
  const reload=pager.changePage(pager.pagerRevision);
  pager.aboutToDisappear();reload(0);await flush();
  assert.equal(pager.pageSource.totalCount(),0);
});

test('home card opens only a visible, still-mounted archive on phone and desktop',async()=>{
  const h=harness(),index=h.index();h.state.archives.push({id:2,uid:'100000002'},{id:3,uid:'100000003'});
  index.aboutToAppear();await flush();
  const uid=h.state.archives[2].uid;
  index.isWide=true;index.openHomeGacha('invalid');assert.equal(index.currentIndex,0);
  index.openHomeGacha(uid);assert.equal(index.requestedArchiveUid,uid);
  index.currentIndex=0;index.requestedArchiveUid='';index.isWide=false;index.phoneTab=0;
  index.openHomeGacha(uid);assert.equal(index.requestedArchiveUid,uid);
  index.requestedArchiveUid='';index.phoneTab=0;index.currentIndex=0;
  h.state.archives.pop();index.onGachaDataChanged();index.openHomeGacha(uid);
  assert.equal(index.requestedArchiveUid,'');await flush();index.openHomeGacha(uid);assert.equal(index.requestedArchiveUid,'');
  index.aboutToDisappear();index.openHomeGacha(h.state.uid);assert.equal(index.requestedArchiveUid,'');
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
  h.state.fetchCalendar = async () => [h.calendar.ActCalendarEntry.fromCardPool({ pool_id: 1 })];
  index.reloadHome(true); await flush();
  local(); assert.equal(index.currentIndex, 0);
  index.requestedArchiveUid = h.state.uid;
  index.switchTo(1); assert.equal(index.currentIndex, 1); assert.equal(index.requestedArchiveUid, '');
  index.switchTo(14, h.state.uid);
  assert.equal(index.launchNoteUid, h.state.uid); assert.equal(index.requestedArchiveUid, '');
  index.aboutToDisappear();
  const source = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8');
  const start = source.indexOf('ForEach(this.homeVm.activityCards.pools,');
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
