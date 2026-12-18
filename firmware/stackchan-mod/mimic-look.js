// «Imitazione» as Looi (owner, 28 Nov 2026: «replichiamo il più possibile il funzionamento perfetto di Loi»): the face
// the robot shows for what the iPhone saw in the mirror command (live-device.js face). The iPhone decides the
// expression with Looi's rules (RobotFaceMimic in ios/Robottino/RobotLiveCore.swift: the calm face first, then the
// smile, the laugh with the teeth, the yawn, the eyes closed, the wink on its side as in a mirror, one brow raised).
// Without `expression` (an app from before) the measures as they come, as before. Pure.
// left/right: the eye on that side of the screen (portrait-state.js draws one closed eye as a wink). emotion 3: happy.
// The names: MIMIC_EXPRESSIONS of live-wire.js, the same in the relay (src/robot-wire.ts) and in the app (RobotMimicExpression).
export function mimicLook(value){
  const mouth=Number.isFinite(value?.mouth)?Math.max(0,Math.min(1,value.mouth)):0;
  switch(value?.expression){
    // The laugh's face is the happy one (its sound: mod.js mirrorFace); the happy face has no open mouth.
    case 'happy':case 'laugh':return {left:1,right:1,mouth:0,emotion:3};
    case 'eyes_closed':return {left:0,right:0,mouth:0,emotion:0};
    case 'wink_left':return {left:0,right:1,mouth:0,emotion:0};
    case 'wink_right':return {left:1,right:0,mouth:0,emotion:0};
    case 'yawn':return {left:.4,right:.4,mouth:Math.max(.8,mouth),emotion:0};
    // A calm face still moves its mouth with the owner's (talking); a raised brow has no picture: the calm face.
    case 'neutral':case 'skeptical':return {left:1,right:1,mouth,emotion:0};
    // An app from before: both eyes as the more closed one (a blink, as before: its sides are not known), a wide mouth happy.
    default:{const eyes=Math.min(...[value?.leftEye,value?.rightEye].map(n=>Number.isFinite(n)?n:1));return {left:eyes,right:eyes,mouth,emotion:mouth>.35?3:0};}
  }
}
