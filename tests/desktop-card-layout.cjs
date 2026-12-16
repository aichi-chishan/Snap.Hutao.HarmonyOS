const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const assert=require('node:assert/strict'),{test}=require('node:test');
const ts=require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root=path.resolve(__dirname,'../entry/src/main');
const read=p=>fs.readFileSync(path.join(root,p),'utf8').replaceAll('\r\n','\n');
const source=read('ets/widgets/pages/DailyNoteCard.ets');
const decl=source.slice(0,source.indexOf('  @Builder')).replace('@Entry\n@ComponentV2\nstruct DailyNoteCard','export class DailyNoteCard').replaceAll('@Local ','')+'}';
const code=ts.transpileModule(decl,{reportDiagnostics:true,compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
assert.equal(code.diagnostics.length,0);
function mount(locale='zh_Hans'){
  const strings=new Map(JSON.parse(read('resources/'+locale+'/element/widget_strings.json')).string.map(x=>['app.string.'+x.name,x.value]));
  const events=[],exports={};
  vm.runInNewContext(code.outputText,{exports,$r:(id,val)=>(strings.get(id)??id).replace(/%[sd]/,String(val)),
    postCardAction:(_,action)=>events.push(JSON.parse(JSON.stringify(action)))});
  return {card:new exports.DailyNoteCard(),events};
}
test('resin and commission states distinguish a claim, missing evidence, an outdated day and count errors',()=>{
  const {card}=mount();
  assert.equal(card.hasEntry(0),false);
  for(const [state,daily,expected] of [
    ['progress','每日 3/4','进行中'],['claimable','每日 4/4','可领取'],['claimed','每日 4/4 ✔','已领取'],
    ['complete','每日 4/4','待核对'],['unknown','每日 4/4','待核对'],['unknown','每日 4/4 ✔','已领取'],
    ['claimable','每日 0/0','暂无'],['claimable','每日 5/4','暂无'],['claimed','每日 --','暂无'],
    ['reset','每日 4/4 ✔','待刷新']]){
    for(let i=0;i<6;i++){
      const key=i?'entry'+i+'_':'';
      card[key+'dailyText']=daily;card[key+'taskState']=state;
      assert.equal(card.rewardLabel(i),expected);
      if(state==='reset')assert.equal(card.commissionCount(i),'--');
    }
  }
  card.entryCount='1';card.resin='160';card.maxResin='200';
  assert.equal(card.resinRatio(0),80);
  card.resin='236';assert.equal(card.resinRatio(0),100);assert.equal(card.resinValue(0),'236');
  card.resin='0';assert.equal(card.resinValue(0),'0');
  card.resin='-1';card.maxResin='0';assert.equal(card.resinRatio(0),0);assert.equal(card.resinLimit(0),'--');
  for(const key of ['NaN','','0.2','??','Infinity']){card.resin=key;assert.equal(card.resinValue(0),'--');}
});
test('restored titles remain anonymous until the role directory supplies current verified names',()=>{
  const {card}=mount('en');
  Object.assign(card,{nickname:'Legacy account',entry1_nickname:'Legacy other',entry1_resin:'25',entryCount:'2',formDimension:'3'});
  const title=card.roleLabel(0);assert.ok(!title.includes('Legacy'));assert.equal(card.roleLabel(1),'Role 2');
  Object.assign(card,{nicknameSource:'role',nickname:'Current',entry1_nickname:'Other'});
  assert.equal(card.roleLabel(0),'Current');assert.equal(card.roleLabel(1),'Other');
  card.formDimension='2';assert.equal(card.roleLabel(1),'Role 2');
  card.formDimension='3';card.showNickname='0';
  assert.equal(card.roleLabel(0),title);assert.equal(card.roleLabel(1),'Role 2');
  card.showNickname='1';card.nickname='１２３４';card.entry1_nickname='  ';
  assert.equal(card.roleLabel(0),title);assert.equal(card.roleLabel(1),'Role 2');
});

test('choices, timeliness, no nickname and separate body, refresh and page actions',()=>{
  const {card,events}=mount('en');
  Object.assign(card,{nickname:'Example',showNickname:'0',formDimension:'3',entryCount:'6',
    entry1_resin:'30',entry1_nickname:'Other',weeklyText:'2/3',homeCoinText:'洞天宝钱 99/500',
    expeditionText:'派遣 2/5',refreshText:'11:40',freshness:'stale'});
  assert.equal(card.multipleRoles(),true);assert.equal(card.roleLabel(1),'Role 2');
  assert.ok(!card.roleLabel(0).includes('Example'));
  assert.doesNotMatch(source.slice(source.indexOf('  @Builder')),/refreshText|updateTime\(|widget_updated|widget_stale/);
  card.freshness='fresh';
  card.taskState='claimable';card.dailyText='每日 4/4';assert.equal(card.rewardLabel(0),'Ready');
  card.taskState='claimed';assert.equal(card.rewardLabel(0),'Claimed');
  card.showNickname='1';card.nickname='100000001';assert.ok(!card.roleLabel(0).includes(card.nickname));
  assert.equal(card.detailValue(0),'2/5');assert.equal(card.detailValue(1),'99/500');
  card.primaryDetail='weekly';assert.equal(card.detailValue(0),'2/3');
  card.secondaryDetail='transformer';card.transformerText='ready';assert.equal(card.detailValue(1),'Ready');
  card.transformerText='12.24 12:00';assert.equal(card.detailValue(1),card.transformerText);
  card.transformerText='raw';assert.equal(card.detailValue(1),'--');
  card.secondaryDetail='weekly';assert.equal(card.detailKey(1),'none');
  card.primaryDetail='unsupported';assert.equal(card.detailKey(0),'none');
  card.nextEntries();assert.equal(card.pageIndex(),1);assert.deepEqual(events,[]);
  card.showExtras='0';assert.equal(card.multipleRoles(),false);assert.equal(card.pageIndex(),0);
  card.openNote();card.requestRefresh();
  assert.deepEqual(events,[{action:'router',abilityName:'EntryAbility',moduleName:'entry',params:{targetPage:'dailyNote'}},
    {action:'message',abilityName:'DailyNoteFormExtensionAbility',moduleName:'entry',params:{method:'refresh'}}]);
  assert.equal(card.tipLabel(),'Refreshing…');
  card.tipText='demo raw message';assert.equal(card.tipLabel(),'Refresh failed');
  assert.match(source,/\.onClick\(\(\): void => this\.requestRefresh\(\)\)/);
  assert.match(source,/\.onClick\(\(\): void => this\.openNote\(\)\)/);
  assert.doesNotMatch(source,/\.onAreaChange|@LocalStorageProp|\.hoverEffect|https?:\/\//);
});
const rgba=hex=>{
  const value=parseInt(hex.slice(1),16);
  return [(value>>>16)&255,(value>>>8)&255,value&255,hex.length===9?(value>>>24)/255:1];
};
const compose=(front,back)=>front.map((x,i)=>i===3?1:x*front[3]+back[i]*(1-front[3]));
const luminance=c=>c.slice(0,3).reduce((sum,x,i)=>{
  const v=x/255;return sum+[.2126,.7152,.0722][i]*(v<=.04045?v/12.92:Math.pow((v+.055)/1.055,2.4));
},0);
const contrast=(a,b)=>(Math.max(luminance(a),luminance(b))+.05)/(Math.min(luminance(a),luminance(b))+.05);
test('desktop text and reward colors retain contrast over the darkest and lightest background images',()=>{
  let worst=100;
  for(const theme of ['base','dark']){
    const c=Object.fromEntries(JSON.parse(read('resources/'+theme+'/element/color.json')).color.map(e=>[e.name,rgba(e.value)]));
    const {card}=mount();
    assert.equal(card.pictureName(),'UI_NameCardPic_Hutao_P');
    card.nameCardPic='../bad';assert.equal(card.pictureName(),'UI_NameCardPic_Hutao_P');
    card.nameCardPic='UI_NameCardPic_Ganyu_P';assert.equal(card.pictureName(),card.nameCardPic);
    card.artScale='161';card.blurRadius='25';card.artVisibility='';
    assert.equal(card.zoomFactor(),1);assert.equal(card.softness(),0);
    assert.ok(Math.abs(card.overlayAlpha()-0.32)<0.00001);
    card.artScale='160';card.blurRadius='24';assert.equal(card.zoomFactor(),1.6);assert.equal(card.softness(),24);
    for(const picture of [rgba('#000000'),rgba('#FFFFFF')])for(const alpha of [0,68,100]){
      card.artVisibility=String(alpha);
      const face=compose([...c.widget_overlay.slice(0,3),card.overlayAlpha()],picture);
      for(const bg of [compose(c.widget_glass,face),compose(c.widget_panel,face)]){
        for(const label of ['text_primary','text_secondary','app_primary_text','widget_due_text']){
          worst=Math.min(worst,contrast(c[label],bg));
          assert.ok(contrast(c[label],bg)>=4.5,theme+' '+label);
        }
      }
      for(const [ink,bg] of [['success_text','widget_done'],['widget_due_text','widget_due'],['app_primary_text','widget_chip']]){
        assert.ok(contrast(c[ink],c[bg])>=4.5,theme+' '+ink);
      }
      assert.ok(contrast(c.app_primary,c.widget_track)>=3,theme);
    }
  }
  assert.match(source,/\.blur\(this\.softness\(\)\)/);assert.match(source,/\.opacity\(this\.overlayAlpha\(\)\)/);
  console.log('HOST_WIDGET_CONTRAST minimum='+worst.toFixed(2));
});
