// Execute the production codec, catalog, repository, service and viewmodel on real SQLite.
// Native UI/file-picker behavior still needs the official compiler and a device.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { DatabaseSync } = require('node:sqlite');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const rawRoot = path.resolve(root, '../resources/rawfile');
const db = new DatabaseSync(':memory:');
db.exec('PRAGMA foreign_keys=ON');
let failTable = '', writes = 0, opened = 0, closed = 0;
let inventoryCommits = 0, onStockPublished;
const uiStorage = new Map(), stockSignals = [];
const appStorage = {
  get: key => uiStorage.get(key),
  setOrCreate(key,value) {
    uiStorage.set(key,value);
    if (key === 'inventoryDataVersion') {
      stockSignals.push([value,inventoryCommits]);
      onStockPublished?.(value);
    }
  },
};
const nextTask = () => new Promise(resolve => setImmediate(resolve));
let frozenTime;
let displayLocale = 'zh-Hans';
const localizedNames = new Map();
let loadedAvatars = [];
const TestClock = class extends Date { static now() { return frozenTime ?? Date.now(); } };
class Pred {
  constructor(table) { this.table=table; this.fields=[]; this.values=[]; this.order=''; }
  equalTo(key,value) { this.fields.push(`${key}=?`); this.values.push(value); return this; }
  and() { return this; }
  orderByAsc(key) { this.order=` ORDER BY ${key} ASC`; return this; }
  orderByDesc(key) { this.order=` ORDER BY ${key} DESC`; return this; }
  where() { return this.fields.length ? ` WHERE ${this.fields.join(' AND ')}` : ''; }
}
function resultSet(sql, values=[]) {
  const statement=db.prepare(sql), names=statement.columns().map(column=>column.name), rows=statement.all(...values);
  let index=-1, isClosed=false; opened++;
  return {columnNames:names,rowCount:rows.length,getColumnIndex:name=>names.indexOf(name),goToNextRow:()=>++index<rows.length,
    goToFirstRow:()=>{index=0;return rows.length>0;},getLong:column=>Number(rows[index][names[column]]),
    getString:column=>String(rows[index][names[column]]),getValue:column=>rows[index][names[column]],
    close(){assert.equal(isClosed,false);isClosed=true;closed++;}};
}
const store={
  get version(){return db.prepare('PRAGMA user_version').get().user_version;},
  set version(value){db.exec(`PRAGMA user_version=${value}`);},
  async executeSql(sql){db.exec(sql);},
  beginTransaction(){db.exec('BEGIN');},commit(){db.exec('COMMIT');inventoryCommits++;},rollBack(){db.exec('ROLLBACK');},
  querySync(pred){return resultSet(`SELECT * FROM ${pred.table}${pred.where()}${pred.order}`,pred.values);},
  querySqlSync(sql,args){return resultSet(sql,args);},
  async query(pred){return this.querySync(pred);},async querySql(sql,args){return resultSet(sql,args);},
  deleteSync(pred){writes++;return Number(db.prepare(`DELETE FROM ${pred.table}${pred.where()}`).run(...pred.values).changes);},
  updateSync(row,pred){writes++;if(pred.table===failTable)throw Error('injected storage failure');return Number(db.prepare(`UPDATE ${pred.table} SET ${Object.keys(row).map(key=>`${key}=?`).join(',')}${pred.where()}`).run(...Object.values(row),...pred.values).changes);},
  insertSync(table,row){writes++;if(table===failTable)throw Error('injected storage failure');const keys=Object.keys(row);
    return Number(db.prepare(`INSERT INTO ${table} (${keys}) VALUES (${keys.map(()=>'?')})`).run(...Object.values(row)).lastInsertRowid);},
  batchInsertSync(table,rows){
    assert.ok(rows.length<=500);
    if(table==='cultivate_inventory'){
      if(failTable===table)throw Error('injected storage failure');
      const put=db.prepare('INSERT OR REPLACE INTO cultivate_inventory(project_id,item_id,count) VALUES(?,?,?)');
      for(const row of rows){writes++;put.run(row.project_id,row.item_id,row.count);}
      return rows.length;
    }
    rows.forEach(row=>this.insertSync(table,row));return rows.length;
  },
  async insert(table,row){return this.insertSync(table,row);}
};
const testWeapon={id:11501,name:'测试单手剑',icon:'UI_EquipIcon_Test',rankLevel:5,weaponType:1,
  description:'<color=#ffffff>剑的故事</color>'};
const detailCatalogs=new Map(),rawReads=[];
const native={imports:0,exports:0,cancels:0};
class Task {
  constructor(run,...args){this.run=run;this.args=args;this.cancelled=false;}
  static isCanceled(){return Boolean(native.active?.cancelled);}
}
const taskpool={Task,cancel(task){native.cancels++;task.cancelled=true;},async execute(task){
  if(task.run.name==='encodeUiif')native.exports++;else native.imports++;
  if(native.fail)throw Error('worker unavailable');
  if(native.gate)await native.gate;
  native.active=task;
  try{return native.output??structuredClone(task.run(...structuredClone(task.args)));}
  finally{native.active=undefined;}
}};
const mocks={
  '@kit.ArkData':{relationalStore:{getRdbStore:async()=>store,SecurityLevel:{S1:1},RdbPredicates:Pred}},
  '@kit.ArkTS':{taskpool,util:{TextDecoder:{create:()=>({decodeToString:bytes=>new TextDecoder().decode(bytes)})}}},
  '@kit.BasicServicesKit':{},
  Logger:{info(){},warn(){},debug(){}},
  AppContextProvider:{getResourceManager:()=>({getRawFileContent:async name=>{
    rawReads.push(name);return new Uint8Array(fs.readFileSync(path.join(rawRoot,name)));
  }})},
  WikiMetaService:{getWeapons:async()=>[testWeapon],weaponOf:id=>id===testWeapon.id?testWeapon:undefined,
    cleanText:text=>text.replace(/<[^>]+>/g,''),
    getAvatars:async()=>{
      const names=displayLocale==='en-US' ? localizedNames.get('avatar_meta.json') : undefined;
      loadedAvatars=[{id:10000046,canonicalName:'胡桃',name:names?.get(10000046)??'胡桃',sideIcon:'UI_AvatarIcon_Side_Hutao',icon:'UI_AvatarIcon_Hutao'},
        {id:10000002,name:'神里绫华',sideIcon:'',icon:'UI_AvatarIcon_Ayaka'}];
      return loadedAvatars;
    }, avatarOf:id=>loadedAvatars.find(avatar=>avatar.id===id)},
  GameDataService:{readMetadataFile:async name=>fs.readFileSync(path.join(rawRoot,'metadata',name),'utf8')},
  LocalizedGameDataService:{current:()=>displayLocale,itemDescriptions:async(table,id,locale)=>{
    const lang=load('model/LocalePolicy').LocalePolicy.resourceLocale(locale);
    if(!detailCatalogs.has(lang))detailCatalogs.set(lang,load('model/GameTextCatalog').GameTextCatalog.parse(
      fs.readFileSync(path.join(rawRoot,'metadata','locale_'+lang+'.json'),'utf8'),lang));
    return detailCatalogs.get(lang).itemDescriptions(table,id);
  },names:async(table,locale=displayLocale)=>
    locale==='en-US' ? localizedNames.get(table)??new Map() : new Map()},
};
mocks['./WikiMetaService']={WikiMetaService:mocks.WikiMetaService,MetaMaterial:class {}};
const scorePrefs = new Map();
mocks.PreferencesStore = { getString: (key, fallback) => scorePrefs.get(key) ?? fallback, setString: (key, value) => scorePrefs.set(key, value),
  saveImportedScores: async values => { for (const [key,value] of Object.entries(values)) scorePrefs.set(key,value); } };
