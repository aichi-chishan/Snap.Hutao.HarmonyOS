const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const { resources } = require('./helpers/daily-note-labels.cjs');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const plain = value => JSON.parse(JSON.stringify(value));

function harness() {
  const state = { items: [], events: [], avatars: [], weapons: [], normalized: 0 };
  const modules = new Map();
  function load(name) {
    if (modules.has(name)) return modules.get(name);
    if (name === 'service/WikiMetaService') return { WikiMetaService: {
      getGachaEvents: async () => state.events, getAvatars: async () => state.avatars,
      getWeapons: async () => state.weapons,
    } };
    if (name === 'data/repo/GachaRepo') return { GachaRepo: {
      getAllArchives: async () => [{ id: 1, uid: '100000001' }], getItemsByArchive: async () => state.items,
    } };
    if (name === 'service/GameDataService') return { GameDataService: { getInstance: () => ({ remoteVersion: () => '' }) } };
    if (name === 'service/LocalizedGameDataService') return { LocalizedGameDataService: { names: async () => new Map() } };
    if (name === 'common/Logger') return { Logger: { info() {} } };
    if (name === 'service/UigfService') return { UigfService: {
      timezoneOfUid: () => 8,
      normalizeTime: time => {
        state.normalized++;
        return new Date(time.replace(' ', 'T') + '+08:00').toISOString().slice(0, 19).replace('T', ' ');
      },
    } };
    const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
    const result = ts.transpileModule(source, { reportDiagnostics: true,
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
    assert.equal(result.diagnostics.length, 0, name);
    const module = { exports: {} };
    vm.runInNewContext(result.outputText, { module, exports: module.exports, setTimeout, $r: id => ({ id }), require: id =>
      load(path.posix.normalize(path.posix.join(path.posix.dirname(name), id))) });
    modules.set(name, module.exports);
    return module.exports;
  }
  return { state, counter: load('service/GachaCollectionService').GachaCollectionService,
    stats: load('service/GachaStatisticsService').GachaStatisticsService,
    load,
    history: load('service/GachaHistoryService').GachaHistoryService.getInstance() };
}
const avatar = (id, name, quality) => ({ id, name, quality, icon: 'a' + id });
const weapon = (id, name, rankLevel) => ({ id, name, rankLevel, icon: 'w' + id });
const item = (itemId, name, rankType, gachaType, count = 1) =>
  ({ itemId, name, rankType, gachaType, count, itemType: itemId >= 10000000 ? '角色' : '武器', time: '2026-09-01 12:00:00' });

test('all pools contribute exactly once, including three-star weapons; UGC is a separate collection', () => {
  const h = harness();
  const rows = [item(10000002, '甲', 5, 301), item(10000003, '乙', 4, 400), item(10000003, '乙', 4, 200),
    item(11301, '剑', 3, 301), item(11301, '剑', 3, 302, 99), item(11401, '弓', 4, 100),
    item(250013, '颂愿物品', 2, 20011)];
  const before = JSON.stringify(rows);
  const result = h.counter.count(rows, [avatar(10000002, '甲', 5), avatar(10000003, '乙', 4)],
    [weapon(11301, '剑', 3), weapon(11401, '弓', 4)], [], false);
  assert.deepEqual(plain(result.avatars.map(x => [x.name, x.count])), [['甲', 1], ['乙', 2]]);
  assert.deepEqual(plain(result.weapons.map(x => [x.name, x.count])), [['弓', 1], ['剑', 2]]);
  assert.equal(JSON.stringify(rows), before);
});

test('unobtained catalog follows Windows rarity and standard/event weapon sets, ordered by count', () => {
  const h = harness();
  const avatars = [avatar(10000002, '甲', 5), avatar(10000003, '乙', 5), avatar(10000004, '丙', 4), avatar(10000005, '联动', 105)];
  const weapons = [weapon(11301, '三星祈愿', 3), weapon(11399, '三星宝箱', 3), weapon(11401, '四星常驻', 4),
    weapon(11499, '四星限定', 4), weapon(11498, '四星锻造', 4), weapon(11599, '五星', 5)];
  const events = [{ type: 302, upPurple: [11499] }, { type: 301, upPurple: [11498] }];
  const result = h.counter.count([item(10000003, '乙', 5, 301), item(10000003, '乙', 5, 400)], avatars, weapons, events, true);
  assert.deepEqual(plain(result.avatars.map(x => [x.itemId, x.count])), [[10000003, 2], [10000002, 0], [10000004, 0]]);
  assert.deepEqual(plain(result.weapons.map(x => x.itemId)), [11599, 11401, 11499, 11301]);
  assert.equal(h.counter.count([], avatars, weapons, events, false).avatars.length, 0);
  assert.equal(avatars[0].count, undefined);
});

test('known item identity unifies old name-only records while unknown IDs stay distinct', () => {
  const h = harness();
  const old = item(0, '甲', 5, 301); old.itemType = '角色';
  const result = h.counter.count([old, item(10000002, '甲', 5, 400), item(11991, '同名', 4, 302), item(11992, '同名', 4, 302)],
    [avatar(10000002, '甲', 5)], [], [], false);
  assert.equal(result.avatars[0].count, 2);
  assert.equal(result.weapons.length, 2);
  const unknown = h.counter.count([item(19999,'长剑',4,302)], [], [weapon(11301,'长剑',3)], [], false);
  assert.deepEqual(plain(unknown.weapons.map(row=>[row.itemId,row.rankType])), [[19999,4]]);
});

test('name-only records still match featured items after a language change', async () => {
  const h = harness();
  h.state.avatars = [{ ...avatar(10000002, 'Featured', 5), canonicalName: '活动角色' }];
  h.state.weapons = [{ ...weapon(11599, 'Blade', 5), canonicalName: '长剑' }];
  const oldAvatar = item(0, '活动角色', 5, 301);
  oldAvatar.itemType = '角色';
  h.state.items = [oldAvatar, item(10000002, 'Featured', 5, 301), item(0, '长剑', 5, 302)];
  const result = h.counter.count(h.state.items, h.state.avatars, h.state.weapons, [], false);
  assert.deepEqual(plain(result.avatars.map(entry => [entry.itemId, entry.name, entry.count])), [[10000002, 'Featured', 2]]);
  assert.deepEqual(plain(result.weapons.map(entry => [entry.itemId, entry.name, entry.count])), [[11599, 'Blade', 1]]);
  const from = Date.parse('2026-09-01T00:00:00+08:00');
  const to = Date.parse('2026-09-02T00:00:00+08:00');
  h.state.events = [{ type: 301, from, to, upOrange: [10000002], upPurple: [] },
    { type: 302, from, to, upOrange: [11599], upPurple: [] }];
  const history = await h.history.buildHistory(1);
  assert.deepEqual(plain(history.map(entry => [entry.orangeUps[0].name, entry.orangeUps[0].count])), [['Featured', 2], ['Blade', 1]]);
});

test('missing periods are distinct from no selected archive or a verified empty archive',async()=>{
  const h=harness();h.state.events=[];
  assert.equal((await h.history.buildHistory(0)).length,0);
  assert.equal((await h.history.buildHistory(1,false,{archiveId:1,allItems:[]})).length,0);
  await assert.rejects(h.history.buildHistory(1,true),/期次资料/);
  await assert.rejects(h.history.buildHistory(1,false,{archiveId:1,allItems:[item(1,'entry',5,301)]}),/期次资料/);
});

test('empty history switch preserves separate 301/400 periods and Windows ordering', async () => {
  const h = harness();
  const from = Date.parse('2026-09-01T00:00:00+08:00');
  const to = Date.parse('2026-09-10T23:59:59+08:00');
  h.state.events = [302, 400, 301].map(type => ({ type, from, to, name: String(type), version: '6.0',
    banner: '', upOrange: [10000002], upPurple: [] }));
  h.state.avatars = [avatar(10000002, '甲', 5)];
  assert.equal((await h.history.buildHistory(1)).length, 0);
  assert.deepEqual(plain((await h.history.buildHistory(1, true)).map(x => x.type)), [301, 400, 302]);
  h.state.items = [item(10000002, '甲', 5, 400)];
  const nonempty = await h.history.buildHistory(1);
  assert.deepEqual(plain(nonempty.map(x => [x.type, x.totalCount, x.orangeUps[0].count])), [[400, 1, 1]]);
  assert.deepEqual(plain((await h.history.buildHistory(1, true)).map(x => x.totalCount)), [0, 1, 0]);
});

test('single pulls identify banner 400 in both languages while 301 and 400 still share pity', () => {
  const h = harness();
  const { GachaType } = h.load('model/GachaType');
  const labels = h.load('common/GachaPoolLabel');
  const source = fs.readFileSync(path.join(root, 'pages/GachaLogPage.ets'), 'utf8').replaceAll('\r\n', '\n');
  const methods = ['  private poolLabelText(', '  showItemDetail('].map(start => {
    const index = source.indexOf(start);
    assert.ok(index > 0);
    return source.slice(index, source.indexOf('\n  }', index) + 4);
  }).join('\n');
  const code = ts.transpileModule('class Detail {\n' + methods + '\n} output.Detail = Detail;', {
    reportDiagnostics: true, compilerOptions: { target: ts.ScriptTarget.ES2022 }
  });
  assert.equal(code.diagnostics.length, 0);
  const pulls = [item(11301, '剑', 3, 301), item(10000046, '胡桃', 5, 400)];
  const before = JSON.stringify(pulls);
  for (const [locale, second] of [['zh_Hans', '角色活动祈愿-2'], ['en', 'Character Event Wish-2']]) {
    const output = {}, messages = [], text = resources(locale);
    vm.runInNewContext(code.outputText, { ...labels, GachaType, output, $r: (id, ...args) => ({ id, args }),
      UiSurface: { dialogMaterial() {} } });
    const view = new output.Detail();
    view.displayItemName = (_id, name) => name;
    view.itemTypeLabel = row => row.itemType;
    view.getUIContext = () => ({
      getHostContext: () => ({ resourceManager: { getStringSync: text } }),
      getPromptAction: () => ({ showDialog: async options => messages.push(options.message.args[2]) })
    });
    for (const pull of pulls) view.showItemDetail({ ...pull, rankStars: () => '★'.repeat(pull.rankType) });
    assert.deepEqual(messages, [text('app.string.ui_gacha_pool_avatar_event'), second]);
    assert.equal(labels.gachaPoolLabel(400).id, labels.gachaPoolLabel(301).id);
  }
  const records = pulls.filter(pull => GachaType.queryTypeOf(pull.gachaType) === 301);
  const pool = h.stats.buildPool(records, 301, [], 8);
  assert.equal(pool.totalCount, 2);
  assert.equal(pool.fiveDetails[0].lastPull, 2);
  assert.equal(JSON.stringify(pulls), before);
});

test('overlapping and nested periods count a pull once, including shared endpoints and raw 400', async () => {
  const h = harness();
  const base = Date.parse('2026-04-25T18:00:00+08:00');
  const event = (type, name, start, end, up) => ({type, name, from:base + start * 1000,
    to:base + end * 1000, upOrange:[up], upPurple:[]});
  h.state.events = [
    event(301,'later',10,20,10000003),event(301,'nested',2,3,10000003),
    event(301,'first',0,10,10000002),event(400,'parallel',0,20,10000003),
    event(301,'future',30,40,10000002),
  ];
  const at = (second, type=301) => ({...item(10000002,'甲',5,type),
    time:'2026-04-25 18:00:'+String(second).padStart(2,'0')});
  h.state.items=[at(10),at(3),at(0),at(20),at(25),at(10,400),{...at(0),time:'broken'}];
  const before=JSON.stringify(h.state.events);
  const history=await h.history.buildHistory(1);
  assert.deepEqual(plain(history.map(row=>[row.name,row.totalCount,row.orangeUps[0].count])),
    [['later',1,0],['first',3,3],['parallel',1,0]]);
  assert.equal(h.state.normalized,7,'one time conversion per matching pool record');
  const pool=h.stats.buildPool(h.state.items,301,h.state.events,8);
  assert.equal(pool.totalCount,7,'unmatched records remain visible in the archive');
  assert.equal(pool.fiveDetails.filter(row=>row.upKnown).length,5);
  assert.equal(pool.fiveDetails.filter(row=>row.isUp).length,3);
  assert.equal(JSON.stringify(h.state.events),before);
});

test('bundled period lookup scales with wishes and preserves distinct event identities', async () => {
  const h = harness();
  const raw = JSON.parse(fs.readFileSync(path.resolve(root,'../resources/rawfile/metadata/GachaEvent.json'),'utf8'));
  h.state.events=raw.map(e=>({type:e.Type, name:e.Name, from:Date.parse(e.From), to:Date.parse(e.To),
    upOrange:e.UpOrangeList??[], upPurple:e.UpPurpleList??[]}));
  h.state.items=Array.from({length:1200},(_,i)=>({...item(11301,'剑',3,[301,400,302][i%3]),time:'2026-04-26 12:00:00'}));
  const rows=await h.history.buildHistory(1);
  assert.equal(h.state.normalized,1200);
  assert.equal(rows.reduce((sum,row)=>sum+row.totalCount,0),1200);
  for (const type of [301,400,302]) {
    assert.equal(rows.filter(row=>row.type===type).length,1);
    assert.equal(rows.find(row=>row.type===type).totalCount,400);
  }
});

test('period details count each rarity, off-banner items and unresolved names without changing UP totals', async () => {
  const h = harness();
  h.state.avatars = [avatar(10000002, 'Featured', 5), avatar(10000003, 'Standard', 5)];
  h.state.weapons = [weapon(11401, 'Sword', 4), weapon(11301, 'Bow', 3)];
  h.state.events = [{ type: 301, from: Date.parse('2026-09-01T00:00:00+08:00'),
    to: Date.parse('2026-09-01T23:59:59+08:00'), upOrange: [10000002], upPurple: [11401] }];
  h.state.items = [item(10000003,'other',5,301), item(10000003,'other',5,301), item(11401,'sword',4,301),
    item(11301,'bow',3,301,99), item(0,'legacy',3,301), item(11301,'bow',3,400)];
  const [result] = await h.history.buildHistory(1);
  assert.equal(result.totalCount,5);
  assert.equal(result.orangeUps[0].count,0);
  assert.equal(result.purpleUps[0].count,1);
  assert.deepEqual(plain(result.obtained.map(row=>[row.rankType,row.name,row.count])),
    [[5,'Standard',2],[4,'Sword',1],[3,'Bow',1],[3,'legacy',1]]);
  const [compact] = await h.history.buildFromItems(h.state.items,h.state.events,8);
  assert.equal(compact.obtained.length,0,'account insights do not need the full detail list');
  assert.equal(compact.purpleUps[0].count,1);
});

function periodBrowser(h, periods) {
  const requests=[];
  function component(name, end) {
    const source=fs.readFileSync(path.join(root,'components',name+'.ets'),'utf8');
    const methods=source.slice(0,source.indexOf(end)).replace('@Component','')
      .replace('export struct '+name,'export class '+name)+'}';
    const compiled=ts.transpileModule(methods,{reportDiagnostics:true,compilerOptions:{
      module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,experimentalDecorators:true,
    }});
    assert.equal(compiled.diagnostics.length,0);
    const exports={};
    vm.runInNewContext(compiled.outputText,{exports,State(){},Prop(){},Link(){},StorageProp:()=>()=>{},Watch:()=>()=>{},
      require(id) {
        if(id==='@kit.CoreFileKit')return {fileUri:{getUriFromPath:p=>'file://test'+encodeURI(p)}};
        if(id.endsWith('/CachedImageService'))return {CachedImageService:{fetchToCache(url,wanted,cacheOnly,repair){
          const pending=Promise.withResolvers();requests.push({url,wanted,cacheOnly,repair,...pending});return pending.promise;
        }}};
        return h.load(path.posix.normalize('components/'+id));
      }});
    return new exports[name]();
  }
  const browser=Object.assign(component('GachaPeriodBrowser','  @Builder'),{periods,selectedKey:''});
  return {browser,requests,banner:component('WishBannerImage','  build()')};
}

test('history rail loads only the visible selected banner and guards selection, locale and detach boundaries', async () => {
  const h=harness();
  const periods=Array.from({length:304},(_,index)=>({type:index%2?400:301,from:Date.parse('2026-09-01T16:00:00Z')+index,
    to:Date.parse('2026-09-08T16:00:00Z'),banner:'https://example.com/'+index,obtained:[{rankType:4,count:2}]}));
  const {browser,requests,banner}=periodBrowser(h,periods);
  browser.aboutToAppear();
  assert.equal(browser.source.totalCount(),304);assert.equal(browser.rankTotal(4),2);
  assert.equal(browser.constructor.dates(periods[0]),'2026-09-02 – 2026-09-09');
  banner.url=browser.current.banner;banner.aboutToAppear();assert.equal(requests.length,0);
  banner.updateVisibleArea(0.2);banner.updateVisibleArea(1);assert.equal(requests.length,1);assert.equal(requests[0].url,periods[0].banner);
  browser.show(periods[1],true);banner.url=browser.current.banner;banner.sourceChanged();
  assert.equal(requests[0].wanted(),false);assert.equal(requests[1].wanted(),true);
  requests[1].resolve('/new file.png');requests[0].resolve('/old.png');await new Promise(resolve=>setImmediate(resolve));
  assert.equal(banner.frames[0].source,'file://test/new%20file.png');
  assert.equal(browser.firstVisible(),1);
  browser.loadBanner=false;browser.periods=[{...periods[1],name:'Translated'}];browser.syncPeriods();
  assert.equal(browser.current.name,'Translated');assert.equal(browser.cacheOnly,true);assert.equal(requests.length,2);
  browser.show(periods[2],true);banner.url=browser.current.banner;banner.sourceChanged();
  browser.aboutToDisappear();banner.aboutToDisappear();
  assert.equal(requests[2].wanted(),false);requests[2].resolve('/late.png');await new Promise(resolve=>setImmediate(resolve));
  assert.equal(banner.frames.length,0);
});

test('offscreen rows release demand, stale errors cannot replace new frames, and a bad image retries just once',async()=>{
  const {banner,requests}=periodBrowser(harness(),[]);
  const flush=()=>new Promise(resolve=>setImmediate(resolve));
  banner.url='https://example.test/a.jpg';banner.aboutToAppear();banner.updateVisibleArea(1);banner.updateVisibleArea(0);
  assert.equal(requests[0].wanted(),false);requests[0].resolve('/a.jpg');await flush();assert.equal(banner.frames.length,0);
  banner.updateVisibleArea(1);requests[1].resolve('/a.jpg');await flush();
  const old=banner.frames[0];banner.decodeFailed(old);banner.decodeFailed(old);
  assert.equal(requests.length,3);assert.equal(requests[2].repair,true);
  requests[2].resolve('/a.jpg');await flush();banner.decodeFailed(old);assert.equal(banner.frames.length,1);
  banner.decodeFailed(banner.frames[0]);assert.equal(banner.failed,true);assert.equal(requests.length,3);
  banner.cacheOnly=true;banner.url='https://example.test/b.jpg';banner.sourceChanged();
  assert.equal(requests[3].cacheOnly,true);banner.cacheCleared();assert.equal(requests[3].wanted(),false);
  requests[3].resolve('/b.jpg');await flush();assert.equal(banner.frames.length,0);assert.equal(banner.failed,true);
  banner.aboutToDisappear();
});

test('period rail shows separately ranked featured items, preserves zeroes and uses stable metadata tie order', async()=>{
  const h=harness();
  const ids=Array.from({length:14},(_,i)=>10000001+i);
  h.state.avatars=ids.map((id,i)=>({...avatar(id,'item-'+i,i<7?5:4),canonicalName:'角色'+i}));
  const event={type:500,from:Date.parse('2026-09-01T00:00:00+08:00'),to:Date.parse('2026-09-09T00:00:00+08:00'),
    name:'Chronicled',version:'6.8',upOrange:ids.slice(0,7),upPurple:ids.slice(7)};
  const pulls=[...Array(3).fill(item(ids[3],'translated',5,500)),item(ids[5],'alt',5,500),
    item(0,'角色2',5,500),item(ids[12],'featured',4,500),item(ids[12],'featured',4,500),item(ids[10],'other',4,500)];
  const [period]=await h.history.buildFromItems(pulls,[event],8,true,true);
  assert.deepEqual(plain(period.orangeUps.map(v=>v.count)),[3,1,1,0,0,0,0]);
  assert.deepEqual(plain(period.orangeUps.map(v=>v.itemId)),[ids[3],ids[2],ids[5],ids[0],ids[1],ids[4],ids[6]]);
  assert.deepEqual(plain(period.purpleUps.map(v=>v.count)),[2,1,0,0,0,0,0]);
  assert.ok(period.orangeUps.every(v=>v.rank===5));assert.ok(period.purpleUps.every(v=>v.rank===4));
  assert.deepEqual(event.upOrange,ids.slice(0,7));assert.equal(period.totalCount,8);
  let scans=0;
  const rows=period.obtained;
  Object.defineProperty(period,'obtained',{get(){scans++;return rows;}});
  const {browser}=periodBrowser(h,[period]);browser.aboutToAppear();const old=browser.chooseAt(period,browser.dataVersion);
  assert.equal(browser.breakdown.featured.length,14);
  for(const [wide,slots] of [[false,6],[true,7]]){
    browser.wide=wide;
    const shown=browser.visibleUps(period);
    assert.equal(shown.length,slots-1);assert.equal(shown.length+browser.hiddenUps(period),14);
    assert.ok(shown.some(i=>i.itemId===ids[3])&&shown.some(i=>i.itemId===ids[12]));
  }
  for(let i=0;i<500;i++){
    assert.equal(browser.rankTotal(5),5);assert.equal(browser.rankTotal(4),3);assert.equal(browser.rankTotal(3),0);
    assert.equal(browser.rankItems(5).length,3);
  }
  assert.equal(scans,1);
  const newer={...event,orangeUps:[],purpleUps:[],obtained:[{rankType:3,count:42}]};
  browser.periods=[newer];browser.syncPeriods();old();
  assert.equal(browser.current,newer);assert.equal(browser.rankTotal(3),42);assert.equal(browser.breakdown.featured.length,0);
  browser.aboutToDisappear();old();assert.equal(browser.source.totalCount(),0);assert.equal(browser.current,undefined);
});

test('obtained items share collection badges by identity; missing and ambiguous catalog data remain unbadged', async () => {
  const h = harness();
  const event = { type: 500, name: 'Chronicled', from: 1, to: 2, upOrange: [10000046, 11501], upPurple: [] };
  h.state.avatars = [
    { ...avatar(10000046, 'Hu Tao', 5), vision: '火', canonicalName: '胡桃' },
    { ...avatar(10000022, 'Other', 5), vision: '无' }
  ];
  h.state.weapons = [
    { ...weapon(11501, 'Aquila Favonia', 5), weaponType: 1 },
    { ...weapon(11301, 'Unknown kind', 3), weaponType: 777 }
  ];
  const pulls = [item(10000046, '胡桃', 5, 500), item(11501, '风鹰剑', 5, 500),
    item(11999, 'Aquila Favonia', 5, 500), item(10000022, 'Other', 5, 500),
    item(11301, 'Unknown kind', 3, 500), item(10000046, 'Hu Tao', 5, 500)];
  const before = JSON.stringify(pulls);
  const project = obtained => h.history.buildFromItems(pulls, [event], 8, false, obtained, { find: () => event });
  const [period] = await project(true);
  const collection = h.counter.count(pulls, h.state.avatars, h.state.weapons, [event], false);
  const badges = rows => plain(rows.map(row => [row.itemId, row.count, row.elementId, row.weaponType])
    .sort((a, b) => a[0] - b[0]));
  assert.deepEqual(badges(period.obtained), [
    [11301, 1, 0, 0], [11501, 1, 0, 1], [11999, 1, 0, 0], [10000022, 1, 0, 0], [10000046, 2, 1, 0]
  ]);
  assert.deepEqual(badges(period.obtained), badges(collection.avatars.concat(collection.weapons)));
  assert.equal(period.totalCount, pulls.length);
  const { browser } = periodBrowser(h, [period]);
  browser.aboutToAppear();
  assert.equal(browser.rankItems(5)[0].name, 'Hu Tao');
  h.state.avatars[0] = { ...h.state.avatars[0], name: '胡桃' };
  h.state.weapons[0] = { ...h.state.weapons[0], name: '风鹰剑' };
  browser.periods = await project(true);
  browser.syncPeriods();
  assert.equal(browser.rankItems(5)[0].name, '胡桃');
  assert.equal(browser.rankItems(5)[0].elementId, 1);
  assert.equal(browser.rankItems(5)[1].name, '风鹰剑');
  assert.equal(browser.rankItems(5)[1].weaponType, 1);
  assert.equal(JSON.stringify(pulls), before);
  const component = fs.readFileSync(path.join(root, 'components/GachaPeriodBrowser.ets'), 'utf8');
  const group = component.slice(component.indexOf('  obtainedGroup('), component.indexOf('  details()'));
  assert.match(group, /WikiMetaService\.elementIconById\(item\.elementId\)[\s\S]*?previewOnly: true, passive: true/);
  assert.match(group, /WikiLabel\.display\([\s\S]*?elementNameById\(item\.elementId\)[\s\S]*?weaponTypeName\(item\.weaponType\)/);
  assert.match(group, /accessibilityText\(item\.name\)[\s\S]*?wish_collection_obtained[\s\S]*?accessibilityGroup\(true\)/);
  assert.match(group, /\$\{item\.elementId\}:\$\{item\.weaponType\}/);
  assert.doesNotMatch(group, /getAvatars|getWeapons|\.find\(|\.filter\(/);
});

test('large period history processes each pull once, yields to replacement and does not retain the source rows',async()=>{
  const h=harness();const count=32768;
  const event={type:301,from:1,to:2,name:'long',version:'1.0',upOrange:[10000002],upPurple:[]};
  const pull=item(10000002,'record',5,301),entries=Array(count).fill(pull);
  let reads=0,checks=0,visions=0;
  h.state.avatars=[{...avatar(10000002,'name',5),get vision(){visions++;return '冰';}}];
  const schedule={find(){reads++;return event;}};
  const [compact]=await h.history.buildFromItems([pull],[event],8,false,false,schedule);
  assert.equal(compact.obtained.length,0);assert.equal(visions,0);
  reads=0;
  const [row]=await h.history.buildFromItems(entries,[event],8,false,true,schedule,()=>{checks++;return true;});
  assert.equal(reads,count);assert.ok(checks>=16);assert.equal(row.obtained.length,1);
  assert.equal(visions,1);assert.equal(row.obtained[0].elementId,5);
  assert.equal(row.orangeUps[0].count,count);assert.equal(row.totalCount,count);
  assert.notEqual(row.obtained[0],pull);
  console.log('HOST_WISH_PERIOD',JSON.stringify({pulls:count,lookups:reads,distinct:row.obtained.length,checks}));
  reads=0;
  const stale=await h.history.buildFromItems(entries,[event],8,false,true,schedule,()=>reads<2048);
  assert.equal(reads,2048);assert.equal(stale.length,0);
  const twins=[{...avatar(10000002,'same',5),vision:'冰'},{...avatar(10000003,'same',5),vision:'火'}];h.state.avatars=twins;
  const banner={...event,upOrange:twins.map(v=>v.id)};
  const [ambiguous]=await h.history.buildFromItems([item(0,'same',5,301)], [banner],8,false,true,{find(){return banner;}});
  assert.equal(ambiguous.totalCount,1);assert.ok(ambiguous.orangeUps.every(v=>v.count===0));
  assert.equal(ambiguous.obtained[0].elementId,0);
});

test('collection rank boundaries are scanned once, lazy rows materialize just their own visible cells',()=>{
  const {load}=harness();
  const {GachaCollectionRows}=load('components/GachaCollectionRows');
  const rows=new GachaCollectionRows('weapons');
  let rankReads=0,cellReads=0,notices=0;
  const source=Array.from({length:4096},(_,index)=>({
    itemId:index+1,count:4096-index,get rankType(){rankReads++;return index<1401?5:index<3449?4:3;},
  }));
  const wrap=entries=>new Proxy(entries,{get(target,property,receiver){
    if(typeof property==='string'&&/^\d+$/.test(property))cellReads++;
    return Reflect.get(target,property,receiver);
  }});
  rows.registerDataChangeListener({onDataReloaded(){notices++;}});
  const archive=wrap(source);rows.update(archive,0);assert.equal(rankReads,source.length);
  assert.equal(cellReads,source.length);assert.equal(notices,1);
  cellReads=0;
  rows.update(archive,0);
  rows.resize(320);rows.resize(332);rows.resize(0);rows.resize(Infinity);
  assert.equal(notices,1);
  const before=rows.getData(0);
  assert.equal(before.count,1401);assert.equal(before.columns,4);
  const requested=[0,1,2].flatMap(index=>rows.getData(index).visibleItems());
  assert.equal(requested.length,12);assert.equal(cellReads,12);
  const issued=cellReads;
  rows.resize(840);rows.resize(841);rows.resize(1200);rows.resize(246);
  assert.equal(notices,4);assert.equal(rows.getData(0).columns,3);
  assert.equal(rankReads,4096);assert.equal(cellReads,issued);
  assert.notEqual(before.key,rows.getData(0).key);
  const first=rows.getItems().filter(row=>row.first);
  assert.deepEqual(plain(first.map(row=>[row.rank,row.count])),[[5,1401],[4,2048],[3,647]]);
  assert.equal(rows.getItems().filter(row=>row.last).length,3);
  assert.equal(new Set(rows.getItems().map(row=>row.key)).size,rows.totalCount());
  const all=rows.getItems().flatMap(row=>row.visibleItems());
  assert.equal(all.length,source.length);assert.ok(all.every((value,index)=>source[index]===value));
  const initialKey=rows.getData(0).key;
  rows.update(archive,1);
  assert.equal(rankReads,source.length);assert.notEqual(rows.getData(0).key,initialKey);
  console.log('HOST_WISH_COLLECTION',JSON.stringify({items:source.length,rankReads,requestedRows:3,cellReads:issued,
    resizeRankReads:rankReads-source.length}));
  rows.update([],2);
  assert.equal(rows.totalCount(),1);
  assert.equal(rows.getData(0).count,0);assert.equal(rows.getData(0).visibleItems().length,0);
  rows.update([{itemId:999,rankType:5}],3);
  assert.equal(rows.getData(0).visibleItems()[0].itemId,999);
  const page=fs.readFileSync(path.join(root,'pages/GachaLogPage.ets'),'utf8');
  assert.doesNotMatch(page,/countsForRank\(|countsFor\(isChar|avatarSection\(/);
  assert.match(page,/LazyForEach\(source, \(row: GachaCollectionRow\)/);
  assert.match(page,/ForEach\(row\.visibleItems\(\)/);
  assert.match(page,/\.cachedCount\(2\)[\s\S]{0,230}source\.resize\(Number\(area\.width\)\)/);
});

test('collection badges come from matched metadata only, including canonical names and unowned items',()=>{
  const {counter}=harness();
  const a={...avatar(10000002,'Ayaka',5),vision:'冰',canonicalName:'神里绫华'};
  const b={...avatar(10000112,'Escoffier',5),vision:'冰'};
  const w={...weapon(11501,'Aquila Favonia',5),weaponType:1};
  const old={...item(0,'神里绫华',5,301),itemType:'角色'};
  const result=counter.count([old,item(11501,'old',5,302),item(11501,'old',5,302),
    item(11999,'Aquila Favonia',4,302)],[a,b],[w],[],true);
  assert.deepEqual(plain(result.avatars.map(x=>[x.count,x.elementId,x.weaponType])),[[1,5,0],[0,5,0]]);
  assert.deepEqual(plain(result.weapons.map(x=>[x.count,x.elementId,x.weaponType,x.icon])),
    [[2,0,1,w.icon],[1,0,0,'']]);
  const twins=counter.count([old],[a,{...b,canonicalName:a.canonicalName}],[],[],false);
  assert.deepEqual(plain(twins.avatars.map(x=>[x.itemId,x.count,x.elementId,x.icon])),[[0,1,0,'']]);
  const weapons=JSON.parse(fs.readFileSync(path.join(root,'../resources/rawfile/metadata/weapon_meta.json'),'utf8'));
  const avatars=JSON.parse(fs.readFileSync(path.join(root,'../resources/rawfile/metadata/avatar_meta.json'),'utf8'));
  const all=counter.count([],avatars,weapons,[],true);
  assert.ok(all.avatars.length>80 && all.weapons.length>80);
  assert.ok(all.avatars.every(x=>x.count===0&&[1,2,3,4,5,7,8].includes(x.elementId)));
  assert.ok(all.weapons.every(x=>x.count===0&&[1,10,11,12,13].includes(x.weaponType)));
  const page=fs.readFileSync(path.join(root,'pages/GachaLogPage.ets'),'utf8');
  const cell=page.slice(page.indexOf('  private collectionTile('),page.indexOf('  private collectionRow('));
  assert.match(cell,/\.opacity\(entry\.count === 0 \? 0\.4 : 1\)/);
  assert.match(cell,/Text\('×' \+ entry.count\)/);
  assert.match(cell,/app\.string\.wish_collection_missing/);
  assert.match(cell,/WikiMetaService\.elementIconById\(entry\.elementId\)/);
  assert.match(cell,/WikiMetaService\.weaponTypeName\(entry\.weaponType\)/);
  assert.doesNotMatch(cell,/entry\.count !== 1|iconOfEntry|getAvatars|getWeapons/);
});

test('unresolved item grouping does not depend on which rarity, type or alias appears first', async()=>{
  const h=harness(), index=h.load('service/GachaItemIdentityService').GachaItemIdentityService;
  const raw=[{...item(19999,'',3,302),itemType:' Weapon '},{...item(19999,'Rare',4,302),itemType:'武器'},
    {...item(19999,'Hero',4,301),itemType:'Character'},{...item(19999,'Common',3,302),itemType:'Waffe'}];
  const expected=JSON.stringify(raw);
  for(const order of [raw,raw.slice().reverse()]){
    const result=h.counter.count(order,[],[],[],false);
    assert.deepEqual(plain(result.weapons.map(v=>[v.rankType,v.count,v.name])),[[4,1,'Rare'],[3,2,'Common']]);
    assert.deepEqual(plain(result.avatars.map(v=>[v.rankType,v.count,v.name])),[[4,1,'Hero']]);
  }
  assert.equal(index.displayType({...raw[0],itemType:'Avatar'}),'角色');
  assert.equal(index.displayType({...raw[0],itemId:99999001,itemType:'weapon'}),'武器');
  assert.equal(JSON.stringify(raw),expected);
  const known=h.counter.count([{...raw[1],itemId:10000002}], [avatar(10000002,'match',5)],[],[],true);
  assert.deepEqual(plain(known.avatars.map(v=>[v.count,v.name,v.rankType])),[[1,'match',5]]);
  assert.equal(known.weapons.length,0);
  const legacy=h.counter.count([{...raw[0],itemId:0,name:'Old'}],[],[weapon(11501,'Old',5)],[],false);
  assert.equal(legacy.weapons[0].itemId,0,'a different rarity cannot lend its catalog identity via a name only');
});
