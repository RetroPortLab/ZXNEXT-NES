// NESNext Verilator testbench top: the core, the video block and a 2M x 16
// asynchronous SRAM.  Clocks, SD card, keys and capture are in main.cpp.
module tb
(
	input         clk_sys,      // 50 MHz
	input         clk_mem,      // 85.846 MHz
	input         clk_nes,      // 21.4615 MHz, rising with every 4th clk_mem
	input         clk_vid,      // 27.000 MHz (480p) or 74.25 MHz (720p: sel720)
	input         reset,

	output        sd_cs_n,
	output        sd_cs1_n,
	output        sd_sclk,
	output        sd_mosi,
	input         sd_miso,
	output        uart_tx,

	input   [5:0] joy_pins,
	input   [6:0] keyb_col_n,
	output  [7:0] keyb_row_n,

	output  [7:0] vga_r, vga_g, vga_b,
	output        vga_hs, vga_vs,
	output        pcm_ce,
	output [15:0] pcm,          // left
	output [15:0] pcm_r,
	output [31:0] status,
	output [31:0] core_st,
	output  [9:0] tmds0, tmds1, tmds2,
	output        de_tx,
	output [23:0] rgb_tx,
	output [63:0] save_ram,     // the battery RAM's first 8 bytes (0x3C0000)
	output  [8:0] scanline,
	output        sel720,
	output [31:0] vdbg1,        // {NES lines [29:20], master clocks per frame [19:0]}
	output [31:0] vdbg2         // {output line at the lock [20:11], output lines per lock [10:0]}
);
`ifdef NES_LITE
assign sel720 = 1'b0;                 // NEXTNESLite: as the KS2 top (480p, picture only)
`else
assign sel720 = video_cfg[14] & ~misc[1];
`endif
wire [9:0] d_nl, d_lv; wire [19:0] d_fc; wire [10:0] d_ol;
assign vdbg1 = {2'b0, d_nl, d_fc};
assign vdbg2 = {11'd0, d_lv, d_ol};
assign tmds0 = video.tmds0;
assign tmds1 = video.tmds1;
assign tmds2 = video.tmds2;
assign de_tx = video.h_de;
assign rgb_tx = video.h_rgb;

wire [20:0] sram_a;
wire [15:0] sram_dout, sram_din;
wire        sram_dout_en, sram_ce_n, sram_oe_n, sram_we_n, sram_ub_n, sram_lb_n;
reg  [15:0] mem [0:2097151];
assign sram_din = (~sram_ce_n & ~sram_oe_n) ? mem[sram_a] : 16'hFFFF;
// a write is taken as WE rises (the controller holds the address and data a clock longer)
reg we_d = 1;
always @(posedge clk_mem) begin
	we_d <= sram_we_n;
	if (~we_d & sram_we_n & ~sram_ce_n & sram_dout_en) begin
		if (~sram_ub_n) mem[sram_a][15:8] <= sram_dout[15:8];
		if (~sram_lb_n) mem[sram_a][7:0]  <= sram_dout[7:0];
	end
end
// byte a: word a >> 1, low byte when a is even (NEXTNESLite: the battery RAM at byte 0x1E0000)
`ifdef NES_LITE
localparam [20:0] SV = 21'h0F0000;
`else
localparam [20:0] SV = 21'h1E0000;
`endif
assign save_ram = {mem[SV+3][15:8], mem[SV+3][7:0], mem[SV+2][15:8], mem[SV+2][7:0],
                   mem[SV+1][15:8], mem[SV+1][7:0], mem[SV][15:8], mem[SV][7:0]};

wire  [5:0] color;
wire  [3:0] palette;
wire        pal_video, hide_overscan, blank, dvi_mode, io_osd, io_strobe;
wire  [2:0] emphasis;
wire [29:0] pal_w;
wire        pal_t;
wire [15:0] io_din, video_cfg;
wire  [7:0] misc;
`ifdef NES_LITE
wire        freeze, fbw_t, fbr_t, fbl_we;
wire [14:0] fbw_a;
wire [15:0] fbw_d, fbl_d;
wire  [7:0] fbr_line, fbl_a;
`endif

