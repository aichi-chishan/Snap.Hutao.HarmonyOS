const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const raw = JSON.parse(fs.readFileSync(path.resolve(root, '../resources/rawfile/metadata/material_meta.json'), 'utf8'));

function createFixture() {
  const fixture = {
    prefs: new Map(),
    storage: new Map(),
    nativeLanguage: 'default',
    projects: [],
    projectReads: 0,
    metadataReads: 0,
    entries: new Map(),
    events: [],
    requestedProjects: [],
    now: Date.parse('2026-11-09T15:50:00Z'),
    timers: new Map(),
    locale: 'zh-Hans',
    systemLocale: 'zh-Hans-CN',
    calendarRequests: [],
  };
  const avatars = [
    { id: 1, quality: 4, name: 'A', icon: 'avatar_a', birth: '11/09', cultivationItems: [0, 0, 0, 0, 104367] },
    { id: 2, quality: 5, name: 'B', icon: 'avatar_b', birth: '11/10', cultivationItems: [0, 0, 0, 0, 104367] },
  ];
  const weapons = [{ id: 3, rankLevel: 5, name: 'Weapon', icon: 'weapon', cultivationItems: [114088] }];
  const materials = new Map([104367, 104370, 114088, 114092, 114096].map(id => [id, raw[id]]));
  const mocks = {
    UiSurface: { UiSurface: { dialogMaterial: () => undefined } },
    PreferencesStore: { PreferencesStore: {
      isReady: () => true,
      getNumber: (key, fallback) => fixture.prefs.get(key) ?? fallback,
      setNumber: (key, value) => fixture.prefs.set(key, value),
      getString: (key, fallback) => fixture.prefs.get(key) ?? fallback,
      setString: (key, value) => fixture.prefs.set(key, value),
    } },
    '@kit.LocalizationKit': { i18n: {
      System: {
        getSystemLocaleInstance: () => ({ toString: () => fixture.systemLocale }),
        getSystemLanguage: () => fixture.systemLocale,
        getAppPreferredLanguage: () => fixture.nativeLanguage,
        setAppPreferredLanguage: language => {
          fixture.nativeLanguage = language;
          if (language !== 'default') fixture.locale = language;
        },
      },
      getCalendar: (locale, calendarType) => {
        fixture.calendarRequests.push([locale, calendarType]);
        return { getFirstDayOfWeek: () => locale === 'en-US' || locale === 'en' ? 1 : 2 };
      },
    } },
    CultivationRepo: { CultivationRepo: {
      calendarProject: async selected => {
        fixture.projectReads++;
        const projects=fixture.readProjects ? await fixture.readProjects() : fixture.projects;
        return projects.find(project=>project.id===selected) ?? projects[0];
      },
      visitCalendarTargets: async (projectId,ids,current,visit) => {
        fixture.requestedProjects.push(projectId);
        const entries=fixture.readEntries ? await fixture.readEntries(projectId) : fixture.entries.get(projectId) ?? [];
        const active=new Set(ids);
        for(const entry of entries){
          if(!current())return;
          const materials=entry.items.map(item=>item.itemId).filter(id=>active.has(id));
          if(materials.length)visit(entry.avatarId,materials);
        }
      },
    } },
    WikiMetaService: { WikiMetaService: {
      getAvatars: async () => {
        fixture.metadataReads++;
        return fixture.locale === 'en' ? avatars.map(avatar => ({ ...avatar, name: `${avatar.name} English` })) : avatars;
      },
      getWeapons: async () => weapons,
      getMaterials: async () => fixture.locale === 'en'
        ? new Map(Array.from(materials, ([id, material]) => [id, { ...material, n: `Material ${id}` }])) : materials,
      getGachaEvents: async () => fixture.events,
    } },
    CalendarService: { CalendarService: { getInstance: () => ({ fetchCalendar: async () => [] }) } },
    // Home's clock test uses the production activity grouping and names without starting the other Home sources.
    GachaHomeStatService: {}, DailyNoteService: {}, DailyNoteCacheService: {}, SignInService: {}, RegionalContent: {},
    AnnouncementService: {}, Logger: {},
    UserService: { UserService: { getInstance: () => ({
      sessionRevision: () => 1, isSessionTransitionPending: () => false,
      addSessionRevisionListener: () => () => {},
      getCurrentUser: () => ({ id: 1, hasCookie: () => true,
        roles: [{ userId: 1, gameUid: '100000001', region: 'cn_gf01' }] }),
    }) } },
  };
  const modules = new Map();
  let timerId = 0;
  class FixtureDate extends Date {
    static now() { return fixture.now; }
  }
  function load(name) {
    const file = path.resolve(root, name + '.ets');
    if (modules.has(file)) return modules.get(file).exports;
    let source = fs.readFileSync(file, 'utf8').replace(/^@Observed\s*$/gm, '');
    const component = path.basename(file);
    if (['HomeCalendarCard.ets', 'CalendarPage.ets', 'HomeActRewardButton.ets'].includes(component)) {
      const endOfLifecycle = component === 'HomeCalendarCard.ets' ? '  build() {' : '  @Builder';
      source = source.slice(0, source.indexOf(endOfLifecycle)) + '\n}';
      source = source.replace(/@\w+(?:\([^)]*\))?\s*/g, '').replace('export struct ', 'export class ');
    }
    const compiled = ts.transpileModule(source, {
      fileName: file.replace(/\.ets$/, '.ts'),
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
      reportDiagnostics: true,
    });
    assert.equal(compiled.diagnostics.length, 0, file);
    const module = { exports: {} };
    modules.set(file, module);
    const loadDependency = id => mocks[id.split('/').at(-1)] ??
      load(path.relative(root, path.resolve(path.dirname(file), id)));
    const run = vm.runInNewContext(`(function(require,module,exports){${compiled.outputText}\n})`, {
      Date: FixtureDate,
      $r: (id, ...args) => ({ id, args }),
      AppStorage: { get: key => fixture.storage.get(key), setOrCreate: (key, value) => fixture.storage.set(key, value) },
      setTimeout: (callback,delay) => {
        const id=++timerId;
        fixture.timers.set(id,()=>{fixture.timers.delete(id);callback();});
        fixture.delay=delay;
        return id;
      },
      clearTimeout: id => fixture.timers.delete(id),
      setInterval: callback => {
        const id = ++timerId;
        fixture.timers.set(id, callback);
        return id;
      },
      clearInterval: id => fixture.timers.delete(id),
    });
    run(loadDependency, module, module.exports);
    return module.exports;
  }
  return {
    fixture,
    avatars,
    calendarEndpoint: mocks.CalendarService.CalendarService,
    service: load('service/CalendarWeekService').CalendarWeekService,
    rules: load('service/GameCalendarRules').GameCalendarRules,
    Ledger: load('model/Ledger').Ledger,
    load,
  };
}

const today = week => week.days.find(day => day.isToday);
const planned = (avatarId, ...ids) => ({ avatarId, items: ids.map(itemId => ({ itemId })) });

const settleWeek = () => new Promise(resolve => setImmediate(resolve));
function weekOwner(name) {
  const {fixture, load, service} = createFixture();
  fixture.now = Date.parse('2026-11-08T16:30:00Z');
  service.setGlobalOffset(-5);
  fixture.projects = [
    {id: 7, name: 'East', serverTimeZoneOffset: 8},
    {id: 8, name: 'Second', serverTimeZoneOffset: 8}
  ];
  fixture.entries.set(7, [planned(1, 104365)]);
  const file = name === 'CalendarPage' ? 'pages/CalendarPage' : 'components/HomeCalendarCard';
  const view = new (load(file)[name])();
  const model = view.vm ?? view.calendar;
  const source = fs.readFileSync(path.resolve(root, file + '.ets'), 'utf8');
  const invalidate = () => {
    for (const key of ['helpLocaleVersion', 'cultivationDataVersion', 'calendarSettingsVersion']) {
      const watch = source.split("@StorageProp('" + key + "')")[1]?.match(/^\s*@Watch\('([^']+)'\)/)?.[1];
      assert.ok(watch, key);
      view[watch]();
    }
  };
  const visible = show => {
    if (view.vm) { view.routeVisible = show; view.onRouteVisibility(); }
    else { view.active = show; view.syncDay(); }
  };
  const foreground = active => {
    view.foreground = active;
    if (view.vm) view.tick();
    else view.syncDay();
  };
  return {view, model, fixture, service, source, invalidate, visible, foreground};
}

