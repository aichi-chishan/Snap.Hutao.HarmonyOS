const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');

function harness() {
  const state = { user: { id: 1, displayName: 'fixture' }, uid: '100000001', tracked: [],
    events: [], record: undefined, fail: false, wait: undefined };
  const storage = new Map();
  const prefs = {
    getCurrentUid: () => state.uid,
    getBackupJournal: () => state.journal??'',
    getTrackedUids: () => [...state.tracked],
    setTrackedUids: (_owner, ids) => { state.events.push('track'); state.tracked = [...ids]; },
    getString: (_key, fallback) => fallback,
    setString() {}, getAutoRefreshEnabled: () => false,
  };
  const daily = {
    isTimerRunning: () => false,
    removeCardEntry: async (userId, uid) => {
      assert.ok(!state.tracked.includes(uid));state.removed = [userId,uid];return true;
    },
    trackedEntries: async () => state.targets ?? state.tracked.map(uid => ({ userId: 1, uid, nickname: 'fixture',
      region: 'cn_gf01', level: 60, record: state.record })),
    refresh: async () => {
      state.events.push('fetch');
      if (state.wait) await state.wait;
      if (state.fail) throw new Error('fixture network failure');
      const note = { rawJson: '{}', archonQuests: [], refreshTime: 10 };
      state.record = { note, resinNotifyThreshold: 120, homeCoinNotifyThreshold: 1800, notifyFlags: 0 };
      return note;
    },
  };
  const modules = {
    '../service/LocalizedGameDataService': { LocalizedGameDataService: { current: () => 'zh-Hans', readJson: async () => [] } },
    '../model/DailyNote': { DailyNoteChapterMetadata: { fromJson: () => [] } },
    '../service/DailyNoteService': { DailyNoteService: { getInstance: () => daily }, NotifyFlags: { ALL: 31 }, KEY_NOTE_VERSION: 'dailyNoteVersion' },
    '../data/repo/UserRepo': { UserRepo: { getUserById:async id=>id===state.user.id?state.user:undefined } },
    '../data/repo/DailyNoteRepo': { DailyNoteRepo: {
      get: async (id,uid) => state.get ? state.get(id,uid) : state.record,
      updateThresholds:async(id,uid,resin,home,flags)=>{
        if(state.write)await state.write(id,uid,resin,home,flags);
        Object.assign(state.record,{resinNotifyThreshold:resin,homeCoinNotifyThreshold:home,notifyFlags:flags});
      }
    } },
    '../service/UserService': { UserService: { getInstance: () => ({ getCurrentUser: () => state.user }) } },
    '../data/prefs/PreferencesStore': { PreferencesStore: prefs },
    '../model/BackgroundTask': { BackgroundTaskPolicy: { owns: () => true } },
    '../common/Constants': { RegionUtil: { regionOfUid: () => 'cn_gf01', isCnUid: uid => /^[1-5]\d{8}$/.test(uid) } },
    '../service/DailyNoteReminderService': { DailyNoteReminderService: {
      setEnabled:async flag=>{state.enabled=flag;},isEnabled:()=>!!state.enabled,
      sync: async (owner,uid) => {
        state.scheduled = [owner,uid,state.tracked.includes(uid)];
        if(state.onSchedule)await state.onSchedule(owner,uid);
      },
      cancelUid: async (owner,uid) => { state.cancelled = [owner,uid,state.tracked.includes(uid)]; } } },
    '../common/Logger': { Logger: { warn() {} } },
  };
  const source = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/viewmodel/DailyNoteViewModel.ets'), 'utf8');
  const code = ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
  } }).outputText;
  const exports = {};
  vm.runInNewContext(`(function(require,exports){${code}\n})`, {
    Observed: type => type,
    AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) },
  })(name => modules[name] || {}, exports);
  return { state, model: new exports.DailyNoteViewModel() };
}

test('adding fetches data before tracking and removing hides even a cached current-role card', async () => {
  const { state, model } = harness();
  await model.load(state.uid);
  assert.equal(await model.trackCurrent(), true);
  assert.deepEqual(state.events, ['fetch', 'track']);
  assert.deepEqual(state.scheduled,[1,state.uid,true]);
  assert.equal(model.buildCardEntries().length, 1);
  assert.equal(await model.trackCurrent(), false);
  assert.equal(state.events.filter(x => x === 'fetch').length, 1);
  assert.equal(await model.untrack(1, state.uid),true);
  assert.deepEqual(state.removed,[1,state.uid]);
  assert.deepEqual(state.cancelled,[1,state.uid,false]);
  assert.ok(model.note, 'cache remains available for later tracking');
  assert.equal(model.buildCardEntries().length, 0);
});

