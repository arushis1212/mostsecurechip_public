// SPDX-License-Identifier: Apache-2.0
//
// rng_src: raw random bit source, one bit per sample_i, valid one cycle later
// (spec 7.9).
//
//   default   31-bit LFSR. A MODEL for simulation and formal. It has no entropy.
//   QED_RO    XOR of eight synchronised ring oscillators of different length.
//
// Security rules
//   - Never tape out without QED_RO: the LFSR view would make every mask bit
//     predictable.
//   - The rings' entropy cannot be shown without silicon. Nothing here claims it.
//
// Relied on by: no theorem. All proofs replace raw_o by a free input.
module rng_src (
    input  logic clk,
    input  logic rst_n,
    input  logic sample_i,
    output logic raw_o,
    output logic raw_vld_o
);

  logic noise;

`ifdef QED_RO

  localparam int RINGS = 8;

  // Ring lengths, 8 bits each, ring 0 in the low byte. They all differ, so the
  // rings are not built to run at one common frequency.
  localparam logic [8*RINGS-1:0] RING_STAGES = {
      8'd37, 8'd31, 8'd29, 8'd23, 8'd19, 8'd17, 8'd13, 8'd11
  };

  logic [RINGS-1:0] ring;
  logic [RINGS-1:0] ring_sync;

  genvar i;
  generate
    for (i = 0; i < RINGS; i = i + 1) begin : g_ring
      localparam int STAGES = int'(RING_STAGES[8*i+:8]);
      prim_ro #(.N(STAGES)) u_ro (.en(rst_n), .y(ring[i]));
      prim_sync2 #(.RST(0)) u_sync (.clk(clk), .rst_n(rst_n), .d(ring[i]), .q(ring_sync[i]));
    end
  endgenerate

  assign noise = ^ring_sync;

`else

  localparam logic [30:0] MODEL_SEED = 31'h5EED;

  logic [30:0] l;  // x^31 + x^28 + 1

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      l <= MODEL_SEED;
    end else begin
      l <= {l[29:0], l[30] ^ l[27]};
    end
  end

  assign noise = l[0] ^ l[7];

`endif

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      raw_o     <= 1'b0;
      raw_vld_o <= 1'b0;
    end else begin
      raw_vld_o <= sample_i;
      if (sample_i) begin
        raw_o <= noise;
      end
    end
  end

endmodule
