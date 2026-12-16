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
  const {WikiTermViewModel,WikiTermTone}=load('viewmodel/WikiTermViewModel',{
    '../service/WikiMetaService':{WikiMetaService:wiki},'../service/WikiTermService':service,
    '../model/WikiTerm':models,'../service/CharacterConstellationService':{CharacterConstellationService:{
      async load(){state.identities++;await state.talentGate;return refs.avatars;}
    }},
  });
  function source(id,locale='zh-Hans'){
    const talents=base.find(a=>a.id===id).talents;
    const display=locale==='en'?english.find(a=>a.id===id).talents:talents;
    const projected=wiki.readSkills(talents.map((t,index)=>({...t,canonicalName:t.n,...display[index]})),true);
    return service.WikiTermService.create(id,locale,skills[locale][id],projected);
  }
  return {state,source,create:()=>new WikiTermViewModel(),tone:WikiTermTone};
}
const labels=doc=>Array.from(doc.links,part=>part.key);
const text=doc=>doc.parts.map(p=>p.text).join('');
test('Ayaka headings, elemental damage, italics and ordinary constellations follow the active language and selection',async()=>{
  for(const locale of ['zh-Hans','en']){
    const {state,source,create,tone}=setup(),owner=source(10000002,locale),card=create();
    const attack=owner.skills.find(s=>s.key==='S10024').description;
    const skill=owner.skills.find(s=>s.key==='S10018').description;
    const marked=style=>Array.from(card.root.parts.filter(p=>p.tone===style),p=>p.text);
    card.reset(owner,attack);
    assert.equal(text(card.root),wiki.cleanText(attack));
    assert.deepEqual(marked(tone.Emphasis),locale==='en'?
      ['Normal Attack','Charged Attack','Plunging Attack']:['普通攻击','重击','下落攻击']);
    card.reset(owner,skill);assert.equal(text(card.root),wiki.cleanText(skill));
    assert.deepEqual(marked(tone.Cryo),[locale==='en'?'AoE Cryo DMG':'冰元素范围伤害']);
    assert.deepEqual(marked(tone.Emphasis),[]);
    assert.equal(card.root.parts.at(-1).italic,true);
    assert.equal(card.root.parts.find(p=>p.tone===tone.Cryo).italic,false);
    const first=owner.talents[0].description;
    assert.ok(first.includes('<color=#')&&!first.includes('{LINK#'));
    card.reset(owner,first);assert.equal(text(card.root),wiki.cleanText(first));
    assert.ok(marked(tone.Cryo).length&&marked(tone.Emphasis).length);
    const venti=source(10000022,locale);
    const special=refs.avatars[10000022].map(t=>t.special?.[locale]).find(t=>t?.includes('80FFD7FF'));
    assert.ok(wiki.hasTermMarkup(special));card.reset(venti,special);
    assert.equal(text(card.root),wiki.cleanText(special));assert.ok(marked(tone.Anemo).length);
    card.reset(venti,'No extra styles');await card.enrich();
    assert.equal(card.root.parts.length,1);assert.equal(card.root.parts[0].tone,tone.Plain);
    assert.equal(card.root.parts[0].italic,false);assert.equal(state.reads+state.identities,0);
  }
  const entry={n:'test',d:'<color=#FF9999FF>Pyro</color>',i:'icon'};
  assert.equal(wiki.readSkills([entry])[0].linked,undefined,'ordinary skill summaries do not retain a second rich catalog');
  const talent=wiki.readSkills([entry],true)[0];
  assert.equal(talent.linked,entry.d);assert.equal(talent.d,'Pyro');
  assert.match(read('service/WikiMetaService'),/a\.talents = WikiMetaService\.readSkills\(o\['talents'\], true\)/);
  assert.match(read('components/WikiAvatarConstellations'),/WikiMetaService\.hasTermMarkup\(this\.vm\.rawSpecial/);
});

test('styles can cross link boundaries without changing link ownership, whitespace or local navigation',async()=>{
  const {state,source,create,tone}=setup(),owner=source(10000112,'en'),card=create();
  const raw='#Read <i>the {LINK#S11122}low <color=#99FFFFFF>temperature</color>{/LINK} notes</i>'+
    ' and <color=#FFD780FF>{LINK#N11120002}cookery(/LINK)</color> for {NICKNAME}.{NON_BREAK_SPACE}';
  card.reset(owner,raw);
  assert.equal(text(card.root),wiki.cleanText(raw));
  assert.equal(text(card.root),'Read the low temperature notes and cookery for Traveler.');
  const first=card.root.revision;
  assert.deepEqual(labels(card.root),['S11122']);assert.equal(state.reads,0);
  await card.enrich();assert.equal(state.reads,1);assert.equal(text(card.root),wiki.cleanText(raw));
  assert.deepEqual(labels(card.root),['S11122','N11120002']);
  const links=card.root.parts.filter(p=>p.key);
  assert.deepEqual(Array.from(links,p=>[p.text,p.key,p.italic,p.tone]),[
    ['low ','S11122',true,tone.Plain],['temperature','S11122',true,tone.Cryo],
    ['cookery','N11120002',false,tone.Emphasis]]);
  assert.equal(card.open(first,'S11122'),false,'enrichment replaces the earlier actions');
  assert.ok(card.open(card.root.revision,'N11120002'));
  assert.equal(text(card.detail),wiki.cleanText(card.detail.target.description));
  assert.ok(card.detail.parts.some(part=>part.tone===tone.Emphasis));
  const old=card.detail.revision;
  card.reset(source(10000002),'Different skill');assert.equal(card.detail,undefined);
  assert.equal(card.open(old,'S11122'),false);
});

test('unknown, mismatched, oversized and excessive styles fall back to the original readable links',()=>{
  const {source,create,tone}=setup(),owner=source(10000112,'en'),card=create();
  for(const marker of [
    '<color=#12345678>unknown</color>', '<color=#FFACFFFF>incomplete',
    '<i><color=#FFD780FF>crossed</i></color>', '<color=#99FFFFFF>ok</color><b>unknown</b>',
    '<i>one</i><i>two</i></i>', '<i>'.repeat(9)+'deep'+'</i>'.repeat(9),
    '<i>word</i>'.repeat(140), '<i>'+'x'.repeat(8193)+'</i>'
  ]){
    const raw='Before '+marker+' and {LINK#S11122}cooking{/LINK} after';
    card.reset(owner,raw);assert.equal(text(card.root),wiki.cleanText(raw));
    assert.ok(card.root.parts.every(p=>p.tone===tone.Plain&&!p.italic));
    assert.deepEqual(labels(card.root),['S11122']);
    assert.ok(card.open(card.root.revision,'S11122'));
  }
});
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

function articleHarness(){
  const src=read('components/WikiTermDescription');
  const logic=src.slice(src.indexOf('export struct'),src.indexOf('  @Builder'))
    .replace('export struct','export class')+'}';
  const result=ts.transpileModule(logic,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
  assert.equal(result.diagnostics.length,0);
  const {source,create,tone}=setup(),exports={},owner=source(10000112),model=create();
  let scrolls=0;
  vm.runInNewContext(result.outputText,{exports,State(){},Prop(){},Watch:()=>()=>{},StorageProp:()=>()=>{},
    WikiTermTone:tone,$r:key=>key,
    Scroller:class{scrollEdge(edge){assert.equal(edge,1);scrolls++;}},Edge:{Top:1},DismissReason:{PRESS_BACK:0},
    WikiTermSource:models.WikiTermSource,WikiTermViewModel:class{constructor(){return model;}}});
  const card=new exports.WikiTermDescription();
  return {src,card,owner,model,tone,scrolls:()=>scrolls};
}

test('skill styles use paired resource colors legible on card, inset and sheet surfaces',()=>{
  const {src,card,owner,model,tone}=articleHarness();
  const samples=[
    ['FFD780FF','Emphasis'],['FF9999FF','Pyro'],['80C0FFFF','Hydro'],['80FFD7FF','Anemo'],
    ['FFACFFFF','Electro'],['99FF88FF','Dendro'],['99FFFFFF','Cryo'],['FFE699FF','Geo'],
  ];
  const raw=samples.map(([code,name])=>'<color=#'+code+'>'+name+'</color>').join(' ');
  model.reset(owner,raw);assert.equal(text(model.root),wiki.cleanText(raw));
  const marked=model.root.parts.filter(part=>part.tone!==tone.Plain);
  assert.deepEqual(Array.from(marked,part=>[part.text,part.tone]),samples.map(([,name])=>[name,tone[name]]));
  const palette=Array.from(marked,p=>card.toneColor(p.tone));
  assert.deepEqual(palette,samples.map(([,name])=>name==='Emphasis'?'app.color.notice_text':'app.color.wiki_'+name.toLowerCase()+'_text'));
  assert.equal(card.toneColor(tone.Plain),'app.color.app_primary_text');
  assert.match(src,/fontColor\(this\.toneColor\(part\.tone\)\)/);
  assert.match(src,/WikiTermTone\.Emphasis \? FontWeight\.Bold/);
  assert.match(src,/fontStyle\(part\.italic \? FontStyle\.Italic/);
  const rgb=value=>value.slice(-6).match(/../g).map(c=>parseInt(c,16));
  const over=(value,bg)=>rgb(value).map((channel,i)=>bg[i]+(channel-bg[i])*parseInt(value.slice(1,3),16)/255);
  const lum=channels=>channels.map(channel=>channel/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4)
    .reduce((sum,x,i)=>sum+x*[.2126,.7152,.0722][i],0);
  for(const theme of ['base','dark']){
    const table=JSON.parse(fs.readFileSync(path.join(root,'resources',theme,'element/color.json'),'utf8'));
    const colors=Object.fromEntries(table.color.map(row=>[row.name,row.value]));
    for(const surface of ['card_surface','card_glass','sheet_material_tint']){
      const panel=over(colors[surface],Array(3).fill(theme==='base'?100:165));
      for(const ink of palette){
        const value=colors[ink.split('.').at(-1)];assert.match(value,/^#[0-9a-f]{6}$/i);
        for(const background of [panel,over(colors.card_inner_tint,panel)]){
          const a=lum(rgb(value)),b=lum(background);
          assert.ok((Math.max(a,b)+.05)/(Math.min(a,b)+.05)>=4.5,[theme,surface,ink].join(' '));
        }
      }
    }
  }
});

test('native Back pops a nested explanation before dismissing and other dismiss actions exit immediately',async()=>{
  const {src,card,owner,model,scrolls}=articleHarness();
  let dismissals=0;
  card.source=owner;card.raw=owner.talents[0].description;card.aboutToAppear();
  card.open(model.root.revision,'S11122');await new Promise(resolve=>setImmediate(resolve));
  assert.equal(card.shown,true);
  card.open(model.detail.revision,'N11120002');assert.equal(model.detail.target.key,'N11120002');
  const act=reason=>card.requestDismiss({reason,dismiss(){dismissals++;}});
  act(0);assert.equal(model.detail.target.key,'S11122');assert.equal(dismissals,0);assert.equal(scrolls(),2);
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
