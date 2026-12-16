// The service and SQLite archive are real. The API, timers and users are local fixture doubles.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {harness,A,row,big,seedItems}=require('./helpers/uigf-harness.cjs');
const at=n=>String(BigInt(big)+BigInt(n));
const standard=(n,pool=301)=>row(at(n),{uid:A,gacha_type:String(pool),uigf_gacha_type:String(pool===400?301:pool)});
const draws=(start,length=20,pool=301)=>Array.from({length},(_,i)=>standard(start-i,pool));
const beyond=n=>({uid:A,id:at(n),region:'cn_gf01',op_gacha_type:'20011',
  schedule_id:'12',item_id:'250013',item_name:'服饰',item_type:'装扮',rank_type:'2',time:'2026-11-05 12:00:00'});
const page=list=>({success:true,data:{list}});
const failed={success:false,retcode:123,userFriendlyMessage:()=>'fixture offline'};
const deferred=()=>{let resolve;const promise=new Promise(done=>{resolve=done;});return {promise,resolve};};
const flush=()=>new Promise(resolve=>setImmediate(resolve));
function setup(){
  const h=harness();
  const {RefreshControl}=h.load('model/RefreshProgress');
  const service=h.load('service/GachaLogService').GachaLogService.getInstance();
  const control=new RefreshControl();
  const frames=[];
  const run=(types=[301],full=false,collect=value=>frames.push(value),current=control)=>
    service.importByUrl('fixture','',collect,full,types,current);
  return {...h,service,frames,control,RefreshControl,run};
}
test('each reply gets its own immutable grid, including 64-bit rows after the first forty and a pool change',async()=>{
  const h=setup();
  try{
    h.state.wishReplies.push(page(draws(65)),page(draws(45)),page(draws(25)),page(draws(5,5)),
      page(draws(123,1,302)),page([5,4,3,2,1].map(beyond)),page([beyond(0)]));
    const result=await h.run([301,302,2000]);
    assert.equal(result.ok,true,result.message);
    assert.equal(result.fetchedCount,72);
    const grids=h.frames.filter(f=>f.running&&f.recentItems.length);
    assert.deepEqual(grids.map(f=>[f.currentPoolType,f.pageNumber,f.recentItems.length]),[
      [301,1,20],[301,2,20],[301,3,20],[301,4,5],[302,1,1],[2000,1,5],[2000,2,1]]);
    assert.equal(grids[2].recentItems[0].recordId,at(25));
    assert.equal(grids[0].recentItems[0].recordId,at(65));
    assert.equal(new Set(grids[0].recentItems.map(item=>item.recordId)).size,20);
    assert.equal(grids[0].pools.length,1);assert.equal(grids[0].pools[0].inserted,0);
    assert.equal(h.frames.at(-1).pools[0].inserted,65);
    assert.equal(h.frames.at(-1).running,false);
    assert.equal(new Set(h.frames).size,h.frames.length);
    assert.ok(h.frames.filter(f=>f.running&&!f.pageNumber).every(f=>!f.recentItems.length));
    const limit=Math.max(...grids.map(f=>f.recentItems.length));
    console.log('HOST_WISH_GRID',JSON.stringify({items:result.fetchedCount,grids:grids.length,peak:limit}));
  }finally{h.db.close();}
});

test('page two failure leaves no watermark gap and a normal retry retrieves all older pages',async()=>{
  const h=setup();
  try{
    h.state.wishReplies.push(page(draws(0,1)));await h.run();
    const before=h.snapshot(),first=draws(41),second=draws(21),end=draws(1,2);
    h.state.wishReplies.push(page(first),failed);
    const partial=await h.run();
    assert.equal(partial.ok,false);assert.equal(partial.fetchedCount,0);
    assert.deepEqual(h.snapshot(),before,'an incomplete pool does not advance its newest ID');
    assert.equal(h.frames.at(-1).pools[0].failed,true);
    h.state.wishReplies.push(page(first),page(second),page(end));
    const retry=await h.run();
    assert.equal(retry.ok,true,retry.message);assert.equal(retry.fetchedCount,41);
    assert.deepEqual(h.snapshot().items.map(item=>item.gacha_id).sort(),Array.from({length:42},(_,i)=>at(i)).sort());
    assert.equal(h.state.wishReplies.length,0);
  }finally{h.db.close();}
});

