// PNG read and write for the Mac's scripts and tests (Node only, never in the MOD): 8-bit RGB or RGBA, not
// interlaced, as every portrait in assets/. Pixels come out as they are in the file: no colour profile applied,
// the same bytes the MOD's build converts for the screen.
import {inflateSync,deflateSync} from 'node:zlib';

export function readPng(bytes){
  if(bytes.readUInt32BE(0)!==0x89504e47)throw Error('not a PNG');
  let at=8,width,height,channels;const data=[];
  while(at<bytes.length){
    const length=bytes.readUInt32BE(at),type=bytes.toString('latin1',at+4,at+8),body=bytes.subarray(at+8,at+8+length);
    if(type==='IHDR'){
      width=body.readUInt32BE(0);height=body.readUInt32BE(4);
      const depth=body[8],colour=body[9],interlace=body[12];
      if(depth!==8||interlace!==0||(colour!==2&&colour!==6))throw Error(`PNG not handled: depth ${depth}, colour ${colour}, interlace ${interlace}`);
      channels=colour===6?4:3;
    }else if(type==='IDAT')data.push(body);
    at+=12+length;
  }
  const raw=inflateSync(Buffer.concat(data)),stride=width*channels,pixels=Buffer.alloc(stride*height);
  for(let y=0;y<height;y++){
    const filter=raw[y*(stride+1)],line=raw.subarray(y*(stride+1)+1,(y+1)*(stride+1)),out=pixels.subarray(y*stride,(y+1)*stride),up=y?pixels.subarray((y-1)*stride,y*stride):undefined;
    for(let x=0;x<stride;x++){
      const a=x>=channels?out[x-channels]:0,b=up?up[x]:0,c=up&&x>=channels?up[x-channels]:0;
      let v=line[x];
      if(filter===1)v+=a;else if(filter===2)v+=b;else if(filter===3)v+=(a+b)>>1;
      else if(filter===4){const p=a+b-c,pa=Math.abs(p-a),pb=Math.abs(p-b),pc=Math.abs(p-c);v+=pa<=pb&&pa<=pc?a:pb<=pc?b:c;}
      else if(filter!==0)throw Error('PNG filter '+filter);
      out[x]=v&255;
    }
  }
  return {width,height,channels,pixels};
}

const crcTable=Array.from({length:256},(_,n)=>{let c=n;for(let k=0;k<8;k++)c=c&1?0xedb88320^(c>>>1):c>>>1;return c>>>0;});
const crc=bytes=>{let c=0xffffffff;for(const b of bytes)c=crcTable[(c^b)&255]^(c>>>8);return (c^0xffffffff)>>>0;};
const chunk=(type,body)=>{const head=Buffer.alloc(8);head.writeUInt32BE(body.length,0);head.write(type,4,'latin1');const tail=Buffer.alloc(4);tail.writeUInt32BE(crc(Buffer.concat([head.subarray(4),body])),0);return Buffer.concat([head,body,tail]);};

export function writePng({width,height,channels,pixels}){
  const header=Buffer.alloc(13);header.writeUInt32BE(width,0);header.writeUInt32BE(height,4);header[8]=8;header[9]=channels===4?6:2;
  const stride=width*channels,raw=Buffer.alloc((stride+1)*height);
  for(let y=0;y<height;y++)pixels.copy(raw,y*(stride+1)+1,y*stride,(y+1)*stride); // filter 0 on every line
  return Buffer.concat([Buffer.from([0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]),chunk('IHDR',header),chunk('IDAT',deflateSync(raw,{level:9})),chunk('IEND',Buffer.alloc(0))]);
}

// An opaque picture as RGB (the portraits: some saved with an alpha channel that is 255 everywhere). A picture
// that is not opaque is refused: the screen would mix it with something.
export function opaqueRgb(picture){
  if(picture.channels===3)return picture;
  const {width,height,pixels}=picture,out=Buffer.alloc(width*height*3);
  for(let i=0,j=0;i<pixels.length;i+=4,j+=3){if(pixels[i+3]!==255)throw Error('picture not opaque');out[j]=pixels[i];out[j+1]=pixels[i+1];out[j+2]=pixels[i+2];}
  return {width,height,channels:3,pixels:out};
}

// The box (inclusive edges) where two pictures of the same size differ, in any byte; undefined when equal.
export function differenceBox(a,b){
  if(a.width!==b.width||a.height!==b.height||a.channels!==b.channels)throw Error('pictures of different sizes');
  let left=Infinity,top=Infinity,right=-1,bottom=-1;const stride=a.width*a.channels;
  for(let y=0;y<a.height;y++)for(let x=0;x<a.width;x++){
    const at=y*stride+x*a.channels;
    for(let k=0;k<a.channels;k++)if(a.pixels[at+k]!==b.pixels[at+k]){left=Math.min(left,x);right=Math.max(right,x);top=Math.min(top,y);bottom=Math.max(bottom,y);break;}
  }
  return right<0?undefined:{left,top,right,bottom};
}

export function crop(picture,{left,top,width,height}){
  const {channels}=picture,out=Buffer.alloc(width*height*channels);
  for(let y=0;y<height;y++)picture.pixels.copy(out,y*width*channels,((top+y)*picture.width+left)*channels,((top+y)*picture.width+left+width)*channels);
  return {width,height,channels,pixels:out};
}

export function paste(picture,piece,{left,top}){
  const {channels}=picture,out=Buffer.from(picture.pixels);
  for(let y=0;y<piece.height;y++)piece.pixels.copy(out,((top+y)*picture.width+left)*channels,y*piece.width*channels,(y+1)*piece.width*channels);
  return {...picture,pixels:out};
}