const cache=new Map();
function load(relative) {
  const file=path.resolve(root,relative.endsWith('.ets')?relative:relative+'.ets');
  if(cache.has(file))return cache.get(file);
  const compiled=ts.transpileModule(fs.readFileSync(file,'utf8').replace(/^@(?:Observed|Concurrent)\s*$/gm,''),
    {fileName:file.replace(/\.ets$/,'.ts'),compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0,file);
  const module={exports:{}};cache.set(file,module.exports);
  const requireLocal=id=>{if(mocks[id])return mocks[id];const name=path.basename(id);if(name==='AppContext')return {AppContextProvider:mocks.AppContextProvider};if(mocks[name])return {[name]:mocks[name]};
    assert.ok(id.startsWith('.'),'unexpected native dependency: '+id);return load(path.resolve(path.dirname(file),id));};
  vm.runInNewContext(`(function(require,module,exports){${compiled.outputText}\n})`,{Date:TestClock,setTimeout,clearTimeout,AppStorage:appStorage})(requireLocal,module,module.exports);
  return module.exports;
}
const {UIIFCodec:Codec,BackpackJson}=load('model/UIIFCodec');
const {BackpackCategory:Category,BackpackFilter,BackpackFilterChoice,BackpackFilterKind:FilterKind,
  BackpackItem,BackpackManualInput,BackpackSortRule}=load('model/BackpackData');
const {BackpackCatalog:Catalog,BackpackOrderIndex}=load('model/BackpackCatalog');
const {BackpackRepo:Repo}=load('data/repo/BackpackRepo');
const {BackpackService:Service}=load('service/BackpackService');
const {BackpackViewModel:ViewModel}=load('viewmodel/BackpackViewModel');
const helper=load('data/db/RelationalStoreHelper').RelationalStoreHelper;
const clone=value=>JSON.parse(JSON.stringify(value));
const uiif=(items,info='{"uiif_version":"v1.0"}')=>`{"info":${info},"list":[${items.join(',')}]}`;
const weapon='{"itemId":11501,"equip":{"weapon":{"level":90,"promoteLevel":6,"affixMap":{"111501":4}}}}';
const relic='{"itemId":75544,"equip":{"reliquary":{"level":21,"mainPropId":15001,"appendPropIdList":[501201,501201,501203]}}}';
const material='{"itemId":104003,"material":{"count":0}}';
const furniture='{"itemId":361101,"furniture":{"count":2}}';
let first=0,second=0;

test('Windows v1.0 fields and repeated equipment remain independent; nullable branches and omitted export metadata work',()=>{
  const result=Codec.parse(uiif([weapon,weapon,relic,material,furniture]));
  assert.equal(result.items.length,5);assert.equal(result.weaponCount,2);assert.equal(result.reliquaryCount,1);
  assert.equal(result.items[0].instanceId,'local:1');assert.equal(result.items[1].instanceId,'local:2');
  assert.equal(result.items[0].isLocked,undefined);assert.equal(result.items[2].level,21);
  assert.deepEqual(clone(result.items[2].appendPropIds),[501201,501201,501203]);
  assert.equal(result.items[3].count,0);
  const nullable=Codec.parse(uiif(['{"itemId":"11501","material":null,"furniture":null,"equip":{"weapon":{"level":"90","promoteLevel":"6","affixMap":null},"reliquary":null}}'],
    '{"uiif_version":"v1.0","export_timestamp":"-9223372036854775808","export_app":null,"export_app_version":null}'));
  assert.equal(nullable.items[0].level,90);assert.equal(nullable.items[0].affixMap.size,0);
});

test('manual weapon ranks round-trip via a supplied affix or the known extension, never an invented ID',()=>{
  const create=(index,affixId='')=>Codec.manual(Object.assign(new BackpackManualInput(),{
    kind:'weapon',itemId:'11501',level:'80',promoteLevel:'5',affixId,affixLevel:index,
  }));
  const missing=create('');
  assert.equal(Catalog.weaponRank(missing),undefined);
  assert.equal(missing.affixMap.size,0);
  assert.ok(!Object.hasOwn(JSON.parse(missing.rawJson).equip.weapon,'refinementRank'));
  for(let i=0;i<5;i++){
    for(const affix of ['','111501']){
      const item=create(String(i),affix);
      const doc=Codec.parse(uiif([item.rawJson]));
      const restored=Codec.parse(Codec.export(doc.documentJson,doc.items)).items[0];
      const raw=JSON.parse(restored.rawJson).equip.weapon;
      assert.equal(Catalog.weaponRank(restored),i+1);
      assert.equal(Catalog.sortValue(restored,'refinement'),i+1);
      assert.equal(restored.affixMap.size,affix?1:0);
      if(affix){assert.deepEqual(raw.affixMap,{'111501':i});assert.ok(!Object.hasOwn(raw,'refinementRank'));}
      else {assert.equal(raw.refinementRank,i);assert.ok(!Object.hasOwn(raw,'affixMap'));}
    }
  }
  for(const invalid of ['-1','5','1.5','NaN','4294967296']){
    assert.throws(()=>create(invalid));assert.throws(()=>create(invalid,'111501'));
  }
  assert.throws(()=>create('','111501'));assert.throws(()=>create('0','0'));
});

test('the Windows backpack resolver distinguishes the four item namespaces without guessing unknown IDs',async()=>{
  const lookup=await Service.itemKindLookup();
  assert.equal(lookup.get(11501),'weapon');assert.equal(lookup.get(75544),'reliquary');
  assert.equal(lookup.get(104003),'material');assert.equal(lookup.get(369101),'furniture');
  assert.equal(lookup.get(4294967295),'');
});

test('Windows refinement without an invented affix, inactive rolls, and full UIIF validation preserve source identity',()=>{
  const {BackpackScoring,BackpackScoreProfile}=load('model/BackpackScore');
  const profile=BackpackScoreProfile.create(0);
  const input=uiif([
    '{"itemId":11501,"equip":{"weapon":{"level":90,"promoteLevel":6,"refinementRank":3}}}',
    '{"itemId":75544,"equip":{"reliquary":{"level":1,"mainPropId":15001,"appendPropIdList":[501201,501201],"definiteAppendPropIdList":[501202,501221,501222,9999999]}}}',
    weapon.replace('"affixMap"','"refinementRank":0,"affixMap"'),
  ]);
  const prepared=Codec.parse(input);const [blade,artifact,standard]=prepared.items;
  assert.equal(blade.affixMap.size,0);assert.equal(Catalog.sortValue(blade,'refinement'),4);
  assert.match(Catalog.detail(blade),/精炼 4 阶/);
  assert.equal(Catalog.sortValue(standard,'refinement'),5,'standard affixes take precedence');
  const active=BackpackScoring.calculate(artifact.appendPropIds,profile);
  const both=BackpackScoring.calculate(artifact.appendPropIds,profile,artifact.definiteAppendPropIds);
  assert.equal(both.available,true);assert.equal(both.value,active.value);assert.equal(both.stats.length,1);
  assert.equal(both.stats[0].rolls,2);assert.equal(both.inactive.length,1);assert.equal(both.inactive[0].property,22);
  assert.equal(both.inactive[0].rawValue,0.0544);assert.equal(both.inactive[0].rolls,0);
  assert.deepEqual(Array.from(both.inactiveUnknownIds),[9999999]);
  const pending=BackpackScoring.calculate([],profile,[501221]);assert.equal(pending.available,false);
  assert.equal(pending.inactive.length,1);assert.equal(pending.value,0);
  const parse=Codec.parse;let scans=0;
  try{
    Codec.parse=(text)=>{if(text.includes('501201'))scans++;return parse(text);};
    Codec.validateSnapshot('100000001',prepared.documentJson,prepared.items);
    assert.equal(scans,1);
  }finally{Codec.parse=parse;}
  assert.deepEqual(JSON.parse(Codec.export(prepared.documentJson,prepared.items)),JSON.parse(input));
});

test('raw JSON round trips unknown fields and uint64 IDs without float rounding',()=>{
  const raw='{"itemId":11501,"guid":18446744073709551615,"equip":{"weapon":{"level":90,"promoteLevel":6},"isLocked":true},"unknown":{"exact":18446744073709551614,"escaped":"braces }[ and \\\" quote"}}';
  const original=`{"info":{"uiif_version":"v1.0","export_timestamp":9223372036854775807,"extra":18446744073709551613},"list":[${raw}],"future":18446744073709551612}`;
  const parsed=Codec.parse(original), output=Codec.export(parsed.documentJson,parsed.items);
  assert.equal(parsed.items[0].guid,'18446744073709551615');assert.equal(parsed.items[0].instanceId,'guid:18446744073709551615');
  assert.equal(parsed.items[0].isLocked,true);
  for(const exact of ['18446744073709551615','18446744073709551614','18446744073709551613','18446744073709551612','9223372036854775807'])assert.ok(output.includes(exact));
  assert.equal(Codec.parse(output).items[0].rawJson,raw);
  const safe=Codec.parse(uiif(['{"itemId":1,"material":{"count":1},"__proto__":{"polluted":true}}']));
  assert.ok(Codec.export(safe.documentJson,safe.items).includes('"__proto__"'));assert.equal({}.polluted,undefined);
});

test('ambiguous, corrupt, duplicate and unsafe payloads fail before writes',()=>{
  const invalid=['null','[]','{}',uiif(['{"itemId":1,"material":{"count":-1}}']),uiif(['{"itemId":1,"material":{"count":1.5}}']),
    uiif(['{"itemId":1,"material":{"count":4294967296}}']),uiif(['{"itemId":0,"material":{"count":1}}']),
    uiif(['{"itemId":1,"material":{"count":1},"furniture":{"count":1}}']),uiif(['{"itemId":1,"equip":{}}']),
    uiif(['{"itemId":1,"equip":{"weapon":{"level":1,"promoteLevel":0},"reliquary":{"level":1,"mainPropId":1,"appendPropIdList":[]}}}']),
    uiif(['{"itemId":1,"itemId":2,"material":{"count":1}}']),uiif(['{"itemId":1,"material":{"count":1},"future":{"a":1,"a":2}}']),
    uiif([material,material]),uiif([furniture,furniture]),uiif([weapon.replace('11501','9007199254740993')]),
    uiif([weapon.replace('"itemId":11501','"itemId":11501,"guid":18446744073709551616')]),
    uiif([weapon.replace('"itemId":11501','"itemId":11501,"guid":123'),weapon.replace('"itemId":11501','"itemId":11501,"guid":"123"')]),
    uiif([weapon.replace('"itemId":11501','"itemId":11501,"isLocked":"true"')]),
    uiif([relic.replace('"mainPropId":15001,','')]),uiif([relic.replace(',"appendPropIdList":[501201,501201,501203]','')]),
    uiif([material],'{"uiif_version":"v2.0"}'),uiif([],'{"uiif_version":"v1.0","export_timestamp":9223372036854775808}')];
  const before=writes;for(const value of invalid)assert.throws(()=>Codec.parse(value),undefined,value);assert.equal(writes,before);
  assert.throws(()=>Codec.parse(' '.repeat(Codec.MAX_FILE_BYTES+1)));
  assert.throws(()=>Codec.parse('汉'.repeat(Math.floor(Codec.MAX_FILE_BYTES/3)+1)),/16 MiB/);
  assert.throws(()=>Codec.parse(uiif(['{"itemId":1,"material":{"count":1},"deep":'+'['.repeat(66)+'0'+']'.repeat(66)+'}'])),/64/);
  assert.throws(()=>Codec.parse(uiif(new Array(Codec.MAX_ITEMS+1).fill(weapon))),/50000/);
});

test('all nine categories follow pinned Windows rules, including overlapping type precedence and unknown fallback',()=>{
  assert.equal(Catalog.category(201,undefined),Category.PreciousItem);
  assert.equal(Catalog.category(220007,21),Category.PreciousItem);
  assert.equal(Catalog.category(108001,undefined),Category.Food);
  assert.equal(Catalog.category(101001,14),Category.Material);
  assert.equal(Catalog.category(101001,undefined),Category.Unknown);
  assert.equal(Catalog.category(220000,undefined),Category.Gadget);
  for(const type of [14,11,20,6,7,13,72,73])assert.equal(Catalog.category(999999,type),Category.UpgradeItem);
  for(const type of [2,49,64,41,46])assert.equal(Catalog.category(999999,type),Category.Quest);
  assert.equal(Catalog.category(999999,36),Category.PreciousItem);
  assert.equal(Catalog.category(999999,33),Category.Gadget);
  assert.equal(Catalog.category(999999,37),Category.Food);
  assert.equal(Catalog.category(999999,999),Category.Material);
  assert.equal(Catalog.category(999999,undefined),Category.Unknown);
  const references=JSON.parse(fs.readFileSync(path.join(rawRoot,'backpack/reference.json'),'utf8'));
  const counts={};for(const row of references)counts[row.kind]=(counts[row.kind]||0)+row.ids.length;
  assert.deepEqual(counts,{material:7210,reliquary:4320,furniture:2319});
});

test('search, stable sorting and known-lock filtering never assign missing lock data',()=>{
  const records=Codec.parse(uiif([weapon,weapon.replace('"itemId":11501','"itemId":11501,"isLocked":true'),material,relic])).items;
  records[0].name='天空之刃';records[1].name='天空之刃';const filter=new BackpackFilter();
  filter.keyword='天空';assert.equal(Catalog.filter(records,filter).length,2);
  filter.lockedOnly=true;assert.equal(Catalog.filter(records,filter)[0].instanceId,'local:2');
  filter.keyword='';filter.lockedOnly=false;filter.category=Category.Reliquary;assert.equal(Catalog.filter(records,filter).length,1);
  filter.category=-1;filter.sort='level';assert.deepEqual(Catalog.filter(records,filter).map(record=>record.instanceId).join(','),'local:1,local:2,local:4,local:3');
  assert.match(Catalog.detail(records[3]),/^\+20/);assert.match(Catalog.detail(records[0]),/5 阶/);
});

test('backpack names are complete OR alternatives combined with facets, draft preview and exact instance lookup',()=>{
  const rows=Codec.parse(uiif([weapon,weapon,material,relic])).items;
  Object.assign(rows[0],{name:'Skyward Blade',canonicalName:'天空之刃',rarity:5});
  Object.assign(rows[1],{name:'Wind',guid:'18446744073709551615',rarity:4});
  Object.assign(rows[3],{setName:'Test Set',canonicalSetName:'如雷的盛怒',rarity:5});
  const filter=new BackpackFilter(),index=new Map();
  const results=()=>Array.from(Catalog.filter(rows,filter,index),r=>r.instanceId).sort();
  assert.equal(results().length,4);assert.equal(index.size,0);
  filter.names=BackpackFilter.withName([], '  Skyward BLADE  ');
  filter.names=BackpackFilter.withName(filter.names,'Skyward Blade');
  filter.names=BackpackFilter.withName(filter.names,'   ');
  assert.deepEqual(clone(filter.names),['Skyward BLADE']);
  filter.keyword='如雷';assert.deepEqual(results(),['local:1','local:4']);assert.equal(index.size,4);
  filter.names=BackpackFilter.withName(filter.names,filter.keyword);
  filter.keyword='18446744073709551615';assert.deepEqual(results(),['local:1','local:2','local:4']);
  filter.choices=[new BackpackFilterChoice(FilterKind.Rarity,5,'五星')];
  assert.deepEqual(results(),['local:1','local:4']);
  filter.category=Category.Weapon;assert.deepEqual(results(),['local:1']);
  filter.category=-1;filter.choices=[];filter.keyword='local:3';assert.deepEqual(results(),['local:1','local:3','local:4']);
  filter.names=['天空','Test Set','11501','Wind','104003'];
  assert.equal(BackpackFilter.withName(filter.names,'extra'),filter.names);
  assert.deepEqual(results(),['local:1','local:2','local:3','local:4']);
  assert.equal(index.size,4);
  const page=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8');
  assert.match(page,/\.onSubmit\(\(value: string\): void => this\.submitSearch\(value\)\)/);
  assert.match(page,/this\.removeSearchName\(name\)/);assert.match(page,/this\.vm\.itemKey\(item\)/);
});

test('category defaults match weapon quality and level, relic level and set order, and material quality',()=>{
  const create=(itemId,category,rarity,level,relicOrder)=>Object.assign(new BackpackItem(),
    {itemId,category,rarity,level,relicOrder,instanceId:'item:'+itemId});
  const items=[
    create(1,Category.Weapon,4,90),create(3,Category.Weapon,5,20),create(2,Category.Weapon,5,1),
    create(4,Category.Reliquary,5,21,58),create(5,Category.Reliquary,4,21,0),
    create(6,Category.Reliquary,5,20,1),create(7,Category.Reliquary,5,21,undefined),
    create(8,Category.Material,1,0),create(9,Category.Material,4,0),
  ];
  const filter=new BackpackFilter();
  const ids=category=>{filter.category=category;return Array.from(Catalog.filter(items,filter),item=>item.itemId);};
  assert.deepEqual(ids(Category.Weapon),[3,2,1]);
  assert.deepEqual(ids(Category.Reliquary),[5,4,7,6]);
  assert.deepEqual(ids(Category.Material),[9,8]);
  assert.deepEqual(ids(-1),[1,2,3,4,5,6,7,8,9]);
  filter.sortRules=[new BackpackSortRule('id',false)];
  assert.deepEqual(ids(Category.Weapon),[1,2,3]);
  filter.sortRules=[];
  assert.deepEqual(ids(Category.Weapon),[3,2,1]);
});

test('name and set sorting use Windows ordinal order with stable ties and missing labels last', () => {
  const labels = ['a', 'Ä', 'Z', 'A', 'aa', '😀', 'A', ''];
  const items = labels.map((name, i) => Object.assign(new BackpackItem(), {
    kind: 'reliquary', category: Category.Reliquary, name, setName: labels[7 - i],
    instanceId: 'local:' + i, itemId: 75544, level: 21, relicOrder: 0,
  }));
  const filter = new BackpackFilter(), index = new BackpackOrderIndex();
  index.reset(items);
  filter.category = Category.Reliquary;
  const order = (key, descending) => {
    filter.sortRules = [new BackpackSortRule(key, descending)];
    return Array.from(index.matches(filter, new Map()), row => Number(row.instanceId.slice(6)));
  };
  assert.deepEqual(order('name', false), [3, 6, 2, 0, 4, 1, 5, 7]);
  assert.deepEqual(order('name', true), [5, 1, 4, 0, 2, 3, 6, 7]);
  assert.deepEqual(order('set', false), [1, 4, 5, 7, 3, 6, 2, 0]);
  assert.deepEqual(order('set', true), [2, 6, 3, 7, 5, 1, 4, 0]);
  assert.deepEqual(items.map(row => row.name), labels);
});

test('set choices use the lowest represented rarity order and preserve distinct IDs through renaming and removal', () => {
  const piece = (setId, setName, relicOrder, instanceId) => Object.assign(new BackpackItem(), {
    kind: 'reliquary', category: Category.Reliquary, setId, setName, relicOrder, instanceId,
    itemId: 75544, level: 21, rarity: 5, name: 'Flower',
  });
  const rows = [piece(300, 'Same', 58, 'a'), piece(90, 'Third', 3, 'b'), piece(301, 'Same', 0, 'c'),
    piece(300, 'Same', 0, 'd'), piece(20, 'Unknown order', undefined, 'e'), piece(5, 'Fourth', 4, 'f')];
  const view = new ViewModel();
  view.filter.category = Category.Reliquary;
  view.recalculateScores(rows);
  assert.deepEqual(Array.from(view.setChoices, choice => choice.code), [301, 300, 90, 5, 20]);
  assert.deepEqual(Array.from(view.setChoices.slice(0, 2), choice => choice.label), ['Same · #301', 'Same · #300']);
  const rarity = new BackpackFilterChoice(FilterKind.Rarity, 5, 'five');
  view.filter.choices = [view.setChoices[1], rarity];
  view.filter.names = ['Flower'];
  view.applyFilter();
  assert.deepEqual(Array.from(view.items, item => item.instanceId), ['d', 'a']);
  view.recalculateScores([piece(300, 'Translated', 42, 'a'), rows[1]]);
  assert.equal(view.filter.choices[0].label, 'Translated');
  assert.deepEqual(Array.from(view.items, item => item.instanceId), ['a']);
  view.recalculateScores([rows[1]]);
  assert.deepEqual(Array.from(view.filter.choices), [rarity]);
  assert.deepEqual(view.filter.names, ['Flower']);
  assert.deepEqual(Array.from(view.items, item => item.instanceId), ['b']);
  assert.deepEqual(rows.map(item => item.instanceId), ['a', 'b', 'c', 'd', 'e', 'f']);
});

test('default category orders keep identical pieces in source order and never sort a filtered copy again',()=>{
  const rows=Codec.parse(uiif(new Array(38).fill(weapon))).items;
  const filter=new BackpackFilter();filter.category=Category.Weapon;
  const original=rows.map(item=>item.instanceId).join(',');
  assert.equal(Catalog.filter(rows,filter).map(item=>item.instanceId).join(','),original);
  rows[20].name='Skyward';rows[8].name='Sword';
  const index=new BackpackOrderIndex(),search=new Map();let sorts=0;
  const arrange=Catalog.order;
  try{
    Catalog.order=(...args)=>{sorts++;return arrange(...args);};
    const sizes=index.reset(rows);assert.equal(sizes[0],38);assert.equal(sizes[1],38);assert.equal(sizes[2],0);
    assert.equal(index.matches(filter,search).map(item=>item.instanceId).join(','),original);
    for(const name of ['s','sk','sky','天空','local:1','11501','']){
      filter.keyword=name;
      const result=index.matches(filter,search);
      if(name==='sky')assert.deepEqual(Array.from(result,item=>item.instanceId),['local:21']);
    }
    assert.equal(sorts,1);
    filter.category=-1;index.matches(filter,search);assert.equal(sorts,2);
    filter.category=Category.Weapon;index.matches(filter,search);assert.equal(sorts,2);
    filter.sortRules=[new BackpackSortRule('name',false)];
    assert.equal(index.matches(filter,search)[0].name,'Skyward');
    filter.choices=[new BackpackFilterChoice(FilterKind.Rarity,2,'two')];
    assert.equal(index.matches(filter,search).length,0);assert.equal(sorts,3);
    filter.choices=[];filter.sortRules[0].descending=true;
    assert.equal(index.matches(filter,search)[0].name,'Sword');assert.equal(sorts,4);
    const other=Codec.parse(uiif([relic])).items;
    assert.equal(index.reset(other)[2],1);assert.equal(index.matches(filter,search).length,0);
    filter.category=Category.Reliquary;filter.sortRules=[];
    assert.equal(index.matches(filter,search)[0].itemId,75544);
    assert.equal(rows.map(item=>item.instanceId).join(','),original);
  }finally{Catalog.order=arrange;}
});

test('a full backpack needs one sort for repeated category searches, including a zero-match search',()=>{
  const rows=Array.from({length:50000},(_,i)=>Object.assign(new BackpackItem(),{
    itemId:11501,instanceId:'local:'+(i+1),kind:'weapon',name:i%10===0?'Flute':'Sword',
    category:Category.Weapon,level:1+i%90,rarity:4,
  }));
  const filter=new BackpackFilter(),index=new BackpackOrderIndex(),search=new Map();
  filter.category=Category.Weapon;
  const baseline=Catalog.order;let sorts=0;
  try{
    Catalog.order=(...args)=>{sorts++;return baseline(...args);};
    assert.equal(index.reset(rows)[1],50000);
    for(const [query,n] of [['Flute',5000],['SWORD',45000],['missing',0],['11501',50000],['',50000]]){
      filter.keyword=query;const found=index.matches(filter,search);
      assert.equal(found.length,n);if(n)assert.ok(found[0].level>=found.at(-1).level);
    }
    assert.equal(sorts,1);assert.equal(search.size,50000);
  }finally{Catalog.order=baseline;}
});
test('backpack search honors preedit and panel ownership, keeps terms on Escape, and resets replacement mode',()=>{
  const page=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8').replaceAll('\r\n','\n');
  const methods=['current','available','selectCategory','applyFilters','canFind','requestFind','searchKey','search','submitSearch',
    'cancelSearchTimer','openSheet','contentWidthChanged','rowSelected','hasTermRoom','previewTerm','termLabel',
    'allFilterChoices','numberedFilterChoices','filterLabel','searchTerms','updateSuggestions','commitTerm'].map(name=>{
    const start=page.indexOf('  private '+name+'(');assert.ok(start>=0,name);
    const block=page.slice(start),end=block.indexOf('\n');
    return block.slice(0,block.slice(0,end).endsWith('}')?end:block.indexOf('\n  }')+4);
  });
  const nav=fs.readFileSync(path.join(root,'common/DesktopNavigation.ets'),'utf8');
  const output=ts.transpileModule(nav+'\nexport class Page {\n'+methods.join('\n')+'\n}',{
    reportDiagnostics:true,compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS}});
  assert.equal(output.diagnostics.length,0);
  const exports={},timers=new Map(),focus=[];let serial=0,calls=0,stops=0;
  const key=(keyCode,ctrl=false)=>({type:0,keyCode,metaKey:0,getModifierKeyState:parts=>ctrl&&parts[0]==='Ctrl',stopPropagation(){stops++;}});
  const tick=()=>{const batch=[...timers.values()];timers.clear();for(const action of batch)action();};
  vm.runInNewContext(output.outputText,{exports,BackpackFilter,BackpackFilterChoice,BackpackCategory:Category,
    BackpackCatalog:Catalog,BackpackFilterKind:FilterKind,BackpackLabels:{choice:row=>row.label},
    BackpackFilterIndex:load('model/BackpackFilterIndex').BackpackFilterIndex,
    WikiMetaService:{weaponTypeName:t=>'type-'+t},KeyType:{Down:0},require:id=>{
    assert.equal(id,'@kit.InputKit');return {KeyCode:{KEYCODE_F:2022,KEYCODE_ESCAPE:2070}};
  },setTimeout(fn){timers.set(++serial,fn);return serial;},clearTimeout(id){timers.delete(id);}});
  const target=Object.assign(new exports.Page(),{attachment:1,attached:true,embedMode:false,searchTimer:-1,composing:false,busy:false,
    showSheet:false,categoryIndex:0,categories:[-1,0,1,2],filterChoices:[],sortRules:[],searchNames:[],keyword:'',suggestions:[],termRevision:0,
    findFocus:new exports.SearchFocus(),getUIContext:()=>({getFocusController:()=>({requestFocus:id=>focus.push(id)})}),
    vm:{currentId:1,items:[],projects:[{id:3}],filter:new BackpackFilter(),ownerChoices:()=>[],applyFilter(){calls++;}},
    source:{notifyDataReload(){}},listScroll:{scrollToIndex(){}}});
  assert.equal(target.searchKey(key(2022,true)),true);tick();assert.deepEqual(focus,['backpack-search']);
  target.search('ti',{value:'ti'});target.submitSearch('ti');assert.equal(calls,0);assert.equal(timers.size,0);
  assert.equal(target.searchKey(key(2070)),false);
  target.search('天空',{value:''});target.submitSearch('天空');assert.deepEqual(Array.from(target.searchNames),['天空']);
  assert.equal(calls,1);assert.equal(timers.size,0);
  target.search('test');target.search('new');assert.equal(timers.size,1);assert.equal(target.searchKey(key(2070)),true);
  assert.equal(target.keyword,'');assert.equal(timers.size,0);assert.equal(calls,2);
  assert.deepEqual(Array.from(target.searchNames),['天空']);
  target.selectCategory(1);target.sortRules=['test'];target.selectCategory(1);
  assert.deepEqual(target.sortRules,['test']);target.selectCategory(-1);assert.equal(target.categoryIndex,1);
  target.requestFind();target.replaceMaterials=true;target.projectIndex=2;target.openSheet('sync');tick();
  assert.equal(target.projectIndex,0);assert.equal(target.replaceMaterials,false);assert.equal(focus.length,1);
  assert.equal(target.searchKey(key(2022,true)),false);target.showSheet=false;
  target.searchNames=['one','two','three','four','five'];assert.equal(target.searchKey(key(2022,true)),false);
  assert.equal(stops,2);
  target.showSheet=false;target.isWide=true;target.editCount='123';
  target.selected={archiveId:1,instanceId:'local:1',rawJson:'title'};target.vm.items=[{...target.selected}];
  assert.equal(target.rowSelected(target.vm.items[0]),true);
  assert.equal(target.rowSelected({...target.selected,instanceId:'local:2'}),false);
  assert.equal(target.rowSelected({...target.selected,archiveId:2}),false);
  assert.equal(target.rowSelected({...target.selected,rawJson:'replacement'}),false);
  for(const transient of [0,-1,NaN,Infinity]){
    target.contentWidthChanged(transient);assert.equal(target.isWide,true);assert.equal(target.showSheet,false);
  }
  target.contentWidthChanged(839.9);assert.equal(target.isWide,false);assert.equal(target.showSheet,true);
  assert.equal(target.rowSelected(target.vm.items[0]),false);
  assert.equal(target.sheetMode,'details');assert.equal(target.editCount,'123');
  target.contentWidthChanged(840);assert.equal(target.showSheet,false);assert.equal(target.isWide,true);
  target.openSheet('manual');target.contentWidthChanged(500);
  assert.equal(target.sheetMode,'manual');assert.equal(target.showSheet,true);
  target.contentWidthChanged(920);assert.equal(target.showSheet,true);
  target.contentWidthChanged(1199.9);assert.equal(target.itemColumns,1);
  target.contentWidthChanged(1200);assert.equal(target.itemColumns,2);assert.equal(target.showSheet,true);
  target.showSheet=false;target.vm.items[0].rawJson='new snapshot';
  target.contentWidthChanged(500);assert.equal(target.showSheet,false);assert.equal(target.itemColumns,1);
  assert.match(page,/\.onKeyPreIme\(\(event: KeyEvent\): boolean => this\.searchKey\(event\)\)/);
  assert.match(page,/Text\(this\.filterLabel\(choice\)\)[\s\S]{0,300}\.accessibilityLevel\('no'\)[\s\S]{0,300}\.accessibilityGroup\(true\)\.accessibilityDescription\(\$r\('app\.string\.ui_action_remove'\)\)/);
  assert.doesNotMatch(page,/\.accessibilityText\(this\.filterLabel/);
  assert.match(page,/ForEach\(this\.categories/);assert.match(page,/this\.vm\.categoryCounts\[category \+ 1\]/);
});

test('category, status, equipment and food labels follow enum codes and preserve the source labels',()=>{
  const source=fs.readFileSync(path.join(root,'components/BackpackLabels.ets'),'utf8');
  const result=ts.transpileModule(source,{reportDiagnostics:true,compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS}});
  assert.equal(result.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(result.outputText,{exports,$r:name=>name,require:name=>name.endsWith('/WikiDisplay')?
    {WikiLabel:{display:label=>'wiki:'+label}}:load('model/BackpackData')});
  const labels=exports.BackpackLabels;
  assert.equal(labels.category(-1),'app.string.ach_all_categories');
  assert.equal(labels.category(Category.Furniture),'app.string.bag_furniture');
  assert.equal(labels.category(Category.Unknown),'app.string.bag_uncategorized');
  for(const [kind,code,key]of [[FilterKind.EquipType,1,'slot_flower'],[FilterKind.EquipType,5,'slot_circlet'],
    [FilterKind.FoodType,3,'food_utility'],[FilterKind.FoodQuality,0,'food_low'],[FilterKind.Lock,0,'unlocked'],
    [FilterKind.Lock,2,'unknown_lock'],[FilterKind.Mark,1,'marked'],[FilterKind.Equipped,0,'unequipped'],
    [FilterKind.Purchased,2,'unknown_defined'],[FilterKind.Purchased,1,'purchased']]){
    const choice=new BackpackFilterChoice(kind,code,'legacy');
    assert.equal(labels.choice(choice),'app.string.bag_'+key);assert.equal(choice.label,'legacy');assert.equal(choice.code,code);
  }
  assert.equal(labels.choice(new BackpackFilterChoice(FilterKind.Set,999,'My set')),'My set');
  assert.equal(labels.choice(new BackpackFilterChoice(FilterKind.WeaponType,1,'Test')),'wiki:Test');
  const { ReliquaryAffixReference } = load('model/ReliquaryAffixReference');
  for (const [, property] of ReliquaryAffixReference.rows) {
    assert.match(labels.subStat(property), /^app\.string\.(ui_stat_|bag_stat_)/, String(property));
  }
  assert.equal(labels.subStat(20), 'app.string.ui_stat_cr');
  assert.equal(labels.subStat(22), 'app.string.ui_stat_c_dmg');
  assert.equal(labels.subStat(40), 'app.string.ui_stat_db_fire');
  assert.equal(labels.subStat(50), 'app.string.ui_stat_res_fire');
  assert.equal(labels.subStat(999), '#999');
});

test('recycled loadout rows show and select the new piece, including after a disabled selection',()=>{
  const source=fs.readFileSync(path.join(root,'components/BackpackLoadoutRow.ets'),'utf8');
  const start=source.indexOf('export struct BackpackLoadoutRow');
  const input=source.slice(start,source.indexOf('  build() {',start)).replace('export struct','export class')+'}';
  const compiled=ts.transpileModule(input,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,
    experimentalDecorators:true},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const exports={},calls=[],icons=[];
  class MetaIconSource {
    constructor(emit,previewOnly) { assert.equal(previewOnly,true); }
    attach(...args) { icons.push(args); }
    detach() { icons.push('closed'); }
  }
  vm.runInNewContext(compiled.outputText,{exports,Prop(){},State(){},Watch:()=>()=>{},StorageProp:()=>()=>{},MetaIconSource});
  const view=new exports.BackpackLoadoutRow();
  const bind=(name,activeItem,blocked)=>view.aboutToReuse({itemName:name,iconCategory:'cat'+name,iconName:'icon'+name,
    subtitle:'line'+name,levelText:'level'+name,activeItem,blocked,selectionKey:name,onInspect:key=>calls.push(key)});
  bind('one',false,false);view.selectItem();
  bind('two',true,false);view.selectItem();
  bind('three',false,true);view.selectItem();
  bind('four',false,false);view.selectItem();
  assert.deepEqual(calls,['one','four']);
  assert.deepEqual([view.iconCategory,view.iconName,view.subtitle,view.levelText],['catfour','iconfour','linefour','levelfour']);
  assert.deepEqual(icons.at(-1),['catfour','iconfour',40,false,false]);
  view.aboutToRecycle();assert.equal(icons.at(-1),'closed');
  assert.match(source,/InlineMetaIcon\(\{ frames: this.frames, source: this.source, size: 40, passive: true/);
});

test('backpack equipment cards and their grouped details use translated labels on all form factors', () => {
  const page = fs.readFileSync(path.join(root, 'pages/BackpackPage.ets'), 'utf8');
  const labels = fs.readFileSync(path.join(root, 'components/BackpackLabels.ets'), 'utf8');
  const keys = ['bag_equipment_ascension', 'bag_equipment_details', 'bag_relic_main_id', 'bag_relic_upgrades',
    'bag_stat_damage_bonus', 'bag_stat_resistance_bonus', 'bag_owner_filter', 'bag_equipment_search', 'bag_owner_loadout',
    'bag_identity_label', 'bag_identity_local', 'bag_identity_guid', 'bag_identity_unknown'];
  for (const key of keys) assert.ok((page + labels).includes('app.string.' + key), key);
  const locales = ['base', ...Array.from(load('model/LocalePolicy').LocalePolicy.locales(), tag => tag.replace('-', '_'))];
  assert.equal(locales.length, 16);
  for (const locale of locales) {
    const filename = path.resolve(root, '../resources', locale, 'element/backpack_equipment.json');
    const strings = JSON.parse(fs.readFileSync(filename, 'utf8')).string;
    assert.deepEqual(strings.map(entry => entry.name), keys, locale);
    for (const { name, value } of strings) {
      assert.ok(value.trim().length > 0, locale + ' ' + name);
      const numeric = [keys[0], keys[2], keys[3]].includes(name);
      assert.deepEqual(value.match(/%./g) || [], numeric ? ['%d'] : [], locale + ' ' + name);
    }
  }
  assert.match(page, /\.lanes\(this\.itemColumns, 8\)/);
  const cards = page.slice(page.indexOf('  private relicStat('), page.indexOf('  details()'));
  for (const token of ['item.score.stats', 'item.score.inactive', 'stat.rolls - 1', 'this.vm.equippedAvatarIcon(',
    'this.vm.equippedAvatarName(', 'item.setName', 'item.isMarked', 'item.isLocked', 'item.purchasedAppendPropIds',
    'BackpackCatalog.weaponRank(item)', 'item.score.available', 'CardSurfaceModifier', 'HoverEffect.Highlight']) {
    assert.ok(cards.includes(token), token);
  }
  assert.doesNotMatch(cards, /BackpackScoring\.calculate|\.getItems\(/);
});

test('all bundled relic references have a rarity-specific sort order, including valid zeroes',()=>{
  const {reliquaries,relicOrder}=JSON.parse(fs.readFileSync(path.join(rawRoot,'backpack/filters.json'),'utf8'));
  const reference=JSON.parse(fs.readFileSync(path.join(rawRoot,'backpack/reference.json'),'utf8'));
  for(const item of reference.filter(row=>row.kind==='reliquary')){
    const order=relicOrder[`${reliquaries[item.icon].setId}:${item.rank}`];
    assert.ok(Number.isSafeInteger(order)&&order>=0,item.icon);
  }
  assert.equal(relicOrder['15001:3'],0);
  assert.equal(relicOrder['15001:4'],42);
  assert.equal(relicOrder['15001:5'],58);
});
test('offline status filters distinguish explicit false, true and unknown, keeping optional raw extensions intact',()=>{
  const equipped='{"itemId":75544,"equippedAvatarId":10000002,"isMarked":true,"equip":{"reliquary":{"level":21,"mainPropId":15001,"appendPropIdList":[501201],"purchasedAppendPropIdList":[501201]}}}';
  const unequipped='{"itemId":75544,"isMarked":false,"equip":{"equippedAvatarId":0,"reliquary":{"level":20,"mainPropId":15001,"appendPropIdList":[501201],"purchasedAppendPropIdList":[]}}}';
  const older='{"itemId":75544,"equippedAvatarId":"unknown","equip":{"reliquary":{"level":19,"mainPropId":15001,"appendPropIdList":[501201],"purchasedAppendPropIdList":{"future":true}}}}';
  const imported=Codec.parse(uiif([equipped,unequipped,older]));
  const filter=new BackpackFilter(); filter.category=Category.Reliquary;
  const choices=code=>[FilterKind.Mark,FilterKind.Equipped,FilterKind.Purchased].map(kind=>new BackpackFilterChoice(kind,code,''));
  filter.choices=choices(1);
  assert.deepEqual(clone(Catalog.filter(imported.items,filter).map(item=>item.level)),[21]);
  filter.choices=choices(0);
  assert.deepEqual(clone(Catalog.filter(imported.items,filter).map(item=>item.level)),[20]);
  filter.choices=choices(2);
  assert.deepEqual(clone(Catalog.filter(imported.items,filter).map(item=>item.level)),[19]);
  assert.ok(Codec.export(imported.documentJson,imported.items).includes(older));
  filter.choices=[new BackpackFilterChoice(FilterKind.Mark,0,''),new BackpackFilterChoice(FilterKind.Mark,1,'')];
  assert.deepEqual(clone(Catalog.filter(imported.items,filter).map(item=>item.level)),[21,20]);
  filter.choices.push(new BackpackFilterChoice(FilterKind.Purchased,0,''));
  assert.deepEqual(clone(Catalog.filter(imported.items,filter).map(item=>item.level)),[20]);
});

test('multicolumn sorting uses rule order and keeps unknown status last in either direction',()=>{
  const rows=Codec.parse(uiif([weapon,weapon,weapon])).items;
  rows[0].level=20; rows[0].isLocked=true;
  rows[1].level=40; rows[1].isLocked=true;
  rows[2].level=90;
  const filter=new BackpackFilter(); filter.category=Category.Weapon;
  filter.sortRules=[new BackpackSortRule('lock',false),new BackpackSortRule('level',true)];
  assert.deepEqual(clone(Catalog.filter(rows,filter).map(item=>item.level)),[40,20,90]);
  filter.sortRules=[new BackpackSortRule('level',true),new BackpackSortRule('lock',true)];
  assert.deepEqual(clone(Catalog.filter(rows,filter).map(item=>item.level)),[90,40,20]);
});

test('database migration and local archive creation enforce explicit UID/name; selected archive is persisted',async()=>{
  await helper.init({});assert.equal(store.version,12);
  await assert.rejects(Repo.createArchive('empty',''));await assert.rejects(Repo.createArchive('','100000001'));
  first=await Repo.createArchive('主号十月','100000001');second=await Repo.createArchive('另一档','700000002');
  let archives=await Repo.getArchives();assert.equal(archives.filter(archive=>archive.isSelected).length,1);assert.equal(archives[1].isSelected,true);
  await Repo.selectArchive(first);archives=await Repo.getArchives();assert.equal(archives[0].isSelected,true);
  const before=clone(archives);await assert.rejects(Repo.selectArchive(99999));assert.deepEqual(clone(await Repo.getArchives()),before);
});

test('import validates before delete and atomically replaces selected UID only',async()=>{
  const firstImport=await Service.prepareImport(uiif([weapon,weapon,relic,material,furniture]));
  await Service.importSnapshot(first,firstImport);await Service.importSnapshot(second,await Service.prepareImport(uiif([material.replace(':0',':99')])));
  assert.equal((await Repo.getItems(first)).length,5);assert.equal((await Repo.getItems(second))[0].count,99);
  const before=await Service.exportArchive(first), beforeWrites=writes;
  const wrong=await Service.prepareImport(uiif([material],'{"uiif_version":"v1.0","uid":"700000002"}'));
  await assert.rejects(Service.importSnapshot(first,wrong),/UID/);assert.equal(writes,beforeWrites);assert.equal(await Service.exportArchive(first),before);
  failTable='backpack_items';await assert.rejects(Service.importSnapshot(first,await Service.prepareImport(uiif([material]))),/storage failure/);failTable='';
  assert.equal(await Service.exportArchive(first),before);assert.equal((await Repo.getItems(second))[0].count,99);
  const loaded=await Service.getItems(first);assert.equal(loaded[0].name,'测试单手剑');assert.equal(loaded.find(item=>item.kind==='material').name,'大英雄的经验');
  assert.ok(loaded.find(item=>item.kind==='furniture').name.length>0);
});

test('the native UIIF path reviews counts only, preserves raw extensions and accepts duplicate equipment with distinct identity',async()=>{
  const id=await Repo.createArchive('原始档案','100000003');
  try{
    const view=new ViewModel();await view.load(id);const before=await Service.exportArchive(id);
    const raw=weapon.replace('{"itemId"', '{"guid":18446744073709551615,"future":18446744073709551614,"itemId"');
    const text=uiif([raw,weapon,material,relic,furniture],'{"uiif_version":"v1.0","export_app":"Source\\nApp","uid":"100000003"}');
    const review=decision=>view.reviewFile(view.currentArchive(),text,decision,()=>true);
    const opens=native.imports;
    assert.equal(await review(async summary=>{
      assert.equal(summary.source,'Source App');assert.equal(summary.uid,'100000003');
      assert.deepEqual([summary.total,summary.weaponCount,summary.reliquaryCount,summary.materialCount,summary.furnitureCount],[5,2,1,1,1]);
      assert.equal('rows' in summary,false);assert.equal('documentJson' in summary,false);
      return false;
    }),undefined);
    assert.equal(native.imports,opens+1);assert.equal(await Service.exportArchive(id),before);
    assert.equal(await review(async summary=>{summary.total=50000;summary.uid='700000001';return true;}),5);
    assert.equal(native.imports,opens+2);assert.equal(view.importJob,undefined);assert.equal(view.allItems.length,5);
    const output=await Service.exportArchive(id);
    assert.ok(output.includes(raw));assert.deepEqual(Codec.parse(output).items.map(item=>item.rawJson).join(';'),[raw,weapon,material,relic,furniture].join(';'));
    assert.equal((await Repo.getItems(id))[0].instanceId,'guid:18446744073709551615');
    assert.equal((await Repo.getItems(id))[1].instanceId,'local:2');
    let called=false;
    await assert.rejects(view.reviewFile(view.currentArchive(),uiif([weapon],'{"uiif_version":"v1.0","uid":"700000001"}'),
      async()=>{called=true;return true;},()=>true),/UID/);
    assert.equal(called,false);
    assert.equal(await view.reviewFile(view.currentArchive(),uiif([]),async summary=>{assert.equal(summary.total,0);return false;},()=>true),undefined);
    assert.equal(await Service.exportArchive(id),output);
  }finally{await Repo.deleteArchive(id);await Repo.selectArchive(first);}
});
test('canceling a decoder, a late decision or a changed target never replaces the active backpack',async()=>{
  const id=await Repo.createArchive('取消测试','100000003');
  try{
    const view=new ViewModel();await view.load(id);const before=await Service.exportArchive(id),prior=writes;
    const attempt=async confirm=>view.reviewFile(view.currentArchive(),uiif([weapon]),confirm,()=>true);
    let release;
    native.gate=new Promise(done=>{release=done;});
    const old=attempt(async()=>{throw Error('unexpected stale decision');});
    view.invalidate();view.activate();assert.ok(native.cancels>0);
    await assert.rejects(attempt(async()=>true),/仍在处理/);
    native.gate=undefined;release();assert.equal(await old,undefined);
    assert.equal(await attempt(async()=>{view.invalidate();view.activate();return true;}),undefined);
    let active=true;
    assert.equal(await view.reviewFile(view.currentArchive(),uiif([weapon]),async()=>{active=false;return true;},()=>active),undefined);
    native.fail=true;await assert.rejects(attempt(async()=>true),/worker unavailable/);native.fail=false;
    assert.equal(writes,prior);
    await assert.rejects(attempt(async()=>{
      db.prepare('UPDATE backpack_archives SET updated_at=updated_at+1 WHERE id=?').run(id);return true;
    }),/已变更/);
    assert.equal(await Service.exportArchive(id),before);
    await view.load(id);assert.equal(await attempt(async()=>true),1);
  }finally{native.gate=undefined;native.fail=false;await Repo.deleteArchive(id);await Repo.selectArchive(first);}
});
test('worker row counts, exact syntax, duplicate keys and per-row identities are checked before the delete',async()=>{
  const id=await Repo.createArchive('校验测试','100000003');
  const check=()=>{};
  try{
    const view=new ViewModel();await view.load(id);
    const original=await Service.exportArchive(id),prior=writes;
    for(const fault of ['count','negative','type','mixed','corrupt','duplicate','bad-header']){
      const file=Codec.inspect(uiif([weapon,material]),check);
      if(fault==='count')file.rows.pop();
      if(fault==='negative')file.weaponCount=-1;
      if(fault==='type')file.rows[0]=furniture;
      if(fault==='mixed')file.rows[0]=weapon+','+material;
      if(fault==='corrupt')file.rows[0]='{';
      if(fault==='duplicate')file.rows[0]=material;
      if(fault==='bad-header')file.documentJson=uiif([relic]);
      native.output=file;
      await assert.rejects(view.reviewFile(view.currentArchive(),uiif([weapon]),async()=>true,()=>true));
      native.output=undefined;
    }
    const withDuplicate=weapon.replace('"111501":4','"111501":4,"0111501":3');
    assert.throws(()=>Codec.parse(uiif([withDuplicate])),/重复/);
    const tampered=Codec.parse(uiif([weapon]));tampered.items[0].rawJson+=','+material;
    assert.throws(()=>Codec.validateSnapshot('100000003',tampered.documentJson,tampered.items),/物品数/);
    assert.equal(writes,prior);assert.equal(await Service.exportArchive(id),original);
    let ticks=0;const long=uiif(Array.from({length:1150},()=>weapon));
    assert.throws(()=>Codec.inspect(long,()=>{if(++ticks===4)throw Error('decoder canceled');}),/decoder canceled/);
    const file=Codec.inspect(long,check);assert.equal(file.rows.length,1150);assert.equal('items' in file,false);
    ticks=0;await assert.rejects(Codec.storageRows(file,'100000003',()=>{if(++ticks===3)throw Error('staging canceled');},()=>Category.Unknown),/staging canceled/);
    const approved=await Codec.storageRows(file,'100000003',check,()=>Category.Unknown);
    assert.equal(approved.length,1150);assert.equal(approved.at(-1).instanceId,'local:1150');
    assert.equal('score' in approved[0],false);assert.equal('affixMap' in approved[0],false);
    assert.equal(writes,prior);
    assert.equal(await view.reviewFile(view.currentArchive(),long,async()=>true,()=>true),1150);
    assert.equal((await Repo.getItems(id)).length,1150);
  }finally{native.output=undefined;await Repo.deleteArchive(id);await Repo.selectArchive(first);}
});

test('snapshot reads and export retain mixed GUID and local insertion order beyond ten rows with one validation pass',async()=>{
  const archive=await Repo.createArchive('order','100000002');
  const rows=Array.from({length:23},(_,index)=>weapon.replace('"level":90','"level":'+(index+1)));
  rows[4]=rows[4].replace('{"itemId"','{"guid":"9223372036854775808","itemId"');
  rows[7]=rows[7].replace('{"itemId"','{"guid":"121","itemId"');
  const parse=Codec.parseItem;
  try{
    await Service.importSnapshot(archive,await Service.prepareImport(uiif(rows)));
    const levels=Array.from({length:23},(_,i)=>i+1);
    assert.deepEqual(Array.from(await Repo.getItems(archive),item=>item.level),levels);
    let decoded=0;
    Codec.parseItem=(...args)=>{decoded++;return parse(...args);};
    const result=await Service.exportArchive(archive);assert.equal(decoded,rows.length);
    assert.deepEqual(JSON.parse(result).list.map(item=>item.equip.weapon.level),levels);
  }finally{Codec.parseItem=parse;await Repo.deleteArchive(archive);await Repo.selectArchive(first);}
});

test('50,000 stored rows are read once and decoded once each in a single export worker',async()=>{
  const id=await Repo.createArchive('大档导出','100000007');
  const parse=Codec.parseItem,query=store.querySql;
  const firstRow=weapon.replace('{"itemId"', '{"guid":18446744073709551615,"future":18446744073709551614,"itemId"');
  const info='{"uiif_version":"v1.0","export_timestamp":9223372036854775807,"extra":"胡桃🌸"}';
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif([firstRow,material],info)));
    db.prepare("WITH RECURSIVE nums(n) AS (VALUES (3) UNION ALL SELECT n+1 FROM nums WHERE n<50000) "+
      "INSERT INTO backpack_items(archive_id,instance_id,item_id,kind,category,raw_json) "+
      "SELECT ?,'local:'||n,11501,'weapon',0,? FROM nums").run(id,weapon);
    const before=writes,jobs=native.exports;
    let queries=0,reads=0,decoded=0,mainThread=0,yieldedAt=0;
    store.querySql=async(sql,args)=>{
      const rs=await query(sql,args);
      if(!sql.includes('FROM backpack_items'))return rs;
      queries++;
      const raw=rs.getColumnIndex('raw_json'),get=rs.getString;
      rs.getString=column=>{
        if(column===raw&&++reads===1)queueMicrotask(()=>{yieldedAt=reads;});
        return get(column);
      };
      return rs;
    };
    Codec.parseItem=(...args)=>{
      if(native.active?.run.name!=='encodeUiif')mainThread++;
      if(++decoded===1){
        assert.equal(opened,closed,'release the cursor before starting the worker');
        const [header,rows]=native.active.args;
        assert.equal(header,uiif([],info));
        assert.equal(rows.length,50000);
        assert.deepEqual(Object.keys(rows[0]).sort(),['category','instanceId','itemId','kind','rawJson']);
      }
      return parse(...args);
    };
    const text=await Service.exportArchive(id);
    assert.equal(queries,1);assert.equal(reads,50000);
    assert.ok(yieldedAt>0&&yieldedAt<=512,'the database read yields in bounded slices');
    assert.equal(decoded,50000);assert.equal(mainThread,0);assert.equal(native.exports,jobs+1);
    assert.ok(text===uiif([firstRow,material].concat(new Array(49998).fill(weapon)),info));
    assert.equal(opened,closed);assert.equal(writes,before);
    db.prepare("INSERT INTO backpack_items VALUES(?,'manual:1',11501,'weapon',0,?)").run(id,weapon);
    await assert.rejects(Service.exportArchive(id),/50000/);
    assert.equal(reads,50000);assert.equal(native.exports,jobs+1);assert.equal(opened,closed);
  }finally{Codec.parseItem=parse;store.querySql=query;await Repo.deleteArchive(id);await Repo.selectArchive(first);}
});

test('export refuses inconsistent identities, invalid standalone rows, duplicate keys, wrong UID and excess UTF-8 bytes',async()=>{
  const id=await Repo.createArchive('逐条检查','100000007');
  const limit=Codec.MAX_FILE_BYTES;
  try{
    const exact=weapon.replace('{"itemId"', '{"guid":18446744073709551615,"extra":"胡桃🌸","itemId"');
    const input=uiif([exact,weapon,material]);
    await Service.importSnapshot(id,await Service.prepareImport(input));
    const update=db.prepare("UPDATE backpack_items SET raw_json=?,item_id=?,kind=?,category=? WHERE archive_id=? AND instance_id='local:2'");
    const prior=writes;
    for(const [raw,itemId,kind,category,reason] of [
      [weapon,11502,'weapon',0,/身份/],[weapon,11501,'reliquary',1,/身份/],[weapon,11501,'weapon',9,/分类/],
      [weapon.replace('{"itemId"', '{"guid":99,"itemId"'),11501,'weapon',0,/身份/],
      [exact,11501,'weapon',0,/重复实例/],[material,104003,'material',2,/重复堆叠/],
      [weapon+','+weapon,11501,'weapon',0,/JSON/],
      [weapon.replace('{"itemId"', '{"x":{"a":1,"a":2},"itemId"'),11501,'weapon',0,/重复/],
      [weapon.replace('{"itemId"', '{"x":'+'['.repeat(62)+'0'+']'.repeat(62)+',"itemId"'),11501,'weapon',0,/64/],
    ]){
      update.run(raw,itemId,kind,category,id);
      await assert.rejects(Service.exportArchive(id),reason);
    }
    update.run(weapon,11501,'weapon',0,id);
    const header=db.prepare('UPDATE backpack_archives SET document_json=? WHERE id=?');
    header.run(uiif([weapon]),id);await assert.rejects(Service.exportArchive(id),/档案头/);
    header.run(uiif([],'{"uiif_version":"v1.0","uid":"100000008"}'),id);
    await assert.rejects(Service.exportArchive(id),/UID/);
    header.run(uiif([]),id);
    Codec.MAX_FILE_BYTES=Buffer.byteLength(input)-1;
    await assert.rejects(Service.exportArchive(id),/16 MiB/);
    Codec.MAX_FILE_BYTES++;
    assert.equal(await Service.exportArchive(id),input);
    assert.equal(opened,closed);assert.equal(writes,prior);
  }finally{Codec.MAX_FILE_BYTES=limit;await Repo.deleteArchive(id);await Repo.selectArchive(first);}
});

test('export closes interrupted cursors and rejects stale or failed workers before handing text to the page',async()=>{
  const id=await Repo.createArchive('导出取消','100000007');
  const query=store.querySql,execute=taskpool.execute;
  const view=new ViewModel();
  try{
    const text=uiif(new Array(520).fill(weapon));
    await Service.importSnapshot(id,await Service.prepareImport(text));await view.load(id);
    const before=writes,jobs=native.exports;
    const revise=()=>db.prepare('UPDATE backpack_archives SET updated_at=updated_at+1 WHERE id=?').run(id);
    let action='cancel';
    store.querySql=async(sql,args)=>{
      const rs=await query(sql,args);
      if(action==='short')rs.rowCount++;
      if(action==='cancel')queueMicrotask(()=>view.invalidate());
      if(action==='change')revise();
      return rs;
    };
    await assert.rejects(view.exportArchive(id),/取消/);assert.equal(view.exportJob,undefined);
    view.activate();action='short';await assert.rejects(view.exportArchive(id),/读取不完整/);
    action='change';await assert.rejects(view.exportArchive(id),/变更/);
    store.querySql=query;assert.equal(opened,closed);assert.equal(native.exports,jobs);
    await assert.rejects(view.exportArchive(id),/变更/);await view.load(id);
    native.fail=true;await assert.rejects(view.exportArchive(id),/worker unavailable/);native.fail=false;
    native.output={uid:'',text:'{}',total:0};await assert.rejects(view.exportArchive(id),/不完整/);native.output=undefined;
    const parse=Codec.parseItem;
    let decoded=0;
    try{
      Codec.parseItem=(...args)=>{
        if(++decoded===1)view.invalidate();
        return parse(...args);
      };
      await assert.rejects(view.exportArchive(id),/取消/);
      assert.ok(decoded>0&&decoded<=256,'a running export checks for cancellation between batches');
    }finally{Codec.parseItem=parse;view.activate();}
    const cancels=native.cancels;
    taskpool.execute=async task=>{
      const result=await execute(task);
      if(action==='detach'){view.invalidate();view.activate();}
      if(action==='replace')revise();
      return result;
    };
    action='detach';await assert.rejects(view.exportArchive(id),/取消/);assert.equal(native.cancels,cancels+1);
    action='replace';await assert.rejects(view.exportArchive(id),/变更/);assert.equal(view.exportJob,undefined);
    taskpool.execute=execute;await view.load(id);
    assert.equal(await view.exportArchive(id),text);
    assert.equal(opened,closed);assert.equal(writes,before);
  }finally{
    native.fail=false;native.output=undefined;store.querySql=query;taskpool.execute=execute;
    await Repo.deleteArchive(id);await Repo.selectArchive(first);
  }
});

test('manual creation keeps independent equipment IDs and preserves derived category',async()=>{
  const input=new BackpackManualInput();input.kind='weapon';input.itemId='11501';input.level='1';input.promoteLevel='0';
  await Service.addManual(first,input);await Service.addManual(first,input);
  const rows=await Repo.getItems(first);assert.equal(rows.filter(item=>item.itemId===11501).length,4);
  assert.equal(new Set(rows.map(item=>item.instanceId)).size,rows.length);
  const materialInput=new BackpackManualInput();materialInput.itemId='104002';materialInput.count='10';
  await Service.addManual(first,materialInput);assert.equal((await Repo.getItems(first)).find(item=>item.itemId===104002).category,Category.UpgradeItem);
  await assert.rejects(Service.addManual(first,materialInput),/重复/);
});

test('prepared import refuses archive-ID reuse or intervening snapshot replacement before any write',async()=>{
  const view=new ViewModel();await view.load(first);
  const prepared=await view.prepare(uiif([material]));
  const before=await Service.exportArchive(first), beforeWrites=writes;
  const owner=await Repo.getArchive(first);
  db.prepare('UPDATE backpack_archives SET uid=? WHERE id=?').run('800000003',first);
  await assert.rejects(Service.importSnapshot(first,prepared),/目标档案已更改/);assert.equal(writes,beforeWrites);
  db.prepare('UPDATE backpack_archives SET uid=?,updated_at=? WHERE id=?').run(owner.uid,owner.updatedAt+1,first);
  await assert.rejects(Service.importSnapshot(first,prepared),/目标档案已更改/);assert.equal(writes,beforeWrites);
  db.prepare('UPDATE backpack_archives SET updated_at=? WHERE id=?').run(owner.updatedAt,first);
  assert.equal(await Service.exportArchive(first),before);
});

test('material snapshot merge/replace is project-scoped, equipment/furniture excluded, zero known and failures roll back',async()=>{
  db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(1,'养成一',1),(2,'养成二',1)");
  db.exec('INSERT INTO cultivate_inventory(project_id,item_id,count) VALUES(1,99,10),(1,104003,500),(2,99,20)');
  assert.equal(await Service.syncMaterials(first,1,false),2);
  const rows=()=>clone(db.prepare('SELECT * FROM cultivate_inventory ORDER BY project_id,item_id').all());
  assert.deepEqual(rows(),[{project_id:1,item_id:99,count:10},{project_id:1,item_id:104002,count:10},{project_id:1,item_id:104003,count:0},{project_id:2,item_id:99,count:20}]);
  const before=rows();failTable='cultivate_inventory';await assert.rejects(Service.syncMaterials(second,1,true),/storage failure/);failTable='';assert.deepEqual(rows(),before);
  await assert.rejects(Service.syncMaterials(first,999,false),/项目/);assert.deepEqual(rows(),before);
  await Service.syncMaterials(second,1,true);assert.deepEqual(rows(),[{project_id:1,item_id:104003,count:99},{project_id:2,item_id:99,count:20}]);
});

test('7.2 cultivation materials survive backpack review and replacement even when a bag label is unavailable', async () => {
  const id = await Service.createArchive('至冬材料', '100000003');
  db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(32,'至冬计划',32)");
  db.exec('INSERT INTO cultivate_inventory(project_id,item_id,count) VALUES(32,104003,7),(32,104371,3)');
  try {
    const counts = [[101273, 5], [104371, 9], [112160, 2], [113093, 6], [114096, 4]];
    const materials = counts.concat([[112001, 2], [104372, 0]])
      .map(([itemId, count]) => JSON.stringify({ itemId, material: { count } }));
    await Service.importSnapshot(id, await Service.prepareImport(uiif(materials)));
    const archive = await Repo.getArchive(id);
    const project = (await Service.getProjects()).find(row => row.id === 32);
    const readCounts = () => db.prepare('SELECT item_id,count FROM cultivate_inventory WHERE project_id=32 ORDER BY item_id')
      .all().map(row => [row.item_id, row.count]);
    const sync = (replace, confirm) => Service.syncReviewed(archive, project, replace, confirm, () => true);
    assert.equal(await sync(true, async summary => {
      assert.deepEqual([summary.added, summary.changed, summary.kept, summary.zero], [4, 1, 1, 0]);
      return false;
    }), undefined);
    assert.deepEqual(readCounts(), [[104003, 7], [104371, 3]]);
    assert.equal(await sync(false, async summary => {
      assert.equal(summary.zero, 1);
      return true;
    }), 6);
    assert.deepEqual(readCounts(), [[101273, 5], [104003, 7], [104371, 9], [104372, 0], [112160, 2], [113093, 6], [114096, 4]]);
    assert.equal(await sync(true, async summary => {
      assert.deepEqual([summary.unchanged, summary.kept], [5, 2]);
      return true;
    }), 5);
    assert.deepEqual(readCounts(), counts);
  } finally {
    db.exec('DELETE FROM cultivate_inventory WHERE project_id=32; DELETE FROM cultivate_projects WHERE id=32');
    await Repo.deleteArchive(id);
    await Repo.selectArchive(first);
  }
});

test('reviewed backpack merge touches only listed materials, checks changes and keeps zero quantities distinct',async()=>{
  const id=await Service.createArchive('计数档案','100000003');
  db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(31,'独立项目',31)");
  db.exec('INSERT INTO cultivate_inventory(project_id,item_id,count) VALUES(31,99,10),(31,104002,7)');
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif([weapon,relic,furniture,material,
      '{"itemId":104002,"material":{"count":10}}'])));
    const archive=await Repo.getArchive(id),project=(await Service.getProjects()).find(p=>p.id===31);
    const preview=(replace,confirm,current=()=>true)=>Service.syncReviewed(archive,project,replace,confirm,current);
    const get=()=>clone(db.prepare('SELECT rowid,item_id,count FROM cultivate_inventory WHERE project_id=31 ORDER BY item_id').all());
    const before=get();let seen;
    assert.equal(await preview(false,async summary=>{seen=summary;return false;}),undefined);
    assert.deepEqual([seen.added,seen.changed,seen.unchanged,seen.kept,seen.zero],[1,1,0,1,1]);
    assert.deepEqual(get(),before);
    let active=true;
    assert.equal(await preview(true,async summary=>{
      assert.deepEqual([summary.added,summary.changed,summary.kept,summary.zero],[0,1,1,0]);
      active=false;return true;
    },()=>active),undefined);
    assert.deepEqual(get(),before);
    await assert.rejects(preview(false,async()=>{
      db.exec('UPDATE cultivate_inventory SET count=93 WHERE project_id=31 AND item_id=104002');return true;
    }),/库存已更改/);
    assert.equal(get()[1].count,93);
    db.exec("CREATE TRIGGER pin_unrelated BEFORE DELETE ON cultivate_inventory WHEN OLD.project_id=31 AND OLD.item_id=99 BEGIN SELECT RAISE(ABORT,'unrelated row was deleted'); END;");
    assert.equal(await preview(false,async()=>{
      db.exec('UPDATE cultivate_inventory SET count=99 WHERE project_id=31 AND item_id=99');return true;
    }),2);
    assert.deepEqual(get().map(r=>r.count),[99,10,0]);assert.equal(get()[0].rowid,before[0].rowid);
    db.exec('DROP TRIGGER pin_unrelated');
    await assert.rejects(preview(true,async()=>{
      db.exec('INSERT INTO cultivate_inventory VALUES(31,100,2)');return true;
    }),/库存已更改/);
    assert.deepEqual(get().map(r=>r.count),[99,2,10,0]);
    assert.equal(await preview(true,async summary=>{assert.equal(summary.kept,3);return true;}),1);
    assert.deepEqual(get().map(r=>[r.item_id,r.count]),[[104002,10]]);
    await assert.rejects(preview(false,async()=>{
      db.prepare('UPDATE backpack_archives SET updated_at=updated_at+1 WHERE id=?').run(id);return true;
    }),/档案已变更/);
    assert.deepEqual(get().map(r=>[r.item_id,r.count]),[[104002,10]]);
  }finally{
    db.exec('DROP TRIGGER IF EXISTS pin_unrelated; DELETE FROM cultivate_inventory WHERE project_id=31; DELETE FROM cultivate_projects WHERE id=31');
    await Repo.deleteArchive(id);await Repo.selectArchive(first);
  }
});
test('partial backpack deletion never mixes old and new snapshots or leaves orphaned items',async()=>{
  const id=await Service.createArchive('防回归','100000003');
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif([weapon,relic,material])));
    const before=await Service.exportArchive(id),archive=await Repo.getArchive(id);
    db.exec("CREATE TRIGGER hold_one BEFORE DELETE ON backpack_items WHEN OLD.archive_id="+id+" AND OLD.kind='reliquary' BEGIN SELECT RAISE(IGNORE); END;");
    await assert.rejects(Service.importSnapshot(id,await Service.prepareImport(uiif([furniture]))),/未完整删除/);
    await assert.rejects(Repo.deleteArchive(id),/未完整删除/);
    assert.equal(await Service.exportArchive(id),before);assert.equal((await Repo.getArchive(id)).updatedAt,archive.updatedAt);
  }finally{db.exec('DROP TRIGGER IF EXISTS hold_one');await Repo.deleteArchive(id);await Repo.selectArchive(first);}
});
test('count editing preserves unknown exact numbers, classification persists, and deleting one instance keeps its twin',async()=>{
  const raw='{"itemId":104003,"material":{"count":1,"future":18446744073709551615},"extension":"retain"}';
  const changed=Codec.changeCount(Codec.parse(uiif([raw])).items[0],'0');
  assert.ok(changed.rawJson.includes('18446744073709551615'));assert.ok(changed.rawJson.includes('"extension":"retain"'));assert.equal(changed.count,0);
  const rows=await Repo.getItems(first), materialItem=rows.find(item=>item.itemId===104002), firstWeapon=rows.find(item=>item.kind==='weapon');
  const before=await Service.exportArchive(first);
  await assert.rejects(Service.updateCount(first,materialItem.instanceId,'-1'));assert.equal(await Service.exportArchive(first),before);
  await assert.rejects(Service.updateCount(first,firstWeapon.instanceId,'10'));assert.equal(await Service.exportArchive(first),before);
  failTable='backpack_items';await assert.rejects(Service.updateCount(first,materialItem.instanceId,'20'),/storage failure/);failTable='';assert.equal(await Service.exportArchive(first),before);
  await Service.updateCount(first,materialItem.instanceId,'20');assert.equal((await Repo.getItems(first)).find(item=>item.instanceId===materialItem.instanceId).count,20);
  await Service.categorize(first,materialItem.instanceId,Category.PreciousItem);assert.equal((await Service.getItems(first)).find(item=>item.instanceId===materialItem.instanceId).category,Category.PreciousItem);
  await assert.rejects(Service.categorize(first,materialItem.instanceId,Category.Weapon));
  const count=rows.filter(item=>item.itemId===11501).length;
  await Service.removeItem(first,firstWeapon.instanceId);assert.equal((await Repo.getItems(first)).filter(item=>item.itemId===11501).length,count-1);
  await assert.rejects(Service.removeItem(first,firstWeapon.instanceId),/已被删除/);
});

