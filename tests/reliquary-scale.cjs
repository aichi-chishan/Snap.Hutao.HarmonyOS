// Exercise the numeric scale and the actual ArkUI property bindings without a native renderer.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const read = name => fs.readFileSync(path.join(root, 'ets', name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
function compile(source, environment = {}) {
  const output = ts.transpileModule(source, { reportDiagnostics:true, compilerOptions:{
    target:ts.ScriptTarget.ES2022, module:ts.ModuleKind.CommonJS, experimentalDecorators:true,
  } });
  assert.equal(output.diagnostics.length, 0);
  const exports = {};
  vm.runInNewContext(output.outputText, { exports, ...environment });
  return exports;
}
const { ReliquaryScale: scale } = compile(read('common/ReliquaryScale'));
const { RelicProperty } = compile(read('model/CharacterData'));
const page = read('pages/CharacterPage'), card = read('components/CharacterNameCard');
const palette = mode => Object.fromEntries(JSON.parse(fs.readFileSync(
  path.join(root, 'resources', mode, 'element/color.json'), 'utf8')).color.map(({name,value}) => [name,value]));

test('piece and total scores round midpoint ties to even before clamping, separately from formatted text', () => {
  for (const total of [false,true]) {
    const maximum = total ? 100 : 50;
    assert.equal(scale.known(0), true);
    for (let i=0;i<maximum;i++) {
      assert.equal(scale.ratio(i+0.4999,total),i/maximum);
      assert.equal(scale.ratio(i+0.5,total),(i+i%2)/maximum);
      assert.equal(scale.ratio(i+0.5001,total),(i+1)/maximum);
    }
    assert.equal(scale.ratio(maximum,total),1);
    assert.equal(scale.ratio(999,total),1);
    for (const invalid of [NaN,Infinity,-Infinity,-1,undefined]) {
      assert.equal(scale.known(invalid),false);assert.equal(scale.ratio(invalid,total),0);
    }
  }
  assert.equal(scale.ratio(25),0.5);assert.equal(scale.ratio(25,true),0.25);
  assert.equal(scale.ratio(51.49,true),0.51);
});

