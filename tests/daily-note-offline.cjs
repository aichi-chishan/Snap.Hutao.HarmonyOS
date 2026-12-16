// No account credentials are present in this fixture. Exercise production selection SQL,
// legacy decoding, session fences and both consumers with an isolated in-memory database.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { DatabaseSync } = require('node:sqlite');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const { labels, resources } = require('./helpers/daily-note-labels.cjs');
const noteModel = labels();
const root = path.join(__dirname, '../entry/src/main/ets');
const read = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
const tick = () => new Promise(done => setImmediate(done));
function deferred() {
  let release;
  const wait = new Promise(resolve => { release = resolve; });
  return { wait, release };
}
const uid = '100000001';
const pageSource = read('pages/DailyNotePage');
function pageMethods(from, to) {
  const start = pageSource.indexOf(from), end = pageSource.indexOf(to, start);
  assert.ok(start >= 0 && end > start, from);
  return pageSource.slice(start, end);
}
const pageLogic = pageSource.slice(0, pageSource.indexOf('  @Builder'))
  .replace('@Component\n', '').replace('export struct DailyNotePage', 'export class DailyNotePage') +
  pageMethods('  private onBarAction(', '  @Builder\n  barButton(') +
  pageMethods('  private refreshTimeText(', '  /** 每 UID 追踪卡') +
  pageMethods('  private openAttendance(', '  @Builder\n  attendanceSheet(') + '\n}';