nesnext_core #(.FW_HEX("fw.hex")) core
(
	.clk_sys(clk_sys), .clk_mem(clk_mem), .clk_nes(clk_nes), .reset(reset),
	.sram_a(sram_a), .sram_dout(sram_dout), .sram_dout_en(sram_dout_en), .sram_din(sram_din),
	.sram_ce_n(sram_ce_n), .sram_oe_n(sram_oe_n), .sram_we_n(sram_we_n), .sram_ub_n(sram_ub_n), .sram_lb_n(sram_lb_n),
	.sd_cs_n(sd_cs_n), .sd_cs1_n(sd_cs1_n), .sd_sclk(sd_sclk), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
	.ps2_clk_in(2'b11), .ps2_dat_in(2'b11), .ps2_clk_low(), .ps2_dat_low(),
	.keyb_row_n(keyb_row_n), .keyb_col_n(keyb_col_n),
	.joy_pins(joy_pins), .joy_sel(), .buttons_n(3'b111), .uart_tx(uart_tx),
	.color(color), .scanline(scanline), .pal_video(pal_video), .palette(palette),
	.hide_overscan(hide_overscan), .blank(blank),
	.io_osd(io_osd), .io_strobe(io_strobe), .io_din(io_din),
	.audio_l(), .audio_r(), .pcm_l(pcm), .pcm_r(pcm_r), .pcm_ce(pcm_ce), .emphasis(emphasis), .pal_w(pal_w), .pal_t(pal_t),
	.misc(misc), .video_cfg(video_cfg), .dvi_mode(dvi_mode)
`ifdef NES_LITE
	, .freeze(freeze), .fbw_t(fbw_t), .fbw_a(fbw_a), .fbw_d(fbw_d), .fbr_t(fbr_t), .fbr_line(fbr_line),
	.fbl_we(fbl_we), .fbl_a(fbl_a), .fbl_d(fbl_d)
`endif
);
assign status  = core.status;
assign core_st = core.core_status;

video_nes video
(
	.clk_nes(clk_nes), .color(color), .emphasis(emphasis), .scanline(scanline), .pal_w(pal_w), .pal_t(pal_t),
	.palette(palette), .scanlines(video_cfg[1:0]), .overscan(video_cfg[7:5]), .aspect(video_cfg[3:2]), .mode720(sel720), .blank(blank),
`ifdef NES_LITE
	.soft_edges(1'b0), .sync_sep(video_cfg[8]), .dvi_mode(1'b1), .rgb15k(misc[1]),
	.clk_sys(clk_sys), .pcm_l(16'd0), .pcm_r(16'd0), .pcm_ce(1'b0),
`else
	.soft_edges(video_cfg[4]), .sync_sep(video_cfg[8]), .dvi_mode(dvi_mode | misc[2]), .rgb15k(misc[1]),
	.clk_sys(clk_sys), .pcm_l(pcm), .pcm_r(pcm_r), .pcm_ce(pcm_ce),
`endif
	.io_osd(io_osd), .io_strobe(io_strobe), .io_din(io_din),
	.clk_vid(clk_vid), .clk_x5(1'b0), .rst(reset),
`ifdef NES_LITE
	.fb576(video_cfg[9]), .freeze(freeze), .fbw_t(fbw_t), .fbw_a(fbw_a), .fbw_d(fbw_d), .fbr_t(fbr_t), .fbr_line(fbr_line),
	.clk_mem(clk_mem), .fbl_we(fbl_we), .fbl_a(fbl_a), .fbl_d(fbl_d),
`endif
	.vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs), .vga_vs(vga_vs),
	.tmds_p(), .tmds_n(),
	.dbg_nes_lines(d_nl), .dbg_frame_clks(d_fc), .dbg_lock_v(d_lv), .dbg_out_lines(d_ol)
);
endmodule
