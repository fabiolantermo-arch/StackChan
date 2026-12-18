// The StickC on the rover tells its battery (firmware/stickc/ponte; owner, 29 Nov 2026: «Si continua a spegnere lo
// stick C. C'è modo di leggere la percentuale batteria dello stick C e mostrarla nell'app?»). The StickC answers on the
// rover's own wires (port A, the same line as the rover) at STICKC_ADDRESS with an 18-byte record it renews every
// 200 ms from its power chip (AXP192): see firmware/stickc/ponte/main/main.c for the layout. Read only: nothing is
// ever written to it. A record with the wrong mark or check is no reading (the ESP32 cannot hold the clock: a read
// that falls on its renewal can come out torn).
export const STICKC_ADDRESS=0x40,STICKC_LENGTH=18,STICKC_TIMEOUT_MS=20;
// Volts (at rest) to percent for one lithium cell, between the points (a charging cell reads higher: said apart).
export const STICKC_CURVE=[[3300,0],[3500,5],[3610,10],[3670,20],[3710,30],[3750,40],[3790,50],[3840,60],[3900,70],[3970,80],[4050,90],[4150,100]];

export function batteryPercent(mv){
  if(!Number.isFinite(mv))return undefined;
  const C=STICKC_CURVE;if(mv<=C[0][0])return 0;if(mv>=C[C.length-1][0])return 100;
  for(let i=1;i<C.length;i++)if(mv<=C[i][0]){const [a,pa]=C[i-1],[b,pb]=C[i];return Math.round(pa+(pb-pa)*(mv-a)/(b-a));}
  return 100;
}

// The record, or undefined when it is not one (or the StickC could not read its power chip: version 0).
export function parseStickC(bytes){
  const b=bytes instanceof Uint8Array?bytes:new Uint8Array(bytes??[]);
  if(b.length<STICKC_LENGTH||b[0]!==0x53||b[1]!==0x43||b[2]!==1)return undefined;
  let sum=0;for(let i=0;i<17;i++)sum+=b[i];if(((sum&0xFF)^0xA5)!==b[17])return undefined;
  const u16=at=>b[at]|(b[at+1]<<8),mv=u16(6);
  if(mv<2500||mv>4600)return undefined; // no battery reading that makes sense
  // Where the power comes in (29 Nov 2026, «Dobbiamo trovare il modo di caricare lo stick C dal robot o dal rover»,
  // measured on the rover): the rover's 5 V comes in on VBUS, the same input as the StickC's own USB-C. Rover switched on:
  // VBUS 5.17 V and charging at 95 mA; switched off (13:56): VBUS 0.82 V, on its battery. ACIN always 0–3 mV.
  const acinMv=u16(8),vbusMv=u16(10),inMv=Math.max(acinMv,vbusMv);
  const powered=(b[3]&0x80)!==0&&acinMv>=4000||(b[3]&0x20)!==0&&vbusMv>=4000;
  return {mv,inMv,acinMv,vbusMv,powered,charging:(b[4]&0x40)!==0,chargeMa:u16(12),dischargeMa:u16(14),exten:(b[5]&0x40)!==0,seq:b[16]};
}

// What goes to the iPhone (src/robot-wire.ts stickc): volts with two decimals, percent, charging, power from outside
// (on the rover: the rover switched on).
export function stickcStatus(reading){
  if(!reading)return undefined;
  return {v:Math.round(reading.mv/10)/100,pct:batteryPercent(reading.mv),charging:!!reading.charging,powered:!!reading.powered};
}

// I2C: the host's embedded:io/i2c; pins and hz as the rover's (rover-wire.js ROVER_PINS, ROVER_HZ).
export function createStickC({I2C,pins,hz}){
  let line;
  const shut=()=>{const old=line;line=undefined;try{old?.close();}catch{}};
  return {
    read(){
      try{line??=new I2C({...pins,hz,address:STICKC_ADDRESS,timeout:STICKC_TIMEOUT_MS});return parseStickC(new Uint8Array(line.read(STICKC_LENGTH)));}
      catch{shut();return undefined;}
    },
    close:shut
  };
}