const programs = new Map();
function fixture(t) {
  const db = new DatabaseSync(':memory:');
  const state = {
    owner: 1, uid, current: undefined, tracked: new Map([[1, [uid]], [2, [uid]]]),
    revision: 0, pending: false, journal: '', reads: 0, closed: 0, gate: undefined,
    refreshes: 0, timersStarted: 0, toasts: [], allRoles: 0, cardRows: []
  };
  t.after(() => { db.close(); assert.equal(state.closed, state.reads, 'all result sets closed'); });
  db.exec([
    'CREATE TABLE user_accounts(id INTEGER PRIMARY KEY, is_selected INTEGER, is_oversea INTEGER, created_at INTEGER)',
    'CREATE TABLE user_game_roles(id INTEGER PRIMARY KEY,user_id INTEGER,game_uid TEXT,region TEXT,is_default INTEGER,nickname TEXT,level INTEGER)',
    'CREATE TABLE daily_notes(id INTEGER PRIMARY KEY,user_id INTEGER,uid TEXT,refresh_time INTEGER,raw_json TEXT DEFAULT \'\',' +
      'resin_notify_threshold INTEGER DEFAULT 114,home_coin_notify_threshold INTEGER DEFAULT 1500,notify_flags INTEGER DEFAULT 1,' +
      'current_resin INTEGER,max_resin INTEGER DEFAULT 200,resin_recovery_time TEXT DEFAULT \'480\',' +
      'finished_task_num INTEGER DEFAULT 3,total_task_num INTEGER DEFAULT 4,is_extra_task_reward_received INTEGER DEFAULT 0,' +
      'remain_resin_discount_num INTEGER,limit_resin_discount_num INTEGER,current_home_coin INTEGER,max_home_coin INTEGER,' +
      'home_coin_recovery_time TEXT,current_expedition_num INTEGER,max_expedition_num INTEGER,' +
      'expeditions_json TEXT,transformer_json TEXT,archon_json TEXT)',
    'INSERT INTO user_accounts VALUES (1,1,0,10),(2,0,0,20)',
    "INSERT INTO user_game_roles VALUES (1,1,'100000001','cn_gf01',1,'A',60)," +
      "(2,2,'100000001','cn_gf01',1,'B',55),(3,1,'100000002','cn_gf01',0,'C',57)",
    "INSERT INTO daily_notes(id,user_id,uid,refresh_time,current_resin) VALUES (1,1,'100000001',9,9)," +
      "(2,1,'100000001',10,0),(3,2,'100000001',12,180),(4,1,'100000002',13,99)"
  ].join(';\n'));
  class RdbPredicates {
    equalTo(name, value) { this[name] = value; return this; }
    orderByDesc() { return this; }
    limitAs(count) { assert.equal(count, 1); return this; }
  }
  async function querySql(sql, args = []) {
    const rows = db.prepare(sql).all(...args);
    state.reads++;
    if (state.gate) await state.gate.wait;
    let i = -1;
    return {
      getColumnIndex: key => key,
      goToFirstRow: () => (i = 0) < rows.length,
      goToNextRow: () => ++i < rows.length,
      getLong: key => Number(rows[i][key] ?? 0),
      getString: key => String(rows[i][key] ?? ''),
      close() { state.closed++; }
    };
  }
  const helper = {
    getStore: () => ({ querySql }),
    query: pred => querySql('SELECT * FROM daily_notes WHERE user_id=? AND uid=? ORDER BY refresh_time DESC,id DESC LIMIT 1',
      [pred.user_id, pred.uid])
  };
  const listeners = new Set(), timers = new Map();
  let next = 0;
  const users = {
    sessionRevision: () => state.revision,
    isSessionTransitionPending: () => state.pending,
    getCurrentUser: () => state.current,
    addSessionRevisionListener(fn) { listeners.add(fn); return () => listeners.delete(fn); }
  };
  function transition(pending) {
    state.pending = pending; state.revision++;
    for (const fn of [...listeners]) fn(state.revision);
  }
  async function settle() {
    for (const [id, fn] of [...timers]) if (timers.delete(id)) fn();
    await tick();
  }
  const prefs = {
    getCurrentUserId: () => state.owner, getCurrentUid: () => state.uid,
    getTrackedUids: id => state.tracked.get(id) ?? [], getBackupJournal: () => state.journal,
    getString: (_key, fallback) => fallback, getAutoRefreshEnabled: () => false, getRefreshIntervalMinutes: () => 30
  };
  const daily = {
    isTimerRunning: () => false, stopAutoRefresh() {}, startAutoRefresh() { state.timersStarted++; },
    trackedEntries() {
      state.allRoles++;
      return modules.DailyNoteRepo.DailyNoteRepo.listTracked((id, role) => prefs.getTrackedUids(id).includes(role));
    },
    async refresh() { state.refreshes++; throw Error('fixture network down'); },
    async refreshTrackedList() {
      state.refreshes++;
      if (state.failBatch) throw Error('fixture network down');
      return { total: 2, succeeded: 0, firstError: 'fixture network down' };
    }
  };
  const modules = {
    '@kit.ArkData': { relationalStore: { RdbPredicates } },
    RelationalStoreHelper: { RelationalStoreHelper: helper }, DailyNote: noteModel, DateUtil: noteModel,
    DailyNoteService: { NotifyFlags: noteModel.NotifyFlags, DailyNoteRefreshSummary: class { total = 0; firstError = ''; },
      DailyNoteService: { getInstance: () => daily } },
    UserService: { UserService: { getInstance: () => users } }, PreferencesStore: { PreferencesStore: prefs },
    Logger: { Logger: { warn() {} } },
    LocalizedGameDataService: { LocalizedGameDataService: { current: () => 'zh-Hans', readJson: async () => [] } },
    DailyNoteReminderService: { DailyNoteReminderService: { isEnabled: () => false } },
    NotificationHelper: { NotificationHelper: { isEnabled: () => false } },
    AnnouncementClock: { AnnouncementClock: class { schedule() {} cancel() {} } },
    SimpleDataSource: { SimpleDataSource: class { notifyDataReload(cards) { state.cardRows = [...cards]; } } }
  };
  function load(name, source = read(name)) {
    if (!programs.has(name)) {
      const code = ts.transpileModule(source, { reportDiagnostics: true, compilerOptions: {
        target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, experimentalDecorators: true
      } });
      assert.equal(code.diagnostics.length, 0, name);
      programs.set(name, new vm.Script(code.outputText, { filename: name + '.ets' }));
    }
    const exports = {};
    programs.get(name).runInNewContext({
      exports, Observed: type => type, Prop() {}, State() {}, Watch: () => () => {},
      StorageProp: () => () => {}, StorageLink: () => () => {}, $r: resources(),
      setTimeout(fn) { timers.set(++next, fn); return next; }, clearTimeout(id) { timers.delete(id); },
      require: id => modules[id.split('/').at(-1)] ?? {}
    });
    modules[name.split('/').at(-1)] = exports;
    return exports;
  }
  load('common/Constants');
  const { DatabaseRestoreState: restore } = load('data/db/DatabaseRestoreState');
  load('data/repo/DailyNoteRepo');
  const { DailyNoteCacheService: cache } = load('service/DailyNoteCacheService');
  load('viewmodel/DailyNoteViewModel');
  const { HomeViewModel } = load('viewmodel/HomeViewModel');
  const { DailyNotePage } = load('pages/DailyNotePage', pageLogic);
  const page = new DailyNotePage(), home = new HomeViewModel();
  page.toast = msg => state.toasts.push(msg);
  return { db, state, cache, restore, daily, home, page, model: page.vm, listeners, transition, settle };
}

