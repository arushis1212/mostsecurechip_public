// SIM: verilator
// TIMEOUT: 900
// FILES: rtl/qed_pkg.sv rtl/prims.sv rtl/ascon_lin.sv rtl/ascon_dom.sv rtl/qed_ctl.sv rtl/qed_dp.sv rtl/qed_copy.sv rtl/qed_merge.sv rtl/spi_frame.sv rtl/rng_src.sv rtl/rng_health.sv rtl/rng_cond.sv rtl/rng_trivium.sv rtl/rng_top.sv rtl/qed_top.sv board/qed_interlock.sv
`timescale 1ns/1ps
module tb_interlock;
  logic clk = 0, run_core = 1, sup = 0;
  logic por_n = 0, good_v = 1, good_clk = 1, restart = 1, rst_n;
  logic sck = 0, csn = 1, mosi = 0;
  logic miso, oe, ready, rsp, ap, an;
  logic data_out, drive, host_ready, response, alarm, alarm_n;
  always #12.5 if (run_core) clk = !clk;
  always #17 sup = !sup;

  qed_top #(.SAMPLE_DIV(2)) dut (
      .clk, .rst_n, .spi_sck_i(sck), .spi_csn_i(csn), .spi_mosi_i(mosi),
      .spi_miso_o(miso), .spi_miso_oe_o(oe), .rdy_o(ready), .rsp_o(rsp),
      .alert_p_o(ap), .alert_n_o(an));

  qed_interlock gate (
      .supervisor_clk(sup), .por_n, .supply_ok_i(good_v), .clock_ok_i(good_clk),
      .restart_i(restart), .core_rst_n(rst_n), .miso_i(miso), .oe_i(oe),
      .rdy_i(ready), .rsp_i(rsp), .alert_p_i(ap), .alert_n_i(an),
      .miso_o(data_out), .oe_o(drive), .rdy_o(host_ready), .rsp_o(response),
      .alert_p_o(alarm), .alert_n_o(alarm_n));

  task automatic check_off();
    if ({rst_n, data_out, drive, host_ready, response, alarm, alarm_n} !== 7'b0000010)
      $fatal(1, "TEST FAILED outputs enabled");
    if ({dut.ra,dut.rb,dut.rs} !== '0 || dut.pl !== '0 ||
        {dut.u_a.u_dp.ka0, dut.u_a.u_dp.ka1, dut.u_a.u_dp.ks0, dut.u_a.u_dp.ks1,
         dut.u_b.u_dp.ka0, dut.u_b.u_dp.ka1, dut.u_b.u_dp.ks0, dut.u_b.u_dp.ks1} !== '0)
      $fatal(1, "TEST FAILED asynchronous clear");
  endtask

  task automatic rearm();
    repeat (6) @(negedge sup);
    check_off();
    restart = 0;
    @(negedge sup);
    restart = 1;
    @(negedge sup);
    if (!rst_n) $fatal(1, "TEST FAILED restart");
    wait (dut.rok);
    repeat (5) @(negedge clk);
  endtask

  logic [687:0] req;
  logic [559:0] want;
  int fd, bits, raw;
  initial begin
    fd = $fopen("dv/top/stim.txt", "r");
    if (fd == 0) $fatal(1, "TEST FAILED no vectors");
    for (int i = 0; i < 2; i++)
      if ($fscanf(fd, "%h %d %h %d\n", req, bits, want, raw) != 4)
        $fatal(1, "TEST FAILED vector read");
    $fclose(fd);
    if (req[687:672] != qed_pkg::OP_PROV || bits != 688)
      $fatal(1, "TEST FAILED expected provisioning vector");
    repeat (5) @(negedge sup);
    por_n = 1;
    for (int scenario = 0; scenario < 2; scenario++) begin
      rearm();
      csn = 0;
      #200;
      for (int i = 687; i >= 0; i--) begin
        mosi = req[i];
        #100 sck = 1;
        #100 sck = 0;
      end
      #100 csn = 1;
      wait (!host_ready);
      wait (response);
      #200 csn = 0;
      #200;
      if (!drive || !data_out || dut.u_a.u_dp.ka0 == 0 || dut.u_b.u_dp.ka1 == 0)
        $fatal(1, "TEST FAILED need active response and provisioned keys");
      @(negedge clk);
      run_core = 0;
      // No core edge from here until after monitor recovery.
      #50;
      if (scenario == 0) good_clk = 0;
      else good_v = 0;
      #1;
      check_off();
      repeat (5) @(negedge sup);
      good_clk = 1;
      good_v = 1;
      repeat (6) @(negedge sup);
      check_off();
      csn = 1;
      run_core = 1;
    end
    $display("TEST PASSED two monitor trips during active responses with the core clock stopped");
    $finish;
  end
  initial begin
    #2000000;
    $fatal(1, "TEST FAILED timeout");
  end
endmodule
