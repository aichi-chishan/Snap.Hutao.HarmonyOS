const assert=require('node:assert/strict');
const {test}=require('node:test');
const {labels,resources}=require('./helpers/daily-note-labels.cjs');
const locales=['base','zh_Hans','zh_Hant','de','en','es','fr','id','it','ja','ko','pt','ru','th','tr','vi'];
const captured=new Date(2026,11,14,14,20,30).getTime();

test('the same snapshot renders localized notes and expiry states with valid native arguments',()=>{
  for(const locale of locales){
    const {DailyNote,DailyNoteLabels:L}=labels(locale);
    const text=resources(locale);
    const note=DailyNote.fromJson({current_resin:190,max_resin:200,resin_recovery_time:'600',
      current_home_coin:1200,max_home_coin:2400,home_coin_recovery_time:7200,
      daily_task:{finished_num:4,total_num:4,is_extra_task_reward_received:false},archon_quest_progress:{list:[{status:'StatusNotOpen'}]},
      expeditions:[{status:'Ongoing',remained_time:3662}],
      transformer:{obtained:true,recovery_time:{Day:1,Hour:1,Minute:1,Second:1}}});
    note.refreshTime=captured;
    const exp=note.expeditions[0],raw=note.rawJson;
    const key=name=>text('app.string.note_'+name);
    for(let slot=0;slot<5;slot++)assert.ok(L.block(slot).length);
    assert.equal(L.quest(note),key('quest_locked'));assert.equal(L.commission(note),key('task_unclaimed'));
    const prior=DailyNote.fromJson({finished_task_num:4,total_task_num:4});
    prior.refreshTime=captured;
    assert.equal(L.commission(prior,captured),text('app.string.widget_unverified'));
    assert.equal(L.commission(note,captured+86400000),text('app.string.widget_refresh'));
    assert.equal(L.refreshed(0,captured,true),key('not_refreshed'));
    for(const detail of [false,true]){
      assert.match(L.refreshed(captured,captured,detail),/12\.14 14:20:30/);
      assert.notEqual(L.refreshed(captured,captured,detail),L.refreshed(captured,captured+7200001,detail));
    }
    assert.match(L.resin(note,captured),/12\.14 14:30/);
    assert.equal(L.resin(note,captured+600000),key('estimated_full'));
    assert.equal(L.coin(note),'1200/2400');assert.match(L.coinRecovery(note,captured),/12\.14 16:20/);
    assert.equal(L.coinRecovery(note,captured+7200000),key('coin_estimate'));
    for(const [left,name,args] of [[90061,'days',[1,1,1]],[3661,'hours',[1,1]],[61,'minutes',[1]],[1,'seconds',[1]]]){
      const now=captured+(90061-left)*1000;
      assert.equal(L.cooldown(note,now),text('app.string.note_cooldown_'+name,...args));
      assert.equal(L.transformer(note,now),key('cooling'));
    }
    assert.equal(L.transformer(note,captured+90061000),key('estimated_ready'));
    assert.equal(L.cooldown(note,captured+90061000),key('refresh_check'));
    assert.equal(L.expedition(exp,captured,captured),text('app.string.note_expedition_time',1,1));
    assert.equal(L.expedition(exp,captured,captured+3659000),key('short_minute'));
    assert.equal(L.expedition(exp,captured,captured+3662000),key('estimated_done'));
    assert.equal(exp.isFinished(),false);assert.equal(note.rawJson,raw);
    note.transformer.reached=true;exp.status='Finished';
    assert.equal(L.transformer(note,captured),key('usable'));assert.equal(L.cooldown(note,captured),key('ready'));
    assert.equal(L.expedition(exp,captured,captured),text('app.string.ui_web_daily_note_attendance_reward_status_finished_non_reward'));
    const blank=DailyNote.fromJson({});
    assert.equal(L.quest(blank),key('no_quest'));assert.equal(L.commission(blank),key('no_commissions'));
    assert.equal(L.transformer(blank,captured),key('not_owned'));assert.equal(L.coin(blank),key('home_locked'));
    assert.equal(L.resin(blank,captured),text('app.string.ui_calendar_time_pending'));
  }
});

test('native resource keys distinguish different placeholders and state transitions within one snapshot',()=>{
  const {DailyNote,DailyNoteLabels:L}=labels('base',true);
  const note=DailyNote.fromJson({transformer:{obtained:true,recovery_time:{Second:10}}});
  note.refreshTime=captured;
  assert.notEqual(L.key(L.cooldown(note,captured)),L.key(L.cooldown(note,captured+1000)));
  assert.notEqual(L.key(L.transformer(note,captured)),L.key(L.transformer(note,captured+10000)));
  assert.equal(L.key('123/234'),'123/234');
});
