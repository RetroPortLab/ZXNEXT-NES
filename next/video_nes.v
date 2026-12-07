// NESNext video: the NES picture to 1280x720p or 720x480p for HDMI and VGA,
// or 15 kHz RGB for CRTs and SCART, with the menu.
//
// NESNext 0.4: SNESNext's video (0.12 to 0.29) in place of 0.3's frame
// buffer.  A NES line is 1364 master clocks (341 dots of 4) in every region:
// MiST's core keeps the PPU at /4 for PAL and Dendy too, and pauses the whole
// console for the NTSC odd frame's missing dot, so no line is short.  The
// NES runs from the pixel clock (clocks_nes.v), so a NES line lasts exactly
// two 858-clock 480p lines or three 1573-clock 720p lines, and the output
// frame is locked to the NES's: 524 lines at 480p (786 at 720p) for NTSC and
// Dendy's 262, 624 (936) for PAL's 312.  Every NES frame is shown once, PAL
// and Dendy at their own 50 Hz (0.3 showed every fifth one twice at 60 Hz).
//
// The 256 x 240 picture goes into a 4-line buffer as the PPU makes it
// (6-bit colour numbers; MiST's video.sv counts the dots), and the palette
// (15 of MiST's) is applied on the way out.
//   480p: each NES line twice, each dot 2.75 pixels: 704 x 480 (4:3)
//   720p: each NES line three times, each dot 4 pixels (1024 x 720, sharp)
//         or 3.5 (896 x 720, 4:3)
//
// The output frame is re-aligned to the NES's once a frame.  Its line count
// comes from the last NES frame, so the counters are normally already right
// at the lock.  Every line is 858 / 1573 clocks; a frame of an odd length
// (which the NES does not make, but a reset or a change of system can) is
// taken up in one vertical-blanking line, as SNESNext.
//
// 15 kHz RGB (VGA only, 480p clocks): each NES line is one 1716-clock line
// (two 480p lines, 15.73 kHz), 262 / 312 lines a frame, each dot 5 clocks;
// read from the same line buffer, locked the same way.  The menu is then on
// the RGB picture; HDMI keeps the 480p picture without it.
//
// GPL-2.0-or-later

module video_nes
(
	// NES side (clk_nes)
	input         clk_nes,
	input   [5:0] color,
	input   [2:0] emphasis,     // the PPU's colour emphasis: [0] red, [1] green, [2] blue (0.6)
	input   [8:0] scanline,

	// options (any clock, quasi-static)
	input   [3:0] palette,      // 0..14, 15 the custom one (pal_w)
	input  [29:0] pal_w,        // clk_sys: custom palette entry [29:24] colour, [23:0] RGB, written when pal_t toggles
	input         pal_t,
	input   [1:0] scanlines,    // 0 off, 1 25 %, 2 50 %, 3 75 %
	input   [2:0] overscan,     // black edges: 0 none, 1 top + bottom 8 lines, 2 left 8 dots, 3 both,
	                            //   4 all four (8 each), 5 top + bottom 16, sides 8
	input         dvi_mode,
	input         rgb15k,       // VGA: 15 kHz RGB, composite sync on HSYNC (480p only)
	input   [1:0] aspect,       // 0 4:3, 1 8:7 pixels, 2 square pixels, 3 (720p) 4 pixels a dot
	input         soft_edges,         // dots of uneven width: their edges blended
	input         sync_sep,     // 15 kHz: separate H and V syncs instead of composite
	input         mode720,      // HDMI as 1280x720p (clk_vid then 74.25 MHz) instead of 720x480p
	input         blank,        // no game: black

	input         clk_sys,
	input  [15:0] pcm_l,        // clk_sys, signed
	input  [15:0] pcm_r,
	input         pcm_ce,       // 48 kHz

	// OSD (clk_sys port, from the control CPU)
	input         io_osd,
	input         io_strobe,
	input  [15:0] io_din,

	// clk_vid: the output pixel clock, 27.000 MHz (480p) or 74.25 MHz (720p);
	// clk_x5 five times it
	input         clk_vid,
	input         clk_x5,
	input         rst,

`ifdef NES_LITE
	// NEXTNESLite 0.6: the frame buffer (a frame in the SRAM, sram_nes.v)
	input         fb576,        // 60 Hz games at 576p 50 Hz too, through the frame buffer
	input         freeze,       // the game paused (the menu): the last frame from the buffer
	output reg        fbw_t = 0,   // clk_nes: a word for the buffer (toggles, the word held)
	output reg [14:0] fbw_a = 0,   //   {line, dot / 2}
	output reg [15:0] fbw_d = 0,   //   {0, emphasis, dot 2n+1, dot 2n}
	output reg        fbr_t = 0,   // clk_vid: read this line into the line store (toggles)
	output reg  [7:0] fbr_line = 0,
	input         clk_mem,      // the line store's write side (sram_nes.v)
	input         fbl_we,
	input   [7:0] fbl_a,        //   {line bit 0, dot / 2}
	input  [15:0] fbl_d,
`endif

	output reg [7:0] vga_r, vga_g, vga_b,
	output reg    vga_hs, vga_vs,

	output  [3:0] tmds_p,
	output  [3:0] tmds_n,

	// measurements (quasi-static): for the bench
	output reg [9:0]  dbg_nes_lines = 0,    // NES lines per frame
	output reg [19:0] dbg_frame_clks = 0,   // master clocks per frame
	output reg [9:0]  dbg_lock_v = 0,       // output line counter when the frame lock hits
	output reg [10:0] dbg_out_lines = 0     // output lines between two locks
);

