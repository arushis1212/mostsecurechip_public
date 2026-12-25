// SPDX-License-Identifier: Apache-2.0
//
// rng_health: continuous health tests on the raw bits (spec 7.9), in the style of
// SP 800-90B. Cutoffs assume 0.3 bit of min-entropy per sample and a false alarm
// rate of 2^-40.
//
//   repetition test   fail at 135 equal bits in a row
//   proportion test   in each window of 1024, fail if either value occurs 915 times
//
// Security rules
//   - Always on. There is deliberately no enable and no threshold input.
//   - fail_o is sticky, and started_o is low whenever fail_o is high.
//
// Relied on by: T10 (through ok_o of rng_top).
module rng_health (
    input  logic clk,
    input  logic rst_n,
    input  logic raw_i,
    input  logic raw_vld_i,
    output logic started_o,
    output logic fail_o
);

  localparam logic [7:0]  RUN_CUTOFF   = 8'd135;
  localparam logic [10:0] WINDOW       = 11'd1024;
  localparam logic [10:0] COUNT_CUTOFF = 11'd915;

  logic        any;    // at least one sample seen
  logic        last;   // previous sample
  logic [7:0]  rc;     // current run length, saturating
  logic        first;  // first sample of the window
  logic [10:0] w;      // samples taken in this window
  logic [10:0] same;   // of those, how many equal `first`

  // Values including the sample that is arriving now.
  logic [7:0]  run_now;
  logic [10:0] seen_now;
  logic [10:0] same_now;
  logic [10:0] other_now;
  logic        run_fails;
  logic        window_fails;
  logic        window_ends;
  logic        fail_next;

  assign run_now = !(any && (raw_i == last)) ? 8'd1 :
                   (rc == 8'd255) ? 8'd255 : rc + 8'd1;
  assign run_fails = (run_now >= RUN_CUTOFF);

  assign seen_now     = w + 11'd1;
  assign same_now     = same + {10'd0, raw_i == first};
  assign other_now    = seen_now - same_now;
  assign window_ends  = (seen_now == WINDOW);
  assign window_fails = (w != 11'd0) &&
                        ((same_now >= COUNT_CUTOFF) || (other_now >= COUNT_CUTOFF));

  assign fail_next = fail_o || (raw_vld_i && (run_fails || window_fails));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      any   <= 1'b0;
      last  <= 1'b0;
      rc    <= 8'd0;
      first <= 1'b0;
      w     <= 11'd0;
      same  <= 11'd0;
    end else if (raw_vld_i) begin
      any  <= 1'b1;
      last <= raw_i;
      rc   <= run_now;
      if (w == 11'd0) begin
        first <= raw_i;
        same  <= 11'd1;
        w     <= 11'd1;
      end else begin
        same <= same_now;
        w    <= window_ends ? 11'd0 : seen_now;
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      started_o <= 1'b0;
      fail_o    <= 1'b0;
    end else begin
      started_o <= (started_o || (raw_vld_i && window_ends)) && !fail_next;
      fail_o    <= fail_next;
    end
  end

endmodule
