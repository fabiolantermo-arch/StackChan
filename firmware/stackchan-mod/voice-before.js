// «Esplora» said once, without repeating it (owner, 28 Nov 2026: «quando dico esplora, deve iniziare a esplorare», «Senza
// ripetere»). While the robot looks at someone with its microphones open («guardalo e parla», mod.js earMode 'look')
// it keeps the last 1.5 s of what they hear; when a voice opens the conversation that piece goes first to the service
// (voice-device.js, `&heard=1`), so the agent hears what was said to open it — «esplora» too — and nobody repeats it.
// Fixed memory: one ring of 12 000 bytes, 8 kHz A-law (half the rate of the conversation's microphone: the service
// doubles it, src/voice-stream.ts). Pure but for `encode`, the host's A-law encoder (ChatAudioIO/Codecs Encode).
export const BEFORE={ms:1500,rate:8000,minMs:300,piece:4000};
// What starts each piece on the connection: «RBH1» (heard), then 8 kHz A-law. The same in src/robot-audio.ts.
export const HEARD_MAGIC=[0x52,0x42,0x48,0x31];

export class VoiceBefore{
  constructor(limits=BEFORE){this.l=limits;this.ring=new Uint8Array(limits.ms*limits.rate/1000);this.at=0;this.filled=0;}
  // The microphones' stereo 16 kHz 16-bit samples, as they are read: every two frames, both channels, one 8 kHz sample
  // (their average: a little filter against the noise above 4 kHz).
  push(data,encode){
    const samples=new Int16Array(data,0,data.byteLength>>1),count=samples.length>>2;if(!count)return;
    const mono=new Int16Array(count),law=new Uint8Array(count);
    for(let i=0,j=0;i<count;i++,j+=4)mono[i]=(samples[j]+samples[j+1]+samples[j+2]+samples[j+3])>>2;
    encode(mono.buffer,law);
    const ring=this.ring,size=ring.length;let from=count>size?count-size:0;
    while(from<count){const room=Math.min(size-this.at,count-from);ring.set(law.subarray(from,from+room),this.at);this.at=(this.at+room)%size;from+=room;}
    this.filled=Math.min(size,this.filled+count);
  }
  // What was heard, oldest first, as the pieces to send (each with HEARD_MAGIC); nothing below minMs. Empties the ring.
  take(){
    const size=this.ring.length,filled=this.filled;this.filled=0;
    if(filled<this.l.minMs*this.l.rate/1000)return undefined;
    const ordered=new Uint8Array(filled),start=(this.at-filled+size)%size,first=Math.min(filled,size-start);
    ordered.set(this.ring.subarray(start,start+first),0);if(first<filled)ordered.set(this.ring.subarray(0,filled-first),first);
    const pieces=[];
    for(let at=0;at<filled;at+=this.l.piece){const part=ordered.subarray(at,Math.min(filled,at+this.l.piece)),piece=new Uint8Array(4+part.length);piece.set(HEARD_MAGIC,0);piece.set(part,4);pieces.push(piece);}
    return pieces;
  }
}
