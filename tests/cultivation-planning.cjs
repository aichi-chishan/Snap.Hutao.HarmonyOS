// Production input codec, calculator, repository and editor VM. SQLite is real; network/OS are fixtures.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const { DatabaseSync } = require('node:sqlite');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const plain = value => JSON.parse(JSON.stringify(value));
const defer = () => { let resolve; const promise = new Promise(done => { resolve = done; }); return { promise, resolve }; };
function harness() {
  const db = new DatabaseSync(':memory:');
  db.exec(`CREATE TABLE cultivate_projects(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT,created_at INTEGER,server_timezone_offset INTEGER NOT NULL DEFAULT 8);
    CREATE TABLE cultivate_entries(id INTEGER PRIMARY KEY AUTOINCREMENT,project_id INTEGER NOT NULL,avatar_id INTEGER NOT NULL DEFAULT 0,name TEXT NOT NULL,icon TEXT NOT NULL DEFAULT '',level INTEGER NOT NULL DEFAULT 0,target_level INTEGER NOT NULL DEFAULT 0,created_at INTEGER NOT NULL,input_json TEXT NOT NULL DEFAULT '');
    CREATE TABLE cultivate_items(id INTEGER PRIMARY KEY AUTOINCREMENT,entry_id INTEGER,item_id INTEGER,name TEXT,icon TEXT,count INTEGER,finished INTEGER);
    CREATE TABLE cultivate_inventory(project_id INTEGER,item_id INTEGER,count INTEGER,PRIMARY KEY(project_id,item_id));
    INSERT INTO cultivate_projects(id,name,created_at) VALUES(1,'One',1),(2,'Two',2);`);
  const state = { uid:'100000001', user:1, session:1, switching:false, begins:0, commits:0, rollbacks:0, inserts:0, failAfter:0, shortTable:'', shortDelete:false, open:0, closed:0, fetchList:async()=>[], fetchDetail:async()=>[], gate:undefined };
  const settings = new Map(), storage = new Map();
  class Pred {
    constructor(table){this.table=table;this.terms=[];this.values=[];this.order='';}
    equalTo(key,value){this.terms.push(`${key}=?`);this.values.push(value);return this;}
    in(key,values){
      assert.ok(values.length > 0 && values.length <= 500);
      this.terms.push(`${key} IN (${values.map(() => '?').join(',')})`);
      this.values.push(...values);
      return this;
    }
    and(){return this;}
    orderByAsc(key){this.order=` ORDER BY ${key} ASC`;return this;}
    orderByDesc(key){this.order=` ORDER BY ${key} DESC`;return this;}
    where(){return this.terms.length?' WHERE '+this.terms.join(' AND '):'';}
  }
  function query(pred) {
    const rows=db.prepare(`SELECT * FROM ${pred.table}${pred.where()}${pred.order}`).all(...pred.values);let index=-1;state.open++;
    return {goToFirstRow(){index=0;return rows.length>0;},goToNextRow:()=>++index<rows.length,
      getColumnIndex:name=>name,getLong:name=>Number(rows[index][name]),getString:name=>String(rows[index][name]),close(){state.closed++;}};
  }
  const store = {
    beginTransaction(){db.exec('BEGIN');state.begins++;},commit(){db.exec('COMMIT');state.commits++;},rollBack(){db.exec('ROLLBACK');state.rollbacks++;},querySync:query,
    insertSync(table,row){state.inserts++;if(table===state.shortTable)return -1;if(state.failAfter&&state.inserts===state.failAfter)throw Error('injected disk failure');const names=Object.keys(row);return Number(db.prepare(`INSERT INTO ${table}(${names}) VALUES(${names.map(()=>'?')})`).run(...Object.values(row)).lastInsertRowid);},
    updateSync(row,pred){const names=Object.keys(row);return Number(db.prepare(`UPDATE ${pred.table} SET ${names.map(name=>name+'=?')}${pred.where()}`).run(...Object.values(row),...pred.values).changes);},
    deleteSync(pred){if(state.shortDelete)return -1;return Number(db.prepare(`DELETE FROM ${pred.table}${pred.where()}`).run(...pred.values).changes);},
    executeSync(sql,args){return Number(db.prepare(sql).run(...args).changes);},
    batchInsertSync(table,rows){
      if(table==='cultivate_inventory') {
        const statement=db.prepare('INSERT OR REPLACE INTO cultivate_inventory(project_id,item_id,count) VALUES(?,?,?)');
        for(const row of rows)statement.run(row.project_id,row.item_id,row.count);
      } else { for(const row of rows)this.insertSync(table,row); }
      return rows.length;
    },
  };
  const avatarMeta=JSON.parse(fs.readFileSync(path.resolve(root,'../resources/rawfile/metadata/avatar_meta.json'),'utf8'));
  const weaponMeta=JSON.parse(fs.readFileSync(path.resolve(root,'../resources/rawfile/metadata/weapon_meta.json'),'utf8'));
  const wiki={getAvatars:async()=>avatarMeta,getWeapons:async()=>weaponMeta,getMaterials:async()=>new Map(),getGachaEvents:async()=>[],iconOfAvatar:()=>''};
  class Task {
    constructor(run,...args){this.run=run;this.args=args;}
    static isCanceled(){return false;}
  }
  const taskpool={Task,async execute(task){
    state.startedImport=true;
    if(state.worker)await state.worker.promise;
    return plain(task.run(...task.args));
  },cancel(){state.cancelledImport=true;}};
  const mocks={
    '@kit.ArkTS':{taskpool},
    '@kit.ArkData':{relationalStore:{RdbPredicates:Pred}},
    RelationalStoreHelper:{getStore:()=>store,query:async pred=>query(pred)},
    Logger:{info(){},warn(){}},ApiClient:{},ApiResponse:class{},HoyolabClient:{},DsSigner:{},RiskVerifier:{},RiskControlError:class extends Error{},
    Constants:{RegionUtil:{regionOfUid:()=> 'cn_gf01'},AppConstants:{}},
    UserService:{getInstance:()=>({getCurrentUser:()=>({id:state.user}),sessionRevision:()=>state.session,
      isSessionTransitionPending:()=>state.switching})},
    CharacterService:{getInstance:()=>({
      getCachedRoster:uid=>state.readRoster ? state.readRoster(uid) : {items:[],details:new Map()},
      fetchList:(...args)=>state.fetchList(...args),fetchDetail:(...args)=>state.fetchDetail(...args)})},
    BackpackService:{cultivationMaterialMetadata:async()=>new Map()},
    PreferencesStore:{getNumber:(key,fallback)=>settings.get(key)??fallback,setNumber:(key,value)=>settings.set(key,value),
      getString:(key,fallback)=>settings.get(key)??fallback,setString:(key,value)=>settings.set(key,value)},
    WikiMetaService:wiki,'./WikiMetaService':{WikiMetaService:wiki,MetaMaterial:class{}},
  };
  const cache=new Map();
  function load(relative){
    const file=path.resolve(root,relative.endsWith('.ets')?relative:relative+'.ets');if(cache.has(file))return cache.get(file).exports;
    const result=ts.transpileModule(fs.readFileSync(file,'utf8').replace(/^@Concurrent\s*$/gm,''),{fileName:file.replace('.ets','.ts'),compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
    assert.equal(result.diagnostics.length,0,file);const module={exports:{}};cache.set(file,module);
    function requireLocal(name){if(mocks[name])return mocks[name];const key=path.basename(name);if(key==='Constants')return mocks.Constants;if(mocks[key])return {[key]:mocks[key]};return load(path.resolve(path.dirname(file),name));}
    vm.runInNewContext('(function(require,module,exports){'+result.outputText+'\n})',{Observed:target=>target,
      AppStorage:{get:key=>key==='currentUid'?state.uid:storage.get(key),setOrCreate:(key,value)=>storage.set(key,value)},
      Date,Map,Set,Error,Number,Array,JSON})(requireLocal,module,module.exports);
    return module.exports;
  }
  const {CultivationDraft:Draft}=load('model/CultivationDraft');
  const {CultivationRepo:repo}=load('data/repo/CultivationRepo');
  const {CultivationService:service}=load('service/CultivationService');
  const {CultivationDraftViewModel:Editor}=load('viewmodel/CultivationDraftViewModel');
  const {CalculateService:Calculator}=load('service/CalculateService');
  const calculator=Calculator.getInstance();
  const rows=table=>plain(db.prepare('SELECT * FROM '+table+' ORDER BY id').all());
  const snapshot=()=>JSON.stringify(['cultivate_projects','cultivate_entries','cultivate_items'].map(rows));
  const close=()=>{assert.equal(state.open,state.closed);db.close();};
  return {db,state,Draft,repo,service,Editor,calculator,rows,snapshot,close,load,settings,storage,wiki,backpack:mocks.BackpackService};
}

test('material reads are bounded by batches and preserve per-entry order, empty targets and project isolation', async () => {
  const h = harness();
  const entry = h.db.prepare("INSERT INTO cultivate_entries(id,project_id,avatar_id,created_at,name) VALUES(?,?,?,?,'target')");
  const item = h.db.prepare('INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES(?,?,?,?,?,?)');
  entry.run(2000, 2, 42, 2000);
  item.run(2000, 42, 'other', '', 1, 0);
  let inserted = 0;
  for (const count of [0, 1, 500, 501, 1001]) {
    while (inserted < count) {
      const id = ++inserted;
      entry.run(id, 1, 10000000 + id, id);
      if (id % 3 !== 0) {
        item.run(id, 99, 'first', 'icon', id, 1);
        item.run(id, 11, 'second', '', 1, 0);
      }
    }
    const before = h.state.open;
    const rows = await h.repo.getEntries(1);
    assert.equal(h.state.open - before, 1 + Math.ceil(count / 500));
    assert.equal(rows.length, count);
    for (const [index, row] of rows.entries()) {
      assert.equal(row.id, count - index);
      assert.deepEqual(plain(row.items.map(x => [x.itemId, x.count, x.finished])),
        row.id % 3 === 0 ? [] : [[99, row.id, true], [11, 1, false]]);
    }
  }
  h.close();
});

test('the first project guide waits for a successful read and stays distinct from empty goals and filter misses', async () => {
  const h = harness();
  const { CultivationViewModel, CultivationPlanState: State } = h.load('viewmodel/CultivationViewModel');
  const { CultivationFilterToken: Token, CultivationFilterKind: Kind } = h.load('model/CultivationFilterToken');
  const source = fs.readFileSync(path.join(root, 'pages/CultivationPage.ets'), 'utf8').replaceAll('\r\n', '\n');
  const start = source.indexOf('  private openProjectEditor(');
  const opening = source.slice(start, source.indexOf('\n  }', start) + 4);
  const compiled = ts.transpileModule('export class Page {\n' + opening + '\n}', {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
  });
  assert.equal(compiled.diagnostics.length, 0);
  const exports = {}; vm.runInNewContext(compiled.outputText, { exports });
  h.db.exec('DELETE FROM cultivate_projects');
  const model = new CultivationViewModel(), page = Object.assign(new exports.Page(), {
    vm: model, attached: true, foreground: true, routeVisible: true, showCreateProject: false,
    projectName: 'old draft', projectOffsetIndex: 2, projectEditorToken: 0,
  });
  const projects = h.repo.getProjects, gate = defer();
  h.repo.getProjects = () => gate.promise;
  const loading = model.loadPlan();
  assert.equal(model.planState, State.Loading); assert.equal(model.planLoading, true);
  page.openProjectEditor(); assert.equal(page.showCreateProject, false);
  gate.resolve([]); await loading;
  assert.equal(model.planState, State.NoProjects); assert.equal(model.currentProjectId, 0);
  h.repo.getProjects = async () => { throw Error('fixture read error'); };
  await model.loadPlan();
  assert.equal(model.planState, State.Failed); assert.match(model.planMessage, /fixture read error/);
  assert.equal(model.planLoading, false);
  h.repo.getProjects = projects; await model.loadPlan();
  assert.equal(model.planMessage, ''); assert.equal(model.planState, State.NoProjects);
  page.openProjectEditor();
  assert.equal(page.showCreateProject, true); assert.equal(page.projectName, ''); assert.equal(page.projectOffsetIndex, 0);
  assert.equal(h.rows('cultivate_projects').length, 0, 'opening a guide does not create a default project');
  assert.equal(await model.createProject('First', 8), true);
  assert.equal(model.planState, State.NoGoals); assert.ok(model.currentProjectId > 0);
  const read = h.repo.getEntries;
  h.repo.getEntries = async () => { throw Error('entry read failed'); };
  await model.loadPlan(); assert.equal(model.planState, State.Failed);
  h.repo.getEntries = read;
  await h.service.save(model.currentProjectId, await h.service.calculate([await h.service.offlineAvatar(10000002)]), false);
  await model.loadPlan();
  assert.equal(model.planState, State.Ready); assert.equal(model.planMessage, '');
  assert.equal(model.filteredEntries([new Token(Kind.Name, 'definitely absent')]).length, 0);
  assert.equal(model.planState, State.Ready, 'a search miss is not an empty project');
  await model.deleteCurrentProject(model.currentProjectId);
  assert.equal(model.planState, State.NoProjects);
  assert.match(source, /CultivationPlanState\.NoProjects[\s\S]*?cultivate_first_title[\s\S]*?this\.openProjectEditor\(\)/);
  assert.match(source, /CultivationPlanState\.Failed[\s\S]*?common_retry[\s\S]*?this\.loadSavedPlan\(\)/);
  assert.match(source, /CultivationPlanState\.NoGoals[\s\S]*?this\.targetLink\(0\)[\s\S]*?this\.targetLink\(2\)/);
  assert.match(source, /this\.matchingGoals === 0[\s\S]*?cultivate_plan_no_matches/);
  h.close();
});

test('a late project failure never replaces the newly selected plan or starts obsolete inventory work', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const model = new CultivationViewModel();
  await model.loadPlan();
  const gate = defer();
  const original = h.repo.getEntries;
  h.repo.getEntries = async id => {
    if (id !== 1) return original(id);
    await gate.promise;
    throw Error('obsolete');
  };
  const previous = model.reloadEntries();
  await model.selectProject(2);
  const before = h.state.open;
  gate.resolve();
  await previous;
  assert.equal(model.currentProjectId, 2);
  assert.equal(model.planMessage, '');
  assert.equal(model.planLoading, false);
  assert.equal(h.state.open, before);
  await model.selectProject(1);
  assert.match(model.planMessage, /obsolete/, 'a failure for the current project remains visible');
  h.close();
});

test('inventory computes a single rotation snapshot for all rows', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const model = new CultivationViewModel();
  let snapshots = 0;
  model.materialWeekday = () => { snapshots++; return 0; };
  await model.loadPlan();
  assert.equal(snapshots, 1);
  assert.equal(model.inventoryRows.find(row => row.itemId === 104303).availableToday, true);
  assert.equal(model.inventoryRows.find(row => row.itemId === 104003).availableToday, false);
  h.close();
});

