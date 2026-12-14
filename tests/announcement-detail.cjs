// VM-run production lifecycle methods. ArkWeb rendering, focus and gesture dispatch require a device.
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const assert=require('node:assert/strict');
const test=require('node:test');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const source=name=>fs.readFileSync(path.resolve(__dirname,'../entry/src/main/ets',name+'.ets'),'utf8').replaceAll('\r\n','\n');
const next=()=>new Promise(resolve=>setImmediate(resolve));
function compile(text,bindings){
  const compiled=ts.transpileModule(text,{compilerOptions:{
    target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,experimentalDecorators:true},reportDiagnostics:true});
  assert.equal(compiled.diagnostics.length,0);
  const exports={};
  vm.runInNewContext(compiled.outputText,{exports,State(){},Prop(){},StorageProp:()=>()=>{},Watch:()=>()=>{},
    require:key=>{assert.ok(bindings[key],'unmocked '+key);return bindings[key];}});
  return exports;
}
function harness(){
  const state={params:{annId:11,region:'cn_qd01',language:'ja-jp',level:54,
    title:'<test>',banner:'https://example.com/banner.png',url:'https://www.miyoushe.com/ys/article/1'},
    requests:[],loads:[],opens:[],stops:0,backs:0};
  const svc=source('service/AnnouncementService');
  const validator=compile('export class Validator {\n'+svc.slice(svc.indexOf('  static officialUrl(')),{}).Validator;
  const api={officialUrl:validator.officialUrl,getInstance:()=>({
    async fetchContent(...args){return new Promise((resolve,reject)=>state.requests.push({args,resolve,reject}));}
  })};
  const kit={
    '@kit.ArkUI':{router:{getParams:()=>state.params,back:()=>{state.backs++;}}},
    '@kit.ArkWeb':{webview:{WebviewController:class{
      loadData(...args){if(state.failRender)throw Error('not ready');state.loads.push(args);}
      loadUrl(url){state.opens.push(url);}
      stop(){state.stops++;}
    }}},
    '../service/AnnouncementService':{AnnouncementService:api},
    '../model/RegionalContent':{AnnouncementContext:class{
      static create(region,language,level){if(region==='invalid')throw Error('invalid');return {region,language,level};}
    }},
    '../common/Logger':{Logger:{warn(){}}},
  };
  const pageSource=source('pages/AnnouncementDetailPage');
  const pageText=pageSource.slice(0,pageSource.indexOf('  build() {')).replace('@Entry\n@Component\nstruct','export class')+'}';
  const origSource=source('components/AnnouncementOriginal');
  const origText=origSource.slice(0,origSource.indexOf('  build() {')).replace('@Component\nexport struct','export class')+'}';
  const Detail=compile(pageText,kit).AnnouncementDetailPage;
  const Original=compile(origText,kit).AnnouncementOriginal;
  const detail=new Detail();
  detail.getUIContext=()=>({getRouter:()=>kit['@kit.ArkUI'].router});
  return {state,api,detail,original:new Original(),pageSource,origSource};
}
test('a missing article can retry in place and waits for the controller before rendering',async()=>{
  const {state,detail}=harness();detail.aboutToAppear();
  assert.deepEqual(state.requests[0].args,[11,'cn_qd01',54,'ja-jp']);
  state.requests[0].reject(Error('unavailable'));await next();
  assert.equal(detail.htmlReady,false);assert.equal(detail.isLoading,false);
  const retry=detail.loadAndRender();state.requests[1].resolve('  ');await retry;assert.equal(detail.htmlReady,false);
  const render=detail.loadAndRender();state.requests[2].resolve('<p style="color:rgba(0,0,0,1)">Hello</p>');
  await render;assert.equal(detail.htmlReady,true);assert.equal(state.loads.length,0);
  detail.controllerReady=true;detail.loadDocument();detail.loadDocument();
  assert.equal(state.loads.length,1);assert.match(state.loads[0][0],/&lt;test&gt;/);assert.match(state.loads[0][0],/script-src 'none'/);
  detail.openOriginal(detail.officialUrl);assert.equal(detail.showWeb,true);
  detail.isDark=true;detail.onDarkChanged();assert.equal(state.loads.length,1);
  assert.equal(detail.onBackPress(),true);assert.equal(detail.showWeb,false);
  assert.equal(state.loads.length,2);assert.match(state.loads[1][0],/color:rgba\(255,255,255,1\)/);
  assert.equal(state.requests.length,3);assert.equal(detail.onBackPress(),false);
  detail.back();assert.equal(state.backs,1);
  state.failRender=true;detail.isDark=false;detail.onDarkChanged();assert.equal(detail.htmlReady,false);
});
test('a stale response cannot close a retry or restore an article after departure',async()=>{
  const {state,detail}=harness();detail.aboutToAppear();const newer=detail.loadAndRender();
  state.requests[0].resolve('old');await next();assert.equal(detail.isLoading,true);
  detail.aboutToDisappear();state.requests[1].resolve('new');await newer;
  assert.equal(detail.htmlReady,false);assert.equal(state.loads.length,0);assert.equal(state.stops,1);
  detail.openOriginal(state.params.url);assert.equal(detail.showWeb,false);
  const invalid=harness();invalid.state.params.region='invalid';invalid.detail.aboutToAppear();
  await invalid.detail.loadAndRender();assert.equal(invalid.state.requests.length,0);
});
test('official navigation is gesture-driven and uses an independent private controller',async()=>{
  const {state,api,detail,original,pageSource,origSource}=harness();
  detail.aboutToAppear();state.requests[0].resolve('body');await next();
  const gesture=url=>({data:{isMainFrame:()=>true,isRequestGesture:()=>true,getRequestUrl:()=>url}});
  for(const bad of ['https://miyoushe.com.example.org/a','https://example.org/a','file:///data/local','javascript:0','https://act.mihoyo.com/\\bad']){
    assert.equal(api.officialUrl(bad),'');assert.equal(detail.interceptArticle(gesture(bad)),true);
    assert.equal(detail.showWeb,false);
  }
  const url='https://m.miyoushe.com/ys/#/article/42';
  assert.equal(detail.interceptArticle(gesture(url)),true);assert.equal(detail.webUrl,url);
  original.url=detail.webUrl;original.attached=true;original.load();
  assert.notEqual(original.controller,detail.controller);assert.deepEqual(state.opens,[url]);
  original.fail();assert.equal(original.failed,true);original.load();assert.equal(original.failed,false);
  original.aboutToDisappear();original.load();assert.equal(state.opens.length,2);
  for(const text of [pageSource,origSource]){
    assert.match(text,/incognitoMode: true/);assert.match(text,/\.fileAccess\(false\)/);
    assert.doesNotMatch(text,/UserService|OfficialWebBridgeService|setCookie|registerJavaScriptProxy/);
  }
});