// ------------------------------------------------------------------ input side (clk_nes)
// MiST's video.sv: h runs at half the NES clock, 682 a line (512 of them the
// 256 dots), v from the PPU's line 0; both restarted when the PPU's
// scanline goes from 511 (the pre-render line) to 0.  4 lines x 256 dots
// of 6 bits; the second copy is the 15 kHz picture's read port.
`ifdef NES_LITE
(* ram_style = "block" *)          // NEXTNESLite: a block RAM, not ~300 LUTs of LUT RAM
`endif
reg   [8:0] lbuf  [0:1023];        // {emphasis, colour}
`ifdef NES_LITE
(* ram_style = "block" *)          // NEXTNESLite 0.6: a block RAM, not ~300 LUTs of LUT RAM
`endif
reg   [8:0] lbuf2 [0:1023];
reg         hc = 0;
reg   [9:0] h_in = 0;
reg   [8:0] v_in = 0;
reg   [8:0] old_sl = 0;
reg         sync_t = 0;
reg  [19:0] fclk = 0;
reg  [19:0] f_prev = 0;        // the frame that just ended: master clocks
reg   [9:0] n_prev = 0;        //                            lines
reg         first = 1;
wire        sync_frame = (old_sl == 9'd511) && (scanline == 9'd0);
wire [31:0] fl_n = ({12'd0, fclk} + 32'd682) * 32'd3075;
reg         we = 0;
reg   [9:0] wa = 0;
reg   [8:0] wd = 0;
always @(posedge clk_nes) begin
	hc   <= ~hc;
	fclk <= fclk + 1'd1;
	we   <= 0;
	if (hc) begin
		h_in <= (h_in == 10'd681 || sync_frame) ? 10'd0 : h_in + 10'd1;
		if (sync_frame) v_in <= 0;
		else if (h_in == 10'd681 && v_in != 9'd511) v_in <= v_in + 1'd1;
		old_sl <= scanline;
		if (h_in < 10'd512 && v_in < 9'd240 && !h_in[0] && !sync_frame) begin
			wa <= {v_in[1:0], h_in[8:1]};
			wd <= {emphasis, color};
			we <= 1;
		end
		if (sync_frame) begin
			// a new frame: its picture line 0 starts now.  Lines: the
			// master clocks / 1364, rounded (x 3075 / 2^22)
			f_prev <= fclk; n_prev <= fl_n[31:22];
			dbg_frame_clks <= fclk; dbg_nes_lines <= fl_n[31:22];
			fclk <= 20'd1;
			if (!first) sync_t <= ~sync_t;
			first <= 0;
		end
	end
end
always @(posedge clk_nes) if (we) begin lbuf[wa] <= wd; lbuf2[wa] <= wd; end

`ifdef NES_LITE
// the frame buffer's writer: every NES dot also goes to the SRAM, two to a
// word (a word every 8 clk_nes; the SRAM takes it within 32 of its clocks)
reg  [7:0] wl = 0;
reg  [5:0] fbw_c0 = 0;
always @(posedge clk_nes) begin
	if (hc && h_in < 10'd512 && v_in < 9'd240 && !h_in[0] && !sync_frame) wl <= v_in[7:0];
	// (not while paused: the counters above run on, but the NES makes no
	// picture, and the frame in the buffer is the one to show)
	if (we && !freeze) begin
		if (!wa[0]) fbw_c0 <= wd[5:0];
		else begin
			fbw_a <= {wl, wa[7:1]};
			fbw_d <= {1'b0, wd[8:6], wd[5:0], fbw_c0};
			fbw_t <= ~fbw_t;
		end
	end
end
`endif

// ------------------------------------------------------------------ output timing (clk_vid)
// (SNESNext 0.12 to 0.16, without the SNES's fields and 224-line mode.)
// Every line is 858 clocks at 480p (exactly half a NES line) or 1573 at
// 720p (a third), and a frame has 2 (480p) or 3 (720p) output lines per NES
// line.  The line count of the coming frame is the last one's, so the frame
// lock normally finds the counters already right and moves nothing.  If a
// frame's length in master clocks is not whole lines, the difference (adj)
// goes into one line in the vertical blanking, ADJ_LINE; the HDMI
// transmitter re-anchors its line count on each hsync, so that line moves
// none of its data islands.
reg        m720 = 0;
reg  [1:0] m720_s = 0;
// NEXTNESLite 0.5: PAL and Dendy frames (312 NES lines, 624 output lines)
// go out as 720x576p 50 Hz, the Next's own HDMI mode, for screens that show
// 480p 60 Hz badly: the 480 picture lines 48 lines down (V_OFF), 858-clock
// lines (CEA's 864, 0.7 % off: the NES's line is two of them), syncs at
// CEA's places.  Not with 15 kHz RGB (that reads the 480p counters).
reg        m576 = 0;
reg        fbm = 0;                 // 0.6: 576p for a 60 Hz game, from the frame buffer, not locked
reg  [1:0] frz_s = 0;
wire       use_fb = fbm | frz_s[1]; // the picture from the frame buffer
wire [10:0] H_ACT = m720 ? 11'd1280 : 11'd720;
wire [10:0] H_SS  = m720 ? 11'd1328 : m576 ? 11'd732 : 11'd736;
wire [10:0] H_SE  = m720 ? 11'd1368 : m576 ? 11'd796 : 11'd798;
wire [10:0] H_TOT = m720 ? 11'd1573 : fbm ? 11'd864 : 11'd858;
wire [9:0]  V_ACT = m720 ? 10'd720  : m576 ? 10'd576 : 10'd480;
wire [9:0]  V_SS  = m720 ? 10'd725  : m576 ? 10'd581 : 10'd489;
wire [9:0]  V_SE  = m720 ? 10'd730  : m576 ? 10'd586 : 10'd495;
wire [9:0]  ADJ_LINE = m720 ? 10'd722 : m576 ? 10'd578 : 10'd482;
wire [9:0]  V_OFF = m576 ? 10'd48 : 10'd0;

reg [10:0] h = 0;
reg  [9:0] v = 0;
reg  [9:0] n_cur = 10'd262;           // NES lines in the coming frame
// (v_tot follows the mode at once: with no game running there is no lock
// to set it: SNESNext 0.13)
wire [9:0] v_tot = m720 ? n_cur + {n_cur[8:0], 1'b0} : fbm ? 10'd625 : {n_cur[8:0], 1'b0};
`ifdef NES_LITE
always @(posedge clk_vid) begin
	m576  <= !m720 && !rgb15k && (n_cur > 10'd280 || fb576);
	fbm   <= !m720 && !rgb15k && fb576 && n_cur <= 10'd280;
	frz_s <= {frz_s[0], freeze};
end
`endif
reg  [2:0] sync_s = 0;
reg [10:0] m_out = 0;
reg [10:0] h_len = 11'd858;           // this line
reg signed [7:0] adj = 0;             // clocks added to the frame (see above)
reg [19:0] f_in_s = 0;
reg  [9:0] n_in_s = 0;

// T = (F x NUM + carry) / DEN output clocks for the coming frame (restoring
// division, one bit per clock), then adj = T - v_tot x H_TOT.  NUM / DEN:
// 480p 39/31 (27 / 21.4615 MHz), 720p 429/124 (74.25 / 21.4615 MHz)
reg  [5:0] dv_step = 0;
reg  [1:0] dv_phase = 0;              // 0 idle, 1 dividing, 3 start
reg [27:0] dv_num = 0, dv_rem = 0;
reg [27:0] dv_q = 0;
reg [27:0] dv_den = 0;
reg [10:0] carry = 0;                 // remainder of the division, carried on
reg [20:0] t_nom = 0;                 // v_tot x H_TOT (quasi-static)
wire [10:0] NUM = m720 ? 11'd429 : 11'd39;
wire [10:0] DEN = m720 ? 11'd124 : 11'd31;
wire [28:0] dv_try = {dv_rem[26:0], dv_num[27]} - {1'b0, dv_den};

// The lock is when picture line 0 starts in the NES.  That line is complete
// one NES line later; output line 0 comes 2 output lines after that.  (v is
// set a clock after the lock, with the coming frame's line count.)
wire [9:0] k = m720 ? 10'd3 : 10'd2;

always @(posedge clk_vid) begin
	m720_s   <= {m720_s[0], mode720};
	m720     <= m720_s[1];
	sync_s   <= {sync_s[1:0], sync_t};
	t_nom    <= v_tot * H_TOT;

	// the division
	if (dv_phase == 2'd1) begin
		if (!dv_try[28]) begin dv_rem <= dv_try[27:0]; dv_q <= {dv_q[26:0], 1'b1}; end
		else begin dv_rem <= {dv_rem[26:0], dv_num[27]}; dv_q <= {dv_q[26:0], 1'b0}; end
		dv_num  <= {dv_num[26:0], 1'b0};
		dv_step <= dv_step + 1'd1;
		if (dv_step == 6'd27) begin : done
			reg [27:0] q;
			reg [21:0] d;
			q = dv_try[28] ? {dv_q[26:0], 1'b0} : {dv_q[26:0], 1'b1};
			carry <= dv_try[28] ? {dv_rem[9:0], dv_num[27]} : dv_try[10:0];
			d = q[21:0] - {1'b0, t_nom};
			// (a frame within 60 clocks of whole lines; else nothing, and
			// the lock puts it right)
			if (q[27:22] == 0 && ($signed(d) < 22'sd60) && ($signed(d) > -22'sd60)) adj <= d[7:0];
			else begin adj <= 0; carry <= 0; end
			dv_step  <= 0;
			dv_phase <= 0;
		end
	end

	if (h == h_len - 1'd1) begin : line_end
		reg [9:0] nl;
		nl = (v >= v_tot - 1'd1) ? 10'd0 : v + 1'd1;
		h <= 0;
		v <= nl;
		h_len <= (nl == ADJ_LINE && !fbm) ? H_TOT + {{3{adj[7]}}, adj} : H_TOT;
	end
	else h <= h + 1'd1;
	if (h == h_len - 1'd1) m_out <= m_out + 1'd1;

	if (sync_s[2] ^ sync_s[1]) begin
		// (the input side's frame values are stable until its next frame)
		f_in_s <= f_prev; n_in_s <= n_prev;
		dbg_lock_v <= v; dbg_out_lines <= m_out; m_out <= 0;
		// normally v and h are already right here; only a change of frame
		// length (or the start) moves them (v: the next clock)
		// (0.6: not with the frame buffer's 576p, which runs on its own)
		if (!fbm && (h > 11'd7 || h < 11'd1)) h <= 11'd4;
		dv_phase <= 2'd3;                  // start the sum next clock
	end
	else if (dv_phase == 2'd3) begin
		begin : start
			reg [9:0]  n, vt;
			reg [10:0] lr;
			n = n_in_s;
			if (!(n > 10'd250 && n < 10'd330)) n = 10'd262;   // no sensible frame
			vt = m720 ? n + {n[8:0], 1'b0} : {n[8:0], 1'b0};
			n_cur <= n;
			lr = {1'b0, vt} - {1'b0, k} - 11'd2;
`ifdef NES_LITE
			// 576p (n: the coming frame's lines): picture line 0 is output line V_OFF
			if (!m720 && !rgb15k && n > 10'd280) lr = 11'd48 - {1'b0, k} - 11'd2;
`endif
			if (!fbm) v <= lr[9:0];
			dv_num  <= {8'd0, f_in_s} * NUM + carry;
			dv_den  <= {17'd0, DEN};
			dv_rem  <= 0; dv_q <= 0; dv_step <= 0;
		end
		dv_phase <= fbm ? 2'd0 : 2'd1;
	end
end

// the source line: 720p v/3, 480p v/2; the dot: (h - X0) x 8/DEN half-dots
reg  [9:0] vq = 0;
reg  [1:0] vr = 0;
reg  [9:0] v_prev = 0;
reg        v_ok = 0;
always @(posedge clk_vid) begin
	v_prev <= v;
	if (v != v_prev) begin
		if (v == V_OFF) begin vq <= 0; vr <= 0; v_ok <= 1; end
		else if (v == v_prev + 1'd1) begin
			if (vr == k[1:0] - 1'd1) begin vr <= 0; vq <= vq + 1'd1; end else vr <= vr + 1'd1;
		end
		else v_ok <= 0;                   // the frame lock jumped: blank until line 0
	end
end
`ifdef NES_LITE
// the frame buffer's reader: each source line is fetched into the line
// store (two lines, by the line's bit 0) during the line before it: line
// vq + 1 while vq's first output line goes out, line 0 on the line before
// the picture (sram_nes.v reads its 128 words in about 10 us)
always @(posedge clk_vid) if (use_fb && h == 11'd20) begin
	if ((v + 1'd1 == V_OFF) || (V_OFF == 10'd0 && v == v_tot - 1'd1)) begin fbr_line <= 8'd0; fbr_t <= ~fbr_t; end
	else if (v_ok && vr == 2'd0 && vq < 10'd239) begin fbr_line <= vq[7:0] + 1'd1; fbr_t <= ~fbr_t; end
end
reg [15:0] fbl [0:255];
always @(posedge clk_mem) if (fbl_we) fbl[fbl_a] <= fbl_d;
`endif
wire        src_in = vq < 10'd240;
wire  [1:0] src_line = vq[1:0];

// NESNext 0.6: the picture's width by aspect ratio (pixels in the line,
// and a step in 4096ths of a half-dot per pixel; the first pixel at X0):
//            480p (pixels 10:11)        720p (square pixels)
//   4:3      704  (2.75 a dot)          960  (3.75)
//   8:7      644  (2.52)                878  (3.43)
//   1:1      563  (2.20)                768  (3, sharp)
//   4 a dot  (as 4:3)                   1024 (4, sharp)
// (0.4 and 0.5 had 896 for 720p 4:3, SNESNext's figure for a 224-line
// picture; the NES shows 240 lines, 720 / 240 x 4/3 x 240 = 960.)
reg   [1:0] asp = 0;
always @(posedge clk_vid) asp <= (!m720 && aspect == 2'd3) ? 2'd0 : aspect;
reg  [10:0] X0 = 11'd8, XW = 11'd704;
reg  [12:0] INC = 13'd2979;
always @(posedge clk_vid) begin
	if (m576) case (asp)        // 576p: the 480p widths x 5/6 (the taller pixels)
		2'd1:    begin X0 <= 11'd91;  XW <= 11'd537;  INC <= 13'd3905; end
		2'd2:    begin X0 <= 11'd125; XW <= 11'd469;  INC <= 13'd4472; end
		default: begin X0 <= 11'd66;  XW <= 11'd587;  INC <= 13'd3573; end
	endcase
	else case ({m720, asp})
		3'b000:  begin X0 <= 11'd8;   XW <= 11'd704;  INC <= 12'd2979; end
		3'b001:  begin X0 <= 11'd38;  XW <= 11'd644;  INC <= 12'd3256; end
		3'b010:  begin X0 <= 11'd78;  XW <= 11'd563;  INC <= 12'd3725; end
		3'b100:  begin X0 <= 11'd160; XW <= 11'd960;  INC <= 12'd2185; end
		3'b101:  begin X0 <= 11'd201; XW <= 11'd878;  INC <= 12'd2389; end
		3'b110:  begin X0 <= 11'd256; XW <= 11'd768;  INC <= 12'd2731; end
		3'b111:  begin X0 <= 11'd128; XW <= 11'd1024; INC <= 12'd2048; end
		default: begin X0 <= 11'd8;   XW <= 11'd704;  INC <= 12'd2979; end
	endcase
end
// xacc: where the pixel starts, in 4096ths of a half-dot (a dot is 8192)
reg  [20:0] xacc = 0;
always @(posedge clk_vid) xacc <= (h == X0 - 1'd1) ? 21'd0 : xacc + INC;
wire        in_x = (h >= X0) && (h < X0 + XW);
wire  [7:0] dot  = xacc[20:13];
// soft edges: a pixel that runs over into the next dot is blended with it,
// by how much of it is there, in quarters: w = round(4 x over / INC)
wire [13:0] over_e = {1'b0, xacc[12:0]} + INC;          // the pixel's end, from its dot's start
wire [12:0] over   = over_e[13] ? over_e[12:0] : 13'd0;
wire [15:0] o8     = {over, 3'b000};
wire [15:0] I1 = INC, I3 = INC + {INC, 1'b0}, I5 = I3 + {INC, 1'b0}, I7 = I5 + {INC, 1'b0};
wire  [2:0] w_now  = (dot == 8'd255 && over_e[13]) ? 3'd0 :
                     (o8 >= I7) ? 3'd4 : (o8 >= I5) ? 3'd3 : (o8 >= I3) ? 3'd2 : (o8 >= I1) ? 3'd1 : 3'd0;
// overscan
reg   [2:0] ovm = 0;
always @(posedge clk_vid) ovm <= overscan;
function ov_f(input [2:0] m, input [9:0] l, input [7:0] d);
	reg tb8, tb16, lf, rt;
	begin
		tb8  = (m == 3'd1 || m == 3'd3 || m == 3'd4);
		tb16 = (m == 3'd5);
		lf   = (m >= 3'd2);
		rt   = (m >= 3'd4);
		ov_f = (tb8 && (l < 10'd8 || l >= 10'd232)) || (tb16 && (l < 10'd16 || l >= 10'd224)) ||
		       (lf && d < 8'd8) || (rt && d >= 8'd248);
	end
endfunction
wire        ov = ov_f(ovm, vq, dot);

reg   [8:0] pix9 = 0;
reg   [2:0] w0 = 0;
reg         de0 = 0, hs0 = 0, vs0 = 0, odd0 = 0, pic0 = 0;
`ifdef NES_LITE
reg  [15:0] fbq = 0;
reg         fbd0 = 0, ufb = 0;
always @(posedge clk_vid) begin fbq <= fbl[{vq[0], dot[7:1]}]; fbd0 <= dot[0]; ufb <= use_fb; end
wire  [8:0] pixv = ufb ? {fbq[14:12], fbd0 ? fbq[11:6] : fbq[5:0]} : pix9;
`else
wire  [8:0] pixv = pix9;
`endif
always @(posedge clk_vid) begin
	pix9 <= lbuf[{src_line, dot}];
	w0   <= soft_edges ? w_now : 3'd0;
	de0  <= (h < H_ACT) && (v < V_ACT);
	pic0 <= in_x && src_in && v_ok && !ov && !blank;
	hs0  <= (h >= H_SS) && (h < H_SE);
	// (CEA-861: the vsync edges coincide with an hsync's leading edge)
	if (h == H_SS) vs0 <= (v >= V_SS) && (v < V_SE);
	odd0 <= m720 ? (vr == 2'd2) : vr[0];
end

// the palettes: 15 x 64 colours (MiST's video.sv) in block RAM, and the
// custom one (0.6, palette 15: a .pal file from the card, written by the
// menu) in 64 LUT RAM entries
reg  [23:0] pal_rom [0:1023];
initial $readmemh("nes_palettes.hex", pal_rom);
reg  [23:0] cpal [0:63];
reg   [2:0] pt_s = 0;
always @(posedge clk_vid) begin
	pt_s <= {pt_s[1:0], pal_t};
	if (pt_s[2] ^ pt_s[1]) cpal[pal_w[29:24]] <= pal_w[23:0];   // (pal_w held since the toggle)
end
reg   [3:0] pal_s = 0;
always @(posedge clk_vid) pal_s <= palette;

// emphasis: each colour not emphasised is taken down to 13/16 when any is
// (the NES's own attenuation is about 0.82)
function [7:0] att(input [7:0] c); att = c - {2'b00, c[7:2]} + {4'b0000, c[7:4]}; endfunction
function [23:0] emph(input [23:0] c, input [2:0] e);
	emph = (e == 3'd0) ? c : {e[0] ? c[23:16] : att(c[23:16]), e[1] ? c[15:8] : att(c[15:8]), e[2] ? c[7:0] : att(c[7:0])};
endfunction
// a blend of a and b, w quarters of b
function [7:0] mix8(input [7:0] a, input [7:0] b, input [2:0] w);
	reg [10:0] t;
	begin
		t = a * (3'd4 - w) + b * w;
		mix8 = t[9:2];
	end
endfunction

// 1: the palettes   2: emphasis   3, 4: the soft edge   5: scanlines
reg  [23:0] rgb_rom = 0, rgb_cus = 0, rgbe = 0, rgb3 = 0, rgb4 = 0;
reg   [2:0] em1 = 0, w1 = 0, w2 = 0, w3 = 0;
reg   [3:0] de_p = 0, hs_p = 0, vs_p = 0, odd_p = 0, pic_p = 0;
always @(posedge clk_vid) begin
	rgb_rom <= pal_rom[{pal_s, pixv[5:0]}];
	rgb_cus <= cpal[pixv[5:0]];
	em1 <= pixv[8:6]; w1 <= w0;
	rgbe <= emph((pal_s == 4'd15) ? rgb_cus : rgb_rom, em1); w2 <= w1;
	rgb3 <= rgbe; w3 <= w2;
	rgb4 <= (w3 == 3'd0) ? rgb3 : {mix8(rgb3[23:16], rgbe[23:16], w3), mix8(rgb3[15:8], rgbe[15:8], w3), mix8(rgb3[7:0], rgbe[7:0], w3)};
	de_p  <= {de_p[2:0], de0};  hs_p  <= {hs_p[2:0], hs0};  vs_p <= {vs_p[2:0], vs0};
	odd_p <= {odd_p[2:0], odd0}; pic_p <= {pic_p[2:0], pic0};
end

// scanlines on the last line of each group
reg  [1:0] sl_p = 0;
always @(posedge clk_vid) sl_p <= scanlines;
function [7:0] dim(input [7:0] c, input [1:0] s);
	case (s)
		2'd1: dim = c - {2'b00, c[7:2]};
		2'd2: dim = {1'b0, c[7:1]};
		2'd3: dim = {2'b00, c[7:2]};
		default: dim = c;
	endcase
endfunction

reg  [23:0] rgb1 = 0;
reg         de1 = 0, hs1 = 0, vs1 = 0;
always @(posedge clk_vid) begin
	rgb1 <= !(de_p[3] && pic_p[3]) ? 24'd0 : odd_p[3] ? {dim(rgb4[23:16], sl_p), dim(rgb4[15:8], sl_p), dim(rgb4[7:0], sl_p)} : rgb4;
	de1 <= de_p[3]; hs1 <= hs_p[3]; vs1 <= vs_p[3];
end

// ------------------------------------------------------------------ 15 kHz RGB
// From the 480p counters: a 15 kHz line is a pair of 480p lines (h15 =
// 0..1715), its NES line v / 2 (v and h change on the same clock, so both
// are taken from them, not from vq).  hsync h15 = 3..121 (4.4 us), back
// porch to 344, the picture 345..1624 (5 clocks a dot), front porch 94.
// vsync: NES lines 244-246 (262-line frames) or 270-272 (312), its edges
// on an hsync's leading edge.
reg  [10:0] h15 = 0;
reg   [8:0] l15 = 0;
reg   [2:0] px15 = 0;
reg   [7:0] col15 = 0;
always @(posedge clk_vid) begin
	h15 <= v[0] ? h + 11'd858 : h;
	l15 <= v[9:1];
	if (h15 == 11'd344) begin px15 <= 0; col15 <= 0; end
	else begin
		px15 <= (px15 == 3'd4) ? 3'd0 : px15 + 1'd1;
		if (px15 == 3'd4) col15 <= col15 + 1'd1;
	end
end
wire        pal312 = n_cur > 10'd280;
wire        in15   = (h15 >= 11'd345) && (h15 < 11'd1625) && (l15 < 9'd240);
wire        ov15   = ov_f(ovm, {1'b0, l15}, col15);
reg   [8:0] q15 = 0;
reg         de15a = 0, pic15a = 0, hs15a = 0, vs15a = 0;
always @(posedge clk_vid) begin
	q15    <= lbuf2[{l15[1:0], col15}];
	de15a  <= in15;
`ifdef NES_LITE
	pic15a <= in15 && v_ok && !ov15 && !blank && !frz_s[1];   // (paused: the NES makes no picture)
`else
	pic15a <= in15 && v_ok && !ov15 && !blank;
`endif
	hs15a  <= (h15 >= 11'd3) && (h15 < 11'd122);
	if (h15 == 11'd3) vs15a <= pal312 ? (l15 >= 9'd270 && l15 < 9'd273) : (l15 >= 9'd244 && l15 < 9'd247);
end
reg  [23:0] r15_rom = 0, r15_cus = 0, rgb15p = 0;
reg   [2:0] em15 = 0;
reg         de15c = 0, pic15c = 0, hs15c = 0, vs15c = 0;
reg         de15b = 0, pic15b = 0, hs15b = 0, vs15b = 0;
reg  [23:0] rgb15 = 0;
reg         de15 = 0, hs15 = 0, vs15 = 0;
always @(posedge clk_vid) begin
	r15_rom <= pal_rom[{pal_s, q15[5:0]}];
	r15_cus <= cpal[q15[5:0]];
	em15 <= q15[8:6];
	de15c <= de15a; pic15c <= pic15a; hs15c <= hs15a; vs15c <= vs15a;
	rgb15p <= emph((pal_s == 4'd15) ? r15_cus : r15_rom, em15);
	de15b <= de15c; pic15b <= pic15c; hs15b <= hs15c; vs15b <= vs15c;
	// black outside the picture: a TV takes its black level from the back
	// porch, so colour there darkens everything
	rgb15 <= (de15b && pic15b) ? rgb15p : 24'd0;
	de15 <= de15b; hs15 <= hs15b; vs15 <= vs15b;
end

// the menu's input: the HDMI/VGA picture, or the 15 kHz one in RGB mode
// (480p only: clocks_nes.v keeps the 480p clocks then)
reg         sel15 = 0;
reg  [23:0] rgb_o = 0;
reg         de_o = 0, hs_o = 0, vs_o = 0;
always @(posedge clk_vid) begin
	sel15 <= rgb15k & ~m720;
	rgb_o <= sel15 ? rgb15 : rgb1;
	de_o  <= sel15 ? de15  : de1;
	hs_o  <= sel15 ? hs15  : hs1;
	vs_o  <= sel15 ? vs15  : vs1;
end

// ------------------------------------------------------------------ OSD
wire [23:0] rgb2;
wire        de2, hs2, vs2;
osd osd
(
	.clk_sys   (clk_sys),
	.io_osd    (io_osd),
	.io_strobe (io_strobe),
	.io_din    (io_din),
	.clk_video (clk_vid),
	.din       (rgb_o),
	.de_in     (de_o),
	.vs_in     (vs_o),
	.hs_in     (hs_o),
	.dout      (rgb2),
	.de_out    (de2),
	.vs_out    (vs2),
	.hs_out    (hs2),
	.osd_status()
);

// VGA: the same 480p signal, syncs negative; or 15 kHz RGB with composite
// sync on the hsync pin (vsync pin high), or (0.6, sync_sep) separate
// negative H and V syncs.  In 720p mode the VGA connector is off (the
// Next's VGA DAC path is made for clocks around 27 MHz).
reg ssep = 0;
always @(posedge clk_vid) ssep <= sync_sep;
always @(posedge clk_vid) begin
	{vga_r, vga_g, vga_b} <= (de2 && !m720) ? rgb2 : 24'd0;
	vga_hs <= m720 ? 1'b1 : (sel15 && !ssep) ? ~(hs2 ^ vs2) : ~hs2;
	vga_vs <= m720 ? 1'b1 : (sel15 && !ssep) ? 1'b1 : ~vs2;
end

// ------------------------------------------------------------------ audio into clk_vid
reg        smp_t = 0;
reg [31:0] smp = 0;
always @(posedge clk_sys) if (pcm_ce) begin smp <= {pcm_l, pcm_r}; smp_t <= ~smp_t; end

reg  [2:0] smp_s = 0;
reg [31:0] smp_pix = 0;
always @(posedge clk_vid) begin
	smp_s <= {smp_s[1:0], smp_t};
	if (smp_s[2] ^ smp_s[1]) smp_pix <= smp;
end

// 48 kHz from 27.000 MHz: add 16, wrap at 9000; from 74.250 MHz (720p):
// wrap at 24750 (both exactly 48000 Hz)
reg [14:0] acc = 0;
reg        audio_ce = 0;
wire [14:0] acc_wrap = m720 ? 15'd24750 : 15'd9000;
always @(posedge clk_vid) begin
	audio_ce <= 0;
	if (acc >= acc_wrap - 15'd16) begin acc <= acc + 15'd16 - acc_wrap; audio_ce <= 1; end
	else acc <= acc + 15'd16;
end

// ------------------------------------------------------------------ TMDS
reg [3:0] rst_pix = 4'hF;
reg       m720_q = 0;
always @(posedge clk_vid or posedge rst)
	if (rst) begin rst_pix <= 4'hF; m720_q <= 0; end
	else begin
		m720_q <= m720;
		// a change of mode resets the transmitter and the serialisers too
		rst_pix <= (m720_q != m720) ? 4'hF : {rst_pix[2:0], 1'b0};
	end

// HDMI: the picture with the menu; in 15 kHz RGB mode the menu is on the
// RGB picture, so HDMI keeps the 480p picture without it
reg [23:0] h_rgb = 0;
reg        h_de = 0, h_hs = 0, h_vs = 0;
always @(posedge clk_vid) begin
	h_rgb <= sel15 ? (de1 ? rgb1 : 24'd0) : (de2 ? rgb2 : 24'd0);
	h_de  <= sel15 ? de1 : de2;
	// (wire level: 480p syncs negative, 720p positive)
	h_hs  <= sel15 ? ~hs1 : m720 ? hs2 : ~hs2;
	h_vs  <= sel15 ? ~vs1 : m720 ? vs2 : ~vs2;
end

wire [9:0] tmds0, tmds1, tmds2;
// (VIDEO_RATE sizes the audio clock counter: the faster of the two)
hdmi_tx #(.VIDEO_RATE(74.25E6), .VIDEO_RATE_HZ(74250000), .AUDIO_RATE(48000), .VIC(2)) tx
(
	.clk     (clk_vid),
	.vic     (m720 ? 7'd4 : 7'd2),
	.reset   (rst_pix[3]),
	.rgb_in  (h_rgb),
	.de_in   (h_de),
	.hs_in   (h_hs),
	.vs_in   (h_vs),
	.audio_ce(audio_ce),
	.audio_l (smp_pix[31:16]),
	.audio_r (smp_pix[15:0]),
	.dvi_mode(dvi_mode),
	.tmds0   (tmds0),
	.tmds1   (tmds1),
	.tmds2   (tmds2)
);

// serialiser (SNESNext 0.14 and 0.29): the Next core's own scheme, as
// AmigaNext, PCENext and hdmi_out_xilinx_a7.vhd in the Next core: the 5x
// clock shifts two bits a clock into ODDRs (OSERDESE2 10:1 gave no 720p
// picture on a KOORUI in SNESNext 0.12 and 0.13).  clk_x5 and clk_vid come
// from the same PLL, in phase, so the words cross as related clocks.
//
// - a change between 480p and 720p takes the signal away for 2.3 s (all four
//   pairs held still, the clock too), so a monitor that has settled on one
//   mode looks again (SNESNext 0.29);
// - the word is taken into the shift register at a fixed place, three of
//   the fast clocks after the pixel clock's edge, whatever the count of
//   five stood at after the two clock switches changed over: ph_t turns
//   over with every pixel; the fast clock sees it change one clock after
//   the pixel clock's edge and sets the count from that.
reg  [1:0] mq_s = 0;
reg        mq_q = 0, mute = 0;
reg [26:0] mute_c = 0;
always @(posedge clk_sys) begin
	mq_s <= {mq_s[0], mode720};
	mq_q <= mq_s[1];
	if (mq_q != mq_s[1]) begin mute <= 1; mute_c <= 0; end
	else if (mute) begin mute_c <= mute_c + 1'd1; if (mute_c == 27'd115000000) mute <= 0; end   // 2.3 s at 50 MHz
end
reg ph_t = 0;
always @(posedge clk_vid) ph_t <= ~ph_t;
`ifndef SIM
(* ASYNC_REG = "TRUE" *) reg [1:0] mute_x = 0;
always @(posedge clk_x5) mute_x <= {mute_x[0], mute};
reg       ph_a = 0, ph_b = 0;
reg [2:0] mod5 = 0;
reg [9:0] sh_r = 0, sh_g = 0, sh_b = 0, sh_c = 0;
always @(posedge clk_x5) begin
	ph_a <= ph_t;
	ph_b <= ph_a;
	if (mod5[2]) begin
		mod5 <= 0;
		sh_r <= mute_x[1] ? 10'd0 : tmds2;
		sh_g <= mute_x[1] ? 10'd0 : tmds1;
		sh_b <= mute_x[1] ? 10'd0 : tmds0;
		sh_c <= mute_x[1] ? 10'd0 : 10'b0000011111;
	end
	else begin
		mod5 <= mod5 + 1'd1;
		sh_r <= {2'b00, sh_r[9:2]};
		sh_g <= {2'b00, sh_g[9:2]};
		sh_b <= {2'b00, sh_b[9:2]};
		sh_c <= {2'b00, sh_c[9:2]};
	end
	if (ph_a != ph_b) mod5 <= 3'd4;      // two clocks after the pixel clock's edge: the word is taken on the next
end

wire [1:0] bits [0:3];
assign bits[0] = sh_b[1:0];
assign bits[1] = sh_g[1:0];
assign bits[2] = sh_r[1:0];
assign bits[3] = sh_c[1:0];

genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : ser
	wire q;
	ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("ASYNC")) oddr
		(.Q(q), .C(clk_x5), .CE(1'b1), .D1(bits[i][0]), .D2(bits[i][1]), .R(1'b0), .S(1'b0));
	OBUFDS #(.IOSTANDARD("TMDS_33")) obuf (.I(q), .O(tmds_p[i]), .OB(tmds_n[i]));
end endgenerate
`else
assign tmds_p = 4'd0;
assign tmds_n = 4'hF;
`endif

endmodule
