// Exercise the registered @Entry adapters separately from the embeddable ArkUI content.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const base = path.resolve(__dirname,'../entry/src/main');
const pages = JSON.parse(fs.readFileSync(path.join(base,'resources/base/profile/main_pages.json'),'utf8')).src;
const source = name => fs.readFileSync(path.join(base,'ets',name+'.ets'),'utf8').replaceAll('\r\n','\n');
function compile(code, mocks={}) {
  const out=ts.transpileModule(code,{compilerOptions:{module:ts.ModuleKind.CommonJS,
    target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
  assert.equal(out.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(out.outputText,{exports,State(){},require:()=>({KeyCode:{}}),...mocks});
  return exports;
}
const {EmbeddedBack}=compile(source('common/DesktopNavigation'));
function adapter(name) {
  const text=source('pages/'+name);
  const start=text.indexOf('@Entry\n@Component\nstruct '+name+'Route {');
  assert.ok(start>=0,name);
  const route=text.slice(start);
  // The official compiler requires an ArkUI container root on @Entry. Preserve the child call in the host test.
  assert.match(route,/build\(\) \{\s*Stack\(\) \{\s*\w+Page\(/);
  const body=route.replace('@Entry\n@Component\nstruct','export class')
    .replace("    Stack() {\n",'').replace("\n    }.width('100%').height('100%')",'');
  let props;
  const {AchievementImportLink}=compile(source('common/AchievementImportLink'));
  const Root=compile(body,{EmbeddedBack,AchievementImportLink,[name]:(options={})=>{props=options;}})[name+'Route'];
  const root=new Root();
  return {root,render:()=>{root.build();return props;}};
}

test('every registered route has one private entry with no parent-only properties',()=>{
  assert.equal(new Set(pages).size,pages.length);
  for(const name of pages){
    const text=source(name);
    const entries=[...text.matchAll(/^[ \t]*@Entry\s*@Component\s+struct\s+(\w+)\s*\{/gm)];
    assert.equal(entries.length,1,name);
    const tail=text.slice(entries[0].index);
    assert.doesNotMatch(tail.slice(0,tail.indexOf('build()')),/@(?:Prop|ObjectLink|Link)\b/,name);
    if(entries[0][1].endsWith('PageRoute')){
      const short=name.slice('pages/'.length);
      assert.ok(text.includes('@Component\nexport struct '+short+' {'),short);
      const {render}=adapter(short);
      assert.equal(render().embedMode,undefined,short+' standalone mode is never inherited from a shell');
    }
  }
});

test('each details route owns a back dispatcher independent from another window and an old detach',()=>{
  const targets={AchievementPage:2,CharacterPage:4,SpiralAbyssPage:6,RoleCombatPage:7,HardChallengePage:8,
    WikiAvatarPage:9,WikiWeaponPage:10,WikiMonsterPage:11};
  for(const [name,index] of Object.entries(targets)){
    const a=adapter(name),b=adapter(name);
    const first=a.render().embeddedBack,second=b.render().embeddedBack;
    assert.notEqual(first,second);assert.equal(a.root.onBackPress(),false);
    const detachOld=first.attach(index,()=>false);
    let calls=0;
    const release=first.attach(index,()=>++calls===1);detachOld();
    assert.equal(b.root.onBackPress(),false);
    assert.equal(a.root.onBackPress(),true);assert.equal(a.root.onBackPress(),false);
    release();assert.equal(a.root.onBackPress(),false);assert.equal(calls,2);
  }
});

test('visibility is propagated on hide and resume without affecting other routes',()=>{
  const index=source('pages/Index');
  for(const name of ['AccountInsightsPage','UserPage','AnnouncementPage','CalendarPage','CharacterPage',
    'SpiralAbyssPage','RoleCombatPage','HardChallengePage','SettingPage','WishHistoryPage','BackpackPage','HelpPage','UpdatePage']){
    const a=adapter(name),b=adapter(name);
    assert.equal(a.render().routeVisible,true);
    a.root.onPageHide();assert.equal(a.render().routeVisible,false);assert.equal(b.render().routeVisible,true);
    a.root.onPageShow();assert.equal(a.render().routeVisible,true);
    const child=source('pages/'+name);
    assert.ok(child.includes("@Prop @Watch('onRouteVisibility') routeVisible: boolean"),name);
    const embedded=index.split('\n').find(line=>line.includes(name+'({ embedMode: true'));
    if(embedded)assert.match(embedded,/routeVisible: this\.homeRouteVisible/);
  }
  assert.match(index,/routeVisible: this\.homeRouteVisible && \(this\.isWide \? this\.currentIndex === 1 : this\.phoneTab === 1\)/);
});

test('achievement paste offers stay with the visible window and unsubscribe on exit',()=>{
  const a=adapter('AchievementPage'),b=adapter('AchievementPage'),listeners=new Set();
  const hub={on(key,fn){assert.equal(key,'hutao.achievement.offerPaste');listeners.add(fn);},
    off(key,fn){assert.equal(key,'hutao.achievement.offerPaste');listeners.delete(fn);}};
  const context={eventHub:hub};
  a.root.getUIContext=()=>({getRouter:()=>({getParams:()=>({offerUiafPaste:true})}),getHostContext:()=>context});
  b.root.getUIContext=()=>({getRouter:()=>({getParams:()=>({offerUiafPaste:'true'})})});
  a.root.aboutToAppear();b.root.aboutToAppear();
  assert.equal(a.render().pasteRequest,1);assert.equal(b.render().pasteRequest,0);
  a.root.onPageShow();a.root.onPageShow();assert.equal(listeners.size,1);
  const notify=[...listeners][0];notify();assert.equal(a.render().pasteRequest,2);
  a.root.onPageHide();assert.equal(listeners.size,0);notify();assert.equal(a.render().pasteRequest,0);
  a.root.onPageShow();assert.equal(listeners.size,1);
  a.root.aboutToDisappear();assert.equal(listeners.size,0);
});
