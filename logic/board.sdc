# pio_begin
if { ! [info exists ::HSI_PERIOD] } {
  set ::HSI_PERIOD 100.0
}
create_clock -name PIN_HSI -period $::HSI_PERIOD [get_ports PIN_HSI]
set_clock_groups -asynchronous -group PIN_HSI
if { ! [info exists ::HSE_PERIOD] } {
  set ::HSE_PERIOD 83.33333333333333
}
create_clock -name PIN_HSE -period $::HSE_PERIOD [get_ports PIN_HSE]
set_clock_groups -asynchronous -group PIN_HSE
if { ! [info exists ::OSC_PERIOD] } {
  set ::OSC_PERIOD 125.0
}
create_clock -name PIN_OSC -period $::OSC_PERIOD [get_ports PIN_OSC]
set_clock_groups -asynchronous -group PIN_OSC
derive_pll_clocks -create_base_clocks
set_false_path -from rv32|resetn_out
# pio_end

derive_pll_clocks -create_base_clocks

# 14MHz set. (XCLK=28MHz)
create_clock -name dvp0_pclk -period 71.42857142857143 [get_ports dvp0_pclk]
create_clock -name dvp1_pclk -period 71.42857142857143 [get_ports dvp1_pclk]
create_clock -name dvp2_pclk -period 71.42857142857143 [get_ports dvp2_pclk]

# pclk is async to pll (SYSCLK: clkout0, BUSCLK: clkout3)
set_clock_groups -asynchronous -group [get_clocks {pll_inst|clkout0 pll_inst|clkout3}] -group [get_clocks dvp0_pclk]
set_clock_groups -asynchronous -group [get_clocks {pll_inst|clkout0 pll_inst|clkout3}] -group [get_clocks dvp1_pclk]
set_clock_groups -asynchronous -group [get_clocks {pll_inst|clkout0 pll_inst|clkout3}] -group [get_clocks dvp2_pclk]
