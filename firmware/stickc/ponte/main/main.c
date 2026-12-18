// StickC «ponte» sul rover RoverC Pro: il rover risponde al robot (porta A) solo con lo StickC montato e acceso
// (prova del 26 novembre 2026). Il programma non comanda niente: G0 (dati) e G26 (clock), i fili del rover, restano
// con la resistenza interna verso i 3,3 V, lo stesso stato in cui il robot ha mosso il rover. La lucina rossa (G10)
// lampeggia brevemente ogni 3 secondi per dire che è acceso.
// Batteria (29 novembre 2026, utente: «Si continua a spegnere lo stick C. C'è modo di leggere la percentuale batteria
// dello stick C e mostrarla nell'app?»): lo StickC legge il suo chip di alimentazione (AXP192, dentro lo StickC su
// G21/G22) e risponde sugli stessi fili del rover all'indirizzo 0x40 con un pacchetto di 18 byte, rinnovato ogni
// 200 ms (l'ESP32 non può trattenere il clock: il pacchetto sta già pronto quando il robot legge):
//   0-1 'S' 'C'; 2 versione (1, 0 se il chip non risponde); 3 stato (registro 0x00: bit 7 ACIN presente, bit 5 VBUS
//   presente, bit 2 batteria in carica); 4 carica (0x01: bit 6 in carica, bit 5 batteria presente); 5 uscite (0x12:
//   bit 6 EXTEN, i 5 V verso il connettore); 6-7 batteria mV; 8-9 ACIN mV; 10-11 VBUS mV; 12-13 corrente di carica mA;
//   14-15 corrente di scarica mA (tutti little endian); 16 contatore; 17 controllo (somma dei byte 0-16, xor 0xA5).
// Sulla seriale (115200) una riga ogni 2 s con gli stessi numeri.
// Rover spento (29 novembre 2026, utente: «facciamo il punto 2»; prova: spento lo StickC, riacceso il rover, lo StickC
// non riparte da solo): senza corrente da fuori per 10 s lo StickC non si spegne ma dorme (sonno leggero dell'ESP32,
// niente risposta sui fili) e ogni 5 s guarda il chip di alimentazione; appena il rover torna acceso riprende da solo.
// Così la sua batteria dura molte ore invece di meno di due. Se la batteria si vuota del tutto, il chip lo spegne e
// serve il tasto, come prima. Mai il sonno profondo: al risveglio G0 (filo del rover) potrebbe essere basso.
// Schermo (29 novembre 2026, utente: «C'è modo di far vedere sul display dello stick C il valore della batteria?»,
// scelta «Al tasto, 10 s»): il tasto grande «M5» (G37) accende lo schermo per 10 s con percentuale, volt e stato
// («in carica», «carico», «rover spento»), anche mentre lo StickC dorme. È l'unica impostazione dell'alimentazione
// che il programma cambia, con il sì dell'utente: le uscite LDO2 (luce) e LDO3 (schermo) dell'AXP192, a 3,0 V come le
// accende M5Stack, solo per quei 10 s (registro 0x12 letto e riscritto cambiando solo i bit 2 e 3; il resto, compresa
// l'alimentazione dell'ESP32, non si tocca). Le misure del chip si accendono nel registro 0x82.
// Carica più veloce sul rover (29 novembre 2026, utente: «Troviamo una soluzione per questa batteria piccola», scelta
// «Carica più veloce», sì alla corrente di carica): charge.h decide, dalla salita della tensione, se lo StickC carica il
// pacco del rover (360 mA) o la sua batteria da sola (100 mA, come sempre). Si cambiano solo i bit 0-3 del registro 0x33
// (letto e riscritto); all'avvio e a ogni carica nuova si riparte da 100 mA. Per la temperatura del chip si accende la
// sua misura (registro 0x83, bit 7: solo una misura, come lo 0x82). Sullo schermo «carica veloce».
#include <stdio.h>
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/gpio.h"
#include "driver/i2c_master.h"
#include "driver/i2c_slave.h"
#include "driver/spi_master.h"
#include "esp_heap_caps.h"
#include "esp_sleep.h"
#include "charge.h"

