// SPDX-License-Identifier: Apache-2.0
// The alarm can arrive on ANY cycle. No reset, frame or merger assumptions.
module spi_wipe (
    input logic clk, rst_n, sck_i, csn_i, mosi_i, rx_clr_i, tx_we_i, alarm_i,
    input logic [2:0] tx_idx_i,
    input logic [63:0] tx_lane_i,
    input logic [15:0] tx_status_i
);
  logic [511:0] payload;
  logic [527:0] tx;
  logic [31:0] crc_rx, crc_tx;
  logic [9:0] n;
  logic miso, oe, response, started, frame_ok;
  spi_frame dut(.clk, .rst_n, .sck_i, .csn_i, .mosi_i, .rx_clr_i, .tx_we_i,
      .alarm_i, .tx_idx_i, .tx_lane_i, .tx_status_i, .payload_o(payload),
      .miso_o(miso), .miso_oe_o(oe), .rsp_o(response), .frame_ok_o(frame_ok),
      .started, .n, .tx, .crc_rx, .crc_tx);

  // SPEC section 9 KILL response. Derive the status bits independently.
  localparam logic [31:0] DEAD_CRC = 32'haa20943d;
  logic expected;
  always_comb begin
    expected = 0;
    if (response && oe && started) begin
      if (n < 16) expected = (n < 4) || (n >= 12);
      if (n >= 528 && n < 560) expected = DEAD_CRC[31 - (n - 528)];
    end
    if (alarm_i) assert(miso == expected);
  end
  logic previous_alarm = 0;
  always_ff @(posedge clk) previous_alarm <= alarm_i;
  always_comb if (previous_alarm) begin
    assert(payload == 0);
    assert(tx == {16'hf00f, 512'd0});
    assert(crc_rx == '1 && crc_tx == '1);
    assert(!frame_ok);
  end
endmodule
