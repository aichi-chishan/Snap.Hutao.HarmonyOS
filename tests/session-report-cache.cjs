// Production VMs and lifecycle handlers, with no transport, account store or persistent cache.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.join(__dirname, '../entry/src/main/ets');
const read = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
const uid = '100000001', region = 'cn_gf01';
const open = () => true, tick = () => new Promise(done => setImmediate(done));
const offline = async () => { throw Error('fixture.request.internal/403'); };
function deferred() {
  let resolve;
  const wait = new Promise(done => { resolve = done; });
  return { wait, resolve };
}
const programs = new Map();
function fixture() {
  const user = (id = 1, gameUid = uid, zone = region) => ({
    id, hasCookie: () => true, roles: [{ userId: id, gameUid, region: zone }]
  });
  const state = {
    now: Date.parse('2026-12-30T15:59:00Z'), pending: false, owner: user(), revision: 1,
    months: [], calendars: [], ledger: offline, acts: offline, listeners: new Set()
  };
  function session(owner, pending = false) {
    state.owner = owner; state.pending = pending; state.revision++;
    for (const fn of [...state.listeners]) fn(state.revision);
  }
  class Clock extends Date { static now() { return state.now; } }
  const users = {
    getCurrentUser: () => state.pending ? undefined : state.owner,
    sessionRevision: () => state.revision,
    isSessionTransitionPending: () => state.pending,
    addSessionRevisionListener(fn) { state.listeners.add(fn); return () => state.listeners.delete(fn); }
  };
  const mocks = {
    UserService: { UserService: { getInstance: () => users } },
    LedgerService: { LedgerService: { getInstance: () => ({
      fetchMonth(month, role, current) {
        state.months.push([month, role]); return state.ledger(month, role, current);
      }
    }) } },
    CalendarService: { CalendarService: { getInstance: () => ({
      fetchCalendar(role, current) {
        state.calendars.push(role); return state.acts(role, current);
      }
    }) } },
    AnnouncementClock: { AnnouncementClock: class { schedule() {} cancel() {} } }
  };
  function load(name) {
    const short = name.split('/').at(-1);
    if (!programs.has(name)) {
      let source = read(name);
      if (name.startsWith('pages/')) {
        source = source.slice(0, source.indexOf('  @Builder')).replace('@Component\n', '')
          .replace('export struct ', 'export class ') + '\n}';
      }
      const out = ts.transpileModule(source, { reportDiagnostics: true, compilerOptions: {
        target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS, experimentalDecorators: true
      } });
      assert.equal(out.diagnostics.length, 0, name);
      programs.set(name, new vm.Script(out.outputText, { filename: name + '.ets' }));
    }
    const exports = {};
    programs.get(name).runInNewContext({
      exports, Date: Clock, Observed: type => type, State() {}, Prop() {}, Watch: () => () => {},
      StorageProp: () => () => {}, $r: key => key, require: id => mocks[id.split('/').at(-1)] ?? {}
    });
    mocks[short] = exports;
    return exports;
  }
  load('common/Constants'); load('common/DateUtil');
  const { ServerTime } = load('common/ServerTime');
  const { DatabaseRestoreState: restore } = load('data/db/DatabaseRestoreState');
  const { Ledger } = load('model/Ledger');
  const { ActCalendarEntry: Entry } = load('model/ActCalendarEntry');
  const { ActivityLabels: labels } = load('components/ActivityLabels');
  load('service/GameCalendarRules'); load('viewmodel/SessionReportCache');
  const { LedgerViewModel: Diary } = load('viewmodel/LedgerViewModel');
  const { CalendarViewModel: Calendar } = load('viewmodel/CalendarViewModel');
  const { CalendarPage } = load('pages/CalendarPage'), { LedgerPage } = load('pages/LedgerPage');
  function ledger(month, amount, role = uid, zone = region) {
    return Ledger.fromJson({
      uid: role, region: zone, month, date: ServerTime.date(zone), optional_month: [month, 11],
      month_data: { current_primogems: amount, last_primogems: 0, current_mora: 25, last_mora: 20 },
      day_data: { current_primogems: 7, current_mora: 12 }
    });
  }
  const act = name => Object.assign(new Entry(), {
    id: 'one', name, startTime: state.now - 2000, endTime: state.now + 1000, status: 2
  });
  return { state, session, user, restore, ledger, act, labels, Diary, Calendar, CalendarPage, LedgerPage };
}

