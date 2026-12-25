// SPDX-License-Identifier: Apache-2.0
//
// qed_pkg: the single source of every constant in the chip (spec section 3).
//
// Security rules
//   - The 14 codewords come from RM(1,4): any two differ in at least 8 bits, and
//     each is 8 bits away from all-zero and all-one. Do not invent new values.
//   - Refer to constants as qed_pkg::NAME. Never use `import` (Yosys rejects it
//     inside a module).
//
// Relied on by: T7 and T10 (lifecycle and opcode codes).
package qed_pkg;

  // Lifecycle states. Every other 16-bit value counts as dead.
  localparam logic [15:0] LC_EMPTY = 16'h5AA5;
  localparam logic [15:0] LC_OPER  = 16'h3CC3;
  localparam logic [15:0] LC_DEAD  = 16'h6996;

  // Opcodes, big-endian on the wire.
  localparam logic [15:0] OP_STATUS  = 16'h6969;
  localparam logic [15:0] OP_PROV    = 16'h6699;
  localparam logic [15:0] OP_EXTEND  = 16'h5A5A;
  localparam logic [15:0] OP_ATTEST  = 16'h55AA;
  localparam logic [15:0] OP_DERIVE  = 16'h3C3C;
  localparam logic [15:0] OP_RATCHET = 16'h33CC;
  localparam logic [15:0] OP_KILL    = 16'h0FF0;

  // Response status, big-endian on the wire.
  localparam logic [15:0] ST_OK       = 16'hA5A5;
  localparam logic [15:0] ST_REFUSED  = 16'hC3C3;
  localparam logic [15:0] ST_BADFRAME = 16'h9999;
  localparam logic [15:0] ST_DEAD     = 16'hF00F;

  // Ascon-CXOF128 initial value (NIST SP 800-232).
  localparam logic [63:0] ASCON_IV = 64'h0000080000cc0004;

  // Bytes "QED1", low byte first.
  localparam logic [31:0] VERSION = 32'h31444551;

  // Source of the 64-bit message lane X (spec 7.4, x_sel encoding).
  localparam logic [1:0] X_ZERO  = 2'd0;
  localparam logic [1:0] X_RX    = 2'd1;
  localparam logic [1:0] X_PCR   = 2'd2;
  localparam logic [1:0] X_INFO0 = 2'd3;

  // Source of the output registers o0/o1 (spec 7.4, o_sel encoding).
  localparam logic [2:0] O_ZERO  = 3'd0;
  localparam logic [2:0] O_F     = 3'd1;
  localparam logic [2:0] O_PCR   = 3'd2;
  localparam logic [2:0] O_INFO0 = 3'd3;
  localparam logic [2:0] O_INFO1 = 3'd4;
  localparam logic [2:0] O_RAW0  = 3'd5;
  localparam logic [2:0] O_RAW1  = 3'd6;

endpackage
