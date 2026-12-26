// SPDX-License-Identifier: Apache-2.0
// FILES: rtl/qed_pkg.sv rtl/prims.sv rtl/qed_ctl.sv
// SIM: verilator
// TIMEOUT: 600
// Reach both 16-bit boundaries by commands alone, without forcing registers.
module tb_ctl_limits;
  logic clk = 0, rst_n = 0, go = 0;
  logic [15:0] op;
  logic [63:0] info [0:1];
  logic [15:0] status [0:1];
  logic busy [0:1];
  int commands = 0;
  always #1 clk = !clk;
  for (genvar i = 0; i < 2; i++) begin : copies
    /* verilator lint_off PINMISSING */
    qed_ctl #(.INV(i == 1)) dut(
        .clk, .rst_n, .go_i(go), .opcode_i(op), .frame_ok_i(1'b1),
        .rng_ok_i(1'b1), .rng_fail_i(1'b0), .alarm_i(1'b0),
        .status_o(status[i]), .info0_o(info[i]));
    /* verilator lint_on PINMISSING */
    assign busy[i] = dut.busy;
  end

  task automatic send(input logic [15:0] code, result, epoch, attests, derives);
    logic [63:0] want;
    want = {derives, attests, epoch, qed_pkg::LC_OPER};
    commands++;
    op = code;
    go = 1;
    @(negedge clk);
    go = 0;
    for (int i = 0; i < 2; i++)
      if (!busy[i] || status[i] !== result || info[i] !== want)
        $fatal(1, "TEST FAILED command %0d copy %0d acceptance", commands, i);
    repeat (1499) @(negedge clk);
    if (!busy[0] || !busy[1]) $fatal(1, "TEST FAILED short schedule");
    @(negedge clk);
    for (int i = 0; i < 2; i++)
      if (busy[i] || status[i] !== result || info[i] !== want)
        $fatal(1, "TEST FAILED command %0d copy %0d completion", commands, i);
  endtask

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1;
    send(qed_pkg::OP_PROV, qed_pkg::ST_OK, 0, 0, 0);
    for (int i = 1; i <= 4096; i++)
      send(qed_pkg::OP_DERIVE, qed_pkg::ST_OK, 0, 0, i[15:0]);
    send(qed_pkg::OP_DERIVE, qed_pkg::ST_REFUSED, 0, 0, 4096);
    send(qed_pkg::OP_ATTEST, qed_pkg::ST_OK, 0, 1, 4096);
    for (int i = 1; i <= 65535; i++)
      send(qed_pkg::OP_RATCHET, qed_pkg::ST_OK, i[15:0], 0, 4096);
    send(qed_pkg::OP_ATTEST, qed_pkg::ST_OK, 65535, 1, 4096);
    send(qed_pkg::OP_RATCHET, qed_pkg::ST_REFUSED, 65535, 1, 4096);
    send(qed_pkg::OP_DERIVE, qed_pkg::ST_REFUSED, 65535, 1, 4096);
    $display("TEST PASSED %0d commands on both controllers", commands);
    $finish;
  end
endmodule