#define LED 10
#define BUTTON 37                     // tasto «M5», basso quando è premuto (resistenza sulla scheda)
#define AXP_ADDRESS 0x34
#define BRIDGE_ADDRESS 0x40
#define RECORD_LENGTH 18
#define AWAY_TURNS 50                 // 10 s (giri da 200 ms) senza corrente da fuori prima di dormire
#define SLEEP_CHECK_US 5000000ULL     // dormendo, un controllo ogni 5 s
#define SHOW_MS 10000                 // schermo acceso dopo il tasto

// Schermo: è uno StickC **Plus** (visto dalla foto dell'utente, 14:23: il disegno pensato per l'ST7735S 80×160 dello
// StickC originale copriva solo un angolo, il resto era memoria non scritta). Lo schermo del Plus è un ST7789V2
// 135×240, stessi fili (SPI su G15/G13, CS G5, DC G23, RST G18) e stessa luce (LDO2); la parte visibile della sua
// memoria comincia alla colonna 52 e alla riga 40 (misurato da quella foto: con il verso di memoria 0x00 la zona
// scritta occupava proprio la parte attesa). Sul rover lo StickC sta coricato: si disegna per il lungo, 240×135
// (VIEW), e ogni riga dello schermo si riempie da lì, a strisce di 16 righe (la memoria non tiene tutto lo schermo).
// SCREEN_TURN gira il disegno di 180°. Solo bianco e nero; una cornice bianca segna i bordi della parte visibile.
#define LCD_MOSI 15
#define LCD_CLK 13
#define LCD_CS 5
#define LCD_DC 23
#define LCD_RST 18
#define LCD_W 135                     // colonne dello schermo
#define LCD_H 240                     // righe dello schermo
#define LCD_X 52
#define LCD_Y 40
#define VIEW_W 240                    // il disegno, per il lungo
#define VIEW_H 135
#define SCREEN_TURN 0
#define STRIP_ROWS 16

static i2c_master_dev_handle_t axp;
static i2c_slave_dev_handle_t bridge;

static int axpRead(uint8_t reg,uint8_t *out,size_t count){return i2c_master_transmit_receive(axp,&reg,1,out,count,50)==ESP_OK;}
static int axpWrite(uint8_t reg,uint8_t value){uint8_t bytes[2]={reg,value};return i2c_master_transmit(axp,bytes,2,50)==ESP_OK;}
static unsigned adc12(const uint8_t *b){return ((unsigned)b[0]<<4)|(b[1]&0x0F);}
static unsigned adc13(const uint8_t *b){return ((unsigned)b[0]<<5)|(b[1]&0x1F);}
static void put16(uint8_t *at,unsigned value){if(value>0xFFFF)value=0xFFFF;at[0]=value&0xFF;at[1]=value>>8;}
// Corrente da fuori: registro 0x00, bit 6 ACIN usabile, bit 4 VBUS usabile (il 5 V del rover entra da VBUS, misurato il
// 29 novembre). Se il chip non risponde si fa come se ci fosse: meglio sveglio che addormentato per sempre.
static int outsidePower(void){uint8_t s=0;if(!axpRead(0x00,&s,1))return 1;return (s&0x50)!=0;}
static const i2c_slave_config_t slave={.i2c_port=1,.sda_io_num=0,.scl_io_num=26,.clk_source=I2C_CLK_SRC_DEFAULT,.send_buf_depth=64,.receive_buf_depth=32,
  .slave_addr=BRIDGE_ADDRESS,.addr_bit_len=I2C_ADDR_BIT_LEN_7,.flags.enable_internal_pullup=1};
