// Visible values from the 2026-11-16 device tree/Windows reference, in the upstream C# wire shape.
// These are reviewable reconstruction fixtures, not captured authenticated API responses.
// Production models, VMs and repositories execute against real SQLite; OS/network boundaries are doubles.
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),test=require('node:test');
const {DatabaseSync}=require('node:sqlite');const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const root=path.resolve(__dirname,'../entry/src/main/ets'),metadata=path.resolve(root,'../resources/rawfile/metadata');
const uid='100000001',region='cn_gf01';
const plain=value=>JSON.parse(JSON.stringify(value)),turn=()=>new Promise(resolve=>setImmediate(resolve));
const deferred=()=>{let resolve;const promise=new Promise(done=>{resolve=done;});return {promise,resolve};};
const read=name=>JSON.parse(fs.readFileSync(path.join(metadata,name),'utf8'));
function method(source,name){
  const match=new RegExp('^  (?:private )?(?:static )?(?:async )?'+name+'\\(','m').exec(source);assert.ok(match,name);
  const end=source.indexOf('\n  }',match.index);assert.ok(end>match.index,name);return source.slice(match.index,end+4);
}
function harness(){
  const db=new DatabaseSync(':memory:');db.exec('CREATE TABLE challenge_records(kind TEXT,uid TEXT,region TEXT,schedule_id INTEGER,start_time INTEGER,end_time INTEGER,raw_json TEXT,record_time INTEGER,total_star INTEGER DEFAULT 0,UNIQUE(kind,uid,region,schedule_id))');
  const state={reads:[],captures:0,selectedUid:uid,revision:0,openSets:0,closedSets:0,hardFetches:0,theaterFetches:0,popularityRequests:[],metadataReady:true,dialogs:[]};
  class Clock extends Date { static now(){return state.now??Date.now();} }
  class Predicates{constructor(table){this.table=table;this.where=[];this.values=[];this.order='';}equalTo(column,value){this.where.push(column+'=?');this.values.push(value);return this;}limitAs(n){this.limit=' LIMIT '+n;return this;}orderByDesc(column){this.order=' ORDER BY '+column+' DESC';return this;}}
  class Result{constructor(rows){this.rows=rows;this.index=-1;this.columns=Object.keys(rows[0]??{});state.openSets++;}goToFirstRow(){this.index=0;return this.rows.length>0;}goToNextRow(){return ++this.index<this.rows.length;}getColumnIndex(name){return this.columns.indexOf(name);}getLong(index){return Number(this.rows[this.index][this.columns[index]]??0);}getString(index){return String(this.rows[this.index][this.columns[index]]??'');}close(){state.closedSets++;}}
  const where=pred=>pred.where.length?' WHERE '+pred.where.join(' AND '):'';
  const query=async(pred,columns)=>{
    const sql='SELECT '+(columns?columns.join(','):'*')+' FROM '+pred.table+where(pred)+pred.order+(pred.limit??'');
    state.reads.push(sql);return new Result(db.prepare(sql).all(...pred.values));
  };
  const helper={query,
    update:async(table,values,pred)=>db.prepare('UPDATE '+table+' SET '+Object.keys(values).map(key=>key+'=?')+where(pred)).run(...Object.values(values),...pred.values).changes,
    getStore:()=>({query,querySql:async(sql,args)=>{state.reads.push(sql);return new Result(db.prepare(sql).all(...args));},insert:async(table,values)=>Number(db.prepare('INSERT OR REPLACE INTO '+table+'('+Object.keys(values)+') VALUES('+Object.keys(values).map(()=>'?')+')').run(...Object.values(values)).lastInsertRowid)})};
  const actorMap=new Map(read('avatar_meta.json').map(actor=>[actor.id,actor]));
  const theaterMetadata=read('RoleCombatSchedule.json').map(row=>({id:row.Id,begin:Date.parse(row.Begin),end:Date.parse(row.End),elements:row.Elements,initialAvatars:row.InitialAvatars,specialAvatars:row.SpecialAvatars}));
  state.monsterReads=0;
  const wiki={getRoleCombatSchedules:async()=>{if(state.scheduleGate)await state.scheduleGate.promise;return theaterMetadata;},
    async getMonsters(){
      state.monsterReads++;
      if(state.monsterGate)return state.monsterGate.promise;
      return state.monsterRows??read('monster_meta.json').map(monster=>({...monster,canonicalName:monster.name}));
    },
    ensureIconMaps:async()=>{if(state.iconGate)await state.iconGate.promise;state.metadataReady=true;},
    iconOfAvatar:id=>state.metadataReady?actorMap.get(id)?.icon??'':'',sideIconOfAvatar:id=>state.metadataReady?actorMap.get(id)?.sideIcon??'':'',
    iconOfAvatarName:()=>'',nameOfAvatarId:id=>actorMap.get(id)?.name??'',cleanText:text=>text.replace(/<[^>]*>/g,'')};
  const modules=new Map();
  const mocks={
    'data/repo/GachaRepo':{GachaRepo:{findArchive:async()=>undefined}},
    'service/LocalizedGameDataService':{LocalizedGameDataService:{current:()=>'zh_Hans'}},
    'service/WishHistoryService':{WishHistoryService:{dateText:t=>String(t)}},
    'service/GachaStatisticsService':{},'service/GachaEventIndex':{},'service/GachaItemIdentityService':{},
    'service/GachaHistoryService':{},'service/UigfService':{},
    '@kit.ArkData':{relationalStore:{RdbPredicates:Predicates,ConflictResolution:{ON_CONFLICT_REPLACE:0}}},
    'data/db/RelationalStoreHelper':{RelationalStoreHelper:helper},'common/Logger':{Logger:{info(){},warn(){}}},
    'common/HoyolabEndpoints':{},'data/network/ApiClient':{},'data/network/HoyolabClient':{},'data/network/DsSigner':{},
    'data/network/RiskVerifier':{RiskControlError:class extends Error{}},'common/RiskUiHelper':{RiskUiHelper:{consumePendingChallenge:()=>''}},
    'service/UserService':{},'service/GameDataService':{GameDataService:{readMetadataFile:async name=>fs.readFileSync(path.join(metadata,name),'utf8')}},
    'service/WikiMetaService':{WikiMetaService:wiki},
    'service/ChallengeSession':{ChallengeVerificationCancelled:class extends Error{},ChallengeSession:{capture(id){state.captures++;if(id!==state.selectedUid)return undefined;const revision=state.revision;return {uid:id,region,isCurrent:()=>state.selectedUid===id&&state.revision===revision};}}},
    'service/RoleCombatService':{RoleCombatService:{getInstance:()=>({fetch:async()=>{
      state.theaterFetches++;return state.onTheater?state.onTheater():state.theaterReply;
    }})}},
    'service/SpiralAbyssService':{SpiralAbyssService:{getInstance(){
      if(!state.onAbyss)throw Error('unexpected abyss network request');
      return {fetch:state.onAbyss};
    }}},
  };
  function load(name){
    if(mocks[name])return mocks[name];if(modules.has(name))return modules.get(name);
    const source=fs.readFileSync(path.join(root,name+'.ets'),'utf8');const output=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});assert.equal(output.diagnostics.length,0,name);
    const module={exports:{}};modules.set(name,module.exports);vm.runInNewContext(`(function(require,module,exports){${output.outputText}\n})`,{Error,Date:Clock,setTimeout,Observed:type=>type})(id=>mocks[id]??load(path.posix.normalize(path.posix.join(path.posix.dirname(name),id))),module,module.exports);return module.exports;
  }
  const Hard=load('model/HardChallenge'),Role=load('model/RoleCombat'),Period=load('model/ChallengePeriod').ChallengePeriod;
  const hardService=load('service/HardChallengeService').HardChallengeService.getInstance();
  hardService.fetch=async()=>{
    state.hardFetches++;if(state.fetchGate)await state.fetchGate.promise;
    return state.onHard?state.onHard():state.hardReply;
  };
  hardService.fetchPopularity=async id=>{state.popularityRequests.push(id);return state.onPopularity?state.onPopularity(id):[];};
  const hardRepo=load('data/repo/HardChallengeRepo').HardChallengeRepo,roleRepo=load('data/repo/RoleCombatRepo').RoleCombatRepo;
  const hardVm=new (load('viewmodel/HardChallengeViewModel').HardChallengeViewModel)(),roleVm=new (load('viewmodel/RoleCombatViewModel').RoleCombatViewModel)();
  state.toasts=[];
  function page(name,methods,viewModel){
    methods.push('refreshData','failureLabel','retryRecord','onRouteVisibility','toast');
    if(name==='RoleCombatPage')methods.push('loadData');
    const source=fs.readFileSync(path.join(root,'pages/'+name+'.ets'),'utf8');const output=ts.transpileModule('class '+name+' {\n'+methods.map(item=>method(source,item)).join('\n')+'\n}\nexports.Page='+name+';',{
      compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});assert.equal(output.diagnostics.length,0,name);
    const module={exports:{}};vm.runInNewContext(output.outputText,{module,exports:module.exports,Error,Date,WikiMetaService:wiki,
      RoleCombatAvatarStat:Role.RoleCombatAvatarStat,DateUtil:{pad2:value=>String(value).padStart(2,'0')},Logger:{warn(){}},UiSurface:{dialogMaterial:()=>undefined},$r:id=>id});
    const instance=new module.exports.Page();Object.assign(instance,{vm:viewModel,attached:true,iconRevision:0,iconSequence:0,challengeColumns:1,moonGridW:0,isWide:false});
    Object.assign(instance,{routeVisible:true,feedbackVersion:0,selectionVersion:0,isLoggedIn:true,currentUid:uid});
    instance.getUIContext=()=>({getPromptAction:()=>({showToast:options=>state.toasts.push(options.message),
      showDialog:async options=>{state.dialogs.push(options);return {index:0};}}),
      getHostContext:()=>({resourceManager:{getStringSync:()=> '攻击地脉镇石'}})});return instance;
  }
  const hardPage=page('HardChallengePage',['loadIcons','onChallengeAreaChange','showMonsterDetails','damageIcon','formatSeconds','hasRankedAvatar','avatarPortrait','shownPeriodId','selectPeriod','selectTab','modeAction','difficultyTitle'],hardVm);
  const rolePage=page('RoleCombatPage',['loadIcons','syncScheduleMeta','statSlots','statLabel','statValue','statIcon','statIconOf','iconNameOf','medalIcon','theaterMode','formatMinutes','moonCols','shownPeriodId','selectPeriod'],roleVm);
  const abyssPage=page('SpiralAbyssPage',['showEnemy','showMechanism','hasRanks','rankListOf','shownPeriodId','selectPeriod','loadIcons','avatarPortrait'],{});
  const snapshot=()=>plain(db.prepare('SELECT * FROM challenge_records ORDER BY kind,schedule_id').all());
  return {db,state,Hard,Role,Period,hardRepo,roleRepo,hardVm,roleVm,hardPage,rolePage,abyssPage,load,snapshot,actorMap,theaterMetadata};
}
function hardPeriod(number,end='2026-12-15T03:59:59+08:00'){
  return {schedule:{schedule_id:5269000+number,start_time:String(Date.parse(number===13?'2026-11-11T10:00:00+08:00':'2026-09-30T10:00:00+08:00')/1000),end_time:String(Date.parse(end)/1000),name:number===13?'鲸波之役':'烁煌之役'},
    single:{has_data:true,best:{difficulty:number===13?3:4,second:58},challenge:[8,21,29].map((second,index)=>({second,
      monster:{name:['浪涛锚定者·常形','铁甲熔火帝皇·常形','蕴光月守宫·常形'][index],level:90,icon:'UI_MonsterIcon_Fixture',desc:['<color=#fff>机制说明</color>','第二行']},
      teams:[{avatar_id:10000042,name:'刻晴',rarity:5,rank:0,level:90}],best_avatar:[{avatar_id:10000042,type:1,dps:[589950,51103,150722][index]},
        {avatar_id:10000042,type:2,dps:[1092133,569220,630768][index]}]}))}};
}
function theaterPeriod(id=31){
  const round=(round_id,is_get_medal,is_tarot=false,tarot_serial_no=0)=>({round_id,is_get_medal,is_tarot,tarot_serial_no,avatars:[],choice_cards:[]});
  return {has_data:true,has_detail_data:true,schedule:{schedule_id:id,start_time:Date.parse('2026-11-01T04:00:00+08:00')/1000,end_time:Date.parse('2026-12-01T03:59:59+08:00')/1000},
    stat:{difficulty_id:5,max_round_id:10,tarot_finished_cnt:2,medal_num:7,coin_num:1335,avatar_bonus_num:1,rent_cnt:3},
    detail:{rounds_data:[...Array.from({length:9},(_,index)=>round(index+1,![1,5,8].includes(index))),round(10,true,true,1),round(10,true,true,2),round(10,true)],
      backup_avatars:[{avatar_id:10000042,avatar_type:1,rarity:5,element:'Electro',level:90},
        {avatar_id:10000002,avatar_type:2,rarity:5,element:'Cryo',level:90},{avatar_id:10000003,avatar_type:3,rarity:4,element:'Anemo',level:90}],
      fight_statisic:{is_show_battle_stats:true,total_use_time:901,max_defeat_avatar:{avatar_id:10000042,value:'7'},max_damage_avatar:{avatar_id:10000042,value:'829770'},
        max_take_damage_avatar:{avatar_id:10000042,value:'30701'},total_coin_consumed:{value:'999999'},shortest_avatar_list:[{avatar_id:10000042,value:'1'}]}}};
}

