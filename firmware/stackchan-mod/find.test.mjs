// «Cerca la tazza» (find.js, 28 Nov 2026): view by view, one question a row, a check, back to the owner, the photo.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {FindRun,FIND,photoBand,captionText,captionLines,turnTo,ringPlan} from './find.js';

// Plays a search: every picture goes, the service answers `answers` in turn (one per question). Gives what was done.
// turns: with the rover; turned(step): how the body's turn went, [ok, degrees] (all of it by default).
function play(answers,{shots=()=>true,limit=400,turns=false,turned=step=>[true,step.degrees]}={}){
  const run=new FindRun('tazza',{yaw:5,pitch:-20},0,FIND,{turns}),done=[];let now=0,asked=0;
  for(let i=0;i<limit&&run.phase!=='done';i++){
    now+=300;const step=run.step(now,{settled:true});if(!step)continue;done.push(step);
    if(step.do==='shoot')run.shot(shots(step),now,step.id);
    if(step.do==='turn'){now+=3000;run.turned(...turned(step));}
    if(step.do==='ask')run.answer(answers[asked++]??{tile:null},now);
    if(step.do==='show')now+=FIND.showMs;
  }
  return {run,done,looks:done.filter(s=>s.do==='look'),now};
}

test('not there: both rows, five views each, one question a row, then back to the owner, nothing shown',()=>{
  const {done,looks}=play([]);
  assert.equal(done.filter(s=>s.do==='shoot').length,10);assert.equal(done.filter(s=>s.do==='ask').length,2);
  assert.deepEqual(looks.slice(0,5).map(s=>s.yaw),[80,40,0,-40,-80]);assert.ok(looks.slice(0,5).every(s=>s.pitch===0),'the desk first');
  assert.deepEqual(looks.slice(5,10).map(s=>[s.yaw,s.pitch]),[[-80,-35],[-40,-35],[0,-35],[40,-35],[80,-35]]);
  assert.deepEqual(looks.at(-1),{do:'look',yaw:5,pitch:-20},'back to where the owner was');
  assert.deepEqual(done.at(-1),{do:'end',found:false});assert.ok(!done.some(s=>s.do==='show'));
});
test('with the rover (owner, 29 Nov 2026, 15:28: «Sembra che giri solo la testa per cercare, usiamo anche il robot. Il rover.», chose the body turning a stop at a time, as Looi): a quarter turn at a time, the head a little to each side, the desk all round first, then higher on the way back',()=>{
  const {done,looks}=play([],{turns:true});
  assert.deepEqual(done.filter(s=>s.do==='turn').map(s=>s.degrees),[90,90,90,-90,-90,-90],'round at the desk, back higher: the body ends where it began');
  const views=looks.slice(0,16);assert.equal(done.filter(s=>s.do==='shoot').length,16);
  assert.deepEqual(views.map(s=>s.yaw),[25,-25,-25,25,25,-25,-25,25,25,-25,-25,25,25,-25,-25,25],'the head never crosses back between two stops');
  assert.ok(views.slice(0,8).every(s=>s.pitch===0)&&views.slice(8).every(s=>s.pitch===-35),'the desk all round first');
  const asks=done.filter(s=>s.do==='ask');assert.equal(asks.length,4,'one question every two stops: the quota counts one picture a question');assert.ok(asks.every(a=>a.views===4));
  // The order: two views, a turn, two views, the question, a turn…
  assert.deepEqual(done.slice(0,12).map(s=>s.do),['look','shoot','look','shoot','turn','look','shoot','look','shoot','ask','turn','look']);
  assert.deepEqual(done.slice(-2),[{do:'look',yaw:5,pitch:-20},{do:'end',found:false}],'facing the owner again: no turn back needed, the head to the owner');
  // Seen near where the body faces: the head turns to it. In the first stop's view, far to the right, asked at the
  // second stop (the body at 90°): the body turns back to it, the head straight; checked; back to the owner; shown.
  const near=play([{tile:2,x:.5,y:.5},{tile:0}],{turns:true});
  assert.deepEqual(near.done.filter(s=>s.do==='turn').map(s=>s.degrees),[90,-90],'no turn to it, only back to the owner');
  assert.deepEqual(near.looks[4],{do:'look',yaw:-25,pitch:0},'the head to it from where the body faces');
  const far=play([{tile:1,x:.9,y:.5},{tile:0}],{turns:true});
  const toward=-25+(.5-.9)*FIND.fov.x;
  assert.deepEqual(far.done.filter(s=>s.do==='turn').map(s=>Math.round(s.degrees)),[90,Math.round(toward-90),Math.round(-toward)],'to it, then back to the owner');
  assert.deepEqual(far.looks[4],{do:'look',yaw:0,pitch:0},'the body faces it, the head straight');
  assert.deepEqual(far.done.slice(-4).map(s=>s.do),['turn','look','show','end']);
  // Seen in the round higher up, behind: the shortest turn back, never more than half a turn.
  const behind=play([{tile:null},{tile:null},{tile:0,x:.5,y:.5},{tile:0}],{turns:true});
  assert.ok(behind.done.filter(s=>s.do==='turn').every(s=>Math.abs(s.degrees)<=180));
  assert.deepEqual(behind.done.slice(-3).map(s=>s.do),['look','show','end']);assert.equal(behind.run.away,0);
  // A turn stopped at 40° (lifted, the rover not answering): no more views, back by the 40° it did turn.
  const cut=play([],{turns:true,turned:step=>step.degrees===90?[false,40]:[true,step.degrees]});
  assert.deepEqual(cut.done.filter(s=>s.do==='turn').map(s=>s.degrees),[90,-40]);assert.equal(cut.done.filter(s=>s.do==='shoot').length,2);
  // Without the rover: the head only, as before.
  assert.ok(!play([]).done.some(s=>s.do==='turn'));
  // The call ends while the body turns: the turn going ends, then back by what it turned, nothing more.
  const run=new FindRun('tazza',{yaw:0,pitch:-20},0,FIND,{turns:true});let now=0,step;
  for(;;){now+=300;step=run.step(now);if(step?.do==='shoot')run.shot(true,now,step.id);if(step?.do==='turn')break;}
  assert.deepEqual(step,{do:'turn',degrees:90});run.abort();assert.equal(run.step(now+100),null,'the turn going is not cut');
  run.turned(true,85);assert.deepEqual(run.step(now+200),{do:'turn',degrees:-85},'aborted: straight back by what it turned');
  run.turned(true,-84);assert.deepEqual(run.step(now+300),{do:'look',yaw:0,pitch:-20});
});
test('the shortest turn and the round\'s plan',()=>{
  assert.equal(turnTo(270,180),90);assert.equal(turnTo(0,270),90);assert.equal(turnTo(-90,90),180);assert.equal(turnTo(10,0),10);assert.equal(turnTo(-10,350),0);
  const plan=ringPlan(FIND.ring);assert.equal(plan.length,16);assert.deepEqual(plan.filter(v=>v.ask).map(v=>[v.heading,v.pitch]),[[90,0],[270,0],[180,-35],[0,-35]]);
});

