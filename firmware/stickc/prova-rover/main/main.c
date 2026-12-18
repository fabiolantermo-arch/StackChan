// Prova del rover RoverC Pro dallo StickC: I2C su G0 (dati) e G26 (clock), indirizzo 0x38.
// Cerca chi risponde, poi fa girare le quattro ruote a impulsi (avanti, fermo, indietro, fermo) per 5 volte e si ferma.
#include <stdio.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/i2c_master.h"
#include "driver/gpio.h"

#define LED 10
static i2c_master_bus_handle_t bus;
static i2c_master_dev_handle_t rover;

static esp_err_t wheels(int8_t a,int8_t b,int8_t c,int8_t d){
  uint8_t m[5]={0x00,(uint8_t)a,(uint8_t)b,(uint8_t)c,(uint8_t)d};
  return i2c_master_transmit(rover,m,5,100);
}

void app_main(void){
  gpio_reset_pin(LED);gpio_set_direction(LED,GPIO_MODE_OUTPUT);gpio_set_level(LED,1);
  i2c_master_bus_config_t cfg={.i2c_port=0,.sda_io_num=0,.scl_io_num=26,.clk_source=I2C_CLK_SRC_DEFAULT,
    .glitch_ignore_cnt=7,.flags.enable_internal_pullup=true};
  ESP_ERROR_CHECK(i2c_new_master_bus(&cfg,&bus));
  vTaskDelay(pdMS_TO_TICKS(1500));
  printf("PROVA: cerco sul bus del rover (G0/G26)\n");
  int found=0;
  for(int a=0x08;a<0x78;a++)if(i2c_master_probe(bus,a,50)==ESP_OK){printf("PROVA: risponde 0x%02x\n",a);if(a==0x38)found=1;}
  if(!found){printf("PROVA: rover NON trovato\n");
    for(;;){gpio_set_level(LED,0);vTaskDelay(pdMS_TO_TICKS(100));gpio_set_level(LED,1);vTaskDelay(pdMS_TO_TICKS(900));}}
  i2c_device_config_t dev={.dev_addr_length=I2C_ADDR_BIT_LEN_7,.device_address=0x38,.scl_speed_hz=100000};
  ESP_ERROR_CHECK(i2c_master_bus_add_device(bus,&dev,&rover));
  printf("PROVA: rover trovato\n");
  // Parte 1: come la prova del robot (gira a destra, velocità 30, 0,6 s), 3 volte.
  for(int i=1;i<=3;i++){gpio_set_level(LED,0);
    printf("PROVA: %d gira 30 %s\n",i,esp_err_to_name(wheels(-30,30,-30,30)));vTaskDelay(pdMS_TO_TICKS(600));
    printf("PROVA: %d fermo %s\n",i,esp_err_to_name(wheels(0,0,0,0)));gpio_set_level(LED,1);vTaskDelay(pdMS_TO_TICKS(1400));}
  vTaskDelay(pdMS_TO_TICKS(3000));
  // Parte 2: tutte le ruote avanti e indietro a 50, 3 volte.
  for(int i=1;i<=3;i++){
    gpio_set_level(LED,0);printf("PROVA: %d avanti 50 %s\n",i,esp_err_to_name(wheels(50,50,50,50)));vTaskDelay(pdMS_TO_TICKS(1000));
    printf("PROVA: %d fermo %s\n",i,esp_err_to_name(wheels(0,0,0,0)));gpio_set_level(LED,1);vTaskDelay(pdMS_TO_TICKS(1000));
    gpio_set_level(LED,0);printf("PROVA: %d indietro 50 %s\n",i,esp_err_to_name(wheels(-50,-50,-50,-50)));vTaskDelay(pdMS_TO_TICKS(1000));
    printf("PROVA: %d fermo %s\n",i,esp_err_to_name(wheels(0,0,0,0)));gpio_set_level(LED,1);vTaskDelay(pdMS_TO_TICKS(1000));}
  for(int i=0;i<3;i++)wheels(0,0,0,0);
  printf("PROVA: finita, ruote ferme\n");
  for(;;)vTaskDelay(pdMS_TO_TICKS(1000));
}
