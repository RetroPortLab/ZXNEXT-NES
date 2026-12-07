// NESNext core: the NES (MiST's NES core, after MiSTer's NES_MiSTer and
// Ludvig Strigeus's FPGANES) with the Next's I/O.
//
//   NES         the console: 2A03 (T65 CPU, APU), 2C02 PPU, the cartridge
//               and its mappers (rtl/, from mist-devel/nes)
//   GameLoader  .nes/.fds/.nsf files into memory, the iNES header parsed
//   sram_nes    the NES's memory (MiST: SDRAM) in the 4 MB SRAM
//   host_soc    PicoRV32 control CPU: SD card, menu, keyboards, battery saves
//   hps_emu     the control CPU's side of MiST's data_io/user_io
//
// Clocks: clk_nes 21.46 MHz (the NES), clk_mem 4 x that (the SRAM, in phase),
// clk_sys 50 MHz (the control CPU); the crossings are toggles and levels.
// (0.4: clk_nes 21.4615 and clk_mem 85.846 MHz, from the pixel clock: clocks_nes.v)
//
// core_cfg (control CPU register 0x1C), set by the menu:
//   [0] reset   [2:1] system: 0 NTSC, 1 PAL, 2 Dendy   [6:3] palette 0..14
//   [7] (0.3: swap A and B; now pad_map)   [8] joysticks swapped (player 1 on the left port)
//   [9] Mega Drive pad scan   [10] joysticks held off (menu open)
//   [11] FDS: eject / next side (pulse)   [14:12] FDS side: 0 auto, 1-4
//   [15] invert mirroring (taken at a game's load)   [16] (0.5: hide
//   overscan; now video_cfg)   [17] (0.5: expansion audio off; now audio_cfg)
//   [18] DVI (no HDMI sound)
//   NESNext 0.6: [19] pause (the menu open)   [24:20] channels off: square 1,
//   square 2, triangle, noise, DMC   [26:25] stereo spread: 0 off, 1 light,
//   2 wide   [28:27] filter: 0 off, 1 NES, 2 Famicom   [29] Game Genie on
//
// audio_cfg (register 0x2B): [2:0] cartridge sound level in quarters (0 off,
//   2 50 %, 3 75 %, 4 100 %, 5 125 %, 6 150 %)   [7:4] HDMI volume 0-8
//   [11:8] jack volume 0-8   [12] jack off
//
// core status (register 0x3A):
//   [0] a game is in   [1] the file was not a game   [2] loading
//   [3] SRAM ready     [5:4] FDS side the game asked for
//   [15:8] battery RAM writes (counts, wraps)
//
// GPL-2.0-or-later

module nesnext_core #(
	parameter FW_HEX = "fw.hex"
)(
	input         clk_sys,       // 50 MHz
	input         clk_mem,       // 85.85 MHz
	input         clk_nes,       // 21.46 MHz
	input         reset,         // clk_sys

	// SRAM
	output [20:0] sram_a,
	output [15:0] sram_dout,
	output        sram_dout_en,
	input  [15:0] sram_din,
	output        sram_ce_n,
	output        sram_oe_n,
	output        sram_we_n,
	output        sram_ub_n,
	output        sram_lb_n,

	// SD card
	output        sd_cs_n,
	output        sd_cs1_n,
	output        sd_sclk,
	output        sd_mosi,
	input         sd_miso,

	// PS/2
	input   [1:0] ps2_clk_in,
	input   [1:0] ps2_dat_in,
	output  [1:0] ps2_clk_low,
	output  [1:0] ps2_dat_low,

	// Next keyboard, joysticks, buttons
	output  [7:0] keyb_row_n,
	input   [6:0] keyb_col_n,
	input   [5:0] joy_pins,      // {p9, p6, p4, p3, p2, p1}
	output        joy_sel,
	input   [2:0] buttons_n,     // {reset, multiface, divmmc}
	output        uart_tx,

	// the picture (clk_nes) and the options for it
	output  [5:0] color,
	output  [8:0] scanline,
	output        pal_video,
	output  [3:0] palette,
	output        hide_overscan,
	output        blank,
	output        io_osd,
	output        io_strobe,
	output [15:0] io_din,

	// audio
	output        audio_l,
	output        audio_r,
	output reg [15:0] pcm_l = 0,  // clk_sys, signed, at the HDMI volume
	output reg [15:0] pcm_r = 0,
	output reg    pcm_ce = 0,     // 48 kHz
	output  [2:0] emphasis,       // clk_nes: the PPU's colour emphasis (R, G, B)
	output [29:0] pal_w,          // a custom palette entry (clk_sys, with pal_t)
	output        pal_t,

	output  [7:0] misc,
	output [15:0] video_cfg,
	output        dvi_mode
`ifdef NES_LITE
	,
	// NEXTNESLite 0.6: the frame buffer (video_nes.v / sram_nes.v)
	output        freeze,       // the game paused
	input         fbw_t,
	input  [14:0] fbw_a,
	input  [15:0] fbw_d,
	input         fbr_t,
	input   [7:0] fbr_line,
	output        fbl_we,
	output  [7:0] fbl_a,
	output [15:0] fbl_d
`endif
);

