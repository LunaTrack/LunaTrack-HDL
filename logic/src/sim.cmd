..\..\sv2v common.sv main.sv dvp.sv spatial_dpcm.sv tdp256x2.sv rice.sv bitpacker.sv pipeline.sv ahb_mem16x3_master.sv > gen.v
@REM del main.vcd
@REM iverilog -g2012 -o out.vvp common.sv sim\sim_main.sv sim\dvp_input.sv main.sv dvp.sv spatial_dpcm.sv tdp256x2.sv rice.sv bitpacker.sv pipeline.sv ahb_mem16x3_master.sv && vvp out.vvp && gtkwave main.vcd --rcvar "do_initial_zoom_fit yes"