const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const {test}=require('node:test');
const assert=require('node:assert/strict');
const ts=require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const base=path.join(__dirname,'../entry/src/main');
const read=name=>fs.readFileSync(path.join(base,name),'utf8').replaceAll('\r\n','\n');
const profile=name=>JSON.parse(read('resources/base/profile/'+name+'.json'));
const kinds=['NameCardGallery','CharacterPortrait','ScenicClock','CharacterBirthday'];
const presets=profile('decor_forms').forms;
function mount(form) {
  const source=read(form.src);
  assert.ok(source.includes('@Entry\n@ComponentV2\nstruct '+form.name+' {'));
  assert.doesNotMatch(source,/https?:|@Entry\(|\bimport\s+|LocalStorage|\.onAreaChange|\.hoverEffect/);
  const end=source.indexOf('  @Builder')<0?source.indexOf('  build() {'):source.indexOf('  @Builder');
  assert.ok(end>0);
  const text=source.slice(0,end).replace('@Entry\n@ComponentV2\nstruct','export class').replaceAll('@Local ','')+'}';
  const out=ts.transpileModule(text,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022
  }});
  assert.equal(out.diagnostics.length,0);
  const exports={},events=[];
  vm.runInNewContext(out.outputText,{exports,$r:(id,val)=>({id,val}),
    postCardAction:(_,action)=>events.push(JSON.parse(JSON.stringify(action)))});
  return {source,events,card:new exports[form.name]()};
}

test('a single default note and four separately routed art forms use only packaged assets',()=>{
  const note=profile('form_config').forms;
  assert.equal(note.length,1);
  assert.equal(note[0].updateDuration,1);
  assert.equal(note[0].name,'DailyNoteCard');
  assert.deepEqual(presets.map(f=>f.name),kinds);
  assert.deepEqual(note.concat(presets).filter(f=>f.isDefault).map(f=>f.name),['DailyNoteCard']);
  assert.ok(profile('main_pages').src.includes('pages/DesktopGalleryPage'));
  const moduleText=read('module.json5');
  assert.match(moduleText,/"name": "DecorFormExtensionAbility"[\s\S]*?"resource": "\$profile:decor_forms"/);
  for(const form of presets){
    assert.deepEqual(form.supportDimensions,['2*2','2*4']);
    assert.equal(form.updateDuration,0);
    assert.equal(form.scheduledUpdateTime,'00:03');
    assert.equal(form.uiSyntax,'arkts');
    const {card,events,source}=mount(form);
    const art=card.artPath();
    assert.ok(fs.existsSync(path.join(base,'resources/rawfile',art)),art);
    assert.match(source,/\.scale\(\{ x: this\.pictureZoom\(\), y: this\.pictureZoom\(\) \}\)/);
    assert.match(source,/\.blur\(this\.pictureBlur\(\)\)/);
    for (const text of ['../example','','other.png','file://sample','UI_NameCardPic_../bad_P']) {
      card.picture=text;assert.equal(card.artPath(),art);
    }
    card.picture='UI_NameCardPic_Klee_P';assert.equal(card.artPath(),'icons/NameCardPic/UI_NameCardPic_Klee_P.png');
    if(card.iconPath){
      const avatar=card.iconPath();assert.ok(fs.existsSync(path.join(base,'resources/rawfile',avatar)));
      card.icon='../sample';assert.equal(card.iconPath(),avatar);
    }
    card.blurRadius='24';card.artScale='160';
    assert.equal(card.pictureBlur(),24);assert.equal(card.pictureZoom(),1.6);
    card.blurRadius='25';card.artScale='-12';
    assert.equal(card.pictureBlur(),0);assert.equal(card.pictureZoom(),1);
    assert.doesNotMatch(source,/@Local (uid|nickname|formId|resin|userId)\b/);
    card.editCard();
    assert.deepEqual(events,[{action:'router',abilityName:'EntryAbility',moduleName:'entry',params:{targetPage:'desktopGallery'}}]);
  }
});

test('gallery stays pure, clock uses a native minute clock, and the birthday switches at zero',()=>{
  const [{source:pure},{source:portrait},{source:clock},{card:birthday}]=presets.map(mount);
  assert.doesNotMatch(pure,/\b(Text|TextClock|Button|Progress)\(/);
  assert.equal((pure.match(/\bImage\(/g)||[]).length,1);
  assert.match(portrait,/Text\(this\.characterTitle\)/);
  assert.match(clock,/TextClock\(\)\s*\.format\('HH:mm'\)/);
  assert.doesNotMatch(clock,/setTimeout|setInterval|:ss/);
  assert.equal(typeof birthday.countdown,'function','include card logic before rendering the native builders');
  birthday.daysLeft='0';assert.equal(birthday.countdown().id,'app.string.desktop_gallery_today');
  birthday.daysLeft='21';assert.equal(birthday.countdown().val,'21');
  for(const invalid of ['-2','1.1','--','']) {
    birthday.daysLeft=invalid;assert.equal(birthday.countdown().id,'app.string.desktop_gallery_birthday');
  }
  for(const locale of fs.readdirSync(path.join(base,'resources'))){
    const root=path.join(base,'resources',locale,'element');
    if(!fs.existsSync(path.join(root,'widget_strings.json')))continue;
    const labels=new Map();
    for(const file of ['widget_strings.json','desktop_gallery.json']){
      for (const item of JSON.parse(fs.readFileSync(path.join(root,file),'utf8')).string){
        labels.set(item.name,item.value);
      }
    }
    for(const form of presets){
      for(const item of [form.displayName,form.description])assert.ok(labels.get(item.slice(8)),locale+' '+item);
    }
  }
});
