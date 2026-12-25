// SPDX-License-Identifier: Apache-2.0
//
// qed_merge: releases a result lane only if both copies agree on it (spec 7.7).
//
//   stage 1  register both lanes, both status words and the strobe match
//   stage 2  compare; pass A AND B if everything agrees, otherwise pass zero
//
// Copy A runs 3 cycles ahead of copy B but holds each lane for 25 cycles, so its
// strobe is delayed and its lane is sampled directly.
//
// Security rules
//   - Any mismatch, stray strobe or dead copy sets the alarms. Only reset clears
//     them. A legal KILL also takes this path: the alert means "dead".
//   - The released value is A AND B, not one of them, so a fault that only skips
//     the comparison still cannot release one copy's value on its own.
//   - Every alarm and alert bit is its own prim_reg. As plain flops they have
//     identical inputs, and synthesis would merge them into one.
//
// Relied on by: T6.
module qed_merge (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        a_stb_i,
    input  logic [2:0]  a_idx_i,
    input  logic [63:0] a_lane_i,
    input  logic [15:0] a_status_i,
    input  logic        a_dead_i,
    input  logic        b_stb_i,
    input  logic [2:0]  b_idx_i,
    input  logic [63:0] b_lane_i,
    input  logic [15:0] b_status_i,
    input  logic        b_dead_i,
    output logic        we_o,
    output logic [2:0]  idx_o,
    output logic [63:0] lane_o,
    output logic [15:0] status_o,
    output logic        alarm_a_o,
    output logic        alarm_b_o,
    output logic        alarm_s_o,
    output logic        alert_p_o,
    output logic        alert_n_o
);

  localparam int COPY_SKEW = 3;  // cycles copy B runs behind copy A

  // --------------------------------------------------------- align the strobes

  logic       ad_stb;
  logic [2:0] ad_idx;

  prim_dly #(.W(4), .N(COPY_SKEW)) u_d (
      .clk  (clk),
      .rst_n(rst_n),
      .d    ({a_stb_i, a_idx_i}),
      .q    ({ad_stb, ad_idx})
  );

  // ------------------------------------------------------------------ stage 1

  logic        v;    // both copies strobed the same lane number
  logic        mis;  // strobe or lane number mismatch
  logic [2:0]  ix;
  logic [63:0] ra;
  logic [63:0] rb;
  logic [15:0] sa;
  logic [15:0] sb;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      v   <= 1'b0;
      mis <= 1'b0;
      ix  <= 3'd0;
      ra  <= '0;
      rb  <= '0;
      sa  <= '0;
      sb  <= '0;
    end else begin
      v   <= b_stb_i && ad_stb && (ad_idx == b_idx_i);
      mis <= (b_stb_i != ad_stb) || (b_stb_i && (ad_idx != b_idx_i));
      ix  <= b_idx_i;
      ra  <= b_stb_i ? a_lane_i : 64'd0;
      rb  <= b_stb_i ? b_lane_i : 64'd0;
      sa  <= a_status_i;
      sb  <= b_status_i;
    end
  end

  // ------------------------------------------------------------------ stage 2

  logic eq;
  logic fail;
  logic open;

  assign eq   = (ra == rb) && (sa == sb);
  assign fail = mis || (v && !eq) || a_dead_i || b_dead_i;
  assign open = v && eq && !fail && !alarm_s_o;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      we_o     <= 1'b0;
      idx_o    <= 3'd0;
      lane_o   <= '0;
      status_o <= '0;
    end else begin
      we_o     <= open;
      idx_o    <= ix & {3{open}};
      lane_o   <= ra & rb & {64{open}};
      status_o <= sa & sb & {16{open}};
    end
  end

  // -------------------------------------------------------- alarms and alerts

  logic alert_next;

  // Following alarm_s as well means a flipped alarm bit still reaches the pins.
  assign alert_next = alert_p_o | alarm_s_o | fail;

  prim_reg #(.W(1)) u_sec_alarm_a (
      .clk(clk), .rst_n(rst_n), .d(alarm_a_o | fail), .q(alarm_a_o));
  prim_reg #(.W(1)) u_sec_alarm_b (
      .clk(clk), .rst_n(rst_n), .d(alarm_b_o | fail), .q(alarm_b_o));
  prim_reg #(.W(1)) u_sec_alarm_s (
      .clk(clk), .rst_n(rst_n), .d(alarm_s_o | fail), .q(alarm_s_o));
  prim_reg #(.W(1)) u_sec_alert_p (
      .clk(clk), .rst_n(rst_n), .d(alert_next), .q(alert_p_o));
  prim_reg #(.W(1), .RST(1'b1)) u_sec_alert_n (
      .clk(clk), .rst_n(rst_n), .d(~alert_next), .q(alert_n_o));

endmodule
