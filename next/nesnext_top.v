// NESNext - the Nintendo Entertainment System (MiST's NES core) for the ZX Spectrum Next
// Top level for the board Issue 5 (KS3: XC7A35T-CSG324, 4 MB SRAM, 8-bit
// per channel VGA via ADV7125 + 74ALVC574).  Pinout as AmigaNext / PCENext / MTXNext.
// NEXTNESLite (NES_LITE): the board Issue 4 (KS2: XC7A15T-CSG324, 2 MB SRAM,
// 3 bits per colour VGA), as NEXTAmiga Lite; 480p, HDMI picture only.
//
//   2A03 (6502 CPU + APU), 2C02 PPU, the mappers of MiST's core (NROM, MMC1-5,
//   VRC, Namco, Sunsoft, FDS and more); games, FDS disks and NSF from the SD card
//   720x480p or 1280x720p (locked to the NES's frame) on HDMI (with audio), 480p or
//   15 kHz RGB on VGA, analogue audio
//   two joysticks (Atari or Mega Drive pads), Next keyboard, PS/2 keyboard
//
// GPL-2.0-or-later

module nesnext_top
(
	input         clock_50_i,

	// SRAM
`ifdef NES_LITE
	output [19:0] ram_addr_o,       // KS2: 2 MB
`else
	output [20:0] ram_addr_o,
`endif
	inout  [15:0] ram_data_io,
	output        ram_cs_n_o,
	output        ram_oe_n_o,
	output        ram_we_n_o,
	output        ram_ub_n_o,
	output        ram_lb_n_o,

	// SD card
	output        sd_cs0_n_o,
	output        sd_cs1_n_o,
	output        sd_sclk_o,
	output        sd_mosi_o,
	input         sd_miso_i,

	// PS/2
	inout         ps2_clk_io,
	inout         ps2_data_io,
	inout         ps2_pin2_io,      // second channel (mouse) data
	inout         ps2_pin6_io,      // second channel (mouse) clock

	// membrane keyboard
	output  [7:0] keyb_row_o,
	input   [6:0] keyb_col_i,

	// buttons
	input         btn_reset_n_i,
	input         btn_divmmc_n_i,
	input         btn_multiface_n_i,

	// joysticks
	input         joyp1_i,
	input         joyp2_i,
	input         joyp3_i,
	input         joyp4_i,
	input         joyp6_i,
	input         joyp9_i,
	output        joyp7_o,
	output        joysel_o,

	// video
`ifdef NES_LITE
	output  [2:0] rgb_r_o,          // KS2: 3 bits per colour, resistor DAC
	output  [2:0] rgb_g_o,
	output  [2:0] rgb_b_o,
	output        hsync_o,
	output        vsync_o,
`else
	output  [3:0] rgb_r_o,          // DDR: bit n on rise, bit n+4 on fall
	output  [3:0] rgb_g_o,
	output  [3:0] rgb_b_o,
	output        hsync_o,
	output        vsync_o,
	output        vgaclk_o,         // ADV7125 clock (upper 4 bits)
	output        vgaclkn_o,        // 74ALVC574 clock (lower 4 bits)
`endif
	output  [3:0] hdmi_p_o,
	output  [3:0] hdmi_n_o,

	// audio
	output        audioext_l_o,
	output        audioext_r_o,
	output        audioint_o,

	// unused board signals held in a safe state
	output        esp_tx_o,
	output        esp_cts_n_o,
	output        bus_int_n_o,
	output        flash_cs_n_o
);

assign audioint_o   = 1'b0;
assign esp_tx_o     = 1'b1;
assign esp_cts_n_o  = 1'b1;
assign bus_int_n_o  = 1'b1;
assign flash_cs_n_o = 1'b1;