test('the same selected month is available immediately across remount, including zeroes and other visited months', async () => {
  const { state, ledger, Diary } = fixture();
  const diary = new Diary();
  state.ledger = async month => ledger(month || 12, month === 11 ? 90 : 0);
  await diary.load(uid, 1, open);
  diary.month = 11; await diary.load(uid, 1, open);
  state.ledger = offline;
  diary.month = 12; await diary.load(uid, 1, open);
  assert.equal(diary.ledger.monthData.currentPrimogems, 0);
  assert.equal(diary.ledger.dayData.currentPrimogems, 7);
  assert.equal(diary.stale, true); assert.equal(diary.message, '');
  diary.dispose(); assert.equal(diary.ledger, undefined);
  const next = new Diary(), gate = deferred();
  state.ledger = async () => { await gate.wait; return offline(); };
  const pending = next.load(uid, 1, open);
  assert.equal(next.loading, true); assert.equal(next.ledger.month, 12);
  gate.resolve(); await pending;
  next.month = 11; await next.load(uid, 1, open);
  assert.equal(next.ledger.monthData.currentPrimogems, 90);
  assert.deepEqual(state.months.map(row => row[0]), [0, 11, 12, 0, 11]);
  assert.equal(state.listeners.size, 1, 'both reports share one session listener');
});

test('China midnight removes yesterday from today and latest never reuses the old month or year', async () => {
  const { state, ledger, Diary } = fixture();
  const diary = new Diary();
  state.ledger = async month => ledger(month || 12, month === 1 ? 101 : 120);
  diary.month = 1; await diary.load(uid, 1, open);
  diary.month = 0; await diary.load(uid, 1, open);
  state.ledger = offline;
  state.now = Date.parse('2026-12-30T16:00:01Z');
  await diary.load(uid, 1, open);
  assert.equal(diary.ledger.monthData.currentPrimogems, 120); assert.equal(diary.ledger.dayData, undefined);
  state.now = Date.parse('2026-12-31T16:00:00Z');
  await diary.load(uid, 1, open);
  assert.equal(diary.ledger, undefined); assert.equal(diary.stale, false);
  assert.deepEqual(Array.from(diary.availableMonths), [12]);
  diary.month = 1; await diary.load(uid, 1, open);
  assert.equal(diary.ledger, undefined, 'last January is a different report');
  const next = new Diary(); await next.load(uid, 1, open);
  assert.equal(next.ledger, undefined); assert.deepEqual(Array.from(next.availableMonths), [12]);
  next.month = 12; await next.load(uid, 1, open);
  assert.equal(next.ledger.monthData.currentPrimogems, 120);
  const delayed = deferred(); state.ledger = () => delayed.wait;
  next.month = 0; const pending = next.load(uid, 1, open);
  state.now = Date.parse('2027-01-31T16:00:00Z'); delayed.resolve(ledger(1, 88)); await pending;
  assert.equal(next.ledger, undefined); assert.equal(next.loading, false);
});

test('first failures are retryable and a successful empty calendar replaces both memory and the previous list', async () => {
  const { state, act, labels, Diary, Calendar } = fixture();
  const diary = new Diary(), calendar = new Calendar();
  await diary.load(uid, 1, open); await calendar.load(uid, 1, open);
  assert.equal(diary.ledger, undefined); assert.equal(diary.stale, false); assert.doesNotMatch(diary.message, /403|internal/);
  assert.equal(calendar.activityFailed, true); assert.equal(calendar.hasActivityResult, false);
  const entry = act('event');
  state.acts = async () => [entry]; await calendar.load(uid, 1, open);
  calendar.dispose(); const again = new Calendar();
  state.acts = offline; const pending = again.load(uid, 1, open);
  assert.equal(again.loading, true); assert.equal(again.entries[0], entry);
  await pending; assert.equal(again.activityFailed, false); assert.equal(again.showingSaved, true);
  state.now = entry.endTime + 1;
  assert.equal(labels.status(again.entries[0], state.now), 'app.string.event_ended');
  assert.equal(again.entries[0].hasCountdown(state.now), false);
  state.acts = async () => []; await again.load(uid, 1, open);
  assert.equal(again.entries.length, 0); assert.equal(again.hasActivityResult, true);
  state.acts = offline; const empty = new Calendar(); await empty.load(uid, 1, open);
  assert.equal(empty.activityFailed, false); assert.equal(empty.hasActivityResult, true); assert.equal(empty.entries.length, 0);
  assert.equal(state.calendars.length, 5);
});

test('owner, UID, CN region, session and backup replacement all fence both reports before request and publication', async () => {
  const { state, user, session, restore, ledger, act, Diary, Calendar } = fixture();
  const diary = new Diary(), calendar = new Calendar();
  const read = async (id = 1, role = uid, current = open) => {
    await diary.load(role, id, current); await calendar.load(role, id, current);
  };
  const empty = () => { assert.equal(diary.ledger, undefined); assert.equal(calendar.entries.length, 0); };
  await read(1, uid, () => false); await read(0); await read(2); await read(1, '100000002');
  session(user(1, uid, 'cn_qd01')); await read();
  session(user(1, '800000001', 'os_asia')); await read(1, '800000001');
  session(user(), true); await read(); session(undefined); await read();
  const foreignRole = user(); foreignRole.roles[0].userId = 2; session(foreignRole); await read();
  const missing = user(); missing.hasCookie = () => false; session(missing); await read();
  assert.equal(state.months.length + state.calendars.length, 0);
  session(user()); state.ledger = async () => ledger(12, 111); state.acts = async () => [act('private')];
  await read(); assert.ok(diary.ledger); assert.equal(calendar.entries.length, 1);
  session(undefined); empty(); assert.equal(state.listeners.size, 0);
  session(user()); state.ledger = offline; state.acts = offline; await read(); empty();
  state.ledger = async () => ledger(12, 222); state.acts = async () => [act('restored')]; await read();
  const oldLedger = deferred(), oldActs = deferred();
  state.ledger = () => oldLedger.wait; state.acts = () => oldActs.wait;
  const pending = [diary.load(uid, 1, open), calendar.load(uid, 1, open)];
  restore.begin(); restore.finish(true);
  oldLedger.resolve(ledger(12, 555)); oldActs.resolve([act('old')]); await Promise.all(pending); empty();
  restore.begin(); state.ledger = offline; state.acts = offline;
  const before = state.months.length + state.calendars.length;
  await read(); empty(); assert.equal(state.months.length + state.calendars.length, before);
  restore.finish(false); await read(); empty();
  state.ledger = async () => ledger(12, 333); state.acts = async () => [act('new')]; await read();
  session(user(2)); empty();
  state.ledger = offline; state.acts = offline; await read(2); empty();
});

