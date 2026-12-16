// Exercise the actual host and sheet logic. All code values, timers and clipboard operations are synthetic.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const read=name=>fs.readFileSync(path.join(__dirname,'../entry/src/main/ets',name+'.ets'),'utf8').replaceAll('\r\n','\n');
const home=read('pages/Index'),page=read('pages/AnnouncementPage'),sheet=read('components/RedeemCodeSheet');
const anchor=Date.UTC(2026,10,8,16,30);
function fixture(){
  let timerId=0;
  const state={now:anchor,timers:new Map(),copies:[],requests:[],closed:0};
  const native={
    Date:class extends Date{static now(){return state.now;}},
    setTimeout(fn,delay){state.timers.set(++timerId,{fn,at:state.now+delay});return timerId;},
    clearTimeout(id){state.timers.delete(id);},
    State(){},Prop(){},StorageProp:()=>()=>{},StorageLink:()=>()=>{},Watch:()=>()=>{},$r:key=>key,
    Scroller:class{},KeyType:{Down:0}
  };
  const pasteboard={
    MIMETYPE_TEXT_PLAIN:'text/plain',
    createData(type,text){assert.equal(type,'text/plain');if(state.deny)throw Error('denied');return text;},
    getSystemPasteboard(){return {setData(text){state.copies.push(text);return state.write?.();}};}
  };
  const modules={
    '@kit.BasicServicesKit':{pasteboard},'@kit.InputKit':{KeyCode:{KEYCODE_ESCAPE:2070}},
    SimpleDataSource:{SimpleDataSource:class{}},AppLocaleService:{AppLocaleService:{apiLanguageCode:()=>''}},
    RegionalContent:{AnnouncementContext:{create:()=>({})}},Constants:{RegionUtil:{regionOfUid:()=>''}},
    AnnouncementViewModel:{AnnouncementViewModel:class{activate(){}load(){}dispose(){}}}
  };
  function compile(source,extras={}){
    const out=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,
      module:ts.ModuleKind.CommonJS,experimentalDecorators:true},reportDiagnostics:true});
    assert.equal(out.diagnostics.length,0);
    const exports={};
    vm.runInNewContext(out.outputText,{...native,...extras,exports,require:id=>modules[id.split('/').at(-1)]??{}});
    return exports;
  }
  modules.AnnouncementClock=compile(read('viewmodel/AnnouncementClock'));
  modules.DesktopNavigation=compile(read('common/DesktopNavigation'));
  const {MiyoliveCode}=compile(read('model/MiyoliveCode'));
  const code=(text,end=0)=>MiyoliveCode.fromJson({title:'Synthetic',code:text,to_get_time:end});
  const body=(source,stop)=>source.slice(0,source.indexOf(stop)).replace('@Component\nexport struct','export class')+'\n}';
  const {RedeemCodeSheet,RedeemCodeRow}=compile(body(sheet,'  build() {'));
  const content=Object.assign(new RedeemCodeSheet(),{onClose:()=>state.closed++});
  const {AnnouncementPage}=compile(body(page,'  @Builder'));
  const adapter=page.slice(page.indexOf('@Entry\n@Component\nstruct AnnouncementPageRoute'),page.lastIndexOf('  build() {'))
    .replace('@Entry\n@Component\nstruct','export class')+'\n}';
  const {AnnouncementPageRoute}=compile(adapter,modules.DesktopNavigation);
  const route=new AnnouncementPageRoute();
  const announcement=Object.assign(new AnnouncementPage(),{embeddedBack:route.backHandlers});
  const methods=['openHomeCodes','onHomeCodesChanged','onBackPress','compactPage','onPageHide'].map(name=>{
    const start=new RegExp('^( +)(?:private )?(?:async )?'+name+'\\(','m').exec(home);
    assert.ok(start,name);
    const end=home.indexOf('\n'+start[1]+'}',start.index);
    assert.ok(end>start.index,name);
    return home.slice(start.index,end+start[1].length+2);
  });
  const {Index}=compile('export class Index {\n'+methods.join('\n')+'\n}',{RedeemCodeRow,
    MiyoliveService:{getInstance:()=>({fetchRedeemCodes:()=>new Promise(resolve=>state.requests.push(resolve))})}});
  const index=Object.assign(new Index(),{homeRouteVisible:true,activityOwner:true,activityForeground:true,
    isWide:false,currentIndex:0,phoneTab:0,homeCodes:[],showHomeCodes:false,codeRequest:0,syncActivityClock(){}});
  return {content,code,state,index,announcement,route,MiyoliveCode};
}

