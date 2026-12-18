// «Cerca la tazza» as Looi (owner, 28 Nov 2026: «A differenza di lui, quando torna per farmi vedere la foto, falla
// vedere a pieno schermo»; Looi's searchObject and showFoundObject, apps/nsh/store.ts, read only). The agent's tool
// cerca_oggetto starts it during a conversation. The head goes from view to view, one row at a time, and a picture of
// each goes to the service; at the end of each row the service's model is asked once where the thing is in those
// views (src/robot-find.ts: one picture side by side, one question). Seen: the head turns to it and takes a picture
// again, which the model must confirm; then the head goes back to the owner and the picture fills the screen
// (live-device.js showPhoto), while the agent says it. Not seen anywhere: back to the owner, and the agent says so.
// Pure: what to do next, from what happened. Angles in degrees, yaw + the robot's left, pitch − up (never down).
// With the rover (owner, 29 Nov 2026, 15:28: «Sembra che giri solo la testa per cercare, usiamo anche il robot. Il
// rover.», and chose the body turning a stop at a time, as Looi's room survey, apps/nsh/runtime/room-survey.ts): the
// body turns a quarter at a time (ring.stops; mod.js turns the wheels and measures it with the gyroscope), the head
// looks a little to each side at every stop (ring.yaws), the whole round at the desk first, then the round higher on
// the way back (Looi: a thing on the desk behind came after 40 s, past the agent's patience, when each half was looked
// at all heights first). One question every ring.perAsk stops: the service's quota counts one picture a question (6 a
// minute), and four views fit its six. Seen in a stop already left behind: the body turns back that way. The body
// turns back to the owner before the head does. Until 15:28 the head looked 220° in front and the body turned half
// round only when the thing was not there, so a thing in front was found with the head alone. Without the rover, the
// head only, as before.
export const FIND={
  rows:[{pitch:0,yaws:[80,40,0,-40,-80]},{pitch:-35,yaws:[-80,-40,0,40,80]}], // the desk, then higher; zigzag
  // The body's stops (degrees, + left; a quarter apart: with the head 25° to each side and the camera's 58° a stop sees
  // 108°, so two stops overlap by 18°), the head at each, the heights (the desk, then higher), one question per stops.
  ring:{stops:[0,90,180,270],yaws:[25,-25],pitches:[0,-35],perAsk:2},
  turnMin:20,        // a body further than this from a stop (or from a thing seen) turns; nearer, the head does it
  headReach:70,      // a thing seen further than this from where the body faces: the body turns to it
  // A thing seen lower than the head can look (owner, 29 Nov 2026, 21:20, the mouse on the desk «si vedeva solo in
  // parte»; the K151 head never looks below straight ahead): more than low.pitch degrees below it, with the rover the
  // body backs off for low.ms before the check's photo (owner chose «Rover indietro di poco»; nothing behind is seen),
  // so that the thing comes up into the picture.
  low:{pitch:8,ms:800},
  fov:{x:58,y:45},   // what the camera sees (tracker.js CAMERA_FOV, 1.01 × 0.79 rad)
  settleMs:250,      // still this long before a picture (the camera waits for a still head anyway)
  shotMs:10000,      // a picture not sent by then is skipped
  askMs:30000,       // no answer from the service by then: nothing seen in that row
  showMs:8000,       // the picture on the screen (owner, 2 Dec 2026: «falla vedere per meno tempo», «fai 8»; was 20 s as Looi)
  limitMs:210000,    // the whole search (with the rover: 16 views, six turns, four questions take about a minute and a half)
  band:24,           // rows of the screen drawn at a time (live-device.js showPhoto)
  // The caption under the photo (owner, 28 Nov 2026: «Il testo deve stare dentro lo schermo»): 16 pixels from each side,
  // one line when it fits, a second one when not, never cut (the service sends at most four words, 30 characters).
  captionWidth:288,
  captionLines:2,
};

