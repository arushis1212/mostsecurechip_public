// SPDX-License-Identifier: Apache-2.0
//
// prim_ro: ring oscillator built from hand-placed sky130 cells (spec 7.9).
// One NAND (the enable) and N-1 inverters in a loop, so N must be odd.
//
// Only compiled when QED_RO is defined. Simulation and formal never see it: they
// use the pseudo-random model in rng_src instead.
//
// Security rules
//   - The cells are instantiated directly and marked keep, because synthesis
//     would reduce an inverter chain to a wire.
//   - The loop must be excluded from timing analysis and marked don't-touch in
//     the physical flow.
//   - No entropy claim follows from this file. It needs silicon measurements.
//
// Relied on by: no theorem. Every proof treats the raw bit as a free input.
`ifdef QED_RO
(* keep_hierarchy *)
module prim_ro #(
    parameter int N = 11
) (
    input  logic en,
    output logic y
);
  // node[0] is the NAND output and node[N-1] closes the loop. The loop is the
  // whole point, so the combinational-loop warning does not apply.
  /* verilator lint_off UNOPTFLAT */
  (* keep *) wire [N-1:0] node;
  /* verilator lint_on UNOPTFLAT */

  (* keep *) sky130_fd_sc_hd__nand2_1 u_nand (
      .A(en),
      .B(node[N-1]),
      .Y(node[0])
  );

  genvar stage;
  generate
    for (stage = 1; stage < N; stage = stage + 1) begin : g_inv
      (* keep *) sky130_fd_sc_hd__inv_2 u_inv (
          .A(node[stage-1]),
          .Y(node[stage])
      );
    end
  endgenerate

  assign y = node[N-1];
endmodule
`endif