test('feed titles decode display entities once and leave the public code itself intact',()=>{
  const {MiyoliveCode}=fixture();
  const title='A &amp; B &lt;abc&gt; &quot;1&quot; &#x1F381; &#38; &amp;lt; &#xD800; &#9999999; &unhandled;';
  const entry=MiyoliveCode.fromJson({title,code:'A&amp;B'});
  assert.equal(entry.title,'A & B <abc> "1" 🎁 & &lt; &#xD800; &#9999999; &unhandled;');
  assert.equal(entry.code,'A&amp;B');
});

test('only the next timestamp wakes the sheet and a passed timestamp never disables copying',async()=>{
  const {content,code,state}=fixture();
  const soon=anchor/1000+1;
  content.codes=[code('  '),code(' A ',soon),code('A',soon-2),code('B',soon+2),code('C'),code('D','unknown')];
  content.aboutToAppear();
  assert.deepEqual(Array.from(content.rows,row=>row.code),['A','B','C','D']);
  assert.equal(state.timers.size,1);
  assert.equal([...state.timers.values()][0].at,anchor+1000);
  state.now=anchor+1000;
  await content.copy(content.rows[0]);
  assert.equal(content.feedback,'app.string.ui_code_copied');assert.deepEqual(state.copies,['A']);
  const timer=[...state.timers.values()][0];
  assert.equal(timer.at,anchor+3000);
  content.foreground=false;content.resetRows();assert.equal(state.timers.size,0);
  state.now=timer.at;timer.fn();assert.equal(state.timers.size,0);
  content.foreground=true;content.resetRows();
  assert.deepEqual(Array.from(content.rows,row=>row.expired(content.now)),[true,true,false,false]);
  await content.copy(content.rows[2]);await content.copy(content.rows[3]);
  assert.deepEqual(state.copies,['A','C','D']);assert.equal(content.feedback,'app.string.ui_code_copied');
  content.aboutToDisappear();
});

test('clipboard errors permit retry, while dismiss, replacement and hidden sheets discard late feedback',async()=>{
  const {content,code,state}=fixture();
  content.codes=[code('A'),code('B')];content.aboutToAppear();
  const first=content.rows[0];
  state.deny=true;await content.copy(first);assert.equal(content.feedback,'app.string.announcement_copy_error');
  state.deny=false;state.write=async()=>{throw Error('unavailable');};
  await content.copy(first);assert.equal(content.feedback,'app.string.announcement_copy_error');
  let complete;
  state.write=()=>new Promise(resolve=>{complete=resolve;});
  const pending=content.copy(first);
  await content.copy(content.rows[1]);assert.deepEqual(state.copies,['A','A']);
  content.codes=[code('C',anchor/1000+10)];content.resetRows();complete();await pending;
  assert.equal(content.feedback,undefined);await content.copy(first);assert.equal(state.copies.length,2);
  const last=content.copy(content.rows[0]);
  let stopped=0;
  const event={keyCode:2070,type:0,metaKey:0,getModifierKeyState:()=>false,stopPropagation:()=>stopped++};
  content.onKey({...event,type:1});content.onKey({...event,keyCode:2017});assert.equal(stopped,0);
  content.onKey(event);assert.equal(stopped,1);assert.equal(state.closed,1);assert.equal(state.timers.size,0);
  complete();await last;assert.equal(content.feedback,undefined);
  content.aboutToDisappear();content.aboutToAppear();
  const hidden=content.copy(content.rows[0]);
  content.active=false;content.resetRows();complete();await hidden;
  assert.equal(content.feedback,undefined);assert.equal(state.timers.size,0);
  content.aboutToDisappear();
});

