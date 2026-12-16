const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.join(__dirname, '../entry/src/main/ets');
const { labels, resources } = require('./helpers/daily-note-labels.cjs');
const { DailyNote, DailyNoteLabels } = labels();
const pageSource = fs.readFileSync(path.join(root, 'pages/DailyNotePage.ets'), 'utf8').replaceAll('\r\n', '\n');

function compile(source, dependencies = {}) {
  const compiled = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true,
  }, reportDiagnostics: true });
  assert.equal(compiled.diagnostics.length, 0);
  const module = { exports: {} };
  vm.runInNewContext(compiled.outputText, { module, exports: module.exports, Observed: type => type, $r:resources(),DailyNoteLabels,
    require: name => dependencies[name.split('/').at(-1)] ?? {} });
  return module.exports;
}

function page() {
  const method = name => {
    const begin = pageSource.indexOf(`  private ${name}(`);
    const end = pageSource.indexOf('\n  }', begin) + 4;
    assert.ok(begin >= 0 && end > begin, name);
    return pageSource.slice(begin, end);
  };
  const constants = [...pageSource.matchAll(/  private static readonly (?:EXP_MIN_ITEM|EXP_GAP|CARD_WIDTH|CARD_PADDING|ROW_RADIUS|TRANSFORMER_MAX): number = \d+;/g)]
    .map(match => match[0]).join('\n');
  const rowType = pageSource.slice(pageSource.indexOf('class NoteRowData {'), pageSource.indexOf('\n}', pageSource.indexOf('class NoteRowData {')) + 2);
  return compile(`${rowType}\nexport class DailyNotePage {
    ${constants}
    expGridW: number = 0;
    ${method('updateExpWidth')}
    ${method('expTemplate')}
    ${method('cardHeadText')}
    ${method('cardKey')}
    ${method('makeRow')}
    ${method('cardRows')}
  }`).DailyNotePage;
}

test('the system card manager receives only the registered form, app identity and selected dimension', () => {
  const source=fs.readFileSync(path.join(root,'components/DailyCardBackgroundPicker.ets'),'utf8');
  const method=source.slice(source.indexOf('  private openManager('),source.indexOf('  @Builder'));
  const calls=[];
  const {Manager}=compile(`import { bundleManager } from '@kit.AbilityKit';
    import { formInfo, formProvider } from '@kit.FormKit';
    export class Manager { ${method} }`,{
    '@kit.AbilityKit':{bundleManager:{BundleFlag:{GET_BUNDLE_INFO_DEFAULT:0},getBundleInfoForSelfSync:()=>({name:'test.bundle'})}},
    '@kit.FormKit':{formInfo:{FormParam:{NAME_KEY:'name',MODULE_NAME_KEY:'module',DIMENSION_KEY:'dimension'},
      FormDimension:{Dimension_2_2:2,Dimension_2_4:3}},formProvider:{openFormManager:want=>{
        if (calls.length===2) throw Error('unavailable');
        calls.push(JSON.parse(JSON.stringify(want)));
      }}},
  });
  const manager=new Manager();
  assert.equal(calls.length,0);
  manager.openManager(false);manager.openManager(true);
  const profile=JSON.parse(fs.readFileSync(path.resolve(root,'../resources/base/profile/form_config.json'),'utf8')).forms[0];
  assert.deepEqual(profile.supportDimensions,['2*2','2*4']);
  assert.deepEqual(calls,[2,3].map(dimension=>({bundleName:'test.bundle',abilityName:'DailyNoteFormExtensionAbility',
    parameters:{name:profile.name,module:'entry',dimension}})));
  manager.openManager(false);assert.equal(manager.managerUnavailable,true);
});

