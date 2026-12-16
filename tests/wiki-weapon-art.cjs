// Execute the weapon page's real artwork resolver and native Image error callbacks.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const source = fs.readFileSync('entry/src/main/ets/pages/WikiWeaponPage.ets','utf8').replaceAll('\r\n','\n');
const prefix = source.slice(0,source.indexOf('\n@Component\nexport struct WikiWeaponPage')).replace('@Component\n','')
  .replace('struct WikiWeaponArt','export class WikiWeaponArt')
  // Strip only the ArkUI container block grammar; resolver and Image callbacks stay unchanged.
  .replace('Stack() {','Stack(); {').replace("}.width('100%').height('100%')",'}');
const output = ts.transpileModule(prefix,{reportDiagnostics:true,
  compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true}});
assert.equal(output.diagnostics.length,0);
const deferred=()=>{let resolve,reject;const promise=new Promise((done,fail)=>{resolve=done;reject=fail;});return{promise,resolve,reject};};
const flush=async()=>{for(let i=0;i<8;i++)await Promise.resolve();};
function harness(){
  const requests=[],rendered=[],fallbacks=[],failures=[];
  const chain={width(){return this},height(){return this},objectFit(){return this},draggable(value){assert.equal(value,false);return this},
    copyOption(value){rendered.at(-1).copy=value;return this},onError(callback){rendered.at(-1).onError=callback;return this}};
  const updated=new Map(),media=require('./helpers/media-cache-state.cjs')();
  const mocks={
    '../service/GameDataService':{GameDataService:{getInstance:()=>({readIcon:(category,name)=>updated.get(category+'/'+name)??''})}},
    '../data/local/MediaCacheState':media,
    '../data/local/CachedImageProbe':{CachedImageProbe:{report:value=>failures.push(value)}},
    '@kit.CoreFileKit':{fileUri:{getUriFromPath:path=>'file://'+path}},
    '../data/remote/StandardIconService':{StandardIconService:{ensure(category,name){const gate=deferred();requests.push({category,name,...gate});return gate.promise;}}},
    '../components/MetaIcon':{MetaIcon:options=>fallbacks.push(options)},
  };
  const module={exports:{}};
  vm.runInNewContext(`(function(require,module,exports){${output.outputText}\n})`,{
    State:()=>{},Prop:()=>{},Watch:()=>()=>{},Reusable:()=>()=>{},Component:()=>()=>{},
    Stack:()=>chain,Image:source=>{rendered.push({source});return chain},ImageFit:{Contain:'Contain'},CopyOptions:{LocalDevice:2},
    ForEach:(frames,render,key)=>{for(const frame of frames){assert.equal(typeof key(frame),'string');render(frame)}},
  })(name=>{assert(mocks[name],name);return mocks[name]},module,module.exports);
  return{art:new module.exports.WikiWeaponArt(),requests,rendered,fallbacks,failures,updated,media:media.MediaCacheState};
}
(async()=>{
  await test('verified weapon art is offline and only a current decode failure retries the requested asset',async()=>{
    const {art,requests,rendered,failures,updated,media}=harness();
    const key='GachaEquipIcon/UI_Gacha_EquipIcon_Bow_Alkonost';updated.set(key,'file:///snapshot/bow.png');
    art.icon='UI_EquipIcon_Bow_Alkonost';art.aboutToAppear();art.build();
    assert.equal(requests.length,0);assert.equal(rendered.at(-1).source,updated.get(key));
    const decode=rendered.at(-1).onError;decode();decode();
    assert.equal(requests.length,1);assert.equal(failures.length,0);
    requests[0].resolve('/cache/bow.png');await flush();art.build();
    assert.equal(rendered.at(-1).source,'file:///cache/bow.png');decode();assert.equal(art.sources.length,1);
    await art.resolve();art.build();await media.beginClear();media.endClear();rendered.at(-1).onError();
    assert.equal(requests.length,1,'a decode callback cannot restart an old request after clearing');
  });
  await test('weapon art uses the actual Windows CDN category and cannot publish an older weapon or a detached result',async()=>{
    const{art,requests,rendered,fallbacks}=harness();
    art.icon='UI_EquipIcon_Bow_Alkonost';art.aboutToAppear();art.build();
    assert.equal(fallbacks[0].name,art.icon);assert.equal(requests[0].category,'GachaEquipIcon');
    assert.equal(fallbacks[0].previewOnly,true);assert.equal(fallbacks[0].remoteFallback,false);
    assert.equal(requests[0].name,'UI_Gacha_EquipIcon_Bow_Alkonost');
    art.icon='UI_EquipIcon_Sword_Dvalin';const next=art.resolve();
    requests[0].resolve('/cache/bow.png');await flush();assert.equal(art.sources.length,0);
    requests[1].resolve('/cache/sword.png');await next;art.build();assert.equal(rendered[0].source,'file:///cache/sword.png');
    assert.equal(rendered[0].copy,2);
    const pending=art.resolve();art.aboutToDisappear();requests[2].resolve('/cache/detached.png');await pending;
    assert.equal(art.sources.length,0);
  });
  await test('missing or undecodable large art keeps the packaged icon; an old error cannot clear a new render of the same file',async()=>{
    const{art,requests,rendered,fallbacks,failures}=harness();art.icon='UI_EquipIcon_Bow_Alkonost';art.aboutToAppear();
    requests[0].resolve('/cache/bow.png');await flush();art.build();const oldError=rendered[0].onError;
    const retry=art.resolve();requests[1].resolve('/cache/bow.png');await retry;art.build();oldError();
    assert.equal(art.sources.length,1);assert.equal(failures.length,0);
    rendered[1].onError();assert.equal(art.sources.length,0);assert.deepEqual(failures,['file:///cache/bow.png']);
    art.build();assert.equal(fallbacks.at(-1).category,'EquipIcon');assert.equal(fallbacks.at(-1).previewOnly,false);
    const missing=art.resolve();requests[2].resolve('');await missing;assert.equal(art.sources.length,0);
    art.build();assert.equal(fallbacks.at(-1).remoteFallback,true);
    art.icon='../untrusted';await art.resolve();assert.equal(requests.length,3);
  });
  await test('only a current primary failure unlocks the full ordinary icon, never an earlier request or cache generation',async()=>{
    const {art,requests,media,fallbacks}=harness();
    const preview=()=>{art.build();return [fallbacks.at(-1).previewOnly,fallbacks.at(-1).remoteFallback];};
    art.icon='UI_EquipIcon_Sword_Dvalin';art.aboutToAppear();
    art.icon='UI_EquipIcon_Bow_Alkonost';const bow=art.resolve();
    requests[0].reject(Error('obsolete'));await flush();assert.deepEqual(preview(),[true,false]);
    requests[1].reject(Error('offline'));await bow;assert.deepEqual(preview(),[false,true]);
    const pending=art.resolve();assert.deepEqual(preview(),[true,false]);
    await media.beginClear();media.endClear();requests[2].resolve('');await pending;
    assert.deepEqual(preview(),[true,false]);assert.equal(requests.length,3);
    assert.match(source,/if \(this\.detailReady\) \{\s*WikiWeaponArt\(/);
    assert.match(source,/iconSize: this\.isWide \? 72 : 48, previewOnly: true/);
  });
})().catch(error=>{console.error(error);process.exitCode=1;});
