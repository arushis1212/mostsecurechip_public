// SPDX-License-Identifier: Apache-2.0
// FILES: rtl/rng_health.sv
// Compare against independent zero and one counts, including invalid cycles.
module tb_rng_health;
  logic clk = 0, rst_n, sample, valid, started, failed;
  int zeros, ones, run_len, cycles = 0;
  bit previous, fault, ready;
  always #5 clk = !clk;
  rng_health dut(clk, rst_n, sample, valid, started, failed);

  task automatic tick(input bit reset, value, take);
    @(negedge clk);
    rst_n = !reset;
    sample = value;
    valid = take;
    if (reset) begin
      zeros = 0;
      ones = 0;
      run_len = 0;
      fault = 0;
      ready = 0;
    end else if (take) begin
      run_len = (previous == value) ? run_len + 1 : 1;
      previous = value;
      if (value) ones++; else zeros++;
      if (run_len >= 135 || zeros >= 915 || ones >= 915) fault = 1;
      if (ones + zeros == 1024) begin
        zeros = 0;
        ones = 0;
        ready = 1;
      end
    end
    @(posedge clk);
    #1;
    cycles++;
    if ({started, failed} !== {ready && !fault, fault})
      $fatal(1, "TEST FAILED cycle %0d run %0d counts %0d/%0d started %b fail %b",
             cycles, run_len, zeros, ones, started, failed);
  endtask

  // Distribute the minority samples to avoid the repetition cutoff. Place the
  // last majority sample at position 1024, with either value as the first bit.
  task automatic window(input bit majority, minority_first, input int count);
    int minorities;
    minorities = 1024 - count;
    for (int i = 0; i < 1023; i++) begin
      if (i % 17 == 0) tick(0, !majority, 0);
      tick(0, majority ^ (((i+1)*minorities + (minority_first ? 1022 : 0))/1023 !=
                           (i*minorities + (minority_first ? 1022 : 0))/1023), 1);
    end
    tick(0, majority, 1);
  endtask

  initial begin
    for (int p = 0; p < 2; p++) begin
      tick(1, 0, 0);
      repeat (134) tick(0, p, 1);
      tick(0, !p, 0);
      repeat (180) tick(0, p, 1);  // fail on 135 and stay failed past 255
      repeat (1100) begin tick(0, 0, 1); tick(0, 1, 1); end
      for (int f = 0; f < 2; f++) begin
        tick(1, 0, 1);
        window(p, f, 915);         // fail on the startup boundary
        tick(1, 0, 0);
        window(p, f, 914);         // clean startup
        window(!p, f, 915);        // withdraw started and latch fail
        tick(0, p, 0);
      end
      tick(1, 0, 0);
      repeat (450) begin tick(0, 0, 1); tick(0, 1, 1); end
      tick(0, !p, 1);
      repeat (135) tick(0, p, 1);  // run across a window boundary
    end
    $display("TEST PASSED %0d cycles", cycles);
    $finish;
  end
endmodule