for (const name of ['CalendarPage', 'HomeCalendarCard']) {
  test(name + ' distinguishes failed reads from empty plans at UTC+8 Monday and UTC−5 Sunday', async () => {
    const {view, model, fixture, service, source} = weekOwner(name);
    fixture.readProjects = async () => { throw Error('fixture failure'); };
    view.aboutToAppear(); await settleWeek();
    assert.equal(model.weekFailed, true);
    assert.equal(model.week, undefined, 'a failed project read cannot authorize the global Sunday');
    assert.equal(model.globalOffsetHours, -5, 'the independently confirmed global setting remains available');
    assert.equal(model.selectedDateMs, 0);
    assert.equal(fixture.metadataReads, 0);
    assert.deepEqual(fixture.requestedProjects, []);
    assert.equal(fixture.timers.size, 0);
    assert.match(source, /weekFailed\)\s*\{\s*(?:Button|ErrorHint)\([\s\S]*?common_error[\s\S]*?this\.loadWeek\(\)/);
    await assert.rejects(service.activeOffset(), /fixture failure/);
    fixture.readProjects = undefined;
    await view.loadWeek();
    assert.equal(model.weekFailed, false);
    assert.equal(model.week.offsetHours, 8);
    assert.equal(model.week.globalOffsetHours, -5);
    assert.equal(model.selectedDay().weekday, 1);
    assert.equal(model.selectedDay().material(104367).highlighted, true);
    model.selectedDateMs = model.week.days.find(day => day.weekday === 4).dateMs;
    view.openMaterial(104367);
    assert.equal((view.selectedMat ?? view.popupMaterial).highlighted, true);

    fixture.readEntries = async () => { throw Error(''); };
    await view.loadWeek();
    assert.equal(model.weekFailed, true, 'an empty exception message still offers retry');
    assert.equal(model.week, undefined);
    assert.equal(view.selectedMat ?? view.popupMaterial, undefined);
    assert.equal(fixture.metadataReads, 1);
    assert.equal(fixture.timers.size, 0);
    fixture.readEntries = undefined;
    await view.loadWeek();
    assert.equal(model.selectedDay().weekday, 4, 'retry preserves a manual choice for the same project and zone');
    assert.equal(model.selectedDay().material(104367).highlighted, true);

    fixture.prefs.set('cultivation.current_project_id', 8);
    fixture.readEntries = async () => { throw Error('new project unavailable'); };
    await view.loadWeek();
    assert.equal(model.week, undefined, 'no highlights or project labels carry over');
    assert.equal(model.weekFailed, true);
    fixture.readEntries = undefined;
    await view.loadWeek();
    assert.equal(model.week.projectId, 8);
    assert.equal(model.selectedDay().weekday, 1);
    assert.equal(model.selectedDay().material(104367).highlighted, false, 'a valid empty project has no highlights');
    assert.equal(model.weekFailed, false);
    model.selectedDateMs = model.week.days.find(day => day.weekday === 4).dateMs;
    fixture.projects[1].serverTimeZoneOffset = -5;
    await view.loadWeek();
    assert.equal(model.selectedDay().weekday, 0, 'a zone change also resets the picked date');
    const reads = fixture.requestedProjects.length;
    fixture.projects = [];
    await view.loadWeek();
    assert.equal(model.week.projectId, 0);
    assert.equal(model.week.offsetHours, -5);
    assert.equal(model.selectedDay().allMaterialsOpen, true);
    assert.equal(model.weekFailed, false);
    assert.equal(fixture.requestedProjects.length, reads, 'no project skips entry lookup');
    view.aboutToDisappear();
    assert.equal(fixture.timers.size, 0);
  });

  test(name + ' combines hidden changes once on the same server day and ignores obsolete work', async () => {
    const {view, model, fixture, invalidate, visible, foreground} = weekOwner(name);
    view.aboutToAppear(); await settleWeek();
    assert.equal(fixture.projectReads, 1);
    const selected = model.week.days.find(day => day.weekday === 2).dateMs;
    model.selectedDateMs = selected;
    visible(false); foreground(false);
    fixture.locale = 'en';
    invalidate(); invalidate(); await settleWeek();
    assert.equal(fixture.projectReads, 1);
    assert.equal(fixture.timers.size, 0);
    visible(true); await settleWeek();
    assert.equal(fixture.projectReads, 1, 'a visible route still waits for foreground');
    foreground(true); foreground(true); visible(true); await settleWeek();
    assert.equal(fixture.projectReads, 2);
    assert.equal(model.selectedDateMs, selected);
    assert.equal(model.selectedDay().birthdays[0].name, 'B English');
    assert.equal(fixture.metadataReads, 2);
    assert.equal(fixture.timers.size, 1);
    foreground(false); foreground(true); await settleWeek();
    assert.equal(fixture.projectReads, 2, 'a clean same-day resume only rearms the clock');

    let resolveEntries;
    fixture.readEntries = () => new Promise(resolve => { resolveEntries = resolve; });
    const stale = view.loadWeek(); await settleWeek();
    visible(false); invalidate();
    fixture.readEntries = undefined;
    fixture.prefs.set('cultivation.current_project_id', 8);
    visible(true); await settleWeek();
    assert.equal(fixture.projectReads, 4);
    assert.equal(model.week.projectId, 8);
    assert.equal(model.selectedDay().material(104367).highlighted, false);
    const current = model.week;
    resolveEntries([planned(1, 104365)]); await stale;
    assert.equal(model.week, current);
    assert.equal(fixture.metadataReads, 3, 'stale entries do not start the expensive metadata pass');
    assert.equal(fixture.timers.size, 1);

    let rejectProjects;
    fixture.readProjects = () => new Promise((_, reject) => { rejectProjects = reject; });
    const failing = view.loadWeek(); await settleWeek();
    fixture.readProjects = undefined;
    await view.loadWeek(); view.openMaterial(104367);
    const detail = view.selectedMat ?? view.popupMaterial;
    assert.ok(detail);
    rejectProjects(Error('late')); await failing;
    assert.equal(model.weekFailed, false);
    assert.equal(view.selectedMat ?? view.popupMaterial, detail);
    assert.equal(fixture.timers.size, 1);

    let resolveProjects;
    fixture.readProjects = () => new Promise(resolve => { resolveProjects = resolve; });
    const detached = view.loadWeek(); await settleWeek();
    const entriesBeforeDetach = fixture.requestedProjects.length;
    view.aboutToDisappear(); invalidate();
    resolveProjects(fixture.projects); await detached;
    assert.equal(fixture.requestedProjects.length, entriesBeforeDetach);
    assert.equal(fixture.timers.size, 0);
    assert.equal(model.weekLoading, false);
    assert.equal(model.week, undefined);
  });
}

test('calendar persists a manual fallback and inherits the selected project timezone for local server dates', async () => {
  const { fixture, service, rules } = createFixture();
  const now = Date.parse('2026-11-08T16:30:00Z');
  const defaultWeek = await service.loadWeek(now);
  assert.equal(defaultWeek.offsetHours, 8);
  assert.equal(today(defaultWeek).monthDay, '11/9');
  assert.equal(defaultWeek.days[0].weekday, 1);
  assert.equal(today(defaultWeek).dateMs, Date.parse('2026-11-08T16:00:00Z'));

  service.setGlobalOffset(-5);
  assert.equal(fixture.prefs.get('app.calendar_server_time_zone_offset'), -5);
  const manualWeek = await service.loadWeek(now);
  assert.equal(manualWeek.offsetHours, -5);
  assert.equal(today(manualWeek).monthDay, '11/8');
  assert.equal(today(manualWeek).allMaterialsOpen, true);
  assert.equal(rules.formatMonthDay(now, -5), '11-08 11:30');

  fixture.projects.push(
    { id: 1, name: '项目一', serverTimeZoneOffset: 8 },
    { id: 2, name: '项目二', serverTimeZoneOffset: 1 },
  );
  fixture.prefs.set('cultivation.current_project_id', 2);
  fixture.prefs.set('calendar.first_day_of_week', 0);
  const selectedWeek = await service.loadWeek(now);
  assert.equal(selectedWeek.globalOffsetHours, -5);
  assert.equal(selectedWeek.offsetHours, 1);
  assert.equal(selectedWeek.projectName, '项目二');
  assert.equal(today(selectedWeek).monthDay, '11/8');
  assert.equal(selectedWeek.days[0].weekday, 0);
  fixture.prefs.set('cultivation.current_project_id', 99);
  assert.equal((await service.loadWeek(now)).offsetHours, 8);
  fixture.projects.length = 0;
  assert.equal((await service.loadWeek(now)).offsetHours, -5);
  service.setGlobalOffset(0.5);
  assert.equal((await service.loadWeek(now)).offsetHours, 8);
});

test('calendar rotates all present families, lists birthdays and highlights only matching project consumers', async () => {
  const { fixture, service, rules } = createFixture();
  fixture.projects.push({ id: 7, name: '培养', serverTimeZoneOffset: 8 }, { id: 9, name: '备用', serverTimeZoneOffset: 8 });
  fixture.entries.set(7, [planned(1, 104365, 104367, 202), planned(3, 114085, 114088),
    planned(2, 104366, 114088), planned(2, 202)]);
  fixture.entries.set(9, [planned(2, 104366)]);
  fixture.prefs.set('cultivation.current_project_id', 7);
  const now = Date.parse('2026-11-09T04:00:00Z');
  const week = await service.loadWeek(now);
  assert.equal(week.days.length, 7);
  assert.equal(today(week).birthdays[0].name, 'A');
  assert.equal(week.days[1].birthdays[0].name, 'B');
  const talent = today(week).talentMats.find(item => item.id === 104367);
  assert.equal(talent.highlighted, true);
  assert.equal(talent.consumers[0].id, 2, 'higher quality first');
  assert.equal(talent.consumers[0].highlighted, false, 'unrelated items and ambiguous families do not signal a target');
  assert.equal(talent.consumers[1].highlighted, true);
  assert.equal(today(week).weaponMats[0].name, raw[114088].n);
  assert.equal(today(week).weaponMats[0].consumers[0].highlighted, true);
  assert.equal(week.days[1].weaponMats[0].id, 114092);
  assert.equal(week.days[2].weaponMats[0].id, 114096);
  assert.equal(week.days[2].talentMats.length, 0, 'skip unavailable metadata families');
  assert.equal(week.days[2].allMaterialsOpen, false);
  assert.equal(rules.materialDayPair(114085), 1);
  assert.equal(rules.materialDayPair(114089), 2);
  assert.equal(rules.materialDayPair(114093), 3);
  assert.equal(rules.materialDayPair(202), 0);

  fixture.prefs.set('cultivation.current_project_id', 9);
  const afterSwitch = today(await service.loadWeek(now));
  assert.equal(afterSwitch.talentMats[0].consumers[0].highlighted, true);
  assert.equal(afterSwitch.talentMats[0].consumers[1].highlighted, false);
  assert.equal(afterSwitch.weaponMats[0].highlighted, false);
  assert.equal(talent.consumers[0].highlighted, false, 'existing snapshot remains independent');
  assert.deepEqual(fixture.requestedProjects, [7, 9]);
});

test('calendar uses the locale week start until an explicit Sunday is saved', async () => {
  const { fixture, service, load } = createFixture();
  const locale = load('service/AppLocaleService').AppLocaleService;
  const now = Date.parse('2026-11-08T16:30:00Z');
  fixture.systemLocale = 'en-GB';
  locale.initialize();
  assert.equal(locale.requested(), 'en-GB');
  const britishWeek = await service.loadWeek(now);
  assert.equal(britishWeek.days[0].weekday, 1);
  fixture.systemLocale = 'en-US';
  assert.equal(locale.onConfigurationUpdate('en'), true);
  assert.equal(locale.requested(), 'en-US');
  assert.equal(locale.current(), 'en');
  const americanWeek = await service.loadWeek(now);
  assert.equal(americanWeek.days[0].weekday, 0);
  assert.equal(today(britishWeek).dateMs, today(americanWeek).dateMs);
  assert.equal(today(americanWeek).monthDay, '11/9');
  assert.equal(fixture.prefs.has('calendar.first_day_of_week'), false);

  assert.equal(locale.select('fr'), true);
  assert.equal(service.firstDayOfWeek(), 1);
  assert.equal(locale.select('en'), true);
  assert.equal(service.firstDayOfWeek(), 0);
  assert.deepEqual(fixture.calendarRequests, [['en-GB', 'gregory'], ['en-US', 'gregory'], ['fr', 'gregory'], ['en', 'gregory']]);
  fixture.systemLocale = 'en-GB';
  assert.equal(locale.select('system'), true);
  assert.equal(locale.restartRequired(), true);
  assert.equal(service.firstDayOfWeek(), 0, 'pending native reset keeps the current English calendar until cold start');
  service.setFirstDayOfWeek(0);
  assert.equal(fixture.prefs.get('calendar.first_day_of_week'), 0);
  assert.equal(locale.select('fr'), true);
  assert.equal((await service.loadWeek(now)).days[0].weekday, 0);
  assert.equal(fixture.calendarRequests.length, 5, 'saved Sunday does not consult the locale default');
  service.setFirstDayOfWeek(7);
  assert.equal(service.firstDayOfWeek(), 0);
});

test('character banners open all material domains for seven inclusive calendar dates in the effective timezone', async () => {
  const { fixture, service } = createFixture();
  service.setGlobalOffset(-5);
  const start = Date.parse('2026-10-01T00:10:00+08:00');
  fixture.events = [{ from: start, type: 302 }];
  assert.equal(today(await service.loadWeek(Date.parse('2026-09-30T06:00:00Z'))).allMaterialsOpen, false);
  fixture.events = [{ from: start, type: 400 }];
  assert.equal(today(await service.loadWeek(Date.parse('2026-09-29T23:59:59-05:00'))).allMaterialsOpen, false);
  const firstDay = today(await service.loadWeek(Date.parse('2026-09-30T00:00:00-05:00')));
  assert.equal(firstDay.monthDay, '9/30');
  assert.equal(firstDay.allMaterialsOpen, true);
  assert.equal(firstDay.weaponMats.length, 0);
  assert.equal(today(await service.loadWeek(Date.parse('2026-10-06T23:59:59-05:00'))).allMaterialsOpen, true);
  assert.equal(today(await service.loadWeek(Date.parse('2026-10-07T00:00:00-05:00'))).allMaterialsOpen, false);
});

test('home calendar follows the server-day rollover, preserves selected dates and marks full event dates', async () => {
  const { fixture, load } = createFixture();
  const { HomeCalendarCard } = load('components/HomeCalendarCard');
  const card = new HomeCalendarCard();
  const flush = () => new Promise(resolve => setImmediate(resolve));
  card.aboutToAppear();
  await flush();
  assert.equal(card.selectedDay().monthDay, '11/9');
  assert.equal(card.selectedMaterials()[0].id, 104367);
  card.eventDays = [Date.parse('2026-12-09T15:59:00Z')];
  assert.equal(card.hasEvent(card.selectedDay()), false);
  card.eventDays.push(Date.parse('2026-11-09T15:59:00Z'));
  assert.equal(card.hasEvent(card.selectedDay()), true);

  fixture.now = Date.parse('2026-11-09T16:01:00Z');
  for (const callback of [...fixture.timers.values()]) callback();
  await flush();
  assert.equal(card.selectedDay().monthDay, '11/10');
  assert.equal(card.selectedMaterials()[0].id, 104370);
  card.selectDate(card.calendar.week.days[0].dateMs);
  await card.loadWeek();
  assert.equal(card.selectedDay().monthDay, '11/9');
  assert.equal(card.selectedDay().birthdays[0].name, 'A');
  card.aboutToDisappear();
  assert.equal(fixture.timers.size, 0);
});

test('visible calendars reload localized names on a language change and keep the selected server date', async () => {
  const { fixture, load } = createFixture();
  const pagePath = 'pages/CalendarPage';
  const cardPath = 'components/HomeCalendarCard';
  const page = new (load(pagePath).CalendarPage)();
  const card = new (load(cardPath).HomeCalendarCard)();
  const flush = () => new Promise(resolve => setImmediate(resolve));
  const notifyLocaleChange = (pathName, view) => {
    const source = fs.readFileSync(path.resolve(root, pathName + '.ets'), 'utf8');
    const handler = source.match(/@StorageProp\('helpLocaleVersion'\)\s+@Watch\('([^']+)'\)/)?.[1];
    assert.ok(handler, pathName + ' must observe the app language version');
    return view[handler]();
  };
  page.aboutToAppear();
  card.aboutToAppear();
  await flush();
  const selectedDate = card.calendar.week.days[1].dateMs;
  card.selectDate(selectedDate);
  page.vm.selectedDateMs = selectedDate;
  assert.equal(card.selectedDay().birthdays[0].name, 'B');
  assert.equal(page.vm.selectedDay().talentMats[0].name, raw[104370].n);

  assert.equal(load('service/AppLocaleService').AppLocaleService.select('en'), true);
  notifyLocaleChange(pagePath, page);
  await notifyLocaleChange(cardPath, card);
  await flush();
  for (const view of [page.vm, card.calendar]) {
    assert.equal(view.selectedDateMs, selectedDate);
    assert.equal(view.selectedDay().birthdays[0].name, 'B English');
    assert.equal(view.selectedDay().talentMats[0].name, 'Material 104370');
  }

  page.aboutToDisappear();
  card.aboutToDisappear();
  assert.equal(load('service/AppLocaleService').AppLocaleService.select('zh-Hans'), true);
  notifyLocaleChange(pagePath, page);
  await notifyLocaleChange(cardPath, card);
  await flush();
  assert.equal(page.vm.selectedDay().birthdays[0].name, 'B English');
  assert.equal(card.selectedDay().birthdays[0].name, 'B English');
  assert.equal(card.calendar.week.days[0].weekday, 0);
});

test('home material popup uses the picked day and opens exact character and weapon Wiki routes', async () => {
  const { fixture, service, load } = createFixture();
  fixture.projects = [{ id: 7, serverTimeZoneOffset: 8 }];
  fixture.entries.set(7, [planned(2, 104367)]);
  let weeksRead = 0;
  const loadWeek = service.loadWeek.bind(service);
  service.loadWeek = (...args) => { weeksRead++; return loadWeek(...args); };
  const card = new (load('components/HomeCalendarCard').HomeCalendarCard)();
  const routes = [];
  card.getUIContext = () => ({ getRouter: () => ({ pushUrl: async route => routes.push(route) }) });
  card.aboutToAppear(); await new Promise(resolve => setImmediate(resolve));
  const thursday = card.calendar.week.days.find(day => day.weekday === 4);
  card.selectDate(thursday.dateMs);
  const talent = thursday.talentMats.find(material => material.id === 104367);
  const weapon = thursday.weaponMats.find(material => material.id === 114088);
  card.openMaterial(talent.id);
  assert.equal(card.popupMaterial, talent);
  assert.deepEqual(Array.from(card.popupMaterial.consumers, item => [item.id, item.highlighted]), [[2, true], [1, false]]);
  await card.openConsumer(talent.id, weapon.consumers[0]);
  assert.equal(routes.length, 0, 'a consumer must belong to the open material');
  await card.openConsumer(talent.id, talent.consumers[0]);
  await card.openConsumer(talent.id, talent.consumers[0]);
  assert.equal(card.popupMaterial, undefined);
  card.openMaterial(talent.id); card.openMaterial(weapon.id);
  card.dismissMaterial(talent.id);
  assert.equal(card.popupMaterial, weapon, 'late dismissal of a different anchor leaves the current popup open');
  await card.openConsumer(weapon.id, weapon.consumers[0]);
  assert.deepEqual(JSON.parse(JSON.stringify(routes)), [
    { url: 'pages/WikiAvatarPage', params: { itemId: 2 } },
    { url: 'pages/WikiWeaponPage', params: { itemId: 3 } },
  ]);
  assert.equal(card.calendar.selectedDateMs, thursday.dateMs);
  assert.equal(weeksRead, 1, 'opening and navigating reuse the already loaded week');
  card.aboutToDisappear();
});

test('the dashboard calendar routes plans through the wide shell or phone stack, without changing the activity action', async () => {
  const {load} = createFixture();
  const source = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8').replaceAll('\r\n', '\n');
  const start = source.indexOf('  private openHomeCalendar(');
  const method = source.slice(start, source.indexOf('\n  }', start) + 4);
  const compiled = ts.transpileModule('export class Shell {\n' + method + '\n}', {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
  });
  assert.equal(compiled.diagnostics.length, 0);
  const exports = {}; vm.runInNewContext(compiled.outputText, { exports });
  const visits = [];
  const shell = Object.assign(new exports.Shell(), {
    activityOwner: true, activityForeground: true, homeRouteVisible: true, currentIndex: 0, phoneTab: 0, isWide: false,
    switchTo(index) { this.currentIndex = index; visits.push(index); }, openPage(route) { visits.push(route); },
  });
  const card = new (load('components/HomeCalendarCard').HomeCalendarCard)();
  card.onTap = () => shell.openHomeCalendar(false);
  card.onOpenCultivation = () => shell.openHomeCalendar(true);
  card.aboutToAppear(); await new Promise(resolve => setImmediate(resolve));
  assert.equal(card.projectLabel().id, 'app.string.ui_nav_cultivation');
  const day = card.selectedDay();
  card.openCalendar(false); card.openCalendar(true);
  assert.deepEqual(visits, ['pages/CalendarPage', 'pages/CultivationPage']);
  assert.equal(shell.phoneTab, 0);
  shell.phoneTab = 2; card.openCalendar(true); shell.phoneTab = 0;
  shell.openingRoute = true; card.openCalendar(true); shell.openingRoute = false;
  shell.showHomeCodes = true; card.openCalendar(true); shell.showHomeCodes = false;
  card.openMaterial(day.talentMats[0].id);
  card.openCalendar(false); card.openCalendar(true);
  assert.equal(visits.length, 2, 'a material popup owns the input');
  card.selectDate(card.calendar.week.days.find(item => item.weekday === 0).dateMs);
  assert.equal(card.popupMaterial, undefined); assert.equal(card.selectedDay().allMaterialsOpen, true);
  shell.isWide = true; card.openCalendar(false); card.openCalendar(true); card.openCalendar(false);
  assert.deepEqual(visits.slice(2), ['pages/CalendarPage', 5]);
  shell.currentIndex = 0;
  card.active = false; card.openCalendar(true); card.active = true;
  card.foreground = false; card.openCalendar(true); card.foreground = true;
  card.aboutToDisappear(); card.openCalendar(false); card.openCalendar(true);
  assert.equal(visits.length, 4);
  const host = source.slice(source.indexOf('HomeCalendarCard({'), source.indexOf('HomeSignInCard({'));
  assert.match(host, /onTap:.*this\.openHomeCalendar\(false\)/);
  assert.match(host, /onOpenCultivation:.*this\.openHomeCalendar\(true\)/);
});

test('both week views show the current project, separate empty birthdays from Sunday, and keep the selected day on Back', async () => {
  const {fixture, avatars, load} = createFixture();
  avatars[1].birth = avatars[0].birth;
  const page = new (load('pages/CalendarPage').CalendarPage)();
  const card = new (load('components/HomeCalendarCard').HomeCalendarCard)();
  const routes = [], settle = () => new Promise(resolve => setImmediate(resolve));
  page.getUIContext = () => ({ getRouter: () => ({ pushUrl: async route => { routes.push(route.url); await settle(); } }) });
  page.aboutToAppear(); card.aboutToAppear(); await settle();
  assert.equal(page.projectLabel().id, 'app.string.ui_nav_cultivation');
  await page.openCultivation();
  assert.deepEqual(routes, ['pages/CultivationPage']); assert.equal(fixture.projects.length, 0);
  fixture.projects = [{id: 7, name: 'Other', serverTimeZoneOffset: 8}, {id: 8, name: 'Current', serverTimeZoneOffset: 8}];
  fixture.prefs.set('cultivation.current_project_id', 8);
  await Promise.all([card.loadWeek(), page.loadWeek()]);
  for (const view of [card, page]) {
    assert.equal(view.projectLabel().id, 'app.string.calendar_plan');
    assert.deepEqual(Array.from(view.projectLabel().args), ['Current']);
    const model = view.vm ?? view.calendar;
    assert.deepEqual(Array.from(model.selectedDay().birthdays, avatar => avatar.id), [1, 2]);
    const sunday = model.week.days.find(day => day.weekday === 0);
    model.selectedDateMs = sunday.dateMs;
    assert.equal(model.selectedDay().birthdays.length, 0);
    assert.equal(model.selectedDay().allMaterialsOpen, true);
  }
  const selected = page.vm.selectedDateMs;
  const opening = page.openCultivation();
  await page.openCultivation(); await opening;
  assert.equal(routes.length, 2, 'a second tap cannot push another page');
  page.onPageHide(); await page.openCultivation();
  page.onPageShow(); assert.equal(page.vm.selectedDateMs, selected);
  assert.equal(fixture.prefs.get('cultivation.current_project_id'), 8);
  page.showMatSheet = true; await page.openCultivation(); page.showMatSheet = false;
  page.foreground = false; await page.openCultivation(); page.foreground = true;
  page.vm.weekFailed = true; await page.openCultivation(); page.vm.weekFailed = false;
  page.aboutToDisappear(); card.aboutToDisappear(); await page.openCultivation();
  assert.equal(routes.length, 2);
  for (const file of ['components/HomeCalendarCard', 'pages/CalendarPage']) {
    const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8');
    assert.match(source, /ForEach\(this\.(?:vm\.)?selectedDay\(\)\?\.birthdays[\s\S]*?else if [^{]+\{\s*Text\(\$r\('app\.string\.calendar_no_birthdays'/);
    assert.match(source, /app\.string\.ui_card_calendar_all_materials_hint/);
    assert.match(source, /accessibilityText\(this\.projectLabel\(\)\)/);
  }
});

test('weekly material previews keep the same rows and filter planned consumers without re-reading data',async()=>{
  for(const pathName of ['components/HomeCalendarCard','pages/CalendarPage']){
    const {fixture,load}=createFixture();
    fixture.projects=[{id:7,serverTimeZoneOffset:8}];fixture.entries.set(7,[planned(1,104365)]);
    const view=new (load(pathName)[path.basename(pathName)])(),routes=[];
    view.getUIContext=()=>({getRouter:()=>({pushUrl:async route=>routes.push(route)})});
    view.aboutToAppear();await new Promise(resolve=>setImmediate(resolve));
    const model=view.vm??view.calendar;
    const day=model.selectedDay(),material=day.material(104367);
    assert.deepEqual(Array.from(day.materials,x=>x.id),[104367,114088]);
    if(view.calendar)assert.equal(view.selectedMaterials(),day.materials);
    assert.equal(material,day.talentMats[0]);
    assert.deepEqual(Array.from(material.visibleConsumers(false),x=>x.id),[2,1]);
    assert.deepEqual(Array.from(material.visibleConsumers(true),x=>x.id),[1]);
    assert.equal(material.visibleConsumers(true)[0],material.consumers[1]);
    const stamp=[fixture.projectReads,fixture.requestedProjects.length,fixture.metadataReads];
    const choose=(item)=>view.vm?view.consumerAction(item):view.consumerAction(material.id,item);
    view.openMaterial(material.id);
    const before=choose(material.consumers[1]),toggle=view.toggleAction(material.id);
    toggle();assert.equal(model.onlyPlanned,true);
    toggle();assert.equal(model.onlyPlanned,true,'a callback from the old list cannot toggle twice');
    before();choose(material.consumers[0])();
    assert.equal(routes.length,0,'an old callback and a hidden consumer cannot navigate');
    const action=choose(material.consumers[1]);
    action();action();
    assert.deepEqual(JSON.parse(JSON.stringify(routes)),[{url:'pages/WikiAvatarPage',params:{itemId:1}}]);
    view.openMaterial(material.id);assert.equal(model.onlyPlanned,false);
    const oldDay=choose(material.consumers[1]),previous=model.selectedDateMs;
    view.selectDate(-1);assert.equal(model.selectedDateMs,previous);
    view.selectDate(model.week.days.find(d=>d.weekday===4).dateMs);
    assert.equal(view.selectedMat??view.popupMaterial,undefined);
    view.openMaterial(material.id);oldDay();
    assert.equal(routes.length,1,'Monday and Thursday share a family but not the previous action');
    assert.deepEqual([fixture.projectReads,fixture.requestedProjects.length,fixture.metadataReads],stamp);
    const oldProject=choose(material.consumers[0]);
    fixture.entries.set(7,[planned(2,104366)]);
    const reading=view.loadWeek();oldProject();
    await reading;oldProject();
    assert.equal(routes.length,1,'reject old actions during and after a project refresh');
    const live=model.selectedDay().material(material.id);
    assert.deepEqual(Array.from(live.visibleConsumers(true),x=>x.id),[2]);
    const hidden=choose(live.consumers[0]);
    if(view.vm)view.onPageHide();else{view.active=false;view.syncDay();}
    hidden();view.openMaterial(material.id);await view.openBirthday(1);
    assert.equal(routes.length,1);assert.equal(view.selectedMat??view.popupMaterial,undefined);
    view.aboutToDisappear();
  }
});

test('calendar annotations use localized, readable labels and both material surfaces share the grid',async()=>{
  const {load,service,fixture}=createFixture();
  const {calendarDayDescription}=load('components/CalendarWeekdayLabel');
  const week=await service.loadWeek(fixture.now),day=today(week);
  const context={getHostContext:()=>({resourceManager:{
    getStringSync:(id,n)=>({'app.string.ui_weekday_monday':'Mon','app.string.ui_travelers_diary_today':'Today',
      'app.string.calendar_birthday_count':'Birthdays '+n,'app.string.calendar_event_ends':'An event ends'}[id]??'')
  }})};
  assert.equal(calendarDayDescription(context,day,true),'Mon 11/9 · Today · Birthdays 1 · An event ends');
  assert.equal(calendarDayDescription(context,day),'Mon 11/9 · Today · Birthdays 1');
  const noPlan=day.material(104367);
  assert.equal(noPlan.visibleConsumers(true),noPlan.consumers,'no empty filtered view when no target is highlighted');
  for(const file of ['components/HomeCalendarCard','pages/CalendarPage']){
    const source=fs.readFileSync(path.join(root,file+'.ets'),'utf8');
    assert.match(source,/CalendarConsumerGrid\(\{ rows:/);
    assert.match(source,/CalendarConsumerFilter\(\{ material:/);
    assert.match(source,/app\.string\.calendar_talent_materials/);
    assert.doesNotMatch(source,/有角色生日|有活动结束|暂无轮换材料数据|当前养成计划所需|角色天赋培养素材/);
  }
  const grid=fs.readFileSync(path.join(root,'components/CalendarConsumerGrid.ets'),'utf8');
  assert.match(grid,/passive: true, previewOnly: true/);
  assert.match(grid,/accessibilitySelected\(\$\$\.planned\)/);
  for(const language of ['zh_Hans','en']){
    const rows=JSON.parse(fs.readFileSync(path.join(root,'../resources',language,'element/activity_time.json'),'utf8')).string;
    const keys=new Map(rows.map(item=>[item.name,item.value]));
    assert.equal(keys.get('calendar_talent_materials'),language==='en'?'Talent level-up materials':'天赋培养材料');
    assert.match(keys.get('calendar_plan_only'),/%1\$d.*%2\$d/);
  }
});

test('birthday links use the selected day and stable avatar IDs in both calendar views', async () => {
  const { load } = createFixture();
  const page = new (load('pages/CalendarPage').CalendarPage)();
  const card = new (load('components/HomeCalendarCard').HomeCalendarCard)();
  for (const view of [card, page]) {
    const routes = [];
    view.getUIContext = () => ({ getRouter: () => ({ pushUrl: async route => routes.push(route) }) });
    view.aboutToAppear();
    await new Promise(resolve => setImmediate(resolve));
    const model = view.vm ?? view.calendar;
    const birthday = model.selectedDay().birthdays[0];
    assert.equal(birthday.quality, 4);
    await view.openBirthday(birthday.id);
    model.selectedDateMs = model.week.days[1].dateMs;
    await view.openBirthday(birthday.id);
    await view.openBirthday(2);
    view.aboutToDisappear();
    await view.openBirthday(2);
    assert.deepEqual(JSON.parse(JSON.stringify(routes)), [
      { url: 'pages/WikiAvatarPage', params: { itemId: 1 } },
      { url: 'pages/WikiAvatarPage', params: { itemId: 2 } },
    ]);
  }
});

test('plan changes rebind open material details and only valid consumers can navigate', async () => {
  const { fixture, load } = createFixture();
  fixture.projects = [{ id: 7, serverTimeZoneOffset: 8 }];
  for (const pathName of ['pages/CalendarPage', 'components/HomeCalendarCard']) {
    const view = new (load(pathName)[path.basename(pathName)])();
    const routes = [];
    view.getUIContext = () => ({ getRouter: () => ({ pushUrl: async route => routes.push(route) }) });
    fixture.entries.set(7, [planned(1, 104365)]);
    view.aboutToAppear();
    await new Promise(resolve => setImmediate(resolve));
    const detail = () => view.selectedMat ?? view.popupMaterial;
    view.openMaterial(104367);
    assert.equal(detail().consumers[0].highlighted, false);
    fixture.entries.set(7, [planned(2, 104366)]);
    const source = fs.readFileSync(path.resolve(root, pathName + '.ets'), 'utf8');
    const handler = source.match(/@StorageProp\('cultivationDataVersion'\)\s+@Watch\('([^']+)'\)/)?.[1];
    assert.ok(handler, pathName);
    await view[handler]();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(detail().consumers[0].highlighted, true);
    assert.equal(detail().consumers[1].highlighted, false);
    if (view.vm) {
      const weapon = view.vm.selectedDay().material(114088).consumers[0];
      await view.openConsumer(weapon);
      assert.equal(routes.length, 0);
      const avatar = detail().consumers[0];
      await view.openConsumer(avatar);
      await view.openConsumer(avatar);
      assert.equal(view.showMatSheet, false);
      view.openMaterial(114088);
      await view.openConsumer(weapon);
      assert.deepEqual(JSON.parse(JSON.stringify(routes)), [
        { url: 'pages/WikiAvatarPage', params: { itemId: 2 } },
        { url: 'pages/WikiWeaponPage', params: { itemId: 3 } },
      ]);
      view.openMaterial(104367);
      fixture.events = [{ type: 301, from: fixture.now }];
      await view.loadWeek();
      assert.equal(view.showMatSheet, false);
      assert.equal(view.selectedMat, undefined);
      fixture.events = [];
    }
    view.aboutToDisappear();
  }
});

test('home material selection follows refreshed data and clears when its day or card changes', async () => {
  const { load } = createFixture();
  const card = new (load('components/HomeCalendarCard').HomeCalendarCard)();
  card.aboutToAppear(); await new Promise(resolve => setImmediate(resolve));
  const material = card.selectedMaterials().find(item => item.id === 104367);
  card.openMaterial(material.id);
  assert.equal(load('service/AppLocaleService').AppLocaleService.select('en'), true);
  await card.loadWeek();
  assert.equal(card.popupMaterial.name, 'Material 104367');
  assert.equal(card.popupMaterial.consumers[0].name, 'B English');
  card.selectDate(card.calendar.week.days.find(day => day.weekday === 0).dateMs);
  assert.equal(card.popupMaterial, undefined);
  card.openMaterial(material.id);
  assert.equal(card.popupMaterial, undefined, 'Sunday has no rotation button');
  card.selectDate(card.calendar.week.days.find(day => day.weekday === 1).dateMs);
  card.openMaterial(material.id);
  card.aboutToDisappear();
  await card.openConsumer(material.id, material.consumers[0]);
  assert.equal(card.popupMaterial, undefined);
});

test('home and the full page share one server-midnight timer and stop it when hidden',async()=>{
  const {fixture,load}=createFixture();
  const card=new (load('components/HomeCalendarCard').HomeCalendarCard)();
  const page=new (load('pages/CalendarPage').CalendarPage)();
  const settle=()=>new Promise(resolve=>setImmediate(resolve));
  card.aboutToAppear();page.aboutToAppear();page.onPageShow();await settle();
  assert.equal(fixture.timers.size,1);assert.equal(fixture.delay,600000);
  assert.equal(page.vm.selectedDay().monthDay,'11/9');
  page.onPageHide();assert.equal(fixture.timers.size,1);
  card.active=false;card.syncDay();assert.equal(fixture.timers.size,0);
  fixture.now=Date.parse('2026-11-09T16:00:01Z');
  page.onPageShow();card.active=true;card.syncDay();await settle();
  assert.equal(page.vm.selectedDay().monthDay,'11/10');assert.equal(card.selectedDay().monthDay,'11/10');
  assert.equal(fixture.timers.size,1);assert.equal(fixture.delay,86399000);
  card.foreground=false;card.syncDay();page.foreground=false;page.tick();assert.equal(fixture.timers.size,0);
  card.aboutToDisappear();page.aboutToDisappear();
});

test('a calendar initially hidden by its route wakes on the current project date, including the new year', async () => {
  const { fixture, load } = createFixture();
  const settle = () => new Promise(resolve => setImmediate(resolve));
  fixture.projects = [{ id: 9, serverTimeZoneOffset: -5 }];
  fixture.now = Date.parse('2027-01-01T04:59:59Z');
  const page = new (load('pages/CalendarPage').CalendarPage)();
  page.routeVisible = false;
  page.aboutToAppear();
  page.onPageShow();
  await settle();
  assert.equal(page.vm.week, undefined);
  assert.equal(fixture.projectReads, 0, 'a newly mounted hidden page also defers its first local read');
  assert.equal(fixture.timers.size, 0);
  fixture.now += 1000;
  page.routeVisible = true;
  page.onRouteVisibility();
  await settle();
  assert.equal(page.vm.selectedDay().monthDay, '1/1');
  assert.equal(page.vm.selectedDay().dateMs, fixture.now);
  assert.equal(fixture.projectReads, 1);
  assert.equal(fixture.timers.size, 1);
  assert.equal(fixture.delay, 86400000);
  page.aboutToDisappear();
  assert.equal(fixture.timers.size, 0);
});

test('activity countdown ticks follow the displayed unit and the inclusive end, including updates without new network data',async()=>{
  const {fixture,load}=createFixture(),Entry=load('model/ActCalendarEntry').ActCalendarEntry;
  const labels=load('components/ActivityLabels').ActivityLabels;
  const now=fixture.now;
  const entry=Object.assign(new Entry(),{id:'live',startTime:now+90000,endTime:now+151000});
  assert.equal(Entry.nextChange([],now),0);
  assert.equal(Entry.nextChange([entry],now),now+30001);
  assert.equal(labels.status(entry,now).id,'app.string.event_upcoming');
  assert.equal(labels.countdown(entry,now).id,'app.string.announcement_starts_minutes');
  assert.equal(Entry.nextChange([entry],entry.startTime-1),entry.startTime);
  assert.equal(labels.status(entry,entry.startTime).id,'app.string.event_active');
  assert.equal(Entry.nextChange([entry],entry.startTime),entry.startTime+1001);
  assert.equal(labels.countdown(entry,entry.endTime-10).id,'app.string.event_end_seconds');
  assert.equal(entry.isOngoing(entry.endTime),true);
  assert.equal(Entry.nextChange([entry],entry.endTime),entry.endTime+1);
  assert.equal(labels.countdown(entry,entry.endTime+1).id,'app.string.event_ended');
  assert.equal(Entry.nextChange([entry],entry.endTime+1),0);
  const later=Object.assign(new Entry(),{startTime:now+90005000,endTime:now+99000000});
  assert.equal(Entry.nextChange([later],now),now+5001);
  assert.equal(Entry.nextChange([later,entry],now),now+5001);
  const page=new (load('pages/CalendarPage').CalendarPage)();
  page.aboutToAppear();await new Promise(resolve=>setImmediate(resolve));page.vm.entries=[entry];page.planNextTick();
  assert.equal(fixture.timers.size,1);assert.equal(fixture.delay,30001);
  fixture.now=entry.startTime;
  for(const callback of [...fixture.timers.values()])callback();
  assert.equal(page.now,entry.startTime);assert.equal(fixture.delay,1001);
  fixture.now=entry.endTime+1;
  for(const callback of [...fixture.timers.values()])callback();
  assert.equal(page.now,entry.endTime+1);assert.equal(fixture.delay,600000-151001);
  page.aboutToDisappear();assert.equal(fixture.timers.size,0);
});

test('malformed nested calendar rows cannot discard an entire response, valid icons retain order',()=>{
  const {load,rules}=createFixture(),Entry=load('model/ActCalendarEntry').ActCalendarEntry;
  const pool=Entry.fromCardPool({avatars:[null,[],false,{icon:'A'}, {icon:42}, {icon:' B '}],
    weapon:[null,{}, {icon:'C'}],start_timestamp:[],end_timestamp:true});
  assert.deepEqual(Array.from(pool.avatarIcons),['A','B']);assert.deepEqual(Array.from(pool.weaponIcons),['C']);
  assert.deepEqual([pool.startTime,pool.endTime],[0,0]);
  const entry=Entry.fromAct({reward_list:[null,[],{},false,{item_id:'201',name:'Reward',num:'50'},{name:'Other',num:'bad'}],
    start_timestamp:'1767225600',end_timestamp:1767225700000});
  assert.equal(entry.rewards.length,2);assert.equal(entry.rewards[0].num,50);assert.equal(entry.rewards[1].num,0);
  assert.equal(rules.formatDate(entry.startTime,8),'2026/01/01');
  assert.equal(rules.formatDate(entry.startTime,-5),'2025/12/31');
  assert.equal(rules.formatDate(entry.startTime,-5,false),'12.31');
});

test('activity progress uses the matching template and distinguishes zero, locked and absent data', () => {
  const { load } = createFixture();
  const Entry = load('model/ActCalendarEntry').ActCalendarEntry;
  const labels = load('components/ActivityLabels').ActivityLabels;
  const progress = row => labels.progress(Entry.fromAct(row));
  assert.equal(progress({ type: 'ActTypeTower', tower_detail: { is_unlock: 1, max_star: 0, total_star: '36' } }), '0/36 ★');
  assert.equal(progress({ type: 'ActTypeHardChallenge', hard_challenge_detail: { is_unlock: 'true', sub: { x: 2, y: 3 } } }), '2/3');
  assert.equal(progress({ type: 'ActTypeExplore', tower_detail: { is_unlock: false }, explore_detail: { explore_percent: '0' } }), '0%');
  assert.equal(progress({ type: 3, explore_detail: { explore_percent: 100 } }), '100%');
  const theater = round => progress({ type: 'ActTypeRoleCombat', role_combat_detail: { is_unlock: true, max_round_id: round } });
  assert.equal(theater(0).id, 'app.string.common_empty');
  assert.equal(theater(9).id, 'app.string.event_theater_act');
  assert.deepEqual(theater(9).args, [9]);
  for (const detail of ['tower_detail', 'role_combat_detail', 'hard_challenge_detail']) {
    assert.equal(progress({ [detail]: { is_unlock: '0' } }).id,
      'app.string.ui_web_hoyolab_game_record_act_calendar_hard_challenge_locked');
  }
  for (const row of [
    { tower_detail: [] }, { tower_detail: { is_unlock: true, max_star: 'bad', total_star: 36 } },
    { hard_challenge_detail: { is_unlock: true, sub: { x: 2, y: 0 } } }, { hard_challenge_detail: false },
    { role_combat_detail: { is_unlock: null, max_round_id: 4 } }, { role_combat_detail: {} },
    { explore_detail: { explore_percent: -1 } }, { explore_detail: { explore_percent: '101' } },
    { explore_detail: { explore_percent: true } }, { explore_detail: { explore_percent: 'NaN' } },
  ]) {
    assert.equal(Entry.fromAct(row).hasProgress(), false);
    assert.equal(progress(row), '');
  }
});

test('the reward button opens the appropriate surface without opening the calendar or merging duplicate rewards', () => {
  const { load } = createFixture();
  const Entry = load('model/ActCalendarEntry').ActCalendarEntry;
  const Button = load('components/HomeActRewardButton').HomeActRewardButton;
  const reward = { item_id: 201, num: '60', name: 'Primogem', rarity: 'QUALITY_ORANGE' };
  const { rewards } = Entry.fromAct({ reward_list: [null, { name: {}, icon: [], item_id: false }, reward, reward,
    { name: 'Mora', num: true, icon: 'https://example.test/UI_ItemIcon_202.png?v=1' }] });
  assert.equal(rewards.length, 3);
  assert.equal(rewards[0].iconName(), 'UI_ItemIcon_201');
  assert.equal(rewards[0].num, 60);
  assert.notEqual(rewards[0].displayKey(0), rewards[1].displayKey(1));
  assert.equal(rewards[2].iconName(), 'UI_ItemIcon_202');
  assert.equal(rewards[2].num, 0);
  const hashed = Entry.fromAct({ reward_list: [{ ...reward, icon: 'https://example.test/a62ace.png' }] });
  assert.equal(hashed.rewards[0].iconName(), 'UI_ItemIcon_201');
  const read = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
  const index = read('pages/Index');
  const button = read('components/HomeActRewardButton');
  assert.match(button, /\.onClick\(\(\) => \{ this\.openRewards\(\); \}\)/);
  assert.match(button, /GridRow\(\{ columns: 4/);
  assert.doesNotMatch(button, /onTap|openPage|getRouter/);
  for (const source of [button, read('pages/CalendarPage')]) {
    assert.match(source, /fallbackSymbol: \$r\('sys\.symbol\.gift'\)/);
  }
  assert.match(button, /fallbackBottom: this\.rewards\[slot\]\.num > 0 \? 13 : 0/);
  for (const [name, key, wide] of [['HomeActBannerCard', 'ab_', true], ['HomeActCard', 'home_act_', false]]) {
    const action = new Button();
    action.usePopup = wide;
    action.openRewards();
    assert.equal(action.showPopup || action.showSheet, false);
    action.rewards = rewards;
    assert.equal(action.qualityColor(rewards[0].rarity).id, 'app.color.five_star');
    action.openRewards();
    assert.equal(action.showPopup, wide);
    assert.equal(action.showSheet, !wide);
    action.aboutToDisappear();
    assert.equal(action.showPopup || action.showSheet, false);
    const source = read('components/' + name);
    assert.match(source, /this\.entry\.rewards\.length > 0\) \{\s*HomeActRewardButton\(/);
    assert.equal(source.includes('usePopup: true'), wide);
    assert.match(source, /\.onClick\(\(\) => this\.onTap\(\)\)/);
    assert.match(source, /ActivityLabels\.progress\(this\.entry\)/);
    const start = index.indexOf(name + '({');
    const end = index.indexOf(key + '${this.homeVm.activityRevision}', start);
    assert.ok(start >= 0 && end > start, name);
    const host = index.slice(start, end);
    assert.match(host, /onTap:[\s\S]*?openPage\('pages\/CalendarPage'\)/);
    assert.doesNotMatch(host, /\.onClick\(/, 'the calendar click must not wrap the reward button');
  }
});

test('mobile pools and the calendar use avatar then weapon order and the same live countdown window', () => {
  const { fixture, load } = createFixture();
  const Entry = load('model/ActCalendarEntry').ActCalendarEntry;
  const pool = Entry.fromCardPool({ start_timestamp: fixture.now, end_timestamp: fixture.now + 1500,
    avatars: [{ icon: 'A' }], weapon: [{ icon: 'B' }, { icon: 'C' }] });
  assert.deepEqual(Array.from(pool.poolIcons()), ['A', 'B', 'C']);
  assert.deepEqual(Array.from(Entry.fromCardPool({ weapon: [{ icon: 'B' }] }).poolIcons()), ['B']);
  for (const instant of [pool.startTime - 1, pool.startTime, pool.endTime]) {
    assert.equal(pool.hasCountdown(instant), true);
  }
  assert.equal(pool.hasCountdown(pool.endTime + 1), false);
  const labels = load('components/ActivityLabels').ActivityLabels;
  assert.deepEqual(labels.countdown(pool, pool.startTime - 20).args, [1]);
  assert.deepEqual(labels.countdown(pool, pool.endTime - 1).args, [1]);
  assert.deepEqual(labels.countdown(pool, pool.endTime).args, [0]);
  assert.equal(new Entry().hasCountdown(fixture.now), false);
  pool.endTime = pool.startTime - 1;
  assert.equal(pool.hasCountdown(pool.startTime - 100), false);
  for (const name of ['components/HomeActCard', 'pages/CalendarPage']) {
    const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
    assert.match(source, /ForEach\((?:this\.)?entry\.poolIcons\(\)/);
    assert.match(source, /entry\.hasCountdown\(this\.now(?:Ms)?\)[\s\S]*?ActivityLabels\.countdown\(/);
  }
});

test('accepted activity responses update stable-ID rows, while stale or replaced owners cannot publish progress',async()=>{
  const {load,calendarEndpoint:endpoint}=createFixture();const model=new (load('viewmodel/CalendarViewModel').CalendarViewModel)();
  const reads=[];endpoint.getInstance=()=>({fetchCalendar:()=>new Promise(resolve=>reads.push(resolve))});
  const stale=model.load('100000001',1,()=>true),fresh=model.load('100000001',1,()=>true);
  const base={id:'same',name:'Same activity',startTime:1};
  reads[1]([{...base,finished:true}]);await fresh;
  assert.equal(model.activityRevision,1);assert.equal(model.entries[0].finished,true);
  reads[0]([{...base,finished:false}]);await stale;
  assert.equal(model.activityRevision,1);assert.equal(model.entries[0].finished,true);
  const changed=model.load('100000001',1,()=>true);reads[2]([{...base,finished:false}]);await changed;
  assert.equal(model.activityRevision,2);assert.equal(model.entries[0].finished,false);
  model.clearActivities();assert.equal(model.activityRevision,3);assert.equal(model.entries.length,0);
  const source=fs.readFileSync(path.resolve(root,'pages/CalendarPage.ets'),'utf8');
  assert.match(source,/this\.vm\.activityRevision.*index.*entry\.type.*entry\.id/);
});

test('home clock changes the live activity list at the boundary, releases hidden tabs and rejects late project offsets',async()=>{
  const {fixture,load,rules}=createFixture(), Entry=load('model/ActCalendarEntry').ActCalendarEntry;
  const clock=load('viewmodel/AnnouncementClock').AnnouncementClock;
  const source=fs.readFileSync(path.join(root,'pages/Index.ets'),'utf8').replaceAll('\r\n','\n');
  const methods=['activityVisible','syncActivityClock','refreshActivityOffset'].map(name=>{
    const declaration=new RegExp('^( +)private '+name+'\\(','m').exec(source);assert.ok(declaration,name);
    const end=source.indexOf('\n'+declaration[1]+'}',declaration.index);
    assert.ok(end>declaration.index);return source.slice(declaration.index,end+declaration[1].length+2);
  });
  const tsResult=ts.transpileModule('class Index {\n'+methods.join('\n')+'\n} result=Index;',{
    compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(tsResult.diagnostics.length,0);
  const offsets=[],rejectOffsets=[],env={result:undefined,ActCalendarEntry:Entry,GameCalendarRules:rules,
    CalendarWeekService:{activeOffset:()=>new Promise((resolve,reject)=>{offsets.push(resolve);rejectOffsets.push(reject);})},
    Date:class extends Date{static now(){return fixture.now;}}};
  vm.runInNewContext(tsResult.outputText,env);
  const entry=Object.assign(new Entry(),{name:'Example',startTime:fixture.now+2000,endTime:fixture.now+4000});
  const homeVm=new (load('viewmodel/HomeViewModel').HomeViewModel)();
  homeVm.publishActivities([entry]);
  const home=Object.assign(new env.result(),{activityOwner:true,activityForeground:true,homeRouteVisible:true,
    isWide:true,currentIndex:0,phoneTab:0,showHomeCodes:false,homeActCalendarShown:true,homeVm,offsetRequest:0,activityOffsetKnown:true,offsetUpdateNeeded:false});
  home.activityClock=new clock(()=>home.syncActivityClock());
  const tick=()=>{for(const callback of [...fixture.timers.values()])callback();};
  home.syncActivityClock();assert.equal(fixture.timers.size,1);assert.deepEqual([...homeVm.activityNames],[]);
  fixture.now=entry.startTime;tick();assert.deepEqual([...homeVm.activityNames],['Example']);
  const activeNames=homeVm.activityNames;
  fixture.now=entry.endTime;tick();assert.equal(homeVm.activityNames,activeNames);
  fixture.now++;tick();assert.deepEqual([...homeVm.activityNames],[]);assert.equal(fixture.timers.size,0);
  entry.endTime+=120000;
  homeVm.publishActivities([entry]);
  for(const [key,hide,show]of [['currentIndex',2,0],['homeRouteVisible',false,true],['activityForeground',false,true],
    ['homeActCalendarShown',false,true],['showHomeCodes',true,false]]){
    home[key]=hide;home.syncActivityClock();assert.equal(fixture.timers.size,0,key);
    home[key]=show;home.syncActivityClock();assert.equal(fixture.timers.size,1,key);
  }
  home.isWide=false;home.phoneTab=3;home.syncActivityClock();assert.equal(fixture.timers.size,0);
  home.phoneTab=0;home.syncActivityClock();assert.equal(fixture.timers.size,1);
  home.refreshActivityOffset();home.refreshActivityOffset();offsets[1](-5);await Promise.resolve();
  offsets[0](8);await new Promise(resolve=>setImmediate(resolve));assert.equal(home.activityOffset,-5);
  assert.equal(home.activityOffsetKnown,true);
  home.homeRouteVisible=false;home.syncActivityClock();
  for(let i=0;i<8;i++)home.refreshActivityOffset();
  assert.equal(offsets.length,2,'no project lookup on a hidden route');
  assert.equal(home.activityOffsetKnown,false);
  home.homeRouteVisible=true;home.syncActivityClock();home.syncActivityClock();
  assert.equal(offsets.length,3);
  rejectOffsets[2](Error('failed project read'));await new Promise(resolve=>setImmediate(resolve));
  assert.equal(home.activityOffsetKnown,false,'no guessed zone after failure');
  assert.equal(home.activityOffset,-5,'leave the old value dormant until the next verified zone');
  home.syncActivityClock();assert.equal(offsets.length,3,'a timer does not poll storage on failure');
  home.activityForeground=false;home.syncActivityClock();home.activityForeground=true;home.syncActivityClock();
  assert.equal(offsets.length,4);offsets[3](1);await new Promise(resolve=>setImmediate(resolve));
  assert.equal(home.activityOffsetKnown,true);assert.equal(home.activityOffset,1);
  home.refreshActivityOffset();home.activityOwner=false;home.syncActivityClock();offsets[4](8);
  await new Promise(resolve=>setImmediate(resolve));assert.equal(home.activityOffset,1);
  assert.equal(fixture.timers.size,0);
  assert.equal((source.match(/nowMs: this\.activityNow, offsetHours: this\.activityOffset/g)||[]).length,3);
  assert.equal((source.match(/hasOffset: this\.activityOffsetKnown/g)||[]).length,3);
  const details=fs.readFileSync(path.join(root,'pages/CalendarPage.ets'),'utf8');
  assert.match(details,/if \(entry\.hasDates\(\) && this\.vm\.week !== undefined && !this\.vm\.weekFailed && !this\.vm\.weekLoading\)/);
});

test('Disorder Outbreak takes priority until its own deadline, then the main event takes over',()=>{
  const {load,fixture}=createFixture();
  const Entry=load('model/ActCalendarEntry').ActCalendarEntry,labels=load('components/ActivityLabels').ActivityLabels;
  const now=fixture.now,begin=now-60000,end=now+5*86400000;
  const sample=(seconds,end_timestamp=end)=>Entry.fromAct({type:'ActTypeHardChallenge',start_timestamp:begin,end_timestamp,
    hard_challenge_detail:{is_unlock:true,sub:{x:1,y:3,seconds}}},now);
  const entry=sample('90000');
  assert.equal(entry.outbreakEnd,now+90000000);
  assert.equal(labels.countdown(entry,now).id,'app.string.event_outbreak_days');
  assert.equal(labels.countdown(entry,entry.outbreakEnd-4500000).id,'app.string.event_outbreak_hours');
  assert.equal(labels.countdown(entry,entry.outbreakEnd-90000).id,'app.string.event_outbreak_minutes');
  assert.equal(labels.countdown(entry,entry.outbreakEnd-80).id,'app.string.event_outbreak_seconds');
  assert.equal(Entry.nextChange([entry],entry.outbreakEnd-80),entry.outbreakEnd);
  assert.equal(labels.countdown(entry,entry.outbreakEnd).id,'app.string.event_end_days');
  assert.equal(labels.countdown(entry,end+1).id,'app.string.event_ended');
  assert.equal(sample(9900000).outbreakEnd,end);
  for(const bad of [0,null,true,[],{},0.2,-1,'1e2',Number.MAX_VALUE]){
    assert.equal(sample(bad).outbreakEnd,0);
    assert.equal(labels.countdown(sample(bad),now).id,'app.string.event_end_days');
  }
  const reversed=sample(50,begin-1);
  assert.equal(labels.status(reversed,now).id,'app.string.ui_calendar_time_pending');
  assert.equal(Entry.nextChange([reversed],now),0);
  const reward=Entry.fromAct({reward_list:[{icon:'https://example.test/items/UI_ItemIcon_201.png?size=44.0#extra'}]},now);
  assert.equal(reward.rewards[0].iconName(),'UI_ItemIcon_201');
});

test('calendar weekday text uses the shared Settings resources in server date order', async () => {
  const { service, load } = createFixture();
  const { calendarDateLabel, calendarWeekdayLabel } = load('components/CalendarWeekdayLabel');
  const week = await service.loadWeek(Date.parse('2026-11-08T16:30:00Z'));
  const english = JSON.parse(fs.readFileSync(path.resolve(root, '../resources/en/element/ui_labels.json'), 'utf8'));
  const strings = new Map(english.string.map(({ name, value }) => ['app.string.' + name, value]));
  const context = { getHostContext: () => ({ resourceManager: { getStringSync: id => strings.get(id) } }) };
  assert.deepEqual(Array.from(week.days, day => strings.get(calendarWeekdayLabel(day.weekday).id)),
    ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']);
  assert.equal(calendarDateLabel(context, today(week)), 'Mon 11/9 · Today');
  assert.equal(calendarDateLabel(context, week.days[6]), 'Sun 11/15');
});

test('ledger keeps real zeroes, missing day data and valid income sources distinguishable', () => {
  const { Ledger } = createFixture();
  const ledger = Ledger.fromJson({
    month: 11,
    optional_month: [11, '11', '10', 0, 13, false],
    month_data: {
      current_primogems: 50, primogems_rate: 0, mora_rate: '',
      group_by: [null, { action: 'zero', num: 0, percent: 0 }, { action: 'source', num: 50, percent: 100 }],
    },
  });
  assert.equal(ledger.dayData, undefined);
  assert.deepEqual(Array.from(ledger.optionalMonth), [11, 10]);
  assert.equal(ledger.monthData.primogemsRate, 0);
  assert.equal(ledger.monthData.moraRate, undefined);
  assert.equal(ledger.monthData.groupBy.length, 1);
  assert.equal(ledger.monthData.groupBy[0].action, 'source');
  assert.equal(Ledger.fromJson({ day_data: { current_primogems: 0, current_mora: 0 } }).dayData.currentMora, 0);
});
