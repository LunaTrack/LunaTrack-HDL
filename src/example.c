#include <board.h>

// freq = VCO / (2 * (div + 1))
int set_clkout4_div(int div) {
    // I dont exactly know how these work internally. but it works.
    // Basic idea is to set MCU in HSI clock mode, and then enable FCB peripheral, and turn off FPGA fabric
    // then modify PLL configuration, and then power up FPGA and then now FCB is not needed so disable it.
    PERIPHERAL_ENABLE(FCB, 0);

    FCB_DeActivate();

    SYS_SwitchHSIClock();
    
    FCB_PLL_Typedef pllve;
    FCB_ReadPLLConfig(&pllve);
    
    // enable CLK4
    pllve.CLKDIV4_EN = 1;

    // basically just copy CLKOUT3 (BUS_CLK) settings
    pllve.CLKOUT4_CASCADE = pllve.CLKOUT3_CASCADE;
    pllve.CLKOUT4_PHASE = pllve.CLKOUT3_PHASE;
    pllve.CLKDIV4_EN = pllve.CLKDIV3_EN;
    pllve.CLKOUT4_DEL = pllve.CLKOUT3_DEL;
    pllve.CLKOUT4_TRIM = pllve.CLKOUT3_TRIM;
    pllve.CLKOUT4_BYPASS = pllve.CLKOUT3_BYPASS;

    // but modify dividers
    pllve.CLKOUT4_HIGH = div;
    pllve.CLKOUT4_LOW = div;

    FCB_WritePLLConfig(&pllve);
    
    FCB_Activate();

    PERIPHERAL_DISABLE(FCB, 0);
}

int main(void) {
    board_init();

    printf("Hello World!\n");
}
