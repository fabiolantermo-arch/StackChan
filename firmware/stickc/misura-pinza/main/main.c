// Misura della pinza dallo StickC (27 novembre 2026): parte aperta (15). Tasto M5 (G37): +5 gradi. Tasto sul fianco
// (G39): subito aperta (15). Mai oltre 90. Ogni angolo scritto viene stampato sulla seriale.
#include <stdio.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/i2c_master.h"
#include "driver/gpio.h"
static i2c_master_dev_handle_t rover;
static int angle=15;
static void put(void){uint8_t m[2]={0x10,(uint8_t)angle};printf("PINZA: angolo %d %s\n",angle,esp_err_to_name(i2c_master_transmit(rover,m,2,100)));}
void app_main(void){
  gpio_config_t keys={.pin_bit_mask=(1ULL<<37)|(1ULL<<39),.mode=GPIO_MODE_INPUT};gpio_config(&keys);
  gpio_reset_pin(10);gpio_set_direction(10,GPIO_MODE_OUTPUT);gpio_set_level(10,1);
  i2c_master_bus_handle_t bus;
  i2c_master_bus_config_t cfg={.i2c_port=0,.sda_io_num=0,.scl_io_num=26,.clk_source=I2C_CLK_SRC_DEFAULT,.glitch_ignore_cnt=7,.flags.enable_internal_pullup=true};
  ESP_ERROR_CHECK(i2c_new_master_bus(&cfg,&bus));
  i2c_device_config_t dev={.dev_addr_length=I2C_ADDR_BIT_LEN_7,.device_address=0x38,.scl_speed_hz=100000};
  ESP_ERROR_CHECK(i2c_master_bus_add_device(bus,&dev,&rover));
  vTaskDelay(pdMS_TO_TICKS(1000));
  uint8_t stop[5]={0,0,0,0,0};printf("PINZA: ruote ferme %s\n",esp_err_to_name(i2c_master_transmit(rover,stop,5,100)));
  put();
  int a0=1,b0=1;
  for(;;){
    int a=gpio_get_level(37),b=gpio_get_level(39);
    if(!a&&a0){if(angle<90){angle+=5;}put();gpio_set_level(10,0);vTaskDelay(pdMS_TO_TICKS(80));gpio_set_level(10,1);}
    if(!b&&b0){angle=15;put();}
    a0=a;b0=b;vTaskDelay(pdMS_TO_TICKS(30));
  }
}
