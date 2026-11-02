#!/bin/bash
# Orange Pi Ai Fly 40Pin GPIO 全闪测试 v2
# 按引脚顺序依次闪烁所有可用 GPIO
#
# GPIO sysfs 编号 = chip * 8 + pin
# 例: GPIO10_3 = 10*8+3 = 83

GPIO_LIST=(
  132   # Pin  3: GPIO16_4  SPI0_SD0  / I2C2_SDA
  131   # Pin  5: GPIO16_3  SPI0_SCLK / I2C2_SCL
    4   # Pin  7: GPIO0_4   PMU_OUT15_1N
   49   # Pin  8: GPIO6_1   UART2_TXD
   48   # Pin 10: GPIO6_0   UART2_RXD
   90   # Pin 11: GPIO1_12  UART4_RXD
   84   # Pin 12: GPIO10_4
   91   # Pin 13: GPIO1_13  UART4_TXD
   17   # Pin 15: GPIO2_1   PWM0
   18   # Pin 16: GPIO2_2
   85   # Pin 18: GPIO10_5
  101   # Pin 19: GPIO12_5  I2C5_SDA  / SPI1_MOSI
  100   # Pin 21: GPIO12_4  I2C4_SCL  / SPI1_MISO
  128   # Pin 22: GPIO16_0
  102   # Pin 23: GPIO12_6  I2C5_SCL  / SPI1_SCLK
   99   # Pin 24: GPIO12_3  SPI1_CSN0 / I2C4_SDA
   98   # Pin 26: GPIO12_2  SPI1_CSN1
  134   # Pin 27: GPIO16_6  SPI0_CS   / I2C3_SDA
  133   # Pin 28: GPIO16_5  I2C3_SCL  / SPI0_SDI
   77   # Pin 29: GPIO9_5
   78   # Pin 31: GPIO9_6
   15   # Pin 32: GPIO1_7
  109   # Pin 33: GPIO13_5
   83   # Pin 35: GPIO10_3
   16   # Pin 36: GPIO2_0
   79   # Pin 37: GPIO9_7
   81   # Pin 38: GPIO10_1
   82   # Pin 40: GPIO10_2
)

blink_gpio.sh "${GPIO_LIST[@]}"
