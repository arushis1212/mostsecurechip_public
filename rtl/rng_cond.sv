// SPDX-License-Identifier: Apache-2.0
//
// rng_cond: conditions raw bits into mask-generator seed words (spec 7.9).
// An unmasked Ascon-p[12] sponge, rate 64 bits, one round per cycle.
//
//   startup   absorb 20 raw blocks, squeeze, then raise ok_o
//   go_i      absorb the two salt lanes, squeeze
//   idle      keep absorbing full raw blocks
//
// "Squeeze" outputs x0 as inj_word_o five times (idx 0..4), with one permutation
// after each word. The words are XORed into the mask generator, never loaded.
//
// Security rules
//   - The salt comes from the host and only adds to the state, so a hostile salt
//     cannot remove entropy that is already there.
//   - ok_o needs 20 raw blocks and a full squeeze. No command can skip that.
//   - No key or payload input (theorem T9).
//
// Relied on by: T9, T10.
module rng_cond (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         raw_i,
    input  logic         raw_vld_i,
    input  logic         started_i,
    input  logic         go_i,
    input  logic [127:0] salt_i,
    output logic         inj_o,
    output logic [2:0]   inj_idx_o,
    output logic [63:0]  inj_word_o,
    output logic         ok_o
);

  localparam logic [63:0] SPONGE_IV      = 64'h31474E5231444551;  // "QED1RNG1"
  localparam logic [4:0]  STARTUP_BLOCKS = 5'd20;
  localparam logic [6:0]  BLOCK_BITS     = 7'd64;
  localparam logic [3:0]  LAST_ROUND     = 4'd11;

  // Program steps: 0 and 1 absorb the salt, 2..6 squeeze words 0..4.
  localparam logic [2:0] STEP_SALT0      = 3'd0;
  localparam logic [2:0] STEP_SALT1      = 3'd1;
  localparam logic [2:0] STEP_SQUEEZE    = 3'd2;
  localparam logic [2:0] STEP_LAST       = 3'd6;

  function automatic logic [63:0] ror(input logic [63:0] x, input integer amount);
    ror = (x >> amount) | (x << (64 - amount));
  endfunction

  // One plain Ascon round.
  function automatic logic [319:0] ascon_round(input logic [319:0] state_in,
                                               input logic [7:0] constant);
    logic [63:0] x0;
    logic [63:0] x1;
    logic [63:0] x2;
    logic [63:0] x3;
    logic [63:0] x4;
    logic [63:0] t0;
    logic [63:0] t1;
    logic [63:0] t2;
    logic [63:0] t3;
    logic [63:0] t4;
    begin
      {x4, x3, x2, x1, x0} = state_in;
      // Round constant and input affine layer.
      x2 = x2 ^ {56'd0, constant};
      x0 = x0 ^ x4;
      x4 = x4 ^ x3;
      x2 = x2 ^ x1;
      // Nonlinear layer.
      t0 = x0 ^ (~x1 & x2);
      t1 = x1 ^ (~x2 & x3);
      t2 = x2 ^ (~x3 & x4);
      t3 = x3 ^ (~x4 & x0);
      t4 = x4 ^ (~x0 & x1);
      // Output affine layer.
      t1 = t1 ^ t0;
      t0 = t0 ^ t4;
      t3 = t3 ^ t2;
      t2 = ~t2;
      // Linear diffusion.
      x0 = t0 ^ ror(t0, 19) ^ ror(t0, 28);
      x1 = t1 ^ ror(t1, 61) ^ ror(t1, 39);
      x2 = t2 ^ ror(t2, 1) ^ ror(t2, 6);
      x3 = t3 ^ ror(t3, 10) ^ ror(t3, 17);
      x4 = t4 ^ ror(t4, 7) ^ ror(t4, 41);
      ascon_round = {x4, x3, x2, x1, x0};
    end
  endfunction

  logic [319:0] s;     // sponge state {x4,x3,x2,x1,x0}
  logic [3:0]   r;     // round number
  logic [63:0]  sr;    // raw block being collected, first bit ends up on top
  logic [6:0]   nb;    // raw bits in sr
  logic [4:0]   blk;   // raw blocks absorbed, saturating at STARTUP_BLOCKS
  (* fsm_encoding = "none" *) logic [2:0] step;
  (* fsm_encoding = "none" *) logic       prog;  // the step program is running
  (* fsm_encoding = "none" *) logic       perm;  // a permutation is running

  logic        run_step;      // perform program step `step` now
  logic        absorb_raw;    // absorb the collected raw block now
  logic        last_startup;  // ... and it is the last startup block
  logic [7:0]  round_constant;
  logic [63:0] absorb_word;

  assign run_step       = !perm && prog;
  assign absorb_raw     = !perm && !prog && (nb == BLOCK_BITS);
  assign last_startup   = absorb_raw && (blk == STARTUP_BLOCKS - 5'd1);
  assign round_constant = 8'hF0 - 8'd15 * {4'd0, r};

  always_comb begin
    absorb_word = 64'd0;
    if (absorb_raw) begin
      absorb_word = sr;
    end else if (run_step && (step == STEP_SALT0)) begin
      absorb_word = salt_i[63:0];
    end else if (run_step && (step == STEP_SALT1)) begin
      absorb_word = salt_i[127:64];
    end
  end

  // Raw bits that arrive while a full block waits are dropped.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sr  <= '0;
      nb  <= 7'd0;
      blk <= 5'd0;
    end else if (absorb_raw) begin
      nb <= 7'd0;
      if (blk != STARTUP_BLOCKS) begin
        blk <= blk + 5'd1;
      end
    end else if (raw_vld_i && started_i && (nb != BLOCK_BITS)) begin
      sr <= {sr[62:0], raw_i};
      nb <= nb + 7'd1;
    end
  end

  // A permutation follows every program step and every absorbed block.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s    <= {256'd0, SPONGE_IV};
      r    <= 4'd0;
      perm <= 1'b0;
    end else if (perm) begin
      s <= ascon_round(s, round_constant);
      if (r == LAST_ROUND) begin
        r    <= 4'd0;
        perm <= 1'b0;
      end else begin
        r <= r + 4'd1;
      end
    end else if (run_step || absorb_raw) begin
      s    <= s ^ {256'd0, absorb_word};
      perm <= 1'b1;
    end
  end

  // go_i has priority: a new salt restarts the program from its first step, even
  // if startup is just about to launch the squeeze by itself.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      prog <= 1'b0;
      step <= STEP_SALT0;
      ok_o <= 1'b0;
    end else if (go_i) begin
      prog <= 1'b1;
      step <= STEP_SALT0;
    end else if (last_startup) begin
      prog <= 1'b1;
      step <= STEP_SQUEEZE;
    end else if (run_step) begin
      step <= step + 3'd1;
      if (step == STEP_LAST) begin
        prog <= 1'b0;
        if (blk == STARTUP_BLOCKS) begin
          ok_o <= 1'b1;
        end
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      inj_o      <= 1'b0;
      inj_idx_o  <= 3'd0;
      inj_word_o <= '0;
    end else begin
      inj_o <= run_step && (step >= STEP_SQUEEZE);
      if (run_step && (step >= STEP_SQUEEZE)) begin
        inj_idx_o  <= step - STEP_SQUEEZE;
        inj_word_o <= s[63:0];
      end
    end
  end

endmodule
