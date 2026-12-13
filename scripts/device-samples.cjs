// Offline device fixtures only. No user directories, account tables or external source database are read.
const fs = require('node:fs');
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');

const windowsBusinessTables = `
    CREATE TABLE __EFMigrationsHistory(MigrationId TEXT PRIMARY KEY,ProductVersion TEXT);
    CREATE TABLE gacha_archives(InnerId TEXT PRIMARY KEY,Uid TEXT NOT NULL,IsSelected INTEGER DEFAULT 0);
    CREATE TABLE gacha_items(InnerId TEXT PRIMARY KEY,ArchiveId TEXT,GachaType INTEGER,QueryType INTEGER,
      Id INTEGER,ItemId INTEGER,Time TEXT);
    CREATE TABLE beyond_gacha_items(InnerId TEXT PRIMARY KEY,ArchiveId TEXT,GachaType INTEGER,QueryType INTEGER,
      Id INTEGER,ItemId INTEGER,Time TEXT,ScheduleId INTEGER,IsUp INTEGER);
    CREATE TABLE achievement_archives(InnerId TEXT PRIMARY KEY,Name TEXT NOT NULL,IsSelected INTEGER DEFAULT 0);
    CREATE TABLE achievements(InnerId TEXT PRIMARY KEY,ArchiveId TEXT,Id INTEGER,Current INTEGER,Status INTEGER,Time TEXT);
    CREATE TABLE cultivate_projects(InnerId TEXT PRIMARY KEY,Name TEXT,ServerTimeZoneOffset TEXT,IsSelected INTEGER DEFAULT 0);
    CREATE TABLE cultivate_entries(InnerId TEXT PRIMARY KEY,ProjectId TEXT,Type INTEGER,Id INTEGER);
    CREATE TABLE cultivate_entry_level_informations(InnerId TEXT PRIMARY KEY,EntryId TEXT,AvatarLevelFrom INTEGER,
      AvatarLevelTo INTEGER, AvatarIsPromoting INTEGER, SkillALevelFrom INTEGER,SkillALevelTo INTEGER,
      SkillELevelFrom INTEGER,SkillELevelTo INTEGER,SkillQLevelFrom INTEGER,SkillQLevelTo INTEGER,
      WeaponLevelFrom INTEGER,WeaponLevelTo INTEGER,WeaponIsPromoting INTEGER);
    CREATE TABLE cultivate_items(InnerId TEXT PRIMARY KEY,EntryId TEXT,ItemId INTEGER,Count INTEGER,IsFinished INTEGER);
    CREATE TABLE inventory_items(InnerId TEXT PRIMARY KEY,ProjectId TEXT,ItemId INTEGER,Count INTEGER);
    CREATE TABLE spiral_abysses(InnerId TEXT PRIMARY KEY,Uid TEXT,ScheduleId INTEGER,SpiralAbyss TEXT);
    CREATE TABLE avatar_infos(InnerId TEXT PRIMARY KEY,Uid TEXT,Info2 TEXT,RefreshTime TEXT);
    CREATE TABLE role_combats(InnerId TEXT PRIMARY KEY,Uid TEXT,ScheduleId INTEGER,RoleCombatData TEXT);
    CREATE TABLE hard_challenges(InnerId TEXT PRIMARY KEY,Uid TEXT,ScheduleId INTEGER,HardChallengeData TEXT);
    CREATE TABLE backpack_archives(InnerId TEXT PRIMARY KEY,Name TEXT,IsSelected INTEGER DEFAULT 0);
    CREATE TABLE backpack_reliquary_score_config(InnerId TEXT PRIMARY KEY,PresetKey INTEGER,Name TEXT,IsActive INTEGER,
      CritWeight REAL,CritHurtWeight REAL,AttackPercentWeight REAL,ChargeEfficiencyWeight REAL,
      ElementalMasteryWeight REAL,HpPercentWeight REAL,DefensePercentWeight REAL);
    CREATE TABLE avatar_reliquary_score_setting(AvatarId INTEGER PRIMARY KEY,Algorithm INTEGER,PresetKey INTEGER,ConfigId TEXT);
    CREATE TABLE backpack_items(InnerId TEXT PRIMARY KEY,ArchiveId TEXT,ItemId INTEGER,Guid INTEGER,Count INTEGER,
      Level INTEGER,PromoteLevel INTEGER,RefinementRank INTEGER,MainPropId INTEGER,AppendPropIdListJson TEXT,
      IsLocked INTEGER,IsMarked INTEGER,PurchasedAppendPropIdListJson TEXT,DefiniteAppendPropIdListJson TEXT,EquippedAvatarId INTEGER);
`;

