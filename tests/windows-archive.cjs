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

test('a recycled picker row presents the new archive and invokes only the new owner',()=>{
  const h=make(),panel=read('components/WindowsImportPanel');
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
  component.aboutToReuse({archive:Object.assign(new h.WindowsArchive(),{id:guid(1)}),onChoose:()=>assert.fail('stale callback')});
  const next=Object.assign(new h.WindowsArchive(),{kind:h.K.Achievements,id:guid(6),title:'new',count:205});
  component.aboutToReuse({archive:next,onChoose:key=>activations.push(key)});
  component.choose();assert.equal(component.archive.count,205);assert.equal(component.archive.title,'new');
  assert.deepEqual(activations,[next.key()]);h.close();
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

test('existing records merge across gaps, repeats are idempotent, and conflicting rows roll back the whole UID',async()=>{
  const h=make(),{model:m,I}=h;h.seed();await h.choose();await select(h,1);await m.confirm();
  await h.choose();await select(h,1);await m.confirm();
  assert.equal(m.result.inserted,0);assert.equal(m.result.skipped,4);
  h.addWish('100');await h.choose();await select(h,1);await m.confirm();assert.equal(m.result.inserted,1);
  const initial=h.snapshot();
  h.addWish('101');h.source.exec('UPDATE gacha_items SET ItemId=11502 WHERE Id=12');
  await h.choose();await select(h,1);await m.confirm();assert.equal(m.issue,I.Conflict);
  assert.deepEqual(h.snapshot(),initial);assert.equal(h.state.rollbacks,1);
  m.dismissPreview();h.addWish('100',400,10000016);await h.choose();await select(h,1);
  assert.equal(m.issue,I.Conflict);assert.equal(m.selected,undefined);assert.deepEqual(h.snapshot(),initial);
  h.close();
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
