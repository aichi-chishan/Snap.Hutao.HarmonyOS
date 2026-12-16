const assert=require('node:assert/strict');
const {test}=require('node:test');
const {make,uid,guid}=require('./helpers/windows-archive.cjs');

const actor=(id=10000003,level=70)=>({
  base:{id,level,name:'角色'+id,rarity:5,fetter:8,element:'Anemo',promote_level:4,weapon_type:1,
    actived_constellation_num:2,avatar_icon:'https://outside.invalid/avatar.jpg'},
  weapon:{id:11501,level:70,type:1,promote_level:4,affix_level:3,rarity:5,name:'风鹰剑'},
  skills:[{skill_id:10031,skill_type:1,level:6}],selected_properties:[{property_type:'FIGHT_PROP_ATTACK',final:'2012'}],
  relics:[],constellations:[{id:31,name:'一命',is_actived:true,pos:1}]
});
const editor=h=>new (h.load('viewmodel/CharacterArchiveViewModel').CharacterArchiveViewModel)();
const gate=()=>{let resolve;const promise=new Promise(r=>{resolve=r;});return {promise,resolve};};
function seed(h){
  const put=h.source.prepare('INSERT INTO avatar_infos VALUES(?,?,?,?)');
  put.run(guid(810),uid,JSON.stringify(actor()),'0001-01-01 00:00:00+00:00');
  put.run(guid(811),uid,JSON.stringify(actor(10000016)),null);
  put.run(guid(812),uid,JSON.stringify(actor()),null);
  put.run(guid(813),uid,null,null);
  put.run(guid(814),'700000002',JSON.stringify(actor(10000021)),null);
}
test('Windows snapshots keep the original full details apart from live caches and import one copy per confirmation', async()=>{
  const h=make(),{model:m,K,I,w}=h;seed(h);await h.choose();
  assert.equal(m.issue,I.None);assert.equal(m.skipped,1);assert.equal(m.archives.length,1);
  const entry=m.archives[0];assert.equal(entry.kind,K.Characters);assert.equal(entry.count,3);
  await m.prepare(entry.key());assert.equal(m.duplicates,1);assert.equal(h.state.begins,0);
  h.source.exec("UPDATE avatar_infos SET Info2='bad'");await m.confirm();
  assert.equal(m.issue,I.None);assert.equal(m.result.inserted,2);assert.equal(m.result.skipped,1);
  assert.equal(w.liveCache.size,0);assert.deepEqual([...w.observed.keys()],['characterArchiveVersion']);
  const e=editor(h);await e.activate();assert.equal(e.list.length,1);assert.equal(e.list[0].source,'windows');
  const selected=await e.open(e.list[0].id);
  assert.deepEqual(Array.from(selected.items,i=>i.id),[10000003,10000016]);
  const first=selected.items[0],detail=selected.details.get(10000003);
  assert.equal(first.weapon.affixLevel,3);assert.equal(first.weapon.level,70);assert.equal(first.weaponType,1);
  assert.equal(first.icon,'');assert.equal(detail.icon,'');assert.equal(detail.skills[0].level,6);
  assert.equal(detail.constellations[0].isActived,true);assert.equal(detail.selectedProperties[0].final,'2012');
  assert.equal(detail.weapon.equipmentState,'equipped');assert.equal(w.requests,0);h.close();
});

test('cache saving is explicit, UID-checked, complete and limited to the currently reviewed roster',async()=>{
  const h=make(),{w,model:m}=h;seed(h);await h.choose();await m.prepare(m.archives[0].key());await m.confirm();
  const e=editor(h);await e.activate();const first=e.list[0];
  const key='character.details.'+uid,original=JSON.stringify([actor(10000003,80),actor(10000021)]);
  w.liveCache.set(key,original);
  await e.save(uid,[10000003,10000016]);assert.equal(e.list.length,1);
  w.switching=true;await e.save(uid,[10000003]);w.switching=false;
  w.liveUid='100000002';await e.save(uid,[10000003]);w.liveUid=uid;
  await e.save('100000002',[10000003]);assert.equal(e.list.length,1);
  await Promise.all([e.save(uid,[10000003]),e.save(uid,[10000003])]);assert.equal(e.list.length,2);
  const copy=e.list[0];assert.equal(copy.source,'local');assert.equal(copy.count,1);
  assert.equal((await e.open(copy.id)).details.get(10000003).level,80);
  assert.equal((await e.open(first.id)).details.get(10000003).level,70);
  assert.equal(await e.remove(copy.id,async()=>false),false);
  assert.equal(await e.remove(copy.id,async()=>true),true);assert.equal(e.list.length,1);
  assert.equal(w.liveCache.get(key),original);assert.equal(w.requests,0);
  assert.equal(h.db.prepare('SELECT count(*) n FROM character_archive_items').get().n,2);h.close();
});