test('an outstanding add cannot restore a second role removed while its request was pending', async () => {
  const {state,model}=harness();state.tracked=['100000002'];
  await model.load(state.uid);let release;
  state.wait=new Promise(resolve=>{release=resolve});
  const pending=model.trackCurrent();
  while(!state.events.includes('fetch'))await new Promise(resolve=>setImmediate(resolve));
  await model.untrack(1,'100000002');release();
  assert.equal(await pending,true);assert.deepEqual(state.tracked,[state.uid]);
});

test('launch hint belongs to the pressed tracked card even across accounts and expires with the viewer or tracking', async () => {
  const { state, model } = harness();
  await model.load(state.uid);
  model.trackedEntries = [{ userId: 2, uid: '500000002' }];
  const entry = model.buildCardEntries()[0];
  assert.equal(model.launchHint(entry), '500000002');
  assert.equal(model.launchHint({ ...entry, userId: 1 }), '');
  assert.equal(model.launchHint({ ...entry, tracked: false }), '');
  assert.equal(state.uid, '100000001'); assert.equal(state.user.id, 1);
  state.user.id = 3; assert.equal(model.launchHint(entry), '');
  state.user.id = 1; state.uid = '100000003'; assert.equal(model.launchHint(entry), '');
  state.uid = '100000001'; model.trackedEntries = []; assert.equal(model.launchHint(entry), '');
});

test('a failed initial request retains the tracking entry, matching Windows AddDailyNoteAsync', async () => {
  const { state, model } = harness();
  await model.load(state.uid); state.fail = true;
  assert.equal(await model.trackCurrent(), true);
  assert.equal(model.buildCardEntries().length, 1);
  assert.equal(model.buildCardEntries()[0].note, undefined);
  assert.match(model.message, /network failure/);
});

test('changing accounts during the initial request cannot add a tracking preference for either owner', async () => {
  const { state, model } = harness();
  await model.load(state.uid);
  let release;
  state.wait = new Promise(resolve => { release = resolve; });
  const pending = model.trackCurrent();
  state.user = { id: 2, displayName: 'next' }; state.uid = '200000002'; release();
  assert.equal(await pending, false);
  assert.deepEqual(state.tracked, []);
  assert.deepEqual(state.events, ['fetch']);
});