static void linesIdle(void){ // as before the bridge: the rover's two wires as inputs with the pull-up
  gpio_config_t lines={.pin_bit_mask=(1ULL<<0)|(1ULL<<26),.mode=GPIO_MODE_INPUT,.pull_up_en=GPIO_PULLUP_ENABLE,.pull_down_en=GPIO_PULLDOWN_DISABLE,.intr_type=GPIO_INTR_DISABLE};
  gpio_config(&lines);
}
static int bridgeOpen(void){if(i2c_new_slave_device(&slave,&bridge)==ESP_OK)return 1;bridge=NULL;linesIdle();return 0;}

// What the power chip says now.
typedef struct{int ok;uint8_t status[2],outputs;unsigned battery,acin,vbus,charge,discharge;}Power;
static Power powerNow(int haveAxp){
  Power p={0};uint8_t b[2];
  if(!haveAxp||!axpRead(0x00,p.status,2))return p;
  p.ok=1;axpRead(0x12,&p.outputs,1);
  if(axpRead(0x78,b,2))p.battery=adc12(b)*11/10;  // 1.1 mV a step
  if(axpRead(0x56,b,2))p.acin=adc12(b)*17/10;     // 1.7 mV
  if(axpRead(0x5A,b,2))p.vbus=adc12(b)*17/10;
  if(axpRead(0x7A,b,2))p.charge=adc13(b)/2;       // 0.5 mA
  if(axpRead(0x7C,b,2))p.discharge=adc13(b)/2;
  return p;
}
// Percent from the volts of one lithium cell: the same points as the robot's (firmware/stackchan-mod/stickc-wire.js
// STICKC_CURVE), so the screen and the app say the same.
static const unsigned CURVE[][2]={{3300,0},{3500,5},{3610,10},{3670,20},{3710,30},{3750,40},{3790,50},{3840,60},{3900,70},{3970,80},{4050,90},{4150,100}};
static unsigned percent(unsigned mv){
  const int n=sizeof CURVE/sizeof CURVE[0];
  if(mv<=CURVE[0][0])return 0;
  if(mv>=CURVE[n-1][0])return 100;
  for(int i=1;i<n;i++)if(mv<=CURVE[i][0]){unsigned a=CURVE[i-1][0],pa=CURVE[i-1][1],b=CURVE[i][0],pb=CURVE[i][1];return (pa*(b-a)+(pb-pa)*(mv-a)+(b-a)/2)/(b-a);}
  return 100;
}

// ---- Schermo ----
// Lettere 5×7 (una riga per byte, il bit 4 a sinistra): solo quelle che servono.
static const char GLYPH_CHARS[]="0123456789%,Vacinorvspetl";
static const uint8_t GLYPHS[][7]={
  {0x0E,0x11,0x13,0x15,0x19,0x11,0x0E},{0x04,0x0C,0x04,0x04,0x04,0x04,0x0E},{0x0E,0x11,0x01,0x02,0x04,0x08,0x1F},
  {0x1F,0x02,0x04,0x02,0x01,0x11,0x0E},{0x02,0x06,0x0A,0x12,0x1F,0x02,0x02},{0x1F,0x10,0x1E,0x01,0x01,0x11,0x0E},
  {0x06,0x08,0x10,0x1E,0x11,0x11,0x0E},{0x1F,0x01,0x02,0x04,0x08,0x08,0x08},{0x0E,0x11,0x11,0x0E,0x11,0x11,0x0E},
  {0x0E,0x11,0x11,0x0F,0x01,0x02,0x0C},{0x18,0x19,0x02,0x04,0x08,0x13,0x03},{0x00,0x00,0x00,0x00,0x0C,0x04,0x08},
  {0x11,0x11,0x11,0x11,0x11,0x0A,0x04},                                       // V
  {0x00,0x00,0x0E,0x01,0x0F,0x11,0x0F},{0x00,0x00,0x0E,0x10,0x10,0x11,0x0E},{0x04,0x00,0x0C,0x04,0x04,0x04,0x0E}, // a c i
  {0x00,0x00,0x16,0x19,0x11,0x11,0x11},{0x00,0x00,0x0E,0x11,0x11,0x11,0x0E},{0x00,0x00,0x16,0x19,0x10,0x10,0x10}, // n o r
  {0x00,0x00,0x11,0x11,0x11,0x0A,0x04},{0x00,0x00,0x0F,0x10,0x0E,0x01,0x1E},{0x00,0x00,0x1E,0x11,0x1E,0x10,0x10}, // v s p
  {0x00,0x00,0x0E,0x11,0x1F,0x10,0x0E},{0x08,0x08,0x1C,0x08,0x08,0x09,0x06},                                    // e t
  {0x0C,0x04,0x04,0x04,0x04,0x04,0x0E}};                                                                         // l