test('seen in the second view: the head turns to it, a picture kept for the screen, checked, back to the owner, shown, then over',()=>{
  const {done,looks}=play([{tile:1,x:.25,y:.75},{tile:0,x:.5,y:.5}]);
  const aim=looks[5];assert.equal(aim.yaw,40+.25*FIND.fov.x);assert.equal(aim.pitch,0,'never below straight ahead');
  const shoots=done.filter(s=>s.do==='shoot');assert.equal(shoots.length,6);assert.equal(shoots.at(-1).keep,true,'the checked picture is kept');
  assert.deepEqual(looks.at(-1),{do:'look',yaw:5,pitch:-20});
  assert.deepEqual(done.slice(-2),[{do:'show'},{do:'end',found:true}]);
});
test('the check says no: the search goes on with the next row; a picture not sent is not a view',()=>{
  const {done}=play([{tile:0,x:.5,y:.5},{tile:null},{tile:2,x:.5,y:.2},{tile:0}]);
  assert.deepEqual(done.slice(-2),[{do:'show'},{do:'end',found:true}],'found in the second row');
  let n=0;const gaps=play([{tile:1,x:.5,y:.5},{tile:0}],{shots:()=>++n!==2});
  const aim=gaps.looks[5];assert.equal(aim.yaw,0,'the second view sent was the third pose (the second failed)');
  assert.equal(play([],{shots:()=>false}).done.filter(s=>s.do==='ask').length,0,'no view at all: nothing to ask');
});
test('no answer, a picture that never goes, a search too long: it gives up and goes back; abort goes back too',()=>{
  const run=new FindRun('tazza',{yaw:0,pitch:-20},0);
  run.step(0);assert.equal(run.step(300).do,'shoot');assert.equal(run.step(300+FIND.shotMs),null);
  assert.equal(run.phase,'move','the picture that never went is skipped');
  const slow=new FindRun('tazza',{yaw:0,pitch:-20},0);slow.step(0);slow.step(FIND.limitMs+1);assert.equal(slow.phase,'returning');
  const stopped=new FindRun('tazza',{yaw:10,pitch:-15},0);stopped.step(0);stopped.abort();assert.deepEqual(stopped.step(100),{do:'look',yaw:10,pitch:-15});
  assert.deepEqual(stopped.step(500),{do:'end',found:false});assert.equal(stopped.step(600),null);
});
test('abort at every turn (mod.js, while the call is over): one way back, then the end, never the way back again',()=>{
  const run=new FindRun('tazza',{yaw:10,pitch:-15},0),done=[];let now=0;
  run.step(0);
  for(let i=0;i<50&&run.phase!=='done';i++){now+=300;run.abort();const step=run.step(now,{settled:true});if(step)done.push(step);}
  assert.deepEqual(done,[{do:'look',yaw:10,pitch:-15},{do:'end',found:false}]);
  // Found and on the way back when the call ends: nothing is shown.
  const found=new FindRun('tazza',{yaw:0,pitch:-20},0);found.found=true;found.goBack();found.step(0);found.abort();
  assert.deepEqual(found.step(1000,{settled:true}),{do:'end',found:false});
});
test('a picture that comes after its view was skipped is not taken for the next view',()=>{
  const run=new FindRun('tazza',{yaw:0,pitch:-20},0);
  run.step(0);const first=run.step(300);run.step(300+FIND.shotMs); // skipped
  run.step(400+FIND.shotMs);const second=run.step(700+FIND.shotMs);assert.equal(second.do,'shoot');assert.notEqual(second.id,first.id);
  run.shot(true,800+FIND.shotMs,first.id);assert.equal(run.phase,'shooting','the late one is dropped');assert.equal(run.shots.length,0);
  run.shot(true,900+FIND.shotMs,second.id);assert.deepEqual(run.shots,[{yaw:40,pitch:0,id:second.id}],'the second view, with its own picture');
  // Third review (28 Nov 2026): the question names the pictures by their shoots' ids, so the service takes those very ones.
  for(let i=0;i<3;i++){run.step(1000+FIND.shotMs+i*1000);const shoot=run.step(1300+FIND.shotMs+i*1000);run.shot(true,1400+FIND.shotMs+i*1000,shoot.id);}
  const ask=run.step(5000+FIND.shotMs);assert.equal(ask.do,'ask');assert.deepEqual(ask.ids,run.shots.map(s=>s.id));assert.equal(ask.views,4);assert.ok(!ask.ids.includes(first.id),'not the view given up');
});
test('the photo twice as large, a band at a time: each pixel four times, in the screen\'s byte order',()=>{
  const photo={width:4,height:2,pixels:new Uint8Array([1,2,3,4,5,6,7,8, 9,10,11,12,13,14,15,16]).buffer};
  const band=new Uint8Array(photoBand(photo,0,4));
  assert.deepEqual([...band.subarray(0,16)],[1,2,1,2,3,4,3,4,5,6,5,6,7,8,7,8]);assert.deepEqual([...band.subarray(16,32)],[...band.subarray(0,16)]);
  assert.deepEqual([...band.subarray(32,36)],[9,10,9,10]);
  assert.deepEqual([...new Uint8Array(photoBand(photo,2,2,true)).subarray(0,4)],[10,9,10,9],'big endian');
  assert.equal(photoBand({width:160,height:120,pixels:new ArrayBuffer(38400)},0,FIND.band).byteLength,320*FIND.band*2);
});
test('each view is filed where the head was really sent (code review, 28 Nov 2026: the calibration\'s limits, a move refused), and a late answer to another question is dropped',()=>{
  const run=new FindRun('tazza',{yaw:0,pitch:-20},0);let now=0;
  for(let i=0;i<5;i++){run.step(now+=10);const shoot=run.step(now+=300);run.shot(true,now,shoot.id,{yaw:70-i*35,pitch:0});}
  assert.deepEqual(run.shots.map(s=>s.yaw),[70,35,0,-35,-70],'the real poses, not 80…−80');
  const ask=run.step(now+=10);assert.equal(ask.do,'ask');assert.equal(ask.views,5);assert.equal(ask.id,1);
  run.answer({tile:0,x:.5,y:.5,id:99},now);assert.equal(run.phase,'asked','another question\'s answer: not taken');
  run.answer({tile:0,x:.5,y:.5,id:1},now);assert.equal(run.target.yaw,70,'turned toward the view where the head really was');
  // The check is one picture, a question of its own.
  run.step(now+=10);const check=run.step(now+=300);run.shot(true,now,check.id);const again=run.step(now+=10);assert.deepEqual([again.views,again.id],[1,2]);
});
test('the description under the photo (owner, 28 Nov 2026: «Ogni foto deve avere la descrizione in basso»): the check\'s, or the thing\'s name; only the screen\'s letters; two lines at most',()=>{
  // The check's description is kept with the find; without one, the name.
  const run=new FindRun('tazza blu',{yaw:0,pitch:-20},0);run.confirming=true;run.phase='asked';
  run.answer({tile:0,x:.5,y:.5,text:'Tazza blu accanto al computer'},0);assert.equal(run.found,true);assert.equal(run.caption,'Tazza blu accanto al computer');
  const bare=new FindRun('tazza blu',{yaw:0,pitch:-20},0);bare.confirming=true;bare.phase='asked';bare.answer({tile:0},0);assert.equal(bare.caption,'Tazza blu');
  // The host's font: ASCII and the accented letters; «» and curly quotes plain, anything else a space.
  assert.equal(captionText('«Caffè» sull’angolo 😀 del tavolo'),'"Caffè" sull\'angolo del tavolo');
  assert.equal(captionText(undefined),'');assert.equal(captionText('x'.repeat(200)).length,120);
  // Lines of the width, words whole, the rest ends with "...": 10 pixels a letter, 100 pixels a line.
  const measure=text=>text.length*10;
  assert.deepEqual(captionLines('Tazza blu sul tavolo',100,measure),['Tazza blu','sul tavolo']);
  assert.deepEqual(captionLines('Tazza blu sul tavolo di legno',100,measure),['Tazza blu','sul...'],'what does not fit: "...", after a whole word');
  for(const line of captionLines('Tazza blu sul tavolo di legno',100,measure))assert.ok(measure(line)<=100,line);
  assert.deepEqual(captionLines('Elettrodomestico',100,measure),['Elettrodom'],'a word wider than a line is cut');
  assert.deepEqual(captionLines('',100,measure),[]);
});

