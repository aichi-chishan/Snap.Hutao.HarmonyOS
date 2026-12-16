// Host-only UI checks. Execute the handlers bound by ArkUI; native drawing and focus still need a device.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const file = name => fs.readFileSync(path.join(root, 'ets', name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
const catalogs = new Map();
function strings(locale) {
  if (catalogs.has(locale)) return catalogs.get(locale);
  const dir = path.join(root, 'resources', locale, 'element');
  const entries = new Map();
  for (const entry of fs.readdirSync(dir).filter(x => x.endsWith('.json'))) {
    const contents = JSON.parse(fs.readFileSync(path.join(dir, entry), 'utf8').replace(/^\uFEFF/, ''));
    for (const { name, value } of contents.string || []) entries.set(name, value);
  }
  catalogs.set(locale, entries);
  return entries;
}
const format = locale => (id, ...args) => {
  const value = strings(locale).get(id.split('.').at(-1));
  assert.ok(value, locale + ' missing ' + id);
  let position = 0;
  return value.replace(/%(?:(\d+)\$)?[ds]/g, (_, slot) => {
    const arg = args[slot ? Number(slot) - 1 : position++];
    assert.notEqual(arg, undefined, id);
    return String(arg);
  });
};
function methods(source, names) {
  return names.map(name => {
    const start = source.search(new RegExp('^  (?:private )?(?:async )?' + name + '\\(', 'm'));
    assert.ok(start >= 0, name);
    return source.slice(start, source.indexOf('\n  }', start) + 4);
  }).join('\n');
}
function compile(source, environment = {}) {
  const output = ts.transpileModule(source, { reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
  assert.equal(output.diagnostics.length, 0, output.diagnostics.map(item=>
    ts.flattenDiagnosticMessageText(item.messageText,' ')).join(' | '));
  const exports = {};
  vm.runInNewContext(output.outputText, { exports, ...environment });
  return exports;
}
function bound(source, attribute, owner) {
  const actions = [];
  let i = 0;
  while ((i = source.indexOf('.' + attribute + '(', i)) !== -1) {
    i += attribute.length + 2;
    const scanner = ts.createScanner(ts.ScriptTarget.ES2022, true, ts.LanguageVariant.Standard, source.slice(i));
    let depth = 1;
    while (depth > 0) {
      const kind = scanner.scan();
      assert.notEqual(kind, ts.SyntaxKind.EndOfFileToken);
      if (kind === ts.SyntaxKind.OpenParenToken) depth++;
      if (kind === ts.SyntaxKind.CloseParenToken) depth--;
    }
    // getTokenPos() points at the closing parenthesis. The preceding brace belongs to the handler.
    assert.equal(source[i + scanner.getTokenPos()], ')');
    const expression = source.slice(i, i + scanner.getTokenPos());
    actions.push(compile('export function build(){return '+expression+';}').build.call(owner));
    i += scanner.getTextPos();
  }
  return actions;
}

test('offline guest actions preserve the open sheet across resizes and cannot navigate while hidden', () => {
  const guide = file('components/CharacterOfflineGuide');
  const { Guide } = compile('export class Guide {\n'+methods(guide,['visibilityChanged'])+'\n}');
  const calls = [];
  const panel = Object.assign(new Guide(), { active: true, wide: false, showImport: false,
    onBrowse: () => calls.push('archives'),
    getUIContext: () => ({ getRouter: () => ({ pushUrl: options => calls.push(options.url) }) }) });
  const [browse, choose, login] = bound(guide, 'onClick', panel);
  const [resize] = bound(guide, 'onAreaChange', panel);
  browse(); choose(); browse(); login();
  assert.deepEqual(calls,['archives']);
  for (const [width,wide] of [[320,false],[720,false],[839.9,false],[840,true],[1200,true],[NaN,true],[0,true],[360,false]]) {
    resize({}, { width }); assert.equal(panel.wide,wide); assert.equal(panel.showImport,true);
  }
  resize({}, {width:1200});assert.equal(panel.importWidth,1040,'a wide Windows importer can reach its 840 vp split');
  resize({}, {width:840});assert.equal(panel.importWidth,808,'a narrow side-by-side shell keeps a margin');
  panel.active = false; panel.visibilityChanged(); assert.equal(panel.showImport,false);
  browse(); choose(); login(); assert.deepEqual(calls,['archives']);
  panel.active = true; login(); assert.deepEqual(calls,['archives','pages/LoginPage']);
});

test('a native dialog receipt shows the committed destination once in both languages, never a second save action', async () => {
  for (const [name,action,formatId] of [['GachaLogPage','uigfExport','UIGF'],['BackpackPage','exportFile','UIIF'],
    ['AchievementPage','exportUiaf','UIAF']]) {
    for (const locale of ['zh_Hans','en']) {
      const messages = [], nameOnly = formatId+'_1800000000000.json';
      let writes=0,pickers=0;
      const {Page} = compile('export class Page {\n'+methods(file('pages/'+name),[action])+'\n}', {
        $r:format(locale),UIGF_MAX_BYTES:32*1024*1024,UIAF_MAX_BYTES:32*1024*1024,UIIFService:{MAX_FILE_BYTES:16*1024*1024},
        picker:{DocumentViewPicker:class { constructor(){pickers++;} }},
        JsonDocument:{prepare:async json=>{assert.equal(json,'{}');return {json};}},
        AchievementService:{exportUiaf:async ()=>'{}',isArchiveVersionCurrent:version=>version===4},
        ExchangeDestination:{save:async(kind,doc,current)=>{
          assert.equal(kind,formatId);assert.equal(doc.json,'{}');assert.equal(current(),true);writes++;return nameOnly;
        }},
      });
      const page=Object.assign(new Page(),{pageActive:true,attached:true,attachment:2,currentArchiveId:7,appliedRestoreVersion:4,
        pageEpoch:2,dataVersion:3,current:epoch=>epoch===2,available:()=>true,currentName:()=>'demo',archiveSnapshot:()=>({id:7}),
        ownsArchive:(epoch,id)=>epoch===2&&id===7,endOperation(){this.busy=false;},toast:m=>messages.push(m),
        vm:{archives:[{id:7}],exportUids:['100000001'],currentId:7,currentArchive:()=>({id:7}),
          prepareExportJson:async()=>'{}',beginExportWrite(){},finishExport(){this.isTransferring=false;},exportArchive:async()=>'{}'}});
      await page[action]();
      assert.equal(writes,1);assert.equal(pickers,0);assert.equal(messages.length,1);
      assert.ok(messages[0].includes(nameOnly));assert.ok(!messages[0].includes('100000001'));
    }
  }
});

test('all six Resin categories retain quantity, cost and meaning in both UI languages', () => {
  const resin=file('components/CultivationResinPanel');
  const kinds={WEALTH:0,REVELATION:1,TALENT:2,WEAPON:3,NORMAL_BOSS:4,WEEKLY_BOSS:5};
  for (const locale of ['zh_Hans','en']) {
    const {Panel}=compile('export class Panel {\n'+methods(resin,['category','demand'])+'\n}',
      {ResinCategoryKind:kinds,$r:format(locale)});
    const page = new Panel(), titles=new Set();
    for (const kind of Object.values(kinds)) {
      const label=page.category(kind),value=page.demand({kind,demand:'123,456'});
      assert.ok(value.includes('123,456'));titles.add(label);
      if(locale==='en')assert.doesNotMatch(label+value,/[\u4e00-\u9fff]/);
    }
    assert.equal(titles.size,6);
    assert.ok(format(locale)('app.string.cultivate_resin_runs',3,20).includes('20'));
    assert.ok(format(locale)('app.string.cultivate_repair_delta',28,112000).includes('112000'));
  }
});

test('the native panels share paired theme colors, localized text and material-aware scroll boundaries',()=>{
  const names=['CharacterOfflineGuide','CharacterArchivePanel','CultivationRepairPanel','CultivationResinPanel',
    'UigfArchiveList','DownloadLibraryPanel','LibraryDownloadControls','WishImportProgress','HomeAchievementCard'];
  const colors=theme=>new Set(JSON.parse(fs.readFileSync(path.join(root,'resources',theme,'element/color.json'),'utf8'))
    .color.map(item=>item.name));
  const base=colors('base'),dark=colors('dark');
  for(const name of names){
    const source = file('components/'+name);
    assert.doesNotMatch(source,/\.(?:backgroundColor|fontColor|color)\(['"]#/);
    for(const [,key] of source.matchAll(/\$r\('app.color.([a-z0-9_]+)'/g))assert.ok(base.has(key)&&dark.has(key),name+' '+key);
    for(const [,key] of source.matchAll(/\$r\('app.string.([a-z0-9_]+)'/g)){
      for (const locale of ['zh_Hans','en']) assert.ok(strings(locale).get(key),name+' '+locale+' '+key);
    }
    if (/\b(?:List|Scroll)\(/.test(source))assert.match(source,/\.fadingEdge\(true, UiSurface\.scrollEdge\(/,name);
  }
});
