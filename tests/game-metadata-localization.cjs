// Real service -> manifest policy -> resource-manager boundary, using the bundled production files.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const zlib = require('node:zlib');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const ets = path.join(root, 'entry/src/main/ets');
const rawfile = path.join(root, 'entry/src/main/resources/rawfile');
const json = name => JSON.parse(fs.readFileSync(path.join(rawfile, 'metadata', name), 'utf8'));
const compiled = new Map();

function harness(locale = 'en', packed = false) {
  const state = { locale, remote: new Map(), missing: new Set(), reads: [], beforeRead: null, beforeRemote: null, records: new Map() };
  state.frames = new Map(); state.inflated = [];
  const modules = new Map();
  const storage = new Map();
  const boundaries = {
    'service/AppLocaleService': { AppLocaleService: { current: () => state.locale } },
    'common/Logger': { Logger: { info() {}, warn() {} } },
    'common/AppContext': { AppContextProvider: { getResourceManager: () => ({
      async getRawFileList(dir) {
        if(state.frames.size>0)return [...state.frames.keys()];
        if(!packed)return [];
        const prefix=dir==='metadata'?'locale_':'';
        return locales.map(locale=>prefix+locale+'.json.z');
      },
      async getRawFileContent(name) {
      state.reads.push(name);
      if (state.beforeRead) await state.beforeRead(name);
      if (state.missing.has(name)) throw Error('missing fixture');
      if (state.frames.has(name)) return state.frames.get(name);
      if(packed && (name.startsWith('metadata/locale_') || name.startsWith('backpack/materials/'))){
        if(!name.endsWith('.json.z'))throw Error('plain file absent in CI package');
        const data=fs.readFileSync(path.join(rawfile,name.slice(0,-2)));
        const header=Buffer.alloc(4);header.writeUInt32LE(data.length);
        return Uint8Array.from(Buffer.concat([header,zlib.deflateSync(data,{level:1})]));
      }
      return Uint8Array.from(fs.readFileSync(path.join(rawfile, name)));
    } }) } },
    'data/remote/GameDataUpdater': { GameDataUpdater: {
      initializeSnapshot: async () => {}, localVersion: () => '',
      readMetadata: name => state.remote.get(name) || '',
      readLanguageMetadata: async name => {
        const text = state.remote.get(name) || '';
        if (state.beforeRemote) await state.beforeRemote(name);
        return text;
      },
    } },
    'data/repo/AchievementRepo': { AchievementRepo: { getRecords: async () => state.records } },
    'data/network/ApiClient': { ApiClient: {} },
    'data/network/HoyolabClient': { HoyolabClient: {} },
    'data/network/DsSigner': { DsSigner: {} },
    'data/network/RiskVerifier': { RiskVerifier: {} },
    'service/UserService': { UserService: {} },
    'service/ChallengeSession': { ChallengeSession: {} },
    'common/HoyolabEndpoints': { HoyolabEndpoints: {} },
    '@kit.ArkTS': { util: { TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) } } },
    '@kit.BasicServicesKit': { zlib:{ReturnStatus:{OK:0},async createZip(){
      return {async uncompress2(out,source,length){
        assert.equal(length,source.byteLength);
        const {buffer,engine}=zlib.inflateSync(Buffer.from(source),{info:true,maxOutputLength:out.byteLength});
        state.inflated.push(out.byteLength);
        new Uint8Array(out).set(buffer);
        return {status:0,sourceLength:engine.bytesWritten,destLength:buffer.length};
      }};
    }} },
    'data/prefs/PreferencesStore': { PreferencesStore: { getGameDataLastCheckTime: () => 0, setGameDataLastCheckTime: () => {} } },
  };
  function load(name) {
    if (boundaries[name]) return boundaries[name];
    if (modules.has(name)) return modules.get(name).exports;
    const filename = path.join(ets, name + '.ets');
    if (!compiled.has(name)) {
      const result = ts.transpileModule(fs.readFileSync(filename, 'utf8'), { reportDiagnostics: true,
        compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
      assert.equal(result.diagnostics.length, 0, name);
      compiled.set(name, result.outputText);
    }
    const module = { exports: {} }; modules.set(name, module);
    const code = compiled.get(name);
    vm.runInThisContext(`(function(require,module,exports,AppStorage){${code}\n})`, { filename })(specifier => {
      if (boundaries[specifier]) return boundaries[specifier];
      assert.ok(specifier.startsWith('.'), 'unmocked platform boundary: ' + specifier);
      return load(path.posix.normalize(path.posix.join(path.posix.dirname(name), specifier)));
    }, module, module.exports, { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) });
    return module.exports;
  }
  return { state, load, wiki: load('service/WikiMetaService').WikiMetaService,
    localized: load('service/LocalizedGameDataService').LocalizedGameDataService,
    data: load('service/GameDataService').GameDataService };
}

let count = 0;
async function test(name, fn) { await fn(); console.log(`PASS ${++count}: ${name}`); }
const baseAvatar = json('avatar_meta.json').find(row => row.id === 10000046);
const baseWeapon = json('weapon_meta.json').find(row => row.id === 13501);
const baseMonster = json('monster_meta.json').find(row => row.id > 0);
const baseChapters = json('Chapter.json');
const locales = ['zh-Hans', 'zh-Hant', 'de', 'en', 'es', 'fr', 'id', 'it', 'ja', 'ko', 'pt', 'ru', 'th', 'tr', 'vi'];
const specialPlaceholders = {
  nickname: '{NICKNAME}',
  realName: '{REALNAME[ID(1)]}',
  timeZone: '{TIMEZONE}',
  heShe: '{PLAYERAVATAR#SEXPRO[INFO_MALE_PRONOUN_HE|INFO_FEMALE_PRONOUN_SHE]}',
  firstPerson: '{MATEAVATAR#SEXPRO[INFO_MALE_PRONOUN_BOYFIRST|INFO_FEMALE_PRONOUN_GIRLFIRST]}',
  princePrincess: '{MATEAVATAR#SEXPRO[INFO_MALE_PRONOUN_BOYD|INFO_FEMALE_PRONOUN_GIRLD]}',
};