test('today-first cards and statistics use the same 04:00 reset without changing the saved order or pending edits', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const { CultivationFilterKind: Kind, CultivationFilterToken: Token } = h.load('model/CultivationFilterToken');
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES
    (1,1,10000002,'checked',1), (2,1,11501,'weapon',2), (3,1,10000003,'mixed',3),
    (4,1,10000046,'mora',4), (5,1,10000048,'tuesday',5);
    INSERT INTO cultivate_items(entry_id,item_id,count,finished) VALUES
    (1,104303,1,1), (2,114008,1,0), (3,104301,1,0), (3,104305,1,0), (4,202,20,0), (5,104306,1,0);`);
  const model = new CultivationViewModel();
  await model.loadPlan();
  const original = h.snapshot(), reads = h.state.open, revision = model.inventoryRevision;
  const order = (filter = []) => Array.from(model.filteredEntries(filter), entry => entry.id);
  const avatars = [new Token(Kind.Target, '1')];
  const mixed = model.planEntries.find(entry => entry.id === 3);
  const firstNeeded = () => model.filteredMaterials('', false, true)[0].itemId;
  const reset = Date.UTC(2024, 0, 1, 20); // Tuesday 04:00 in UTC+8.
  model.refreshMaterialRotation(reset - 1);
  assert.equal(model.nextMaterialChange(reset - 1), reset);
  assert.deepEqual(order(), [3, 1, 5, 4, 2], 'checked items still count for Windows IsToday');
  assert.deepEqual(order(avatars), [3, 1, 5, 4]);
  assert.equal(model.entryRotation(mixed), 1);
  assert.equal(model.isTodayItem(104301), true);
  assert.equal(firstNeeded(), 104301);
  assert.equal(model.refreshMaterialRotation(reset), true);
  assert.equal(model.refreshMaterialRotation(reset + 1), false);
  assert.equal(model.nextMaterialChange(reset), Date.UTC(2024, 0, 2, 16));
  assert.deepEqual(order(), [5, 3, 2, 4, 1]);
  assert.deepEqual(order(avatars), [5, 3, 4, 1]);
  assert.equal(model.entryRotation(mixed), 2, 'the card key changes even when only its highlighted item changed');
  assert.equal(model.isTodayItem(104301), false);
  assert.equal(model.isTodayItem(104305), true);
  assert.equal(firstNeeded(), 104305);
  model.refreshMaterialRotation(Date.UTC(2024, 0, 6, 20)); // Sunday
  assert.deepEqual(order(), [5, 3, 2, 1, 4]);
  assert.equal(model.isTodayItem(202), false);
  assert.deepEqual(Array.from(model.planEntries, entry => entry.id), [5, 4, 3, 2, 1]);
  assert.equal(model.inventoryRevision, revision);
  assert.equal(h.state.open, reads);
  assert.equal(h.snapshot(), original);
  assert.match(await model.setInventoryCount(1, 104305, 7), /已更新库存/);
  h.close();
});

test('project time zone and seven banner dates change the active cards at midnight, including after resume', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  h.db.exec(`UPDATE cultivate_projects SET server_timezone_offset=-5 WHERE id=2;
    INSERT INTO cultivate_entries(id,project_id,avatar_id,created_at,name) VALUES(1,1,10000002,1,'target'),(2,2,11501,2,'other');
    INSERT INTO cultivate_items(entry_id,item_id,count,finished) VALUES(1,104303,1,0),(2,114008,1,0);`);
  const hour = 3600000;
  const midnight = Date.UTC(2024, 0, 2, 5); // Tuesday 00:00 in UTC-5.
  const end = midnight + 7 * 24 * hour;
  h.wiki.getGachaEvents = async () => [{ type: 400, from: midnight + 8 * hour }];
  const model = new CultivationViewModel();
  await model.loadPlan();
  await model.selectProject(2);
  assert.deepEqual(Array.from(model.filteredEntries([]), entry => entry.id), [2]);
  let now = midnight - 1;
  model.refreshMaterialRotation(now);
  assert.equal(model.isTodayItem(114008), false);
  const source = fs.readFileSync(path.join(root, 'pages/CultivationPage.ets'), 'utf8').replaceAll('\r\n', '\n');
  const methods = ['private syncMaterialClock', 'private cancelAccountReload', 'aboutToDisappear'].map(name => {
    const start = source.indexOf('  ' + name + '(');
    assert.ok(start >= 0);
    return source.slice(start, source.indexOf('\n  }', start) + 4);
  });
  const compiled = ts.transpileModule('export class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
  });
  assert.equal(compiled.diagnostics.length, 0);
  const exports = {};
  vm.runInNewContext(compiled.outputText, { exports, Date: { now: () => now } });
  let alarm = 0, refreshes = 0;
  const page = Object.assign(new exports.Page(), {
    vm: model, attached: true, routeVisible: true, foreground: true, editInventory: false, review: 0,
    accountReload: -1, accountRequest: 0, rosterWatch: 0, pendingAccountReload: false,
    findFocus: { cancel() {} }, materialClock: { schedule(at) { alarm = at; }, cancel() { alarm = 0; } },
    refreshMaterials() { refreshes++; }, draftVm: { cancel() {} }, targetSource: { notifyDataReload() {} },
  });
  page.syncMaterialClock();
  assert.equal(alarm, midnight);
  page.foreground = false; page.syncMaterialClock();
  assert.equal(alarm, 0);
  now = midnight; page.foreground = true; page.syncMaterialClock();
  assert.equal(model.isTodayItem(114008), true);
  assert.equal(model.entryRotation(model.planEntries[0]), 0);
  assert.equal(alarm, midnight + 4 * hour);
  assert.equal(refreshes, 1);
  now = end - 1; page.syncMaterialClock();
  assert.equal(alarm, end);
  assert.equal(refreshes, 1);
  page.routeVisible = false; page.syncMaterialClock();
  assert.equal(alarm, 0);
  now = end; page.routeVisible = true; page.syncMaterialClock();
  assert.equal(model.isTodayItem(114008), false, 'Tuesday before 04:00 returns to the Monday rotation');
  assert.equal(refreshes, 2);
  now = end + 4 * hour; page.editInventory = true; page.syncMaterialClock();
  assert.equal(model.isTodayItem(114008), true);
  assert.equal(refreshes, 2, 'manual inventory editing does not reload the list');
  page.aboutToDisappear();
  assert.equal(alarm, 0);
  h.close();
});

test('an empty project accepts 7.2 inventory before planning and keeps counts isolated across projects', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const { InventoryMaterialReference: reference } = h.load('model/InventoryMaterialReference');
  const source = JSON.parse(fs.readFileSync(path.resolve(root, '../resources/rawfile/metadata/material_meta.json'), 'utf8'));
  h.wiki.getMaterials = async () => new Map(Object.entries(source).map(([key, entry]) => [Number(key), entry]));
  const model = new CultivationViewModel();
  await model.loadPlan();
  assert.equal(model.planEntries.length, 0);
  assert.equal(model.inventoryRows.length, 523);
  assert.equal(model.filteredMaterials('', false, false).length, 0);
  for (const id of [101273, 101274, 104367, 104368, 104370, 104371, 104372, 104373,
    112148, 112149, 112150, 112153, 112155, 112156, 112157, 112158, 112159, 112160, 113092, 113093,
    114085, 114086, 114087, 114088, 114089, 114090, 114091, 114092, 114093, 114095, 114096]) {
    assert.equal(reference.includes(id), true, String(id));
    const row = model.filteredMaterials(String(id), true, false)[0];
    assert.equal(row.name, source[id].n);
    assert.equal(row.known, false);
  }
  assert.equal(reference.includes(112001), false);
  assert.equal(reference.includes(104300), true);
  assert.deepEqual(plain(model.filteredMaterials(' 荣光 ', true, true).map(row => row.itemId)), [104371, 104372, 104373]);
  assert.match(await model.setInventoryCount(1, 104371, 9), /已更新库存/);
  await model.selectProject(2);
  assert.equal(model.filteredMaterials('104371', true, false)[0].known, false);
  await model.selectProject(1);
  assert.equal(model.filteredMaterials('104371', true, false)[0].current, 9);
  h.close();
});

test('inventory and default statistics follow Windows material order, today only breaks ties in incomplete-first', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const model = new CultivationViewModel();
  await model.loadPlan();
  const order = (editing, incomplete) => plain(model.filteredMaterials('', editing, incomplete).map(row => row.itemId));
  const expectedHead = [202, 104001, 104002, 104003, 104011, 104012, 104013, 100021];
  assert.deepEqual(order(true, false).slice(0, 8), expectedHead);
  const before = plain(model.inventoryRows.map(row => row.itemId));
  for (const row of model.inventoryRows) {
    row.planned = [202, 100021, 104003, 104013, 104371, 114096].includes(row.itemId) ? 1 : 0;
    row.shortfall = [202, 100021, 104371].includes(row.itemId) ? 1 : 0;
    row.availableToday = [104371, 114096].includes(row.itemId);
  }
  assert.deepEqual(order(false, true), [104371, 202, 100021, 114096, 104003, 104013]);
  assert.deepEqual(order(false, false), [202, 104003, 104013, 100021, 104371, 114096]);
  assert.deepEqual(order(true, true).slice(0, 8), expectedHead);
  assert.deepEqual(plain(model.inventoryRows.map(row => row.itemId)), before);
  h.close();
});

test('versioned input roundtrip preserves independent targets, current progress and source ownership',async()=>{
  const h=harness();const d=await h.service.offlineAvatar(10000002);d.sourceUid=h.state.uid;d.sourceAt=123;d.entryId=41;d.expectedInput='old';
  d.skills[0].target=6;d.skills[1].target=8;d.skills[2].target=9;
  const encoded=h.Draft.encode(d),restored=h.Draft.decode(encoded);
  assert.deepEqual(plain(restored.skills).map(s=>s.target),[6,8,9]);assert.equal(restored.sourceUid,h.state.uid);assert.equal(restored.entryId,0);assert.equal(restored.expectedInput,'');
  assert.throws(()=>h.Draft.decode(''),/旧计划/);assert.throws(()=>h.Draft.decode('{}'),/不完整/);
  const malformed=plain(restored);malformed.skills[1].id=malformed.skills[0].id;assert.throws(()=>h.Draft.decode(JSON.stringify(malformed)),/重复/);
  malformed.skills=[];assert.throws(()=>h.Draft.decode(JSON.stringify(malformed)),/三项/);h.close();
});
test('current-progress resync preserves even overtaken targets and rejects missing talent/UID/weapon data',async()=>{
  const h=harness();const saved=await h.service.offlineAvatar(10000002);saved.sourceUid=h.state.uid;saved.target=70;saved.targetPromote=5;saved.skills[0].target=6;
  const current=h.Draft.copy(saved);current.current=80;current.promote=6;current.skills[0].current=8;current.target=100;current.targetPromote=6;current.skills[0].target=10;
  const merged=h.service.mergeCurrent(saved,current);assert.equal(merged.current,80);assert.equal(merged.target,70);assert.equal(merged.skills[0].current,8);assert.equal(merged.skills[0].target,6);assert.equal(saved.current,1);
  const calculated=await h.service.calculate([merged]);assert.ok(calculated[0].items.every(i=>Number.isFinite(i.num)&&i.num>0));
  current.skills.pop();assert.throws(()=>h.service.mergeCurrent(saved,current));current.skills=h.Draft.copy(saved).skills;current.sourceUid='200000002';assert.throws(()=>h.service.mergeCurrent(saved,current),/UID/);h.close();
});
test('level 95 plans keep the last ascension and talent costs independent when progress overtakes the goal', async () => {
  const h = harness();
  const role = await h.service.offlineAvatar(10000002);
  Object.assign(role, { current: 80, promote: 5, target: 95, targetPromote: 6 });
  for (const skill of role.skills) { skill.target = skill.current; }
  Object.assign(role.skills[0], { current: 9, target: 10 });
  const promoted = h.Draft.copy(role);
  promoted.promote = 6;
  const surpassed = h.Draft.copy(promoted);
  surpassed.current = 100;
  const rows = await h.service.calculate([role, promoted, surpassed]);
  const summary = row => {
    const costs = new Map(row.items.map(item => [item.id, item.num]));
    return [104003, 104300, 104319, 202].map(id => costs.get(id) ?? 0);
  };
  // 80 to 90 needs 172 books. The last ascension costs 120,000 and one talent costs 700,000.
  assert.deepEqual(summary(rows[0]), [172, 1, 1, 1508000]);
  assert.deepEqual(summary(rows[1]), [172, 1, 1, 1388000]);
  assert.deepEqual(summary(rows[2]), [0, 0, 1, 700000]);
  assert.equal(rows[2].draft.target, 95);
  h.close();
});
// Two copies of the same role. Only the first had other costs, including a checked Mora row.
async function legacyExperienceEntries(h) {
  const role = await h.service.offlineAvatar(10000002);
  Object.assign(role, { current: 80, promote: 5, target: 95, sourceUid: h.state.uid, sourceAt: 12345 });
  for (const skill of role.skills) skill.target = 1;
  const second = h.Draft.copy(role);
  Object.assign(second, { current: 89, promote: 6, target: 100, sourceUid: '', sourceAt: 0 });
  Object.assign(role.skills[0], { current: 9, target: 10 });
  role.skills.reverse();
  const legacy = await h.service.calculate([role, second]);
  for (const [index, row] of legacy.entries()) {
    const books = index === 0 ? 172 : 28;
    assert.equal(row.items.find(item => item.id === 104003).num, books);
    row.items.find(item => item.id === 202).num -= books * 4000;
    row.items = row.items.filter(item => item.id !== 104003 && item.num > 0);
  }
  return legacy;
}

test('reviewed cross-90 repairs preserve duplicate goals, completed rows, equipment and inventory and publish once', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const legacy = await legacyExperienceEntries(h);
  const weapon = await h.service.offlineWeapon(11501);
  Object.assign(weapon, { avatarId: 10000002, sourceUid: h.state.uid });
  const correct = await h.service.calculate([legacy[0].draft, weapon]);
  await h.service.save(1, [...legacy, ...correct], false, true);
  await h.service.save(2, legacy, false, true);
  h.state.uid = '';
  let online = 0;
  h.state.fetchList = h.state.fetchDetail = h.calculator.requestCalculator = async () => { online++; return []; };
  h.db.exec(`UPDATE cultivate_items SET finished=1;
    INSERT INTO cultivate_inventory VALUES(1,104003,17),(1,202,10),(2,104003,7)`);
  const avatars = await h.wiki.getAvatars();
  h.wiki.getAvatars = async () => avatars.map(avatar => avatar.id === 10000002 ?
    { ...avatar, name: 'Kamisato Ayaka', canonicalName: avatar.name } : avatar);
  h.wiki.getMaterials = async () => new Map([[104003, { n: "Hero's Wit", i: 'book' }], [202, { n: 'Mora', i: 'coin' }]]);
  const inventory = () => plain(h.db.prepare('SELECT * FROM cultivate_inventory ORDER BY project_id, item_id').all());
  const original = h.snapshot(), items = h.rows('cultivate_items'), goals = h.rows('cultivate_entries'), counts = inventory();
  const begins = h.state.begins, version = h.storage.get('cultivationDataVersion');
  const model = new CultivationViewModel();
  await model.loadPlan();
  assert.equal(model.canCheckExperience,true);
  model.filteredEntries = () => []; // A search hiding both entries must not narrow the review.
  const revision = model.inventoryRevision;
  const review = confirm => model.repairLegacyExperience(1, confirm, () => true, n => 'updated ' + n);
  let preview;
  assert.equal(await review(async summary => { preview = plain(summary); return false; }), '');
  assert.equal(h.snapshot(), original);
  assert.equal(h.state.begins, begins);
  assert.equal(h.storage.get('cultivationDataVersion'), version);
  assert.equal(model.inventoryRevision, revision);
  assert.deepEqual([preview.projectName, preview.skipped, preview.books, preview.mora, preview.resetCount],
    ['One', 2, 200, 800000, 1]);
  assert.deepEqual(preview.rows.sort((a, b) => a.entryId - b.entryId).map(row =>
    [row.entryId, row.avatarId, row.name, row.level, row.targetLevel, row.books, row.mora, row.resetMora]), [
    [1, 10000002, 'Kamisato Ayaka', 80, 95, 172, 688000, true],
    [2, 10000002, 'Kamisato Ayaka', 89, 100, 28, 112000, false],
  ]);
  assert.equal(await review(async summary => {
    summary.rows[0].books = 1; // The dialog does not own the transaction inputs.
    return true;
  }), 'updated 2');
  assert.equal(h.state.begins, begins + 1);
  assert.equal(h.storage.get('cultivationDataVersion'), version + 1);
  assert.deepEqual(h.rows('cultivate_entries'), goals);
  assert.deepEqual(inventory(), counts);
  const after = h.rows('cultivate_items');
  assert.deepEqual(after.slice(0, items.length), items.map(row => row.entry_id === 1 && row.item_id === 202 ?
    { ...row, count: 1508000, finished: 0 } : row));
  assert.deepEqual(after.slice(items.length).map(row => [row.entry_id, row.item_id, row.count, row.finished, row.icon]).sort(), [
    [1, 104003, 172, 0, 'book'], [2, 104003, 28, 0, 'book'], [2, 202, 112000, 0, 'coin'],
  ]);
  assert.equal(model.inventoryRevision, revision + 1);
  assert.equal(model.planDataVersion, version + 1, 'the post-commit read already covers this notification');
  assert.equal(model.inventoryRows.find(row => row.itemId === 104003).required, 200);
  assert.equal(model.inventoryRows.find(row => row.itemId === 202).required, 1620000);
  assert.equal(model.canCheckExperience,false);
  const repaired = h.snapshot();
  assert.equal(await review(async () => assert.fail('already repaired')), 'updated 0');
  assert.equal(h.snapshot(), repaired);
  assert.equal(model.inventoryRevision, revision + 1);
  assert.equal(h.state.begins, begins + 1);
  assert.equal(h.storage.get('cultivationDataVersion'), version + 1);
  assert.equal(online, 0);
  h.close();
});

test('cross-90 repair skips unknown, inconsistent or incomplete inputs and every unrelated material discrepancy', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const [template] = await legacyExperienceEntries(h);
  const mutations = [
    draft => { draft.version++; },
    draft => { draft.kind = 'weapon'; draft.skills = []; },
    draft => { draft.avatarId++; },
    draft => { draft.itemId++; },
    draft => { draft.target = 96; },
    draft => { draft.current = 79; },
    draft => { draft.promote = 4; },
    draft => { draft.skills[0].groupId = draft.skills[1].groupId; },
    draft => { draft.skills[0].id += 100000; },
    draft => { draft.skills[0].current = 0; },
    draft => { draft.skills.pop(); },
    draft => { draft.skills[2].target = 9; },
  ];
  await h.service.save(1, Array(mutations.length + 10).fill(template), false, true);
  const input = h.db.prepare('UPDATE cultivate_entries SET input_json=? WHERE id=?');
  for (const [index, mutate] of mutations.entries()) {
    const draft = plain(template.draft); mutate(draft);
    input.run(JSON.stringify(draft), 11 + index);
  }
  h.db.exec(`UPDATE cultivate_entries SET input_json='' WHERE id=1;
    UPDATE cultivate_entries SET input_json='{' WHERE id=2;
    UPDATE cultivate_entries SET level=90 WHERE id=3;
    UPDATE cultivate_entries SET target_level=90 WHERE id=4;
    UPDATE cultivate_items SET count=count+1 WHERE entry_id=5 AND item_id=202;
    UPDATE cultivate_items SET count=count+1 WHERE entry_id=6 AND item_id=104300;
    DELETE FROM cultivate_items WHERE entry_id=7 AND item_id=104319;
    INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished)
      VALUES(8,104300,'duplicate','',1,0),(9,104003,'partial','',1,0),(10,123,'extra','',1,0)`);
  const model = new CultivationViewModel();
  await model.loadPlan();
  const before = h.snapshot(), begins = h.state.begins;
  assert.equal(await model.repairLegacyExperience(1, async () => assert.fail('no exact matches'), () => true, String), '0');
  assert.equal(h.snapshot(), before);
  assert.equal(h.state.begins, begins);
  h.close();
});

test('a stale project, changed inputs or completion state, and partial SQLite writes roll back the whole repair', async () => {
  for (const mutation of ['project', 'source', 'count', 'finished', 'added', 'removed', 'update', 'insert', 'disk']) {
    const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
    await h.service.save(1, await legacyExperienceEntries(h), false, true);
    const model = new CultivationViewModel(); await model.loadPlan();
    const version = h.storage.get('cultivationDataVersion'), rollbacks = h.state.rollbacks;
    let before;
    const message = await model.repairLegacyExperience(1, async () => {
      if (mutation === 'project') h.db.exec('UPDATE cultivate_projects SET created_at=7 WHERE id=1');
      if (mutation === 'source') h.db.exec("UPDATE cultivate_entries SET input_json=input_json || ' ' WHERE id=1");
      if (mutation === 'count') h.db.exec('UPDATE cultivate_items SET count=count+1 WHERE entry_id=1 AND item_id=202');
      if (mutation === 'finished') h.db.exec('UPDATE cultivate_items SET finished=1 WHERE entry_id=2 AND item_id=104300');
      if (mutation === 'added') h.db.exec("INSERT INTO cultivate_entries(project_id,avatar_id,name,created_at) VALUES(1,10000002,'added',1)");
      if (mutation === 'removed') h.db.exec('DELETE FROM cultivate_items WHERE entry_id=1 AND item_id=104319');
      if (mutation === 'update') h.db.exec('CREATE TRIGGER reject_mora BEFORE UPDATE ON cultivate_items BEGIN SELECT RAISE(IGNORE); END');
      if (mutation === 'insert') h.state.shortTable = 'cultivate_items';
      if (mutation === 'disk') h.state.failAfter = h.state.inserts + 3;
      before = h.snapshot();
      return true;
    }, () => true, String);
    assert.ok(before && message && message !== '2', mutation);
    assert.equal(h.snapshot(), before, mutation);
    assert.equal(h.state.rollbacks, rollbacks + 1, mutation);
    assert.equal(h.storage.get('cultivationDataVersion'), version, mutation);
    assert.equal(model.planBusy, false, mutation);
    h.close();
  }
});

test('repair requires the same live project, page and restore generation through confirmation', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  await h.service.save(1, await legacyExperienceEntries(h), false, true);
  const before = h.snapshot(), begins = h.state.begins;
  for (const cause of ['cancel', 'page', 'project', 'reload', 'restore', 'invalidate', 'version']) {
    const model = new CultivationViewModel(); await model.loadPlan();
    let active = true, dialogs = 0;
    const message = await model.repairLegacyExperience(1, async () => {
      dialogs++;
      if (cause === 'page') active = false;
      if (cause === 'project') model.currentProjectId = 2;
      if (cause === 'reload') await model.reloadEntries();
      if (cause === 'restore') h.storage.set('restoredPreferencesVersion', 1);
      if (cause === 'invalidate') model.invalidate();
      if (cause === 'version') h.storage.set('cultivationDataVersion', 77);
      return cause !== 'cancel';
    }, () => active, String);
    assert.equal(dialogs, 1, cause);
    assert.equal(message, '', cause);
    assert.equal(model.planBusy, false, cause);
  }
  const model = new CultivationViewModel(); await model.loadPlan();
  const gate = defer(), read = h.repo.getEntries;
  h.repo.getEntries = async id => { await gate.promise; return read(id); };
  const check = () => model.repairLegacyExperience(1, async () => assert.fail('stale review'), () => true, String);
  const pending = check(), repeated = check();
  assert.equal(model.planBusy, true);
  model.invalidate();
  gate.resolve();
  assert.match(await repeated, /正在更新/);
  assert.equal(await pending, '');
  h.repo.getEntries = read;
  await model.loadPlan();
  h.db.exec('UPDATE cultivate_items SET finished=1 WHERE entry_id=1 AND item_id=202');
  const changed = h.snapshot();
  assert.match(await check(), /材料状态已变化/);
  assert.equal(h.snapshot(), changed);
  h.db.exec('UPDATE cultivate_items SET finished=0 WHERE entry_id=1 AND item_id=202');
  assert.equal(h.snapshot(), before);
  assert.equal(h.state.begins, begins);
  h.close();
});

test('project-wide GameRecord sync matches exact skill IDs, retains targets and skips other UID plans',async()=>{
  const h=harness();
  const active=await h.service.offlineAvatar(10000002), foreign=await h.service.offlineAvatar(10000003);
  active.sourceUid=h.state.uid; active.skills[0].target=6; foreign.sourceUid='100000002';
  await h.service.save(1,await h.service.calculate([active,foreign]),false);
  const {SkillLevelService}=h.load('service/SkillLevelService');
  const skills=SkillLevelService.referenceSkills(active.itemId).map(skill=>({skillId:skill.skillId,level:4}));
  h.state.fetchDetail=async(uid,ids)=>{
    assert.equal(uid,h.state.uid); assert.deepEqual(plain(ids),[active.itemId]);
    return [{id:active.itemId,level:40,promoteLevel:2,skillDepotId:0,activedConstellationNum:0,constellations:[],skills:skills.reverse()}];
  };
  const snapshot=h.snapshot();
  const prepared=await h.service.prepareProjectProgress(h.state.uid,await h.repo.getEntries(1));
  assert.equal(prepared.entries.length,1); assert.equal(prepared.skipped,1); assert.equal(h.snapshot(),snapshot);
  await h.service.save(1,prepared.entries,true);
  const synced=h.Draft.decode(h.rows('cultivate_entries')[0].input_json);
  assert.equal(synced.current,40); assert.equal(synced.target,90); assert.equal(synced.skills[0].current,4);
  assert.equal(synced.skills[0].target,6); assert.equal(h.Draft.decode(h.rows('cultivate_entries')[1].input_json).current,1);
  h.close();
});

test('progress sync stops after one batch on UID, account, session or page changes, including a switch back', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const { SkillLevelService } = h.load('service/SkillLevelService');
  const roles = (await h.wiki.getAvatars()).filter(avatar =>
    avatar.cultivationItems.length >= 6 && SkillLevelService.referenceSkills(avatar.id).length === 3).slice(0, 21);
  assert.equal(roles.length, 21);
  const insert = h.db.prepare(`INSERT INTO cultivate_entries(project_id,avatar_id,name,level,target_level,created_at,input_json)
    VALUES (1,?,?,1,90,?,?)`);
  for (const avatar of roles) {
    const draft = await h.service.offlineAvatar(avatar.id);
    insert.run(avatar.id, avatar.name, avatar.id, h.Draft.encode(draft));
  }
  const original = h.snapshot();
  for (const cause of ['uid', 'user', 'switching', 'session', 'detach', 'unchanged']) {
    h.state.uid = '100000001'; h.state.user = 1; h.state.switching = false;
    const model = new CultivationViewModel();
    await model.load(h.state.uid);
    await model.loadPlan();
    const gate = defer(), requests = [];
    h.state.fetchDetail = async (uid, ids, challenge, isCurrent) => {
      requests.push({ uid, count: ids.length, challenge, isCurrent });
      return gate.promise;
    };
    const pending = model.syncProjectProgress();
    assert.equal(requests.length, 1);
    assert.equal(requests[0].uid, h.state.uid);
    assert.equal(requests[0].challenge, undefined);
    assert.equal(requests[0].isCurrent(), true);
    if (cause === 'uid') h.state.uid = '200000002';
    if (cause === 'user') h.state.user++;
    if (cause === 'switching') h.state.switching = true;
    if (cause === 'session') h.state.session++;
    if (cause === 'detach') model.invalidate();
    assert.equal(requests[0].isCurrent(), cause === 'unchanged', cause);
    gate.resolve([]);
    const message = await pending;
    assert.deepEqual(requests.map(request => request.count), cause === 'unchanged' ? [20, 1] : [20], cause);
    if (cause === 'detach') assert.equal(message, '');
    else if (cause === 'unchanged') assert.match(message, /跳过 21/);
    else assert.match(message, /切换/);
    assert.equal(model.planBusy, false);
    assert.equal(h.snapshot(), original);
    assert.equal(h.state.begins, 0);
  }
  h.close();
});

test('an expired session cannot commit a late project calculation or calculator inventory', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const { SkillLevelService } = h.load('service/SkillLevelService');
  const role = await h.service.offlineAvatar(10000002);
  await h.service.save(1, await h.service.calculate([role]), false);
  const model = new CultivationViewModel();
  await model.load(h.state.uid);
  await model.loadPlan();
  const original = h.snapshot(), writes = h.state.begins;
  const skills = SkillLevelService.referenceSkills(role.itemId).map(skill => ({ skillId: skill.skillId, level: 4 }));
  h.state.fetchDetail = async () => [{ id: role.itemId, level: 40, promoteLevel: 2,
    skillDepotId: 0, activedConstellationNum: 0, constellations: [], skills }];
  const calculate = h.service.calculate;
  h.service.calculate = async drafts => {
    const ready = await calculate(drafts);
    assert.equal(ready.length, 1);
    h.state.session++;
    return ready;
  };
  assert.match(await model.syncProjectProgress(), /切换/);
  assert.equal(h.snapshot(), original);
  h.calculator.fetchInventoryCatalog = async () => ({ avatarIds: [role.itemId], weaponIds: [] });
  const result = { hasUserInfo: true, overallConsume: [{ id: 104003, hasInventoryData: true, num: 20, lackNum: 3 }] };
  h.calculator.batchCompute = async () => { h.state.session++; return result; };
  assert.match(await model.syncInventory(), /切换/);
  assert.equal(h.state.begins, writes);
  assert.equal(h.db.prepare('SELECT COUNT(*) AS n FROM cultivate_inventory').get().n, 0);
  h.calculator.batchCompute = async () => result;
  assert.match(await model.syncInventory(), /已同步/);
  assert.equal(h.db.prepare('SELECT count FROM cultivate_inventory WHERE item_id=104003').get().count, 17);
  h.close();
});

test('unchanged plans reuse a card but a different finished row, quantity or input replaces its presentation',async()=>{
  const h=harness();const {CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,level,target_level,created_at) VALUES (7,1,10000003,'琴',40,90,42);
    INSERT INTO cultivate_items(id,entry_id,item_id,name,count,finished) VALUES (21,7,202,'摩拉',123,0),(22,7,104003,'经验',9,1);`);
  const vm=new CultivationViewModel();await vm.loadPlan();
  let view=vm.planEntries[0];const initial=view.presentationRevision;
  await vm.reloadEntries();assert.equal(vm.planEntries[0].presentationRevision,initial);
  h.db.exec('UPDATE cultivate_items SET finished=1-finished WHERE entry_id=7');
  await vm.reloadEntries();assert.equal(vm.planEntries[0].finishedCount(),view.finishedCount());
  assert.notEqual(vm.planEntries[0].presentationRevision,initial);
  await assert.rejects(h.repo.toggleItem(view,view.items[0]),/变更/);
  view=vm.planEntries[0];h.db.exec('UPDATE cultivate_items SET count=124 WHERE id=21');
  await vm.reloadEntries();assert.notEqual(vm.planEntries[0].presentationRevision,view.presentationRevision);
  await assert.rejects(h.repo.toggleItem(view,view.items[0]),/变更/);
  view=vm.planEntries[0];await vm.togglePlanItem(view,21);
  assert.equal(h.rows('cultivate_items')[0].finished,0);assert.equal(h.storage.get('cultivationDataVersion'),1);
  await assert.rejects(h.repo.toggleItem(view,view.items[0]),/变更/,'the same callback cannot undo its own toggle');
  view=vm.planEntries[0];h.db.exec("UPDATE cultivate_entries SET input_json='updated' WHERE id=7");
  const before=h.snapshot();await assert.rejects(h.repo.toggleItem(view,view.items[0]),/变更/);
  await assert.rejects(h.service.removeEntry(7,view),/变更/);assert.equal(h.snapshot(),before);
  await vm.reloadEntries();assert.notEqual(vm.planEntries[0].presentationRevision,view.presentationRevision);
  const project=vm.projects[0];h.db.exec("UPDATE cultivate_projects SET name='replacement',created_at=13 WHERE id=1");
  const stable=h.snapshot();await assert.rejects(h.repo.deleteProject(1,project),/变更/);
  assert.equal(h.snapshot(),stable);h.close();
});

test('one checkbox among 1024 goals patches one visible row, recalculates affected tiers, and keeps old callbacks inert', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const { SimpleDataSource } = h.load('components/SimpleDataSource');
  const source = fs.readFileSync(path.join(root, 'pages/CultivationPage.ets'), 'utf8').replaceAll('\r\n', '\n');
  const start = source.indexOf('  private syncPlanRows(');
  const body = source.slice(start, source.indexOf('\n  }', start) + 4);
  const script = ts.transpileModule('export class Page {\n' + body + '\n}', {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
  });
  assert.equal(script.diagnostics.length, 0);
  const exports = {}; vm.runInNewContext(script.outputText, { exports });
  h.db.exec(`WITH RECURSIVE ids(id) AS (VALUES(1) UNION ALL SELECT id+1 FROM ids WHERE id<1024)
    INSERT INTO cultivate_entries(id,project_id,avatar_id,name,icon,level,target_level,created_at)
    SELECT id,1,10000002,'goal','',1,90,id FROM ids;
    INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished)
    SELECT id,202,'Mora','',300,0 FROM cultivate_entries WHERE id<1024;
    INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished)
    VALUES(1024,104301,'lower','',1,0),(1024,104302,'higher','',1,0);
    INSERT INTO cultivate_inventory VALUES(1,104301,3);`);
  const model = new CultivationViewModel(); await model.loadPlan();
  const old = model.planEntries[0], other = model.planEntries[1];
  const data = new SimpleDataSource([other, old]), changes = [];
  data.registerDataChangeListener({ onDataChange(index) { changes.push(index); },
    onDataReloaded() { assert.fail('a single checkbox should not reset a filtered list'); } });
  const page = Object.assign(new exports.Page(), { attached: true, vm: model, planSource: data,
    visibleProject: 1, planRowsRevision: model.planRevision, replacePlanRows() { assert.fail('full refresh'); } });
  const material = id => model.inventoryRows.find(row => row.itemId === id);
  const high = material(104302), mora = material(202), before = h.state.open;
  assert.equal(high.shortfall, 1);
  for (const key of ['getMaterials', 'getWeapons', 'getAvatars', 'getGachaEvents']) {
    h.wiki[key] = async () => assert.fail('unnecessary metadata read ' + key);
  }
  const message = await model.togglePlanItem(old, old.items[0].id);
  assert.match(message, /已标记/);
  page.syncPlanRows();
  const changed = data.getData(1);
  assert.deepEqual(changes, [1]); assert.equal(changed, model.planEntries[0]);
  assert.equal(model.planEntries[1], other); assert.equal(material(202), mora);
  assert.notEqual(changed.presentationRevision, old.presentationRevision);
  assert.equal(old.items[0].finished, false); assert.equal(changed.items[0].finished, true);
  assert.equal(high.shortfall, 1); assert.equal(material(104302).shortfall, 0);
  assert.equal(material(104302).crafted, 1); assert.equal(material(104301).marked, 1);
  assert.equal(model.resinStats.materialShortfalls.get(104302), 0);
  assert.equal(model.planDataVersion, h.storage.get('cultivationDataVersion'));
  assert.equal(h.state.open - before, 3, 'only the project identity, target and its own materials are read');
  assert.equal(await model.togglePlanItem(old, old.items[0].id), '');
  assert.equal(h.state.open - before, 3); assert.equal(h.storage.get('cultivationDataVersion'), 1);
  await model.togglePlanItem(changed, changed.items[0].id); page.syncPlanRows();
  assert.deepEqual(changes, [1, 1]); assert.equal(material(104302).shortfall, 1);
  assert.equal(material(104302).crafted, 0); assert.equal(material(104301).marked, 0);
  assert.equal(h.state.open - before, 6); assert.equal(h.storage.get('cultivationDataVersion'), 2);
  console.log('HOST_CULTIVATION_TOGGLE', JSON.stringify({ goals: 1024, taps: 2, queries: h.state.open - before, changed: changes.length }));
  h.close();
});