test('reviewed material sync and deletion reject re-used source and target IDs before changing either snapshot',async()=>{
  const view=new ViewModel();await view.load(first);
  const source=view.currentArchive(),target=view.projects.find(p=>p.id===1);
  assert.ok(target);const items=await Service.exportArchive(first);
  const inventory=()=>clone(db.prepare('SELECT * FROM cultivate_inventory ORDER BY project_id,item_id').all());
  const before=inventory();
  db.prepare('UPDATE backpack_archives SET updated_at=updated_at+1 WHERE id=?').run(first);
  await assert.rejects(view.syncMaterials(source,target,true,async()=>true,()=>true),/档案已变更/);
  await assert.rejects(view.remove(source),/档案已变更/);
  const input=new BackpackManualInput();input.kind='material';input.itemId='104001';input.count='2';
  await assert.rejects(view.addManual(input),/档案已变更/);
  assert.deepEqual(inventory(),before);assert.equal(await Service.exportArchive(first),items);
  db.prepare('UPDATE backpack_archives SET updated_at=? WHERE id=?').run(source.updatedAt,first);
  db.prepare('UPDATE cultivate_projects SET created_at=created_at+1 WHERE id=1').run();
  await assert.rejects(Service.syncMaterials(first,1,true,source,target),/项目已变更/);
  assert.deepEqual(inventory(),before);
  db.prepare('UPDATE cultivate_projects SET created_at=? WHERE id=1').run(target.createdAt);
  view.invalidate();
  await assert.rejects(view.syncMaterials(source,target,true,async()=>true,()=>true),/档案已改变/);
  await assert.rejects(view.remove(source),/档案已改变/);
});

