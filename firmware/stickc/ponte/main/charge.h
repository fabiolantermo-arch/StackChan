// Carica più veloce sul rover (29 novembre 2026, utente: «di nuovo ho scaricato lo stack C. Troviamo una soluzione per
// questa batteria piccola», scelta «Carica più veloce»; sì dell'utente alla corrente di carica dell'AXP192, registro
// 0x33 bit 0-3, e a nient'altro). Sul rover la batteria dello StickC (120 mAh) è unita a quella del rover (misurato il
// 29 novembre: insieme circa 820 mAh, stima) e si carica solo dalla USB-C dello StickC, a 100 mA: circa 9 ore. A 360 mA
// circa 2,5 ore. Da sola, fuori dal rover, la batteria piccola non deve mai prendere 360 mA (3 volte la sua capacità).
// Come lo si sa senza sensori: dalla salita della tensione. A 100 mA il pacco del rover sale di 10-15 mV al minuto, la
// batteria piccola da sola di circa 70 (misure del 29 novembre, 14:28-14:33). Quindi:
//  - ogni carica comincia a 100 mA e per TEST_MS si guarda quanto sale: meno di TEST_RISE_MV, è il pacco del rover;
//  - a 360 mA si controlla ogni GUARD_MS (dopo SETTLE_MS, il salto dovuto alla corrente più alta): più di GUARD_RISE_MV
//    di salita, o un salto di JUMP_MV da una lettura all'altra (lo StickC tolto dal rover: +70 mV di colpo), di nuovo
//    100 mA e una prova nuova;
//  - sempre 100 mA sopra FAST_TOP_MV (la carica finisce comunque piano), con il chip oltre HOT_C o a temperatura non
//    letta, e quando non carica (la carica dopo ricomincia lenta).
// Puro, senza il chip: provato sul Mac (test/charge-test.c).
#ifndef PONTE_CHARGE_H
#define PONTE_CHARGE_H

#define CHARGE_SLOW_MA 100u
#define CHARGE_FAST_MA 360u
#define CHARGE_SLOW_BITS 0x0u        // registro 0x33, bit 0-3: 100 mA
#define CHARGE_FAST_BITS 0x3u        // 360 mA
#define TEST_MS 120000u
#define TEST_RISE_MV 50u
#define SETTLE_MS 5000u
#define GUARD_MS 15000u
#define GUARD_RISE_MV 30u
#define JUMP_MV 40u
#define FAST_TOP_MV 4000u
#define HOT_C 55

typedef struct{int fast;unsigned since,fromMv,lastMv,settleUntil,started;}ChargeWatch;

static unsigned riseOf(unsigned from,unsigned to){return to>from?to-from:0;}
static void chargeRestart(ChargeWatch *w,unsigned mv,unsigned now){w->fast=0;w->since=now;w->fromMv=mv;w->lastMv=mv;w->started=1;}

// Called about once a second. charging: the chip says it charges (VBUS present and charging). mv: battery millivolts.
// tempC: the chip's own temperature, or below -40 when not read. Gives 1 when the charge may be fast.
static int chargeStep(ChargeWatch *w,int charging,unsigned mv,int tempC,unsigned now){
  if(!charging||!mv||!w->started){chargeRestart(w,mv,now);return 0;}
  const int settling=w->fast&&(int)(now-w->settleUntil)<0;
  const int jump=!settling&&mv>w->lastMv+JUMP_MV;
  w->lastMv=mv;
  if(mv>=FAST_TOP_MV||tempC<-40||tempC>HOT_C||jump){chargeRestart(w,mv,now);return 0;}
  if(!w->fast){
    if(now-w->since<TEST_MS)return 0;
    if(riseOf(w->fromMv,mv)<TEST_RISE_MV){w->fast=1;w->settleUntil=now+SETTLE_MS;w->since=now+SETTLE_MS;w->fromMv=0;return 1;}
    w->since=now;w->fromMv=mv;return 0; // rose too fast: the small battery alone, or nearly empty; test again
  }
  if(settling)return 1;
  if(!w->fromMv){w->fromMv=mv;w->since=now;return 1;} // the first reading after the settling
  if(now-w->since>=GUARD_MS){
    const unsigned rise=riseOf(w->fromMv,mv);w->since=now;w->fromMv=mv;
    if(rise>GUARD_RISE_MV){chargeRestart(w,mv,now);return 0;}
  }
  return 1;
}

#endif
