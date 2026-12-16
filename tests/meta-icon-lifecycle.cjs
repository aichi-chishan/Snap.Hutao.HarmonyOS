// Execute the real component, including build() and its Image.onError closure.
// Native I/O, decorators, and ArkUI node creation are deterministic doubles; this is not device rendering QA.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const loadCache = require('./helpers/bundled-icon-cache.cjs');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const original = fs.readFileSync('entry/src/main/ets/components/MetaIcon.ets', 'utf8');
let source = original.replace('@Builder\n','').replace('@Component\n', '').replace('export struct MetaIcon', 'export class MetaIcon')
  // Express the native placeholder Stack's child block as a callback in the host fixture.
  .replace('Stack({ alignContent: Alignment.Center }) {', 'Stack({ alignContent: Alignment.Center }, () => {')
  .replace('}.width(this.iconSize).height(this.iconSize)', '}).width(this.iconSize).height(this.iconSize)');
const compiled = ts.transpileModule(source, {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true},reportDiagnostics:true});
assert.equal(compiled.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0,'production build fixture must parse');
const code = compiled.outputText;
const deferred = () => { let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b});return {promise,resolve,reject}; };
const raws=[],cdns=[],dirs=[],writes=[],accesses=[];
let failMkdir=false;let shortWrite=false;let stagingId=0;let remoteIcon='';let onMkdir=()=>{};const disk=new Set();
let bundleUpdateTime=100;let bundleReads=0;
let loadOriginal=async()=>'';
let isListed=async()=>false;
const mocks={
 MediaCacheState:require('./helpers/media-cache-state.cjs')(),
 DownloadLibraryService:{DownloadLibraryService:{getInstance:()=>({image:(...args)=>loadOriginal(...args),isListed:(...args)=>isListed(...args)})}},
 CachedImageProbe:require('./helpers/cached-image-probe.cjs')(),
 '@kit.AbilityKit':{bundleManager:{BundleFlag:{GET_BUNDLE_INFO_DEFAULT:0},async getBundleInfoForSelf(){bundleReads++;return {versionCode:7,updateTime:bundleUpdateTime}}}},
 '@kit.CoreFileKit':{fileUri:{getUriFromPath:p=>'uri:'+p},fileIo:{
  OpenMode:{WRITE_ONLY:1,CREATE:2,NOFOLLOW:4},
  async access(p){accesses.push(p);return disk.has(p)},
  async mkdir(p,recursive){assert.equal(recursive,true);dirs.push(p);onMkdir();if(failMkdir){failMkdir=false;throw Error('existing directory')}},
  async stat(p){return {isDirectory:()=>dirs.includes(p)}},
  async open(p){return {fd:p}},
  async write(fd,b){writes.push({fd,b});disk.add(fd);return shortWrite ? 1 : b.byteLength},
  async close(){},
  async mkdtemp(p){return p.replace('XXXXXX',String(++stagingId))},
  async rename(from,to){assert(disk.has(from));disk.delete(from);disk.add(to)},
  async rmdir(p){for(const f of disk)if(f.startsWith(p+'/'))disk.delete(f)}
 }},
 StandardIconService:{StandardIconService:{ensure:()=>{const d=deferred();cdns.push(d);return d.promise}}},
 GameDataService:{GameDataService:{getInstance:()=>({readIcon:()=>remoteIcon})}},
 AppContext:{AppContextProvider:{getCacheDir:()=>'/sandbox/cache',getResourceManager:()=>({getRawFileContent:()=>{const d=deferred();raws.push(d);return d.promise}})}},
 Logger:{Logger:{warn(){},error(){}}}
};
const rendered=[];
let nodeKey;
const makeNode=(kind,source)=>{
 const node={kind,source,key:nodeKey};
 const chain={};
 for(const method of ['width','height','objectFit','borderRadius','autoResize','draggable','copyOption','hitTestBehavior','onError','backgroundColor',
   'fontSize','fontColor','padding','accessibilityLevel']){
  chain[method]=value=>{node[method]=value;return chain};
 }
 rendered.push(node);
 return chain;
};
function loadComponent(){
 const m={exports:{}};
 const cache=loadCache(mocks);
 vm.runInNewContext(`(function(require,module,exports){${code}\n})`,{
  Prop:()=>{},State:()=>{},Watch:()=>()=>{},
  Image:src=>makeNode('Image',src),Column:()=>makeNode('Column'),$r:name=>name,
  Alignment:{Center:'center'},SymbolGlyph:src=>makeNode('SymbolGlyph',src),
  Stack:(opts,renderChild)=>{renderChild();const child=rendered.pop();
    const chain=makeNode('Stack');Object.assign(rendered.at(-1),opts,{child});return chain;},
  ImageFit:{Cover:'Cover',Contain:'Contain'},
  CopyOptions:{None:0,LocalDevice:2},HitTestMode:{None:'passive',Default:'default'},
  ForEach:(frames,render,key)=>{for(const frame of frames){nodeKey=key(frame);render(frame)}nodeKey=undefined}
 })(n=>n.endsWith('/BundledIconCache')?cache:mocks[n]||mocks[n.split('/').pop()],m,m.exports);
 return m.exports.MetaIcon;
}
const C=loadComponent();
const flush=()=>new Promise(resolve=>setImmediate(resolve));
const render=x=>{rendered.length=0;x.build();assert.equal(rendered.length,1);return rendered[0]};
const expectImage=x=>{const node=render(x);assert.equal(node.kind,'Image');assert.equal(typeof node.onError,'function');assert.equal(node.autoResize,true);return node};
// 缺图占位必须是中性主题色：曾用 app.color.page_background，深色主题下即纯黑（真机显示为黑块）。
const expectMissing=x=>{assert.equal(x.source.src,'');const node=render(x);assert.equal(node.kind,'Column');assert.equal(node.backgroundColor,'app.color.icon_placeholder');assert.equal(node.width,x.iconSize);assert.equal(node.height,x.iconSize)};