function offlineRecords(h){
  const Tower=h.load('viewmodel/SpiralAbyssViewModel').SpiralAbyssViewModel;
  h.abyssPage.vm=new Tower();
  const fail=async()=>{throw Error('网络异常（fixture-123）');};
  h.state.onAbyss=fail;h.state.onHard=fail;h.state.onTheater=fail;
  const insert=h.db.prepare('INSERT INTO challenge_records (kind,uid,region,schedule_id,start_time,end_time,raw_json,record_time,total_star) VALUES (?,?,?,?,?,?,?,?,?)');
  return [
    ['abyss',h.abyssPage,123,{schedule_id:123,max_floor:'11-3',total_star:30,is_unlock:true}],
    ['role_combat',h.rolePage,31,theaterPeriod(31)],
    ['hard_challenge',h.hardPage,5269013,{is_unlock:true,data:[hardPeriod(13)]}]
  ].map(([kind,page,id,record])=>({
    kind,page,id,model:page.vm,seed:(stamp=12345)=>insert.run(kind,uid,region,id,100000,200000,JSON.stringify(record),stamp,30)
  }));
}
function enemyComponent(h){
  const source=fs.readFileSync(path.join(root,'components/ChallengeEnemyPortrait.ets'),'utf8').replaceAll('\r\n','\n');
  const logic=source.slice(0,source.indexOf('  build() {')).replace('@Reusable\n@Component\nexport struct','export class')+'}';
  const out=ts.transpileModule(logic,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
  assert.equal(out.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(out.outputText,{exports,Prop(){},State(){},StorageProp:()=>()=>{},Watch:()=>()=>{},$r:id=>id,
    require:id=>{
      if(id==='./MetaIcon')return {MetaIconSource:class{
        constructor(publish,preview){this.publish=publish;assert.equal(preview,true);}
        attach(category,name,size,circular,remote){
          assert.equal(category,'MonsterIcon');assert.match(name,/^UI_MonsterIcon_[A-Za-z0-9_]+$/);
          assert.ok(size===32||size===64);assert.equal(circular,false);assert.equal(remote,false);
          this.publish([{name,size}]);this.current=name;
        }
        detach(){this.current=undefined;}
      }};
      assert.equal(id,'../service/ChallengeEnemyService');return h.load('service/ChallengeEnemyService');
    }});
  return exports.ChallengeEnemyPortrait;
}

(async()=>{
  await test('visible theater and hard challenge enemies share one cold catalog and retain their full names',async()=>{
    const h=harness(),Enemy=enemyComponent(h);
    const empty=new Enemy();empty.fallbackName='Stage';empty.recordedIcon='file:///not-an-enemy.png';
    empty.aboutToAppear();empty.setVisible(true);await turn();
    assert.equal(empty.displayName(),'Stage');assert.equal(h.state.monsterReads,0);
    const hard=h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[hardPeriod(13)]}).data;
    const period=theaterPeriod();
    period.detail.rounds_data[0].enemies=[{name:'无相之雷',level:91,icon:'https://example.invalid/remote.png'}];
    const enemy=h.Role.RoleCombatRoot.dataItemFromJson(period).detail.roundsData[0].enemies[0];
    const actors=[enemy,...hard.single.challenges.map(c=>c.monster)];
    const labels=actors.map(actor=>actor.name);
    const views=actors.map(actor=>{
      const row=new Enemy();row.recordedName=actor.name;row.recordedIcon=actor.icon;row.monsterLevel=actor.level;
      row.aboutToAppear();return row;
    });
    assert.equal(h.state.monsterReads,0);
    for(const row of views)row.setVisible(true);
    await turn();
    assert.equal(h.state.monsterReads,1);
    assert.deepEqual(views.map(row=>row.displayName()),labels);
    const catalog=read('monster_meta.json');
    for(const [index,id] of [401,51346,61701,63021].entries()){
      const icon=catalog.find(item=>item.describeId===id).icon;
      assert.equal(views[index].visual.icon,icon);
      assert.equal(views[index].frames[0].name,icon);
      assert.ok(fs.existsSync(path.resolve(metadata,'../icons/MonsterIcon',icon+'.png')));
      views[index].setVisible(false);views[index].setVisible(true);
    }
    await turn();assert.equal(h.state.monsterReads,1);assert.equal(h.state.theaterFetches+h.state.hardFetches,0);
    h.db.close();
  });

  await test('hard challenge variants preserve the entire title and use only local catalog portraits',async()=>{
    const h=harness(),service=h.load('service/ChallengeEnemyService').ChallengeEnemyService;
    const catalog=read('monster_meta.json'),Enemy=enemyComponent(h);
    const encounters=[['浪涛锚定者·狂飙突噬',25134601],['铁甲熔火帝皇·敕命远征',26170101],['蕴光月守宫·根牙磐错',26302101]];
    const input=hardPeriod(13);
    input.single.challenge.forEach((item,i)=>{
      item.monster.name=encounters[i][0];item.monster.monster_id=i===1?String(encounters[i][1]):encounters[i][1];
      item.monster.icon='https://example.invalid/remote.png';
    });
    const parsed=h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[input]}).data.single.challenges;
    const displays=[];
    for(const [i,[name,id]] of encounters.entries()){
      const monster=parsed[i].monster, expected=catalog.find(entry=>entry.id===id);
      assert.equal(monster.monsterId,id);assert.equal(monster.name,name);
      const row=new Enemy();row.boss=true;row.recordedName=name;row.recordedIcon=monster.icon;row.monsterId=monster.monsterId;
      row.aboutToAppear();row.setVisible(true);await turn();
      assert.equal(row.frames[0].size,64);assert.equal(row.frames[0].name,expected.icon);assert.equal(row.displayName(),name);
      displays.push(row.frames[0].name);
      row.aboutToRecycle();row.aboutToReuse({recordedName:name,boss:true});row.setVisible(true);await turn();
      assert.equal(row.monsterId,0);assert.equal(row.frames[0].name,expected.icon,'old archives can use the unique base name');
      assert.equal((await service.resolve(name,'',0)).icon,'','regular theater rows cannot assume a boss title');
      assert.equal((await service.resolve('',monster.icon,0,id,true)).icon,expected.icon);
      assert.equal((await service.resolve(name,'',0,expected.describeId,true)).name,name);
      row.aboutToDisappear();
    }
    assert.equal(new Set(displays).size,3);assert.equal(h.state.monsterReads,1);
    for(const other of ['草史莱姆·狂飙突噬','浪涛锚定者·','浪涛锚定者·abc.png','浪涛锚定·狂飙突噬']){
      assert.equal((await service.resolve(other,'',0,0,true)).icon,'');
    }
    assert.equal((await service.resolve(encounters[0][0],'',0,encounters[1][1],true)).icon,'');
    assert.equal((await service.resolve('',displays[2],0,encounters[1][1],true)).icon,'');
    const base=catalog.find(entry=>entry.id===encounters[0][1]);
    h.state.monsterRows=[base,{...base,icon:displays[1]}];
    assert.equal((await service.resolve(encounters[0][0],'',1,base.id,true)).icon,'');
    for (const value of [0,-1,4294967296,1.5,'not a number',undefined]){
      input.single.challenge[0].monster.monster_id=value;
      const m=h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[input]}).data.single.challenges[0].monster;
      assert.equal(m.monsterId,0);
    }
    h.db.close();
  });

  await test('ambiguous enemy names never guess a portrait and untrusted image paths never enter the result',async()=>{
    const h=harness(),service=h.load('service/ChallengeEnemyService').ChallengeEnemyService;
    const ambiguous='无相之水·召唤物',icon='UI_MonsterIcon_Slime_Rock_02';
    assert.equal((await service.resolve(ambiguous,'',0)).icon,'');
    assert.equal((await service.resolve(ambiguous,icon+'.png',0)).icon,icon);
    for(const raw of ['https://example.invalid/'+icon+'.png','file:///private/'+icon+'.png',
      '../'+icon,icon+'?x=1','UI_MonsterIcon_NotListed','UI_AvatarIcon_Hutao']){
      assert.equal((await service.resolve(ambiguous,raw,0)).icon,'');
    }
    for(const name of ['无相之','水史莱姆·任意后缀','敌人名称非常长且未收录']){
      assert.deepEqual(plain(await service.resolve(name,'',0)),{name,icon:''});
    }
    assert.equal(h.state.monsterReads,1);h.db.close();
  });

  await test('rebinding enemies, changing language and leaving a period reject late results and permit local retry',async()=>{
    const h=harness(),Enemy=enemyComponent(h),row=new Enemy(),old=deferred();
    const base=read('monster_meta.json').find(item=>item.describeId===61701);
    const translated=read('locale_en.json').files['monster_meta.json'].find(item=>item.describeId===61701);
    const english={...base,name:translated.name,canonicalName:base.name};
    h.state.monsterGate=old;row.recordedName='无相之雷';row.aboutToAppear();row.setVisible(true);
    assert.equal(h.state.monsterReads,1);row.aboutToRecycle();
    row.aboutToReuse({recordedName:base.name,monsterLevel:90,boss:true,routeVisible:false});
    row.setVisible(true);row.localeVersion=1;row.resetEnemy();assert.equal(h.state.monsterReads,1);
    h.state.monsterGate=undefined;h.state.monsterRows=[english];
    row.routeVisible=true;row.syncEnemy();await turn();
    assert.equal(row.displayName(),'Emperor of Fire and Iron');assert.equal(row.visual.icon,base.icon);
    assert.equal(row.frames[0].size,64);
    old.resolve([base]);await turn();
    assert.equal(row.displayName(),translated.name);assert.equal(h.state.monsterReads,2);
    const late=deferred();h.state.monsterGate=late;row.localeVersion++;row.resetEnemy();
    assert.equal(row.frames.length,0);assert.equal(row.source.current,undefined);
    row.aboutToDisappear();late.resolve([base]);await turn();assert.equal(row.visual,undefined);
    row.aboutToReuse({recordedName:base.name});assert.equal(row.boss,false);assert.equal(row.monsterLevel,0);
    h.state.monsterGate=undefined;h.state.monsterRows=[];row.localeVersion++;row.resetEnemy();
    row.setVisible(true);await turn();assert.equal(row.visual,undefined);assert.equal(row.displayName(),base.name);
    h.state.monsterRows=[base];row.setVisible(false);row.setVisible(true);await turn();
    assert.equal(row.visual.icon,base.icon);assert.equal(h.state.monsterReads,5);h.db.close();
  });

  await test('heraldry is separate from difficulty, tarot progress and earned round medals',()=>{
    const h=harness(),page=h.rolePage.constructor,parse=h.Role.RoleCombatRoot.dataItemFromJson;
    const original=theaterPeriod();
    assert.equal(parse(original).stat.heraldry,undefined);
    for(const value of [null,false,'',-1,2.5,6,'unknown']){
      const item=parse({...original,stat:{...original.stat,heraldry:value}});
      assert.equal(item.stat.heraldry,undefined);assert.equal(item.stat.difficultyId,5);
    }
    assert.equal(parse({detail:{detail_stat:{heraldry:'0'}}}).stat.heraldry,0);
    for(const [i,key] of ['easy','normal','hard','visionary','lunar'].entries()){
      const stat={...original.stat,heraldry:String(i+1)};
      const item=parse({...original,stat});
      assert.equal(item.stat.heraldry,i+1);assert.equal(item.stat.difficultyId,5);
      assert.equal(item.stat.medalNumber,7);assert.equal(item.stat.tarotFinishedCount,2);
      assert.equal(page.theaterMode(item.stat.heraldry),'app.string.'+
        (key==='lunar'?'ui_model_intrinsic_role_combat_difficulty_level_lunar':'challenge_theater_'+key));
      assert.equal(h.Role.RoleCombatRoot.historySummary({stat}).stat.heraldry,i+1);
    }
    h.db.close();
  });

  await test('Abyss offline chambers keep both gadget descriptions, monster level and independent wave targets',async()=>{
    const h=harness(),tower=h.load('service/TowerMetadataService').TowerMetadataService;
    await tower.preload();
    const chamber=tower.wavesOf(1,11,3);
    assert.equal(chamber.monsterLevel,91);
    assert.equal(chamber.upperGadget.name,'元素试炼仪·冰');
    assert.equal(chamber.lowerGadget.name,'元素试炼仪·雷');
    assert.match(chamber.upperGadget.description,/。\n运作时.*冰元素增幅：\n-/);
    assert.doesNotMatch(chamber.lowerGadget.description,/<br|<color|<\/color>/i);
    assert.equal(tower.wavesOf(1,11,1).upperGadget.name,'');
    assert.equal(tower.wavesOf(999999,11,3).lowerGadget.description,'');
    // Some published packs do not yet assign affixes. Exercise Windows TowerMonster fields separately.
    const monsters=tower.toWaveViews([{Type:1,Monsters:[
      {Id:30101,Count:2,AttackMonolith:true,Affixes:[{Name:'词缀',Description:'甲<br/><color=#fff>乙</color>\\n丙'}]},
      {Id:30101,Count:1},{Id:999999999,Count:4,Affixes:null},
    ]}],91)[0].monsters;
    assert.equal(monsters.length,3);assert.equal(monsters[0].name,monsters[1].name);
    assert.equal(monsters[0].affixes[0].description,'甲\n乙\n丙');
    assert.equal(monsters[1].attackMonolith,false);assert.equal(monsters[1].affixes.length,0);
    assert.equal(monsters[2].count,4);assert.equal(monsters[2].icon,'');
    h.abyssPage.showEnemy(monsters[0],91);h.abyssPage.showEnemy(monsters[1],91);
    assert.equal(h.state.dialogs[0].title,monsters[0].name);
    assert.equal(h.state.dialogs[0].message,'Lv. 91  ×2\n\n攻击地脉镇石\n\n词缀\n甲\n乙\n丙');
    assert.equal(h.state.dialogs[1].message,'Lv. 91  ×1');h.db.close();
  });
  await test('late completion of an earlier A-B-A selection cannot clear the pending period or resync a stale detail',async()=>{
    const h=harness();
    for(const page of [h.rolePage,h.hardPage,h.abyssPage]) {
      const requests=[],synced=[];
      Object.assign(page,{currentUid:uid,pendingPeriodId:0,selectionVersion:0,scrollDetailToTop(){},
        syncScheduleMeta(){synced.push('theater');},syncEntry(){synced.push('hard');}});
      page.vm.loadFromHistory=(owner,id)=>{assert.equal(owner,uid);const gate=deferred();requests.push({id,gate});return gate.promise;};
      page.selectPeriod(31);page.selectPeriod(30);page.selectPeriod(31);
      assert.deepEqual(requests.map(req=>req.id),[31,30,31]);
      requests[0].gate.resolve();requests[1].gate.resolve();await turn();
      assert.equal(page.pendingPeriodId,31);assert.equal(synced.length,0);
      requests[2].gate.resolve();await turn();assert.equal(page.pendingPeriodId,0);
      assert.deepEqual(synced,page===h.rolePage?['theater']:[],'only Theater needs a separate schedule lookup');
    }
    h.db.close();
  });
  await test('offline startup skips a mismatched schedule in all three archives without rewriting records',async()=>{
    const h=harness(),abyssRepo=h.load('data/repo/SpiralAbyssRepo').SpiralAbyssRepo;
    const abyssVm=new (h.load('viewmodel/SpiralAbyssViewModel').SpiralAbyssViewModel)();
    const abyss={schedule_id:1,max_floor:'11-3',is_unlock:true,damage_rank:[null,{avatar_id:0,value:88}],
      take_damage_rank:[{avatar_id:10000042,value:23}]};
    for(const id of [1,2]){
      await abyssRepo.saveHistory(uid,region,id,100000,200000,20,JSON.stringify({retcode:0,data:abyss}));
      await h.hardRepo.saveHistory(uid,region,5269010+id,100000,200000,JSON.stringify({data:[hardPeriod(11)]}));
      await h.roleRepo.saveHistory(uid,region,29+id,100000,200000,JSON.stringify(theaterPeriod(30)));
    }
    const before=h.snapshot();
    await abyssVm.initialize(uid);await h.hardVm.initialize(uid);await h.roleVm.initialize(uid);
    assert.equal(abyssVm.abyss.scheduleId,1);assert.equal(h.hardVm.scheduleId,5269011);assert.equal(h.roleVm.current().schedule.scheduleId,30);
    h.abyssPage.vm=abyssVm;assert.equal(h.abyssPage.hasRanks(),true);
    assert.equal(h.abyssPage.rankListOf(2).length,0);assert.equal(h.abyssPage.rankListOf(3)[0].value,23);
    for(const [model,id] of [[abyssVm,2],[h.hardVm,5269012],[h.roleVm,31]]){
      const period=model.history.find(item=>item.scheduleId===id);assert.equal(period.hasRecord,false);
      assert.equal(period.summary,'');await model.loadFromHistory(uid,id);
    }
    assert.equal(abyssVm.publishedOnly,true);assert.equal(h.abyssPage.hasRanks(),false);
    assert.equal(h.hardVm.single.hasData,false);assert.equal(h.roleVm.current().hasData,false);
    assert.deepEqual(h.snapshot(),before);assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('read-only imports open without login, isolate online scores and read only the selected UID, region and kind',async()=>{
    const h=harness(),Service=h.load('service/ChallengeArchiveService').ChallengeArchiveService;
    const Archive=h.load('model/ChallengeArchive').ChallengeArchive;
    const put=h.db.prepare('INSERT INTO challenge_records (kind,uid,region,schedule_id,start_time,end_time,raw_json,record_time,total_star) VALUES (?,?,?,?,?,?,?,?,?)');
    const uidB='500000001';
    const types=[
      ['abyss','SpiralAbyss',1,id=>JSON.stringify({retcode:0,data:{schedule_id:id,max_floor:'11-3',total_star:30,is_unlock:true}}),m=>m.abyss?.scheduleId],
      ['role_combat','RoleCombat',30,id=>JSON.stringify(theaterPeriod(id)),m=>m.current()?.schedule.scheduleId],
      ['hard_challenge','HardChallenge',5269010,id=>JSON.stringify({is_unlock:true,data:[hardPeriod(id-5269000)]}),m=>m.scheduleId],
    ];
    for(const [kind,,first,encode] of types){
      const insert=(id,owner,server,stamp,json=encode(id))=>put.run(kind,owner,server,id,100000,200000,json,stamp,30);
      insert(first,uid,region,0);insert(first+1,uid,region,0);
      insert(first+2,uid,region,1234567890);
      insert(first+3,uid,'cn_qd01',0);
      insert(first+4,uidB,'cn_qd01',0);
      insert(first+5,'600000001','os_usa',0);
      insert(first+6,'0000',region,0);
      insert(first+7,'100000002',region,987654321);
      insert(first+8,uid,region,0,'malformed');
      insert(first+9,uid,region,0,encode(first));
    }
    h.state.selectedUid='';
    assert.deepEqual(Array.from(await Service.list('unsupported')),[]);
    assert.equal(h.state.reads.length,0);
    const before=h.snapshot();
    for(const [kind,name,first,,selected] of types){
      const rows=await Service.list(kind);
      assert.match(h.state.reads.at(-1),/GROUP BY uid, region/);
      assert.doesNotMatch(h.state.reads.at(-1),/raw_json/);
      assert.deepEqual(Array.from(rows,r=>[r.kind,r.uid,r.region,r.count]),[[kind,uid,region,4],[kind,uidB,'cn_qd01',1]]);
      const VM=h.load('viewmodel/'+name+'ViewModel')[name+'ViewModel'];
      const record=new VM(rows[0]);
      await record.initialize('');
      assert.equal(record.message,'');
      assert.deepEqual(Array.from(record.history,p=>p.scheduleId),[first+1,first],name);
      assert.equal(selected(record),first+1);
      await record.loadFromHistory(uidB,first);
      assert.equal(selected(record),first,'a login argument cannot redirect an archive');
      const queries=h.state.reads.length;
      await record.loadFromHistory(uid,first+2);
      await record.loadFromHistory(uid,first+9);
      assert.equal(h.state.reads.length,queries);
      assert.equal(selected(record),first);
      h.state.selectedUid=uid;
      await record.load(uid);
      await record.backToLive(uid);
      if(kind==='abyss')await record.switchSchedule(uid,2);
      if(kind==='hard_challenge')await record.loadPopularity(uid);
      assert.equal(record.message,'');assert.equal(selected(record),first);
      assert.equal(h.state.reads.length,queries);
      const second=new VM(rows[1]);await second.initialize(uid);
      assert.equal(selected(second),first+4);
      assert.equal(second.history.length,1);
      for(const invalid of [new Archive('other',uid,region,1),new Archive(kind,uid,'cn_qd01',1),
        new Archive(kind,'600000001','os_usa',1),new Archive(kind,uid,region,0)]){
        const bad=new VM(invalid);const start=h.state.reads.length;await bad.initialize(uid);await bad.load(uid);
        assert.equal(h.state.reads.length,start);assert.equal(bad.history.length,0);
      }
      h.state.selectedUid='';
    }
    assert.equal(h.state.captures,0,'read-only view never looks up a login');
    assert.equal(h.state.hardFetches+h.state.theaterFetches+h.state.popularityRequests.length,0);
    assert.deepEqual(h.snapshot(),before);
    // An online refresh can replace the row between listing and selection.
    for(const [kind,name,first,,selected] of types){
      const [archive]=await Service.list(kind);
      const current=new (h.load('viewmodel/'+name+'ViewModel')[name+'ViewModel'])(archive);
      await current.initialize('');
      h.db.prepare('UPDATE challenge_records SET record_time=1 WHERE kind=? AND uid=? AND region=? AND schedule_id=?')
        .run(kind,uid,region,first);
      await current.loadFromHistory('',first);
      assert.equal(selected(current),first+1);
      assert.ok(current.message.length>0);
      assert.match(h.state.reads.at(-1),/record_time=\?/);
    }
    assert.equal(h.state.openSets,h.state.closedSets);
    h.db.close();
  });

  await test('theater blessings keep their level and best description without fetching imported images',async()=>{
    const h=harness(),record=theaterPeriod(),remote='https://example.invalid/blessing.png';
    const round=record.detail.rounds_data[0];
    round.choice_cards=[{name:'卡牌',icon:remote}];
    round.splendour_buff={buffs:[
      {id:1,level:3,icon:remote,desc:'备用',level_effect:[{desc:'一级\\n持续'},null,{desc:' '},{desc:'二级'}]},
      {id:2,level:'2',desc:'原有\\n说明',level_effect:[]},
      {id:3,level:1,icon:remote,desc:'旧档'},
      {id:4,level:-1,desc:'保留',level_effect:[{},null,{desc:'\\n '},{desc:42}]},
      null,{id:5,level:1.5,icon:'http-not-a-url',desc:'保留',level_effect:{}}
    ]};
    h.db.prepare('INSERT INTO challenge_records VALUES (?,?,?,?,?,?,?,?,?)')
      .run('role_combat',uid,region,31,100000,200000,JSON.stringify(record),0,0);
    h.state.selectedUid='';
    const [archive]=await h.load('service/ChallengeArchiveService').ChallengeArchiveService.list('role_combat');
    const view=new (h.load('viewmodel/RoleCombatViewModel').RoleCombatViewModel)(archive);
    await view.initialize('');
    const loaded=view.current().detail.roundsData[0],buffs=loaded.splendourBuffs;
    assert.deepEqual(Array.from(buffs,b=>[b.level,b.desc]),[
      [3,'一级\n持续\n二级'],[2,'原有\n说明'],[1,'旧档'],[0,'保留'],[0,'保留']
    ]);
    assert.deepEqual(Array.from(buffs,b=>b.canLoadIcon(false)),[true,false,true,false,false]);
    assert.ok([...buffs,...loaded.choiceCards].every(b=>!b.canLoadIcon(view.archive!==undefined)));
    assert.equal(buffs[0].icon,remote,'the display policy does not rewrite an archive');
    assert.equal(h.state.theaterFetches,0);
    const page=fs.readFileSync(path.join(root,'pages/RoleCombatPage.ets'),'utf8');
    const rows=page.slice(page.indexOf('ForEach(round.splendourBuffs'),page.indexOf('if (round.choiceCards.length'));
    assert.match(rows,/if \(buff\.canLoadIcon\(this\.vm\.archive !== undefined\)\) \{\s+Image\(buff\.icon\)[\s\S]*?\} else \{\s+Text\('◆'\)[\s\S]*?\}\s+if \(buff\.level > 0\)/);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });

  await test('archive picker rejects stale menu choices, failed reads and detached page responses',async()=>{
    const h=harness();
    const repo=h.load('data/repo/ChallengeArchiveRepo').ChallengeArchiveRepo;
    const Archive=h.load('model/ChallengeArchive').ChallengeArchive;
    const chooser=new (h.load('viewmodel/ChallengeArchiveViewModel').ChallengeArchiveViewModel)();
    const old=deferred(),queue=[old.promise];
    const first=new Archive('role_combat',uid,region,2);
    repo.groups=async()=>queue.length?queue.shift():[first];
    const pending=chooser.refresh('abyss');await chooser.refresh('role_combat');
    const version=chooser.revision;
    old.resolve([new Archive('abyss',uid,region,4)]);await pending;
    assert.equal(chooser.select(first,version),first);
    assert.equal(chooser.select(new Archive('abyss',uid,region,2),version),undefined);
    await chooser.refresh('role_combat');assert.equal(chooser.select(first,version),undefined);
    const late=deferred();queue.push(late.promise);
    const reloading=chooser.refresh('role_combat');chooser.invalidate();late.resolve([first]);await reloading;
    assert.equal(chooser.rows.length,0);
    repo.groups=async()=>{throw Error('unavailable');};
    await chooser.refresh('role_combat');assert.equal(chooser.failed,true);
    assert.equal(chooser.rows.length,0);
    h.db.prepare('INSERT INTO challenge_records VALUES (?,?,?,?,?,?,?,?,?)')
      .run('role_combat',uid,region,31,100000,200000,JSON.stringify(theaterPeriod()),0,0);
    const view=new (h.load('viewmodel/RoleCombatViewModel').RoleCombatViewModel)(first);
    const gate=deferred();h.state.scheduleGate=gate;const start=view.initialize('');await turn();
    view.invalidate();gate.resolve();await start;
    assert.equal(view.history.length,0);assert.equal(view.current(),undefined);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });

  await test('offline refresh racing first paint reads the same local owner once and leaves usable details alone',async()=>{
    const h=harness(),service=h.load('service/ChallengeArchiveService').ChallengeArchiveService;
    const periods=service.periods;
    for(const {kind,page,id,model,seed} of offlineRecords(h)){
      seed();
      const before=h.snapshot(),entered=deferred(),gate=deferred();
      let calls=0;
      service.periods=async(...args)=>{
        if(++calls===1){entered.resolve();await gate.promise;}
        return periods(...args);
      };
      const opening=model.initialize(uid);
      await entered.promise;
      await page.refreshData(false);
      assert.equal(calls,2,kind+' makes one recovery read');
      assert.equal(model.hasRecord(),true);
      assert.equal(page.shownPeriodId(),id);
      assert.equal(model.refreshFailed,true);
      assert.match(model.message,/fixture-123/);
      assert.equal(page.failureLabel(),'app.string.announcement_retained');
      const previous=model.recordVersion,rows=model.history;
      gate.resolve();await opening;
      assert.equal(model.recordVersion,previous);
      assert.equal(h.state.toasts.length,0,'automatic retry is quiet');
      await page.refreshData(true);
      assert.deepEqual(h.state.toasts.splice(0),['app.string.announcement_retained']);
      assert.equal(calls,2,'do not re-read the stored timeline on a routine failure');
      assert.equal(model.history,rows);
      assert.equal(model.recordVersion,previous);
      assert.equal(page.shownPeriodId(),id);
      assert.deepEqual(h.snapshot(),before);
      service.periods=periods;
    }
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('empty or preview-only records allow retry without a toast and stale actions cannot restart a read',async()=>{
    const h=harness();
    h.state.now=Date.parse('2026-11-18T10:00:00+08:00');
    for(const {page,model,id,seed} of offlineRecords(h)){
      await page.refreshData(true);
      assert.equal(model.hasRecord(),false);
      assert.equal(page.failureLabel(),'app.string.widget_failed');
      assert.equal(h.state.toasts.length,0);
      const stale=page.retryRecord();
      page.routeVisible=false;page.onRouteVisibility();page.routeVisible=true;
      const load=model.load.bind(model);
      let pending,calls=0;
      model.load=owner=>{calls++;return pending=load(owner);};
      stale();assert.equal(calls,0);
      const retry=page.retryRecord();
      retry();retry();
      assert.equal(calls,1);
      await pending;await turn();
      assert.equal(h.state.toasts.length,0);
      seed();
      await model.initialize(uid);
      assert.equal(model.hasRecord(),true);
      assert.equal(page.shownPeriodId(),id);
      assert.equal(model.refreshFailed,false);
      assert.equal(model.message,'');
      retry();assert.equal(calls,1);
    }
    h.db.close();
  });
  await test('signed-out viewers retry an imported archive locally without exposing signed-in history',async()=>{
    const h=harness(),Service=h.load('service/ChallengeArchiveService').ChallengeArchiveService;
    const original=Service.periods,Archive=h.load('model/ChallengeArchive').ChallengeArchive;
    h.state.selectedUid='';
    for(const {kind,page,model,id,seed} of offlineRecords(h)){
      const reads=h.state.reads.length;
      await model.initialize(uid);
      assert.equal(h.state.reads.length,reads,'a former login cannot acquire a local owner');
      assert.equal(model.hasRecord(),false);
      seed(0);
      const archive=new Archive(kind,uid,region,1),record=new model.constructor(archive);
      Object.assign(page,{isLoggedIn:false,currentUid:'',vm:record});
      Service.periods=async()=>{throw Error('local database unavailable');};
      await record.initialize('');
      assert.equal(record.refreshFailed,false);
      assert.equal(page.failureLabel(),'app.string.challenge_read_failed');
      const captures=h.state.captures;
      const retry=page.retryRecord();
      Service.periods=original;
      let pending;
      const initialize=record.initialize.bind(record);
      record.initialize=value=>pending=initialize(value);
      retry();assert.ok(pending);await pending;await turn();
      assert.equal(page.shownPeriodId(),id);
      assert.equal(record.hasRecord(),true);
      assert.equal(record.message,'');
      await page.refreshData(true);
      assert.equal(h.state.captures,captures,'import retry never looks up a session');
    }
    assert.equal(h.state.hardFetches+h.state.theaterFetches+h.state.popularityRequests.length,0);
    assert.equal(h.state.toasts.length,0);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('refresh notices expire after an intervening period, window, owner or foreground change',async()=>{
    const h=harness();
    for(const {page,model,seed} of offlineRecords(h)){
      seed();await model.initialize(uid);
      for(const reason of ['period','hidden','reopened','replaced','detached']){
        const gate=deferred();
        model.load=async()=>{await gate.promise;model.refreshFailed=true;model.message='network details';};
        const work=page.refreshData(true);
        if(reason==='period')page.selectionVersion++;
        if(reason==='hidden'||reason==='reopened'){
          page.routeVisible=false;page.onRouteVisibility();
          if(reason==='reopened')page.routeVisible=true;
        }
        if(reason==='replaced')page.vm=new model.constructor();
        if(reason==='detached')page.attached=false;
        gate.resolve();await work;
        assert.equal(h.state.toasts.length,0,reason);
        Object.assign(page,{vm:model,attached:true,routeVisible:true});
      }
    }
    h.db.close();
  });
  await test('a signed-out or changed owner cannot publish a late local fallback',async()=>{
    const h=harness(),Service=h.load('service/ChallengeArchiveService').ChallengeArchiveService;
    const original=Service.periods;
    for(const {model,seed} of offlineRecords(h)){
      h.state.selectedUid=uid;seed();
      const gate=deferred(),entered=deferred();
      Service.periods=async(...args)=>{entered.resolve();await gate.promise;return original(...args);};
      const work=model.load(uid);
      await entered.promise;
      h.state.selectedUid='';h.state.revision++;
      gate.resolve();await work;
      assert.equal(model.history.length,0);
      assert.equal(model.hasRecord(),false);
      assert.equal(model.loading,false);
      assert.equal(model.message,'');
    }
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('archive pages keep local inspection independent of refresh, insights, popularity and external images',()=>{
    const h=harness(),remote='https://example.invalid/portrait.png';
    const entry={archive:{uid},history:[{}]};
    h.abyssPage.iconRevision=1;
    h.abyssPage.vm=entry;h.rolePage.vm=entry;h.hardPage.vm=entry;
    assert.equal(h.abyssPage.avatarPortrait(999999999,remote),'');
    assert.equal(h.abyssPage.avatarPortrait(10000042,remote),h.actorMap.get(10000042).icon);
    assert.equal(h.hardPage.avatarPortrait({avatarId:9999,name:'',image:remote}),'');
    assert.equal(h.hardPage.damageIcon({avatarId:9999,name:'',image:remote}),'');
    assert.equal(h.rolePage.constructor.statIconOf({avatarId:9999,icon:remote},true),'');
    h.hardPage.scrollDetailToTop=()=>{};
    h.hardPage.selectTab(true);assert.equal(h.state.popularityRequests.length,0);
    for(const page of ['RoleCombat','HardChallenge','SpiralAbyss']){
      const src=fs.readFileSync(path.join(root,'pages/'+page+'Page.ets'),'utf8');
      assert.doesNotMatch(src,/Text\(this\.vm\.(?:message|popularityError)\)|\.toast\(vm\.message/);
      assert.match(src,/this\.failureNotice\(\)\s+this\.periodPanels\(\)/);
      assert.match(src,/\.onClick\(this\.retryRecord\(\)\)/);
      assert.match(src,/!this\.vm\.refreshFailed \|\| !this\.vm\.hasRecord\(\)/);
      assert.match(src,/ChallengeArchivePicker\(\{/);assert.match(src,/if \(!this\.isLoggedIn && this\.vm\.archive === undefined\)/);
      assert.match(src,/this\.vm\.archive === undefined && RiskUiHelper\.hasPendingChallenge\(\)/);
      assert.match(src,/this\.archives\.invalidate\(\)/);
      assert.match(src,/imported: this\.vm\.archive !== undefined/);
      const back=method(src,'onBackPress');
      assert.match(back,/this\.showPeriods\(\)[\s\S]*this\.changeSource\(\)/);
      const copy=fs.readFileSync(path.join(root,'viewmodel/'+page+'ViewModel.ets'),'utf8');
      const m=method(copy,'load');
      assert.ok(m.indexOf('if (this.archive !== undefined) { return; }')>=0);
      assert.ok(m.indexOf('if (this.archive')<m.indexOf('ChallengeSession.capture'));
    }
    const actions=fs.readFileSync(path.join(root,'components/ChallengePeriodRail.ets'),'utf8');
    assert.match(actions,/if \(this\.split && !this\.imported\)/);
    assert.match(actions,/if \(!this\.imported && this\.refreshEnabled\)/);
    h.db.close();
  });

  await test('period lists skip battle tree reconstruction while full history keeps all details',()=>{
    const h=harness(),Abyss=h.load('model/SpiralAbyss').SpiralAbyssData;
    const abyss={schedule_id:20,max_floor:'12-3',get floors(){throw Error('unexpected floor decode');}};
    assert.equal(Abyss.historyFloor(abyss),'12-3');
    assert.equal(Abyss.historyFloor({retcode:0,data:abyss}),'12-3');
    const theater=theaterPeriod(),summary=h.Role.RoleCombatRoot.historySummary(theater);
    assert.equal(summary.stat.medalNumber,7);assert.equal(summary.stat.tarotFinishedCount,2);
    assert.equal(summary.detail.roundsData.length,0);assert.equal(summary.detail.backupAvatars.length,0);
    assert.equal(h.Role.RoleCombatRoot.dataItemFromJson(theater).detail.roundsData.length,12);
    const hard={is_unlock:true,data:[hardPeriod(13)]},entry=h.Hard.HardChallengeRoot.historySummary(hard);
    assert.equal(entry.single.best.second,58);assert.equal(entry.single.challenges.length,0);
    assert.equal(h.Hard.HardChallengeRoot.fromJson(hard).data.single.challenges.length,3);
  });
  await test('insights issue one query per challenge family, skip corrupt records and keep each difficulty’s most recent 12',async()=>{
    const h=harness();
    const put=h.db.prepare('INSERT INTO challenge_records(kind,uid,region,schedule_id,start_time,end_time,raw_json,record_time,total_star) VALUES(?,?,?,?,?,?,?,?,?)');
    for(let i=1;i<=30;i++){
      const hard=hardPeriod(i);hard.single.best.difficulty=i%2?3:5;hard.single.best.second=i+10;
      put.run('hard_challenge',uid,region,hard.schedule.schedule_id,i,0,JSON.stringify({data:[hard]}),0,0);
      put.run('abyss',uid,region,i,i,0,'large unrelated battle details',0,i);
      const theater=theaterPeriod(i);theater.stat.medal_num=i;
      put.run('role_combat',uid,region,i,i,0,JSON.stringify(theater),0,0);
    }
    put.run('abyss','100000009',region,50,50,0,'{}',0,50);
    put.run('hard_challenge',uid,region,5269041,41,0,'broken',0,0);
    put.run('role_combat',uid,region,31,31,0,JSON.stringify(theaterPeriod(23)),0,0);
    put.run('role_combat',uid,region,32,32,0,'broken',0,0);
    const service=h.load('service/AccountInsightsService').AccountInsightsService.getInstance();
    const bundle=await service.build(uid);
    assert.deepEqual(Array.from(bundle.failedSources),['幻想真境剧诗','幽境危战']);
    assert.equal(h.state.reads.length,3);
    assert.doesNotMatch(h.state.reads[0],/raw_json|SELECT \*/);assert.match(h.state.reads[0],/LIMIT 12/);
    assert.match(h.state.reads[1],/^SELECT schedule_id,start_time,raw_json FROM .* ORDER BY schedule_id DESC$/);
    assert.match(h.state.reads[2],/^SELECT schedule_id,start_time,raw_json FROM .* ORDER BY schedule_id DESC$/);
    assert.equal(h.state.openSets,h.state.closedSets);
    assert.equal(bundle.series.length,4);
    const values=i=>Array.from(bundle.series[i].points,p=>p.value);
    assert.deepEqual(values(0),Array.from({length:12},(_,i)=>19+i));
    assert.deepEqual(values(1),Array.from({length:12},(_,i)=>19+i));
    assert.deepEqual(values(2),Array.from({length:12},(_,i)=>17+i*2));
    assert.deepEqual(values(3),Array.from({length:12},(_,i)=>18+i*2));
    assert.equal(bundle.series[2].difficulty,3);assert.equal(bundle.series[3].difficulty,5);
  });
  await test('theater insights stop after 12 valid periods, retaining real zeroes and excluding missing medals',async()=>{
    const h=harness();
    const put=h.db.prepare('INSERT INTO challenge_records(kind,uid,region,schedule_id,start_time,end_time,raw_json,record_time) VALUES(?,?,?,?,?,?,?,?)');
    const add=(id,stat,hasData=true,owner=uid,server=region)=>{
      const data={has_data:hasData,schedule:{schedule_id:id},stat};
      put.run('role_combat',owner,server,id,id,0,JSON.stringify(data),0);
    };
    for(let i=1;i<=14;i++)add(i,{medal_num:i});
    add(15,{medal_num:'0'});add(16,{medal_num:0});add(17,{});add(18,{medal_num:'invalid'});
    add(19,{medal_num:1},false);add(20,{medal_num:-1});add(21,undefined);
    add(22,{medal_num:99},true,'100000003');add(23,{medal_num:99},true,uid,'cn_qd01');
    const before=h.snapshot(),seen=[];
    const parse=h.Role.RoleCombatRoot.historySummary;
    h.Role.RoleCombatRoot.historySummary=data=>{seen.push(data.schedule.schedule_id);return parse(data);};
    const insights=h.load('service/AccountInsightsService').AccountInsightsService;
    const bundle=await insights.getInstance().build(uid);
    assert.deepEqual(seen,Array.from({length:17},(_,i)=>21-i));
    assert.deepEqual(plain(bundle.failedSources),['幻想真境剧诗']);
    assert.deepEqual(plain(bundle.series[0].points.map(p=>p.value)),[5,6,7,8,9,10,11,12,13,14,0,0]);
    const summary=JSON.parse(insights.anonymousJson(bundle)).series[0].summary;
    assert.equal(summary.latest,0);assert.equal(summary.latest_change_from_previous,0);
    assert.equal(h.state.reads.length,3);assert.equal(h.state.openSets,h.state.closedSets);
    assert.deepEqual(h.snapshot(),before);
    await assert.rejects(h.roleRepo.visitHistory(uid,region,()=>{throw Error('stop');}),/stop/);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('theater insights keep empty history distinct from unreadable or missing medal counts',async()=>{
    const h=harness(),service=h.load('service/AccountInsightsService').AccountInsightsService.getInstance();
    await h.roleRepo.saveHistory(uid,region,1,0,0,JSON.stringify({has_data:false,schedule:{schedule_id:1}}));
    const empty=await service.build(uid);
    assert.equal(empty.series.length,0);assert.equal(empty.failedSources.length,0);
    await h.roleRepo.saveHistory(uid,region,2,0,0,JSON.stringify({has_data:true,schedule:{schedule_id:2},stat:{medal_num:null}}));
    const missing=await service.build(uid);
    assert.equal(missing.series.length,0);assert.deepEqual(plain(missing.failedSources),['幻想真境剧诗']);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('merge uses one complete, matching schedule window and never splices individual endpoints',()=>{
    const h=harness(),Period=h.Period;
    const from=Date.parse('2026-11-01T04:00:00+08:00'),until=Date.parse('2026-12-01T03:59:59+08:00');
    const input=Object.assign(Period.recorded(31,from+86400000,until-86400000,0,33),{name:'record',summary:'result'});
    const schedule=new Period(31,from,until,'published');
    const saved=plain([input,schedule]);
    const row=Period.merge([input],[schedule])[0];
    assert.deepEqual([row.startTime,row.endTime,row.name,row.hasRecord,row.recordTime,row.totalStar,row.summary],
      [from,until,'published',true,0,33,'result']);
    assert.deepEqual(plain([input,schedule]),saved);
    for(const pair of [[0,until],[from,0],[from,from],[until,from],[NaN,until],[from,Infinity],
      [from,Number.MAX_SAFE_INTEGER],[until+86400000,until+172800000]]){
      const display=Period.merge([input],[new Period(31,...pair)])[0];
      assert.deepEqual([display.startTime,display.endTime],[input.startTime,input.endTime]);
    }
    for(const pair of [[0,until-60000],[from+60000,0],[0,0]]){
      const partial=Period.merge([Period.recorded(31,...pair,12)],[schedule])[0];
      assert.deepEqual([partial.startTime,partial.endTime],[from,until]);
    }
    const unrelated=Period.merge([input],[new Period(32,from,until)]);
    assert.deepEqual(Array.from(unrelated,r=>[r.scheduleId,r.hasRecord,r.startTime,r.endTime]),
      [[32,false,from,until],[31,true,input.startTime,input.endTime]]);
    const invalid=Period.merge([],[new Period(30,until,from)])[0];
    assert.equal(Period.detailedRange(invalid.startTime,invalid.endTime),'');
    assert.equal(Period.dateTime(Number.MAX_SAFE_INTEGER),'');
    assert.equal(Period.merge([new Period(31,0,0)],[schedule])[0].hasRecord,false);
    h.db.close();
  });
  await test('Abyss and Theater use the published calendar for imported periods while retaining the raw windows',async()=>{
    const h=harness(),Archive=h.load('service/ChallengeArchiveService').ChallengeArchiveService;
    const insert=h.db.prepare('INSERT INTO challenge_records(kind,uid,region,schedule_id,start_time,end_time,raw_json,record_time,total_star) VALUES(?,?,?,?,?,?,?,0,?)');
    const from=Date.parse('2026-11-18T04:00:00+08:00'),end=Date.parse('2026-11-29T03:59:59+08:00');
    const abyss={schedule_id:125,start_time:from/1000,end_time:end/1000,max_floor:'11-3',total_star:33,is_unlock:true,floors:[]};
    const theater=theaterPeriod(31);theater.schedule.start_time=from/1000;theater.schedule.end_time=end/1000;
    insert.run('abyss',uid,region,125,from,end,JSON.stringify(abyss),33);
    insert.run('role_combat',uid,region,31,from,end,JSON.stringify(theater),0);
    const before=h.snapshot();h.state.selectedUid='';
    const Abyss=h.load('viewmodel/SpiralAbyssViewModel').SpiralAbyssViewModel;
    const Theater=h.load('viewmodel/RoleCombatViewModel').RoleCombatViewModel;
    const tower=new Abyss((await Archive.list('abyss'))[0]);
    const stage=new Theater((await Archive.list('role_combat'))[0]);
    await tower.initialize('');await stage.initialize('');
    const range=list=>{assert.equal(list.length,1);return h.Period.detailedRange(list[0].startTime,list[0].endTime);};
    assert.equal(range(tower.history),'2026.11.16 04:00 – 2026.12.16 03:59');
    assert.equal(range(stage.history),'2026.11.01 04:00 – 2026.12.01 03:59');
    assert.equal(tower.history[0].summary,'11-3');assert.equal(tower.history[0].totalStar,33);
    assert.deepEqual([tower.abyss.startTime,tower.abyss.endTime],[from,end]);
    assert.deepEqual([stage.current().schedule.startTime,stage.current().schedule.endTime],[from/1000,end/1000]);
    const source=fs.readFileSync(path.join(root,'pages/SpiralAbyssPage.ets'),'utf8').replaceAll('\r\n','\n');
    const src='class Page {\n'+method(source,'overviewRange')+'\n}\nexports.Page=Page;';
    const js=ts.transpileModule(src,{compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
    assert.equal(js.diagnostics.length,0);const exports={};
    vm.runInNewContext(js.outputText,{exports,ChallengePeriod:h.Period});
    const page=Object.assign(new exports.Page(),{vm:tower});
    assert.equal(page.overviewRange(),'11/16–12/16');
    page.vm={abyss:tower.abyss,history:stage.history};
    assert.equal(page.overviewRange(),'11/18–11/29','a different schedule cannot supply the overview dates');
    assert.deepEqual(h.snapshot(),before);assert.equal(h.state.theaterFetches,0);assert.equal(h.state.captures,0);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('Stygian team ranks preserve explicit C0 through C6 and keep unknowns out of both team layouts',async()=>{
    const h=harness(),period=hardPeriod(13);
    const values=[undefined,null,'',' ',false,true,-1,7,2.5,'1.0','2e0','0x6','oops',{},[],0,'0',' 3 ',6,'6'];
    const players=values.map((rank,index)=>({avatar_id:10000002+index,level:90,rank}));
    period.single.challenge=[{teams:players}];
    period.mp={has_data:true,challenge:[{teams:[{avatars:players}]}]};
    const raw=JSON.stringify({is_unlock:true,data:[period]});
    const schedule=period.schedule;
    await h.hardRepo.saveHistory(uid,region,schedule.schedule_id,Number(schedule.start_time)*1000,Number(schedule.end_time)*1000,raw);
    const before=h.snapshot();await h.hardVm.initialize(uid);
    for(const entry of [h.hardVm.single,h.hardVm.mp]){
      const players=entry.challenges[0].teams[0].avatars;
      assert.deepEqual(Array.from(players,a=>a.rank),[...Array(15).fill(-1),0,0,3,6,6]);
      assert.deepEqual(Array.from(players.filter(a=>a.rank>=0),a=>a.rank),[0,0,3,6,6]);
    }
    const page=fs.readFileSync(path.join(root,'pages/HardChallengePage.ets'),'utf8');
    assert.match(page,/if \(avatar\.rank >= 0\)[\s\S]*Text\(String\(avatar\.rank\)\)/);
    assert.doesNotMatch(page,/Math\.min\(6,\s*avatar\.rank/);
    assert.equal(h.state.hardFetches,0);assert.deepEqual(h.snapshot(),before);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('recycled challenge rows refresh titles, ranges and actions even for the same period number',()=>{
    const h=harness();
    const source=fs.readFileSync(path.join(root,'components/ChallengePeriodRail.ets'),'utf8').replaceAll('\r\n','\n');
    const start=source.indexOf('struct ChallengePeriodCell {');
    const end=source.indexOf('  build() {',start);
    assert.ok(start>0&&end>start);
    assert.match(source,/@Reusable\s+@Component\s+struct ChallengePeriodCell/);
    assert.match(source,/ChallengePeriodCell\(\{[\s\S]+?\.reuseId\(this\.rows\.reuseGroup\(period\)\)/);
    const src=source.slice(start,end).replace('struct ChallengePeriodCell','export class Cell')+'}';
    const code=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,
      experimentalDecorators:true},reportDiagnostics:true});
    assert.equal(code.diagnostics.length,0);
    const exports={},actions=[];
    vm.runInNewContext(code.outputText,{exports,Prop(){},State(){},ChallengePeriod:h.Period,$r:(key,id)=>[key,id]});
    const controller={range:record=>record.name,onChoose:(record,revision)=>{
      assert.equal(revision,record.scheduleId);actions.push(record.name);
    }};
    const params=(id,date,picked,showNames)=>({item:new h.Period(id,0,0,date),picked,showNames,
      sourceRevision:id,controller});
    const row=Object.assign(new exports.Cell(),params(5269013,'first',true,true));
    row.aboutToAppear();
    const first=row.chooseAction(row.binding);
    assert.equal(row.periodTitle(row.period)[1],13);assert.equal(row.dateRange,'first');first();
    row.aboutToRecycle();first();assert.equal(row.controller,undefined);assert.equal(row.item,undefined);
    row.aboutToReuse(params(5269013,'restored',false,true));first();
    assert.equal(row.picked,false);assert.equal(row.dateRange,'restored');
    const restored=row.chooseAction(row.binding);restored();
    row.aboutToRecycle();row.aboutToReuse(params(125,'abyss',true,false));restored();
    assert.equal(row.periodTitle(row.period)[1],125);assert.equal(row.dateRange,'abyss');
    const abyss=row.chooseAction(row.binding);abyss();row.aboutToDisappear();abyss();
    assert.deepEqual(actions,['first','restored','abyss']);h.db.close();
  });
  await test('the 2,048-period rail formats visible dates only and updates just the selected or edited cells',()=>{
    const h=harness(),Period=h.Period;
    const {ChallengePeriodRows}=h.load('components/ChallengePeriodRows');
    const file=fs.readFileSync(path.join(root,'components/ChallengePeriodRail.ets'),'utf8').replaceAll('\r\n','\n');
    const source=file.slice(0,file.indexOf('export struct ChallengePeriodTabs'));
    const methods=['aboutToAppear','onSelectedChanged','onPeriodsChanged','periodTitle'].map(name=>method(source,name));
    const src='class Rail {\n'+methods.join('\n')+'\n}\nexports.Rail=Rail;';
    const js=ts.transpileModule(src,{compilerOptions:{target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
    assert.equal(js.diagnostics.length,0);const exports={};
    vm.runInNewContext(js.outputText,{exports,ChallengePeriod:Period,ScrollAlign:{START:1},$r:(id,n)=>[id,n]});
    const scrolls=[],changes=[],rows=new ChallengePeriodRows();
    const page=Object.assign(new exports.Rail(),{periods:[],selectedId:0,showNames:true,rows,
      scroller:{scrollToIndex:index=>scrolls.push(index)}});
    const start=Date.parse('2026-11-11T10:00:00+08:00'),end=Date.parse('2026-12-23T09:59:59+08:00');
    const entries=Array.from({length:2048},(_,i)=>new Period(5269000+2048-i,start,end,'name'));
    let reloads=0,formats=0;
    const range=Period.detailedRange;
    Period.detailedRange=(...args)=>{formats++;return range(...args);};
    page.aboutToAppear();
    rows.registerDataChangeListener({onDataReloaded(){reloads++;},onDataChange(index){changes.push(index);}});
    page.selectedId=entries[1024].scheduleId;page.onSelectedChanged();
    assert.deepEqual(scrolls,[],'selection may arrive before the records');
    page.periods=entries;page.onPeriodsChanged();
    assert.equal(rows.totalCount(),2048);assert.deepEqual(scrolls,[1022]);
    assert.equal(reloads,1);assert.equal(formats,0);
    const keys=entries.map(period=>rows.key(period));
    const layout=rows.reuseGroup(entries[0]);
    assert.equal(rows.reuseGroup(entries[1]),layout);
    assert.notEqual(rows.reuseGroup(new Period(2,start,end,'')),layout);
    assert.notEqual(rows.reuseGroup(new Period(3,0,0,'name')),layout);
    assert.notEqual(rows.reuseGroup(Object.assign(new Period(4,start,end,'name'),{summary:'3'})),layout);
    assert.equal(new Set(keys).size,2048);assert.equal(formats,0);
    assert.equal(page.periodTitle(rows.getData(1024))[1],1024);
    for(let i=1022;i<1028;i++){
      const item=rows.getData(i);
      for(let repeat=0;repeat<4;repeat++)assert.equal(rows.range(item),'2026.11.11 10:00 – 2026.12.23 09:59');
    }
    assert.equal(formats,6);
    page.selectedId=entries[1025].scheduleId;page.onSelectedChanged();page.onSelectedChanged();
    assert.deepEqual(changes.splice(0),[1024,1025]);assert.deepEqual(scrolls,[1022]);
    assert.notEqual(rows.key(entries[1024]),keys[1024]);assert.notEqual(rows.key(entries[1025]),keys[1025]);
    assert.equal(rows.key(entries[1023]),keys[1023]);
    page.periods=entries.map(row=>new Period(row.scheduleId,start,end,row.name));page.onPeriodsChanged();
    assert.deepEqual(changes,[]);assert.equal(rows.getData(1024),entries[1024]);
    rows.range(rows.getData(1024));assert.equal(formats,6);
    for(const update of [{name:'new name'},{summary:'score'},{startTime:start+60000},{endTime:end-60000}]){
      const old=rows.getData(1023),key=rows.key(old),replacement=Object.assign(new Period(old.scheduleId,0,0),old,update);
      page.periods=page.periods.slice();page.periods[1023]=replacement;page.onPeriodsChanged();
      assert.deepEqual(changes.splice(0),[1023]);assert.notEqual(rows.key(replacement),key);
      assert.equal(rows.getData(1023),replacement);assert.equal(entries[1023].name,'name');
    }
    assert.equal(reloads,1);assert.equal(formats,6);
    assert.equal(rows.range(rows.getData(1023)),'2026.11.11 10:01 – 2026.12.23 09:58');
    assert.equal(formats,7);
    page.showNames=false;page.onPeriodsChanged();
    assert.equal(page.periodTitle(entries[1024])[1],entries[1024].scheduleId);
    page.periods=[entries[2],entries[1]];page.onPeriodsChanged();
    assert.equal(rows.has(entries[1024].scheduleId),false);assert.equal(rows.getData(0),entries[2]);
    assert.match(source,/LazyForEach\(this\.rows,/);assert.doesNotMatch(source,/\bForEach\(this\.periods,/);
    assert.match(source,/this\.rows\.key\(period\)/);assert.match(source,/this\.rows\.owns\(period\)/);
    console.log('HOST_CHALLENGE_RAIL',JSON.stringify({periods:entries.length,visible:6,formats,selectionNotifications:2}));
    h.db.close();
  });
  await test('without saved results only an open schedule is selected automatically, and a future season remains browsable',async()=>{
    const h=harness(),Abyss=h.load('viewmodel/SpiralAbyssViewModel').SpiralAbyssViewModel;
    const tower=new Abyss(),theater=h.roleVm,hard=h.hardVm;
    const open=async()=>{await tower.initialize(uid);await theater.initialize(uid);await hard.initialize(uid);};
    h.state.now=Date.parse('2026-11-23T12:00:00+08:00');
    await open();
    assert.equal(tower.abyss.scheduleId,125);assert.equal(tower.publishedOnly,true);
    assert.equal(theater.current().schedule.scheduleId,31);assert.equal(theater.current().hasData,false);
    assert.equal(hard.scheduleId,5269013);assert.equal(hard.currentEntry().hasData,false);
    assert.equal(h.state.reads.length,3,'a published preview does not read any detail');
    await tower.loadFromHistory(uid,126);await theater.loadFromHistory(uid,32);
    assert.equal(tower.abyss.scheduleId,126);assert.equal(theater.current().schedule.scheduleId,32);
    assert.equal(h.state.reads.length,3);
    h.state.now=Date.parse('2026-12-16T04:00:00+08:00');await open();
    assert.equal(tower.abyss,undefined,'the shipped schedules have a gap before season 126');
    assert.equal(tower.floors.length,0);assert.equal(tower.selectedFloorIndex,0);assert.equal(tower.publishedOnly,false);
    assert.equal(theater.current().schedule.scheduleId,32);
    h.state.now=Date.parse('2028-01-01T00:00:00+08:00');await open();
    assert.equal(tower.abyss,undefined);assert.equal(theater.current(),undefined);assert.equal(hard.scheduleId,0);
    assert.ok(tower.history.length&&theater.history.length&&hard.history.length);
    assert.deepEqual(h.snapshot(),[]);assert.equal(h.state.theaterFetches+h.state.hardFetches,0);
    const period=new h.Period(1,1000,3000);
    const damaged=h.Period.recorded(2,1500,2500,10);damaged.hasRecord=false;
    for(const [now,expected] of [[999,0],[1000,1],[2000,1],[3000,1],[3001,0]]){
      const selected=await h.Period.choose([damaged,period],false,()=>true,async()=>assert.fail('no details'),now);
      assert.equal(selected.period?.scheduleId??0,expected);
    }
    const archive=await h.Period.choose([damaged,period],true,()=>true,async()=>assert.fail('no details'),2000);
    assert.equal(archive.period,undefined);assert.equal(archive.history.length,0);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('unreadable newest details fall back to an older saved record without changing SQLite or opening another account',async()=>{
    const h=harness(),ArchiveService=h.load('service/ChallengeArchiveService').ChallengeArchiveService;
    const put=h.db.prepare('INSERT INTO challenge_records(kind,uid,region,schedule_id,start_time,end_time,raw_json,record_time,total_star) VALUES (?,?,?,?,?,?,?,0,30)');
    const types=[
      ['abyss','SpiralAbyss',125,(id,bad)=>({schedule_id:id,max_floor:'11-3',total_star:30,is_unlock:true,floors:bad?[null]:[]}),m=>m.abyss?.scheduleId],
      ['role_combat','RoleCombat',31,(id,bad)=>{const item=theaterPeriod(id);if(bad)item.detail.rounds_data=[null];return item;},
        m=>m.current()?.schedule.scheduleId],
      ['hard_challenge','HardChallenge',5269012,(id,bad)=>{const item=hardPeriod(id-5269000);
        if(bad)item.single.challenge=[null];return {is_unlock:true,data:[item]};},m=>m.scheduleId],
    ];
    for(const [kind,,id,fixture] of types){
      for(const n of [id,id+1])put.run(kind,uid,region,n,100000,200000,JSON.stringify(fixture(n,n!==id)));
    }
    const before=h.snapshot();
    for(const [kind,name,id,,selected] of types){
      const View=h.load('viewmodel/'+name+'ViewModel')[name+'ViewModel'];
      const model=new View();await model.initialize(uid);
      assert.equal(selected(model),id,name);
      const rejected=model.history.find(period=>period.scheduleId===id+1);
      assert.equal(rejected.hasRecord,false);assert.equal(rejected.summary,'');
      const [source]=await ArchiveService.list(kind);
      const imported=new View(source);await imported.initialize('');
      assert.deepEqual(Array.from(imported.history,row=>row.scheduleId),[id]);assert.equal(selected(imported),id);
      // A row that has become an online record can no longer be read from an archive.
      const repo=h.load('data/repo/'+name+'Repo')[name+'Repo'],read=repo.getRawJson;
      repo.getRawJson=async()=>'';await imported.initialize('');repo.getRawJson=read;
      assert.equal(imported.history.length,0);assert.equal(selected(imported)??0,0);
    }
    assert.deepEqual(h.snapshot(),before);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('the newest valid period wins over incomplete refreshes and freshly saved details need no second query',async()=>{
    const h=harness(),Abyss=h.load('viewmodel/SpiralAbyssViewModel').SpiralAbyssViewModel;
    const tower=new Abyss(),theater=h.roleVm,hard=h.hardVm;
    const abyssRepo=h.load('data/repo/SpiralAbyssRepo').SpiralAbyssRepo;
    const details=[];
    for(const repo of [abyssRepo,h.roleRepo,h.hardRepo]){
      const read=repo.getRawJson;
      repo.getRawJson=async(...args)=>{details.push(args[2]);return read(...args);};
    }
    const abyssData=id=>{
      const item={schedule_id:id,max_floor:'11-3',total_star:30,is_unlock:true,floors:[]};
      return Object.assign(h.load('model/SpiralAbyss').SpiralAbyssData.fromJson(item),{rawJson:JSON.stringify(item)});
    };
    h.state.onAbyss=async(_,type)=>abyssData(type===1?125:124);
    const refresh=async(theaterIds,hardIds)=>{
      const items=theaterIds.map(id=>theaterPeriod(id));
      h.state.theaterReply=h.Role.RoleCombatRoot.fromJson({is_unlock:true,data:items});
      h.state.theaterReply.itemRawJson=items.map(item=>JSON.stringify(item));
      h.state.hardReply=h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:hardIds.map(id=>hardPeriod(id))});
      await theater.load(uid);await hard.load(uid);
    };
    await refresh([30,31],[12,13]);await tower.load(uid);
    assert.deepEqual(details,[]);assert.equal(tower.abyss.scheduleId,125);
    assert.equal(theater.current().schedule.scheduleId,31);assert.equal(hard.scheduleId,5269013);
    await tower.switchSchedule(uid,2);assert.equal(tower.abyss.scheduleId,124);assert.deepEqual(details,[]);
    await tower.switchSchedule(uid,1);assert.equal(tower.abyss.scheduleId,125);assert.deepEqual(details,[]);
    await theater.loadFromHistory(uid,30);await hard.loadFromHistory(uid,5269012);
    assert.deepEqual(details.splice(0),[30,5269012]);
    await refresh([30],[12]);assert.deepEqual(details.splice(0),[31,5269013]);
    assert.equal(theater.current().schedule.scheduleId,31);assert.equal(hard.scheduleId,5269013);
    assert.equal(theater.fromHistory,true);assert.equal(hard.fromHistory,true);
    await refresh([],[]);assert.equal(theater.current().schedule.scheduleId,31);assert.equal(hard.scheduleId,5269013);
    h.state.onAbyss=async(_,type)=>{if(type===1)throw Error('offline');return abyssData(124);};
    await tower.load(uid);assert.equal(tower.abyss.scheduleId,125);assert.match(tower.message,/offline/);
    h.abyssPage.vm=tower;assert.equal(h.abyssPage.failureLabel(),'app.string.challenge_partial');
    // A deliberate selection made after the refresh started always supersedes that request.
    const gate=deferred();h.state.fetchGate=gate;
    const pending=hard.load(uid);await hard.loadFromHistory(uid,5269012);gate.resolve();await pending;
    assert.equal(hard.scheduleId,5269012);assert.equal(hard.loading,false);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('Stygian mode buttons follow a single committed record and cannot cross an archive or same-period replacement',async()=>{
    const h=harness(),page=h.hardPage,model=h.hardVm;
    Object.assign(page,{routeVisible:true,pendingPeriodId:0,sourceRevision:1});
    function both(number,second){
      const item=hardPeriod(number);
      item.mp=plain(item.single);item.mp.best={difficulty:5,second};
      item.blings=[{avatar_id:number+10000000,is_plus:true}];
      return item;
    }
    const reply=item=>h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[item]});
    h.state.hardReply=reply(both(12,76));await model.load(uid);
    assert.equal(model.modeIndex,0);assert.equal(model.currentBest().second,58);
    const firstSolo=page.modeAction(0),firstMulti=page.modeAction(1);
    page.routeVisible=false;firstMulti();assert.equal(model.modeIndex,0);
    page.routeVisible=true;page.pendingPeriodId=5269013;firstMulti();assert.equal(model.modeIndex,0);
    page.pendingPeriodId=0;firstMulti();assert.equal(model.currentEntry(),model.mp);
    assert.equal(model.currentBest().second,76);assert.equal(page.difficultyTitle(),'无畏');
    const saved=h.hardRepo.saveHistory,entered=deferred(),resume=deferred();
    h.hardRepo.saveHistory=async(...args)=>{await saved(...args);entered.resolve();await resume.promise;};
    const newer=both(13,89);newer.single={has_data:false};
    h.state.hardReply=reply(newer);
    const pending=model.load(uid);await entered.promise;
    assert.equal(model.loading,true);firstSolo();
    assert.deepEqual([model.scheduleId,model.modeIndex,model.currentBest().second,model.blings[0].avatarId],
      [5269012,1,76,10000012],'saving the next record must not mix its header with the previous team');
    resume.resolve();await pending;h.hardRepo.saveHistory=saved;
    firstSolo();model.selectMode(0);model.selectMode(2);
    assert.deepEqual([model.scheduleId,model.modeIndex,model.currentBest().second,model.blings[0].avatarId],
      [5269013,1,89,10000013]);
    h.state.hardReply=reply(both(13,93));await model.load(uid);
    assert.equal(model.modeIndex,1,'keep the selected mode on a same-period refresh when still available');
    const oldSingle=page.modeAction(0);
    h.state.hardReply=reply(both(13,101));await model.load(uid);
    oldSingle();assert.equal(model.modeIndex,1);assert.equal(model.currentBest().second,101);
    page.modeAction(0)();assert.equal(model.currentBest().second,58);
    const oldMulti=page.modeAction(1);
    await model.loadFromHistory(uid,5269012);oldMulti();assert.equal(model.modeIndex,0);
    assert.equal(page.difficultyTitle(),'险恶');
    const outgoing=page.modeAction(1);
    const replacement=new (h.load('viewmodel/HardChallengeViewModel').HardChallengeViewModel)();
    await replacement.initialize(uid);await replacement.loadFromHistory(uid,5269012);
    replacement.recordVersion=model.recordVersion;
    page.vm=replacement;outgoing();assert.equal(model.modeIndex,0);assert.equal(replacement.modeIndex,0);
    const retired=page.modeAction(1);page.sourceRevision++;retired();assert.equal(replacement.modeIndex,0);
    page.modeAction(1)();assert.equal(replacement.modeIndex,1);
    const ui=fs.readFileSync(path.join(root,'pages/HardChallengePage.ets'),'utf8');
    assert.doesNotMatch(ui,/@State (?:private )?(?:modeIndex|currentEntry):|this\.syncEntry\(\)/);
    assert.match(ui,/this\.vm\.single\.hasData \|\| this\.vm\.mp\.hasData/);
    assert.match(ui,/this\.vm\.currentEntry\(\)\.challenges/);
    assert.match(ui,/\.onClick\(this\.modeAction\(index\)\)/);
    assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('stored API windows for period 13/12 display the actual published metadata range without rewriting SQLite',async()=>{
    const h=harness();const apiPeriods=[hardPeriod(13),hardPeriod(12,'2026-11-03T03:59:59+08:00')];
    for(const period of apiPeriods){const schedule=period.schedule;const raw=h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[period]}).itemRawJson[0];
      await h.hardRepo.saveHistory(uid,region,schedule.schedule_id,Number(schedule.start_time)*1000,Number(schedule.end_time)*1000,raw);}
    const before=h.snapshot();await h.hardVm.initialize(uid);
    assert.equal(h.hardVm.scheduleId,5269013);assert.equal(h.hardVm.history[0].summary,'困难');assert.equal(h.hardVm.history[1].summary,'险恶');
    assert.equal(h.Period.detailedRange(h.hardVm.history[0].startTime,h.hardVm.history[0].endTime),'2026.11.11 10:00 – 2026.12.23 09:59');
    assert.equal(h.Period.detailedRange(h.hardVm.history[1].startTime,h.hardVm.history[1].endTime),'2026.09.30 10:00 – 2026.11.11 09:59');
    assert.equal(h.Period.dateTime(before[1].end_time),'2026.12.15 03:59');assert.equal(h.Period.dateTime(before[0].end_time),'2026.11.03 03:59');
    assert.deepEqual(h.snapshot(),before);assert.equal(h.state.hardFetches,0);
    await h.hardVm.loadFromHistory(uid,5269010);assert.equal(h.hardVm.single.hasData,false);assert.equal(h.hardVm.history.find(period=>period.scheduleId===5269010).summary,'');
    assert.deepEqual(h.snapshot(),before);assert.equal(h.state.openSets,h.state.closedSets);h.db.close();
  });
  await test('refresh and selecting another saved period use metadata only for the display rail, with exact raw server fields retained',async()=>{
    const h=harness();const period=hardPeriod(13);h.state.hardReply=h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[period]});
    await h.hardVm.load(uid);assert.equal(h.state.hardFetches,1);assert.equal(h.Period.dateTime(h.hardVm.history[0].endTime),'2026.12.23 09:59');
    const saved=await h.hardRepo.getRawJson(uid,region,5269013);assert.equal(JSON.parse(saved).data[0].schedule.end_time,period.schedule.end_time);
    const unknown=hardPeriod(-5268901,'2027-02-03T04:05:06+08:00');unknown.schedule.schedule_id=99;
    await h.hardRepo.saveHistory(uid,region,99,100000,200000,h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[unknown]}).itemRawJson[0]);
    await h.hardVm.initialize(uid);const fallback=h.hardVm.history.find(item=>item.scheduleId===99);assert.equal(fallback.startTime,100000);assert.equal(fallback.endTime,200000);
    await h.hardVm.loadFromHistory(uid,5269013);assert.equal(h.hardVm.single.challenges[0].second,8);h.db.close();
  });
  await test('Stygian history stays offline, popularity loads on demand and late requests cannot cross account changes',async()=>{
    const h=harness(),page=h.hardPage,model=h.hardVm,gate=deferred();
    Object.assign(page,{currentUid:uid,scrollDetailToTop(){}});
    await model.initialize(uid);await model.loadFromHistory(uid,5269010);page.selectTab(false);
    assert.deepEqual(h.state.popularityRequests,[]);
    h.state.onPopularity=()=>gate.promise;
    page.selectTab(true);page.selectTab(false);page.selectTab(true);
    assert.deepEqual(h.state.popularityRequests,[uid]);assert.equal(model.popularityLoading,true);
    const second='100000002';h.state.selectedUid=second;h.state.revision++;page.currentUid=second;
    h.state.onPopularity=()=>[{avatarId:10000042}];page.selectTab(true);await turn();
    assert.equal(model.popularity[0].avatarId,10000042);
    gate.resolve([{avatarId:10000002}]);await turn();
    assert.equal(model.popularity[0].avatarId,10000042);assert.equal(model.popularityLoading,false);
    page.selectTab(true);assert.deepEqual(h.state.popularityRequests,[uid,second]);
    h.state.onPopularity=()=>{throw Error('offline');};
    await model.loadPopularity(second);assert.equal(model.popularityError,'offline');
    h.state.onPopularity=()=>[];page.selectTab(true);await turn();page.selectTab(true);
    assert.equal(model.popularityError,'');assert.equal(model.popularity.length,0);
    assert.deepEqual(h.state.popularityRequests,[uid,second,second,second]);
    const expired=deferred();h.state.onPopularity=()=>expired.promise;
    const pending=model.loadPopularity(second);model.invalidate();h.state.revision++;
    expired.resolve([{avatarId:10000003}]);await pending;
    assert.equal(model.popularity.length,0);assert.equal(model.popularityLoading,false);
    await model.loadPopularity(uid);assert.equal(h.state.popularityRequests.length,5);
    h.db.close();
  });
  await test('Stygian Onslaught distinguishes a period ranking from current popularity and legacy records without is_plus',async()=>{
    const h=harness(),actor={avatar_id:10000042,image:'https://example.invalid/actor.png',name:'刻晴'};
    for (const [number,record] of [[13,{...actor,is_plus:true}],[12,{...actor,is_plus:false}],[11,actor]]) {
      const period=hardPeriod(number);period.blings=[record];
      period.single.challenge[0].teams=[{avatars:[actor]},{avatars:[{avatar_id:10000002}]}];
      const raw=JSON.stringify({data:[period],is_unlock:true});
      await h.hardRepo.saveHistory(uid,region,period.schedule.schedule_id,100000,200000,raw);
    }
    const before=h.snapshot();await h.hardVm.initialize(uid);
    const popularity=h.Hard.HardChallengeRoot.avatarListFromJson([actor]);
    h.hardVm.popularity=popularity;
    assert.equal(h.hardPage.hasRankedAvatar(),true);assert.equal(h.hardVm.blings[0].isPlus,true);
    assert.equal(h.hardPage.avatarPortrait(h.hardVm.blings[0]),h.actorMap.get(actor.avatar_id).icon);
    assert.deepEqual(Array.from(h.hardVm.single.challenges[0].teams,team=>team.avatars[0].avatarId),[10000042,10000002]);
    await h.hardVm.loadFromHistory(uid,5269012);
    assert.equal(h.hardPage.hasRankedAvatar(),false);assert.equal(h.hardVm.blings[0].isPlus,false);
    await h.hardVm.loadFromHistory(uid,5269011);
    assert.equal(h.hardVm.blings[0].isPlus,undefined);assert.equal(h.hardPage.hasRankedAvatar(),false);
    await h.hardVm.loadFromHistory(uid,5269010);
    assert.equal(h.hardVm.blings.length,0);assert.equal(h.hardVm.popularity,popularity);
    assert.deepEqual(h.snapshot(),before);assert.equal(h.state.hardFetches,0);h.db.close();
  });
  await test('three reconstructed boss records retain times, zero constellations, levels and strongest-hit/total-damage identities',async()=>{
    const h=harness(),data=h.Hard.HardChallengeRoot.fromJson({is_unlock:true,data:[hardPeriod(13)]}).data;
    assert.deepEqual(Array.from(data.single.challenges,challenge=>[challenge.monster.level,challenge.second,challenge.teams[0].avatars[0].rank]),[[90,8,0],[90,21,0],[90,29,0]]);
    assert.deepEqual(Array.from(data.single.challenges,challenge=>Array.from(challenge.bestAvatars,best=>[best.type,best.value])),
      [[['oneAttack',589950],['allAttack',1092133]],[['oneAttack',51103],['allAttack',569220]],[['oneAttack',150722],['allAttack',630768]]]);
    assert.equal(h.hardPage.damageIcon(data.single.challenges[0].bestAvatars[0]),h.actorMap.get(10000042).sideIcon);
    h.hardPage.showMonsterDetails(data.single.challenges[0]);assert.equal(h.state.dialogs[0].message,'机制说明\n第二行');
    assert.equal(h.hardPage.constructor.formatSeconds(276),'276 秒');assert.equal(h.hardPage.constructor.formatSeconds(0),'--');
    for(const [width,columns]of [[320,1],[529,1],[530,2],[799,2],[800,3],[1200,3],[360,1]]){h.hardPage.onChallengeAreaChange(width);assert.equal(h.hardPage.challengeColumns,columns);}
    h.db.close();
  });
  await test('theater observed statistics map avatar bonus to off-stage support and rent to assistance, retaining tarot completion and source fields',async()=>{
    const h=harness(),raw=theaterPeriod();await h.roleRepo.saveHistory(uid,region,31,raw.schedule.start_time*1000,raw.schedule.end_time*1000,JSON.stringify(raw));
    const before=h.snapshot();await h.roleVm.initialize(uid);
    const values=Array.from({length:9},(_,slot)=>[h.rolePage.statLabel(slot),h.rolePage.statValue(slot)]);
    assert.deepEqual(values,[['最多击破','7'],['最强一击','829770'],['最多承伤','30701'],['消耗「幻剧之花」','1335'],['挑战星章','7'],
      ['演出总时长','00:15:01'],['最佳记录','第 10 幕 圣牌 2'],['场外声援','1'],['助演次数','3']]);
    assert.equal(h.rolePage.statIcon(0),h.actorMap.get(10000042).sideIcon);assert.equal(h.rolePage.statIcon(3),'');
    assert.equal(h.roleVm.current().detail.roundsData.length,12);assert.equal(h.roleVm.current().detail.roundsData.filter(round=>round.isTarot).length,2);
    assert.deepEqual(Array.from(h.roleVm.current().detail.backupAvatars,actor=>actor.avatarType),[3,2,1]);assert.deepEqual(h.snapshot(),before);
    await h.rolePage.syncScheduleMeta();await turn();assert.equal(h.rolePage.scheduleMeta.id,31);
    assert.deepEqual(plain(h.rolePage.scheduleMeta.elements),[2,4,8]);assert.equal(h.rolePage.scheduleMeta.initialAvatars.length,6);assert.equal(h.rolePage.scheduleMeta.specialAvatars.length,4);
    const next=h.Role.RoleCombatRoot.dataItemFromJson(theaterPeriod(30));next.stat.maxRoundId=8;next.stat.tarotFinishedCount=0;next.stat.avatarBonusNumber=4;next.stat.rentCount=9;
    h.roleVm.dataItems=[next];assert.equal(h.rolePage.statValue(6),'第 8 幕');assert.equal(h.rolePage.statValue(7),'4');assert.equal(h.rolePage.statValue(8),'9');h.db.close();
  });
  await test('theater records keep aggregate results independent of the battle-stat flag and distinguish zero from missing fields',()=>{
    const h=harness();
    function display(period) {
      const item=h.Role.RoleCombatRoot.dataItemFromJson(period);h.roleVm.dataItems=[item];
      return Array.from(h.rolePage.statSlots(item),slot=>[slot,h.rolePage.statValue(slot)]);
    }
    const hidden=theaterPeriod();hidden.detail.fight_statisic.is_show_battle_stats=false;
    hidden.stat.avatar_bonus_num=0;hidden.stat.rent_cnt='0';
    assert.deepEqual(display(hidden),[[3,'1335'],[4,'7'],[5,'00:15:01'],[6,'第 10 幕 圣牌 2'],[7,'0'],[8,'0']]);
    assert.equal(h.rolePage.statIcon(1),'');assert.equal(h.roleVm.current().detail.fightStatistics.shortestAvatarList.length,0);
    const legacy={has_data:true,detail:{detail_stat:{max_round_id:3,get_medal_round_list:[1,3],coin_num:'',rent_cnt:null},
      fight_statisic:{max_take_damage_avatar:{avatar_id:10000042,value:'3200'},max_defeat_avatar:{avatar_id:0,value:'7'},
        shortest_avatar_list:[null,{avatar_id:0},{avatar_id:10000042}]}}};
    assert.deepEqual(display(legacy),[[2,'3200'],[4,'2'],[6,'第 3 幕']]);
    assert.deepEqual(Array.from(h.roleVm.current().detail.fightStatistics.shortestAvatarList,actor=>actor.avatarId),[10000042]);
    assert.deepEqual(display({has_data:true,stat:{coin_num:0,medal_num:'0',avatar_bonus_num:-1}}),[[3,'0'],[4,'0']]);
    assert.deepEqual(display({has_data:true}),[]);h.db.close();
  });
  await test('theater same-period refresh and switching periods preserve the latest roster, order and raw archives',async()=>{
    const h=harness(),first=theaterPeriod(31),older=theaterPeriod(30);
    first.detail.backup_avatars.push(
      {avatar_id:10000040,avatar_type:1,rarity:5,element:'Geo'},
      {avatar_id:10000043,avatar_type:1,rarity:5,element:'Geo'},
      {avatar_id:10000044,avatar_type:1,rarity:4,element:'Geo'});
    const refresh=async list=>{
      h.state.theaterReply=h.Role.RoleCombatRoot.fromJson({data:list,is_unlock:true});
      h.state.theaterReply.itemRawJson=list.map(item=>JSON.stringify(item));await h.roleVm.load(uid);
    };
    await refresh([older,first]);
    assert.deepEqual(Array.from(h.roleVm.current().detail.backupAvatars,actor=>actor.avatarId),
      [10000003,10000002,10000043,10000040,10000042,10000044]);
    const original=h.roleVm.recordVersion,changed=theaterPeriod(31);
    // The fixture already has a medal in Act 1. Act 2 is missing it in both initial periods.
    assert.equal(h.roleVm.current().detail.roundsData[1].roundId,2);
    assert.equal(h.roleVm.current().detail.roundsData[1].isGetMedal,false);
    changed.detail.backup_avatars[0].level=91;changed.detail.rounds_data[1].is_get_medal=true;
    changed.stat.medal_num=8;changed.detail.fight_statisic.is_show_battle_stats=false;
    await refresh([changed]);assert.ok(h.roleVm.recordVersion>original);
    assert.equal(h.rolePage.statValue(4),'8');assert.equal(h.roleVm.current().detail.roundsData[1].isGetMedal,true);
    assert.equal(h.rolePage.statIcon(0),'');assert.equal(h.roleVm.current().detail.backupAvatars[2].level,91);
    const before=h.snapshot();await h.roleVm.loadFromHistory(uid,30);
    assert.equal(h.rolePage.statValue(4),'7');assert.equal(h.roleVm.current().detail.roundsData[1].isGetMedal,false);
    assert.equal(h.roleVm.current().detail.backupAvatars[2].level,90);assert.ok(h.rolePage.statIcon(0));
    await h.roleVm.loadFromHistory(uid,31);assert.equal(h.rolePage.statValue(4),'8');
    assert.equal(h.roleVm.current().detail.roundsData[1].isGetMedal,true);
    assert.deepEqual(JSON.parse(await h.roleRepo.getRawJson(uid,region,31)),changed);
    assert.deepEqual(h.snapshot(),before);assert.equal(h.state.theaterFetches,2);h.db.close();
  });
  await test('earned/unearned standard stars and tarot use all four bundled resources and remote icon URLs remain intact',()=>{
    const h=harness();for(const [tarot,done,name]of [[false,true,'towerStar1'],[false,false,'towerStar2'],[true,true,'tarot4'],[true,false,'tarot5']]){
      const round=new h.Role.RoleCombatRoundData();round.isTarot=tarot;round.isGetMedal=done;assert.equal(h.rolePage.constructor.medalIcon(round),name);
    }
    for(const file of ['UI_Icon_Tower_Star1.png','UI_Icon_Tower_Star2.png','UI_Icon_RoleCombat_Reward_Tarot_04.png','UI_Icon_RoleCombat_Reward_Tarot_05.png'])
      assert.ok(fs.existsSync(path.resolve(root,'../resources/base/media',file)),file);
    assert.equal(h.rolePage.constructor.iconNameOf('https://example.invalid/actor.png'),'https://example.invalid/actor.png');
    assert.equal(h.rolePage.constructor.iconNameOf('UI_AvatarIcon_Test.png'),'UI_AvatarIcon_Test');h.db.close();
  });
  await test('metadata completion updates icons only on its current page and period metadata cannot return into another selection',async()=>{
    const h=harness();for(const page of [h.hardPage,h.rolePage,h.abyssPage]){
      const gate=deferred();h.state.iconGate=gate;page.loadIcons();page.attached=false;page.iconSequence++;gate.resolve();await turn();assert.equal(page.iconRevision,0);page.attached=true;
      h.state.iconGate=undefined;page.loadIcons();await turn();assert.equal(page.iconRevision,1);
    }
    const url='https://example.invalid/actor.png';
    assert.equal(h.abyssPage.avatarPortrait(10000042,url),h.actorMap.get(10000042).icon);
    assert.equal(h.abyssPage.avatarPortrait(999999999,url),url);
    for (const fallback of ['file:///tmp/image.png','http://example.invalid/icon.png','../unknown.png']) {
      assert.equal(h.abyssPage.avatarPortrait(999999999,fallback),'');
    }
    assert.equal(h.abyssPage.avatarPortrait(999999999,'UI_AvatarIcon_Unknown.png'),'UI_AvatarIcon_Unknown');
    h.roleVm.dataItems=[h.Role.RoleCombatRoot.dataItemFromJson(theaterPeriod(31))];const gate=deferred();h.state.scheduleGate=gate;h.rolePage.syncScheduleMeta();
    h.roleVm.dataItems=[h.Role.RoleCombatRoot.dataItemFromJson(theaterPeriod(30))];h.state.scheduleGate=undefined;h.rolePage.syncScheduleMeta();await turn();gate.resolve();await turn();assert.equal(h.rolePage.scheduleMeta.id,30);h.db.close();
  });
  await test('native pages keep mechanisms behind the boss header, use constant statistic slots and preserve stage, element and avatar controls',()=>{
    const hard=fs.readFileSync(path.join(root,'pages/HardChallengePage.ets'),'utf8'),role=fs.readFileSync(path.join(root,'pages/RoleCombatPage.ets'),'utf8');
    assert.match(hard,/onClick\(\(\) => this\.showMonsterDetails\(challenge\)\)/);assert.match(hard,/columns: this\.challengeColumns/);
    assert.match(hard,/if \(avatar\.rank >= 0\)/);assert.match(hard,/damageIcon\(best\)/);assert.doesNotMatch(hard,/Text\(WikiMetaService\.cleanText\(challenge\.monster\.desc\)\)/);
    assert.match(role,/statValueCell\(slot: number\)/);assert.doesNotMatch(role,/statValueCell\(label: string/);
    assert.match(role,/AssetIcon\(\{ name: RoleCombatPage\.medalIcon\(round\)/);assert.match(role,/this\.combatAvatar\(avatar\)/);
    assert.match(role,/avatar\.avatarType === 2 \|\| avatar\.avatarType === 3/);assert.match(role,/this\.scheduleMeta\.elements/);
    assert.match(role,/rc_roundcard_\$\{this\.vm\.recordVersion\}/);assert.match(role,/this\.backupSection\(cur\)/);
    const portrait=fs.readFileSync(path.join(root,'components/ChallengeEnemyPortrait.ets'),'utf8');
    assert.match(role,/ChallengeEnemyPortrait\(\{ recordedName: enemy\.name, recordedIcon: enemy\.icon/);
    assert.match(hard,/ChallengeEnemyPortrait\(\{ recordedName: challenge\.monster\.name/);
    assert.doesNotMatch(hard,/Image\(challenge\.monster\.icon\)/);
    assert.match(hard,/monsterId: challenge\.monster\.monsterId/);
    assert.doesNotMatch(role,/iconOfMonsterName|enemy\.name\.substring/);
    assert.match(portrait,/InlineMetaIcon\(\{ frames: this\.frames, source: this\.source, .*passive: true/);
    assert.match(portrait,/this\.source\.attach\('MonsterIcon', visual\.icon, [^\n]+false, false\)/);
    assert.match(portrait,/Image\(NavIcon\.resolve\(this\.boss \? 'HardChallenge' : 'WikiMonster'\)\)/);
    assert.doesNotMatch(portrait,/\bImage\((?!NavIcon\.resolve\()|\.maxLines\(/);
    assert.match(role,/item\.stat\.heraldry !== undefined[\s\S]*item\.stat\.heraldry === 0[\s\S]*theaterMode\(item\.stat\.heraldry\)/);
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
