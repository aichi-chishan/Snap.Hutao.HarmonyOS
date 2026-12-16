// Execute production DB migrations, snapshot validation, UIIF codec and backup service
// against real SQLite. Only vault/preferences/session/native SDK boundaries are doubled.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { DatabaseSync } = require('node:sqlite');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const clone = value => JSON.parse(JSON.stringify(value));
const uid = '100000001';
const weapon = '{"itemId":11501,"guid":18446744073709551615,"equip":{"weapon":{"level":90,"promoteLevel":6,"affixMap":{"111501":4}},"isLocked":true},"extension":18446744073709551614}';
const material = '{"itemId":104003,"material":{"count":12},"unknown":{"exact":18446744073709551613}}';
const cultivationInput = ' \r\n{"version":99,"sourceUid":"100000001","unknown":18446744073709551615,"label":"养成🌱"}\n ';
const document = '{"info":{"uiif_version":"v1.0","uid":"100000001","export_app":"fixture"},"list":[],"extension":18446744073709551612}';
const legacy = { app:'snaphutao-harmonyos-backup', version:1, users:[], gacha:[], achievements:[], prefs:{
  themeMode:'system', refreshInterval:30, autoRefresh:true, ambientStrength:0.25, dailyBgEnabled:true,
  bgImageType:'none', bgFolderPath:'', geetestUrl:'', currentUid:''
}};
class Predicates {
  constructor(table) { this.table = table; this.conditions=[]; this.args=[]; this.order=''; this.limit=''; }
  equalTo(name,value){ this.conditions.push(name+'=?');this.args.push(value);return this; }
  and(){ return this; }
  orderByAsc(name){ this.order=' ORDER BY '+name;return this; }
  orderByDesc(name){ this.order=' ORDER BY '+name+' DESC';return this; }
  limitAs(size){ this.limit=' LIMIT '+size;return this; }
}

function harness() {
  const db = new DatabaseSync(':memory:');
  db.exec('PRAGMA foreign_keys=ON');
  const state = { boundStatements:0,maxBound:0,directWishes:0,writes:0, begins:0, commits:0, rollbacks:0, resultSets:0, closedSets:0, vaultWrites:0, preferenceWrites:0, journalWrites:0,
    failSql:'', failInsert:'', failDelete:'', failVersion:0, failCommit:false,
    failPrefs:false, failVault:false, journal:'', prefs:{'theme.mode':'dark'}, vault:{}, reloads:0, storage:new Map(), tablesWritten:new Set() };
  function resultSet(sql, parameters=[]) {
    const stmt = db.prepare(sql), rows = stmt.all(...parameters), names = stmt.columns().map(column => column.name);
    let index = -1, closed = false;
    state.resultSets++;
    return { columnNames:names, getColumnIndex:key=>names.indexOf(key), goToNextRow:()=>++index < rows.length,
      goToFirstRow:()=>{ index=0; return rows.length>0; },
      getValue:i=>rows[index][names[i]], getLong:i=>Number(rows[index][names[i]]),
      getString:i=>String(rows[index][names[i]]),
      close(){ assert.equal(closed,false); closed=true; state.closedSets++; } };
  }
  const store = {
    get version() { return db.prepare('PRAGMA user_version').get().user_version; },
    set version(value) { db.exec('PRAGMA user_version='+Number(value)); if(state.failVersion===value)throw Error('injected version failure'); },
    async executeSql(sql) { if(state.failSql&&sql.includes(state.failSql))throw Error('injected SQL failure'); db.exec(sql); },
    async close() {},
    beginTransaction() { state.begins++; db.exec('BEGIN'); },
    commit() { if(state.failCommit)throw Error('injected commit failure'); db.exec('COMMIT'); state.commits++; },
    rollBack() { db.exec('ROLLBACK'); state.rollbacks++; },
    async querySql(sql, parameters) { return resultSet(sql,parameters); },
    async query(pred) { return store.querySync(pred); },
    querySync(pred) {
      const where=pred.conditions.length?' WHERE '+pred.conditions.join(' AND '):'';
      return resultSet('SELECT * FROM '+pred.table+where+pred.order+pred.limit,pred.args);
    },
    insertSync(table,row) {
      assert.equal(table,'achievement_entries');
      const keys=Object.keys(row);
      return Number(db.prepare('INSERT INTO '+table+' ('+keys.join(',')+') VALUES ('+keys.map(()=>'?').join(',')+')')
        .run(...Object.values(row)).lastInsertRowid);
    },
    async createTransaction() {
      store.beginTransaction();
      return { querySql:async sql=>resultSet(sql),
        delete:async pred=>{ state.writes++; state.tablesWritten.add(pred.table); if(pred.table===state.failDelete)throw Error('injected delete failure'); return db.prepare('DELETE FROM '+pred.table).run().changes; },
        execute:async(sql,args)=>{
          assert.match(sql,/^INSERT OR ABORT INTO [a-z_]+ \([a-z_,]+\) VALUES [(),?]+$/);
          assert.ok(args.length>0&&args.length<=900);assert.equal((sql.match(/\?/g)??[]).length,args.length);
          state.boundStatements++;state.maxBound=Math.max(state.maxBound,args.length);state.writes++;
          if(state.failBatch)throw Error('injected SQL failure');
          if(state.skipBatch)return -1;
          return Number(db.prepare(sql).run(...args).lastInsertRowid);
        },
        insert:async(table,row)=>{ if(table==='gacha_items')state.directWishes++; state.writes++; if(table===state.failInsert)throw Error('injected insert failure');
          const names=Object.keys(row); return Number(db.prepare(`INSERT INTO ${table} (${names}) VALUES (${names.map(()=>'?')})`).run(...Object.values(row)).lastInsertRowid); },
        commit:async()=>store.commit(), rollback:async()=>store.rollBack() };
    }
  };
  const mocks = {
    '@kit.ArkData':{ relationalStore:{ getRdbStore:async()=>store, SecurityLevel:{S1:1}, TransactionType:{IMMEDIATE:1}, RdbPredicates:Predicates } },
    Logger:{ info(){}, warn(){} },
    TokenVault:{ loadCookie:async(id,strict=false)=>{
      if(state.onVaultRead)state.onVaultRead(id,strict);
      return state.vault[id]??'';
    }, saveCookie:async(id,cookie)=>{ state.vaultWrites++; if(state.failVault)throw Error('injected vault failure'); state.vault[id]=cookie; }, removeCookie:async id=>{ delete state.vault[id]; } },
    PreferencesStore:{ KEY_CURRENT_USER_ID:'app.current_user_id', KEY_CURRENT_UID:'app.current_uid', exportPortable:()=>clone(state.prefs),
      getBackupJournal:()=>state.journal, saveBackupJournal:async text=>{ state.journalWrites++; state.journal=text; },
      replacePortable:async value=>{ state.preferenceWrites++; state.prefs=clone(value); if(state.failPrefs){ state.failPrefs=false; throw Error('injected preferences failure'); } }, getRefreshIntervalMinutes:()=>30,
      getReduceMotionEnabled:()=>state.prefs['app.reduce_motion']===true,
      getBackgroundImageType:()=>state.prefs['app.bg_image_type']??'local',
      getBackgroundFolderPath:()=>state.prefs['app.bg_folder_path']??'',
      getHomeActCalendar:()=>state.prefs['home.act_calendar_presented']??true,
      getHomeActPreview:()=>state.prefs['home.act_preview_enabled']??false },
    UiSurface:{ publish(){
      state.storage.set('materialMode',state.prefs['app.material.mode']??0);
      state.storage.set('materialLevel',state.prefs['app.material.level']??-1);
    } },
    Motion:{ setReducedMotion:enabled=>state.storage.set('reduceMotion',enabled) },
    AppLocaleService:{ applyCurrentPreference(){
      state.storage.set('appliedLocale',state.prefs['app.help_locale']??'system');
      state.storage.set('helpLocaleVersion',(state.storage.get('helpLocaleVersion')??0)+1);
      return true;
    } },
    BackgroundMediaService:{ changed(){ state.storage.set('backgroundMediaVersion',(state.storage.get('backgroundMediaVersion')??0)+1); } },
    DailyNoteService:{ getInstance:()=>({ isTimerRunning:()=>true, stopAutoRefresh(){}, startAutoRefresh(){} }) },
    UserService:{ getInstance:()=>({ beginLocalSessionReplacement:async()=>{if(state.onBegin)await state.onBegin();return 1;},
      cancelLocalSessionReplacement(){}, reloadLocalSession:async()=>{state.reloads++;if(state.onReload)await state.onReload();} }) }
  };
  const cache = new Map();
  function load(relative) {
    const filename = path.resolve(root, relative.endsWith('.ets')?relative:relative+'.ets');
    if(cache.has(filename))return cache.get(filename);
    const compiled=ts.transpileModule(fs.readFileSync(filename,'utf8'), {fileName:filename.replace(/\.ets$/,'.ts'),
      compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}, reportDiagnostics:true });
    assert.equal(compiled.diagnostics.length,0,filename);
    const module={exports:{}}; cache.set(filename,module.exports);
    const requireLocal=id=>{ if(mocks[id])return mocks[id]; const key=path.basename(id); if(mocks[key])return {[key]:mocks[key]};
      assert.ok(id.startsWith('.'),'unexpected dependency '+id); return load(path.resolve(path.dirname(filename),id)); };
    vm.runInNewContext(`(function(require,module,exports){${compiled.outputText}\n})`,{
      AppStorage:{get:key=>state.storage.get(key),setOrCreate:(key,value)=>state.storage.set(key,value)}
    })(requireLocal,module,module.exports);
    return module.exports;
  }
  const helper=load('data/db/RelationalStoreHelper').RelationalStoreHelper;
  const service=load('service/BackupService').BackupService.getInstance();
  const validator=load('model/BackupSnapshot').BackupSnapshotValidator;
  const converter=load('model/LegacyBackup').LegacyBackup;
  async function init() { await helper.init({}); state.writes=0; }
  function seed() {
    db.exec(`INSERT INTO user_accounts(id,mid,is_selected,created_at) VALUES(1,'fixture',1,1);
      INSERT INTO user_game_roles(id,user_id,game_uid,region,is_default) VALUES(1,1,'${uid}','cn_gf01',1);
      INSERT INTO cultivate_projects(id,name,created_at) VALUES(1,'keep cultivation',1);
      INSERT INTO cultivate_entries(id,project_id,avatar_id,name,level,target_level,created_at) VALUES(1,1,10000046,'keep draft',20,90,1);
      INSERT INTO cultivate_items(id,entry_id,item_id,name,count,finished) VALUES(1,1,104003,'keep materials',12,1);
      INSERT INTO cultivate_inventory(project_id,item_id,count) VALUES(1,104003,5);
      INSERT INTO challenge_records(kind,uid,region,schedule_id,raw_json,record_time) VALUES('abyss','${uid}','cn_gf01',7,'keep history',1);`);
    db.prepare('UPDATE cultivate_entries SET input_json=? WHERE id=1').run(cultivationInput);
    const archive=db.prepare('INSERT INTO backpack_archives(id,name,uid,is_selected,created_at,updated_at,source,document_json) VALUES(?,?,?,?,?,?,?,?)');
    archive.run(1,'keep backpack',uid,1,1,2,'fixture',document);
    archive.run(2,'another UID','700000002',0,1,2,'manual','{"info":{"uiif_version":"v1.0"},"list":[]}');
    const item=db.prepare('INSERT INTO backpack_items(archive_id,instance_id,item_id,kind,category,raw_json) VALUES(?,?,?,?,?,?)');
    item.run(1,'guid:18446744073709551615',11501,'weapon',0,weapon);
    item.run(1,'local:2',104003,'material',4,material);
    item.run(2,'local:1',361101,'furniture',8,'{"itemId":361101,"furniture":{"count":2}}');
    state.vault={1:'fixture-cookie'};
    state.prefs={'app.current_user_id':1,'app.current_uid':uid,'theme.mode':'dark'};
  }
  const rows=name=>clone(db.prepare('SELECT * FROM '+name).all());
  const backpack=()=>({archives:rows('backpack_archives'),items:rows('backpack_items')});
  const all=()=>Object.fromEntries(validator.TABLES.concat('backup_recovery').map(name=>[name,rows(name)]));
  const close=()=>{ assert.equal(state.resultSets,state.closedSets,'every result set must close'); db.close(); };
  return {db,state,store,helper,service,validator,converter,init,seed,rows,backpack,all,close,load};
}
const table=(snapshot,name)=>snapshot.tables.find(value=>value.name===name);

