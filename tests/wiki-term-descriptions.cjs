// Exercise actual markup, catalog reads and navigation. Only the system resource reader and view adapters are doubled.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const read = file => fs.readFileSync(path.join(root, 'ets', file + '.ets'), 'utf8').replaceAll('\r\n','\n');
const raw = file => fs.readFileSync(path.join(root, 'resources/rawfile', file + '.json'), 'utf8');
const file = raw('character/wiki_terms'), refs = JSON.parse(raw('character/constellations'));
const base = JSON.parse(raw('metadata/avatar_meta'));
const english = JSON.parse(raw('metadata/locale_en')).files['avatar_meta.json'];
const skills = Object.fromEntries(['zh-Hans', 'en'].map(lang=>[lang,JSON.parse(raw('metadata/avatar_skill_'+lang)).avatars]));
const scripts = new Map();
function load(name,mocks={},extra={}) {
  if(!scripts.has(name)){
    const out=ts.transpileModule(read(name),{reportDiagnostics:true,compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
    assert.equal(out.diagnostics.length,0);
    scripts.set(name,new vm.Script(out.outputText,{filename:name}));
  }
  const exports={};
  scripts.get(name).runInNewContext({exports,Observed:cls=>cls,...extra,require:key=>{
    assert.ok(Object.hasOwn(mocks,key),key);return mocks[key];
  }});
  return exports;
}
const models=load('model/WikiTerm');
const { WikiTermCatalog }=models, data=WikiTermCatalog.parse(file,refs.upstreamRevision);
const wiki=load('service/WikiMetaService',{
  './GameDataService':{},'./LocalizedGameDataService':{LocalizedGameDataService:{textTokens:()=>({
    nickname:'Traveler',realName:'Wanderer',heShe:'he/she',firstPerson:'I',princePrincess:'Prince/Princess',timeZone:'UTC',
  })}},'../common/Logger':{},'./BaseValueService':{},'../model/GameTextCatalog':{},
}).WikiMetaService;
function setup(){
  const state={reads:0,identities:0};
  const service=load('service/WikiTermService',{
    '@kit.ArkTS':{util:{TextDecoder:{create:()=>({decodeToString:bytes=>bytes.toString()})}}},
    '../common/AppContext':{AppContextProvider:{getResourceManager:()=>({getRawFileContent:async filename=>{
      assert.equal(filename,'character/wiki_terms.json');state.reads++;await state.wait;
      return Buffer.from(state.broken?'{}':file);
    }})}},
    '../model/WikiTerm':models,'../model/AvatarWikiSkill':load('model/AvatarWikiSkill'),
    '../model/CharacterConstellationCatalog':{CharacterConstellationCatalog:{REVISION:refs.upstreamRevision}},
  });
  const {WikiTermViewModel}=load('viewmodel/WikiTermViewModel',{
    '../service/WikiMetaService':{WikiMetaService:wiki},'../service/WikiTermService':service,
    '../model/WikiTerm':models,'../service/CharacterConstellationService':{CharacterConstellationService:{
      async load(){state.identities++;await state.talentGate;return refs.avatars;}
    }},
  });
  function source(id,locale='zh-Hans'){
    const talents=base.find(a=>a.id===id).talents;
    const display=locale==='en'?english.find(a=>a.id===id).talents:talents;
    const projected=wiki.readSkills(talents.map((t,index)=>({...t,canonicalName:t.n,...display[index]})));
    return service.WikiTermService.create(id,locale,skills[locale][id],projected);
  }
  return {state,source,create:()=>new WikiTermViewModel()};
}
const labels=doc=>Array.from(doc.links,part=>part.key);
const text=doc=>doc.parts.map(p=>p.text).join('');
test('Escoffier S/P names, parameter-free descriptors and nested N text use the selected locale and preserve whitespace',async()=>{
  for(const locale of ['zh-Hans','en']){
    const {state,source,create}=setup(), owner=source(10000112,locale), model=create();
    const english=locale==='en', raw=owner.talents[0].description;
    assert.equal(owner.skills.some(r=>'levels' in r || 'parameterSeries' in r),false);
    model.reset(owner,raw);
    assert.equal(text(model.root),wiki.cleanText(raw));
    assert.deepEqual(labels(model.root),['S11122','S11125']);
    assert.deepEqual(Array.from(model.root.links,p=>p.text),english?['Low-Temperature Cooking','Scoring Cuts']:['低温烹饪','花刀技法']);
    await model.enrich();
    assert.equal(state.reads+state.identities,0);
    const rev=model.root.revision;
    assert.ok(!model.open(rev,'S11121'));
    assert.ok(model.open(rev,'S11122'));
    assert.equal(model.detail.target.name,english?'Low-Temperature Cooking':'低温烹饪');
    assert.ok(!model.open(rev,'S11125'));
    await model.enrich();
    assert.ok(labels(model.detail).includes('N11120002'));
    assert.ok(model.open(model.detail.revision,'N11120002'));
    assert.equal(model.detail.target.name,english?'Off-the-Cuff Cookery Mode':'即兴烹饪模式');
    assert.match(text(model.detail),english?/Monday/:/每周一/);
    assert.ok(model.hasBack()); model.back();assert.equal(model.detail.target.key,'S11122');
    assert.ok(!model.hasBack());model.close();
    assert.equal(model.detail,undefined);assert.equal(state.reads,1);
    assert.ok(model.open(rev,'S11125'));
    assert.equal(model.detail.target.name,english?'Scoring Cuts':'花刀技法');
    model.reset(owner,owner.talents[3].description);
    assert.ok(model.open(model.root.revision,'P1122101'));
    assert.equal(model.detail.target.name,english?'Better to Salivate Than Medicate':'美食胜过良药');
    assert.equal(text(model.detail),wiki.cleanText(owner.skills.find(s=>s.key==='P1122101').description));
  }
});

test('Durin constellation links resolve through matching id, canonical name and icon only',async()=>{
  for(const locale of ['zh-Hans','en']){
    const {state,source,create}=setup(),owner=source(10000123,locale),model=create();
    model.reset(owner,owner.talents[3].description);assert.equal(state.identities,0);
    await model.enrich();assert.equal(state.identities,1);assert.equal(state.reads,0);
    assert.ok(model.open(model.root.revision,'T1231'));
    assert.equal(model.detail.target.name,owner.talents[0].name);
    assert.equal(owner.talents[0].canonical,'红土之逆');
    owner.talents.reverse();
    model.reset(owner,'{LINK#T1231}display text{/LINK}');await model.enrich();
    assert.equal(text(model.root),'display text');assert.deepEqual(labels(model.root),[]);
  }
});

test('every bundled named term resolves in both languages, including indexed and scaled proud-skill values',()=>{
  const {source}=setup();
  assert.equal(Object.keys(data.terms).length,58);
  for(const locale of ['zh-Hans','en']){
    for(const id of Object.keys(data.terms)){
      const owner=source(10000000+Math.floor(Number(id)/10000)-1000,locale);
      const target=WikiTermCatalog.lookup(owner,'N'+id,data);
      assert.ok(target,locale+': '+id);
      assert.doesNotMatch(target.description,/\{PARAM#/);
      if(id==='11130002')assert.match(target.description,/0\.24%/);
      if(id==='11400001')assert.match(target.description,/40000/);
    }
  }
  assert.equal(WikiTermCatalog.lookup(source(10000112),'N11130002',data),undefined);
  assert.throws(()=>WikiTermCatalog.parse(file,'different revision'));
  const bad=JSON.parse(file);
  bad.parameters['1132101'][4]=null;
  assert.throws(()=>WikiTermCatalog.parse(JSON.stringify(bad),refs.upstreamRevision));
});

test('unresolved, repeated and broken links keep readable labels; a cycle cannot expand recursively',async()=>{
  const {state,source,create}=setup(),owner=source(10000112),model=create();
  const raw='A {LINK#X123}unknown{/LINK} and {LINK#S11122}shown(/LINK), {LINK#S11122}again{/LINK}.'+
    ' {LINK#P11122}wrong kind{/LINK} {LINK#S123123}missing{/LINK} {LINK#S11125}unclosed';
  model.reset(owner,raw);
  assert.equal(text(model.root),'A unknown and shown, again. wrong kind missing unclosed');
  assert.deepEqual(labels(model.root),['S11122']);
  assert.equal(model.root.parts.filter(p=>p.key==='S11122').length,2);
  assert.equal(state.reads+state.identities,0);
  const first=owner.skills.find(s=>s.key==='S11122'),second=owner.skills.find(s=>s.key==='S11125');
  first.description='see {LINK#S11125}next{/LINK}';second.description='see {LINK#S11122}previous{/LINK}';
  model.reset(owner,'Read {LINK#S11122}this{/LINK}');
  assert.ok(model.open(model.root.revision,'S11122'));assert.ok(model.open(model.detail.revision,'S11125'));
  assert.equal(text(model.detail),'see previous');
  assert.deepEqual(labels(model.detail),[]);assert.ok(!model.open(model.detail.revision,'S11122'));
  model.reset(owner,'Text {LINK#S111');assert.equal(text(model.root),'Text');
  assert.deepEqual(labels(model.root),[]);
  model.reset({...owner,locale:'ja'},' {LINK#N11120002}名前{/LINK} ');
  await model.enrich();assert.equal(text(model.root),'名前');assert.equal(state.reads,0);
});

test('a hidden block reads nothing, simultaneous N reads share a retry, and a stale result cannot change ownership',async()=>{
  const {state,source,create}=setup(),a=create(),b=create();
  const cn=source(10000112),en=source(10000112,'en');
  const link='{LINK#N11120002}term{/LINK}';
  a.reset(cn,link);b.reset(en,link);assert.equal(state.reads,0);
  state.broken=true;
  await Promise.all([a.enrich(),a.enrich(),b.enrich()]);
  assert.equal(state.reads,1);assert.ok(a.failed&&b.failed);assert.equal(text(b.root),'term');
  state.broken=false;
  let resolve;state.wait=new Promise(r=>resolve=r);
  const retry=Promise.all([a.enrich(),b.enrich()]);
  assert.equal(state.reads,2);
  const old=a.root.revision;
  a.reset(source(10000123),'a different character');
  resolve();await retry;
  assert.ok(!a.failed&&!b.failed);
  assert.equal(text(a.root),'a different character');assert.equal(a.detail,undefined);
  assert.ok(!a.open(old,'N11120002'));assert.ok(b.open(b.root.revision,'N11120002'));
  assert.equal(b.detail.target.name,'Off-the-Cuff Cookery Mode');
  b.reset(cn,link);await b.enrich();assert.ok(b.open(b.root.revision,'N11120002'));
  assert.equal(b.detail.target.name,'即兴烹饪模式');assert.equal(state.reads,2);
  state.talentGate=new Promise(r=>resolve=r);
  a.reset(source(10000123),'{LINK#T1231}first{/LINK}');
  const pending=a.enrich();a.close();resolve();await pending;
  assert.deepEqual(labels(a.root),[]);assert.equal(a.detail,undefined);
  const ui=read('components/WikiTermDescription');
  assert.match(ui,/onVisibleAreaChange\(\[0\]/);
  assert.match(ui,/Span\(part\.text\)[\s\S]{0,240}\.onClick/);
  assert.match(ui,/\.hoverEffect\(HoverEffect\.Highlight\)\.accessibilityText\(link\.text\)/);
  assert.match(ui,/UiSurface\.dialogMaterial/);
  assert.match(ui,/UiSurface\.scrollEdge\(false,/);
  assert.doesNotMatch(ui,/openLink|openUrl|http:|https:|\.maxLines/);
});

test('skill-table failure keeps verified talent links and plain names independent of unavailable numeric parameters',async()=>{
  const {source,create}=setup(),owner=source(10000123),card=create();
  owner.skills=[];
  card.reset(owner,owner.talents[3].description);await card.enrich();
  assert.ok(card.open(card.root.revision,'T1231'));
  assert.equal(card.detail.target.name,'红土之逆');
  const fallback=source(10000112);fallback.skills=[];
  card.reset(fallback,'{LINK#N11120002}A{/LINK} {LINK#S11122}B{/LINK} {LINK#P1122101}C{/LINK}');
  await card.enrich();
  assert.deepEqual(labels(card.root),['N11120002']);
  assert.equal(text(card.root),'A B C');
  const ifa=source(10000113);ifa.skills=[];
  card.reset(ifa,'{LINK#N11130002}救援要义{/LINK}');await card.enrich();
  assert.equal(text(card.root),'救援要义');assert.deepEqual(labels(card.root),[]);
});

test('enhanced references require the matching id, icon, localized title and enhanced text',async()=>{
  for(const locale of ['zh-Hans','en']){
    const {source,create}=setup(),owner=source(10000038,locale),card=create();
    const six=refs.avatars[10000038][5].special[locale],two=refs.avatars[10000038][1].special[locale];
    assert.match(six,/\{LINK#TE382\}/);
    card.reset(owner,six);await card.enrich();
    assert.equal(text(card.root),wiki.cleanText(six));
    assert.ok(card.open(card.root.revision,'TE382'));
    assert.equal(text(card.detail),wiki.cleanText(two));
    assert.ok(card.open(card.detail.revision,'P382201'));
    assert.equal(card.detail.target.name,locale==='en'?"Homuncular Nature":'瓶中人的天慧');
    card.reset(owner,'{LINK#TE382}wrong title{/LINK}');await card.enrich();assert.deepEqual(labels(card.root),[]);
    owner.talents[1].icon='different';card.reset(owner,six);await card.enrich();
    assert.ok(!card.open(card.root.revision,'TE382'));
    assert.equal(text(card.root),wiki.cleanText(six));
  }
});

test('native Back pops a nested explanation before dismissing and other dismiss actions exit immediately',async()=>{
  const src=read('components/WikiTermDescription');
  const logic=src.slice(src.indexOf('export struct'),src.indexOf('  @Builder'))
    .replace('export struct','export class')+'}';
  const result=ts.transpileModule(logic,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
  assert.equal(result.diagnostics.length,0);
  const {source,create}=setup(),exports={},owner=source(10000112),model=create();
  let dismissals=0,scrolls=0;
  vm.runInNewContext(result.outputText,{exports,State(){},Prop(){},Watch:()=>()=>{},StorageProp:()=>()=>{},
    Scroller:class{scrollEdge(edge){assert.equal(edge,1);scrolls++;}},Edge:{Top:1},DismissReason:{PRESS_BACK:0},
    WikiTermSource:models.WikiTermSource,WikiTermViewModel:class{constructor(){return model;}}});
  const card=new exports.WikiTermDescription();
  card.source=owner;card.raw=owner.talents[0].description;card.aboutToAppear();
  card.open(model.root.revision,'S11122');await new Promise(resolve=>setImmediate(resolve));
  assert.equal(card.shown,true);
  card.open(model.detail.revision,'N11120002');assert.equal(model.detail.target.key,'N11120002');
  const act=reason=>card.requestDismiss({reason,dismiss(){dismissals++;}});
  act(0);assert.equal(model.detail.target.key,'S11122');assert.equal(dismissals,0);assert.equal(scrolls,2);
  act(0);assert.equal(dismissals,1);
  card.open(model.detail.revision,'N11120002');
  for(const reason of [1,2,3])act(reason);
  assert.equal(dismissals,4);assert.equal(model.detail.target.key,'N11120002');
  card.shown=false;card.sheetChanged();assert.equal(model.detail,undefined);
  assert.match(src,/onWillDismiss: \(action: DismissSheetAction\): void => this\.requestDismiss\(action\)/);
  assert.match(src,/\.constraintSize\(\{ minHeight: 44 \}\)\.padding\(\{ right: 48 \}\)\s+Scroll\(this.detailScroll\)/);
  assert.ok(src.includes("height: this.wide ? '78%' : '76%'"));
  assert.match(src,/\.lineSpacing\(LengthMetrics\.fp\(sheet \? 4 : 2\)\)/);
});
