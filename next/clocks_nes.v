// NESNext clocks for the ZX Spectrum Next (Artix-7)
//
// NESNext 0.4, as SNESNext 0.12 (and PCENext 0.8): integer HDMI clocks off
// the oscillator, and the console's clocks made from the pixel clock, so a
// NES line is a whole number of output lines.  Until 0.3 the NES ran from
// one MMCM (21.484 MHz) and the 640x480 picture from another at 25.3125 MHz
// (0.55 % off the standard 25.175), through a frame buffer.
//
//   pllv: 50 MHz x 27 = 1350 MHz VCO
//     clk_pix  = 1350 / 50 = 27.000 MHz   720x480p pixel clock (CEA exact)
//     clk_pix5 = 1350 / 10 = 135.00 MHz   480p HDMI serialiser (5 x clk_pix)
//     clk_ph   = clk_pix, +27 deg (2.8 ns) VGA DAC data
//   mmcm: 27 MHz x 31 = 837 MHz VCO
//     clk_nes  = 837 / 39   = 21.4615 MHz the NES's master clock (real
//                                          21.4773: 0.07 % slow)
//     clk_mem  = 837 / 9.75 = 85.846 MHz  the SRAM (4 x clk_nes, in phase,
//                                          as MiST's SDRAM and NES clocks)
//   pll:  27 MHz x 55 = 1485 MHz VCO
//     clk_hd   = 1485 / 20 = 74.250 MHz   1280x720p pixel clock (CEA exact)
//     clk_hd5  = 1485 / 4  = 371.25 MHz   720p HDMI serialiser
//   clk_sys  = the 50 MHz oscillator itself: the control CPU (its crossings
//              to the NES are toggles and levels, as before)
//
// clk_nes = 27 x 31/39 = 27 x 1364/1716, so a NES line (341 dots of 4
// master clocks, 1364, in every region: MiST's core keeps the PPU at /4 for
// PAL too and has no short line) lasts exactly two 858-clock 480p lines, or
// three 1573-clock 720p lines (1716 x 74.25/27 = 4719 = 3 x 1573).
//
// clk_mem must be exactly four times clk_nes with aligned edges (the SRAM
// controller and the NES pass signals straight across).  Both come from the
// one VCO, counters released together, phase 0: clk_nes is an integer /39,
// clk_mem the fractional CLKOUT0 at 9.75 (the fractional counter steps in
// eighths of a VCO period, so 9.75 is exact and every clk_mem period is the
// same 9.75 VCO periods: every fourth clk_mem rising edge falls on a clk_nes
// one).  The fractional CLKOUT0 takes CLKOUT5's counter, so clk_nes is on
// CLKOUT1; CLKFBOUT stays integer.  No integer arrangement exists
// (4 x 27 x 31/39 needs a VCO of 3348 MHz).
//
// clk_vid / clk_vid5 are the output's pixel and serialiser clocks: the 480p
// pair, or the 720p pair when sel720 (BUFGMUX_CTRL, glitch free).
//
// GPL-2.0-or-later

module clocks_nes
(
	input  clk_50,
	input  sel720,
	output clk_sys,
	output clk_mem,
	output clk_nes,
	output clk_pix,
	output clk_ph,
	output clk_vid,
	output clk_vid5,
	output locked
);

wire clk_50b;
BUFG b50 (.I(clk_50), .O(clk_50b));
assign clk_sys = clk_50b;

