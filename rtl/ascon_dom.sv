// SPDX-License-Identifier: Apache-2.0
//
// ascon_dom: two-share masked Ascon permutation, 2 cycles per round (spec 7.3).
//
//   cycle 1 (dom_en_i)    320 prim_dom_and gadgets capture their partial products
//   cycle 2 (round_en_i)  both state shares take the linear layer output
//
// The state is kept in y-form (see ascon_lin), so gadget inputs come from flops.
//
// Security rules
//   - Share 0 and share 1 logic live in separate always_comb blocks. The only
//     cells that see both shares are the prim_dom_and gadgets.
//   - Every capture uses 320 mask bits that no earlier capture used: the buffer
//     takes 160 bits per clock, zlo on capture cycles and zhi on the others.
//   - Share 1 is cleared one cycle after share 0, so a wipe never moves both
//     shares of a bit in the same clock edge.
//
// Relied on by: T3 (round function), T5 (S1-S3, S5), T8 (clear timing).
module ascon_dom #(
    parameter bit INV = 0
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         clr0_i,
    input  logic         clr1_i,
    input  logic         init_i,
    input  logic         absorb_i,
    input  logic         dom_en_i,
    input  logic         round_en_i,
    input  logic [7:0]   rc_i,
    input  logic [63:0]  d0_i,
    input  logic [63:0]  d1_i,
    input  logic [159:0] z_i,
    output logic [63:0]  f0_o,
    output logic [63:0]  f1_o
`ifdef QED_FORMAL
    ,
    output logic [319:0] dbg_s0,
    output logic [319:0] dbg_s1,
    output logic [319:0] dbg_t0,
    output logic [319:0] dbg_t1
`endif
);

  // State shares in y-form.
  logic [319:0] s0;
  logic [319:0] s1;
  logic [319:0] s0_next;
  logic [319:0] s1_next;

  // State after the masked AND layer, and after the linear layer.
  logic [319:0] t0;
  logic [319:0] t1;
  logic [319:0] lin0;
  logic [319:0] lin1;

  // Mask buffer. Names are read by the netlist audit.
  logic [159:0] zlo;
  logic [159:0] zhi;
  logic [319:0] zbuf;

  prim_reg #(.W(320), .INV(INV)) u_sec_s0 (.clk(clk), .rst_n(rst_n), .d(s0_next), .q(s0));
  prim_reg #(.W(320), .INV(INV)) u_sec_s1 (.clk(clk), .rst_n(rst_n), .d(s1_next), .q(s1));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      zlo <= '0;
      zhi <= '0;
    end else if (dom_en_i) begin
      zlo <= z_i;
    end else begin
      zhi <= z_i;
    end
  end

  assign zbuf = {zhi, zlo};

  // Nonlinear layer: t[X] = s[X] ^ (~s[A] & s[B]) with A, B in the next two words.
  // Inverting share 0 of operand A alone inverts the unmasked operand.
  genvar i;
  genvar j;
  generate
    for (i = 0; i < 5; i = i + 1) begin : g_w
      for (j = 0; j < 64; j = j + 1) begin : g_b
        localparam int X = 64 * i + j;
        localparam int A = 64 * ((i + 1) % 5) + j;
        localparam int B = 64 * ((i + 2) % 5) + j;

        logic q0;
        logic q1;

        prim_dom_and u_sec_and (
            .clk  (clk),
            .rst_n(rst_n),
            .en   (dom_en_i),
            .a0   (~s0[A]),
            .a1   (s1[A]),
            .b0   (s0[B]),
            .b1   (s1[B]),
            .z    (zbuf[X]),
            .q0   (q0),
            .q1   (q1)
        );

        assign t0[X] = s0[X] ^ q0;
        assign t1[X] = s1[X] ^ q1;
      end
    end
  endgenerate

  ascon_lin #(.D0(1)) u_sec_l0 (.t(t0), .rc(rc_i), .y(lin0));
  ascon_lin #(.D0(0)) u_sec_l1 (.t(t1), .rc(8'd0), .y(lin1));

  // Share 0 also takes every public constant.
  always_comb begin
    s0_next = s0;
    if (clr0_i) begin
      s0_next = '0;
    end else if (init_i) begin
      s0_next = {64'd0, 64'd0, 56'd0, rc_i, 64'd0, qed_pkg::ASCON_IV};
    end else if (absorb_i) begin
      s0_next = s0 ^ {64'd0, 64'd0, 56'd0, rc_i, 64'd0, d0_i};
    end else if (round_en_i) begin
      s0_next = lin0;
    end
  end

  always_comb begin
    s1_next = s1;
    if (clr1_i) begin
      s1_next = '0;
    end else if (init_i) begin
      s1_next = '0;
    end else if (absorb_i) begin
      s1_next = s1 ^ {256'd0, d1_i};
    end else if (round_en_i) begin
      s1_next = lin1;
    end
  end

  // Output word x0, recovered from y-form separately in each share.
  assign f0_o = s0[63:0] ^ s0[319:256] ^ s0[255:192];
  assign f1_o = s1[63:0] ^ s1[319:256] ^ s1[255:192];

`ifdef QED_FORMAL
  assign dbg_s0 = s0;
  assign dbg_s1 = s1;
  assign dbg_t0 = t0;
  assign dbg_t1 = t1;
`endif

endmodule
