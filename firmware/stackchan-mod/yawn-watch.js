// «Quando sbadiglio io, sbadiglia anche lui» (owner, 27 Nov 2026: «prendi esempio da Looi»; Looi's face-mimic.ts).
// During the imitation the iPhone measures the face in the robot's video (RobotLive.swift RobotFaceDetector, about
// five times a second) and sends the mouth's opening, 0…1 (inner lips: height over width, /0.5). A yawn is the mouth
// wide open and held: speaking or laughing opens it only for a moment. As in Looi every face is different, so the
// first quiet samples make a reference and the mouth must open well beyond it.
// Pure: samples in, true once when a yawn is seen. Times are the robot's clock (mod.js clock.now()).
export const YAWN={
  quietSamples:5,   // the reference: the mouth's opening at rest (median of the first samples)
  wide:.6,          // wide open: at least this…
  above:.35,        // …and this much beyond the reference
  holdMs:800,       // held this long (one sample every 0.2 s: four or five in a row)
  gapMs:600,        // a sample missing longer than this starts the count again
  closeBelow:.3,    // after a yawn, the mouth must close again before another one counts…
  againMs:10000,    // …and not sooner than this
  lostMs:3000,      // no samples this long (the imitation stopped, someone else): a new reference
};

export class YawnWatch{
  constructor(limits=YAWN){this.l=limits;this.reset();this.lastName=undefined;}
  // An app that names the expression (RobotMimicExpression, 28 Nov 2026): its «yawn» is already a mouth wide open and
  // held, as the iPhone sees it, so the robot yawns when it begins, and not again before againMs (owner, 29 Nov 2026:
  // «Quando sbadiglio però non fa il suono»: the count on the mouth wanted 0.8 s of samples never 0.6 s apart, and the
  // iPhone sends the next one only after the robot's answer to the one before). true: a yawn, now.
  named(now,expression){
    const was=this.lastName;this.lastName=expression;
    if(expression!=='yawn'||was==='yawn'||!Number.isFinite(now)||now-this.yawnedAt<this.l.againMs)return false;
    this.yawnedAt=now;return true;
  }
  reset(){this.quiet=[];this.base=undefined;this.since=undefined;this.last=-Infinity;this.armed=true;this.yawnedAt=-Infinity;}
  // mouth 0…1. true: a yawn, now.
  sample(now,mouth){
    const l=this.l;
    if(!Number.isFinite(now)||!Number.isFinite(mouth))return false;
    if(now-this.last>l.lostMs){const at=this.yawnedAt;this.reset();this.yawnedAt=at;}
    const gap=now-this.last;this.last=now;
    if(this.base===undefined){
      this.quiet.push(mouth);
      if(this.quiet.length>=l.quietSamples){const sorted=[...this.quiet].sort((a,b)=>a-b);this.base=sorted[sorted.length>>1];}
      return false;
    }
    // The reference follows a closed mouth slowly (the light, the face turning a little), never an open one.
    if(mouth<this.base+.1)this.base=this.base*.95+mouth*.05;
    if(!this.armed){if(mouth<l.closeBelow)this.armed=true;return false;}
    const wide=mouth>=l.wide&&mouth>=this.base+l.above;
    if(!wide||gap>l.gapMs){this.since=wide?now:undefined;return false;}
    this.since??=now;
    if(now-this.since<l.holdMs||now-this.yawnedAt<l.againMs)return false;
    this.since=undefined;this.armed=false;this.yawnedAt=now;return true;
  }
}