// ---- 480p clocks: integer PLL off the oscillator
wire vfb, vfb_buf, v0, v1, v2, locked_v;
PLLE2_BASE #(
	.BANDWIDTH      ("OPTIMIZED"),
	.CLKIN1_PERIOD  (20.0),
	.DIVCLK_DIVIDE  (1),
	.CLKFBOUT_MULT  (27),        // VCO 1350 MHz
	.CLKOUT0_DIVIDE (50),        // 27.000 MHz
	.CLKOUT1_DIVIDE (10),        // 135.00 MHz
	.CLKOUT2_DIVIDE (50),        // 27.000 MHz, delayed
	.CLKOUT2_PHASE  (27.0),      // a multiple of 45/50 degrees: 30 steps, 2.8 ns
	.STARTUP_WAIT   ("FALSE")
) pllv (
	.CLKIN1  (clk_50b),
	.CLKFBIN (vfb_buf),
	.CLKFBOUT(vfb),
	.CLKOUT0 (v0),
	.CLKOUT1 (v1),
	.CLKOUT2 (v2),
	.CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
	.LOCKED  (locked_v),
	.PWRDWN  (1'b0),
	.RST     (1'b0)
);
BUFG bvfb (.I(vfb), .O(vfb_buf));
BUFG b1   (.I(v0), .O(clk_pix));
BUFG b3   (.I(v2), .O(clk_ph));

// ---- the console clocks, from clk_pix
wire clkfb, clkfb_buf, c0, c1, locked_m;
MMCME2_BASE #(
	.BANDWIDTH        ("OPTIMIZED"),
	.CLKIN1_PERIOD    (37.037),
	.DIVCLK_DIVIDE    (1),
	.CLKFBOUT_MULT_F  (31.0),    // VCO 837 MHz
	.CLKFBOUT_PHASE   (0.0),
	.CLKOUT0_DIVIDE_F (9.75),    // 85.846 MHz: clk_mem
	.CLKOUT0_PHASE    (0.0),
	.CLKOUT1_DIVIDE   (39),      // 21.4615 MHz: clk_nes
	.CLKOUT1_PHASE    (0.0),
	.STARTUP_WAIT     ("FALSE")
) mmcm (
	.CLKIN1   (clk_pix),
	.CLKFBIN  (clkfb_buf),
	.CLKFBOUT (clkfb),
	.CLKFBOUTB(),
	.CLKOUT0  (c0),
	.CLKOUT0B (),
	.CLKOUT1  (c1),
	.CLKOUT1B (),
	.CLKOUT2 (), .CLKOUT2B (), .CLKOUT3 (), .CLKOUT3B (),
	.CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (),
	.LOCKED   (locked_m),
	.PWRDWN   (1'b0),
	.RST      (~locked_v)
);
BUFG bfb (.I(clkfb), .O(clkfb_buf));
BUFG b0  (.I(c0), .O(clk_mem));
BUFG b5  (.I(c1), .O(clk_nes));

`ifdef NES_LITE
// NEXTNESLite (KS2): 480p only, no 720p PLL
assign clk_vid = clk_pix;
BUFG mvid5 (.I(v1), .O(clk_vid5));
wire locked_p = 1'b1;
`else
// ---- 720p: 74.25 MHz and five times it, in phase, from clk_pix
wire pfb, pfb_buf, p0, p1, locked_p;
PLLE2_BASE #(
	.BANDWIDTH      ("OPTIMIZED"),
	.CLKIN1_PERIOD  (37.037),
	.DIVCLK_DIVIDE  (1),
	.CLKFBOUT_MULT  (55),        // VCO 1485 MHz
	.CLKOUT0_DIVIDE (20),        // 74.250 MHz
	.CLKOUT1_DIVIDE (4),         // 371.25 MHz
	.STARTUP_WAIT   ("FALSE")
) pll (
	.CLKIN1  (clk_pix),
	.CLKFBIN (pfb_buf),
	.CLKFBOUT(pfb),
	.CLKOUT0 (p0),
	.CLKOUT1 (p1),
	.CLKOUT2 (), .CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
	.LOCKED  (locked_p),
	.PWRDWN  (1'b0),
	.RST     (~locked_v)
);
BUFG bpfb (.I(pfb), .O(pfb_buf));

// the output clocks: 480p or 720p
BUFGMUX_CTRL mvid  (.I0(v0), .I1(p0), .S(sel720), .O(clk_vid));
BUFGMUX_CTRL mvid5 (.I0(v1), .I1(p1), .S(sel720), .O(clk_vid5));

`endif

assign locked = locked_v & locked_m & locked_p;

endmodule
