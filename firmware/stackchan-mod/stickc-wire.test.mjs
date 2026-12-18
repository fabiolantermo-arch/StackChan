import test from 'node:test';
import assert from 'node:assert/strict';
import {parseStickC,batteryPercent,stickcStatus,createStickC,STICKC_ADDRESS,STICKC_LENGTH} from './stickc-wire.js';

// A record as firmware/stickc/ponte makes it (main.c).
const record=({version=1,status=0x3d,charge=0x70,outputs=0x13,mv=3489,acin=3,vbus=5185,chargeMa=95,dischargeMa=0,seq=7}={})=>{
  const b=new Uint8Array(18);b[0]=0x53;b[1]=0x43;b[2]=version;b[3]=status;b[4]=charge;b[5]=outputs;
  const put=(at,v)=>{b[at]=v&0xFF;b[at+1]=v>>8;};put(6,mv);put(8,acin);put(10,vbus);put(12,chargeMa);put(14,dischargeMa);b[16]=seq;
  let sum=0;for(let i=0;i<17;i++)sum+=b[i];b[17]=(sum&0xFF)^0xA5;return b;
};

test('the StickC\'s record (29 Nov 2026): what it said on the Mac\'s USB, read back the same',()=>{
  // On the Mac's USB: 3.49 V, 5.19 V coming in, charging at 95 mA (the StickC\'s serial line, 12:59).
  assert.deepEqual(parseStickC(record()),{mv:3489,inMv:5185,acinMv:3,vbusMv:5185,powered:true,charging:true,chargeMa:95,dischargeMa:0,exten:false,seq:7});
  assert.deepEqual(stickcStatus(parseStickC(record())),{v:3.49,pct:5,charging:true,powered:true});
  // On the rover, switched on (13:55) and then off (13:56): 0.82 V on VBUS is no power.
  assert.deepEqual(stickcStatus(parseStickC(record({acin:3,vbus:5171,mv:3430}))),{v:3.43,pct:3,charging:true,powered:true});
  assert.deepEqual(stickcStatus(parseStickC(record({status:0x00,charge:0x20,acin:1,vbus:824,mv:3370,chargeMa:0,dischargeMa:54}))),{v:3.37,pct:2,charging:false,powered:false});
  // ACIN would count too (never seen on the StickC).
  assert.equal(parseStickC(record({status:0xc4,acin:5160,vbus:0})).powered,true);
  // On its own battery: nothing coming in, not charging.
  assert.deepEqual(stickcStatus(parseStickC(record({status:0x00,charge:0x20,vbus:0,mv:3900,chargeMa:0,dischargeMa:60}))),{v:3.9,pct:70,charging:false,powered:false});
});

test('a torn or foreign record is no reading',()=>{
  const torn=record();torn[7]^=1;assert.equal(parseStickC(torn),undefined,'the check fails');
  assert.equal(parseStickC(new Uint8Array(18).fill(0xFF)),undefined,'nothing ready: all ones');
  assert.equal(parseStickC(record({version:0})),undefined,'the StickC could not read its power chip');
  assert.equal(parseStickC(record({mv:0})),undefined,'no battery voltage that makes sense');
  assert.equal(parseStickC(new Uint8Array(5)),undefined);assert.equal(parseStickC(undefined),undefined);
});

test('percent from the volts of one lithium cell',()=>{
  assert.equal(batteryPercent(4200),100);assert.equal(batteryPercent(4150),100);assert.equal(batteryPercent(3790),50);
  assert.equal(batteryPercent(3770),45);assert.equal(batteryPercent(3489),5);assert.equal(batteryPercent(3200),0);assert.equal(batteryPercent(NaN),undefined);
});

test('read on the rover\'s wires at 0x40, 18 bytes, a short timeout; a failed read closes the line and is tried again next time',()=>{
  const opened=[];let fail=false;
  class I2C{constructor(options){this.options=options;opened.push(this);}read(count){if(fail)throw Error('nack');assert.equal(count,STICKC_LENGTH);return record().buffer;}close(){this.closed=true;}}
  const s=createStickC({I2C,pins:{data:2,clock:1},hz:100000});
  assert.equal(s.read().mv,3489);assert.deepEqual(opened[0].options,{data:2,clock:1,hz:100000,address:STICKC_ADDRESS,timeout:20});
  assert.equal(s.read().mv,3489);assert.equal(opened.length,1,'the same line');
  fail=true;assert.equal(s.read(),undefined);assert.equal(opened[0].closed,true);
  fail=false;assert.equal(s.read().mv,3489);assert.equal(opened.length,2,'opened again');s.close();assert.equal(opened[1].closed,true);
});
