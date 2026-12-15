// CI exercises the packaged index and the live-data fallback against the real read-only SQLite projections.
const assert = require('node:assert/strict');
const { test } = require('node:test');
const { harness, A, big, plain, seedItems } = require('./helpers/uigf-harness.cjs');

test('every shippable wish rarity agrees with source metadata and the two item namespaces stay separate',async()=>{
  const h=harness(), {WishRankIndex,WishRankService}=h.load('service/WishRankService');
  const packed=h.state.readRanks();
  const ranks=WishRankIndex.parse(packed);
  for(const [file,type,field] of [['avatar_meta.json',301,'quality'],['weapon_meta.json',302,'rankLevel'],['BeyondItem.json',20011,'RankLevel']]){
    const rows=JSON.parse(await h.state.readCatalog(file));
    for(const row of rows){
      const id=row.id??row.Id, rank=row[field];
      const expected=rank<=5 && (type===20011 || rank>=3) ? rank : -1;
      assert.equal(ranks.rank({itemId:id,gachaType:type,rankType:-1}),expected,file+' '+id);
    }
  }
  for(const [id,type] of [[11301,2000],[250013,301],[999999999,200],[0,400]]) {
    assert.equal(ranks.rank({itemId:id,gachaType:type,rankType:4}),4);
  }
  const first=WishRankService.read();
  assert.equal(WishRankService.read(),first);
  assert.ok(await first);assert.equal(h.state.rankReads,1);
  assert.deepEqual(h.state.catalogReads,[],'no full metadata parse on the homepage');
  for(const broken of [packed.subarray(0,10),packed.subarray(0,packed.length-1),Buffer.alloc(32),Buffer.alloc(131073)]) {
    assert.throws(()=>WishRankIndex.parse(broken));
  }
  const corrupt=Buffer.from(packed);corrupt[16]=9;assert.throws(()=>WishRankIndex.parse(corrupt));
  const repeated=Buffer.from(packed);repeated.copy(repeated,17,12,17);assert.throws(()=>WishRankIndex.parse(repeated));
  const same=[{itemId:11301,gachaType:400,rankType:3}];
  assert.equal(ranks.project(same),same);
  const mixed=[{...same[0],gachaId:'000'+big,rankType:5},same[0]];
  const copy=ranks.project(mixed);
  assert.equal(mixed[0].rankType,5);assert.equal(copy[0].rankType,3);
  assert.equal(copy[0].gachaId,'000'+big);assert.equal(copy[1],same[0]);
  assert.equal(copy[0].recordedRankType,5);assert.equal(copy[1].recordedRankType,undefined);
  assert.equal(copy[0].rankStars(),'★★★');
  assert.equal(h.load('model/GachaItem').GachaItem.fromServer({rank_type:50000}).rankStars(),'—');
  h.db.close();
});

test('conflicting UIGF values only change display. Home, pity, periods, collections and history agree without rewriting rows or exports',async()=>{
  const h=harness(), {state,db,repo,Model,load,snapshot,service}=h;
  const archive=await repo.getOrCreateArchive(A);
  const Item=load('model/GachaItem').GachaItem;
  const make=(offset,type,itemId,rank,name)=>{
    const beyond=type===20011;
    const x=Item.fromServer({id:(BigInt(big)+BigInt(offset)).toString(),uid:A,gacha_type:String(type),
      op_gacha_type:String(type),item_id:String(itemId),count:'1',time:'2026-10-05 10:00:00',
      name,item_name:name,item_type:beyond?'装扮':itemId===11301?'武器':'角色',rank_type:String(rank),schedule_id:beyond?'45':'0'},beyond);
    x.archiveId=archive.id;return x;
  };
  seedItems(db,[make(0,301,10000042,4,'刻晴'),make(1,301,11301,5,'冷刃'),make(2,301,11301,3,'冷刃'),make(0,20011,250013,5,'装扮')]);
  state.avatarMetadata=[{id:10000042,name:'刻晴',quality:5,icon:'avatar'}];
  state.weaponMetadata=[{id:11301,name:'冷刃',rankLevel:3,icon:'blade'}];
  state.wishEvents=[{type:301,name:'period',version:'7.2',banner:'',from:Date.parse('2026-10-05T00:00:00Z'),
    to:Date.parse('2026-10-06T00:00:00Z'),upOrange:[10000042],upPurple:[]}];
  const before=snapshot(), exported=await service.buildExportJson([A]);
  const primary=[];
  await load('service/GachaHomeStatService').GachaHomeStatService.loadArchivePages(A,()=>true,page=>primary.push(page));
  assert.equal(primary.length,1);
  const home=primary[0].pools[0];
  assert.deepEqual([home.totalCount,home.fiveStarCount,home.fourStarCount,home.sinceLastFive],[3,1,0,2]);
  const model=new Model();await model.load('');
  const normal=model.stats.pools.find(x=>x.gachaType===301),beyond=model.stats.pools.find(x=>x.gachaType===2000);
  assert.deepEqual([normal.fiveStarCount,normal.fourStarCount,normal.threeStarCount,normal.sinceLastFive],[1,0,2,2]);
  assert.equal(normal.fiveDetails[0].isUp,true);
  assert.deepEqual([beyond.fiveStarCount,beyond.otherStarCount],[0,1]);
  assert.deepEqual(plain(model.items.map(x=>x.rankType)),[3,3,5]);
  assert.deepEqual(plain(model.items.map(x=>x.recordedRankType??0)),[0,5,4]);
  assert.equal(model.adjustedRanks(false),2);assert.equal(model.adjustedRanks(true),1);
  const uid=model.currentUid;model.currentUid='100000002';
  assert.equal(model.adjustedRanks(false),0);assert.equal(model.adjustedRanks(true),0);
  model.currentUid=uid;
  assert.equal(model.stats.weapons[0].rankType,3);assert.equal(model.stats.weapons[0].count,2);
  const history=load('service/GachaHistoryService').GachaHistoryService.getInstance();
  for(const snap of [model.historySnapshot,undefined]) {
    const [period]=await history.buildHistory(archive.id,false,snap);
    assert.deepEqual(plain(period.obtained.map(x=>[x.rankType,x.count])),[[5,1],[3,2]]);
  }
  model.historySnapshot=undefined;await model.selectPool(2000);
  assert.deepEqual(plain(model.items.map(x=>x.rankType)),[2]);
  assert.equal(state.rankReads,1);assert.deepEqual(state.catalogReads,[]);
  assert.deepEqual(snapshot(),before);
  const withoutClock=text=>{const data=JSON.parse(text);return [data.hk4e,data.hk4e_ugc];};
  assert.deepEqual(withoutClock(await service.buildExportJson([A])),withoutClock(exported));
  assert.deepEqual(plain((await repo.getItemsByType(archive.id,301)).map(x=>x.rankType)),[4,5,3]);
  h.db.close();
});