test('home back dismisses only its own sheet and an old response never replaces a reopened one',async()=>{
  const {index,code,state}=fixture();
  const old=index.openHomeCodes();await index.openHomeCodes();assert.equal(state.requests.length,1);
  assert.equal(index.onBackPress(),true);index.onHomeCodesChanged();assert.equal(index.onBackPress(),false);
  const next=index.openHomeCodes();
  state.requests[0]([code('OLD')]);await old;
  assert.equal(index.homeCodesLoading,true);assert.equal(index.homeCodes.length,0);
  state.requests[1]([code('NEW',anchor/1000+1)]);await next;
  assert.equal(index.homeCodes[0].code,'NEW');assert.equal(index.homeCodesLoading,false);
  index.isWide=true;assert.equal(index.onBackPress(),true);index.onHomeCodesChanged();
  await index.openHomeCodes();assert.equal(state.requests.length,2);
  index.onBackPress();index.onHomeCodesChanged();state.now=anchor+1000;
  const retry=index.openHomeCodes();assert.equal(state.requests.length,3);
  state.requests[2]([]);await retry;
  assert.equal(index.homeCodes[0].code,'NEW');
  index.onBackPress();index.onHomeCodesChanged();
  const expired=index.openHomeCodes();assert.equal(state.requests.length,4);
  index.onPageHide();index.onHomeCodesChanged();state.requests[3]([code('LATE')]);await expired;
  assert.equal(index.showHomeCodes,false);assert.equal(index.homeCodes[0].code,'NEW');
  index.homeRouteVisible=true;index.currentIndex=4;index.showHomeCodes=true;
  assert.equal(index.onBackPress(),false);assert.equal(index.showHomeCodes,true);
});

test('announcement back is scoped to a visible route and releases the handler at detach',()=>{
  const {announcement,route}=fixture();
  announcement.aboutToAppear();announcement.showCodeSheet=true;
  route.onPageHide();assert.equal(route.onBackPress(),false);
  route.onPageShow();assert.equal(route.onBackPress(),true);assert.equal(announcement.showCodeSheet,false);
  assert.equal(route.onBackPress(),false);
  announcement.showCodeSheet=true;announcement.onPageHide();assert.equal(announcement.showCodeSheet,false);
  announcement.aboutToDisappear();assert.equal(route.onBackPress(),false);
});

test('both native sheets leave narrow widths to ArkUI and keep long codes readable and selectable',()=>{
  for(const host of [home,page]){
    assert.match(host,/\.bindSheet\(\$\$this\.show\w+,\s*this\.\w+\(\),\s*\{\s*preferType: .+SheetType\.BOTTOM, width: .+\? 480 : undefined/);
    assert.match(host,/RedeemCodeSheet\(\{ codes:/);
    assert.doesNotMatch(host,/pasteboard\./);
  }
  assert.match(sheet,/Text\(row.code\)[\s\S]*?wordBreak\(WordBreak.BREAK_ALL\)\s*\.copyOption\(CopyOptions.LocalDevice\)/);
  assert.match(sheet,/Text\(row\.title\)[\s\S]{0,175}\.copyOption\(CopyOptions.LocalDevice\)/);
  assert.match(sheet,/\.enabled\(!this\.copying\)\.accessibilityDescription\(row\.code\)/);
  assert.match(sheet,/redeem_code_check_expiry/);
  assert.doesNotMatch(sheet,/enabled\(!row\.expired/);
  assert.match(sheet,/\.defaultFocus\(true\)/);assert.doesNotMatch(sheet,/\.width\(360\)|\.maxLines\(/);
});
