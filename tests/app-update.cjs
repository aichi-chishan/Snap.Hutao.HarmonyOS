// Production policy, transport and VM; HTTP/ability boundaries are counted doubles, never live downloads.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const os = require('node:os');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
const deferred = () => { let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b;});return {promise,resolve,reject}; };
const flush = async()=>{for(let i=0;i<30;i++)await Promise.resolve();};
function harness(){
 const state={requests:[],queue:[],links:[],linkGate:undefined,client:{name:'com.example.snaphutaoharmonyos',versionName:'1.21.0',versionCode:1002100},api:24,reads:0,prefs:new Map(),appStorage:new Map(),timer:undefined};
 const kits={
  'common/AppContext':{AppContextProvider:{getResourceManager:()=>({getRawFileContent:async name=>{
    assert.equal(name,'build-revision.txt');
    if(state.buildGate)await state.buildGate.promise;
    if(!state.revision)throw Error('no stamp');
    return new TextEncoder().encode(state.revision);
  }})}},
  '@kit.ArkTS':{util:{TextDecoder:{create:(encoding,options)=>{
   assert.equal(encoding,'utf-8');assert.equal(options.fatal,true);
   const decoder=new TextDecoder(encoding,options);return {decodeToString:value=>decoder.decode(value)};
  }}}},
  '@kit.NetworkKit':{http:{RequestMethod:{GET:'GET'},HttpDataType:{STRING:'STRING',ARRAY_BUFFER:'ARRAY_BUFFER'},createHttp:()=>{
   const handle={destroyed:0,destroy(){this.destroyed++;},async request(url,options){state.requests.push({url,options,handle});const next=state.queue.shift();if(next instanceof Error)throw next;if(next?.promise)return next.promise;return next||{responseCode:200,result:'[]'};}};return handle;
  }}},
  '@kit.AbilityKit':{bundleManager:{BundleFlag:{GET_BUNDLE_INFO_DEFAULT:0},getBundleInfoForSelfSync:()=>{state.reads++;return state.client;}}},
  '@kit.BasicServicesKit':{deviceInfo:{get sdkApiVersion(){return state.api;}}}
 };
 // UpdatePage 的「跳过此版本」读本机偏好；测试侧桩为空值（默认未跳过）。
 const prefs={getString:(key,fallback)=>state.prefs.get(key)??fallback,setString:(key,value)=>state.prefs.set(key,value)};
 const cache=new Map();
  function load(name){
   if(kits[name])return kits[name];if(cache.has(name))return cache.get(name);if(name.startsWith('components/'))return {};
   if(name==='data/prefs/PreferencesStore')return {PreferencesStore:prefs};
  let source=read(name);if(name==='pages/UpdatePage')source=source.slice(0,source.indexOf('  @Builder'))+'}';source=source.replace('export struct UpdatePage','export class UpdatePage');
  const out=ts.transpileModule(source,{reportDiagnostics:true,compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,experimentalDecorators:true}});assert.equal(out.diagnostics.length,0,name);
  const module={exports:{}};vm.runInNewContext(`(function(require,module,exports){${out.outputText}\n})`,{
   ArrayBuffer,Observed:v=>v,Entry:v=>v,Component:v=>v,Prop:()=>{},State:()=>{},StorageProp:()=>()=>{},Watch:()=>()=>{},
   AppStorage:{setOrCreate:(key,value)=>state.appStorage.set(key,value)},
   setTimeout:(callback,delay)=>{state.timer={callback,delay};return 1;},clearTimeout:()=>{state.timer=undefined;}
  })(id=>load(id.startsWith('@')?id:path.posix.normalize(path.posix.join(path.posix.dirname(name),id))),module,module.exports);cache.set(name,module.exports);return module.exports;
 }
 const policy=load('model/AppUpdate');const service=load('service/AppUpdateService');
 return {...policy,...service,state,load,VM:load('viewmodel/UpdateViewModel').UpdateViewModel,context:{openLink:async url=>{state.links.push(url);if(state.linkGate)await state.linkGate.promise;}},page:()=>new (load('pages/UpdatePage').UpdatePage)()};
}
const row=(tag,extra={})=>({tag_name:tag,html_url:`https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/releases/tag/${encodeURIComponent(tag)}`,name:tag,body:'Release notes',draft:false,prerelease:false,assets:[],...extra});
const manifest=(tag,extra={})=>'<!-- hutao-harmony-update:v1\n'+JSON.stringify({schema:1,bundleName:'com.example.snaphutaoharmonyos',tagName:tag,versionName:tag,versionCode:1002200,minimumApi:24,channel:'stable',...extra})+'\n-->';
const response=rows=>({responseCode:200,result:JSON.stringify(rows)});
const compare=(h,rows,channel=h.UpdateChannel.Stable)=>h.AppUpdatePolicy.evaluate(h.AppUpdatePolicy.parsePage(JSON.stringify(rows)),h.AppUpdateService.readClient(),channel);
function strictTypes() {
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'hutao-update-types-'));
 const names=['model/AppUpdate','service/AppUpdateService','viewmodel/UpdateViewModel',
   'model/RevisionHistory','model/RevisionText','service/RevisionHistoryService','viewmodel/RevisionHistoryViewModel'];
 for(const name of names){const filename=path.join(dir,name+'.ts');fs.mkdirSync(path.dirname(filename),{recursive:true});fs.writeFileSync(filename,read(name));}
 const prefs=path.join(dir,'data/prefs/PreferencesStore.ts');fs.mkdirSync(path.dirname(prefs),{recursive:true});
 fs.writeFileSync(prefs,'export class PreferencesStore {static getString(key:string,fallback:string):string{return fallback;}static setString(key:string,value:string):void{}}');
 const appContext=path.join(dir,'common/AppContext.ts');fs.mkdirSync(path.dirname(appContext),{recursive:true});
 fs.writeFileSync(appContext,'export class AppContextProvider {static getResourceManager(){return {async getRawFileContent(name:string):Promise<Uint8Array>{ return new Uint8Array(); }}}}');
 fs.writeFileSync(path.join(dir,'globals.d.ts'),`declare function Observed<T extends new (...args:never[])=>object>(value:T):T;
 declare const AppStorage:{setOrCreate<T>(key:string,value:T):void};
 declare module '@kit.AbilityKit' {export namespace common {interface UIAbilityContext {openLink(url:string):Promise<void>}};export namespace bundleManager {interface BundleInfo {name:string;versionName:string;versionCode:number};enum BundleFlag {GET_BUNDLE_INFO_DEFAULT};function getBundleInfoForSelfSync(flag:BundleFlag):BundleInfo}}
 declare module '@kit.BasicServicesKit' {export const deviceInfo:{sdkApiVersion:number};}
 declare module '@kit.ArkTS' {export namespace util {class TextDecoder {static create(encoding:string,options:{fatal:boolean}):TextDecoder;decodeToString(value:Uint8Array):string;}}}
 declare module '@kit.NetworkKit' {export namespace http {interface HttpResponse {responseCode:number;result:string|Object|ArrayBuffer};interface HttpRequest {destroy():void;request(url:string,options:{method:RequestMethod;header:Record<string,string>;connectTimeout:number;readTimeout:number;expectDataType:HttpDataType;maxLimit:number;maxRedirects:number;usingCache:boolean}):Promise<HttpResponse>};enum RequestMethod {GET};enum HttpDataType {STRING, ARRAY_BUFFER};function createHttp():HttpRequest;}}`);
 const program=ts.createProgram([...names.map(name=>path.join(dir,name+'.ts')),path.join(dir,'globals.d.ts')],{strict:true,noEmit:true,target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,experimentalDecorators:true,skipLibCheck:true});
 const errors=ts.getPreEmitDiagnostics(program).filter(d=>d.category===ts.DiagnosticCategory.Error);
 assert.equal(errors.length,0,ts.formatDiagnosticsWithColorAndContext(errors,{getCurrentDirectory:()=>dir,getCanonicalFileName:x=>x,getNewLine:()=> '\n'}));
}
(async()=>{
 await test('model/service/viewmodel pass strict host type checking',strictTypes);
 const digest=n=>n.toString(16).padStart(40,'0');
 const gitCommit=n=>({sha:digest(n),commit:{message:'change '+n+'\nfull body',author:{name:'author',date:'2026-12-13T00:00:00Z'}}});
 const gitFile=(filename,extra={})=>({filename,status:'modified',additions:2,deletions:1,patch:'@@ -1 +1 @@\n-old\n+new',...extra});
 const comparePage=(rows,extra={})=>({status:'ahead',total_commits:rows.length,base_commit:{sha:digest(50)},commits:rows,...extra});
 const revisions=h=>new (h.load('viewmodel/RevisionHistoryViewModel').RevisionHistoryViewModel)();
 await test('recycled revision rows refresh item, activation callback, status and patch state together',()=>{
   const h=harness(),source=read('components/RevisionRows').replaceAll('\r\n','\n');
   const plain=source.replaceAll('@Reusable\n@Component\nexport struct','export class')
     .replace(/  build\(\) \{[\s\S]*?\n  \}\n\}/g,'}');
   const out=ts.transpileModule(plain,{reportDiagnostics:true,compilerOptions:{
     module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
   assert.equal(out.diagnostics.length,0);
   const rows={};vm.runInNewContext(out.outputText,{exports:rows,Prop(){},require:id=>h.load('model/'+id.split('/').at(-1)),$r:key=>key});
   const commit=new rows.RevisionCommitRow(),entry=new rows.RevisionPathRow(),line=new rows.RevisionPatchLine();
   const chosen=[];const wrong=()=>assert.fail('retained a previous handler');
   commit.aboutToReuse({commit:{sha:'old'},onChoose:wrong});
   entry.aboutToReuse({entry:{path:'src/old.ets'},onChoose:wrong});
   commit.aboutToReuse({commit:{sha:digest(22)},onChoose:value=>chosen.push(value)});
   entry.aboutToReuse({entry:{path:'src/next.ets'},onChoose:value=>chosen.push(value)});
   commit.choose();entry.choose();assert.deepEqual(chosen,[digest(22),'src/next.ets']);
   const {RevisionView:View}=h.load('model/RevisionText');
   for(const view of [View.Before,View.After]){
     for(const literal of ['+literal','-literal','@@literal']){
       line.aboutToReuse({line:literal,view,limited:false});
       assert.equal(line.color(line.line),'app.color.text_primary');
     }
   }
   line.aboutToReuse({line:'+added',view:View.Context,limited:true});assert.equal(line.limited,true);
   assert.equal(line.color(line.line),'app.color.success_text');
   line.aboutToReuse({line:'-removed',view:View.Patch,limited:false});assert.equal(line.limited,false);
   assert.equal(line.color(line.line),'app.color.danger_text');assert.equal(line.color('@@'),'app.color.app_primary_text');
   for(const view of [View.Patch,View.Context]){
     line.aboutToReuse({line:' unchanged',view,limited:false});
     assert.deepEqual(['+a','-b','@@',line.line].map(text=>line.color(text)),
       ['app.color.success_text','app.color.danger_text','app.color.app_primary_text','app.color.text_primary']);
   }
   assert.equal((source.match(/\.onClick\(\(\): void => this\.choose\(\)\)/g)||[]).length,2);
 });
 await test('revision sheet edges belong to each vertical list and keep the path and patch text selectable',()=>{
   const panel=read('components/RevisionHistoryPanel'),rows=read('components/RevisionRows');
   for(const name of ['commitList','directoryList','patch']){
     const start=panel.indexOf('  '+name+'() {');
     assert.ok(start>=0,name);
     const body=panel.slice(start,panel.indexOf('\n  }',start));
     assert.match(body,/\bList\([\s\S]*?LazyForEach\([\s\S]*?\.cachedCount\(\d+\)\s*\.fadingEdge\(true, UiSurface\.scrollEdge\(true\)\)/,name);
   }
   assert.match(panel,/Text\(this\.vm\.file\.path\)[\s\S]*?\.copyOption\(CopyOptions\.LocalDevice\)/);
   assert.match(rows,/\.fontFamily\('monospace'\)\.fontColor\(this\.color\(this\.line\)\)[\s\S]*?\.copyOption\(CopyOptions\.LocalDevice\)/);
   assert.match(panel,/\.selected\(this\.vm\.source\.views\.indexOf\(this\.vm\.view\)\)/);
 });
 await test('revision text, hunk headings, status and metadata stay legible on the sheet over either wallpaper extreme',()=>{
   const rgb=hex=>hex.slice(-6).match(/../g).map(pair=>parseInt(pair,16));
   const luminance=channels=>{
     const [r,g,b]=channels.map(n=>n/255).map(n=>n<=0.04045?n/12.92:((n+0.055)/1.055)**2.4);
     return 0.2126*r+0.7152*g+0.0722*b;
   };
   for(const theme of ['base','dark']){
     const palette=JSON.parse(fs.readFileSync(path.resolve(root,'../resources',theme,'element/color.json'),'utf8')).color;
     const colors=Object.fromEntries(palette.map(item=>[item.name,item.value]));
     const tint=colors.sheet_material_tint,alpha=parseInt(tint.slice(1,3),16)/255;
     for(const background of [0,255]){
       const sheet=luminance(rgb(tint).map(channel=>alpha*channel+(1-alpha)*background));
       for(const key of ['text_primary','text_secondary','app_primary_text','success_text','danger_text']){
         const ink=luminance(rgb(colors[key]));
         const ratio=(Math.max(ink,sheet)+0.05)/(Math.min(ink,sheet)+0.05);
         assert.ok(ratio>=4.5,[theme,background,key,ratio].join(' '));
       }
     }
   }
 });
 await test('build provenance, pinned revision URLs, approved ranges and response identity are mandatory',async()=>{
   const h=harness(),{RevisionHistory:R}=h.load('model/RevisionHistory');
   const {RevisionHistoryService:service,RevisionHistoryRequest:Request}=h.load('service/RevisionHistoryService');
   for(const value of [undefined,'not a build\n',digest(80),digest(80)+'\n\n','a'.repeat(39)+'g\n']){
     h.state.revision=value;assert.equal(await service.buildRevision(),'');
   }
   h.state.revision=digest(80)+'\n';assert.equal(await service.buildRevision(),digest(80));
   for(const bad of ['main','../other','v1?foo','https://invalid.test/a','1.2.0/../private','a'.repeat(39),'v1...v2','v1%2Fref']){
     assert.equal(R.commitUrl(bad,'',1),'');assert.equal(R.commitUrl(digest(80),bad,1),'');
     assert.equal(R.filesUrl(bad,1),'');assert.equal(R.webUrl('v2.0.1.0','',bad),'');
   }
   for(const bad of [0,1.5,-1,Infinity,31]){
     assert.equal(R.commitUrl('v2.0.1.0','',bad),'');assert.equal(R.filesUrl(digest(22),bad),'');
   }
   assert.equal(await new Request().files('main',1,200),undefined);
   assert.equal(h.state.requests.length,0);
   assert.ok(R.commitUrl('v1.2.3-rc.1+build.3','',1).includes('sha=v1.2.3-rc.1%2Bbuild.3&'));
   assert.throws(()=>R.commits(JSON.stringify(comparePage([gitCommit(1)],{total_commits:2})),true,1),/Incomplete/);
   assert.throws(()=>R.commits(JSON.stringify([{...gitCommit(1),sha:'evil'}]),false,1),/commit/);
   assert.throws(()=>R.files(JSON.stringify({sha:digest(11),files:[]}),digest(12),100),/Unexpected/);
   for(const bad of ['../key','/absolute','a/../x','a//file','a\\b','a\nfile','a\u202efile']){
     assert.throws(()=>R.files(JSON.stringify({sha:digest(12),files:[gitFile(bad)]}),digest(12),100),/file name/);
   }
   const limited=R.files(JSON.stringify({sha:digest(9),files:[gitFile('binary',{patch:undefined}),
      gitFile('too-large',{patch:'a'.repeat(R.MAX_PATCH+1)}),gitFile('ok',{patch:'+yes'}),gitFile('over')] }),digest(9),5);
   assert.equal(limited.rows[0].clipped,false);assert.equal(limited.rows[1].clipped,true);
   assert.equal(limited.rows[2].patch,'+yes');assert.equal(limited.rows[3].patch,'');assert.equal(limited.clipped,true);
 });
 await test('only distinct stamped launches advance the local pair, without waiting for releases or retaining account data', async()=>{
   const key='installation.launched_builds_v1';
   async function launch(previous,current){
     const h=harness(),svc=h.load('service/RevisionHistoryService').RevisionHistoryService;
     if(previous!==undefined)h.state.prefs.set(key,previous);
     h.state.revision=current;h.state.buildGate=deferred();
     h.state.queue.push({responseCode:403,result:''});
     const run=h.AppUpdateService.startupCheck();
     assert.equal(h.AppUpdateService.startupCheck(),run);
     assert.equal((await run).status,'rate-limited');
     assert.equal(h.state.requests.length,1);assert.equal(h.state.prefs.get(key),previous);
     h.state.buildGate.resolve();
     const build=await svc.currentBuild();
     assert.equal(h.state.requests.length,1);
     return {h,build,baseline:svc.previousBuild(build),stored:h.state.prefs.get(key)};
   }
   const a=digest(70),b=digest(80);
   const first=await launch(undefined,a+'\n');assert.equal(first.stored,a+':');assert.equal(first.baseline,'');
   const change=await launch(first.stored,b+'\n');assert.equal(change.baseline,a);assert.equal(change.stored,b+':'+a);
   const same=await launch(change.stored,b+'\n');assert.equal(same.baseline,a);assert.equal(same.stored,change.stored);
   const missing=await launch(same.stored,'broken\n');assert.equal(missing.stored,same.stored);assert.equal(missing.baseline,'');
   const downgrade=await launch(missing.stored,a+'\n');assert.equal(downgrade.baseline,b);assert.equal(downgrade.stored,a+':'+b);
   for(const bad of [b+':'+b,b+':other',a+':'+b+':'+a,'main:'+b,'',42]){
     const reset=await launch(bad,b+'\n');assert.equal(reset.baseline,'');assert.equal(reset.stored,b+':');
   }
   const page=same.h.page();page.aboutToAppear();await flush();
   assert.equal(page.vm.build,b);assert.equal(page.releaseTag(),'');assert.equal(same.h.state.requests.length,1);
   const v=revisions(same.h),{RevisionMode:M,RevisionMessage:Msg}=same.h.load('model/RevisionHistory');
   same.h.state.queue.push(response(comparePage([gitCommit(79),gitCommit(80)],{base_commit:{sha:a}})));
   await v.activate('');assert.equal(v.mode,M.SincePrevious);assert.equal(v.previous,a);
   assert.deepEqual(Array.from(v.modes()),[M.SincePrevious,M.Build,M.Previous]);
   assert.deepEqual(Array.from(v.commits,x=>x.sha),[b,digest(79)]);
   assert.ok(same.h.state.requests.at(-1).url.includes('/compare/'+a+'...'+b+'?'));
   await v.open(same.h.context);assert.ok(same.h.state.links[0].endsWith('/compare/'+a+'...'+b));
   await v.choose(M.Compare);await v.choose(M.Release);await v.choose(999);assert.equal(same.h.state.requests.length,2);
   same.h.state.queue.push(response([gitCommit(70)]));await v.choose(M.Previous);
   assert.ok(same.h.state.requests.at(-1).url.includes('/commits?sha='+a+'&'));
   assert.equal(v.commits[0].sha,a);
   same.h.state.queue.push(response(comparePage([gitCommit(80)])));await v.choose(M.SincePrevious);
   assert.equal(v.message,Msg.Invalid);assert.equal(v.commits.length,0);
   same.h.state.queue.push(response(comparePage([gitCommit(80)])));await v.activate('v2.0.1.0');
   assert.equal(v.mode,M.Compare);assert.equal(v.modes().length,5);
   assert.equal(same.h.state.prefs.get(key),b+':'+a);assert.equal(same.h.state.prefs.size,1);
   const noStamp=revisions(missing.h);await noStamp.activate('');
   assert.equal(noStamp.message,Msg.Missing);assert.equal(noStamp.busy,false);assert.equal(noStamp.more,false);
   first.h.state.queue.push(response([gitCommit(70)]));
   const only=revisions(first.h);await only.activate('');assert.equal(only.mode,M.Build);
   assert.deepEqual(Array.from(only.modes()),[M.Build]);
 });
 await test('a late stamp cannot repopulate a detached update page',async()=>{
   const h=harness(),page=h.page();h.state.revision=digest(42)+'\n';h.state.buildGate=deferred();
   page.aboutToAppear();page.onPageHide();h.state.buildGate.resolve();await flush();
   assert.equal(page.vm.build,'');assert.equal(h.state.requests.length,0);
   page.onPageShow();await flush();assert.equal(page.vm.build,digest(42));assert.equal(h.state.prefs.size,0);
 });
 const raw=text=>({responseCode:200,result:new TextEncoder().encode(text).buffer});
 async function openFiles(h,files,parents=[{sha:digest(80)}]){
   const v=revisions(h);
   h.state.queue.push(response([gitCommit(81)]),response({sha:digest(81),parents,files}));
   await v.activate('v2.0.1.0');await v.selectCommit(digest(81));return v;
 }
 await test('full text is explicitly requested at the first parent and selected SHA, with escaped rename paths and no response links',async()=>{
   const h=harness(),{RevisionHistory:R}=h.load('model/RevisionHistory');
   const {RevisionView:View}=h.load('model/RevisionText');
   const file=gitFile('a b#%?.ets',{status:'renamed',previous_filename:'src/示例.ets',
     patch:'@@ -2 +2 @@ title\n-old\n+new\n@@ -5,0 +6 @@\n+extra',raw_url:'https://outside.invalid'});
   const v=await openFiles(h,[file],[{sha:digest(80)},{sha:digest(79)}]);
   v.enter(file.filename);assert.equal(v.canReadText(),true);assert.equal(h.state.requests.length,2);
   assert.deepEqual(Array.from(v.lines),file.patch.split('\n'));
   h.state.queue.push(raw('first\r\nold\r\na\r\nb\r\nc\r\nend\r\n'),raw('first\nnew\na\nb\nc\nextra\nend\n'));
   await Promise.all([v.loadText(),v.loadText()]);
   assert.equal(h.state.requests.length,4);assert.equal(v.view,View.Context);
   assert.deepEqual(Array.from(v.lines),[' first','-old','+new',' a',' b',' c','+extra',' end']);
   assert.equal(h.state.requests[2].url,R.API+'/contents/src/%E7%A4%BA%E4%BE%8B.ets?ref='+digest(80));
   assert.equal(h.state.requests[3].url,R.API+'/contents/a%20b%23%25%3F.ets?ref='+digest(81));
   for(const {options,handle} of h.state.requests.slice(2)){
     assert.equal(options.expectDataType,'ARRAY_BUFFER');assert.equal(options.maxLimit,262144);
     assert.equal(options.header.Accept,'application/vnd.github.raw+json');assert.equal(options.maxRedirects,0);
     assert.equal(options.usingCache,false);assert.equal(handle.destroyed,1);
     assert.equal(Object.keys(options.header).some(k=>/cookie|auth/i.test(k)),false);
   }
   for(const bad of ['','./a','../a','foo/..','/a','a//b','a\\b','foo\nbar','a\u202e','\ud800']){
     assert.equal(R.contentUrl(digest(81),bad),'');
   }
   assert.equal(R.contentUrl('main','README.md'),'');assert.equal(R.contentUrl('v2.0.1.0','README.md'),'');
   v.changeView(View.Before);assert.deepEqual(Array.from(v.lines),['first','old','a','b','c','end']);
   v.changeView(View.After);assert.equal(v.lines[1],'new');
   v.changeView(View.Patch);assert.equal(v.lines[0],'@@ -2 +2 @@ title');
   await v.loadText();assert.equal(h.state.requests.length,4);
   v.back();assert.equal(v.source,undefined);assert.equal(v.lines.length,0);assert.equal(v.file,undefined);
 });
 await test('unified expansion rejects inconsistent hunks and never invents unchanged context',()=>{
   const h=harness(),{RevisionText:T,RevisionView:V}=h.load('model/RevisionText');
   const merge=(patch,left=['a','b','c'],right=['a','d','c'])=>T.from(gitFile('a',{patch}),left,right);
   const good='@@ -1,3 +1,3 @@\n a\n-b\n+d\n c';
   assert.deepEqual(Array.from(merge(good).context),[' a','-b','+d',' c']);
   for(const bad of [good.replace('-b','-x'),good.replace('+d','+z'),good.replace(' a',' e'),good.slice(0,-3),
     '@@ -1 +2 @@\n-b\n+d','@@ -2 +2 @@\n-b\n+d\n@@ -2 +2 @@\n-b\n+d',
     '@@ -2 +2 @@\n-b\n+d\n+extra','@@ -8 +2 @@\n-b\n+d','@@ -2 +2 @@\n-b\n+d\nnot a marker',
     '@@ -1,3 +1,300 @@\n a\n-b\n+d\n c','@@ invalid','']){
     const result=merge(bad);assert.equal(result.views.includes(V.Context),false,bad);
     assert.deepEqual(Array.from(result.after),['a','d','c']);
   }
   assert.equal(merge('@@ -2 +2 @@\n-b\n+d',['a','b','c'],['a','d','extra']).context.length,0);
   assert.deepEqual(Array.from(merge('@@ -1 +0,0 @@\n-x',['x','y'],['y']).context),['-x',' y']);
   assert.deepEqual(Array.from(merge('@@ -0,0 +1 @@\n+x',['y'],['x','y']).context),['+x',' y']);
   const marker='\\ No newline at end of file';
   assert.deepEqual(Array.from(merge('@@ -1 +1 @@\n-x\n'+marker+'\n+y',['x'],['y']).context),['-x',marker,'+y']);
   const lines=Array.from({length:12000},(_,i)=>String(i));
   const after=lines.slice();after[6000]='new';
   const large=merge('@@ -6001 +6001 @@\n-6000\n+new',lines,after);
   assert.equal(large.context.length,12001);assert.equal(large.context.at(-1),' 11999');
   assert.equal(T.parse(lines.join('\n')+'\n').length,12000);
   assert.equal(T.parse('\n'.repeat(12001)),undefined);assert.equal(T.parse('a'.repeat(8193)),undefined);
 });
 await test('one-sided changes, empty files, unsupported patches and strict byte and UTF-8 bounds',async()=>{
   const h=harness(),{RevisionHistory:R,RevisionMessage:Msg}=h.load('model/RevisionHistory');
   const {RevisionView:View}=h.load('model/RevisionText');
   const v=await openFiles(h,[gitFile('first',{status:'added'}),gitFile('gone',{status:'removed'}),
     gitFile('binary',{patch:undefined}),gitFile('rename',{status:'renamed'}),gitFile('unknown',{status:'other'})]);
   v.enter('first');h.state.queue.push(raw(''));await v.loadText();
   assert.equal(v.view,View.After);assert.equal(v.lines.length,0);assert.equal(h.state.requests.length,3);
   assert.ok(h.state.requests.at(-1).url.endsWith('/contents/first?ref='+digest(81)));
   assert.deepEqual(Array.from(v.source.views),[View.Patch,View.After]);
   v.enter('gone');h.state.queue.push(raw('old'));await v.loadText();
   assert.equal(v.view,View.Before);assert.equal(v.lines[0],'old');assert.equal(h.state.requests.length,4);
   assert.ok(h.state.requests.at(-1).url.endsWith('/contents/gone?ref='+digest(80)));
   for(const name of ['binary','rename','unknown']){
     v.enter(name);assert.equal(v.canReadText(),false);await v.loadText();
     assert.equal(v.source,undefined);assert.equal(v.view,View.Patch);
   }
   assert.equal(h.state.requests.length,4);
   v.enter('first');
   for(const reply of [raw('a\0b'),raw('a\u202eb'),raw('a\n'.repeat(131073)),
     {responseCode:200,result:new Uint8Array([0xff,0xfe,0x00,0x00]).buffer},{responseCode:200,result:'binary'}]){
     h.state.queue.push(reply);await v.loadText();assert.equal(v.textMessage,Msg.NoText);assert.equal(v.source,undefined);
   }
   for(const reply of [{responseCode:429},{responseCode:404},{responseCode:302},Error('sensitive')]){
     h.state.queue.push(reply);await v.loadText();assert.equal(v.textMessage,reply.responseCode===429?Msg.RateLimited:Msg.TextFailed);
     assert.equal(v.view,View.Patch);assert.equal(v.lines[1],'-old');
   }
   const exact=('a'.repeat(63)+'\n').repeat(4096);
   assert.equal(exact.length,R.MAX_SOURCE_BYTES);
   h.state.queue.push(raw(exact));await v.loadText();assert.equal(v.lines.length,4096);
   for(const parents of [[{sha:'bad'}],[{sha:digest(81)}],{},null]){
     assert.throws(()=>R.files(JSON.stringify({sha:digest(81),parents,files:[]}),digest(81),100));
   }
   const initial=await openFiles(h,[gitFile('root',{status:'added'}),gitFile('no-parent')],[]);
   initial.enter('no-parent');assert.equal(initial.canReadText(),false);
   initial.enter('root');assert.equal(initial.canReadText(),true);
 });
 await test('both source requests are cancelled on switch, back and detach without clobbering a new selection',async()=>{
   const h=harness(),v=await openFiles(h,[gitFile('one'),gitFile('two')]);
   const {RevisionMessage:Msg}=h.load('model/RevisionHistory');
   const pending=()=>{
     const old=deferred(),fresh=deferred();
     h.state.queue.push(old,fresh);const task=v.loadText();
     assert.equal(v.busy,true);
     return async()=>{ old.resolve(raw('old'));fresh.resolve(raw('new'));await task; };
   };
   v.enter('one');const late=pending();v.enter('two');assert.equal(v.busy,false);
   const fresh=pending();await late();assert.equal(v.file.path,'two');assert.equal(v.busy,true);assert.equal(v.source,undefined);
   v.cancel();v.cancel();await fresh();assert.equal(v.textMessage,Msg.Cancelled);
   assert.equal(v.lines[1],'-old');assert.equal(v.source,undefined);
   const back=pending();v.back();await back();assert.equal(v.lines.length,0);assert.equal(v.source,undefined);
   v.enter('one');const exit=pending();v.detach();await exit();assert.equal(v.source,undefined);
   assert.ok(h.state.requests.every(r=>r.handle.destroyed===1));assert.equal(h.state.prefs.size,0);
   assert.equal(h.state.links.length,0);
 });
 await test('a file page from a different parent never changes the first-parent comparison',async()=>{
   const h=harness(),v=await openFiles(h,Array.from({length:100},(_,i)=>gitFile('item-'+i)));
   const {RevisionMessage:Msg}=h.load('model/RevisionHistory');
   h.state.queue.push(response({sha:digest(81),parents:[{sha:digest(40)}],files:[gitFile('unexpected')]}));
   await v.next();assert.equal(v.message,Msg.RangeChanged);assert.equal(v.entries.length,100);assert.equal(v.more,true);
   v.enter('item-1');h.state.queue.push(raw('left'),raw('right'));await v.loadText();
   assert.ok(h.state.requests.at(-2).url.endsWith('?ref='+digest(80)));
   assert.equal(v.source.context.length,0);assert.equal(v.lines[0],'right');
 });
 await test('revision history compares release to CI head, browses a commit tree and preserves selection across back steps',async()=>{
   const h=harness(),v=revisions(h),{RevisionStage:S}=h.load('model/RevisionHistory');
   const root='https://api.github.com/repos/aichi-chishan/Snap.Hutao.HarmonyOS';
   h.state.revision=digest(80)+'\n';h.state.queue.push(response(comparePage([gitCommit(79),gitCommit(80)])));
   assert.equal(h.state.requests.length,0);
   await v.activate('v2.0.1.0');
   assert.equal(h.state.requests[0].url,root+'/compare/v2.0.1.0...'+digest(80)+'?per_page=100&page=1');
   assert.deepEqual(Array.from(v.commits,c=>c.title),['change 80','change 79']);
   assert.equal(v.total,2);assert.equal(v.more,false);
   await v.open(h.context);assert.equal(h.state.links[0],root.replace('api.github.com/repos','github.com')+'/compare/v2.0.1.0...'+digest(80));
   await v.selectCommit(digest(1234));assert.equal(h.state.requests.length,1);
   const files=[gitFile('src/pages/B.ets'),gitFile('README.md'),gitFile('src/pages/A.ets',{previous_filename:'src/Old.ets',status:'renamed'}),
     gitFile('src/data/icon.png',{patch:undefined})];
   h.state.queue.push(response({sha:digest(80),files,html_url:'https://elsewhere.invalid'}));
   await v.selectCommit(digest(80));assert.equal(v.stage,S.Files);
   assert.equal(h.state.requests[1].url,root+'/commits/'+digest(80)+'?per_page=100&page=1');
   assert.deepEqual(Array.from(v.entries,x=>[x.name,x.count]),[['src/',3],['README.md',1]]);
   v.enter('src/');v.enter('src/pages/');assert.deepEqual(Array.from(v.entries,x=>x.name),['A.ets','B.ets']);
   v.enter('src/pages/A.ets');assert.equal(v.stage,S.Patch);assert.equal(v.file.previous,'src/Old.ets');assert.ok(v.file.patch.includes('+new'));
   v.enter('src/pages/B.ets');assert.equal(v.file.path,'src/pages/B.ets');
   await v.open(h.context);assert.ok(h.state.links[1].endsWith('/commit/'+digest(80)));
   v.back();assert.equal(v.directory,'src/pages/');v.back();assert.equal(v.directory,'src/');
   v.enter('src/data/');v.enter('src/data/icon.png');assert.equal(v.file.patch,'');
   v.back();v.back();v.back();v.back();assert.equal(v.stage,S.Commits);assert.equal(v.commits.length,2);
   for(const {options,handle} of h.state.requests) {
     assert.equal(options.method,'GET');assert.equal(options.maxRedirects,0);assert.equal(options.usingCache,false);
     assert.equal(handle.destroyed,1);assert.ok(options.maxLimit<=6*1024*1024);
     assert.equal(Object.keys(options.header).some(k=>/cookie|authorization/i.test(k)),false);
   }
   assert.equal(h.state.prefs.size,0);assert.equal(h.state.links.length,2);
 });
 await test('release-only and comparison pagination retain order and keep previous data on failure',async()=>{
   const h=harness(),v=revisions(h);
   const {RevisionMode:M,RevisionStage:S,RevisionMessage:Message}=h.load('model/RevisionHistory');
   const first=Array.from({length:30},(_,index)=>gitCommit(100-index));
   h.state.queue.push(response(first));await v.activate('v2.0.1.0');
   assert.equal(v.mode,M.Release);assert.equal(v.more,true);assert.equal(v.build,'');
   await v.choose(M.Build);assert.equal(h.state.requests.length,1);
   h.state.queue.push({responseCode:429,result:'private failure text'});await v.next();
   assert.equal(v.message,Message.RateLimited);assert.equal(v.commits.length,30);assert.equal(v.more,true);
   h.state.queue.push(response([gitCommit(71),gitCommit(70)]));await v.next();
   assert.equal(v.commits.length,31);assert.equal(v.more,false);assert.equal(v.commits.at(-1).sha,digest(70));
   assert.equal(h.state.requests[1].url,h.state.requests[2].url);assert.ok(h.state.requests[2].url.endsWith('per_page=30&page=2'));
   const files=Array.from({length:100},(_,i)=>gitFile('src/'+i+'.txt'));
   h.state.queue.push(response({sha:digest(70),files}));await v.selectCommit(digest(70));v.enter('src/');
   assert.equal(v.more,true);assert.equal(v.entries.length,100);
   h.state.queue.push(response({sha:digest(71),files:[]}));await v.next();assert.equal(v.entries.length,100);assert.equal(v.message,Message.Invalid);
   h.state.queue.push(response({sha:digest(70),files:[gitFile('src/b.txt')]}));await v.next();
   assert.equal(v.entries.length,101);assert.equal(v.directory,'src/');assert.equal(v.more,false);
   v.back();v.back();assert.equal(v.stage,S.Commits);
   h.state.revision=digest(150)+'\n';
   h.state.queue.push(response(comparePage(Array.from({length:100},(_,i)=>gitCommit(i+1)),{total_commits:101})));
   await v.activate('v2.0.1.0');assert.equal(v.more,true);assert.equal(v.commits[0].sha,digest(100));
   h.state.queue.push(response(comparePage([gitCommit(101)],{total_commits:101,base_commit:{sha:digest(55)}})));
   await v.next();assert.equal(v.message,Message.RangeChanged);assert.equal(v.commits.length,100);
   h.state.queue.push(response(comparePage([gitCommit(101)],{total_commits:101})));await v.next();
   assert.equal(v.commits.length,101);assert.equal(v.commits[0].sha,digest(101));assert.equal(v.more,false);
   h.state.queue.push(response(comparePage([],{status:'identical'})));await v.choose(M.Compare);assert.equal(v.notice,Message.Identical);
 });
 await test('changing history range, cancellation and closing invalidate every pending response and only destroy once',async()=>{
   const h=harness(),v=revisions(h),{RevisionMode:M,RevisionMessage:Message}=h.load('model/RevisionHistory');
   h.state.buildGate=deferred();const early=v.activate('v2.0.1.0');v.detach();h.state.buildGate.resolve();await early;
   assert.equal(h.state.requests.length,0);h.state.revision=digest(12)+'\n';
   const old=deferred();h.state.queue.push(old);const pending=v.activate('v2.0.1.0');await flush();
   h.state.queue.push(response([gitCommit(10)]));await v.choose(M.Release);
   old.resolve(response(comparePage([gitCommit(11)])));await pending;
   assert.equal(v.commits[0].sha,digest(10));assert.equal(v.mode,M.Release);assert.equal(v.busy,false);
   const stale=deferred();h.state.queue.push(stale);const file=v.selectCommit(digest(10));
   v.back();stale.resolve(response({sha:digest(10),files:[gitFile('late')]}));await file;
   assert.equal(v.entries.length,0);assert.equal(v.selected,undefined);
   const cancel=deferred();h.state.queue.push(cancel);const request=v.choose(M.Build);v.cancel();v.cancel();
   cancel.reject(Error('private failure text'));await request;assert.equal(v.message,Message.Cancelled);assert.equal(v.busy,false);
   h.state.queue.push({responseCode:404,result:'ignored'});await v.next();assert.equal(v.message,Message.Missing);
   const detached=deferred();h.state.queue.push(detached);const closing=v.next();v.detach();detached.resolve(response([gitCommit(10)]));await closing;
   assert.equal(v.commits.length,0);assert.equal(v.busy,false);assert.ok(h.state.requests.every(item=>item.handle.destroyed===1));
   const count=h.state.requests.length;await v.activate('../main');assert.equal(h.state.requests.length,count);
   await v.open(h.context);assert.equal(h.state.links.length,0);
   const page=read('pages/UpdatePage'),panel=read('components/RevisionHistoryPanel');
   assert.ok(page.includes('.bindSheet($$this.showRevisions, this.revisionPanel(),'));
   assert.match(page,/RevisionHistoryPanel\(\{ tag: this\.releaseTag\(\) \}\)/);
   assert.match(panel,/Number\(area\.width\) >= 840/);assert.equal((panel.match(/LazyForEach\(/g)||[]).length,3);
   assert.match(panel,/this\.vm\.detach\(\)/);assert.doesNotMatch(panel,/http\.|fileIo\.|runJavaScript/);
 });
 await test('numeric version components, fourth component, leading v, padding and arbitrary precision',()=>{
  const {AppUpdatePolicy:P}=harness();
  for(const [a,b,n]of [['1.10','1.9',1],['v1.21.0','1.21',0],['1.21.0.1','1.21.0',1],['1.20.99','1.21.0',-1],['100000000000000000001','100000000000000000000',1],['V2.0+build.2','2.0+build.1',0]])assert.equal(P.compare(a,b),n,`${a}/${b}`);
  for(const invalid of ['', 'latest','1.02.0','1.0.0.0.0',' 1.0','1.0 ','1.0-01','1.0+','1.0-','1.0/evil','1.0\n'])assert.equal(P.compare(invalid,'1.0'),undefined,invalid);
 });
 await test('SemVer prerelease precedence follows numeric and lexical identifiers',()=>{
  const {AppUpdatePolicy:P}=harness();const ordered=['1.0.0-alpha','1.0.0-alpha.1','1.0.0-alpha.beta','1.0.0-beta','1.0.0-beta.2','1.0.0-beta.11','1.0.0-rc.1','1.0.0'];
  for(let i=1;i<ordered.length;i++)assert.equal(P.compare(ordered[i-1],ordered[i]),-1);
 });
 await test('equal/older/newer and old-branch releases compare by version, not creation order',()=>{
  const h=harness();assert.equal(compare(h,[row('v1.21.0')]).status,'equal');assert.equal(compare(h,[row('v1.20.4')]).status,'local-newer');assert.equal(compare(h,[row('v1.22.0')]).status,'newer');
  const result=compare(h,[row('v1.20.9',{published_at:'2099-01-01'}),row('v1.22.0',{published_at:'2026-01-01'})]);assert.equal(result.release.tag,'v1.22.0');
 });
 await test('stable excludes prereleases from GitHub flags or tags; preview includes stable upgrades',()=>{
  const h=harness();const releases=[row('v1.22.0-beta.1'),row('v1.23.0',{prerelease:true}),row('v1.21.0')];
  assert.equal(compare(h,releases).status,'equal');assert.equal(compare(h,releases,h.UpdateChannel.Preview).release.tag,'v1.23.0');
  assert.equal(compare(h,[row('v1.22.0-beta')]).status,'no-channel-release');
  h.state.client.versionName='1.22.0-rc.1';assert.equal(compare(h,[row('v1.22.0')]).status,'newer');
 });
 await test('empty, draft, unknown and incomplete listings never falsely say current/newer',()=>{
  const h=harness();assert.equal(compare(h,[]).status,'no-release');assert.equal(compare(h,[row('v99.0',{draft:true})]).status,'no-release');
  assert.equal(compare(h,[row('nightly')]).status,'unknown');assert.equal(compare(h,[row('nightly'),row('v1.21.0')]).status,'unknown');
  h.state.client.versionName='development';assert.equal(compare(h,[row('v1.22.0')]).status,'unknown');
  const catalog=h.AppUpdatePolicy.parsePage(JSON.stringify([row('v1.20.0')]));catalog.complete=false;assert.equal(h.AppUpdatePolicy.evaluate(catalog,h.AppUpdateService.readClient(),h.UpdateChannel.Stable).status,'unknown');
 });
 await test('request and release URLs are pinned to exact project with no credentials, redirect URLs or arbitrary query',()=>{
  const {AppUpdatePolicy:P}=harness();assert(P.allowsRequest(P.requestUrl(1)));assert.equal(P.requestUrl(0),'');assert.equal(P.requestUrl(4),'');
  for(const bad of [P.requestUrl(1)+'&token=x',P.requestUrl(1).replace('api.github.com','api.github.com.evil'),P.requestUrl(1).replace('/aichi-chishan/','/attacker/'),'https://user:pass@api.github.com/repos/aichi-chishan/Snap.Hutao.HarmonyOS/releases'])assert.equal(P.allowsRequest(bad),false);
  for(const bad of ['http://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/releases/tag/v1','https://github.com.evil/aichi-chishan/Snap.Hutao.HarmonyOS/releases/tag/v1',P.releaseUrl('v1')+'?next=evil','https://github.com/attacker/repo/releases/tag/v1','javascript:alert(1)'])assert.equal(P.allowsDetails(bad,'v1'),false);
  assert.equal(P.parsePage(JSON.stringify([row('v9',{html_url:'https://evil.test/v9'})])).invalid,1);
 });
 await test('metadata binds schema/tag/version/bundle/channel and requires integer code/minimum API',()=>{
  const h=harness();const good=compare(h,[row('v1.22.0',{body:manifest('v1.22.0')})]);assert.equal(good.release.manifestState,'project-metadata');assert.equal(good.apiState,'api-requirement-met');assert.equal(good.installable,false);
  for(const change of [{schema:2},{bundleName:'other.app'},{tagName:'v1.23.0'},{versionName:'9.0.0'},{channel:'preview'},{versionCode:1.1},{versionCode:0},{minimumApi:'24'},{minimumApi:-1}]){
   const result=compare(h,[row('v1.22.0',{body:manifest('v1.22.0',change)})]);assert.equal(result.release.manifestState,'invalid');assert.equal(result.apiState,'unknown');assert.equal(result.installable,false);
  }
  const duplicate=compare(h,[row('v1.22.0',{body:manifest('v1.22.0')+manifest('v1.22.0')})]);assert.equal(duplicate.release.manifestState,'invalid');
 });
 await test('minimum API gate, missing metadata, bundle mismatch, and claimed signatures never grant installability',()=>{
  const h=harness();const rows=[row('v1.22.0',{body:manifest('v1.22.0',{minimumApi:26,signed:true,signatureVerified:true})})];
  const result=compare(h,rows);assert.equal(result.status,'newer');assert.equal(result.apiState,'requires-newer-api');assert.equal(result.installable,false);
  assert.equal(compare(h,[row('v1.22.0')]).apiState,'unknown');h.state.client.name='other.app';assert.equal(compare(h,rows).apiState,'unknown');
 });
 await test('source-bound versionCode handles rebuilds but conflicts never become safe updates',()=>{
  const h=harness();assert.equal(compare(h,[row('v1.21.0',{body:manifest('v1.21.0',{versionCode:1002101})})]).status,'newer');
  const conflict=compare(h,[row('v1.22.0',{body:manifest('v1.22.0',{versionCode:1002000})})]);assert.equal(conflict.status,'unknown');assert(conflict.metadataConflict);
 });
 await test('only recognizable same-release Harmony assets are counted, with no implied signature trust',()=>{
  const h=harness();const asset=name=>({name,size:100,browser_download_url:`https://github.com/aichi-chishan/Snap.Hutao.HarmonyOS/releases/download/v1.22.0/${name}`});
  const result=compare(h,[row('v1.22.0',{assets:[asset('entry.hap'),asset('bundle.app'),asset('install.exe'),asset('source.zip'),{...asset('malicious.hap'),browser_download_url:'https://evil.test/evil.hap'}]})]);assert.equal(result.release.harmonyAssetCount,2);assert.equal(result.installable,false);assert.equal(compare(h,[row('v1.22.0')]).release.harmonyAssetCount,0);
 });
 await test('public metadata transport has bounded GET requests with no auth/cookies and no redirects',async()=>{
  const h=harness();h.state.queue.push(response([row('v1.22.0')]));const result=await new h.AppUpdateRequest().run(h.AppUpdateService.readClient(),h.UpdateChannel.Stable);assert.equal(result.status,'newer');assert.equal(h.state.requests.length,1);
  const {options,handle,url}=h.state.requests[0];assert(h.AppUpdatePolicy.allowsRequest(url));assert.equal(options.method,'GET');assert.equal(options.maxRedirects,0);assert.equal(options.usingCache,false);assert.equal(options.maxLimit,2097152);assert.equal(handle.destroyed,1);assert(!Object.keys(options.header).some(k=>/cookie|authorization/i.test(k)));
 });
 await test('404 unavailable differs from empty release, while rate/network/invalid responses stay explicit',async()=>{
  for(const [reply,status] of [[{responseCode:404,result:'{}'},'unavailable'],[{responseCode:403,result:'{}'},'rate-limited'],[{responseCode:429,result:'{}'},'rate-limited'],[{responseCode:302,result:''},'invalid-response'],[{responseCode:200,result:'{}'},'invalid-response'],[{responseCode:200,result:'not json'},'invalid-response'],[new Error('secret detail'), 'network-error'],[response([]),'no-release']]){
   const h=harness();h.state.queue.push(reply);const result=await new h.AppUpdateRequest().run(h.AppUpdateService.readClient(),h.UpdateChannel.Stable);assert.equal(result.status,status);assert.equal(h.state.requests[0].handle.destroyed,1);
  }
 });
 await test('pagination is bounded to generated same-project URLs and reports incompleteness',async()=>{
  const h=harness();for(let i=0;i<3;i++)h.state.queue.push(response(Array.from({length:100},()=>row('v1.21.0'))));
  const result=await new h.AppUpdateRequest().run(h.AppUpdateService.readClient(),h.UpdateChannel.Stable);assert.equal(result.status,'unknown');assert.equal(result.complete,false);assert.equal(h.state.requests.length,3);assert(h.state.requests.every(r=>h.AppUpdatePolicy.allowsRequest(r.url)&&r.handle.destroyed===1));
 });
 await test('request cancel destroys once and prevents late results or follow-on pagination',async()=>{
  const h=harness(),gate=deferred(),request=new h.AppUpdateRequest();h.state.queue.push(gate);const pending=request.run(h.AppUpdateService.readClient(),h.UpdateChannel.Stable);request.cancel();request.cancel();gate.resolve(response(Array.from({length:100},()=>row('v9.0'))));assert.equal((await pending).status,'cancelled');assert.equal(h.state.requests.length,1);assert.equal(h.state.requests[0].handle.destroyed,1);assert.equal((await request.run(h.AppUpdateService.readClient(),h.UpdateChannel.Stable)).status,'cancelled');
 });
 await test('view lifecycle, repeated check, channel changes, late success and old finally preserve newer ownership',async()=>{
  const h=harness(),model=new h.VM();await model.check();assert.equal(h.state.requests.length,0);model.activate();assert.equal(h.state.requests.length,0);
  const old=deferred(),fresh=deferred();h.state.queue.push(old,fresh);const first=model.check();const repeated=model.check();await repeated;assert.equal(h.state.requests.length,1);
  model.setChannel(h.UpdateChannel.Preview);const second=model.check();assert.equal(h.state.requests.length,2);old.resolve(response([row('v99.0')]));await first;assert.equal(model.busy,true);assert.equal(model.result.status,'checking');fresh.resolve(response([row('v1.22.0-beta')]));await second;assert.equal(model.result.release.tag,'v1.22.0-beta');assert.equal(model.busy,false);
  const late=deferred();h.state.queue.push(late);const pending=model.check();model.invalidate();model.activate();late.reject(new Error('old'));await pending;assert.equal(model.result.status,'cancelled');assert.equal(model.busy,false);assert.equal(model.openFailed,false);
 });
 await test('link opening is explicit, verified, duplicate-suppressed and stale errors cannot reach a new page context',async()=>{
  const h=harness(),model=new h.VM();model.activate();h.state.queue.push(response([row('v1.22.0')]));await model.check();assert.equal(h.state.links.length,0);
  h.state.linkGate=deferred();const first=model.open(h.context);await model.open(h.context);assert.equal(h.state.links.length,1);model.invalidate();model.activate();assert.equal(model.opening,true);await model.open(h.context);assert.equal(h.state.links.length,1);h.state.linkGate.reject(new Error('old'));await first;assert.equal(model.openFailed,false);assert.equal(model.opening,false);
  await assert.rejects(h.AppUpdateService.openDetails(h.context,'https://evil.test','v1.22.0'));assert.equal(h.state.links.length,1);
 });
 await test('returning with changed app/API context clears prior comparison',async()=>{
  const h=harness(),model=new h.VM();model.activate();h.state.queue.push(response([row('v1.22.0')]));await model.check();assert.equal(model.result.status,'newer');model.invalidate();h.state.api=26;model.activate();assert.equal(model.result.status,'idle');assert.equal(model.client.api,26);
 });
 await test('native page uses lifecycle invalidation, component-width breakpoint and only manual metadata actions',async()=>{
  const h=harness(),page=h.page();page.aboutToAppear();page.onPageShow();assert.equal(h.state.reads,1);assert.equal(h.state.requests.length,0);
  const gate=deferred();h.state.queue.push(gate);const pending=page.vm.check();page.onPageHide();page.aboutToDisappear();gate.resolve(response([row('v99.0')]));await pending;assert.equal(page.vm.result.status,'cancelled');assert.equal(h.state.requests[0].handle.destroyed,1);
  const source=read('pages/UpdatePage');assert.match(source,/Number\(area.width\) >= 840/);assert(!/installBundle|startAbility|request\.agent|browser_download_url/.test(source));assert.match(source,/hoverEffect/);
 });
 await test('manual history stays on the selected channel and browsing an older tag does not change the update candidate',async()=>{
  const h=harness(),page=h.page();
  const releases=[row('v1.9.0',{body:'old notes'}),row('v2.0.0-beta.1',{prerelease:true}),row('v1.10.0'),
    row('v1.10.0'),row('v8.0.0',{draft:true}),row('v9.0.0',{html_url:'https://example.invalid/untrusted'}),row('nightly')];
  page.aboutToAppear();
  h.state.queue.push(response(releases));
  await page.vm.check();
  assert.deepEqual(Array.from(page.vm.result.history,item=>item.tag),['v1.10.0','v1.9.0']);
  assert.equal(page.vm.historyIndex,0);
  page.vm.selectHistory(1);
  for(const invalid of [-1,2,0.5,NaN])page.vm.selectHistory(invalid);
  assert.equal(page.releaseTag(),'v1.9.0');
  assert.equal(page.releaseNotes(),'old notes');
  assert.equal(page.vm.result.release.tag,'v1.10.0');
  assert.equal(h.state.requests.length,1);
  assert.equal(h.state.links.length,0);
  await page.vm.open(h.context);
  assert.deepEqual(h.state.links,[releases[0].html_url]);
  page.vm.setChannel(h.UpdateChannel.Preview);
  assert.equal(page.vm.historyIndex,0);assert.equal(page.vm.viewedRelease(),undefined);
  h.state.queue.push(response(releases));await page.vm.check();
  assert.deepEqual(Array.from(page.vm.result.history,item=>item.tag),['v2.0.0-beta.1','v1.10.0','v1.9.0']);
  page.aboutToDisappear();page.vm.selectHistory(1);assert.equal(page.vm.historyIndex,0);
  assert.match(read('pages/UpdatePage'),/this\.vm\.historyIndex === 0 && this\.vm\.result\.status === UpdateStatus\.Newer/);
 });
 await test('startup reads the stable release once and shares the persisted skip with the manual page',async()=>{
  const h=harness();
  h.state.queue.push(response([row('v1.22.0'),row('v1.23.0-beta.1',{prerelease:true})]));
  const first=h.AppUpdateService.startupCheck(),second=h.AppUpdateService.startupCheck();
  assert.equal(first,second);
  assert.equal((await first).history.length,0,'startup must not retain the full release history');
  const release=h.AppUpdateService.releaseForNotice(await first);
  assert.equal(release.tag,'v1.22.0');assert.equal(h.state.requests.length,1);assert.equal(h.state.links.length,0);
  h.AppUpdateService.setSkippedTag(release.tag);
  assert.equal(h.state.appStorage.get('appUpdateSkippedTag'),release.tag);
  const page=h.page();page.aboutToAppear();assert.equal(page.skippedTag,release.tag);
  h.state.queue.push(response([row(release.tag)]));await page.vm.check();
  assert.equal(page.releaseSkipped(),true);assert.equal(page.vm.result.release.tag,release.tag);
 });
 await test('startup abandons a stalled check after three seconds and frees its request',async()=>{
  const h=harness(),gate=deferred();h.state.queue.push(gate);
  const result=h.AppUpdateService.startupCheck();
  assert.equal(h.state.timer.delay,3000);h.state.timer.callback();
  assert.equal((await result).status,'cancelled');assert.equal(h.state.requests[0].handle.destroyed,1);
  gate.resolve(response([row('v99.0')]));await flush();
  assert.equal(h.state.requests.length,1);assert.equal(h.state.timer,undefined);
 });
 console.log('PASS: native app update policy, transport, lifecycle and trust boundaries');
})().catch(error=>{console.error(error);process.exitCode=1;});
