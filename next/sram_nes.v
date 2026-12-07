// NESNext: the NES's memory in the Next's 4 MB SRAM (NEXTNESLite: the KS2's 2 MB).
//
// The NES (MiST's nes.v) has two memory buses: the CPU's (PRG ROM/RAM, the
// work RAM, and while a game loads the loader) and the PPU's (CHR ROM/RAM,
// the name tables).  Each gives a 22-bit byte address and a read or write
// strobe; a request is the strobe's rising edge, and the byte read stays on
// the bus until the next read of that port.  On MiST they share an SDRAM
// (MiST's sdram.sv, ports A and B, 85.9 MHz); here the SRAM serves them the
// same way, faster: a read takes 3 clocks of clk (85.9 MHz, 35 ns), a write 5.
//
// Port C is the menu's (clk_sys): the battery save RAM, read and written a
// byte at a time.  A request is a toggle of c_req (with c_addr, c_we, c_d
// held); c_ack toggles back when it is done, with the byte in c_q.
//
// Byte address a: SRAM word a[21:1], low byte when a[0] = 0.
// The whole SRAM is cleared at power-on (0.12 s); ready goes high after.
//
// GPL-2.0-or-later

module sram_nes
(
	input             clk,             // 85.9 MHz (4 x the NES clock, same MMCM)
	output reg        ready = 0,

	// port A: the PPU
	input      [21:0] a_addr,
	input             a_rd,
	input             a_we,
	input       [7:0] a_d,
	output reg  [7:0] a_q = 0,

	// port B: the CPU / the loader
	input      [21:0] b_addr,
	input             b_rd,
	input             b_we,
	input       [7:0] b_d,
	output reg  [7:0] b_q = 0,

	// port C: the menu (another clock domain)
	input      [21:0] c_addr,
	input             c_we,
	input       [7:0] c_d,
	input             c_req,           // toggle
	output reg        c_ack = 0,       // toggle
	output reg  [7:0] c_q = 0,

`ifdef NES_LITE
	// NEXTNESLite 0.6: the frame buffer, 240 lines of 128 words at word
	// 0x0D0000 (byte 0x1A0000: the fold's free 128 KB, the NES's $34xxxx).
	// Port D (clk_nes, which is in step with clk): a word to write when d_t
	// toggles; port E (clk_vid): e_t toggles for line e_line, whose 128
	// words go to the video's line store (fbl_*).  Both after A, B and C.
	input             d_t,
	input      [14:0] d_a,
	input      [15:0] d_d,
	input             e_t,
	input       [7:0] e_line,
	output reg        fbl_we = 0,
	output reg  [7:0] fbl_a = 0,
	output reg [15:0] fbl_d = 0,
`endif
	// SRAM pins
	output reg [20:0] sram_a = 0,
	output reg [15:0] sram_dout = 0,
	output reg        sram_dout_en = 0,
	input      [15:0] sram_din,
	output reg        sram_oe_n = 1,
	output reg        sram_we_n = 1,
	output reg        sram_ub_n = 0,
	output reg        sram_lb_n = 0
);

`ifdef NES_LITE
// NEXTNESLite (KS2, 2 MB): the NES's 4 MB layout folded into 2 MB, byte
// addresses: PRG 0-1 MB (1 MB at most), CHR 1-1.5 MB (512 KB at most),
// then 128 KB each for the name tables ($3000xx), the work RAM ($380000)
// and the battery RAM ($3C0000, 128 KB at most).  The menu turns away a
// game bigger than this.
function [21:0] fold(input [21:0] a);
	casez (a[21:20])
		2'b0?:   fold = {2'b00, a[19:0]};
		2'b10:   fold = {3'b010, a[18:0]};
		default: fold = {3'b011, a[19:18], a[16:0]};
	endcase
endfunction
localparam [20:0] CLR_LAST = 21'h0FFFFF;   // 1M words
`else
function [21:0] fold(input [21:0] a); fold = a; endfunction
localparam [20:0] CLR_LAST = 21'h1FFFFF;   // 2M words
`endif

// ------------------------------------------------------------ requests
reg        a_rd_d = 0, a_we_d = 0, b_rd_d = 0, b_we_d = 0;
reg        pa = 0, pb = 0;             // pending
reg        pa_we = 0, pb_we = 0;
reg [21:0] pa_a = 0, pb_a = 0;
reg  [7:0] pa_d = 0, pb_d = 0;

reg  [2:0] c_req_s = 0;
reg        pc = 0;

localparam S_IDLE = 0, S_RD1 = 1, S_RD2 = 2, S_RD3 = 3, S_WR1 = 4, S_WR2 = 5, S_WR3 = 6, S_WR4 = 7;
localparam W_A = 0, W_B = 1, W_C = 2, W_CLR = 3, W_D = 4, W_E = 5;
reg [2:0] st = S_IDLE;
reg [2:0] who = W_A;
`ifdef NES_LITE
localparam [20:0] FB_BASE = 21'h0D0000;
reg        d_t_d = 0, pd = 0;
reg [14:0] pd_a = 0;
reg [15:0] pd_d = 0;
reg  [2:0] e_s = 0;
reg        er = 0;                     // a line being read
reg  [7:0] er_line = 0;
reg  [6:0] er_i = 0;
`else
wire       pd = 1'b0, er = 1'b0;
`endif
reg       lo = 0;                      // the byte is the low one
reg [20:0] clr_a = 0;

