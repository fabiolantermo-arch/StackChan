// «Vita a riposo» as Looi (idle-life.js, 28 Nov 2026): Looi's own cases (tests/idle-life.node.ts), and the robot's.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {IdleLife,IDLE,IDLE_SCENES,IDLE_LOOKS} from './idle-life.js';

const day={hour:15},night={hour:23};
const started=(life,now,options=day)=>{const scene=life.tick(now,options);if(scene&&scene.name!=='sleep')life.started(now);return scene;};

test('by day, after a minute with nobody using it, a scene, then it waits; never the same twice in a row',()=>{
  const life=new IdleLife(0,()=>0);
  assert.equal(life.tick(30000,day),null);
  const first=started(life,IDLE.firstMs);assert.equal(first.name,'look_around');
  assert.equal(life.tick(IDLE.firstMs+1000,day),null,'not two scenes in a row');
  const second=started(life,IDLE.firstMs+61000);assert.ok(second&&second.name!==first.name,'not the same scene again');
});
test('whoever uses it starts the count again',()=>{
  const life=new IdleLife(0,()=>.5);
  life.activity(50000);assert.equal(life.tick(IDLE.firstMs,day),null);
  assert.ok(life.tick(50000+IDLE.firstMs,day));
  const busy=new IdleLife(0,()=>.5);assert.equal(busy.tick(IDLE.firstMs,{...day,busy:true}),null);assert.equal(busy.tick(IDLE.firstMs+1000,day),null,'busy counts as activity');
});
test('at night, after a long quiet, asleep until someone uses it; no wiggle at night; without the network\'s time never night',()=>{
  const life=new IdleLife(0,()=>.99);
  for(let t=IDLE.firstMs;t<IDLE.sleepAfterMs;t+=IDLE.maxGapMs){const scene=started(life,t,night);if(scene)assert.notEqual(scene.name,'wiggle');}
  assert.deepEqual(life.tick(IDLE.sleepAfterMs,night),{name:'sleep'});assert.equal(life.asleep,true);
  assert.equal(life.tick(IDLE.sleepAfterMs+200000,night),null);
  life.activity(IDLE.sleepAfterMs+300000);assert.equal(life.asleep,false);
  assert.equal(new IdleLife(0,()=>0).tick(IDLE.sleepAfterMs,{hour:undefined})?.name,'look_around','no hour: a scene, not sleep');
  assert.equal(new IdleLife(0).night(6),true);assert.equal(new IdleLife(0).night(7),false);assert.equal(new IdleLife(0).night(22),false);
});
test('nobody in sight: no scene (the head stays still, owner 9 Nov 2026); a scene the head could not start comes back for 2 s',()=>{
  const life=new IdleLife(0,()=>0);
  assert.equal(life.tick(IDLE.firstMs,{...day,watched:false}),null);
  const scene=life.tick(IDLE.firstMs+100,day);assert.equal(scene.name,'look_around');
  assert.equal(life.tick(IDLE.firstMs+1000,day),scene,'not started: the same scene again');
  assert.equal(life.tick(IDLE.firstMs+2200,day),null,'after 2 s dropped');
});
test('a scene\'s own gesture is not activity while it plays; its face is put back once, when its time is over',()=>{
  const life=new IdleLife(0,()=>.3);const scene=started(life,IDLE.firstMs);
  assert.equal(scene.name,'yawn');assert.equal(life.playing(IDLE.firstMs+1000),true);
  assert.equal(life.faceDone(IDLE.firstMs+1000),false);assert.equal(life.faceDone(IDLE.firstMs+scene.faceMs),true);assert.equal(life.faceDone(IDLE.firstMs+scene.faceMs+100),false);
  assert.equal(life.playing(IDLE.firstMs+60000),false);
});
test('every scene stays within the dances\' ±10° and ends where it began; silent',()=>{
  for(const name of IDLE_SCENES){
    const look=IDLE_LOOKS[name];
    for(const step of look.steps)assert.ok(Math.abs(step.yaw)<=10&&step.pitch<=0&&step.pitch>=-10&&step.durationMs>=250,`${name} ${JSON.stringify(step)}`);
    assert.deepEqual([look.steps.at(-1).yaw,look.steps.at(-1).pitch],[0,0],name);assert.equal(look.sound,undefined);
  }
});