// ------------------------------------------------------------------ clocks
wire  [7:0] misc;
wire [15:0] video_cfg;
wire clk_sys, clk_mem, clk_nes, clk_pix, clk_ph, clk_vid, clk_vid5, locked;
// HDMI 720p (video_cfg[14]), but not in 15 kHz RGB mode (misc[1]): the menu
// is then on the RGB picture, which runs from the 480p clock
`ifdef NES_LITE
wire sel720 = 1'b0;                 // KS2: 480p only
`else
wire sel720 = video_cfg[14] & ~misc[1];
`endif
clocks_nes clocks
(
	.clk_50  (clock_50_i),
	.sel720  (sel720),
	.clk_sys (clk_sys),
	.clk_mem (clk_mem),
	.clk_nes (clk_nes),
	.clk_pix (clk_pix),
	.clk_ph  (clk_ph),
	.clk_vid (clk_vid),
	.clk_vid5(clk_vid5),
	.locked  (locked)
);

reg [7:0] por = 8'hFF;
always @(posedge clk_sys) por <= locked ? {por[6:0], 1'b0} : 8'hFF;
wire reset = por[7];

// ------------------------------------------------------------------ core
wire [15:0] sram_dout;
wire        sram_dout_en;
wire  [1:0] ps2_clk_low, ps2_dat_low;
wire [15:0] pcm_l, pcm_r;
wire  [2:0] emphasis;
wire [29:0] pal_w;
wire        pal_t;
wire        pcm_ce;
wire  [7:0] keyb_row_n;
wire  [5:0] color;
wire  [8:0] scanline;
wire  [3:0] palette;
wire        pal_video, hide_overscan, blank, dvi_mode, io_osd, io_strobe;
wire [15:0] io_din;
`ifdef NES_LITE
wire        freeze, fbw_t, fbr_t, fbl_we;
wire [14:0] fbw_a;
wire [15:0] fbw_d, fbl_d;
wire  [7:0] fbr_line, fbl_a;
`endif

assign ram_data_io = sram_dout_en ? sram_dout : 16'hZZZZ;
`ifdef NES_LITE
wire [20:0] sram_a21;
assign ram_addr_o = sram_a21[19:0];
`endif
genvar ri;
generate for (ri = 0; ri < 8; ri = ri + 1) begin : krow
	assign keyb_row_o[ri] = keyb_row_n[ri] ? 1'bz : 1'b0;
end endgenerate
assign ps2_clk_io  = ps2_clk_low[0] ? 1'b0 : 1'bz;
assign ps2_data_io = ps2_dat_low[0] ? 1'b0 : 1'bz;
assign ps2_pin6_io = ps2_clk_low[1] ? 1'b0 : 1'bz;
assign ps2_pin2_io = ps2_dat_low[1] ? 1'b0 : 1'bz;

nesnext_core core
(
	.clk_sys     (clk_sys),
	.clk_mem     (clk_mem),
	.clk_nes     (clk_nes),
	.reset       (reset),
`ifdef NES_LITE
	.sram_a      (sram_a21),
`else
	.sram_a      (ram_addr_o),
`endif
	.sram_dout   (sram_dout),
	.sram_dout_en(sram_dout_en),
	.sram_din    (ram_data_io),
	.sram_ce_n   (ram_cs_n_o),
	.sram_oe_n   (ram_oe_n_o),
	.sram_we_n   (ram_we_n_o),
	.sram_ub_n   (ram_ub_n_o),
	.sram_lb_n   (ram_lb_n_o),
	.sd_cs_n     (sd_cs0_n_o),
	.sd_cs1_n    (sd_cs1_n_o),
	.sd_sclk     (sd_sclk_o),
	.sd_mosi     (sd_mosi_o),
	.sd_miso     (sd_miso_i),
	.ps2_clk_in  ({ps2_pin6_io, ps2_clk_io}),
	.ps2_dat_in  ({ps2_pin2_io, ps2_data_io}),
	.ps2_clk_low (ps2_clk_low),
	.ps2_dat_low (ps2_dat_low),
	.keyb_row_n  (keyb_row_n),
	.keyb_col_n  (keyb_col_i),
	.joy_pins    ({joyp9_i, joyp6_i, joyp4_i, joyp3_i, joyp2_i, joyp1_i}),
	.joy_sel     (joysel_o),
	.buttons_n   ({btn_reset_n_i, btn_multiface_n_i, btn_divmmc_n_i}),
	.uart_tx     (joyp7_o),
	.color       (color),
	.scanline    (scanline),
	.pal_video   (pal_video),
	.palette     (palette),
	.hide_overscan(hide_overscan),
	.blank       (blank),
	.io_osd      (io_osd),
	.io_strobe   (io_strobe),
	.io_din      (io_din),
	.audio_l     (audioext_l_o),
	.audio_r     (audioext_r_o),
	.pcm_l       (pcm_l),
	.pcm_r       (pcm_r),
	.pcm_ce      (pcm_ce),
	.emphasis    (emphasis),
	.pal_w       (pal_w),
	.pal_t       (pal_t),
	.misc        (misc),
	.video_cfg   (video_cfg),
	.dvi_mode    (dvi_mode)
