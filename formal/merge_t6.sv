module mrg(input logic clk, input logic as, input logic [2:0] ai, input logic [63:0] al, input logic [15:0] ast, input logic ad,
  input logic bs, input logic [2:0] bi, input logic [63:0] bl, input logic [15:0] bst, input logic bd);
  logic rst_n=0; always_ff @(posedge clk) rst_n<=1; logic we; logic [2:0] ix; logic [63:0] ln; logic [15:0] st; logic aa,ab,as_,ap,an;
  qed_merge u(.clk,.rst_n,.a_stb_i(as),.a_idx_i(ai),.a_lane_i(al),.a_status_i(ast),.a_dead_i(ad),.b_stb_i(bs),.b_idx_i(bi),.b_lane_i(bl),.b_status_i(bst),.b_dead_i(bd),
    .we_o(we),.idx_o(ix),.lane_o(ln),.status_o(st),.alarm_a_o(aa),.alarm_b_o(ab),.alarm_s_o(as_),.alert_p_o(ap),.alert_n_o(an));
  logic [1:0] bv; logic [2:0] b1i,b2i; logic [63:0] b1l,b2l,a1l,a2l; logic [15:0] b1s,b2s; logic pa=0;
  always_ff @(posedge clk) begin bv<={bv[0]&rst_n,bs&rst_n}; b1i<=bi;b2i<=b1i;b1l<=bl;b2l<=b1l;a1l<=al;a2l<=a1l;b1s<=bst;b2s<=b1s; pa<=as_&rst_n; end
  logic [1:0] age=0; always_ff @(posedge clk) if (age!=3) age<=age+1;
  always_comb if (rst_n && age==3) begin
    // Byzantine half: whatever one copy does, what leaves is the other copy's strobed lane, or zero
    if (we) assert(bv[1] && ln==b2l && ln==a2l && st==b2s && ix==b2i); else assert(ln==0 && st==0);
    if (pa) assert(as_ && !we); assert(ap==as_ && an==!as_ && aa==as_ && ab==as_);
    cover(we && ln!=0);
  end
endmodule