test('completed pools remain available when another pool fails, stops or returns the same cursor',async()=>{
  for(const mode of ['error','cancel','cursor','badUid']){
    const h=setup();
    try{
      const start=draws(70,20,302);
      h.state.wishReplies.push(page(draws(7,2)),page(start));
      if(mode==='error')h.state.wishReplies.push(failed);
      if(mode==='cursor')h.state.wishReplies.push(page(start));
      if(mode==='badUid')h.state.wishReplies.push(page([{...standard(40,302),uid:'100000002'}]));
      const result=await h.run([301,302],true,state=>{
        h.frames.push(state);
        if(mode==='cancel'&&state.running&&state.currentPoolType===302&&state.recentItems.length)h.service.cancelRefresh(h.control);
      });
      assert.equal(result.ok,false,mode);assert.equal(result.fetchedCount,2);
      assert.deepEqual(h.snapshot().items.map(item=>item.gacha_type),[301,301]);
      assert.equal(h.frames.at(-1).cancelled,mode==='cancel');
      assert.equal(h.frames.at(-1).pools[1].failed,true);
    }finally{h.db.close();}
  }
});

test('modal updates animate once per replacement grid and cannot replay an earlier page, ticket or motion',()=>{
  const ts=require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
  const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
  const read=file=>fs.readFileSync(path.join(__dirname,'../entry/src/main/ets',file+'.ets'),'utf8').replaceAll('\r\n','\n');
  const dialog=read('components/WishRefreshDialog');
  const body=dialog.slice(dialog.indexOf('export struct WishRefreshDialog'),dialog.indexOf('  @Builder'))
    .replace('export struct','export class');
  const code=ts.transpileModule(read('model/RefreshProgress')+'\n'+body+'\n}',{reportDiagnostics:true,
    compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,experimentalDecorators:true}});
  assert.equal(code.diagnostics.length,0);
  const exports={},moves=[],actions=[];
  vm.runInNewContext(code.outputText,{exports,State(){},Prop(){},Watch:()=>()=>{},StorageProp:()=>()=>{},
    Motion:{easeOut:duration=>({duration})},$r:(label,...args)=>[label,...args],gachaPoolLabel:id=>'pool'+id});
  const view=new exports.WishRefreshDialog();
  view.getUIContext=()=>({animateTo:(option,change)=>moves.push({option,change})});
  view.onAction=(action,id)=>actions.push([action,id]);
  const send=(number,name)=>{view.frame=Object.assign(new exports.WishRefreshFrame(),{
    pool:301,ticket:number,items:name?[{key:name}]:[]});view.bindFrame();};
  view.aboutToAppear();send(1,'A');
  assert.equal(view.title(),'pool301');
  const old=view.command('cancel',1);
  send(1,'B');assert.equal(moves.length,2);
  moves[1].change();moves[0].change();assert.equal(view.items[0].key,'B');
  send(1,'B');assert.equal(moves.length,2,'the same grid needs no new animation');
  send(1,'C');view.quiet=true;send(2,'D');moves[2].change();
  assert.equal(view.items[0].key,'D');assert.equal(moves.length,3);
  old();const current=view.command('cancel',2);current();
  assert.deepEqual(actions,[['cancel',2]]);
  for(const width of [216,252,274,298,315,334,720]){
    view.resize(width);
    assert.ok(view.cellSize<=60 && (view.cellSize+4)*5<=width);
  }
  view.frame.stage='failure';view.frame.saved=4;
  assert.equal(view.failureHint()[0],'app.string.pull_partial');
  view.frame.failure='metadata';assert.equal(view.failureHint()[0],'app.string.pull_needs_data');
  view.frame.failure='owner';assert.equal(view.failureHint()[0],'app.string.pull_wrong_role');
  view.frame.failure='link';assert.equal(view.failureHint()[0],'app.string.pull_link_error');
  view.quiet=false;send(3,'E');const detached=view.command('cancel',3);
  view.aboutToDisappear();moves.at(-1).change();detached();
  assert.equal(view.items[0].key,'D');assert.equal(actions.length,1);
  assert.match(dialog,/\.width\('20%'\)/);assert.match(dialog,/new OverlaySurfaceModifier/);
  assert.match(dialog,/previewOnly: true, passive: true/);
  assert.doesNotMatch(dialog,/\.uid\b|\.reportText\b|\.rawJson\b|\.errorText\b/);
});

test('failed full refresh never deletes an existing window, and overlap is distinct from repeated copies',async()=>{
  const h=setup();
  try{
    h.state.wishReplies.push(page(draws(10,3)));await h.run();
    const before=h.snapshot();
    h.state.wishReplies.push(page(draws(23)),failed);
    assert.equal((await h.run([301],true)).ok,false);
    assert.deepEqual(h.snapshot(),before);
    h.frames.length=0;
    h.state.wishReplies.push(page(draws(31)),page([standard(12),standard(11),standard(10)]));
    const result=await h.run();
    assert.equal(result.fetchedCount,21);
    const tail=h.frames.find(f=>f.pageNumber===2&&f.running);
    assert.deepEqual(Array.from(tail.recentItems,item=>item.recordId),[at(11)]);
    assert.equal(h.snapshot().items.length,24);
  }finally{h.db.close();}
});

