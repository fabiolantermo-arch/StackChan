// Prova sul Mac della carica veloce (main/charge.h). cc -std=c11 -Wall -Wextra -o /tmp/charge-test charge-test.c && /tmp/charge-test
#include <assert.h>
#include <stdio.h>
#include "../main/charge.h"

// A battery charging: millivolts at time t (ms), rising `slow` mV a minute at 100 mA and `fast` at 360 mA, with `step`
// mV more at once while the current is high (its inner resistance). Steps of 1 s; gives the ms at which it went fast
// (or 0) and how many seconds it stayed fast at most in one go.
typedef struct{unsigned fastAt,fastLongest,fastSeconds;}Run;
static Run charge(unsigned start,double slow,double fast,unsigned step,unsigned seconds,int temp){
  ChargeWatch w={0};Run r={0};double mv=start;int on=0;unsigned inRow=0;
  for(unsigned s=0;s<seconds;s++){
    mv+=(on?fast:slow)/60.0;
    on=chargeStep(&w,1,(unsigned)(mv+(on?step:0)),temp,s*1000u);
    if(on){if(!r.fastAt)r.fastAt=s*1000u;inRow++;r.fastSeconds++;if(inRow>r.fastLongest)r.fastLongest=inRow;}else inRow=0;
  }
  return r;
}

int main(void){
  // On the rover (the big pack): 100 mA for 2 minutes, then fast, and it stays fast.
  Run pack=charge(3600,12,20,40,900,30);
  assert(pack.fastAt>=TEST_MS&&pack.fastAt<=TEST_MS+2000);
  assert(pack.fastSeconds>=900-TEST_MS/1000-2);
  // And slow again once above FAST_TOP_MV (the end of the charge).
  assert(charge(3600,12,20,40,3600,30).fastLongest<3600-TEST_MS/1000-2);
  // Alone (the small battery): never fast.
  Run alone=charge(3600,70,260,80,1800,30);
  assert(alone.fastAt==0);
  // Near full, too hot, temperature not read: never fast.
  assert(charge(4010,5,15,40,600,30).fastAt==0);
  assert(charge(3600,12,45,40,600,60).fastAt==0);
  assert(charge(3600,12,45,40,600,-100).fastAt==0);

  // Fast on the rover, then taken off: +70 mV at once, and the small battery rises fast. Slow at once.
  {ChargeWatch w={0};unsigned t=0,mv=3600;int on=0;
   for(;t<=TEST_MS+20000;t+=1000){if(t%5000==0)mv+=1;on=chargeStep(&w,1,mv+(on?40:0),30,t);}
   assert(on);
   mv+=70;on=chargeStep(&w,1,mv+40,30,t);assert(!on);}

  // Taken as the pack by mistake, then rising as the small battery does at 360 mA: back to 100 mA within the guard.
  {ChargeWatch w={0};unsigned t=0;double mv=3600;int on=0;unsigned fastFor=0;
   for(;t<TEST_MS;t+=1000)on=chargeStep(&w,1,(unsigned)(mv+=0.2),30,t);
   for(;t<TEST_MS+60000;t+=1000){mv+=on?260.0/60:70.0/60;on=chargeStep(&w,1,(unsigned)mv+(on?40:0),30,t);if(on)fastFor++;else break;}
   assert(!on&&fastFor<=SETTLE_MS/1000+GUARD_MS/1000+2);}

  // Charging stops (unplugged, or full): slow; plugged again: tested again from the start.
  {ChargeWatch w={0};unsigned t=0;int on=0;
   for(;t<=TEST_MS+2000;t+=1000)on=chargeStep(&w,1,3600+t/10000,30,t);
   assert(on);
   assert(!chargeStep(&w,0,3700,30,t));
   assert(!chargeStep(&w,1,3700,30,t+1000));
   assert(!chargeStep(&w,1,3700,30,t+TEST_MS/2));}
  printf("PASS carica veloce solo sul pacco del rover (%u s per decidere, %u s veloce su 900)\n",pack.fastAt/1000,pack.fastSeconds);
  return 0;
}
