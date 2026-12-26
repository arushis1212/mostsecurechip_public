// SPDX-License-Identifier: Apache-2.0
module interlock(input logic supervisor_clk, por_n, supply_ok_i, clock_ok_i, restart_i,
                 input logic miso_i, oe_i, rdy_i, rsp_i, alert_p_i, alert_n_i);
  logic core_rst_n, miso_o, oe_o, rdy_o, rsp_o, alert_p_o, alert_n_o;
  logic running, armed;
  logic [1:0] release_pipe;
  qed_interlock dut(.*);
  wire good = por_n && supply_ok_i && clock_ok_i;
  // Independent history of consecutive healthy samples and reauthorization.
  logic [1:0] count = 0;
  logic saw_low = 0, authorized = 0, ran = 0, tripped = 0;
  initial assume(!por_n);
  always_ff @(posedge supervisor_clk) begin
    if (!good) begin
      count <= 0;
      saw_low <= 0;
      authorized <= 0;
      if (ran) tripped <= 1;
    end else begin
      if (count < 2) count <= count + 1;
      if (count == 2 && !restart_i) saw_low <= 1;
      if (saw_low && restart_i) authorized <= 1;
    end
    if (core_rst_n) ran <= 1;
    cover(tripped && core_rst_n);
  end
  always_comb begin
    assert(count <= 2);
    assert(!saw_low || count == 2);
    assert(!authorized || saw_low);
    if (good) begin
      assert(release_pipe == {count == 2, count != 0});
      assert(armed == saw_low);
      assert(running == authorized);
    end
    assert(core_rst_n == (good && authorized));
    if (!core_rst_n) begin
      assert(!miso_o && !oe_o && !rdy_o && !rsp_o);
      assert(alert_p_o && !alert_n_o);
    end else begin
      assert({miso_o,oe_o,rdy_o,rsp_o,alert_p_o,alert_n_o}
          == {miso_i,oe_i,rdy_i,rsp_i,alert_p_i,alert_n_i});
    end
  end
endmodule