`ifdef NES_LITE
	,
	.freeze      (freeze),
	.fbw_t       (fbw_t),
	.fbw_a       (fbw_a),
	.fbw_d       (fbw_d),
	.fbr_t       (fbr_t),
	.fbr_line    (fbr_line),
	.fbl_we      (fbl_we),
	.fbl_a       (fbl_a),
	.fbl_d       (fbl_d)
`endif
);

// ------------------------------------------------------------------ video: HDMI and VGA
wire [7:0] vga_r, vga_g, vga_b;
wire       vga_hs, vga_vs;
video_nes video
(
	.clk_nes  (clk_nes),
	.color    (color),
	.emphasis (emphasis),
	.scanline (scanline),
	.palette  (palette),
	.pal_w    (pal_w),
	.pal_t    (pal_t),
	.scanlines(video_cfg[1:0]),
	.overscan (video_cfg[7:5]),
`ifdef NES_LITE
	// KS2: no soft edges, no HDMI sound (room in the FPGA); 15 kHz RGB
	// on VGA again in NEXTNESLite 0.4
	.soft_edges(1'b0),
	.sync_sep (video_cfg[8]),
	.dvi_mode (1'b1),
	.rgb15k   (misc[1]),
`else
	.soft_edges(video_cfg[4]),
	.sync_sep (video_cfg[8]),
	.dvi_mode (dvi_mode | misc[2]),
	.rgb15k   (misc[1]),
`endif
	.aspect   (video_cfg[3:2]),
	.mode720  (sel720),
	.blank    (blank),
	.clk_sys  (clk_sys),
`ifdef NES_LITE
	.pcm_l    (16'd0),
	.pcm_r    (16'd0),
	.pcm_ce   (1'b0),
`else
	.pcm_l    (pcm_l),
	.pcm_r    (pcm_r),
	.pcm_ce   (pcm_ce),
`endif
	.io_osd   (io_osd),
	.io_strobe(io_strobe),
	.io_din   (io_din),
	.clk_vid  (clk_vid),
	.clk_x5   (clk_vid5),
	.rst      (~locked),
`ifdef NES_LITE
	.fb576    (video_cfg[9]),
	.freeze   (freeze),
	.fbw_t    (fbw_t),
	.fbw_a    (fbw_a),
	.fbw_d    (fbw_d),
	.fbr_t    (fbr_t),
	.fbr_line (fbr_line),
	.clk_mem  (clk_mem),
	.fbl_we   (fbl_we),
	.fbl_a    (fbl_a),
	.fbl_d    (fbl_d),
`endif
	.vga_r    (vga_r),
	.vga_g    (vga_g),
	.vga_b    (vga_b),
	.vga_hs   (vga_hs),
	.vga_vs   (vga_vs),
	.tmds_p   (hdmi_p_o),
	.tmds_n   (hdmi_n_o),
	.dbg_nes_lines(), .dbg_frame_clks(), .dbg_lock_v(), .dbg_out_lines()
);


`ifdef NES_LITE
// VGA (Issue 4, KS2): three bits per colour straight to the resistor DAC, as
// the Next core does it (NEXTAmiga Lite), from the 480p clock
reg [8:0] rgb9 = 0;
reg       hs_q = 1, vs_q = 1;
always @(posedge clk_pix) begin
	rgb9 <= {vga_r[7:5], vga_g[7:5], vga_b[7:5]};
	hs_q <= vga_hs;
	vs_q <= vga_vs;
end
assign {rgb_r_o, rgb_g_o, rgb_b_o} = rgb9;
assign hsync_o = hs_q;
assign vsync_o = vs_q;

`else
// VGA (Issue 5), as AmigaNext does it but from the 480p clock (in 720p mode
// the VGA output is off: video_nes.v): colour through
// ODDRs on clk_ph (~3 ns behind clk_pix), low nibble on the rising edge,
// high nibble on the falling edge; vgaclkn latches the low nibble into the
// '574, vgaclk clocks the ADV7125.  Syncs get one extra clock.
reg [23:0] rgb_fall;
reg  [1:0] hs_d = 2'b11, vs_d = 2'b11;
reg        rst_pix = 1;
always @(negedge clk_pix) begin
	rgb_fall <= {vga_r, vga_g, vga_b};
	rst_pix  <= ~locked;
end
always @(posedge clk_pix) begin
	hs_d <= {hs_d[0], vga_hs};
	vs_d <= {vs_d[0], vga_vs};
end

ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_vgaclk
	(.Q(vgaclk_o),  .C(clk_pix), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_vgaclkn
	(.Q(vgaclkn_o), .C(clk_pix), .CE(1'b1), .D1(1'b0), .D2(1'b1), .R(1'b0), .S(1'b0));
ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_hs
	(.Q(hsync_o),   .C(clk_pix), .CE(1'b1), .D1(hs_d[1]), .D2(hs_d[1]), .R(1'b0), .S(1'b0));
ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_vs
	(.Q(vsync_o),   .C(clk_pix), .CE(1'b1), .D1(vs_d[1]), .D2(vs_d[1]), .R(1'b0), .S(1'b0));

genvar gi;
generate for (gi = 0; gi < 4; gi = gi + 1) begin : vga_bits
	ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) r
		(.Q(rgb_r_o[gi]), .C(clk_ph), .CE(1'b1), .D1(rgb_fall[16+gi]), .D2(rgb_fall[20+gi]), .R(rst_pix), .S(1'b0));
	ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) g
		(.Q(rgb_g_o[gi]), .C(clk_ph), .CE(1'b1), .D1(rgb_fall[ 8+gi]), .D2(rgb_fall[12+gi]), .R(rst_pix), .S(1'b0));
	ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) b
		(.Q(rgb_b_o[gi]), .C(clk_ph), .CE(1'b1), .D1(rgb_fall[ 0+gi]), .D2(rgb_fall[ 4+gi]), .R(rst_pix), .S(1'b0));
end endgenerate

`endif

// ------------------------------------------------------------------ reboot to the Next core
// Firmware sets misc[7] (long press of the Next reset button); ICAPE2 IPROG
// reloads the FPGA from flash address 0, the Next's boot core.
reg  [3:0] ip_step = 0;
reg [31:0] icap_d;
reg        icap_cs_n = 1;

always @(posedge clk_sys) begin
	icap_cs_n <= 1;
	if (misc[7] && ip_step != 4'd9) begin
		ip_step   <= ip_step + 4'd1;
		icap_cs_n <= (ip_step > 4'd7);
		case (ip_step)
			0: icap_d <= 32'hFFFFFFFF;   // dummy
			1: icap_d <= 32'hAA995566;   // sync
			2: icap_d <= 32'h20000000;   // nop
			3: icap_d <= 32'h30020001;   // write WBSTAR
			4: icap_d <= 32'h00000000;   // address 0
			5: icap_d <= 32'h30008001;   // write CMD
			6: icap_d <= 32'h0000000F;   // IPROG
			7: icap_d <= 32'h20000000;   // nop
			default: ;
		endcase
	end
end

// ICAPE2 expects each byte bit-reversed
function [31:0] bitswap(input [31:0] v);
	integer i;
	for (i = 0; i < 8; i = i + 1) begin
		bitswap[ 0+i] = v[ 7-i];
		bitswap[ 8+i] = v[15-i];
		bitswap[16+i] = v[23-i];
		bitswap[24+i] = v[31-i];
	end
endfunction

ICAPE2 #(.ICAP_WIDTH("X32")) icap
(
	.CLK  (clk_sys),
	.CSIB (icap_cs_n),
	.RDWRB(1'b0),
	.I    (bitswap(icap_d)),
	.O    ()
);

endmodule
