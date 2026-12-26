// SPDX-License-Identifier: Apache-2.0
// Physical flow test only. No key material, no entropy claim.
module ring_probe (
    input logic clk, rst_n, d,
    output logic ring_sample, q_a, q_b
);
  logic raw;
  prim_ro u_ring (.en(rst_n), .y(raw));
  prim_sync2 u_sample (.clk, .rst_n, .d(raw), .q(ring_sample));
  prim_reg u_a (.clk, .rst_n, .d, .q(q_a));
  prim_reg u_b (.clk, .rst_n, .d, .q(q_b));
endmodule
