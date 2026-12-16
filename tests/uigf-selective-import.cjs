// Production service/worker/preparation/repository/VM; native APIs are narrow host doubles.
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const test=require('node:test'),ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const root=path.resolve(__dirname,'../entry/src/main/ets');
const {harness,A,B,C,big,row,section,file,plain}=require('./helpers/uigf-harness.cjs');

// Exercise the component's actual event and data-source code, without rendering ArkUI on the host.
function archivePanel(h, model, importing) {
  const source = fs.readFileSync(path.join(root, 'components/UigfArchiveList.ets'), 'utf8');
  const start = source.indexOf('export struct UigfArchiveList');
  const body = source.slice(start, source.indexOf('  @Builder', start)).replace('export struct', 'export class') + '}';
  const compiled = ts.transpileModule(body, { compilerOptions: { module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2022, experimentalDecorators: true }, reportDiagnostics: true });
  assert.equal(compiled.diagnostics.length, 0);
  const exports = {};
  require('node:vm').runInNewContext(compiled.outputText, {
    exports, Prop() {}, ObjectLink() {}, State() {}, StorageProp: () => () => {}, Watch: () => () => {},
    SimpleDataSource: h.load('components/SimpleDataSource').SimpleDataSource,
    UigfArchivePreview: h.load('model/UigfImportPreparation').UigfArchivePreview,
    Scroller: class { scrollToIndex(index) { this.index = index; } }, ScrollAlign: { START: 0 },
  });
  const panel = new exports.UigfArchiveList();
  panel.vm = model; panel.importing = importing; panel.revision = model.importRevision;
  panel.selectUid = (uid, checked, importing) => model.chooseUigfUid(uid, checked, importing);
  panel.aboutToAppear();
  return panel;
}

function bindUid(panel, entry) {
  const key = `${panel.generation}_${entry.uid}`;
  const handler = panel.chooseRow;
  return (uid,selected) => handler(uid,selected,key);
}