test('form role projection uses one parameterized SQLite query and excludes unrelated, orphan and overseas roles',async()=>{
  const h=harness();await h.init();h.seed();
  try{
    const repo=h.load('data/repo/UserRepo').UserRepo;
    h.db.exec(`INSERT INTO user_accounts(id,is_oversea) VALUES(2,0),(3,1),(4,0);
      INSERT INTO user_game_roles(user_id,game_uid,region,nickname,is_default) VALUES
        (1,'500000001','cn_qd01','second',0),(2,'100000001','cn_gf01','other owner',1),
        (3,'100000003','cn_gf01','foreign account',1),(4,'100000004','cn_gf01','not requested',1),
        (5,'100000005','cn_gf01','missing account',1);`);
    const before=h.state.resultSets;
    assert.equal((await repo.getCardRoles([0,-1,NaN,1.5])).length,0);assert.equal(h.state.resultSets,before);
    const roles=await repo.getCardRoles([1,1,2,3,5]);
    assert.equal(h.state.resultSets,before+1);
    assert.deepEqual(Array.from(roles,r=>[r.userId,r.gameUid,r.region,r.nickname,r.isDefault]).sort(),[
      [1,'100000001','cn_gf01','',true],[1,'500000001','cn_qd01','second',false],[2,'100000001','cn_gf01','other owner',true]]);
  }finally{h.close();}
});

test('one owner-role snapshot replaces per-account queries and closes before vault access',async()=>{
  const h=harness();await h.init();
  try{
    const repo=h.load('data/repo/UserRepo').UserRepo;
    const insert=h.db.prepare('INSERT INTO user_accounts(id,aid,is_selected,created_at,display_nickname) VALUES(?,?,?,?,?)');
    const role=h.db.prepare('INSERT INTO user_game_roles(user_id,game_uid,region,nickname,level,is_default,is_chosen) VALUES(?,?,?,?,?,?,?)');
    for(let id=1;id<=128;id++){
      insert.run(id,String(id),id===42?1:0,Math.floor(id/2),id===8?null:'account '+id);
      if(id===8)continue;
      role.run(id,'100000001','cn_gf01','role '+id,60,0,1);
      role.run(id,'500000002','cn_qd01','default '+id,48,1,0);
    }
    role.run(501,'100000002','cn_gf01','orphan',1,1,1);
    const calls=[],vault=[];
    const query=h.store.querySql;
    h.store.querySql=async(sql,args)=>{
      assert.doesNotMatch(sql,/token|cookie|u\.\*|r\.\*/i);
      const rs=await query(sql,args),get=rs.getColumnIndex;
      const call={args:[...args],lookups:0};calls.push(call);
      rs.getColumnIndex=name=>{call.lookups++;return get(name);};
      return rs;
    };
    h.state.onVaultRead=(id,strict)=>{
      assert.equal(h.state.resultSets,h.state.closedSets,'no open cursor while accessing the vault');
      vault.push([id,strict]);
    };
    const all=await repo.getAllUsers();
    assert.equal(all.length,128);assert.equal(vault.length,128);assert.equal(new Set(vault.map(p=>p[0])).size,128);
    assert.deepEqual(calls,[{args:[],lookups:15}]);
    assert.deepEqual(Array.from(all,user=>user.id),Array.from({length:128},(_,i)=>128-i));
    assert.equal(all.find(u=>u.id===8).roles.length,0);assert.equal(all.find(u=>u.id===8).displayName,'');
    assert.equal(all.find(u=>u.isSelected).id,42);
    for(const user of all.filter(u=>u.id!==8)){
      assert.equal(user.roles.length,2);
      assert.deepEqual(Array.from(user.roles,r=>[r.userId,r.gameUid,r.nickname,r.isDefault,r.isChosen]),[
        [user.id,'500000002','default '+user.id,true,false],[user.id,'100000001','role '+user.id,false,true]]);
    }
    const current=await repo.getUserById(42,true);
    assert.equal(current.roles[0].nickname,'default 42');assert.deepEqual(calls.at(-1),{args:[42],lookups:15});
    assert.deepEqual(vault.at(-1),[42,true]);
    assert.equal(await repo.getUserById(501),undefined);assert.equal(vault.length,129);
    for(const id of [0,-1,NaN,3.1,Infinity])assert.equal(await repo.getUserById(id),undefined);
    assert.equal(calls.length,3);
    h.store.querySql=async(sql,args)=>{const rs=await query(sql,args);rs.getLong=()=>{throw Error('unreadable');};return rs;};
    await assert.rejects(repo.getAllUsers(),/读取本地账号和角色失败/);assert.equal(vault.length,129);
    assert.equal(h.state.resultSets,h.state.closedSets);
  }finally{h.close();}
});

