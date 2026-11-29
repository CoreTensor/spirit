// SPDX-FileCopyrightText: 2026 CoreTensor Inc.
// SPDX-License-Identifier: CERN-OHL-S-2.0
//
// SPIRIT MCU ECP5 PLL + USRMCLK wrapper — Yosys synthesis glue only (not RTL source)
// GHDL's synthesis plugin crashes on ECP5 PLL hard macros, so the
// PLL must be added at the Yosys level.
//
// PLL: 12 MHz -> 24 MHz
// f_pfd = 12/1 = 12 MHz, f_vco = 12 * 2 * 25 = 600 MHz, f_out = 600/25 = 24 MHz
//
// USRMCLK routes the SPI clock from user logic to the config flash MCLK pin.
// SPI data/CS pins are regular I/O and appear in the LPF file.

module spirit_ecp5_top (
    input  wire       clk_i,
    output wire [7:0] led_o,

    // SPI flash pins (directly to CABGA381 balls via LPF)
    output wire       spi_cs_n_o,    // CSSPIN (R2)
    output wire       spi_mosi_o,    // DQ0 / MOSI (W2)
    input  wire       spi_miso_i,    // DQ1 / MISO (V2)
    output wire       spi_wp_o,      // DQ2 / WP# (Y2) — drive high for x1
    output wire       spi_hold_o     // DQ3 / HOLD# (W1) — drive high for x1
);
    wire sys_clk;
    wire pll_lock;

    // SPI wires between VHDL core and pin mapping
    wire spi_sclk_int;
    wire spi_cs_n_int;
    wire [3:0] spi_io_o_int;
    wire [3:0] spi_io_i_int;
    wire [3:0] spi_io_t_int;

    EHXPLLL #(
        .PLLRST_ENA      ("DISABLED"),
        .INTFB_WAKE      ("DISABLED"),
        .STDBY_ENABLE    ("DISABLED"),
        .DPHASE_SOURCE   ("DISABLED"),
        .OUTDIVIDER_MUXA ("DIVA"),
        .OUTDIVIDER_MUXB ("DIVB"),
        .OUTDIVIDER_MUXC ("DIVC"),
        .OUTDIVIDER_MUXD ("DIVD"),
        .CLKI_DIV        (1),
        .CLKFB_DIV       (2),
        .CLKOP_DIV       (25),
        .CLKOP_ENABLE    ("ENABLED"),
        .CLKOP_CPHASE    (24),
        .CLKOP_FPHASE    (0),
        .FEEDBK_PATH     ("CLKOP"),
        .CLKOS_ENABLE    ("DISABLED"),
        .CLKOS_DIV       (1),
        .CLKOS_CPHASE    (0),
        .CLKOS_FPHASE    (0),
        .CLKOS2_ENABLE   ("DISABLED"),
        .CLKOS2_DIV      (1),
        .CLKOS2_CPHASE   (0),
        .CLKOS2_FPHASE   (0),
        .CLKOS3_ENABLE   ("DISABLED"),
        .CLKOS3_DIV      (1),
        .CLKOS3_CPHASE   (0),
        .CLKOS3_FPHASE   (0)
    ) u_pll (
        .CLKI         (clk_i),
        .CLKFB        (sys_clk),
        .RST          (1'b0),
        .STDBY        (1'b0),
        .PLLWAKESYNC  (1'b0),
        .PHASESEL1    (1'b0),
        .PHASESEL0    (1'b0),
        .PHASEDIR     (1'b0),
        .PHASESTEP    (1'b0),
        .PHASELOADREG (1'b0),
        .ENCLKOP      (1'b1),
        .ENCLKOS      (1'b0),
        .ENCLKOS2     (1'b0),
        .ENCLKOS3     (1'b0),
        .CLKOP        (sys_clk),
        .CLKOS        (),
        .CLKOS2       (),
        .CLKOS3       (),
        .LOCK         (pll_lock),
        .INTLOCK      (),
        .REFCLK       (),
        .CLKINTFB     ()
    );

    // -----------------------------------------------------------------------
    // USRMCLK: route SPI clock to flash MCLK pin
    // -----------------------------------------------------------------------
    USRMCLK u_mclk (
        .USRMCLKI  (spi_sclk_int),
        .USRMCLKTS (spi_cs_n_int)    // Gate clock when CS deasserted
    );

    // -----------------------------------------------------------------------
    // VHDL MCU Core (elaborated by GHDL, renamed by Yosys)
    // -----------------------------------------------------------------------
    spirit_ecp5_core u_core (
        .sys_clk  (sys_clk),
        .pll_lock (pll_lock),
        .led_o    (led_o),
        .spi_sclk (spi_sclk_int),
        .spi_cs_n (spi_cs_n_int),
        .spi_io_o (spi_io_o_int),
        .spi_io_i (spi_io_i_int),
        .spi_io_t (spi_io_t_int)
    );

    // -----------------------------------------------------------------------
    // SPI pin mapping (x1 mode: MOSI output, MISO input, WP/HOLD high)
    // -----------------------------------------------------------------------
    assign spi_cs_n_o = spi_cs_n_int;
    assign spi_mosi_o = spi_io_o_int[0];         // DQ0 = MOSI (always output in x1)

    // MISO input on DQ1
    assign spi_io_i_int = {1'b1, 1'b1, spi_miso_i, 1'b0};  // {DQ3, DQ2, DQ1/MISO, DQ0}

    // WP# and HOLD# driven high (deasserted) for x1 mode
    assign spi_wp_o   = 1'b1;
    assign spi_hold_o = 1'b1;

endmodule
