// SPDX-License-Identifier: Apache-2.0
// Bridge between the rank calculation and the RTL receive state.
module spi_crc (
    input logic clk, rst_n, sck_i, csn_i, mosi_i, rx_clr_i, tx_we_i, alarm_i,
    input logic [2:0] tx_idx_i,
    input logic [63:0] tx_lane_i,
    input logic [15:0] tx_status_i
);
  logic [31:0] crc_rx;
  logic shift_in, cs_begin, mosi;
  spi_frame dut(.clk, .rst_n, .sck_i, .csn_i, .mosi_i, .rx_clr_i, .tx_we_i,
                .alarm_i, .tx_idx_i, .tx_lane_i, .tx_status_i,
                .crc_rx, .shift_in, .cs_begin, .mosi);
  localparam logic [31:0] POLY = 32'h04C11DB7;
  logic [31:0] expected;
  logic valid = 0;
  always_ff @(posedge clk) begin
    valid <= 1;
    if (!rst_n || alarm_i || (cs_begin && !shift_in)) expected <= '1;
    else if (!shift_in) expected <= crc_rx;
    else begin
      expected[0] <= crc_rx[31] ^ mosi;
      for (int i = 1; i < 32; i++)
        expected[i] <= crc_rx[i-1] ^ (POLY[i] & (crc_rx[31] ^ mosi));
    end
  end
  always_comb if (valid) assert(crc_rx == (rst_n ? expected : 32'hffffffff));
endmodule
