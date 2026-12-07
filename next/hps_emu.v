// NESNext: MiSTer's hps_io, the Next way.
//
// On MiSTer the ARM sends files to the core (ioctl), loads and saves the
// battery RAM and sets the menu options (status).  On the Next the control
// CPU's firmware does those jobs, through these registers (host_soc
// registers 0x30-0x3F, the aux port):
//
//   0x30 W  {download[8], index[7:0]}: a file starts (download 1, address
//           back to 0) or ends (0)                    R  [0] ioctl_wait
//   0x31 W  the next byte of the file (ioctl_wr), acknowledged once the core
//           has taken it (ioctl_wait low)
//   0x3A R  core status (status_in)
//   0x3B W  {we[31], data[25:18], address[17:0]}: a byte of the battery RAM
//           read or written (acknowledged when done)  R  [7:0] the byte read
//   0x3C W  {pad 2[15:8], pad 1[7:0]}: the buttons the keyboard holds
//           (NES order: A, B, Select, Start, Up, Down, Left, Right = bit 0..7)
//
// GPL-2.0-or-later

module hps_emu
(
	input             clk,
	input             reset,

	// host_soc aux port
	input             aux_stb,
	input             aux_we,
	input       [3:0] aux_a,
	input      [31:0] aux_wdata,
	output reg        aux_ack = 0,
	output reg [31:0] aux_rdata = 0,

	// file download (hps_io ioctl)
	output reg        ioctl_download = 0,
	output reg  [7:0] ioctl_index = 0,
	output reg        ioctl_wr = 0,
	output reg [26:0] ioctl_addr = 0,
	output reg  [7:0] ioctl_dout = 0,
	input             ioctl_wait,

	// the battery RAM (sram_nes port C)
	output reg [17:0] sv_addr = 0,
	output reg        sv_we = 0,
	output reg  [7:0] sv_d = 0,
	output reg        sv_req = 0,          // toggle
	input             sv_ack,              // toggle
	input       [7:0] sv_q,

	output reg [15:0] kbd_pads = 0,

	input      [31:0] status_in
);

reg        busy = 0;
reg  [3:0] wait_n = 0;
reg  [3:0] a = 0;
reg        is_byte = 0;          // 0x31: wait for the core to take it
reg        is_sv = 0;            // 0x3B: wait for the SRAM
reg        step_io = 0;
reg  [2:0] ack_s = 0;
reg        sv_done = 0;

always @(posedge clk) begin
	aux_ack  <= 0;
	ioctl_wr <= 0;
	ack_s <= {ack_s[1:0], sv_ack};
	if (ack_s[2] ^ ack_s[1]) sv_done <= 1;

	if (aux_stb && !busy) begin
		busy <= 1;
		a <= aux_a;
		wait_n <= 4'd4;
		is_byte <= 0; is_sv <= 0; step_io <= 0;
		if (aux_we) case (aux_a)
			4'h0: begin
			          if (aux_wdata[8] && !ioctl_download) ioctl_addr <= 0;
			          ioctl_download <= aux_wdata[8];
			          ioctl_index    <= aux_wdata[7:0];
			      end
			4'h1: begin ioctl_dout <= aux_wdata[7:0]; ioctl_wr <= 1; is_byte <= 1; step_io <= 1; wait_n <= 4'd8; end
			4'hB: begin
			          sv_we <= aux_wdata[31]; sv_d <= aux_wdata[25:18]; sv_addr <= aux_wdata[17:0];
			          sv_req <= ~sv_req; sv_done <= 0; is_sv <= 1;
			      end
			4'hC: kbd_pads <= aux_wdata[15:0];
			default: ;
		endcase
	end
	else if (busy) begin
		if (wait_n != 0) wait_n <= wait_n - 4'd1;
		else if ((!is_byte || !ioctl_wait) && (!is_sv || sv_done)) begin
			busy    <= 0;
			aux_ack <= 1;
			case (a)
				4'h0: aux_rdata <= {31'd0, ioctl_wait};
				4'hA: aux_rdata <= status_in;
				4'hB: aux_rdata <= {24'd0, sv_q};
				default: aux_rdata <= 32'd0;
			endcase
			if (step_io) ioctl_addr <= ioctl_addr + 27'd1;
		end
	end
end

endmodule
