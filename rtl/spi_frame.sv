// SPDX-License-Identifier: Apache-2.0
//
// spi_frame: SPI mode 0 target, frame check, busy timer and response buffer
// (spec 7.8). Request 688 bits, response 560 bits, both ending in CRC-32.
//
// Security rules
//   - Opcode, salt and payload have three separate shift registers, each fed only
//     by mosi. Never chain them: a chain gives key bytes a path to the RNG and the
//     control units.
//   - Receive and transmit CRC registers are separate for the same reason.
//   - Do not change the CRC polynomial. One with a factor (x+1) exposes a parity
//     bit of the root key.
//   - The busy time comes from a local timer and is always 1536 cycles, whatever
//     the copies do.
//   - The response buffer holds DEAD and zeros unless the merger writes to it, so
//     an OK answer has to be built positively. An alarm overrides every write.
//
// Relied on by: T1, T2, T9, T14.
module spi_frame (
    input  logic         clk,
    input  logic         rst_n,
    // Pins
    input  logic         sck_i,
    input  logic         csn_i,
    input  logic         mosi_i,
    output logic         miso_o,
    output logic         miso_oe_o,
    output logic         rdy_o,
    output logic         rsp_o,
    // Received request, static while busy
    output logic         go_o,
    output logic         busy_o,
    output logic [15:0]  opcode_o,
    output logic         frame_ok_o,
    output logic [127:0] salt_o,
    output logic [511:0] payload_o,
    // Response from the merger
    input  logic         rx_clr_i,
    input  logic         tx_we_i,
    input  logic [2:0]   tx_idx_i,
    input  logic [63:0]  tx_lane_i,
    input  logic [15:0]  tx_status_i,
    input  logic         alarm_i
);

  localparam logic [1:0] WAIT = 2'd0;  // idle or receiving a request
  localparam logic [1:0] BUSY = 2'd1;  // command running
  localparam logic [1:0] RESP = 2'd2;  // response may be read

  localparam logic [9:0] OPCODE_END  = 10'd16;   // first bit after the opcode
  localparam logic [9:0] SALT_END    = 10'd144;  // first bit after the salt
  localparam logic [9:0] PAYLOAD_END = 10'd656;  // first bit after the payload
  localparam logic [9:0] REQ_BITS    = 10'd688;
  localparam logic [9:0] COUNT_MAX   = 10'd689;  // saturated: frame too long

  localparam logic [9:0] TX_DATA_BITS = 10'd528;  // status and payload
  localparam logic [9:0] RSP_BITS     = 10'd560;  // plus CRC

  localparam logic [10:0] LAST_BUSY_CYCLE = 11'd1535;

  localparam logic [31:0]  CRC_POLY  = 32'h04C11DB7;
  localparam logic [31:0]  CRC_INIT  = 32'hFFFFFFFF;
  localparam logic [527:0] DEAD_RESP = {qed_pkg::ST_DEAD, 512'd0};

  // Section 9 KILL vector. Select directly by wire position during alarm so
  // MISO cannot expose buffered data, even before the next clearing edge.
  localparam logic [559:0] DEAD_FRAME = {DEAD_RESP, 32'hAA20943D};

  function automatic logic [31:0] crc_step(input logic [31:0] crc, input logic data_bit);
    crc_step = {crc[30:0], 1'b0} ^ ((crc[31] ^ data_bit) ? CRC_POLY : 32'd0);
  endfunction

  // ---------------------------------------------------------------- registers

  logic         sckq;     // previous synchronised sck
  logic         csnq;     // previous synchronised csn
  (* fsm_encoding = "none" *) logic [1:0] st;
  logic         started;  // the current transaction began while not busy
  logic [10:0]  tmr;      // busy timer
  logic [9:0]   n;        // bits moved in this transaction
  logic [31:0]  crc_rx;
  logic [31:0]  crc_tx;
  logic [15:0]  rx_op;
  logic [127:0] rx_salt;
  logic [511:0] rx_pl;
  logic [527:0] tx;       // response, next bit to send on top

  // ------------------------------------------------- synchronisers and edges

  logic sck;
  logic csn;
  logic mosi;

  prim_sync2 #(.RST(0)) u_s0 (.clk(clk), .rst_n(rst_n), .d(sck_i), .q(sck));
  prim_sync2 #(.RST(1)) u_s1 (.clk(clk), .rst_n(rst_n), .d(csn_i), .q(csn));
  prim_sync2 #(.RST(0)) u_s2 (.clk(clk), .rst_n(rst_n), .d(mosi_i), .q(mosi));

  logic sck_rise;
  logic sck_fall;
  logic cs_begin;
  logic cs_end;

  assign sck_rise = !csn && sck && !sckq;
  assign sck_fall = !csn && !sck && sckq;
  assign cs_begin = csnq && !csn;
  assign cs_end   = csn && !csnq;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sckq <= 1'b0;
      csnq <= 1'b1;
    end else begin
      sckq <= sck;
      csnq <= csn;
    end
  end

  // ------------------------------------------------------------------- events

  logic is_busy;
  logic shift_in;       // take one request bit
  logic shift_out;      // move on to the next response bit
  logic request_done;   // non-empty request ended
  logic response_done;  // response read ended, even if it was short

  assign is_busy       = (st == BUSY);
  assign shift_in      = (st == WAIT) && sck_rise && started && (n != COUNT_MAX);
  assign shift_out     = (st == RESP) && sck_fall && started && (n != COUNT_MAX);
  assign request_done  = (st == WAIT) && cs_end && started && (n != 10'd0);
  assign response_done = (st == RESP) && cs_end && started;

  // ------------------------------------------------ state, timer, bit counter

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st  <= WAIT;
      tmr <= 11'd0;
    end else begin
      case (st)
        WAIT: begin
          if (request_done) begin
            st  <= BUSY;
            tmr <= 11'd0;
          end
        end
        BUSY: begin
          tmr <= tmr + 11'd1;
          if (tmr == LAST_BUSY_CYCLE) begin
            st <= RESP;
          end
        end
        RESP: begin
          if (response_done) begin
            st <= WAIT;
          end
        end
        // Code 3 is only reachable by a fault. Busy is the state that gives
        // nothing away.
        default: st <= BUSY;
      endcase
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      started <= 1'b0;
      n       <= 10'd0;
    end else begin
      if (cs_begin) begin
        started <= !is_busy;
      end else if (cs_end && ((st == WAIT) || (st == RESP))) begin
        started <= 1'b0;
      end
      if (shift_in || shift_out) begin
        n <= n + 10'd1;
      end else if (cs_begin) begin
        n <= 10'd0;
      end
    end
  end

  // ------------------------------------------------------------------ receive

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      crc_rx <= CRC_INIT;
    end else if (alarm_i) begin
      crc_rx <= CRC_INIT;
    end else if (shift_in) begin
      crc_rx <= crc_step(crc_rx, mosi);
    end else if (cs_begin) begin
      crc_rx <= CRC_INIT;
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_op   <= '0;
      rx_salt <= '0;
    end else if (shift_in) begin
      if (n < OPCODE_END) begin
        rx_op <= {rx_op[14:0], mosi};
      end else if (n < SALT_END) begin
        rx_salt <= {rx_salt[126:0], mosi};
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_pl <= '0;
    end else if (alarm_i || rx_clr_i) begin
      rx_pl <= '0;
    end else if (shift_in && (n >= SALT_END) && (n < PAYLOAD_END)) begin
      rx_pl <= {rx_pl[510:0], mosi};
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      go_o       <= 1'b0;
      frame_ok_o <= 1'b0;
    end else begin
      go_o <= request_done;
      if (alarm_i) begin
        frame_ok_o <= 1'b0;
      end else if (request_done) begin
        frame_ok_o <= (n == REQ_BITS) && (crc_rx == 32'd0);
      end
    end
  end

  // ----------------------------------------------------------------- transmit

  // tx with the merger's lane and status written into it. Byte 0 of lane 0 leaves
  // the chip first, right after the status.
  logic [527:0] tx_written;
  integer       lane;
  integer       octet;
  always_comb begin
    tx_written = tx;
    tx_written[527:512] = tx_status_i;
    for (lane = 0; lane < 8; lane = lane + 1) begin
      if (tx_idx_i == lane[2:0]) begin
        for (octet = 0; octet < 8; octet = octet + 1) begin
          tx_written[511-64*lane-8*octet-:8] = tx_lane_i[8*octet+:8];
        end
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tx <= DEAD_RESP;
    end else if (alarm_i) begin
      tx <= DEAD_RESP;
    end else if (is_busy && tx_we_i) begin
      tx <= tx_written;
    end else if (request_done || response_done) begin
      tx <= DEAD_RESP;
    end else if (shift_out && (n < TX_DATA_BITS)) begin
      tx <= {tx[526:0], 1'b0};
    end
  end

  // The CRC is computed while the data leaves, then shifted out itself.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      crc_tx <= CRC_INIT;
    end else if (alarm_i) begin
      crc_tx <= CRC_INIT;
    end else if (shift_out) begin
      crc_tx <= (n < TX_DATA_BITS) ? crc_step(crc_tx, tx[527]) : {crc_tx[30:0], 1'b0};
    end else if (cs_begin) begin
      crc_tx <= CRC_INIT;
    end
  end

  // ------------------------------------------------------------------ outputs

  assign busy_o    = is_busy;
  assign rdy_o     = !is_busy;
  assign rsp_o     = (st == RESP);
  assign miso_oe_o = !csn;
  assign opcode_o  = rx_op;

  // `started` keeps the pin at 0 for a transaction that began while busy.
  always_comb begin
    miso_o = 1'b0;
    if ((st == RESP) && !csn && started) begin
      if (alarm_i) begin
        if (n < RSP_BITS) begin
          miso_o = DEAD_FRAME[10'd559 - n];
        end
      end else if (n < TX_DATA_BITS) begin
        miso_o = tx[527];
      end else if (n < RSP_BITS) begin
        miso_o = crc_tx[31];
      end
    end
  end

  // The first byte on the wire is byte 0 of lane 0.
  genvar i;
  generate
    for (i = 0; i < 64; i = i + 1) begin : g_payload_bytes
      assign payload_o[8*i+:8] = rx_pl[511-8*i-:8];
    end
    for (i = 0; i < 16; i = i + 1) begin : g_salt_bytes
      assign salt_o[8*i+:8] = rx_salt[127-8*i-:8];
    end
  endgenerate

endmodule