test('a picture taken goes on while the next view begins (owner, 29 Nov 2026, 20:26: «Vedi se si riesce un po\' a velocizzare la ricerca»): the next picture and the question wait for it, one that does not go is no view, a check whose picture does not go is not asked',()=>{
  const run=new FindRun('tazza',{yaw:0,pitch:-20},0,FIND,{turns:true});let now=0;
  const next=()=>run.step(now+=300,{settled:true}); // past settleMs
  assert.equal(next().do,'look');const one=next();assert.equal(one.do,'shoot');
  run.taken(now,one.id,{yaw:25,pitch:0});assert.deepEqual(run.shots,[{yaw:25,pitch:0,heading:0,id:one.id}]);
  assert.deepEqual(next(),{do:'look',yaw:-25,pitch:0},'the head goes on while the picture goes');
  assert.equal(next(),null,'the next picture waits for the one before');assert.equal(next(),null);
  run.taken(now,one.id,{yaw:25,pitch:0});assert.equal(run.shots.length,1,'once');
  run.shot(true,now,one.id);assert.equal(run.shots.length,1,'kept');
  const two=next();assert.equal(two.do,'shoot');run.taken(now,two.id,{yaw:-25,pitch:0});
  const turn=next();assert.equal(turn.do,'turn','the body turns while the picture goes');assert.equal(turn.degrees,90);run.turned(true,90);
  assert.equal(next().do,'look');assert.equal(next(),null);
  run.shot(false,now,two.id);assert.deepEqual(run.shots.map(s=>s.id),[one.id],'a picture that did not go is no view');
  const three=next();run.taken(now,three.id,{yaw:-25,pitch:0});run.shot(true,now,three.id);
  assert.equal(next().do,'look');const four=next();assert.equal(four.do,'shoot');run.taken(now,four.id,{yaw:25,pitch:0});
  assert.equal(next(),null,'the question waits for its last picture');
  run.shot(true,now,four.id);const ask=next();assert.equal(ask.do,'ask');assert.deepEqual(ask.ids,[one.id,three.id,four.id]);assert.equal(ask.views,3);
  // Seen in the last: the check; its picture does not go, so the check is not asked and the round goes on.
  run.answer({tile:2,x:.5,y:.5,id:ask.id},now);assert.equal(next().do,'look');const check=next();assert.equal(check.keep,true);
  run.taken(now,check.id,{yaw:25,pitch:0});assert.equal(next(),null);
  run.shot(false,now,check.id);assert.equal(run.confirming,false);assert.equal(run.view,4);assert.equal(next().do,'turn');
  // A picture that never ends: given up after shotMs, its view dropped.
  run.turned(true,90);next();const five=next();assert.equal(five.do,'shoot');run.taken(now,five.id,{yaw:25,pitch:-35});
  assert.equal(run.shots.length,1);run.step(now+=FIND.shotMs,{settled:true});assert.equal(run.sending,undefined);assert.equal(run.shots.length,0);
});

