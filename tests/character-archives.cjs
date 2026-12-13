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
