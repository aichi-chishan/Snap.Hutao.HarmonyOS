const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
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
    vm.runInNewContext(result.outputText, { module, exports: module.exports, require: id =>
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