test('a changed source or stale confirmation cannot replace or delete a snapshot',async()=>{
  const h=make(),{w,model:m,I,source}=h;seed(h);await h.choose();const entry=m.archives[0];
  for(const [record,issue] of [[{...actor(),uid:'100000002'},I.Data],[{...actor(),base:null},I.Data],
    [{...actor(),skills:{length:1e9}},I.Data],[actor(10000003,90),I.Conflict],[{...actor(),cookie:'invalid'},I.Data]]){
    source.prepare('UPDATE avatar_infos SET Info2=? WHERE InnerId=?').run(JSON.stringify(record),guid(812));
    await m.prepare(entry.key());assert.equal(m.issue,issue);assert.equal(h.state.begins,0);
  }
  source.prepare('UPDATE avatar_infos SET Info2=? WHERE InnerId=?').run(JSON.stringify(actor()),guid(812));
  await m.prepare(entry.key());h.state.shortBatch=1;await m.confirm();assert.equal(m.issue,I.Write);
  assert.equal(h.db.prepare('SELECT count(*) n FROM character_archives').get().n,0);
  await m.confirm();const e=editor(h);await e.activate();const id=e.list[0].id;
  const delay=gate(),started=gate();w.onLocalQuery=async()=>{started.resolve();await delay.promise;};
  const late=e.open(id);await started.promise;e.detach();w.onLocalQuery=undefined;await e.activate();delay.resolve();
  assert.equal(await late,undefined);assert.equal(e.busy,false);
  const consent=gate(),pending=e.remove(id,async()=>consent.promise);e.detach();await e.activate();
  consent.resolve(true);assert.equal(await pending,false);assert.equal(e.list.length,1);
  const replaced=await e.remove(id,async()=>{h.db.exec('UPDATE character_archives SET created_at=created_at+1');return true;});
  assert.equal(replaced,false);assert.equal(h.db.prepare('SELECT count(*) n FROM character_archive_items').get().n,2);
  assert.equal(await e.open(id),undefined);assert.equal(w.requests,0);h.close();
});

test('one broken cached character does not hide valid peers, duplicates retain the latest row',()=>{
  const h=make(),service=h.load('service/CharacterService').CharacterService.getInstance();
  const first=actor(10000003,70),second=actor(10000021,60),updated=actor(10000003,90);
  h.w.liveCache.set('character.list.'+uid,JSON.stringify([first.base,null,{id:-1},second.base,updated.base]));
  h.w.liveCache.set('character.details.'+uid,JSON.stringify([first,null,{base:{id:42},relics:[null]},second,updated]));
  for(const values of [service.getCachedList(uid),service.getCachedDetails(uid)]){
    assert.deepEqual(Array.from(values,v=>[v.id,v.level]),[[10000003,90],[10000021,60]]);
  }
  assert.equal(h.w.requests,0);h.close();
});