assign sram_ce_n = 1'b0;

// ------------------------------------------------------------------ control CPU
wire [55:0] keyb_matrix;
wire  [5:0] joy_l, joy_r;
wire  [5:0] ext_l, ext_r;
wire [23:0] pad_map;
wire [31:0] audio_cfg;
wire [15:0] gg_w0;
wire [31:0] gg_w1;
wire        gg_t;
wire [31:0] status;
wire        soc_uart_tx, joy_p7;
wire        aux_stb, aux_we, aux_ack;
wire  [3:0] aux_a;
wire [31:0] aux_wdata, aux_rdata;

reg [2:0] btn_s1 = 0, btn_s2 = 0;
always @(posedge clk_sys) begin btn_s1 <= ~buttons_n; btn_s2 <= btn_s1; end

wire soc_sd_cs_n, soc_sd_card;
assign sd_cs_n  = soc_sd_cs_n |  soc_sd_card;
assign sd_cs1_n = soc_sd_cs_n | ~soc_sd_card;

localparam FW_WORDS = 16384;    // 64 KB
host_soc #(
	.FW_HEX   (FW_HEX),
	.RAM_WORDS(FW_WORDS),
	.MS_DIV   (49999),          // 50 MHz
	.UART_DIV (433),
	.STACK    (FW_WORDS * 4)
) soc (
	.clk          (clk_sys),
	.reset        (reset),
	.io_uio       (),
	.io_fpga      (),
	.io_osd       (io_osd),
	.io_strobe    (io_strobe),
	.io_din       (io_din),
	.io_dout      (16'd0),
	.io_wait      (1'b0),
	.kbd_mouse_data(), .kbd_mouse_type(), .kbd_mouse_level(), .mouse_buttons(),
	.sd_cs_n      (soc_sd_cs_n),
	.sd_card      (soc_sd_card),
	.sd_sclk      (sd_sclk),
	.sd_mosi      (sd_mosi),
	.sd_miso      (sd_miso),
	.ps2_clk_in   (ps2_clk_in),
	.ps2_dat_in   (ps2_dat_in),
	.ps2_clk_low  (ps2_clk_low),
	.ps2_dat_low  (ps2_dat_low),
	.keyb_matrix  (keyb_matrix),
	.joy_l        (joy_l),
	.joy_r        (joy_r),
	.buttons      (btn_s2),
	.uart_tx      (soc_uart_tx),
	.fdd_led      (1'b0),
	.aga_build    (1'b0),
	.post_code    (),
	.trap         (),
	.misc         (misc),
	.tst_req_t    (), .tst_ack_t(1'b0), .tst_addr(), .tst_fast(), .tst_we(), .tst_wdata(), .tst_rdata(16'd0),
	.ak_cs(), .ak_wr(), .ak_rd(), .ak_din(), .ak_dout(16'd0), .ak_status(7'd0),
	.cdda_wr(), .cdda_din(), .cdda_flush(),
	.joy_raw      ({ext_r[5], ext_l[5], ext_r[4:0], joy_r, ext_l[4:0], joy_l}),
	.pad_map      (pad_map),
	.pal_w        (pal_w),
	.pal_t        (pal_t),
	.audio_cfg    (audio_cfg),
	.gg_w0        (gg_w0),
	.gg_w1        (gg_w1),
	.gg_t         (gg_t),
	.joy_mask     (),
	.video_cfg    (video_cfg),
	.core_cfg     (status),
	.core_status  (32'd0),
	.core_status2 (32'd0),
	.cd_dat_wr(), .cd_dat(), .cd_stat_wr(), .cd_stat(),
	.cd_comm(96'd0), .cd_comm_send(1'b0), .cd_dout(80'd0), .cd_dout_send(1'b0), .cd_dat_req(1'b0), .cd_reset(1'b0),
	.brm_a(), .brm_we(), .brm_wd(), .brm_q(8'd0), .brm_dirty(1'b0), .brm_dirty_clr(),
	.aux_stb      (aux_stb),
	.aux_we       (aux_we),
	.aux_a        (aux_a),
	.aux_wdata    (aux_wdata),
	.aux_ack      (aux_ack),
	.aux_rdata    (aux_rdata)
);

next_keyb keyb (.clk(clk_sys), .row_n(keyb_row_n), .col_n(keyb_col_n), .matrix(keyb_matrix));

wire md_en = status[9];
next_joystick #(.SLOT(99999), .STEP(599), .MID(529)) joy
(
	.clk  (clk_sys),
	.p1(joy_pins[0]), .p2(joy_pins[1]), .p3(joy_pins[2]), .p4(joy_pins[3]), .p6(joy_pins[4]), .p9(joy_pins[5]),
	.md_en(md_en),
	.sel  (joy_sel),
	.p7   (joy_p7),
	.joy_l(joy_l),
	.joy_r(joy_r),
	.ext_l(ext_l),
	.ext_r(ext_r)
);
assign uart_tx = md_en ? joy_p7 : soc_uart_tx;

// ------------------------------------------------------------------ hps_io
wire        ioctl_download, ioctl_wr;
reg         ioctl_wait = 0;
wire  [7:0] ioctl_index, ioctl_dout;
wire [17:0] sv_addr;
wire        sv_we, sv_req, sv_ack;
wire  [7:0] sv_d, sv_q;
wire [15:0] kbd_pads;
wire [31:0] core_status;

hps_emu hps
(
	.clk           (clk_sys),
	.reset         (reset),
	.aux_stb       (aux_stb),
	.aux_we        (aux_we),
	.aux_a         (aux_a),
	.aux_wdata     (aux_wdata),
	.aux_ack       (aux_ack),
	.aux_rdata     (aux_rdata),
	.ioctl_download(ioctl_download),
	.ioctl_index   (ioctl_index),
	.ioctl_wr      (ioctl_wr),
	.ioctl_addr    (),
	.ioctl_dout    (ioctl_dout),
	.ioctl_wait    (ioctl_wait),
	.sv_addr       (sv_addr),
	.sv_we         (sv_we),
	.sv_d          (sv_d),
	.sv_req        (sv_req),
	.sv_ack        (sv_ack),
	.sv_q          (sv_q),
	.kbd_pads      (kbd_pads),
	.status_in     (core_status)
);

assign dvi_mode = status[18];

// ------------------------------------------------------------------ into the NES clock
// options: levels, two flip-flops
reg [31:0] st_s1 = 0, st_n = 0;
always @(posedge clk_nes) begin st_s1 <= status; st_n <= st_s1; end

// the file: a toggle per byte (the byte is held until it is taken); ioctl_wait
// stays high in clk_sys until clk_nes has written it
reg        wr_t = 0;
reg  [2:0] ack_s = 0;
reg        ack_t = 0;
always @(posedge clk_sys) begin
	if (ioctl_wr) begin wr_t <= ~wr_t; ioctl_wait <= 1; end
	ack_s <= {ack_s[1:0], ack_t};
	if (ioctl_wait && (ack_s[2] == wr_t) && !ioctl_wr) ioctl_wait <= 0;
end

reg  [2:0] wr_s = 0;
reg  [2:0] dl_s = 0;
reg  [4:0] ack_cnt = 0;
reg        loader_clk = 0;
reg  [7:0] ioctl_dout_n = 0;
reg  [7:0] index_n = 0;
always @(posedge clk_nes) begin
	wr_s <= {wr_s[1:0], wr_t};
	dl_s <= {dl_s[1:0], ioctl_download};
	index_n <= ioctl_index;
	loader_clk <= 0;
	if (wr_s[2] ^ wr_s[1]) begin
		loader_clk   <= 1;
		ioctl_dout_n <= ioctl_dout;          // (held since the toggle: settled)
		ack_cnt      <= 5'd16;               // the memory write goes out within 4 clocks
	end
	else if (ack_cnt != 0) begin
		ack_cnt <= ack_cnt - 5'd1;
		if (ack_cnt == 5'd1) ack_t <= wr_s[2];
	end
end
wire downloading = dl_s[2];

// ------------------------------------------------------------------ the loader
// file indexes (the menu): 0 .nes, 1 the FDS BIOS, 2 .fds, 3 .nsf
wire type_nes  = (index_n == 8'd0);
wire type_bios = (index_n == 8'd1);
wire type_fds  = (index_n == 8'd2);
wire type_nsf  = (index_n == 8'd3);

// reset after a download (MiST's NES_mist.sv)
reg  [7:0] download_reset_cnt = 0;
wire       download_reset = download_reset_cnt != 0;
wire       loader_busy, loader_done, loader_fail;
always @(posedge clk_nes) begin
	if (downloading) download_reset_cnt <= 8'd255;
	else if (!loader_busy && download_reset_cnt != 0) download_reset_cnt <= download_reset_cnt - 8'd1;
end

// no game until the first download
reg init_reset = 1;
always @(posedge clk_nes) if (downloading && (type_nes | type_fds | type_nsf)) init_reset <= 0;

// Loopy's NSF player (not in NEXTNESLite: no .nsf on the KS2)
wire [21:0] loader_addr;
`ifdef NES_LITE
wire [7:0] nsf_data = 8'h00;
`else
reg [7:0] nsf_player [0:4095];
initial $readmemh("nsf.hex", nsf_player);
reg [7:0] nsf_data = 0;
always @(posedge clk_nes) nsf_data <= nsf_player[loader_addr[11:0]];
`endif

wire  [7:0] loader_input = (loader_busy && !downloading) ? nsf_data : ioctl_dout_n;
wire  [7:0] loader_write_data;
wire        loader_write;
wire [63:0] loader_flags;
reg  [63:0] mapper_flags = 0;

GameLoader loader
(
	.clk              (clk_nes),
	.reset            (!download_reset),
	.downloading      (downloading),
	.filetype         ({4'b0000, type_nsf, type_fds, type_nes, type_bios}),
	.is_bios          (1'b0),
	.indata           (loader_input),
	.indata_clk       (loader_clk),
	.invert_mirroring (st_n[15]),
	.mem_addr         (loader_addr),
	.mem_data         (loader_write_data),
	.mem_write        (loader_write),
	.bios_download    (),
	.mapper_flags     (loader_flags),
	.busy             (loader_busy),
	.done             (loader_done),
	.error            (loader_fail),
	.rom_loaded       ()
);

always @(posedge clk_nes) if (loader_done) mapper_flags <= loader_flags;

// "game loaded" stays set once a game has loaded; GameLoader's done clears
// whenever it is held in reset, so it can't be used directly
reg game_in = 0;
always @(posedge clk_nes) begin
	if (downloading) game_in <= 0;
	else if (loader_done & ~loader_fail & ~init_reset) game_in <= 1;
end

// ------------------------------------------------------------------ the NES
wire  [2:0] nes_ce;
wire [15:0] sample_apu;
wire  [3:0] sq1_lv, sq2_lv;

// Game Genie (0.6): 8 codes kept here, written by the menu while the game is
// held in reset (a game's load), read by the NES as levels
reg  [263:0] gg_table = 0;
reg    [2:0] gg_s = 0;
always @(posedge clk_sys) begin
	gg_s <= {gg_s[1:0], gg_t};
	if (gg_s[2] ^ gg_s[1]) gg_table[gg_w1[30:28]*33 +: 33] <= {gg_w1[31], gg_w1[27], gg_w1[14:0], gg_w0[15:8], gg_w0[7:0]};
end
wire [21:0] cpu_addr, ppu_addr;
wire        cpu_rd, cpu_wr, ppu_rd, ppu_wr;
wire  [7:0] cpu_dout, ppu_dout, cpu_din, ppu_din;
wire [15:0] sample;
wire  [2:0] joypad_out;
wire  [1:0] joypad_clock;
wire  [4:0] joypad1_data, joypad2_data;
wire  [1:0] diskside_req;
wire        save_written;
wire        sram_ready;
reg   [2:0] ready_s = 0;
always @(posedge clk_nes) ready_s <= {ready_s[1:0], sram_ready};

wire reset_nes = init_reset | st_n[0] | download_reset | loader_fail | ~ready_s[2];
wire  [1:0] diskside = (st_n[14:12] == 0) ? diskside_req : st_n[13:12] - 2'd1;

// FDS: eject / next side is a pulse from the menu
reg fds_btn_d = 0;
always @(posedge clk_nes) fds_btn_d <= st_n[11];

NES nes
(
	.clk           (clk_nes),
	.reset_nes     (reset_nes),
	.cold_reset    (downloading & (type_fds | type_nes)),
	.sys_type      (st_n[2:1]),
	.nes_div       (nes_ce),
	.mapper_flags  (mapper_flags),
	.sample        (sample),
	.color         (color),
	.joypad_out    (joypad_out),
	.joypad_clock  (joypad_clock),
	.joypad1_data  (joypad1_data),
	.joypad2_data  (joypad2_data),
	.fds_busy      (),
	.fds_eject     (st_n[11]),
	.diskside_req  (diskside_req),
	.diskside      (diskside),
	.audio_channels(~st_n[24:20]),
	.cpumem_addr   (cpu_addr),
	.cpumem_read   (cpu_rd),
	.cpumem_write  (cpu_wr),
	.cpumem_dout   (cpu_dout),
	.cpumem_din    (cpu_din),
	.ppumem_addr   (ppu_addr),
	.ppumem_read   (ppu_rd),
	.ppumem_write  (ppu_wr),
	.ppumem_dout   (ppu_dout),
	.ppumem_din    (ppu_din),
	.bram_addr     (),
	.bram_din      (8'd0),
	.bram_dout     (),
	.bram_write    (),
	.bram_override (),
	.cycle         (),
	.scanline      (scanline),
	.int_audio     (1'b1),
	.ext_audio     (1'b1),
	.apu_ce        (),
	.gg            (st_n[29]),
	.gg_code       (129'd0),
	.gg_avail      (),
	.gg_reset      (1'b0),
	.emphasis      (emphasis),
	.save_written  (save_written),
	.pause         (st_n[19]),
	.gg_table      (gg_table),
	.sample_apu_o  (sample_apu),
	.sq1_o         (sq1_lv),
	.sq2_o         (sq2_lv)
);

assign pal_video = |st_n[2:1];
assign palette   = st_n[6:3];
assign hide_overscan = 1'b0;                 // (0.6: video_cfg's overscan modes)
`ifdef NES_LITE
assign blank     = init_reset;                // paused: the frame buffer's picture (0.6)
assign freeze    = st_n[19];
`else
assign blank     = init_reset | st_n[19];     // paused: no picture (the NES makes none)
`endif

// ------------------------------------------------------------------ memory
// the loader's writes go out in the CPU's half of the memory cycle (MiST)
reg        loader_write_mem = 0, loader_write_triggered = 0;
reg  [7:0] loader_write_data_mem = 0;
reg [21:0] loader_addr_mem = 0;
always @(posedge clk_nes) begin
	if (loader_write) begin
		loader_write_triggered <= 1;
		loader_addr_mem <= loader_addr;
		loader_write_data_mem <= loader_write_data;
	end
	if (nes_ce[1:0] == 2'd3) begin
		loader_write_mem <= loader_write_triggered | loader_write;
		loader_write_triggered <= 0;
	end
end

wire loading = downloading | loader_busy;

sram_nes mem
(
	.clk          (clk_mem),
	.ready        (sram_ready),
	.a_addr       (ppu_addr),
	.a_rd         (ppu_rd),
	.a_we         (ppu_wr),
	.a_d          (ppu_dout),
	.a_q          (ppu_din),
	.b_addr       (loading ? loader_addr_mem : cpu_addr),
	.b_rd         (~loading & cpu_rd),
	.b_we         (loader_write_mem | cpu_wr),
	.b_d          (loading ? loader_write_data_mem : cpu_dout),
	.b_q          (cpu_din),
	.c_addr       ({4'b1111, sv_addr}),          // the battery RAM: 0x3C0000 (MiST's)
	.c_we         (sv_we),
	.c_d          (sv_d),
	.c_req        (sv_req),
	.c_ack        (sv_ack),
	.c_q          (sv_q),
`ifdef NES_LITE
	.d_t          (fbw_t),
	.d_a          (fbw_a),
	.d_d          (fbw_d),
	.e_t          (fbr_t),
	.e_line       (fbr_line),
	.fbl_we       (fbl_we),
	.fbl_a        (fbl_a),
	.fbl_d        (fbl_d),
`endif
	.sram_a       (sram_a),
	.sram_dout    (sram_dout),
	.sram_dout_en (sram_dout_en),
	.sram_din     (sram_din),
	.sram_oe_n    (sram_oe_n),
	.sram_we_n    (sram_we_n),
	.sram_ub_n    (sram_ub_n),
	.sram_lb_n    (sram_lb_n)
);

// ------------------------------------------------------------------ controllers
// Next joysticks {fire2, fire1, up, down, left, right}, Mega Drive extras
// {mode, start, A, X, Y, Z} -> NES {Right, Left, Down, Up, Start, Select, B,
// A} (A is shifted out first).  Each NES button takes the pad button pad_map
// picks for it (NESNext 0.4, the menu's Controls page, as SNESNext 0.17):
// 0 B (fire 1), 1 C (fire 2), 2 A, 3 X, 4 Y, 5 Z, 6 Start, 7 Mode.  The
// default: NES A = fire 1, B = fire 2, Select = A, Start = Start (0.3's).
wire [5:0] j1 = status[8] ? joy_l : joy_r;        // player 1: the Next's right port, as AmigaNext
wire [5:0] j2 = status[8] ? joy_r : joy_l;
wire [5:0] e1 = status[8] ? ext_l : ext_r;
wire [5:0] e2 = status[8] ? ext_r : ext_l;
// Turbo A / B (0.6): pad_map [14:12] / [18:16] pick a pad button that
// presses A / B on and off at 15 Hz (two frames each way), when [15] / [19].
reg [19:0] tb_cnt = 0;
reg        tb_ph = 0;
always @(posedge clk_sys) begin
	if (tb_cnt == 20'd833332) begin tb_cnt <= 0; tb_ph <= ~tb_ph; end   // 1/30 s at 50 MHz
	else tb_cnt <= tb_cnt + 1'd1;
end
function [7:0] nes_pad(input [5:0] j, input [5:0] e, input [23:0] m, input ph);
	reg [7:0] s;
	reg ta, tb;
	begin
		s = {e[5], e[4], e[0], e[1], e[2], e[3], j[5], j[4]};   // Mode Start Z Y X A C B
		ta = m[15] & s[m[14:12]] & ph;
		tb = m[19] & s[m[18:16]] & ph;
		nes_pad = {j[0], j[1], j[2], j[3], s[m[11:9]], s[m[8:6]], s[m[5:3]] | tb, s[m[2:0]] | ta};
	end
endfunction
wire       joy_on = ~status[10];
wire [7:0] pad1 = (joy_on ? nes_pad(j1, e1, pad_map, tb_ph) : 8'd0) | kbd_pads[7:0];
wire [7:0] pad2 = (joy_on ? nes_pad(j2, e2, pad_map, tb_ph) : 8'd0) | kbd_pads[15:8];

reg [7:0] pad1_s1 = 0, pad1_n = 0, pad2_s1 = 0, pad2_n = 0;
always @(posedge clk_nes) begin pad1_s1 <= pad1; pad1_n <= pad1_s1; pad2_s1 <= pad2; pad2_n <= pad2_s1; end

// the pads' shift registers (MiST's NES_mist.sv)
reg [7:0] joypad_bits = 0, joypad_bits2 = 0;
reg [1:0] last_joypad_clock = 0;
always @(posedge clk_nes) begin
	if (reset_nes) begin
		joypad_bits <= 0; joypad_bits2 <= 0; last_joypad_clock <= 0;
	end else begin
		if (joypad_out[0]) begin
			joypad_bits  <= pad1_n;
			joypad_bits2 <= pad2_n;
		end
		if (!joypad_clock[0] && last_joypad_clock[0]) joypad_bits  <= {1'b0, joypad_bits[7:1]};
		if (!joypad_clock[1] && last_joypad_clock[1]) joypad_bits2 <= {1'b0, joypad_bits2[7:1]};
		last_joypad_clock <= joypad_clock;
	end
end
assign joypad1_data = {4'b0000, joypad_bits[0]};
assign joypad2_data = {4'b0000, joypad_bits2[0]};

// ------------------------------------------------------------------ status back to the menu
reg  [7:0] save_cnt = 0;
always @(posedge clk_nes) if (save_written) save_cnt <= save_cnt + 8'd1;

wire [31:0] st_nes = {16'd0, save_cnt, 2'b00, diskside_req, ready_s[2], loading, loader_fail, game_in};
reg  [31:0] st_c1 = 0, st_c2 = 0;
always @(posedge clk_sys) begin st_c1 <= st_nes; st_c2 <= st_c1; end
assign core_status = st_c2;

// ------------------------------------------------------------------ audio
// NESNext 0.6: worked out once per sample (95.8 kHz, every 224 clk_nes) in
// stages, one a clock:
//   1  the console alone (a, the APU as the cartridge gets it) and the
//      cartridge's mix (e: the APU at half level and its own chips); the
//      cartridge's sound is x = 2e - a, put back at its level:
//      m = a + x x level / 4 (level 4: exactly the cartridge's mix, as 0.5;
//      0: the console alone, as 0.5's "expansion off")
//   2  the stereo spread: square 1 to the left, square 2 to the right, by
//      half (light) or all (wide) of the difference between them
//   3  the filters (first order; 95.8 kHz): NES 90 Hz and 440 Hz high-pass,
//      14 kHz low-pass, as a front-loading NES; Famicom 37 Hz high-pass,
//      14 kHz low-pass
//   4  clipped to 16 bits, to clk_sys by a toggle
reg  [7:0] snd_div = 0;
reg  [7:0] stg = 0;                       // the stage strobes
reg        snd_t = 0;
reg [15:0] snd_l = 0, snd_r = 0;

reg  [2:0] lvl_n = 3'd4;
reg  [1:0] spr_n = 0, flt_n = 0;
always @(posedge clk_nes) begin lvl_n <= audio_cfg[2:0]; spr_n <= st_n[26:25]; flt_n <= st_n[28:27]; end

reg  signed [19:0] m0 = 0, ml = 0, mr = 0;
reg  signed [19:0] xx = 0;
reg  signed [15:0] dq = 0;                // (square 1 - square 2) x 409: half a level step
// the high-passes' low-pass states, 16 fraction bits
reg  signed [39:0] hp1l = 0, hp1r = 0, hp2l = 0, hp2r = 0;
reg  signed [19:0] f1l = 0, f1r = 0, f2l = 0, f2r = 0, lpl = 0, lpr = 0;
wire signed [19:0] a_s = {4'd0, sample_apu};
wire signed [19:0] e_s = {4'd0, sample};

function signed [19:0] sat20(input signed [23:0] v);
	sat20 = (v > 24'sd262143) ? 20'sd262143 : (v < -24'sd262144) ? -20'sd262144 : v[19:0];
endfunction
function [15:0] sat16(input signed [19:0] v);
	sat16 = (v > 20'sd32767) ? 16'h7FFF : (v < -20'sd32768) ? 16'h8000 : v[15:0];
endfunction
wire [16:0] K_HPA = (flt_n == 2'd2) ? 17'd159 : 17'd386;   // 37 Hz (Famicom) / 90 Hz (NES)
wire [16:0] K_HPB = 17'd1864;                               // 440 Hz (NES only)
wire [16:0] K_LP  = 17'd39368;                              // 14 kHz

// the products, at their full widths
wire signed [23:0] xl   = xx * $signed({1'b0, lvl_n});                       // x x level
wire signed [20:0] d1l  = ml - $signed(hp1l[35:16]);
wire signed [20:0] d1r  = mr - $signed(hp1r[35:16]);
wire signed [38:0] p1l  = d1l * $signed({1'b0, K_HPA});
wire signed [38:0] p1r  = d1r * $signed({1'b0, K_HPA});
wire signed [20:0] d2l  = f1l - $signed(hp2l[35:16]);
wire signed [20:0] d2r  = f1r - $signed(hp2r[35:16]);
wire signed [38:0] p2l  = d2l * $signed({1'b0, K_HPB});
wire signed [38:0] p2r  = d2r * $signed({1'b0, K_HPB});
wire signed [20:0] d3l  = f2l - lpl;
wire signed [20:0] d3r  = f2r - lpr;
wire signed [38:0] p3l  = d3l * $signed({1'b0, K_LP});
wire signed [38:0] p3r  = d3r * $signed({1'b0, K_LP});

always @(posedge clk_nes) begin
	snd_div <= snd_div + 8'd1;
	stg <= {stg[6:0], snd_div == 8'd223};
	if (snd_div == 8'd223) snd_div <= 0;
	// 1: the level of the cartridge's sound
	if (stg[0]) begin
		xx <= {e_s[18:0], 1'b0} - a_s;
		m0 <= a_s - 20'sd32768;
		dq <= ($signed({1'b0, sq1_lv}) - $signed({1'b0, sq2_lv})) * 16'sd409;
	end
	if (stg[1]) m0 <= sat20($signed({{4{m0[19]}}, m0}) + (xl >>> 2));
	// 2: the spread (the APU's sound is inverted here: more square 1 is lower)
	if (stg[2]) begin
		ml <= (spr_n == 2'd0) ? m0 : sat20($signed({{4{m0[19]}}, m0}) - ((spr_n == 2'd1) ? (dq >>> 1) : dq));
		mr <= (spr_n == 2'd0) ? m0 : sat20($signed({{4{m0[19]}}, m0}) + ((spr_n == 2'd1) ? (dq >>> 1) : dq));
	end
	// 3: the filters
	if (stg[3]) begin
		hp1l <= hp1l + p1l; hp1r <= hp1r + p1r;
		f1l  <= sat20(d1l); f1r <= sat20(d1r);
	end
	if (stg[4]) begin
		if (flt_n == 2'd1) begin
			hp2l <= hp2l + p2l; hp2r <= hp2r + p2r;
			f2l  <= sat20(d2l); f2r <= sat20(d2r);
		end
		else begin f2l <= f1l; f2r <= f1r; end
	end
	if (stg[5]) begin
		lpl <= sat20(lpl + (p3l >>> 16));
		lpr <= sat20(lpr + (p3r >>> 16));
	end
	// 4: out
	if (stg[6]) begin
		snd_l <= sat16(flt_n == 2'd0 ? ml : lpl);
		snd_r <= sat16(flt_n == 2'd0 ? mr : lpr);
		snd_t <= ~snd_t;
	end
	if (flt_n == 2'd0) begin hp1l <= 0; hp1r <= 0; hp2l <= 0; hp2r <= 0; lpl <= 0; lpr <= 0; end
end

// NESNext 0.4 (as SNESNext 0.26): the samples are drawn as straight lines
// between them (audio_interp: 95.8 kHz, 521.8 clocks of clk_sys each), for
// the jack's modulator and for HDMI, which takes one at each 48 kHz tick
// (pcm_ce: add 12, wrap at 12500, exactly 48000 Hz from 50 MHz).  0.6: the
// volumes (gains in 64ths), and the jack can be off.
reg  [2:0] snd_s = 0;
reg [15:0] sl_sys = 0, sr_sys = 0;
reg        snd_stb = 0;
always @(posedge clk_sys) begin
	snd_s   <= {snd_s[1:0], snd_t};
	snd_stb <= snd_s[2] ^ snd_s[1];
	if (snd_s[2] ^ snd_s[1]) begin sl_sys <= snd_l; sr_sys <= snd_r; end
end
wire signed [15:0] si_l, si_r;
audio_interp #(.STEP(2010)) a_int (.clk(clk_sys), .stb(snd_stb), .din_l(sl_sys), .din_r(sr_sys), .out_l(si_l), .out_r(si_r));
function [6:0] gain(input [3:0] v);
	case (v)
		4'd0: gain = 7'd0;  4'd1: gain = 7'd4;  4'd2: gain = 7'd8;  4'd3: gain = 7'd13;
		4'd4: gain = 7'd20; 4'd5: gain = 7'd29; 4'd6: gain = 7'd40; 4'd7: gain = 7'd52;
		default: gain = 7'd64;
	endcase
endfunction
reg  [6:0] g_h = 7'd64, g_j = 7'd64;
reg signed [22:0] ph_l = 0, ph_r = 0, pj_l = 0, pj_r = 0;
reg [15:0] jack_l = 0, jack_r = 0;
reg [13:0] aacc = 0;
always @(posedge clk_sys) begin
	g_h  <= gain(audio_cfg[7:4]);
	g_j  <= audio_cfg[12] ? 7'd0 : gain(audio_cfg[11:8]);
	ph_l <= si_l * $signed({1'b0, g_h}); ph_r <= si_r * $signed({1'b0, g_h});
	pj_l <= si_l * $signed({1'b0, g_j}); pj_r <= si_r * $signed({1'b0, g_j});
	pcm_l  <= ph_l[21:6]; pcm_r  <= ph_r[21:6];
	jack_l <= pj_l[21:6]; jack_r <= pj_r[21:6];
	pcm_ce <= 0;
	if (aacc >= 14'd12500 - 14'd12) begin aacc <= aacc + 14'd12 - 14'd12500; pcm_ce <= 1; end
	else aacc <= aacc + 14'd12;
end

sigma_delta dac_l (.clk(clk_sys), .din(jack_l), .dout(audio_l));
sigma_delta dac_r (.clk(clk_sys), .din(jack_r), .dout(audio_r));

endmodule