test('first visit with no foreground session can read only the saved tracked selection, including legacy zeroes', async t => {
  const { state, home, page, model, listeners } = fixture(t);
  page.aboutToAppear();
  await home.reloadNote(''); await tick();
  assert.equal(model.readOnly, true); assert.equal(model.loaded, true);
  assert.equal(page.canDisplayNotes(), true);
  for (const rows of [state.cardRows, model.cards, home.noteEntries]) {
    assert.deepEqual(Array.from(rows, row => [row.userId, row.uid, row.note.currentResin]), [[1, uid, 0]]);
    assert.equal(rows[0].note.dailyTask.finishedTaskNum, 3);
    assert.equal(rows[0].note.dailyTask.totalTaskNum, 4);
  }
  assert.equal(home.noteEntries[0].resinThreshold, 114);
  assert.equal(home.noteCanRefresh, false); assert.equal(await home.refreshNotes(), '');
  assert.equal(await model.refresh(uid), false); assert.equal((await model.refreshTracked()).total, 0);
  assert.equal(await model.trackCurrent(), false); assert.equal(await model.untrack(1, uid), false);
  assert.equal(await model.openUidSettings(1, uid), false); assert.equal(model.launchHint(model.cards[0]), '');
  model.syncAutoRefresh(); await model.enableTrackedReminders();
  page.onBarAction(0); page.onBarAction(3); page.onCardRemove(model.cards[0]); page.onCardNotify(model.cards[0]);
  assert.equal(page.showNoteSettings, false); assert.equal(page.showUidSettings, false);
  assert.equal(page.canEditSettings(false), false); assert.equal(page.canEditSettings(true), false);
  assert.equal(state.allRoles + state.refreshes + state.timersStarted, 0);
  assert.deepEqual(state.toasts, []);
  page.active = false; page.onVisibilityChanged(); state.tracked.clear();
  page.active = true; page.onVisibilityChanged(); await tick();
  assert.equal(model.cards.length, 0); assert.equal(state.cardRows.length, 0);
  page.aboutToDisappear(); assert.equal(listeners.size, 0);
});