test('the native V2 card pages all five extra slots locally, clamps stale state and requests only explicit refreshes',()=>{
  const source=fs.readFileSync(path.join(root,'widgets/pages/DailyNoteCard.ets'),'utf8').replaceAll('\r\n','\n');
  const methods=source.slice(0,source.indexOf('  @Builder'))
    .replace('@Entry\n@ComponentV2\nstruct DailyNoteCard','export class DailyNoteCard').replaceAll('@Local ','')+'}';
  const out=ts.transpileModule(methods,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  assert.equal(out.diagnostics.length,0);
  const exports={},messages=[];
  vm.runInNewContext(out.outputText,{exports,$r:(key,value)=>({key,value}),postCardAction:(_card,action)=>messages.push(action)});
  const card=new exports.DailyNoteCard();card.entryCount='6';
  for(let slot=1;slot<6;slot++){
    card['entry'+slot+'_resin']=String(slot*10);card['entry'+slot+'_dailyText']='每日 '+slot+'/6 ✔';
    card['entry'+slot+'_expeditionText']='派遣 2/5';
    assert.equal(card.quantity(slot,'dailyText'),slot+'/6 ✔');assert.equal(card.quantity(slot,'expeditionText'),'2/5');
    assert.equal(card.hasEntry(slot),true,'blank nickname should not hide a real snapshot');
    assert.ok(source.includes('this.entryBlock('+slot+')'));
  }
  card.nextEntries();assert.equal(card.pageIndex(),0,'compact form never pages through other accounts');
  card.formDimension='3';assert.equal(card.pageCount(),3);
  card.nextEntries();assert.equal(card.pageIndex(),1);card.nextEntries();assert.equal(card.pageIndex(),2);
  card.nextEntries();assert.equal(card.pageIndex(),0);assert.equal(messages.length,0);
  for(const [count,pages] of [[0,1],[1,1],[2,1],[3,1],[4,2],[5,2],[6,3],[40,3]]){
    card.entryCount=String(count);assert.equal(card.pageCount(),pages);
  }
  card.extraPage='2';card.entryCount='2';assert.equal(card.pageIndex(),0);
  card.extraPage='NaN';assert.equal(card.pageIndex(),0);
  card.homeCoinText='洞天宝钱 1200/2400';assert.equal(card.quantity(0,'homeCoinText'),'1200/2400');
  card.resinRecoveryText='回满 12.13 15:30';assert.equal(card.recoveryLabel(0).value,'12.13 15:30');
  card.resinRecoveryText='legacy';assert.equal(card.recoveryLabel(0),'legacy');
  card.requestRefresh();assert.equal(messages.length,1);assert.equal(messages[0].params.method,'refresh');
  const snapshot=fs.readFileSync(path.join(root,'data/local/FormSnapshot.ets'),'utf8');
  assert.match(snapshot,/'extraPage': '0'/);assert.doesNotMatch(source,/wideEntryLimit/);
  assert.match(source,/@Entry\n@ComponentV2\nstruct DailyNoteCard/);
  assert.doesNotMatch(source,/\.hoverEffect\(|HoverEffect\./,'the API 26 ArkTS form runtime rejects app-only hover effects');
});

test('desktop backgrounds use installed pictures and local metadata, with a searchable selection and clear action', async () => {
  const metadata = JSON.parse(fs.readFileSync(path.resolve(root, '../resources/rawfile/metadata/avatar_meta.json'), 'utf8'));
  const files = fs.readdirSync(path.resolve(root, '../resources/rawfile/icons/NameCardPic'));
  const read = name => fs.readFileSync(path.join(root, name+'.ets'), 'utf8');
  let selected = '../invalid', reads = 0, saves = 0, fail = true;
  const preferences = {
    getString: () => selected,
    saveDailyCardBackground: async picture => { selected = picture; saves++; },
  };
  const updated='UI_NameCardPic_NewOnly_P', lookups=[];
  const pictures = compile(read('service/NameCardPictureService'), {
    AppContext: { AppContextProvider: { getResourceManager: () => ({ getRawFileList: async dir => {
      reads++; assert.equal(dir, 'icons/NameCardPic');
      if (fail) throw Error('unavailable');
      return files;
    } }) } },
  });
  assert.doesNotMatch(read('service/NameCardPictureService'), /from '.+GameDataService'/);
  const {AppNameCardService} = compile(read('service/AppNameCardService'), {
    GameDataService: {GameDataService:{getInstance:()=>({readIcon(category,name){
      lookups.push([category,name]);return name===updated?'file:///snapshot/new.png':'';
    }})}},
    NameCardPictureService: pictures,
  });
  const background = compile(read('service/DailyCardBackgroundService'), {
    PreferencesStore: { PreferencesStore: preferences },
    NameCardPictureService: pictures,
    WikiMetaService: { WikiMetaService: { getAvatars: async () => metadata.map(row =>
      ({...row,canonicalName:row.name,name:row.id === 10000046 ? 'Hu Tao' : row.name})) } },
  });
  const service = background.DailyCardBackgroundService;
  assert.equal(await service.current(), '');
  assert.equal(reads,0,'unsafe names never reach a resource lookup');
  selected=updated;
  assert.equal(await service.current(),'','unavailable bundled directory cannot grant access to an update');
  assert.equal(reads,1);assert.deepEqual(lookups,[]);
  fail = false;
  const { DailyCardBackgroundViewModel: Model } = compile(read('viewmodel/DailyCardBackgroundViewModel'), {
    DailyCardBackgroundService: background,
    DailyNoteService: { DailyNoteService: { getInstance: () => ({
      setCardBackground: async picture => { await service.save(picture); return true; },
    }) } },
  });
  const model = new Model();
  model.activate();
  assert.equal(await model.load(), true);
  assert.equal(model.visible().length, metadata.filter(row => files.includes(row.nameCardPic + '.png')).length);
  assert.ok(model.visible().every(row => row.picture && files.includes(row.picture + '.png')));
  for (const query of ['胡桃', 'HU TAO', 'hutao', '10000046']) {
    model.query = query;
    assert.equal(model.visible()[0].avatarId, 10000046, query);
  }
  const picture = model.visible()[0].picture;
  assert.equal(await pictures.NameCardPictureService.resolve(picture), picture);
  assert.equal(pictures.NameCardPictureService.hasPreview(picture),true);
  assert.equal(await pictures.NameCardPictureService.resolve(updated),'','desktop rawfile is still required');
  assert.equal(await AppNameCardService.resolve('../file'),'');
  assert.deepEqual(lookups,[]);
  assert.equal(await AppNameCardService.resolve(updated),updated);
  assert.equal(pictures.NameCardPictureService.hasPreview(updated),false);
  assert.deepEqual(lookups,[['NameCardPic',updated]]);
  for (const invalid of ['UI_NameCardPicrune_P','../file','UI_NameCardPic_NotBundled_P','']) {
    assert.equal(await pictures.NameCardPictureService.resolve(invalid), '');
  }
  await Promise.all([model.select(picture), model.select('')]);
  assert.equal(model.selected, picture);
  assert.equal(await service.current(), picture);
  assert.equal(saves, 1);
  assert.equal(reads, 2, 'retry a failed listing, then reuse the valid package directory');
  await assert.rejects(service.save('UI_NameCardPic_NotBundled_P'), /不可用/);
  await assert.rejects(service.save('../unsafe'), /不可用/);
  assert.equal(selected, picture);
  model.query = 'no matches';
  await model.select('');
  assert.equal(selected, '');
  model.dispose();
  await model.select(picture);
  assert.equal(saves, 2);
});

test('current and other-account cards project each game role without crossing equal UIDs', () => {
  const { DailyNoteViewModel } = compile(fs.readFileSync(path.join(root, 'viewmodel/DailyNoteViewModel.ets'), 'utf8'), {
    DailyNoteService: { NotifyFlags: { ALL: 31 } },
  });
  const model = new DailyNoteViewModel();
  const latest = { refreshTime: 200 };
  const otherSnapshot = { refreshTime: 100 };
  model.currentUserId = 1; model.currentUid = '100000001'; model.note = latest;
  model.trackedEntries = [
    { userId: 2, uid: '100000001', nickname: '角色乙', region: 'cn_qd01', level: 55, record: { note: otherSnapshot } },
    { userId: 1, uid: '100000001', nickname: '角色甲', region: 'cn_gf01', level: 60, record: { note: { refreshTime: 90 } } },
  ];
  const entries = model.buildCardEntries();
  assert.deepEqual(Array.from(entries, entry => [entry.userId, entry.nickname, entry.region, entry.level]),
    [[1, '角色甲', 'cn_gf01', 60], [2, '角色乙', 'cn_qd01', 55]]);
  assert.equal(entries[0].note, latest); assert.equal(entries[1].note, otherSnapshot);
  const Page = page(); const view = new Page();
  assert.equal(view.cardHeadText(entries[0]), '角色甲 | 天空岛 | Lv.60');
  assert.equal(view.cardHeadText(entries[1]), '角色乙 | 世界树 | Lv.55');
  model.trackedEntries = [model.trackedEntries[0]];
  const remaining = model.buildCardEntries();
  assert.equal(remaining.length, 1, 'removing the current role must still hide its cached card');
  assert.equal(remaining[0].userId, 2); assert.equal(remaining[0].note, otherSnapshot);
});

test('missing role details use the real UID; changed header metadata invalidates the card render key', () => {
  const Page = page(); const view = new Page();
  const entry = { userId: 2, uid: '100000001', nickname: '', region: '', level: 0, isCurrent: false, tracked: true };
  assert.equal(view.cardHeadText(entry), 'UID 100000001');
  const before = view.cardKey(entry);
  entry.nickname = '昵称更新'; entry.region = 'cn_gf01'; entry.level = 60;
  assert.notEqual(view.cardKey(entry), before);
  assert.equal(view.cardHeadText(entry), '昵称更新 | 天空岛 | Lv.60');
});

test('native card width leaves two expedition columns after padding and borders, while narrow cards adapt', () => {
  const Page = page(); const view = new Page();
  const contentWidth = Page.CARD_WIDTH - 2 * Page.CARD_PADDING - 2; // 1vp border on each side.
  assert.ok(contentWidth >= 2 * Page.EXP_MIN_ITEM + Page.EXP_GAP);
  view.updateExpWidth(contentWidth); assert.equal(view.expTemplate(), '1fr 1fr');
  for(const transient of [0,-1,NaN,Infinity]){
    view.updateExpWidth(transient);assert.equal(view.expGridW,contentWidth);assert.equal(view.expTemplate(),'1fr 1fr');
  }
  view.updateExpWidth(285); assert.equal(view.expTemplate(), '1fr');
  view.updateExpWidth(286); assert.equal(view.expTemplate(), '1fr 1fr');
  view.expGridW = 0; assert.equal(view.expTemplate(), '1fr');
  assert.match(pageSource, /repeat\(auto-fill,\$\{DailyNotePage\.CARD_WIDTH\}vp\)/);
  assert.match(pageSource, /\.padding\(DailyNotePage\.CARD_PADDING\)/);
  assert.match(pageSource, /this\.updateExpWidth\(Number\(newValue\.width\)\)/);
});

test('both native linear progress fills use the reference small corner instead of half-height round ends', () => {
  const Page = page();
  const styles = [...pageSource.matchAll(/\.style\((\{ strokeWidth: (?:48|40), strokeRadius: DailyNotePage\.ROW_RADIUS \})\)/g)];
  assert.equal(styles.length, 2);
  for (const match of styles) {
    const options = Function('DailyNotePage', `return (${match[1]});`)(Page);
    assert.equal(options.strokeRadius, 4);
    assert.ok(options.strokeRadius < options.strokeWidth / 2);
  }
});

test('an explicitly completed archon status fills its row without guessing progress for an ongoing chapter', () => {
  const Page = page(); const view = new Page();
  let note = DailyNote.fromJson({archon_quest_progress:{list:[]}});
  const finished = view.cardRows({ note, archonProgress: 54, archonTotal: 54, archonChapterText: '' })[0];
  assert.equal(finished.main, '全部完成'); assert.equal(finished.progress, finished.max);
  assert.equal(finished.showProgress, true);
  note=DailyNote.fromJson({archon_quest_progress:{list:[
    {status:'Ongoing',chapter_title:'接口返回的当前章节'}]}});
  const ongoing = view.cardRows({ note, archonProgress: 52, archonTotal: 54, archonChapterText: '元数据章节名' })[0];
  assert.equal(ongoing.main, '进行中'); assert.equal(ongoing.sub, '元数据章节名');
  assert.equal(ongoing.progress, 52); assert.equal(ongoing.max, 54); assert.equal(ongoing.showProgress, true);
  const unknown = view.cardRows({ note, archonProgress: -1, archonTotal: 54, archonChapterText: '' })[0];
  assert.equal(unknown.sub, '接口返回的当前章节'); assert.equal(unknown.showProgress, false);
});