function strictGraphTypes(){
  const virtualRoot='/uigf-selection-types',files=new Map(),put=(name,text)=>files.set(virtualRoot+'/'+name+'.ts',text);
  for(const name of ['service/UigfService','service/UigfCodec','service/UigfExportCodec','service/WishItemCatalog','service/WishRankService','service/GachaItemIdentityService','model/LocalePolicy','model/UigfBounds','model/InterchangeJson','model/UigfError','data/repo/GachaRepo','data/db/DatabaseRestoreState','model/GachaItem','model/GachaType','model/GachaArchive','model/UigfImportPreparation'])put(name,fs.readFileSync(path.join(root,name+'.ets'),'utf8'));
  put('common/Logger',`export class Logger{static info(tag:string,message:string):void{} static warn(tag:string,message:string):void{}}`);
  put('common/Constants',`export class AppConstants{static APP_VERSION:string='host';}`);
  put('service/GameDataService',`export class GameDataService{static getInstance():GameDataService{return new GameDataService();}remoteVersion():string{return '';}static async readMetadataFile(file:string,withAvatarTexts?:boolean):Promise<string>{return '[]';}static async readBundledWishRanks():Promise<Uint8Array>{return new Uint8Array(0);}}`);
  put('service/LocalizedGameDataService',`export class LocalizedGameDataService{static async names(table:string,locale:string):Promise<Map<number,string>>{return new Map();}}`);
  put('service/WikiMetaService',`export class WikiAvatarMeta{id=0;name='';canonicalName='';quality=0;}
    export class WikiWeaponMeta{id=0;name='';canonicalName='';rankLevel=0;}
    export class WikiMetaService{static async getAvatars(withTexts?:boolean):Promise<WikiAvatarMeta[]>{return [];}
      static async getWeapons():Promise<WikiWeaponMeta[]>{return [];}}`);
  put('data/db/RelationalStoreHelper',`import {relationalStore as r} from '@kit.ArkData';export class RelationalStoreHelper{
    static getStore():r.RdbStore{throw Error();}static async query(pred:r.RdbPredicates):Promise<r.ResultSet>{throw Error();}
    static async insert(table:string,value:r.ValuesBucket):Promise<number>{return 0;}static async batchInsert(table:string,rows:r.ValuesBucket[]):Promise<number>{return 0;}
    static async update(table:string,value:r.ValuesBucket,pred:r.RdbPredicates):Promise<number>{return 0;}static async delete(table:string,pred:r.RdbPredicates):Promise<number>{return 0;}}`);
  put('globals',`declare module '@kit.ArkData'{export namespace relationalStore{
    type ValuesBucket=Record<string,string|number|boolean|Uint8Array|null>;
    class RdbPredicates{constructor(table:string);equalTo(key:string,value:string|number):RdbPredicates;in(key:string,values:Array<string|number>):RdbPredicates;orderByAsc(key:string):RdbPredicates;orderByDesc(key:string):RdbPredicates;limitAs(value:number):RdbPredicates;offsetAs(value:number):RdbPredicates;}
    interface ResultSet{goToFirstRow():boolean;goToNextRow():boolean;getColumnIndex(key:string):number;getLong(index:number):number;getString(index:number):string;close():void;}
    enum TransactionType{IMMEDIATE}
    interface TransactionOptions{transactionType:TransactionType;}
    interface Transaction{
      query(pred:RdbPredicates,columns?:string[]):Promise<ResultSet>;
      insert(table:string,row:ValuesBucket):Promise<number>;
      batchInsert(table:string,rows:ValuesBucket[]):Promise<number>;
      commit():Promise<void>;rollback():Promise<void>;
    }
    interface RdbStore{createTransaction(options:TransactionOptions):Promise<Transaction>;querySql(sql:string,args?:number[]):Promise<ResultSet>;querySqlSync(sql:string,args?:number[]):ResultSet;beginTransaction():void;commit():void;rollBack():void;querySync(pred:RdbPredicates):ResultSet;insertSync(table:string,value:ValuesBucket):number;batchInsertSync(table:string,rows:ValuesBucket[]):number;updateSync(values:ValuesBucket,pred:RdbPredicates):number;deleteSync(pred:RdbPredicates):number;}
  }}`);
  const options={strict:true,noEmit:true,target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,skipLibCheck:true};
  const host=ts.createCompilerHost(options),base={fileExists:host.fileExists,readFile:host.readFile,getSourceFile:host.getSourceFile,directoryExists:host.directoryExists};
  host.fileExists=file=>files.has(file)||base.fileExists(file);host.readFile=file=>files.get(file)??base.readFile(file);
  host.getSourceFile=(file,version,...rest)=>files.has(file)?ts.createSourceFile(file,files.get(file),version,true):base.getSourceFile(file,version,...rest);
  host.directoryExists=directory=>[...files.keys()].some(file=>file.startsWith(directory+'/'))||base.directoryExists(directory);
  const diagnostics=ts.getPreEmitDiagnostics(ts.createProgram([...files.keys()],options,host));
  assert.equal(diagnostics.length,0,diagnostics.map(value=>ts.flattenDiagnosticMessageText(value.messageText,'\n')).join('\n'));
}
(async()=>{
  await test('input versions retain preview, exact string cursor and normalized data with one parse',async()=>{
    const {state,service}=harness();
    for(const version of ['v2.0','v2.1','v2.2','v2.3','v2.4','v3.0','v4.0','v4.1','v4.2']){
      const text=version.startsWith('v4.')?JSON.stringify({info:{version},hk4e:[section(A,[row(version.slice(1).replace('.',''))])]}):JSON.stringify({info:{uid:A,uigf_version:version,region_time_zone:8},list:[row(version.slice(1).replace('.',''))]});
      const before=state.parseCalls,prepared=service.prepareImport(text);assert.equal(prepared.preview().version,version);assert.equal(prepared.preview().totalCount,1);assert.equal(state.parseCalls,before+1);
      assert.equal((await service.importPrepared(prepared,[A])).ok,true);assert.equal(state.parseCalls,before+1,'confirmation does not parse');prepared.dispose();
    }
  });
  await test('preview merges repeated UID sections/partitions and counts exact duplicate records once without writes',()=>{
    const {state,service}=harness();const ugc={id:big,op_gacha_type:1000,item_id:10001,rank_type:5,schedule_id:20,count:3,item_name:'beyond',time:'2026-10-05 10:00:00'};
    const prepared=service.prepareImport(file([section(A,[row(),row()]),section(A,[row('2')]),section(B,[])],[section(A,[ugc])]));
    const preview=prepared.preview();assert.equal(preview.archiveCount,2);assert.equal(preview.totalCount,3);assert.equal(preview.archives[0].standardCount,2);assert.equal(preview.archives[0].beyondCount,1);assert.equal(state.begins,0);
    preview.uids.push(C);preview.archives[0].uid=C;assert.deepEqual(plain(prepared.preview().uids),[A,B]);assert.throws(()=>prepared.select([C]),/所选 UID/);
  });
  await test('explicit UID selection commits only selected archives in one transaction and repeat imports are idempotent',async()=>{
    const {state,service,snapshot}=harness();const prepared=service.prepareImport(file([section(A,[row()]),section(B,[row('2')])]));
    const original=JSON.stringify([...prepared.select()]);const result=await service.importPrepared(prepared,[B,B]);assert.equal(result.ok,true);assert.equal(result.archiveCount,1);assert.equal(result.inserted,1);assert.equal(result.uid,B);
    assert.deepEqual(snapshot().archives.map(row=>row.uid),[B]);assert.equal(state.begins,1);assert.equal(state.commits,1);assert.equal(state.rollbacks,0);assert.equal(JSON.stringify([...prepared.select()]),original,'repository never assigns archiveId into preparation');
    assert.equal((await service.importPrepared(prepared,[B])).inserted,0);assert.equal(state.resultSets,state.closedSets);
  });
  await test('default import uses the Windows oldest ID per query pool and explicit gap filling keeps existing rows',async()=>{
    const {Model,service,snapshot}=harness();
    const standard=(id,extra={})=>row(id,{gacha_type:'400',...extra});
    const beyond=(id,type)=>({id,op_gacha_type:String(type),item_id:'250013',rank_type:'2',time:'2026-10-05 10:00:00'});
    await service.importFromText(file([section(A,[row('9007199254740993')])],
      [section(A,[beyond('9007199254741003',20011)])]));
    const incoming=file([section(A,[standard('9007199254740992'),standard('9007199254740994'),
      standard('9007199254740993')])],
      [section(A,[beyond('9007199254741002',20022),beyond('9007199254741004',20021),beyond('9007199254741005',1000)])]);
    const model=new Model();
    assert.equal(await model.prepareImport(incoming),true);
    let result=await model.confirmImport();
    assert.equal(result.inserted,3);assert.equal(result.skipped,3);
    assert.deepEqual(snapshot().items.map(item=>item.gacha_id).sort(),
      ['9007199254740992','9007199254740993','9007199254741002','9007199254741003','9007199254741005']);
    assert.equal(await model.prepareImport(incoming),true);
    result=await model.confirmImport(true);
    assert.equal(result.inserted,2);assert.equal(result.skipped,4);
    assert.equal(snapshot().items.length,7);
    assert.equal(snapshot().items.find(item=>item.gacha_id==='9007199254740993').item_id,10000001);
  });
  await test('local comparisons use exact per-pool watermarks and retain the selection after a stale multi-UID review',async()=>{
    const {Model,db,state,service,snapshot}=harness();
    const first='9007199254741000',second='9007199254741001',third='9007199254741002';
    const ugc=id=>({id,op_gacha_type:'20011',item_id:'250013',rank_type:'2',time:'2026-10-05 10:00:00'});
    assert.equal((await service.importFromText(file([section(A,[row(second)])],[section(A,[ugc(third)])]))).inserted,2);
    const model=new Model(),before=state.begins;
    const incoming=file([section(B,[row('1')]),section(A,[row(first,{gacha_type:'301'}),row(second),row(third)])],
      [section(A,[ugc(first),ugc(third)])]);
    await model.prepareImport(incoming);
    const totals=()=>[model.importTotals.earlier,model.importTotals.missing,model.importTotals.present,model.importTotals.blocked];
    assert.deepEqual(totals(),[3,4,2,0]);
    assert.deepEqual(Array.from(model.importPreview.archives,x=>[x.uid,x.earlier,x.missing,x.present]),[[B,1,1,0],[A,2,3,2]]);
    model.chooseUigfUid(B,false,true);assert.deepEqual(totals(),[2,3,2,0]);
    model.setAllUids(true,false);assert.deepEqual(totals(),[0,0,0,0]);
    model.setAllUids(true,true);assert.deepEqual(totals(),[3,4,2,0]);
    assert.equal(state.begins,before);const parses=state.parseCalls;
    const revision=model.importRevision;
    db.prepare('UPDATE gacha_items SET gacha_id=? WHERE gacha_type=400').run(third);
    const changed=snapshot();
    const rejected=await model.confirmImport(true);
    assert.equal(rejected.ok,false);assert.equal(rejected.reviewChanged,true);
    assert.equal(state.rollbacks,1);assert.deepEqual(snapshot(),changed,'new UID and every earlier insert rolled back together');
    assert.equal(state.parseCalls,parses);assert.equal(model.importRevision,revision+1);
    assert.deepEqual(Array.from(model.importUids),[B,A]);assert.deepEqual(totals(),[4,4,2,0]);
    const saved=await model.confirmImport(true);assert.equal(saved.inserted,4);
    assert.equal(saved.skipped,2);assert.equal(model.importReviews.size,0);
    assert.deepEqual(totals(),[0,0,0,0]);db.close();
  });
  await test('matching counts cannot authorize a different set of gaps or a re-created UID',async()=>{
    const {Model,db,service,state,snapshot}=harness();
    await service.importFromText(file([section(A,[row('10'),row('12')])]));
    const model=new Model();await model.prepareImport(file([section(A,[row('11'),row('12')])]));
    const counts=plain(model.importTotals);assert.deepEqual(counts,{earlier:0,missing:1,present:1,blocked:0});
    db.exec("UPDATE gacha_items SET gacha_id='11' WHERE gacha_id='12'");
    const before=snapshot();
    const rejected=await model.confirmImport(true);assert.equal(rejected.ok,false);
    assert.deepEqual(plain(model.importTotals),counts);assert.deepEqual(snapshot(),before);
    db.exec('UPDATE gacha_archives SET id=88; UPDATE gacha_items SET archive_id=88');
    const again=await model.confirmImport(true);assert.equal(again.reviewChanged,true);
    assert.equal(state.rollbacks,2);assert.equal((await model.confirmImport(true)).inserted,1);
    db.close();
  });
  await test('a local comparison conflict is isolated by UID and never authorizes a partial selected commit',async()=>{
    const {Model,service,state,snapshot,db}=harness();
    await service.importFromText(file([section(A,[row('9')])]));
    const initial=state.begins,model=new Model();
    await model.prepareImport(file([section(A,[row('9',{item_id:101})]),section(B,[row('2')])]));
    assert.equal(model.importTotals.blocked,1);assert.equal(model.importPreview.archives[0].conflict,true);
    await assert.rejects(model.confirmImport(),/冲突/);assert.equal(state.begins,initial);
    model.chooseUigfUid(A,false,true);
    assert.equal(model.importTotals.blocked,0);assert.equal(model.importTotals.missing,1);
    assert.equal((await model.confirmImport()).inserted,1);
    assert.equal(snapshot().items.find(r=>r.gacha_id==='9').item_id,10000001);
    db.close();
  });
  await test('cancelled comparisons release the large local cursor and never open a write transaction',async()=>{
    const {repo,db,state,service}=harness();
    const a=await repo.getOrCreateArchive(A);
    db.exec(`WITH RECURSIVE seq(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM seq WHERE x<5000)
      INSERT INTO gacha_items(archive_id,gacha_type,gacha_id,item_id) SELECT ${a.id},400,CAST(x AS TEXT),10000001 FROM seq`);
    const input=service.prepareImport(file());let checks=0;
    await assert.rejects(service.reviewImport(input,()=>{if(++checks===5)throw Error('cancelled');}),/cancelled/);
    assert.equal(state.begins,0);assert.equal(state.resultSets,state.closedSets);
    const result=await service.reviewImport(input,()=>{});assert.equal(result.get(A).gaps,1);
    db.close();
  });
  await test('empty/unknown selections and invalidated preparation fail without database writes',async()=>{
    const {state,service}=harness();const prepared=service.prepareImport(file());
    for(const selection of [[],[B]]){const result=await service.importPrepared(prepared,selection);assert.equal(result.ok,false);assert.equal(result.inserted,0);assert.equal(result.archiveCount,0);}
    prepared.dispose();const result=await service.importPrepared(prepared,[A]);assert.equal(result.ok,false);assert.match(result.message,/失效/);assert.equal(state.begins,0);
  });
  await test('malformed and conflicting unselected UID records fail full-file validation before any write',async()=>{
    const {state,service}=harness();const bad=[
      file([section(A,[row()]),section(B,[row('2',{time:'2026-02-30 00:00:00'})])]),
      file([section(A,[row()]),section(B,[row('2'),row('2',{item_id:'10000002'})])]),
      file([section(A,[row()]),section(B,[row('2',{uid:C})])]),
      file([section(A,[row()]),section(B,[row('2',{uigf_gacha_type:302})])])
    ];
    for(const text of bad){const result=await service.importFromText(text,[A]);assert.equal(result.ok,false);assert.equal(result.inserted,0);}
    assert.equal(state.begins,0);
  });
  await test('second-archive errors, short writes and archive creation failures roll back all selected changes',async()=>{
    for(const mode of ['error','short','archive']){
      const {state,service,snapshot}=harness();await service.importFromText(file([section(A,[row('99')])]));const before=plain(snapshot());
      const prepared=service.prepareImport(file([section(A,[row('1')]),section(B,[row('2')])]));
      if(mode==='error')state.failBatch=state.batches+2;else if(mode==='short')state.shortBatch=state.batches+2;else state.failArchive=Number(B);
      const result=await service.importPrepared(prepared);assert.equal(result.ok,false);assert.equal(result.inserted,0);assert.equal(result.archiveCount,0);assert.deepEqual(plain(snapshot()),before);assert.equal(state.rollbacks,1);assert.equal(state.resultSets,state.closedSets);
      state.failBatch=0;state.shortBatch=0;state.failArchive=0;const parses=state.parseCalls;assert.equal((await service.importPrepared(prepared)).inserted,2);assert.equal(state.parseCalls,parses,'retry uses retained validated data');
    }
  });
  await test('500-row batches remain in one transaction and a later short batch rolls everything back',async()=>{
    const {state,service,snapshot}=harness();const prepared=service.prepareImport(file([section(A,Array.from({length:1001},(_,i)=>row(String(i+1))))]));state.shortBatch=3;
    assert.equal((await service.importPrepared(prepared)).ok,false);assert.equal(state.begins,1);assert.equal(state.commits,0);assert.equal(state.rollbacks,1);assert.equal(snapshot().archives.length,0);assert.equal(snapshot().items.length,0);
  });
  await test('selected v4.2 export reads only selected archives and preserves Beyond quantity/domain and server time',async()=>{
    const {state,service,snapshot}=harness();const ugc={id:big,op_gacha_type:2000,item_id:10001,rank_type:5,schedule_id:123,count:3,item_name:'beyond',time:'2026-10-05 10:00:00'};
    await service.importFromText(file([section(A,[row('1')]),section(B,[row()])],[section(B,[ugc])]));
    state.readIds=[];const output=await service.buildExportJson([B]);const root=JSON.parse(output),archive=snapshot().archives.find(row=>row.uid===B);
    assert.equal(root.info.version,'v4.2');assert.deepEqual(root.hk4e.map(row=>String(row.uid)),[B]);assert.deepEqual(root.hk4e_ugc.map(row=>String(row.uid)),[B]);assert.deepEqual(state.readIds,[archive.id]);
    assert.equal(root.hk4e[0].list[0].id,big);assert.equal(root.hk4e[0].list[0].gacha_type,'400');assert.equal(root.hk4e[0].list[0].uigf_gacha_type,'301');assert.equal(root.hk4e[0].list[0].time,'2026-10-05 03:00:00');
    assert.equal(root.hk4e_ugc[0].list[0].count,'3');assert.equal(root.hk4e_ugc[0].list[0].schedule_id,'123');assert.equal((await service.importFromText(output)).inserted,0);
  });
  await test('encoding reports bounded per-archive blocks and stops before a second UID or final verification',async()=>{
    const {service,state,repo,db}=harness();const input=file([section(A,Array.from({length:777},(_,n)=>row(String(n+1)))),section(B,[row('11')])]);
    assert.equal((await service.importFromText(input)).inserted,778);
    const reviewed=await repo.getAllArchives(), events=[];
    let current=true;state.readIds=[];
    await assert.rejects(service.buildExportJson([A,B],'v4.2',reviewed,()=>current,status=>{
      events.push([status.archive,status.archives,status.processed,status.total]);
      if(status.processed===256)current=false;
    }),/取消/);
    assert.deepEqual(events,[[1,2,0,0],[1,2,256,777]]);assert.deepEqual(state.readIds,[reviewed[0].id]);
    assert.equal(state.resultSets,state.closedSets);
    const blocks=[];const output=await service.buildExportJson([A,B],'v4.2',reviewed,()=>true,status=>{
      if(status.total>0)blocks.push([status.archive,status.processed,status.total]);
    });
    assert.deepEqual(blocks,[[1,256,777],[1,512,777],[1,768,777],[1,777,777],[2,1,1]]);
    assert.deepEqual(JSON.parse(output).hk4e.map(section=>section.list.length),[777,1]);
    db.close();
  });
  await test('export freezes reviewed identities, rejects replacement, and stops between UID reads on detach',async()=>{
    const {service,state,repo,db}=harness();await service.importFromText(file([section(A,[row()]),section(B,[row('8')])]));
    const reviewed=await repo.getAllArchives();
    const original=repo.getItemsByArchive.bind(repo);
    let current=true;
    repo.getItemsByArchive=async id=>{const rows=await original(id);current=false;return rows;};
    state.readIds=[];
    await assert.rejects(service.buildExportJson([A,B],'v4.2',reviewed,()=>current),/取消/);
    assert.deepEqual(state.readIds,[reviewed[0].id]);
    repo.getItemsByArchive=async id=>{
      const rows=await original(id);
      db.prepare('UPDATE gacha_archives SET uid=? WHERE id=?').run(C,id);
      return rows;
    };
    await assert.rejects(service.buildExportJson([A],'v4.2',reviewed),/归档已变更/);
    repo.getItemsByArchive=original;
    const exported=JSON.parse(await service.buildExportJson([B],'v4.2',reviewed));
    assert.deepEqual(exported.hk4e.map(archive=>String(archive.uid)),[B]);
  });
  await test('export never mixes an old archive read and a new equal-sized refresh or an insert into an empty archive',async()=>{
    const {service,state,repo,db}=harness();
    await service.importFromText(file([section(A,[row('1')]),section(B,[])]));
    const archives=await repo.getAllArchives(),first=archives.find(a=>a.uid===A),second=archives.find(a=>a.uid===B);
    const original=repo.getItemsByArchive.bind(repo);
    const insert=db.prepare("INSERT INTO gacha_items(archive_id,gacha_type,gacha_id,item_id,rank_type,count,time,name,item_type,schedule_id) VALUES(?,400,?,10000001,5,1,'2026-10-05 10:00:00','name','角色',0)");
    repo.getItemsByArchive=async(...args)=>{
      const rows=await original(...args);
      if(args[0]===second.id) {
        db.prepare('DELETE FROM gacha_items WHERE archive_id=?').run(first.id);insert.run(first.id,'2');
      }
      return rows;
    };
    await assert.rejects(service.buildExportJson([A,B]),/明细已变更/);
    repo.getItemsByArchive=async(...args)=>{const rows=await original(...args);insert.run(second.id,'3');return rows;};
    await assert.rejects(service.buildExportJson([B]),/明细已变更/);
    repo.getItemsByArchive=original;
    assert.deepEqual(JSON.parse(await service.buildExportJson([A,B])).hk4e.map(a=>a.list[0].id),['2','3']);
    assert.equal(state.resultSets,state.closedSets);db.close();
  });
  await test('selected export refuses empty/unknown UID selection and retains intentionally empty archives',async()=>{
    const {state,service}=harness();await service.importFromText(file([section(A,[]),section(B,[row()])]));state.readIds=[];
    await assert.rejects(service.buildExportJson([]),/至少选择/);await assert.rejects(service.buildExportJson([C]),/所选 UID/);assert.equal(state.readIds.length,0);
    const output=JSON.parse(await service.buildExportJson([A]));assert.equal(String(output.hk4e[0].uid),A);assert.equal(output.hk4e[0].list.length,0);
  });
  await test('preparation limits are explicit, reject empty files and release all retained rows on dispose',()=>{
    const {service,Preparation}=harness();assert.throws(()=>service.prepareImport(''),/为空/);assert.throws(()=>service.prepareImport(' '.repeat(Preparation.MAX_TEXT_CODE_UNITS+1)),/限制/);
    const text=file(Array.from({length:1025},(_,i)=>section(String(100000000+i),[])));assert.throws(()=>service.prepareImport(text),/1024/);
    const prepared=service.prepareImport(file());prepared.dispose();assert.equal(prepared.archives.size,0);assert.throws(()=>prepared.preview(),/失效/);assert.throws(()=>service.prepareImport(file([])),/没有可导入/);
  });
  await test('account/page/new-file cancellation clears retained confirmation and never promotes imported UID to login authority',async()=>{
    const {state,Model}=harness();const model=new Model();await model.load(A);await model.prepareImport(file([section(B,[row()]) ]));assert.equal(state.begins,0);const prepared=model.preparedImport;
    model.clearImport();assert.equal(prepared.archives.size,0);await assert.rejects(model.confirmImport(),/预览/);assert.equal(state.begins,0);
    await model.prepareImport(file([section(B,[row()]) ]));await model.load('');await assert.rejects(model.confirmImport(),/预览/);
    await model.prepareImport(file([section(B,[row()]) ]));model.invalidateRequests();await assert.rejects(model.confirmImport(),/预览/);
    await model.prepareImport(file([section(B,[row()]) ]));await model.prepareImport(file([section(C,[row('2')]) ]));const count=state.parseCalls;const result=await model.confirmImport();assert.equal(result.ok,true);assert.equal(state.parseCalls,count);assert.equal(model.currentUid,C);assert.equal(model.gameAccountUid,'');assert.equal(model.importPreview.archiveCount,0);
  });
  await test('a cancelled selected import rolls back all UID batches, keeps the preview and retries without parsing',async()=>{
    const {Model,state,db,snapshot}=harness(),model=new Model();
    const entries=Array.from({length:1003},(_,index)=>row(String(index+1)));
    await model.prepareImport(file([section(A,entries),section(B,[row('9')])]));
    const parses=state.parseCalls,prepared=model.preparedImport;
    const phases=[];
    state.afterBatch=async batch=>{
      phases.push([batch,model.writeStatus.processed,model.writeStatus.total,model.canCancelWrite()]);
      if(batch===2){model.cancelImportWrite();model.cancelImportWrite();assert.equal(model.stoppingWrite,true);}
    };
    const first=await model.confirmImport(true,false);
    assert.equal(first.ok,false);assert.equal(first.cancelled,true);assert.equal(model.writeStatus,undefined);
    assert.deepEqual(phases,[[1,0,1004,true],[2,500,1004,true]]);
    assert.deepEqual(snapshot(),{archives:[],items:[]});assert.equal(state.rollbacks,1);
    assert.equal(state.changes.length,0);assert.equal(model.preparedImport,prepared);
    assert.equal(model.stoppingWrite,false);assert.equal(model.isTransferring,false);
    state.afterBatch=undefined;
    let sealed=false;
    state.beforeCommit=async()=>{
      assert.equal(model.writeStatus.committing,true);assert.equal(model.writeStatus.processed,1004);
      assert.equal(model.canCancelWrite(),false);model.cancelImportWrite();
      assert.equal(model.stoppingWrite,false);sealed=true;
    };
    const saved=await model.confirmImport(true,false);
    assert.equal(sealed,true);assert.equal(saved.ok,true,saved.message);assert.equal(saved.inserted,1004);
    assert.equal(state.commits,1);assert.equal(state.ownedBegins,2);
    assert.deepEqual(state.ownedBatches,[500,500,500,500,3,1]);
    assert.equal(state.parseCalls,parses);assert.equal(snapshot().items.length,1004);
    assert.equal(model.writeStatus,undefined);assert.equal(model.preparedImport,undefined);
    assert.equal(state.resultSets,state.closedSets);db.close();
  });
  await test('a stale page or account before the commit point retracts all batches and releases its cursor',async()=>{
    for(const reason of ['dismiss','account','short']){
      const {Model,state,db,snapshot}=harness(),model=new Model();
      const entries=Array.from({length:1001},(_,index)=>row(String(index+1)));
      await model.prepareImport(file([section(A,[row('8')]),section(B,entries)]));
      if(reason==='short')state.shortBatch=3;
      state.afterBatch=async batch=>{
        if(batch!==2)return;
        if(reason==='dismiss')model.invalidateRequests();
        if(reason==='account')await model.load(C);
      };
      const result=await model.confirmImport(true,false);
      assert.equal(result.ok,false,reason);assert.equal(state.commits,0);assert.equal(state.rollbacks,1);
      assert.deepEqual(snapshot(),{archives:[],items:[]});
      assert.equal(state.changes.length,0);assert.equal(state.resultSets,state.closedSets);
      assert.equal(model.writeStatus,undefined);assert.equal(model.isTransferring,false);db.close();
    }
  });
  await test('a large all-overlap import still yields and can be stopped before commit',async()=>{
    const {Model,state,db,service,snapshot}=harness(),model=new Model();
    const text=file([section(A,Array.from({length:2048},(_,index)=>row(String(index+1))))]);
    assert.equal((await service.importFromText(text)).inserted,2048);
    const before=snapshot();
    await model.prepareImport(text);
    const seen=[];
    const result=await service.importPrepared(model.preparedImport,[A],()=>{
      if(seen.at(-1)===500)throw new Error('stop while checking');
    },true,model.importReviews,progress=>seen.push(progress.processed));
    assert.equal(result.ok,false);assert.deepEqual(seen,[0,500]);assert.deepEqual(snapshot(),before);
    assert.equal(state.resultSets,state.closedSets);assert.equal(state.rollbacks,1);
    db.close();
  });
  await test('owner fence runs before transaction and a committed stale result cannot clear a newer preview',async()=>{
    const {state,service,Model}=harness();const prepared=service.prepareImport(file());assert.equal((await service.importPrepared(prepared,[A],()=>{throw Error('owner changed');})).ok,false);assert.equal(state.begins,0);
    const model=new Model();await model.prepareImport(file());
    let done,committed;
    const gate=new Promise(resolve=>{done=resolve;}),entered=new Promise(resolve=>{committed=resolve;});
    state.afterCommit=()=>{committed();return gate;};
    const pending=model.confirmImport();await entered;
    assert.equal(state.commits,1);assert.equal(model.canCancelWrite(),false);
    model.invalidateRequests();await model.prepareImport(file([section(B,[row('2')]) ]));done();
    assert.equal((await pending).ok,true);assert.deepEqual(plain(model.importUids),[B]);assert.equal(model.importPreview.archiveCount,1);assert.equal(state.changes.length,1);
  });
  await test('post-commit view reload failure keeps the successful import result truthful',async()=>{
    const {Model,snapshot}=harness();const model=new Model();await model.prepareImport(file());model.load=async()=>{throw Error('view failed');};const result=await model.confirmImport();assert.equal(result.ok,true);assert.equal(result.inserted,1);assert.equal(model.savedPendingRead,true);assert.doesNotMatch(result.message,/失败|重新打开页面/);assert.equal(snapshot().items.length,1);
  });
  await test('malformed scalar containers never masquerade as valid UID, version, dates or numbers',()=>{
    const {service,state}=harness();
    for(const extra of [{id:[big]},{gacha_type:[400]},{item_id:true},{count:true},{time:['2026-10-05 10:00:00']},{name:{value:'fixture'}},{item_type:['角色']}])assert.throws(()=>service.prepareImport(file([section(A,[row('1',extra)])])));
    assert.throws(()=>service.prepareImport(file([section([A],[row()])])));
    assert.throws(()=>service.prepareImport(JSON.stringify({info:{version:['v4.2']},hk4e:[section(A,[row()])]})));
    assert.equal(state.begins,0);
  });
  await test('service/model/repository graph passes strict host types with explicit RDB declarations',strictGraphTypes);
  await test('new UID controls expose readable names, visible counts and minimum44vp target constraints',()=>{
    const page=fs.readFileSync(path.join(root,'pages/GachaLogPage.ets'),'utf8');const panels=page.slice(page.indexOf('  importPreviewPanel()'),page.indexOf('  archivePicker()'));
    const list=fs.readFileSync(path.join(root,'components/UigfArchiveList.ets'),'utf8');
    assert.match(panels,/this\.archiveChecks\(true\)/);assert.match(panels,/this\.archiveChecks\(false\)/);
    assert.match(panels,/InterchangeSourceFields\(\{ source: this\.vm\.importPreview\.source/);
    assert.doesNotMatch(panels,/ForEach\(this\.vm\.(?:archives|importPreview)/);
    assert.match(list,/LazyForEach\(this\.rows/);
    assert.match(list,/requestKey: `\$\{this.generation\}_\$\{archive.uid\}`/);
    assert.match(list,/selectUid: this\.chooseRow/);
    assert.match(list,/ListItemGroup\(\{ header: this\.archiveFilters\(\)/);
    assert.match(list,/accessibilityText\(\$r\('app\.string\.uigf_uid_search'\)\)/);
    assert.match(list,/app\.string\.uigf_uid_matches', this\.matchCount/);
    assert.match(list,/app\.string\.uigf_clear_filters'[\s\S]*this\.filterUids\('', false\)/);
    assert.match(list,/\.fadingEdge\(true, UiSurface\.scrollEdge\(/);
    assert.match(panels,/!this\.pageActive \|\| \(importing \? !this\.showImportPreview : !this\.showExportOptions\)/);
    assert.match(panels,/this\.changeUigfSelection\(uid, checked, importing\)/);
    assert.match(list,/app\.string\.uigf_impact_conflict/);
    assert.match(list,/this\.archive\.earlier, this\.archive\.missing, this\.archive\.present/);
    assert.match(panels,/this\.vm\.importTotals\.earlier > 0/);
    assert.match(panels,/this\.vm\.importTotals\.missing > 0/);
    assert.doesNotMatch(list,/\.includes\(|this\.selected\(/);
    assert.match(list,/this\.vm\.importSelection\.checked\[archive\.uid\]/);
    assert.match(list,/this\.vm\.exportSelection\.checked\[archive\.uid\]/);
    assert.match(list,/accessibilityText\(this\.label\(\)\)/);
    assert.match(list,/\.width\(44\)\.height\(44\)/);assert.match(list,/minHeight: 44/);
    assert.doesNotMatch(list,/\.height\(32\)/);
    assert.match(list,/uigf_import_counts', this\.archive\.uid, this\.archive\.totalCount,\s*this\.archive\.beyondCount/);
    assert.match(list,/uigf_import_uid', this\.archive\.uid, this\.archive\.totalCount/);
    assert.match(list,/uigf_export_uid', this\.archive\.uid/);
    assert.match(list,/\.height\('100%'\)\.cachedCount\(2\)/);
    assert.match(page,/\.bindSheet\(\$\$this\.showUigfSheet, this\.transferReview\(\)/);
    assert.match(panels,/UigfArchiveList\([\s\S]+\.layoutWeight\(1\)\s*Row\(\{ space: 8 \}\) \{\s*Button\(\$r\('app\.string\.common_cancel'\)/);
    assert.match(panels,/confirmUigfImport\(true\)/);assert.match(panels,/maxHeight: '48%'/);
    assert.match(page,/transferContent\(\) \{\s*if \(this\.showImportPreview \|\| this\.showExportOptions\) \{\s*this\.transferReview\(\)/);
    assert.doesNotMatch(page.slice(page.indexOf('  transferPanels()'),page.indexOf('  transferContent()')),/importPreviewPanel|exportOptionsPanel/);
  });
  await test('recycled UID checkboxes rebind their owner, mode, label, checked state and busy guard',()=>{
    const file=fs.readFileSync(path.join(root,'components/UigfArchiveList.ets'),'utf8');
    const start=file.indexOf('export struct UigfArchiveRow');
    const body=file.slice(start,file.indexOf('  build() {',start)).replace('export struct','export class')+'}';
    const compiled=ts.transpileModule(body,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,
      experimentalDecorators:true},reportDiagnostics:true});
    assert.equal(compiled.diagnostics.length,0);
    const exports={};const changes=[];
    require('node:vm').runInNewContext(compiled.outputText,{exports,Prop(){},UigfArchivePreview:class{},$r:(id,...args)=>[id,...args]});
    const cell=new exports.UigfArchiveRow();
    cell.aboutToReuse({requestKey:'11_'+A,archive:{uid:A,totalCount:32},importing:true,disabled:false,checked:false,
      selectUid:(uid,value)=>changes.push(['old',uid,value])});
    assert.deepEqual(Array.from(cell.label()),['app.string.uigf_import_uid',A,32]);
    cell.select(true);cell.select(false);
    const lateToggle=cell.toggleFor('11_'+A),lateCheck=cell.checkboxFor('11_'+A);
    cell.aboutToReuse({requestKey:'12_'+B,archive:{uid:B,totalCount:0},importing:false,disabled:true,checked:true,
      selectUid:(uid,value)=>changes.push(['new',uid,value])});
    cell.select(false);assert.equal(changes.length,1);
    assert.deepEqual(Array.from(cell.label()),['app.string.uigf_export_uid',B]);
    cell.disabled=false;lateCheck(false);lateToggle();assert.equal(changes.length,1);
    cell.toggleFor('12_'+B)();cell.checkboxFor('12_'+B)(true);
    assert.deepEqual(changes,[['old',A,true],['new',B,false]]);
  });
  await test('all 1024 UIDs can be selected, cleared or narrowed without authorizing a different UID',async()=>{
    const {state,Model}=harness(),model=new Model();
    const archives=Array.from({length:1024},(_,i)=>section(String(101000000+i),[row(String(i+1))]));
    assert.equal(await model.prepareImport(file(archives)),true);
    assert.equal(model.importUids.length,1024);
    model.setAllUids(true,false);assert.equal(model.importUids.length,0);
    const first=archives[0].uid,last=archives.at(-1).uid;
    model.chooseUigfUid(A,true,true);assert.equal(model.importUids.length,0);
    model.chooseUigfUid(first,true,true);model.chooseUigfUid(last,true,true);
    model.chooseUigfUid(first,true,true);assert.deepEqual(Array.from(model.importUids),[first,last]);
    model.isRefreshing=true;model.setAllUids(true,true);model.chooseUigfUid(last,false,true);
    assert.deepEqual(Array.from(model.importUids),[first,last]);model.isRefreshing=false;
    model.setAllUids(true,true);assert.equal(model.importUids.length,1024);
    model.chooseUigfUid(first,false,true);assert.equal(model.importPreview.uids.length,1024);
    model.clearImport();assert.equal(model.importUids.length,0);assert.equal(state.begins,0);
  });
  await test('1024 UID rows read indexed state without scanning the ordered selection, and stale indexes stay detached',()=>{
    const {Model}=harness(),model=new Model();
    const uids=Array.from({length:1024},(_,i)=>String(101000000+i));
    model.archives=uids.map(uid=>({uid}));
    model.setAllUids(false,true);
    const before=model.exportSelection;
    assert.equal(Object.keys(before.checked).length,1024);
    before.uids.includes=()=>{throw Error('a mounted row scanned the UID array');};
    for(const uid of uids)assert.equal(before.checked[uid],true);
    model.chooseUigfUid(uids[700],false,false);
    assert.equal(model.exportUids.length,1023);assert.equal(model.exportSelection.checked[uids[700]],undefined);
    assert.equal(before.checked[uids[700]],true);
    assert.deepEqual(Array.from(model.exportUids),uids.filter((_,i)=>i!==700));
    model.changeExportVersion('v3.0');assert.equal(Object.keys(model.exportSelection.checked).length,0);
    model.chooseUigfUid(uids[1],true,false);model.chooseUigfUid(uids[5],true,false);
    assert.deepEqual(Object.keys(model.exportSelection.checked),[uids[5]]);
    model.importUids=[uids[0],uids[1]];assert.equal(model.importSelection.checked[uids[1]],true);
    model.invalidateRequests();assert.equal(model.importUids.length,0);assert.equal(model.exportUids.length,0);
    assert.equal(Object.keys(model.importSelection.checked).length,0);
    assert.equal(Object.keys(model.exportSelection.checked).length,0);
  });
  await test('UID search keeps the full ordered selection and export limits across filtering, no hits and stale rows', () => {
    const h = harness(), model = new h.Model();
    const uids = Array.from({ length: 1024 }, (_, index) => String(101000000 + index));
    const first = uids[0], last = uids.at(-1);
    model.archives = uids.map(uid => ({ uid }));
    model.setAllUids(false, true);
    const panel = archivePanel(h, model, false), source = panel.rows;
    const rows = () => Array.from(source.getItems(), item => item.uid);
    const rendered = [];
    source.registerDataChangeListener({ onDataReloaded: () => rendered.push(source.totalCount()) });
    const stale = bindUid(panel, source.getData(0));
    const original = model.exportSelection;
    panel.filterUids(' 1023 ', true);
    assert.equal(panel.conflictsOnly, false);
    assert.equal(panel.matchCount, 1);
    assert.deepEqual(rows(), [last]);
    assert.equal(model.exportSelection, original);
    const pick = bindUid(panel, source.getData(0));
    stale(first, false); pick(first, false);
    assert.equal(model.exportSelection, original, 'a stale or mismatched checkbox cannot edit a different UID');
    pick(last, false);
    assert.deepEqual(Array.from(model.exportUids), uids.slice(0, -1));
    panel.filterUids('999999', false);
    assert.equal(panel.matchCount, 0); assert.deepEqual(rows(), []);
    panel.filterUids('', false);
    assert.equal(panel.rows, source);
    assert.deepEqual(rendered, [1, 0, 1024]);
    assert.deepEqual(rows(), uids); assert.equal(panel.scroller.index, 0);
    pick(last, true);
    assert.equal(model.exportUids.length, 1023);
    panel.filterUids('0001', false);
    assert.deepEqual(rows(), uids.filter(uid => uid.includes('0001')));
    panel.filterUids('', false);
    const versions = h.load('service/UigfCodec').UigfCodec.VERSIONS;
    assert.equal(versions.length, 7);
    for (const version of versions) {
      model.changeExportVersion(version);
      model.setAllUids(false, false);
      panel.filterUids(first, false); bindUid(panel, source.getData(0))(first, true);
      panel.filterUids(last, false); bindUid(panel, source.getData(0))(last, true);
      assert.deepEqual(Array.from(model.exportUids), version.startsWith('v4.') ? [first, last] : [last], version);
    }
    const oldOwner = bindUid(panel, source.getData(0));
    panel.aboutToDisappear(); oldOwner(last, false);
    assert.deepEqual(Array.from(model.exportUids), [first, last]);
    assert.equal(h.state.begins, 0); h.db.close();
  });
  await test('conflict search is display-only, deselects all reviewed conflicts once and rejects stale comparisons', async () => {
    const h = harness(), model = new h.Model(), other = '500000004', kept = '200000005';
    await h.service.importFromText(file([section(A, [row('10')]), section(C, [row('30')])]));
    const text = file([section(B, [row('20')]), section(A, [row('10', { item_id: 101 })]),
      section(other, [row('40')]), section(C, [row('30', { item_id: 101 })]), section(kept, [row('50')])]);
    assert.equal(await model.prepareImport(text), true);
    model.chooseUigfUid(other, false, true);
    const panel = archivePanel(h, model, true), before = model.importSelection;
    const start = h.state.begins, parsed = h.state.parseCalls;
    const rows = () => Array.from(panel.rows.getItems(), item => item.uid);
    assert.equal(panel.conflictCount, 2);
    panel.filterUids('', true); assert.deepEqual(rows(), [A, C]);
    panel.filterUids(B, true); assert.equal(panel.matchCount, 0);
    panel.filterUids('', false); assert.deepEqual(rows(), [B, A, other, C, kept]);
    panel.filterUids('0001', true); assert.deepEqual(rows(), [A]);
    assert.equal(model.importSelection, before);
    const revision = model.importRevision, clear = panel.bindDeselectConflicts(revision);
    for (const busy of ['isTransferring', 'isRefreshing', 'isPreparingImport']) {
      model[busy] = true;
      clear(); model.deselectImportConflicts(revision); panel.filterUids('', false);
      assert.equal(model.importSelection, before); assert.deepEqual(rows(), [A]);
      model[busy] = false;
    }
    clear();
    assert.deepEqual(Array.from(model.importUids), [B, kept], 'also clears hidden conflicts without reselecting other UIDs');
    assert.deepEqual(plain(model.importTotals), { earlier: 2, missing: 2, present: 0, blocked: 0 });
    const reduced = model.importSelection;
    clear(); assert.equal(model.importSelection, reduced); assert.deepEqual(rows(), [A]);
    assert.equal(h.state.begins, start); assert.equal(h.state.parseCalls, parsed);
    const oldRow = bindUid(panel, panel.rows.getData(0));
    // A newly created local UID forces a fresh comparison without reparsing the original file.
    await h.service.importFromText(file([section(B, [row('20', { item_id: 101 })])]));
    const reads = h.state.parseCalls;
    assert.equal((await model.confirmImport(true)).reviewChanged, true);
    assert.equal(h.state.parseCalls, reads);
    assert.equal(model.importTotals.blocked, 1);
    oldRow(A, true); clear();
    panel.revision = model.importRevision; panel.applyMode();
    assert.equal(panel.uidQuery, ''); assert.equal(panel.conflictsOnly, false);
    assert.equal(panel.matchCount, 5); assert.equal(panel.conflictCount, 3);
    oldRow(A, true); clear(); model.deselectImportConflicts(revision);
    assert.deepEqual(Array.from(model.importUids), [B, kept]);
    const clearCurrent = panel.bindDeselectConflicts(panel.revision);
    clearCurrent();
    assert.deepEqual(Array.from(model.importUids), [kept]);
    assert.equal(model.importTotals.blocked, 0);
    model.setAllUids(true, false);
    model.chooseUigfUid(A, true, true); model.chooseUigfUid(C, true, true);
    const writes = h.state.begins;
    clearCurrent();
    assert.equal(model.importUids.length, 0);
    assert.deepEqual(plain(model.importTotals), { earlier: 0, missing: 0, present: 0, blocked: 0 });
    assert.equal((await model.confirmImport()).ok, false, 'an empty selection cannot authorize every UID');
    assert.equal(h.state.begins, writes);
    model.chooseUigfUid(kept, true, true);
    panel.filterUids(A, true);
    const importPick = bindUid(panel, panel.rows.getData(0));
    model.archives = [{ uid: A }, { uid: B }];
    panel.importing = false; panel.applyMode();
    assert.deepEqual(rows(), [A, B]); assert.equal(panel.conflictCount, 0);
    assert.equal(panel.uidQuery, ''); assert.equal(panel.conflictsOnly, false);
    importPick(A, true);
    assert.deepEqual(Array.from(model.importUids), [kept]); assert.equal(model.exportUids.length, 0);
    bindUid(panel, panel.rows.getData(0))(A, true);
    assert.deepEqual(Array.from(model.exportUids), [A]);
    panel.aboutToDisappear(); model.clearImport(); h.db.close();
  });
  await test('confirmation uses one dedicated transaction without a reparse and the one-shot adapter never yields inside its global transaction',()=>{
    const service=fs.readFileSync(path.join(root,'service/UigfService.ets'),'utf8');const method=service.slice(service.indexOf('  async importPrepared('),service.indexOf('  /** Backwards-compatible'));
    assert.doesNotMatch(method,/JSON\.parse|prepareImport\(/);
    const repo=fs.readFileSync(path.join(root,'data/repo/GachaRepo.ets'),'utf8');const transaction=repo.slice(repo.indexOf('  static async importArchives('),repo.indexOf('  private static archiveUidSync('));assert.doesNotMatch(transaction,/\bawait\b/);
    const reviewed=repo.slice(repo.indexOf('  private static async importReviewed('),repo.indexOf('  static async importArchives('));
    assert.match(reviewed,/createTransaction\(options\)/);assert.match(reviewed,/await tx\.commit\(\)/);
    assert.match(reviewed,/await tx\.rollback\(\)/);assert.doesNotMatch(reviewed,/beginTransaction\(|\.batchInsertSync\(/);
    const page=fs.readFileSync(path.join(root,'pages/GachaLogPage.ets'),'utf8');
    assert.match(page,/this\.importPreviewPanel\(\)/);assert.match(page,/this\.exportOptionsPanel\(\)/);
    assert.match(page,/this\.vm\.prepareExportJson\(current\)/);
    assert.match(page,/JsonDocument\.prepare\(json, UIGF_MAX_BYTES, current\)/);
    assert.match(page,/WishExportProgress\(\{ status: this\.vm\.exportStatus/);
    assert.match(page,/this\.vm\.canCancelExport\(\)/);
    const exporter=fs.readFileSync(path.join(root,'viewmodel/GachaLogViewModel.ets'),'utf8');
    assert.match(exporter,/buildExportJson\(this\.exportUids\.slice\(\), this\.exportVersion, this\.archives, active,/);
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