(async () => {
  await test('all 15 languages reach real Wiki and achievement production parsers', async () => {
    const h = harness();
    for (const locale of locales) {
      h.state.locale = locale;
      const pack = json(`locale_${locale}.json`);
      const chapterText = pack.files['Chapter.json'];
      assert.deepEqual(chapterText.map(row => row.Id), baseChapters.map(row => row.Id), locale);
      assert.deepEqual(chapterText.at(-1), { Id: 2015, Number: '', Title: '' }, locale);
      const roster=await h.wiki.getAvatars();
      const profiles=pack.files['avatar_profile.json'];
      const identities=pack.files['avatar_meta.json'].map(item=>item.id).filter(id=>id!==10000005&&id!==10000007);
      assert.deepEqual(profiles.map(item=>item.id),identities,locale+' profile identities');
      const byId=new Map(roster.map(item=>[item.id,item]));
      for(const row of profiles){
        const item=byId.get(row.id);
        assert.ok(item&&row.visionTitle,locale+' profile '+row.id);
        assert.equal(item.visionTitle,row.visionTitle);
        if(row.profileVision)assert.equal(item.visionName,row.profileVision);
        if(row.profileConstellation)assert.equal(item.constellation,row.profileConstellation);
      }
      for(const id of [10000030,10000087,10000125])assert.doesNotMatch(byId.get(id).constellation,/[?？]/,locale);
      for(const id of [10000030,10000052,10000073,10000106,10000125]){
        assert.equal(byId.get(id).visionTitle,byId.get(10000022).visionTitle,locale+' Windows Gnosis priority');
      }
      if(locale==='zh-Hans'){
        assert.deepEqual([10000030,10000087,10000125].map(id=>byId.get(id).constellation),
          ['岩王帝君座','原海巨灵座','御月鸽座']);
        assert.equal(byId.get(10000087).visionTitle,'古龙大权');assert.equal(byId.get(10000116).visionTitle,'月之轮');
        assert.equal(byId.get(10000125).visionTitle,'神之心');assert.equal(byId.get(10000114).visionTitle,'神之眼');
      }
      const avatar = byId.get(baseAvatar.id);
      const expected = pack.files['avatar_meta.json'].find(row => row.id === baseAvatar.id);
      assert.equal(avatar.name, expected.name, locale);
      assert.equal(avatar.canonicalName, baseAvatar.name);
      assert.equal(avatar.icon, baseAvatar.icon);
      assert.equal(avatar.vision, baseAvatar.vision, 'element identity');
      assert.equal(avatar.birth, baseAvatar.birth, 'M/D identity');
      assert.equal(avatar.visionName, expected.vision || baseAvatar.vision);
      assert.deepEqual(avatar.cultivationItems, baseAvatar.cultivationItems);
      assert.equal(avatar.hpBase, baseAvatar.hpBase);
      assert.equal(avatar.skills[0].canonicalName, baseAvatar.skills[0].n);
      assert.equal(avatar.skills[0].n, expected.skills.find(row => row.i === baseAvatar.skills[0].i).n);
      assert.equal(avatar.fetters[0].t, h.wiki.cleanText(expected.fetters[0].t));
      assert.equal(avatar.stories[0].c, h.wiki.cleanText(expected.stories[0].c));
      for (const [name, placeholder] of Object.entries(specialPlaceholders)) {
        const plainText = pack.specialNames[name].replace(/<\/?color[^>]*>/g, '').trim();
        assert.equal(h.wiki.cleanText(placeholder), plainText, `${locale} ${name}`);
      }
      const weapon = (await h.wiki.getWeapons()).find(row => row.id === baseWeapon.id);
      assert.equal(weapon.name, pack.files['weapon_meta.json'].find(row => row.id === baseWeapon.id).name);
      assert.equal(weapon.canonicalName, baseWeapon.name);
      assert.deepEqual(weapon.growCurves.map(row => [row.i, row.t, row.v]), baseWeapon.growCurves.map(row => [row.i, row.t, row.v]));
      const monster = (await h.wiki.getMonsters()).find(row => row.describeId === baseMonster.describeId);
      assert.equal(monster.name, pack.files['monster_meta.json'].find(row => row.describeId === baseMonster.describeId).name);
      assert.deepEqual(monster.subHurts, baseMonster.subHurts);
      const materials = await h.wiki.getMaterials();
      assert.equal(materials.get(202).n, pack.files['material_meta.json'].find(row => row.id === 202).n);
      const cards = await h.wiki.getNameCards();
      for (const suffix of ['Shinobu','Furina']) {
        const icon = 'UI_NameCardIcon_' + suffix;
        const owner = roster.find(item => item.nameCardIcon === icon);
        assert.equal(owner.nameCardPic, 'UI_NameCardPic_' + suffix + '_P');
        const expectedCard = pack.files['NameCard.json'].find(row => row.Icon === icon);
        assert.ok(expectedCard, locale + ' ' + suffix);
        const card = await h.wiki.getNameCardByPic(owner.nameCardPic, icon);
        assert.equal(card.picture, 'UI_NameCardPic_' + suffix + '_Alpha');
        assert.equal(card.name, expectedCard.Name);
        assert.equal(card.description, h.wiki.cleanText(expectedCard.Description));
        assert.equal(await h.wiki.getNameCardByPic(card.picture, icon), card);
        assert.equal(await h.wiki.getNameCardByPic(owner.nameCardPic, 'UI_NameCardIcon_Other'), undefined);
      }
      for (const suffix of ['Mitya', 'Valeriy', 'Vodyanitsa', 'Vesna']) {
        const expectedCard = pack.files['NameCard.json'].find(row => row.Icon === `UI_NameCardIcon_${suffix}`);
        assert.ok(expectedCard, `${locale} ${suffix} namecard translation`);
        const card = cards.find(row => row.icon === expectedCard.Icon);
        assert.equal(card.name, expectedCard.Name);
        assert.equal(card.description, h.wiki.cleanText(expectedCard.Description));
      }
      const achievements = h.load('service/AchievementService').AchievementService;
      const categories = await achievements.getCategories();
      const translated = pack.files['Achievement.json'].find(row => row.Id === 80101);
      const entry = categories.flatMap(row => row.entries).find(row => row.id === translated.Id);
      assert.equal(entry.name, translated.Title);
      assert.equal(entry.canonicalName, json('Achievement.json').find(row => row.Id === entry.id).Title);
    }
    assert.equal((await h.data.readMetadataFile('avatar_meta.json')).includes('胡桃'), true, 'raw reader stays Chinese');
    assert.ok(h.state.reads.includes('metadata/locale_th.json'));
  });

  await test('Chinese legacy names still resolve icons, skills and display projections after switching', async () => {
    const h = harness('en');
    await h.wiki.ensureIconMaps();
    await h.wiki.getMonsters();
    await h.wiki.ensureBeyondItemMaps();
    assert.equal(h.wiki.nameOfAvatarId(baseAvatar.id), 'Hu Tao');
    assert.equal(h.wiki.iconOfAvatarName('胡桃'), baseAvatar.icon);
    assert.equal(h.wiki.iconOfAvatarName('Hu Tao'), baseAvatar.icon);
    assert.equal(h.wiki.iconOfWeaponName(baseWeapon.name), baseWeapon.icon);
    assert.equal(h.wiki.iconOfMonsterName(baseMonster.name), baseMonster.icon);
    assert.ok(h.wiki.skillsOfAvatar('胡桃').length > 0);
    assert.equal(h.wiki.nameCardPicOf('胡桃'), baseAvatar.nameCardPic);
    assert.equal(h.wiki.displayNameOfItem(0, '胡桃', '角色'), 'Hu Tao');
    for (const type of ['Weapon', '']) {
      assert.equal(h.wiki.displayNameOfItem(baseWeapon.id, baseWeapon.name, type), 'Staff of Homa');
    }
    const beyond = json('BeyondItem.json')[0];
    assert.equal(h.wiki.iconOfBeyondName(beyond.Name), beyond.Icon, 'BeyondItem passes actual manifest path validation');
    assert.notEqual(h.wiki.nameOfBeyondId(beyond.Id), '');
    h.state.locale = 'ja';
    await h.wiki.ensureIconMaps();
    assert.equal(h.wiki.nameOfAvatarId(baseAvatar.id), '胡桃');
    assert.equal(h.wiki.iconOfAvatarName('胡桃'), baseAvatar.icon);
  });

  await test('old remote cohort without language files falls back to bundle; new IDs retain Chinese', async () => {
    const h = harness('en');
    const avatars = json('avatar_meta.json');
    const added = { ...baseAvatar, id: 10000999, name: '未来角色', hpBase: 123, skills: [], talents: [] };
    avatars.push(added);
    h.state.remote.set('metadata/avatar_meta.json', JSON.stringify(avatars));
    const loaded = await h.wiki.getAvatars();
    assert.equal(loaded.find(row => row.id === baseAvatar.id).name, 'Hu Tao');
    assert.equal(loaded.find(row => row.id === added.id).name, '未来角色');
    assert.equal(loaded.find(row => row.id === added.id).hpBase, 123);
    assert.ok(h.state.reads.includes('metadata/locale_en.json'));
    const missing = harness('en'); missing.state.missing.add('metadata/locale_en.json');
    assert.equal((await missing.wiki.getAvatars()).find(row => row.id === baseAvatar.id).name, '胡桃');
  });

  await test('remote translated text wins and cannot replace numeric data, icons or relations', async () => {
    const h = harness('en');
    const pack = json('locale_en.json');
    const translated = pack.files['avatar_meta.json'].find(row => row.id === baseAvatar.id);
    Object.assign(translated, { name: 'Updated Hu Tao', icon: 'wrong', hpBase: 0, cultivationItems: [999] });
    h.state.remote.set('metadata/locale_en.json', JSON.stringify(pack));
    const avatar = (await h.wiki.getAvatars()).find(row => row.id === baseAvatar.id);
    assert.equal(avatar.name, 'Updated Hu Tao'); assert.equal(avatar.canonicalName, '胡桃');
    assert.equal(avatar.hpBase, baseAvatar.hpBase); assert.equal(avatar.icon, baseAvatar.icon);
    assert.deepEqual(avatar.cultivationItems, baseAvatar.cultivationItems);
    assert.ok(h.state.reads.includes('metadata/locale_en.json'));
  });

  await test('CI package layout reaches actual Wiki and backpack display paths, without packing skills or remote overlays',async()=>{
    const h=harness('en',true);
    const detail=h.load('service/BackpackDetailService').BackpackDetailService;
    h.state.remote.set('metadata/locale_en.json',JSON.stringify({schema:1,locale:'en',
      files:{'avatar_meta.json':[{id:baseAvatar.id,name:'Remote name'}]}}));
    const avatars=await h.wiki.getAvatars();
    assert.equal(avatars.find(item=>item.id===baseAvatar.id).name,'Remote name');
    assert.equal(avatars.find(item=>item.id===10000003).name,'Jean');
    assert.equal((await h.wiki.getWeapons()).find(item=>item.id===baseWeapon.id).name,'Staff of Homa');
    assert.equal(h.state.reads.filter(name=>name.startsWith('backpack/materials/')).length,0);
    const material=await detail.describe({kind:'material',itemId:104003},'en');
    assert.match(material.description,/20,000/);
    const relic=await detail.describe({kind:'reliquary',itemId:75544,setId:15001,equipType:1},'en');
    assert.equal(relic.type,'Flower of Life');assert.equal(relic.setEffects.length,2);
    assert.ok((await h.data.readMetadataFile('avatar_skill_en.json')).length>100);
    assert.equal(h.state.reads.filter(name=>name==='metadata/locale_en.json.z').length,1);
    assert.ok(h.state.reads.includes('metadata/avatar_skill_en.json'));assert.ok(h.state.reads.includes('backpack/materials/en.json.z'));
    h.state.locale='zh-Hans';
    assert.equal((await h.wiki.getAvatars()).find(item=>item.id===baseAvatar.id).name,'胡桃');
    assert.match((await detail.describe({kind:'material',itemId:104003},'zh-Hans')).description,/20000/);
    assert.ok(h.state.reads.includes('metadata/locale_zh-Hans.json.z'));assert.ok(h.state.reads.includes('backpack/materials/zh-Hans.json.z'));
  });
  await test('indexed bundle loads only requested tables, shares them across readers and keeps sparse remote fallback',async()=>{
    const h=harness('en');
    const files=require('./helpers/language-frames.cjs').languageFrames('en');
    h.state.frames=files;
    const pack=json('locale_en.json'), tables=Object.keys(pack.files);
    const pathOf=table=>'metadata/locale_en_'+tables.indexOf(table)+'.json.z';
    const count=table=>h.state.reads.filter(n=>n===pathOf(table)).length;
    const name=pack.files['Furniture.json'][0];
    let remoteReads=0;
    h.state.beforeRemote=async()=>{remoteReads++;};
    h.state.remote.set('metadata/locale_en.json',JSON.stringify({schema:1,locale:'en',specialNames:{nickname:'Local traveler'},
      files:{'avatar_meta.json':[{id:baseAvatar.id,name:'Localized override'}],
        'Furniture.json':[{Id:name.Id,Name:'Edited furniture'}]}}));
    const [chapter, ...rest]=await Promise.all(Array.from({length:12},()=>h.localized.readJson('Chapter.json')));
    const expected=pack.files['Chapter.json'][0];
    assert.equal(chapter.find(x=>x.Id===expected.Id).Title,expected.Title);
    assert.ok(rest.every(rows=>rows.length===chapter.length));
    assert.equal(h.wiki.cleanText('{NICKNAME}'),'Local traveler');
    assert.equal(h.state.inflated.length,1);
    assert.equal(count('Chapter.json'),1);
    assert.equal(h.state.reads.filter(x=>x==='metadata/locale_en.json.z').length,1);
    assert.equal(remoteReads,1);
    const short=h.state.inflated[0];
    assert.ok(short<10*1024);
    const categories=await h.load('service/AchievementService').AchievementService.getCategories();
    const text=pack.files['Achievement.json'].find(x=>x.Id===80101).Title;
    assert.equal(categories.flatMap(c=>c.entries).find(x=>x.id===80101).name,text);
    for(const key of ['Achievement.json','AchievementGoal.json'])assert.equal(count(key),1,key);
    assert.equal(h.state.inflated.length,3);
    assert.equal(count('avatar_meta.json'),0);
    const total=fs.statSync(path.join(rawfile,'metadata/locale_en.json')).size;
    const achBytes=h.state.inflated.slice(1).reduce((a,b)=>a+b,0);
    assert.ok(achBytes<total/20);
    console.log('English locale expanded bytes, chapter='+short+' achievements='+achBytes+' all='+total);
    const furniture=await h.localized.names('Furniture.json');
    assert.equal(furniture.get(name.Id),'Edited furniture');
    const next=pack.files['Furniture.json'][1];
    assert.equal(furniture.get(next.Id),next.Name);
    const [avatars,aliases]=await Promise.all([h.wiki.getAvatars(),h.localized.names('avatar_meta.json')]);
    const actor=avatars.find(x=>x.id===baseAvatar.id);
    assert.equal(actor.name,'Localized override');
    assert.equal(aliases.get(baseAvatar.id),actor.name);
    assert.equal(actor.visionTitle,pack.files['avatar_profile.json'].find(a=>a.id===actor.id).visionTitle);
    assert.equal(avatars.find(x=>x.id===10000003).name,'Jean');
    for(const key of ['avatar_meta.json','avatar_profile.json','Furniture.json'])assert.equal(count(key),1,key);
    assert.equal(count('weapon_meta.json'),0);
    assert.equal(count('BeyondItem.json'),0);
    const item=pack.files['ReliquarySet.json'].find(x=>x.Descriptions.some(Boolean));
    const [effects,sets]=await Promise.all([
      h.localized.itemDescriptions('ReliquarySet.json',item.SetId,'en'),h.localized.names('ReliquarySet.json')]);
    assert.deepEqual(effects,item.Descriptions);
    assert.equal(sets.get(item.SetId),item.Name);
    assert.equal(count('ReliquarySet.json'),1);
    assert.equal(remoteReads,1);
    // Missing reads are retryable. A failed load and a differently keyed table cannot poison an existing index.
    const key=pathOf('weapon_meta.json');
    h.state.missing.add(key);
    await assert.rejects(h.localized.names('weapon_meta.json'),/missing/);
    h.state.missing.clear();
    const good=files.get(key);
    const bytes=Buffer.from(good),size=bytes.readUInt32LE(0);
    const body=zlib.inflateSync(bytes.subarray(4)).toString().replace('"weapon_meta.json"','"broken_meta.json"');
    assert.equal(Buffer.byteLength(body),size);
    files.set(key,Uint8Array.from(Buffer.concat([bytes.subarray(0,4),zlib.deflateSync(body)])));
    await assert.rejects(h.localized.names('weapon_meta.json'),/索引/);
    files.set(key,good);
    assert.equal((await h.localized.names('weapon_meta.json')).get(baseWeapon.id),'Staff of Homa');
    assert.equal(count('weapon_meta.json'),3);
    assert.equal(count('Chapter.json'),1);
    assert.equal((await h.localized.names('Furniture.json')),furniture);
  });

  await test('lightweight consumers never open story frames and concurrent Wiki readers hydrate the same roster once',async()=>{
    const h=harness('en');
    const files=require('./helpers/language-frames.cjs').languageFrames('en',true);
    h.state.frames=files;
    const pack=json('locale_en.json');
    const actor=10000046;
    const storyKey='metadata/locale_en_'+Object.keys(pack.files).indexOf('avatar_meta.json')+'.json.stories.z';
    const baseStory='metadata/avatar_meta.json.stories.z';
    const reads=key=>h.state.reads.filter(x=>x===key).length;
    const [first,second]=await Promise.all([h.wiki.getAvatars(false),h.wiki.getAvatars(false)]);
    const compact=h.state.inflated.reduce((x,y)=>x+y,0);
    const row=first.find(x=>x.id===actor);
    assert.equal(first,second);assert.equal(first.length,json('avatar_meta.json').length);
    assert.equal(row.name,'Hu Tao');assert.equal(row.canonicalName,'胡桃');
    assert.ok(row.skills.length>0);assert.equal(row.talents.length,6);
    assert.equal(row.fetters.length+row.stories.length,0);
    assert.equal(row.textsDeferred,true);
    const names=await h.localized.names('avatar_meta.json');
    assert.equal(names.get(actor),row.name);
    await h.wiki.ensureIconMaps();assert.equal(h.wiki.iconOfAvatar(actor),row.icon);
    assert.equal(reads(baseStory)+reads(storyKey),0);
    const numbers=h.state.inflated.length;
    const full=await Promise.all(Array.from({length:6},()=>h.wiki.getAvatars()));
    assert.ok(full.every(result=>result===first));
    assert.equal(full[0].find(a=>a.id===actor),row);
    assert.equal(row.textsDeferred,false);
    const translated=pack.files['avatar_meta.json'].find(x=>x.id===actor);
    assert.equal(row.stories[0].c,h.wiki.cleanText(translated.stories[0].c));
    assert.equal(row.fetters.at(-1).t,h.wiki.cleanText(translated.fetters.at(-1).t));
    assert.equal(await h.localized.names('avatar_meta.json'),names);
    assert.equal(reads(baseStory),1);assert.equal(reads(storyKey),1);
    const fullSize=h.state.inflated.slice(numbers).reduce((x,y)=>x+y,0);
    assert.ok(compact<fullSize/2,'summary must exclude the two largest text fields');
    console.log('Avatar expanded bytes, compact='+compact+' full='+fullSize);
    const readTotal=h.state.reads.length;
    assert.equal(await h.wiki.getAvatars(false),first);
    assert.equal(await h.wiki.getAvatars(),first);
    assert.equal(h.state.reads.length,readTotal);

    const retry=harness('en');retry.state.frames=files;
    const live=await retry.wiki.getAvatars(false);
    retry.state.missing.add(storyKey);
    await assert.rejects(retry.wiki.getAvatars(),/missing/);
    assert.equal(await retry.wiki.getAvatars(false),live);
    assert.equal(live.find(a=>a.id===actor).stories.length,0);
    retry.state.missing.clear();
    assert.equal(await retry.wiki.getAvatars(),live);
    assert.equal(live.find(a=>a.id===actor).stories.length,row.stories.length);

    const race=harness('en');race.state.frames=files;
    const previous=await race.wiki.getAvatars(false);
    let resume,begin;const wait=new Promise(done=>{resume=done;});const started=new Promise(done=>{begin=done;});
    race.state.beforeRead=async name=>{if(name===storyKey){begin();await wait;}};
    const restoring=race.wiki.getAvatars();await started;
    assert.equal((await race.localized.names('avatar_meta.json')).get(actor),'Hu Tao',
      'the existing compact index stays available while a complete projection is pending');
    race.state.locale='zh-Hans';
    const active=await race.wiki.getAvatars();
    resume();
    assert.equal(await restoring,active);
    assert.equal(previous.find(a=>a.id===actor).stories.length,0);
    assert.equal(active.find(a=>a.id===actor).name,'胡桃');
  });

  await test('the active recipe and echo identities govern the displayed effect and description',async()=>{
    const h=harness();
    const original=json('avatar_meta.json');
    const traces=original.filter(a=>a.traceEffect);
    assert.equal(traces.length,25);
    const dishes=original.filter(a=>a.cook?.item);
    assert.equal(dishes.length,121);
    for (const locale of ['zh-Hans','en']) {
      h.state.locale=locale;
      const pack=json('locale_'+locale+'.json').files;
      const profiles=new Map(pack['avatar_profile.json'].map(p=>[p.id,p]));
      const items=new Map(pack['material_meta.json'].map(m=>[m.id,m]));
      const roster=new Map((await h.wiki.getAvatars()).map(a=>[a.id,a]));
      const materials=await h.wiki.getMaterials();
      for(const base of traces) {
        const profile=profiles.get(base.id);
        const echo=roster.get(base.id).traceEffect;
        assert.equal(profile.traceId,base.traceEffect.id);
        assert.equal(echo.id,profile.traceId);
        assert.equal(echo.icon,base.traceEffect.icon);
        assert.equal(echo.name,profile.traceName);
        assert.equal(echo.description,h.wiki.cleanText(profile.traceDescription));
      }
      for(const base of dishes) {
        const profile=profiles.get(base.id),avatar=roster.get(base.id);
        assert.equal(avatar.cook.item,profile.foodId);
        assert.equal(avatar.foodEffect,h.wiki.cleanText(profile.foodEffect));
        const material=materials.get(avatar.cook.item);
        assert.equal(material.d,h.wiki.cleanText(items.get(avatar.cook.item).description));
        assert.ok(material.d&&avatar.foodEffect,locale+' '+base.id);
      }
      assert.equal(roster.get(10000052).cook,null);
      assert.equal(roster.get(10000052).foodEffect,'');
      assert.equal(roster.get(10000058).traceEffect.name,locale==='en'?'Echo: Astute Amusement':'游迹·浮世笑百姿');
      assert.equal(roster.get(10000103).traceEffect.id,215024);
      assert.equal(roster.get(10000103).foodEffect,locale==='en'?'Restores 130 Stamina.':'恢复130点体力。');
      assert.match(roster.get(10000136).foodEffect,locale==='en'?/1,350/:/1350/);
    }
    const old=harness('en');
    old.state.remote.set('metadata/locale_en.json',JSON.stringify({schema:1,locale:'en',files:{
      'avatar_profile.json': [
        {id:10000058,traceId:215024,traceName:'Wrong',foodId:108760,foodEffect:'Wrong'},
        {id:10000103,traceId:215024,traceName:'Updated',icon:'untrusted',foodId:108760,foodEffect:'Revised effect'},
        {id:10000052,foodEffect:'No recipe',traceId:'215012',traceName:'Wrong'}
      ]
    }}));
    const roster=new Map((await old.wiki.getAvatars()).map(a=>[a.id,a]));
    assert.equal(roster.get(10000058).traceEffect.name,'Echo: Astute Amusement');
    assert.notEqual(roster.get(10000058).foodEffect,'Wrong');
    assert.equal(roster.get(10000103).traceEffect.name,'Updated');
    assert.equal(roster.get(10000103).traceEffect.icon,'UI_TraceEffectIcon_Xilonen');
    assert.equal(roster.get(10000103).foodEffect,'Revised effect');
    assert.equal(roster.get(10000052).foodEffect,'');
    assert.notEqual(roster.get(10000052).traceEffect.name,'Wrong');
  });

  await test('profile overlays keep canonical fields immutable and skip unknown identities',async()=>{
    const h=harness('en',true);
    h.state.remote.set('metadata/locale_en.json',JSON.stringify({schema:1,locale:'en',files:{
      'avatar_profile.json':[
        {id:10000030,visionTitle:'',profileVision:'Geo+',profileConstellation:'',icon:'untrusted',vision:'火',hpBase:0},
        {id:'10000087',visionTitle:'invalid string identity'},
        {id:10000125,visionTitle:'Revised title'},{id:99999999,visionTitle:'missing'}
      ]}}));
    const roster=await h.wiki.getAvatars(),item=roster.find(row=>row.id===10000030);
    const base=json('avatar_meta.json').find(row=>row.id===10000030);
    assert.equal(item.constellation,'Lapis Dei');assert.equal(item.visionTitle,'Gnosis');assert.equal(item.visionName,'Geo+');
    assert.equal(item.vision,base.vision);assert.equal(item.hpBase,base.hpBase);assert.equal(item.icon,base.icon);
    assert.equal(roster.find(row=>row.id===10000087).visionTitle,"Ancient Dragon's Authority");
    assert.equal(roster.find(row=>row.id===10000125).visionTitle,'Revised title');
    assert.equal(roster.some(row=>row.id===99999999),false);
    assert.equal(h.state.reads.filter(name=>name.includes('avatar_profile')).length,0);
  });
  await test('the metadata generator follows Windows title precedence and separates unlocked display values',()=>{
    const script=`
from runpy import run_path
ns=run_path('scripts/generate-game-locales.py')
profile=ns['avatar_profile']
resources={'ViewPageWiKiAvatarGnosisTitle':'Gnosis','ViewPageWiKiAvatarVisionTitle':'Vision'}
assert ns['GNOSIS_AVATARS']=={10000022,10000030,10000052,10000073,10000106,10000125}
info={'VisionOverrideLocked':'Locked','VisionOverrideUnlocked':'Unlocked','VisionAfter':'Hydro','ConstellationAfter':'New'}
assert profile({'Id':10000125,'FetterInfo':info},resources)=={'id':10000125,'visionTitle':'Gnosis','profileVision':'Hydro','profileConstellation':'New'}
assert profile({'Id':7,'FetterInfo':info},resources)['visionTitle']=='Unlocked'
del info['VisionOverrideUnlocked']
assert profile({'Id':7,'FetterInfo':info},resources)['visionTitle']=='Locked'
assert profile({'Id':7},resources)=={'id':7,'visionTitle':'Vision'}
source={'Id':8,'TraceEffect':{'Name':'Effect','Description':'Info','Id':9,'Icon':'original'},'FetterInfo':{'CookBonus':{'ItemId':77}}}
assert profile(source,resources,{77:'Restores HP'})=={'id':8,'visionTitle':'Vision','traceName':'Effect','traceDescription':'Info','traceId':9,'foodId':77,'foodEffect':'Restores HP'}
compact=run_path('scripts/update-compact-metadata.py')
actor={'id':8}
compact['add_trace_effect'](actor,source)
assert actor['traceEffect']=={'id':9,'name':'Effect','description':'Info','icon':'original'}
compact['add_trace_effect'](actor,{'TraceEffect':{'Id':99}})
assert actor['traceEffect']['id']==9
`;
    const result=require('node:child_process').spawnSync(process.platform==='win32'?'python':'python3',['-B','-c',script],{cwd:root,encoding:'utf8'});
    assert.equal(result.status,0,result.stderr);
  });
  await test('sparse remote locale keeps bundled rows, fields, tokens and name tables', async () => {
    const h = harness('en');
    const pack = json('locale_en.json');
    const huTao = pack.files['avatar_meta.json'].find(row => row.id === baseAvatar.id);
    const furniture = pack.files['Furniture.json'][0];
    h.state.remote.set('metadata/locale_en.json', JSON.stringify({
      schema: 1, locale: 'en', specialNames: { nickname: 'Visitor' },
      files: { 'avatar_meta.json': [{ id: baseAvatar.id, name: 'Updated Hu Tao',
        stories: [{ id: 2, sourceTitle: huTao.stories[2].sourceTitle, c: 'Updated story' }] }] },
    }));
    const avatars = await h.wiki.getAvatars();
    const avatar = avatars.find(row => row.id === baseAvatar.id);
    assert.equal(avatar.name, 'Updated Hu Tao');
    assert.equal(avatar.canonicalName, baseAvatar.name);
    assert.equal(avatar.stories[2].t, h.wiki.cleanText(huTao.stories[2].t));
    assert.equal(avatar.stories[2].c, 'Updated story');
    assert.equal(avatars.find(row => row.id === 10000003).name, 'Jean');
    assert.equal((await h.wiki.getWeapons()).find(row => row.id === baseWeapon.id).name, 'Staff of Homa');
    assert.equal((await h.localized.names('Furniture.json')).get(furniture.Id), furniture.Name);
    assert.equal(h.wiki.cleanText('{NICKNAME} / {REALNAME[ID(1)]}'), 'Visitor / Wanderer');
  });

  await test('malformed remote table rows are rejected and the bundled Wiki remains usable', async () => {
    const h = harness('en');
    const invalid = JSON.stringify({ schema: 1, locale: 'en', files: { 'avatar_meta.json': [null] } });
    const { GameDataManifestPolicy } = h.load('data/remote/GameDataManifestPolicy');
    assert.throws(() => GameDataManifestPolicy.validateLanguageText('metadata/locale_en.json', invalid), /语言/);
    h.state.remote.set('metadata/locale_en.json', invalid);
    const avatars = await h.wiki.getAvatars();
    assert.equal(avatars.length, json('avatar_meta.json').length);
    assert.equal(avatars.find(row => row.id === baseAvatar.id).name, 'Hu Tao');
  });

  await test('sparse credit and refinement arrays preserve their positions and fallback text', async () => {
    const h = harness('en');
    const pack = json('locale_en.json');
    const expectedAvatar = pack.files['avatar_meta.json'].find(row => row.id === baseAvatar.id);
    const expectedWeapon = pack.files['weapon_meta.json'].find(row => row.id === baseWeapon.id);
    h.state.remote.set('metadata/locale_en.json', JSON.stringify({
      schema: 1, locale: 'en', files: {
        'avatar_meta.json': [{ id: baseAvatar.id, cv: ['Updated Chinese credit', '', '', ''], vision: '', birth: '' }],
        'weapon_meta.json': [{ id: baseWeapon.id, affixDesc: ['Updated first rank'] }],
      },
    }));
    const avatar = (await h.wiki.getAvatars()).find(row => row.id === baseAvatar.id);
    assert.deepEqual(avatar.cv, ['Updated Chinese credit', ...expectedAvatar.cv.slice(1)]);
    assert.equal(avatar.visionName, expectedAvatar.vision);
    assert.equal(avatar.birthText, expectedAvatar.birth);
    const weapon = (await h.wiki.getWeapons()).find(row => row.id === baseWeapon.id);
    assert.deepEqual(weapon.affixDesc, ['Updated first rank', ...expectedWeapon.affixDesc.slice(1).map(h.wiki.cleanText)]);
  });

  await test('official English voice-over replaces character name placeholders in content', async () => {
    const h = harness('en');
    const avatars = await h.wiki.getAvatars();
    const ningguang = avatars.find(row => row.id === 10000027);
    const wanderer = avatars.find(row => row.id === 10000075);
    const voiceOver = ningguang.fetters.find(row => row.t === 'About Xianyun');
    assert.match(voiceOver.c, /Would you be interested, Traveler\?$/);
    assert.doesNotMatch(voiceOver.c, /\{NICKNAME\}|旅行者/);
    assert.ok(wanderer.fetters.some(row => row.t === 'About Wanderer: Puppet'));
  });

  await test('avatar voice and story formatting stays lazy, memoized, and bound to the original locale',async()=>{
    const h=harness('en');
    const original=h.wiki.formatText, table=json('locale_en.json').files['avatar_meta.json'];
    const dialogue=table.find(row=>row.id===10000027).fetters.find(row=>row.t==='About Xianyun');
    const longText=table.find(row=>row.id===10000046).stories[0];
    const reads=[];
    h.wiki.formatText=(value,tokens)=>{
      if (value===dialogue.c || value===longText.c) reads.push(value);
      return original(value,tokens);
    };
    const avatars=await h.wiki.getAvatars();
    const voices=avatars.find(row=>row.id===10000027).fetters;
    const stories=avatars.find(row=>row.id===10000046).stories;
    const count=avatars.reduce((n,a)=>n+a.fetters.length+a.stories.length,0);
    assert.ok(count>5000);
    console.log('Deferred avatar voice and story rows='+count);
    assert.equal(reads.length,0);
    h.state.locale='ja';
    await h.localized.names('Furniture.json');
    assert.notEqual(h.wiki.cleanText('{NICKNAME}'),'Traveler');
    assert.match(voices[dialogue.id].c,/Would you be interested, Traveler\?$/);
    assert.equal(voices[dialogue.id].t,'About Xianyun');
    assert.equal(reads.length,1);
    assert.ok(stories[0].t);assert.ok(stories[0].c);
    assert.deepEqual(reads,[dialogue.c,longText.c]);
    assert.equal(h.wiki.cleanText('  <color=#eee>Test</color>(/LINK)\n\n\n#OK '),'Test\n\n#OK');
    assert.equal(h.wiki.cleanText('  Plain text  '),'Plain text');
    assert.equal(h.wiki.cleanText('#{F#she}{M#he}'),'she/he');
    assert.equal(h.wiki.cleanText('A{LINK#123}B{/LINK}{SPACE}C'),'AB C');
  });

  await test('non-text remote inventory names cannot replace bundled names', async () => {
    const h = harness('en');
    const furniture = json('locale_en.json').files['Furniture.json'][0];
    h.state.remote.set('metadata/locale_en.json', JSON.stringify({ schema: 1, locale: 'en',
      files: { 'Furniture.json': [{ Id: furniture.Id, Name: 7 }] } }));
    assert.equal((await h.localized.names('Furniture.json')).get(furniture.Id), furniture.Name);
  });

  await test('same-title voice entries from a different base order keep their original content', async () => {
    const h = harness('en');
    const avatars = json('avatar_meta.json');
    let changed;
    for (const avatar of avatars) {
      for (let left = 0; left < avatar.fetters.length; left++) {
        const right = avatar.fetters.findIndex((row, index) => index > left
          && row.t === avatar.fetters[left].t && row.c !== avatar.fetters[left].c);
        if (right >= 0) { changed = { avatar, left, right }; break; }
      }
      if (changed) break;
    }
    assert.ok(changed, 'current source contains duplicate titles with distinct dialogue');
    const { avatar, left, right } = changed;
    [avatar.fetters[left], avatar.fetters[right]] = [avatar.fetters[right], avatar.fetters[left]];
    h.state.remote.set('metadata/avatar_meta.json', JSON.stringify(avatars));
    const loaded = (await h.wiki.getAvatars()).find(row => row.id === avatar.id);
    assert.equal(loaded.fetters[left].c, h.wiki.cleanText(avatar.fetters[left].c));
    assert.equal(loaded.fetters[right].c, h.wiki.cleanText(avatar.fetters[right].c));
  });

  await test('in-flight old language cannot overwrite current Wiki cache', async () => {
    const h = harness('en'); let release; let entered;
    const blocked = new Promise(resolve => { entered = resolve; });
    const gate = new Promise(resolve => { release = resolve; });
    let first = true;
    h.state.beforeRead = async name => {
      if (name === 'metadata/avatar_meta.json' && first) { first = false; entered(); await gate; }
    };
    const old = h.wiki.getAvatars(); await blocked;
    h.state.locale = 'ja';
    const current = await h.wiki.getAvatars(); release();
    assert.equal((await old).find(row => row.id === baseAvatar.id).name, '胡桃');
    assert.equal(await h.wiki.getAvatars(), current);
  });

  await test('rapid EN to JA to EN switch fills the active icon cache', async () => {
    const h = harness('en'); let release; let entered;
    const blocked = new Promise(resolve => { entered = resolve; });
    const gate = new Promise(resolve => { release = resolve; });
    let first = true;
    h.state.beforeRead = async name => {
      if (name === 'metadata/avatar_meta.json' && first) { first = false; entered(); await gate; }
    };
    const pending = h.wiki.ensureIconMaps();
    await blocked;
    try {
      h.state.locale = 'ja';
      await h.wiki.getMaterials();
      h.state.locale = 'en';
    } finally { release(); }
    await pending;
    assert.equal(h.wiki.iconOfAvatar(baseAvatar.id), baseAvatar.icon);
    assert.equal(h.wiki.iconOfWeapon(baseWeapon.id), baseWeapon.icon);
    assert.equal(h.wiki.nameOfAvatarId(baseAvatar.id), 'Hu Tao');
  });

  await test('concurrent Wiki metadata reads share one parse and result per locale', async () => {
    const h = harness('en');
    const loads = [
      ['avatar_meta.json', () => h.wiki.getAvatars()],
      ['weapon_meta.json', () => h.wiki.getWeapons()],
      ['monster_meta.json', () => h.wiki.getMonsters()],
      ['material_meta.json', () => h.wiki.getMaterials()],
      ['monster_drop_meta.json', () => h.wiki.getMonsterDrops()],
      ['NameCard.json', () => h.wiki.getNameCards()],
      ['GachaEvent.json', () => h.wiki.getGachaEvents()],
      ['RoleCombatSchedule.json', () => h.wiki.getRoleCombatSchedules()],
    ];
    for (const [file, load] of loads) {
      const rows = await Promise.all(Array.from({ length: 8 }, load));
      assert.ok((rows[0].length ?? rows[0].size) > 0, file);
      assert.ok(rows.every(row => row === rows[0]), file);
      assert.equal(h.state.reads.filter(name => name === `metadata/${file}`).length, 1, file);
    }
    await Promise.all(Array.from({ length: 8 }, () => h.wiki.ensureBeyondItemMaps()));
    assert.equal(h.state.reads.filter(name => name === 'metadata/BeyondItem.json').length, 1);
  });

  await test('failed shared metadata loads retry and do not pin incomplete drops or partial icons', async () => {
    const h = harness('en');
    h.state.missing.add('metadata/material_meta.json');
    h.state.missing.add('metadata/weapon_meta.json');
    const [materials, drops] = await Promise.all([h.wiki.getMaterials(), h.wiki.getMonsterDrops(), h.wiki.ensureIconMaps()]);
    assert.equal(materials.size, 0);
    assert.equal(drops.size, 0);
    assert.equal(h.wiki.iconOfWeapon(baseWeapon.id), '');
    h.state.missing.clear();
    await h.wiki.ensureIconMaps();
    const complete = await h.wiki.getMonsterDrops();
    assert.ok(complete.has(202));
    assert.ok(complete.has(400089));
    assert.equal(h.wiki.iconOfWeapon(baseWeapon.id), baseWeapon.icon);
    for (const file of ['material_meta.json', 'weapon_meta.json']) {
      assert.equal(h.state.reads.filter(name => name === 'metadata/' + file).length, 2, file);
    }
    assert.equal(h.state.reads.filter(name => name === 'metadata/avatar_meta.json').length, 1);
  });

  await test('late material reads follow the current language and cannot overwrite a newer drop index', async () => {
    const h = harness('en');
    const started = Promise.withResolvers(), release = Promise.withResolvers();
    let first = true;
    h.state.beforeRead = async name => {
      if (name === 'metadata/material_meta.json' && first) {
        first = false;
        started.resolve();
        await release.promise;
      }
    };
    const older = h.wiki.getMonsterDrops();
    await started.promise;
    h.state.locale = 'ja';
    const active = await h.wiki.getMonsterDrops();
    release.resolve();
    assert.equal(await older, active);
    assert.equal(await h.wiki.getMonsterDrops(), active);
    assert.equal(h.state.reads.filter(name => name === 'metadata/monster_drop_meta.json').length, 1);
  });

  await test('wish display and skill lookup reuse indexed objects without scanning the loaded arrays', async () => {
    const h = harness('en');
    const avatars = await h.wiki.getAvatars(), weapons = await h.wiki.getWeapons();
    const traveler = avatars.find(avatar => avatar.canonicalName === '旅行者');
    const original = avatars.find(avatar => avatar.id === baseAvatar.id);
    const weapon = weapons.find(item => item.id === baseWeapon.id);
    let scans = 0;
    for (const rows of [avatars, weapons]) {
      const find = rows.find.bind(rows);
      rows.find = predicate => { scans++; return find(predicate); };
    }
    for (let i = 0; i < 1000; i++) {
      assert.equal(h.wiki.avatarOf(baseAvatar.id), original);
      assert.equal(h.wiki.weaponOf(baseWeapon.id), weapon);
      assert.equal(h.wiki.displayNameOfItem(0, '胡桃', '角色'), original.name);
      assert.equal(h.wiki.displayNameOfItem(baseWeapon.id, '', '武器'), weapon.name);
      assert.equal(h.wiki.displayNameOfItem(0, '未知', '角色'), '未知');
    }
    assert.equal(scans, 0);
    assert.equal(h.wiki.skillsOfAvatar('旅行者'), traveler.skills);
  });

  await test('late catalog from a previous EN visit cannot replace active placeholder tokens', async () => {
    const h = harness('en'); let release; let entered;
    const blocked = new Promise(resolve => { entered = resolve; });
    const gate = new Promise(resolve => { release = resolve; });
    const remote = nickname => JSON.stringify({ schema: 1, locale: 'en', specialNames: { nickname }, files: {} });
    h.state.remote.set('metadata/locale_en.json', remote('Old visitor'));
    let first = true;
    h.state.beforeRemote = async name => {
      if (name === 'metadata/locale_en.json' && first) { first = false; entered(); await gate; }
    };
    const old = h.localized.names('Furniture.json'); await blocked;
    h.state.locale = 'ja'; await h.localized.names('Furniture.json');
    h.state.remote.set('metadata/locale_en.json', remote('Current visitor'));
    h.state.locale = 'en'; await h.localized.names('Furniture.json');
    assert.equal(h.wiki.cleanText('{NICKNAME}'), 'Current visitor');
    release(); await old;
    assert.equal(h.wiki.cleanText('{NICKNAME}'), 'Current visitor');
  });

  await test('a stale explicit-locale reader cannot evict the current display catalog', async () => {
    const h = harness('ja');
    await h.localized.names('Furniture.json');
    const nickname = json('locale_ja.json').specialNames.nickname;
    assert.equal(h.wiki.cleanText('{NICKNAME}'), nickname);
    const stale = await h.localized.readJson('ProfilePicture.json', 'en');
    assert.equal(stale.find(row => row.Id === 100).Name, 'Amber');
    assert.equal(h.localized.current(), 'ja');
    assert.equal(h.wiki.cleanText('{NICKNAME}'), nickname);
  });

  await test('official achievement objects retain progress, skip redundant legacy data, and recover from a missing catalog',async()=>{
    const h=harness('en'),Service=h.load('service/AchievementService').AchievementService;
    const data=h.data.getInstance(),raw=json('Achievement.json');
    const samples=raw.filter(r=>Number.isSafeInteger(r.Progress)&&r.Progress>1);
    assert.ok(samples.length>400);
    let legacyReads=0;
    data.readText=async()=>{legacyReads++;return '{}';};
    h.localized.readMetadataFile=async()=>{throw Error('text round trip is unnecessary');};
    const entries=(await Service.getCategories()).flatMap(group=>group.entries);
    const byId=new Map(entries.map(entry=>[entry.id,entry]));
    for(const row of samples)assert.equal(byId.get(row.Id).targetProgress,row.Progress,row.Id);
    assert.equal(byId.get(80010).targetProgress,40);
    assert.equal(byId.get(80001).targetProgress,0);
    assert.equal(legacyReads,0,'the bundled catalog has a complete set of daily quest flags');
    assert.equal(h.state.reads.includes('achievement_zh.json'),false);
    const first=raw.find(a=>a.IsDailyQuest===false),second=raw.find(a=>!a.IsDailyQuest&&a.Id!==first.Id);
    delete first.IsDailyQuest;
    first.Progress='40';second.Progress=-1;
    h.state.remote.set('metadata/Achievement.json',JSON.stringify([first,second]));
    data.readText=async()=>{legacyReads++;return JSON.stringify({1:{achievements:[
      {id:first.Id,commissions:'example'},{id:second.Id,commissions:'legacy'}]}});};
    h.state.locale='zh-Hans';
    const fallback=(await Service.getCategories()).flatMap(group=>group.entries);
    assert.equal(legacyReads,1);
    assert.equal(fallback.find(x=>x.id===first.Id).isDailyQuest,true);
    assert.equal(fallback.find(x=>x.id===second.Id).isDailyQuest,false,'an explicit official false wins');
    assert.ok(fallback.every(x=>x.targetProgress===0));
    h.state.locale='en';h.state.remote.clear();
    h.state.missing.add('metadata/Achievement.json');h.state.missing.add('achievement_zh.json');
    data.readText=async()=>'';
    assert.equal((await Service.knownAchievementIds()).size,0);
    h.state.missing.clear();
    assert.equal((await Service.knownAchievementIds()).size,entries.length);
  });

  await test('queued achievement readers share the new language load after an old request completes', async () => {
    const h = harness('en');
    const service = h.load('service/AchievementService').AchievementService;
    let release; let entered;
    const blocked = new Promise(resolve => { entered = resolve; });
    const gate = new Promise(resolve => { release = resolve; });
    let first = true;
    h.state.beforeRead = async name => {
      if (name === 'metadata/Achievement.json' && first) { first = false; entered(); await gate; }
    };
    const firstRead = service.getCategories(); await blocked;
    const secondRead = service.getCategories();
    h.state.locale = 'ja'; release();
    const [left, right] = await Promise.all([firstRead, secondRead]);
    assert.equal(left, right);
    assert.equal(h.state.reads.filter(name => name === 'metadata/Achievement.json').length, 2);
    const entry = left.flatMap(row => row.entries).find(row => row.id === 80101);
    assert.equal(entry.name, json('locale_ja.json').files['Achievement.json'].find(row => row.Id === 80101).Title);
    h.state.locale = 'en';
    const current = (await service.getCategories()).flatMap(row => row.entries).find(row => row.id === 80101);
    assert.equal(current.name, json('locale_en.json').files['Achievement.json'].find(row => row.Id === 80101).Title);
    assert.equal(h.state.reads.filter(name => name === 'metadata/Achievement.json').length, 3);
  });

  await test('gacha and challenge text overlays leave schedule identities and wave data untouched', async () => {
    const h = harness('en');
    for (const name of ['GachaEvent.json', 'TowerSchedule.json', 'TowerFloor.json', 'HardChallengeSchedule.json']) {
      const original = json(name); const rows = await h.localized.readJson(name);
      assert.equal(rows.length, original.length);
      for (let index = 0; index < rows.length; index++) {
        const before = { ...original[index] }, after = { ...rows[index] };
        for (const field of ['Name', 'BuffName', 'Descriptions', 'canonicalName']) { delete before[field]; delete after[field]; }
        assert.deepEqual(after, before, name);
      }
    }
    assert.notEqual((await h.localized.readJson('TowerSchedule.json'))[0].BuffName, json('TowerSchedule.json')[0].BuffName);
    for (const table of ['material_meta.json', 'Reliquary.json', 'ReliquarySet.json', 'Furniture.json']) {
      assert.ok((await h.localized.names(table)).size > 0, table);
    }
    const records = new Map([[80101, { achId: 80101, status: 3, current: 1, timestamp: 123 }]]);
    h.state.records = records;
    const service = h.load('service/AchievementService').AchievementService;
    const before = await service.getOverallStats(1);
    h.state.locale = 'ja';
    const after = await service.getOverallStats(1);
    assert.deepEqual(after, before);
    assert.equal(h.state.records, records);
  });
  await test('profile metadata raw reader preserves icon mappings while display names follow locale', async () => {
    const h = harness('en');
    const pictures = JSON.parse(await h.data.readMetadataFile('ProfilePicture.json'));
    assert.equal(pictures.length, 191);
    assert.equal(pictures.find(row => row.Id === 1).Icon, 'UI_AvatarIcon_PlayerBoy_Circle');
    assert.equal(pictures.find(row => row.Id === 11).UnlockParameter, 200501);
    assert.equal(pictures.find(row => row.Id === 900004).Icon, '');
    const localized = await h.localized.readJson('ProfilePicture.json');
    const expected = json('locale_en.json').files['ProfilePicture.json'];
    for (let index = 0; index < pictures.length; index++) {
      const before = pictures[index], after = localized[index];
      assert.equal(after.Name, expected.find(row => row.Id === before.Id).Name || before.Name);
      assert.equal(after.canonicalName, before.Name);
      assert.equal(after.Icon, before.Icon);
      assert.equal(after.UnlockType, before.UnlockType);
      assert.equal(after.UnlockParameter, before.UnlockParameter);
    }
  });
  await test('Archon Quest chapter text follows canonical IDs and leaves progress data untouched', async () => {
    assert.equal(baseChapters.length, 54);
    assert.equal(baseChapters.findIndex(row => row.Id === 1705), 52);
    assert.deepEqual(baseChapters.at(-1), { Id: 2015, QuestType: 0, Number: '', Title: '' });
    const h = harness('en');
    const canonical = [baseChapters[52], baseChapters[0], baseChapters.at(-1)];
    h.state.remote.set('metadata/Chapter.json', JSON.stringify(canonical));
    h.state.remote.set('metadata/locale_en.json', JSON.stringify({ schema: 1, locale: 'en', files: {
      'Chapter.json': [
        { Id: 1001, Title: 'Updated Prologue' },
        { Id: 1705, id: 1001, QuestType: 7, Number: '', Title: 'Updated Act VI' },
        { Id: 9999, QuestType: 0, Number: 'Unrecognized', Title: 'Unrecognized' },
      ],
    } }));
    const localized = await h.localized.readJson('Chapter.json');
    assert.deepEqual(localized, [
      { Id: 1705, QuestType: 0, Number: 'Chapter VII: Act VI', Title: 'Updated Act VI' },
      { Id: 1001, QuestType: 0, Number: 'Prologue: Act I', Title: 'Updated Prologue' },
      canonical[2],
    ]);
    assert.deepEqual(JSON.parse(await h.data.readMetadataFile('Chapter.json')), canonical);
  });
  await test('both travelers use their correct portraits and official empty English fields', async () => {
    const h = harness('en');
    h.state.remote.set('metadata/locale_en.json', JSON.stringify({ schema: 1, locale: 'en', files: {
      'avatar_meta.json': [{ id: baseAvatar.id, title: '', native: '' }],
    } }));
    await h.wiki.ensureIconMaps();
    for (const [id, gender] of [[10000005, 'PlayerBoy'], [10000007, 'PlayerGirl']]) {
      const avatar = h.wiki.avatarOf(id);
      assert.equal(avatar.name, 'Traveler');
      assert.equal(avatar.canonicalName, '旅行者');
      assert.equal(avatar.title, '');
      assert.equal(avatar.native, '');
      assert.equal(avatar.detail, 'A traveler from another world who had their only kin taken away, forcing them to embark on a journey to find The Seven.');
      assert.equal(h.wiki.iconOfAvatar(id), `UI_AvatarIcon_${gender}`);
      assert.ok(fs.existsSync(path.join(rawfile, 'icons/AvatarIcon', `${avatar.icon}.png`)));
    }
    const expected = json('locale_en.json').files['avatar_meta.json'].find(row => row.id === baseAvatar.id);
    assert.equal(h.wiki.avatarOf(baseAvatar.id).title, expected.title, 'ordinary sparse empty fields keep fallback text');
    assert.equal(h.wiki.avatarOf(baseAvatar.id).native, expected.native);
  });
  await test('7.2 identities and wish UP lists are available through production metadata', async () => {
    const h = harness('en');
    await h.wiki.ensureIconMaps();
    for (const [id, name] of [[10000136, '米提亚'], [10000137, '瓦列里'], [10000140, '沃雅妮莎'], [10000143, '薇斯纳']]) {
      const avatar = h.wiki.avatarOf(id);
      assert.equal(avatar.canonicalName, name);
      assert.ok(avatar.skills.length >= 3);
      assert.ok(h.wiki.iconOfAvatarName(name).length > 0);
      assert.ok(fs.existsSync(path.join(rawfile, 'icons/AvatarIcon', `${avatar.icon}.png`)));
    }
    for (const id of [11437, 11438, 11522, 14437, 14524, 14525, 15437]) {
      const weapon = h.wiki.weaponOf(id);
      assert.ok(weapon?.name);
      assert.ok(fs.existsSync(path.join(rawfile, 'icons/EquipIcon', `${weapon.icon}.png`)));
    }
    assert.equal(h.wiki.displayNameOfItem(10000136, '米提亚', '角色'), 'Mitya');
    assert.equal(h.wiki.displayNameOfItem(10000137, '瓦列里', '角色'), 'Valeriy');
    const periods = (await h.wiki.getGachaEvents()).filter(row => row.version === '7.2' && row.order === 1);
    assert.deepEqual(periods.find(row => row.type === 301).upOrange, [10000136]);
    assert.ok(periods.find(row => row.type === 301).upPurple.includes(10000137));
    assert.deepEqual(periods.find(row => row.type === 400).upOrange, [10000089]);
    assert.deepEqual(periods.find(row => row.type === 302).upOrange, [11513, 14525]);
  });
  await test('published 2026-11-12 challenge periods load through real offline consumers', async () => {
    const h = harness('zh-Hans');
    const tower = h.load('service/TowerMetadataService').TowerMetadataService;
    await tower.preload();
    const now = Date.parse('2026-11-12T12:00:00+08:00');
    const abyss = tower.publishedPeriods().find(row => row.scheduleId === 124);
    assert.equal(abyss.name, '骇星之月');
    assert.equal(abyss.startTime, Date.parse('2026-10-16T04:00:00+08:00'));
    assert.equal(abyss.endTime, Date.parse('2026-11-16T03:59:59+08:00'));
    assert.ok(abyss.startTime < now && now < abyss.endTime);
    assert.equal(abyss.hasRecord, false);
    const preview = tower.preview(abyss);
    assert.deepEqual(preview.floors.map(row => row.index), [12, 11, 10, 9]);
    assert.ok(preview.floors.every(row => row.levels.length === 3));
    const { SpiralAbyssFloor } = h.load('model/SpiralAbyss');
    const played = SpiralAbyssFloor.fromJson({ index: 12, star: 2, levels: [{ index: 1, star: 2, battles: [] }] });
    const merged = tower.periodFloors(abyss.scheduleId, [played]);
    assert.deepEqual(merged.map(row => row.index), [12, 11, 10, 9]);
    assert.equal(merged[0].star, 2);
    assert.equal(merged[0].levels[0], played.levels[0]);
    assert.equal(merged[0].levels[1].hasRecord, false);
    assert.equal(merged[1].hasRecord, false);
    assert.equal(played.levels.length, 1, 'displaying published rooms must preserve the API record');
    assert.match(tower.buffOf(124).description, /每2秒/);
    assert.deepEqual(tower.floorDisorders(124, 12, 1), ['角色的星烁反应造成的伤害提升75%。']);
    const waves = tower.wavesOf(124, 12, 1);
    assert.equal(waves.monsterLevel, 94);
    assert.equal(waves.upper[0].monsters[0].icon, 'UI_MonsterIcon_Volkodlak_Greyhound_Furiosa');
    assert.equal(waves.lower[0].monsters[0].icon, 'UI_MonsterIcon_Invoker_Archdeacon');
    assert.equal(waves.lower.flatMap(row => row.monsters).length, 3);
    const theater = (await h.wiki.getRoleCombatSchedules()).find(row => row.id === 31);
    assert.deepEqual(theater.elements, [2, 4, 8]);
    assert.deepEqual(theater.specialAvatars, [10000035, 10000150, 10000143, 10000124]);
    assert.deepEqual(theater.initialAvatars, [10000060, 10000121, 10000120, 10000031, 10000030, 10000100]);
    assert.ok(theater.begin < now && now < theater.end);
    const hard = h.load('service/HardChallengeService').HardChallengeService;
    const stygian = (await hard.publishedPeriods()).find(row => row.scheduleId === 5269013);
    assert.equal(stygian.name, '鲸波之役');
    assert.equal(stygian.startTime, Date.parse('2026-11-11T10:00:00+08:00'));
    assert.equal(stygian.endTime, Date.parse('2026-12-23T09:59:59+08:00'));
    assert.ok(stygian.startTime < now && now < stygian.endTime);
    assert.equal(stygian.hasRecord, false);
  });
  await test('7.2 achievements add real IDs without changing existing archive progress', async () => {
    const h = harness('zh-Hans');
    const service = h.load('service/AchievementService').AchievementService;
    const record = { achId: 80101, status: 3, current: 1, timestamp: 123 };
    h.state.records.set(record.achId, record);
    const categories = await service.getCategories();
    const entries = categories.flatMap(row => row.entries);
    assert.equal(entries.length, 1909);
    assert.equal(new Set(entries.map(row => row.id)).size, 1909);
    assert.equal(entries.filter(row => row.ver === '7.2').length, 55);
    assert.equal(categories.find(row => row.id === 73).name, '至冬·冰与苍星的圣都·其之二');
    assert.equal(categories.find(row => row.id === 74).name, '浮涌的阴影之地·其之二');
    assert.equal(categories.find(row => row.id === 70).name, '浮涌的阴影之地·其之一');
    assert.equal((await service.getOverallStats(1)).done, 1);
    assert.equal(h.state.records.get(80101), record);
  });
  await test('monster resistances use display order for both legacy and refreshed compact storage', async () => {
    const h = harness('zh-Hans');
    const monsters = await h.wiki.getMonsters();
    assert.equal(monsters.length, 572);
    const cryo = monsters.find(row => row.describeId === 60201);
    assert.deepEqual(cryo.subHurts, [0.1, 0.1, 0.1, 0.1, 0.7, 0.1, 0.1, 0.3]);
    for (const id of [901, 51329, 51330, 51331, 51346, 51352, 51354, 51371, 51372, 63107, 63108, 80218]) {
      const monster = monsters.find(row => row.describeId === id);
      assert.ok(monster?.name && monster.icon && monster.growCurves.length > 0);
    }
    const tower = h.load('service/TowerMetadataService').TowerMetadataService;
    await tower.preload();
    const normalized = tower.toWaveViews([{ Type: 1, Monsters: [
      { Id: 30606, Count: 1 }, { Id: 40632, Count: 1 }, { Id: 60404, Count: 1 }, { Id: 28021302, Count: 1 },
    ] }], 90)[0].monsters;
    assert.equal(normalized.length, 4);
    assert.equal(normalized[0].icon, 'UI_MonsterIcon_Fatuus_Escadron_Wind');
    assert.equal(normalized[1].icon, 'UI_MonsterIcon_MachinaIustitia_Pylon');
    assert.ok(normalized.every(row => row.icon.length > 0));
  });
  await test('backpack reference values and descriptions are keyed by identity in all 15 installed languages',async()=>{
    const h=harness();
    const attributes=JSON.parse(fs.readFileSync(path.join(rawfile,'backpack/attributes.json'),'utf8'));
    assert.equal(Object.keys(attributes.main).length,66);assert.equal(Object.keys(attributes.levels).length,101);
    assert.equal(Object.keys(attributes.pieces).length,66);assert.deepEqual(attributes.pieces['15009'],[1]);
    assert.deepEqual(attributes.pieces['15000'],[3,5]);
    for(const locale of locales){
      h.state.locale=locale;
      const labels=attributes.labels[locale];
      assert.ok(labels.effect.includes('{0}'));
      for(const property of Object.values(attributes.main))assert.ok(labels.properties[property],locale+' '+property);
      const layer=json('locale_'+locale+'.json').files;
      const materials=JSON.parse(fs.readFileSync(path.join(rawfile,'backpack/materials',locale+'.json'),'utf8'));
      const names=layer['material_meta.json'];
      assert.equal(Object.keys(materials).length,names.length,locale);
      for(const row of names){
        const entry=materials[row.id];assert.ok(entry,locale+' '+row.id);
        if(row.description)assert.equal(entry.text,'','already bundled main layer description is not duplicated');
      }
      assert.ok(materials[104003].type);assert.ok(materials[104003].text || names.find(row=>row.id===104003).description);
      for(const [table,id] of [['Reliquary.json',75544],['ReliquarySet.json',15001]]){
        const values=await h.localized.itemDescriptions(table,id,locale);assert.ok(values[0]?.length>0,locale+' '+table);
        if(table==='ReliquarySet.json')assert.equal(values.length,2);
      }
    }
    const {GameTextCatalog:Catalog}=h.load('model/GameTextCatalog');
    const pack=rows=>JSON.stringify({schema:1,locale:'en',files:{'ReliquarySet.json':rows}});
    const base=Catalog.parse(pack([{SetId:7,Descriptions:['first','second']}]),'en');
    const overlay=Catalog.parse(pack([{SetId:7,Descriptions:['','replacement']}]),'en',base);
    const values=overlay.itemDescriptions('ReliquarySet.json',7);assert.deepEqual(Array.from(values),['first','replacement']);
    values[0]='mutated';
    assert.equal(overlay.itemDescriptions('ReliquarySet.json',7)[0],'first');
    assert.equal(overlay.itemDescriptions('ReliquarySet.json',8).length,0);
  });
  await test('monster DisplayItem drops use real relic-set names in all languages without entering the material catalog', async () => {
    const h = harness();
    const optional = json('monster_drop_meta.json');
    assert.equal(optional.length, 21);
    for (const locale of locales) {
      h.state.locale = locale;
      const materials = await h.wiki.getMaterials();
      const drops = await h.wiki.getMonsterDrops();
      const names = await h.localized.names('ReliquarySet.json');
      for (const row of optional) {
        const item = drops.get(row.Id);
        assert.equal(item.n, names.get(row.SetId) || row.Name, `${locale}: ${row.Id}`);
        assert.equal(item.i, row.Icon);assert.equal(item.r, row.RankLevel);assert.equal(item.canonicalName,row.Name);
        assert.equal(materials.has(row.Id),false);
        assert.ok(fs.existsSync(path.join(rawfile,'icons/RelicIcon',item.i+'.png')));
      }
      const monsters = await h.wiki.getMonsters();
      for (const id of new Set(monsters.flatMap(row => row.drops))) assert.ok(drops.get(id)?.n, `${locale}: drop ${id}`);
    }
    assert.ok(h.state.reads.includes('metadata/monster_drop_meta.json'));
  });
  await test('optional monster display table uses bundled data for old snapshots and material drops survive a missing optional file', async () => {
    const h = harness('en');
    const drops = await h.wiki.getMonsterDrops();
    assert.equal(drops.get(400089).n, "Gladiator's Finale");
    const missing = harness('en');missing.state.missing.add('metadata/monster_drop_meta.json');
    const fallback = await missing.wiki.getMonsterDrops();
    assert.equal(fallback.get(202).n,'Mora');assert.equal(fallback.has(400089),false);
    assert.equal((await missing.wiki.getMaterials()).has(400089),false);
  });
  await test('rapid slider changes share the five base-value tables and preserve promotion boundaries', async () => {
    const h = harness('zh-Hans');
    const service = h.load('service/BaseValueService').BaseValueService;
    const avatar = (await h.wiki.getAvatars()).find(row => row.id === 10000046);
    const weapon = (await h.wiki.getWeapons()).find(row => row.id === 11302);
    const monster = (await h.wiki.getMonsters()).find(row => row.describeId === 101);
    const results = await Promise.all(Array.from({length: 24}, (_, index) => {
      const level = 20 + Math.floor(index / 2);
      const promoted = index % 2 === 1;
      return Promise.all([
        service.avatarBaseValues(avatar, level, promoted),
        service.weaponBaseValues(weapon.growCurves, weapon.promoteId, 90, level, promoted),
        service.monsterBaseValues(monster.growCurves, monster.hpBase, monster.attackBase, monster.defenseBase, level),
      ]);
    }));
    assert.ok(results[1][0].hp > results[0][0].hp);
    assert.ok(results[1][1].attack > results[0][1].attack);
    assert.equal(results[0][2].hp, results[1][2].hp);
    assert.deepEqual(results[2], results[3], 'promotion has no extra effect at level 21');
    assert.equal(service.promoteLevel(70, 70, true), 4);
    for (const table of ['AvatarCurve', 'AvatarPromote', 'WeaponCurve', 'WeaponPromote', 'MonsterCurve']) {
      assert.equal(h.state.reads.filter(name => name === 'metadata/' + table + '.json').length, 1, table);
    }
  });
  await test('failed curve and promotion reads do not poison later requests', async () => {
    const h = harness('zh-Hans');
    const service = h.load('service/BaseValueService').BaseValueService;
    const weapon = (await h.wiki.getWeapons()).find(row => row.id === 11302);
    const calculate = () => service.weaponBaseValues(weapon.growCurves, weapon.promoteId, 90, 90, true);
    h.state.missing.add('metadata/WeaponCurve.json');
    const errors = await Promise.allSettled([calculate(), calculate()]);
    assert.ok(errors.every(result => result.status === 'rejected'));
    h.state.missing.clear();
    h.state.remote.set('metadata/WeaponPromote.json', '[]');
    await assert.rejects(calculate(), /突破属性为空/);
    h.state.remote.clear();
    assert.equal((await calculate()).attack, 401);
    for (const file of ['WeaponPromote.json', 'WeaponCurve.json']) {
      assert.equal(h.state.reads.filter(name => name === 'metadata/' + file).length, file === 'WeaponCurve.json' ? 2 : 1);
    }
  });
  await test('monster level 110 uses the packaged curve and reproduces the reference slime stats', async () => {
    const h=harness('zh-Hans');const monster=(await h.wiki.getMonsters()).find(row=>row.describeId===101);
    const values=await h.load('service/BaseValueService').BaseValueService.monsterBaseValues(
      monster.growCurves,monster.hpBase,monster.attackBase,monster.defenseBase,110);
    assert.deepEqual([values.hp,values.atk,values.def],[42802,1742,1050]);
  });
  console.log(`PASS: ${count} game metadata localization suites`);
})().catch(error => { console.error(error); process.exitCode = 1; });