export class FindRun{
  // start: where the head is when the search begins (the owner, who asked).
  // turns: the rover can turn the body (mod.js: the rover ready). away: how far the body has turned from the owner, in
  // degrees (+ left), as measured; it is turned back before the head goes back to the owner.
  constructor(object,start,now,limits=FIND,{turns=false}={}){
    this.l=limits;this.object=object;this.start=start;this.began=now;this.turns=turns;this.away=0;
    this.plan=turns?ringPlan(limits.ring):undefined;this.view=0;
    this.row=0;this.stop=0;this.shots=[];this.confirming=false;this.found=false;this.target=this.pose();this.phase='move';this.at=now;this.shotId=0;this.askId=0;
    this.sending=undefined; // {id, at}: a picture taken (taken) and still going to the service
    this.backFirst=false;   // the check's photo after the body backs off (FIND.low)
  }
  get rows(){return this.l.rows;}
  // With the rover, heading: where the body must face for the view (degrees from the owner, + left).
  pose(){
    if(this.plan){const view=this.plan[this.view];return {yaw:view.yaw,pitch:view.pitch,heading:view.heading};}
    const row=this.rows[this.row];return {yaw:row.yaws[this.stop],pitch:row.pitch};
  }
  get showing(){return this.phase==='showing';}
  // The next thing to do, once each: {do:'look',yaw,pitch} | {do:'shoot',keep,id} | {do:'ask',views,id} | {do:'show'} |
  // {do:'end',found} (then the run is over). settled: the head has arrived and stands still. The shoot's id: given
  // back with the shot's result, so a picture that comes after its view was skipped is not taken for another view's.
  // The ask's views: how many pictures the question is about; ids: the shoots' ids of those pictures, in the order of
  // the views (mod.js announces each id to the service before its picture, so the service picks those very pictures:
  // third review, 28 Nov 2026, a picture the robot gave up on, come late, took the place of a good one); its id: given
  // back with the answer, so a late one is dropped.
  step(now,{settled=true}={}){
    const l=this.l;
    if(this.phase==='done')return null;
    if(!['showing','back','returning','turning','unturn','unturning'].includes(this.phase)&&now-this.began>l.limitMs)this.goBack();
    if(this.sending&&now-this.sending.at>=l.shotMs)this.shot(false,now,this.sending.id); // gone by then, or not at all
    switch(this.phase){
      // The body's turns (to a stop, to a thing seen, back to the owner): one step each, the end comes with turned().
      case 'unturn':this.phase='unturning';this.at=now;return {do:'turn',degrees:turnTo(0,this.away)};
      case 'turning':case 'unturning':case 'backing':return null;
      case 'move':{
        if(this.backFirst){this.backFirst=false;this.phase='backing';this.at=now;return {do:'back',ms:l.low.ms};}
        const {heading,...look}=this.target;
        const gap=Number.isFinite(heading)?turnTo(heading,this.away):0;
        if(Math.abs(gap)>=l.turnMin){this.phase='turning';this.at=now;return {do:'turn',degrees:gap};}
        // Nearer than turnMin (a turn that came up short, a thing seen near a stop): the head makes up the difference.
        if(gap)look.yaw=Math.max(-85,Math.min(85,look.yaw+gap));
        this.phase='settling';this.at=now;return {do:'look',...look};
      }
      // The picture before still going (taken): this one waits for it (the robot takes one picture at a time).
      case 'settling':if(!settled||now-this.at<l.settleMs||this.sending)return null;this.phase='shooting';this.at=now;return {do:'shoot',keep:this.confirming,id:++this.shotId};
      case 'shooting':if(now-this.at>=l.shotMs)this.shot(false,now);return null;
      // The question waits for its last picture to have gone (the service reads the pictures it has, in order).
      case 'ask':{
        if(this.sending)return null;
        if(!this.confirming&&!this.shots.length){this.nextRow();return null;} // none of them went
        this.phase='asked';this.at=now;const ids=this.confirming?[this.shotId]:this.shots.map(shot=>shot.id);return {do:'ask',views:ids.length,ids,id:++this.askId};}
      case 'asked':if(now-this.at>=l.askMs)this.answer({tile:null},now);return null;
      case 'back':this.phase='returning';this.at=now;return {do:'look',...this.start};
      case 'returning':
        if(!settled||now-this.at<l.settleMs)return null;
        if(this.found){this.phase='showing';this.at=now;return {do:'show'};}
        this.phase='done';return {do:'end',found:false};
      case 'showing':if(now-this.at<l.showMs)return null;this.phase='done';return {do:'end',found:true};
    }
    return null;
  }
  // The picture of the view went (ok) or not; id: the shoot's (none: the run's own time limit). pose: where the head
  // really was sent for it (mod.js: after the calibration's limits, or the old place if the move was refused); the
  // view is filed there, not where it was meant to be.
  // The end of a picture already taken (taken): kept if it went; if not, its view is dropped, and a check whose
  // picture did not go is not asked.
  shot(ok,now,id,pose){
    if(this.sending&&id===this.sending.id){
      this.sending=undefined;if(ok)return;
      this.shots=this.shots.filter(shot=>shot.id!==id);
      if(this.confirming&&this.phase==='ask'){this.confirming=false;this.nextRow();}
      return;
    }
    if(this.phase!=='shooting'||id!==undefined&&id!==this.shotId)return;
    if(this.confirming){if(ok){this.phase='ask';return;}this.confirming=false;this.nextRow();return;}
    const head=pose&&Number.isFinite(pose.yaw)&&Number.isFinite(pose.pitch)?{yaw:pose.yaw,pitch:pose.pitch}:{yaw:this.target.yaw,pitch:this.target.pitch};
    if(ok)this.shots.push({...head,...(this.plan?{heading:this.away}:{}),id:this.shotId});
    if(this.plan){
      if(this.plan[this.view].ask&&this.shots.length){this.phase='ask';return;}
      this.nextRow();return;
    }
    if(++this.stop<this.rows[this.row].yaws.length){this.target=this.pose();this.phase='move';return;}
    if(this.shots.length){this.phase='ask';return;}
    this.nextRow();
  }
  // The picture of the view is taken (mod.js: the camera's frame is in hand, live-device.js snapshot) and still going
  // to the service (owner, 29 Nov 2026, 20:26: «Vedi se si riesce un po' a velocizzare la ricerca»: each view's picture
  // waited 0.5–2.5 s for room beside the microphone): the head, or the body, goes on to the next view meanwhile, and the
  // next picture and the question wait for it (sending). Its end comes with shot() as before.
  taken(now,id,pose){
    if(this.phase!=='shooting'||id!==this.shotId||this.sending)return;
    this.shot(true,now,id,pose);this.sending={id,at:now};
  }
  // The service's answer for the views of the row (or for the one picture of the check): tile from 0, x and y 0…1 in
  // it; tile null or an error: nothing.
  answer(value,now){
    if(this.phase!=='asked'||value?.id!==undefined&&value.id!==this.askId)return; // a late answer to an earlier question
    const tile=Number.isInteger(value?.tile)?value.tile:null;
    if(this.confirming){this.confirming=false;if(tile!==null){this.found=true;this.description=captionText(value.text);this.goBack();return;}this.nextRow();return;}
    const view=tile!==null?this.shots[tile]:undefined;
    if(!view){this.nextRow();return;}
    // Turn to it: left in the picture is a higher yaw, up in it a lower pitch.
    const x=Number.isFinite(value.x)?value.x:.5,y=Number.isFinite(value.y)?value.y:.5;
    const wanted=view.pitch+(y-.5)*this.l.fov.y,pitch=Math.max(-80,Math.min(0,wanted));
    this.backFirst=!!this.plan&&wanted>this.l.low.pitch; // below what the head can reach: the body backs off first
    if(this.plan){
      // Where it is from the owner (the body's heading of the view + the head's): the head turns there if it can from
      // where the body faces now, else the body turns to it and the head looks straight.
      const toward=view.heading+view.yaw+(.5-x)*this.l.fov.x,from=turnTo(toward,this.away);
      this.target=Math.abs(from)<=this.l.headReach?{yaw:from,pitch,heading:this.away}:{yaw:0,pitch,heading:toward};
    }else this.target={yaw:Math.max(-85,Math.min(85,view.yaw+(.5-x)*this.l.fov.x)),pitch};
    this.confirming=true;this.phase='move';
  }
  // What is written under the photo (owner, 28 Nov 2026: «Ogni foto deve avere la descrizione in basso»): the model's
  // description of the check, or the thing's name.
  get caption(){const name=captionText(this.object);return this.description||name.charAt(0).toUpperCase()+name.slice(1);}
  // The next row (head only), or with the rover the next view of the round after the question's (or the check's).
  nextRow(){
    if(this.plan){
      if(this.plan[this.view]?.ask)this.shots=[];
      if(++this.view<this.plan.length&&!this.aborted){this.target=this.pose();this.phase='move';return;}
      this.goBack();return;
    }
    this.shots=[];this.stop=0;
    if(++this.row<this.rows.length){this.target=this.pose();this.phase='move';return;}
    this.goBack();
  }
  // The body's turn ended (mod.js): ok, or stopped (lifted, the rover not answering, too long); degrees: how far it
  // did turn, measured, + left. After a turn the head looks; a turn that stopped ends the search (back by what it did
  // turn); after the turn back, the head to the owner.
  turned(ok,degrees){
    if(this.phase==='turning'){
      this.away+=Number.isFinite(degrees)?degrees:0;
      if(ok&&!this.aborted){this.phase='move';return;}
      this.goBack();return;
    }
    if(this.phase==='unturning'){this.away=0;this.phase='back';} // turned back as far as it could: the head to the owner
  }
  // The body has backed off (mod.js, FIND.low), or could not: the check's photo all the same.
  backed(){if(this.phase==='backing')this.phase='move';}
  // Turned away from the owner: the body first, then the head.
  goBack(){this.phase=Math.abs(this.away)>=1?'unturn':'back';}
  // Stopped from outside (the conversation ended, the motors): back to the owner, nothing shown. Called at every turn
  // while it lasts: on the way back it does not start the way back again; a turn of the body going ends first.
  abort(){if(this.phase==='done'||this.phase==='showing')return;this.found=false;this.aborted=true;if(!['back','returning','turning','unturn','unturning'].includes(this.phase))this.goBack();}
}

