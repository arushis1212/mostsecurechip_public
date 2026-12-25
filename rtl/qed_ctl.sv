// SPDX-License-Identifier: Apache-2.0
//
// qed_ctl: lifecycle, budgets and the fixed 1500-cycle command schedule (spec 7.4).
//
// A command is accepted only when idle. Everything that changes state (lifecycle,
// epoch, use counters) is committed in the acceptance cycle, before any key is
// touched. After that the position (c,p,s) walks through 3 calls x 20 steps x 25
// cycles, and every control output is a combinational decode of registers.
//
// Security rules
//   - No data input, ever. That is theorem T1: adding a payload, key or state bit
//     here would let secrets steer control flow.
//   - Timing never depends on the command, on its outcome or on being dead. The
//     position counter keeps running in all cases.
//   - Dead is the default: any lifecycle code other than EMPTY or OPER is dead.
//   - All registers are prim_reg, so copy B stores them inverted.
//
// Relied on by: T1, T7, T8, T10, T11, and T3 (which includes this block).
module qed_ctl #(
    parameter bit INV = 0
) (
    input  logic        clk,
    input  logic        rst_n,
    // Command and environment
    input  logic        go_i,
    input  logic [15:0] opcode_i,
    input  logic        frame_ok_i,
    input  logic        rng_ok_i,
    input  logic        rng_fail_i,
    input  logic        alarm_i,
    // Permutation control
    output logic        init_o,
    output logic        absorb_o,
    output logic        dom_en_o,
    output logic        round_en_o,
    output logic [7:0]  rc_o,
    output logic        aclr0_o,
    output logic        aclr1_o,
    // Absorbed data selection
    output logic [63:0] pconst_o,
    output logic [1:0]  x_sel_o,
    output logic [2:0]  x_idx_o,
    // Key registers: k_* reads (and rotates), *_in writes a result lane
    output logic        k_ka_o,
    output logic        k_ks_o,
    output logic        k_w_o,
    output logic        ka_in_o,
    output logic        ks_in_o,
    output logic        w_in_o,
    output logic        rk_load_o,
    output logic        w_clr0_o,
    output logic        w_clr1_o,
    output logic        wipe0_o,
    output logic        wipe1_o,
    // PCR and output registers
    output logic        pcr_rot_o,
    output logic        pcr_in_o,
    output logic        o_load_o,
    output logic        o_clr_o,
    output logic [2:0]  o_sel_o,
    output logic [63:0] info0_o,
    output logic [63:0] info1_o,
    // Release to the merger
    output logic        rel_stb_o,
    output logic [2:0]  rel_idx_o,
    output logic [15:0] status_o,
    output logic        dead_o,
    output logic        rx_clr_o
);

  localparam logic [1:0] LAST_C = 2'd2;
  localparam logic [4:0] LAST_P = 5'd19;
  localparam logic [4:0] LAST_S = 5'd24;

  localparam logic [15:0] CMD_NONE     = 16'h0000;
  localparam logic [15:0] ATTEST_LIMIT = 16'd256;   // per epoch
  localparam logic [15:0] DERIVE_LIMIT = 16'd4096;  // per provisioning
  localparam logic [15:0] LAST_EPOCH   = 16'hFFFF;

  // ---------------------------------------------------------------- registers

  logic [15:0] lc;    // lifecycle
  logic [15:0] ep;    // epoch, advanced by RATCHET
  logic [15:0] ac;    // ATTEST uses in this epoch
  logic [15:0] dc;    // DERIVE uses
  logic [15:0] cmd;   // accepted opcode, or CMD_NONE for a dummy run
  logic [15:0] st;    // status word of the current command
  logic        rok;   // RNG was ready at acceptance
  logic        dead_q;
  logic        busy;
  logic [1:0]  c;     // call 0..2
  logic [4:0]  p;     // permutation step 0..19
  logic [4:0]  s;     // cycle within the step 0..24

  logic [15:0] lc_next;
  logic [15:0] ep_next;
  logic [15:0] ac_next;
  logic [15:0] dc_next;
  logic [15:0] cmd_next;
  logic [15:0] st_next;
  logic        rok_next;
  logic        busy_next;
  logic [1:0]  c_next;
  logic [4:0]  p_next;
  logic [4:0]  s_next;

  prim_reg #(.W(16), .INV(INV), .RST(qed_pkg::LC_EMPTY)) u_sec_lc (
      .clk(clk), .rst_n(rst_n), .d(lc_next), .q(lc));
  prim_reg #(.W(16), .INV(INV)) u_sec_ep (.clk(clk), .rst_n(rst_n), .d(ep_next), .q(ep));
  prim_reg #(.W(16), .INV(INV)) u_sec_ac (.clk(clk), .rst_n(rst_n), .d(ac_next), .q(ac));
  prim_reg #(.W(16), .INV(INV)) u_sec_dc (.clk(clk), .rst_n(rst_n), .d(dc_next), .q(dc));
  prim_reg #(.W(16), .INV(INV)) u_sec_cmd (.clk(clk), .rst_n(rst_n), .d(cmd_next), .q(cmd));
  prim_reg #(.W(16), .INV(INV), .RST(qed_pkg::ST_DEAD)) u_sec_st (
      .clk(clk), .rst_n(rst_n), .d(st_next), .q(st));
  prim_reg #(.W(15), .INV(INV)) u_sec_cnt (
      .clk  (clk),
      .rst_n(rst_n),
      .d    ({rok_next, dead_o, busy_next, c_next, p_next, s_next}),
      .q    ({rok, dead_q, busy, c, p, s})
  );

  // --------------------------------------------------------------- acceptance

  logic is_empty;
  logic is_oper;
  logic accept;
  logic allow;

  assign is_empty = (lc == qed_pkg::LC_EMPTY);
  assign is_oper  = (lc == qed_pkg::LC_OPER);
  assign dead_o   = !(is_empty || is_oper);
  assign accept   = go_i && !busy;

  always_comb begin
    case (opcode_i)
      qed_pkg::OP_STATUS:  allow = 1'b1;
      qed_pkg::OP_KILL:    allow = 1'b1;
      qed_pkg::OP_PROV:    allow = is_empty && rng_ok_i;
      qed_pkg::OP_EXTEND:  allow = is_oper && rng_ok_i;
      qed_pkg::OP_ATTEST:  allow = is_oper && rng_ok_i && (ac < ATTEST_LIMIT);
      qed_pkg::OP_DERIVE:  allow = is_oper && rng_ok_i && (dc < DERIVE_LIMIT);
      qed_pkg::OP_RATCHET: allow = is_oper && rng_ok_i && (ep != LAST_EPOCH);
      default:             allow = 1'b0;
    endcase
    if (!frame_ok_i || dead_o) begin
      allow = 1'b0;
    end
  end

  // --------------------------------------------------------------- next state

  // A position outside the schedule can only come from a fault.
  logic position_illegal;
  assign position_illegal = (s > LAST_S) || (p > LAST_P) || (c > LAST_C);

  always_comb begin
    lc_next = lc;
    ep_next = ep;
    ac_next = ac;
    dc_next = dc;
    if (accept && allow) begin
      case (opcode_i)
        qed_pkg::OP_PROV:   lc_next = qed_pkg::LC_OPER;
        qed_pkg::OP_KILL:   lc_next = qed_pkg::LC_DEAD;
        qed_pkg::OP_ATTEST: ac_next = ac + 16'd1;
        qed_pkg::OP_DERIVE: dc_next = dc + 16'd1;
        qed_pkg::OP_RATCHET: begin
          ep_next = ep + 16'd1;
          ac_next = 16'd0;
        end
        default: ;
      endcase
    end
    // Overrides everything above, so no command can undo it.
    if (dead_o || alarm_i || rng_fail_i || position_illegal) begin
      lc_next = qed_pkg::LC_DEAD;
    end
  end

  // Position counter. Deliberately independent of dead_o and alarm_i.
  logic s_wraps;
  logic p_wraps;
  logic c_wraps;
  assign s_wraps = (s == LAST_S);
  assign p_wraps = s_wraps && (p == LAST_P);
  assign c_wraps = p_wraps && (c == LAST_C);

  always_comb begin
    busy_next = busy;
    rok_next  = rok;
    c_next    = c;
    p_next    = p;
    s_next    = s;
    if (accept) begin
      busy_next = 1'b1;
      rok_next  = rng_ok_i;
      c_next    = 2'd0;
      p_next    = 5'd0;
      s_next    = 5'd0;
    end else if (busy) begin
      s_next = s_wraps ? 5'd0 : s + 5'd1;
      if (s_wraps) begin
        p_next = p_wraps ? 5'd0 : p + 5'd1;
      end
      if (p_wraps) begin
        c_next = c_wraps ? 2'd0 : c + 2'd1;
      end
      if (c_wraps) begin
        busy_next = 1'b0;
      end
    end
  end

  always_comb begin
    cmd_next = cmd;
    st_next  = st;
    if (accept) begin
      cmd_next = allow ? opcode_i : CMD_NONE;
      if (!frame_ok_i) begin
        st_next = qed_pkg::ST_BADFRAME;
      end else if (allow) begin
        st_next = qed_pkg::ST_OK;
      end else begin
        st_next = qed_pkg::ST_REFUSED;
      end
    end else if (busy && c_wraps) begin
      cmd_next = CMD_NONE;
    end
    // Being dead has the highest status priority.
    if (dead_o || (lc_next == qed_pkg::LC_DEAD)) begin
      cmd_next = CMD_NONE;
      st_next  = qed_pkg::ST_DEAD;
    end
  end

  // ---------------------------------------------------------- command decodes

  logic is_prov;
  logic is_extend;
  logic is_attest;
  logic is_derive;
  logic is_ratchet;
  logic is_status;
  logic is_running;  // a real command, not a dummy run

  assign is_prov    = (cmd == qed_pkg::OP_PROV);
  assign is_extend  = (cmd == qed_pkg::OP_EXTEND);
  assign is_attest  = (cmd == qed_pkg::OP_ATTEST);
  assign is_derive  = (cmd == qed_pkg::OP_DERIVE);
  assign is_ratchet = (cmd == qed_pkg::OP_RATCHET);
  assign is_status  = (cmd == qed_pkg::OP_STATUS);
  assign is_running = (cmd != CMD_NONE);

  // --------------------------------------------------------- position decodes

  logic at_s0;             // absorb cycle of any step
  logic at_last_step;      // c=2, p=19: results are out, clean up
  logic at_key_steps;      // p=3..6
  logic at_message_steps;  // p=7..14
  logic at_result_steps;   // p=16..19, s=0
  logic [2:0] x_lane;      // message lane p-7

  assign at_s0            = busy && (s == 5'd0);
  assign at_last_step     = busy && (c == LAST_C) && (p == LAST_P);
  assign at_key_steps     = at_s0 && (p >= 5'd3) && (p <= 5'd6);
  assign at_message_steps = busy && (p >= 5'd7) && (p <= 5'd14);
  assign at_result_steps  = at_s0 && (p >= 5'd16);
  assign x_lane           = p[2:0] - 3'd7;

  // ------------------------------------------------------ permutation control

  assign init_o     = at_s0 && (p == 5'd0);
  assign absorb_o   = at_s0 && (p >= 5'd1) && (p <= 5'd18);
  // While dead the gadgets keep capturing, so they end up holding mask bits only.
  // The extra capture at p=19 flushes them after the last permutation.
  assign dom_en_o   = dead_o || (busy && s[0] && ((p <= 5'd18) || (s == 5'd3)));
  assign round_en_o = busy && !s[0] && (s != 5'd0) && (p <= 5'd18);

  // Constant of the round that starts after this cycle.
  always_comb begin
    rc_o = 8'h00;
    if (busy) begin
      case (s)
        5'd0:    rc_o = 8'hF0;
        5'd2:    rc_o = 8'hE1;
        5'd4:    rc_o = 8'hD2;
        5'd6:    rc_o = 8'hC3;
        5'd8:    rc_o = 8'hB4;
        5'd10:   rc_o = 8'hA5;
        5'd12:   rc_o = 8'h96;
        5'd14:   rc_o = 8'h87;
        5'd16:   rc_o = 8'h78;
        5'd18:   rc_o = 8'h69;
        5'd20:   rc_o = 8'h5A;
        5'd22:   rc_o = 8'h4B;
        default: rc_o = 8'h00;
      endcase
    end
  end

  // Share 1 always follows share 0 by one cycle.
  assign wipe0_o = dead_o;
  assign wipe1_o = dead_q;
  assign aclr0_o = wipe0_o || (busy && (p == LAST_P) && (s == 5'd1));
  assign aclr1_o = wipe1_o || (busy && (p == LAST_P) && (s == 5'd2));

  // ------------------------------------------------------------ public inputs

  // Last three characters of the 7-byte label "QED1xxx". Strings are written
  // backwards because the first character belongs in the lowest byte.
  logic [23:0] label_tail;
  always_comb begin
    label_tail = "LUN";  // "NUL": dummy call
    if (is_prov) begin
      case (c)
        2'd0:    label_tail = "0AK";
        2'd1:    label_tail = "0SK";
        default: label_tail = "VCK";
      endcase
    end
    if (is_attest) begin
      case (c)
        2'd0:    label_tail = "DIV";
        2'd1:    label_tail = "POA";
        default: label_tail = "GAT";
      endcase
    end
    if (is_derive) begin
      case (c)
        2'd0:    label_tail = "XTC";
        2'd1:    label_tail = "NID";
        default: label_tail = "VRD";
      endcase
    end
    if (is_ratchet && (c == LAST_C)) begin
      label_tail = "TAR";
    end
    if (is_extend && (c == LAST_C)) begin
      label_tail = "RCP";
    end
  end

  always_comb begin
    pconst_o = 64'd0;
    if (busy) begin
      case (p)
        5'd1:    pconst_o = 64'h38;                       // label length in bits
        5'd2:    pconst_o = {8'h01, label_tail, "1DEQ"};  // label, then padding
        5'd15:   pconst_o = 64'h01;                       // message padding
        default: pconst_o = 64'd0;
      endcase
    end
  end

  always_comb begin
    x_sel_o = qed_pkg::X_ZERO;
    x_idx_o = x_lane;
    if (at_message_steps) begin
      if ((is_attest || is_derive) && (c == 2'd0) && (x_lane < 3'd2)) begin
        x_sel_o = qed_pkg::X_RX;  // verifier ID or context: RX0, RX1
      end
      if (is_attest && (c == 2'd1) && (x_lane == 3'd0)) begin
        x_sel_o = qed_pkg::X_INFO0;
      end
      if (is_attest && (c == 2'd2)) begin
        if (x_lane < 3'd4) begin
          x_sel_o = qed_pkg::X_PCR;
        end else begin
          x_sel_o = qed_pkg::X_RX;  // challenge: RX2..RX5
          x_idx_o = x_lane - 3'd2;
        end
      end
      if (is_derive && (c == 2'd1) && (x_lane < 3'd4)) begin
        x_sel_o = qed_pkg::X_RX;  // info: RX2..RX5
        x_idx_o = x_lane + 3'd2;
      end
      if (is_derive && (c == 2'd2) && (x_lane < 3'd4)) begin
        x_sel_o = qed_pkg::X_PCR;
      end
      if (is_extend && (c == 2'd2)) begin
        if (x_lane < 3'd4) begin
          x_sel_o = qed_pkg::X_PCR;
        end else begin
          x_sel_o = qed_pkg::X_RX;  // measurement: RX0..RX3
          x_idx_o = x_lane - 3'd4;
        end
      end
    end
  end

  // ------------------------------------------------------------ key registers

  // Key of the call: KA, KS, or W (which holds the root key during PROV).
  assign k_ka_o = at_key_steps &&
                  ((is_attest && (c == 2'd0)) || (is_ratchet && (c == 2'd2)));
  assign k_ks_o = at_key_steps && is_derive && (c == 2'd0);
  assign k_w_o  = at_key_steps &&
                  (is_prov || ((is_attest || is_derive) && (c != 2'd0)));

  // Destination of the call.
  assign ka_in_o = at_result_steps &&
                   ((is_prov && (c == 2'd0)) || (is_ratchet && (c == 2'd2)));
  assign ks_in_o = at_result_steps && is_prov && (c == 2'd1);
  assign w_in_o  = at_result_steps && (is_attest || is_derive) && (c != 2'd2);

  assign rk_load_o = at_s0 && is_prov && (c == 2'd0) && (p == 5'd0);

  assign w_clr0_o = wipe0_o || (at_last_step && (s == 5'd8));
  assign w_clr1_o = wipe1_o || (at_last_step && (s == 5'd9));

  // --------------------------------------------------- PCR, output and release

  assign pcr_rot_o = (at_s0 && (x_sel_o == qed_pkg::X_PCR)) ||
                     (at_result_steps && (c == 2'd2) && is_status);
  assign pcr_in_o  = busy && is_extend && (c == 2'd2) && (p >= 5'd16) && (s == 5'd1);

  assign o_load_o = at_s0 && (c == 2'd2) && (p >= 5'd12);
  assign o_clr_o  = wipe0_o || (at_last_step && (s == 5'd8));

  always_comb begin
    o_sel_o = qed_pkg::O_ZERO;
    if (busy && is_running && !dead_o) begin
      case (p)
        5'd12: o_sel_o = qed_pkg::O_INFO0;
        5'd13: o_sel_o = qed_pkg::O_INFO1;
        // Raw entropy is only shown while there is no key to protect.
        5'd14: o_sel_o = is_empty ? qed_pkg::O_RAW0 : qed_pkg::O_ZERO;
        5'd15: o_sel_o = is_empty ? qed_pkg::O_RAW1 : qed_pkg::O_ZERO;
        5'd16, 5'd17, 5'd18, 5'd19: begin
          if (is_prov || is_extend || is_attest || is_derive) begin
            o_sel_o = qed_pkg::O_F;
          end else if (is_status) begin
            o_sel_o = qed_pkg::O_PCR;
          end
        end
        default: o_sel_o = qed_pkg::O_ZERO;
      endcase
    end
  end

  assign rel_stb_o = busy && (c == 2'd2) && (p >= 5'd12) && (s == 5'd1);
  assign rel_idx_o = p[2:0];

  assign info0_o  = {dc, ac, ep, lc};
  assign info1_o  = {31'd0, rok, qed_pkg::VERSION};
  assign status_o = st;

  // PROV drops the key shares from the receive buffer as soon as they are loaded.
  assign rx_clr_o = (at_last_step && (s == 5'd8)) ||
                    (busy && is_prov && (c == 2'd0) && (p == 5'd0) && (s == 5'd8));

endmodule