test('leaving and remounting a backpack page invalidates the old confirmation and keeps newer busy state',async()=>{
  const source=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8').replaceAll('\r\n','\n');
  const methods=['current','available','projectReady','confirm','syncMaterials'].map(name=>{
    const start=source.search(new RegExp('^  private (?:async )?'+name+'\\(','m'));assert.ok(start>=0);
    const block=source.slice(start);
    const end=block.indexOf('\n');
    return block.slice(0,block.slice(0,end).endsWith('}')?end:block.indexOf('\n  }')+4);
  });
  const review=fs.readFileSync(path.join(root,'components/InventoryReviewDialog.ets'),'utf8');
  const output=ts.transpileModule(review.slice(review.indexOf('export class InventoryReviewDialog'))+'\nexport class Page {\n'+methods.join('\n')+'\n}',
    {reportDiagnostics:true,compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS}});
  assert.equal(output.diagnostics.length,0);
  const globals={exports:{},UiSurface:{dialogMaterial(){}},$r:id=>({id})};vm.runInNewContext(output.outputText,globals);
  const decisions=[],syncs=[];
  const page=Object.assign(new globals.exports.Page(),{attached:true,attachment:1,busy:false,showSheet:true,sheetMode:'sync',projectIndex:0,replaceMaterials:false,
    routeVisible:true,foreground:true,projectRevision:1,projectsPending:false,
    vm:{projects:[{id:1,name:'test'}],currentArchive:()=>({id:2,name:'reviewed',uid:'100000001'}),
      syncMaterials:async(...args)=>{
        const summary={origin:'test',project:'reviewed',added:1,changed:0,unchanged:0,zero:0,kept:2};
        if(!await args[3](summary)||!args[4]())return undefined;
        syncs.push(args);return 1;
      }},toast(){},
    getUIContext:()=>({getHostContext:()=>({resourceManager:{getStringSync:id=>id}}),
      getPromptAction:()=>({showDialog:opts=>{assert.match(opts.message,/stock_bag_kept · 2/);
        assert.equal(opts.buttons[1].text.id,'app.string.stock_merge');return new Promise(resolve=>decisions.push(resolve));}})})});
  const late=page.syncMaterials();page.attachment++;page.busy=false;const next=page.syncMaterials();
  decisions[0]({index:1});await late;assert.equal(page.busy,true);assert.equal(syncs.length,0);
  page.replaceMaterials=true;decisions[1]({index:1});await next;assert.equal(page.busy,false);
  assert.equal(syncs.length,1);assert.equal(syncs[0][2],false,'use the mode the user reviewed');
});

