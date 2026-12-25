// SPDX-License-Identifier: Apache-2.0
//
// qed_copy: one complete copy of the secure core (spec 7.6). Wiring only.
//
// The chip holds two of these. Copy A has INV=0. Copy B has INV=1 (complemented
// storage) and runs 3 cycles later.
//
// Security rules
//   - keep_hierarchy stops synthesis from sharing or merging logic between the
//     copies. Without it the redundancy could be optimised away.
//   - No signal passes from one copy to the other except through qed_merge.
//
// Relied on by: T5 (cone audit covers one whole copy), T6 (disjoint copies), T11.
(* keep_hierarchy *)
module qed_copy #(
    parameter bit INV = 0
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         go_i,
    input  logic [15:0]  opcode_i,
    input  logic         frame_ok_i,
    input  logic         rng_ok_i,
    input  logic         rng_fail_i,
    input  logic         alarm_i,
    input  logic [511:0] payload_i,
    input  logic [127:0] raw_i,
    input  logic [159:0] z_i,
    output logic         rel_stb_o,
    output logic [2:0]   rel_idx_o,
    output logic [63:0]  lane_o,
    output logic [15:0]  status_o,
    output logic         dead_o,
    output logic         rx_clr_o
);

  logic        init;
  logic        absorb;
  logic        dom_en;
  logic        round_en;
  logic [7:0]  rc;
  logic        aclr0;
  logic        aclr1;
  logic [63:0] pconst;
  logic [1:0]  x_sel;
  logic [2:0]  x_idx;
  logic        k_ka;
  logic        k_ks;
  logic        k_w;
  logic        ka_in;
  logic        ks_in;
  logic        w_in;
  logic        rk_load;
  logic        w_clr0;
  logic        w_clr1;
  logic        wipe0;
  logic        wipe1;
  logic        pcr_rot;
  logic        pcr_in;
  logic        o_load;
  logic        o_clr;
  logic [2:0]  o_sel;
  logic [63:0] info0;
  logic [63:0] info1;

  qed_ctl #(.INV(INV)) u_ctl (
      .clk       (clk),
      .rst_n     (rst_n),
      .go_i      (go_i),
      .opcode_i  (opcode_i),
      .frame_ok_i(frame_ok_i),
      .rng_ok_i  (rng_ok_i),
      .rng_fail_i(rng_fail_i),
      .alarm_i   (alarm_i),
      .init_o    (init),
      .absorb_o  (absorb),
      .dom_en_o  (dom_en),
      .round_en_o(round_en),
      .rc_o      (rc),
      .aclr0_o   (aclr0),
      .aclr1_o   (aclr1),
      .pconst_o  (pconst),
      .x_sel_o   (x_sel),
      .x_idx_o   (x_idx),
      .k_ka_o    (k_ka),
      .k_ks_o    (k_ks),
      .k_w_o     (k_w),
      .ka_in_o   (ka_in),
      .ks_in_o   (ks_in),
      .w_in_o    (w_in),
      .rk_load_o (rk_load),
      .w_clr0_o  (w_clr0),
      .w_clr1_o  (w_clr1),
      .wipe0_o   (wipe0),
      .wipe1_o   (wipe1),
      .pcr_rot_o (pcr_rot),
      .pcr_in_o  (pcr_in),
      .o_load_o  (o_load),
      .o_clr_o   (o_clr),
      .o_sel_o   (o_sel),
      .info0_o   (info0),
      .info1_o   (info1),
      .rel_stb_o (rel_stb_o),
      .rel_idx_o (rel_idx_o),
      .status_o  (status_o),
      .dead_o    (dead_o),
      .rx_clr_o  (rx_clr_o)
  );

  qed_dp #(.INV(INV)) u_dp (
      .clk       (clk),
      .rst_n     (rst_n),
      .init_i    (init),
      .absorb_i  (absorb),
      .dom_en_i  (dom_en),
      .round_en_i(round_en),
      .rc_i      (rc),
      .aclr0_i   (aclr0),
      .aclr1_i   (aclr1),
      .pconst_i  (pconst),
      .x_sel_i   (x_sel),
      .x_idx_i   (x_idx),
      .k_ka_i    (k_ka),
      .k_ks_i    (k_ks),
      .k_w_i     (k_w),
      .ka_in_i   (ka_in),
      .ks_in_i   (ks_in),
      .w_in_i    (w_in),
      .rk_load_i (rk_load),
      .w_clr0_i  (w_clr0),
      .w_clr1_i  (w_clr1),
      .wipe0_i   (wipe0),
      .wipe1_i   (wipe1),
      .pcr_rot_i (pcr_rot),
      .pcr_in_i  (pcr_in),
      .o_load_i  (o_load),
      .o_clr_i   (o_clr),
      .o_sel_i   (o_sel),
      .info0_i   (info0),
      .info1_i   (info1),
      .payload_i (payload_i),
      .raw_i     (raw_i),
      .z_i       (z_i),
      .lane_o    (lane_o)
`ifdef QED_FORMAL
      // Left open on purpose: proof harnesses that need these ports instantiate
      // qed_ctl and qed_dp themselves.
      /* verilator lint_off PINCONNECTEMPTY */
      ,
      .dbg_s0    (),
      .dbg_s1    (),
      .dbg_t0    (),
      .dbg_t1    (),
      .dbg_k     ()
      /* verilator lint_on PINCONNECTEMPTY */
`endif
  );

endmodule
