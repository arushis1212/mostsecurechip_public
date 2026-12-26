// SPDX-License-Identifier: Apache-2.0
// Optional external logic for an independently powered board supervisor.
// The supervisor provides qualified monitor levels and a trusted, synchronous
// restart request. There is no sensor or clock detector in this module.
module qed_interlock (
    input  logic supervisor_clk,
    input  logic por_n,
    input  logic supply_ok_i,
    input  logic clock_ok_i,
    input  logic restart_i,
    input  logic miso_i, oe_i, rdy_i, rsp_i,
    input  logic alert_p_i, alert_n_i,
    output logic core_rst_n,
    output logic miso_o, oe_o, rdy_o, rsp_o,
    output logic alert_p_o, alert_n_o
);
  logic healthy;
  logic [1:0] release_pipe;
  logic armed, running;
  assign healthy = por_n && supply_ok_i && clock_ok_i;

  // Assert immediately. Synchronize the release in the supervisor domain.
  always_ff @(posedge supervisor_clk or negedge healthy) begin
    if (!healthy) release_pipe <= '0;
    else release_pipe <= {release_pipe[0], 1'b1};
  end

  // After each trip, require a fresh low followed by high on restart_i.
  always_ff @(posedge supervisor_clk or negedge release_pipe[1]) begin
    if (!release_pipe[1]) begin
      armed <= 0;
      running <= 0;
    end else begin
      if (!restart_i) armed <= 1;
      if (armed && restart_i) running <= 1;
    end
  end

  assign core_rst_n = healthy && release_pipe[1] && running;
  assign miso_o = core_rst_n && miso_i;
  assign oe_o = core_rst_n && oe_i;
  assign rdy_o = core_rst_n && rdy_i;
  assign rsp_o = core_rst_n && rsp_i;
  assign alert_p_o = !core_rst_n || alert_p_i;
  assign alert_n_o = core_rst_n && alert_n_i;
endmodule
