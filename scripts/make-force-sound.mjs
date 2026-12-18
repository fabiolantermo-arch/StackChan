// The two sounds of «La Forza» while it follows the hand (owner, 28 Nov 2026: «replichiamo il funzionamento perfetto di
// Loi»; Looi plays a start and then a hum while the Force lasts). Made here from nothing, not copied: a low hum of a
// few harmonics with a slow tremble, and a start that rises into it. 16 kHz, mono, 16 bit, as the other recordings
// (firmware/stackchan-mod/assets/*.bin are WAV files). Run: node scripts/make-force-sound.mjs
import {writeFileSync} from 'node:fs';

const RATE=16000;
const wav=samples=>{
  const data=Buffer.alloc(samples.length*2);
  samples.forEach((v,i)=>data.writeInt16LE(Math.max(-32767,Math.min(32767,Math.round(v*32767))),i*2));
  const head=Buffer.alloc(44);
  head.write('RIFF',0);head.writeUInt32LE(36+data.length,4);head.write('WAVE',8);head.write('fmt ',12);head.writeUInt32LE(16,16);
  head.writeUInt16LE(1,20);head.writeUInt16LE(1,22);head.writeUInt32LE(RATE,24);head.writeUInt32LE(RATE*2,28);head.writeUInt16LE(2,32);head.writeUInt16LE(16,34);
  head.write('data',36);head.writeUInt32LE(data.length,40);
  return Buffer.concat([head,data]);
};
// The hum: 120 Hz (the robot's small speaker gives little below 100 Hz) with its 2nd, 3rd and 5th harmonics, trembling 6 times a second. A whole second holds whole cycles of
// every part, so the loop joins without a click.
const hum=(t,level=1)=>{
  const f=120,tremble=1+.12*Math.sin(2*Math.PI*6*t);
  return level*tremble*(.55*Math.sin(2*Math.PI*f*t)+.28*Math.sin(2*Math.PI*2*f*t+.4)+.14*Math.sin(2*Math.PI*3*f*t+1.1)+.06*Math.sin(2*Math.PI*5*f*t+2));
};
const PEAK=.45; // about −7 dB: below the voice recordings
const loop=Array.from({length:RATE},(_,i)=>PEAK*hum(i/RATE));
// The start: 0.6 s, the pitch rising from 40 % to the hum's and the sound swelling, with a short breath of noise.
let seed=7;const noise=()=>{seed=(seed*1103515245+12345)&0x7fffffff;return seed/0x3fffffff-1;};
const START=Math.round(RATE*.6);let phase=0,low=0;
const start=Array.from({length:START},(_,i)=>{
  const k=i/START,f=120*(.4+.6*Math.min(1,k*1.3));phase+=2*Math.PI*f/RATE;
  low+=.08*(noise()-low);
  const body=.55*Math.sin(phase)+.28*Math.sin(2*phase+.4)+.14*Math.sin(3*phase+1.1);
  const swell=Math.min(1,k*2.2),breath=.5*low*Math.max(0,1-k*1.6);
  return PEAK*(swell*body+breath);
});
writeFileSync(new URL('../firmware/stackchan-mod/assets/forza-accensione.bin',import.meta.url),wav(start));
writeFileSync(new URL('../firmware/stackchan-mod/assets/forza-ronzio.bin',import.meta.url),wav(loop));
console.log(`forza-accensione.bin ${START} samples, forza-ronzio.bin ${RATE} samples (a 1 s loop)`);