// The shortest turn of the body from `away` to `heading` (degrees, + left): never more than half a turn.
export const turnTo=(heading,away)=>{const d=((heading-away)%360+540)%360-180;return d===-180?180:d;};
// The views of the round with the rover, in order: {heading, yaw, pitch, ask}. The stops go round at the first height
// and back at the next (no turn between the two: the last stop of one is the first of the other); the head goes one
// way at a stop and the other way at the next, so it never crosses back; ask: the question after this view.
export function ringPlan({stops,yaws,pitches,perAsk}){
  const plan=[];let flip=false;
  pitches.forEach((pitch,ring)=>{
    const order=ring%2?[...stops].reverse():stops;
    order.forEach((heading,at)=>{
      const way=flip?[...yaws].reverse():yaws;flip=!flip;
      way.forEach((yaw,i)=>plan.push({heading,yaw,pitch,ask:i===way.length-1&&((at+1)%perAsk===0||at===order.length-1)}));
    });
  });
  return plan;
}
// One band of the photo twice as large, for the screen: `rows` rows of the screen from `top`, each pixel of the
// 160×120 photo (RGB565 little endian, as the camera gives it) four times; bigEndian for a screen that wants it.
export function photoBand(photo,top,rows,bigEndian=false){
  const W=photo.width*2,src=new Uint8Array(photo.pixels),out=new Uint8Array(W*rows*2),lo=bigEndian?1:0,hi=bigEndian?0:1;
  for(let r=0;r<rows;r++){
    const sy=(top+r)>>1,o=r*W*2;if(sy>=photo.height)break;
    if(r>0&&((top+r)>>1)===((top+r-1)>>1)){out.copyWithin(o,o-W*2,o);continue;}
    for(let x=0,s=sy*photo.width*2;x<photo.width;x++,s+=2){const p=o+x*4,a=src[s+lo],b=src[s+hi];out[p]=a;out[p+1]=b;out[p+2]=a;out[p+3]=b;}
  }
  return out.buffer;
}

