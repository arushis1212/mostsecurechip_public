// SPDX-License-Identifier: Apache-2.0
//
// ascon_lin: linear part of one Ascon round for ONE share (spec 7.2).
//
// Input t is the AND-layer result, packed {x4,x3,x2,x1,x0}. The output is the next
// state in "y-form": it already contains the input affine layer and the round
// constant of the NEXT round. The masked AND gates can therefore read their
// operands straight from flops, so no glitch from this layer reaches them.
//
// D0=1 is used for share 0 and adds the constants (word 2 inversion and rc).
// D0=0 is used for share 1 and is purely linear.
//
// Security rules
//   - Purely combinational and single-share. Never feed it both shares.
//   - Do not move the state register relative to this layer.
//
// Relied on by: T3 (function), T5 side conditions S4 and S5 (matrix rank).
(* keep_hierarchy *)
module ascon_lin #(
    parameter bit D0 = 1
) (
    input  logic [319:0] t,
    input  logic [7:0]   rc,
    output logic [319:0] y
);

  function automatic logic [63:0] ror(input logic [63:0] x, input integer amount);
    ror = (x >> amount) | (x << (64 - amount));
  endfunction

  logic [63:0] t0;
  logic [63:0] t1;
  logic [63:0] t2;
  logic [63:0] t3;
  logic [63:0] t4;

  // Output affine layer of the S-box.
  logic [63:0] a0;
  logic [63:0] a1;
  logic [63:0] a2;
  logic [63:0] a3;
  logic [63:0] a4;

  // Linear diffusion; b2 also takes the round constant of the next round.
  logic [63:0] b0;
  logic [63:0] b1;
  logic [63:0] b2;
  logic [63:0] b3;
  logic [63:0] b4;

  logic [63:0] rc_word;

  assign t0 = t[0+:64];
  assign t1 = t[64+:64];
  assign t2 = t[128+:64];
  assign t3 = t[192+:64];
  assign t4 = t[256+:64];

  assign a0 = t0 ^ t4;
  assign a1 = t1 ^ t0;
  assign a2 = t2 ^ {64{D0}};
  assign a3 = t3 ^ t2;
  assign a4 = t4;

  // Constants may enter one share only, otherwise they would cancel.
  assign rc_word = {56'd0, rc & {8{D0}}};

  assign b0 = a0 ^ ror(a0, 19) ^ ror(a0, 28);
  assign b1 = a1 ^ ror(a1, 61) ^ ror(a1, 39);
  assign b2 = a2 ^ ror(a2, 1) ^ ror(a2, 6) ^ rc_word;
  assign b3 = a3 ^ ror(a3, 10) ^ ror(a3, 17);
  assign b4 = a4 ^ ror(a4, 7) ^ ror(a4, 41);

  // Input affine layer of the next round.
  assign y = {b4 ^ b3, b3, b2 ^ b1, b1, b0 ^ b4};

endmodule
