// Room in the robot (owner, 28 Nov 2026: «libera memoria quasi piena del robot»): a face drawn as a patch over the
// serene one must show exactly the whole picture it replaces, pixel by pixel; and the MOD carries the patches, not
// the whole pictures.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {PORTRAIT_PATCHES,FACE_STYLES} from './portrait-state.js';
import {patchPlan,readPicture} from './prepare-portrait-patches.mjs';
import {paste,differenceBox} from './png-tools.mjs';

test('the boxes in portrait-state.js are the ones the pictures give (prepare-portrait-patches.mjs)',()=>{
  assert.deepEqual(JSON.parse(JSON.stringify(PORTRAIT_PATCHES)),patchPlan());
});
test('serene face + patch = the whole picture, every pixel; the patch is as large as its box',()=>{
  for(const [style,{frames,...box}] of Object.entries(PORTRAIT_PATCHES)){
    const prefix=FACE_STYLES[style],serene=readPicture(prefix+'neutral');
    assert.ok(box.left>=0&&box.top>=0&&box.left+box.width<=320&&box.top+box.height<=240,style);
    for(const frame of frames){
      const patch=readPicture(`${prefix}${frame}-patch`),whole=readPicture(prefix+frame);
      assert.deepEqual([patch.width,patch.height],[box.width,box.height],prefix+frame);
      assert.equal(differenceBox(paste(serene,patch,box),whole),undefined,prefix+frame+': not the same picture');
    }
  }
});
test('the MOD carries the patches instead of the whole pictures (150 KB each on the robot)',()=>{
  const listed=JSON.parse(readFileSync(new URL('./manifest.json',import.meta.url),'utf8')).resources['*-color'];
  for(const [style,{frames}] of Object.entries(PORTRAIT_PATCHES))for(const frame of frames){
    const prefix=FACE_STYLES[style];
    assert.ok(listed.includes(`./assets/${prefix}${frame}-patch`),prefix+frame+'-patch');assert.ok(!listed.includes(`./assets/${prefix}${frame}`),prefix+frame);
  }
  for(const prefix of Object.values(FACE_STYLES))assert.ok(listed.includes(`./assets/${prefix}neutral`),'the serene faces stay whole');
});