test('a deleted current cache and a same-millisecond payload replacement cannot leave stale card data',async()=>{
  const {state,model}=harness();state.tracked=[state.uid];const published=[];
  model.onCardsChanged=items=>published.push(items);
  const note=resin=>({note:{refreshTime:11,currentResin:resin,rawJson:JSON.stringify({current_resin:resin})}});
  state.record=note(12);await model.load(state.uid);
  const version=model.cards[0].renderVersion;
  state.record=note(12);await model.reloadFromCache(state.uid);
  assert.equal(model.cards[0].renderVersion,version);
  state.record=note(19);await model.reloadFromCache(state.uid);
  assert.notEqual(model.cards[0].renderVersion,version);
  assert.equal(published.at(-1)[0].note.currentResin,19);
  state.record=undefined;await model.reloadFromCache(state.uid);
  assert.equal(model.note,undefined);assert.equal(model.lastRefreshAt,0);
  assert.equal(published.at(-1)[0].note,undefined);
  model.invalidate();assert.equal(published.at(-1).length,0);
});
test('completion of a detached or superseded refresh cannot change another owner or end a newer refresh',async()=>{
  for(const fail of [false,true]){
    const {model,state}=harness();await model.load(state.uid);
    let finishOld,finishNew;
    state.wait=new Promise(resolve=>{finishOld=resolve;});
    const old=model.refresh(state.uid);assert.equal(model.isRefreshing,true);
    state.user={id:2};state.uid='200000002';await model.load(state.uid);
    state.wait=new Promise(resolve=>{finishNew=resolve;});
    const fresh=model.refresh(state.uid);assert.equal(model.isRefreshing,true);
    state.fail=fail;finishOld();assert.equal(await old,false);
    assert.equal(model.isRefreshing,true);assert.equal(model.message,'');assert.equal(model.note,undefined);
    model.invalidate();state.fail=false;finishNew();assert.equal(await fresh,false);
    assert.equal(model.isRefreshing,false);assert.equal(model.loaded,false);assert.equal(model.note,undefined);
  }
});
test('track requests that finish after detach cannot change tracking preferences',async()=>{
  const {model,state}=harness();await model.load(state.uid);let finish;
  state.wait=new Promise(resolve=>{finish=resolve;});
  const pending=model.trackCurrent();model.invalidate();finish();
  assert.equal(await pending,false);assert.deepEqual(state.tracked,[]);assert.deepEqual(state.events,['fetch']);
});
test('card publications and foreground requests no longer use the abandoned global polling key',()=>{
  const page=fs.readFileSync(path.resolve(__dirname,'../entry/src/main/ets/pages/DailyNotePage.ets'),'utf8');
  const service=fs.readFileSync(path.resolve(__dirname,'../entry/src/main/ets/service/DailyNoteService.ets'),'utf8');
  assert.doesNotMatch(page+service,/dailyNoteChallenge|NeedGeetestError|goGeetest\(/);
  assert.match(page,/LazyForEach\(this\.cardSource/);
  assert.match(page,/this\.vm\.invalidate\(\)/);
  assert.match(page,/this\.cardSource\.notifyDataReload\(cards\)/);
  assert.equal((service.match(/RiskVerifier\.tryResolveRisk\(/g)||[]).length,1);
});

async function notificationFixture(){
  const fixture=harness(),{state,model}=fixture;
  state.tracked=[state.uid];
  state.record={note:{maxResin:200,maxHomeCoin:2400,rawJson:'{}',archonQuests:[]},
    resinNotifyThreshold:120,homeCoinNotifyThreshold:1800,notifyFlags:31};
  assert.equal(await model.openUidSettings(1,state.uid),true);
  return fixture;
}

test('a locked realm keeps its saved threshold when changing other settings, including after reopening',async()=>{
  const {state,model}=await notificationFixture();
  state.record.note.maxHomeCoin=0;
  assert.equal(await model.openUidSettings(1,state.uid),true);
  assert.equal(model.settingsHomeMax,0);
  assert.equal(model.sliderThreshold(false),0);
  await model.setUidHomeThreshold(0);
  await model.setUidResinThreshold(170);
  await model.toggleUidFlag(8);
  assert.equal(state.record.resinNotifyThreshold,170);
  assert.equal(state.record.notifyFlags,23);
  assert.equal(state.record.homeCoinNotifyThreshold,1800);
  state.record.note.maxHomeCoin=2400;
  assert.equal(await model.openUidSettings(1,state.uid),true);
  assert.equal(model.sliderThreshold(false),1800);
  await model.setUidHomeThreshold(0);
  state.record.note.maxHomeCoin=0;
  await model.openUidSettings(1,state.uid);
  await model.toggleUidFlag(8);
  state.record.note.maxHomeCoin=2400;
  await model.openUidSettings(1,state.uid);
  assert.equal(model.sliderThreshold(false),0,'an intentionally disabled threshold stays disabled');
  assert.equal(state.record.homeCoinNotifyThreshold,0);
});

test('only the edited role updates the slider ranges, without committing a smaller temporary maximum',async()=>{
  const {state,model}=await notificationFixture();
  await model.setUidResinThreshold(190);
  const entry={userId:1,uid:state.uid,record:state.record};
  const other={userId:2,uid:state.uid,record:{note:{rawJson:'{}',maxResin:80,maxHomeCoin:0}}};
  state.targets=[other,entry];
  Object.assign(state.record.note,{maxResin:160,maxHomeCoin:1200});
  await model.loadTracked();
  assert.equal(model.sliderThreshold(true),160);
  assert.equal(model.sliderThreshold(false),1200);
  await model.toggleUidFlag(4);
  assert.equal(state.record.resinNotifyThreshold,190);
  assert.equal(state.record.homeCoinNotifyThreshold,1800);
  state.write=async()=>{throw Error('disk full');};
  await assert.rejects(model.setUidHomeThreshold(1200),/disk full/);
  state.write=undefined;
  Object.assign(state.record.note,{maxResin:200,maxHomeCoin:2400});
  state.targets=[entry,other];
  await model.loadTracked();
  assert.equal(model.sliderThreshold(true),190);
  assert.equal(model.sliderThreshold(false),1800,'rollback restores the original amount, even beyond the old slider range');
  state.record.note.maxHomeCoin=1200;
  await model.loadTracked();
  await model.setUidHomeThreshold(1200);
  assert.equal(state.record.homeCoinNotifyThreshold,1200,'an explicit selection of the displayed maximum must save');
  assert.equal(state.record.resinNotifyThreshold,190);
});

test('invalid saved limits and negative edits never reach the slider or overwrite a valid threshold',async()=>{
  const {state,model}=await notificationFixture();
  Object.assign(state.record.note,{maxResin:-1,maxHomeCoin:NaN});
  state.record.resinNotifyThreshold=-2;
  await model.openUidSettings(1,state.uid);
  assert.equal(model.settingsResinMax,0);
  assert.equal(model.settingsHomeMax,0);
  assert.equal(model.settingsResinThreshold,0);
  assert.equal(model.sliderThreshold(false),0);
  Object.assign(state.record.note,{maxResin:200,maxHomeCoin:2400});
  await model.loadTracked();
  await model.setUidHomeThreshold(-1);
  await model.setUidResinThreshold(-1);
  await model.toggleUidFlag(2);
  assert.equal(state.record.resinNotifyThreshold,0);
  assert.equal(state.record.homeCoinNotifyThreshold,1800);
});

test('notification settings roll back the latest failed edit to the last committed row, including queued writes',async()=>{
  const {state,model}=await notificationFixture();
  let i=0;
  state.write=async()=>{if(++i!==1)throw Error('disk full');};
  const first=model.setUidResinThreshold(180),second=model.setUidHomeThreshold(2000);
  await first;await assert.rejects(second,/disk full/);
  assert.equal(model.settingsResinThreshold,180);assert.equal(model.settingsHomeThreshold,1800);
  assert.equal(state.record.resinNotifyThreshold,180);assert.equal(state.record.homeCoinNotifyThreshold,1800);
  await assert.rejects(model.toggleUidFlag(2),/disk full/);assert.equal(model.settingsNotifyFlags,31);
  for(const invalid of [0,3,32,1.5,NaN])await model.toggleUidFlag(invalid);
  assert.equal(i,3);
  state.journal='in progress';await assert.rejects(model.setUidResinThreshold(100),/不可用/);
  assert.equal(model.settingsResinThreshold,180);assert.equal(i,3);
  state.journal='';state.tracked=[];await assert.rejects(model.toggleUidFlag(8),/不可用/);
  assert.equal(model.settingsNotifyFlags,31);assert.equal(i,3);
  assert.equal(await model.openUidSettings(1,state.uid),false);
});

test('an earlier rejected save does not overwrite a newer edit, and reopening waits for the last write',async()=>{
  const {state,model}=await notificationFixture();
  let release,calls=0;
  state.write=async()=>{
    if(++calls===1)throw Error('conflict');
    await new Promise(resolve=>{release=resolve;});
  };
  const old=assert.rejects(model.setUidResinThreshold(130),/conflict/);
  const current=model.setUidResinThreshold(170);
  await old;assert.equal(model.settingsResinThreshold,170);
  await new Promise(resolve=>setImmediate(resolve));assert.equal(typeof release,'function');
  let settled=false;
  const reopen=model.openUidSettings(1,state.uid).then(ok=>{settled=true;return ok;});
  await new Promise(resolve=>setImmediate(resolve));assert.equal(settled,false);
  release();await current;assert.equal(await reopen,true);
  assert.equal(model.settingsResinThreshold,170);assert.equal(state.record.resinNotifyThreshold,170);
});

test('late notification reads are rejected after a newer request or removal from tracking',async()=>{
  const {state,model}=await notificationFixture();
  let release;
  state.get=async()=>{await new Promise(resolve=>{release=resolve;});return state.record;};
  const pending=model.openUidSettings(1,state.uid);
  await new Promise(resolve=>setImmediate(resolve));assert.equal(typeof release,'function');
  state.tracked=[];release();assert.equal(await pending,false);assert.equal(model.settingsUid,'');
  state.tracked=[state.uid];state.get=undefined;
  const first=model.openUidSettings(1,state.uid),second=model.openUidSettings(1,state.uid);
  assert.equal(await first,false);assert.equal(await second,true);assert.equal(model.settingsUid,state.uid);
});

test('enabling reminders covers all cached tracked owners without refreshing a selected role or forwarding data',async()=>{
  const {state,model}=harness(),scheduled=[];
  state.targets=[{userId:1,uid:state.uid,record:{}},{userId:2,uid:state.uid,record:{}},
    {userId:2,uid:'100000002'}];
  state.onSchedule=async(owner,uid)=>{scheduled.push([owner,uid]);if(owner===1)throw Error('limit');};
  await assert.rejects(model.enableTrackedReminders(),/limit/);
  assert.deepEqual(scheduled,[[1,state.uid],[2,state.uid]]);
  assert.deepEqual(state.events,[]);
  scheduled.length=0;state.onSchedule=async owner=>{scheduled.push(owner);state.enabled=false;};
  await model.enableTrackedReminders();
  assert.deepEqual(scheduled,[1]);assert.equal(state.enabled,false);
});
