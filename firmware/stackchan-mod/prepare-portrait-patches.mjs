// Room in the robot (owner, 28 Nov 2026: «libera memoria quasi piena del robot»): a face that differs from the serene
// one only inside a box goes into the MOD as that box only (<prefix><frame>-patch.png), drawn by face.js over the
// serene face: the screen shows exactly the same pixels, and a 150 KB picture becomes a few tens of KB. The whole
// pictures stay in assets/ as the source (and for the other scripts); the MOD's manifest lists the patches instead.
// Run again after changing a face's pictures: node firmware/stackchan-mod/prepare-portrait-patches.mjs
// It writes the patches and prints the boxes for PORTRAIT_PATCHES in portrait-state.js (portrait-patches.test.mjs
// checks they agree, pixel by pixel).
import {readFileSync,writeFileSync} from 'node:fs';
import {readPng,writePng,differenceBox,crop,opaqueRgb} from './png-tools.mjs';
import {FACE_STYLES} from './portrait-state.js';

// A frame gets a patch only when its own box is at most this share of the screen (smaller saves too little).
export const PATCH_SHARE=.5;
const FRAMES=['happy','sad','angry','blink','scared'];
const asset=name=>new URL(`./assets/${name}.png`,import.meta.url);
export const readPicture=name=>opaqueRgb(readPng(readFileSync(asset(name))));

export function patchPlan(){
  const plan={};
  for(const [style,prefix] of Object.entries(FACE_STYLES)){
    const serene=readPicture(prefix+'neutral');let union,frames=[];
    for(const frame of FRAMES){
      let picture;try{picture=readPicture(prefix+frame);}catch(error){if(error.code==='ENOENT')continue;throw error;}
      const box=differenceBox(serene,picture);if(!box)continue;
      const area=(box.right-box.left+1)*(box.bottom-box.top+1);if(area>PATCH_SHARE*serene.width*serene.height)continue;
      frames.push(frame);union=union?{left:Math.min(union.left,box.left),top:Math.min(union.top,box.top),right:Math.max(union.right,box.right),bottom:Math.max(union.bottom,box.bottom)}:box;
    }
    // An even width, as every small picture of the faces: the build pads an odd one with a column of its own, which
    // the robot has never drawn. The column added is the serene face's own (outside every difference).
    if(frames.length&&(union.right-union.left+1)%2)union=union.right<serene.width-1?{...union,right:union.right+1}:{...union,left:union.left-1};
    if(frames.length)plan[style]={left:union.left,top:union.top,width:union.right-union.left+1,height:union.bottom-union.top+1,frames};
  }
  return plan;
}

if(import.meta.url===`file://${process.argv[1]}`){
  const plan=patchPlan();
  for(const [style,box] of Object.entries(plan))for(const frame of box.frames){
    const prefix=FACE_STYLES[style];writeFileSync(asset(`${prefix}${frame}-patch`),writePng(crop(readPicture(prefix+frame),box)));
  }
  console.log('export const PORTRAIT_PATCHES='+JSON.stringify(plan)+';');
}