test('tracked-note projection reads 100 roles in one query, preserving distinct owners, empty and newest caches',async()=>{
  const h=harness();await h.init();
  try{
    const owner=h.db.prepare('INSERT INTO user_accounts(id,is_oversea,created_at) VALUES(?,?,?)');
    const role=h.db.prepare('INSERT INTO user_game_roles(user_id,game_uid,region,nickname,is_default,level) VALUES(?,?,?,?,?,?)');
    const note=h.db.prepare('INSERT INTO daily_notes(user_id,uid,refresh_time,raw_json) VALUES(?,?,?,?)');
    const uid='100000001';
    for(let id=1;id<=101;id++){
      owner.run(id,id===101?1:0,id);
      role.run(id,uid,'cn_gf01','owner '+id,1,60);
      if(id!==4)note.run(id,uid,100,JSON.stringify({current_resin:id,max_resin:200}));
    }
    role.run(100,'500000001','cn_qd01','other',0,40);
    role.run(102,'500000002','cn_qd01','orphan',0,40);
    note.run(1,uid,101,'{"current_resin":11,"max_resin":200}');
    note.run(1,uid,101,'{"current_resin":12,"max_resin":200}');
    note.run(1,uid,99,'{"current_resin":13,"max_resin":200}');
    const repo=h.load('data/repo/DailyNoteRepo').DailyNoteRepo;
    const base=h.state.resultSets;
    let returned=0,indices=0,rawReads=0,legacyReads=0;
    const query=h.store.querySql;h.store.querySql=async(sql,args)=>{
      assert.doesNotMatch(sql,/cookie|token|u\.\*|\bu\.(?:mid|aid|avatar)\b/i);
      const rs=await query(sql,args);
      const next=rs.goToNextRow,index=rs.getColumnIndex,str=rs.getString;
      rs.goToNextRow=()=>{if(!next())return false;returned++;return true;};
      rs.getColumnIndex=name=>{indices++;return index(name);};
      rs.getString=i=>{
        const name=rs.columnNames[i];
        if(name==='raw_json')rawReads++;
        if(['archon_json','transformer_json','expeditions_json'].includes(name))legacyReads++;
        return str(i);
      };
      return rs;
    };
    const rows=await repo.listTracked((id,key,region)=>id!==3&&key&&(region==='cn_gf01'||region==='cn_qd01'));
    assert.equal(h.state.resultSets,base+1);assert.equal(rows.length,100);
    assert.equal(rows[0].nickname,'owner 100');assert.equal(rows[1].nickname,'other');assert.equal(rows[1].level,40);
    assert.ok(!rows.some(row=>row.userId>100||row.userId===3));
    assert.equal(rows.find(row=>row.userId===4).record,undefined);
    assert.equal(rows.find(row=>row.userId===1).record.note.currentResin,12);
    assert.equal(rows.find(row=>row.userId===2).record.note.currentResin,2);
    assert.equal(returned,101,'the query returns one row per role before tracking preferences');
    assert.equal(indices,11,'resolve projection indices once for the whole result set');
    assert.equal(rawReads,98,'skip untracked, missing and obsolete snapshots');
    assert.equal(legacyReads,0,'a complete snapshot skips all three legacy JSON columns');
    await assert.rejects(repo.listTracked(()=>{throw Error('preference unavailable');}),/unavailable/);
    assert.equal(h.state.resultSets,h.state.closedSets);
  }finally{h.close();}
});

function strictModelTypes() {
  const virtualRoot='/backup-model-types', files=new Map();
  for(const name of ['BackupSnapshot','LegacyBackup','CharacterArchive','BackpackData','BackpackScore','ReliquaryAffixReference','UIIFCodec','InterchangeJson']) {
    files.set(`${virtualRoot}/${name}.ts`,fs.readFileSync(path.join(root,'model',name+'.ets'),'utf8'));
  }
  const options={strict:true,noEmit:true,target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,skipLibCheck:true};
  const host=ts.createCompilerHost(options), original={fileExists:host.fileExists,readFile:host.readFile,getSourceFile:host.getSourceFile,directoryExists:host.directoryExists};
  host.fileExists=file=>files.has(file)||original.fileExists(file);
  host.readFile=file=>files.get(file)??original.readFile(file);
  host.getSourceFile=(file,version,...rest)=>files.has(file)?ts.createSourceFile(file,files.get(file),version,true):original.getSourceFile(file,version,...rest);
  host.directoryExists=directory=>[...files.keys()].some(file=>file.startsWith(directory+'/'))||original.directoryExists(directory);
  const diagnostics=ts.getPreEmitDiagnostics(ts.createProgram([...files.keys()],options,host));
  assert.equal(diagnostics.length,0,diagnostics.map(value=>ts.flattenDiagnosticMessageText(value.messageText,'\n')).join('\n'));
}