test('a stale material, sibling or project is reread without replay, while a write fault keeps the prior snapshot', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,level,target_level,created_at)
    VALUES(11,1,10000002,'goal',1,90,1);
    INSERT INTO cultivate_items(id,entry_id,item_id,name,count,finished)
    VALUES(21,11,202,'Mora',100,0),(22,11,104003,'book',10,0);`);
  const model = new CultivationViewModel(); await model.loadPlan();
  const conflict = async sql => {
    const old = model.planEntries[0], version = model.planRevision;
    h.db.exec(sql); const current = h.snapshot();
    assert.match(await model.togglePlanItem(old, 21), /变更/);
    assert.equal(h.snapshot(), current);
    assert.ok(model.planRevision > version); assert.equal(model.changedPlanEntry, undefined);
    assert.equal(model.planBusy, false); assert.equal(h.storage.has('cultivationDataVersion'), false);
  };
  await conflict('UPDATE cultivate_items SET finished=1 WHERE id=21');
  assert.equal(model.planEntries[0].items[0].finished, true);
  await conflict('UPDATE cultivate_items SET count=12 WHERE id=22');
  assert.equal(model.planEntries[0].items[1].count, 12);
  await conflict("UPDATE cultivate_projects SET name='replaced',created_at=44 WHERE id=1");
  assert.equal(model.projects[0].name, 'replaced');
  h.db.exec("CREATE TRIGGER disk_failure BEFORE UPDATE ON cultivate_items BEGIN SELECT RAISE(ABORT,'disk'); END");
  const old = model.planEntries[0], revision = model.planRevision;
  assert.match(await model.togglePlanItem(old, 21), /写入失败/);
  assert.equal(model.planEntries[0], old); assert.equal(model.planRevision, revision);
  assert.equal(h.state.commits, 0); assert.equal(h.state.rollbacks, 4);
  assert.equal(h.storage.has('cultivationDataVersion'), false); h.close();
});

test('material totals distinguish physical inventory, marked requirements, whole crafts, and unknown quantities', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at)
    VALUES(11,1,10000002,'first',1),(12,1,10000003,'second',2);
    INSERT INTO cultivate_items(entry_id,item_id,name,count,finished) VALUES
    (11,104301,'lower',1,0),(11,104302,'higher',4,0),(12,104302,'higher',1,1),
    (11,104304,'unknown',2,0),(11,202,'Mora',300,1),(11,104003,'book',8,0);
    INSERT INTO cultivate_inventory VALUES(1,104301,10),(1,104302,1),(1,202,0),(1,104003,8);`);
  h.wiki.getMaterials = async () => new Map([[104302, { n: 'Guide', i: 'blue', r: 3 }]]);
  const model = new CultivationViewModel(); await model.loadPlan();
  const row = id => model.inventoryRows.find(item => item.itemId === id);
  const totals = id => {
    const r = row(id);
    return [r.planned, r.known, r.current, r.marked, r.crafted, r.shortfall, r.stockReady];
  };
  assert.deepEqual(totals(104302), [5, true, 1, 1, 3, 0, false]);
  assert.deepEqual(totals(104304), [2, false, 0, 0, 0, 2, false]);
  assert.deepEqual(totals(202), [300, true, 0, 300, 0, 0, false]);
  assert.deepEqual(totals(104003), [8, true, 8, 0, 0, 0, true]);
  assert.deepEqual(totals(104301), [1, true, 10, 0, 0, 0, true]);
  assert.equal(row(104302).quality, 3);
  assert.equal(model.filteredMaterials('', false, true)[0].itemId, 104304);
  assert.equal(h.db.prepare('SELECT count FROM cultivate_inventory WHERE item_id=104301').get().count, 10);
  const source = fs.readFileSync(path.join(root, 'pages/CultivationPage.ets'), 'utf8');
  assert.match(source, /row\.planned\}:\$\{row\.required\}:\$\{row\.shortfall\}/);
  for (const label of ['stock_total_unknown', 'stock_enough', 'stock_shortfall', 'stock_marked', 'stock_crafted']) {
    assert.ok(source.includes('app.string.' + label));
  }
  h.close();
});

test('saved card progress resolves A/E/Q by identity and distinguishes ascension, surpassed goals and missing input', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const role = await h.service.offlineAvatar(10000002), weapon = await h.service.offlineWeapon(11101);
  Object.assign(role, { current: 80, target: 80, promote: 5, targetPromote: 6 });
  Object.assign(weapon, { current: 20, target: 20, promote: 0, targetPromote: 1, avatarId: role.itemId });
  role.skills[0].current = 6;
  role.skills[1].current = 3; role.skills[1].target = 8;
  role.skills[2].current = 7; role.skills[2].target = 9;
  role.skills.reverse();
  await h.service.save(1, await h.service.calculate([role, weapon]), false);
  const model = new CultivationViewModel();
  const progress = id => model.entryProgress(model.planEntries.find(entry => entry.avatarId === id));
  await model.loadPlan();
  const original = progress(role.itemId);
  assert.equal(original.levels, 'Lv.80');
  assert.equal(original.promoteOnly, true);
  assert.equal(original.hasDetails, true);
  assert.deepEqual(plain(original.talents), ['A 6 → 10', 'E 3 → 8', 'Q 7 → 9']);
  assert.equal(progress(weapon.itemId).promoteOnly, true);
  assert.deepEqual(plain(progress(weapon.itemId).talents), []);
  await model.reloadEntries();
  assert.equal(progress(role.itemId), original, 'unchanged cards reuse their decoded goals');
  role.current = 90; role.promote = 6;
  role.skills[0].current = 9; role.skills[1].current = 10;
  await h.service.save(1, await h.service.calculate([role]), true);
  await model.reloadEntries();
  assert.equal(progress(role.itemId).levels, 'Lv.90 ≥ Lv.80');
  assert.equal(progress(role.itemId).promoteOnly, false);
  assert.deepEqual(plain(progress(role.itemId).talents), ['A 6 → 10', 'E 10 ≥ 8']);
  const invalidMapping = h.Draft.copy(role);
  invalidMapping.skills[0].groupId = 999;
  for (const input of ['', '{"version":99}', 'bad JSON', h.Draft.encode(weapon), h.Draft.encode(invalidMapping)]) {
    h.db.prepare('UPDATE cultivate_entries SET input_json=? WHERE avatar_id=?').run(input, role.itemId);
    const before = h.snapshot();
    await model.reloadEntries();
    assert.equal(progress(role.itemId).hasDetails, false);
    assert.equal(progress(role.itemId).promoteOnly, false);
    assert.deepEqual(plain(progress(role.itemId).talents), []);
    assert.equal(progress(weapon.itemId).hasDetails, true);
    assert.equal(h.snapshot(), before, 'unreadable input cannot mutate the stored goal or materials');
  }
  h.close();
});

