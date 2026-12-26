// SPDX-License-Identifier: Apache-2.0
// Check local transition rules for all 16-bit counter values. Arbitrary
// starting values exercise the high boundaries without simulating 65k epochs.
module ctl_budget (
    input logic clk, rst_n, go_i, frame_ok_i, rng_ok_i, rng_fail_i, alarm_i,
    input logic [15:0] opcode_i
);
  logic busy, position_illegal;
  logic [63:0] info;
  logic [15:0] status, cmd;
  qed_ctl dut(.clk, .rst_n, .go_i, .opcode_i, .frame_ok_i, .rng_ok_i, .rng_fail_i,
              .alarm_i, .busy, .position_illegal, .cmd, .info0_o(info), .status_o(status));
  wire [15:0] epoch = info[31:16], attest = info[47:32], derive = info[63:48];
  wire oper = info[15:0] == qed_pkg::LC_OPER;
  wire request = rst_n && go_i && !busy && oper && !alarm_i && !rng_fail_i && !position_illegal;
  wire qualified = frame_ok_i && rng_ok_i;
  logic selected, permit;
  logic [15:0] next_epoch, next_attest, next_derive;
  always_comb begin
    selected = 1;
    permit = 0;
    next_epoch = epoch;
    next_attest = attest;
    next_derive = derive;
    case (opcode_i)
      qed_pkg::OP_ATTEST: begin
        permit = qualified && attest <= 255;
        if (permit) next_attest = attest + 1;
      end
      qed_pkg::OP_DERIVE: begin
        permit = qualified && derive <= 4095;
        if (permit) next_derive = derive + 1;
      end
      qed_pkg::OP_RATCHET: begin
        permit = qualified && epoch < 65535;
        if (permit) begin
          next_epoch = epoch + 1;
          next_attest = 0;
        end
      end
      default: selected = 0;
    endcase
  end
  logic pending = 0;
  logic [63:0] want_info;
  logic [15:0] want_status, want_cmd;
  always_ff @(posedge clk) begin
    pending <= request && selected;
    want_info <= {next_derive, next_attest, next_epoch, qed_pkg::LC_OPER};
    want_cmd <= permit ? opcode_i : 0;
    want_status <= !frame_ok_i ? qed_pkg::ST_BADFRAME :
                   permit ? qed_pkg::ST_OK : qed_pkg::ST_REFUSED;
  end
  always_comb begin
    if (rst_n && pending) begin
      assert(busy);
      assert(info == want_info);
      assert(cmd == want_cmd && status == want_status);
    end
    if (request && qualified) begin
      cover(opcode_i == qed_pkg::OP_ATTEST && attest == 255);
      cover(opcode_i == qed_pkg::OP_ATTEST && attest == 256);
      cover(opcode_i == qed_pkg::OP_DERIVE && derive == 4095);
      cover(opcode_i == qed_pkg::OP_DERIVE && derive == 4096);
      cover(opcode_i == qed_pkg::OP_RATCHET && epoch == 65534);
      cover(opcode_i == qed_pkg::OP_RATCHET && epoch == 65535);
    end
  end
endmodule
