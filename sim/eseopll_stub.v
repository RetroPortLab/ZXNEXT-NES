// The VRC7's sound chip (rtl/OPLL, VHDL) left out of the simulation: silent.
module eseopll(input clk21m, input reset, input clkena, input enawait, input req, output ack,
               input wrt, input [15:0] adr, input [7:0] dbo, output [13:0] wav);
assign ack = req;
assign wav = 14'd0;
endmodule