// Keep these requests in the same sequence as the other icon fixtures: they share the cache generation.
async function checkPreviewDecodeRace(){
 const requests=[],beforeCdn=cdns.length,originalLoader=loadOriginal;
 loadOriginal=(category,name,wanted)=>{
   const pending=deferred();
   requests.push({category,name,wanted,...pending});
   return pending.promise;
 };
 const mount=async(name,previewOnly=false)=>{
   const icon=new C();icon.category='AvatarIcon';icon.name=name;icon.iconSize=80;icon.previewOnly=previewOnly;
   const before=requests.length;
   icon.aboutToAppear();await flush();raws.at(-1).resolve(new Uint8Array([5]));await flush();
   const preview=expectImage(icon);assert.match(preview.source,/rawicons/);
   assert.equal(requests.length,before+Number(!previewOnly));
   return {icon,preview,pending:requests[before]};
 };
 try {
   const {icon,preview,pending}=await mount('failed_before_original');
   const reads=raws.length;
   preview.onError();preview.onError();expectMissing(icon);
   assert.equal(pending.wanted(),true,'losing the preview does not cancel an independent original');
   icon.circular=true;icon.iconSize=104;icon.onRenderChanged();
   assert.equal(requests.length,1);assert.equal(raws.length,reads);
   pending.resolve('file://fixture/recovered.png');await flush();
   const hd=expectImage(icon);
   assert.equal(hd.source,'file://fixture/recovered.png');assert.equal(hd.width,104);assert.equal(hd.objectFit,'Cover');
   preview.onError();assert.equal(expectImage(icon).key,hd.key);
   hd.onError();hd.onError();await flush();expectMissing(icon);
   assert.equal(requests.length,1,'double decode failure must not retry either frame');assert.equal(raws.length,reads);

   for(const outcome of ['empty','rejected','same_uri']){
     const failed=await mount('both_failed_'+outcome);
     const calls=requests.length;
     failed.preview.onError();
     if(outcome==='rejected')failed.pending.reject(Error('unavailable'));
     else failed.pending.resolve(outcome==='empty'?'':failed.preview.source);
     await flush();expectMissing(failed.icon);assert.equal(requests.length,calls);
   }

   const tile=await mount('failed_preview_only',true);
   const calls=requests.length;
   tile.preview.onError();expectMissing(tile.icon);assert.equal(requests.length,calls);
   tile.icon.previewOnly=false;tile.icon.onRenderChanged();
   const prior=requests.at(-1);assert.equal(requests.length,calls+1);assert.equal(prior.wanted(),true);
   tile.icon.iconSize=32;tile.icon.onRenderChanged();assert.equal(prior.wanted(),false);
   tile.icon.iconSize=72;tile.icon.onRenderChanged();assert.equal(requests.length,calls+2);
   const fresh=requests.at(-1);assert.equal(prior.wanted(),false);
   prior.resolve('file://fixture/old.png');await flush();expectMissing(tile.icon);
   fresh.resolve('file://fixture/fresh.png');await flush();assert.equal(expectImage(tile.icon).source,'file://fixture/fresh.png');

   for(const reason of ['replace','detach','preview_only','clear']){
     const old=await mount('failed_preview_'+reason);
     old.preview.onError();
     if(reason==='replace'){old.icon.name='file://fixture/next.png';old.icon.onMetaChanged();}
     if(reason==='detach')old.icon.aboutToDisappear();
     if(reason==='preview_only'){old.icon.previewOnly=true;old.icon.onRenderChanged();}
     if(reason==='clear'){
       const media=mocks.MediaCacheState.MediaCacheState;
       const visible=await mount('valid_preview_at_clear');
       await media.beginClear();
       assert.equal(old.pending.wanted(),false);assert.equal(visible.pending.wanted(),false);
       media.endClear();
       visible.pending.resolve('file://fixture/obsolete.png');await flush();
       assert.equal(expectImage(visible.icon).key,visible.preview.key);
       const before=requests.length;
       old.icon.iconSize=32;old.icon.onRenderChanged();old.icon.iconSize=72;old.icon.onRenderChanged();
       assert.equal(requests.length,before,'a stale owner cannot begin another read after clearing');
     }
     assert.equal(old.pending.wanted(),false,reason);
     old.pending.resolve('file://fixture/late.png');await flush();
     if(reason==='replace')assert.equal(expectImage(old.icon).source,old.icon.name);
     else expectMissing(old.icon);
     if(reason==='clear'){
       const before=requests.length,reads=raws.length;
       disk.delete(old.preview.source.slice('uri:'.length));
       old.icon.onMetaChanged();await flush();assert.equal(raws.length,reads+1);
       raws.at(-1).resolve(new Uint8Array([7]));await flush();
       old.preview.onError();assert.equal(expectImage(old.icon).source,old.preview.source);
       assert.equal(requests.length,before+1);assert.equal(requests.at(-1).wanted(),true);
       requests.at(-1).resolve('file://fixture/after_clear.png');await flush();
       assert.equal(expectImage(old.icon).source,'file://fixture/after_clear.png');
     }
   }
   assert.equal(cdns.length,beforeCdn,'a decode failure never bypasses the managed library');
 }finally{loadOriginal=originalLoader;}
}