test('a missing or ambiguous selection, removed owner, mismatched region or missing note fails closed', async t => {
  const { db, cache, state, restore } = fixture(t);
  const read = () => cache.readSelected('');
  assert.equal((await read()).length, 1);
  assert.equal((await cache.readSelected(uid, 2)).length, 0);
  assert.equal((await cache.readSelected(uid, -1)).length, 0);
  assert.equal((await cache.readSelected('100000002')).length, 0);
  for (const sql of [
    'UPDATE user_accounts SET is_selected=0', 'UPDATE user_accounts SET is_selected=1',
    'UPDATE user_accounts SET is_oversea=1 WHERE id=1', 'DELETE FROM user_accounts WHERE id=1',
    'DELETE FROM user_game_roles WHERE id=1', 'UPDATE user_game_roles SET is_default=0 WHERE id=1',
    'UPDATE user_game_roles SET is_default=1 WHERE id=3', "UPDATE user_game_roles SET region='cn_qd01' WHERE id=1",
    'DELETE FROM daily_notes WHERE user_id=1'
  ]) {
    db.exec('SAVEPOINT edit'); db.exec(sql);
    assert.equal((await read()).length, 0, sql);
    db.exec('ROLLBACK TO edit; RELEASE edit');
  }
  for (const changes of [
    { owner: 0 }, { uid: '' }, { uid: '600000001' }, { owner: 2 }, { current: { id: 2 } },
    { current: { id: 1, isOversea: true } }, { journal: 'pending' }, { pending: true }, { tracked: new Map() }
  ]) {
    const old = { ...state }; Object.assign(state, changes);
    assert.equal((await read()).length, 0, Object.keys(changes)[0]);
    for (const key of Object.keys(changes)) state[key] = old[key];
  }
  restore.begin(); assert.equal((await read()).length, 0); restore.finish(false);
  db.exec("UPDATE daily_notes SET raw_json='bad-json' WHERE id=2");
  assert.equal((await read())[0].record.note.dailyTask.finishedTaskNum, 3);
});

test('an in-flight snapshot cannot survive a switch, journal, untrack or same-id database replacement', async t => {
  const { state, cache, restore } = fixture(t);
  for (const change of [
    () => { state.revision += 2; }, () => { state.owner = 2; }, () => { state.uid = ''; },
    () => { state.journal = 'pending'; }, () => { state.tracked = new Map(); },
    () => { restore.begin(); restore.finish(true); }
  ]) {
    const gate = deferred(); state.gate = gate;
    const before = state.reads;
    const pending = cache.readSelected(uid, 1);
    assert.equal(state.reads, before + 1);
    const { owner, uid: role, journal, tracked } = state;
    change(); gate.release();
    assert.equal((await pending).length, 0);
    Object.assign(state, { owner, uid: role, journal, tracked, gate: undefined });
  }
});

test('a detached note page releases its session listener and ignores late reads', async t => {
  const { state, page, model, listeners } = fixture(t);
  state.gate = deferred(); page.aboutToAppear();
  assert.equal(state.reads, 1); assert.equal(listeners.size, 1);
  page.aboutToDisappear(); state.gate.release(); await tick();
  assert.equal(listeners.size, 0); assert.equal(state.cardRows.length, 0);
  assert.equal(model.loaded, false); assert.equal(model.note, undefined);
});

test('same UID on another account wins over late callbacks and logout revokes already displayed rows', async t => {
  const { db, state, home, page, model, listeners, transition, settle } = fixture(t);
  const stop = home.watchSession(() => { home.reloadNote(''); });
  page.aboutToAppear(); await home.reloadNote(''); await settle();
  const previous = model.cards[0];
  const gate = deferred(); state.gate = gate;
  page.onNoteVersion(); const older = home.reloadNote('');
  transition(true);
  assert.equal(state.cardRows.length, 0); assert.equal(home.noteEntries.length, 0);
  state.gate = undefined; state.owner = 2;
  db.exec('UPDATE user_accounts SET is_selected=(id=2)');
  transition(false); await settle();
  gate.release(); await older; await settle();
  for (const rows of [model.cards, state.cardRows, home.noteEntries]) {
    assert.deepEqual(Array.from(rows, row => [row.userId, row.note.currentResin]), [[2, 180]]);
  }
  assert.equal(page.canEditCard(previous), false);
  transition(true); state.owner = 0; state.uid = '';
  db.exec('UPDATE user_accounts SET is_selected=0');
  transition(false); await settle();
  assert.equal(db.prepare('SELECT COUNT(*) n FROM user_accounts').get().n, 2);
  assert.equal(state.cardRows.length, 0); assert.equal(home.noteEntries.length, 0);
  assert.equal(model.note, undefined); assert.equal(home.noteCanRefresh, false);
  stop(); page.aboutToDisappear(); assert.equal(listeners.size, 0);
});

