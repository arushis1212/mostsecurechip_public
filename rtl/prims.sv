// SPDX-License-Identifier: Apache-2.0
//
// prims: the primitives every other block is built from (spec 7.1).
//
//   prim_reg       security register, optionally stored inverted
//   prim_dom_and   one first-order masked AND gate with output registers
//   prim_xor       XOR that synthesis may not merge with its surroundings
//   prim_dly       N-stage delay line
//   prim_sync2     two-flop synchroniser
//   prim_rst_sync  asynchronous assert, synchronous release
//
// Security rules
//   - keep_hierarchy stops the tools from merging duplicate registers or moving
//     logic across the gadget registers. Never remove it.
//   - The flop vector of prim_reg is named `r`. The netlist audits, the fault
//     campaign and the leakage scripts look registers up by that name.
//   - prim_dom_and is only secure if the two operands are independently shared
//     and `z` is a fresh uniform bit in every capture.
//
// Relied on by: T3 (function), T5 (gadget cones), T13 (register survival).

// One primitive library file on purpose, so the file name matches no module.
/* verilator lint_off DECLFILENAME */

// Stores d XOR INV, so copy B holds the complement of copy A. The visible value
// q does not depend on INV.
(* keep_hierarchy *)
module prim_reg #(
    parameter int             W   = 1,
    parameter bit             INV = 0,
    parameter logic [W-1:0]   RST = '0
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic [W-1:0] d,
    output logic [W-1:0] q
);
  logic [W-1:0] r;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      r <= RST ^ {W{INV}};
    end else begin
      r <= d ^ {W{INV}};
    end
  end

  assign q = r ^ {W{INV}};
endmodule


// Domain-oriented masked AND: q0^q1 = (a0^a1) & (b0^b1), one cycle after `en`.
// Every partial product is registered before anything is combined, which is what
// stops a glitch from joining both shares of one operand.
(* keep_hierarchy *)
module prim_dom_and (
    input  logic clk,
    input  logic rst_n,
    input  logic en,
    input  logic a0,
    input  logic a1,
    input  logic b0,
    input  logic b1,
    input  logic z,
    output logic q0,
    output logic q1
);
  logic i0;  // inner product of domain 0
  logic c0;  // cross product into domain 0, masked
  logic i1;  // inner product of domain 1
  logic c1;  // cross product into domain 1, masked

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      i0 <= 1'b0;
      c0 <= 1'b0;
      i1 <= 1'b0;
      c1 <= 1'b0;
    end else if (en) begin
      i0 <= a0 & b0;
      c0 <= (a0 & b1) ^ z;
      i1 <= a1 & b1;
      c1 <= (a1 & b0) ^ z;
    end
  end

  assign q0 = i0 ^ c0;
  assign q1 = i1 ^ c1;
endmodule


// Used where shares are recombined on purpose, so that the place stays findable
// in the netlist.
(* keep_hierarchy *)
module prim_xor #(
    parameter int W = 64
) (
    input  logic [W-1:0] a,
    input  logic [W-1:0] b,
    output logic [W-1:0] y
);
  assign y = a ^ b;
endmodule


// q is d delayed by N clocks.
module prim_dly #(
    parameter int W = 1,
    parameter int N = 3
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic [W-1:0] d,
    output logic [W-1:0] q
);
  logic [N*W-1:0] r;  // newest value in the low bits
  logic [N*W-1:0] r_next;

  assign r_next[W-1:0] = d;

  generate
    if (N > 1) begin : g_shift
      assign r_next[N*W-1:W] = r[(N-1)*W-1:0];
    end
  endgenerate

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      r <= '0;
    end else begin
      r <= r_next;
    end
  end

  assign q = r[N*W-1 -: W];
endmodule


module prim_sync2 #(
    parameter bit RST = 0
) (
    input  logic clk,
    input  logic rst_n,
    input  logic d,
    output logic q
);
  logic r0;  // may go metastable; nothing but q may read it

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      r0 <= RST;
      q  <= RST;
    end else begin
      r0 <= d;
      q  <= r0;
    end
  end
endmodule


// The internal reset comes from a flop, so a runt pulse on the pin still gives a
// full-cycle internal reset. keep_hierarchy keeps the three instances in qed_top
// apart: they have identical inputs, and a flattening flow would otherwise merge
// them into one reset that a single fault could hit for both copies.
(* keep_hierarchy *)
module prim_rst_sync (
    input  logic clk,
    input  logic rst_n_i,
    output logic rst_n_o
);
  // r[0] is data for r[1], and r[1] is the reset of other flops. That mix is what a
  // reset synchroniser is, so the warning about it does not apply.
  /* verilator lint_off SYNCASYNCNET */
  logic [1:0] r;
  /* verilator lint_on SYNCASYNCNET */

  always_ff @(posedge clk or negedge rst_n_i) begin
    if (!rst_n_i) begin
      r <= 2'b00;
    end else begin
      r <= {r[0], 1'b1};
    end
  end

  assign rst_n_o = r[1];
endmodule
/* verilator lint_on DECLFILENAME */
