const assert = require('node:assert/strict');
const { test } = require('node:test');
const { DatabaseSync } = require('node:sqlite');
const { createHash } = require('node:crypto');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const { createDeviceSamples } = require('../scripts/device-samples.cjs');
const { make } = require('./helpers/windows-archive.cjs');

test('regenerate the synthetic tablet files and preview all six business archives without any writes',async()=>{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'hutao-synthetic-'));
  const directory=path.join(root,'samples');
  const {database,inventory,achievements,wishes}=createDeviceSamples(directory);
  const digest=()=>createHash('sha256').update(fs.readFileSync(database)).digest('hex');
  const before=digest();
  const h=make(new DatabaseSync(database,{readOnly:true}));
  try{
    assert.throws(()=>createDeviceSamples(directory),{code:'EEXIST'});
    assert.equal(h.source.prepare("SELECT COUNT(*) n FROM sqlite_master WHERE name IN ('users','user_accounts')").get().n,0);
    assert.equal(h.source.prepare('SELECT COUNT(*) n FROM __EFMigrationsHistory').get().n,47);
    await h.choose();const m=h.model;
    assert.equal(m.issue,h.I.None);assert.equal(m.archives.length,6);
    const archives=m.archives.slice();
    assert.deepEqual(Array.from(archives,a=>a.kind),[h.K.Wishes,h.K.Achievements,h.K.Cultivation,h.K.Backpack,h.K.Characters,h.K.Abyss]);
    for(const a of archives){
      await m.prepare(a.key());assert.equal(m.issue,h.I.None,'archive '+a.kind);
      assert.equal(m.selected.key(),a.key());
      if(a.kind===h.K.Wishes)assert.equal(a.count,3);
      if(a.kind===h.K.Achievements){assert.equal(m.completed,3);assert.equal(a.count,5);}
      if(a.kind===h.K.Cultivation)assert.equal(a.extra,1);
      if(a.kind===h.K.Backpack){assert.equal(m.materials,1);assert.equal(m.canConfirm(),false);}
      m.cancel();
    }
    assert.equal(h.state.begins,0);assert.equal(digest(),before);
    const bytes=fs.readFileSync(inventory);assert.equal(bytes.length,532332);
    assert.equal(bytes.subarray(262143,262147).toString(),'🌸');
    const {InventoryFileCodec}=h.load('model/InventoryFile');
    const file=InventoryFileCodec.read(bytes.toString('utf8'));
    assert.equal(file.skipped,1);
    // The production codec runs in a VM context. Construct both array levels in the assertion's realm.
    assert.deepEqual(Array.from(InventoryFileCodec.counts(file),([id,count])=>[id,count]),[[104003,5],[104002,0]]);
    const uiaf=fs.readFileSync(achievements);
    assert.equal(uiaf.length,401086);
    assert.equal(createHash('sha256').update(uiaf).digest('hex'),'c3fbcab3cf1e718634c454bb1e1b46e45d5331e9ce1e05700955788867c2f0c7');
    const {UiafCodec,UiafSource,UiafCounts,UiafChanges,UiafImportStrategy}=h.load('model/AchievementData');
    const info=new UiafSource();
    const rows=UiafCodec.parse(uiaf.toString('utf8'),7,undefined,info);
    assert.equal(rows.length,6001);assert.equal(rows[0].achId,4294967295);assert.equal(rows.at(-1).current,6000);
    assert.equal(info.app,'Port Sample');assert.equal(info.exportedAt,1767225600);assert.equal(info.version,'v1.1');
    const counts=new UiafCounts(new Map(),new Set([80001,80002]));
    for(const row of rows)counts.add(row);
    const result=new UiafChanges();
    counts.project(UiafImportStrategy.Lazy,result);
    assert.equal(result.added,6001);assert.equal(result.unknownCount,6001);
    assert.equal(result.visibleDone,0);assert.equal(result.mergedDone,4000);
    const uigf=fs.readFileSync(wishes);
    assert.equal(uigf.length,2041);
    assert.equal(createHash('sha256').update(uigf).digest('hex'),'606b10a06ce1f64bf45572620c24a2d29388f3f30ff2e1ef76fda5293a5af62c');
    const {UigfCodec}=h.load('service/UigfCodec');
    const prepared=new UigfCodec().prepareImport(uigf.toString('utf8'));
    const preview=prepared.preview();
    assert.equal(preview.archiveCount,8);assert.equal(preview.totalCount,9);
    assert.equal(preview.archives[0].beyondCount,1);assert.equal(preview.archives[0].standardCount,1);
    assert.equal(preview.source.app,'Port Sample');assert.equal(preview.source.version,'v4.2');
    assert.deepEqual(Array.from(prepared.select([preview.uids[0]]).values(),list=>list.length),[2]);
    prepared.dispose();assert.equal(h.state.begins,0);
  }finally{
    h.close();
    fs.unlinkSync(wishes);
    fs.unlinkSync(achievements);
    fs.unlinkSync(inventory);fs.unlinkSync(database);
    fs.rmdirSync(directory);fs.rmdirSync(root);
  }
});