(async()=>{
  await test('fresh production migration creates v12 tables and indexes and a real foreign key without orphans',async()=>{
    const h=harness(); await h.init(); assert.equal(h.store.version,12);
    const input=h.db.prepare('PRAGMA table_info(cultivate_entries)').all().find(column=>column.name==='input_json');
    assert.equal(input.type,'TEXT'); assert.equal(input.notnull,1); assert.equal(input.dflt_value,"''");
    const offset=h.db.prepare('PRAGMA table_info(cultivate_projects)').all().find(column=>column.name==='server_timezone_offset');
    assert.equal(offset.type,'INTEGER'); assert.equal(offset.notnull,1); assert.equal(offset.dflt_value,'8');
    assert.equal(h.db.prepare('PRAGMA foreign_key_list(backpack_items)').all()[0].table,'backpack_archives');
    assert.throws(()=>h.db.exec(`INSERT INTO backpack_items VALUES(99,'local:1',1,'material',9,'{}')`),/FOREIGN KEY/);
    assert.equal(h.rows('backpack_items').length,0); h.close();
  });
  await test('v7 CREATE, version-stamp and commit failures roll back DDL and retry from v6',async()=>{
    for(const mode of ['create','version','commit']) {
      const h=harness(); await h.init(); h.seed();
      h.db.exec('DROP TABLE backpack_items; DROP TABLE backpack_archives; ALTER TABLE cultivate_entries DROP COLUMN input_json; PRAGMA user_version=6');
      h.helper.rdbStore=undefined;
      if(mode==='create')h.state.failSql='CREATE TABLE IF NOT EXISTS backpack_items';
      if(mode==='version')h.state.failVersion=7;
      if(mode==='commit')h.state.failCommit=true;
      await assert.rejects(h.helper.init({}),/数据库升级 v6 失败/);
      assert.equal(h.store.version,6,mode); assert.equal(h.helper.isReady(),false);
      assert.equal(h.db.prepare("SELECT count(*) AS n FROM sqlite_master WHERE name IN ('backpack_archives','backpack_items')").get().n,0);
      assert.equal(h.rows('challenge_records')[0].raw_json,'keep history');
      h.state.failSql=''; h.state.failVersion=0; h.state.failCommit=false;
      await h.init(); assert.equal(h.store.version,12); assert.equal(h.helper.isReady(),true); h.close();
    }
  });
  await test('v8 ALTER, version-stamp and commit failures roll back the new column and retry from v7',async()=>{
    for(const mode of ['alter','version','commit']) {
      const h=harness(); await h.init(); h.seed();
      h.db.exec('ALTER TABLE cultivate_entries DROP COLUMN input_json; PRAGMA user_version=7');
      const before=h.all(); h.helper.rdbStore=undefined;
      if(mode==='alter')h.state.failSql='ALTER TABLE cultivate_entries ADD COLUMN input_json';
      if(mode==='version')h.state.failVersion=8;
      if(mode==='commit')h.state.failCommit=true;
      const rollbacks=h.state.rollbacks;
      await assert.rejects(h.helper.init({}),/数据库升级 v7 失败/);
      assert.equal(h.store.version,7,mode); assert.equal(h.helper.isReady(),false);
      assert.equal(h.state.rollbacks,rollbacks+1);
      assert.equal(h.db.prepare('PRAGMA table_info(cultivate_entries)').all().some(column=>column.name==='input_json'),false);
      assert.deepEqual(h.all(),before,mode);
      h.state.failSql=''; h.state.failVersion=0; h.state.failCommit=false;
      await h.init(); assert.equal(h.store.version,12); assert.equal(h.helper.isReady(),true);
      const after=h.all(); assert.equal(after.cultivate_entries[0].input_json,'');
      delete after.cultivate_entries[0].input_json; assert.deepEqual(after,before,mode); h.close();
    }
  });
  await test('v8 retry tolerates an already existing input column without changing draft bytes',async()=>{
    const h=harness(); await h.init(); h.seed(); const before=h.all();
    h.db.exec('PRAGMA user_version=7'); h.helper.rdbStore=undefined;
    await h.init(); assert.equal(h.store.version,12); assert.deepEqual(h.all(),before); h.close();
  });
  await test('v12 migration rolls back both cultivation indexes on failure and leaves existing project data intact',async()=>{
    for(const mode of ['index','version','commit','present']){
      const h=harness();try{
        await h.init();h.seed();const before=h.all();
        const indexes=()=>h.db.prepare("SELECT name FROM sqlite_master WHERE name IN ('idx_cultivate_entries_project','idx_cultivate_items_entry')").all();
        assert.equal(indexes().length,2);
        if(mode!=='present')h.db.exec('DROP INDEX idx_cultivate_entries_project;DROP INDEX idx_cultivate_items_entry');
        h.db.exec('PRAGMA user_version=11');h.helper.rdbStore=undefined;
        if(mode==='index')h.state.failSql='idx_cultivate_items_entry';
        if(mode==='version')h.state.failVersion=12;
        if(mode==='commit')h.state.failCommit=true;
        if(mode!=='present'){
          const rollbacks=h.state.rollbacks;
          await assert.rejects(h.helper.init({}),/数据库升级 v11 失败/);
          assert.equal(h.store.version,11);assert.equal(h.helper.isReady(),false);
          assert.equal(h.state.rollbacks,rollbacks+1);assert.deepEqual(indexes(),[]);assert.deepEqual(h.all(),before);
        }
        h.state.failSql='';h.state.failVersion=0;h.state.failCommit=false;
        await h.init();
        assert.equal(h.store.version,12);assert.equal(indexes().length,2);assert.deepEqual(h.all(),before);
      }finally{h.close();}
    }
  });
  await test('the week reads only one project and its rotating IDs via covering indexes, with no per-goal queries',async()=>{
    const h=harness();try{
      await h.init();
      const repo=h.load('data/repo/CultivationRepo').CultivationRepo;
      const {GameCalendarRules:rules,ROTATIONAL_SERIES:series}=h.load('service/GameCalendarRules');
      assert.equal(await repo.calendarProject(99),undefined);
      h.db.exec(`INSERT INTO cultivate_projects (id,name,created_at,server_timezone_offset) VALUES(1,'A',10,8),(3,'B',20,-5);
        WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM ids WHERE n<2048)
        INSERT INTO cultivate_entries(id,project_id,avatar_id,name,created_at,input_json)
          SELECT n,CASE WHEN n<=1024 THEN 1 ELSE 3 END,10000000+n,'target',42,'unused' FROM ids;
        INSERT INTO cultivate_items (entry_id,item_id,name,count,finished)
          SELECT id,104365,'book',1,1 FROM cultivate_entries;
        INSERT INTO cultivate_items (entry_id,item_id,name,count,finished)
          SELECT id,104367,'book',7,0 FROM cultivate_entries;
        INSERT INTO cultivate_items (entry_id,item_id,name,count,finished)
          SELECT id,202,'mora',20,0 FROM cultivate_entries;`);
      const other=await repo.calendarProject(3);
      assert.deepEqual([other.name,other.serverTimeZoneOffset],['B',-5]);
      const queries=[],sql=h.store.querySql;
      let returned=0;
      h.store.querySql=async(statement,args)=>{
        queries.push({statement,args});
        const result=await sql(statement,args),next=result.goToNextRow;
        result.goToNextRow=()=>{const has=next();if(has)returned++;return has;};
        return result;
      };
      const current=await repo.calendarProject(99);
      assert.equal(current.id,1);
      const ids=rules.rotationIds();
      assert.equal(ids.length,series.reduce((n,row)=>n+(row.isTalent()?3:4),0));
      assert.equal(new Set(ids).size,ids.length);
      for(const id of ids)assert.equal(rules.materialSeries(id),series.find(item=>item.includes(id)));
      const matched=new Map();
      await repo.visitCalendarTargets(current.id,ids,()=>true,(id,materials)=>matched.set(id,[...materials].sort((a,b)=>a-b)));
      assert.equal(queries.length,2);
      assert.equal(returned,2049);
      assert.equal(matched.size,1024);
      for(let i=1;i<=1024;i++)assert.deepEqual(matched.get(10000000+i),[104365,104367]);
      assert.doesNotMatch(queries[1].statement,/input_json|SELECT \*|i\.name|e\.name|\.icon|\.count|\.finished/);
      const plan=h.db.prepare('EXPLAIN QUERY PLAN '+queries[1].statement).all(...queries[1].args).map(r=>r.detail);
      assert.ok(plan.some(line=>line.includes('COVERING INDEX idx_cultivate_entries_project')),plan);
      assert.ok(plan.some(line=>line.includes('COVERING INDEX idx_cultivate_items_entry')),plan);
      assert.ok(plan.every(line=>!line.includes('TEMP B-TREE')&&!line.includes('SCAN ')),plan);
      console.log('HOST_WEEK_TARGETS',JSON.stringify({projects:2,goals:2048,allMaterials:6144,matched:matched.size,
        rows:returned,queries:queries.length,plan}));
      const before=returned;
      await repo.visitCalendarTargets(1,ids,()=>false,()=>assert.fail('inactive'));
      assert.equal(queries.length,2);
      let seen=0;
      await repo.visitCalendarTargets(1,ids,()=>seen<1,()=>seen++);
      assert.equal(seen,1);assert.equal(returned-before,3);
      await assert.rejects(repo.visitCalendarTargets(1,ids,()=>true,()=>{throw Error('reject');}),/reject/);
      assert.equal(h.state.resultSets,h.state.closedSets);
    }finally{h.close();}
  });
  await test('v11 builds a non-unique lookup index transactionally without renumbering historical duplicates',async()=>{
    for(const mode of ['create','version','commit','present']){
      const h=harness();
      try {
        await h.init();
        const index='idx_achievement_entries_lookup';
        const find=()=>h.db.prepare('PRAGMA index_list(achievement_entries)').all().find(row=>row.name===index);
        assert.equal(find().unique,0);
        h.db.exec('INSERT INTO achievement_entries (archive_id,ach_id,current) VALUES (7,41,19),(7,41,29),(8,41,9)');
        const original=h.rows('achievement_entries');
        if(mode!=='present')h.db.exec('DROP INDEX idx_achievement_entries_lookup');
        h.db.exec('PRAGMA user_version=10');h.helper.rdbStore=undefined;
        if(mode==='create')h.state.failSql=index;
        if(mode==='version')h.state.failVersion=11;
        if(mode==='commit')h.state.failCommit=true;
        if(mode!=='present'){
          const before=h.state.rollbacks;
          await assert.rejects(h.helper.init({}),/数据库升级 v10 失败/);
          assert.equal(h.store.version,10);assert.equal(h.helper.isReady(),false);
          assert.equal(h.state.rollbacks,before+1);assert.equal(find(),undefined);
          assert.deepEqual(h.rows('achievement_entries'),original);
        }
        h.state.failSql='';h.state.failVersion=0;h.state.failCommit=false;
        await h.init();
        assert.equal(h.store.version,12);assert.equal(find().unique,0);
        assert.deepEqual(h.db.prepare('PRAGMA index_info(idx_achievement_entries_lookup)').all().map(c=>c.name),
          ['archive_id','ach_id']);
        assert.deepEqual(h.rows('achievement_entries'),original);
        assert.equal(h.db.prepare('SELECT current FROM achievement_entries WHERE archive_id=7 AND ach_id=41 ORDER BY id DESC LIMIT 1').get().current,29);
      } finally {h.close();}
    }
  });
  await test('v10 snapshot schema failures leave v9 data intact, including on retry',async()=>{
    for(const mode of ['create','version','commit']){
      const h=harness();await h.init();h.seed();const before=h.backpack();
      h.db.exec('DROP TABLE character_archive_items;DROP TABLE character_archives;PRAGMA user_version=9');
      h.helper.rdbStore=undefined;
      if(mode==='create')h.state.failSql='CREATE TABLE IF NOT EXISTS character_archive_items';
      if(mode==='version')h.state.failVersion=10;
      if(mode==='commit')h.state.failCommit=true;
      await assert.rejects(h.helper.init({}),/数据库升级 v9 失败/);
      assert.equal(h.store.version,9);assert.equal(h.helper.isReady(),false);
      assert.equal(h.db.prepare("SELECT count(*) AS n FROM sqlite_master WHERE name IN ('character_archives','character_archive_items')").get().n,0);
      assert.deepEqual(h.backpack(),before);
      h.state.failSql='';h.state.failVersion=0;h.state.failCommit=false;
      await h.init();assert.equal(h.store.version,12);assert.deepEqual(h.backpack(),before);
      assert.equal(h.db.prepare('PRAGMA foreign_key_list(character_archive_items)').all()[0].table,'character_archives');
      assert.throws(()=>h.db.exec("INSERT INTO character_archive_items VALUES(30,10000003,'{}')"),/FOREIGN KEY/);
      h.close();
    }
  });
  await test('offline character archives survive full v10 backup, earlier backups, and failed or invalid restores',async()=>{
    const h=harness();await h.init();h.seed();
    const raw=JSON.stringify({base:{id:10000003,level:80,name:'琴'},skills:[],weapon:null,relics:[]});
    h.db.exec("INSERT INTO character_archives VALUES(42,'100000001',1734000000000,'windows')");
    h.db.prepare('INSERT INTO character_archive_items VALUES(?,?,?)').run(42,10000003,raw);
    const preserved=()=>[h.rows('character_archives'),h.rows('character_archive_items')];
    const initial=preserved(),backup=JSON.parse(await h.service.buildBackupJson());
    for(const mutation of [
      s=>table(s,'character_archives').rows[0].uid='700000001',
      s=>table(s,'character_archives').rows[0].source='other',
      s=>table(s,'character_archive_items').rows[0].archive_id=41,
      s=>table(s,'character_archive_items').rows[0].avatar_id=10000002,
      s=>table(s,'character_archive_items').rows.push(table(s,'character_archive_items').rows[0]),
      s=>table(s,'character_archive_items').rows.length=0,
      s=>table(s,'character_archive_items').rows[0].raw_json=raw.replace('80','999'),
      s=>table(s,'character_archive_items').rows[0].raw_json=raw.replace('"skills":[]','"skills":[null]'),
      s=>table(s,'character_archive_items').rows[0].raw_json=raw.replace('"skills":[]','"cookie":"private"'),
      s=>table(s,'character_archive_items').rows[0].raw_json=raw.replace('琴','汉'.repeat(180000)),
    ]){
      const malformed=clone(backup);mutation(malformed);const prior=h.state.begins;
      const result=await h.service.restoreFromText(JSON.stringify(malformed));
      assert.equal(result.ok,false);assert.deepEqual(preserved(),initial);assert.equal(h.state.begins,prior);
    }
    h.db.exec('DELETE FROM character_archives');assert.deepEqual(preserved(),[[],[]]);
    backup.tables.reverse();
    const valid=await h.service.restoreFromText(JSON.stringify(backup));assert.equal(valid.ok,true,valid.message);
    assert.deepEqual(preserved(),initial);
    const v9=clone(backup);v9.schemaVersion=9;v9.tables=v9.tables.filter(t=>!t.name.startsWith('character_archive'));
    assert.equal((await h.service.restoreFromText(JSON.stringify(v9))).ok,true);assert.deepEqual(preserved(),initial);
    h.state.failInsert='character_archive_items';
    assert.equal((await h.service.restoreFromText(JSON.stringify(backup))).ok,false);assert.deepEqual(preserved(),initial);
    h.close();
  });
  await test('v9 migration backfills UTC+8 and rolls back cleanly before retry',async()=>{
    const h=harness(); await h.init(); h.seed();
    h.db.exec('ALTER TABLE cultivate_projects DROP COLUMN server_timezone_offset; PRAGMA user_version=8');
    const before=h.all(); h.helper.rdbStore=undefined; h.state.failCommit=true;
    await assert.rejects(h.helper.init({}),/数据库升级 v8 失败/);
    assert.equal(h.store.version,8); assert.deepEqual(h.all(),before);
    h.state.failCommit=false;
    await h.init(); assert.equal(h.store.version,12);
    const after=h.all(); assert.equal(after.cultivate_projects[0].server_timezone_offset,8);
    delete after.cultivate_projects[0].server_timezone_offset; assert.deepEqual(after,before); h.close();
  });
  await test('explicit non-sensitive view preferences roundtrip without allowing neighbouring local keys',async()=>{
    const h=harness(); await h.init(); h.seed();
    const preferences={
      'cultivation_resin_world_level':7,
      'wiki.avatar.grid':false, 'wiki.weapon.grid':true, 'wiki.monster.grid':true,
      'background.media.type':'official', 'background.media.muted':false, 'background.media.loop':true,
      'official_web.share_mode':'save-png',
      'Control.PanelSelector.AvatarPropertyPage.Summary.Avatars':true,
      'Control.PanelSelector.AchievementPage.AchievementGoals':'Grid',
      'Control.PanelSelector.StatisticsCard.SummaryList301':true,
      'ai.provider':1,
      'relic.score.algorithm.10000002':2,
    };
    Object.assign(h.state.prefs,preferences);
    const snapshot=JSON.parse(await h.service.buildBackupJson());
    for(const [key,value] of Object.entries(preferences)) {
      assert.equal(snapshot.preferences[key],value);
      delete h.state.prefs[key];
    }
    const restored=await h.service.restoreFromText(JSON.stringify(snapshot));
    assert.equal(restored.ok,true,restored.message);
    for(const [key,value] of Object.entries(preferences)) assert.equal(h.state.prefs[key],value);
    for(const key of ['Control.PanelSelector.AchievementPage.AchievementGoals.extra',
      'setup.local.stage.v1','storage.library.on_demand.v1','storage.library.pack.v1','storage.download.exchange.v1',
      'gamedata.missing_avatar_v1','wiki.avatar.grid.extra','wiki.character_cache','background.media.files','background.media.unlisted',
      'relic.score.algorithm.default','relic.score.algorithm.10000002.token','ai.provider.endpoint','ai.custom.apiKey','ai.custom.baseUrl',
      'app.bbs_device_id','gamedata_manifest_url','remote_manifest_url','backup.restore_journal_v1']) {
      assert.equal(h.validator.portableKey(key),false,key);
    }
    h.close();
  });
  await test('100,000 physical wishes restore through bounded statements without replacing repeated wish IDs', async()=>{
    const h=harness();await h.init();h.seed();
    h.db.exec("INSERT INTO gacha_archives(id,uid,is_selected) VALUES(77,'100000001',1)");
    const snapshot=JSON.parse(await h.service.buildBackupJson());
    const archive=table(snapshot,'gacha_items');
    const label="D'Angelo · 胡桃🔥";
    const wish='9223372036854775811';
    for(let i=1;i<=100000;i++){
      const item={id:i,archive_id:77,gacha_type:301,item_id:10000046,count:1,time:'2026-02-03 04:05:06',
        name:label,item_type:'角色',rank_type:5,gacha_id:wish};
      archive.rows.push(i%2?item:Object.fromEntries(Object.entries(item).reverse()));
    }
    const result=await h.service.restoreFromText(JSON.stringify(snapshot));
    assert.equal(result.ok,true,result.message);
    const physical=h.db.prepare('SELECT COUNT(*) AS n, COUNT(DISTINCT gacha_id) AS d, MIN(id) AS first, MAX(id) AS last FROM gacha_items WHERE gacha_id=? AND name=?').get(wish,label);
    assert.deepEqual({...physical},{n:100000,d:1,first:1,last:100000});
    assert.equal(h.state.boundStatements,Math.ceil(100000/90));
    assert.equal(h.state.maxBound,900);
    assert.equal(h.state.directWishes,0);
    h.close();
  });
  await test('missing columns and explicit nulls remain distinct, collisions and silent short batches roll back',async()=>{
    const h=harness();await h.init();h.seed();
    h.db.exec("INSERT INTO gacha_archives(id,uid,is_selected) VALUES(77,'100000001',1)");
    const snapshot=JSON.parse(await h.service.buildBackupJson()),items=table(snapshot,'gacha_items');
    for(let id=1;id<=360;id++){
      const row={id,archive_id:77,gacha_id:String(id),item_id:11401};
      if(id>120&&id<=240)row.count=null;
      if(id>240)row.count=2;
      items.rows.push(row);
    }
    assert.equal((await h.service.restoreFromText(JSON.stringify(snapshot))).ok,true);
    assert.equal(h.db.prepare('SELECT COUNT(*) AS n FROM gacha_items WHERE count IS NULL').get().n,120);
    assert.equal(h.db.prepare('SELECT COUNT(*) AS n FROM gacha_items WHERE count=1').get().n,120);
    assert.equal(h.db.prepare('SELECT COUNT(*) AS n FROM gacha_items WHERE count=2').get().n,120);
    const original=h.all(),vault=clone(h.state.vault),prefs=clone(h.state.prefs);
    for(const fault of ['primary','short','throw']){
      const modified=clone(snapshot);const records=table(modified,'gacha_items').rows;
      records[0].item_id=11501;
      if(fault==='primary')records.at(-1).id=records[0].id;
      h.state.skipBatch=fault==='short';h.state.failBatch=fault==='throw';
      const previous=h.state.rollbacks;
      const result=await h.service.restoreFromText(JSON.stringify(modified));assert.equal(result.ok,false,fault);
      assert.equal(h.state.rollbacks,previous+1);assert.equal(h.state.journal,'');
      assert.deepEqual(h.all(),original);assert.deepEqual(h.state.vault,vault);assert.deepEqual(h.state.prefs,prefs);
    }
    h.close();
  });
  await test('v10 production capture/restore is lossless with reversed table order and foreign keys enabled',async()=>{
    const h=harness(); await h.init(); h.seed(); const before=h.backpack();
    h.db.exec('UPDATE cultivate_projects SET server_timezone_offset=-5');
    h.state.prefs['calendar.first_day_of_week']=0;
    h.state.prefs['app.calendar_server_time_zone_offset']=1;
    h.state.storage.set('achievementDataVersion',7);
    const snapshot=JSON.parse(await h.service.buildBackupJson()); assert.equal(snapshot.schemaVersion,10); assert.equal(snapshot.tables.length,22);
    assert.equal(table(snapshot,'cultivate_projects').rows[0].server_timezone_offset,-5);
    h.db.exec('UPDATE cultivate_projects SET server_timezone_offset=8');
    snapshot.tables.reverse(); h.db.exec("UPDATE backpack_archives SET name='replace me'; DELETE FROM backpack_items WHERE archive_id=1");
    const result=await h.service.restoreFromText(JSON.stringify(snapshot)); assert.equal(result.ok,true,result.message);
    assert.deepEqual(h.backpack(),before); assert.equal(h.rows('challenge_records')[0].raw_json,'keep history');
    assert.equal(h.rows('cultivate_entries')[0].input_json,cultivationInput);
    assert.equal(h.rows('cultivate_projects')[0].server_timezone_offset,-5);
    assert.equal(h.state.prefs['calendar.first_day_of_week'],0);
    assert.equal(h.state.prefs['app.calendar_server_time_zone_offset'],1);
    assert.equal(h.state.storage.get('achievementDataVersion'),8);
    assert.ok(h.state.storage.get('dailyNoteVersion')>0);
    const exported=JSON.parse(await h.service.buildBackupJson());
    assert.equal(table(exported,'cultivate_entries').rows[0].input_json,cultivationInput);
    assert.equal(table(exported,'backpack_archives').rows[0].document_json,document);
    assert.equal(table(exported,'backpack_items').rows.find(row=>row.kind==='weapon').raw_json,weapon);
    assert.equal(h.db.prepare('PRAGMA foreign_key_check').all().length,0); assert.equal(h.state.journal,''); h.close();
  });
  await test('restore republishes material, motion and locale only after a successful commit',async()=>{
    for (const fail of [false,true]) {
      const h=harness(); await h.init(); h.seed();
      const snapshot=JSON.parse(await h.service.buildBackupJson());
      Object.assign(snapshot.preferences,{
        'theme.mode':'light','app.material.mode':1,'app.material.level':2,'app.reduce_motion':true,
        'app.help_locale':'en','app.bg_image_type':'bing','app.bg_folder_path':'fixture-folder',
        'home.act_calendar_presented':false,'home.act_preview_enabled':true
      });
      h.state.storage.set('materialMode',0); h.state.storage.set('materialLevel',-1);
      h.state.storage.set('helpLocaleVersion',7); h.state.storage.set('restoredPreferencesVersion',4);
      const before=[...h.state.storage];
      if (fail) h.state.failInsert='cultivate_entries';
      const result=await h.service.restoreFromText(JSON.stringify(snapshot));
      assert.equal(result.ok,!fail,result.message);
      if (fail) {
        assert.deepEqual([...h.state.storage],before,'rollback must not publish staged preferences');
      } else {
        assert.equal(h.state.storage.get('materialMode'),1);
        assert.equal(h.state.storage.get('materialLevel'),2);
        assert.equal(h.state.storage.get('reduceMotion'),true);
        assert.equal(h.state.storage.get('appliedLocale'),'en');
        assert.equal(h.state.storage.get('helpLocaleVersion'),8);
        assert.equal(h.state.storage.get('bgType'),'bing');
        assert.equal(h.state.storage.get('bgFolderPath'),'fixture-folder');
        assert.equal(h.state.storage.get('homeActCalendarShown'),false);
        assert.equal(h.state.storage.get('homeActPreview'),true);
        assert.equal(h.state.storage.get('restoredPreferencesVersion'),5);
        for (const key of ['homeCardsVersion','calendarSettingsVersion','cultivationDataVersion','backgroundMediaVersion']) {
          assert.equal(h.state.storage.get(key),1,key);
        }
        assert.equal(h.state.journal,'');
      }
      h.close();
    }
  });
  await test('local archive ownership changes only on commit, including a later session reload failure',async()=>{
    for(const fail of ['commit','reload','none']){
      const h=harness();await h.init();h.seed();
      const revision=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
      const saved=revision.version(), snapshot=await h.service.buildBackupJson();
      assert.equal(revision.current(saved),true);
      let pending;
      h.state.onReload=()=>{pending=revision.version();if(fail==='reload')throw Error('reload failed');};
      h.state.failCommit=fail==='commit';
      const result=await h.service.restoreFromText(snapshot,async()=>{
        assert.equal(revision.current(saved),true,'the review itself must not block unrelated browsing');
        return true;
      });
      assert.equal(result.ok,fail!=='commit');
      assert.ok(revision.version()>=0);
      if(fail==='commit'){
        assert.equal(pending,undefined);assert.equal(revision.current(saved),true);assert.equal(h.state.storage.size,0);
      }else{
        assert.equal(pending,-1);assert.equal(revision.current(saved),false);
        for(const key of ['restoredPreferencesVersion','achievementDataVersion','cultivationDataVersion']){
          assert.equal(h.state.storage.get(key),1,key+' invalidates exactly once');
        }
      }
      h.close();
    }
  });
  await test('achievement taps cannot enter before restore transaction or during post-commit cleanup',async()=>{
    for(const rollback of [false,true]){
      const h=harness();await h.init();
      const before=Promise.withResolvers(),start=Promise.withResolvers(),after=Promise.withResolvers(),finish=Promise.withResolvers();
      try{
        h.db.exec("INSERT INTO achievement_archives VALUES (7,'same',1,100)");
        h.db.exec('INSERT INTO achievement_entries(archive_id,ach_id,current,status,timestamp) VALUES(7,21,3,1,0)');
        const snapshot=await h.service.buildBackupJson();
        h.db.exec('UPDATE achievement_entries SET current=9 WHERE ach_id=21');
        const repo=h.load('data/repo/AchievementRepo').AchievementRepo;
        const {AchievementCompletion}=h.load('model/AchievementData');
        const [owner]=await repo.getAllArchives();
        const reviewed=new AchievementCompletion(0,undefined,owner.restoreVersion);
        const attempt=()=>repo.setRecord(7,42,true,1000,owner,reviewed);
        const target=()=>h.db.prepare('SELECT * FROM achievement_entries WHERE ach_id=42').all();
        const initial=h.state.begins;
        h.state.failCommit=rollback;
        h.state.onBegin=async()=>{before.resolve('before');await start.promise;};
        h.state.onReload=async()=>{after.resolve('after');await finish.promise;};
        const replacing=h.service.restoreFromText(snapshot,async()=>true);
        assert.equal(await Promise.race([before.promise,replacing]),'before');
        await assert.rejects(attempt(),error=>error.restoring===true);
        assert.equal(h.state.begins,initial);
        assert.deepEqual(target(),[]);
        start.resolve();
        if(!rollback){
          assert.equal(await Promise.race([after.promise,replacing]),'after');
          assert.equal(h.rows('achievement_entries')[0].current,3);
          assert.equal(h.state.storage.has('achievementDataVersion'),false);
          await assert.rejects(attempt(),error=>error.restoring===true);
          assert.equal(h.state.begins,initial+1);
          assert.deepEqual(target(),[]);
          finish.resolve();
        }
        const result=await replacing;h.state.failCommit=false;
        assert.equal(result.ok,!rollback,result.message);
        assert.equal(h.rows('achievement_entries')[0].current,rollback?9:3);
        if(rollback){
          assert.equal(h.state.storage.has('achievementDataVersion'),false);
          assert.equal((await attempt()).status,3);
        }else{
          await assert.rejects(attempt(),error=>error.restoring===false);
          assert.equal(h.state.begins,initial+1);
          const [fresh]=await repo.getAllArchives();
          assert.equal(fresh.restoreVersion,owner.restoreVersion+1);
          assert.equal((await repo.setRecord(7,42,true,1000,fresh)).status,3);
        }
        assert.equal(target().length,1);assert.equal(h.state.begins,initial+2);
        console.log('HOST_BACKUP_ACHIEVEMENT',JSON.stringify({rollback,blocked:rollback?1:3,
          transactions:h.state.begins-initial,notifications:h.state.storage.get('achievementDataVersion')??0}));
      }finally{start.resolve();finish.resolve();h.close();}
    }
  });
  await test('all schema1–8 snapshots default missing project time zones and legacy conversion preserves existing drafts',async()=>{
    for(let schemaVersion=1;schemaVersion<=8;schemaVersion++) {
      const h=harness(); await h.init(); h.seed(); const before=h.backpack();
      const old=JSON.parse(await h.service.buildBackupJson()); old.schemaVersion=schemaVersion;
      old.tables=old.tables.filter(value=>!value.name.startsWith('character_archive'));
      if(schemaVersion<7)old.tables=old.tables.filter(value=>!value.name.startsWith('backpack_'));
      if(schemaVersion<8)for(const row of table(old,'cultivate_entries').rows)delete row.input_json;
      for(const row of table(old,'cultivate_projects').rows)delete row.server_timezone_offset;
      const result=await h.service.restoreFromText(JSON.stringify(old)); assert.equal(result.ok,true,result.message);
      assert.deepEqual(h.backpack(),before); assert.equal(h.rows('challenge_records')[0].raw_json,'keep history');
      assert.equal(h.rows('cultivate_entries')[0].input_json,schemaVersion===8?cultivationInput:'',`schema${schemaVersion}`);
      assert.equal(h.rows('cultivate_projects')[0].server_timezone_offset,8,`schema${schemaVersion}`);
      assert.equal(h.rows('cultivate_items')[0].count,12); assert.equal(h.rows('cultivate_inventory')[0].count,5); h.close();
    }
    const h=harness(); await h.init(); h.seed(); const before=h.backpack();
    h.db.exec('UPDATE cultivate_projects SET server_timezone_offset=1');
    h.state.prefs['cultivation.current_project_id']=1;
    h.state.prefs['calendar.first_day_of_week']=0;
    h.state.prefs['app.backpack.score_profiles.v1']='preserve-local-score-profiles';
    const retainedSettings = {
      cultivation_resin_world_level:8, 'wiki.avatar.grid':false, 'wiki.weapon.grid':true, 'wiki.monster.grid':false,
      'background.media.type':'local', 'background.media.muted':false, 'background.media.loop':true,
      'ai.provider':1,
      'relic.score.algorithm.10000046':1
    };
    Object.assign(h.state.prefs,retainedSettings);
    const converted=h.converter.convert(legacy,9); assert.equal(converted.schemaVersion,6);
    assert.equal(converted.tables.some(value=>value.name.startsWith('backpack_')),false);
    const result=await h.service.restoreFromText(JSON.stringify(legacy)); assert.equal(result.ok,true,result.message);
    assert.deepEqual(h.backpack(),before); assert.equal(h.rows('challenge_records')[0].raw_json,'keep history');
    assert.equal(h.rows('cultivate_projects')[0].name,'keep cultivation');
    assert.equal(h.rows('cultivate_projects')[0].server_timezone_offset,1);
    assert.equal(h.state.prefs['cultivation.current_project_id'],1);
    assert.equal(h.state.prefs['calendar.first_day_of_week'],0);
    assert.equal(h.state.prefs['app.backpack.score_profiles.v1'],'preserve-local-score-profiles');
    for (const [key,value] of Object.entries(retainedSettings)) assert.equal(h.state.prefs[key],value,key);
    for(const name of ['cultivate_projects','cultivate_entries','cultivate_items','cultivate_inventory','challenge_records','backpack_archives','backpack_items']) {
      assert.equal(h.state.tablesWritten.has(name),false,`legacy restore must not touch ${name}`);
    }
    assert.equal(h.rows('cultivate_entries')[0].input_json,cultivationInput); h.close();
  });
  await test('v8 input is opaque and roundtrips empty, malformed, future and maximum-size draft strings exactly',async()=>{
    const h=harness(); await h.init(); h.seed();
    for(const input of ['', '  not JSON\n养成🌱  ', cultivationInput, 'x'.repeat(64*1024)]) {
      h.db.prepare('UPDATE cultivate_entries SET input_json=?').run(input);
      const snapshot=JSON.parse(await h.service.buildBackupJson());
      assert.equal(table(snapshot,'cultivate_entries').rows[0].input_json,input);
      h.db.exec("UPDATE cultivate_entries SET input_json='replace me'");
      const result=await h.service.restoreFromText(JSON.stringify(snapshot)); assert.equal(result.ok,true,result.message);
      assert.equal(h.rows('cultivate_entries')[0].input_json,input);
      assert.equal(table(JSON.parse(await h.service.buildBackupJson()),'cultivate_entries').rows[0].input_json,input);
    }
    h.close();
  });
  await test('malformed v8 draft fields and schema downgrades reject before writes, transaction or credential staging',async()=>{
    const h=harness(); await h.init(); h.seed(); const snapshot=JSON.parse(await h.service.buildBackupJson());
    const mutations=[
      s=>delete table(s,'cultivate_entries').rows[0].input_json,
      ...[null, 1, false, {}, [], 'invalid\u0000tail', 'x'.repeat(64*1024+1)].map(value=>s=>table(s,'cultivate_entries').rows[0].input_json=value),
      s=>delete table(s,'cultivate_projects').rows[0].server_timezone_offset,
      ...[null, '8', 2, -8].map(value=>s=>table(s,'cultivate_projects').rows[0].server_timezone_offset=value),
      s=>s.schemaVersion=7
    ];
    const before=h.all(), vault=clone(h.state.vault), prefs=clone(h.state.prefs);
    const counts=[h.state.begins,h.state.vaultWrites,h.state.preferenceWrites,h.state.journalWrites];
    for(let i=0;i<mutations.length;i++) {
      const invalid=clone(snapshot); mutations[i](invalid);
      const result=await h.service.restoreFromText(JSON.stringify(invalid)); assert.equal(result.ok,false,`case ${i}`);
      assert.equal(h.state.writes,0,`case ${i}`); assert.deepEqual(h.all(),before,`case ${i}`);
      assert.deepEqual(h.state.vault,vault); assert.deepEqual(h.state.prefs,prefs); assert.equal(h.state.journal,'');
      assert.deepEqual([h.state.begins,h.state.vaultWrites,h.state.preferenceWrites,h.state.journalWrites],counts);
    }
    h.db.prepare('UPDATE cultivate_entries SET input_json=?').run('x'.repeat(64*1024+1));
    await assert.rejects(h.service.buildBackupJson(),/养成输入字段/); h.close();
  });
  await test('schema7+ requires both backpack tables and malformed rows fail before any SQL mutation or credential staging',async()=>{
    const h=harness(); await h.init(); h.seed(); const baseline=JSON.parse(await h.service.buildBackupJson());
    const mutations=[
      s=>s.tables.splice(s.tables.findIndex(t=>t.name==='backpack_items'),1),
      s=>s.tables.splice(s.tables.findIndex(t=>t.name==='backpack_archives'),1),
      s=>s.schemaVersion=6,
      s=>table(s,'backpack_archives').rows[0].id='1',
      s=>table(s,'backpack_archives').rows[0].uid=100000001,
      s=>table(s,'backpack_archives').rows[0].uid='000000001',
      s=>table(s,'backpack_archives').rows[0].name=' ',
      s=>table(s,'backpack_archives').rows[0].name='x'.repeat(81),
      s=>table(s,'backpack_archives').rows[0].source='x'.repeat(201),
      s=>table(s,'backpack_archives').rows[0].created_at=-1,
      s=>table(s,'backpack_archives').rows[0].updated_at=1.1,
      s=>table(s,'backpack_archives').rows[1].is_selected=1,
      s=>table(s,'backpack_archives').rows.push(clone(table(s,'backpack_archives').rows[0])),
      s=>table(s,'backpack_archives').rows[0].document_json='[]',
      s=>table(s,'backpack_archives').rows[0].document_json='{"info":{"uiif_version":"v9"},"list":[]}',
      s=>table(s,'backpack_archives').rows[0].document_json='{"info":{"uiif_version":"v1.0","uid":"100000002"},"list":[]}',
      s=>table(s,'backpack_archives').rows[0].document_json='{"info":{"uiif_version":"v1.0"},"list":['+material+']}',
      s=>table(s,'backpack_items').rows[0].archive_id=999,
      s=>table(s,'backpack_items').rows[0].archive_id='1',
      s=>table(s,'backpack_items').rows[0].instance_id='',
      s=>table(s,'backpack_items').rows[0].instance_id='x'.repeat(161),
      s=>table(s,'backpack_items').rows[0].instance_id='guid:rounded',
      s=>table(s,'backpack_items').rows[0].item_id=4294967296,
      s=>table(s,'backpack_items').rows[0].item_id=11502,
      s=>table(s,'backpack_items').rows[0].kind='equip',
      s=>table(s,'backpack_items').rows[0].kind='material',
      s=>table(s,'backpack_items').rows[0].category=1,
      s=>table(s,'backpack_items').rows[1].category=8,
      s=>table(s,'backpack_items').rows[1].category='4',
      s=>table(s,'backpack_items').rows[1].category=10,
      s=>table(s,'backpack_items').rows[0].raw_json='{',
      s=>table(s,'backpack_items').rows[0].raw_json='null',
      s=>table(s,'backpack_items').rows[0].raw_json='{"itemId":11501,"equip":{"weapon":{"level":90}}}',
      s=>table(s,'backpack_items').rows[1].raw_json='{"itemId":104003,"itemId":104003,"material":{"count":12}}',
      s=>table(s,'backpack_items').rows.push(clone(table(s,'backpack_items').rows[1])),
      s=>{const row=clone(table(s,'backpack_items').rows[1]);row.instance_id='another-stack';table(s,'backpack_items').rows.push(row);}
    ];
    const before=h.all(), vault=clone(h.state.vault);
    for(let i=0;i<mutations.length;i++) {
      const invalid=clone(baseline); mutations[i](invalid); h.state.writes=0;
      const result=await h.service.restoreFromText(JSON.stringify(invalid)); assert.equal(result.ok,false,`case ${i}`);
      assert.equal(h.state.writes,0,`case ${i}`); assert.deepEqual(h.all(),before,`case ${i}`);
      assert.deepEqual(h.state.vault,vault); assert.equal(h.state.journal,'');
    }
    h.close();
  });
  await test('backpack insert/delete failures, preference failures and commit failures restore the full SQLite state',async()=>{
    for(const mode of ['insert','draft-insert','delete','preferences','commit','vault']) {
      const h=harness(); await h.init(); h.seed(); const text=await h.service.buildBackupJson();
      const before=h.all(), prefs=clone(h.state.prefs), vault=clone(h.state.vault);
      if(mode==='insert')h.state.failInsert='backpack_items';
      if(mode==='draft-insert')h.state.failInsert='cultivate_entries';
      if(mode==='delete')h.state.failDelete='backpack_archives';
      if(mode==='preferences')h.state.failPrefs=true;
      if(mode==='commit')h.state.failCommit=true;
      if(mode==='vault')h.state.failVault=true;
      const result=await h.service.restoreFromText(text); assert.equal(result.ok,false,mode);
      assert.deepEqual(h.all(),before,mode); assert.deepEqual(h.state.prefs,prefs,mode); assert.deepEqual(h.state.vault,vault,mode);
      assert.equal(h.state.journal,''); assert.equal(h.db.prepare('PRAGMA foreign_key_check').all().length,0); h.close();
    }
  });
  await test('capture refuses corrupt persisted UIIF data and cannot emit orphan snapshot rows',async()=>{
    const h=harness(); await h.init(); h.seed(); h.db.exec("UPDATE backpack_items SET raw_json='{}' WHERE kind='weapon'");
    await assert.rejects(h.service.buildBackupJson(),/itemId/);
    h.db.exec('PRAGMA foreign_keys=OFF'); h.db.prepare('UPDATE backpack_items SET raw_json=?,archive_id=999 WHERE kind=?').run(weapon,'weapon');
    await assert.rejects(h.service.buildBackupJson(),/存档归属/); h.close();
  });
  await test('production backup/UIIF/legacy pure model graph passes strict host types',strictModelTypes);
  console.log('backup-sqlite: PASS (production v7–v10 migration/rollback, lossless UIIF/draft/project time zone roundtrip, schema1–9 and legacy preservation)');
})().catch(error=>{console.error(error);process.exitCode=1;});
