// SPDX-License-Identifier: Apache-2.0
// T11 control lemma. Compare the real nested counters to a single timeline.
// The call table describes public control choices, with no datapath model.
module ctl_schedule (
    input logic clk, rst_n, go_i, frame_ok_i, rng_ok_i, rng_fail_i, alarm_i,
    input logic [15:0] opcode_i
);
  logic busy, dead_o;
  logic [15:0] cmd, lc;
  logic [1:0] c, x_sel_o;
  logic [4:0] p, s;
  logic [2:0] rel_idx_o, x_idx_o, o_sel_o;
  logic [7:0] rc_o;
  logic [63:0] pconst_o;
  logic init_o, absorb_o, dom_en_o, round_en_o, aclr0_o, aclr1_o;
  logic k_ka_o, k_ks_o, k_w_o, ka_in_o, ks_in_o, w_in_o, rk_load_o;
  logic w_clr0_o, w_clr1_o, pcr_rot_o, pcr_in_o, o_load_o, o_clr_o;
  logic rel_stb_o, rx_clr_o;
  logic [63:0] info0_o, info1_o;
  logic [15:0] status_o;
  logic wipe0_o, wipe1_o;
  qed_ctl dut(.*);

  initial assume(!rst_n);
  logic [10:0] ticks;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) ticks <= 0;
    else if (ticks != 0) ticks <= ticks - 1;
    else if (go_i) ticks <= 1500;

  // Decode accepted commands independently from the public state fields.
  logic legal;
  wire empty = info0_o[15:0] == qed_pkg::LC_EMPTY;
  wire oper = info0_o[15:0] == qed_pkg::LC_OPER;
  always_comb begin
    case (opcode_i)
      qed_pkg::OP_STATUS, qed_pkg::OP_KILL: legal=1;
      qed_pkg::OP_PROV: legal=empty && rng_ok_i;
      qed_pkg::OP_EXTEND: legal=oper && rng_ok_i;
      qed_pkg::OP_ATTEST: legal=oper && rng_ok_i && info0_o[47:32]<256;
      qed_pkg::OP_DERIVE: legal=oper && rng_ok_i && info0_o[63:48]<4096;
      qed_pkg::OP_RATCHET: legal=oper && rng_ok_i && info0_o[31:16]<65535;
      default: legal=0;
    endcase
  end
  logic [15:0] expected_cmd, expected_status;
  logic [63:0] previous_info;
  logic was_busy;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      expected_cmd <= 0;
      expected_status <= qed_pkg::ST_DEAD;
      previous_info <= 0;
      was_busy <= 0;
    end else begin
      was_busy <= busy;
      previous_info <= info0_o;
      if (alarm_i || rng_fail_i || !(oper || empty) ||
          (!busy && go_i && frame_ok_i && opcode_i==qed_pkg::OP_KILL)) begin
        expected_cmd <= 0;
        expected_status <= qed_pkg::ST_DEAD;
      end else if (!busy && go_i) begin
        expected_cmd <= frame_ok_i && legal ? opcode_i : 0;
        expected_status <= !frame_ok_i ? qed_pkg::ST_BADFRAME :
                           legal ? qed_pkg::ST_OK : qed_pkg::ST_REFUSED;
      end else if (ticks==1) expected_cmd <= 0;
    end
  end

  // Each call has a label, key source and register destination.
  localparam [2:0] KA=4, KS=2, W=1, NONE=0;
  logic [2:0] src, dest;
  logic [23:0] label;
  logic [1:0] msg;
  logic [2:0] idx, output_type;
  logic [63:0] constant_lane;
  logic [7:0] round_constant;
  always_comb begin
    src = NONE;
    dest = NONE;
    label = "LUN";
    msg = 0;
    idx = 0;
    case ({cmd,c})
      {qed_pkg::OP_PROV,2'd0}: begin label="0AK"; src=W; dest=KA; end
      {qed_pkg::OP_PROV,2'd1}: begin label="0SK"; src=W; dest=KS; end
      {qed_pkg::OP_PROV,2'd2}: begin label="VCK"; src=W; end
      {qed_pkg::OP_ATTEST,2'd0}: begin label="DIV"; src=KA; dest=W; end
      {qed_pkg::OP_ATTEST,2'd1}: begin
        label="POA"; src=W; dest=W;
        if (p==7) msg=3;
      end
      {qed_pkg::OP_ATTEST,2'd2}: begin
        label="GAT"; src=W;
        if (p>=7 && p<=10) msg=2;
        if (p>=11 && p<=14) begin msg=1; idx=p-9; end
      end
      {qed_pkg::OP_DERIVE,2'd0}: begin label="XTC"; src=KS; dest=W; end
      {qed_pkg::OP_DERIVE,2'd1}: begin
        label="NID"; src=W; dest=W;
        if (p>=7 && p<=10) begin msg=1; idx=p-5; end
      end
      {qed_pkg::OP_DERIVE,2'd2}: begin
        label="VRD"; src=W;
        if (p>=7 && p<=10) msg=2;
      end
      {qed_pkg::OP_RATCHET,2'd2}: begin label="TAR"; src=KA; dest=KA; end
      {qed_pkg::OP_EXTEND,2'd2}: begin
        label="RCP";
        if (p>=7 && p<=10) msg=2;
        if (p>=11 && p<=14) begin msg=1; idx=p-11; end
      end
      default: begin end
    endcase
    if (c==0 && (cmd==qed_pkg::OP_ATTEST || cmd==qed_pkg::OP_DERIVE)
             && (p==7 || p==8)) begin msg=1; idx=p-7; end
    constant_lane = p==1 ? 64'd56 : p==2 ? {8'd1,label,32'h31444551} : p==15 ? 64'd1 : 0;
    round_constant = s[0] || s>=24 ? 8'd0 : {4'hf-s[4:1],s[4:1]};
    output_type = 0;
    if (cmd!=0 && !dead_o) begin
      if (p==12) output_type=3;
      if (p==13) output_type=4;
      if (p==14 && lc==qed_pkg::LC_EMPTY) output_type=5;
      if (p==15 && lc==qed_pkg::LC_EMPTY) output_type=6;
      if (p>=16) case (cmd)
        qed_pkg::OP_PROV, qed_pkg::OP_EXTEND, qed_pkg::OP_DERIVE,
        qed_pkg::OP_ATTEST: output_type=1;
        qed_pkg::OP_STATUS: output_type=2;
        default: output_type=0;
      endcase
    end
  end

  always_comb if (rst_n) begin
    assert(cmd == expected_cmd && status_o == expected_status);
    assert(dead_o == !(oper || empty));
    if (was_busy && !dead_o) assert(info0_o == previous_info);
    assert(busy == (ticks != 0));
    assert(c < 3 && p < 20 && s < 25);
    if (!busy) begin
      assert({c,p,s,cmd} == 0);
      assert(!rel_stb_o && !o_load_o && !rk_load_o);
    end else begin
      assert(500*c + 25*p + s + ticks == 1500);
      assert(init_o == (p==0 && s==0));
      assert(absorb_o == (p>0 && p<19 && s==0));
      assert(round_en_o == (p<19 && s!=0 && !s[0]));
      assert(dom_en_o == (dead_o || (p<19 ? s[0] : s==3)));
      assert(rc_o == round_constant && pconst_o == constant_lane);
      assert(x_sel_o == msg);
      if (msg==1) assert(x_idx_o == idx);
      assert({k_ka_o,k_ks_o,k_w_o} == (s==0 && p>=3 && p<=6 ? src : NONE));
      assert({ka_in_o,ks_in_o,w_in_o} == (s==0 && p>=16 ? dest : NONE));
      assert(rk_load_o == (ticks==1500 && cmd==qed_pkg::OP_PROV));
      assert(rel_stb_o == (ticks<=200 && s==1));
      if (rel_stb_o) assert(rel_idx_o == p[2:0]);
      assert(o_load_o == (ticks<=200 && s==0));
      if (o_load_o) assert(o_sel_o == output_type);
      assert(pcr_rot_o == (s==0 && (msg==2 || (ticks<=100 && cmd==qed_pkg::OP_STATUS))));
      assert(pcr_in_o == (s==1 && ticks<=100 && cmd==qed_pkg::OP_EXTEND));
      assert(rx_clr_o == (ticks==17 || (ticks==1492 && cmd==qed_pkg::OP_PROV)));
      assert(aclr0_o == (wipe0_o || (p==19 && s==1)));
      assert(aclr1_o == (wipe1_o || (p==19 && s==2)));
      assert(w_clr0_o == (wipe0_o || ticks==17));
      assert(w_clr1_o == (wipe1_o || ticks==16));
      assert(o_clr_o == (wipe0_o || ticks==17));
    end
  end
endmodule