test('late successes from another view cannot replace a newer value or revive a successful empty list', async () => {
  const { state, ledger, act, Diary, Calendar } = fixture();
  const old = new Diary(), recent = new Diary(), first = new Calendar(), second = new Calendar();
  const oldLedger = deferred(), oldActs = deferred();
  state.ledger = () => oldLedger.wait; state.acts = () => oldActs.wait;
  const pending = [old.load(uid, 1, open), first.load(uid, 1, open)];
  state.ledger = async () => ledger(12, 200); state.acts = async () => [];
  await recent.load(uid, 1, open); await second.load(uid, 1, open);
  oldLedger.resolve(ledger(12, 100)); oldActs.resolve([act('obsolete')]); await Promise.all(pending);
  assert.equal(old.ledger.monthData.currentPrimogems, 200); assert.equal(first.entries.length, 0);
  const late = deferred(); state.ledger = () => late.wait;
  const detached = recent.load(uid, 1, open); recent.dispose(); late.resolve(ledger(12, 300)); await detached;
  state.ledger = offline; await old.load(uid, 1, open); assert.equal(old.ledger.monthData.currentPrimogems, 200);
});

test('a second CN region uses its own role and rejects wrong response months, UIDs and regions', async () => {
  const { state, user, session, ledger, Diary } = fixture();
  const diary = new Diary(), role = '500000001', zone = 'cn_qd01';
  session(user(1, role, zone));
  for (const month of [-1, 1.5, NaN, 13]) {
    diary.month = month; await diary.load(role, 1, open);
  }
  assert.equal(state.months.length, 0);
  for (const wrong of [ledger(11, 9, role, zone), ledger(12, 9, uid, zone), ledger(12, 9, role, region)]) {
    state.ledger = async () => wrong;
    diary.month = 12; await diary.load(role, 1, open);
    assert.equal(diary.ledger, undefined);
  }
  state.ledger = async () => ledger(12, 77, role, zone);
  await diary.load(role, 1, open);
  state.ledger = offline;
  const next = new Diary(); await next.load(role, 1, open);
  assert.equal(next.ledger.monthData.currentPrimogems, 77);
  assert.equal(next.ledger.region, zone); assert.equal(String(next.ledger.uid), role);
});

test('hidden calendar does not start a request and cached pages never render raw failures or fetch stored image URLs', async () => {
  const { state, CalendarPage, LedgerPage } = fixture();
  const page = Object.assign(new CalendarPage(), { currentUid: uid, currentUserId: 1, isLoggedIn: true, routeVisible: false });
  page.loadWeek = async () => {};
  page.aboutToAppear(); await tick(); assert.equal(state.calendars.length, 0);
  page.routeVisible = true; page.onRouteVisibility(); await tick(); assert.equal(state.calendars.length, 1);
  page.tick(); page.tick(); assert.equal(state.calendars.length, 1);
  assert.equal(page.localPoolIcon('https://invalid.test/UI_AvatarIcon_A.png?v=1'), 'UI_AvatarIcon_A');
  assert.equal(page.localPoolIcon('https://invalid.test/hashed.png'), '');
  page.aboutToDisappear(); page.onOwnerChanged(); await tick(); assert.equal(state.calendars.length, 1);
  await page.vm.load(uid, 1, open); assert.equal(state.calendars.length, 1);
  const ledger = new LedgerPage(); ledger.aboutToAppear(); await tick(); assert.equal(state.months.length, 0);
  ledger.aboutToDisappear();
  const diarySource = read('pages/LedgerPage'), calendarSource = read('pages/CalendarPage');
  assert.doesNotMatch(diarySource + calendarSource, /this\.vm\.message|显示上次获取/);
  assert.match(calendarSource, /this\.vm\.loading && !this\.vm\.hasActivityResult/);
  assert.match(calendarSource, /if \(!this\.vm\.showingSaved\) \{\s*Image\(icon\)/);
  assert.match(calendarSource, /entry\.endTime >= this\.now/);
});