test('snapshot search uses ordered headers only, supports exact snapshot numbers and rejects obsolete panel taps',async()=>{
  const h=make();
  const vm=require('node:vm'),fs=require('node:fs');
  const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
  const source=fs.readFileSync('entry/src/main/ets/components/CharacterArchivePanel.ets','utf8').replaceAll('\r\n','\n');
  const start=source.indexOf('export struct CharacterArchivePanel');
  const body=source.slice(start,source.indexOf('  @Builder',start)).replace('export struct','export class')+'\n}';
  const out=ts.transpileModule(body,{reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,
    target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
  assert.equal(out.diagnostics.length,0);const exports={};
  const {CharacterArchiveViewModel,CharacterArchiveStatus}=h.load('viewmodel/CharacterArchiveViewModel');
  vm.runInNewContext(out.outputText,{exports,CharacterArchiveViewModel,CharacterArchiveStatus,Prop(){},State(){},
    StorageProp:()=>()=>{},Watch:()=>()=>{},$r:key=>key,SimpleDataSource:h.load('components/SimpleDataSource').SimpleDataSource,
    Scroller:class{scrollToIndex(index){this.index=index;}},ScrollAlign:{START:0}});
  const header=h.db.prepare('INSERT INTO character_archives(id,uid,created_at,source) VALUES(?,?,?,?)');
  const data=h.db.prepare('INSERT INTO character_archive_items(archive_id,avatar_id,raw_json) VALUES(?,?,?)');
  const tick=()=>new Promise(resolve=>setImmediate(resolve));
  for(let i=1;i<=1024;i++){
    header.run(i,i%2?uid:'500000002',100000+i,i%3?'local':'windows');
  }
  data.run(1023,10000003,JSON.stringify(actor()));
  let reads=0;h.w.onLocalQuery=async sql=>{if(sql.includes('i.raw_json'))reads++;};
  const opened=[],removed=[],page=new exports.CharacterArchivePanel();
  page.onOpen=view=>opened.push(view.archive.id);page.onDeleted=id=>removed.push(id);
  page.aboutToAppear();await tick();const old=page.rowRevision;
  assert.equal(page.matches,1024);assert.equal(page.rows.getData(0).id,1024);assert.equal(page.vm.busy,false);
  page.filter('UID '+uid,1);assert.equal(page.rows.getData(0).id,1023);
  assert.ok(page.rows.getItems().every(row=>row.uid===uid&&row.source==='windows'));
  page.filter('#1023',2);assert.equal(page.matches,0);
  page.filter(' #1023 ',0);assert.equal(page.matches,1);assert.equal(page.scroller.index,0);
  page.filter('',9);assert.equal(page.matches,1);
  page.act(1023,old,false);page.act(1024,page.rowRevision,false);await tick();assert.equal(reads,0);
  page.act(1023,page.rowRevision,false);await tick();assert.deepEqual(opened,[1023]);assert.equal(reads,1);
  const confirmation=gate();page.confirm=()=>confirmation.promise;
  const oldVersion=page.rowRevision;page.act(1023,oldVersion,true);await tick();
  page.changed();confirmation.resolve(true);await tick();assert.deepEqual(removed,[]);
  assert.equal(page.matches,1);assert.equal(page.rows.getData(0).id,1023);
  assert.equal(h.db.prepare('SELECT COUNT(*) n FROM character_archives').get().n,1024);
  page.act(1023,oldVersion,false);await tick();assert.equal(reads,1);
  h.w.onLocalQuery=async()=>{throw Error('changed database');};page.changed();await tick();
  assert.equal(page.vm.status,CharacterArchiveStatus.ReadFailed);assert.equal(page.rows.totalCount(),0);
  assert.equal(page.query,' #1023 ');assert.equal(page.matches,0);
  page.act(1023,oldVersion,false);assert.equal(opened.length,1);
  h.w.onLocalQuery=undefined;page.changed();await tick();assert.equal(page.matches,1);
  page.aboutToDisappear();page.act(1023,page.rowRevision,false);assert.equal(page.rows.totalCount(),0);
  assert.deepEqual(opened,[1023]);assert.equal(h.w.requests,0);
  console.log('HOST_ROSTER_FILTER',JSON.stringify({archives:1024,detailQueries:reads,opened:opened.length}));
  h.close();
});

test('late archive creation or deletion rolls back and an interrupted large read closes its cursor',async()=>{
  const h=make(),repo=h.load('data/repo/CharacterArchiveRepo').CharacterArchiveRepo;
  const rows=Array.from({length:40},(_,index)=>{
    const avatarId=10000001+index;
    return {avatarId,json:JSON.stringify(actor(avatarId))};
  });
  let checks=0;const count=table=>h.db.prepare('SELECT COUNT(*) n FROM '+table).get().n;
  await assert.rejects(repo.create(uid,'local',rows,()=>++checks<=2));
  assert.equal(count('character_archives'),0);assert.equal(count('character_archive_items'),0);
  assert.equal(h.state.rollbacks,1);
  const saved=await repo.create(uid,'local',rows);assert.equal(count('character_archive_items'),40);
  checks=0;const closed=h.w.setsClosed;
  const stale=await repo.read(saved,()=>++checks<=2);assert.equal(stale.length,0);assert.equal(checks,3);
  assert.equal(h.w.setsClosed,closed+1);
  checks=0;await assert.rejects(repo.remove(saved,()=>++checks===1));
  assert.equal(h.state.rollbacks,2);assert.equal(count('character_archives'),1);assert.equal(count('character_archive_items'),40);
  assert.equal((await repo.read(saved,()=>true)).length,40);assert.equal(h.w.requests,0);
  await repo.remove(saved,()=>true);assert.equal(count('character_archives'),0);h.close();
});

test('an identical replacement header cannot accept a deletion from before the restore', async()=>{
  const h=make();seed(h);await h.choose();await h.model.prepare(h.model.archives[0].key());await h.model.confirm();
  const revision=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const panel=editor(h);await panel.activate();const entry=panel.list[0],consent=gate();
  const old=panel.remove(entry.id,()=>consent.promise);
  revision.begin();assert.equal(panel.ready(),false);
  h.db.prepare('UPDATE character_archive_items SET raw_json=? WHERE archive_id=? AND avatar_id=?')
    .run(JSON.stringify(actor(10000003,88)),entry.id,10000003);
  revision.finish(true);consent.resolve(true);
  assert.equal(await old,false);assert.equal(await panel.open(entry.id),undefined);
  await panel.refresh();assert.equal(panel.ready(),true);assert.equal(panel.list[0].matches(entry),true);
  assert.equal((await panel.open(entry.id)).details.get(10000003).level,88);
  revision.begin();revision.finish(false);assert.equal(panel.ready(),true,'a rollback preserves the current catalog');
  assert.equal(h.w.requests,0);h.close();
});

test('a failed catalog must be reloaded before saving another snapshot',async()=>{
  const h=make();seed(h);await h.choose();await h.model.prepare(h.model.archives[0].key());await h.model.confirm();
  h.w.liveCache.set('character.details.'+uid,JSON.stringify([actor()]));
  const view=editor(h);h.w.onLocalQuery=async()=>{throw Error('temporary storage error');};await view.activate();
  const before=h.state.begins;assert.equal(view.ready(),false);await view.save(uid,[10000003]);
  assert.equal(h.state.begins,before);assert.equal(view.list.length,0);
  h.w.onLocalQuery=undefined;await view.refresh();await view.save(uid,[10000003]);
  assert.deepEqual(Array.from(view.list,entry=>entry.source),['local','windows']);h.close();
});

test('leaving the Windows confirmation before character insertion rolls back unpublished rows',async()=>{
  const h=make();seed(h);await h.choose();await h.model.prepare(h.model.archives[0].key());
  const operation=h.model.confirm();h.model.detach();await operation;
  assert.equal(h.db.prepare('SELECT COUNT(*) n FROM character_archives').get().n,0);
  assert.equal(h.db.prepare('SELECT COUNT(*) n FROM character_archive_items').get().n,0);
  assert.equal(h.state.commits,0);assert.equal(h.state.rollbacks,1);assert.equal(h.w.observed.has('characterArchiveVersion'),false);
  h.close();
});

test('the Windows character copy cancels and retries as one snapshot, excluding duplicate details from progress',async()=>{
  const h=make(),{model:m,w,I}=h;seed(h);await h.choose();await m.prepare(m.archives[0].key());
  const before=w.opened;let total=0;
  h.state.afterBatch=()=>{total=m.writeStatus?.total;m.cancelImportWrite();};
  await m.confirm();assert.equal(total,2);assert.equal(m.issue,I.Cancelled);
  assert.equal(h.state.rollbacks,1);assert.equal(m.canConfirm(),true);assert.equal(w.observed.size,0);
  assert.equal(h.db.prepare('SELECT COUNT(*) n FROM character_archive_items').get().n,0);
  h.state.afterBatch=undefined;let boundary;
  h.state.beforeCommit=()=>{boundary=[m.writeStatus?.processed,m.canCancelWrite()];m.cancelImportWrite();};
  await m.confirm();assert.deepEqual(boundary,[2,false]);
  assert.equal(m.result.inserted,2);assert.equal(m.result.skipped,1);assert.equal(w.opened,before);
  assert.equal(h.state.commits,1);assert.equal(w.requests,0);h.close();
});
