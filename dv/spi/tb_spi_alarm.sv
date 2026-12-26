// SPDX-License-Identifier: Apache-2.0
// FILES: rtl/qed_pkg.sv rtl/prims.sv rtl/spi_frame.sv
// Exercise a late alarm on a real SPI transaction with a pending nonzero lane.
module tb_spi_alarm;
  logic clk = 0, rst_n = 0, sck = 0, csn = 1, alarm = 0;
  logic busy, rsp, miso, we = 0;
  logic [511:0] payload;
  localparam logic [559:0] DEAD = {16'hf00f, 512'd0, 32'haa20943d};
  always #5 clk = !clk;
  spi_frame dut(.clk, .rst_n, .sck_i(sck), .csn_i(csn), .mosi_i(1'b1),
    .miso_o(miso), .busy_o(busy), .rsp_o(rsp), .payload_o(payload),
    .rx_clr_i(1'b0), .tx_we_i(we), .tx_idx_i(3'd0), .tx_lane_i(64'hffffffffffffffff),
    .tx_status_i(16'ha5a5), .alarm_i(alarm));

  task automatic bit_time;
    sck = 1;
    repeat (4) @(negedge clk);
    sck = 0;
    repeat (4) @(negedge clk);
  endtask

  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);
    csn = 0;
    repeat (6) @(negedge clk);
    repeat (688) bit_time();
    csn = 1;
    repeat (6) @(negedge clk);
    if (busy !== 1 || payload !== '1) $fatal(1, "TEST FAILED RX precondition");
    // Emulate the merger independently of command decoding.
    we = 1;
    @(negedge clk);
    we = 0;
    repeat (1536) @(negedge clk);
    if (rsp !== 1) $fatal(1, "TEST FAILED no response");
    csn = 0;
    repeat (6) @(negedge clk);
    repeat (16) bit_time();
    if (miso !== 1) $fatal(1, "TEST FAILED no pending lane");
    alarm = 1;
    #1;
    if (miso !== 0) $fatal(1, "TEST FAILED stale data before clearing edge");
    @(negedge clk);
    if (payload !== 0 || dut.tx !== DEAD[559:32] || dut.crc_tx !== '1 || dut.crc_rx !== '1)
      $fatal(1, "TEST FAILED stale data after clearing edge");
    for (int i = 543; i >= 0; i--) begin
      if (miso !== DEAD[i]) $fatal(1, "TEST FAILED suffix bit %0d", i);
      bit_time();
    end
    if (miso !== 0) $fatal(1, "TEST FAILED excess data");
    $display("TEST PASSED late SPI alarm and remaining 544 bits");
    $finish;
  end
endmodule
