// SIM: verilator
// TIMEOUT: 900
// FILES: rtl/qed_pkg.sv rtl/prims.sv rtl/ascon_lin.sv rtl/ascon_dom.sv rtl/qed_ctl.sv rtl/qed_dp.sv rtl/qed_copy.sv rtl/qed_merge.sv rtl/spi_frame.sv rtl/rng_src.sv rtl/rng_health.sv rtl/rng_cond.sv rtl/rng_trivium.sv rtl/rng_top.sv rtl/qed_top.sv
//
// Replays dv/top/stim.txt (made by gen_stim.py from the Python model) over SPI and compares every
// response bit and the 1536-cycle latency. +corrupt flips one expected bit per command: every command
// must then be reported, which shows that the comparison is awake.
`timescale 1ns/1ps
module tb_qed_top;
  localparam int REQ = 688;
  localparam int RSP = 560;
  localparam int LATENCY = 1536;
  localparam real HALF = 12.5;   // ns, 40 MHz
  localparam int SCK_HALF = 100; // ns, SCK = clk/8, the specified limit

  logic clk = 0, rst_n = 0, sck = 0, csn = 1, mosi = 0;
  logic miso, miso_oe, rdy, rsp, alert_p, alert_n;
  always #(HALF) clk = ~clk;

  qed_top #(.SAMPLE_DIV(2)) dut (
      .clk, .rst_n, .spi_sck_i(sck), .spi_csn_i(csn), .spi_mosi_i(mosi),
      .spi_miso_o(miso), .spi_miso_oe_o(miso_oe), .rdy_o(rdy), .rsp_o(rsp),
      .alert_p_o(alert_p), .alert_n_o(alert_n));

  logic [REQ-1:0] req;
  logic [RSP-1:0] want, got, diff;
  int fd, bits, raw, cycles, commands = 0, bad = 0, resets = 0;
  bit corrupt;

  // For raw entropy responses the model cannot predict the last 128 data bits.
  // Check the wire CRC over the actual data, even for those frames.
  function automatic logic [31:0] wire_crc(input logic [527:0] data);
    logic [31:0] crc;
    crc = '1;
    for (int i = 527; i >= 0; i--)
      crc = {crc[30:0], 1'b0} ^ ((crc[31] ^ data[i]) ? 32'h04C11DB7 : 32'd0);
    return crc;
  endfunction

  task automatic reset_chip();
    rst_n = 0;
    repeat (5) @(posedge clk);
    rst_n = 1;
    wait (dut.rok);
    repeat (5) @(posedge clk);
    resets++;
  endtask

  task automatic send();
    csn = 0;
    #200;
    for (int i = 0; i < bits; i++) begin
      mosi = req[REQ-1-i];
      #(SCK_HALF) sck = 1;
      #(SCK_HALF) sck = 0;
    end
    #100 csn = 1;
    wait (!rdy);
    cycles = 0;
    while (!rdy) begin
      @(posedge clk);
      #1 cycles++;
    end
  endtask

  task automatic receive();
    #200 csn = 0;
    #200;
    for (int i = 0; i < RSP; i++) begin
      #(SCK_HALF) sck = 1;
      got[RSP-1-i] = miso;
      #(SCK_HALF) sck = 0;
    end
    #100 csn = 1;
    #300;
  endtask

  initial begin
    corrupt = $test$plusargs("corrupt") != 0;
    fd = $fopen("dv/top/stim.txt", "r");
    if (fd == 0) $fatal(1, "TEST FAILED: cannot open dv/top/stim.txt");
    while ($fscanf(fd, "%h %d %h %d\n", req, bits, want, raw) == 4) begin
      if (bits == 0) reset_chip();
      else begin
        if (corrupt) want[RSP-1-(commands % 160)] ^= 1'b1;
        send();
        if (cycles != LATENCY || !rsp) begin
          $display("command %0d: latency %0d, rsp %b", commands, cycles, rsp);
          bad++;
        end
        receive();
        diff = got ^ want;
        if (raw != 0) diff[159:0] = '0;  // raw entropy and the CRC over it
        if (diff !== '0 || wire_crc(got[RSP-1:32]) !== got[31:0]) begin
          if (!corrupt) $display("command %0d:\n got  %h\n want %h", commands, got, want);
          bad++;
        end
        if ((want[RSP-1-:16] == 16'hF00F && !corrupt) != (alert_p && !alert_n) && !corrupt) begin
          $display("command %0d: alert pins %b%b", commands, alert_p, alert_n);
          bad++;
        end
        commands++;
      end
    end
    $display("%0d commands, %0d resets, %0d bad", commands, resets, bad);
    if (commands == 1404 && resets == 18 && bad == (corrupt ? commands : 0)) $display("TEST PASSED");
    else $display("TEST FAILED");
    $finish;
  end
endmodule