test('reload without a login retains archive, details and filters; deleted archive cannot receive an import',async()=>{
  const view=new ViewModel();await view.load();assert.equal(view.currentId,first);assert.ok(view.items.length>0);
  view.filter.keyword='11501';view.applyFilter();assert.equal(view.items.length,3);
  const raw=await Service.exportArchive(second);await Repo.deleteArchive(second);
  await assert.rejects(Service.importSnapshot(second,Codec.parse(raw)),/删除/);assert.ok((await Repo.getItems(first)).length>0);
  assert.equal(db.prepare('SELECT COUNT(*) n FROM backpack_items WHERE archive_id=?').get(second).n,0);
  assert.equal(opened,closed,'all native result sets must close');
});

test('detached and superseded viewmodel reads never overwrite newer selection',async()=>{
  const original=Service.getItems;let release;
  Service.getItems=()=>new Promise(resolve=>{release=resolve;});
  const view=new ViewModel();const pending=view.load(first);while(!release)await new Promise(resolve=>setImmediate(resolve));
  view.invalidate();release([new BackpackItem()]);await pending;assert.equal(view.items.length,0);assert.equal(view.currentId,0);
  Service.getItems=original;
  const page=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8');
  for(const marker of ['LazyForEach(this.source','this.contentWidthChanged(Number(area.width))','this.vm.reviewFile(archive, text','JsonDocument.read(paths[0], UIIFService.MAX_FILE_BYTES','JsonDocument.prepare(text, UIIFService.MAX_FILE_BYTES','document.write(paths[0]','this.vm.invalidate()'])assert.ok(page.includes(marker),marker);
  assert.match(page,/\.bindSheet\([\s\S]*systemMaterial: UiSurface\.dialogMaterial\(this\.surfaceMode, this\.surfaceLevel\)/);
  assert.equal(/isLoggedIn|UserService|Yae|http\.request/.test(page),false);
});

test('locale changes during archive selection retry the chosen archive only and publish once', async () => {
  const original = Service.getItems, entered = Promise.withResolvers(), pending = Promise.withResolvers();
  const selected = await Service.createArchive('language switch', '100000001');
  const calls = [];
  try {
    const view = new ViewModel();
    await view.load(first);
    const before = view.allItems;
    const make = name => Object.assign(new BackpackItem(), {
      name, archiveId: selected, kind: 'weapon', itemId: 11501, category: Category.Weapon, instanceId: 'local:1',
    });
    Service.getItems = async id => {
      calls.push(id);
      if (calls.length === 1) { entered.resolve(); return pending.promise; }
      return [make('Translated')];
    };
    const loading = view.load(selected);
    await entered.promise;
    assert.equal(await view.refreshDisplay(), false);
    assert.equal(await view.refreshDisplay(), false);
    assert.deepEqual(calls, [selected]);
    assert.equal(view.allItems, before);
    assert.equal(view.currentId, first);
    const previousRevision = view.displayRevision;
    pending.resolve([make('Old label')]);
    await loading;
    assert.equal(view.currentId, selected);
    assert.deepEqual(calls, [selected, selected]);
    assert.equal(view.displayRevision, previousRevision + 1);
    assert.equal(view.items[0].name, 'Translated');
    assert.equal(view.loading, false);
  } finally {
    Service.getItems = original;
    await Repo.deleteArchive(selected);
  }
});

test('pinned item metadata supplies weapon type, artifact set and slot, and recipe output quality',async()=>{
  const archive=await Service.createArchive('过滤元数据','100000001');
  await Service.importSnapshot(archive,await Service.prepareImport(uiif([weapon,relic,'{"itemId":108011,"material":{"count":2}}'])));
  const rows=await Service.getItems(archive);
  const loadedWeapon=rows.find(item=>item.kind==='weapon'); assert.equal(loadedWeapon.weaponType,1);
  const loadedRelic=rows.find(item=>item.kind==='reliquary'); assert.ok(loadedRelic.setId>0); assert.ok(loadedRelic.equipType>0);
  assert.equal(loadedRelic.relicOrder,58);
  assert.ok(loadedRelic.setName.length>0);
  const food=rows.find(item=>item.category===Category.Food); assert.equal(food.foodType,1); assert.equal(food.foodQuality,0);
  const filter=new BackpackFilter(); filter.category=Category.Food;
  filter.choices=[new BackpackFilterChoice(FilterKind.FoodType,1,''),new BackpackFilterChoice(FilterKind.FoodQuality,0,'')];
  assert.deepEqual(clone(Catalog.filter(rows,filter).map(item=>item.itemId)),[108011]);
  await Repo.deleteArchive(archive);
});

test('same-slot equipment replacements invalidate row bindings and search text, but refiltering preserves both',async()=>{
  const archive=await Service.createArchive('装备替换','100000001');
  try{
    await Service.importSnapshot(archive,await Service.prepareImport(uiif([weapon,relic,relic])));
    const model=new ViewModel();await model.load(archive);
    const item=model.allItems.find(row=>row.kind==='weapon'),key=model.itemKey(item);
    assert.equal(model.setChoices.length,1);
    const choices=model.setChoices;
    model.filter.keyword='11501';model.applyFilter();
    assert.equal(model.items.length,1);assert.equal(model.itemKey(model.items[0]),key);
    const indexed=model.searchIndex.get(item);assert.ok(indexed.includes('11501'));
    model.filter.names=['不存在'];model.applyFilter();
    assert.equal(model.searchIndex.get(item),indexed);assert.equal(model.setChoices,choices);
    const locked=weapon.replace('"equip":','"isLocked":true,"equip":');
    await model.importSnapshot(archive,await model.prepare(uiif([locked])));
    assert.equal(model.items[0].instanceId,item.instanceId);assert.equal(model.items[0].isLocked,true);
    assert.notEqual(model.itemKey(model.items[0]),key);assert.equal(model.setChoices.length,0);
    assert.equal(model.searchIndex.has(item),false);assert.equal(model.searchIndex.size,1);
    model.invalidate();assert.equal(model.searchIndex.size,0);
  }finally{await Repo.deleteArchive(archive);}
});

test('relic main stats use raw rank and level, preserve fallback IDs and match localized slot and set text',async()=>{
  const D=load('service/BackpackDetailService').BackpackDetailService;
  const make=(rarity,level,mainPropId)=>Object.assign(new BackpackItem(),{kind:'reliquary',rarity,level,mainPropId});
  const items=[make(5,21,15001),make(5,1,15001),make(4,1,15001),make(5,21,13007),
    make(5,21,15002),make(5,99,15001),make(5,21,999999),make(5,21,15001)];
  await D.fillMainStats(items,'zh-Hans');
  assert.deepEqual(items.map(i=>i.mainStat),['生命值 4780','生命值 717','生命值 645','暴击率 31.1%',
    '生命值 46.6%','生命值','','生命值 4780']);
  assert.match(Catalog.detail(items[6]),/主词条 #999999/);
  assert.match(Catalog.detail(items[0]),/\+20 · 生命值 4780/);
  await D.fillMainStats(items,'en-US');assert.equal(items[0].mainStat,'HP 4780');
  const archive=await Service.createArchive('物品说明','100000001');
  const original=Service.describe;
  try{
    await Service.importSnapshot(archive,await Service.prepareImport(uiif([weapon,relic,material])));
    const before=await Service.exportArchive(archive);
    const view=new ViewModel();await view.load(archive);
    const get=kind=>view.allItems.find(i=>i.kind===kind);
    assert.equal(get('reliquary').mainStat,'生命值 4780');
    await view.inspect(get('reliquary'));
    assert.equal(view.details.type,'生之花');assert.match(view.details.description,/斗士/);
    assert.deepEqual(Array.from(view.details.setEffects,label=>label.slice(0,5)),['2件套效果','4件套效果']);
    assert.match(view.details.setEffects[0],/18%/);
    await view.inspect(get('weapon'));assert.equal(view.details.type,'单手剑');assert.equal(view.details.description,'剑的故事');
    assert.equal(rawReads.some(s=>s.startsWith('backpack/materials/')),false,'no material description file on list load');
    await view.inspect(get('material'));assert.equal(view.details.type,'角色经验素材');assert.match(view.details.description,/20000/);
    await view.inspect(get('material'));assert.equal(rawReads.filter(s=>s.startsWith('backpack/materials/')).length,1);
    displayLocale='en-US';await view.refreshDisplay();await view.inspect(get('reliquary'));
    assert.equal(view.details.type,'Flower of Life');assert.match(view.details.setEffects[0],/2-Piece/);
    await view.inspect(get('material'));assert.match(view.details.description,/EXP/);
    assert.equal(rawReads.filter(s=>s.startsWith('backpack/materials/')).length,2);
    const late=Promise.withResolvers();Service.describe=()=>late.promise;
    const old=view.inspect(get('reliquary'));Service.describe=original;await view.inspect(get('weapon'));
    late.resolve({description:'stale description'});await old;assert.equal(view.details.type,'Sword');
    const pending=Promise.withResolvers();Service.describe=()=>pending.promise;
    const after=view.inspect(get('weapon'));view.invalidate();pending.resolve({description:'detached'});await after;
    assert.equal(view.details.description,'');
    assert.equal(await Service.exportArchive(archive),before);
  }finally{displayLocale='zh-Hans';Service.describe=original;detailCatalogs.clear();await Repo.deleteArchive(archive);}
});

test('the accepted display generation scores each artifact exactly once',async()=>{
  const archive=await Service.createArchive('单次评分','100000001');
  const {BackpackScoring}=load('model/BackpackScore');
  const calculate=BackpackScoring.calculate;
  let calls=0;
  try{
    await Service.importSnapshot(archive,await Service.prepareImport(uiif([relic,relic,material])));
    BackpackScoring.calculate=(...args)=>{calls++;return calculate(...args);};
    const model=new ViewModel();await model.load(archive);
    assert.equal(model.allItems.length,3);
    assert.equal(calls,2);
    model.applyFilter();assert.equal(calls,2);
    await model.refreshDisplay();assert.equal(calls,4);
  }finally{BackpackScoring.calculate=calculate;await Repo.deleteArchive(archive);}
});

test('same-millisecond archive writes invalidate prepared imports and deleting the selection persists a fallback',async()=>{
  frozenTime=1800000000000;
  const archive=await Service.createArchive('固定时钟','100000001');
  try {
    const initial=await Repo.getArchive(archive);
    const model=new ViewModel(); await model.load(archive);
    const prepared=await model.prepare(uiif([weapon]));
    const manual=new BackpackManualInput(); manual.itemId='104003'; manual.count='10';
    await Service.addManual(archive,manual);
    assert.equal((await Repo.getArchive(archive)).updatedAt,initial.updatedAt+1);
    await assert.rejects(model.importSnapshot(archive,prepared),/目标档案已更改/);
    const snapshot=await Service.exportArchive(archive);
    assert.equal(Codec.parse(snapshot).items[0].count,10);
  } finally { frozenTime=undefined; await Repo.deleteArchive(archive); }
  assert.equal((await Repo.getArchives()).find(row=>row.isSelected).id,first);
});

test('stale item detail cannot edit, categorize or remove a replacement with the same local instance ID',async()=>{
  const archive=await Service.createArchive('物品详情归属','100000001');
  try {
    await Service.importSnapshot(archive,await Service.prepareImport(uiif(['{"itemId":104003,"material":{"count":5}}'])));
    const view=new ViewModel(); await view.load(archive);
    const stale=view.allItems[0];
    await Service.importSnapshot(archive,await Service.prepareImport(uiif(['{"itemId":104002,"material":{"count":8}}'])));
    const replaced=(await Repo.getItems(archive))[0];
    assert.equal(replaced.instanceId,stale.instanceId);
    assert.notEqual(replaced.rawJson,stale.rawJson);
    const before=await Service.exportArchive(archive);
    const beforeWrites=writes;
    await assert.rejects(view.updateCount(stale,'99'),/已被删除或替换/);
    await assert.rejects(view.categorize(stale,Category.PreciousItem),/已被删除或替换/);
    await assert.rejects(view.removeItem(stale),/已被删除或替换/);
    assert.equal(await Service.exportArchive(archive),before);
    assert.equal(writes,beforeWrites);
    await view.load(first);
    await assert.rejects(view.updateCount(replaced,'12'),/档案已改变/);
    await view.load(archive);
    await view.updateCount(view.allItems[0],'12');
    assert.equal((await Repo.getItems(archive))[0].count,12);
  } finally { await Repo.deleteArchive(archive); }
});

test('a 50,000-item archive edits one row and its version without decoding or rewriting the other instances',async()=>{
  const id=await Service.createArchive('大档案','100000001');
  const parse=Codec.parseItem;let parsed=0;
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif([material])));
    db.prepare("WITH RECURSIVE nums(n) AS (VALUES (2) UNION ALL SELECT n+1 FROM nums WHERE n<50000) "+
      "INSERT INTO backpack_items(archive_id,instance_id,item_id,kind,category,raw_json) "+
      "SELECT ?,'local:'||n,11501,'weapon',0,? FROM nums").run(id,weapon);
    const last=()=>db.prepare("SELECT rowid,raw_json FROM backpack_items WHERE archive_id=? AND instance_id='local:50000'").get(id);
    const baseline=last(),expected=await Repo.getArchive(id);
    const manual=new BackpackManualInput();manual.itemId='104002';manual.count='8';
    await assert.rejects(Service.addManual(id,manual),/50000/);
    const baseWrites=writes;
    Codec.parseItem=(...args)=>{parsed++;return parse(...args);};
    await Service.updateCount(id,'local:1','4294967295',material,expected);
    assert.equal(writes-baseWrites,2);assert.ok(parsed<6,'decoded '+parsed+' items');
    assert.deepEqual(last(),baseline);
    const saved=await Repo.getArchive(id);assert.ok(saved.updatedAt>expected.updatedAt);
    const row=()=>db.prepare("SELECT raw_json,category FROM backpack_items WHERE archive_id=? AND instance_id='local:1'").get(id);
    const current=row();assert.equal(JSON.parse(current.raw_json).material.count,4294967295);
    await assert.rejects(Service.categorize(id,'local:1',Category.PreciousItem,current.raw_json,expected),/变更/);
    await assert.rejects(Service.categorize(id,'local:1',undefined));await assert.rejects(Service.updateCount(id,'local:1',undefined));
    assert.equal(writes-baseWrites,2);
    failTable='backpack_archives';
    await assert.rejects(Service.removeItem(id,'local:1',current.raw_json,saved),/injected/);
    await assert.rejects(Service.updateCount(id,'local:1','0',current.raw_json,saved),/injected/);
    failTable='';assert.deepEqual(row(),current);assert.equal((await Repo.getArchive(id)).updatedAt,saved.updatedAt);
    parsed=0;
    const quantities=Repo.previewMaterials(saved,false);
    assert.equal(quantities.get(104003),4294967295);assert.equal(parsed,1,'only the material was decoded in a 50000-item bag');
    await Service.removeItem(id,'local:2');
    await Service.addManual(id,manual);
    assert.deepEqual(last(),baseline);assert.equal(db.prepare('SELECT COUNT(*) n FROM backpack_items WHERE archive_id=?').get(id).n,50000);
    assert.ok(parsed<24);assert.equal(opened,closed);
  }finally{failTable='';Codec.parseItem=parse;await Repo.deleteArchive(id);}
});

test('the UTF-8 byte budget accounts for header, commas and multibyte extensions before changing quantity',async()=>{
  const id=await Service.createArchive('容量检查','100000001');
  const old=Codec.MAX_FILE_BYTES;
  try{
    const extension=weapon.replace('"itemId"', '"extension":"胡桃🌸","itemId"');
    const json=uiif([extension,material]);
    await Service.importSnapshot(id,await Service.prepareImport(json));
    const before=await Service.exportArchive(id),size=Buffer.byteLength(before);
    assert.equal(Codec.byteLength(before),size);
    Codec.MAX_FILE_BYTES=size;
    const oldWrites=writes;
    await assert.rejects(Service.updateCount(id,'local:2','10',material),/16 MiB/);assert.equal(writes,oldWrites);
    Codec.MAX_FILE_BYTES=size+1;
    await Service.updateCount(id,'local:2','10',material);
    assert.equal(Buffer.byteLength(await Service.exportArchive(id)),size+1);
  }finally{Codec.MAX_FILE_BYTES=old;await Repo.deleteArchive(id);}
});

