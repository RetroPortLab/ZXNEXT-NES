// dpram (Altera altsyncram) as plain Verilog: two clocked ports, read data a clock after the address
module dpram #(parameter init_file = " ", parameter widthad_a = 8, parameter width_a = 8,
               parameter outdata_reg_a = "UNREGISTERED", parameter outdata_reg_b = "UNREGISTERED")
(
	input  [widthad_a-1:0] address_a,
	input  [widthad_a-1:0] address_b,
	input                  clock_a,
	input                  clock_b,
	input  [width_a-1:0]   data_a,
	input  [width_a-1:0]   data_b,
	input                  wren_a,
	input                  wren_b,
	input  [width_a/8-1:0] byteena_a,
	input  [width_a/8-1:0] byteena_b,
	output reg [width_a-1:0] q_a,
	output reg [width_a-1:0] q_b
);
reg [width_a-1:0] mem [0:(1<<widthad_a)-1];
always @(posedge clock_a) begin if (wren_a) mem[address_a] <= data_a; q_a <= mem[address_a]; end
always @(posedge clock_b) begin if (wren_b) mem[address_b] <= data_b; q_b <= mem[address_b]; end
endmodule