// the request that goes next: C, then B, then A (as MiST's sdram.sv)
wire       go_c = pc;
wire       go_b = pb;
wire       go_a = pa;

always @(posedge clk) begin
	// rising edges of the strobes
	a_rd_d <= a_rd; a_we_d <= a_we;
	b_rd_d <= b_rd; b_we_d <= b_we;
	if ((a_rd & ~a_rd_d) | (a_we & ~a_we_d)) begin pa <= 1; pa_we <= a_we; pa_a <= a_addr; pa_d <= a_d; end
	if ((b_rd & ~b_rd_d) | (b_we & ~b_we_d)) begin pb <= 1; pb_we <= b_we; pb_a <= b_addr; pb_d <= b_d; end

	c_req_s <= {c_req_s[1:0], c_req};
	if (c_req_s[2] ^ c_req_s[1]) pc <= 1;
`ifdef NES_LITE
	fbl_we <= 0;
	d_t_d <= d_t;
	if (d_t ^ d_t_d) begin pd <= 1; pd_a <= d_a; pd_d <= d_d; end
	e_s <= {e_s[1:0], e_t};
	if (e_s[2] ^ e_s[1]) begin er <= 1; er_line <= e_line; er_i <= 0; end   // (e_line held since the toggle)
`endif

	case (st)
		S_IDLE: begin
			sram_oe_n <= 1; sram_we_n <= 1; sram_dout_en <= 0;
			sram_ub_n <= 0; sram_lb_n <= 0;
			if (!ready) begin
				who <= W_CLR;
				sram_a <= clr_a;
				sram_dout <= 16'd0; sram_dout_en <= 1;
				st <= S_WR1;
			end
			else if (go_c) begin
				pc <= 0; who <= W_C; lo <= ~c_addr[0];
				sram_a <= fold(c_addr) >> 1;
				if (c_we) begin
					sram_dout <= {c_d, c_d}; sram_dout_en <= 1;
					sram_ub_n <= ~c_addr[0]; sram_lb_n <= c_addr[0];
					st <= S_WR1;
				end
				else begin sram_oe_n <= 0; st <= S_RD1; end
			end
			else if (go_b) begin
				pb <= 0; who <= W_B; lo <= ~pb_a[0];
				sram_a <= fold(pb_a) >> 1;
				if (pb_we) begin
					sram_dout <= {pb_d, pb_d}; sram_dout_en <= 1;
					sram_ub_n <= ~pb_a[0]; sram_lb_n <= pb_a[0];
					st <= S_WR1;
				end
				else begin sram_oe_n <= 0; st <= S_RD1; end
			end
			else if (go_a) begin
				pa <= 0; who <= W_A; lo <= ~pa_a[0];
				sram_a <= fold(pa_a) >> 1;
				if (pa_we) begin
					sram_dout <= {pa_d, pa_d}; sram_dout_en <= 1;
					sram_ub_n <= ~pa_a[0]; sram_lb_n <= pa_a[0];
					st <= S_WR1;
				end
				else begin sram_oe_n <= 0; st <= S_RD1; end
			end
`ifdef NES_LITE
			else if (pd) begin
				pd <= 0; who <= W_D;
				sram_a <= FB_BASE | {6'd0, pd_a};
				sram_dout <= pd_d; sram_dout_en <= 1;
				st <= S_WR1;
			end
			else if (er && !(e_s[2] ^ e_s[1])) begin
				who <= W_E;
				sram_a <= FB_BASE | {6'd0, er_line, er_i};
				sram_oe_n <= 0; st <= S_RD1;
			end
`endif
		end
		S_RD1: st <= S_RD2;
		S_RD2: st <= S_RD3;
		S_RD3: begin
			sram_oe_n <= 1;
			case (who)
				W_A: a_q <= lo ? sram_din[7:0] : sram_din[15:8];
				W_B: b_q <= lo ? sram_din[7:0] : sram_din[15:8];
				W_C: begin c_q <= lo ? sram_din[7:0] : sram_din[15:8]; c_ack <= ~c_ack; end
`ifdef NES_LITE
				W_E: begin
					fbl_we <= 1; fbl_a <= {er_line[0], er_i}; fbl_d <= sram_din;
					er_i <= er_i + 1'd1;
					if (&er_i) er <= 0;
				end
`endif
				default: ;
			endcase
			st <= S_IDLE;
		end
		// address and data from the IDLE edge, WE low for two clocks (23 ns), data held one clock after
		S_WR1: begin sram_we_n <= 0; st <= S_WR2; end
		S_WR2: st <= S_WR3;
		S_WR3: begin sram_we_n <= 1; st <= S_WR4; end
		S_WR4: begin
			sram_dout_en <= 0;
			if (who == W_CLR) begin clr_a <= clr_a + 21'd1; if (clr_a == CLR_LAST) ready <= 1; end
			if (who == W_C) c_ack <= ~c_ack;
			st <= S_IDLE;
		end
		default: st <= S_IDLE;
	endcase
end

endmodule
