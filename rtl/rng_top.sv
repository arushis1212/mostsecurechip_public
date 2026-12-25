// SPDX-License-Identifier: Apache-2.0
//
// rng_top: sample divider and wiring of the mask generator (spec 7.9).
//
//   rng_src -> rng_health -> rng_cond -> rng_trivium -> z_o
//
// Security rules
//   - No payload or key port. Only the salt field of a request enters here.
//   - fail_o is sticky and forces both copies dead. ok_o is low whenever fail_o is
//     high.
//   - raw_o freezes while a command runs, so both copies read the same value at
//     different times.
//
// Relied on by: T9, T10.
module rng_top #(
    parameter int SAMPLE_DIV = 64  // clocks per raw bit
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         go_i,
    input  logic         busy_i,
    input  logic [127:0] salt_i,
    output logic [159:0] z_o,
    output logic         ok_o,
    output logic         fail_o,
    output logic [127:0] raw_o
);

  localparam int                  DIV_BITS = $clog2(SAMPLE_DIV + 1);
  localparam logic [DIV_BITS-1:0] DIV_LAST = DIV_BITS'(SAMPLE_DIV - 1);

  logic [DIV_BITS-1:0] d;  // sample divider
  logic                sample;

  logic        raw;
  logic        raw_valid;
  logic        started;
  logic        health_fail;
  logic        inj;
  logic [2:0]  inj_idx;
  logic [63:0] inj_word;
  logic        cond_ok;
  logic        stuck;
  logic        fail_next;

  assign sample    = (d == DIV_LAST);
  // Before ok the generator is still all zero, which would count as stuck.
  assign fail_next = fail_o || health_fail || (cond_ok && stuck);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      d      <= '0;
      ok_o   <= 1'b0;
      fail_o <= 1'b0;
      raw_o  <= '0;
    end else begin
      d      <= sample ? '0 : d + 1'b1;
      ok_o   <= cond_ok && !fail_next;
      fail_o <= fail_next;
      if (raw_valid && !busy_i) begin
        raw_o <= {raw_o[126:0], raw};
      end
    end
  end

  rng_src u_src (
      .clk      (clk),
      .rst_n    (rst_n),
      .sample_i (sample),
      .raw_o    (raw),
      .raw_vld_o(raw_valid)
  );

  rng_health u_h (
      .clk      (clk),
      .rst_n    (rst_n),
      .raw_i    (raw),
      .raw_vld_i(raw_valid),
      .started_o(started),
      .fail_o   (health_fail)
  );

  rng_cond u_c (
      .clk       (clk),
      .rst_n     (rst_n),
      .raw_i     (raw),
      .raw_vld_i (raw_valid),
      .started_i (started),
      .go_i      (go_i),
      .salt_i    (salt_i),
      .inj_o     (inj),
      .inj_idx_o (inj_idx),
      .inj_word_o(inj_word),
      .ok_o      (cond_ok)
  );

  rng_trivium u_t (
      .clk       (clk),
      .rst_n     (rst_n),
      .inj_i     (inj),
      .inj_idx_i (inj_idx),
      .inj_word_i(inj_word),
      .z_o       (z_o),
      .stuck_o   (stuck)
  );

endmodule
