const assert = require('node:assert/strict');
const { test } = require('node:test');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const { make, uid, guid, uri, cursor, date, ids, read } = require('./helpers/windows-archive.cjs');
const defer = () => { let resolve; const promise=new Promise(done=>{resolve=done;});return {resolve,promise}; };
const select = (h,n) => h.model.prepare(h.model.archives.find(a=>a.id===guid(n)).key());

test('the settings sheet owns one temporary picker grant and separates review from confirmation',()=>{
  const settings=read('pages/SettingPage'), panel=read('components/WindowsImportPanel');
  assert.ok(settings.includes('.bindSheet($$this.showWindowsImport, this.windowsImportSheet(),'));
  assert.match(settings,/windowsImportSheet\(\) \{\s*WindowsImportPanel\(\)/);
  assert.match(panel,/options\.maxSelectNumber = 1/);
  assert.match(panel,/options\.fileSuffixFilters = \['SQLite\|\.db'\]/);
  assert.match(panel,/Number\(area\.width\) >= 840/);
  assert.match(panel,/LazyForEach\(this\.rows/);
  assert.match(panel,/this\.vm\.prepare\(key\)/);
  assert.match(panel,/this\.vm\.confirm\(\)/);
  assert.match(panel,/aboutToDisappear\(\): void \{[^}]*this\.vm\.detach\(\)/);
  assert.doesNotMatch(panel,/relationalStore|http\.|\.querySql|fileIo\.|\.persistPermission/);
});

test('large settings sheets use the content width and revert to the native phone width when resized',()=>{
  const source=read('pages/SettingPage');
  const start=source.indexOf('  private setContentWidth(');
  assert.ok(start>0);
  const method=source.slice(start,source.indexOf('\n  }',start)+4);
  const result=ts.transpileModule('class Page { '+method+' } out=Page;',{
    compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(result.diagnostics.length,0);const scope={out:undefined};
  vm.runInNewContext(result.outputText,scope);const page=new scope.out();
  for(const [width,expected] of [[419,0],[839.9,0],[840,840],[929.7,929],[1840,1040],[720,0]]){
    page.setContentWidth(width);assert.equal(page.transferWidth,expected);assert.equal(page.showGroupIndex,width>=840);
  }
  assert.equal((source.match(/width: this\.transferWidth \|\| undefined/g)||[]).length,2);
});

test('a recycled picker row binds its current title and counts to the same archive as the preview', async () => {
  const h=make(),panel=read('components/WindowsImportPanel');
  // The host does not implement ArkUI dependency tracking. Keep both calls on the same bound builder.
  assert.ok(panel.includes('function WindowsArchiveCounts($$: WindowsArchiveCountsOptions)'));
  assert.ok(panel.includes('WindowsArchiveCounts({ archive: this.archive })'));
  assert.ok(panel.includes('WindowsArchiveCounts({ archive: this.vm.selected })'));
  const counts=panel.slice(panel.indexOf('function WindowsArchiveCounts('),panel.indexOf('@Reusable'));
  for(const field of ['kind','title','count','extra','materials','timezone'])assert.ok(counts.includes('$$.archive.'+field));
  const begin=panel.indexOf('export struct WindowsArchiveRow');
  const end=panel.indexOf('  build() {',begin);
  assert.ok(begin>=0 && end>begin);
  const row=panel.slice(begin,end).replace('export struct','export class')+'}';
  const output=ts.transpileModule(row,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
  assert.equal(output.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(output.outputText,{exports,StorageProp:()=>()=>{},Prop(){},WindowsArchive:h.WindowsArchive});
  const component=new exports.WindowsArchiveRow(), activations=[];
  h.seed();await h.choose();
  const first=h.model.archives.find(a=>a.id===guid(1)),next=h.model.archives.find(a=>a.id===guid(4));
  assert.equal(first.kind,next.kind,'the native list recycles within one archive kind');
  component.aboutToReuse({archive:first,onChoose:()=>assert.fail('stale callback')});
  assert.equal(component.archive.title,uid);assert.equal(component.archive.count,3);
  let preparation;
  component.aboutToReuse({archive:next,onChoose:key=>{activations.push(key);preparation=h.model.prepare(key);}});
  component.choose();await preparation;
  assert.equal(component.archive.title,'1500000001');assert.equal(component.archive.count,0);assert.equal(component.archive.extra,1);
  assert.deepEqual(activations,[next.key()]);assert.equal(h.model.selected,next);
  assert.equal(h.model.selected.matches(component.archive),true);assert.equal(h.state.begins,0);h.close();
});

test('a duplicate picker or confirmation tap cannot steal the pending operation’s list refresh', async () => {
  const h = make(), source = read('components/WindowsImportPanel');
  h.seed();
  const start = source.indexOf('  private async sync('), end = source.indexOf('  private split()', start);
  assert.ok(start > 0 && end > start);
  const compiled = ts.transpileModule('class Panel {\n' + source.slice(start, end) + '\n} result = Panel;', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
  });
  assert.equal(compiled.diagnostics.length, 0);
  const env = { result: undefined, ScrollAlign: { START: 0 } };
  vm.runInNewContext(compiled.outputText, env);
  const lists = [];
  const panel = Object.assign(new env.result(), {
    vm: h.model, generation: 0, attached: true, wide: false, scroller: { scrollToIndex() {} },
    rows: { notifyDataReload: items => lists.push(Array.from(items, item => item.key())) },
  });
  const file = defer();
  const picking = panel.sync(() => h.model.choose(() => file.promise));
  await panel.sync(() => assert.fail('the picker is already open'));
  assert.equal(lists.length, 0);
  file.resolve(uri); await picking;
  assert.equal(lists.length, 1); assert.equal(lists[0].length, 3);
  const selected = lists[0][0];
  await panel.sync(() => h.model.prepare(selected));
  assert.equal(h.model.selected.key(), selected);
  const saving = panel.sync(() => h.model.confirm());
  await panel.sync(() => assert.fail('the preview is already saving'));
  await saving;
  assert.equal(h.state.commits, 1);
  assert.deepEqual(lists.at(-1), lists[0].filter(key => key !== selected));
  const late = defer(), abandoned = panel.sync(() => h.model.choose(() => late.promise));
  panel.cancel();
  await panel.sync(() => h.model.choose(async () => uri));
  const afterReselect = lists.length;
  late.resolve(uri); await abandoned;
  assert.equal(lists.length, afterReselect); assert.deepEqual(lists.at(-1), lists[0]);
  h.close();
});

test('read-only Windows picker and guarded catalog reject foreign, partial, unsupported or modified sources',async()=>{
  const h=make(),{model:m,I,w,source}=h;
  for(const path of ['https://example.invalid/a.db','file://docs/a.db','file://docs/Download/a.json',
    'file://docs/Download/a.db?ref=1','file://docs/Download/dir%2F..%2Fa.db','file://docs/Download/%00a.db']){
    await m.choose(async()=>path);assert.equal(m.issue,I.File);assert.equal(w.handles,0);
  }
  for(const change of [{magic:'not sqlite'},{size:128},{size:8193},{pageSize:513},{shortRead:true},{cannotOpen:true}]){
    const prev={...w};Object.assign(w,change);await h.choose();assert.equal(m.issue,I.File);
    for(const key of Object.keys(change))w[key]=prev[key];
    h.resources();
  }
  w.size=536870913;await h.choose();assert.equal(m.issue,I.TooLarge);w.size=8192;
  await h.choose();assert.equal(m.issue,I.Empty);h.seed();await h.choose();
  assert.equal(m.issue,I.None);assert.equal(m.skipped,2);assert.equal(w.tables.length,0);
  assert.deepEqual(Array.from(m.archives,a=>[a.title,a.count,a.extra]),[[uid,3,1],['1500000001',0,1],['原档',3,0]]);
  assert.equal(h.state.begins,0);w.change++;await select(h,1);
  assert.equal(m.issue,I.Changed);assert.equal(m.archives.length,0);assert.equal(h.state.begins,0);
  await h.choose();source.prepare('UPDATE gacha_archives SET Uid=? WHERE InnerId=?').run('100000002',guid(1));
  await select(h,1);assert.equal(m.issue,I.Changed);assert.equal(m.selected,undefined);
  source.exec("INSERT INTO __EFMigrationsHistory VALUES ('20990101000000_future','12.0')");
  await h.choose();assert.equal(m.issue,I.Schema);
  source.prepare('DELETE FROM __EFMigrationsHistory WHERE MigrationId > ?').run(ids[41]);
  await h.choose();assert.equal(m.issue,I.None);
  source.prepare('DELETE FROM __EFMigrationsHistory WHERE MigrationId=?').run(ids[5]);await h.choose();
  assert.equal(m.issue,I.Schema);source.prepare('INSERT INTO __EFMigrationsHistory VALUES (?,?)').run(ids[5],'10');
  source.exec('ALTER TABLE achievements RENAME TO original;CREATE VIEW achievements AS SELECT * FROM original');
  await h.choose();assert.equal(m.issue,I.Schema);assert.equal(h.state.begins,0);h.close();
});

test('wish and UGC cursors retain 64-bit precision, server date, raw pool, and separate namespaces through UIGF',async()=>{
  const h=make(),{model:m,I,w}=h;h.seed();await h.choose();await select(h,1);
  assert.equal(m.issue,I.None);assert.equal(m.selected.title,uid);assert.equal(m.duplicates,1);
  assert.deepEqual([m.incoming,m.present],[3,0]);
  assert.equal(h.state.begins,0);assert.equal(h.snapshot().items.length,0);h.resources();
  const before=w.opened;h.source.exec('UPDATE gacha_items SET ItemId=9999');w.change++;
  await Promise.all([m.confirm(),m.confirm()]);
  assert.equal(w.opened,before,'confirmation must use the retained and verified snapshot');
  assert.equal(m.result.inserted,3);assert.equal(m.result.skipped,1);assert.equal(h.state.commits,1);
  assert.deepEqual([...w.observed.keys()],['gachaDataVersion']);assert.equal(m.archives.length,2);
  const snapshot=h.snapshot();assert.equal(snapshot.archives.length,1);assert.equal(snapshot.archives[0].is_selected,0);
  const items=snapshot.items.sort((a,b)=>a.gacha_type-b.gacha_type);
  assert.deepEqual(items.map(row=>[row.gacha_type,row.gacha_id,row.name,row.rank_type,row.schedule_id]),[
    [302,'12','风鹰剑',5,0],[400,cursor,'琴',5,0],[20022,cursor,'强曜片形',5,9931]]);
  assert.ok(items.every(row=>row.time==='2026-11-01 09:03:01'));
  const exported=JSON.parse(await h.service.buildExportJson([uid],'v4.2'));
  const second=exported.hk4e[0].list.find(item=>item.id===cursor);
  assert.equal(second.gacha_type,'400');assert.equal(second.uigf_gacha_type,'301');
  assert.equal(exported.hk4e_ugc[0].list[0].id,cursor);
  assert.equal(exported.hk4e_ugc[0].list[0].schedule_id,'9931');
  await h.choose();await select(h,4);await m.confirm();assert.equal(m.result.inserted,1);
  assert.equal(h.snapshot().archives.length,2);
  assert.deepEqual(w.tables,['avatar_meta.json','weapon_meta.json','BeyondItem.json']);
  assert.equal(h.state.wishRequests.length,0);h.close();
});

test('legacy Windows query defaults preserve raw pools and UID boundaries without modifying either source table', async () => {
  const h = make(), { source, model: m, I } = h;
  h.seed();
  // AddGachaQueryType left old regular rows at zero. AddBeyondGachaItemQueryType backfilled only
  // the four event subtypes. Model INTEGER and TEXT storage explicitly, since INTEGER affinity
  // would otherwise convert a bound "0" to a number before the reader sees it.
  source.exec(`
    UPDATE gacha_items SET QueryType = 0;
    ALTER TABLE beyond_gacha_items RENAME TO before_query_migration;
    CREATE TABLE beyond_gacha_items AS
      SELECT InnerId, ArchiveId, GachaType, CAST(CASE WHEN GachaType = 1000 THEN 0 ELSE QueryType END AS TEXT) AS QueryType,
             Id, ItemId, Time, ScheduleId, IsUp FROM before_query_migration;`);
  source.prepare('INSERT INTO beyond_gacha_items VALUES (?,?,?,?,?,?,?,?,?)').run(
    guid(21), guid(1), 2000, '0', 23, 250001, date, 145, 0);
  const defaults = () => [
    source.prepare('SELECT COUNT(*) AS n FROM gacha_items WHERE QueryType = 0 AND typeof(QueryType) = ?').get('integer').n,
    source.prepare('SELECT COUNT(*) AS n FROM beyond_gacha_items WHERE QueryType = ? AND typeof(QueryType) = ?').get('0', 'text').n,
  ];
  assert.deepEqual(defaults(), [4, 2]);
  await h.choose();
  await select(h, 1);
  assert.equal(m.issue, I.None);
  assert.equal(m.selected.title, uid);
  assert.equal(m.duplicates, 1);
  assert.equal(h.state.begins, 0);
  await m.confirm();
  assert.equal(m.result.inserted, 4);
  assert.equal(m.result.skipped, 1);
  await select(h, 4);
  assert.equal(m.selected.title, '1500000001');
  await m.confirm();
  assert.equal(m.result.inserted, 1);
  const exported = JSON.parse(await h.service.buildExportJson([uid, '1500000001'], 'v4.2'));
  const regular = exported.hk4e.find(archive => String(archive.uid) === uid);
  assert.deepEqual(regular.list.map(row => [row.gacha_type, row.uigf_gacha_type]).sort(),
    [['302', '302'], ['400', '301']]);
  const ugc = owner => exported.hk4e_ugc.find(archive => String(archive.uid) === owner).list;
  assert.deepEqual(ugc(uid).map(row => [row.id, row.op_gacha_type, row.schedule_id]).sort(),
    [['23', '2000', '145'], [cursor, '20022', '9931']]);
  assert.deepEqual(ugc('1500000001').map(row => [row.id, row.op_gacha_type]), [[cursor, '1000']]);
  assert.deepEqual(defaults(), [4, 2]);
  assert.equal(h.state.wishRequests.length, 0);
  h.close();
});

test('Windows and UIGF previews share one versioned item catalog and never retain source records across versions',async()=>{
  const h=make();h.seed();await h.choose();await select(h,1);
  assert.equal(h.model.issue,h.I.None);
  const initial=['avatar_meta.json','weapon_meta.json','BeyondItem.json'];
  assert.deepEqual(h.w.tables,initial);
  const model=new h.Model();
  const input=JSON.stringify({info:{version:'v4.2'},hk4e:[{uid,timezone:8,list:[
    {id:cursor,gacha_type:'302',item_id:'11501',time:'2026-11-01 09:03:01'}]}]});
  assert.equal(await model.prepareImport(input),true);
  assert.equal(model.preparedImport.select().get(uid)[0].rankType,5);
  assert.equal(model.importPreview.restoredRanks,1);
  assert.deepEqual(h.w.tables,initial);
  h.w.version='changed';h.w.failMeta=true;
  await assert.rejects(model.prepareImport(input),/图鉴/);
  assert.equal(model.preparedImport,undefined);assert.equal(h.state.begins,0);
  assert.deepEqual(h.w.tables,[...initial,'avatar_meta.json']);
  h.close();
});

test('Windows wishes never choose the first matching metadata family or persist fields that cannot be exported', async () => {
  const h = make(), { model: m, I } = h;
  h.seed(); await h.choose();
  const original = h.state.readCatalog;
  h.state.readCatalog = async name => {
    if (name !== 'weapon_meta.json') return original(name);
    if (h.w.version === 'collision') {
      return JSON.stringify([{ id: 11501, name: 'Weapon', rankLevel: 5 }, { id: 10000003, name: 'Conflicting weapon', rankLevel: 5 }]);
    }
    return JSON.stringify([{ id: 11501, name: 'w'.repeat(4097), rankLevel: 5 }]);
  };
  for (const version of ['collision', 'oversize']) {
    h.w.version = version;
    await select(h, 1);
    assert.equal(m.issue, I.Metadata);
    assert.equal(m.selected, undefined);
    assert.equal(h.state.begins, 0);
  }
  h.state.readCatalog = original;
  h.w.version = 'fixed';
  await select(h, 1);
  assert.equal(m.issue, I.None);
  assert.equal(m.selected.title, uid);
  h.close();
});

test('existing records merge across gaps, repeats are idempotent, and conflicting rows roll back the whole UID',async()=>{
  const h=make(),{model:m,I}=h;h.seed();await h.choose();await select(h,1);await m.confirm();
  await h.choose();await select(h,1);assert.deepEqual([m.incoming,m.present,m.duplicates],[0,3,1]);await m.confirm();
  assert.equal(m.result.inserted,0);assert.equal(m.result.skipped,4);
  h.addWish('100');await h.choose();await select(h,1);assert.deepEqual([m.incoming,m.present,m.duplicates],[1,3,1]);
  await m.confirm();assert.equal(m.result.inserted,1);
  const initial=h.snapshot();
  h.addWish('101');h.source.exec('UPDATE gacha_items SET ItemId=11502 WHERE Id=12');
  const transactions=h.state.begins;
  await h.choose();await select(h,1);assert.equal(m.issue,I.Conflict);assert.equal(m.selected,undefined);
  await m.confirm();assert.equal(h.state.begins,transactions,'known conflicts fail on preview before any write');
  assert.deepEqual(h.snapshot(),initial);
  m.dismissPreview();h.addWish('100',400,10000016);await h.choose();await select(h,1);
  assert.equal(m.issue,I.Conflict);assert.equal(m.selected,undefined);assert.deepEqual(h.snapshot(),initial);
  h.close();
});

test('Windows wish import can cancel after a committed-to-transaction batch and retry without the selected source',async()=>{
  const h=make(),{model:m,I,w}=h;h.seed();
  for(let id=100;id<608;id++)h.addWish(String(id));
  await h.choose();await select(h,1);const opens=w.opened;
  assert.equal(m.incoming,511);
  let cancellable=false;
  h.state.afterBatch=async()=>{
    cancellable=m.canCancelWrite();m.cancelImportWrite();
  };
  await m.confirm();
  assert.equal(cancellable,true);assert.equal(m.issue,I.Cancelled);assert.equal(m.canConfirm(),true);
  assert.equal(h.state.rollbacks,1);assert.deepEqual(h.snapshot(),{archives:[],items:[]});
  assert.equal(w.observed.has('gachaDataVersion'),false);assert.equal(m.writeStatus,undefined);
  h.state.afterBatch=undefined;w.change++;
  h.state.beforeCommit=()=>{assert.equal(m.canCancelWrite(),false);m.cancelImportWrite();};
  await m.confirm();
  assert.equal(m.result.inserted,511);assert.equal(h.state.commits,1);
  assert.deepEqual(h.state.ownedBatches,[500,500,11]);assert.equal(w.opened,opens);h.close();
});

test('achievement import preserves progress, status, epoch and the year-1 sentinel in a new unselected archive',async()=>{
  const h=make(),{model:m,w}=h;h.seed();
  h.db.exec("INSERT INTO achievement_archives VALUES(5,'原档',1,11),(6,'原档 (2)',0,12)");
  await h.choose();await select(h,6);assert.equal(m.completed,2);assert.equal(w.tables.length,0);h.resources();
  await m.confirm();assert.equal(m.result.title,'原档 (3)');assert.equal(m.result.inserted,3);
  assert.equal(h.db.prepare('SELECT id FROM achievement_archives WHERE is_selected=1').get().id,5);
  const repo=h.load('data/repo/AchievementRepo').AchievementRepo;
  const rows=await repo.getRecords(7);
  assert.equal(rows.size,3);assert.equal(rows.get(89999).current,30);assert.equal(rows.get(89999).status,1);
  assert.equal(rows.get(89999).timestamp,-62135596800);assert.equal(rows.get(89998).status,2);
  assert.equal(rows.get(89998).current,4294967295);
  assert.equal(rows.get(89998).timestamp,Date.parse('2026-11-01T01:03:01Z')/1000);
  assert.equal(rows.get(89997).status,3);assert.equal(rows.get(89997).timestamp,0);
  assert.deepEqual([...w.observed.keys()],['achievementDataVersion']);h.close();
});

const season=(id,extra={})=>({schedule_id:id,start_time:'1793500800',end_time:1796092799,...extra});
const abyssPeriod=id=>({...season(id),max_floor:'12-3',total_star:36,is_unlock:true,floors:[]});
const theaterPeriod=id=>({schedule:season(id),has_data:true,has_detail_data:true,
  stat:{medal_num:8,max_round_id:10},detail:{rounds_data:[{round_id:1,is_get_medal:true}]}});
const hardPeriod=id=>({schedule:season(id,{name:'挑战'}),single:{has_data:true,best:{difficulty:5,second:68}},
  mp:{has_data:true,best:{difficulty:4,second:81}},blings:[]});
const choosePeriod=(h,kind,owner=uid)=>h.model.prepare(h.model.archives.find(a=>a.title===owner && a.kind===kind).key());

test('Windows histories preserve period identity, raw details and owner boundaries and never replace a local result',async()=>{
  const h=make(),{source,db,model:m,K,I}=h;
  const abyss=source.prepare('INSERT INTO spiral_abysses VALUES(?,?,?,?)');
  for(const id of [34,35])abyss.run(guid(900+id),uid,id,JSON.stringify(abyssPeriod(id)));
  abyss.run(guid(999),uid,35,JSON.stringify(abyssPeriod(35)));
  abyss.run(guid(1000),'700000001',34,JSON.stringify(abyssPeriod(34)));
  source.prepare('INSERT INTO role_combats VALUES(?,?,?,?)').run(guid(1001),uid,34,JSON.stringify(theaterPeriod(34)));
  source.prepare('INSERT INTO hard_challenges VALUES(?,?,?,?)').run(guid(1002),'1500000001',34,JSON.stringify(hardPeriod(34)));
  const prior=db.prepare('INSERT INTO challenge_records(kind,uid,region,schedule_id,raw_json) VALUES(?,?,?,?,?)');
  prior.run('abyss',uid,'cn_gf01',34,'original');prior.run('abyss','100000004','cn_gf01',35,'other owner');
  prior.run('hard_challenge','1500000001','cn_gf01',34,'other region');
  await h.choose();assert.equal(m.issue,I.None);assert.equal(m.archives.length,3);assert.equal(m.skipped,1);
  assert.equal(new Set(m.archives.map(a=>a.key())).size,3);
  await choosePeriod(h,K.Abyss);assert.equal(m.selected.count,3);assert.equal(m.duplicates,1);assert.equal(h.state.begins,0);
  assert.deepEqual([m.incoming,m.present],[1,1]);
  await m.confirm();assert.equal(m.issue,I.None);assert.equal(m.result.inserted,1);assert.equal(m.result.skipped,2);
  const repo=h.load('data/repo/SpiralAbyssRepo').SpiralAbyssRepo;
  const rows=await repo.listHistory(uid,'cn_gf01');
  assert.equal(rows.length,2);assert.equal(rows[0].scheduleId,35);assert.equal(rows[0].totalStar,36);
  assert.equal(rows[0].startTime,1793500800000);assert.equal(rows[0].endTime,1796092799000);
  assert.equal(rows[0].recordTime,0);assert.deepEqual(JSON.parse(rows[0].rawJson),abyssPeriod(35));
  assert.equal(rows[1].rawJson,'original');assert.equal(await repo.getRawJson('100000004','cn_gf01',35),'other owner');
  await choosePeriod(h,K.Theater);await m.confirm();assert.equal(m.result.inserted,1);
  const theaterRaw=await h.load('data/repo/RoleCombatRepo').RoleCombatRepo.getRawJson(uid,'cn_gf01',34);
  const theater=h.load('model/RoleCombat').RoleCombatRoot.dataItemFromJson(JSON.parse(theaterRaw));
  assert.equal(theater.stat.medalNumber,8);assert.equal(theater.detail.roundsData[0].roundId,1);
  await choosePeriod(h,K.HardChallenge,'1500000001');await m.confirm();assert.equal(m.result.inserted,1);
  const hardRepo=h.load('data/repo/HardChallengeRepo').HardChallengeRepo;
  const raw=await hardRepo.getRawJson('1500000001','cn_qd01',34);
  assert.equal(await hardRepo.getRawJson('1500000001','cn_gf01',34),'other region');
  const hard=h.load('model/HardChallenge').HardChallengeRoot.fromJson(JSON.parse(raw));
  assert.equal(hard.data.single.best.second,68);assert.equal(hard.data.mp.best.second,81);
  assert.equal(hard.data.schedule[0].scheduleId,34);assert.equal(hard.periods.length,1);
  const published=h.w.observed.get('challengeDataVersion');
  await h.choose();await choosePeriod(h,K.Theater);await m.confirm();assert.equal(m.result.inserted,0);
  assert.equal(h.w.observed.get('challengeDataVersion'),published);assert.equal(h.state.wishRequests.length,0);
  h.close();
});

test('Windows merge confirmation detects changed local wish and challenge identities without touching other archives', async()=>{
  const h=make(), { model:m, K, I }=h;
  h.seed();
  const put=h.source.prepare('INSERT INTO spiral_abysses VALUES(?,?,?,?)');
  for(const id of [31,32]) put.run(guid(900+id),uid,id,JSON.stringify(abyssPeriod(id)));
  const local=h.db.prepare('INSERT INTO challenge_records(kind,uid,region,schedule_id,raw_json) VALUES(?,?,?,?,?)');
  local.run('abyss',uid,'cn_gf01',31,'old result');
  await h.choose(); await select(h,1); assert.deepEqual([m.incoming,m.present],[3,0]);
  await h.repo.getOrCreateArchive(uid);
  const before=h.snapshot(); await m.confirm();
  assert.equal(m.issue,I.LocalChanged); assert.equal(m.selected,undefined);
  assert.deepEqual(h.snapshot(),before); assert.equal(h.state.rollbacks,1);
  await select(h,1); await m.confirm(); assert.equal(m.result.inserted,3);
  await choosePeriod(h,K.Abyss);assert.deepEqual([m.incoming,m.present],[1,1]);
  h.db.exec('UPDATE challenge_records SET schedule_id=32 WHERE schedule_id=31');
  await m.confirm(); assert.equal(m.issue,I.LocalChanged);assert.equal(m.selected,undefined);
  assert.deepEqual(h.db.prepare('SELECT schedule_id FROM challenge_records').all().map(r=>r.schedule_id),[32]);
  assert.equal(h.w.observed.has('challengeDataVersion'),false);
  await choosePeriod(h,K.Abyss); local.run('abyss',uid,'cn_gf01',99,'unrelated');
  await m.confirm();assert.equal(m.result.inserted,1);assert.equal(m.result.skipped,1);
  assert.equal(h.db.prepare('SELECT raw_json FROM challenge_records WHERE schedule_id=32').get().raw_json,'old result');
  h.close();
});

test('bad ownership, out-of-range dates, conflicting seasons and oversized challenge data fail before writes',async()=>{
  const h=make(),{source,db,model:m,K,I}=h;
  const put=source.prepare('INSERT INTO spiral_abysses VALUES(?,?,?,?)');
  put.run(guid(1010),uid,34,JSON.stringify(abyssPeriod(34)));
  await h.choose();
  for(const value of ['broken',JSON.stringify(abyssPeriod(35)),...[
    {uid:'100000003'},{region:'cn_qd01'},{end_time:1793500799},{start_time:'1793500800000'},
    {floors:{length:90000000}},{floors:[{length:5000000}]},{floors:[] ,cookie:'not a score'},{total_star:-1},
  ].map(extra=>JSON.stringify({...abyssPeriod(34),...extra}))]){
    source.prepare('UPDATE spiral_abysses SET SpiralAbyss=?').run(value);
    await choosePeriod(h,K.Abyss);assert.equal(m.issue,I.Data);assert.equal(m.selected,undefined);
  }
  source.prepare('UPDATE spiral_abysses SET SpiralAbyss=?').run('汉'.repeat(180000));
  await choosePeriod(h,K.Abyss);assert.equal(m.issue,I.TooLarge);
  source.prepare('UPDATE spiral_abysses SET SpiralAbyss=?').run(JSON.stringify(abyssPeriod(34)));
  put.run(guid(1011),uid,34,JSON.stringify({...abyssPeriod(34),total_star:12}));
  await h.choose();await choosePeriod(h,K.Abyss);assert.equal(m.issue,I.Conflict);assert.equal(h.state.begins,0);
  source.prepare('DELETE FROM spiral_abysses WHERE InnerId=?').run(guid(1011));
  for(let i=1;i<=16;i++)put.run(guid(1100+i),uid,i,JSON.stringify(abyssPeriod(i)));
  await h.choose();await choosePeriod(h,K.Abyss);h.state.shortBatch=2;await m.confirm();
  assert.equal(m.issue,I.Write);assert.equal(h.state.rollbacks,1);
  assert.equal(db.prepare('SELECT COUNT(*) n FROM challenge_records').get().n,0);
  await m.confirm();assert.equal(m.result.inserted,17);h.close();
});

function seedScores(h){
  const cfg=h.source.prepare('INSERT INTO backpack_reliquary_score_config VALUES(?,?,?,?,?,?,?,?,?,?,?)');
  const option=h.source.prepare('INSERT INTO avatar_reliquary_score_setting VALUES(?,?,?,?)');
  const base='01D3D65E-56DB-4730-9474-575F65133FBA';
  cfg.run(base,0,'',0,1,1,.2,.2,.2,0,0);
  cfg.run(guid(60),5,'攻击',1,.9,.8,.7,.6,.5,.4,.3);
  cfg.run(guid(61),3,'攻击',0,1,1,0,0,0,0,1);
  option.run(10000002,0,0,'');option.run(10000003,1,4,'');
  option.run(10000004,2,0,guid(60).toLowerCase());option.run(10000005,2,0,guid(61));
  option.run(10000006,2,0,guid(99));option.run(10000007,2,0,base);
  option.run(10000008,1,2,'');
}

test('score migration maps stable profile identities, respects local overrides and ignores missing references',async()=>{
  const h=make(),{model:m,K,I,w}=h;seedScores(h);
  const scores=h.load('service/BackpackScoreService').BackpackScoreService;
  const initial='app.relic.score.option.10000003';w.liveCache.set(initial,'preset:1');
  w.liveCache.set('relic.score.algorithm.10000008',0);
  await h.choose();const entry=m.archives[0];assert.equal(entry.kind,K.Scores);
  assert.equal(entry.count,3);assert.equal(entry.extra,7);await m.prepare(entry.key());
  assert.equal(m.issue,I.None);assert.equal(m.newProfiles,2);assert.equal(m.newAssignments,4);
  assert.equal(w.liveCache.size,2);
  w.scoreError=true;await m.confirm();assert.equal(m.issue,I.Write);assert.equal(w.liveCache.size,2);
  w.scoreError=false;await m.confirm();assert.equal(m.issue,I.None);assert.equal(m.result.inserted,6);assert.equal(m.result.skipped,4);
  const saved=scores.load();assert.equal(saved.profiles.length,2);
  assert.equal(saved.activeId,'windows_'+guid(60).toLowerCase());
  const keys=scores.characterOptions(saved);
  const choice=id=>scores.characterOption(id,saved,keys);
  assert.equal(choice(10000002).key,'recommend');assert.equal(choice(10000003).key,'preset:1');
  assert.deepEqual(Array.from(choice(10000004).profile.weights),[.9,.8,.7,.6,.5,.4,.3]);
  assert.equal(choice(10000005).profile.preset,3);assert.equal(choice(10000006).key,'recommend');
  assert.equal(w.liveCache.has(scores.characterKey(10000006)),false);
  assert.equal(choice(10000007).key,'preset:0');assert.equal(choice(10000008).key,'recommend');
  const before=[...w.liveCache.entries()];await h.choose();await m.prepare(entry.key());
  assert.equal(m.canConfirm(),false);assert.equal(m.newProfiles,0);assert.equal(m.newAssignments,0);
  await m.confirm();assert.deepEqual([...w.liveCache.entries()],before);
  assert.equal(h.state.begins,0);h.close();
});

test('a changed selection or profile stops a reviewed import, and exact weights and profile IDs are required',async()=>{
  const h=make(),{model:m,I,w,source}=h;seedScores(h);
  const settings=h.load('service/BackpackScoreService').BackpackScoreService;
  const profile=h.load('model/BackpackScore').BackpackScoreProfile;
  const local=await settings.save(profile.create(1),0);const original=w.liveCache.get(settings.KEY);
  await h.choose();const key=m.archives[0].key();await m.prepare(key);
  await settings.setCharacterOption(10000004,'preset:4');await m.confirm();
  assert.equal(m.issue,I.Changed);assert.equal(m.selected,undefined);assert.equal(w.liveCache.get(settings.KEY),original);
  await m.prepare(key);w.liveCache.set(settings.KEY,'broken');await m.confirm();assert.equal(m.issue,I.Changed);
  await m.prepare(key);assert.equal(m.issue,I.Conflict);w.liveCache.set(settings.KEY,original);
  for(const [edit,issue] of [
    ['UPDATE backpack_reliquary_score_config SET CritWeight=-0.01',I.Data],
    ['UPDATE backpack_reliquary_score_config SET IsActive=1',I.Conflict],
    ['UPDATE avatar_reliquary_score_setting SET Algorithm=4',I.Data],
    ["UPDATE avatar_reliquary_score_setting SET ConfigId='bad' WHERE Algorithm=2",I.Data]
  ]){
    source.exec('BEGIN;'+edit);await m.prepare(key);assert.equal(m.issue,issue);
    source.exec('ROLLBACK');assert.equal(w.liveCache.get(settings.KEY),original);
  }
  await m.prepare(key);await m.confirm();assert.equal(settings.load().activeId,local.activeId);
  source.prepare('UPDATE backpack_reliquary_score_config SET CritWeight=.6 WHERE InnerId=?').run(guid(60));
  await h.choose();await m.prepare(key);assert.equal(m.issue,I.Conflict);h.close();
});

test('a seed-only database hides the default, and v44 files do not query later character preferences',async()=>{
  const h=make();seedScores(h);
  h.source.prepare('DELETE FROM __EFMigrationsHistory WHERE MigrationId > ?').run(ids[43]);
  h.source.exec('DROP TABLE avatar_reliquary_score_setting');
  await h.choose();assert.equal(h.model.archives[0].extra,0);await h.model.prepare(h.model.archives[0].key());
  assert.equal(h.model.newProfiles,2);
  h.source.exec("DELETE FROM backpack_reliquary_score_config WHERE Name<>''");
  h.model.cancel();await h.choose();assert.equal(h.model.issue,h.I.Empty);h.close();
});

function seedBackpack(h) {
  const db=h.source;db.prepare('INSERT INTO backpack_archives VALUES(?,?,?)').run(guid(400),'同名档案',1);
  const put=db.prepare('INSERT INTO backpack_items VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)');
  put.run(guid(401),guid(400),11501,-1n,1,90,6,3,null,null,1,0,null,null,10000003);
  put.run(guid(402),guid(400),11501,-9223372036854775808n,1,20,0,0,null,null,0,0,null,null,null);
  put.run(guid(403),guid(400),75544,9123456789012345678n,0,1,0,0,15001,'[501201,501201]',0,1,'[20,22]','[501221]',0);
  put.run(guid(404),guid(400),104003,0,0,0,0,0,null,null,0,0,null,null,null);
  put.run(guid(405),guid(400),369101,0,3,0,0,0,null,null,0,0,null,null,null);
}

test('backpack owner must be explicit, selection is preserved and 64-bit instances round-trip via UIIF and local rows',async()=>{
  const h=make(),{model:m,I}=h;seedBackpack(h);
  const codec=h.load('model/UIIFCodec').UIIFCodec;
  const repo=h.load('data/repo/BackpackRepo').BackpackRepo;
  h.db.prepare('INSERT INTO backpack_archives VALUES(?,?,?,?,?,?,?,?)')
    .run(2,'同名档案','100000009',1,10,10,'fixture','{"info":{"uiif_version":"v1.0"},"list":[]}');
  await h.choose();assert.equal(m.archives.length,1);await select(h,400);
  assert.equal(m.issue,I.None);assert.equal(m.backpackUid,'');assert.equal(m.canConfirm(),false);
  assert.deepEqual([m.weapons,m.relics,m.materials,m.furniture],[2,1,1,1]);
  for(const invalid of ['', 'not-a-uid', '700000001','1600000001','000000000','10000000111']){
    m.backpackUid=invalid;assert.equal(m.canConfirm(),false);await m.confirm();assert.equal(h.state.begins,0);
  }
  m.backpackUid=uid;m.cancel();await select(h,400);assert.equal(m.backpackUid,'');
  m.backpackUid=uid;assert.equal(m.canConfirm(),true);
  h.state.failBatch=1;await m.confirm();assert.equal(m.issue,I.Write);assert.equal(h.state.rollbacks,1);
  assert.equal((await repo.getArchives()).length,1);assert.equal(h.w.observed.size,0);
  await m.confirm();assert.equal(m.issue,I.None);assert.equal(m.result.title,'同名档案 (2)');assert.equal(m.result.inserted,5);
  assert.equal(m.backpackUid,'');assert.equal(h.w.observed.has('backpackDataVersion'),true);
  const [old,copy]=await repo.getArchives();assert.equal(old.isSelected,true);assert.equal(old.uid,'100000009');
  assert.equal(copy.uid,uid);assert.equal(copy.isSelected,false);
  const items=await repo.getItems(copy.id);
  const [blade,other,relic,material,furniture]=items;
  assert.equal(blade.guid,'18446744073709551615');assert.equal(other.guid,'9223372036854775808');
  assert.equal(blade.equippedAvatarId,10000003);assert.equal(other.equippedAvatarId,undefined);
  assert.equal(blade.refinementRank,3);assert.equal(other.refinementRank,0);assert.equal(blade.isLocked,true);
  assert.equal(relic.equippedAvatarId,0);assert.equal(relic.guid,cursor);assert.equal(relic.isMarked,true);
  assert.deepEqual(Array.from(relic.appendPropIds),[501201,501201]);
  assert.deepEqual(Array.from(relic.purchasedAppendPropIds),[20,22]);assert.deepEqual(Array.from(relic.definiteAppendPropIds),[501221]);
  assert.equal(material.kind,'material');assert.equal(material.count,0);assert.equal(furniture.kind,'furniture');
  assert.equal(furniture.count,3);assert.equal(new Set(items.map(x=>x.instanceId)).size,5);
  codec.validateSnapshot(uid,copy.documentJson,items);
  const exported=codec.export(copy.documentJson,items);
  assert.equal(exported.includes(uid),false);
  assert.deepEqual(Array.from(codec.parse(exported).items,x=>x.rawJson),Array.from(items,x=>x.rawJson));
  h.close();
});

test('legacy bag migrations use only available columns and retain unknown equipment extensions',async()=>{
  const h=make(),{model:m,I,source}=h;seedBackpack(h);
  source.prepare('DELETE FROM __EFMigrationsHistory WHERE MigrationId > ?').run(ids[42]);
  source.exec('ALTER TABLE backpack_items DROP COLUMN DefiniteAppendPropIdListJson;'+
    'ALTER TABLE backpack_items DROP COLUMN PurchasedAppendPropIdListJson;ALTER TABLE backpack_items DROP COLUMN EquippedAvatarId');
  await h.choose();await select(h,400);assert.equal(m.issue,I.None);m.backpackUid=uid;await m.confirm();
  const items=await h.load('data/repo/BackpackRepo').BackpackRepo.getItems(1);
  assert.equal(items[0].equippedAvatarId,undefined);assert.equal(items[2].purchasedAppendPropIds,undefined);
  assert.equal(items[2].definiteAppendPropIds,undefined);
  source.prepare('DELETE FROM __EFMigrationsHistory WHERE MigrationId > ?').run(ids[41]);
  source.exec('DROP TABLE backpack_items;DROP TABLE backpack_archives');h.seed();await h.choose();
  assert.equal(m.issue,I.None);assert.equal(m.archives.length,3);
  assert.equal(m.archives.some(a=>a.kind===h.K.Backpack),false);h.close();
});

test('conflicting bag identities, invalid lists and unknown items do not produce partial snapshots',async()=>{
  const h=make(),{model:m,I,source}=h;seedBackpack(h);await h.choose();
  const {WindowsBackpack}=h.load('model/WindowsBackpack');
  for(const bad of ['+1','18446744073709551615','-9223372036854775809','01','NaN','5e9']){
    assert.throws(()=>WindowsBackpack.guid(bad));
  }
  for(const [sql,issue] of [
    ['UPDATE backpack_items SET Guid=-1 WHERE ItemId=11501',I.Conflict],
    ['UPDATE backpack_items SET ItemId=104003 WHERE ItemId=369101',I.Conflict],
    ['UPDATE backpack_items SET ItemId=4294967295 WHERE ItemId=369101',I.Metadata],
    ['UPDATE backpack_items SET RefinementRank=5 WHERE ItemId=11501',I.Data],
    ['UPDATE backpack_items SET IsLocked=8',I.Data],
    ["UPDATE backpack_items SET AppendPropIdListJson='[501201,]' WHERE ItemId=75544",I.Data],
    ["UPDATE backpack_items SET DefiniteAppendPropIdListJson='[0]' WHERE ItemId=75544",I.Data]
  ]){
    source.exec('BEGIN;'+sql);await select(h,400);assert.equal(m.issue,issue,sql);
    assert.equal(m.selected,undefined);assert.equal(h.state.begins,0);source.exec('ROLLBACK');h.resources();
  }
  h.close();
});

function projectFixture(h) {
  const db=h.source;
  db.prepare('INSERT INTO cultivate_projects VALUES (?,?,?,?)').run(guid(300),'本地养成','-05:00:00',1);
  db.prepare('INSERT INTO cultivate_projects VALUES (?,?,?,?)').run(guid(301),'仅库存','01:00:00',0);
  const entry=db.prepare('INSERT INTO cultivate_entries VALUES (?,?,?,?)');
  entry.run(guid(310),guid(300),1,10000003);
  entry.run(guid(311),guid(300),2,11501);
  entry.run(guid(312),guid(300),2,11502);
  const level=db.prepare('INSERT INTO cultivate_entry_level_informations VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)');
  level.run(guid(320),guid(310),40,80,1,2,4,3,7,6,9,0,0,0);
  level.run(guid(321),guid(311),0,0,0,0,0,0,0,0,0,80,80,1);
  const material=db.prepare('INSERT INTO cultivate_items VALUES (?,?,?,?,?)');
  material.run(guid(330),guid(310),104003,126,1);
  material.run(guid(331),guid(310),202,80000,0);
  material.run(guid(332),guid(311),202,500,1);
  material.run(guid(333),guid(312),987654,2,0);
  const stock=db.prepare('INSERT INTO inventory_items VALUES (?,?,?,?)');
  stock.run(guid(340),guid(300),104003,0);
  stock.run(guid(341),guid(300),202,4294967295);
  stock.run(guid(342),guid(301),202,42);
}

test('cultivation imports selected project, editable A/E/Q, ascension-only weapon, legacy rows, checked materials and inventory',async()=>{
  const h=make(),{model:m,I,w}=h;
  const repo=h.load('data/repo/CultivationRepo').CultivationRepo;
  const inventory=h.load('data/repo/InventoryRepo').InventoryRepo;
  const draft=h.load('model/CultivationDraft').CultivationDraft;
  h.db.exec("INSERT INTO cultivate_projects VALUES (7,'本地养成',8,100)");
  projectFixture(h);await h.choose();
  assert.equal(m.issue,I.None);assert.equal(m.archives.length,2);
  const [project,stock]=m.archives;
  assert.equal(project.kind,h.K.Cultivation);assert.equal(project.timezone,-5);assert.equal(stock.timezone,1);
  assert.equal(project.count,3);assert.equal(project.extra,2);assert.equal(project.materials,4);
  await select(h,300);assert.equal(m.issue,I.None);assert.equal(m.completed,2);assert.equal(m.incomplete,1);
  assert.equal(h.state.begins,0);h.resources();
  await Promise.all([m.confirm(),m.confirm()]);
  assert.equal(m.issue,I.None);assert.equal(m.result.title,'本地养成 (2)');assert.equal(m.result.inserted,9);
  assert.equal(h.state.commits,1);assert.deepEqual([...w.observed.keys()],['cultivationDataVersion']);
  const projects=await repo.getProjects();assert.equal(projects.length,2);assert.equal(projects[1].serverTimeZoneOffset,-5);
  const entries=await repo.getEntries(projects[1].id);assert.equal(entries.length,3);
  const role=entries.find(e=>e.avatarId===10000003);
  assert.equal(role.name,'琴');assert.equal(role.finishedCount(),1);
  assert.deepEqual(Array.from(role.items,x=>[x.itemId,x.name,x.count,x.finished]),[
    [104003,'大英雄的经验',126,true],[202,'摩拉',80000,false]]);
  const avatar=draft.decode(role.inputJson);
  assert.equal(avatar.current,40);assert.equal(avatar.target,80);assert.equal(avatar.promote,1);assert.equal(avatar.targetPromote,6);
  assert.equal(avatar.sourceUid,'');assert.deepEqual(Array.from(avatar.skills,s=>[s.groupId,s.current,s.target]),[
    [331,2,4],[332,3,7],[339,6,9]]);
  const weapon=draft.decode(entries.find(e=>e.avatarId===11501).inputJson);
  assert.equal(weapon.kind,'weapon');assert.equal(weapon.current,80);assert.equal(weapon.target,80);
  assert.equal(weapon.promote,5);assert.equal(weapon.targetPromote,6);
  const legacy=entries.find(e=>e.avatarId===11502);assert.equal(legacy.inputJson,'');assert.equal(legacy.level,0);
  assert.equal(legacy.items[0].name,'ID 987654');
  const counts=await inventory.getInventory(projects[1].id);
  assert.equal(counts.get(104003),0);assert.equal(counts.get(202),4294967295);assert.equal(counts.size,2);
  assert.equal((await inventory.getInventory(7)).size,0);assert.equal((await repo.getEntries(7)).length,0);
  await select(h,301);await m.confirm();assert.equal(m.result.inserted,1);
  const third=(await repo.getProjects())[2];assert.equal(third.serverTimeZoneOffset,1);
  assert.equal((await inventory.getInventory(third.id)).get(202),42);h.close();
});

test('invalid or conflicting project data is rejected, and an inventory short write rolls back entries and materials',async()=>{
  const h=make(),{model:m,I,source}=h;
  projectFixture(h);await h.choose();
  for(const [sql,issue] of [
    ['UPDATE cultivate_entry_level_informations SET SkillALevelTo=11',I.Data],
    ['UPDATE cultivate_entry_level_informations SET AvatarLevelFrom=39 WHERE AvatarLevelFrom=40',I.Data],
    ['UPDATE cultivate_entries SET Type=3',I.Data],
    ['UPDATE cultivate_items SET IsFinished=-1',I.Data],
    ['UPDATE inventory_items SET Count=4294967296',I.Data],
    ['UPDATE inventory_items SET ItemId=202',I.Conflict],
    ["UPDATE cultivate_projects SET ServerTimeZoneOffset='08:00:00'",I.Changed]
  ]){
    source.exec('BEGIN;'+sql);await select(h,300);assert.equal(m.issue,issue,sql);
    assert.equal(m.selected,undefined);assert.equal(h.state.begins,0);
    source.exec('ROLLBACK');await h.choose();
  }
  await select(h,300);h.state.shortBatch=2;await m.confirm();assert.equal(m.issue,I.Write);
  assert.equal(h.state.rollbacks,1);assert.equal(h.w.observed.size,0);
  for(const table of ['cultivate_projects','cultivate_entries','cultivate_items','cultivate_inventory']){
    assert.equal(h.db.prepare('SELECT COUNT(*) AS n FROM '+table).get().n,0,table);
  }
  await m.confirm();assert.equal(m.result.inserted,9);assert.equal(h.state.commits,1);h.close();
});

test('failed multi-batch copies leave no empty achievement archive and a retry can commit',async()=>{
  const h=make(),{model:m,I}=h;h.seed();
  const put=h.source.prepare('INSERT INTO achievements VALUES(?,?,?,?,?,?)');
  for(let i=0;i<1030;i++)put.run(guid(2000+i),guid(6),98000+i,i,1,date);
  await h.choose();await select(h,6);h.state.shortBatch=2;await m.confirm();assert.equal(m.issue,I.Write);
  assert.equal(h.state.rollbacks,1);assert.equal(h.db.prepare('SELECT count(*) n FROM achievement_archives').get().n,0);
  assert.equal(h.db.prepare('SELECT count(*) n FROM achievement_entries').get().n,0);assert.equal(h.w.observed.size,0);
  await m.confirm();assert.equal(m.result.inserted,1033);assert.equal(h.state.commits,1);h.close();
});

test('invalid times, IDs, missing metadata or inconsistent pools stop preview before writes',async()=>{
  const h=make(),{model:m,I,WindowsArchiveTime:time}=h;h.seed();await h.choose();
  for(const value of ['0000-01-01 00:00:00+00:00','0001-01-01 00:00:00+00:01','2026-02-29 00:00:00+08:00',
    '2024-02-29 00:00:00+14:01','2024-02-29 00:00:60Z','2026-01-01 00:00:00','1970-01-01 00:00:00+01:60']){
    assert.throws(()=>time.seconds(value));
  }
  assert.equal(time.seconds('2024-02-29T10:00:00-03:30'),Date.parse('2024-02-29T13:30:00Z')/1000);
  h.w.failMeta=true;await select(h,1);assert.equal(m.issue,I.Metadata);h.w.failMeta=false;
  for(const [sql,id,issue] of [
    ['UPDATE gacha_items SET ItemId=123456789 WHERE Id=12',1,I.Metadata],
    ['UPDATE gacha_items SET QueryType=400 WHERE Id=12',1,I.Data],
    ['UPDATE gacha_items SET QueryType=NULL WHERE Id=12',1,I.Data],
    ["UPDATE gacha_items SET QueryType='bad' WHERE Id=12",1,I.Data],
    ['UPDATE gacha_items SET QueryType=0, GachaType=999 WHERE Id=12',1,I.Data],
    ['UPDATE gacha_items SET QueryType=0, GachaType=1000 WHERE Id=12',1,I.Data],
    ['UPDATE beyond_gacha_items SET QueryType=0 WHERE GachaType=20022',1,I.Data],
    ['UPDATE beyond_gacha_items SET QueryType=0, GachaType=301',1,I.Data],
    ['UPDATE beyond_gacha_items SET QueryType=0, GachaType=99999',1,I.Data],
    ['UPDATE beyond_gacha_items SET QueryType=2000 WHERE GachaType=1000',4,I.Data],
    ['UPDATE gacha_items SET Id=0 WHERE Id=12',1,I.Data],
    ['UPDATE beyond_gacha_items SET ScheduleId=9007199254740993',1,I.Data],
    ['UPDATE beyond_gacha_items SET GachaType=301, QueryType=301',1,I.Data],
    ['UPDATE achievements SET Status=4',6,I.Data],['UPDATE achievements SET Current=-1',6,I.Data],
    ['UPDATE achievements SET Id=90',6,I.Conflict],
  ]){
    h.source.exec('BEGIN;'+sql);
    await select(h,id);assert.equal(m.issue,issue,sql);assert.equal(m.selected,undefined);
    h.source.exec('ROLLBACK');
  }
  h.w.onQuery=async sql=>{if(sql.includes('e.GachaType'))h.w.version='2';};
  await select(h,1);assert.equal(m.issue,I.Metadata);h.w.onQuery=undefined;
  await select(h,1);assert.equal(m.issue,I.None);m.dismissPreview();await m.confirm();
  assert.equal(h.state.begins,0);h.close();
});

test('abandoned picker, changed file during read, cancellation, closing and immediate reopening respect operation ownership',async()=>{
  const h=make(),{model:m,I,w}=h;h.seed();
  const picker=defer(),late=m.choose(()=>picker.promise);m.cancel();picker.resolve(uri);await late;
  assert.equal(w.opened,0);await h.choose();
  w.onQuery=async sql=>{if(sql.includes('e.GachaType'))w.mtime++;};
  await select(h,1);assert.equal(m.issue,I.Changed);assert.equal(m.archives.length,0);
  w.onQuery=undefined;await h.choose();
  for(const leave of [false,true]){
    const gate=defer(),started=defer();
    w.onQuery=async sql=>{if(sql.includes('e.GachaType')){started.resolve();await gate.promise;}};
    const old=select(h,1);await started.promise;
    if(leave){m.detach();m.activate();}else m.cancel();
    const fresh=h.choose();w.onQuery=undefined;gate.resolve();await Promise.all([old,fresh]);
    assert.equal(m.busy,false);assert.equal(m.selected,undefined);assert.equal(m.archives.length,3);h.resources();
  }
  await select(h,6);m.detach();await m.confirm();assert.equal(m.selected,undefined);
  assert.equal(m.archives.length,0);assert.equal(h.state.begins,0);
  assert.doesNotMatch(read('data/db/WindowsDatabase'),/copyFile|writeSync|deleteRdbStore|\.attach\(|Logger\./);
  h.close();
});

test('reviewed Windows copies roll back on cancellation, keep the preview and commit a retry without rereading the file',async()=>{
  const cases=[
    ['achievements',['achievement_archives','achievement_entries'],3,'achievementDataVersion'],
    ['project',['cultivate_projects','cultivate_entries','cultivate_items','cultivate_inventory'],9,'cultivationDataVersion'],
    ['inventory',['cultivate_projects','cultivate_inventory'],1,'cultivationDataVersion'],
    ['backpack',['backpack_archives','backpack_items'],5,'backpackDataVersion'],
    ['challenge',['challenge_records'],10,'challengeDataVersion'],
  ];
  for(const [kind,tables,total,signal] of cases){
    const h=make(),{model:m,I,w}=h;
    if(kind==='achievements')h.seed();
    else if(kind==='backpack')seedBackpack(h);
    else if(kind==='challenge'){
      const put=h.source.prepare('INSERT INTO spiral_abysses VALUES(?,?,?,?)');
      for(let id=1;id<=10;id++)put.run(guid(1200+id),uid,id,JSON.stringify(abyssPeriod(id)));
    }else projectFixture(h);
    await h.choose();
    if(kind==='challenge')await choosePeriod(h,h.K.Abyss);
    else await select(h,kind==='achievements'?6:kind==='backpack'?400:kind==='project'?300:301);
    if(kind==='backpack')m.backpackUid=uid;
    assert.equal(m.issue,I.None,kind);assert.equal(m.canConfirm(),true);
    const opened=w.opened,preview=m.selected;
    const captured=[];h.state.afterBatch=async()=>{
      captured.push([m.writeStatus?.total,m.canCancelWrite()]);
      m.cancelImportWrite();
    };
    await m.confirm();
    assert.deepEqual(captured,[[total,true]],kind);assert.equal(m.issue,I.Cancelled,kind);
    assert.equal(m.selected,preview);assert.equal(m.canConfirm(),true);assert.equal(h.state.rollbacks,1);
    assert.equal(h.state.commits,0);assert.equal(w.observed.size,0);assert.equal(m.writeStatus,undefined);
    for(const table of tables)assert.equal(h.db.prepare('SELECT COUNT(*) n FROM '+table).get().n,0,table);
    h.state.afterBatch=undefined;w.change++;
    let committing;
    h.state.beforeCommit=()=>{committing=[m.writeStatus?.processed,m.writeStatus?.total,m.canCancelWrite()];m.cancelImportWrite();};
    await m.confirm();
    assert.deepEqual(committing,[total,total,false],kind);assert.equal(m.issue,I.None,kind);
    assert.equal(m.result.inserted,total);assert.equal(w.opened,opened);assert.equal(h.state.commits,1);
    assert.deepEqual(Array.from(w.observed.keys()),[signal]);assert.equal(w.requests,0);h.close();
  }
});

test('a restore invalidates Windows previews before writing and while a project is being inserted',async()=>{
  for(const point of ['before','batch']){
    const h=make(),{model:m,I,w}=h;projectFixture(h);await h.choose();await select(h,300);
    const revision=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
    const replace=()=>{revision.begin();revision.finish(true);};
    if(point==='before')replace();else h.state.afterBatch=replace;
    await m.confirm();assert.equal(m.issue,I.LocalChanged);assert.equal(m.selected,undefined);
    assert.equal(h.state.commits,0);assert.equal(h.state.rollbacks,point==='batch'?1:0);
    assert.equal(h.db.prepare('SELECT COUNT(*) n FROM cultivate_projects').get().n,0);
    assert.equal(w.observed.size,0);assert.equal(w.requests,0);h.close();
  }
});

test('the progress view replaces a scrolled catalog and pins a cancellable action outside its scroll region',()=>{
  const source=read('components/WindowsImportPanel');
  const activity=source.slice(source.indexOf('  operationStatus() {'),source.indexOf('  contents() {'));
  assert.match(activity,/WishImportProgress\(\{ status: this\.vm\.writeStatus/);
  assert.match(activity,/\.fadingEdge\(true, UiSurface\.scrollEdge[\s\S]*if \(!this\.vm\.saving \|\| this\.vm\.canCancelWrite\(\)\)[\s\S]*this\.cancel\(\)/);
  assert.match(source,/if \(this\.vm\.busy \|\| this\.vm\.saving\) \{\s*this\.operationStatus\(\)\s*\} else if \(this\.split\(\)\)/);
});
