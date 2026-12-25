// T3: masked data path == unmasked reference, all shares, all masks, all inputs, driven by the real control unit
module t3 #(parameter bit INV=0)(input logic clk, input logic go, input logic [15:0] op, input logic fok, rok, rf, al, input logic [511:0] pl, input logic [127:0] raw, input logic [159:0] z);
 logic [319:0] s0,s1,t0,t1; logic [255:0] dpcr,w1,w0,ks1,ks0,ka1,ka0; logic rst_n=0; always_ff @(posedge clk) rst_n<=1;
  logic init,absorb,dom_en,round_en,aclr0,aclr1,k_ka,k_ks,k_w,ka_in,ks_in,w_in,rk_load,w_clr0,w_clr1,wipe0,wipe1,pcr_rot,pcr_in,o_load,o_clr,stb,dead,rxc;
  logic [7:0] rc; logic [63:0] pconst,info0,info1,lane; logic [1:0] x_sel; logic [2:0] x_idx,o_sel,ri; logic [15:0] sts;
  qed_ctl #(INV) u_ctl(.clk,.rst_n,.go_i(go),.opcode_i(op),.frame_ok_i(fok),.rng_ok_i(rok),.rng_fail_i(rf),.alarm_i(al),
   .init_o(init),.absorb_o(absorb),.dom_en_o(dom_en),.round_en_o(round_en),.rc_o(rc),.aclr0_o(aclr0),.aclr1_o(aclr1),
   .pconst_o(pconst),.x_sel_o(x_sel),.x_idx_o(x_idx),.k_ka_o(k_ka),.k_ks_o(k_ks),.k_w_o(k_w),.ka_in_o(ka_in),.ks_in_o(ks_in),.w_in_o(w_in),
   .rk_load_o(rk_load),.w_clr0_o(w_clr0),.w_clr1_o(w_clr1),.wipe0_o(wipe0),.wipe1_o(wipe1),.pcr_rot_o(pcr_rot),.pcr_in_o(pcr_in),
   .o_load_o(o_load),.o_clr_o(o_clr),.o_sel_o(o_sel),.info0_o(info0),.info1_o(info1),.rel_stb_o(stb),.rel_idx_o(ri),.status_o(sts),.dead_o(dead),.rx_clr_o(rxc));
  qed_dp #(INV) u_dp(.clk,.rst_n,.init_i(init),.absorb_i(absorb),.dom_en_i(dom_en),.round_en_i(round_en),.rc_i(rc),.aclr0_i(aclr0),.aclr1_i(aclr1),
   .pconst_i(pconst),.x_sel_i(x_sel),.x_idx_i(x_idx),.k_ka_i(k_ka),.k_ks_i(k_ks),.k_w_i(k_w),.ka_in_i(ka_in),.ks_in_i(ks_in),.w_in_i(w_in),
   .rk_load_i(rk_load),.w_clr0_i(w_clr0),.w_clr1_i(w_clr1),.wipe0_i(wipe0),.wipe1_i(wipe1),.pcr_rot_i(pcr_rot),.pcr_in_i(pcr_in),
   .o_load_i(o_load),.o_clr_i(o_clr),.o_sel_i(o_sel),.info0_i(info0),.info1_i(info1),.payload_i(pl),.raw_i(raw),.z_i(z),.lane_o(lane),.dbg_s0(s0),.dbg_s1(s1),.dbg_t0(t0),.dbg_t1(t1),.dbg_k({dpcr,w1,w0,ks1,ks0,ka1,ka0}));
  // unmasked reference, y-form state, one table-free round per round_en
  logic [319:0] y,ln,t; logic [255:0] KA,KS,W,PCR,rk; logic [63:0] O,f,x,k,rxl; logic wv,av; // wv/av: value defined (not mid-wipe)
  genvar g; generate for (g=0;g<5;g=g+1) begin:gt assign t[64*g+:64]=y[64*g+:64]^(~y[64*((g+1)%5)+:64]&y[64*((g+2)%5)+:64]); end
   for (g=0;g<4;g=g+1) begin:gr assign rk[64*g+:64]=pl[64*g+:64]^{pl[256+64*g+:56],pl[256+64*g+56+:8]}; end endgenerate
  ascon_lin #(1) u_l(t,rc,ln);
  assign f=y[63:0]^y[319:256]^y[255:192];
  assign k=({64{k_ka}}&KA[63:0])^({64{k_ks}}&KS[63:0])^({64{k_w}}&W[63:0]);
  assign rxl = x_idx<6 ? pl[64*x_idx+:64] : 64'd0;
  assign x = x_sel==1 ? rxl : x_sel==2 ? PCR[63:0] : x_sel==3 ? info0 : 64'd0;
  always_ff @(posedge clk) if (!rst_n) begin y<=0;KA<=0;KS<=0;W<=0;PCR<=0;O<=0; av<=1; wv<=1; end else begin
    if (aclr0||aclr1) begin y<=0; av<=!aclr0||aclr1||0; end else begin av<=1;
      if (init) y<={128'd0,56'd0,8'hf0,64'd0,qed_pkg::ASCON_IV}; else if (absorb) y<=y^{128'd0,56'd0,8'hf0,64'd0,pconst^x^k}; else if (round_en) y<=ln; end
    if (wipe0||wipe1) begin KA<=0; KS<=0; end else begin
      if (k_ka) KA<={KA[63:0],KA[255:64]}; else if (ka_in) KA<={f,KA[255:64]};
      if (k_ks) KS<={KS[63:0],KS[255:64]}; else if (ks_in) KS<={f,KS[255:64]}; end
    if (w_clr0||w_clr1) W<=0; else if (k_w) W<={W[63:0],W[255:64]}; else if (w_in) W<={f,W[255:64]}; else if (rk_load) W<=rk;
    if (wipe0) PCR<=0; else if (pcr_rot) PCR<={PCR[63:0],PCR[255:64]}; else if (pcr_in) PCR<={O,PCR[255:64]};
    if (o_clr) O<=0; else if (o_load) O <= o_sel==1?f:o_sel==2?PCR[63:0]:o_sel==3?info0:o_sel==4?info1:o_sel==5?raw[63:0]:o_sel==6?raw[127:64]:64'd0;
  end
  logic a01,w01,k01,dq; logic [319:0] yq; // half-cleared windows
  always_ff @(posedge clk) begin a01<=rst_n&&aclr0&&!aclr1; w01<=rst_n&&w_clr0&&!w_clr1; k01<=rst_n&&wipe0&&!wipe1; dq<=rst_n&&dom_en; yq<=y; end
  wire [319:0] q=t0^s0^t1^s1;
  wire [319:0] a2; generate for (g=0;g<5;g=g+1) begin:ga assign a2[64*g+:64]=~yq[64*((g+1)%5)+:64]&yq[64*((g+2)%5)+:64]; end endgenerate
  always_comb if (rst_n) begin
    if (!a01) assert((s0^s1)==y);
    if (!k01) assert((ka0^ka1)==KA && (ks0^ks1)==KS);
    if (!w01) assert((w0^w1)==W);
    assert(dpcr==PCR);
    assert(lane==O);
    if (dq && !a01p) assert(q==a2);
    if (round_en && !aclr0) assert(dq && !a01p && yq==y);
    if (!dead && (init||absorb||k_ka||k_ks||k_w||ka_in||ks_in||w_in||(o_load&&o_sel==1)||rk_load)) assert(!a01&&!w01&&!k01);
    if (a01) assert(s0==0); if (k01) assert(ka0==0&&ks0==0); if (w01) assert(w0==0);
    if (a01) assert(aclr1); if (k01) assert(wipe1); if (w01) assert(w_clr1);
  end
  logic a01p; always_ff @(posedge clk) a01p<=rst_n&&a01;
endmodule