(async()=>{
 const reward=new C();reward.fallbackSymbol='sys.symbol.gift';reward.fallbackBottom=13;
 reward.iconSize=36;reward.passive=true;reward.aboutToAppear();
 const empty=render(reward);
 assert.equal(empty.kind,'Stack');assert.equal(empty.alignContent,'center');
 assert.equal(empty.child.kind,'SymbolGlyph');assert.equal(empty.child.source,'sys.symbol.gift');
 assert.equal(empty.width,36);assert.equal(empty.height,36);assert.equal(empty.padding.bottom,13);
 assert.equal(empty.hitTestBehavior,'passive');assert.equal(empty.accessibilityLevel,'no');
 assert.ok(empty.child.fontSize>0&&empty.child.fontSize<=23);assert.equal(empty.child.fontColor[0],'app.color.text_secondary');
 reward.name='file://fixture/reward.png';reward.onMetaChanged();
 const broken=expectImage(reward);broken.onError();assert.equal(render(reward).child.kind,'SymbolGlyph');
 reward.name='file://fixture/recovered.png';reward.onMetaChanged();broken.onError();
 assert.equal(expectImage(reward).source,reward.name);reward.aboutToDisappear();
 const inside=new C();inside.name='file://app/local.png';inside.passive=true;inside.aboutToAppear();
 const child=expectImage(inside);assert.equal(child.hitTestBehavior,'passive');assert.equal(child.copyOption,0);
 inside.passive=false;
 const solo=expectImage(inside);assert.equal(solo.hitTestBehavior,'default');assert.equal(solo.copyOption,2);
 assert.notEqual(solo.key,child.key);inside.aboutToDisappear();
 const x=new C();x.category='AvatarIcon';x.name='first';x.remoteFallback=true;x.aboutToAppear();
 await flush();assert.equal(raws.length,1);x.source.src='old';x.name='second';x.onMetaChanged();assert.equal(x.source.src,'');
 raws[0].reject(Error('missing'));await flush();assert.equal(cdns.length,0,'stale miss must not start CDN');
 x.aboutToDisappear();raws[1].reject(Error('missing'));await flush();assert.equal(cdns.length,0,'detached miss must not start CDN');assert.equal(x.source.src,'');
 x.name='third';x.aboutToAppear();await flush();raws[2].reject(Error('missing'));await flush();assert.equal(cdns.length,1);
 x.aboutToDisappear();cdns[0].resolve('');await flush();assert.equal(x.source.src,'','detached CDN result must not publish');
 x.name='fourth';x.aboutToAppear();await flush();raws[3].reject(Error('missing'));await flush();cdns[1].resolve('/stale.png');await flush();assert.equal(x.source.src,'uri:/stale.png');
 x.name='fifth';x.onMetaChanged();await flush();assert.equal(x.source.src,'','a new resolution clears the previous source while loading');
 failMkdir=true;raws[4].resolve(new Uint8Array([9,1,2,3,9]).subarray(1,4));await flush();assert.equal(x.source.src,'uri:/sandbox/cache/rawicons/7-100/AvatarIcon/fifth.png');assert(dirs.every(p=>p.startsWith('/')),'mkdir fallback must retain absolute sandbox root');assert.equal(writes.length,1);assert.deepEqual([...new Uint8Array(writes[0].b)],[1,2,3]);
 x.name='sixth';x.onMetaChanged();await flush();raws[5].reject(Error('missing'));await flush();cdns[2].reject(Error('network'));await flush();
 const y=new C();y.category='AvatarIcon';y.name='detached-success';y.aboutToAppear();await flush();const raw=raws.at(-1);y.aboutToDisappear();raw.resolve(new Uint8Array([4]));await flush();assert.equal(writes.length,1,'detached raw success must not write');
 const z=new C();z.category='../escape';z.name='item';const count=raws.length;z.aboutToAppear();assert.equal(raws.length,count);assert.equal(z.source.src,'');z.category='AvatarIcon';z.name='../escape';z.onMetaChanged();assert.equal(raws.length,count);z.name='https://example.com/icon.png';z.onMetaChanged();assert.equal(z.source.src,z.name);
 const a=new C();a.category='AvatarIcon';a.name='race';
 const b=new C();b.category=a.category;b.name=a.name;
 const beforeRace=raws.length, writesBeforeRace=writes.length, accessBeforeRace=accesses.length;
 a.aboutToAppear();b.aboutToAppear();await flush();
 assert.equal(raws.length,beforeRace+1,'concurrent components share a rawfile read');
 assert.equal(accesses.length,accessBeforeRace+1,'concurrent components share the disk existence check');
 a.aboutToDisappear();raws.at(-1).resolve(new Uint8Array([1]));await flush();
 const racePath='/sandbox/cache/rawicons/7-100/AvatarIcon/race.png';
 assert.equal(a.source.src,'');assert.equal(b.source.src,`uri:${racePath}`);
 assert.equal(writes.length,writesBeforeRace+1,'one remaining subscriber publishes once');
 const c=new C();c.category=b.category;c.name=b.name;
 const before=raws.length;c.aboutToAppear();await flush();assert.equal(c.source.src,`uri:${racePath}`);assert.equal(raws.length,before);
 disk.delete(racePath);c.onMetaChanged();await flush();assert.equal(raws.length,before+1,'evicted cache must reread');
 raws.at(-1).reject(Error('temporary'));await flush();c.onMetaChanged();await flush();
 assert.equal(raws.length,before+2,'transient failure must not be permanently memoized');
 raws.at(-1).resolve(new Uint8Array([2]));await flush();

 remoteIcon='file://verified/new.png';c.onMetaChanged();
 assert.equal(c.source.src,remoteIcon,'verified cohort takes precedence over a warm rawfile path');remoteIcon='';
 assert.equal(bundleReads,1,'bundle revision is read once per process');
 bundleUpdateTime=200;
 const Upgraded=loadComponent();const upgraded=new Upgraded();upgraded.category=b.category;upgraded.name=b.name;
 upgraded.aboutToAppear();await flush();assert.equal(raws.length,before+3,'reinstallation at the same version code reads new bundle assets');
 raws.at(-1).resolve(new Uint8Array([3]));await flush();
 assert.equal(upgraded.source.src,'uri:/sandbox/cache/rawicons/7-200/AvatarIcon/race.png');
 assert.ok(disk.has(racePath),'an upgrade leaves earlier cache paths for OS eviction');

 const preserved='/sandbox/cache/rawicons/7-100/AvatarIcon/existing.png';disk.add(preserved);shortWrite=true;await assert.rejects(loadCache(mocks).BundledIconCache.writeCache(preserved,new Uint8Array([1,2,3]),()=>true),/Incomplete/);assert(disk.has(preserved));assert(![...disk].some(p=>p.includes('.stage-')),'owned temporary files cleaned');shortWrite=false;
 // Execute the actual build closure, not a test-only copy of the ownership guard.
 const image=new C();image.name='file://user/portrait.png';disk.add(image.name);image.aboutToAppear();
 const first=expectImage(image);assert.equal(first.width,32);assert.equal(first.height,32);assert.equal(first.objectFit,'Contain');
 image.name='https://example.com/new.png';image.onMetaChanged();const second=expectImage(image);
 assert.notEqual(first.key,second.key,'source replacement must own another native Image node');
 first.onError();assert.equal(image.source.src,second.source,'late old-source decode error must not clear replacement');
 second.onError();expectMissing(image);second.onError();expectMissing(image);
 image.onMetaChanged();const retry=expectImage(image);assert.notEqual(retry.key,second.key,'same-URI retry must not reuse the failed Image node');
 second.onError();assert.equal(image.source.src,retry.source,'late callback from same-URI prior attempt must be ignored');
 // Layout changes must keep source resolution but replace frame identity before receiving old errors.
 const beforeResize=raws.length+cdns.length;
 const tokenBeforeResize=image.resolveToken;
 image.iconSize=64;image.onRenderChanged();const resized=expectImage(image);
 assert.equal(image.resolveToken,tokenBeforeResize,'layout change must not restart pending I/O');
 assert.equal(resized.width,64);assert.equal(resized.height,64);assert.notEqual(resized.key,retry.key);
 retry.onError();assert.equal(image.source.src,resized.source,'old-size callback must not clear new-size frame within the same resolution');
 image.iconSize=32;image.onRenderChanged();const shrunk=expectImage(image);assert.notEqual(shrunk.key,retry.key,'A/B/A size changes must never reuse an old frame key');
 resized.onError();retry.onError();assert.equal(image.source.src,shrunk.source);
 image.circular=true;image.onRenderChanged();const circle=expectImage(image);
 assert.equal(circle.objectFit,'Cover');assert.equal(circle.borderRadius,16);shrunk.onError();assert.equal(image.source.src,circle.source);
 assert.equal(raws.length+cdns.length,beforeResize,'size and crop changes must not read or fetch images again');
 image.aboutToDisappear();circle.onError();assert.equal(image.source.src,circle.source,'detached callbacks must not mutate state');
 image.iconSize=48;image.onRenderChanged();assert.equal(image.frames[0].id,Number(circle.key),'detached layout watches must not publish');
 image.aboutToAppear();const remounted=expectImage(image);assert.equal(remounted.width,48);assert.notEqual(remounted.key,circle.key);
 circle.onError();assert.equal(image.source.src,remounted.source,'previous mount cannot clear an identical URI after reattachment');
 image.remoteFallback=true;image.onMetaChanged();const toggled=expectImage(image);remounted.onError();assert.equal(image.source.src,toggled.source);
 image.name='awaiting_raw';image.onMetaChanged();toggled.onError();expectMissing(image);
 await flush();
 const pending=raws.at(-1);image.iconSize=80;image.onRenderChanged();assert.equal(raws.at(-1),pending,'resize during resolution must preserve the pending operation');
 pending.resolve(new Uint8Array([1,2,3]));await flush();const local=expectImage(image);assert.equal(local.width,80);
 const filesBeforeDecodeError=[...disk].sort();const rawBeforeRetry=raws.length;
 local.onError();expectMissing(image);assert.deepEqual([...disk].sort(),filesBeforeDecodeError,'decode failures must not delete user or cache files');
 image.onMetaChanged();await flush();const cachedRetry=expectImage(image);assert.notEqual(cachedRetry.key,local.key);assert.equal(raws.length,rawBeforeRetry,'decode failure must not evict or rewrite the shared cache');
 local.onError();assert.equal(image.source.src,cachedRetry.source);
 image.name='';image.onMetaChanged();cachedRetry.onError();expectMissing(image);
 // Both direct URI families and updated metadata sources reach the existing missing placeholder.
 for(const name of ['file://user/portrait.png','https://example.com/corrupt.png','http://example.com/corrupt.png']){
  image.name=name;image.onMetaChanged();const frame=expectImage(image);
  assert.equal(frame.copyOption,name.startsWith('file://')?2:0);
  frame.onError();expectMissing(image);
 }
 assert(disk.has('file://user/portrait.png'));
 assert.equal(mocks.CachedImageProbe.CachedImageProbe.suspects.size,0,'the component never flags direct URI inputs');
 remoteIcon='file://downloaded/update.png';image.name='updated_metadata';image.onMetaChanged();
 const updated=expectImage(image);assert.equal(updated.source,remoteIcon);
 assert.equal(updated.copyOption,2);
 const beforeFallback=raws.length;
 updated.onError();updated.onError();expectMissing(image);await flush();
 assert.equal(raws.length,beforeFallback+1,'a broken update tries its bundled icon exactly once');
 raws.at(-1).resolve(new Uint8Array([1,2,3]));await flush();
 const fallback=expectImage(image);assert.match(fallback.source,/rawicons\/7-100\/ItemIcon\/updated_metadata\.png$/);
 updated.onError();assert.equal(image.source.src,fallback.source);
 fallback.onError();await flush();expectMissing(image);assert.equal(raws.length,beforeFallback+1);
 remoteIcon='';
 for(const name of ['corrupt_cdn','corrupt_remote']){
  image.name=name;image.onMetaChanged();await flush();raws.at(-1).reject(Error('missing'));await flush();
  cdns.at(-1).resolve('/remote/corrupt.png');await flush();
  expectImage(image).onError();expectMissing(image);
 }
 // A previous CDN success must not appear as a bundled asset to a local-only caller.
 disk.add('/remote/corrupt.png');
 const offline = new C(); offline.name='corrupt_remote';offline.aboutToAppear();await flush();
 const beforeOffline=cdns.length;
 raws.at(-1).reject(Error('not bundled'));await flush();
 expectMissing(offline);assert.equal(cdns.length,beforeOffline);
 // Cancel exactly at the asynchronous directory-creation boundary, before cache publication.
 const cancelled=new C();cancelled.name='cancel_during_directory';cancelled.aboutToAppear();await flush();const writesBeforeCancel=writes.length;
 onMkdir=()=>cancelled.aboutToDisappear();raws.at(-1).resolve(new Uint8Array([7,8]));await flush();onMkdir=()=>{};
 assert.equal(writes.length,writesBeforeCancel,'detach during directory creation must stop cache writes');assert.equal(cancelled.source.src,'');
 // Recycled rows bind the same resolver to a different item without retaining a nested component.
 const row=new C();row.name='row_one';row.aboutToAppear();await flush();
 const firstRow=raws.at(-1);row.source.detach();
 row.source.attach('AvatarIcon','row_two',40,false,true);await flush();const secondRow=raws.at(-1);
 assert.notEqual(firstRow,secondRow);secondRow.resolve(new Uint8Array([7]));await flush();
 const displayed=expectImage(row);assert.match(displayed.source,/row_two\.png/);
 firstRow.reject(Error('late previous row'));await flush();assert.equal(expectImage(row).key,displayed.key);
 row.source.detach();row.source.attach('ItemIcon','file://replacement',44,true,false);displayed.onError();
 const replacement=expectImage(row);assert.equal(replacement.source,'file://replacement');assert.equal(replacement.width,44);
 assert.equal(replacement.objectFit,'Cover');
 const large=new C();large.category='MonsterIcon';large.name='hero_detail';large.iconSize=96;
 const high=deferred();let interested;
 loadOriginal=(cat,name,current)=>{assert.equal(cat,'MonsterIcon');assert.equal(name,'hero_detail');interested=current;return high.promise;};
 large.aboutToAppear();await flush();raws.at(-1).resolve(new Uint8Array([1]));await flush();
 const preview=expectImage(large);assert.match(preview.source,/rawicons/);assert.equal(interested(),true);
 high.resolve('file://original.png');await flush();const hd=expectImage(large);assert.equal(hd.source,'file://original.png');
 preview.onError();assert.equal(expectImage(large).source,hd.source);
 hd.onError();assert.equal(expectImage(large).source,preview.source,'removed original falls back to the preview');
 const late=deferred();loadOriginal=()=>late.promise;
 large.name='old_detail';large.onMetaChanged();await flush();raws.at(-1).resolve(new Uint8Array([1]));await flush();
 large.name='file://next.png';large.onMetaChanged();late.resolve('file://previous.png');await flush();
 assert.equal(expectImage(large).source,'file://next.png');
 assert.match(original,/@Prop @Watch\('onMetaChanged'\) remoteFallback/);
 assert.match(original,/@Prop @Watch\('onRenderChanged'\) iconSize/);
 assert.match(original,/@Prop @Watch\('onRenderChanged'\) circular/);
 assert(!original.includes('.sourceSize('),'native autoResize must handle density/aspect instead of forcing a square decode');
 assert(!original.includes('Logger.info(META_TAG'));
 assert.doesNotMatch(original,/fileIo\.\w+Sync\(/);
 assert(!original.match(/aboutToDisappear\(\): void \{[^}]*this\.src/s));
 // Expanding a thumbnail upgrades it in place. A second layout pass cannot drop the in-flight result.
 const dynamic=new C();dynamic.name='resize_hero';dynamic.category='AvatarIcon';dynamic.iconSize=32;
 const detailCalls=[];
 loadOriginal=(cat,name,wanted)=>{const task=deferred();detailCalls.push({cat,name,wanted,...task});return task.promise;};
 dynamic.aboutToAppear();await flush();raws.at(-1).resolve(new Uint8Array([2]));await flush();
 const thumb=expectImage(dynamic);const rawCount=raws.length;
 assert.equal(detailCalls.length,0);
 dynamic.iconSize=64;dynamic.onRenderChanged();dynamic.circular=true;dynamic.onRenderChanged();
 dynamic.iconSize=72;dynamic.onRenderChanged();await flush();
 assert.equal(raws.length,rawCount);assert.equal(detailCalls.length,1);assert(detailCalls[0].wanted());
 detailCalls[0].resolve('file://hero.png');await flush();
 const full=expectImage(dynamic);assert.equal(full.source,'file://hero.png');assert.equal(full.objectFit,'Cover');
 dynamic.iconSize=32;dynamic.onRenderChanged();
 assert.equal(expectImage(dynamic).source,thumb.source);
 dynamic.iconSize=48;dynamic.onRenderChanged();dynamic.iconSize=32;dynamic.onRenderChanged();
 dynamic.iconSize=48;dynamic.onRenderChanged();assert.equal(detailCalls.length,3);
 assert.equal(detailCalls[1].wanted(),false);assert.equal(detailCalls[2].wanted(),true);
 detailCalls[1].resolve('file://late.png');await flush();assert.equal(expectImage(dynamic).source,thumb.source);
 detailCalls[2].resolve('file://wanted.png');await flush();assert.equal(expectImage(dynamic).source,'file://wanted.png');
 expectImage(dynamic).onError();assert.equal(expectImage(dynamic).source,thumb.source);
 expectImage(dynamic).onError();expectMissing(dynamic);
 // Recycled tiles use previews at all grid sizes.
 const CatalogSource=dynamic.source.constructor;
 const catalog=new CatalogSource(()=>{},true);
 for(const size of [48,56]) {
   catalog.attach('AvatarIcon','grid_cell_'+size,size,false,false);await flush();
   raws.at(-1).resolve(new Uint8Array([5]));await flush();
   assert.match(catalog.src,/rawicons/);catalog.resize(64,false);catalog.detach();
 }
 assert.equal(detailCalls.length,3);
 const roster=new C();roster.category='AvatarIcon';roster.iconSize=48;roster.name='roster_cell';
 roster.previewOnly=true;roster.aboutToAppear();await flush();raws.at(-1).resolve(new Uint8Array([8]));await flush();
 const rosterPreview=expectImage(roster);assert.equal(detailCalls.length,3);
 roster.previewOnly=false;roster.onRenderChanged();assert.equal(detailCalls.length,4);
 roster.previewOnly=true;roster.onRenderChanged();assert.equal(detailCalls[3].wanted(),false);
 detailCalls[3].resolve('file://late_roster.png');await flush();
 assert.equal(expectImage(roster).source,rosterPreview.source);
 await checkPreviewDecodeRace();
 // A missing preview for a listed asset only uses the pinned library, even if remote fallback is enabled.
 const cdnCount=cdns.length;
 for (const size of [32,80]) {
   isListed=async()=>size===32?undefined:true;
   const managed=new C();managed.category='AvatarIcon';managed.name='preview_miss_'+size;
   managed.remoteFallback=true;managed.iconSize=size;
   let called=false;
   loadOriginal=async(cat,name,current,allow)=>{called=true;assert.equal(allow,size>=48);assert(current());return '';};
   managed.aboutToAppear();await flush();raws.at(-1).reject(Error('no preview'));await flush();
   assert.equal(called,true);assert.equal(cdns.length,cdnCount);assert.equal(managed.source.src,'');
 }
 // The index lookup outlives a cache clear. It must not authorize a new generic request.
 const probing=deferred();isListed=()=>probing.promise;
 const previous=new C();previous.name='lookup_before_clear';previous.category='AvatarIcon';previous.remoteFallback=true;
 previous.aboutToAppear();await flush();raws.at(-1).reject(Error('no preview'));await flush();
 const boundary=mocks.MediaCacheState.MediaCacheState;
 const staleUpdate=new C();staleUpdate.category='ItemIcon';staleUpdate.name='pending_snapshot_decode';
 remoteIcon='file:///snapshot/pending.png';staleUpdate.aboutToAppear();
 const delayedImage=expectImage(staleUpdate);remoteIcon='';const oldReads=raws.length;
 await boundary.beginClear();boundary.endClear();probing.resolve(false);await flush();
 assert.equal(cdns.length,cdnCount);assert.equal(previous.source.src,'');
 delayedImage.onError();await flush();expectMissing(staleUpdate);
 assert.equal(raws.length,oldReads,'a decode callback from before clearing cannot rebuild the removed cache');
 staleUpdate.onMetaChanged();await flush();assert.equal(raws.length,oldReads+1);
 raws.at(-1).resolve(new Uint8Array([8]));await flush();assert.match(expectImage(staleUpdate).source,/pending_snapshot_decode/);
 const shape='a'.repeat(64),replacementSet='b'.repeat(64);
 let markerReads=0;
 const stable=()=>loadCache({...mocks,readIconSet:async()=>{markerReads++;return Buffer.from(shape);}}).BundledIconCache;
 const beforeInstall=stable(),firstSet=await beforeInstall.installedBundle();
 assert.equal(firstSet,'assets-'+shape);
 assert.equal(await beforeInstall.installedBundle(),firstSet);
 assert.equal(markerReads,1,'read one tiny receipt per process');
 const sharedPath='/sandbox/cache/rawicons/'+firstSet+'/AvatarIcon/kept.png';
 disk.add(sharedPath);bundleUpdateTime+=1000;
 const readCount=raws.length;
 assert.equal(await stable().resolve('AvatarIcon','kept',()=>true),sharedPath);
 assert.equal(raws.length,readCount,'app-only upgrade reuses existing previews');
 const next=loadCache({...mocks,readIconSet:async()=>Buffer.from(replacementSet)}).BundledIconCache;
 assert.notEqual(await next.installedBundle(),firstSet);
 for(const invalid of ['../file','X'.repeat(64),'a'.repeat(63),'a'.repeat(64)+'\n']){
  const raw=loadCache({...mocks,readIconSet:async()=>Buffer.from(invalid)}).BundledIconCache;
  assert.equal(await raw.installedBundle(),'7-'+bundleUpdateTime);
 }
 console.log('PASS: MetaIcon async shared read/write, package revision, retries, lifecycle ownership and native autoResize');
})().catch(e=>{console.error(e);process.exitCode=1});

require('node:test')('buttons own taps over their cached images while standalone art keeps copy support',()=>{
 const root='entry/src/main/ets/';
 const cases=[
   ['pages/UserPage',/name: role\.avatarIcon/],['components/SidebarAccountSwitcher',/name: role\.avatarIcon/],
   ['components/HomeDailyNoteCard',/category: slot/],['components/HomeTravelersDiaryCard',/category: 'ItemIcon'/],
   ['components/GachaSummaryCell',/source: this\.source/],
   ['components/WikiAvatarConstellations',/name: talent\.i/],['components/CharacterNameCard',/category: 'Talent'/],
   ['components/CharacterNameCard',/category: 'Skill'/],['pages/SpiralAbyssPage',/category: 'MonsterIcon'/],
   ['components/ChallengeEnemyPortrait',/source: this\.source/],['pages/WikiAvatarPage',/category: skill\.icon/],
   ['pages/GachaLogPage',/category: icon\.category/],['pages/BackpackPage',/category: item\.iconCategory/],
 ];
 for(const [id,pattern] of cases){
   const lines=fs.readFileSync(root+id+'.ets','utf8').split('\n').filter(line=>line.includes('MetaIcon({')&&pattern.test(line));
   assert.ok(lines.length>0,id);assert.ok(lines.every(line=>line.includes('passive: true')),id);
 }
 const cells=fs.readFileSync(root+'components/WikiCatalogCells.ets','utf8');
 assert.equal((cells.match(/InlineMetaIcon\(.*passive: true/g)??[]).length,2);
 assert.equal((cells.match(/width: this\.selected \? 1.5 : 0.5/g)??[]).length,2);
});

require('node:test')('name card originals wait for visibility and ignore stale work, repeated URIs and late decode failures',async()=>{
  const input=fs.readFileSync('entry/src/main/ets/components/NameCardImage.ets','utf8').replaceAll('\r\n','\n');
  const part=input.slice(0,input.indexOf('  build() {')).replace('@Component\nexport struct NameCardImage','export class NameCardImage')+'}';
  const result=ts.transpileModule(part,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
  assert.equal(result.diagnostics.length,0);
  const exports={},reads=[],updates=new Map();
  const NameCardPictureService={hasPreview:name=>name!=='UpdatedOnly',updated:name=>updates.get(name)??''};
  const service={image:(category,name,current)=>new Promise((resolve,reject)=>reads.push({category,name,current,resolve,reject}))};
  vm.runInNewContext(result.outputText,{exports,StorageProp:()=>()=>{},Watch:()=>()=>{},Prop(){},State(){},
    require:()=>({NameCardPictureService,AppNameCardService:NameCardPictureService,DownloadLibraryService:{getInstance:()=>service}})});
  const tick=async()=>{await new Promise(done=>setImmediate(done));};
  const banner=new exports.NameCardImage();banner.picture='First';
  banner.aboutToAppear();await tick();assert.equal(reads.length,0);
  banner.picture='Second';banner.pictureChanged();assert.equal(reads.length,0);
  banner.setVisible(true);banner.setVisible(true);
  assert.equal(reads.length,1);assert.equal(reads[0].name,'Second');assert.equal(reads[0].category,'NameCardPic');
  banner.setVisible(false);assert.equal(reads[0].current(),false);
  reads[0].resolve('old');await tick();assert.equal(banner.sources.length,0);
  banner.foreground=false;banner.syncOriginal();banner.setVisible(true);assert.equal(reads.length,1);
  banner.foreground=true;banner.syncOriginal();assert.equal(reads.length,2);
  reads[1].resolve('file://saved');await tick();
  const previous=banner.sources[0];
  banner.setVisible(false);banner.setVisible(true);assert.equal(reads.length,2,'no repeated read on a short scroll');
  banner.picture='Third';banner.pictureChanged();assert.equal(banner.sources.length,0);
  reads[2].reject(Error('offline'));await tick();assert.equal(banner.sources.length,0);
  banner.picture='Second';banner.pictureChanged();reads[3].resolve('file://saved');await tick();
  banner.decodeFailed(previous);assert.equal(banner.sources[0].uri,'file://saved');
  banner.decodeFailed(banner.sources[0]);assert.equal(banner.sources.length,0);
  banner.setVisible(false);banner.setVisible(true);banner.aboutToDisappear();
  reads[4].resolve('late');await tick();assert.equal(banner.sources.length,0);
  assert.match(input,/\.onVisibleAreaChange\(\[0\],[^\n]+setVisible\(shown\)/);
  assert.match(input,/Image\(\$rawfile\(/);
  const fresh=new exports.NameCardImage();
  updates.set('Second','file:///snapshot/two.png');fresh.picture='Second';
  fresh.aboutToAppear();fresh.setVisible(true);
  const remote=fresh.sources[0];assert.equal(remote.uri,updates.get('Second'));assert.equal(reads.length,5);
  fresh.decodeFailed(remote);fresh.decodeFailed(remote);assert.equal(reads.length,6);
  reads[5].resolve('file:///verified/two.png');await tick();assert.equal(fresh.sources[0].uri,'file:///verified/two.png');
  fresh.decodeFailed(remote);assert.equal(fresh.sources.length,1);
  updates.set('UpdatedOnly','file:///snapshot/new.png');fresh.picture='UpdatedOnly';fresh.pictureChanged();
  assert.equal(fresh.preview,false);assert.equal(fresh.sources[0].uri,updates.get('UpdatedOnly'));
  fresh.decodeFailed(fresh.sources[0]);assert.equal(fresh.sources.length,0);assert.equal(reads.length,6);
  assert.match(input,/if \(this\.preview\) \{\s*Image\(\$rawfile/);
});