test('the roll scale accepts a known zero and only includes the initial stat when the source does',()=>{
  const prop=new RelicProperty();
  assert.equal(prop.rollCount,0);
  assert.equal(scale.known(-1,true),false);assert.equal(scale.known(1.5,true),false);
  assert.equal(scale.known(0,true),true);
  for(const times of [0,1,2,3,4,5]){
    prop.times=times;
    assert.equal(scale.ratio(prop.rollCount,false,true),times/5);
    assert.equal(scale.ratio(times,false,true),Math.max(0,times-1)/5);
  }
  assert.equal(scale.ratio(8,false,true),1);
  assert.match(page,/if \(property\.rollCount > 0\) \{[\s\S]{0,140}ReliquaryScaleMark\(\{ amount: property\.rollCount, rolls: true \}\)/);
  assert.match(page,/Text\(String\(property\.rollCount\)\)[\s\S]{0,390}\.accessibilityText\([^\n]+property\.rollCount/);
});

test('the passive marker binds opaque theme endpoints, hides invalid data and updates on reused props',()=>{
  const mark=read('components/ReliquaryScaleMark');
  assert.match(mark,/@Builder\nexport function ReliquaryScaleMark\(\$\$: ReliquaryScaleOptions\)/);
  const logic=mark.slice(mark.indexOf('export function'))
    .replace('Stack() {','const base = Stack();').replace('}.width(8).height(8)','base.width(8).height(8)');
  let colors,base,overlay;
  function node(){
    const control={};
    for(const key of ['width','height','backgroundColor','opacity','clip','borderRadius','visibility','hitTestBehavior','accessibilityLevel']){
      control[key]=function(value){this[key+'Value']=value;return this;};
    }
    return control;
  }
  const {ReliquaryScaleMark}=compile(logic,{ReliquaryScale:scale,Stack:()=>base=node(),Row:()=>overlay=node(),
    $r:key=>colors[key.split('.').at(-1)],Visibility:{Visible:'visible',None:'hidden'},HitTestMode:{None:'none'}});
  const dot={};
  for(const mode of ['base','dark']){
    colors=palette(mode);
    for(const [amount,total,rolls,opacity,visibility] of [
      [-1,false,false,0,'hidden'],[0,false,false,0,'visible'],[25,false,false,0.5,'visible'],
      [25,true,false,0.25,'visible'],[0,false,true,0,'visible'],[3,false,true,0.4,'visible'],[6,false,true,1,'visible'],
    ]){
      Object.assign(dot,{amount,total,rolls});ReliquaryScaleMark(dot);
      assert.equal(base.visibilityValue,visibility);assert.equal(overlay.opacityValue,opacity);
      assert.equal(base.backgroundColorValue,rolls?(mode==='dark'?'#FF9F69FF':'#FF4B00D9'):'#FF9E9E9E');
      assert.equal(overlay.backgroundColorValue,rolls?(mode==='dark'?'#FFFF69BF':'#FFFD0093'):'#FFFF8F00');
      for(const layer of [base,overlay]){
        assert.equal(layer.hitTestBehaviorValue,'none');assert.equal(layer.accessibilityLevelValue,'no');
      }
    }
  }
  assert.doesNotMatch(mark,/getColor|\.fontColor\(|linearGradient\(/);
});

test('changing a profile changes the bound piece score without recoloring the readable digits',()=>{
  const {ReliquaryScore}=compile(read('common/ReliquaryScore'));
  function method(name){
    const start=page.indexOf('  private '+name+'(');
    assert.ok(start>=0);
    return page.slice(start,page.indexOf('\n  }',start)+4);
  }
  const {Owner}=compile('export class Owner {\n'+['relicKey','relicScoreOf','totalRelicScore'].map(method).join('\n')+'\n}',{ReliquaryScore});
  const item={id:1,pos:1,subProperties:[{propertyType:'20',value:'12.4%'}]};
  const owner=new Owner();
  owner.currentDetail={id:10000002,reliquaries:[item,item]};
  owner.vm={scoreOptionIndex:1,scoreSettings:{revision:0},scoreWeights(){return [this.scoreOptionIndex===1?1:0];}};
  const old=owner.relicKey(item);
  assert.equal(scale.ratio(owner.relicScoreOf(item)),0.5);
  assert.equal(scale.ratio(owner.totalRelicScore(),true),0.5);
  owner.vm.scoreOptionIndex=2;
  assert.notEqual(owner.relicKey(item),old);
  assert.equal(owner.relicScoreOf(item),0);assert.equal(owner.totalRelicScore(),0);
  assert.match(page,/ReliquaryScaleMark\(\{ amount: score \}\)[\s\S]{0,175}app\.color\.five_star_text/);
  assert.match(card,/ReliquaryScaleMark\(\{ amount: this\.data\.scoreValue, total: true \}\)[\s\S]{0,200}app\.color\.five_star/);
  for(const mode of ['base','dark']){
    const colors=palette(mode);
    const rgb=hex=>hex.slice(-6).match(/../g).map(pair=>parseInt(pair,16)/255);
    const over=(hex,bg)=>rgb(hex).map((channel,i)=>bg[i]+(channel-bg[i])*parseInt(hex.slice(1,3),16)/255);
    const luminance=channels=>channels.map(c=>c<=0.04045?c/12.92:((c+0.055)/1.055)**2.4)
      .reduce((sum,c,i)=>sum+c*[0.2126,0.7152,0.0722][i],0);
    const white=[1,1,1];
    const bg=over(colors.image_scrim_soft,over(colors.image_scrim,white));
    assert.ok((luminance(rgb(colors.five_star))+0.05)/(luminance(bg)+0.05)>=4.5);
  }
});

test('backpack badges keep the numeric readout and never infer totals or upgrades from incomplete data', () => {
  const backpack = read('pages/BackpackPage');
  assert.equal(backpack.match(/if \(item\.score\.available\) \{ ReliquaryScaleMark\(\{ amount: item\.score\.value \}\)/g)?.length, 2);
  assert.match(backpack,/item\.score\.available \? ' ' \+ item\.score\.value\.toFixed\(1\) : ' —'/);
  const body=backpack.slice(backpack.indexOf('  private relicStat('),backpack.indexOf('  private relicStats('));
  assert.match(body,/if \(stat\.rolls > 0\) \{\s+if \(complete\) \{ ReliquaryScaleMark\(\{ amount: stat\.rolls - 1, rolls: true \}\) \}\s+Text\(\$r\('app\.string\.bag_relic_upgrades', stat\.rolls - 1\)\)/);
  assert.match(backpack,/this\.relicStat\(stat, item\.score\.available\)[\s\S]{0,80}\$\{item\.score\.available\}:/);
  assert.match(backpack,/ForEach\(item\.score\.inactive,[\s\S]{0,90}this\.relicStat\(stat, false\)/);
});