test('editing an item retains unrelated metadata, score objects, search entries and render keys',async()=>{
  const archive=await Service.createArchive('保留列表','100000001');
  const {BackpackScoring}=load('model/BackpackScore');
  const original=Service.getItems,calculate=BackpackScoring.calculate;let loads=0,scores=0;
  try{
    await Service.importSnapshot(archive,await Service.prepareImport(uiif([material,relic,weapon,furniture])));
    const view=new ViewModel();await view.load(archive);
    view.filter.keyword='75544';view.applyFilter();
    const artifact=view.allItems[1],artifactKey=view.itemKey(artifact),artifactScore=artifact.score;
    const keyword=view.searchIndex.get(artifact),choices=view.setChoices;
    const first=view.allItems[0],firstKey=view.itemKey(first);
    Service.getItems=(...args)=>{loads++;return original(...args);};
    BackpackScoring.calculate=(...args)=>{scores++;return calculate(...args);};
    await view.updateCount(first,'158');
    assert.equal(view.allItems[0].count,158);assert.notEqual(view.itemKey(view.allItems[0]),firstKey);
    assert.equal(view.searchIndex.has(first),false);
    await view.categorize(view.allItems[0],Category.PreciousItem);
    assert.equal(view.allItems[0].category,Category.PreciousItem);
    const manual=new BackpackManualInput();manual.itemId='104002';manual.count='11';
    await view.addManual(manual);assert.equal(view.allItems.length,5);
    assert.equal(view.allItems.at(-1).category,Category.UpgradeItem);
    assert.equal(view.items.length,1);assert.equal(view.items[0],artifact);assert.equal(view.itemKey(artifact),artifactKey);
    assert.equal(view.searchIndex.get(artifact),keyword);assert.equal(view.setChoices,choices);
    assert.equal(artifact.score,artifactScore);assert.equal(scores,0);assert.equal(loads,0);
    await view.removeItem(artifact);assert.equal(view.items.length,0);assert.equal(view.setChoices.length,0);
    assert.equal(view.searchIndex.has(artifact),false);assert.equal(loads,0);
    assert.equal(view.currentArchive().updatedAt,(await Repo.getArchive(archive)).updatedAt);
    assert.deepEqual(Array.from(view.allItems,x=>x.rawJson),Array.from(await Repo.getItems(archive),x=>x.rawJson));
  }finally{Service.getItems=original;BackpackScoring.calculate=calculate;await Repo.deleteArchive(archive);}
});

test('locale reload overlays item and set names and keeps prepared archive and score edits valid',async()=>{
  const archive=await Service.createArchive('显示语言','100000001');
  try {
    const equippedRelic=relic.replace('"equip":','"equippedAvatarId":10000046,"equip":');
    const text=uiif([equippedRelic,'{"itemId":104003,"material":{"count":2}}',furniture]);
    await Service.importSnapshot(archive,await Service.prepareImport(text));
    const model=new ViewModel(); await model.load(archive);
    const baseline=model.allItems.find(item=>item.kind==='reliquary');
    model.filter.names=['Test Set',"Hero's Wit"];model.applyFilter();
    assert.equal(model.items.length,0);assert.equal(model.searchIndex.size,3);
    assert.equal(model.equippedAvatarLabel(baseline.equippedAvatarId),'已装备 · 胡桃');
    const initial=await Service.exportArchive(archive);
    const scoreEdit=model.beginScoreEdit();
    const prepared=await model.prepare(uiif([weapon]));
    localizedNames.set('material_meta.json',new Map([[104003,"Hero's Wit"]]));
    localizedNames.set('Reliquary.json',new Map([[75544,'Test Circlet']]));
    localizedNames.set('ReliquarySet.json',new Map([[baseline.setId,'Test Set']]));
    localizedNames.set('Furniture.json',new Map([[361101,'Test Furniture']]));
    localizedNames.set('avatar_meta.json',new Map([[10000046,'Hu Tao']]));
    displayLocale='en-US';
    assert.equal(await model.refreshDisplay(),true);
    assert.equal(model.items.length,2);assert.equal(model.setChoices[0].label,'Test Set');
    assert.equal(model.searchIndex.has(baseline),false);
    assert.equal(model.currentId,archive);
    const translated=model.allItems.find(item=>item.kind==='reliquary');
    assert.equal(translated.name,'Test Circlet'); assert.equal(translated.setName,'Test Set');
    for(const keyword of [baseline.name,baseline.setName,translated.name,translated.setName]){
      const filter=new BackpackFilter();filter.keyword=keyword;
      assert.equal(Catalog.filter(model.allItems,filter)[0].instanceId,translated.instanceId);
    }
    assert.equal(translated.instanceId,baseline.instanceId); assert.equal(translated.setId,baseline.setId);
    assert.equal(translated.equipType,baseline.equipType); assert.equal(translated.icon,baseline.icon);
    assert.equal(model.equippedAvatarLabel(translated.equippedAvatarId),'已装备 · Hu Tao');
    assert.equal(model.equippedAvatarIcon(translated.equippedAvatarId),'UI_AvatarIcon_Side_Hutao');
    assert.equal(translated.rawJson,baseline.rawJson);
    assert.equal(model.allItems.find(item=>item.kind==='furniture').name,'Test Furniture');
    assert.equal(model.allItems.find(item=>item.itemId===104003).name,"Hero's Wit");
    assert.equal((await Service.cultivationMaterialMetadata()).get(104003).n,"Hero's Wit");
    assert.equal(await Service.exportArchive(archive),initial);
    await model.saveScore(scoreEdit,scoreEdit.profile);
    await model.importSnapshot(archive,prepared);
    assert.equal(model.allItems[0].itemId,11501);
  } finally {
    displayLocale='zh-Hans'; localizedNames.clear(); scorePrefs.clear(); await Repo.deleteArchive(archive);
  }
});

test('typed instance IDs and full uint64 values never match a longer identifier or an item name',()=>{
  const item=id=>Object.assign(new BackpackItem(),{itemId:11501,instanceId:id,kind:'weapon',category:Category.Weapon,
    rarity:5,guid:id.startsWith('guid:')?id.slice(5):'',name:'local:1 weapon'});
  const rows=['local:1','local:10','manual:1','manual:10','guid:12','guid:123','guid:1844674407370955161',
    'guid:18446744073709551615'].map(item);
  const terms=new BackpackFilter(),cache=new Map();
  for(const input of ['local:1','manual:1','guid:12','guid:1844674407370955161','guid:18446744073709551615']){
    terms.keyword=' '+input.toUpperCase()+' ';
    assert.deepEqual(Array.from(Catalog.match(rows,terms,cache),row=>row.instanceId),[input]);
  }
  terms.names=['local:10','MANUAL:1'];terms.keyword='1844674407370955161';
  assert.deepEqual(Array.from(Catalog.match(rows,terms,cache),row=>row.instanceId),
    ['local:10','manual:1','guid:1844674407370955161']);
  assert.equal(cache.size,0,'an exact-only lookup does not need a full-text index');
  terms.choices=[new BackpackFilterChoice(FilterKind.Rarity,4,'four')];
  assert.equal(Catalog.match(rows,terms,cache).length,0);
  terms.choices=[];terms.names.push('weapon');assert.equal(Catalog.match(rows,terms,cache).length,rows.length);
});

test('equipment owners combine with other filters by ID across categories, locale changes and removal',async()=>{
  const archive=await Service.createArchive('装备归属','100000001');
  try {
    const worn=(text,id)=>text.replace('"equip":','"equippedAvatarId":'+id+',"equip":');
    const raw=uiif([worn(weapon,10000046),worn(relic,10000046),worn(relic,10000002),
      worn(weapon,19999999),worn(weapon,0),weapon]);
    await Service.importSnapshot(archive,await Service.prepareImport(raw));
    const model=new ViewModel();await model.load(archive);
    const exportBefore=await Service.exportArchive(archive);
    const codes=category=>Array.from(model.ownerChoices(category),choice=>choice.code).sort();
    assert.deepEqual(codes(-1),[10000002,10000046,19999999]);assert.deepEqual(codes(Category.Food),[]);
    assert.deepEqual(codes(Category.Weapon),[10000046,19999999]);
    assert.deepEqual(codes(Category.Reliquary),[10000002,10000046]);
    assert.equal(model.equipment(0).length,0);assert.equal(model.equipment(19999999).length,1);
    const choose=id=>model.ownerChoices(-1).find(choice=>choice.code===id);
    model.filter.choices=[choose(10000046),choose(10000002)];model.applyFilter();
    assert.deepEqual(Array.from(model.items,item=>item.instanceId).sort(),['local:1','local:2','local:3']);
    model.filter.category=Category.Weapon;model.applyFilter();
    assert.equal(model.items.length,1);
    assert.deepEqual(Array.from(model.equipment(10000046),item=>item.instanceId),['local:1','local:2']);
    localizedNames.set('avatar_meta.json',new Map([[10000046,'Hu Tao']]));displayLocale='en-US';
    assert.equal(await model.refreshDisplay(),true);
    assert.deepEqual(Array.from(model.filter.choices,c=>c.label),['Hu Tao']);
    for(const term of ['hu tao','胡桃']){
      model.filter.keyword=term;model.applyFilter();
      assert.deepEqual(Array.from(model.items,item=>item.instanceId),['local:1']);
    }
    assert.equal(await Service.exportArchive(archive),exportBefore);
    model.filter.keyword='';model.applyFilter();
    await model.removeItem(model.items[0]);
    assert.equal(model.filter.choices.length,0);
    assert.deepEqual(codes(Category.Weapon),[19999999]);
    assert.equal(model.equipment(10000046).length,1);
    await model.removeItem(model.equipment(10000046)[0]);
    assert.equal(model.equipment(10000046).length,0);assert.deepEqual(codes(-1),[10000002,19999999]);
    model.invalidate();assert.equal(model.equipment(19999999).length,0);
  }finally{displayLocale='zh-Hans';localizedNames.clear();await Repo.deleteArchive(archive);}
});