// The charge current (charge.h): only bits 0-3 of 0x33 change, the rest (on, 4.2 V, end current) stays as it is.
static int chargeFast=-1;             // -1: not yet written
static void chargeSet(int fast){
  uint8_t v;if(!axpRead(0x33,&v,1))return;
  const uint8_t want=(uint8_t)((v&0xF0)|(fast?CHARGE_FAST_BITS:CHARGE_SLOW_BITS));
  if(want!=v&&!axpWrite(0x33,want)){printf("PONTE: corrente di carica non scritta\n");return;}
  if(fast!=chargeFast)printf("PONTE: carica a %u mA (registro 0x33 %02x)\n",fast?CHARGE_FAST_MA:CHARGE_SLOW_MA,want);
  chargeFast=fast;
}
// The chip's own temperature (0x5E, 0.1 °C a step from -144.7 °C); below -40 when not read.
static int chipTemp(void){uint8_t b[2];if(!axpRead(0x5E,b,2))return -100;const unsigned raw=adc12(b);if(!raw)return -100;return (int)(raw/10)-145;}
static spi_device_handle_t lcd;
static uint8_t canvas[(VIEW_W*VIEW_H+7)/8]; // il disegno, un bit per punto
static uint16_t *strip;               // STRIP_ROWS righe dello schermo, adatte al DMA, prese una volta sola
static int screenLit;
static TickType_t screenUntil;

static void lcdSend(int data,const void *bytes,size_t n){
  if(!n)return;
  gpio_set_level(LCD_DC,data);
  spi_transaction_t t={.length=n*8};
  if(n<=4){t.flags=SPI_TRANS_USE_TXDATA;memcpy(t.tx_data,bytes,n);}else t.tx_buffer=bytes; // short ones never read from flash
  esp_err_t e=spi_device_polling_transmit(lcd,&t);
  if(e!=ESP_OK)printf("PONTE: schermo: invio di %u byte non riuscito (%d)\n",(unsigned)n,e);
}
static void lcdCmd(uint8_t command,const uint8_t *data,size_t n){lcdSend(0,&command,1);lcdSend(1,data,n);}
static void axpBits(uint8_t reg,uint8_t mask,int on){uint8_t v;if(axpRead(reg,&v,1))axpWrite(reg,on?(v|mask):(v&(uint8_t)~mask));}
static void pixel(int x,int y){if(x<0||y<0||x>=VIEW_W||y>=VIEW_H)return;int i=y*VIEW_W+x;canvas[i>>3]|=1<<(i&7);}
static int lit(int x,int y){int i=y*VIEW_W+x;return (canvas[i>>3]>>(i&7))&1;}
static void text(const char *s,int scale,int y){ // centred
  int n=strlen(s),width=n*5*scale+(n-1)*scale,x=(VIEW_W-width)/2;
  for(;*s;s++,x+=6*scale){
    const char *at=strchr(GLYPH_CHARS,*s);if(!at||*s==0)continue;
    const uint8_t *g=GLYPHS[at-GLYPH_CHARS];
    for(int row=0;row<7;row++)for(int col=0;col<5;col++)if(g[row]&(0x10>>col))
      for(int dy=0;dy<scale;dy++)for(int dx=0;dx<scale;dx++)pixel(x+col*scale+dx,y+row*scale+dy);
  }
}
static void lcdPins(int on){ // spento: tutti i fili dello schermo come ingressi liberi, niente corrente verso lo schermo senza alimentazione
  const int pins[]={LCD_MOSI,LCD_CLK,LCD_CS,LCD_DC,LCD_RST};
  for(int i=0;i<5;i++){gpio_reset_pin(pins[i]);if(!on){gpio_set_direction(pins[i],GPIO_MODE_INPUT);gpio_set_pull_mode(pins[i],GPIO_FLOATING);}}
}
static int lcdOpen(void){
  lcdPins(1);
  spi_bus_config_t bus={.mosi_io_num=LCD_MOSI,.miso_io_num=-1,.sclk_io_num=LCD_CLK,.quadwp_io_num=-1,.quadhd_io_num=-1,.max_transfer_sz=STRIP_ROWS*LCD_W*2};
  if(spi_bus_initialize(SPI2_HOST,&bus,SPI_DMA_CH_AUTO)!=ESP_OK)return 0;
  spi_device_interface_config_t dev={.clock_speed_hz=10*1000*1000,.mode=0,.spics_io_num=LCD_CS,.queue_size=1};
  if(spi_bus_add_device(SPI2_HOST,&dev,&lcd)!=ESP_OK){spi_bus_free(SPI2_HOST);return 0;}
  gpio_set_direction(LCD_DC,GPIO_MODE_OUTPUT);gpio_set_direction(LCD_RST,GPIO_MODE_OUTPUT);
  return 1;
}
static void lcdClose(void){spi_bus_remove_device(lcd);spi_bus_free(SPI2_HOST);lcdPins(0);}