function createDeviceSamples(directory) {
  const schema = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/data/db/WindowsSchema.ets'), 'utf8');
  const history = [...schema.matchAll(/^    '(\d{14}_\w+)',/gm)].slice(0, 47).map(m => m[1]);
  if (history.length !== 47 || history.at(-1) !== '20260925133234_AddAvatarReliquaryScoreSetting') {
    throw Error('Unexpected migration history');
  }
  // Exclusively create the destination. Never replace a real database or reuse a stale journal.
  fs.mkdirSync(directory);
  const database = path.join(directory, 'PortSample.db');
  const inventory = path.join(directory, 'PortInventory.json');
  const id = n => '10000000-2222-4333-8444-' + String(n).padStart(12, '0');
  const uid = '199900001';
  const when = '2026-01-01 14:00:00+08:00';
  const db = new DatabaseSync(database);
  try {
    db.exec(windowsBusinessTables);
    const migration = db.prepare('INSERT INTO __EFMigrationsHistory VALUES (?,?)');
    for (const name of history) migration.run(name, '9.0.0');
    db.prepare('INSERT INTO gacha_archives(InnerId,Uid) VALUES(?,?)').run(id(1),uid);
    const wish = db.prepare('INSERT INTO gacha_items VALUES (?,?,?,?,?,?,?)');
    for (let i=0;i<3;i++) wish.run(id(100+i),id(1),400,301,8000000000000000001n+BigInt(i),10000046,when);
    db.prepare('INSERT INTO achievement_archives(InnerId,Name) VALUES(?,?)').run(id(2),'Port Test');
    const achievement = db.prepare('INSERT INTO achievements VALUES(?,?,?,?,?,?)');
    for (let i=0;i<5;i++) achievement.run(id(200+i),id(2),80001+i,1,i%3+1,when);
    db.prepare('INSERT INTO cultivate_projects(InnerId,Name,ServerTimeZoneOffset) VALUES(?,?,?)')
      .run(id(3),'Port Project','08:00:00');
    db.prepare('INSERT INTO inventory_items VALUES(?,?,?,?)').run(id(31),id(3),104003,23);
    db.prepare('INSERT INTO backpack_archives(InnerId,Name) VALUES(?,?)').run(id(4),'Port Bag');
    db.prepare("INSERT INTO backpack_items VALUES(?,?,104003,1,9,0,0,0,0,'[]',0,0,'[]','[]',0)").run(id(41),id(4));
    db.prepare('INSERT INTO avatar_infos VALUES (?,?,?,?)').run(id(5),uid,
      JSON.stringify({base:{id:10000046,name:'Port Test',level:20},relics:[]}),when);
    db.prepare('INSERT INTO spiral_abysses VALUES (?,?,?,?)').run(id(6),uid,7777,
      JSON.stringify({schedule_id:7777,start_time:1735689600,end_time:1738367999,is_unlock:true,
        total_star:9,max_floor:'9-3',floors:[]}));
  } finally { db.close(); }
  // A four-byte character starts at the last byte of the first 256 KiB decoder chunk.
  const prefix = '{"padding":"';
  const text = prefix + 'x'.repeat(262143-prefix.length) + '🌸' + 'y'.repeat(270000) +
    '","info":{"uiif_version":"v1.0","uid":"' + uid + '"},"list":[{"itemId":104003,"material":{"count":"5"}},' +
    '{"itemId":"104002","material":{"count":0}},{"itemId":11501,"equip":{"weapon":{}}}]}';
  fs.writeFileSync(inventory, text, {flag:'wx'});
  // UIAF preview spanning more than one read chunk. No ID exists in the bundled game catalog.
  const achievements = path.join(directory, 'PortAchievement.json');
  const info = {export_app:'Port Sample',export_app_version:'2.0.1.0',export_timestamp:1767225600,uiaf_version:'v1.1'};
  const list = Array.from({length:6001}, (_, i) => ({
    id:4294967295-i,current:i,status:i%3+1,timestamp:1767225600-i,
  }));
  fs.writeFileSync(achievements, JSON.stringify({info,list}), {flag:'wx'});
  // Distinct namespaces may use the same wish ID. Eight archives also exercise off-screen UID selection.
  const wishes = path.join(directory, 'PortWishes.json');
  const app = {version:'v4.2',export_app:'Port Sample',export_app_version:'2.0.1.0',export_timestamp:1767225600};
  const common = '8000000000000000001';
  const hk4e = Array.from({length:8}, (_, i) => ({
    uid:String(199900001+i),timezone:8,list:[{id:common,gacha_type:'400',uigf_gacha_type:'301',item_id:'10000046',
      count:'1',rank_type:'5',time:'2026-01-01 08:00:00',name:'Port Sample'}],
  }));
  const hk4e_ugc = [{uid,timezone:8,list:[{id:common,op_gacha_type:'1000',item_id:'10001',rank_type:'4',schedule_id:'7',
    time:'2026-01-01 08:00:00',item_name:'Sample UGC'}]}];
  fs.writeFileSync(wishes, JSON.stringify({info:app,hk4e,hk4e_ugc}), {flag:'wx'});
  return {database, inventory, achievements, wishes};
}

if (require.main === module) {
  if (process.argv.length !== 3) throw Error('Specify a new directory for synthetic files');
  console.log(createDeviceSamples(path.resolve(process.argv[2])));
}
module.exports = { createDeviceSamples, windowsBusinessTables };
