## Basys 3 (XC7A35T-1CPG236C) constraints for eq_board_top with a Pmod I2S2 on JA.
##
## Checked 2026-10-31 against Digilent's Basys-3-Master.xdc (clk, BTNC, LED0,
## LED1, JA1..JA10) and the Pmod I2S2 reference manual / schematic netlist
## (J1 pins 1-4 DAC, 7-10 ADC). Set Pmod I2S2 jumper JP1 to SLV before use.

set_property -dict {PACKAGE_PIN W5  IOSTANDARD LVCMOS33} [get_ports clk]
create_clock -period 10.000 -name sys_clk [get_ports clk]

set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports btn_rst]
set_property -dict {PACKAGE_PIN U16 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN E19 IOSTANDARD LVCMOS33} [get_ports {led[1]}]

## Pmod JA, top row = DAC (CS4344)
set_property -dict {PACKAGE_PIN J1  IOSTANDARD LVCMOS33} [get_ports dac_mclk]
set_property -dict {PACKAGE_PIN L2  IOSTANDARD LVCMOS33} [get_ports dac_lrck]
set_property -dict {PACKAGE_PIN J2  IOSTANDARD LVCMOS33} [get_ports dac_sclk]
set_property -dict {PACKAGE_PIN G2  IOSTANDARD LVCMOS33} [get_ports dac_sdin]

## Pmod JA, bottom row = ADC (CS5343)
set_property -dict {PACKAGE_PIN H1  IOSTANDARD LVCMOS33} [get_ports adc_mclk]
set_property -dict {PACKAGE_PIN K2  IOSTANDARD LVCMOS33} [get_ports adc_lrck]
set_property -dict {PACKAGE_PIN H2  IOSTANDARD LVCMOS33} [get_ports adc_sclk]
set_property -dict {PACKAGE_PIN G3  IOSTANDARD LVCMOS33} [get_ports adc_sdout]

## Asynchronous inputs and slow status outputs
set_false_path -from [get_ports {btn_rst adc_sdout}]
set_false_path -to   [get_ports {led[*]}]

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
