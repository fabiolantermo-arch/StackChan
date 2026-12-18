// «Quando sbadiglio io, sbadiglia anche lui» (yawn-watch.js, owner 27 Nov 2026, as Looi).
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {YawnWatch,YAWN} from './yawn-watch.js';

// One sample every 200 ms, as the iPhone sends them; gives the times of the yawns seen.
const feed=(w,mouths,from=0)=>{const seen=[];mouths.forEach((m,i)=>{const t=from+i*200;if(w.sample(t,m))seen.push(t);});return seen;};
const quiet=n=>Array(n).fill(.05),open=n=>Array(n).fill(.8);

test('a mouth wide open and held is a yawn, once',()=>{
  const w=new YawnWatch();
  const seen=feed(w,[...quiet(6),...open(15)]);
  assert.equal(seen.length,1,'one yawn for one long opening');
  assert.ok(seen[0]>=6*200+YAWN.holdMs&&seen[0]<=6*200+YAWN.holdMs+200,`seen after it was held: ${seen[0]}`);
});
test('talking or laughing opens the mouth only for a moment: no yawn',()=>{
  const w=new YawnWatch();
  const talk=[...quiet(6)];for(let i=0;i<40;i++)talk.push(i%3===0?.75:.3);
  assert.deepEqual(feed(w,talk),[]);
  assert.deepEqual(feed(new YawnWatch(),[...quiet(6),.8,.8,.8,.2,.8,.8,.8,.2]),[],'shorter than holdMs each time');
});
test('a mouth always a little open is the reference: only well beyond it counts',()=>{
  const w=new YawnWatch();
  assert.deepEqual(feed(w,[...Array(6).fill(.35),...Array(10).fill(.62)]),[],'0.62 is not 0.35 beyond 0.35');
  assert.equal(feed(new YawnWatch(),[...Array(6).fill(.35),...Array(10).fill(.75)]).length,1);
  assert.deepEqual(feed(new YawnWatch(),[...quiet(2),...open(10)]),[],'open from the start: that is the reference, nothing');
});
test('another yawn only after the mouth closed and againMs passed; a gap in the samples starts the count again',()=>{
  const w=new YawnWatch();
  const first=feed(w,[...quiet(6),...open(10),...quiet(3),...open(10)]);
  assert.equal(first.length,1,'too soon for a second one');
  const later=feed(w,[...quiet(3),...open(10)],first[0]+YAWN.againMs+1000);
  assert.equal(later.length,1,'closed, and later: a second yawn');
  const g=new YawnWatch();feed(g,quiet(6));
  assert.equal(g.sample(2000,.8),false);assert.equal(g.sample(2000+YAWN.gapMs+100,.8),false,'a gap: counted from here');
  let t=2000+YAWN.gapMs+100,seen=false;for(;t<2000+YAWN.gapMs+100+YAWN.holdMs;)seen=g.sample(t+=200,.8)||seen;
  assert.equal(seen,true,'held from there: a yawn');
  assert.equal(new YawnWatch().sample(NaN,.8),false);
});
test('the iPhone names the yawn (29 Nov 2026, «Quando sbadiglio però non fa il suono»): one yawn when it begins, whatever the pace of the samples; not again within againMs',()=>{
  const w=new YawnWatch();
  assert.equal(w.named(0,'neutral'),false);assert.equal(w.named(1500,'yawn'),true,'the first «yawn», even 1.5 s after the sample before');
  assert.equal(w.named(1700,'yawn'),false,'the same yawn going on');assert.equal(w.named(3000,'neutral'),false);
  assert.equal(w.named(4000,'yawn'),false,'another one too soon');assert.equal(w.named(5000,'neutral'),false);
  assert.equal(w.named(1500+YAWN.againMs+1,'yawn'),true,'and after againMs');
  assert.equal(new YawnWatch().named(0,'laugh'),false,'a laugh is no yawn');
});
