module ctlp #(parameter bit INV=0)(input logic clk, go, input logic [15:0] op, input logic fok, rok, rf, al);
  logic rst_n=0; always_ff @(posedge clk) rst_n<=1; logic pv=0; always_ff @(posedge clk) pv<=rst_n;
  logic dead,stb,w0,w1,ac0,ac1,de; logic [63:0] i0,i1; logic [15:0] st; logic [2:0] ri; logic rk,kai;
  qed_ctl #(INV) u(.clk,.rst_n,.go_i(go),.opcode_i(op),.frame_ok_i(fok),.rng_ok_i(rok),.rng_fail_i(rf),.alarm_i(al),.info0_o(i0),.info1_o(i1),.dead_o(dead),
    .rel_stb_o(stb),.rel_idx_o(ri),.status_o(st),.wipe0_o(w0),.wipe1_o(w1),.dom_en_o(de),.rk_load_o(rk),.ka_in_o(kai),
    .init_o(),.absorb_o(),.round_en_o(),.rc_o(),.aclr0_o(ac0),.aclr1_o(ac1),.pconst_o(),.x_sel_o(),.x_idx_o(),.k_ka_o(),.k_ks_o(),.k_w_o(),.ks_in_o(),.w_in_o(),
    .w_clr0_o(),.w_clr1_o(),.pcr_rot_o(),.pcr_in_o(),.o_load_o(),.o_clr_o(),.o_sel_o(),.rx_clr_o());
  wire [15:0] lc=i0[15:0],ep=i0[31:16],acn=i0[47:32],dc=i0[63:48]; logic [15:0] plc,pep,pac,pdc; logic pal,pdead;
  always_ff @(posedge clk) begin plc<=lc;pep<=ep;pac<=acn;pdc<=dc;pal<=al|rf;pdead<=dead; end
  always_comb if (rst_n) begin
    assert(acn<=256); assert(dc<=4096);
    assert(dead == !(lc==qed_pkg::LC_EMPTY||lc==qed_pkg::LC_OPER));
    if (dead) assert(w0 && ac0 && de);
    if (pv) begin
      assert(lc==plc || lc==qed_pkg::LC_DEAD || (plc==qed_pkg::LC_EMPTY && lc==qed_pkg::LC_OPER));
      if (pal) assert(dead); if (pdead) assert(dead && w1 && ac1);
      assert({ep,acn}>={pep,pac}); assert(dc>=pdc);
      if (dead) assert(st==qed_pkg::ST_DEAD);
    end
    cover(lc==qed_pkg::LC_OPER && ep==1 && acn==1);
  end
endmodule
