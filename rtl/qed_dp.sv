// SPDX-License-Identifier: Apache-2.0
//
// qed_dp: masked data path with key registers, PCR and output registers (spec 7.5).
//
// KA (attestation), KS (derivation) and W (working key, and the root key during
// PROV) are held as two shares and move 64 bits at a time by rotation. PCR and the
// message are public. The permutation runs in ascon_dom.
//
// Security rules
//   - Share 0 and share 1 have separate always_comb blocks. No signal may read
//     both. The one exception is u_sec_declass, which opens a finished result.
//   - Only values that F has produced may reach o0/o1. No key register has a path
//     there except through the permutation.
//   - K1 arrives with its bytes rotated inside each lane and is un-rotated by
//     wiring. Without this, one bit of the RX lane mux would see both shares of a
//     root key bit.
//
// Relied on by: T3, T4, T5, T8, T11, T14.
module qed_dp #(
    parameter bit INV = 0
) (
    input  logic         clk,
    input  logic         rst_n,
    // Permutation control
    input  logic         init_i,
    input  logic         absorb_i,
    input  logic         dom_en_i,
    input  logic         round_en_i,
    input  logic [7:0]   rc_i,
    input  logic         aclr0_i,
    input  logic         aclr1_i,
    // Absorbed data selection
    input  logic [63:0]  pconst_i,
    input  logic [1:0]   x_sel_i,
    input  logic [2:0]   x_idx_i,
    // Key registers
    input  logic         k_ka_i,
    input  logic         k_ks_i,
    input  logic         k_w_i,
    input  logic         ka_in_i,
    input  logic         ks_in_i,
    input  logic         w_in_i,
    input  logic         rk_load_i,
    input  logic         w_clr0_i,
    input  logic         w_clr1_i,
    input  logic         wipe0_i,
    input  logic         wipe1_i,
    // PCR and output registers
    input  logic         pcr_rot_i,
    input  logic         pcr_in_i,
    input  logic         o_load_i,
    input  logic         o_clr_i,
    input  logic [2:0]   o_sel_i,
    input  logic [63:0]  info0_i,
    input  logic [63:0]  info1_i,
    // Data
    input  logic [511:0] payload_i,
    input  logic [127:0] raw_i,
    input  logic [159:0] z_i,
    output logic [63:0]  lane_o
`ifdef QED_FORMAL
    ,
    output logic [319:0]  dbg_s0,
    output logic [319:0]  dbg_s1,
    output logic [319:0]  dbg_t0,
    output logic [319:0]  dbg_t1,
    output logic [1791:0] dbg_k
`endif
);

  logic [255:0] ka0;
  logic [255:0] ka1;
  logic [255:0] ks0;
  logic [255:0] ks1;
  logic [255:0] w0;
  logic [255:0] w1;
  logic [255:0] pcr;
  logic [63:0]  o0;
  logic [63:0]  o1;

  logic [255:0] ka0_next;
  logic [255:0] ka1_next;
  logic [255:0] ks0_next;
  logic [255:0] ks1_next;
  logic [255:0] w0_next;
  logic [255:0] w1_next;
  logic [255:0] pcr_next;
  logic [63:0]  o0_next;
  logic [63:0]  o1_next;

  prim_reg #(.W(256), .INV(INV)) u_sec_ka0 (.clk(clk), .rst_n(rst_n), .d(ka0_next), .q(ka0));
  prim_reg #(.W(256), .INV(INV)) u_sec_ka1 (.clk(clk), .rst_n(rst_n), .d(ka1_next), .q(ka1));
  prim_reg #(.W(256), .INV(INV)) u_sec_ks0 (.clk(clk), .rst_n(rst_n), .d(ks0_next), .q(ks0));
  prim_reg #(.W(256), .INV(INV)) u_sec_ks1 (.clk(clk), .rst_n(rst_n), .d(ks1_next), .q(ks1));
  prim_reg #(.W(256), .INV(INV)) u_sec_w0 (.clk(clk), .rst_n(rst_n), .d(w0_next), .q(w0));
  prim_reg #(.W(256), .INV(INV)) u_sec_w1 (.clk(clk), .rst_n(rst_n), .d(w1_next), .q(w1));
  prim_reg #(.W(256), .INV(INV)) u_sec_pcr (.clk(clk), .rst_n(rst_n), .d(pcr_next), .q(pcr));
  prim_reg #(.W(64), .INV(INV)) u_sec_o0 (.clk(clk), .rst_n(rst_n), .d(o0_next), .q(o0));
  prim_reg #(.W(64), .INV(INV)) u_sec_o1 (.clk(clk), .rst_n(rst_n), .d(o1_next), .q(o1));

  // Permutation output word, one share each.
  logic [63:0] f0;
  logic [63:0] f1;

  // ------------------------------------------------------ public message lane

  logic [63:0] rx_lane;
  logic [63:0] x_word;

  // Lanes 6 and 7 are never selected by a command, so they read as zero.
  always_comb begin
    case (x_idx_i)
      3'd0:    rx_lane = payload_i[0+:64];
      3'd1:    rx_lane = payload_i[64+:64];
      3'd2:    rx_lane = payload_i[128+:64];
      3'd3:    rx_lane = payload_i[192+:64];
      3'd4:    rx_lane = payload_i[256+:64];
      3'd5:    rx_lane = payload_i[320+:64];
      default: rx_lane = 64'd0;
    endcase
  end

  always_comb begin
    case (x_sel_i)
      qed_pkg::X_RX:    x_word = rx_lane;
      qed_pkg::X_PCR:   x_word = pcr[63:0];
      qed_pkg::X_INFO0: x_word = info0_i;
      default:          x_word = 64'd0;
    endcase
  end

  // ------------------------------------------------------------- share 0 only

  logic [63:0] key_lane0;
  logic [63:0] absorb0;

  assign key_lane0 = ({64{k_ka_i}} & ka0[63:0]) ^
                     ({64{k_ks_i}} & ks0[63:0]) ^
                     ({64{k_w_i}} & w0[63:0]);

  // Public inputs are added to share 0 alone.
  assign absorb0 = pconst_i ^ x_word ^ key_lane0;

  always_comb begin
    ka0_next = ka0;
    if (wipe0_i) begin
      ka0_next = '0;
    end else if (k_ka_i) begin
      ka0_next = {ka0[63:0], ka0[255:64]};
    end else if (ka_in_i) begin
      ka0_next = {f0, ka0[255:64]};
    end

    ks0_next = ks0;
    if (wipe0_i) begin
      ks0_next = '0;
    end else if (k_ks_i) begin
      ks0_next = {ks0[63:0], ks0[255:64]};
    end else if (ks_in_i) begin
      ks0_next = {f0, ks0[255:64]};
    end

    w0_next = w0;
    if (w_clr0_i) begin
      w0_next = '0;
    end else if (k_w_i) begin
      w0_next = {w0[63:0], w0[255:64]};
    end else if (w_in_i) begin
      w0_next = {f0, w0[255:64]};
    end else if (rk_load_i) begin
      w0_next = payload_i[255:0];
    end
  end

  // Public results also travel in o0, with o1 zero.
  always_comb begin
    o0_next = o0;
    if (o_clr_i) begin
      o0_next = '0;
    end else if (o_load_i) begin
      case (o_sel_i)
        qed_pkg::O_F:     o0_next = f0;
        qed_pkg::O_PCR:   o0_next = pcr[63:0];
        qed_pkg::O_INFO0: o0_next = info0_i;
        qed_pkg::O_INFO1: o0_next = info1_i;
        qed_pkg::O_RAW0:  o0_next = raw_i[63:0];
        qed_pkg::O_RAW1:  o0_next = raw_i[127:64];
        default:          o0_next = '0;
      endcase
    end
  end

  // ------------------------------------------------------------- share 1 only

  logic [63:0]  key_lane1;
  logic [255:0] root_share1;  // K1 with the wire byte rotation undone

  assign key_lane1 = ({64{k_ka_i}} & ka1[63:0]) ^
                     ({64{k_ks_i}} & ks1[63:0]) ^
                     ({64{k_w_i}} & w1[63:0]);

  genvar lane;
  generate
    for (lane = 0; lane < 4; lane = lane + 1) begin : g_unrotate
      localparam int BASE = 256 + 64 * lane;
      assign root_share1[64*lane+:64] = {payload_i[BASE+:56], payload_i[BASE+56+:8]};
    end
  endgenerate

  always_comb begin
    ka1_next = ka1;
    if (wipe1_i) begin
      ka1_next = '0;
    end else if (k_ka_i) begin
      ka1_next = {ka1[63:0], ka1[255:64]};
    end else if (ka_in_i) begin
      ka1_next = {f1, ka1[255:64]};
    end

    ks1_next = ks1;
    if (wipe1_i) begin
      ks1_next = '0;
    end else if (k_ks_i) begin
      ks1_next = {ks1[63:0], ks1[255:64]};
    end else if (ks_in_i) begin
      ks1_next = {f1, ks1[255:64]};
    end

    w1_next = w1;
    if (w_clr1_i) begin
      w1_next = '0;
    end else if (k_w_i) begin
      w1_next = {w1[63:0], w1[255:64]};
    end else if (w_in_i) begin
      w1_next = {f1, w1[255:64]};
    end else if (rk_load_i) begin
      w1_next = root_share1;
    end
  end

  always_comb begin
    o1_next = o1;
    if (o_clr_i) begin
      o1_next = '0;
    end else if (o_load_i) begin
      o1_next = (o_sel_i == qed_pkg::O_F) ? f1 : 64'd0;
    end
  end

  // -------------------------------------------------------------- permutation

  ascon_dom #(.INV(INV)) u_ascon (
      .clk       (clk),
      .rst_n     (rst_n),
      .clr0_i    (aclr0_i),
      .clr1_i    (aclr1_i),
      .init_i    (init_i),
      .absorb_i  (absorb_i),
      .dom_en_i  (dom_en_i),
      .round_en_i(round_en_i),
      .rc_i      (rc_i),
      .d0_i      (absorb0),
      .d1_i      (key_lane1),
      .z_i       (z_i),
      .f0_o      (f0),
      .f1_o      (f1)
`ifdef QED_FORMAL
      ,
      .dbg_s0    (dbg_s0),
      .dbg_s1    (dbg_s1),
      .dbg_t0    (dbg_t0),
      .dbg_t1    (dbg_t1)
`endif
  );

  // ---------------------------------------------------- declassified, then PCR

  // The only place in a copy where the two shares meet.
  prim_xor #(.W(64)) u_sec_declass (.a(o0), .b(o1), .y(lane_o));

  always_comb begin
    pcr_next = pcr;
    if (wipe0_i) begin
      pcr_next = '0;
    end else if (pcr_rot_i) begin
      pcr_next = {pcr[63:0], pcr[255:64]};
    end else if (pcr_in_i) begin
      pcr_next = {lane_o, pcr[255:64]};
    end
  end

`ifdef QED_FORMAL
  assign dbg_k = {pcr, w1, w0, ks1, ks0, ka1, ka0};
`endif

endmodule
