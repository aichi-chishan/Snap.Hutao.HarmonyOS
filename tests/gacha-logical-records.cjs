// Production repository, models, statistics, homepage and UIGF on real in-memory SQLite.
// Historical rows are seeded directly; SDK/network doubles exercise request boundaries only.
const assert=require('node:assert/strict'),test=require('node:test');
const {harness,A,B,big,row,section,file,plain,seedItems}=require('./helpers/uigf-harness.cjs');
function regular(h,archive,id,extra={}){
  const Item=h.load('model/GachaItem').GachaItem;
  const item=Item.fromServer(row(String(id),{uid:archive.uid,...extra}));item.archiveId=archive.id;return item;
}
function beyond(h,archive,id,type=1000,extra={}){
  const Item=h.load('model/GachaItem').GachaItem;
  const item=Item.fromServer({id:String(id),uid:archive.uid,op_gacha_type:String(type),item_id:'250013',
    item_type:'装扮',item_name:'服饰',rank_type:'4',schedule_id:'7',count:'1',time:'2026-10-05 10:00:00',...extra},true);
  item.archiveId=archive.id;return item;
}
const total=entries=>entries.reduce((sum,entry)=>sum+entry.count,0);
const success=list=>({success:true,data:{list}});
const failed=retcode=>({success:false,retcode,userFriendlyMessage:()=>`request failed ${retcode}`});
(async()=>{
  await test('concurrent first opens converge on one archive, never create an empty UID and surface real insert failures',async()=>{
    const h=harness();
    const pending=Array.from({length:12},()=>h.repo.getOrCreateArchive(A));
    const opened=await Promise.all(pending);
    assert.equal(new Set(opened.map(archive=>archive.id)).size,1);
    assert.ok(opened.every(archive=>archive.uid===A&&!archive.isSelected&&archive.id>0));
    assert.equal(h.snapshot().archives.length,1);
    await assert.rejects(h.repo.getOrCreateArchive(''),/UID/);
    h.state.failArchive=Number(B);
    await assert.rejects(h.repo.getOrCreateArchive(B),/archive insert failed/);
    assert.equal(h.snapshot().archives.length,1);assert.equal(h.state.resultSets,h.state.closedSets);
    h.db.close();
  });
  await test('archive selection and deletion reject replaced identities without losing the previous selection', async()=>{
    const h=harness(), first=await h.repo.getOrCreateArchive(A), second=await h.repo.getOrCreateArchive(B);
    seedItems(h.db,[regular(h,first,'1'),regular(h,second,'2')]);
    await h.repo.selectArchive(first.id,A);
    const before=h.snapshot();
    await assert.rejects(h.repo.selectArchive(second.id,A),/已变更/);
    await assert.rejects(h.repo.selectArchive(999,B),/已变更/);
    await assert.rejects(h.repo.deleteArchive(second.id,A),/已变更/);
    assert.deepEqual(h.snapshot(),before);
    const manager=h.load('service/GachaArchiveManageService').GachaArchiveManageService.getInstance();
    const rows=await manager.listRows();
    await h.repo.deleteArchive(first.id,A);
    const replacement=await h.repo.getOrCreateArchive(A);
    assert.notEqual(replacement.id,first.id);
    const newer=h.snapshot();
    assert.throws(()=>manager.deleteReviewed([rows[0]],false),/已变更/);
    assert.deepEqual(h.snapshot(),newer);
    assert.equal(h.state.changes.length,0);
    assert.equal(h.state.resultSets,h.state.closedSets);
    h.db.close();
  });
  await test('wish readers bind retained rows, oversized fallbacks and locale projections to their original archive',async()=>{
    const h=harness(),{repo,db,state,Model,load}=h,owner=await repo.getOrCreateArchive(A);
    const restore=load('data/db/DatabaseRestoreState').DatabaseRestoreState;
    const history=load('service/GachaHistoryService').GachaHistoryService.getInstance();
    const Snapshot=load('model/GachaStatistics').GachaHistorySnapshot;
    state.wishEvents=[{type:301,name:'Period',version:'v',banner:'',from:Date.UTC(2026,9,4),to:Date.UTC(2026,9,6),upOrange:[],upPurple:[]}];
    seedItems(db,[regular(h,owner,'1')]);
    const model=new Model();await model.load('');
    const cached=model.historySnapshot,uncached=new Snapshot(owner.id,owner.uid,model.items,0,owner.restoreVersion);
    assert.equal(cached.restoreVersion,owner.restoreVersion);assert.equal(uncached.allItems,undefined);
    restore.begin();
    await assert.rejects(model.reloadItems(),/已变更/);assert.equal(model.items.length,0);
    restore.finish(false);
    await model.reloadItems();assert.equal(model.items.length,1,'a rolled back restore keeps a valid snapshot');
    db.prepare("UPDATE gacha_items SET name='other' WHERE archive_id=?").run(owner.id);
    restore.begin();restore.finish(true);
    const before=state.readIds.length;
    for(const read of [()=>model.reloadStats(()=>true),()=>model.reloadItems(),
      ()=>history.buildHistory(owner.id,false,cached),()=>history.buildHistory(owner.id,false,uncached),
      ()=>repo.getItems(owner.id,301,10,0,owner),()=>repo.getItemsByArchive(owner.id,undefined,undefined,A,owner.restoreVersion)]){
      await assert.rejects(read(),/已变更/);
    }
    assert.equal(state.readIds.length,before,'a replaced generation is rejected before opening a record cursor');
    await model.load('');assert.equal(model.items[0].name,'other');
    model.historySnapshot=cached;await model.reloadItems();
    assert.equal(model.items[0].name,'other','a recycled UID and ID cannot match a previous snapshot');
    const fresh=await repo.findArchive(A);model.historySnapshot=undefined;
    db.prepare('UPDATE gacha_archives SET uid=? WHERE id=?').run(B,owner.id);
    for(const read of [()=>model.reloadStats(),()=>model.reloadItems(),()=>repo.getItems(owner.id,301,10,0,fresh),
      ()=>repo.getItemsByArchive(owner.id,undefined,undefined,A,fresh.restoreVersion),
      ()=>history.buildHistory(owner.id,false,new Snapshot(owner.id,A,[regular(h,owner,'1')],0,fresh.restoreVersion))]){
      await assert.rejects(read(),/已变化/);
    }
    assert.equal(model.items.length,0);assert.equal(state.resultSets,state.closedSets);db.close();
  });
  await test('an obsolete wish pool stops at the first batch and closes its cursor before sorting',async()=>{
    const h=harness(),owner=await h.repo.getOrCreateArchive(A);
    seedItems(h.db,Array.from({length:2051},(_,i)=>regular(h,owner,String(i+1))));
    const Item=h.load('model/GachaItem').GachaItem;let checks=0,comparisons=0;
    const compare=Item.compareIds;
    Item.compareIds=(a,b)=>{comparisons++;return compare(a,b);};
    await assert.rejects(h.repo.getItems(owner.id,301,10,0,owner,()=>{
      if(++checks===2)throw Error('superseded');
    }),/superseded/);
    assert.equal(checks,2);assert.equal(comparisons,0);assert.equal(h.state.resultSets,h.state.closedSets);
    Item.compareIds=compare;h.db.close();
  });
  await test('restore replaces even identical archive headers; previous dialogs, reviews, exports and list actions lose ownership',async()=>{
    const h=harness(), archive=await h.repo.getOrCreateArchive(A);
    const restore=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;
    const model=new h.Model(),manager=h.load('service/GachaArchiveManageService').GachaArchiveManageService.getInstance();
    seedItems(h.db,[regular(h,archive,'10')]);
    await model.load('');
    const pending=new Map([[A,[regular(h,archive,'7')]]]);
    const old=await manager.listRows(),review=await h.repo.reviewImports(pending,()=>{});
    const initial=h.snapshot(),transactions=h.state.begins;
    restore.begin();
    await assert.rejects(model.deleteCurrentArchive(),/已变更/);
    await assert.rejects(model.selectArchive(archive.id),/已变更/);
    assert.throws(()=>manager.deleteReviewed(old,true),/已变更/);
    await assert.rejects(h.repo.importArchives(pending,true,review),/已变化/);
    await assert.rejects(h.repo.insertItems(pending.get(A),archive.restoreVersion),/已变更/);
    await assert.rejects(h.repo.replaceFetchedWindow(pending.get(A),301,archive.restoreVersion),/已变更/);
    assert.equal(h.state.begins,transactions);assert.deepEqual(h.snapshot(),initial);
    // Post-commit cleanup still owns the session. Keep UID, archive ID and physical bounds unchanged.
    h.db.prepare("UPDATE gacha_items SET name='restored',item_id=10000002 WHERE archive_id=?").run(archive.id);
    const after=h.snapshot();
    await assert.rejects(model.deleteCurrentArchive(),/已变更/);
    restore.finish(true);
    const fresh=await manager.listRows();
    assert.deepEqual(fresh.map(r=>[r.id,r.uid,r.count,r.lastRowId]),old.map(r=>[r.id,r.uid,r.count,r.lastRowId]));
    assert.notEqual(fresh[0].restoreVersion,old[0].restoreVersion);
    await assert.rejects(model.deleteCurrentArchive(),/已变更/);
    await assert.rejects(model.selectArchive(archive.id),/已变更/);
    assert.throws(()=>manager.deleteReviewed(old,true),/已变更/);
    await assert.rejects(h.repo.importArchives(pending,true,review),/已变化/);
    await assert.rejects(h.service.buildExportJson([A],'v4.2',old),/已变更/);
    assert.deepEqual(h.snapshot(),after);assert.equal(h.state.changes.length,0);
    await model.load('');
    const next=await h.repo.reviewImports(pending,()=>{});
    const rolled=h.state.rollbacks;
    await assert.rejects(h.repo.importArchives(pending,true,next,()=>{},progress=>{
      if(progress.committing)restore.begin();
    }),/已变化/);
    assert.equal(h.state.rollbacks,rolled+1);
    restore.finish(false);
    assert.deepEqual(h.snapshot(),after);
    assert.equal(await h.repo.importArchives(pending,true,next),1);
    const exportText=await h.service.buildExportJson([A]);
    assert.equal(JSON.parse(exportText).hk4e[0].list.length,2);
    assert.ok(!exportText.includes('restoreVersion'));
    await model.deleteCurrentArchive();assert.equal(h.snapshot().archives.length,0);
    assert.equal(h.state.resultSets,h.state.closedSets);
    console.log('HOST_WISH_RESTORE',JSON.stringify({oldArchive:archive.id,storedAfterRestore:after.items.length,
      importRollbacks:1,reusedAfterRollback:true}));
    h.db.close();
  });
  await test('settings counts archive cursors in one read, separating ordinary wishes, Miliastra and empty archives',async()=>{
    const h=harness(), manager=h.load('service/GachaArchiveManageService').GachaArchiveManageService.getInstance();
    const first=await h.repo.getOrCreateArchive(A),second=await h.repo.getOrCreateArchive(B);
    const cursor='9223372036854775806';
    const standard=regular(h,first,cursor,{gacha_type:'400'});
    const ugc=beyond(h,first,cursor,20022);
    seedItems(h.db,[standard,{...standard,gachaId:'000'+cursor},ugc,{...ugc,gachaId:'00'+cursor},
      ...[1000,2000,20011,20012,20021].map((type,i)=>beyond(h,first,String(i+10),type)),
      ...[100,200,301,302,500].map((type,i)=>regular(h,first,String(i+10),{gacha_type:String(type)}))]);
    await h.repo.selectArchive(first.id,A);
    const reads=h.state.resultSets;h.state.readIds=[];
    const totals=await manager.listRows();
    assert.deepEqual(Array.from(totals,r=>[r.id,r.uid,r.isSelected,r.count,r.physicalCount,r.lastRowId]),
      [[first.id,A,true,12,14,14],[second.id,B,false,0,0,0]]);
    assert.equal(h.state.resultSets-reads,1);assert.deepEqual(h.state.readIds,[]);
    assert.equal(await h.repo.countAll(first.id),12);
    h.db.prepare('UPDATE gacha_items SET item_id=0, rank_type=0 WHERE id=2').run();
    h.state.readIds=[];
    assert.equal((await manager.listRows())[0].count,12);
    assert.deepEqual(h.state.readIds,[first.id],'legacy rows are verified for just the ambiguous archive');
    h.db.prepare('UPDATE gacha_items SET item_id=999 WHERE id=2').run();
    await assert.rejects(manager.listRows(),/冲突/);
    h.db.prepare("UPDATE gacha_items SET gacha_id='bad' WHERE id=2").run();
    await assert.rejects(manager.listRows(),/无效/);
    assert.equal(h.state.resultSets,h.state.closedSets);h.db.close();
  });
  await test('settings rejects stale single and clear-all confirmations after append or equal-sized replacement',async()=>{
    const h=harness(),first=await h.repo.getOrCreateArchive(A),second=await h.repo.getOrCreateArchive(B);
    const manager=h.load('service/GachaArchiveManageService').GachaArchiveManageService.getInstance();
    const empty=await manager.listRows();
    seedItems(h.db,[regular(h,first,'10')]);
    assert.throws(()=>manager.deleteReviewed([empty[0]],false),/明细已变更/);
    const before=await manager.listRows();
    h.db.prepare('DELETE FROM gacha_items WHERE archive_id=?').run(first.id);
    seedItems(h.db,[regular(h,first,'20')]);
    const current=h.snapshot();
    assert.throws(()=>manager.deleteReviewed(before,true),/明细已变更/);
    assert.deepEqual(h.snapshot(),current);
    const stable=await manager.listRows();seedItems(h.db,[regular(h,second,'11')]);
    assert.throws(()=>manager.deleteReviewed(stable,true),/明细已变更/);
    manager.deleteReviewed([stable[0]],false);
    assert.deepEqual(h.snapshot().archives.map(row=>row.uid),[B]);
    assert.deepEqual(h.snapshot().items.map(row=>row.gacha_id),['11']);
    assert.equal(h.state.changes.length,1);assert.equal(h.state.resultSets,h.state.closedSets);h.db.close();
  });
  await test('large settings catalogs do not project or sort every wish on the UI runtime',async()=>{
    const h=harness(),manager=h.load('service/GachaArchiveManageService').GachaArchiveManageService.getInstance();
    h.db.exec(`WITH RECURSIVE seq(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM seq WHERE x<1024)
      INSERT INTO gacha_archives(uid) SELECT CAST(100000000+x AS TEXT) FROM seq;
      WITH RECURSIVE seq(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM seq WHERE x<100000)
      INSERT INTO gacha_items(archive_id,gacha_id,gacha_type,item_id,rank_type)
      SELECT 1+(x%1000),CAST(9007199254740992+x AS TEXT),301,42,5 FROM seq;
      INSERT INTO gacha_items(archive_id,gacha_id,gacha_type,item_id,rank_type)
      SELECT archive_id,'00'||gacha_id,gacha_type,item_id,rank_type FROM gacha_items;`);
    const rows=await manager.listRows();
    assert.equal(rows.length,1024);assert.equal(rows.filter(row=>row.count===100).length,1000);
    assert.equal(rows.reduce((sum,row)=>sum+row.physicalCount,0),200000);
    assert.equal(h.state.sqlReads.length,1);assert.equal(h.state.readIds.length,0);
    assert.equal(h.state.resultSets,h.state.closedSets);
    console.log('HOST_ARCHIVE_SETTINGS',JSON.stringify({archives:rows.length,physical:200000,logical:100000,
      summaryQueries:h.state.sqlReads.length,detailReads:h.state.readIds.length}));
    manager.deleteReviewed(rows,true);assert.equal(h.snapshot().archives.length,0);
    assert.equal(h.state.resultSets,h.state.closedSets);h.db.close();
  });
  await test('clear-all is bound to the reviewed set and a partial delete rolls back details and headers together',async()=>{
    const h=harness(),first=await h.repo.getOrCreateArchive(A);
    const manager=h.load('service/GachaArchiveManageService').GachaArchiveManageService.getInstance();
    seedItems(h.db,[regular(h,first,'1')]);
    const one=await manager.listRows();
    const second=await h.repo.getOrCreateArchive(B);
    seedItems(h.db,[regular(h,second,'2')]);
    const before=h.snapshot();
    assert.throws(()=>manager.deleteReviewed(one,true),/已变更/);
    const both=await manager.listRows();
    for(const table of ['gacha_items','gacha_archives']){
      h.db.exec(`CREATE TRIGGER partial BEFORE DELETE ON ${table} WHEN OLD.id=2 BEGIN SELECT RAISE(IGNORE); END;`);
      assert.throws(()=>manager.deleteReviewed(both,true),/未全部删除/);
      assert.deepEqual(h.snapshot(),before);
      assert.equal(h.state.changes.length,0);
      h.db.exec('DROP TRIGGER partial');
    }
    manager.deleteReviewed(both,true);
    assert.deepEqual(h.snapshot(),{archives:[],items:[]});
    assert.deepEqual(h.state.changes.map(change=>change[0]),['gachaDataVersion']);
    assert.equal(h.state.resultSets,h.state.closedSets);
    h.db.close();
  });
  await test('device ratio 2559 physical / 1616 logical agrees across homepage, overview, history, collection, paging and UIGF',async()=>{
    const h=harness(),{repo,db,state,service,Model,snapshot,load}=h;
    const archive=await repo.getOrCreateArchive(A),otherArchive=await repo.getOrCreateArchive(B);
    const base=1793884800001694000n,records=[],events=[];
    for(let index=0;index<215;index++)records.push(regular(h,archive,base+BigInt(index),
      {gacha_type:'200',item_id:'10000042',name:'刻晴'}));
    for(let index=0;index<1094;index++){
      const item=regular(h,archive,base+215n+BigInt(index),{gacha_type:index%2?'400':'301',item_id:'10000042',name:'刻晴'});
      records.push(item);events.push(item);
    }
    for(let index=0;index<292;index++)records.push(regular(h,archive,base+1309n+BigInt(index),
      {gacha_type:'302',item_id:'11501',name:'风鹰剑',item_type:'武器'}));
    for(let index=0;index<15;index++)records.push(beyond(h,archive,base+BigInt(index)));
    seedItems(db,records.concat(events.slice(0,943)));
    state.avatarMetadata=[{id:10000042,name:'刻晴',canonicalName:'刻晴',quality:5,icon:'avatar'}];
    state.weaponMetadata=[{id:11501,name:'风鹰剑',canonicalName:'风鹰剑',rankLevel:5,icon:'weapon'}];
    state.wishEvents=[301,400].map(type=>({type,name:String(type),version:'fixture',banner:'',
      from:Date.parse('2026-10-05T00:00:00Z'),to:Date.parse('2026-10-06T00:00:00Z'),upOrange:[10000042],upPurple:[]}));
    const original=snapshot();assert.equal(original.items.length,2559);
    assert.equal(await repo.countAll(archive.id),1616);
    for(const [type,count]of [[200,215],[301,1094],[302,292],[1000,15]]){
      assert.equal(await repo.countByType(archive.id,type),count);
      assert.equal((await repo.getItemsByType(archive.id,type)).length,count);
      const ids=await repo.getAllGachaIds(archive.id,type);assert.equal(ids.length,count);assert.equal(new Set(ids).size,count);
    }
    const model=new Model();await model.load('');
    assert.equal(model.currentUid,A);assert.equal(model.gameAccountUid,'');assert.equal(model.stats.totalPulls,1601);
    assert.equal(model.stats.pools.find(pool=>pool.gachaType===301).totalCount,1094);
    assert.equal(model.stats.pools.find(pool=>pool.gachaType===1000).totalCount,15);
    assert.equal(model.items.length,1094);assert.equal(total(model.stats.avatars)+total(model.stats.weapons),1601);
    const Home=load('viewmodel/HomeViewModel').HomeViewModel,home=new Home();await home.reloadGacha(A);
    assert.equal(home.gachaTotal,1601);assert.equal(home.gachaPools.find(pool=>pool.gachaType===301).totalCount,1094);
    const homePages=home.gachaPages;
    assert.equal(homePages.find(page=>page.uid===A).totalCount(),1601);assert.equal(homePages.find(page=>page.uid===B).totalCount(),0);
    const histories=load('service/GachaHistoryService').GachaHistoryService.getInstance();
    state.readIds=[];
    const history=await histories.buildHistory(archive.id,false,model.historySnapshot);
    assert.deepEqual(state.readIds,[],'the current archive snapshot already owns every logical record');
    assert.deepEqual(plain(history.map(period=>[period.type,period.totalCount,period.orangeUps[0].count])),[[301,547,547],[400,547,547]]);
    assert.equal((await histories.buildHistory(otherArchive.id,false,model.historySnapshot)).length,0);
    assert.deepEqual(state.readIds,[otherArchive.id],'a snapshot cannot cross archive boundaries');
    const newest=String(base+1308n),page=await repo.getItems(archive.id,301,7,3);
    assert.equal(page.length,7);assert.equal(page[0].gachaId,String(BigInt(newest)-3n));assert.equal(new Set(page.map(item=>item.gachaId)).size,7);
    const text=await service.buildExportJson([A]),output=JSON.parse(text),prepared=service.prepareImport(text);
    assert.equal(output.hk4e[0].list.length,1601);assert.equal(output.hk4e_ugc[0].list.length,15);
    assert.equal(output.hk4e[0].list.filter(item=>item.gacha_type==='400').length,547);
    assert.deepEqual(plain(prepared.preview().archives.map(entry=>[entry.totalCount,entry.standardCount,entry.beyondCount])),[[1616,1601,15]]);
    const imported=await service.importPrepared(prepared,[A],undefined,true);assert.equal(imported.ok,true,imported.message);
    assert.equal(imported.inserted,0);assert.equal(imported.skipped,1616);assert.deepEqual(snapshot(),original);
    await model.selectArchive(otherArchive.id);assert.equal(model.currentUid,B);assert.equal(model.stats.totalPulls,0);assert.equal(model.items.length,0);
    await model.selectArchive(archive.id);assert.equal(model.currentUid,A);assert.equal(model.items.length,1094);
    assert.equal(state.resultSets,state.closedSets);db.close();
  });
  await test('historical missing fields enrich only owned copies, known item aliases merge and exact decimal IDs keep namespace and UID scope',async()=>{
    const h=harness(),{repo,db,service,load,snapshot}=h;
    const a=await repo.getOrCreateArchive(A),b=await repo.getOrCreateArchive(B);
    const missing=regular(h,a,'000'+big,{item_id:'',name:'',item_type:'',rank_type:0,count:0,time:''});
    const known=regular(h,a,big,{item_id:'10000042',name:'刻晴'});
    const alias=regular(h,a,big,{item_id:'10000042',name:'Keqing',item_type:'Character'});
    const ugc=beyond(h,a,big,20011),other=regular(h,b,big,{item_id:'11501',name:'风鹰剑',item_type:'武器'});
    seedItems(db,[missing,known,alias,ugc,other]);const before=snapshot();
    const items=await repo.getItemsByArchive(a.id);assert.equal(items.length,2);
    const projected=items.find(item=>item.gachaType===400);
    assert.equal(projected.gachaId,big);assert.equal(projected.itemId,10000042);assert.equal(projected.rankType,5);assert.equal(projected.count,1);
    assert.equal(projected.name,'刻晴');assert.equal(projected.gachaType,400);
    assert.equal(await repo.countAll(a.id),2);assert.equal(await repo.countAll(b.id),1);
    const output=await service.buildExportJson([A,B]);assert.equal(service.prepareImport(output).preview().totalCount,3);
    assert.deepEqual(snapshot(),before);
    const aliasFile=file([section(A,[row('000'+big,{item_id:'10000042',name:'刻晴'}),row(big,{item_id:'10000042',name:'Keqing',item_type:'Character'})])]);
    const prepared=service.prepareImport(aliasFile);assert.equal(prepared.preview().totalCount,1);assert.equal(prepared.select().get(A)[0].gachaId,big);
    const wire=load('service/UigfImportTransfer').UigfImportTransfer.encode(prepared,()=>{});
    assert.equal((await load('service/UigfImportTransfer').UigfImportTransfer.adopt(wire,()=>{})).preview().totalCount,1);
    db.close();
  });
  await test('same-namespace content conflicts diagnose fields and retain all raw rows, including exact original pool identities',async()=>{
    const variants=[['item_id','10000002','物品 ID'],['gacha_type','301','原始卡池'],['time','2026-10-05 10:00:01','时间'],
      ['count','2','数量'],['rank_type','4','星级']];
    for(const [field,value,label]of variants){
      const h=harness(),a=await h.repo.getOrCreateArchive(A),safe=await h.repo.getOrCreateArchive(B);
      seedItems(h.db,[regular(h,a,big),regular(h,a,'0'+big,{[field]:value})]);const before=h.snapshot();
      for(const read of [()=>h.repo.getItemsByArchive(a.id),()=>h.repo.getItemsByType(a.id,200),()=>h.repo.getItems(a.id,301,1,0),
        ()=>h.repo.countAll(a.id),()=>h.repo.countByType(a.id,301),()=>h.repo.getAllGachaIds(a.id,301),()=>h.service.buildExportJson([A])]){
        await assert.rejects(read,error=>error.message.includes(big)&&error.message.includes(label)&&error.message.includes('数据库行 1/2'));
      }
      assert.deepEqual(h.snapshot(),before);assert.equal(JSON.parse(await h.service.buildExportJson([safe.uid])).hk4e[0].list.length,0);h.db.close();
    }
    for(const changed of [{op_gacha_type:'20012'},{op_gacha_type:'2000'},{schedule_id:'8'}]){
      const h=harness(),a=await h.repo.getOrCreateArchive(A);seedItems(h.db,[beyond(h,a,big,20011),beyond(h,a,big,20011,changed)]);
      await assert.rejects(h.repo.getItemsByArchive(a.id),/冲突.*颂愿 ID/);h.db.close();
    }
  });
  await test('import and incremental writes reject conflicting known identities and roll back every selected UID or earlier batch',async()=>{
    const h=harness(),a=await h.repo.getOrCreateArchive(A);await h.repo.insertItems([regular(h,a,'10')]);const before=h.snapshot();
    const prepared=h.service.prepareImport(file([section(B,[row('1')]),section(A,[row('10',{item_id:'10000002'})])]));
    const result=await h.service.importPrepared(prepared,[B,A],undefined,true);
    assert.equal(result.ok,false);assert.match(result.message,/UID 100000001.*普通 ID 10.*物品 ID/);assert.deepEqual(h.snapshot(),before);
    const many=Array.from({length:501},(_,index)=>regular(h,a,String(index+20)));
    many.push(regular(h,a,'10',{item_id:'10000002'}));
    await assert.rejects(h.repo.insertItems(many),/冲突/);assert.deepEqual(h.snapshot(),before);
    assert.equal(await h.repo.insertItems([regular(h,a,'00010'),regular(h,a,'11'),regular(h,a,'00011')]),1);
    assert.equal(await h.repo.countAll(a.id),2);h.db.close();
  });
  await test('100000 history cap applies after global cursor ordering and projection, leaving complete statistics and stable pool selection',async()=>{
    const {repo,db,Model,state}=harness(),archive=await repo.getOrCreateArchive(A);
    db.exec(`WITH RECURSIVE sequence(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM sequence WHERE i<100005)
      INSERT INTO gacha_items(archive_id,gacha_type,item_id,count,time,name,item_type,rank_type,gacha_id,schedule_id)
      SELECT ${archive.id},CASE WHEN i%2=0 THEN 301 ELSE 400 END,11301,1,
        CASE WHEN i=0 THEN '2026-10-06 10:00:00' ELSE '2026-10-05 10:00:00' END,'fixture','武器',3,
        printf('%lld',9007199254740993+i),0 FROM sequence;
      INSERT INTO gacha_items(archive_id,gacha_type,item_id,count,time,name,item_type,rank_type,gacha_id,schedule_id)
        SELECT archive_id,gacha_type,item_id,count,time,name,item_type,rank_type,'00'||gacha_id,schedule_id FROM gacha_items;`);
    assert.equal(db.prepare('SELECT count(*) AS n FROM gacha_items').get().n,200012);
    const newest=String(9007199254740993n+100005n),oldestVisible=String(9007199254740993n+6n);
    state.columnLookups=0;
    assert.equal(await repo.countAll(archive.id),100006);
    assert.equal(state.columnLookups,11,'column positions are looked up once for 200012 physical rows');
    state.columnLookups=0;
    const page=await repo.getItems(archive.id,301,100000,0);
    assert.equal(state.columnLookups,11);
    assert.equal(page.length,100000);assert.equal(new Set(page.map(item=>item.gachaId)).size,100000);
    assert.equal(page[0].gachaId,newest);assert.equal(page.at(-1).gachaId,oldestVisible);
    const tail=await repo.getItems(archive.id,301,10,99999);assert.equal(tail.length,7);assert.equal(tail[0].gachaId,oldestVisible);
    assert.equal((await repo.getItems(archive.id,301,10,100006)).length,0);assert.equal((await repo.getItems(archive.id,301,0,0)).length,0);
    await assert.rejects(repo.getItems(archive.id,301,-1,0),/分页/);await assert.rejects(repo.getItems(archive.id,301,10,0.5),/分页/);
    state.readIds=[];const model=new Model();await model.load('');
    assert.deepEqual(state.readIds,[archive.id]);assert.equal(model.stats.totalPulls,100006);assert.equal(model.items.length,100000);
    assert.equal(model.items[0].gachaId,newest);assert.equal(model.items.at(-1).gachaId,oldestVisible);
    await model.selectPool(200);assert.equal(model.items.length,0);await model.selectPool(301);assert.equal(model.items.length,100000);
    assert.deepEqual(state.readIds,[archive.id],'return to the capped pool without scanning the SQLite rows again');
    assert.equal(model.historySnapshot.allItems,undefined,'never expose a truncated snapshot as complete period data');
    assert.equal(model.items[0].gachaId,newest);assert.equal(model.stats.totalPulls,100006);assert.equal(state.resultSets,state.closedSets);db.close();
  });
  await test('counts avoid sorting and pool reads sort only the requested rows while checking all namespaces',async()=>{
    const h=harness(),a=await h.repo.getOrCreateArchive(A);
    const Item=h.load('model/GachaItem').GachaItem;
    const rows=Array.from({length:1200},(_,i)=>regular(h,a,String(i+1),{gacha_type:302}));
    rows.push(regular(h,a,'0002001'),regular(h,a,'2002',{gacha_type:301}),regular(h,a,'2001'));
    seedItems(h.db,rows);
    let comparisons=0;
    const original=Item.compareIds;
    Item.compareIds=(left,right)=>{comparisons++;return original(left,right);};
    try {
      assert.equal(await h.repo.countAll(a.id),1202);
      assert.equal(await h.repo.countByType(a.id,301),2);
      assert.equal(comparisons,0);
      assert.deepEqual(Array.from(await h.repo.getItemsByType(a.id,301),r=>r.gachaId),['2001','2002']);
      assert.ok(comparisons>0&&comparisons<5);
      seedItems(h.db,[regular(h,a,'2',{gacha_type:302,item_id:987654})]);
      await assert.rejects(h.repo.getItemsByType(a.id,301),/冲突/);
      assert.equal(h.state.resultSets,h.state.closedSets);
    } finally {Item.compareIds=original;h.db.close();}
  });
  await test('watermark includes stored 400 rows and canonical IDs, repeat refreshes are idempotent and overlap conflicts are visible',async()=>{
    const h=harness(),a=await h.repo.getOrCreateArchive(A),base=9007199254740993n;
    seedItems(h.db,[regular(h,a,base),regular(h,a,'00'+base)]);const original=h.snapshot().items;
    const wishes=h.load('service/GachaLogService').GachaLogService.getInstance();
    const response=[row(String(base+1n),{uid:A}),row('000'+base,{uid:A})];h.state.wishReplies.push(success(response));
    let progress;let result=await wishes.importByUrl('fixture',A,value=>{progress=value;},false,[301]);
    assert.equal(result.ok,true,result.message);assert.equal(result.fetchedCount,1);assert.equal(progress.pools[0].duplicates,1);
    assert.deepEqual(h.snapshot().items.slice(0,2),original);assert.equal(await h.repo.countByType(a.id,301),2);
    h.state.wishReplies.push(success(response));result=await wishes.importByUrl('fixture',A,()=>{},false,[301]);assert.equal(result.ok,true);assert.equal(result.fetchedCount,0);
    const before=h.snapshot();h.state.wishReplies.push(success([row(String(base+1n),{uid:A,item_id:'10000002'})]));
    result=await wishes.importByUrl('fixture',A,value=>{progress=value;},false,[301]);
    assert.equal(result.ok,false);assert.equal(result.fetchedCount,0);assert.match(result.message,/冲突.*物品 ID/);assert.equal(progress.running,false);assert.equal(progress.pools[0].failed,true);
    assert.deepEqual(h.snapshot(),before);h.db.close();
  });
  await test('explicit full refresh validates before deletion, rolls back disk failures, then replaces only its confirmed window',async()=>{
    const h=harness(),a=await h.repo.getOrCreateArchive(A);
    seedItems(h.db,[regular(h,a,'1'),regular(h,a,'005'),regular(h,a,'5'),regular(h,a,'7'),regular(h,a,'9',{gacha_type:'302'})]);
    const before=h.snapshot();await assert.rejects(h.repo.replaceFetchedWindow([regular(h,a,'5',{item_id:'10000002'})],301),/冲突/);
    assert.deepEqual(h.snapshot(),before);
    h.state.failBatch=h.state.batches+1;await assert.rejects(h.repo.replaceFetchedWindow([regular(h,a,'5'),regular(h,a,'6')],301),/failure/);
    assert.deepEqual(h.snapshot(),before);h.state.failBatch=0;
    assert.equal(await h.repo.replaceFetchedWindow([regular(h,a,'0005'),regular(h,a,'6')],301),2);
    assert.deepEqual(h.snapshot().items.map(item=>item.gacha_id).sort(),['1','5','6','9']);assert.equal(await h.repo.countAll(a.id),4);h.db.close();
  });
  await test('an incomplete delete in a second refresh batch rolls back every row and a complete refresh retains omitted fields',async()=>{
    const h=harness(),a=await h.repo.getOrCreateArchive(A);
    seedItems(h.db,Array.from({length:503},(_,i)=>regular(h,a,String(i+1))));
    const before=h.snapshot();
    h.db.exec("CREATE TRIGGER skip_wish BEFORE DELETE ON gacha_items WHEN OLD.gacha_id = '501' BEGIN SELECT RAISE(IGNORE); END;");
    const replacement=regular(h,a,'1',{item_id:0,name:'',item_type:'',rank_type:0});
    await assert.rejects(h.repo.replaceFetchedWindow([replacement],301),/未完整删除/);
    assert.deepEqual(h.snapshot(),before);assert.equal(h.state.batches,0);
    h.db.exec('DROP TRIGGER skip_wish');
    assert.equal(await h.repo.replaceFetchedWindow([replacement],301),1);
    const rows=h.snapshot().items;assert.equal(rows.length,1);
    assert.deepEqual([rows[0].name,rows[0].rank_type,rows[0].item_id,rows[0].item_type],['fixture',5,10000001,'角色']);
    assert.equal(replacement.name,'');assert.equal(replacement.itemId,0);
    assert.equal(h.state.resultSets,h.state.closedSets);h.db.close();
  });
  await test('a page makes at most three network attempts and permanent auth or risk errors never retry',async()=>{
    for(const responses of [[failed(-2),failed(-1),failed(-2),success([])],
      [failed(-2),failed(-1),success([row('1',{uid:A})])],[failed(-101),success([])],[failed(1034),success([])]]){
      const h=harness();h.state.wishReplies.push(...responses);const code=responses[0].retcode;
      const result=await h.load('service/GachaLogService').GachaLogService.getInstance().importByUrl('fixture',A,()=>{},false,[301]);
      assert.equal(h.state.wishRequests.length,code===-101||code===1034?1:3);
      assert.equal(result.ok,responses[2]?.success===true);assert.equal(h.snapshot().items.length,result.ok?1:0);h.db.close();
    }
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