test('an authenticated cold read never needs a refresh and offline refresh keeps the cached values quietly', async t => {
  const { db, state, home, page, model } = fixture(t);
  db.prepare('UPDATE daily_notes SET raw_json=? WHERE id=2').run(JSON.stringify({
    current_resin: 121, max_resin: 200, finished_task_num: 1, total_task_num: 4
  }));
  state.current = { id: 1 }; home.currentUid = uid;
  Object.assign(page, { ownerId: 1, isLoggedIn: true, currentUid: uid });
  page.aboutToAppear(); await home.reloadNote(uid); await tick();
  assert.equal(model.readOnly, false); assert.equal(home.noteCanRefresh, true);
  assert.equal(state.refreshes, 0); assert.equal(model.cards[0].note.currentResin, 121);
  assert.equal(await model.refresh(uid), false);
  for (const failure of [false, true]) {
    state.failBatch = failure;
    page.onBarAction(0); await tick();
    assert.equal(await home.refreshNotes(), '');
    assert.equal(model.cards[0].note.currentResin, 121);
    assert.equal(home.noteEntries.find(row => row.userId === 1).note.currentResin, 121);
    assert.equal(model.trackedBusy, false); assert.equal(home.noteRefreshing, false);
  }
  assert.equal(state.refreshes, 5); assert.deepEqual(state.toasts, []);
  page.aboutToDisappear();
});

test('home and the note page each read one final roster whether a batch notification arrives before or after the button',async t=>{
  const {db,state,daily,home,page,model}=fixture(t);
  state.current={id:1};home.currentUid=uid;
  Object.assign(page,{ownerId:1,isLoggedIn:true,currentUid:uid});
  page.aboutToAppear();await home.reloadNote(uid);await tick();
  const readHome=home.loadNote.bind(home),readPage=model.loadTracked.bind(model);
  let homeReads=0,pageReads=0;
  home.loadNote=async generation=>{homeReads++;await readHome(generation);};
  model.loadTracked=async()=>{pageReads++;await readPage();};
  let version=0;
  const broadcast=()=>{
    page.noteVersion=version;
    page.onNoteVersion();
    return home.reloadNote(uid,version);
  };
  for(const action of ['home','page'])for(const early of [true,false]){
    const before=state.allRoles;
    homeReads=0;pageReads=0;
    version++;
    daily.refreshTrackedList=async()=>{
      db.prepare('UPDATE daily_notes SET current_resin=? WHERE id=2').run(90+version);
      if(early)broadcast();
      return {total:6,succeeded:5,firstError:'one failed',version};
    };
    if(action==='home')await home.refreshNotes();
    else page.onBarAction(0);
    await tick();await broadcast();await tick();
    assert.deepEqual([homeReads,pageReads,state.allRoles-before],[1,1,2],action+' early='+early);
    assert.equal(home.noteEntries.find(row=>row.userId===1).note.currentResin,90+version);
    assert.equal(model.cards.find(row=>row.userId===1).note.currentResin,90+version);
  }
  daily.refreshTrackedList=async()=>({total:6,succeeded:0,firstError:'offline',version:0});
  const before=state.allRoles;
  await home.refreshNotes();page.onBarAction(0);await tick();
  assert.equal(state.allRoles,before,'a failed batch does not rebuild either roster');
  assert.deepEqual(state.toasts,[]);
  page.aboutToDisappear();
  assert.match(read('pages/Index'),/this\.homeVm\.reloadNote\(uid, this\.noteDataVersion\)/);
});

test('read-only controls stay local and neither view renders a cache timestamp', () => {
  const service = read('service/DailyNoteCacheService'), card = read('components/HomeDailyNoteCard');
  assert.doesNotMatch(service, /UserRepo|[Cc]ookie|ApiClient|fetch\(|\.refresh\(|\.setCurrent/);
  assert.match(read('pages/Index'), /canRefresh: this\.homeVm\.noteCanRefresh/);
  assert.match(card, /if \(this\.canRefresh/);
  assert.match(pageSource, /if \(this\.vm\.readOnly && this\.vm\.cards\.length > 0\)/);
  assert.match(pageSource, /remoteFallback: !this\.vm\.readOnly/);
  assert.doesNotMatch(pageSource + card, /note_refreshed_at|note_refresh_time|DateUtil\.format.*refreshTime/);
});