test('two simultaneous windows cannot cancel or revive each other, even when one response arrives late',async()=>{
  const h=setup(),waiting=deferred();
  try{
    h.state.wishReplies.push(waiting.promise,page(draws(42,2,302)));
    const first=h.run();await flush();assert.equal(h.state.wishRequests.length,1);
    h.service.cancelRefresh(h.control);
    const other=await h.run([302],false,()=>{},new h.RefreshControl());
    assert.equal(other.ok,true);waiting.resolve(page(draws(30)));
    const stopped=await first;
    assert.equal(stopped.ok,false);assert.equal(h.frames.at(-1).cancelled,true);
    assert.equal(h.state.wishRequests.length,2);
    assert.deepEqual(h.snapshot().items.map(item=>item.gacha_type),[302,302]);
  }finally{h.db.close();}
});

test('five pools share one unsorted local read, with exact IDs, deferred identities and no empty-pool scans',async()=>{
  const h=setup();
  try{
    const types=[100,200,301,302,500],archive=await h.repo.getOrCreateArchive(A);
    const Item=h.load('model/GachaItem').GachaItem;
    const latest=new Map(),entries=[];
    for(let i=0;i<8192;i++){
      const type=types[i%types.length],wire=standard(i,type===301?400:type);
      latest.set(type,wire);
      const item=Item.fromServer(wire);item.archiveId=archive.id;
      if(i===23){item.itemId=0;item.name='unrelated old label';}
      entries.push(item);
    }
    const duplicate=Item.fromServer({...latest.get(301),id:'00'+latest.get(301).id});duplicate.archiveId=archive.id;
    entries.push(duplicate);seedItems(h.db,entries);
    const index=h.repo.archiveIndex,sort=h.repo.sortByCursor,identity=h.load('service/GachaItemIdentityService').GachaItemIdentityService;
    const resolve=identity.resolveMissing;
    let scans=0,sorts=0,largest=0;
    h.repo.archiveIndex=(...args)=>{scans++;return index(...args);};
    h.repo.sortByCursor=(...args)=>{sorts++;return sort(...args);};
    identity.resolveMissing=(items,language)=>{largest=Math.max(largest,items.length);return resolve(items,language);};
    h.state.wishReplies.push(...types.map(()=>page([])));
    assert.equal((await h.run(types)).ok,true);
    assert.equal(scans,0);
    h.state.wishReplies.push(...types.map(type=>page([latest.get(type)])));
    const result=await h.run(types);
    assert.equal(result.ok,true,result.message);assert.equal(result.fetchedCount,0);
    assert.equal(scans,1);assert.equal(sorts,0);assert.equal(largest,1);
    assert.deepEqual(Array.from(h.frames.at(-1).pools,outcome=>outcome.duplicates),[1,1,1,1,1]);
    assert.equal(h.snapshot().items.length,8193);
    assert.equal(h.state.resultSets,h.state.closedSets);
    console.log('HOST_WISH_BOUNDARIES',JSON.stringify({rows:entries.length,pools:types.length,scans,sorts,largest}));
  }finally{h.db.close();}
});

test('an interrupted local boundary read closes its cursor and cannot proceed to another pool',async()=>{
  const h=setup();
  try{
    const archive=await h.repo.getOrCreateArchive(A),Item=h.load('model/GachaItem').GachaItem;
    const items=Array.from({length:3100},(_,n)=>Object.assign(Item.fromServer(standard(n)),{archiveId:archive.id}));
    seedItems(h.db,items);
    let checks=0;
    await assert.rejects(h.repo.refreshPools(archive,[301],()=>{
      if(++checks===3)throw Error('cancel local scan');
    }),/cancel local scan/);
    assert.equal(checks,3);assert.equal(h.state.resultSets,h.state.closedSets);
    const two=await h.repo.refreshPools(archive,[301,302],()=>{});
    assert.equal(two.get(301).newest,at(3099));assert.equal(two.get(302).newest,'0');
    assert.equal(two.get(301).records.size,3100);assert.equal(h.state.resultSets,h.state.closedSets);
  }finally{h.db.close();}
});

test('a first read interrupted by cancellation or a database restore leaves no empty archive',async()=>{
  for(const reason of ['cancel','restore']){
    const h=setup(),waiting=deferred();
    try{
      h.state.wishReplies.push(waiting.promise);
      const pending=h.run();await flush();
      if(reason==='cancel')h.service.cancelRefresh(h.control);
      else {const store=h.load('data/db/DatabaseRestoreState').DatabaseRestoreState;store.begin();store.finish(true);}
      waiting.resolve(page(draws(44,3)));
      const result=await pending;
      assert.equal(result.ok,false);
      assert.deepEqual(h.snapshot(),{archives:[],items:[]});
      assert.equal(h.frames.some(state=>state.recentItems.length>0),false);
    }finally{h.db.close();}
  }
});