// Text for the screen's font (the host's OpenSans-Regular-24: the characters 32…126 and the accented letters of
// Latin-1, no «», no curly quotes): those become plain quotes, anything else a space; at most 120 characters.
export function captionText(text){
  return String(text??'').replace(/[‘’]/g,"'").replace(/[«»“”]/g,'"').replace(/[^\x20-\x7e\xc0-\xfe]/g,' ').replace(/\s+/g,' ').trim().slice(0,120).trim();
}
// The caption in lines of at most `width` pixels (measure: a string's width), at most `most` lines, words kept whole
// (a word wider than a line is cut); what does not fit ends the last line with "...".
export function captionLines(text,width,measure,most=2){
  const lines=[],cut=s=>{while(s.length>1&&measure(s)>width)s=s.slice(0,-1);return s;};let more=false;
  for(const word of String(text??'').split(' ').filter(Boolean)){
    if(lines.length&&measure(lines[lines.length-1]+' '+word)<=width){lines[lines.length-1]+=' '+word;continue;}
    if(lines.length===most){more=true;break;}
    lines.push(cut(word));
  }
  if(more){let last=lines[lines.length-1];while(last.includes(' ')&&measure(last+'...')>width)last=last.slice(0,last.lastIndexOf(' '));while(last.length>1&&measure(last+'...')>width)last=last.slice(0,-1);lines[lines.length-1]=last+'...';}
  return lines;
}