test('a thing seen lower than the head can look (owner, 29 Nov 2026, 21:20: the mouse «si vedeva solo in parte», chose «Rover indietro di poco»): with the rover the body backs off before the check\'s photo; not for a thing in the middle, not without the rover',()=>{
  const ask=(turns,y)=>{
    const run=new FindRun('mouse',{yaw:0,pitch:-20},0,FIND,{turns});let now=0,step;
    for(let i=0;i<60&&!(step&&step.do==='ask');i++){step=run.step(now+=300,{settled:true});if(step?.do==='shoot')run.shot(true,now,step.id);if(step?.do==='turn')run.turned(true,step.degrees);}
    assert.equal(step.do,'ask');run.answer({tile:0,x:.5,y,id:step.id},now);
    const next=[];for(let i=0;i<3;i++){const s=run.step(now+=300,{settled:true});if(s)next.push(s);if(s?.do==='back'){assert.equal(run.step(now+=300),null,'waits for the body');run.backed();}}
    return next;
  };
  const low=ask(true,.95);assert.deepEqual(low[0],{do:'back',ms:FIND.low.ms},'about 20° below: backs off first');assert.equal(low[1].do,'look');assert.equal(low[1].pitch,0,'then the head as low as it goes');
  assert.notEqual(ask(true,.6)[0].do,'back','a thing 4.5° below: the head alone');
  assert.ok(!ask(false,.95).some(s=>s.do==='back'),'without the rover: never');
});