static void screenOff(void){
  if(!screenLit)return;
  lcdCmd(0x28,NULL,0);lcdCmd(0x10,NULL,0); // DISPOFF, SLPIN
  axpBits(0x12,0x04,0);axpBits(0x12,0x08,0); // LDO2 (luce), poi LDO3 (schermo) spenti
  lcdClose();screenLit=0;
  printf("PONTE: schermo spento\n");
}
static void screenShow(const Power *p){
  if(!strip)strip=heap_caps_malloc(STRIP_ROWS*LCD_W*2,MALLOC_CAP_DMA);
  if(!strip){printf("PONTE: schermo: niente memoria\n");return;}
  if(!screenLit){
    if(!lcdOpen()){printf("PONTE: schermo: SPI non pronta\n");return;}
    axpWrite(0x28,0xCC);                 // LDO2 e LDO3 a 3,0 V (M5Stack)
    axpBits(0x12,0x08,1);                // LDO3: schermo acceso
    vTaskDelay(pdMS_TO_TICKS(20));
    gpio_set_level(LCD_RST,0);vTaskDelay(pdMS_TO_TICKS(10));gpio_set_level(LCD_RST,1);vTaskDelay(pdMS_TO_TICKS(120));
    lcdCmd(0x11,NULL,0);vTaskDelay(pdMS_TO_TICKS(120)); // SLPOUT
    lcdCmd(0x3A,(const uint8_t[]){0x55},1);            // 16 bit per punto
    lcdCmd(0x36,(const uint8_t[]){0x00},1);            // verso della memoria
    lcdCmd(0x21,NULL,0);                               // INVON: lo schermo IPS dello StickC vuole i colori invertiti
    screenLit=1;
  }
  memset(canvas,0,sizeof canvas);
  for(int x=0;x<VIEW_W;x++){pixel(x,0);pixel(x,VIEW_H-1);}
  for(int y=0;y<VIEW_H;y++){pixel(0,y);pixel(VIEW_W-1,y);}
  char line[16];
  if(!p->ok){text("err",6,46);}
  else{
    snprintf(line,sizeof line,"%u%%",percent(p->battery));text(line,6,10);
    snprintf(line,sizeof line,"%u,%02u V",p->battery/1000,(p->battery%1000+5)/10>=100?99:(p->battery%1000+5)/10);text(line,3,64);
    int powered=(p->status[0]&0x50)!=0,charging=(p->status[1]&0x40)!=0;
    text(charging?(chargeFast==1?"carica veloce":"in carica"):powered?"carico":"rover spento",3,98);
  }
  // The visible part of the screen's memory, its rows top to bottom, each filled from the drawing: the screen's row y
  // and column x are the drawing's column VIEW_W-1-y and row x (as the StickC lies on the rover).
  const uint8_t columns[]={0,LCD_X,0,LCD_X+LCD_W-1},rows[]={(LCD_Y>>8)&0xFF,LCD_Y&0xFF,((LCD_Y+LCD_H-1)>>8)&0xFF,(LCD_Y+LCD_H-1)&0xFF};
  lcdCmd(0x2A,columns,4);lcdCmd(0x2B,rows,4);lcdCmd(0x2C,NULL,0);
  for(int y0=0;y0<LCD_H;y0+=STRIP_ROWS){
    int count=LCD_H-y0<STRIP_ROWS?LCD_H-y0:STRIP_ROWS;
    for(int r=0;r<count;r++)for(int x=0;x<LCD_W;x++){
      int y=y0+r,vx=SCREEN_TURN?y:VIEW_W-1-y,vy=SCREEN_TURN?VIEW_H-1-x:x;
      strip[r*LCD_W+x]=lit(vx,vy)?0xFFFF:0;
    }
    lcdSend(1,strip,count*LCD_W*2);
  }
  lcdCmd(0x29,NULL,0);                   // DISPON
  axpBits(0x12,0x04,1);                  // LDO2: luce accesa, a disegno finito
  screenUntil=xTaskGetTickCount()+pdMS_TO_TICKS(SHOW_MS);
  printf("PONTE: schermo acceso per 10 s: %u mV\n",p->battery);
}
// The button: pressed now (low) and not a moment ago lights the screen (or renews its 10 s); afterwards it goes dark.
static int buttonWas;
static void buttonTurn(int haveAxp){
  int down=gpio_get_level(BUTTON)==0;
  if(down&&!buttonWas){Power p=powerNow(haveAxp);screenShow(&p);}
  buttonWas=down;
  if(screenLit&&(int32_t)(xTaskGetTickCount()-screenUntil)>=0)screenOff();
}