test('stale project outcomes and callbacks cannot change an editor or a remounted page',async()=>{
  const h=harness();const {CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const vm=new CultivationViewModel();await vm.loadPlan();
  const gate=defer();const old=vm.writePlan(1,async()=>gate.promise);
  vm.invalidate();await vm.loadPlan();const fresh=defer();const pending=vm.writePlan(1,async()=>fresh.promise);
  gate.resolve('old');assert.equal(await old,'');assert.equal(vm.planBusy,true);assert.notEqual(vm.planMessage,'old');
  fresh.resolve('latest');assert.equal(await pending,'latest');assert.equal(vm.planBusy,false);
  const source=fs.readFileSync(path.join(root,'pages/CultivationPage.ets'),'utf8').replaceAll('\r\n','\n');
  const methods=['acceptReview','confirmRemoveEntry','confirmDeleteProject','confirmClearInventory'].map(name=>{
    const start=source.indexOf('  private '+name+'(');assert.ok(start>0);
    return source.slice(start,source.indexOf('\n  }',start)+4);
  });
  const module={exports:{}},dialogs=[],writes=[];
  const compiled=ts.transpileModule('export class Page {\n'+methods.join('\n')+'\n}',
    {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const runtime=require('node:vm');
  runtime.runInNewContext(compiled.outputText,{exports:module.exports,$r:k=>k,UiSurface:{dialogMaterial(){}}});
  const page=Object.assign(new module.exports.Page(),{attached:true,review:0,finishPlanAction(){},
    getUIContext:()=>({showAlertDialog:o=>dialogs.push(o)}),vm:{currentProjectId:1,entryName:()=> '琴',
      deleteCurrentProject:async()=>writes.push('project'),removeEntry:async()=>writes.push('entry'),clearInventory:async()=>writes.push('clear')}});
  page.confirmDeleteProject();page.confirmRemoveEntry({projectId:1});dialogs[0].secondaryButton.action();
  page.attached=false;dialogs[1].secondaryButton.action();assert.deepEqual(writes,[]);
  page.attached=true;page.confirmClearInventory();page.vm.currentProjectId=2;dialogs[2].secondaryButton.action();
  assert.deepEqual(writes,[]);page.confirmDeleteProject();dialogs[3].secondaryButton.action();dialogs[3].secondaryButton.action();
  assert.deepEqual(writes,['project']);h.close();
});

test('file import runs the worker, previews only counts, and ignores stale workers and confirmations',async()=>{
  for(const kind of ['commit','cancel','detach','switch','review','malformed']){
    const h=harness();const {CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
    const model=new CultivationViewModel();await model.loadPlan();
    let valid=true;const summaries=[];
    const json=JSON.stringify({info:{uiif_version:'v1.0',uid:'100000001'},list:[
      {itemId:104003,material:{count:19}},{itemId:'104002',material:{count:'0'}},{itemId:77,equip:{weapon:{}}}]});
    const worker=h.state.worker=defer();
    const pending=model.importInventoryText(1,kind==='malformed'?'{"bad":true}':json,async summary=>{
      summaries.push(plain(summary));if(kind==='review')valid=false;return kind!=='cancel';
    },()=>valid);
    assert.ok(h.state.startedImport);assert.equal(model.planBusy,true);
    if(kind==='detach')model.invalidate();
    if(kind==='switch')valid=false;
    worker.resolve();const message=await pending;
    assert.equal(model.planBusy,false);
    assert.equal(Boolean(h.state.cancelledImport),kind==='detach');
    assert.equal(summaries.length,['commit','cancel','review'].includes(kind)?1:0);
    if(summaries.length)assert.deepEqual(summaries[0],{project:'One',origin:'UIIF v1.0 · UID 100000001',
      added:2,changed:0,unchanged:0,kept:0,zero:1,skipped:1});
    const rows=plain(h.db.prepare('SELECT item_id,count FROM cultivate_inventory ORDER BY item_id').all());
    assert.deepEqual(rows,kind==='commit'?[{item_id:104002,count:0},{item_id:104003,count:19}]:[]);
    if(kind==='commit')assert.match(message,/已合并导入 2/);
    else if(kind!=='malformed')assert.equal(message,'');
    h.close();
  }
});

async function stockEditor() {
  const h=harness(), {CultivationViewModel,CultivationPlanState}=h.load('viewmodel/CultivationViewModel');
  const {SimpleDataSource}=h.load('components/SimpleDataSource');
  const source=fs.readFileSync(path.join(root,'pages/CultivationPage.ets'),'utf8').replaceAll('\r\n','\n');
  const start=source.indexOf('  private openMaterialSheet('),end=source.indexOf('  private repairMessage(');
  assert.ok(start>=0 && end>start);
  const signals=source.slice(source.indexOf('  private stockChanged('),source.indexOf('  private localeChanged('));
  const compiled=ts.transpileModule('export class StockPage {\n'+signals+source.slice(start,end)+'\n}',{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(compiled.outputText,{exports,CultivationPlanState,$r:(id,...args)=>({id,args})});
  h.db.exec('INSERT INTO cultivate_inventory VALUES (1,104003,12),(1,202,10),(2,202,33)');
  const materials=new Map([[104003,{n:"Hero's Wit",r:4}],[202,{n:'Mora',r:3}]]);
  h.wiki.getMaterials=async()=>materials;
  const model=new CultivationViewModel();await model.loadPlan();
  const messages=[];
  const page=Object.assign(new exports.StockPage(),{
    attached:true,foreground:true,routeVisible:true,vm:model,review:0,inventoryEditToken:0,
    accountReload:-1,pendingPlanRefresh:false,pendingStockRefresh:false,stockReading:false,
    cultivationDataVersion:0,localeVersion:0,inventorySource:new SimpleDataSource([]),
    planReady(){this.refreshMaterials();},toast(text){messages.push(text);},
    getUIContext:()=>({getHostContext:()=>({resourceManager:{getStringSync:id=>id}})}),
  });
  page.openMaterialSheet(true);
  const row=id=>page.inventorySource.getItems().find(item=>item.itemId===id);
  const edit=id=>{
    const target=row(id);assert.ok(target);
    page.beginInventoryEdit(target,page.inventorySheetId,model.inventoryRevision);
    assert.equal(page.inventoryEditId,id);
    return page.inventoryEditToken;
  };
  const counts=()=>plain(h.db.prepare('SELECT project_id,item_id,count FROM cultivate_inventory ORDER BY project_id,item_id')
    .all()).map(item=>[item.project_id,item.item_id,item.count]);
  return {h,source,page,model,materials,messages,edit,row,counts};
}

test('creating and deleting a project announce committed headers once, never rejected or failed changes',async()=>{
  const h=harness(),{CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const model=new CultivationViewModel();await model.loadPlan();
  const publish=h.storage.set.bind(h.storage),observed=[];
  h.storage.set=(key,value)=>{
    if(key==='cultivationDataVersion')observed.push([value,h.rows('cultivate_projects').map(project=>project.name)]);
    return publish(key,value);
  };
  assert.equal(await model.createProject('One',8),false);
  h.state.shortTable='cultivate_projects';assert.equal(await model.createProject('Failed',8),false);
  h.state.shortTable='';assert.deepEqual(observed,[]);
  assert.equal(await model.createProject('Three',1),true);
  assert.equal(model.planDataVersion,1);assert.deepEqual(observed,[[1,['One','Two','Three']]]);
  const id=model.currentProjectId;h.state.shortDelete=true;
  await model.deleteCurrentProject(id);h.state.shortDelete=false;
  assert.equal(observed.length,1);assert.equal(model.currentProjectId,id);
  await model.deleteCurrentProject(id);
  assert.deepEqual(observed,[[1,['One','Two','Three']],[2,['One','Two']]]);
  assert.equal(model.planDataVersion,2);h.close();
});

function observeStock(h,page) {
  const {InventoryService:service} = h.load('service/InventoryService');
  const {DatabaseRestoreState:restore} = h.load('data/db/DatabaseRestoreState');
  const put=h.storage.set.bind(h.storage);
  let signals=0;
  h.storage.set=(key,value)=>{
    put(key,value);
    if(key==='inventoryDataVersion'){signals++;page.stockChanged();}
  };
  const receipt=(item,count,id=1)=>{
    h.db.prepare('INSERT OR REPLACE INTO cultivate_inventory VALUES(?,?,?)').run(id,item,count);
    service.committed(id,restore.version());
  };
  return {service,restore,receipt,signals:()=>signals,settle:()=>new Promise(resolve=>setImmediate(resolve))};
}

test('a hidden plan coalesces stock changes by project without reloading the calendar, goals or metadata',async()=>{
  const {h,source,page,model,row}=await stockEditor();
  h.db.exec("INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES(1,1,10000002,'target',1); "+
    "INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES(1,104302,'middle','',1,0),(1,104303,'high','',1,0)");
  await model.loadPlan();page.refreshMaterials();
  assert.match(source,/@StorageProp\('inventoryDataVersion'\) @Watch\('stockChanged'\)/);
  for(const fn of ['syncMaterialClock','syncPlanRows']){
    assert.ok(source.split('private '+fn+'(')[1].split('\n  }')[0].includes('this.flushStockRefresh()'));
  }
  const {receipt,signals,settle}=observeStock(h,page);
  const goals=model.planEntries,materials=model.materialMetadata,opens=h.state.open;
  const projectVersion=h.storage.get('cultivationDataVersion');
  assert.equal(model.resinStats.totalResin,40);
  page.routeVisible=false;
  receipt(104301,3);receipt(104301,12);receipt(202,9,2);
  assert.equal(h.state.open,opens);assert.equal(row(104301).known,false);
  page.routeVisible=true;await page.flushStockRefresh();await settle();
  assert.equal(h.state.open-opens,1);assert.equal(row(104301).current,12);assert.equal(row(104303).shortfall,0);
  assert.equal(model.resinStats.totalResin,0);
  receipt(202,0,2);await settle();
  assert.equal(h.state.open-opens,1,'editing another project does not even read this one');
  assert.equal(model.planEntries,goals);assert.equal(model.materialMetadata,materials);
  assert.equal(h.storage.get('cultivationDataVersion'),projectVersion);
  assert.equal(signals(),4);
  console.log('HOST_STOCK_WINDOWS',JSON.stringify({signals:signals(),stockReads:h.state.open-opens,goalReloads:0}));
  h.backpack.syncReviewed=async(_archive,project,replace,confirm,current)=>{
    assert.equal(project.id,1);assert.equal(replace,true);assert.ok(await confirm({}));assert.ok(current());
    receipt(104301,0);assert.equal(page.pendingStockRefresh,true);return 1;
  };
  assert.match(await model.syncBackpackInventory({id:9},1,async()=>true,()=>true),/同步 1/);
  const after=h.state.open;
  await page.flushStockRefresh();page.refreshMaterials();
  assert.equal(h.state.open,after,'the normal write path covered this signal already');
  assert.equal(row(104301).current,0);assert.equal(row(104303).shortfall,1);
  assert.equal(model.resinStats.totalResin,40);assert.equal(page.pendingStockRefresh,false);h.close();
});

test('external stock never repurposes a draft and only changes the affected project and editable rows',async()=>{
  const {h,page,model,row,edit}=await stockEditor();
  const {receipt,settle}=observeStock(h,page);
  const token=edit(202),unchanged=row(202);
  page.changeInventoryCount(token,'51');
  receipt(104003,9);await settle();
  assert.equal(row(104003).current,9);assert.equal(row(202),unchanged);
  assert.equal(page.ownsInventoryEdit(token),true);assert.equal(page.inventoryCountText,'51');
  receipt(202,99);await settle();await page.saveInventoryCount(token);
  assert.equal(page.ownsInventoryEdit(token),false);assert.equal(row(202).current,99);
  assert.equal(page.inventoryEditNotice.id,'app.string.inventory_edit_superseded');
  assert.deepEqual(Array.from(page.inventoryEditNotice.args),['Mora · #202','51']);
  assert.equal(h.state.commits,0,'a draft for an outdated count cannot write');
  const unseen=edit(104001);assert.equal(page.inventoryEditNotice,'');page.changeInventoryCount(unseen,'4');
  receipt(104001,0);await settle();
  assert.equal(row(104001).known,true);assert.equal(row(104001).current,0);
  assert.equal(page.ownsInventoryEdit(unseen),false,'unknown and explicit zero are different');
  const before=model.planEntries;
  receipt(987654,40);await settle();
  assert.notEqual(model.planEntries,before,'a new custom material needs a catalog rebuild');
  assert.equal(row(987654).current,40);
  page.editInventory=false;
  let refreshes=0;const refresh=page.refreshMaterials.bind(page);
  page.refreshMaterials=()=>{refreshes++;refresh();};
  receipt(202,3);await settle();assert.equal(refreshes,1,'the deficit list can reorder');h.close();
});

test('a later commit between reading a cursor and returning its values cannot be marked as consumed',async()=>{
  for(const writing of [false,true]){
    const {h,page,model,row,edit,messages}=await stockEditor();
    const {receipt,settle}=observeStock(h,page);
    const {InventoryRepo}=h.load('data/repo/InventoryRepo');
    const entered=defer(),resume=defer(),read=InventoryRepo.getInventory;
    let reads=0;
    InventoryRepo.getInventory=async(...args)=>{
      const result=await read(...args);
      if(++reads===1){entered.resolve();await resume.promise;}
      return result;
    };
    let saving;
    if(writing){const token=edit(202);page.changeInventoryCount(token,'19');saving=page.saveInventoryCount(token);}
    else {receipt(202,19);}
    await entered.promise;
    receipt(202,25);resume.resolve();await saving;await settle();
    assert.equal(row(202).current,25);assert.equal(model.hasNewStock(),false);
    assert.equal(reads,2);assert.equal(h.state.commits,writing?1:0);
    assert.equal(messages.length,writing?1:0);assert.equal(page.pendingStockRefresh,false);
    h.close();
  }
});

test('a paused stock read cannot update a replaced project, hidden page, or a restored copy with the same ID',async()=>{
  for(const reason of ['hidden','project','restore']){
    const {h,page,model,row}=await stockEditor();
    const {restore,receipt,settle}=observeStock(h,page);
    const {InventoryRepo}=h.load('data/repo/InventoryRepo');
    const entered=defer(),resume=defer(),read=InventoryRepo.getInventory;
    InventoryRepo.getInventory=async(...args)=>{
      const result=await read(...args);
      InventoryRepo.getInventory=read;entered.resolve();await resume.promise;
      return result;
    };
    receipt(202,45);await entered.promise;
    if(reason==='hidden')page.foreground=false;
    if(reason==='project')await model.selectProject(2);
    if(reason==='restore'){restore.begin();restore.finish(true);}
    resume.resolve();await settle();
    assert.equal(row(202).current,10);
    if(reason==='hidden'){
      page.foreground=true;await page.flushStockRefresh();
      assert.equal(row(202).current,45);
    }
    if(reason==='project'){
      assert.equal(model.currentProjectId,2);
      assert.equal(model.inventoryRows.find(item=>item.itemId===202).current,33);
    }
    if(reason==='restore')assert.equal(model.hasNewStock(),false);
    h.close();
  }
});

test('a single stock edit keeps 1,024 goals and patches only changed material rows and crafting gaps',async()=>{
  const {h,page,model,edit,row,source}=await stockEditor();
  h.db.exec("WITH RECURSIVE ids(id) AS (VALUES (1) UNION ALL SELECT id+1 FROM ids WHERE id<1024) "+
    "INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) SELECT id,1,10000000+id,'A',id FROM ids; "+
    "INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) SELECT id,202,'Mora','',1,1 FROM cultivate_entries WHERE id<1024; "+
    "INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES(1024,104302,'middle','',1,0),(1024,104303,'high','',1,0)");
  await model.loadPlan();page.refreshMaterials();page.changeMaterialQuery(page.inventorySheetId,'10430');
  const initialRows=model.planEntries, planRevision=model.planRevision,old=row(104301),unchanged=row(104304);
  const initial=h.snapshot(), reads=h.state.open, changes=[];
  let metadata=0,filters=0,goals=0,reloads=0;
  const filtered=model.filteredMaterials.bind(model), getEntries=h.repo.getEntries;
  model.filteredMaterials=(...args)=>{filters++;return filtered(...args);};
  h.repo.getEntries=(...args)=>{goals++;return getEntries(...args);};
  for(const key of ['getAvatars','getWeapons','getMaterials','getGachaEvents']){
    const read=h.wiki[key];h.wiki[key]=(...args)=>{metadata++;return read(...args);};
  }
  page.inventorySource.registerDataChangeListener({
    onDataChange(index){changes.push(page.inventorySource.getData(index).itemId);},
    onDataReloaded(){reloads++;},
  });
  const save=async amount=>{
    const token=edit(104301);page.changeInventoryCount(token,String(amount));await page.saveInventoryCount(token);
    assert.equal(page.inventoryEditId,0);assert.equal(page.materialQuery,'10430');
    assert.equal(model.planEntries,initialRows);assert.equal(model.planRevision,planRevision);
    assert.equal(row(104304),unchanged);
  };
  assert.equal(initialRows.length,1024);assert.equal(old.known,false);
  assert.equal(model.resinStats.totalResin,40);
  await save(12);
  assert.deepEqual(changes.splice(0),[104301,104302,104303]);
  assert.deepEqual([row(104301).current,row(104302).crafted,row(104303).crafted],[12,1,1]);
  assert.equal(row(104303).shortfall,0);assert.equal(model.resinStats.totalResin,0);
  page.beginInventoryEdit(old,page.inventorySheetId,model.inventoryRevision);
  assert.equal(page.inventoryEditId,0,'a superseded row cannot start an edit, even with the current revision');
  await save(0);
  assert.deepEqual(changes.splice(0),[104301,104302,104303]);
  assert.equal(row(104301).known,true);assert.equal(row(104301).current,0);
  assert.equal(row(104303).shortfall,1);assert.equal(model.resinStats.totalResin,40);
  await save(0);
  assert.deepEqual(changes,[],'saving the same value does not repaint the rows');
  assert.deepEqual([metadata,goals,filters,reloads],[0,0,0,0]);
  assert.equal(h.state.open-reads,9);assert.equal(h.state.commits,3);assert.equal(h.snapshot(),initial);
  const stable=edit(104304);assert.ok(stable>0,'an untouched row still opens after three edits');
  assert.match(source,/this\.beginInventoryEdit\(row, sheet, this\.vm\.inventoryRevision\)/);
  assert.match(source,/row\.catalogRevision/);
  console.log('HOST_STOCK_EDIT',JSON.stringify({goals:initialRows.length,saves:3,queries:h.state.open-reads,
    goalReads:goals,metadataReads:metadata,filters,reloads}));
  h.close();
});

test('stock edits merge concurrent changes to other materials and only reload when the catalog changes',async()=>{
  const {h,page,model,edit,row,counts}=await stockEditor();
  const save=async (id,n)=>{
    const token=edit(id);page.changeInventoryCount(token,String(n));await page.saveInventoryCount(token);
  };
  const before=model.planEntries;
  h.db.exec('UPDATE cultivate_inventory SET count=17 WHERE project_id=1 AND item_id=104003; '+
    'DELETE FROM cultivate_inventory WHERE project_id=1 AND item_id=202; '+
    'INSERT INTO cultivate_inventory VALUES (1,104001,0)');
  await save(104002,0);
  assert.equal(model.planEntries,before);
  assert.equal(row(202).known,false);assert.equal(row(104003).current,17);
  assert.equal(row(104001).known,true);assert.equal(row(104002).known,true);
  assert.deepEqual(counts(),[[1,104001,0],[1,104002,0],[1,104003,17],[2,202,33]]);
  await save(104003,19);assert.equal(row(104003).current,19,'the next optimistic check uses the confirmed stock');
  h.db.exec('INSERT INTO cultivate_inventory VALUES (1,987654,44)');
  await save(104002,2);
  assert.notEqual(model.planEntries,before);assert.equal(model.changedStock,undefined);
  assert.equal(row(987654).current,44);
  h.db.exec('DELETE FROM cultivate_inventory WHERE project_id=1 AND item_id=987654');
  await save(104002,3);
  assert.equal(row(987654),undefined);assert.equal(row(104002).current,3);
  h.close();
});

test('a second window changing or clearing the same item after commit updates the list and feedback',async()=>{
  const locales=fs.readdirSync(path.resolve(root,'../resources')).filter(dir=>
    fs.existsSync(path.resolve(root,'../resources',dir,'element/inventory_labels.json')));
  const terms=new Map();
  for(const locale of locales){
    const labels=JSON.parse(fs.readFileSync(path.resolve(root,'../resources',locale,'element/inventory_save.json'),'utf8'));
    const entries=Object.fromEntries(labels.string.map(row=>[row.name,row.value]));
    assert.deepEqual(entries.inventory_save_changed.match(/%\d\$s/g),['%1$s','%2$s','%3$s'],locale);
    assert.deepEqual(entries.inventory_save_cleared.match(/%\d\$s/g),['%1$s','%2$s'],locale);
    for (const key of ['inventory_edit_superseded','bag_inventory_synced']) {
      assert.deepEqual(entries[key].match(/%\d\$s/g),['%1$s','%2$s'],locale+' '+key);
    }
    assert.ok(entries.bag_quantity_saved && entries.bag_inventory_create_plan);
    terms.set(locale,entries);
  }
  for(const [locale,cleared] of [['en',false],['zh_Hans',true]]){
    const {h,page,model,edit,row,messages}=await stockEditor();
    const {InventoryRepo}=h.load('data/repo/InventoryRepo');
    const entered=defer(),resume=defer(),read=InventoryRepo.getInventory;
    const getStringSync=(id,...args)=>terms.get(locale)[id.slice('app.string.'.length)]
      .replace(/%(\d)\$s/g,(_,n)=>args[Number(n)-1]);
    page.getUIContext=()=>({getHostContext:()=>({resourceManager:{getStringSync}})});
    InventoryRepo.getInventory=async(...args)=>{entered.resolve();await resume.promise;return read(...args);};
    const token=edit(202);page.changeInventoryCount(token,'17');
    const pending=page.saveInventoryCount(token);await entered.promise;
    h.db.exec(cleared?'DELETE FROM cultivate_inventory WHERE project_id=1 AND item_id=202':
      'UPDATE cultivate_inventory SET count=23 WHERE project_id=1 AND item_id=202');
    resume.resolve();await pending;
    assert.equal(row(202).known,!cleared);assert.equal(row(202).current,cleared?0:23);
    assert.equal(messages.at(-1),cleared?'已保存 Mora · #202 × 17。另一窗口已清除记录，当前数量未知。':
      'Saved Mora · #202 × 17. Another window changed the quantity to 23.');
    assert.equal(h.state.commits,1);
    assert.match(await model.setInventoryCount(1,202,31),/已更新库存/);
    h.close();
  }
});

test('stock refresh after commit cannot replay the write or publish to a restored project',async()=>{
  for(const cause of ['read','restore','locale','goal','leave']){
    const {h,model}=await stockEditor();
    const {InventoryRepo}=h.load('data/repo/InventoryRepo');
    const {DatabaseRestoreState:restore}=h.load('data/db/DatabaseRestoreState');
    const previous=model.inventoryRows;
    const entered=defer(),resume=defer(),read=InventoryRepo.getInventory;
    InventoryRepo.getInventory=async(...args)=>{
      InventoryRepo.getInventory=read;
      const counts=await read(...args);entered.resolve();await resume.promise;
      if(cause==='read')throw Error('temporary read error');
      return counts;
    };
    const saving=model.setInventoryCount(1,202,73);await entered.promise;
    assert.equal(h.state.commits,1);assert.equal(model.inventoryRows,previous);
    if(cause==='restore'){
      restore.begin();h.db.exec('UPDATE cultivate_inventory SET count=49 WHERE project_id=1 AND item_id=202');restore.finish(true);
    }
    if(cause==='goal')h.storage.set('cultivationDataVersion',2);
    if(cause==='locale')h.storage.set('helpLocaleVersion',2);
    if(cause==='leave')model.invalidate();
    resume.resolve();const message=await saving;
    assert.equal(h.state.commits,1);assert.equal(model.changedStock,undefined);
    if(cause==='leave'){assert.equal(message,'');assert.equal(model.inventoryRows,previous);}
    else{
      assert.equal(model.inventoryRows.find(entry=>entry.itemId===202).current,cause==='restore'?49:73);
      if(cause==='restore')assert.match(message,/备份已还原/);
      else assert.match(message,/已更新库存/);
      if(cause==='goal')assert.equal(model.planDataVersion,2);
      if(cause==='locale')assert.equal(model.materialLabelVersion,2);
    }
    h.close();
  }
});

test('stock editing shows the localized name and ID, and a hidden or superseded field cannot write',async()=>{
  const {h,source,page,model,edit,row,counts,messages}=await stockEditor();
  const initial=counts(), sheet=page.inventorySheetId, revision=model.inventoryRevision, book=row(104003);
  const first=edit(104003);
  assert.equal(page.inventoryEditTitle,"Hero's Wit · #104003");assert.equal(page.inventoryCountText,'12');
  page.changeInventoryCount(first,'64');
  page.changeMaterialQuery(sheet,'x',{value:'x'});
  assert.equal(page.materialQuery,'','IME composition is not a committed filter');
  page.changeMaterialQuery(sheet,'wit');assert.equal(page.inventoryCountText,'64');
  page.changeMaterialQuery(sheet,'Mora');
  assert.equal(page.inventoryEditId,0);assert.equal(page.inventoryCountText,'');
  page.beginInventoryEdit(book,sheet,revision);assert.equal(page.inventoryEditId,0);
  const second=edit(202);assert.equal(page.inventoryEditTitle,'Mora · #202');
  page.changeInventoryCount(first,'500');await page.saveInventoryCount(first);
  assert.equal(page.inventoryCountText,'10');assert.deepEqual(counts(),initial);
  page.changeMaterialQuery(sheet,'no such material');
  assert.equal(page.materialRowCount,0);assert.equal(page.inventoryEditId,0);
  await page.saveInventoryCount(second);assert.deepEqual(counts(),initial);
  page.changeMaterialQuery(sheet,'');const current=edit(104003);
  assert.notEqual(current,first);
  page.changeInventoryCount(first,'100');await page.saveInventoryCount(first);
  for(const bad of ['','-1','1.5','4294967296']){
    page.changeInventoryCount(current,bad);await page.saveInventoryCount(current);
    assert.equal(messages.at(-1),'app.string.stock_count_invalid');
  }
  assert.equal(h.state.commits,0);
  page.changeInventoryCount(current,'0');
  await Promise.all([page.saveInventoryCount(current),page.saveInventoryCount(current)]);
  assert.equal(h.state.commits,1);assert.equal(page.inventoryEditId,0);
  assert.equal(messages.at(-1),"✓ Hero's Wit · #104003 × 0");
  assert.deepEqual(counts(),[[1,202,10],[1,104003,0],[2,202,33]]);
  assert.equal(row(104003).known,true);
  const editor=source.slice(source.indexOf('  inventoryEditor('),source.indexOf('  inventorySearch('));
  assert.match(editor,/Text\(this\.inventoryEditTitle\)\.width\('100%'\)/);
  assert.doesNotMatch(editor,/\.maxLines\(|\.textOverflow\(/);
  assert.equal((editor.match(/\.accessibilityDescription\(this\.inventoryEditTitle\)/g)||[]).length,2);
  assert.equal((editor.match(/this\.saveInventoryCount\(token\)/g)||[]).length,2);
  assert.match(source,/ForEach\(\[this\.inventoryEditToken\]/);
  h.close();
});

test('reopened stock sheets, project changes and refreshed rows retire callbacks, even for the same material',async()=>{
  const {h,page,model,materials,edit,row,counts}=await stockEditor();
  const original=counts(),oldSheet=page.inventorySheetId,revision=model.inventoryRevision,previous=row(202);
  const first=edit(202);page.changeInventoryCount(first,'444');
  page.showInventory=false;await page.saveInventoryCount(first);
  page.openMaterialSheet(true);
  page.beginInventoryEdit(previous,oldSheet,revision);page.changeMaterialQuery(oldSheet,'wit');
  assert.equal(page.inventoryEditId,0);assert.equal(page.materialQuery,'');
  const current=edit(202);page.changeInventoryCount(first,'999');await page.saveInventoryCount(first);
  assert.equal(page.inventoryCountText,'10');
  for(const key of ['attached','foreground','routeVisible']){
    page[key]=false;await page.saveInventoryCount(current);page[key]=true;
  }
  page.inventoryReading=true;await page.saveInventoryCount(current);page.inventoryReading=false;
  page.cultivationDataVersion++;await page.saveInventoryCount(current);page.cultivationDataVersion--;
  page.localeVersion=1;await page.saveInventoryCount(current);
  materials.set(202,{n:'摩拉',r:3});h.storage.set('helpLocaleVersion',1);
  await model.loadPlan();page.refreshMaterials();
  assert.equal(page.inventoryEditId,0);
  page.beginInventoryEdit(previous,page.inventorySheetId,revision);assert.equal(page.inventoryEditId,0);
  const refreshed=edit(202);assert.equal(page.inventoryEditTitle,'摩拉 · #202');
  await page.saveInventoryCount(current);
  page.changeInventoryCount(refreshed,'555');
  await model.selectProject(2);await page.saveInventoryCount(refreshed);
  await model.selectProject(1);await page.saveInventoryCount(refreshed);
  assert.deepEqual(counts(),original);assert.equal(h.state.commits,0);
  page.refreshMaterials();const final=edit(202);
  page.changeInventoryCount(final,'29');await page.saveInventoryCount(final);
  assert.deepEqual(counts(),[[1,202,29],[1,104003,12],[2,202,33]]);
  h.close();
});

test('an old inventory field cannot write during cleanup or after an identical restore without a page notification',async()=>{
  const {h,page,model,edit,counts,messages}=await stockEditor();
  const restore=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const old=edit(202), original=counts();
  page.changeInventoryCount(old,'75');
  restore.begin();
  try {
    await page.saveInventoryCount(old);
    assert.match(messages.at(-1),/正在还原/);
    assert.equal(page.inventoryCountText,'75');assert.deepEqual(counts(),original);
    assert.equal(h.state.begins,0);
  } finally { restore.finish(false); }
  await page.saveInventoryCount(old);
  assert.deepEqual(counts(),[[1,202,75],[1,104003,12],[2,202,33]]);
  const held=edit(104003), version=model.inventoryRevision, before=counts(), writes=h.state.begins;
  page.changeInventoryCount(held,'900');
  restore.begin();restore.finish(true);
  await page.saveInventoryCount(held);
  assert.match(messages.at(-1),/备份已还原/);
  assert.equal(h.state.begins,writes);assert.deepEqual(counts(),before);
  assert.ok(model.inventoryRevision>version);assert.equal(page.inventoryEditId,0);
  assert.equal(model.planRestoreVersion,restore.version());
  const current=edit(104003);page.changeInventoryCount(current,'23');
  await page.saveInventoryCount(held);await page.saveInventoryCount(current);
  assert.deepEqual(counts(),[[1,202,75],[1,104003,23],[2,202,33]]);
  h.close();
});

test('project, goal and material operations stay outside a replacement and cannot adopt matching restored rows',async()=>{
  const h=harness(), {CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const restore=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,icon,level,target_level,created_at)
    VALUES(11,1,10000002,'A','',1,90,5);
    INSERT INTO cultivate_items(id,entry_id,item_id,name,icon,count,finished) VALUES(21,11,104003,'Book','',3,0);
    INSERT INTO cultivate_inventory VALUES(1,104003,12)`);
  const model=new CultivationViewModel();await model.loadPlan();
  const project=model.projects[0], version=model.planRestoreVersion;
  const first=model.planEntries[0];
  restore.begin();
  try {
    assert.match(await model.togglePlanItem(first,21),/正在还原/);
    assert.match(await model.deleteCurrentProject(1),/正在还原/);
    assert.match(await model.removeEntry(first),/正在还原/);
    assert.equal(await model.createProject('blocked',8),false);
    await assert.rejects(h.repo.addEntry(1,10000002,'A','',1,90,[{id:202,num:1}]),/正在还原/);
    assert.equal(h.state.begins,0);assert.equal(h.rows('cultivate_projects').length,2);
  } finally { restore.finish(false); }
  assert.match(await model.togglePlanItem(first,21),/已标记/);
  const entry=model.planEntries[0], writes=h.state.begins;
  const source=fs.readFileSync(path.join(root,'pages/CultivationPage.ets'),'utf8').replaceAll('\r\n','\n');
  const methods=['private acceptReview','private confirmDeleteProject','private openProjectEditor',
    'private ownsProjectEditor','private async createProject'].map(name=>{
    const start=source.indexOf('  '+name+'(');assert.ok(start>=0,name);
    return source.slice(start,source.indexOf('\n  }',start)+4);
  });
  const compiled=ts.transpileModule('export class Page {\n'+methods.join('\n')+'\n}',{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const exports={},dialogs=[];
  vm.runInNewContext(compiled.outputText,{exports,$r:key=>key,UiSurface:{dialogMaterial(){}},
    GameCalendarRules:{OFFSET_HOURS:[8]}});
  const page=Object.assign(new exports.Page(),{attached:true,foreground:true,routeVisible:true,vm:model,
    projectEditorToken:0,review:0,finishPlanAction(){},planReady(){},toast(){},
    getUIContext:()=>({showAlertDialog:dialog=>dialogs.push(dialog)})});
  page.openProjectEditor();page.projectName='draft before restore';
  const token=page.projectEditorToken;
  page.confirmDeleteProject();
  restore.begin();
  // The backup retains the project and the entire target but adds rows unknown to the old confirmation.
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,icon,level,target_level,created_at)
    VALUES(12,1,10000003,'restored','',1,80,10);
    INSERT INTO cultivate_inventory VALUES(1,202,99)`);
  const restored=h.snapshot();
  await assert.rejects(h.repo.toggleItem(entry,entry.items[0],project),/正在还原/);
  await assert.rejects(h.repo.deleteProject(1,project),/正在还原/);
  restore.finish(true);
  await assert.rejects(h.repo.toggleItem(entry,entry.items[0],project),/备份已还原/);
  await assert.rejects(h.repo.removeEntry(11,entry),/备份已还原/);
  await assert.rejects(h.repo.deleteProject(1,project),/备份已还原/);
  await assert.rejects(h.repo.createProject('stale',8,version),/备份已还原/);
  await model.loadPlan();
  assert.equal(model.currentProjectId,1);
  assert.equal(model.planEntries.find(row=>row.id===11).sameContent(entry),false);
  await page.createProject(token);
  assert.equal(await model.togglePlanItem(entry,21),'');
  const finished=defer();page.finishPlanAction=finished.resolve;
  dialogs[0].secondaryButton.action();assert.match(await finished.promise,/备份已还原/);
  assert.equal(h.state.begins,writes);
  assert.equal(h.snapshot(),restored);
  assert.equal(h.db.prepare('SELECT count FROM cultivate_inventory WHERE item_id=202').get().count,99);
  const current=model.planEntries.find(row=>row.id===11);
  assert.match(await model.togglePlanItem(current,21),/取消/);assert.equal(h.state.commits,2);
  h.close();
});

test('the displayed inventory fences manual writes, replacement projects and clear actions',async()=>{
  const h=harness();const {CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const model=new CultivationViewModel();await model.loadPlan();
  const current=()=>h.db.prepare('SELECT count FROM cultivate_inventory WHERE project_id=1 AND item_id=104003').get()?.count;
  h.storage.set('cultivationDataVersion',1);
  assert.match(await model.setInventoryCount(1,104003,99),/变更/);
  assert.equal(current(),undefined);assert.equal(h.state.begins,0);
  assert.equal(model.planDataVersion,1);
  await model.setInventoryCount(1,104003,12);await model.setInventoryCount(1,104003,0);
  assert.equal(current(),0);
  h.db.exec('UPDATE cultivate_inventory SET count=30 WHERE project_id=1 AND item_id=104003');
  assert.match(await model.setInventoryCount(1,104003,90),/库存已更改/);
  assert.match(await model.clearInventory(1),/库存已更改/);assert.equal(current(),30);
  await model.loadPlan();
  h.db.exec('UPDATE cultivate_projects SET created_at=2 WHERE id=1');
  assert.match(await model.clearInventory(1),/项目已删除或变更/);
  assert.match(await model.setInventoryCount(1,104003,18),/项目已删除或变更/);
  assert.equal(current(),30);
  await model.loadPlan();await model.clearInventory(1);assert.equal(current(),undefined);h.close();
});

test('project time zone persists, stale inventory actions reject and deletion is scoped to one project',async()=>{
  const h=harness();
  const {CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const model=new CultivationViewModel(); await model.loadPlan();
  assert.equal(model.currentProjectId,1); assert.equal(model.currentProjectOffset(),8);
  assert.equal(await model.createProject('Europe',1),true);
  const europe=model.currentProjectId;
  assert.equal((await h.repo.getProjects()).find(project=>project.id===europe).serverTimeZoneOffset,1);
  assert.equal(h.settings.get('cultivation.current_project_id'),europe);
  assert.ok(h.storage.get('calendarSettingsVersion')>0);
  await assert.rejects(h.repo.createProject(' Europe '),/同名/);
  await model.setInventoryCount(europe,104003,20);
  await model.selectProject(2);
  assert.match(await model.clearInventory(europe),/已切换/);
  assert.match(await model.importInventoryText(europe,'{"materials":[{"itemId":104003,"count":1}]}'),/已切换/);
  await model.setInventoryCount(2,104003,9);
  assert.equal(model.inventoryRows.find(row=>row.itemId===104003).current,9);
  await model.selectProject(europe);
  assert.equal(model.inventoryRows.find(row=>row.itemId===104003).current,20);
  assert.match(await model.deleteCurrentProject(europe),/已删除/);
  assert.deepEqual(plain(h.db.prepare('SELECT project_id,count FROM cultivate_inventory').all()),[{project_id:2,count:9}]);
  h.close();
});
test('calculator inventory sends catalog deltas with explicit UID and region; normal calculation keeps the old body',async()=>{
  const h=harness();
  const {CalculateService,CalculateInventoryCatalog}=h.load('service/CalculateService');
  const catalog=new CalculateInventoryCatalog(); catalog.avatarIds=[10000002,999]; catalog.weaponIds=[11501];
  const deltas=await h.service.inventoryCalculatorInputs(catalog);
  assert.equal(deltas.length,1); assert.equal(deltas[0].avatarId,10000002);
  assert.equal(deltas[0].skills.length,3); assert.equal(deltas[0].weapon.id,11501);
  const request=JSON.parse(CalculateService.buildBody(deltas,h.state.uid));
  assert.equal(request.uid,h.state.uid); assert.equal(request.region,'cn_gf01'); assert.equal(request.items[0].weapon.level_target,90);
  assert.deepEqual(JSON.parse(CalculateService.buildBody(deltas,'')),{items:request.items});
  h.close();
});
test('restoring preferences replaces the open project and world level without overwriting the recovered choice', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const preferred = 'cultivation.current_project_id', level = 'cultivation_resin_world_level';
  h.settings.set(preferred, 1); h.settings.set(level, 5);
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES
      (11,1,10000002,'first',1),(22,2,10000003,'second',2);
    INSERT INTO cultivate_items(entry_id,item_id,count,finished) VALUES (11,104003,10,0),(22,104003,80,0);`);
  const model = new CultivationViewModel(); await model.loadPlan();
  assert.equal(model.currentProjectId, 1); assert.equal(model.resinStats.worldLevel, 5);
  const read = h.repo.getProjects, gate = defer(), oldProjects = model.projects;
  h.repo.getProjects = () => gate.promise;
  const obsolete = model.loadPlan();
  h.settings.set(preferred, 2); h.settings.set(level, 7);
  h.storage.set('cultivationDataVersion', 9);
  model.invalidate(); model.restorePlanPreferences();
  assert.equal(h.settings.get(preferred), 2);
  assert.equal(model.currentProjectId, 0); assert.equal(model.projects.length, 0);
  assert.equal(model.planEntries.length, 0); assert.equal(model.resinStats, undefined);
  h.repo.getProjects = read;
  await model.loadPlan();
  gate.resolve(oldProjects); await obsolete;
  assert.equal(model.currentProjectId, 2); assert.equal(model.planEntries[0].id, 22);
  assert.equal(model.resinWorldLevel, 7); assert.equal(model.resinStats.worldLevel, 7);
  assert.equal(model.planDataVersion, 9);
  assert.equal(h.settings.get(preferred), 2);
  assert.equal(h.storage.has('calendarSettingsVersion'), false, 'no provisional project was persisted');
  h.settings.set(preferred, 1); await model.loadPlan();
  assert.equal(model.currentProjectId, 2, 'ordinary refresh keeps the open project');
  h.settings.set(preferred, 99); h.settings.set(level, 8.5);
  model.invalidate(); model.restorePlanPreferences(); await model.loadPlan();
  assert.equal(model.currentProjectId, 1); assert.equal(h.settings.get(preferred), 1);
  assert.equal(model.resinWorldLevel, 9); assert.equal(model.resinStats.worldLevel, 9);
  h.close();
});

test('a newer change during a read, or a failed read, cannot be acknowledged by the old plan snapshot', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES(11,1,10000002,'goal',1);
    INSERT INTO cultivate_items(entry_id,item_id,count,finished) VALUES(11,104003,10,0);`);
  h.storage.set('cultivationDataVersion', 5);
  const model = new CultivationViewModel(); await model.loadPlan();
  const read = h.repo.getEntries, started = defer(), release = defer();
  h.repo.getEntries = async id => {
    const entries = await read(id);
    started.resolve(); await release.promise;
    return entries;
  };
  const pending = model.reloadEntries();
  await started.promise;
  h.db.exec('UPDATE cultivate_items SET finished=1');
  h.storage.set('cultivationDataVersion', 6);
  release.resolve(); await pending;
  assert.equal(model.planDataVersion, 5); assert.equal(model.planEntries[0].items[0].finished, false);
  h.repo.getEntries = async () => { throw Error('read failed'); };
  await assert.rejects(model.reloadEntries(), /read failed/);
  assert.equal(model.planDataVersion, 5);
  h.repo.getEntries = read; await model.loadPlan();
  assert.equal(model.planDataVersion, 6); assert.equal(model.planEntries[0].items[0].finished, true);
  h.close();
});

test('World Level 5–9 reprojects the same deficits and runs without reopening the project, metadata or inventory',async()=>{
  const h=harness(),{CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const {ResinStatisticsService:resin}=h.load('service/ResinStatisticsService');
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES (11,1,10000002,'target',5);
    INSERT INTO cultivate_items(entry_id,item_id,count,finished) VALUES
    (11,202,1400000,0),(11,104003,80,0),(11,104301,12,0),(11,104304,21,0),
    (11,114001,9,0),(11,113001,28,0),(11,113002,10,0),(11,113003,99,1);
    INSERT INTO cultivate_inventory VALUES(1,104003,11),(1,104301,3),(1,202,101);`);
  const materials=new Map([[113001,{r:4}],[113002,{r:5}]]);
  let metadataReads=0;h.wiki.getMaterials=async()=>{metadataReads++;return materials;};
  const model=new CultivationViewModel();await model.loadPlan();
  const expected=new Map(),snapshot=h.snapshot(),before=model.resinStats;
  const project=result=>plain([result.worldLevel,result.totalResin,result.totalDays,result.totalFragile,
    result.rows.map(row=>[row.kind,row.demand,row.runs,row.totalResin,row.days,row.fragileResin]),[...result.materialShortfalls]]);
  const inventory=new Map([[104003,11],[104301,3],[202,101]]);
  for(const level of [5,6,7,8,9]){
    expected.set(level,project(await resin.compute(model.planEntries,resin.distributionOf(level),inventory)));
  }
  assert.notDeepEqual(expected.get(5),expected.get(9));assert.equal(before.rows.length,6);
  const reads=h.state.open,revision=model.inventoryRevision,rows=model.planEntries,catalog=metadataReads;
  const previous=model.planRevision;
  for(const level of [5,7,6,8,5,9]){
    await model.setResinWorldLevel(level);
    assert.equal(model.resinWorldLevel,level);assert.deepEqual(project(model.resinStats),expected.get(level));
    assert.equal(model.inventoryRevision,revision);assert.equal(model.planRevision,previous);
    assert.equal(model.planEntries,rows);assert.equal(h.state.open,reads);assert.equal(metadataReads,catalog);
    assert.deepEqual(project(before),expected.get(9));
  }
  model.planBusy=true;await model.setResinWorldLevel(5);model.planBusy=false;
  model.planLoading=true;await model.setResinWorldLevel(7);model.planLoading=false;
  for(const level of [4,10,NaN,5.5])await model.setResinWorldLevel(level);
  assert.equal(model.resinWorldLevel,9);assert.deepEqual(project(model.resinStats),expected.get(9));
  assert.equal(h.snapshot(),snapshot);
  console.log('HOST_RESIN_LEVELS',JSON.stringify({levels:expected.size,queries:h.state.open-reads,reads:metadataReads-catalog}));
  h.close();
});

test('a large saved plan reuses one filtered list, rejects stale material taps and refreshes the current row',async()=>{
  const h=harness(),{CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const {CultivationFilterToken,CultivationFilterKind}=h.load('model/CultivationFilterToken');
  const {SimpleDataSource}=h.load('components/SimpleDataSource');
  const source=fs.readFileSync(path.join(root,'pages/CultivationPage.ets'),'utf8').replaceAll('\r\n','\n');
  const methods=['syncPlanRows','onPlanFilterChanged','replacePlanRows','visibleEntry','actOnEntry','toggleMaterial',
    'filteredPlanEntries','hasPlanToken','effectivePlanTokens'].map(name=>{
    const from=source.indexOf('  private '+name+'(');assert.ok(from>=0,name);
    return source.slice(from,source.indexOf('\n  }',from)+4);
  });
  const compiled=ts.transpileModule('export class PlanPage {\n'+methods.join('\n')+'\n}',{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const exports={};vm.runInNewContext(compiled.outputText,{exports,CultivationFilterToken,CultivationFilterKind,ScrollAlign:{START:0}});
  const entry=h.db.prepare('INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES(?,?,?,?,?)');
  const item=h.db.prepare("INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES(?,202,'Mora','',?,0)");
  for(let i=1;i<=1024;i++){entry.run(i,1,20000000+i,'goal-'+i,i);item.run(i,i);}
  const model=new CultivationViewModel();await model.loadPlan();
  const planSource=new SimpleDataSource([]),edits=[],taps=[],scrolls=[];let reloads=0;
  planSource.registerDataChangeListener({onDataReloaded(){reloads++;}});
  const page=Object.assign(new exports.PlanPage(),{vm:model,attached:true,foreground:true,routeVisible:true,
    planSource,planScroller:{scrollToIndex:i=>scrolls.push(i)},goalListMounted:false,planRowsRevision:-1,
    visibleProject:0,planTokens:[],planSearch:'',editEntry:entry=>edits.push(entry.id),
    confirmRemoveEntry:entry=>edits.push(-entry.id)});
  page.syncPlanRows();page.goalListMounted=true;const old=planSource.getData(0);
  assert.equal(planSource.totalCount(),1024);assert.equal(page.matchingGoals,1024);
  for(let i=0;i<200;i++)page.syncPlanRows();
  assert.equal(reloads,1,'unrelated view-model changes do not re-filter the rows');
  page.planSearch='goal-1023';page.onPlanFilterChanged();assert.equal(page.matchingGoals,1);
  assert.deepEqual(scrolls,[0]);const visible=planSource.getData(0);assert.equal(visible.id,1023);
  model.togglePlanItem=async(entry,id)=>{taps.push([entry.id,id]);return '';};
  page.actOnEntry(old,true);page.toggleMaterial(old,old.items[0].id);assert.deepEqual(taps,[]);assert.deepEqual(edits,[]);
  page.actOnEntry(visible,true);page.actOnEntry(visible,false);page.toggleMaterial(visible,visible.items[0].id);
  assert.deepEqual(edits,[1023,-1023]);assert.deepEqual(taps,[[1023,visible.items[0].id]]);
  h.db.prepare('UPDATE cultivate_items SET finished=1 WHERE entry_id=1023').run();
  await model.reloadEntries();page.syncPlanRows();page.toggleMaterial(visible,visible.items[0].id);
  assert.equal(taps.length,1);assert.equal(planSource.getData(0).items[0].finished,true);
  assert.equal(scrolls.length,1,'a material update retains the current viewport');
  page.planSearch='';page.onPlanFilterChanged();assert.equal(page.matchingGoals,1024);
  await model.selectProject(2);page.syncPlanRows();page.actOnEntry(old,false);
  assert.equal(page.matchingGoals,0);assert.deepEqual(edits,[1023,-1023]);
  assert.match(source,/LazyForEach\(this\.planSource/);assert.doesNotMatch(source,/ForEach\(this\.filteredPlanEntries/);
  assert.match(source,/@Watch\('syncPlanRows'\) vm/);assert.match(source,/@Watch\('onPlanFilterChanged'\) planSearch/);
  console.log('HOST_SAVED_GOALS',JSON.stringify({goals:1024,unrelatedUpdates:200,unrelatedReloads:0}));
  h.close();
});

test('summary deficits and resin use one synthesis result, including the latest talent series',async()=>{
  const h=harness();
  const {ResinStatisticsService,ResinCategoryKind}=h.load('service/ResinStatisticsService');
  const items=[
    {itemId:112003,count:1,finished:false,name:'middle'},
    {itemId:112004,count:2,finished:false,name:'upper'},
    {itemId:104371,count:3,finished:false,name:'latest'},
  ];
  const stats=await ResinStatisticsService.compute([{items}],ResinStatisticsService.distributionOf(9),new Map([[112002,21]]));
  assert.equal(stats.materialShortfalls.get(112003),0);
  assert.equal(stats.materialShortfalls.get(112004),0);
  assert.equal(stats.materialShortfalls.get(104371),3);
  assert.equal(ResinStatisticsService.dayPairOf(104371),3);
  assert.equal(stats.rows.find(row=>row.kind===ResinCategoryKind.TALENT).runs,1);
  h.close();
});

test('each rotating 7.2 series can synthesize every tier and only consumes surplus within its own family', async () => {
  const h = harness();
  const { InventoryMaterialReference: reference } = h.load('model/InventoryMaterialReference');
  const { ROTATIONAL_SERIES: series } = h.load('service/GameCalendarRules');
  const { ResinStatisticsService: resin, ResinCategoryKind: kind } = h.load('service/ResinStatisticsService');
  const pairs = plain(reference.CRAFTING_PAIRS);
  assert.equal(pairs.length, 247);
  assert.equal(new Set(pairs.map(([lower]) => lower)).size, pairs.length);
  const inventory = new Map();
  const items = [];
  for (const group of series) {
    const first = group.highestId - (group.isTalent() ? 2 : 3);
    for (let id = first; id <= group.highestId; id++) {
      assert.ok(reference.includes(id), String(id));
      if (id < group.highestId) assert.ok(pairs.some(([from, to]) => from === id && to === id + 1), String(id));
    }
    inventory.set(first, group.isTalent() ? 9 : 27);
    items.push({ itemId: group.highestId, count: 1, finished: false });
  }
  for (const first of [112146, 112149, 112152, 112155, 112158]) {
    inventory.set(first, 9);
    items.push({ itemId: first + 2, count: 1, finished: false });
  }
  const stats = await resin.compute([{ items }], resin.distributionOf(9), inventory);
  for (const item of items) assert.equal(stats.materialShortfalls.get(item.itemId), 0, String(item.itemId));
  assert.equal(stats.totalResin, 0);
  const partial = await resin.compute([{ items: [
    { itemId: 104371, count: 1, finished: false }, { itemId: 104373, count: 1, finished: false },
  ] }], resin.distributionOf(9), new Map([[104371, 9], [104368, 90]]));
  assert.equal(partial.materialShortfalls.get(104371), 0);
  assert.equal(partial.materialShortfalls.get(104373), 1);
  assert.equal(partial.rows.find(row => row.kind === kind.TALENT).runs, 1);
  h.close();
});
test('resin rounds each talent and weapon series separately, then deducts Mora from every run', async () => {
  const h = harness();
  const { ResinStatisticsService: resin, ResinCategoryKind: kind } = h.load('service/ResinStatisticsService');
  const item = (itemId, count) => ({ itemId, count, finished: false });
  // The first two families in each category share a weekday but have different rewards.
  const entries = [
    { items: [item(104301, 3), item(104310, 3), item(104304, 3)] },
    { items: [item(114001, 5), item(114013, 5), item(114005, 5), item(202, 80000)] },
  ];
  const stats = await resin.compute(entries, resin.distributionOf(9));
  // 80,000 - 3 * (2,375 + 1,000) - 3 * (2,200 + 1,000) = 60,275, one wealth blossom.
  assert.deepEqual(Array.from(stats.rows, row => [row.kind, row.runs, row.totalResin, row.demandText]), [
    [kind.WEALTH, 1, 20, '60,275'],
    [kind.TALENT, 3, 60, '9 本（绿书等效）'],
    [kind.WEAPON, 3, 60, '15 个（绿材等效）'],
  ]);
  assert.deepEqual([stats.totalResin, stats.totalFragile, stats.totalDays], [140, 3, 1]);
  h.close();
});

test('resin combines tiers and plans within one reward series after inventory, synthesis and finished items', async () => {
  const h = harness();
  const { ResinStatisticsService: resin, ResinCategoryKind: kind } = h.load('service/ResinStatisticsService');
  const item = (itemId, count, finished = false) => ({ itemId, count, finished });
  const entries = [
    { items: [item(104301, 1), item(114001, 2), item(104304, 3), item(114005, 3)] },
    { items: [item(104303, 1), item(114002, 1), item(114003, 1), item(104305, 1), item(114006, 1)] },
    { items: [item(104307, 1, true), item(114009, 1, true)] },
  ];
  const inventory = new Map([[104304, 6], [114005, 6]]);
  const stats = await resin.compute(entries, resin.distributionOf(9), inventory);
  for (const id of [104304, 104305, 114005, 114006]) { assert.equal(stats.materialShortfalls.get(id), 0); }
  assert.deepEqual(Array.from(stats.rows, row => [row.kind, row.runs, row.demandText]), [
    [kind.TALENT, 1, '10 本（绿书等效）'],
    [kind.WEAPON, 1, '14 个（绿材等效）'],
  ]);
  assert.equal(stats.totalResin, 40);
  const lower = await resin.compute(entries, resin.distributionOf(5), inventory);
  assert.deepEqual(Array.from(lower.rows, row => row.runs), [2, 1]);
  h.close();
});

test('boss rarity uses the same local catalog as inventory through toggle, undo and World Level changes', async () => {
  const h = harness(), { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const { ResinStatisticsService: resin, ResinCategoryKind: kind } = h.load('service/ResinStatisticsService');
  const source = JSON.parse(fs.readFileSync(path.resolve(root,'../resources/rawfile/backpack/reference.json'),'utf8'));
  const entry = source.find(row => row.kind === 'material' && row.ids.includes(113003));
  assert.equal(entry.rank, 5);
  const fallback = new Map([[113003, {n:entry.name, i:entry.icon, r:entry.rank}]]);
  let catalogReads = 0, wikiReads = 0;
  const wiki = new Map();
  h.wiki.getMaterials = async () => { wikiReads++; return wiki; };
  h.backpack.cultivationMaterialMetadata = async () => { catalogReads++; return fallback; };
  h.db.exec(`INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES (11,1,10000002,'target',5);
    INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES (11,113003,'old','',3,0);`);
  const model = new CultivationViewModel(); await model.loadPlan();
  const row = () => model.inventoryRows.find(item => item.itemId === 113003);
  const result = stats => Array.from(stats.rows, item => [item.kind, item.runs, item.totalResin]);
  assert.equal(row().name,entry.name); assert.equal(row().quality,5);
  assert.deepEqual(result(model.resinStats), [[kind.WEEKLY_BOSS,2,120]]);
  assert.equal(model.resinStats.incomplete,false);
  assert.equal(wiki.size,0,'do not populate the shared wiki with planning fallbacks');
  const toggle = () => model.togglePlanItem(model.planEntries[0],model.planEntries[0].items[0].id);
  // The migration defaults levels to 0. A nullable fixture causes an intentional identity conflict (NULL != 0).
  assert.deepEqual(h.rows('cultivate_entries').map(row=>[row.level,row.target_level,row.icon]),[[0,0,'']]);
  assert.match(await toggle(),/已标记/);
  assert.equal(h.rows('cultivate_items')[0].finished,1);
  assert.equal(model.resinStats.totalResin,0);
  assert.match(await toggle(),/已取消/);
  assert.equal(h.rows('cultivate_items')[0].finished,0);
  assert.equal(model.resinStats.totalResin,120);
  await model.setResinWorldLevel(5);
  assert.deepEqual(result(model.resinStats), [[kind.WEEKLY_BOSS,3,180]]);
  assert.deepEqual([wikiReads,catalogReads],[1,1]);
  console.log('HOST_RESIN_FALLBACK',JSON.stringify({material:113003,world9:120,world5:model.resinStats.totalResin,wikiReads,catalogReads}));
  wiki.set(113003,{n:"Dvalin's Plume",i:'local',r:0});
  await model.loadPlan();
  assert.deepEqual([row().name,row().icon,row().quality],["Dvalin's Plume",'local',5]);
  assert.equal(wiki.get(113003).r,0);assert.equal(fallback.get(113003).n,entry.name);
  assert.deepEqual(result(await resin.compute(model.planEntries,resin.distributionOf(9))),[[kind.WEEKLY_BOSS,2,120]]);
  wiki.get(113003).r=4;
  const reads=catalogReads;
  assert.deepEqual(result(await resin.compute(model.planEntries,resin.distributionOf(9))),[[kind.NORMAL_BOSS,1,40]]);
  assert.equal(catalogReads,reads,'a complete standalone estimate needs no second catalog');
  wiki.set(113003,{n:'',i:'',r:4});
  await model.loadPlan();
  assert.deepEqual([row().name,row().icon,row().quality],[entry.name,entry.icon,4]);
  assert.equal(wiki.get(113003).n,'');
  h.close();
});

test('unresolved boss shortages are identified, never silently charged as world bosses or reported as zero demand', async () => {
  const h=harness(), {ResinStatisticsService:resin,ResinCategoryKind:kind}=h.load('service/ResinStatisticsService');
  const dist=resin.distributionOf(9);
  h.wiki.getMaterials=async()=>{throw Error('wiki unavailable');};
  h.backpack.cultivationMaterialMetadata=async()=>{throw Error('catalog unavailable');};
  const goal={items:[{itemId:113003,count:3,finished:false},{itemId:113004,count:1,finished:true},
    {itemId:113005,count:1,finished:false},{itemId:113021,count:1,finished:false}]};
  const stats=await resin.compute([goal],dist,new Map([[113005,1]]));
  assert.equal(stats.incomplete,true);assert.equal(stats.rows.length,0);
  assert.deepEqual(plain(stats.unclassifiedBossIds),[113003]);assert.equal(stats.materialShortfalls.get(113003),3);
  const next=resin.forWorldLevel(stats,5);
  assert.equal(next.incomplete,true);assert.deepEqual(plain(next.unclassifiedBossIds),[113003]);
  assert.notEqual(stats.unclassifiedBossIds,next.unclassifiedBossIds);
  const covered=await resin.compute([goal],dist,new Map([[113003,3],[113005,1]]));
  assert.equal(covered.incomplete,false);assert.equal(covered.rows.length,0);
  h.wiki.getMaterials=async()=>new Map([[113003,{r:6}],[113005,{r:5}],[113021,{r:4}]]);
  const partial=await resin.compute([goal],dist);
  assert.deepEqual(plain(partial.unclassifiedBossIds),[113003]);
  assert.deepEqual(Array.from(partial.rows,row=>[row.kind,row.totalResin]),[[kind.WEEKLY_BOSS,60]]);
  const panel=fs.readFileSync(path.join(root,'components/CultivationResinPanel.ets'),'utf8');
  const page=fs.readFileSync(path.join(root,'pages/CultivationPage.ets'),'utf8');
  assert.match(page,/resinStats\?\.incomplete \? \$r\('app.string.cultivate_resin_partial'/);
  assert.match(panel,/cultivate_resin_unclassified[\s\S]*unclassifiedBossIds\.join/);
  assert.match(panel,/else if \(!this\.vm\.resinStats\?\.incomplete\)\s*{\s*Text\(\$r\('app.string.cultivate_resin_none'/);
  for(const locale of ['zh_Hans','en']){
    const labels=JSON.parse(fs.readFileSync(path.resolve(root,'../resources',locale,'element/inventory_labels.json'),'utf8'));
    const label=key=>labels.string.find(row=>row.name===key).value;
    assert.match(label('cultivate_resin_partial'),locale==='en'?/Partial/:/不完整/);
    assert.match(label('cultivate_resin_unclassified').replace('%s',stats.unclassifiedBossIds.join(' · ')),/113003/);
    assert.match(label('stock_count_invalid'),/4294967295/);
  }
  h.close();
});

test('boss and experience rows retain their category estimates alongside grouped domains', async () => {
  const h = harness();
  const { ResinStatisticsService: resin, ResinCategoryKind: kind } = h.load('service/ResinStatisticsService');
  const catalog = JSON.parse(fs.readFileSync(path.resolve(root, '../resources/rawfile/metadata/material_meta.json'), 'utf8'));
  const bossIds = [113049, 113050, 113003, 113004];
  h.wiki.getMaterials = async () => new Map(bossIds.map(id => [id, catalog[id]]));
  const items = [104003, 104301, 104304, ...bossIds].map(itemId => ({ itemId, count: 1, finished: false }));
  const stats = await resin.compute([{ items }], resin.distributionOf(9));
  assert.deepEqual(Array.from(stats.rows, row => [row.kind, row.runs, row.totalResin, row.demandText]), [
    [kind.REVELATION, 1, 20, '20,000'],
    [kind.TALENT, 2, 40, '2 本（绿书等效）'],
    [kind.NORMAL_BOSS, 1, 40, '× 2'],
    [kind.WEEKLY_BOSS, 1, 60, '× 2'],
  ]);
  assert.equal(stats.totalResin, 160);
  h.close();
});

test('resin uses surplus EXP books and signed same-family yields before rounding runs',async()=>{
  const h=harness();
  const {ResinStatisticsService,ResinCategoryKind}=h.load('service/ResinStatisticsService');
  const items=[{itemId:104003,count:1,finished:false,name:'experience'},
    {itemId:104303,count:2,finished:false,name:'talent'}, {itemId:114001,count:1,finished:false,name:'weapon'}];
  const inventory=new Map([[104002,4],[104301,8],[104304,1000]]);
  const stats=await ResinStatisticsService.compute([{items}],ResinStatisticsService.distributionOf(9),inventory);
  assert.ok(!stats.rows.some(row=>row.kind===ResinCategoryKind.REVELATION));
  assert.equal(stats.materialShortfalls.get(104003),0);
  assert.deepEqual(plain(stats.experienceBooks.get(104003)),{credit:20000,missing:0});
  assert.equal(stats.rows.find(row=>row.kind===ResinCategoryKind.TALENT).runs,1);
  assert.equal(stats.materialShortfalls.get(104303),2); // still needs two whole books
  assert.equal(stats.totalResin,40); assert.equal(stats.totalFragile,1);
  h.close();
});

test('EXP covers other books only after direct use and before rounding any runs or book quantities', () => {
  const h = harness();
  const {ResinStatisticsService: service, ResinCategoryKind: kind} = h.load('service/ResinStatisticsService');
  const green = 104001, blue = 104002, purple = 104003;
  const estimate = (needed, held) => {
    const inventory = new Map(held), demand = new Map(needed);
    const snapshot = service.fromRequirements(demand, service.distributionOf(9), inventory, null);
    assert.deepEqual([...inventory], held); assert.deepEqual([...demand], needed);
    return snapshot;
  };
  const runs = stats => stats.rows.find(row => row.kind === kind.REVELATION)?.runs ?? 0;
  const balance = (stats, id) => plain(stats.experienceBooks.get(id));
  for (const [blues, greens, missing] of [[3,0,5000], [4,0,0], [5,0,0], [3,4,1000], [3,5,0], [0,19,1000]]) {
    const stats = estimate([[purple,1]], [[blue,blues],[green,greens]]);
    assert.deepEqual(balance(stats,purple), {credit:20000-missing,missing});
    assert.equal(stats.materialShortfalls.get(purple), missing ? 1 : 0);
    assert.equal(stats.basis.experience,missing); assert.equal(runs(stats), missing ? 1 : 0);
  }
  const mixed = estimate([[purple,2],[blue,1],[green,1]], [[purple,1],[blue,3]]);
  assert.deepEqual(balance(mixed,blue),{credit:0,missing:0},'reserve the directly requested blue book');
  assert.deepEqual(balance(mixed,green),{credit:1000,missing:0});
  assert.deepEqual(balance(mixed,purple),{credit:9000,missing:11000},'the same surplus cannot be spent twice');
  assert.equal(mixed.basis.experience,11000);
  const reversed = estimate([[green,1],[blue,1],[purple,2]], [[blue,3],[purple,1]]);
  assert.deepEqual(plain([...mixed.experienceBooks]),plain([...reversed.experienceBooks]));
  const onlyLower = estimate([[blue,2],[green,1]], [[green,5]]);
  assert.deepEqual(balance(onlyLower,blue),{credit:4000,missing:6000});
  assert.equal(onlyLower.basis.experience,6000); assert.equal(runs(onlyLower),1);
  assert.equal(estimate([[green,7]],[]).basis.experience,7000);
  assert.equal(estimate([[blue,5]],[[purple,1]]).basis.experience,5000);
  const boundary = estimate([[purple,7]],[[blue,3],[green,3]]);
  assert.equal(boundary.materialShortfalls.get(purple),7);
  assert.equal(boundary.basis.experience,122000); assert.equal(runs(boundary),1);
  const alternate = service.forWorldLevel(boundary,5);
  assert.equal(runs(alternate),2); assert.deepEqual(balance(alternate,purple),{credit:18000,missing:122000});
  assert.equal(runs(boundary),1,'changing World Level does not mutate the previous view');
  h.close();
});

test('the gap list follows partial EXP, manual completion, project changes and other windows without altering stock', async () => {
  const {h,page,model,source,counts} = await stockEditor();
  h.db.exec(`UPDATE cultivate_inventory SET count=0 WHERE project_id=1 AND item_id=104003;
    INSERT INTO cultivate_inventory VALUES(1,104002,3);
    INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at) VALUES
      (11,1,10000002,'role',1),(12,1,10000003,'other',2),(21,2,10000005,'another project',3);
    INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES
      (11,104003,'purple','',1,0),(12,104003,'purple','',1,1),(12,100021,'material','',1,0),
      (21,104003,'purple','',1,0);`);
  await model.loadPlan(); page.openMaterialSheet(false);
  const {receipt,settle} = observeStock(h,page);
  const visible = () => Array.from(page.inventorySource.getItems(),row => row.itemId);
  const purple = () => model.inventoryRows.find(row => row.itemId === 104003);
  const stock = async count => { receipt(104002,count); await settle(); await page.flushStockRefresh(); };
  const mark = async (entryId, itemId) => {
    const entry = model.planEntries.find(goal => goal.id === entryId);
    const item = entry.items.find(row => row.itemId === itemId);
    await model.togglePlanItem(entry,item.id);
    page.refreshMaterials();
  };
  page.changeGapFilter(false,true); page.changeGapFilter(true,true);
  assert.deepEqual(visible(),[104003,100021]);
  const initial = purple();
  assert.deepEqual([initial.current,initial.planned,initial.marked,initial.crafted,initial.shortfall],[0,2,1,0,1]);
  assert.equal(initial.missingExperienceText,'5,000'); assert.equal(initial.creditedExperienceText,'15,000');
  await stock(2);
  assert.notEqual(purple(),initial,'same whole-book shortage with different remaining EXP must rebuild the row');
  assert.equal(purple().shortfall,1); assert.equal(purple().missingExperienceText,'10,000');
  assert.equal(page.inventorySource.getItems()[0],purple()); assert.equal(model.resinStats.basis.experience,10000);
  await stock(4);
  assert.deepEqual(visible(),[100021]); assert.equal(purple().stockReady,false); assert.equal(purple().crafted,0);
  assert.equal(purple().shortfall,0); assert.equal(purple().experience.credit,20000);
  assert.equal(model.resinStats.basis.experience,0);
  page.changeGapFilter(true,false); assert.deepEqual(visible(),[100021,104003]);
  page.changeGapFilter(true,true);
  page.changeMaterialQuery(page.inventorySheetId,'104003');
  assert.deepEqual(visible(),[]); assert.equal(page.allCovered,false,'a search without results is not a completed project');
  await stock(3); assert.deepEqual(visible(),[104003]);
  page.changeMaterialQuery(page.inventorySheetId,''); assert.deepEqual(visible(),[104003,100021]);
  const before = counts();
  await mark(11,104003); assert.equal(purple().marked,2); assert.equal(purple().experience.credit,0);
  assert.equal(model.resinStats.basis.experience,0); assert.deepEqual(visible(),[100021]);
  await mark(12,100021); assert.deepEqual(visible(),[]); assert.equal(page.allCovered,true);
  await mark(11,104003); assert.deepEqual(visible(),[104003]); assert.equal(page.allCovered,false);
  assert.equal(purple().experience.missing,5000); assert.equal(purple().crafted,0);
  assert.deepEqual(counts(),before,'manual checkboxes and EXP substitutions leave the physical inventory intact');
  page.changeMaterialQuery(page.inventorySheetId,'104003');
  await model.selectProject(2); page.refreshMaterials();
  assert.equal(page.missingOnly,false); assert.equal(page.materialQuery,'');
  assert.equal(purple().experience.missing,20000); assert.equal(purple().experience.credit,0);
  await model.selectProject(1); page.refreshMaterials(); assert.equal(purple().experience.missing,5000);
  h.db.exec("INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES(11,104002,'blue','',1,0)");
  await model.loadPlan(); page.refreshMaterials(); await stock(4);
  assert.equal(purple().experience.missing,5000,'one of four blue books is reserved for a direct requirement');
  const direct = counts();
  await mark(11,104002);
  assert.equal(purple().experience.missing,0); assert.equal(purple().experience.credit,20000);
  await mark(11,104002);
  assert.equal(purple().experience.missing,5000); assert.equal(purple().experience.credit,15000);
  assert.deepEqual(counts(),direct);
  page.openMaterialSheet(true); page.changeGapFilter(true,true);
  assert.equal(page.missingOnly,false); assert.ok(visible().includes(104002),'editing still exposes surplus inventory');
  for (const label of ['stock_exp_credit','stock_exp_missing','stock_exp_enough','stock_gap_only','stock_gap_none']) {
    assert.ok(source.includes('app.string.'+label));
  }
  assert.match(source,/row\.experience\?\.credit.*row\.experience\?\.missing/);
  h.close();
});
test('drafts entered from the wiki use the current project and publish successful saves',async()=>{
  const h=harness(); const editor=new h.Editor(); h.settings.set('cultivation.current_project_id',2);
  await editor.offline('avatar',10000002);
  assert.equal(editor.projectId,2);
  await editor.calculate(); assert.equal(await editor.save(),true);
  assert.equal(h.storage.get('cultivationDataVersion'),1);
  assert.equal(h.rows('cultivate_entries')[0].project_id,2);
  h.close();
});
function equippedCharacter(h,id,weaponId,level=40,promoteLevel=2,weaponLevel=20) {
  const {SkillLevelService}=h.load('service/SkillLevelService');
  const weapon={id:weaponId,level:weaponLevel,promoteLevel:1,equipmentState:'equipped'};
  const character={id,name:`role-${id}`,level,weapon};
  const skillLevels={A:2,E:4,Q:6};
  const skills=SkillLevelService.referenceSkills(id).map(skill=>({skillId:skill.skillId,level:skillLevels[skill.kind]})).reverse();
  const detail={...character,element:'Cryo',promoteLevel,skillDepotId:0,activedConstellationNum:0,constellations:[],skills};
  return {character,detail};
}
test('archive goals use the selected historical pair, allow manual gaps and never call live role endpoints',async()=>{
  const h=harness(), editor=new h.Editor(), savedUid='500000002';
  const actor=equippedCharacter(h,10000002,11501), other=equippedCharacter(h,10000003,11502);
  other.detail.weapon.equipmentState='unknown';
  const details=new Map([[actor.detail.id,actor.detail],[other.detail.id,other.detail]]);
  let online=0;
  h.state.fetchList=h.state.fetchDetail=h.calculator.fetchPromoteLevels=h.calculator.fillSyncedDetails=async()=>{
    online++;throw Error('offline access only');
  };
  await editor.archived(savedUid,[actor.character,other.character,actor.character],details,'both',true);
  assert.equal(editor.fromArchive,true);assert.equal(editor.batchSkipped,1);assert.equal(editor.drafts.length,2);
  assert.deepEqual(plain(editor.drafts[0].skills.map(x=>x.current)),[2,4,6]);
  assert.ok(editor.drafts.every(x=>x.sourceUid===savedUid&&x.sourceAt===0));
  await editor.sync(h.state.uid);assert.equal(online,0);await editor.calculate();
  assert.equal(editor.preview.length,2);assert.equal(h.state.begins,0);
  assert.equal(await editor.save(),true);assert.equal(h.state.commits,1);
  assert.ok(h.rows('cultivate_entries').every(row=>h.Draft.decode(row.input_json).sourceUid===savedUid));
  await editor.archived(savedUid,[other.character],details,'avatar',false);
  assert.equal(editor.drafts.length,1);assert.equal(editor.drafts[0].kind,'avatar');
  actor.detail.weapon.promoteLevel=-1;
  await editor.archived(savedUid,[actor.character],details,'weapon',false);
  assert.equal(editor.drafts.length,1);assert.equal(editor.drafts[0].promote,-1);
  await editor.calculate();assert.equal(editor.preview.length,0);
  editor.change(0,'promote','1');await editor.calculate();assert.equal(editor.preview.length,1);
  actor.detail.skills.pop();actor.detail.promoteLevel=6;
  await editor.archived(savedUid,[actor.character],details,'avatar',false);
  assert.equal(editor.drafts[0].promote,-1);
  assert.ok(editor.drafts[0].skills.some(skill=>skill.current===0));
  await editor.calculate();assert.equal(editor.preview.length,0);assert.equal(online,0);
  editor.cancel();assert.equal(editor.fromArchive,false);h.close();
});

test('a mixed batch reads each reference once and cannot observe target edits after calculation starts',async()=>{
  const h=harness(),avatar=await h.service.offlineAvatar(10000002),weapon=await h.service.offlineWeapon(11501);
  const calls={};
  for(const name of ['getAvatars','getWeapons','getMaterials']){
    const original=h.wiki[name];
    h.wiki[name]=async()=>{calls[name]=(calls[name]||0)+1;return original();};
  }
  const rows=Array.from({length:40},()=>[h.Draft.copy(avatar),h.Draft.copy(weapon)]).flat();
  const pending=h.service.calculate(rows);rows[79].target=25;rows[78].skills[0].target=2;
  const preview=await pending;
  assert.equal(preview.length,80);assert.equal(preview[79].draft.target,90);assert.equal(preview[78].draft.skills[0].target,10);
  assert.deepEqual(calls,{getAvatars:1,getWeapons:1,getMaterials:1});
  assert.ok(preview.every(x=>x.items.length));assert.deepEqual(plain(preview[79].items),plain(preview[1].items));
  assert.notEqual(preview[79].items,preview[1].items);assert.equal(h.state.begins,0);
  await h.service.calculate([weapon]);assert.deepEqual(calls,{getAvatars:1,getWeapons:2,getMaterials:2});
  h.close();
});

test('late save results cannot complete or release the next cultivation editor session',async()=>{
  const h=harness(),editor=new h.Editor(),target=await h.service.offlineAvatar(10000002);
  await editor.begin([target],1);await editor.calculate();
  const gate=defer(),busy=defer();h.service.save=()=>gate.promise;
  const saving=editor.save();editor.cancel();await editor.begin([target],2);
  h.service.calculate=()=>busy.promise;const calculating=editor.calculate();
  gate.resolve({added:1,updated:0,skipped:0,details:[]});assert.equal(await saving,false);
  assert.equal(editor.busy,true);assert.equal(editor.saved,false);assert.equal(editor.projectId,2);
  busy.resolve([]);await calculating;assert.equal(editor.busy,false);h.close();
});

test('planning a role and its current weapon opens two editable drafts in one confirmed save',async()=>{
  const h=harness();
  const fixture=equippedCharacter(h,10000002,11501);
  h.state.fetchDetail=async(uid,ids)=>{assert.equal(uid,h.state.uid);assert.deepEqual(plain(ids),[10000002]);return [fixture.detail];};
  const editor=new h.Editor(); await editor.characterAndWeapon(h.state.uid,fixture.character);
  assert.equal(editor.batchTargets,undefined);
  assert.deepEqual(plain(editor.drafts).map(draft=>[draft.kind,draft.itemId,draft.avatarId]),[['avatar',10000002,10000002],['weapon',11501,10000002]]);
  assert.deepEqual(plain(editor.drafts[0].skills).map(skill=>skill.current),[2,4,6]);
  editor.change(0,'target','80'); editor.change(1,'target','70');
  await editor.calculate(); assert.equal(editor.preview.length,2); assert.equal(h.state.begins,0);
  assert.equal(await editor.save(),true); assert.equal(h.state.commits,1);
  assert.deepEqual(h.rows('cultivate_entries').map(row=>row.target_level),[80,70]);
  assert.ok(h.rows('cultivate_entries').every(row=>h.Draft.decode(row.input_json).sourceUid===h.state.uid));
  h.close();
});
test('shared batch targets use exact A/E/Q IDs and current progress and keep independent weapon copies',async()=>{
  const h=harness();
  const {CultivationBatchField:Field,CultivationSaveMode:Mode}=h.load('model/CultivationDraft');
  const a=equippedCharacter(h,10000002,11101,90,6);
  const b=equippedCharacter(h,10000003,11101);
  const missing=equippedCharacter(h,10000006,11101); missing.detail.weapon={...missing.detail.weapon,equipmentState:'unknown'};
  h.state.fetchDetail=async()=>[a.detail,b.detail,missing.detail];
  const editor=new h.Editor(); await editor.batchCharacters(h.state.uid,[a.character,b.character,missing.character]);
  assert.equal(editor.batchSkipped,1); assert.equal(editor.drafts.length,4); assert.match(editor.message,/已跳过 1/);
  assert.deepEqual(plain(editor.batchTargets.levels),[90,10,10,10,90]);
  editor.changeBatchTarget(Field.AvatarLevel,'80'); editor.changeBatchTarget(Field.SkillA,'6');
  editor.changeBatchTarget(Field.SkillE,'7'); editor.changeBatchTarget(Field.SkillQ,'8');
  await editor.calculate(); assert.equal(editor.preview.length,4); assert.equal(h.state.begins,0);
  const prepared=plain(editor.preview).map(entry=>entry.draft);
  assert.deepEqual(prepared.filter(draft=>draft.kind==='avatar').map(draft=>[draft.current,draft.target,draft.skills.map(skill=>skill.target)]),
    [[90,80,[6,7,8]],[40,80,[6,7,8]]]);
  assert.deepEqual(prepared.filter(draft=>draft.kind==='weapon').map(draft=>draft.target),[70,70]);
  assert.ok(prepared[0].skills.every(skill=>skill.id===skill.groupId&&skill.groupId>0));
  editor.changeBatchTarget(Field.SkillE,''); assert.equal(await editor.save(),false);
  await editor.calculate(); assert.equal(editor.preview.length,0);
  editor.changeBatchTarget(Field.SkillE,'7'); await editor.calculate();
  editor.saveMode=Mode.CreateNew;
  assert.equal(await editor.save(),true); assert.equal(h.state.commits,1);
  const weapons=h.rows('cultivate_entries').filter(row=>row.avatar_id===11101).map(row=>h.Draft.decode(row.input_json));
  assert.deepEqual(weapons.map(draft=>draft.avatarId),[10000002,10000003]);
  const reopened=new h.Editor(); await reopened.batchCharacters(h.state.uid,[a.character,b.character]);
  assert.deepEqual(plain(reopened.batchTargets.levels),[80,6,7,8,90]);
  h.close();
});
test('account switch stops remaining detail requests and discards a late batch',async()=>{
  const h=harness(); const gate=defer(); let requests=0;
  h.state.fetchDetail=async()=>{requests++;return gate.promise;};
  const editor=new h.Editor(); const oldUid=h.state.uid;
  const pending=editor.batchCharacters(oldUid,Array.from({length:21},(_,index)=>({id:10000002+index,name:`role-${index}`})));
  assert.equal(requests,1); h.state.uid='200000002'; gate.resolve([]); await pending;
  assert.equal(requests,1); assert.equal(editor.drafts.length,0); assert.equal(await editor.save(),false); assert.equal(h.state.begins,0);
  h.close();
});
test('candidate filtering preserves hidden selections, current equipment and the identity of a refreshed row', async () => {
  const h = harness();
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const model = new CultivationViewModel(), uid = h.state.uid;
  const a = equippedCharacter(h, 10000002, 11501), b = equippedCharacter(h, 10000003, 11101);
  Object.assign(a.character, { icon: 'https://example.invalid/preview', name: '神里绫华',
    activedConstellationNum: 0, fetter: 7, element: 'Cryo' });
  a.character.weapon.affixLevel = 3;
  h.wiki.getAvatars = async () => [
    { id: a.character.id, canonicalName: '神里绫华', name: 'Kamisato Ayaka', icon: 'UI_AvatarIcon_Ayaka' },
    { id: b.character.id, canonicalName: '琴', name: 'Jean', icon: 'UI_AvatarIcon_Qin' },
  ];
  h.wiki.getWeapons = async () => [{ id: 11501, name: 'Aquila Favonia', canonicalName: '风鹰剑', icon: 'UI_EquipIcon_Sword' }];
  const key = 'cultivation.selection.' + uid;
  h.settings.set(key, JSON.stringify([null, { avatarId: b.character.id, selected: true,
    name: 'stale', targetLevel: 80, targetSkillLevel: 7, targetWeaponLevel: -2 }]));
  h.state.fetchList = async () => [a.character, b.character];
  await model.load(uid);
  assert.equal(model.selectedCount, 1);
  const [old, jean] = model.targets;
  assert.equal(jean.targetLevel, 80); assert.equal(jean.targetWeaponLevel, 90);
  assert.deepEqual([old.level, old.constellation, old.friendship, old.weaponLevel, old.refinement],
    [40, 0, 7, 20, 3]);
  assert.deepEqual([old.icon, old.weaponIcon, old.name, old.weaponName],
    ['UI_AvatarIcon_Ayaka', 'UI_EquipIcon_Sword', 'Kamisato Ayaka', 'Aquila Favonia']);
  for (const keyword of ['  ayAKA ', '绫华', '10000002', 'AQUILA', '风鹰', '11501']) {
    assert.deepEqual(Array.from(model.filteredTargets(keyword, false), t => t.avatarId), [10000002]);
  }
  assert.equal(model.filteredTargets('Ayaka', true).length, 0);
  assert.equal(model.toggleCandidate(old.avatarId, old.roster), true);
  assert.equal(model.selectedCount, 2);
  assert.deepEqual(JSON.parse(h.settings.get(key)), [{ avatarId: 10000002, selected: true },
    { avatarId: 10000003, selected: true, targetLevel: 80, targetSkillLevel: 7 }]);
  const gate = defer(); h.state.fetchList = () => gate.promise;
  const reload = model.load(uid);
  assert.equal(model.toggleCandidate(old.avatarId, old.roster), false, 'disabled while refreshing');
  gate.resolve([b.character, { ...a.character, level: 55 }]); await reload;
  const fresh = model.targets[1];
  assert.equal(fresh.level, 55);
  assert.equal(model.toggleCandidate(old.avatarId, old.roster), false, 'outdated callbacks cannot toggle the same ID');
  assert.equal(model.toggleCandidate(fresh.avatarId, fresh.roster), true);
  assert.deepEqual(Array.from(model.filteredTargets('', true), t => t.avatarId), [10000003]);
  h.state.fetchList = async () => [a.character, a.character];
  await model.load(uid);
  assert.equal(model.targets[1], fresh, 'a broken refresh preserves the last valid roster');
  h.state.user++; assert.equal(model.toggleCandidate(fresh.avatarId, fresh.roster), false);
  h.close();
});

test('offline roster tolerates malformed preferences, deduplicates IDs and never requests equipment or live roles', async () => {
  const h = harness(), key = 'cultivation.selection.offline';
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const rows = Array.from({ length: 122 }, (_, index) => ({
    id: 10000002 + index, name: 'Hero ' + index, quality: 5, icon: '', cultivationItems: Array(6).fill(1),
  }));
  h.wiki.getAvatars = async () => rows.concat(rows[10]);
  let reads = 0; h.state.fetchList = h.wiki.getWeapons = async () => { reads++; return []; };
  for (const bad of ['{}', 'null', '{', '[null,0,{"avatarId":"10000002","selected":true}]']) {
    h.settings.set(key, bad);
    const model = new CultivationViewModel(); await model.load('');
    assert.equal(model.targets.length, 122); assert.equal(model.selectedCount, 0);
    assert.equal(model.targets[0].offline, true);
    for (const item of model.targets) item.selected = true;
    model.persistSelection();
    assert.ok(Buffer.byteLength(h.settings.get(key)) < 5000);
    const reopened = new CultivationViewModel(); await reopened.load('');
    assert.equal(reopened.selectedCount, 122);
  }
  assert.equal(reads, 0); h.close();
});

test('the local roster can be selected before a refresh, retaining choices by ID without persisting role details', async () => {
  const h = harness(), uid = h.state.uid, gate = defer();
  const model = new (h.load('viewmodel/CultivationViewModel').CultivationViewModel)();
  const a = equippedCharacter(h, 10000002, 11501), b = equippedCharacter(h, 10000003, 11502);
  let reads = 0, network = 0, publications = 0;
  const key = 'cultivation.selection.' + uid;
  h.settings.set(key, JSON.stringify([{ avatarId: b.character.id, selected: true, targetLevel: 80 }]));
  h.state.readRoster = role => {
    assert.equal(role, uid); reads++;
    return { items: [{...a.character,level:0}, a.character, b.character], details: new Map() };
  };
  h.state.fetchList = () => { network++; return gate.promise; };
  const pending = model.load(uid, () => { publications++; });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(reads, 1); assert.equal(publications, 1); assert.equal(network, 1);
  assert.equal(model.loading, true); assert.equal(model.showingCachedCandidates, true);
  assert.equal(model.targets[1].targetLevel, 80); assert.equal(model.selectedCount, 1);
  const row = model.targets[0];
  assert.equal(model.toggleCandidate(row.avatarId, row.roster), true);
  assert.deepEqual(JSON.parse(h.settings.get(key)), [
    {avatarId:10000002,selected:true}, {avatarId:10000003,selected:true,targetLevel:80}
  ]);
  gate.resolve([b.character, a.character]); await pending;
  assert.equal(model.showingCachedCandidates, false); assert.equal(model.selectedCount, 2);
  assert.equal(model.targets[0].targetLevel, 80);
  assert.equal(model.toggleCandidate(row.avatarId, row.roster), false);
  assert.equal(model.selectionMatches([a.character.id, b.character.id], new Map([[10000002,11501],[10000003,11502]])), true);
  assert.equal(model.selectionMatches([a.character.id, b.character.id], new Map([[10000002,11502],[10000003,11502]])), false);
  assert.equal(reads, 1); assert.equal(h.state.begins, 0); h.close();
});

test('roster failures stay quiet with usable data; successful empty lists and invalid accounts expose no previous role', async () => {
  const h = harness(), uid = h.state.uid, a = equippedCharacter(h, 10000002, 11501);
  const Model = h.load('viewmodel/CultivationViewModel').CultivationViewModel;
  const model = new Model(), cached = { items:[a.character], details:new Map([[a.detail.id, a.detail]]) };
  let network = 0;
  h.state.readRoster = () => cached;
  h.state.fetchList = async () => { network++; throw Error('internal/offline-500'); };
  await model.load(uid);
  assert.equal(model.targets.length, 1); assert.equal(model.showingCachedCandidates, true);
  assert.equal(model.candidateFailed, false); assert.equal(model.message, '');
  assert.equal(model.toggleCandidate(a.character.id, model.targets[0].roster), true);
  h.state.fetchList = async () => { network++; return []; };
  await model.load(uid);
  assert.equal(model.targets.length, 0); assert.equal(model.selectedCount, 0); assert.equal(model.candidateFailed, false);
  cached.items = []; cached.confirmedEmpty = true;
  h.state.fetchList = async () => { network++; throw Error('internal/offline-500'); };
  await model.load(uid); assert.equal(model.targets.length, 0, 'old detail cannot repopulate an empty membership list');
  assert.equal(model.message, ''); assert.equal(model.candidateFailed, false);
  cached.confirmedEmpty = false;
  await model.load(uid); assert.equal(model.candidateFailed, true);
  h.state.readRoster = () => undefined;
  await model.load(uid); assert.equal(model.targets.length, 0); assert.equal(network, 4);
  h.state.switching = true; await model.load(uid);
  h.state.switching = false; h.state.user = 0; await model.load(uid);
  assert.equal(network, 4); assert.equal(model.canChoose(uid), false); h.close();
});

test('a late roster cannot restore data after an account change, same-ID session replacement or database restore', async () => {
  const h = harness(), uid = h.state.uid;
  const Model = h.load('viewmodel/CultivationViewModel').CultivationViewModel;
  const restore = h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const a = equippedCharacter(h, 10000002, 11501);
  h.state.readRoster = () => ({items:[a.character], details:new Map()});
  for (const change of [() => h.state.user++, () => h.state.session += 2,
    () => { restore.begin(); restore.finish(true); }, () => { h.state.uid = '200000002'; }]) {
    const model = new Model(), gate = defer();
    h.state.fetchList = async () => gate.promise;
    const pending = model.load(uid);
    await new Promise(resolve => setImmediate(resolve));
    const before = model.targets[0]; assert.ok(before);
    change();
    assert.equal(model.toggleCandidate(before.avatarId, before.roster), false);
    gate.resolve([a.character]); await pending;
    assert.equal(model.targets.length, 0); assert.equal(model.selectedCount, 0); assert.equal(model.loading, false);
    h.state.uid = uid;
  }
  assert.equal(h.state.begins, 0); h.close();
});

test('local role and equipment planning verifies the entire ordered batch once, opens the exact project and waits for save', async () => {
  const h = harness(), editor = new h.Editor(), uid = h.state.uid;
  const a = equippedCharacter(h, 10000002, 11501), b = equippedCharacter(h, 10000003, 11502);
  const rows = { items:[b.character, a.character], details:new Map([[a.detail.id,a.detail], [b.detail.id,b.detail]]) };
  const avatars = h.wiki.getAvatars, weapons = h.wiki.getWeapons;
  let local = 0, online = 0, avatarReads = 0, weaponReads = 0;
  h.state.readRoster = selected => { assert.equal(selected, uid); local++; return rows; };
  h.wiki.getAvatars = async () => { avatarReads++; return avatars(); };
  h.wiki.getWeapons = async () => { weaponReads++; return weapons(); };
  h.state.fetchList = h.state.fetchDetail = h.calculator.fillSyncedDetails = h.calculator.fetchPromoteLevels = async () => {
    online++; throw Error('unexpected request');
  };
  await editor.selectedTargets(uid, [10000002], 2);
  assert.equal(editor.usingCachedProgress, true); assert.equal(editor.canResync(uid), true);
  assert.equal(editor.drafts.length, 1); assert.equal(editor.drafts[0].promote, 2);
  assert.deepEqual(Array.from(editor.drafts[0].skills, item => item.current), [2,4,6]);
  assert.deepEqual([local, online, avatarReads, weaponReads], [1,0,1,0]);
  const expected = new Map([[10000002,11501], [10000003,11502]]);
  await editor.selectedTargets(uid, [10000002,10000003], 2, expected, true);
  assert.deepEqual([local, online, avatarReads, weaponReads], [2,0,2,1]);
  assert.equal(editor.projectId, 2); assert.equal(editor.batchSkipped, 0); assert.ok(editor.batchTargets);
  assert.deepEqual(Array.from(editor.drafts, row => row.itemId), [10000002,11501,10000003,11502]);
  assert.ok(editor.drafts.every(row => row.sourceUid === uid && row.sourceAt === 0));
  assert.equal(editor.preview.length, 0); assert.equal(h.state.begins, 0);
  await editor.calculate(); assert.equal(editor.preview.length, 4); assert.equal(h.state.begins, 0);
  assert.equal(await editor.save(), true); assert.equal(h.state.commits, 1);
  assert.ok(h.rows('cultivate_entries').every(row => row.project_id === 2));
  assert.equal(online, 0); assert.equal(local, 2); h.close();
});

test('an explicit offline selection never drops a missing role, guesses ascension, changes weapons or writes to a fallback project', async () => {
  const h = harness(), editor = new h.Editor(), uid = h.state.uid;
  const a = equippedCharacter(h, 10000002, 11501), b = equippedCharacter(h, 10000003, 11502);
  const expected = new Map([[10000002,11501],[10000003,11502]]);
  const rows = { items:[a.character, b.character], details:new Map([[a.detail.id,a.detail], [b.detail.id,b.detail]]) };
  let local = 0, online = 0;
  h.state.readRoster = () => { local++; return rows; };
  h.state.fetchList = h.state.fetchDetail = async () => { online++; return []; };
  const open = (project = 2, current = () => true) =>
    editor.selectedTargets(uid, [10000002,10000003], project, expected, true, current);
  const invalid = [undefined, {...b.detail, level:60}, {...b.detail,promoteLevel:-1}, {...b.detail, skills:[]},
    ...[{id:11501},{level:60},{equipmentState:'unknown'},{promoteLevel:-1}].map(patch =>
      ({...b.detail,weapon:{...b.detail.weapon,...patch}}))];
  for (const detail of invalid) {
    rows.details.set(b.detail.id, detail);
    await open(); assert.equal(editor.selectionUnavailable, true);
    assert.equal(editor.drafts.length, 0); assert.equal(await editor.save(), false);
  }
  assert.equal(local, invalid.length);
  rows.details.set(b.detail.id,b.detail);
  await open(999); assert.equal(editor.drafts.length, 0); assert.equal(editor.projectId, 0);
  assert.equal(editor.selectionUnavailable, true);
  let current = true;
  await open(2, () => current); await editor.calculate(); assert.equal(editor.preview.length, 4);
  current = false; assert.equal(await editor.save(), false); assert.equal(editor.selectionUnavailable, true);
  assert.equal(editor.preview.length, 0); assert.equal(online, 0); assert.equal(h.state.begins, 0);
  h.close();
});

test('a local draft opened during owner, project or database changes never publishes or falls through to network', async () => {
  const h = harness(), editor = new h.Editor(), uid = h.state.uid;
  const a = equippedCharacter(h, 10000002, 11501), restore = h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const avatars = await h.wiki.getAvatars();
  let online = 0;
  h.state.fetchList = h.state.fetchDetail = async () => { online++; return []; };
  h.state.readRoster = () => ({ items:[a.character], details:new Map([[a.detail.id,a.detail]]) });
  for (const cause of ['session', 'project', 'restore', 'cancel']) {
    const gate = defer(); let current = true;
    h.wiki.getAvatars = () => gate.promise;
    const pending = editor.selectedTargets(uid, [a.character.id], 2, undefined, false, () => current);
    assert.equal(editor.busy, true);
    if (cause === 'session') h.state.session += 2;
    if (cause === 'project') current = false;
    if (cause === 'restore') { restore.begin(); restore.finish(true); }
    if (cause === 'cancel') editor.cancel();
    gate.resolve(avatars); await pending;
    assert.equal(editor.drafts.length, 0); assert.equal(editor.preview.length, 0);
    assert.equal(editor.busy, false);
  }
  h.state.readRoster = () => ({ items:[], details:new Map(), confirmedEmpty:true });
  await editor.selectedTargets(uid, [a.character.id], 2);
  assert.equal(editor.selectionUnavailable, true);
  assert.equal(online, 0); assert.equal(h.state.begins, 0); h.close();
});

test('candidate controls edit the whole selection while ignoring stale filtered callbacks', async () => {
  const source = fs.readFileSync(path.join(root, 'pages/CultivationPage.ets'), 'utf8').replaceAll('\r\n', '\n');
  const methods = ['private refreshTargetRows', 'private chooseTarget', 'private async editSelected'].map(name => {
    const start = source.indexOf('  ' + name + '('); assert.ok(start >= 0);
    return source.slice(start, source.indexOf('\n  }', start) + 4);
  });
  const compiled = ts.transpileModule('export class Page {\n' + methods.join('\n') + '\n}',
    { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true });
  assert.equal(compiled.diagnostics.length, 0);
  const exports = {}; vm.runInNewContext(compiled.outputText, { exports, Map });
  const h = harness(); const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const model = new CultivationViewModel(), calls = [];
  const a = equippedCharacter(h, 10000002, 11501), b = equippedCharacter(h, 10000003, 11502);
  h.state.fetchList = async () => [a.character, b.character];
  await model.load(h.state.uid); model.currentProjectId = 2;
  const { SimpleDataSource } = h.load('components/SimpleDataSource');
  const page = Object.assign(new exports.Page(), { vm: model, attached: true, showDraft: false,
    draftVm: { busy: false, selectedTargets: async (...args) => calls.push(args) }, currentUid: h.state.uid,
    isLoggedIn: true, targetQuery: '', selectedOnly: false, includeWeapons: true, targetSource: new SimpleDataSource([]) });
  page.refreshTargetRows(); assert.equal(page.targetCount, 2);
  page.chooseTarget(model.targets[1]);
  page.targetQuery = '10000002'; page.refreshTargetRows(); assert.equal(page.targetCount, 1);
  page.chooseTarget(model.targets[1]); assert.equal(model.selectedCount, 1);
  page.chooseTarget(model.targets[0]); await page.editSelected(); await page.editSelected();
  assert.equal(calls.length, 1);
  assert.deepEqual(plain(calls[0].slice(0, 3)), [h.state.uid, [10000002, 10000003], 2]);
  assert.deepEqual(Array.from(calls[0][3]), [[10000002, 11501], [10000003, 11502]]);
  assert.match(source, /LazyForEach\(this\.targetSource/);
  assert.doesNotMatch(source, /ForEach\(this\.vm\.targets|\.toggle\(idx\)|天赋目标\$\{/);
  const row = source.slice(source.indexOf('  targetRow('), source.indexOf('  materialRow('));
  assert.equal(row.match(/previewOnly: true, passive: true/g).length, 2);
  assert.match(row, /accessibilitySelected\(target\.selected\)/);
  h.close();
});

test('including equipped weapons verifies every pair, preserves requested project and waits for review', async () => {
  const h = harness(), editor = new h.Editor(), uid = h.state.uid;
  const a = equippedCharacter(h, 10000002, 11501), b = equippedCharacter(h, 10000003, 11502);
  const expected = new Map([[10000002, 11501], [10000003, 11502]]);
  const open = () => editor.selectedTargets(uid, [10000002, 10000003], 2, expected);
  let detailReads = 0;
  h.state.fetchDetail = async () => { detailReads++; return [b.detail, a.detail]; };
  h.state.fetchList = async () => [b.character, a.character];
  await open();
  assert.equal(editor.projectId, 2); assert.equal(editor.batchSkipped, 0);
  assert.deepEqual(Array.from(editor.drafts, d => d.itemId), [10000002, 11501, 10000003, 11502]);
  assert.ok(editor.batchTargets); assert.equal(editor.preview.length, 0);
  for (const replacement of [[a.character, a.character], [a.character],
    [a.character, { ...b.character, weapon: { id: 11101 } }]]) {
    h.state.fetchList = async () => replacement;
    await open(); assert.equal(editor.drafts.length, 0);
  }
  assert.equal(detailReads, 1);
  h.state.fetchList = async () => [b.character, a.character]; h.state.fetchDetail = async () => [a.detail];
  await open();
  assert.equal(editor.drafts.length, 0, 'an explicit selection never silently drops a missing role');
  assert.equal(h.state.begins, 0);
  h.close();
});

test('cancellation and a switch away and back stop selected avatar synchronization before further reads', async () => {
  for (const stop of ['cancel', 'replace']) {
    const h = harness(), editor = new h.Editor(), gate = defer();
    const a = equippedCharacter(h, 10000002, 11501);
    let reads = 0; h.state.fetchList = () => gate.promise;
    h.service.fromCharacters = async () => { reads++; return []; };
    const opening = editor.selectedTargets(h.state.uid, [10000002], 1);
    if (stop === 'cancel') editor.cancel(); else h.state.session += 2;
    gate.resolve([a.character]); await opening;
    assert.equal(reads, 0); assert.equal(editor.drafts.length, 0); assert.equal(editor.busy, false);
    h.close();
  }
});

test('the calculator stops before starting a second page or applying an obsolete response', async () => {
  const h = harness(); let count = 0, active = true;
  h.calculator.requestCalculator = async () => {
    count++; active = false;
    return { list: Array.from({ length: 20 }, (_, i) => ({ id: 10000002 + i, promote_level: 1 })) };
  };
  await assert.rejects(h.calculator.fetchPromoteLevels(h.state.uid, () => active), /已取消/);
  await assert.rejects(h.calculator.fetchPromoteLevels(h.state.uid, () => active), /已取消/);
  assert.equal(count, 1);
  const delta = { avatarId: 10000002, skills: ['unchanged'] };
  active = true;
  await assert.rejects(h.calculator.fillSyncedDetails(h.state.uid, delta, 10, 0, () => active), /已取消/);
  assert.equal(count, 2); assert.deepEqual(delta.skills, ['unchanged']); h.close();
});

test('display language reload keeps current project, persisted targets and selected candidates',async()=>{
  const h=harness();
  const {CultivationViewModel}=h.load('viewmodel/CultivationViewModel');
  const model=new CultivationViewModel();
  await h.service.save(1,await h.service.calculate([await h.service.offlineAvatar(10000002)]),false);
  await model.load(''); await model.loadPlan();
  model.toggle(model.targets.findIndex(target=>target.avatarId===10000002));
  const baseline=h.snapshot(), avatars=await h.wiki.getAvatars();
  h.wiki.getAvatars=async()=>avatars.map(avatar=>avatar.id===10000002?{...avatar,name:'Kamisato Ayaka'}:avatar);
  h.wiki.getMaterials=async()=>new Map([[104003,{n:"Hero's Wit",i:'UI_ItemIcon_104003',r:4}]]);
  h.storage.set('helpLocaleVersion',2);
  await model.refreshDisplay();
  const target=model.targets.find(item=>item.avatarId===10000002);
  assert.equal(target.name,'Kamisato Ayaka'); assert.equal(target.selected,true);
  assert.equal(model.entryName(model.planEntries[0]),'Kamisato Ayaka');
  assert.equal(model.materialName(model.planEntries[0].items.find(item=>item.itemId===104003)),"Hero's Wit");
  assert.equal(model.materialLabelVersion,2);
  assert.equal(model.currentProjectId,1); assert.equal(h.snapshot(),baseline);
  h.close();
});
test('explicit target ascension controls cap-level materials; low-star weapons stay capped',async()=>{
  const h=harness();const weapon=await h.service.offlineWeapon(11101);assert.equal(weapon.maxLevel,70);assert.equal(weapon.target,70);
  const d=await h.service.offlineAvatar(10000002);d.current=20;d.target=20;d.promote=0;d.targetPromote=0;for(const skill of d.skills){skill.target=1;}
  assert.equal((await h.service.calculate([d]))[0].items.length,0);d.targetPromote=1;assert.ok((await h.service.calculate([d]))[0].items.length>0);
  d.promote=-1;await assert.rejects(h.service.calculate([d]),/突破阶段/);weapon.target=90;await assert.rejects(h.service.calculate([weapon]),/1–70/);h.close();
});
test('SQLite batch insert persists each input/result atomically and repeated save skips duplicates',async()=>{
  const h=harness();const drafts=[await h.service.offlineAvatar(10000002),await h.service.offlineAvatar(10000003)];const prepared=await h.service.calculate(drafts);
  const report=await h.service.save(1,prepared,false);assert.equal(report.added,2);assert.equal(h.rows('cultivate_entries').length,2);
  const read=await h.repo.getEntries(1);assert.equal(read.length,2);for(const entry of read){assert.equal(h.Draft.decode(entry.inputJson).itemId,entry.avatarId);assert.ok(entry.items.length>0);}
  const before=h.snapshot();const again=await h.service.save(1,prepared,false);assert.equal(again.added,0);assert.equal(again.skipped,2);assert.equal(h.snapshot(),before);
  assert.equal(h.storage.get('cultivationDataVersion'), 1, 'skipping unchanged targets does not reload both calendars');
  await h.service.removeEntry(read[0].id);
  assert.equal(h.storage.get('cultivationDataVersion'), 2);
  await assert.rejects(h.service.removeEntry(read[0].id));
  assert.equal(h.storage.get('cultivationDataVersion'), 2, 'rolled back deletes cannot publish a new plan');
  await h.service.save(1, prepared, false);
  await h.service.save(2,[prepared[0]],false);assert.equal(h.rows('cultivate_entries').length,3);h.close();
});
test('grouped draft pages bound the number of fields while preserving every edited input and reviewed result', async () => {
  const h = harness(), editor = new h.Editor();
  const a = await h.service.offlineAvatar(10000002), b = await h.service.offlineAvatar(10000003);
  const sword = await h.service.offlineWeapon(11501); sword.avatarId = a.avatarId;
  await editor.begin([a, sword, b], 1);
  assert.equal(editor.groupCount, 2); assert.deepEqual(plain(editor.visibleSlots()), [0, 1]);
  assert.ok(editor.groupLabels[0].includes(a.name)); assert.ok(editor.groupLabels[1].includes(b.name));
  const version = editor.fieldVersion;
  editor.change(0, 'target', '70', -1, version); editor.change(1, 'target', '60', -1, version);
  editor.showGroup(1); editor.showGroup(9); assert.deepEqual(plain(editor.visibleSlots()), [2]);
  editor.change(2, 'target', '80', -1, editor.fieldVersion);
  editor.change(1, 'target', '40', -1, editor.fieldVersion);
  editor.showGroup(0);
  editor.change(0, 'target', '50', -1, version);
  assert.deepEqual(Array.from(editor.drafts, draft => draft.target), [70, 60, 80]);
  await editor.calculate();
  assert.deepEqual(Array.from(editor.visiblePreview(), row => row.draft.itemId), [10000002, 11501]);
  editor.showGroup(1);
  assert.equal(editor.preview.length, 3); assert.deepEqual(Array.from(editor.visiblePreview(), row => row.draft.itemId), [10000003]);
  assert.equal(await editor.save(), true);
  assert.deepEqual(h.rows('cultivate_entries').map(row => row.target_level), [70, 60, 80]);
  editor.cancel(); assert.equal(editor.groupCount, 0);
  await editor.begin(Array.from({ length: 122 }, (_, index) => ({ ...a, itemId: a.itemId + index })));
  editor.showGroup(121); assert.deepEqual(plain(editor.visibleSlots()), [121]);
  const ui = fs.readFileSync(path.join(root, 'components/CultivationDraftEditor.ets'), 'utf8');
  assert.match(ui, /ForEach\(this\.vm\.visibleSlots\(\)/);
  assert.match(ui, /ForEach\(this\.vm\.visiblePreview\(\)/);
  assert.doesNotMatch(ui, /JSON\.stringify\(entry\.items\)|ForEach\(this\.vm\.(?:drafts|preview),/);
  h.close();
});

test('reviewed overwrite retires only matching completed goals and leaves explicit edits and inventory intact', async () => {
  const h = harness(), editor = new h.Editor();
  const { CultivationSaveMode: Mode } = h.load('model/CultivationDraft');
  const d = await h.service.offlineWeapon(11501);
  const prepared = await h.service.calculate([d]);
  await h.service.save(1, prepared, false); await h.service.save(1, prepared, false, true);
  await h.service.save(2, prepared, false);
  h.db.exec('INSERT INTO cultivate_inventory VALUES (1,104003,91)');
  d.current = d.target; d.promote = d.targetPromote;
  const reached = await h.service.calculate([d]); assert.equal(reached[0].items.length, 0);
  const before = h.snapshot(), version = h.storage.get('cultivationDataVersion');
  assert.equal((await h.service.save(0, reached, false)).skipped, 1);
  assert.equal(h.snapshot(), before, 'no empty default project');
  await editor.begin([d], 1); editor.saveMode = Mode.Overwrite; await editor.calculate();
  assert.equal(await editor.save(), false, 'replacement of existing rows requires confirmation');
  assert.equal(await editor.save(async review => {
    assert.equal(review.project.name, 'One');
    assert.deepEqual([review.updated, review.removed, review.repeated], [0, 2, 0]);
    return false;
  }), false);
  assert.equal(h.snapshot(), before); assert.equal(h.storage.get('cultivationDataVersion'), version);
  assert.equal(await editor.save(async () => true), true);
  assert.match(editor.message, /移除 2/);
  assert.equal(h.storage.get('cultivationDataVersion'), version + 1);
  assert.deepEqual(h.rows('cultivate_entries').map(row => row.project_id), [2]);
  assert.equal(h.db.prepare('SELECT count FROM cultivate_inventory WHERE project_id=1').get().count, 91);
  assert.equal(h.db.prepare('SELECT COUNT(*) AS n FROM cultivate_items WHERE entry_id NOT IN (SELECT id FROM cultivate_entries)').get().n, 0);
  const entry = (await h.repo.getEntries(2))[0];
  await editor.edit(entry);
  editor.change(0, 'current', '90'); editor.change(0, 'promote', '6');
  await editor.calculate(); assert.equal(editor.preview[0].items.length, 0);
  assert.equal(await editor.save(), true);
  assert.deepEqual(h.rows('cultivate_entries').map(row => row.id), [entry.id]);
  h.close();
});

test('an overwrite confirmation and independently retained previews cannot be reused after a committed restore',async()=>{
  const h=harness(), editor=new h.Editor();
  const restore=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const {CultivationSaveMode:Mode}=h.load('model/CultivationDraft');
  const draft=await h.service.offlineWeapon(11501);
  await h.service.save(1,await h.service.calculate([draft]),false);
  const previous=(await h.repo.getEntries(1))[0];
  draft.target=70;draft.targetPromote=5;
  await editor.begin([draft],1);editor.saveMode=Mode.Overwrite;await editor.calculate();
  const preview=editor.preview, start=h.state.begins, base=h.snapshot();
  const version=h.storage.get('cultivationDataVersion');
  assert.equal(preview[0].restoreVersion,restore.version());
  assert.doesNotMatch(h.rows('cultivate_entries')[0].input_json,/restoreVersion/);
  restore.begin();
  try {
    assert.equal(await editor.save(async()=>assert.fail('an active restore must not prompt')),false);
    assert.match(editor.message,/正在还原/);
    await assert.rejects(h.repo.saveDrafts(1,preview,false),/正在还原/);
  } finally {restore.finish(false);}
  let held;
  assert.equal(await editor.save(async review=>{
    assert.equal(review.updated,1);held=review;
    restore.begin();restore.finish(true);
    return true;
  }),false);
  assert.ok(held);assert.equal(editor.saved,false);
  assert.equal(await editor.save(),false);assert.match(editor.message,/备份已还原/);
  const current=await h.service.calculate([draft]);
  await assert.rejects(h.service.save(1,preview,false),/备份已还原/);
  await assert.rejects(h.service.save(0,preview,false,true),/备份已还原/);
  await assert.rejects(h.service.save(1,current,true,false,held),/备份已还原/);
  await assert.rejects(h.service.reviewOverwrite(held.project,current),/备份已还原/);
  const edit=new h.Editor();await edit.edit(previous);
  assert.equal(edit.drafts.length,0);assert.match(edit.message,/备份已还原/);
  assert.equal(h.state.begins,start);assert.equal(h.snapshot(),base);
  assert.equal(h.storage.get('cultivationDataVersion'),version);
  await editor.begin([draft],1);editor.saveMode=Mode.Overwrite;await editor.calculate();
  assert.equal(await editor.save(async()=>true),true);
  assert.equal(h.rows('cultivate_entries')[0].target_level,70);
  h.close();
});

test('project queries, delayed metadata and file reviews cannot cross database generations',async()=>{
  const h=harness(), {CultivationViewModel,CultivationPlanState:State}=h.load('viewmodel/CultivationViewModel');
  const restore=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const replace=()=>{restore.begin();restore.finish(true);};
  const draft=await h.service.offlineWeapon(11501);
  await h.service.save(1,await h.service.calculate([draft]),false);
  const original=h.snapshot(), writes=h.state.begins;
  const pending=[h.repo.getProjects(),h.repo.getEntries(1),h.repo.matchingEntries(1,[11501])];
  replace();
  await Promise.all(pending.map(read=>assert.rejects(read,/备份已还原/)));
  assert.equal(h.state.open,h.state.closed);
  const model=new CultivationViewModel();await model.loadPlan();
  const rows=model.inventoryRows, inventoryVersion=model.inventoryRevision;
  const entered=defer(), resume=defer(), materials=h.wiki.getMaterials;
  let waiting=0;
  h.wiki.getMaterials=async()=>{if(++waiting===2)entered.resolve();await resume.promise;return new Map();};
  const preparing=h.service.calculate([draft]), loading=model.loadPlan();
  // Wait for both consumers to enter the delayed material read before replacing the database.
  await entered.promise;
  const preview=assert.rejects(preparing,/备份已还原/);
  replace();resume.resolve();await Promise.all([preview,loading]);
  assert.equal(model.planState,State.Failed);assert.match(model.planMessage,/备份已还原/);
  assert.equal(model.inventoryRows,rows);assert.equal(model.inventoryRevision,inventoryVersion);
  h.wiki.getMaterials=materials;await model.loadPlan();
  let confirmed=0;
  const result=await model.importInventoryText(1,'{"materials":[{"itemId":104003,"count":88}]}',
    async()=>{confirmed++;replace();return true;},()=>true);
  assert.equal(confirmed,1);assert.equal(result,'');
  assert.equal(h.state.begins,writes);assert.equal(h.snapshot(),original);
  assert.equal(h.db.prepare('SELECT COUNT(*) AS n FROM cultivate_inventory').get().n,0);
  await model.loadPlan();
  assert.match(await model.setInventoryCount(1,104003,88),/已更新库存/);
  h.close();
});

test('replacement rechecks project identity, matched goals and material states under the same SQLite transaction', async () => {
  for (const mutation of ['added', 'removed', 'changed', 'material', 'project', 'write', 'short', 'cancel', 'session', 'mode']) {
    const h = harness(), editor = new h.Editor();
    const { CultivationSaveMode: Mode } = h.load('model/CultivationDraft');
    const d = await h.service.offlineWeapon(11501);
    await h.service.save(1, await h.service.calculate([d]), false);
    d.target = 70; d.targetPromote = 5;
    await editor.begin([d], 1); editor.saveMode = Mode.Overwrite; await editor.calculate();
    const version = h.storage.get('cultivationDataVersion');
    let snapshot = '';
    const saved = await editor.save(async review => {
      assert.deepEqual([review.updated, review.removed], [1, 0]);
      if (mutation === 'added') h.db.exec("INSERT INTO cultivate_entries(project_id,avatar_id,name,icon,level,target_level,created_at) VALUES (1,11501,'extra','',1,90,99)");
      if (mutation === 'removed') h.db.exec('DELETE FROM cultivate_items; DELETE FROM cultivate_entries');
      if (mutation === 'changed') h.db.exec('UPDATE cultivate_entries SET target_level=75');
      if (mutation === 'material') h.db.exec('UPDATE cultivate_items SET finished=1');
      if (mutation === 'project') h.db.exec('UPDATE cultivate_projects SET created_at=99 WHERE id=1');
      if (mutation === 'write') h.state.failAfter = h.state.inserts + 1;
      if (mutation === 'short') h.state.shortDelete = true;
      if (mutation === 'cancel') editor.cancel();
      if (mutation === 'session') h.state.session += 2;
      if (mutation === 'mode') editor.saveMode = Mode.CreateNew;
      snapshot = h.snapshot();
      return true;
    });
    assert.ok(snapshot.length, mutation);
    assert.equal(saved, false, mutation);
    assert.equal(h.snapshot(), snapshot, mutation);
    assert.equal(h.storage.get('cultivationDataVersion'), version, mutation);
    h.close();
  }
});

test('same weapon in one replacement keeps the last reviewed copy and reuses bounded reads for existing rows', async () => {
  const h = harness(), editor = new h.Editor();
  const { CultivationSaveMode: Mode } = h.load('model/CultivationDraft');
  const first = await h.service.offlineWeapon(11501), second = await h.service.offlineWeapon(11501);
  first.avatarId = 10000002; second.avatarId = 10000003;
  await h.service.save(1, await h.service.calculate([first, second]), false, true);
  h.db.exec('UPDATE cultivate_items SET finished=1');
  await editor.begin([first, second], 1); editor.saveMode = Mode.Overwrite; await editor.calculate();
  assert.equal(editor.hasRepeatedItems, true);
  const start = h.state.open;
  let summary;
  assert.equal(await editor.save(async review => {
    summary = [review.updated, review.removed, review.repeated];
    h.db.exec("INSERT INTO cultivate_entries(project_id,avatar_id,name,icon,level,target_level,created_at) VALUES (1,11101,'other','',1,70,55)");
    return true;
  }), true);
  assert.deepEqual(summary, [1, 1, 1]);
  assert.equal(h.state.open - start, 5, 'two review batches, project identity and two in-transaction batches');
  const rows = h.rows('cultivate_entries');
  assert.deepEqual(rows.map(row => row.avatar_id), [11501, 11101]);
  assert.equal(h.Draft.decode(rows[0].input_json).avatarId, second.avatarId);
  assert.ok(h.rows('cultivate_items').every(row => row.finished === 1));
  h.close();
});

test('overwrite validation stays batched across the 500 ID and material boundaries', async () => {
  const h = harness();
  const insert = h.db.prepare('INSERT INTO cultivate_entries(project_id,avatar_id,name,icon,level,target_level,created_at) VALUES(1,?,?,?,1,90,1)');
  const item = h.db.prepare('INSERT INTO cultivate_items(entry_id,item_id,name,icon,count,finished) VALUES(?,104003,?,?,1,0)');
  const template = await h.service.offlineWeapon(11501);
  const prepared = [];
  for (let index = 0; index < 501; index++) {
    const id = 11001 + index;
    const row = insert.run(id, 'weapon', '');
    item.run(row.lastInsertRowid, 'material', '');
    prepared.push({ draft: { ...template, itemId: id, current: 90, promote: 6 }, items: [] });
  }
  const project = (await h.repo.getProjects())[0], start = h.state.open;
  const review = await h.service.reviewOverwrite(project, prepared);
  assert.equal(review.removed, 501); assert.equal(h.state.open - start, 4);
  const report = await h.service.save(1, prepared, true, false, review);
  assert.equal(report.removed, 501); assert.equal(h.state.open - start, 9);
  assert.equal(h.rows('cultivate_entries').length, 0); assert.equal(h.rows('cultivate_items').length, 0);
  h.close();
});

test('SQLite edit preserves stable ID and only unchanged-count completion; stale editor never overwrites',async()=>{
  const h=harness();const d=await h.service.offlineAvatar(10000002);const p=await h.service.calculate([d]);await h.service.save(1,p,false);
  const before=h.rows('cultivate_entries')[0];h.db.exec('UPDATE cultivate_items SET finished=1');const oldItems=h.rows('cultivate_items');
  const edit=h.Draft.decode(before.input_json);edit.entryId=before.id;edit.expectedInput=before.input_json;edit.skills[0].target=9;
  const changed=await h.service.calculate([edit]);const result=await h.service.save(1,changed,true);assert.equal(result.updated,1);assert.equal(h.rows('cultivate_entries')[0].id,before.id);
  for(const row of h.rows('cultivate_items')){const old=oldItems.find(i=>i.item_id===row.item_id);assert.equal(row.finished,old&&old.count===row.count?1:0);}
  const snapshot=h.snapshot();await assert.rejects(h.service.save(1,changed,true),/已变更/);assert.equal(h.snapshot(),snapshot);h.close();
});
test('mid-batch SQLite failure rolls back edits, materials and newly created project',async()=>{
  const h=harness();const d=await h.service.offlineAvatar(10000002);const p=await h.service.calculate([d]);const before=h.snapshot();
  h.state.failAfter=4;await assert.rejects(h.service.save(0,p,false),/disk failure/);assert.equal(h.snapshot(),before);assert.equal(h.state.rollbacks,1);
  h.state.failAfter=0;await h.service.save(1,p,false);const stable=h.snapshot();h.state.failAfter=h.state.inserts+2;
  d.target=80;d.targetPromote=6;await assert.rejects(h.service.save(1,await h.service.calculate([d]),true));assert.equal(h.snapshot(),stable);h.close();
});
test('legacy edit never invents missing progress or skill targets; cancel/preview perform zero writes',async()=>{
  const h=harness();h.db.exec("INSERT INTO cultivate_entries(project_id,avatar_id,name,icon,level,target_level,created_at) VALUES(1,10000002,'legacy','',20,90,1)");
  const e=new h.Editor();await e.edit((await h.repo.getEntries(1))[0]);assert.equal(e.drafts[0].promote,-1);assert.ok(e.drafts[0].skills.every(s=>s.current===0&&s.target===0));
  const before=h.snapshot();await e.calculate();assert.equal(e.preview.length,0);assert.match(e.message,/突破/);e.cancel();assert.equal(h.snapshot(),before);assert.equal(h.state.begins,0);h.close();
});
test('editor enforces preview, no repeat save, editable independent talents, and no write on back/cancel',async()=>{
  const h=harness();const e=new h.Editor();await e.begin([await h.service.offlineAvatar(10000002)],1);assert.equal(await e.save(),false);
  e.change(0,'target','8',1);assert.equal(e.drafts[0].skills[1].target,8);assert.equal(e.drafts[0].skills[0].target,10);
  await e.calculate();assert.equal(h.state.begins,0);assert.equal(await e.save(),true);const count=h.state.begins;assert.equal(await e.save(),false);assert.equal(h.state.begins,count);
  e.cancel();assert.equal(e.drafts.length,0);assert.equal(e.preview.length,0);h.close();
});
test('cancel and account switch discard late preparation and preview results',async()=>{
  const h=harness();const d=await h.service.offlineAvatar(10000002);const gate=defer();h.service.offlineAvatar=async()=>gate.promise;
  const e=new h.Editor();const work=e.offline('avatar',d.itemId);e.cancel();gate.resolve(d);await work;assert.equal(e.drafts.length,0);assert.equal(h.state.begins,0);
  await e.begin([d],1);const computeGate=defer();h.service.calculate=async()=>computeGate.promise;const computing=e.calculate();h.state.uid='200000002';computeGate.resolve([{draft:d,items:[]}]);await computing;
  assert.equal(e.preview.length,0);assert.equal(await e.save(),false);assert.equal(h.state.begins,0);h.close();
});
test('resync reads one paged promotion list for all drafts and retains per-copy goals in the original order', async () => {
  const h = harness(), editor = new h.Editor();
  const { SkillLevelService } = h.load('service/SkillLevelService');
  const roster = (await h.wiki.getAvatars()).filter(a => a.cultivationItems.length >= 6 &&
    SkillLevelService.referenceSkills(a.id).length === 3).slice(0, 21);
  assert.equal(roster.length, 21);
  const drafts = [];
  for (const role of roster) {
    const draft = await h.service.offlineAvatar(role.id);
    draft.skills[0].target = 7;
    drafts.push(draft);
  }
  const copy = h.Draft.copy(drafts[0]); copy.skills[0].target = 9; drafts.push(copy);
  const calls = { roster: 0, pages: [], detail: [] };
  h.state.fetchList = async () => {
    calls.roster++;
    return roster.map(role => ({ id: role.id, name: role.name, icon: role.icon, level: 50, element: 'Cryo' })).reverse();
  };
  h.calculator.requestCalculator = async (endpoint, body) => {
    if (body !== undefined) {
      const { page } = JSON.parse(body);
      calls.pages.push(page);
      return { list: roster.slice(20 * (page - 1), 20 * page).map(role => ({ id: role.id, promote_level: 3 })) };
    }
    const id = Number(endpoint.match(/avatar_id=(\d+)/)[1]);
    calls.detail.push(id);
    return { skill_list: SkillLevelService.referenceSkills(id).map((skill, i) =>
      ({ group_id: skill.groupId, level_current: 2 + i })).reverse() };
  };
  await editor.begin(drafts, 2);
  editor.showGroup(2);
  const version = editor.fieldVersion;
  await editor.sync(h.state.uid);
  assert.equal(calls.roster, 1); assert.deepEqual(calls.pages, [1, 2]);
  assert.equal(new Set(calls.detail).size, 21);
  assert.equal(calls.detail.length, 21);
  assert.deepEqual(Array.from(editor.drafts, d => d.avatarId), drafts.map(d => d.avatarId), editor.message);
  assert.deepEqual(Array.from(editor.drafts, d => d.skills[0].target), drafts.map(d => d.skills[0].target));
  assert.ok(editor.drafts.every(d => d.current === 50 && d.promote === 3 && d.skills[0].current === 2));
  assert.equal(editor.groupIndex, 2);
  editor.change(2, 'target', '12', -1, version); assert.equal(editor.drafts[2].target, 90);
  assert.equal(h.state.begins, 0);
  console.log('HOST_CULTIVATION_RESYNC', JSON.stringify({ drafts: drafts.length, roster: calls.roster,
    promotionPages: calls.pages.length, skillDetails: calls.detail.length }));
  h.close();
});

test('resync ignores unbound weapons, checks the owner of each copy and accepts exact progress for legacy inputs', async () => {
  const h = harness(), editor = new h.Editor();
  const weapon = await h.service.offlineWeapon(11501);
  await editor.begin([weapon], 1); assert.equal(editor.canResync(h.state.uid), false);
  let requests = 0;
  h.state.fetchList = async () => { requests++; return []; };
  await editor.sync(h.state.uid); assert.equal(requests, 0);
  weapon.avatarId = 10000002; weapon.sourceUid = h.state.uid;
  const other = h.Draft.copy(weapon); other.avatarId = 10000003;
  assert.throws(() => h.service.mergeCurrent(weapon, other), /装备/);
  const legacy = h.Draft.copy(weapon); legacy.promote = -1;
  assert.equal(h.service.mergeCurrent(legacy, weapon).promote, 0);
  const role = await h.service.offlineAvatar(10000002);
  const wrongGroup = h.Draft.copy(role); wrongGroup.skills[0].groupId += 10000;
  assert.throws(() => h.service.mergeCurrent(role, wrongGroup), /映射/);
  await editor.begin([role, weapon], 1);
  const before = JSON.stringify(editor.drafts);
  for (const records of [[{ id: role.avatarId, weapon: { id: 11101 } }],
    [{ id: role.avatarId, weapon: { id: 11501 } }, { id: role.avatarId, weapon: { id: 11501 } }]]) {
    h.state.fetchList = async () => records;
    h.calculator.requestCalculator = async () => { requests++; return {}; };
    await editor.sync(h.state.uid);
    assert.equal(requests, 0);
    assert.equal(JSON.stringify(editor.drafts), before);
  }
  h.close();
});

test('partial resync leaves all original drafts and saved plans untouched',async()=>{
  const h=harness();const a=await h.service.offlineAvatar(10000002),b=await h.service.offlineAvatar(10000003);a.sourceUid=h.state.uid;b.sourceUid=h.state.uid;
  const e=new h.Editor();await e.begin([a,b],1);const before=JSON.stringify(e.drafts);h.state.fetchList=async()=>[{id:a.avatarId}];h.service.fromCharacters=async()=>[a];
  await e.sync(h.state.uid);assert.equal(JSON.stringify(e.drafts),before);assert.match(e.message,/同步未应用/);assert.equal(h.state.begins,0);h.close();
});
test('snapshot bounds and nonzero group IDs reject invalid inputs before database writes',async()=>{
  const h=harness();const d=await h.service.offlineAvatar(10000002);d.name='x'.repeat(65536);
  assert.throws(()=>h.Draft.encode(d),/过大/);assert.throws(()=>h.Draft.decode('x'.repeat(65537)),/过大/);
  d.name='Ayaka';d.skills[0].groupId=0;assert.throws(()=>h.Draft.encode(d),/映射/);assert.equal(h.state.begins,0);h.close();
});
test('manual progress edits clear synced provenance while target-only edits retain it',async()=>{
  const h=harness();const d=await h.service.offlineAvatar(10000002);d.sourceUid=h.state.uid;d.sourceAt=12345;
  const e=new h.Editor();await e.begin([d],1);e.change(0,'target','80');assert.equal(e.drafts[0].sourceAt,12345);
  e.change(0,'current','5',0);assert.equal(e.drafts[0].sourceAt,0);assert.equal(e.drafts[0].skills[0].current,5);
  const weapon=await h.service.offlineWeapon(11101);assert.equal(weapon.targetPromote,4);
  weapon.current=70;weapon.promote=5;await assert.rejects(h.service.calculate([weapon]),/突破阶段/);h.close();
});
test('corrupt or future saved inputs cannot be silently reconstructed as a legacy plan',async()=>{
  const h=harness();h.db.exec(`INSERT INTO cultivate_entries(project_id,avatar_id,name,icon,level,target_level,created_at,input_json) VALUES(1,10000002,'future','',20,90,1,'{"version":99}')`);
  const e=new h.Editor();const before=h.snapshot();await e.edit((await h.repo.getEntries(1))[0]);assert.equal(e.drafts.length,0);
  assert.match(e.message,/版本|不完整/);assert.equal(h.snapshot(),before);assert.equal(h.state.begins,0);h.close();
});
test('merged material overflow rolls back before a partial result can commit',async()=>{
  const h=harness();const draft=await h.service.offlineAvatar(10000002);const before=h.snapshot();
  const material={id:202,name:'Mora',icon:'',num:Number.MAX_SAFE_INTEGER};
  await assert.rejects(h.service.save(1,[{draft,items:[material,{...material,num:1}]}],false),/安全范围/);
  assert.equal(h.snapshot(),before);h.close();
});
test('native short insert and delete returns are failures, never successful partial persistence',async()=>{
  for(const table of ['cultivate_projects','cultivate_entries','cultivate_items']){
    const h=harness();const prepared=await h.service.calculate([await h.service.offlineAvatar(10000002)]);const before=h.snapshot();
    h.state.shortTable=table;await assert.rejects(h.service.save(0,prepared,false),/写入未完成/);assert.equal(h.snapshot(),before);assert.equal(h.state.rollbacks,1);h.close();
  }
  const h=harness();const prepared=await h.service.calculate([await h.service.offlineAvatar(10000002)]);await h.service.save(1,prepared,false);
  const before=h.snapshot();h.state.shortDelete=true;await assert.rejects(h.service.save(1,prepared,true),/旧材料更新未完成/);assert.equal(h.snapshot(),before);h.close();
});

test('saved-plan filters match applicable Windows groups with same-kind OR and cross-kind AND', async () => {
  const h = harness();
  const { CultivationFilterKind: Kind, CultivationFilterToken: Token } = h.load('model/CultivationFilterToken');
  const { CultivationViewModel } = h.load('viewmodel/CultivationViewModel');
  const avatars = await h.wiki.getAvatars();
  const weapons = await h.wiki.getWeapons();
  const ids = [10000002, 10000089, 10000046, 10000048, 10000062, 11501, 11401, 13501];
  const insert = h.db.prepare(`INSERT INTO cultivate_entries
    (project_id,avatar_id,name,icon,level,target_level,created_at) VALUES (1,?,?,'',1,90,1)`);
  for (const id of ids) {
    const metadata = [...avatars, ...weapons].find(item => item.id === id);
    assert.ok(metadata, 'the filter fixture must use real bundled metadata for ' + id);
    insert.run(id, metadata.name);
  }
  const model = new CultivationViewModel();
  await model.loadPlan();
  assert.equal(model.planEntries.length, ids.length);
  const snapshot = h.snapshot();
  const filter = conditions => Array.from(model.filteredEntries(
    conditions.map(([kind, value]) => new Token(kind, value))), entry => entry.avatarId).sort((a, b) => a - b);
  const equalIds = (conditions, expected) => assert.deepEqual(filter(conditions), expected.slice().sort((a, b) => a - b));

  equalIds([], ids);
  equalIds([[Kind.Element, '火']], [10000046, 10000048]);
  equalIds([[Kind.Element, '冰'], [Kind.Element, '火']], [10000002, 10000046, 10000048, 10000062]);
  equalIds([[Kind.Element, '冰'], [Kind.Weapon, '1']], [10000002, 11501, 11401]);
  equalIds([[Kind.Element, '火'], [Kind.Weapon, '13'], [Kind.Weapon, '10'], [Kind.Quality, '5']],
    [10000046, 13501]);
  equalIds([[Kind.Target, '1'], [Kind.Element, '火'], [Kind.Quality, '5']], [10000046]);
  equalIds([[Kind.Target, '2'], [Kind.Element, '火']], [11501, 11401, 13501]);
  equalIds([[Kind.Target, '1'], [Kind.Target, '2']], ids);
  equalIds([[Kind.Name, '神里'], [Kind.Name, '胡桃']], [10000002, 10000046]);
  equalIds([[Kind.Name, '神里'], [Kind.Name, '胡桃'], [Kind.Element, '火']], [10000046]);
  equalIds([[Kind.Quality, '5']], [10000002, 10000089, 10000046, 11501, 13501]);
  equalIds([[Kind.Quality, '105']], [10000062]);
  equalIds([[Kind.Quality, '5'], [Kind.Quality, '105']],
    [10000002, 10000089, 10000046, 10000062, 11501, 13501]);

  equalIds([[Kind.Element, '未知元素']], []);
  equalIds([[Kind.Element, '未知元素'], [Kind.Weapon, '1']], [10000002, 10000089, 11501, 11401]);
  assert.equal(h.snapshot(), snapshot, 'filtering never changes the plan or its stored selection');
  assert.equal(model.currentProjectId, 1);
  h.close();
});

test('the cultivation suggestion vocabulary is bounded, localized, typed and independent of the project list', () => {
  const h = harness();
  const { CultivationFilterKind: Kind, CultivationFilterToken: Token } = h.load('model/CultivationFilterToken');
  const { CultivationFilterIndex: Index } = h.load('service/CultivationFilterIndex');
  let lookups = 0;
  const index = new Index(token => { lookups++; return token.value === '火' ? '炎' : ''; });
  const size = [Kind.Target, Kind.Element, Kind.Quality, Kind.Weapon]
    .reduce((count, kind) => count + Token.options(kind).length, 0);
  assert.equal(lookups, size);
  const selected = [new Token(Kind.Element, '冰'), new Token(Kind.Name, '火')];
  for (const [query, group, code] of [
    ['火', Kind.Element, '火'], ['炎', Kind.Element, '火'], [' PYro ', Kind.Element, '火'],
    ['武器', Kind.Target, '2'], ['character', Kind.Target, '1'], ['角色', Kind.Target, '1'],
    ['单手剑', Kind.Weapon, '1'], ['sword', Kind.Weapon, '1'], ['claymore', Kind.Weapon, '11'],
    ['长柄武器', Kind.Weapon, '13'], ['弓', Kind.Weapon, '12'], ['催化', undefined, undefined],
    ['五星', Kind.Quality, '5'], ['5-star', Kind.Quality, '5'], ['限定五星', Kind.Quality, '105'],
  ]) {
    const hits = index.suggest(query, selected);
    assert.deepEqual([hits[0]?.kind, hits[0]?.value], [group, code], query);
    assert.equal(new Set(hits.map(token => token.key())).size, hits.length);
  }
  assert.equal(index.suggest('Cryo', selected).length, 0);
  assert.equal(index.suggest('  ', selected).length, 0);
  assert.equal(index.suggest('火', Array(5).fill(selected[0])).length, 0);
  for (let i = 0; i < 1024; i++) assert.ok(index.suggest('e', selected).length <= 8);
  assert.equal(lookups, size, 'all localized terms are resolved once per vocabulary');
  assert.equal(h.state.open, 0); h.close();
});

test('suggestion taps replace the draft slot, ordinary submit keeps a name, and stale or composing input is ignored', () => {
  const h = harness();
  const { CultivationFilterKind, CultivationFilterToken } = h.load('model/CultivationFilterToken');
  const { CultivationFilterIndex } = h.load('service/CultivationFilterIndex');
  const source = fs.readFileSync(path.join(root, 'pages/CultivationPage.ets'), 'utf8').replaceAll('\r\n', '\n');
  const methods = ['refreshPlanVocabulary', 'changeSearch', 'onPlanFilterChanged', 'chooseSuggestion', 'hasPlanToken',
    'effectivePlanTokens', 'commitPlanSearch'].map(name => {
    const start = source.indexOf('  private ' + name + '('); assert.ok(start > 0, name);
    return source.slice(start, source.indexOf('\n  }', start) + 4);
  });
  const compiled = ts.transpileModule('export class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
  });
  assert.equal(compiled.diagnostics.length, 0);
  const exports = {};
  vm.runInNewContext(compiled.outputText, { exports, CultivationFilterKind, CultivationFilterToken, CultivationFilterIndex });
  let search = '', tokens = [], renders = 0, translated = '炎';
  const page = Object.assign(new exports.Page(), {
    attached: true, foreground: true, routeVisible: true,
    replacePlanRows() { renders++; },
    planTokenLabel(token) { return { id: token.value }; },
    getUIContext: () => ({ getHostContext: () => ({ resourceManager: { getStringSync: id => id === '火' ? translated : '' } }) }),
  });
  Object.defineProperties(page, {
    planTokens: { get: () => tokens, set: next => { tokens = next; page.onPlanFilterChanged(); } },
    planSearch: { get: () => search, set: next => { search = next; page.onPlanFilterChanged(); } },
  });
  page.refreshPlanVocabulary();
  page.changeSearch(true, '火', { value: 'huo' });
  page.commitPlanSearch('火'); assert.equal(tokens.length, 0); assert.equal(renders, 0);
  page.changeSearch(true, '火');
  const stale = page.planSuggestions[0];
  assert.equal(page.effectivePlanTokens()[0].kind, CultivationFilterKind.Name);
  page.commitPlanSearch('火');
  assert.equal(tokens[0].kind, CultivationFilterKind.Name);
  page.changeSearch(true, '炎'); assert.equal(page.planSuggestions.length, 1);
  translated = 'Feuer'; page.refreshPlanVocabulary();
  assert.equal(page.planSuggestions.length, 0);
  page.changeSearch(true, 'Feuer'); page.chooseSuggestion(stale);
  assert.equal(tokens.length, 1, 'old locale callbacks do not use a new candidate list');
  page.chooseSuggestion(page.planSuggestions[0]);
  assert.equal(tokens[1].kind, CultivationFilterKind.Element); assert.equal(tokens[1].value, '火');
  page.refreshPlanVocabulary(); assert.equal(tokens[1].value, '火');
  page.commitPlanSearch('Ayaka'); page.commitPlanSearch('Hu Tao');
  page.changeSearch(true, '单手剑');
  assert.equal(page.effectivePlanTokens().length, 5);
  const before = renders, pick = page.planSuggestions[0];
  page.chooseSuggestion(pick); page.chooseSuggestion(pick);
  assert.equal(renders, before + 1, 'replace the draft with one pass through the actual goals');
  assert.equal(tokens.length, 5); assert.equal(tokens[4].kind, CultivationFilterKind.Weapon);
  assert.equal(tokens[4].value, '1'); assert.equal(search, '');
  assert.equal(page.planSuggestions.length, 0);
  assert.match(source, /ForEach\(this\.planSuggestions/);
  assert.match(source, /private localeChanged\(\)[\s\S]*?this\.refreshPlanVocabulary\(\)/);
  h.close();
});

test('cultivation page counts the search draft toward five tokens and supports remove, commit and clear', () => {
  const h = harness();
  const { CultivationFilterKind: Kind, CultivationFilterToken: Token } = h.load('model/CultivationFilterToken');
  const source = fs.readFileSync(path.join(root, 'pages/CultivationPage.ets'), 'utf8').replaceAll('\r\n', '\n');
  const from = source.indexOf('  private filteredPlanEntries()');
  const to = source.indexOf('  @Builder\n  planTokenMenu(', from);
  assert.ok(from >= 0 && to > from);
  const code = ts.transpileModule('class FilterPage {\n' + source.slice(from, to) +
    '\n}\nmodule.exports = FilterPage;', {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
    reportDiagnostics: true,
  });
  assert.equal(code.diagnostics.length, 0);
  const module = { exports: {} };
  vm.runInNewContext(code.outputText, { module, CultivationFilterKind: Kind, CultivationFilterToken: Token });
  const page = new module.exports();
  const selectedTarget = { selected: true };
  const plan = { id: 1 };
  page.vm = { currentProjectId: 1, planEntries: [plan], targets: [selectedTarget],
    filteredEntries: tokens => tokens.length === 0 ? [plan] : tokens };
  page.planSearch = '';
  page.planTokens = [];
  assert.equal(page.filteredPlanEntries()[0], plan);

  const choices = [[Kind.Element, '火'], [Kind.Element, '冰'], [Kind.Weapon, '1'], [Kind.Quality, '5']];
  for (const [kind, value] of choices) page.setPlanToken(new Token(kind, value), true);
  assert.equal(page.planTokens.length, 4);
  page.planSearch = '  胡桃  ';
  assert.equal(page.effectivePlanTokens().length, 5, 'an unsubmitted search is the fifth condition');
  assert.equal(page.filteredPlanEntries()[4].value, '胡桃');
  page.setPlanToken(new Token(Kind.Target, '1'), true);
  assert.equal(page.planTokens.length, 4, 'a menu callback cannot add a sixth effective condition');
  page.commitPlanSearch(page.planSearch);
  assert.equal(page.planSearch, '');
  assert.equal(page.planTokens.length, 5);
  page.setPlanToken(new Token(Kind.Target, '1'), true);
  assert.equal(page.planTokens.length, 5);
  page.setPlanToken(new Token(Kind.Element, '火'), false);
  assert.equal(page.planTokens.length, 4);
  page.setPlanToken(new Token(Kind.Target, '1'), true);
  assert.equal(page.planTokens.length, 5, 'removing a chip frees a slot');

  page.clearPlanFilters();
  assert.equal(page.planSearch, '');
  assert.equal(page.planTokens.length, 0);
  page.planSearch = 'Ayaka';
  page.commitPlanSearch(page.planSearch);
  page.planSearch = ' ayaka ';
  page.commitPlanSearch(page.planSearch);
  assert.equal(page.planTokens.length, 1, 'repeated names share one condition');
  assert.equal(page.planSearch, '');
  page.planSearch = 'Hu Tao';
  page.setPlanToken(new Token(Kind.Quality, '5'), true);
  assert.equal(page.planSearch, 'Hu Tao', 'choosing another group preserves the search draft');
  assert.equal(page.effectivePlanTokens().length, 3);
  page.clearPlanFilters();
  assert.equal(page.filteredPlanEntries()[0], plan);
  assert.equal(page.vm.currentProjectId, 1);
  assert.equal(page.vm.targets[0], selectedTarget);
  assert.equal(selectedTarget.selected, true, 'filter controls preserve the selected cultivation targets');
  assert.match(source, /\.onSubmit\(\(value: string\): void => this\.commitPlanSearch\(value\)\)/);
  assert.match(source, /\.onChange\(\(selected: boolean\): void => this\.setPlanToken\(new CultivationFilterToken\(kind, value\), selected\)\)/);
  h.close();
});

test('cultivation and wiki routes keep local plans accessible and prepare editable drafts before save',()=>{
  const read=name=>fs.readFileSync(path.join(root,'pages',name+'.ets'),'utf8');
  // character-page-actions.cjs executes the current, selected, all and weapon-only menu and button actions.
  const cultivation=read('CultivationPage');assert.match(cultivation,/this.draftVm.edit\(entry\)/);assert.match(cultivation,/Number\(area.width\)|newValue.width/);assert.match(cultivation,/>= 840/);assert.doesNotMatch(cultivation.slice(cultivation.indexOf('  build()')),/this.loginGuide\(/);
  for(const page of ['WikiAvatarPage','WikiWeaponPage']){assert.match(read(page),/CultivationDraftEditor/);assert.doesNotMatch(read(page),/await CultivationRepo.createProject/);}
  const editor=fs.readFileSync(path.join(root,'components/CultivationDraftEditor.ets'),'utf8');assert.match(editor,/app\.string\.cultivate_resync/);
  const inventory = JSON.parse(fs.readFileSync(path.resolve(root,'../resources/base/element/inventory_labels.json'),'utf8'));
  assert.equal(inventory.string.find(label=>label.name==='cultivate_resync').value,'重新同步当前进度（保留目标）');
  assert.match(editor,/\.height\(44\)/);assert.match(editor,/text: this.fieldText/);
});
