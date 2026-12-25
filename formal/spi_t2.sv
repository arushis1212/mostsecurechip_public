// SPDX-License-Identifier: Apache-2.0
// T2. Unconstrained pins and merger inputs. A later reset cancels the interval.
module spi_t2 (
    input logic clk, rst_n, sck_i, csn_i, mosi_i, rx_clr_i, tx_we_i, alarm_i,
    input logic [2:0] tx_idx_i,
    input logic [63:0] tx_lane_i,
    input logic [15:0] tx_status_i
);
  logic busy, ready, response, go;
  logic [10:0] timer;
  spi_frame dut(
      .clk, .rst_n, .sck_i, .csn_i, .mosi_i, .rx_clr_i, .tx_we_i, .alarm_i,
      .tx_idx_i, .tx_lane_i, .tx_status_i, .rdy_o(ready), .rsp_o(response),
      .busy_o(busy), .go_o(go), .tmr(timer));

  // Count down independently from go. The elapsed-time relation makes this
  // inductive without unrolling the whole 1536-cycle interval.
  logic [10:0] left;
  logic due;
  initial assume(!rst_n);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      left <= 0;
      due <= 0;
    end else begin
      left <= go ? 1535 : (left == 0 ? 0 : left - 1);
      due <= (left == 1);
    end
  end

  always_comb if (rst_n) begin
    assert(left <= 1535);
    assert(busy == (go || left != 0));
    assert(ready == !busy);
    assert(!(busy && response));
    if (go) assert(left == 0 && timer == 0);
    if (left != 0) assert(timer == 1536 - left);
    if (due) assert(ready && response);
    cover(go);
  end
endmodule
