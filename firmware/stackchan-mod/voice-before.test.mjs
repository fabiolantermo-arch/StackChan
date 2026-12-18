// «Esplora» said once, without repeating it (voice-before.js, 28 Nov 2026): the last 1.5 s heard, in order, in pieces.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {VoiceBefore,BEFORE,HEARD_MAGIC} from './voice-before.js';

// A stand-in for the host's encoder: the high byte, enough to follow each sample.
const encode=(buffer,out)=>{const s=new Int16Array(buffer);for(let i=0;i<out.length;i++)out[i]=(s[i]>>8)&255;};
// Stereo 16 kHz frames whose four values (two frames, two channels) all hold `value << 8`.
const stereo=(values)=>{const s=new Int16Array(values.length*4);values.forEach((v,i)=>s.fill(v<<8,i*4,i*4+4));return s.buffer;};
const joined=pieces=>{const all=[];for(const p of pieces){assert.deepEqual([...p.subarray(0,4)],HEARD_MAGIC);all.push(...p.subarray(4));}return all;};

test('keeps the last 1.5 s at 8 kHz, oldest first, whatever the size of the reads',()=>{
  const before=new VoiceBefore(),size=BEFORE.ms*BEFORE.rate/1000;
  let n=0;for(const count of [700,1600,3000,5000,2400,800]){before.push(stereo(Array.from({length:count},()=>n++%200)),encode);}
  const heard=joined(before.take());assert.equal(heard.length,size);
  const expected=Array.from({length:size},(_,i)=>(n-size+i)%200);assert.deepEqual(heard,expected);
});
test('two frames and two channels make one sample (their average)',()=>{
  const before=new VoiceBefore(),s=new Int16Array(4*3000);for(let i=0;i<s.length;i+=4){s[i]=10<<8;s[i+1]=20<<8;s[i+2]=30<<8;s[i+3]=40<<8;}
  before.push(s.buffer,encode);assert.ok(joined(before.take()).every(v=>v===25));
});
test('in pieces of 4000 bytes after RBH1; nothing under 0.3 s; taken once',()=>{
  const before=new VoiceBefore();before.push(stereo(Array(2000).fill(1)),encode);
  assert.equal(before.take(),undefined,'0.25 s: nothing');
  before.push(stereo(Array(9000).fill(1)),encode);
  const pieces=before.take();assert.deepEqual(pieces.map(p=>p.length),[4004,4004,1004],'emptied by the first take: only the 9000 after');
  assert.equal(before.take(),undefined,'taken: empty');
  before.push(new ArrayBuffer(6),encode);assert.equal(before.filled,0,'less than two frames: nothing');
});
