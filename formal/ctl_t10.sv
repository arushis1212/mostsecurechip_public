// SPDX-License-Identifier: Apache-2.0
// T10. Check actual registered commands, including back-to-back go attempts.
// Both the pins and resets after the first cycle are unconstrained.
module ctl_t10 (
    input logic clk, rst_n, go_i, frame_ok_i, rng_ok_i, rng_fail_i, alarm_i,
    input logic [15:0] opcode_i
);
  logic busy, rok;
  logic [15:0] cmd, status;
  qed_ctl dut(
      .clk, .rst_n, .go_i, .opcode_i, .frame_ok_i, .rng_ok_i, .rng_fail_i,
      .alarm_i, .busy, .cmd, .rok, .status_o(status));

  // Save readiness only on idle acceptance. Later changes in readiness must
  // never turn a refused command into a keyed operation.
  logic accepted_ready;
  initial assume(!rst_n);
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) accepted_ready <= 0;
    else if (go_i && !busy) accepted_ready <= rng_ok_i;

  always_comb if (rst_n) begin
    assert(rok == accepted_ready);
    if (!busy) assert(cmd == 0);
    if (cmd != 0 && cmd != qed_pkg::OP_STATUS && cmd != qed_pkg::OP_KILL)
      assert(accepted_ready && busy);
    if (busy && status == qed_pkg::ST_OK && !accepted_ready)
      assert(cmd == qed_pkg::OP_STATUS || cmd == qed_pkg::OP_KILL);
    cover(cmd == qed_pkg::OP_PROV);
    cover(busy && status == qed_pkg::ST_REFUSED && !accepted_ready);
  end
endmodule
