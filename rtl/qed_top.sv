// SPDX-License-Identifier: Apache-2.0
//
// qed_top: QED-1 chip top level (spec sections 5, 6 and 7.10). Wiring only.
//
//   pins -> spi_frame -> [no delay ] -> qed_copy A (INV=0) -+
//              |      -> [3 cycles ] -> qed_copy B (INV=1) -+-> qed_merge -> spi_frame
//              +salt-> rng_top (masks, ready, fail)
//
// Security rules
//   - Each copy and the shared logic have their own reset synchroniser.
//   - go, rng_ok, rng_fail and the masks reach copy B 3 cycles late. The request is
//     static while busy and goes to both directly. The alarm is not delayed.
//   - Only the salt field may be connected to the RNG.
//
// The short net names below are part of the contract with the netlist audits and
// the testbenches, which look them up by name. Do not rename them.
//
// Relied on by: T1, T4, T6, T9 (checked on this level after flattening).
module qed_top #(
    parameter int SAMPLE_DIV = 64  // clocks per raw random bit; simulations use 2
) (
    input  logic clk,
    input  logic rst_n,
    input  logic spi_sck_i,
    input  logic spi_csn_i,
    input  logic spi_mosi_i,
    output logic spi_miso_o,
    output logic spi_miso_oe_o,
    output logic rdy_o,
    output logic rsp_o,
    output logic alert_p_o,
    output logic alert_n_o
);

  localparam int COPY_SKEW = 3;  // must equal the strobe delay in qed_merge

  // Resets: shared logic, copy A, copy B.
  logic rs;
  logic ra;
  logic rb;

  // Request, static while busy, to both copies.
  logic         go;
  logic         busy;
  logic [15:0]  op;    // opcode
  logic         fok;   // frame length and CRC good
  logic [127:0] salt;
  logic [511:0] pl;    // payload

  // Random number generator.
  logic         rok;   // ready
  logic         rf;    // failed
  logic [159:0] z;     // mask bits
  logic [127:0] raw;   // raw entropy bits

  // The same, delayed for copy B.
  logic         go_b;
  logic         rok_b;
  logic         rf_b;
  logic [159:0] z_b;

  // Copy A outputs.
  logic        as;     // release strobe
  logic [2:0]  ai;     // lane number
  logic [63:0] al;     // declassified lane
  logic [15:0] ast;    // status
  logic        ad;     // dead
  logic        ac;     // clear the payload register

  // Copy B outputs.
  logic        bs;
  logic [2:0]  bi;
  logic [63:0] bl;
  logic [15:0] bst;
  logic        bd;
  logic        bc;

  // Merger outputs.
  logic        we;     // write one released lane
  logic [2:0]  ti;
  logic [63:0] tl;
  logic [15:0] ts;
  logic        al_a;   // alarm to copy A
  logic        al_b;   // alarm to copy B
  logic        al_s;   // alarm to the shared logic

  prim_rst_sync u_rs (.clk(clk), .rst_n_i(rst_n), .rst_n_o(rs));
  prim_rst_sync u_ra (.clk(clk), .rst_n_i(rst_n), .rst_n_o(ra));
  prim_rst_sync u_rb (.clk(clk), .rst_n_i(rst_n), .rst_n_o(rb));

  spi_frame u_spi (
      .clk        (clk),
      .rst_n      (rs),
      .sck_i      (spi_sck_i),
      .csn_i      (spi_csn_i),
      .mosi_i     (spi_mosi_i),
      .miso_o     (spi_miso_o),
      .miso_oe_o  (spi_miso_oe_o),
      .rdy_o      (rdy_o),
      .rsp_o      (rsp_o),
      .go_o       (go),
      .busy_o     (busy),
      .opcode_o   (op),
      .frame_ok_o (fok),
      .salt_o     (salt),
      .payload_o  (pl),
      .rx_clr_i   (ac | bc),
      .tx_we_i    (we),
      .tx_idx_i   (ti),
      .tx_lane_i  (tl),
      .tx_status_i(ts),
      .alarm_i    (al_s)
  );

  rng_top #(.SAMPLE_DIV(SAMPLE_DIV)) u_rng (
      .clk   (clk),
      .rst_n (rs),
      .go_i  (go),
      .busy_i(busy),
      .salt_i(salt),
      .z_o   (z),
      .ok_o  (rok),
      .fail_o(rf),
      .raw_o (raw)
  );

  prim_dly #(.W(163), .N(COPY_SKEW)) u_dly (
      .clk  (clk),
      .rst_n(rs),
      .d    ({go, rok, rf, z}),
      .q    ({go_b, rok_b, rf_b, z_b})
  );

  qed_copy #(.INV(0)) u_a (
      .clk       (clk),
      .rst_n     (ra),
      .go_i      (go),
      .opcode_i  (op),
      .frame_ok_i(fok),
      .rng_ok_i  (rok),
      .rng_fail_i(rf),
      .alarm_i   (al_a),
      .payload_i (pl),
      .raw_i     (raw),
      .z_i       (z),
      .rel_stb_o (as),
      .rel_idx_o (ai),
      .lane_o    (al),
      .status_o  (ast),
      .dead_o    (ad),
      .rx_clr_o  (ac)
  );

  qed_copy #(.INV(1)) u_b (
      .clk       (clk),
      .rst_n     (rb),
      .go_i      (go_b),
      .opcode_i  (op),
      .frame_ok_i(fok),
      .rng_ok_i  (rok_b),
      .rng_fail_i(rf_b),
      .alarm_i   (al_b),
      .payload_i (pl),
      .raw_i     (raw),
      .z_i       (z_b),
      .rel_stb_o (bs),
      .rel_idx_o (bi),
      .lane_o    (bl),
      .status_o  (bst),
      .dead_o    (bd),
      .rx_clr_o  (bc)
  );

  qed_merge u_m (
      .clk       (clk),
      .rst_n     (rs),
      .a_stb_i   (as),
      .a_idx_i   (ai),
      .a_lane_i  (al),
      .a_status_i(ast),
      .a_dead_i  (ad),
      .b_stb_i   (bs),
      .b_idx_i   (bi),
      .b_lane_i  (bl),
      .b_status_i(bst),
      .b_dead_i  (bd),
      .we_o      (we),
      .idx_o     (ti),
      .lane_o    (tl),
      .status_o  (ts),
      .alarm_a_o (al_a),
      .alarm_b_o (al_b),
      .alarm_s_o (al_s),
      .alert_p_o (alert_p_o),
      .alert_n_o (alert_n_o)
  );

endmodule
