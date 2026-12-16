// Execute production backup code with deterministic storage fault injection (no device/account data).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || 'typescript');
const base = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
const uiState = new Map();
let timerStops = 0, timerStarts = 0;
let db, prefs, vault, failTable, failVault, writes, prefsFail, sessionReloads, journal, commitError, fenceCalls, cancelCalls, fenceFailure, fenceWait, events, vaultWrites, rollbackError, cleanupError;
const clone = value => JSON.parse(JSON.stringify(value));
const columns = {
  user_accounts: ['id','mid','aid','is_oversea','display_nickname','avatar','created_at','is_selected','cookie_account_token','cookie_ltoken_ltuid','cookie_stoken_stuid'],
  user_game_roles: ['id','user_id','game_uid','region','nickname','level','is_default','is_chosen'],
  gacha_archives: ['id','uid','is_selected','timezone'], gacha_items:['id','archive_id','gacha_id','gacha_type','item_id','count','time','name','item_type','rank_type','schedule_id'],
  achievement_archives:['id','name','created_at','is_selected'], achievement_entries:['id','archive_id','ach_id','current','timestamp','status'],
  cultivate_projects:['id','name','created_at'], cultivate_entries:['id','project_id','avatar_id','name','icon','level','target_level','created_at','input_json'], cultivate_items:['id','entry_id','item_id','name','icon','count','finished'],
  cultivate_inventory:['project_id','item_id','count'],
  daily_notes:['id','user_id','uid','raw_json'], sign_in_info:['id','user_id'], act_calendar_entries:['id'], announcements:['id'],
  abyss_history:['schedule_id','raw_json'], role_combat_history:['schedule_id','raw_json'], hard_challenge_history:['schedule_id','raw_json'],
  challenge_records:['kind','uid','region','schedule_id','start_time','end_time','total_star','raw_json','record_time'],
  backpack_archives:['id','name','uid','is_selected','created_at','updated_at','source','document_json'],
  backpack_items:['archive_id','instance_id','item_id','kind','category','raw_json']
};
function rs(rows, names) { let index = -1; return { columnNames: names, goToNextRow:()=>++index < rows.length, goToFirstRow:()=>{index=0;return rows.length>0}, getValue:i=>rows[index][names[i]]??null, getLong:i=>Number(rows[index][names[i]]), getString:i=>String(rows[index][names[i]]), close(){} }; }
function query(data, sql) {
  if(sql.includes('SELECT marker FROM backup_recovery')) return rs(clone(data.backup_recovery),['marker']);
  if(sql.includes('MAX(value)')) return rs([{max_id:10}],['max_id']);
  const name = sql.match(/SELECT \* FROM (\w+)/)[1];
  return rs(sql.includes('LIMIT 0')?[]:clone(data[name]), columns[name]);
}
const store = { version:8, querySql:async sql=>query(db,sql), createTransaction: async()=> {
  events.push('transaction');
  const staged = clone(db);
  return { querySql:async sql=>query(staged,sql), delete:async pred=>{writes++;staged[pred.table]=[]}, insert:async(name,row)=>{writes++;if(name===failTable)throw Error('injected write failure'); staged[name].push(clone(row)); return row.id??0;}, commit:async()=>{db=staged;if(commitError)throw Error('commit status uncertain')}, rollback:async()=>{events.push('rollback');if(rollbackError)throw Error('rollback failure');if(commitError)throw Error('transaction already closed')} };
}};
const mocks = {
  '@kit.ArkData': {relationalStore:{TransactionType:{IMMEDIATE:1},RdbPredicates:class {constructor(table){this.table=table}}}},
  RelationalStoreHelper:{getStore:()=>store},
  TokenVault:{loadCookie:async id=>vault[id]??'',saveCookie:async(id,cookie)=>{vaultWrites++;events.push('vault');if(failVault)throw Error('injected vault failure');vault[id]=cookie},removeCookie:async id=>{if(cleanupError && id===1)throw Error('cleanup failure');delete vault[id]}},
  PreferencesStore:{KEY_CURRENT_USER_ID:'app.current_user_id',KEY_CURRENT_UID:'app.current_uid',exportPortable:()=>{events.push('preferences');return clone(prefs)},getBackupJournal:()=>journal,saveBackupJournal:async text=>{journal=text},replacePortable:async value=>{prefs=clone(value);if(prefsFail){prefsFail=false;throw Error('injected preference failure')}},getRefreshIntervalMinutes:()=>30,
    getReduceMotionEnabled:()=>prefs['app.reduce_motion']===true,
    getBackgroundImageType:()=>prefs['app.bg_image_type']??'local',
    getBackgroundFolderPath:()=>prefs['app.bg_folder_path']??'',
    getHomeActCalendar:()=>prefs['home.act_calendar_presented']??true,
    getHomeActPreview:()=>prefs['home.act_preview_enabled']??false },
  UiSurface:{publish(){uiState.set('materialMode',prefs['app.material.mode']??0);uiState.set('materialLevel',prefs['app.material.level']??-1)}},
  Motion:{setReducedMotion:enabled=>uiState.set('reduceMotion',enabled)},
  AppLocaleService:{applyCurrentPreference(){uiState.set('appliedLocale',prefs['app.help_locale']??'system');return true}},
  BackgroundMediaService:{changed(){uiState.set('backgroundMediaVersion',(uiState.get('backgroundMediaVersion')??0)+1)}},
  DailyNoteService:{getInstance:()=>({isTimerRunning:()=>true,stopAutoRefresh(){timerStops++;},startAutoRefresh(){timerStarts++;}})},
  UserService:{getInstance:()=>({beginLocalSessionReplacement:async()=>{fenceCalls++;events.push('fence');if(fenceWait)await fenceWait;if(fenceFailure)throw Error('invalidation failed');events.push('drained');return 42},cancelLocalSessionReplacement:revision=>{assert.equal(revision,42);assert.equal(journal,'');events.push('cancel');cancelCalls++},reloadLocalSession:async()=>{events.push('reload');sessionReloads++}})},
  Logger:{warn(){},info(){}}
};
function load(name) {
  const file=path.resolve(base,name.endsWith('.ets')?name:`${name}.ets`);
  if(cache.has(file))return cache.get(file);
  const output=ts.transpileModule(fs.readFileSync(file,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
  const module={exports:{}};
  const req=id=>{if(id==='@kit.ArkData')return mocks[id];const key=path.basename(id);if(mocks[key])return {[key]:mocks[key]};return load(path.relative(base,path.resolve(path.dirname(file),id)));};
  vm.runInNewContext(`(function(require,module,exports){${output}\n})`,{AppStorage:{get:key=>uiState.get(key),setOrCreate:(key,value)=>uiState.set(key,value)}})(req,module,module.exports);
  cache.set(file,module.exports);return module.exports;
}
const {BackupService}=load('service/BackupService');
const {BackupSnapshotValidator}=load('model/BackupSnapshot');
const {PreferencesStore}=load('data/prefs/PreferencesStore');
mocks.PreferencesStore.KEY_USER_ORDER=PreferencesStore.KEY_USER_ORDER;
mocks.PreferencesStore.parseUserOrder=PreferencesStore.parseUserOrder;
function reset(){
  timerStops=timerStarts=0;
  uiState.clear();
  db=Object.fromEntries(Object.keys(columns).map(name=>[name,[]]));
  db.backup_recovery=[];journal='';fenceCalls=0;cancelCalls=0;fenceFailure=false;fenceWait=undefined;events=[];vaultWrites=0;rollbackError=false;cleanupError=false;
  db.user_accounts=[{id:1,mid:'old-mid',aid:'old-aid',is_oversea:0,display_nickname:'fixture',avatar:'',created_at:1,is_selected:1,cookie_account_token:'',cookie_ltoken_ltuid:'',cookie_stoken_stuid:''}];
  db.user_game_roles=[{id:1,user_id:1,game_uid:'100000001',region:'cn_gf01',nickname:'fixture',level:1,is_default:1,is_chosen:1}];
  db.cultivate_projects=[{id:1,name:'fixture project',created_at:1}];
  db.cultivate_entries=[{id:1,project_id:1,avatar_id:10000046,name:'fixture draft',icon:'',level:20,target_level:90,created_at:1,input_json:' {"version":99,"exact":18446744073709551615} '}];
  db.challenge_records=[{kind:'abyss',uid:'100000001',region:'cn_gf01',schedule_id:1,start_time:1,end_time:2,total_star:36,raw_json:'{}',record_time:1}];
  prefs={'app.current_user_id':1,'app.current_uid':'100000001','theme.mode':'dark','dailynote.tracked_1':'["100000001"]'};
  vault={1:'fixture-old-cookie'};failTable='';failVault=false;writes=0;prefsFail=false;sessionReloads=0;commitError=false;
}
(async()=>{
 const local='installation.launched_builds_v1',legacyPair='app.update.launched_builds_v1';
 const installation=new Map([[local,'actual'],[legacyPair,'older'],['app.update.skipped','v2.0.1.0']]);
 PreferencesStore.prefs={getAllSync:()=>Object.fromEntries(installation),deleteSync:key=>installation.delete(key),
   putSync:(key,value)=>installation.set(key,value),flush:async()=>{}};
 assert.equal(BackupSnapshotValidator.portableKey(local),false);
 assert.deepEqual(clone(PreferencesStore.exportPortable()),{'app.update.skipped':'v2.0.1.0'});
 await PreferencesStore.replacePortable({[legacyPair]:'another device','app.update.skipped':'v2.0.0.0'});
 assert.equal(installation.get(local),'actual');assert.equal(installation.get(legacyPair),'older');
 assert.equal(installation.get('app.update.skipped'),'v2.0.0.0');
 const score='app.backpack.score_profiles.v1',choice='app.relic.score.option.10000002',other='app.relic.score.option.10000003';
 installation.set(score,'old');installation.set(other,'preset:1');
 let failScore=true;
 Object.assign(PreferencesStore.prefs,{hasSync:key=>installation.has(key),getSync:(key,fallback)=>installation.get(key)??fallback,
   flush:async()=>{if(failScore){failScore=false;installation.set(other,'preset:3');throw Error('disk failure');}}});
 await assert.rejects(PreferencesStore.saveImportedScores({[score]:'new',[choice]:'recommend',[other]:'preset:2'}),/保存失败/);
 assert.equal(installation.get(score),'old');assert.equal(installation.has(choice),false);assert.equal(installation.get(other),'preset:3');
 await assert.rejects(PreferencesStore.saveImportedScores({[score]:'new','app.current_uid':'100000001'}),/无效/);
 assert.equal(installation.get(score),'old');assert.equal(installation.has('app.current_uid'),false);
 await PreferencesStore.saveImportedScores({[score]:'new',[choice]:'preset:1'});
 assert.equal(installation.get(score),'new');assert.equal(installation.get(choice),'preset:1');
 PreferencesStore.prefs=undefined;
 const service=BackupService.getInstance();reset();
 const text=await service.buildBackupJson(); const snapshot=JSON.parse(text);
 assert.equal(snapshot.version,2);assert.equal(snapshot.schemaVersion,8);assert.equal(snapshot.tables.length,Object.keys(columns).length);
 assert.ok(!text.includes('\n  "tables"'),'a full backup does not add JSON indentation');
 for(const mode of ['cancel','stale','lost','exception','approve']){
  reset();let calls=0,owned=mode!=='stale',review;
  const result=await service.restoreFromText(text,async summary=>{
   calls++;review=clone(summary);
   assert.equal(timerStops,0);assert.equal(fenceCalls,0);assert.equal(writes,0);assert.equal(vaultWrites,0);
   if(mode==='lost')owned=false;
   if(mode==='exception')throw Error('dialog closed');
   summary.accounts=444; // No access to or influence over the validated rows.
   return mode!=='cancel';
  },()=>owned);
  assert.equal(calls,mode==='stale'?0:1);assert.equal(result.ok,mode==='approve');
  if(review){
   assert.deepEqual(review,{version:2,schema:8,exportedAt:snapshot.exportedAt,accounts:1,wishes:0,
    achievements:0,projects:1,challenges:1,backpackItems:0,characterArchives:-1});
   assert.doesNotMatch(JSON.stringify(review),/fixture|100000001|cookie|mid|settings/i);
  }
  if(mode!=='approve'){
   assert.equal(result.cancelled,mode!=='exception');assert.equal(fenceCalls,0);
   assert.equal(timerStops,0);assert.equal(timerStarts,0);assert.equal(writes,0);assert.equal(vaultWrites,0);
   assert.equal(journal,'');assert.deepEqual(events,[]);
  }else{assert.equal(timerStops,1);assert.equal(db.user_accounts.length,1);assert.equal(sessionReloads,1);}
 }
 reset();let invalidDialog=0;
 const invalid=await service.restoreFromText('{"app":"invalid"}',async()=>{invalidDialog++;return true;});
 assert.equal(invalid.ok,false);assert.equal(invalidDialog,0);assert.equal(timerStops,0);assert.equal(writes,0);
 for(const key of ['app.device_id','app.device_fp','app.cookie','authkey','theme.password'])assert.equal(BackupSnapshotValidator.portableKey(key),false);
 for(const mutate of [s=>delete s.tables,s=>s.version=99,s=>s.schemaVersion=99,s=>s.tables.pop(),s=>s.credentials=[],s=>s.preferences['app.device_id']='forbidden',s=>s.tables[0].rows[0].unexpected='field',s=>s.tables.find(t=>t.name==='user_game_roles').rows[0].user_id=999]){
  reset();const bad=clone(snapshot);mutate(bad);const before=clone(db);const result=await service.restoreFromText(JSON.stringify(bad));assert.equal(result.ok,false);assert.equal(writes,0);assert.deepEqual(db,before);assert.equal(vault[1],'fixture-old-cookie');assert.equal(fenceCalls,0,'invalid backup never fences session');
 }
 reset();fenceFailure=true;const noFence=await service.restoreFromText(text);assert.equal(noFence.ok,false);assert.equal(fenceCalls,1);assert.equal(writes,0);assert.equal(vaultWrites,0);assert.equal(cancelCalls,0);assert.deepEqual(events,['fence']);
 reset();let releaseFence;fenceWait=new Promise(resolve=>{releaseFence=resolve});const waiting=service.restoreFromText(text);while(fenceCalls===0)await new Promise(resolve=>setImmediate(resolve));assert.equal(writes,0);assert.equal(vaultWrites,0);assert.deepEqual(events,['fence']);releaseFence();assert.equal((await waiting).ok,true);assert.ok(events.indexOf('drained')<events.indexOf('preferences'));assert.ok(events.indexOf('preferences')<events.indexOf('transaction'));assert.ok(events.indexOf('transaction')<events.indexOf('vault'));assert.equal(cancelCalls,0);assert.equal(events.at(-1),'reload');
 reset();failTable='user_game_roles';assert.equal((await service.restoreFromText(text)).ok,false);assert.equal(cancelCalls,1);assert.ok(events.indexOf('rollback')<events.indexOf('cancel'));
 reset();failTable='user_game_roles';rollbackError=true;assert.equal((await service.restoreFromText(text)).ok,false);assert.equal(cancelCalls,0);assert.notEqual(journal,'');
 reset();cleanupError=true;
 const oldDataRevision=uiState.get('restoredPreferencesVersion')??0;
 const oldAchievementRevision=uiState.get('achievementDataVersion')??0;
 assert.equal((await service.restoreFromText(text)).ok,true);assert.equal(cancelCalls,0);assert.notEqual(journal,'');assert.equal(sessionReloads,0);
 assert.equal(uiState.get('restoredPreferencesVersion'),oldDataRevision+1,'a committed replacement invalidates old local views even if cleanup fails');
 assert.equal(uiState.get('achievementDataVersion'),oldAchievementRevision+1);
 cleanupError=false;await service.recoverInterruptedRestore();assert.equal(journal,'');assert.equal(sessionReloads,1);
 reset();failVault=true;assert.equal((await service.restoreFromText(text)).ok,false);assert.equal(writes,0);assert.equal(vault[1],'fixture-old-cookie');
 reset();const old=clone(db);failTable='user_game_roles';assert.equal((await service.restoreFromText(text)).ok,false);assert.deepEqual(db,old);assert.deepEqual(vault,{1:'fixture-old-cookie'});
 reset();const oldPrefs=clone(prefs);prefsFail=true;assert.equal((await service.restoreFromText(text)).ok,false);assert.deepEqual(prefs,oldPrefs);assert.equal(db.user_accounts[0].id,1);assert.deepEqual(vault,{1:'fixture-old-cookie'});
 reset();assert.equal((await service.restoreFromText(text)).ok,true);assert.equal(db.user_accounts[0].id,11);assert.equal(db.user_game_roles[0].user_id,11);assert.equal(vault[11],'fixture-old-cookie');assert.equal(vault[1],undefined);assert.equal(prefs['app.current_user_id'],11);assert.equal(prefs['dailynote.tracked_11'],'["100000001"]');assert.equal(prefs['dailynote.tracked_1'],undefined);assert.equal(db.challenge_records[0].total_star,36);assert.equal(db.cultivate_projects[0].name,'fixture project');assert.equal(db.cultivate_entries[0].input_json,snapshot.tables.find(t=>t.name==='cultivate_entries').rows[0].input_json);assert.equal(sessionReloads,1);
 reset();
 const reordered=clone(snapshot);
 const accounts=reordered.tables.find(table=>table.name==='user_accounts').rows;
 accounts.push({...accounts[0],id:2,mid:'second-mid',aid:'second-aid',is_selected:0});
 reordered.credentials.push({userId:2,cookie:'fixture-second-cookie'});
 reordered.preferences['app.user_order']='[2,99,1,2,"3",0]';
 assert.equal((await service.restoreFromText(JSON.stringify(reordered))).ok,true);
 assert.equal(prefs['app.user_order'],'[12,11]');
 assert.equal(prefs['app.current_user_id'],11);
 assert.equal(JSON.parse(await service.buildBackupJson()).preferences['app.user_order'],'[12,11]');
 reset();const legacy={app:'snaphutao-harmonyos-backup',version:1,users:[],gacha:[],achievements:[],prefs:{themeMode:'system',refreshInterval:30,autoRefresh:true,ambientStrength:0.25,dailyBgEnabled:true,bgImageType:'none',bgFolderPath:'',geetestUrl:'',currentUid:''}};
 let summaryV1;
 const cancelled=await service.restoreFromText(JSON.stringify(legacy),async summary=>{summaryV1=clone(summary);return false;});
 assert.equal(cancelled.cancelled,true);assert.equal(summaryV1.version,1);assert.equal(summaryV1.accounts,0);
 for(const key of ['projects','challenges','backpackItems','characterArchives'])assert.equal(summaryV1[key],-1);
 assert.equal((await service.restoreFromText(JSON.stringify(legacy))).ok,true);assert.equal(db.user_accounts.length,0);assert.equal(db.cultivate_projects.length,1);assert.equal(db.cultivate_entries[0].input_json,snapshot.tables.find(t=>t.name==='cultivate_entries').rows[0].input_json);assert.equal(db.challenge_records.length,1);assert.equal(prefs['app.current_uid'],'');
 reset();delete legacy.gacha;assert.equal((await service.restoreFromText(JSON.stringify(legacy))).ok,false);assert.equal(writes,0);
 reset();commitError=true;const uncertain=await service.restoreFromText(text);
 assert.equal(uncertain.ok,false);assert.equal(db.user_accounts[0].id,11);assert.equal(vault[11],'fixture-old-cookie');assert.equal(vault[1],'fixture-old-cookie');assert.notEqual(journal,'');
 assert.equal((await service.restoreFromText(text)).ok,false);commitError=false;await service.recoverInterruptedRestore();assert.equal(vault[11],'fixture-old-cookie');assert.equal(vault[1],undefined);assert.equal(journal,'');
 reset();const oldRecoveryPrefs=clone(prefs);const nextRecoveryPrefs={'app.current_user_id':11,'theme.mode':'light','app.help_locale':'fr','app.material.mode':1,'app.material.level':2};
 journal=JSON.stringify({marker:'fixture-commit',oldPreferences:oldRecoveryPrefs,nextPreferences:nextRecoveryPrefs,oldUsers:[1],newUsers:[11]});
 vault[11]='fixture-staged';prefs=clone(nextRecoveryPrefs);await service.recoverInterruptedRestore();
 assert.deepEqual(prefs,oldRecoveryPrefs);assert.equal(vault[11],undefined);assert.equal(vault[1],'fixture-old-cookie');assert.equal(journal,'');
 assert.equal(uiState.get('appliedLocale'),oldRecoveryPrefs['app.help_locale']??'system');
 assert.equal(uiState.get('restoredPreferencesVersion'),1);
 reset();journal=JSON.stringify({marker:'fixture-commit',oldPreferences:oldRecoveryPrefs,nextPreferences:nextRecoveryPrefs,oldUsers:[1],newUsers:[11]});
 db.backup_recovery=[{id:1,marker:'fixture-commit'}];vault[11]='fixture-staged';await service.recoverInterruptedRestore();
 assert.deepEqual(prefs,nextRecoveryPrefs);assert.equal(vault[1],undefined);assert.equal(vault[11],'fixture-staged');assert.equal(journal,'');
 assert.equal(uiState.get('appliedLocale'),'fr');assert.equal(uiState.get('materialMode'),1);assert.equal(uiState.get('materialLevel'),2);
 assert.equal(uiState.get('restoredPreferencesVersion'),1);
 console.log('backup-roundtrip: PASS (complete snapshot, legacy, schema/shape/ref rejection, credential staging, transactional and preference failure recovery, account and order remap)');
})().catch(error=>{console.error(error);process.exitCode=1});