test('active game data takes priority and a failed local lookup stays retryable',async()=>{
  const h=harness(), {WishRankService}=h.load('service/WishRankService');
  const {state}=h, item={itemId:11301,gachaType:302,rankType:5};
  assert.equal((await WishRankService.read()).rank(item),3);
  state.metadataVersion='new';
  const raw=state.readCatalog;
  state.readCatalog=async file=>{
    if(file==='weapon_meta.json')return JSON.stringify([{id:11301,name:'fixture',rankLevel:4}]);
    return raw(file);
  };
  assert.equal((await WishRankService.read()).rank(item),4);
  assert.equal(state.rankReads,1);
  assert.deepEqual(state.catalogReads,['avatar_meta.json','weapon_meta.json','BeyondItem.json']);
  state.metadataVersion='broken';state.readCatalog=()=>{throw Error('no tables')};
  const Identity=h.load('service/GachaItemIdentityService').GachaItemIdentityService;
  const items=[item];assert.equal(await Identity.forDisplay(items),items);
  state.readCatalog=raw;
  assert.equal((await WishRankService.read()).rank(item),3);
  state.metadataVersion='';state.readRanks=async()=>new Uint8Array([0]);
  assert.equal((await WishRankService.read()).rank(item),3);
  assert.equal(state.rankReads,2);
  h.db.close();
});

test('draw detail shows a recorded value only when it differs, and the list key retains that difference',()=>{
  const fs=require('node:fs'), path=require('node:path'), vm=require('node:vm');
  const ts=require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
  const page=fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages/GachaLogPage.ets'),'utf8').replaceAll('\r\n','\n');
  const from=page.indexOf('  showItemDetail(item:'),until=page.indexOf('\n  }',from)+4;
  assert.ok(from>0&&until>from);
  const src='class Details {\n'+page.slice(from,until)+'\n} output.Details=Details;';
  const output={},calls=[];
  const code=ts.transpileModule(src,{reportDiagnostics:true,compilerOptions:{target:ts.ScriptTarget.ES2022}});
  assert.equal(code.diagnostics.length,0);
  vm.runInNewContext(code.outputText,{output,UiSurface:{dialogMaterial(){}},$r:(id,...args)=>({id,args})});
  const details=new output.Details();
  details.poolLabelText=()=>'pool';details.itemTypeLabel=()=>({id:'weapon'});details.displayItemName=()=>'item';
  details.getUIContext=()=>({getPromptAction:()=>({showDialog:async opts=>{calls.push(opts);}}),
    getHostContext:()=>({resourceManager:{getStringSync:(id,...params)=>id==='weapon'?'Weapon':params.join('/')}})});
  const {db,load}=harness(),Item=load('model/GachaItem').GachaItem;
  const item=Item.fromServer({id:big,gacha_type:301,item_id:11301,rank_type:5,time:'original-time'});
  details.showItemDetail(Item.displayRank(item,3));details.showItemDetail(item);
  assert.deepEqual(calls.map(call=>call.message.args),[
    ['Weapon','★★★/5★','pool','original-time'],['Weapon','★★★★★','pool','original-time']]);
  assert.match(page,/item\.rankType\}.*item\.recordedRankType/);
  assert.match(page,/wish_rank_notice', this.vm.adjustedRanks\(this.beyondMode\)/);
  db.close();
});

test('only a display copy owns extra fields and it cannot silently enter UIGF export',()=>{
  const {load,db}=harness();
  const Item=load('model/GachaItem').GachaItem,Codec=load('service/UigfExportCodec').UigfExportCodec;
  const original=Item.fromServer({id:big,uid:A,gacha_type:'301',item_id:'11301',item_type:'武器',name:'冷刃',
    count:'1',rank_type:'5',time:'2026-10-05 10:00:00'});
  const fields=Object.keys(original);
  assert.equal(fields.includes('recordedRankType'),false);
  assert.equal(original.recordedRankType,undefined);
  const displayed=Item.displayRank(original,3);
  assert.equal(displayed.recordedRankType,5);assert.equal(displayed.rankType,3);
  assert.deepEqual(Object.keys(original),fields);
  const encode=item=>Codec.build(new Map([[A,[item]]]),'v4.2','fixture');
  assert.equal(Number(JSON.parse(encode(original)).hk4e[0].list[0].rank_type),5);
  assert.throws(()=>encode(displayed),/未支持字段/);
  assert.throws(()=>encode({...original,unknownField:'do not drop'}),/未支持字段/);
  db.close();
});