test('opening an equipment group leaves the main selection filters intact and ignores stale item callbacks',()=>{
  const source=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8').replaceAll('\r\n','\n');
  const start=source.indexOf('  private onSelectionChanged('),end=source.indexOf('  private refreshList()',start);
  assert.ok(start>=0&&end>start);
  const output=ts.transpileModule('export class Page {\n'+source.slice(start,end)+'\n}',{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
  assert.equal(output.diagnostics.length,0);
  const exports={};vm.runInNewContext(output.outputText,{exports});
  const row=n=>({equippedAvatarId:10000046,archiveId:1,instanceId:'local:'+n,count:1});
  const items=[row(1),row(2)],filtered=[items[0]],inspections=[];
  const page=Object.assign(new exports.Page(),{loadoutOwner:0,selected:items[0],available:()=>true,
    vm:{currentId:1,items:filtered,equipment:owner=>owner===10000046?items:[],inspect:item=>inspections.push(item)},
    loadoutSource:{notifyDataReload(rows){this.rows=rows;}}});
  page.toggleLoadout();assert.equal(page.loadoutSource.rows.length,2);
  page.inspectEquipment(items[1]);page.onSelectionChanged();assert.equal(inspections[0],items[1]);
  assert.deepEqual(filtered,[items[0]]);
  const stale=items[0];items[0]=row(1);page.inspectEquipment(stale);assert.equal(page.selected,items[1]);
  page.vm.currentId=2;page.inspectEquipment(items[0]);page.onSelectionChanged();assert.equal(page.loadoutOwner,0);
  assert.equal(page.loadoutSource.rows.length,0);
  assert.match(source,/LazyForEach\(this\.loadoutSource/);
  assert.match(source,/this\.filterControl\(BackpackFilterKind\.Owner/);
});

test('equipment details display actual FightProperty names, avatar portraits and unknown IDs without changing UIIF',async()=>{
  const archive=await Service.createArchive('装备展示','100000001');
  try {
    const equipped='{"itemId":75544,"guid":18446744073709551615,"equippedAvatarId":10000046,"equip":{"reliquary":{"level":21,"mainPropId":15001,"appendPropIdList":[501201],"purchasedAppendPropIdList":[20,22,3,2,5,8,501201,501201]}},"extension":{"future":true}}';
    const unknown=weapon.replace('"equip":','"equippedAvatarId":19999999,"equip":');
    const missingSide=weapon.replace('"equip":','"equippedAvatarId":10000002,"equip":');
    await Service.importSnapshot(archive,await Service.prepareImport(uiif([equipped,unknown,missingSide])));
    const baseline=await Service.exportArchive(archive);
    const model=new ViewModel(); await model.load(archive);
    const item=model.allItems.find(entry=>entry.kind==='reliquary');
    assert.deepEqual(Array.from(model.purchasedStatNames(item.purchasedAppendPropIds)),
      ['暴击率','暴击伤害','生命值','攻击力','防御力','未知属性 #501201']);
    assert.equal(model.equippedAvatarLabel(item.equippedAvatarId),'已装备 · 胡桃');
    assert.equal(model.equippedAvatarIcon(item.equippedAvatarId),'UI_AvatarIcon_Side_Hutao');
    assert.ok(fs.existsSync(path.join(rawRoot,'icons','AvatarIcon','UI_AvatarIcon_Side_Hutao.png')));
    assert.equal(model.equippedAvatarIcon(10000002),'UI_AvatarIcon_Ayaka');
    assert.equal(model.equippedAvatarLabel(19999999),'已装备 · 角色 ID 19999999');
    assert.equal(model.equippedAvatarIcon(19999999),'');
    assert.equal(model.equippedAvatarLabel(undefined),'装备状态未知');
    assert.equal(model.equippedAvatarLabel(0),'未装备');
    assert.equal(model.equippedAvatarName(undefined), '');
    assert.equal(model.equippedAvatarName(0), '');
    assert.equal(model.equippedAvatarName(19999999), '#19999999');
    assert.equal(model.equippedAvatarName(10000046), '胡桃');
    assert.equal(item.rawJson,equipped);
    assert.equal(await Service.exportArchive(archive),baseline);
  } finally { await Repo.deleteArchive(archive); }
});

test('scrolling through equipment keeps the preview and only inspecting it requests a larger image',()=>{
  const page=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8');
  const header=page.split('\n').find(line=>line.includes('MetaIcon({ category: item.iconCategory'));
  assert.ok(header?.includes('previewOnly: true')&&header.includes('passive: true'));
  const selected=page.split('\n').find(line=>line.includes('MetaIcon({ category: this.selected.iconCategory'));
  assert.ok(selected?.includes('iconSize: 48')&&!selected.includes('previewOnly: true'));
});

// Execute the non-rendering methods and dispatch through the actual @StorageProp / @Watch bindings.
// Only ArkUI lifecycle, focus, timers and dialogs are simulated. Data and mutations use the SQLite store above.
async function mountBackpack() {
  const source=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8').replaceAll('\r\n','\n');
  const start=source.indexOf('export struct BackpackPage {'), end=source.indexOf('\n  @Builder',start);
  const row=source.indexOf('  private rowSelected('), rowEnd=source.indexOf('\n  @Builder',row);
  assert.ok(start>0&&end>start&&row>end&&rowEnd>row);
  const code=source.slice(start,end).replace('export struct','export class')+'\n'+source.slice(row,rowEnd)+'\n}';
  const result=ts.transpileModule(code,{reportDiagnostics:true,compilerOptions:{
    experimentalDecorators:true,module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  assert.equal(result.diagnostics.length,0);
  const props=new Map(),watch=new Map(),timers=new Map(),exports={};
  let timer=0;
  vm.runInNewContext(result.outputText,{
    exports,State(){},Prop(){},StorageProp:key=>(_,field)=>{props.set(key,field);},
    Watch:method=>(_,field)=>{watch.set(field,method);},
    ...load('model/BackpackData'),...load('model/BackpackScore'),...load('components/SimpleDataSource'),
    BackpackViewModel:ViewModel,BackpackCatalog:Catalog,UiSurface:{dialogMaterial(){}},$r:(id,...args)=>({id,args}),
    InventoryReviewDialog:{show:(context,...args)=>context.getPromptAction().review(...args)},
    BackpackFilterIndex:load('model/BackpackFilterIndex').BackpackFilterIndex,
    BackpackLabels:{choice:row=>row.label},WikiMetaService:{weaponTypeName:t=>t===1?'单手剑':'weapon-'+t},
    SearchFocus:class {cancel(){}},Scroller:class {scrollToIndex(){}},
    setTimeout(fn){timers.set(++timer,fn);return timer;},clearTimeout(id){timers.delete(id);}
  });
  const page=new exports.BackpackPage();
  const prompt={showDialog:async()=>({index:1}),showToast(){}};
  page.getUIContext=()=>({getPromptAction:()=>prompt,getHostContext:()=>({resourceManager:{getStringSync:id=>id}})});
  let selected,reload,inspection,busy=page.busy;
  Object.defineProperty(page,'busy',{get:()=>busy,set(next){
    if(next!==busy){busy=next;page[watch.get('busy')]();}
  }});
  Object.defineProperty(page,'selected',{get:()=>selected,set(next){
    if(next!==selected){selected=next;page[watch.get('selected')]();}
  }});
  const read=page.reload.bind(page),inspect=page.vm.inspect.bind(page.vm);
  page.reload=(...args)=>reload=read(...args);
  page.vm.inspect=item=>inspection=inspect(item);
  page.aboutToAppear();
  await reload;
  return {page,prompt,timers,get inspection(){return inspection;},async notify(key){
    const property=props.get(key),method=watch.get(property);
    assert.ok(method,key);page[property]++;
    await page[method]();
    await reload;
  }};
}

test('manual rank controls keep a cancelled same-archive draft and discard it on creation, switching or restore',async()=>{
  const id=await Service.createArchive('手工录入','100000001');
  const {page}=await mountBackpack();
  let secondId=0;
  try{
    assert.equal(page.vm.currentId,id);
    page.openSheet('manual');page.manualKind=1;
    page.manualId='11501';page.manualLevel='80';page.manualPromote='5';
    assert.equal(page.manualRankLabels().length,6);
    assert.equal(page.manualRankLabels()[0].id,'app.string.bag_score_not_provided');
    page.chooseManualRank(5);page.manualAffix='111501';page.showSheet=false;
    page.chooseManualRank(1);page.openSheet('manual');
    assert.equal(page.manualRank,5);assert.equal(page.manualAffix,'111501');
    page.chooseManualRank(6);assert.equal(page.manualRank,5);
    page.chooseManualRank(0);assert.equal(page.manualAffix,'');
    page.chooseManualRank(5);await page.saveManual();
    assert.equal(page.showSheet,false);assert.equal(page.manualId,'');assert.equal(page.manualRank,0);
    assert.equal(page.manualKind,1);
    const stored=await Repo.getItems(id);
    assert.equal(stored.length,1);assert.equal(stored[0].refinementRank,4);
    assert.equal(Catalog.weaponRank(Codec.parse(await Service.exportArchive(id)).items[0]),5);
    page.openSheet('manual');page.manualId='11501';page.manualLevel='90';page.manualPromote='6';
    page.chooseManualRank(3);page.manualAffix='111501';page.showSheet=false;
    page.newName='新档';page.newUid='100000002';page.openSheet('create');await page.createArchive();
    secondId=page.vm.currentId;assert.notEqual(secondId,id);
    assert.equal(page.manualId,'');assert.equal(page.manualKind,0);assert.equal(page.manualLevel,'1');
    assert.equal(page.manualPromote,'0');assert.equal(page.manualRank,0);assert.equal(page.manualAffix,'');
    page.openSheet('manual');page.manualKind=1;page.manualId='11501';
    page.chooseManualRank(2);page.manualAffix='111501';page.showSheet=false;
    await page.selectArchive(page.vm.archives.findIndex(a=>a.id===id));
    assert.equal(page.vm.currentId,id);assert.equal(page.manualId,'');assert.equal(page.manualAffix,'');
    assert.equal(page.manualRank,0);assert.equal((await Repo.getItems(secondId)).length,0);
    page.openSheet('manual');page.manualKind=1;page.manualId='11501';page.chooseManualRank(1);
    await page.saveManual();assert.equal(page.vm.allItems.length,2);
    assert.deepEqual(Array.from(page.vm.allItems,Catalog.weaponRank).sort(),[1,5]);
  }finally{
    page.aboutToDisappear();
    if(secondId&&secondId!==id)await Repo.deleteArchive(secondId);
    await Repo.deleteArchive(id);await Repo.selectArchive(first);
  }
});

test('a Windows copy updates only the picker, and imported scores refresh filtered details without reviving an editor',async()=>{
  const id=await Service.createArchive('选中档案','100000001');
  const scores=load('service/BackpackScoreService').BackpackScoreService;
  const {BackpackScoreProfile}=load('model/BackpackScore');
  let other;
  try {
    const worn=text=>text.replace('"equip":','"equippedAvatarId":10000046,"equip":');
    await Service.importSnapshot(id,await Service.prepareImport(uiif([worn(relic),worn(weapon),material])));
    const mounted=await mountBackpack(),page=mounted.page,view=page.vm;
    page.isWide=true;page.selectCategory(Category.Reliquary+1);
    page.filterChoices=[view.setChoices[0],view.ownerChoices(Category.Reliquary)[0]];
    page.sortRules=[new BackpackSortRule('score',true)];page.submitSearch('75544');
    const owner=view.currentArchive(),rows=view.allItems,piece=view.items[0],key=view.itemKey(piece);
    page.inspectRow(piece);page.toggleLoadout();await mounted.inspection;
    assert.equal(page.loadoutSource.totalCount(),2);
    page.openScore();
    const edit=page.scoreEdit,late=page.scoreConfirmation(edit);
    other=await Service.createArchive('Windows 副本','100000002');
    await Service.importSnapshot(other,await Service.prepareImport(uiif([material])));
    await Repo.selectArchive(id);
    const before=writes;
    await mounted.notify('backpackDataVersion');
    assert.equal(view.currentArchive(),owner);assert.equal(view.allItems,rows);
    assert.ok(view.archives.some(entry=>entry.id===other));
    assert.equal(page.selected,piece);assert.equal(page.scoreEdit,edit);assert.equal(page.showSheet,true);
    await mounted.notify('backpackScoreVersion'); // character-only preference, no profile revision
    assert.equal(view.itemKey(piece),key);assert.equal(page.showSheet,true);
    const profile=BackpackScoreProfile.create(1);profile.name='导入评分';
    const imported=await scores.save(profile,view.scoreSettings.revision);
    await mounted.notify('backpackScoreVersion');await mounted.inspection;
    assert.equal(page.showSheet,false);assert.equal(page.selected,piece);
    assert.notEqual(view.itemKey(piece),key);assert.equal(piece.score.profileName,'导入评分');
    assert.equal(page.loadoutSource.totalCount(),2);assert.equal(page.source.totalCount(),1);
    assert.equal(page.source.getData(0),piece);assert.equal(view.details.type,'生之花');
    assert.deepEqual(Array.from(view.filter.names),['75544']);assert.equal(view.filter.choices.length,2);
    assert.equal(view.filter.sortRules[0].key,'score');assert.equal(writes,before);
    page.openScore();late(BackpackScoreProfile.create(3),[]);
    assert.equal(page.showSheet,true);assert.equal(scores.load().revision,imported.revision);
    page.aboutToDisappear();
  } finally {
    scorePrefs.clear();if(other)await Repo.deleteArchive(other);await Repo.deleteArchive(id);
  }
});

test('restoring the same IDs and JSON cancels outstanding decisions, details and search and rejects all old edits',async()=>{
  const id=await Service.createArchive('原样恢复','100000001');
  const describe=Service.describe;
  const decision=Promise.withResolvers(),details=Promise.withResolvers();
  try {
    await Service.importSnapshot(id,await Service.prepareImport(uiif([material,relic])));
    const mounted=await mountBackpack(),page=mounted.page,view=page.vm;
    const owner=view.currentArchive(),item=view.allItems[0],project=view.projects[0],edit=view.beginScoreEdit();
    const prepared=await view.prepare(uiif([weapon]));
    page.selectCategory(item.category+1);page.sortRules=[new BackpackSortRule('count',false)];
    page.submitSearch('104003');page.search('draft');
    assert.equal(mounted.timers.size,1);
    Service.describe=()=>details.promise;
    page.inspectRow(item);page.editCount='99';page.manualId='104002';page.manualRank=5;page.manualAffix='111501';page.replaceMaterials=true;
    const oldInspection=mounted.inspection;
    Service.describe=describe;
    mounted.prompt.showDialog=()=>decision.promise;
    const removing=page.removeItem();assert.equal(page.busy,true);
    const before=writes;
    const restore=mounted.notify('restoredPreferencesVersion');
    assert.equal(view.currentId,0);assert.equal(page.source.totalCount(),0);
    assert.equal(page.showSheet,false);assert.equal(page.selected,undefined);
    assert.equal(page.editCount,'');assert.equal(page.manualId,'');assert.equal(page.replaceMaterials,false);
    assert.equal(page.manualRank,0);assert.equal(page.manualAffix,'');
    assert.equal(page.categoryIndex,0);assert.equal(page.keyword,'');assert.equal(mounted.timers.size,0);
    assert.equal(page.sortRules.length+page.filterChoices.length+page.searchNames.length,0);
    await restore;
    const replacement=view.allItems[0];
    assert.equal(view.currentId,id);assert.deepEqual(clone(view.currentArchive()),clone(owner));
    assert.equal(replacement.rawJson,item.rawJson);assert.equal(replacement.instanceId,item.instanceId);
    assert.equal(view.filter.category,-1);assert.equal(page.source.totalCount(),2);
    page.inspectRow(replacement);await mounted.inspection;
    page.inspectRow(item);await view.inspect(item);page.isWide=true;
    assert.equal(page.selected,replacement);assert.equal(page.rowSelected(item),false);
    assert.equal(page.rowSelected(replacement),true);
    page.busy=true;decision.resolve({index:1});await removing;
    assert.equal(page.busy,true);page.busy=false;
    details.resolve({description:'stale'});await oldInspection;
    assert.equal(view.details.type,'角色经验素材');
    await assert.rejects(view.updateCount(item,'99'),/已被删除或替换/);
    await assert.rejects(view.categorize(item,Category.PreciousItem),/已被删除或替换/);
    await assert.rejects(view.removeItem(item),/已被删除或替换/);
    await assert.rejects(view.remove(owner),/档案已改变/);
    await assert.rejects(view.syncMaterials(owner,project,true,async()=>true,()=>true),/档案已改变/);
    await assert.rejects(view.importSnapshot(id,prepared),/目标档案已更改/);
    assert.equal(await view.reviewFile(owner,uiif([]),async()=>true,()=>true),undefined);
    await assert.rejects(view.saveScore(edit,edit.profile),/档案或页面已改变/);
    assert.equal(writes,before);assert.equal((await Repo.getItems(id)).length,2);
    page.aboutToDisappear();
  } finally {Service.describe=describe;await Repo.deleteArchive(id);}
});

test('an item moved out of a filtered list closes its sheet and deleting the archive leaves no stale index if fallback fails',async()=>{
  const id=await Service.createArchive('删除后重试','100000001'),read=Service.getItems;
  try {
    const worn=text=>text.replace('"equip":','"equippedAvatarId":10000046,"equip":');
    await Service.importSnapshot(id,await Service.prepareImport(uiif([material,worn(weapon),worn(relic)])));
    const mounted=await mountBackpack(),page=mounted.page,view=page.vm;
    const stack=view.allItems[0];
    page.selectCategory(stack.category+1);page.inspectRow(stack);
    assert.equal(page.showSheet,true);
    await page.categorize(5); // PreciousItem
    assert.equal(view.allItems[0].category,Category.PreciousItem);
    assert.equal(page.selected,undefined);assert.equal(page.showSheet,false);assert.equal(page.source.totalCount(),0);
    page.inspectRow(view.allItems[0]);assert.equal(page.selected,undefined);
    page.isWide=true;page.selectCategory(Category.Reliquary+1);page.submitSearch('75544');
    page.inspectRow(view.items[0]);page.toggleLoadout();await mounted.inspection;
    assert.equal(page.loadoutSource.totalCount(),2);assert.ok(view.searchIndex.size>0);
    Service.getItems=async()=>{throw Error('fallback unavailable');};
    await page.deleteArchive();
    assert.equal((await Repo.getArchives()).some(entry=>entry.id===id),false);
    assert.equal(view.message,'fallback unavailable');assert.equal(view.loading,false);assert.equal(page.busy,false);
    assert.equal(view.currentId,0);assert.equal(view.currentArchive(),undefined);
    assert.equal(view.archives.length+view.projects.length+view.allItems.length+view.items.length,0);
    assert.equal(view.ownerChoices(-1).length+view.setChoices.length+view.equipment(10000046).length,0);
    assert.equal(view.searchIndex.size,0);assert.ok(view.categoryCounts.every(count=>count===0));
    assert.equal(view.details.description,'');assert.equal(page.selected,undefined);
    assert.equal(page.source.totalCount()+page.loadoutSource.totalCount(),0);
    assert.equal(page.categoryIndex,0);assert.equal(page.searchNames.length,0);
    view.applyFilter();assert.equal(view.items.length,0);
    Service.getItems=read;await page.reload();
    assert.equal(view.currentId,first);assert.equal(view.message,'');assert.ok(page.source.totalCount()>0);
    assert.ok(view.items.every(item=>item.archiveId===first));
    page.aboutToDisappear();
  } finally {
    Service.getItems=read;
    if((await Repo.getArchives()).some(entry=>entry.id===id))await Repo.deleteArchive(id);
  }
});

test('older picker reads cannot drop a newly imported copy and a notification during selection keeps the intended archive',async()=>{
  const read=Service.getArchives,previous=await read(),view=new ViewModel();
  const id=await Service.createArchive('选择期间导入','100000001');
  try {
    await view.load(first);
    const delay=Promise.withResolvers();
    Service.getArchives=()=>delay.promise;
    const stale=view.refreshArchiveList();
    Service.getArchives=read;
    assert.equal(await view.refreshArchiveList(),true);
    delay.resolve(previous);assert.equal(await stale,true);
    assert.ok(view.archives.some(entry=>entry.id===id));
    const snapshot=Promise.withResolvers();
    Service.getArchives=()=>snapshot.promise;
    const selection=view.load(id);
    assert.equal(await view.refreshArchiveList(),true);
    Service.getArchives=read;snapshot.resolve(previous);await selection;
    assert.equal(view.currentId,id);assert.equal(view.loading,false);
    assert.equal(view.message,'');assert.equal(view.items.length,0);
  } finally {Service.getArchives=read;await Repo.deleteArchive(id);}
});

test('clearing a failed backpack search preserves the archive and sort order, ignoring obsolete picker callbacks',async()=>{
  const name='长名称\n'+'测试'.repeat(36),id=await Service.createArchive(name,'100000001');
  try {
    await Service.importSnapshot(id,await Service.prepareImport(uiif([material,weapon,relic])));
    const mounted=await mountBackpack(),page=mounted.page,view=page.vm;
    const owner=view.currentArchive(),before=writes;
    assert.equal(page.title(),'UID 100000001 · '+name.replace('\n',' '));
    assert.equal(page.archiveOptions()[page.archiveIndex()].value,page.title());
    page.selectCategory(Category.Weapon+1);page.submitSearch('missing name');page.search('missing draft');
    assert.equal(mounted.timers.size,1);
    page.openSheet('filters');
    assert.equal(mounted.timers.size,0);assert.equal(view.filter.keyword,'missing draft');
    const firstMenu=page.filterVersion;
    page.chooseFilter(FilterKind.Rarity,1,firstMenu);
    page.chooseFilter(FilterKind.Rarity,1,firstMenu); // position 1 now means a different rarity
    assert.deepEqual(Array.from(page.filterChoices,choice=>choice.code),[1]);
    const oldSort=page.filterVersion;
    page.addSortRule(1,oldSort);page.addSortRule(1,oldSort);page.changeSortRule('rarity',true,oldSort);
    assert.deepEqual(Array.from(view.filter.sortRules,rule=>rule.key),['rarity']);
    const sort=page.sortRules,closed=page.filterVersion;
    page.showSheet=false;page.resetFilters(closed,true);page.openSheet('filters');
    page.removeFilter(page.filterChoices[0],closed);
    page.changeSortRule('rarity',false,closed);page.selectCategory(0);
    assert.equal(page.categoryIndex,Category.Weapon+1);assert.equal(page.filterChoices.length,1);
    assert.equal(view.items.length,0);assert.equal(page.sortRules,sort);
    page.resetFilters(page.filterVersion,true);
    assert.equal(page.keyword,'');assert.equal(page.searchNames.length+page.filterChoices.length,0);
    assert.equal(page.categoryIndex,0);assert.equal(view.filter.category,-1);
    assert.equal(view.currentArchive(),owner);assert.equal(view.filter.sortRules,sort);
    assert.equal(page.source.totalCount(),3);
    page.showSheet=false;page.selectCategory(Category.Food+1);
    page.sortRules=[new BackpackSortRule('id',true)];page.submitSearch('missing');
    const empty=page.filterVersion;
    assert.equal(page.source.totalCount(),0);
    page.resetFilters(empty,false);
    assert.deepEqual(Array.from(view.items,item=>item.itemId),[104003,75544,11501]);
    page.submitSearch('11501');page.resetFilters(empty,false);
    assert.equal(page.source.totalCount(),1);assert.equal(view.currentArchive(),owner);
    assert.equal(writes,before);page.aboutToDisappear();
  } finally {await Repo.deleteArchive(id);}
});

test('inventory merge and replacement signal exactly once after commit, never for cancellation, conflict or rollback',async()=>{
  const id=await Service.createArchive('commit receipt','100000001');
  db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(9101,'commit target',9101); "+
    "INSERT INTO cultivate_inventory VALUES(9101,104002,1),(9101,99,3)");
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif(['{"itemId":104002,"material":{"count":12}}'])));
    const archive=await Repo.getArchive(id),project=(await Service.getProjects()).find(p=>p.id===9101);
    const read=()=>clone(db.prepare('SELECT item_id,count FROM cultivate_inventory WHERE project_id=9101 ORDER BY item_id').all());
    const sync=(replace,confirm)=>Service.syncReviewed(archive,project,replace,confirm,()=>true);
    const start=stockSignals.length,version=uiStorage.get('inventoryDataVersion')??0;
    const headers=uiStorage.get('cultivationDataVersion');
    assert.equal(await sync(false,async()=>false),undefined);
    await assert.rejects(sync(false,async()=>{
      db.exec('UPDATE cultivate_inventory SET count=2 WHERE project_id=9101 AND item_id=104002');return true;
    }),/库存已更改/);
    failTable='cultivate_inventory';
    await assert.rejects(sync(true,async()=>true),/storage failure/);failTable='';
    assert.equal(stockSignals.length,start);
    const records=[],committed=inventoryCommits;
    onStockPublished=()=>records.push(read());
    assert.equal(await sync(false,async()=>true),1);
    assert.equal(await sync(true,async()=>true),1);
    assert.equal(uiStorage.get('cultivationDataVersion'), headers, 'a stock commit does not invalidate the weekly calendar');
    assert.deepEqual(stockSignals.slice(start),[[version+1,committed+1],[version+2,committed+2]]);
    assert.deepEqual(records,[[{item_id:99,count:3},{item_id:104002,count:12}],[{item_id:104002,count:12}]]);
  }finally{
    failTable='';onStockPublished=undefined;
    db.exec('DELETE FROM cultivate_inventory WHERE project_id=9101; DELETE FROM cultivate_projects WHERE id=9101');
    await Repo.deleteArchive(id);await Repo.selectArchive(first);
  }
});

test('project-only refresh preserves filters, drafts and the selected target across reordering and drops stale controls',async()=>{
  const id=await Service.createArchive('project list','100000001');
  const projectRead=Service.getProjects,itemRead=Service.getItems;
  db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(9103,'move me',9103)");
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif([weapon,material])));
    const mounted=await mountBackpack(),{page}=mounted,view=page.vm;
    page.contentWidthChanged(940);page.selectCategory(Category.UpgradeItem+1);page.submitSearch('104003');
    const selected=view.items[0];assert.ok(selected);page.inspectRow(selected);await mounted.inspection;
    page.editCount='47';page.openSheet('sync');page.chooseProject(view.projects.findIndex(p=>p.id===9103));
    page.chooseReplacement(true);
    const choice=view.projects[page.projectIndex],original=page.projectIndex,rows=view.items;
    const pick=page.projectSelection(page.projectRevision),check=page.replacementSelection(page.projectRevision);
    const preview=page.projectPreview(page.projectRevision);
    let headers=0,items=0;
    Service.getItems=async(...args)=>{items++;return itemRead(...args);};
    Service.getProjects=async()=>{headers++;return projectRead();};
    const before=writes;
    db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(9102,'before',9102)");
    await Promise.all([mounted.notify('cultivationDataVersion'),mounted.notify('cultivationDataVersion')]);
    assert.equal(headers,1);assert.equal(page.projectIndex,original+1);
    assert.equal(view.projects[page.projectIndex],choice);assert.equal(page.replaceMaterials,true);
    pick(0);check(false);preview();assert.equal(page.busy,false);
    assert.equal(view.projects[page.projectIndex],choice);assert.equal(page.replaceMaterials,true);
    db.exec("UPDATE cultivate_projects SET created_at=9111 WHERE id=9103");
    await mounted.notify('cultivationDataVersion');
    assert.equal(page.projectIndex,0);assert.equal(page.replaceMaterials,false);
    assert.notEqual(view.projects.find(row=>row.id===9103),choice);
    page.chooseProject(view.projects.findIndex(p=>p.id===9103));page.chooseReplacement(true);
    db.exec('DELETE FROM cultivate_projects WHERE id=9103');
    await mounted.notify('cultivationDataVersion');
    assert.equal(page.projectIndex,0);assert.equal(page.replaceMaterials,false);assert.equal(headers,3);
    assert.equal(view.items,rows);assert.equal(page.selected,selected);assert.equal(page.editCount,'47');
    assert.deepEqual(Array.from(page.searchNames),['104003']);assert.equal(page.categoryIndex,Category.UpgradeItem+1);
    assert.equal(items,0);assert.equal(writes,before);page.aboutToDisappear();
  }finally{
    Service.getProjects=projectRead;Service.getItems=itemRead;
    db.exec('DELETE FROM cultivate_projects WHERE id IN (9102,9103)');
    await Repo.deleteArchive(id);await Repo.selectArchive(first);
  }
});

test('hidden project changes coalesce on return, retry after a failed read and supersede a late list',async()=>{
  const mounted=await mountBackpack(),{page}=mounted,view=page.vm;
  const read=Service.getProjects,rows=view.allItems;
  let headers=0,fail=false,block=false,release;
  try{
    Service.getProjects=async()=>{
      headers++;
      if(fail)throw Error('project read failed');
      const list=await read();
      if(block){block=false;await new Promise(resolve=>{release=resolve;});}
      return list;
    };
    page.routeVisible=false;page.onRouteVisibility();await mounted.notify('cultivationDataVersion');
    page.foreground=false;page.onRouteVisibility();page.routeVisible=true;page.onRouteVisibility();
    await nextTask();assert.equal(headers,0);
    db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(9104,'while hidden',9104)");
    page.foreground=true;page.onRouteVisibility();await nextTask();
    assert.equal(headers,1);assert.ok(view.projects.some(p=>p.id===9104));
    page.routeVisible=false;page.onRouteVisibility();
    db.exec("UPDATE cultivate_projects SET name='missed notice' WHERE id=9104");
    page.routeVisible=true;page.onRouteVisibility();await nextTask();
    assert.equal(headers,2);assert.equal(view.projects.find(p=>p.id===9104).name,'missed notice');
    page.openSheet('sync');fail=true;await mounted.notify('cultivationDataVersion');
    assert.equal(page.projectsFailed,true);assert.equal(page.projectReady(),false);assert.equal(view.allItems,rows);
    fail=false;await page.flushProjects();
    assert.equal(page.projectsFailed,false);assert.equal(page.projectReady(),true);
    block=true;const earlier=mounted.notify('cultivationDataVersion');await nextTask();assert.ok(release);
    db.exec('DELETE FROM cultivate_projects WHERE id=9104');
    await mounted.notify('cultivationDataVersion');
    release();await earlier;assert.ok(!view.projects.some(p=>p.id===9104));assert.equal(page.projectsPending,false);
    assert.equal(view.allItems,rows);assert.equal(headers,6);
    block=true;release=undefined;const late=mounted.notify('cultivationDataVersion');await nextTask();assert.ok(release);
    const retained=view.projects;page.aboutToDisappear();release();await late;assert.equal(view.projects,retained);
  }finally{Service.getProjects=read;db.exec('DELETE FROM cultivate_projects WHERE id=9104');}
});

