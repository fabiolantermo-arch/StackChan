// «Vita a riposo» as Looi (owner, 28 Nov 2026, among the things of Looi to bring here; Looi's runtime/idle-life.ts and
// playIdleScene in store.ts, read only): when nobody uses the robot it now and then does something by itself — looks
// around, yawns, wiggles, sways as if humming, stretches — and at night, after a long quiet, it falls asleep until
// someone uses it again. Looi's scenes are silent (a face and a movement): so are these.
// Here only what and when, and the head's steps (mod.js plays them as a local gesture: the same checks and the dances'
// ±10°); pure. Times: the robot's clock (mod.js clock.now()). `hour`: the local hour, undefined without the network's
// time (then it is never night).
export const IDLE={
  firstMs:60000,        // the first scene after this long with nobody using the robot (Looi: 60 s)
  minGapMs:60000,       // then one every 60–150 s, at random (Looi)
  maxGapMs:150000,
  sleepAfterMs:600000,  // at night, after 10 minutes of quiet, asleep (Looi)
  nightFrom:23,nightTo:7,
};
export const IDLE_SCENES=['look_around','yawn','wiggle','hum','stretch'];
// How each scene looks: the head's steps around where it is (yaw left +, pitch up −, degrees; within the dances' ±10°),
// and the face for `faceMs`: eyes 0…1, mouth 0…1, emotion 3 the happy face. Looi: eyes left, right, up and back
// (look_around); the yawning face 2.6 s; the happy face and the body wiggling 1.8 s; «music_vibe» 3.2 s (here the
// happy face swaying, eyes half closed); a relieved sigh with the head up 2.4 s (here the eyes closed).
export const IDLE_LOOKS={
  look_around:{steps:[{yaw:10,pitch:0,durationMs:900},{yaw:-10,pitch:0,durationMs:900},{yaw:0,pitch:-10,durationMs:700},{yaw:0,pitch:0,durationMs:500}]},
  yawn:{steps:[{yaw:0,pitch:-6,durationMs:900},{yaw:0,pitch:-6,durationMs:1200},{yaw:0,pitch:0,durationMs:500}],face:{eyes:.3,mouth:.8,emotion:0},faceMs:2600},
  wiggle:{steps:[{yaw:8,pitch:0,durationMs:250},{yaw:-8,pitch:0,durationMs:250},{yaw:8,pitch:0,durationMs:250},{yaw:-8,pitch:0,durationMs:250},{yaw:0,pitch:0,durationMs:300}],face:{eyes:1,mouth:0,emotion:3},faceMs:1800},
  hum:{steps:[{yaw:5,pitch:-3,durationMs:500},{yaw:-5,pitch:-3,durationMs:500},{yaw:5,pitch:-3,durationMs:500},{yaw:-5,pitch:-3,durationMs:500},{yaw:0,pitch:0,durationMs:500}],face:{eyes:1,mouth:0,emotion:3},faceMs:3200},
  stretch:{steps:[{yaw:0,pitch:-10,durationMs:800},{yaw:0,pitch:-10,durationMs:900},{yaw:0,pitch:0,durationMs:600}],face:{eyes:0,mouth:0,emotion:0},faceMs:2400},
};

export class IdleLife{
  constructor(now,random=Math.random,limits=IDLE){this.l=limits;this.random=random;this.lastScene=null;this.sleeping=false;this.faceUntil=undefined;this.playingUntil=-Infinity;this.activity(now);}
  // Someone did something (a conversation, a touch, the iPhone, a gesture): the count starts again, a scene not yet
  // started is dropped, and it wakes up.
  activity(now){this.lastActivityAt=now;this.nextSceneAt=now+this.l.firstMs;this.sleeping=false;this.pending=undefined;}
  get asleep(){return this.sleeping;}
  night(hour){return Number.isInteger(hour)&&(hour>=this.l.nightFrom||hour<this.l.nightTo);}
  // Every turn of the loop. busy: something is going on (it counts as activity). watched: someone is in sight (the
  // robot's camera saw a face in the last 30 s): the scenes are for him, and with nobody the head stays still as the
  // owner asked on 9 Nov 2026 (no glances on its own); the count goes on. The scene to play now, or null:
  // {name, steps, face, faceMs}; {name:'sleep'} once when it falls asleep. A scene the head could not start yet (a pose
  // on its way) comes back at every turn for 2 s, until started(); then it is dropped.
  tick(now,{busy=false,hour,watched=true}={}){
    if(!Number.isFinite(now))return null;
    if(busy){this.activity(now);return null;}
    if(this.sleeping||!watched)return null;
    if(this.pending){if(now<this.pending.until)return this.pending.scene;this.pending=undefined;}
    const night=this.night(hour);
    if(night&&now-this.lastActivityAt>=this.l.sleepAfterMs){this.sleeping=true;return {name:'sleep'};}
    if(now<this.nextSceneAt)return null;
    const choices=IDLE_SCENES.filter(scene=>scene!==this.lastScene&&(!night||scene!=='wiggle'));
    const name=choices[Math.min(choices.length-1,Math.floor(this.random()*choices.length))];
    this.lastScene=name;
    this.nextSceneAt=now+this.l.minGapMs+this.random()*(this.l.maxGapMs-this.l.minGapMs);
    const scene={name,...IDLE_LOOKS[name]};this.pending={scene,until:now+2000};
    return scene;
  }
  // The head took the scene: its face from now, and until it ends its own gesture is not activity.
  started(now){
    const scene=this.pending?.scene;this.pending=undefined;if(!scene)return;
    const moving=scene.steps.reduce((sum,step)=>sum+step.durationMs,0)+800;
    this.playingUntil=now+Math.max(moving,scene.faceMs??0);if(scene.face)this.faceUntil=now+scene.faceMs;
  }
  playing(now){return now<this.playingUntil;}
  // Once, when the face of a scene has had its time: mod.js puts the face back.
  faceDone(now){if(this.faceUntil===undefined||now<this.faceUntil)return false;this.faceUntil=undefined;return true;}
}