void app_main(void){
  gpio_reset_pin(LED);gpio_set_direction(LED,GPIO_MODE_OUTPUT);gpio_set_level(LED,1);
  gpio_config_t key={.pin_bit_mask=1ULL<<BUTTON,.mode=GPIO_MODE_INPUT,.pull_up_en=GPIO_PULLUP_DISABLE,.pull_down_en=GPIO_PULLDOWN_DISABLE,.intr_type=GPIO_INTR_DISABLE};
  gpio_config(&key);
  int haveAxp=0,haveBridge=0;
  i2c_master_bus_handle_t inside;
  i2c_master_bus_config_t master={.i2c_port=0,.sda_io_num=21,.scl_io_num=22,.clk_source=I2C_CLK_SRC_DEFAULT,.glitch_ignore_cnt=7,.flags.enable_internal_pullup=1};
  if(i2c_new_master_bus(&master,&inside)==ESP_OK){
    i2c_device_config_t chip={.dev_addr_length=I2C_ADDR_BIT_LEN_7,.device_address=AXP_ADDRESS,.scl_speed_hz=400000};
    uint8_t adc;
    if(i2c_master_bus_add_device(inside,&chip,&axp)==ESP_OK&&axpRead(0x82,&adc,1))haveAxp=axpWrite(0x82,adc|0xFC); // battery, ACIN and VBUS voltage and current
    if(haveAxp&&axpRead(0x83,&adc,1))axpWrite(0x83,adc|0x80); // the chip's temperature
  }
  if(haveAxp)chargeSet(0); // every start at 100 mA: the chip keeps the register across a restart of the ESP32
  ChargeWatch watch={0};
  haveBridge=bridgeOpen();
  printf("PONTE: chip di alimentazione %s, risposta sui fili del rover a 0x%02x %s\n",haveAxp?"letto":"NON letto",BRIDGE_ADDRESS,haveBridge?"pronta":"NON pronta");
  uint8_t sequence=0;
  unsigned away=0;
  for(unsigned turn=0;;turn++){
    uint8_t record[RECORD_LENGTH]={'S','C',1};
    Power p=powerNow(haveAxp);
    if(p.ok)away=(p.status[0]&0x50)?0:away+1;else record[2]=0;
    record[3]=p.status[0];record[4]=p.status[1];record[5]=p.outputs;
    put16(record+6,p.battery);put16(record+8,p.acin);put16(record+10,p.vbus);put16(record+12,p.charge);put16(record+14,p.discharge);
    record[16]=sequence++;
    unsigned sum=0;for(int i=0;i<17;i++)sum+=record[i];record[17]=(sum&0xFF)^0xA5;
    if(haveBridge){uint32_t written=0;i2c_slave_write(bridge,record,RECORD_LENGTH,&written,20);}
    // Once a second: the charge current for what is charging (charge.h). Charging: VBUS there (0x00 bit 5) and the chip
    // charging (0x01 bit 6).
    if(haveAxp&&p.ok&&turn%5==0){
      const int charging=(p.status[0]&0x20)&&(p.status[1]&0x40);
      const int fast=chargeStep(&watch,charging,p.battery,chipTemp(),(unsigned)(xTaskGetTickCount()*portTICK_PERIOD_MS));
      if(fast!=chargeFast)chargeSet(fast);
    }
    if(turn%10==0)printf("PONTE: batteria %u mV, ACIN %u mV, VBUS %u mV, carica %u mA (limite %u), scarica %u mA, stato %02x %02x, uscite %02x\n",p.battery,p.acin,p.vbus,p.charge,chargeFast==1?CHARGE_FAST_MA:CHARGE_SLOW_MA,p.discharge,p.status[0],p.status[1],p.outputs);
    // 200 ms in four steps of 50, looking at the button each time; every 3 s the light blinks for the first 50.
    int blink=turn%15==0;
    if(blink)gpio_set_level(LED,0);
    for(int step=0;step<4;step++){vTaskDelay(pdMS_TO_TICKS(50));if(blink&&step==0)gpio_set_level(LED,1);buttonTurn(haveAxp);}
    if(haveAxp&&away>=AWAY_TURNS&&!screenLit){
      chargeSet(0); // the next charge starts slow
      printf("PONTE: niente corrente da fuori da 10 s (rover spento?): dormo e controllo ogni 5 s, batteria %u mV\n",p.battery);
      if(haveBridge){i2c_del_slave_device(bridge);bridge=NULL;haveBridge=0;linesIdle();}
      gpio_set_level(LED,1);fflush(stdout);
      unsigned naps=0;
      do{
        esp_sleep_enable_timer_wakeup(SLEEP_CHECK_US);
        gpio_wakeup_enable(BUTTON,GPIO_INTR_LOW_LEVEL);esp_sleep_enable_gpio_wakeup();
        esp_light_sleep_start();
        gpio_wakeup_disable(BUTTON);naps++;
        if(esp_sleep_get_wakeup_causes()&(1UL<<ESP_SLEEP_WAKEUP_GPIO)){ // the button while asleep: the screen for its 10 s, awake
          {Power now=powerNow(haveAxp);screenShow(&now);buttonWas=1;}
          while(screenLit){vTaskDelay(pdMS_TO_TICKS(50));buttonTurn(haveAxp);}
          while(gpio_get_level(BUTTON)==0)vTaskDelay(pdMS_TO_TICKS(50)); // let it go before sleeping again
        }
      }while(!outsidePower());
      haveBridge=bridgeOpen();away=0;watch.started=0;
      printf("PONTE: corrente tornata dopo %u controlli: sveglio, risposta sui fili del rover %s\n",naps,haveBridge?"pronta":"NON pronta");
    }
  }
}