test('an external project change invalidates a pending preview, a self-notification keeps the commit receipt and never loops',async()=>{
  const id=await Service.createArchive('synchronization','100000001');
  db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(9105,'old target',9105)");
  const read=Service.getProjects;
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif(['{"itemId":104002,"material":{"count":12}}'])));
    const mounted=await mountBackpack(),{page,prompt}=mounted,view=page.vm;
    const select=()=>page.chooseProject(view.projects.findIndex(p=>p.id===9105));
    page.openSheet('sync');select();page.chooseReplacement(true);
    let release,headers=0;
    const receipts=[];prompt.showToast=opts=>receipts.push(opts.message);
    prompt.review=()=>new Promise(resolve=>{release=resolve;});
    Service.getProjects=async()=>{headers++;return read();};
    const before=stockSignals.length,attempt=page.syncMaterials();await nextTask();assert.ok(release);
    db.exec("UPDATE cultivate_projects SET name='new target' WHERE id=9105");
    await mounted.notify('cultivationDataVersion');assert.equal(headers,0);assert.equal(page.busy,true);
    release(true);await attempt;await nextTask();
    assert.equal(page.projectIndex,0);assert.equal(page.replaceMaterials,false);assert.equal(page.showSheet,true);
    assert.equal(stockSignals.length,before);assert.equal(headers,1);assert.equal(receipts.length,0);
    select();prompt.review=async()=>true;
    onStockPublished=()=>assert.equal(page.busy,true);
    await page.syncMaterials();await nextTask();await nextTask();
    assert.equal(stockSignals.length,before+1);assert.equal(headers,1,'inventory changes do not request project headers');
    assert.equal(page.busy,false);assert.equal(page.showSheet,false);assert.equal(page.projectsPending,false);
    assert.equal(receipts.length,1);assert.equal(receipts[0].id,'app.string.bag_inventory_synced');
    assert.deepEqual(Array.from(receipts[0].args),['new target','1']);
    assert.equal(db.prepare('SELECT count FROM cultivate_inventory WHERE project_id=9105 AND item_id=104002').get().count,12);
    page.aboutToDisappear();
  }finally{
    Service.getProjects=read;onStockPublished=undefined;
    db.exec('DELETE FROM cultivate_inventory WHERE project_id=9105; DELETE FROM cultivate_projects WHERE id=9105');
    await Repo.deleteArchive(id);await Repo.selectArchive(first);
  }
});

test('a project change during an archive read is retried after switching, without a second equipment query',async()=>{
  const id=await Service.createArchive('new selection','100000001');
  const read=Service.getItems;
  try{
    await Repo.selectArchive(first);
    const {page,notify}=await mountBackpack();let release,reads=0;
    Service.getItems=async archive=>{
      reads++;const rows=await read(archive);
      if(archive===id)await new Promise(resolve=>{release=resolve;});
      return rows;
    };
    const moving=page.selectArchive(page.vm.archives.findIndex(a=>a.id===id));
    await nextTask();assert.ok(release);
    db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(9106,'after selection',9106)");
    await notify('cultivationDataVersion');assert.equal(page.projectsPending,true);
    release();await moving;await nextTask();
    assert.equal(page.vm.currentId,id);assert.equal(reads,1);assert.equal(page.projectsPending,false);
    assert.ok(page.vm.projects.some(p=>p.id===9106));page.aboutToDisappear();
  }finally{
    Service.getItems=read;db.exec('DELETE FROM cultivate_projects WHERE id=9106');
    await Repo.deleteArchive(id);await Repo.selectArchive(first);
  }
});

test('changing the inventory target clears replacement, preview locks both controls and new details start at the top',async()=>{
  const id=await Service.createArchive('同步目标','100000001');
  try {
    const worn=text=>text.replace('"equip":','"equippedAvatarId":10000046,"equip":');
    await Service.importSnapshot(id,await Service.prepareImport(uiif([worn(weapon),worn(relic),material])));
    const mounted=await mountBackpack(),page=mounted.page,view=page.vm;
    assert.ok(view.projects.length>=2);
    page.openSheet('sync');page.chooseReplacement(true);page.chooseProject(-1);
    assert.equal(page.replaceMaterials,true);assert.equal(page.projectIndex,0);
    page.chooseProject(1);assert.equal(page.replaceMaterials,false);assert.equal(page.projectIndex,1);
    page.chooseReplacement(true);page.busy=true;page.chooseProject(0);page.chooseReplacement(false);
    assert.equal(page.projectIndex,1);assert.equal(page.replaceMaterials,true);
    page.busy=false;page.showSheet=false;page.chooseProject(0);page.chooseReplacement(false);
    assert.equal(page.projectIndex,1);assert.equal(page.replaceMaterials,true);
    page.openSheet('sync');assert.equal(page.replaceMaterials,false);
    const positions=[];
    page.detailScroll.scrollTo=opts=>positions.push(['wide',opts.yOffset]);
    page.sheetScroll.scrollTo=opts=>positions.push(['compact',opts.yOffset]);
    page.contentWidthChanged(840);page.inspectRow(view.allItems[0]);assert.equal(page.selected,undefined);
    page.showSheet=false;page.inspectRow(view.allItems[0]);page.toggleLoadout();
    page.contentWidthChanged(360);assert.equal(page.sheetMode,'details');assert.equal(page.showSheet,true);
    page.inspectEquipment(view.allItems[1]);await mounted.inspection;
    assert.equal(page.selected,view.allItems[1]);assert.deepEqual(positions,[['wide',0],['compact',0]]);
    page.aboutToDisappear();
  } finally {await Repo.deleteArchive(id);}
});

test('the backpack toolbar keeps six keyboard targets on one scrolling row with native edge fades',()=>{
  const page=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8');
  const tools=page.slice(page.indexOf('  private archiveActions()'),page.indexOf('  private firstArchive()'));
  assert.match(tools,/\.scrollable\(ScrollDirection\.Horizontal\)\.scrollBar\(BarState\.Auto\)/);
  assert.match(tools,/\.fadingEdge\(true, UiSurface\.scrollEdge\(true, this\.surfaceMode, this\.surfaceLevel\)\)/);
  assert.equal((tools.match(/\.height\(44\)\.focusable\(true\)\.hoverEffect\(HoverEffect\.Highlight\)/g)||[]).length,6);
  assert.equal((tools.match(/new AppButtonModifier\(/g)||[]).length,6);
  assert.doesNotMatch(tools,/FlexWrap|linearGradient/);
  assert.match(page,/this\.resetFilters\(version, false\)/);
  assert.match(page,/this\.resetFilters\(version, true\)/);
});

test('category sorting restores priority and direction, with no order inherited by another archive or a restored one',async()=>{
  const id=await Service.createArchive('categories','100000001');
  let other;
  try {
    await Service.importSnapshot(id,await Service.prepareImport(uiif([material,weapon,relic])));
    const mounted=await mountBackpack(),page=mounted.page,view=page.vm;
    const add=key=>page.addSortRule(page.availableSortKeys().indexOf(key)+1,page.filterVersion);
    const go=index=>{page.showSheet=false;page.selectCategory(index);page.openSheet('filters');};
    const current=()=>Array.from(page.sortRules,r=>[r.key,r.descending]);
    const original=writes;go(Category.Reliquary+1);add('score');add('level');add('set');
    page.changeSortRule('level',false,page.filterVersion);
    assert.deepEqual(current(),[['score',true],['level',false],['set',true]]);
    go(Category.Weapon+1);assert.deepEqual(current(),[]);add('name');add('id');
    assert.deepEqual(current(),[['name',true],['id',false]],'the Harmony-only item ID retains ascending order');
    go(Category.Reliquary+1);assert.deepEqual(current(),[['score',true],['level',false],['set',true]]);
    page.changeSortRule('set',true,page.filterVersion);go(Category.Weapon+1);
    assert.deepEqual(current(),[['name',true],['id',false]]);go(Category.Reliquary+1);
    assert.deepEqual(current(),[['score',true],['level',false]]);assert.equal(writes,original);
    other=await Service.createArchive('independent','100000002');
    page.showSheet=false;await mounted.notify('backpackDataVersion');
    await page.selectArchive(view.archives.findIndex(a=>a.id===other));
    assert.equal(view.currentId,other);go(Category.Weapon+1);assert.deepEqual(current(),[]);
    go(Category.Reliquary+1);assert.deepEqual(current(),[]);add('score');
    await mounted.notify('restoredPreferencesVersion');go(Category.Reliquary+1);assert.deepEqual(current(),[]);
    page.aboutToDisappear();
  } finally { if(other)await Repo.deleteArchive(other);await Repo.deleteArchive(id); }
});

test('bilingual category terms preserve free text, explicit instances and ambiguous labels without scanning the inventory',()=>{
  const {BackpackFilterIndex:Index}=load('model/BackpackFilterIndex');
  const chosen=(kind,code,label)=>new BackpackFilterChoice(kind,code,label);
  const choices=[
    chosen(FilterKind.Lock,1,'已锁定'),chosen(FilterKind.Lock,0,'未锁定'),chosen(FilterKind.Rarity,5,'五星'),
    chosen(FilterKind.WeaponType,1,'单手剑'),chosen(FilterKind.Set,3,'Test Set'),chosen(FilterKind.Set,4,'Test Set'),
    chosen(FilterKind.Owner,12,'18446744073709551615'),chosen(FilterKind.Owner,15,'manual:1'),
  ];
  let reads=0;const index=new Index(Category.Weapon,choices,c=>{reads++;return c.label;});
  assert.equal(index.match(' locked '),choices[0]);assert.equal(index.match('已锁定'),choices[0]);
  assert.equal(index.match('5-star'),choices[2]);assert.equal(index.match('5 Stars'),choices[2]);
  assert.equal(index.match('单手剑'),choices[3]);assert.equal(index.match('Sword'),choices[3]);
  for(const name of ['Test Set','185','18446744073709551615','manual:1','Skyward Blade']){
    assert.equal(index.match(name),undefined,name);
  }
  for(let i=0;i<100;i++)assert.equal(index.suggest('Lock',[]).length,2);
  assert.deepEqual(Array.from(index.suggest('locked',[choices[0]]),c=>c.code),[0]);
  assert.equal(index.suggest('18446744073709551615',[]).length,0);
  assert.equal(reads,choices.length);
  assert.equal(Index.kinds(Category.Reliquary).includes(FilterKind.Set),true);
  assert.equal(Index.kinds(Category.Food).includes(FilterKind.Lock),false);
});
test('real backpack search previews exact filters, combines properties, rejects stale suggestions and preserves the current order',async()=>{
  const id=await Service.createArchive('searchable equipment','100000001');
  try{
    const tagged=(lock,holder)=>weapon.replace('"equip":','"isLocked":'+lock+',"equippedAvatarId":'+holder+',"equip":');
    await Service.importSnapshot(id,await Service.prepareImport(uiif([tagged(true,10000046),tagged(false,0),weapon,material])));
    const {page,timers,notify}=await mountBackpack(),view=page.vm;
    const tick=()=>{const pending=[...timers.values()];timers.clear();for(const callback of pending)callback();};
    const keys=()=>Array.from(view.items,item=>item.instanceId).sort();
    page.selectCategory(Category.Weapon+1);const before=writes;
    page.search('已锁定',{value:'已锁定'});page.submitSearch('已锁定');assert.equal(timers.size,0);
    assert.equal(page.suggestions.length,0);assert.deepEqual(keys(),['local:1','local:2','local:3']);
    page.search('已锁定',{value:''});assert.equal(page.suggestions[0].kind,FilterKind.Lock);
    const binding=page.termAction(page.suggestions[0],page.termRevision,true);tick();
    assert.deepEqual(keys(),['local:1']);assert.equal(view.filter.choices.length,0,'preview is not committed');
    assert.equal(view.filter.draftChoice.code,1);
    binding();assert.equal(page.filterChoices.length,1);assert.equal(page.keyword,'');
    assert.equal(view.filter.draftChoice,undefined);assert.equal(page.searchNames.length,0);
    page.submitSearch('  LOCKED  ');assert.equal(page.filterChoices.length,1,'same facet in another language is not duplicated');
    page.submitSearch('Unlocked');assert.deepEqual(keys(),['local:1','local:2'],'same property is OR, unknown is distinct');
    page.submitSearch('Equipped');assert.deepEqual(keys(),['local:1'],'a different property is AND');
    const remove=page.termAction(page.filterChoices.at(-1),page.termRevision,false);
    remove();assert.deepEqual(keys(),['local:1','local:2']);
    page.search('swo');const suggestion=page.suggestions.find(c=>c.kind===FilterKind.WeaponType);
    assert.ok(suggestion);const previous=page.termAction(suggestion,page.termRevision,true);
    page.selectCategory(Category.Food+1);previous();assert.equal(page.filterChoices.length,0);
    page.search('');page.submitSearch('Locked');assert.deepEqual(Array.from(page.searchNames),['Locked'],'not a food attribute');
    page.removeSearchName('Locked');page.selectCategory(Category.Weapon+1);
    page.submitSearch('manual:1');assert.deepEqual(Array.from(page.searchNames),['manual:1']);
    page.removeSearchName('manual:1');
    for(const query of ['Locked','5 stars','Sword','Equipped','local:1','should not fit'])page.submitSearch(query);
    assert.equal(page.filterChoices.length,4);assert.deepEqual(Array.from(page.searchNames),['local:1']);
    assert.deepEqual(keys(),['local:1']);assert.equal(page.canFind(),false);
    assert.equal(writes,before);await notify('restoredPreferencesVersion');
    previous();remove();assert.equal(page.filterChoices.length,0);assert.equal(page.suggestions.length,0);
    page.aboutToDisappear();
  }finally{await Repo.deleteArchive(id);}
});

test('a replacement with the same backpack header rejects old dialogs and edit owners, while rollback keeps the original valid',async()=>{
  const restore=load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const id=await Repo.createArchive('replacement owner','100000005');
  const snapshot=()=>db.prepare('SELECT instance_id, raw_json FROM backpack_items WHERE archive_id=? ORDER BY rowid').all(id);
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif([material,weapon])));
    const view=new ViewModel();await view.load(id);
    const owner=view.currentArchive(),item=view.allItems.find(entry=>entry.kind==='material');
    const prepared=await view.prepare(uiif([weapon]));
    const next=await Service.prepareImport(uiif([furniture]));
    const score=view.beginScoreEdit(), initial=clone(owner);
    assert.equal(initial.restoreVersion,restore.version());assert.ok(item);
    const start=writes;
    restore.begin();
    await assert.rejects(view.remove(owner),/已变更/);
    await assert.rejects(view.updateCount(item,'8'),/已变更/);
    await assert.rejects(view.select(id),/已变更/);
    await assert.rejects(Repo.createArchive('busy','100000004'),/已变更/);
    await assert.rejects(view.importSnapshot(id,prepared),/已变更/);
    await assert.rejects(view.saveScore(score,score.profile),/页面已改变/);
    assert.equal(writes,start);
    restore.finish(false);
    assert.equal(await view.exportArchive(id),await Service.exportArchive(id));
    const review=await new Promise((resolve,reject)=>{
      let respond;
      const answer=new Promise(finish=>{respond=finish;});
      const result=view.reviewFile(owner,uiif([material]),async()=>{
        resolve({respond,result});return answer;
      },()=>true);
      result.catch(reject);
    });
    restore.begin();
    db.prepare("UPDATE backpack_items SET raw_json=? WHERE archive_id=? AND instance_id='local:2'")
      .run(weapon.replace('"level":90','"level":80'),id);
    const changed=snapshot();
    await assert.rejects(view.remove(owner),/已变更/);
    restore.finish(true);
    review.respond(true);await assert.rejects(review.result,/已变更/);
    const real=clone(await Repo.getArchive(id));assert.notEqual(real.restoreVersion,initial.restoreVersion);
    delete initial.restoreVersion;delete real.restoreVersion;assert.deepEqual(real,initial);
    await assert.rejects(view.updateCount(item,'7'),/已变更/);
    await assert.rejects(view.remove(owner),/已变更/);
    await assert.rejects(view.importSnapshot(id,prepared),/已变更/);
    await assert.rejects(Service.importSnapshot(id,next),/已变更/);
    await assert.rejects(view.exportArchive(id),/已变更/);
    assert.equal(await view.refreshArchiveList(),false);
    assert.equal(writes,start);
    assert.deepEqual(snapshot(),changed);
    await view.load(id,true);
    const fresh=view.allItems.find(row=>row.kind==='material');
    await view.updateCount(fresh,'7');assert.equal(view.allItems.find(row=>row.kind==='material').count,7);
    const output=await view.exportArchive(id);
    assert.ok(!output.includes('restoreVersion'));assert.equal(JSON.parse(output).list[1].equip.weapon.level,80);
    console.log('HOST_BACKPACK_RESTORE',JSON.stringify({staleWrites:0,matchingHeader:true,reloadedCount:7}));
  }finally{if(restore.version()<0)restore.finish(false);await Repo.deleteArchive(id);}
});

test('an inventory confirmation cannot overwrite the restored project even when all reviewed quantities match',async()=>{
  const restore=load('data/db/DatabaseRestoreState').DatabaseRestoreState;
  const id=await Repo.createArchive('sync before restore','100000004');
  const projectId=3031;
  db.exec("INSERT INTO cultivate_projects(id,name,created_at) VALUES(3031,'week',42)");
  const snapshot=()=>clone(db.prepare('SELECT item_id,count FROM cultivate_inventory WHERE project_id=3031 ORDER BY item_id').all());
  try{
    await Service.importSnapshot(id,await Service.prepareImport(uiif([material.replace(':0',':23')])));
    const archive=await Repo.getArchive(id),project=(await Service.getProjects()).find(row=>row.id===projectId);
    let confirmed=0;const before=writes;
    await assert.rejects(Service.syncReviewed(archive,project,true,async()=>{
      confirmed++;
      restore.begin();restore.finish(true);
      return true;
    },()=>true),/已变更|已还原/);
    assert.equal(confirmed,1);assert.equal(writes,before);assert.deepEqual(snapshot(),[]);
    const fresh=await Repo.getArchive(id);
    await assert.rejects(Service.syncReviewed(fresh,project,true,async()=>assert.fail('stale project'),()=>true),/已变更|已还原/);
    const next=(await Service.getProjects()).find(row=>row.id===projectId);
    await assert.rejects(Service.syncReviewed(archive,next,true,async()=>assert.fail('stale backpack'),()=>true),/已变更|已还原/);
    assert.equal(writes,before);
    assert.equal(await Service.syncReviewed(fresh,next,true,async()=>true,()=>true),1);
    assert.deepEqual(snapshot(),[{item_id:104003,count:23}]);
  }finally{
    if(restore.version()<0)restore.finish(false);
    db.exec('DELETE FROM cultivate_inventory WHERE project_id=3031; DELETE FROM cultivate_projects WHERE id=3031');
    await Repo.deleteArchive(id);
  }
});
