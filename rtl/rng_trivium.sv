// SPDX-License-Identifier: Apache-2.0
//
// rng_trivium: mask bit generator, 160 bits per clock (spec 7.9).
// The standard Trivium step, unrolled 160 times. z_o[0] is the first bit.
//
// Seed words are XORed into the next state at [64*idx +: 64], so an injection can
// add entropy but never replace the state.
//
// Security rules
//   - z_o only feeds mask inputs. No response may depend on it.
//   - stuck_o catches a dead generator, including the all-zero reset state.
//
// Relied on by: T9. T3 holds for any value of z_o, so correctness of results does
// not depend on this block; masking does.
module rng_trivium (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         inj_i,
    input  logic [2:0]   inj_idx_i,
    input  logic [63:0]  inj_word_i,
    output logic [159:0] z_o,
    output logic         stuck_o
);

  localparam int STEPS = 160;

  logic [287:0] s;       // s[k-1] is Trivium state bit s_k
  logic [287:0] s_step;  // state after 160 steps
  logic [287:0] inject;
  logic [159:0] z;

  logic   t1;
  logic   t2;
  logic   t3;
  integer i;

  always_comb begin
    s_step = s;
    z      = '0;
    t1     = 1'b0;
    t2     = 1'b0;
    t3     = 1'b0;
    for (i = 0; i < STEPS; i = i + 1) begin
      t1 = s_step[65] ^ s_step[92];
      t2 = s_step[161] ^ s_step[176];
      t3 = s_step[242] ^ s_step[287];
      z[i] = t1 ^ t2 ^ t3;
      t1 = t1 ^ (s_step[90] & s_step[91]) ^ s_step[170];
      t2 = t2 ^ (s_step[174] & s_step[175]) ^ s_step[263];
      t3 = t3 ^ (s_step[285] & s_step[286]) ^ s_step[68];
      s_step = {s_step[286:177], t2, s_step[175:93], t1, s_step[91:0], t3};
    end
  end

  always_comb begin
    inject = '0;
    if (inj_i) begin
      case (inj_idx_i)
        3'd0:    inject[63:0]    = inj_word_i;
        3'd1:    inject[127:64]  = inj_word_i;
        3'd2:    inject[191:128] = inj_word_i;
        3'd3:    inject[255:192] = inj_word_i;
        3'd4:    inject[287:256] = inj_word_i[31:0];
        default: inject = '0;
      endcase
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s       <= '0;
      z_o     <= '0;
      stuck_o <= 1'b0;
    end else begin
      s       <= s_step ^ inject;
      z_o     <= z;
      stuck_o <= (z == z_o);
    end
  end

endmodule
