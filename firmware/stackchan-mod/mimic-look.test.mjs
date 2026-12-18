// «Imitazione» as Looi (mimic-look.js, 28 Nov 2026): the face shown for each expression from the iPhone.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {mimicLook} from './mimic-look.js';
import {MIMIC_EXPRESSIONS} from './live-wire.js';
import {portraitView} from './portrait-state.js';

const raw={leftEye:1,rightEye:1,mouth:.3};
const shown=(expression,style='redhead')=>{const look=mimicLook({...raw,expression});return portraitView({eyes:{left:{open:look.left},right:{open:look.right}},mouth:{open:look.mouth},emotion:look.emotion},0,false,style);};

test('every expression has its face: smile and laugh happy, eyes closed, a wink on its side, a yawn with the mouth open',()=>{
  assert.deepEqual(shown('happy'),{base:'happy',mouth:0});assert.deepEqual(shown('laugh'),{base:'happy',mouth:0});
  assert.deepEqual(shown('eyes_closed'),{base:'blink',mouth:0});
  assert.deepEqual(shown('wink_left'),{base:'neutral',mouth:0,wink:'l'});assert.deepEqual(shown('wink_right'),{base:'neutral',mouth:0,wink:'r'});
  assert.equal(shown('yawn').base,'neutral');assert.ok(shown('yawn').mouth>=7,'a yawn: the mouth wide open');
  assert.equal(shown('neutral').mouth>0,true,'calm: the mouth still follows the owner\'s');assert.deepEqual(shown('skeptical'),shown('neutral'));
});
test('a face without the wink pictures closes both eyes; the waking box is where the wink is drawn',()=>{
  assert.deepEqual(shown('wink_left','white'),{base:'blink',mouth:0});
  for(const style of ['portrait','redhead','curly'])assert.equal(shown('wink_right',style).wink,'r');
  const manifest=readFileSync(new URL('./manifest.json',import.meta.url),'utf8');
  for(const prefix of ['girl-','red-','curly-'])for(const side of ['l','r'])assert.ok(manifest.includes(`./assets/${prefix}wink-${side}"`),`${prefix}wink-${side} in the manifest`);
});
test('an app from before: the measures as before (the more closed eye for both, a wide mouth happy)',()=>{
  assert.deepEqual(mimicLook({leftEye:.1,rightEye:.9,mouth:.5}),{left:.1,right:.1,mouth:.5,emotion:3});
  assert.deepEqual(mimicLook({leftEye:1,rightEye:.8,mouth:.2}),{left:.8,right:.8,mouth:.2,emotion:0});
});
test('the same names as the relay and the app, and every one has its face',()=>{
  for(const name of MIMIC_EXPRESSIONS)assert.ok(Number.isFinite(mimicLook({...raw,expression:name}).emotion),name);
  const relay=readFileSync(new URL('../../src/robot-wire.ts',import.meta.url),'utf8').match(/MIMIC_EXPRESSIONS=\[([^\]]+)\]/)[1];
  assert.deepEqual(relay.split(',').map(s=>s.trim().replace(/'/g,'')),MIMIC_EXPRESSIONS);
  const app=readFileSync(new URL('../../ios/Robottino/RobotLiveCore.swift',import.meta.url),'utf8');
  for(const name of MIMIC_EXPRESSIONS)assert.ok(app.includes(`"${name}"`)||app.includes(`case ${name}`)||app.includes(`, ${name},`)||app.includes(`, ${name}`),name);
});
