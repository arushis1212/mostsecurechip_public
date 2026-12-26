# QED-1 final specification

Evidence words: **PROVEN** (machine-checked, assumptions stated), **TESTED** (simulation), **ARGUED** (rationale), **IMPOSSIBLE HERE** (needs silicon, foundry IP or a lab).

This text is authoritative. If the RTL disagrees with it, that is a bug.

---

## 1. What the chip is

A CPU-less security element. It computes one masked keyed function `F` on a fixed schedule, in two disjoint copies. A merger releases a result only if both copies agree.

- It measures boot state (PCR), attests with symmetric tags, derives PCR-bound secrets, ratchets its attestation key and kills itself.
- It has **no** accept/deny decision on secret data, nonce, one-time key, signature, firmware, debug port, scan chain, configuration register, NVM port or masking bypass.

### Threat model

| In scope | Assumed | Out of scope |
|---|---|---|
| Any bits on SPI at any time | Provisioning happens on a trusted link and the host checks the key check value (KCV) | Matching faults in both copies; global clock or supply glitch that hits both alike |
| Timing on all pins | Root key is 256 uniform bits | Second-order, profiled or static power analysis; faults combined with leakage |
| First-order leakage in the glitch+transition probing model | Mask bits are uniform and independent | FIB, probing, laser imaging |
| Any number of faults inside one copy, or inside the shared logic | `F` is a PRF | Relay, bus sniffing of DERIVE output, interposers issuing EXTEND |
| Theft of a powered chip | Foundry builds the GDS | Denial of service |

---

## 2. Global rules for all engineers

1. **Language:** SystemVerilog that both the native Yosys `read_verilog -sv` and Verilator accept. No interfaces, structs or unpacked arrays on ports. **No `import`**: write `qed_pkg::NAME` (Yosys rejects `import` inside a module).
2. **Clock and reset:** one clock `clk`, rising edge. Internal `rst_n` is asynchronous-assert, active low. Every flop has an asynchronous reset.
3. **Bit order:** `[MSB:0]`. Lane `j` of a vector is `[64*j +: 64]`.
4. **Bytes to lanes:** little-endian. Byte `b` of a lane is `[8*b +: 8]`. Opcode, status and CRC are big-endian on the wire.
5. **Security registers** use `prim_reg` with an instance name starting `u_sec_`. Its internal flop vector is named `r`. Netlist scripts depend on these names.
6. `keep_hierarchy` goes on `prim_reg`, `prim_dom_and`, `prim_xor`, `ascon_lin`, `prim_ro` and `qed_copy`.
7. FSM registers not in `prim_reg` carry `(* fsm_encoding = "none" *)`.
8. **Formal:** no hierarchical references (Yosys turns them into undriven wires). Export `dbg_*` ports under `` `ifdef QED_FORMAL ``. Run `memory_map; opt -full` after `prep`, because Yosys turns constant `case` tables into ROMs whose contents are free during induction.
9. No `initial` blocks, delays or `$random` in `rtl/`.
10. Parameter `INV` = 0 in copy A and 1 in copy B. It is passed to every `prim_reg` in the copy.

---

## 3. Constants (`qed_pkg`)

All codewords are from RM(1,4): any two differ in at least 8 bits, and each differs from 0x0000 and 0xFFFF in 8 bits.

| Name | Value | Name | Value |
|---|---|---|---|
| LC_EMPTY | 16'h5AA5 | OP_STATUS | 16'h6969 |
| LC_OPER | 16'h3CC3 | OP_PROV | 16'h6699 |
| LC_DEAD | 16'h6996 | OP_EXTEND | 16'h5A5A |
| ST_OK | 16'hA5A5 | OP_ATTEST | 16'h55AA |
| ST_REFUSED | 16'hC3C3 | OP_DERIVE | 16'h3C3C |
| ST_BADFRAME | 16'h9999 | OP_RATCHET | 16'h33CC |
| ST_DEAD | 16'hF00F | OP_KILL | 16'h0FF0 |
| ASCON_IV | 64'h0000080000cc0004 | VERSION | 32'h31444551 (bytes "QED1") |

Budgets: 256 ATTEST per epoch, 4096 DERIVE per provisioning, last epoch 65535.

---

## 4. The function F

`F(label, K, X) = Ascon-CXOF128(M = K[32 bytes] || X[64 bytes], Z = label[7 bytes], L = 256 bits)`, per NIST SP 800-232.

The primitive follows NIST SP 800-232. The custom keyed mode is outside that approval. Its security level is a design target.

19 permutations of 12 rounds. Blocks are XORed into state word x0:

| Step `p` | Action before permutation `p` |
|---|---|
| 0 | Load state {IV, 0, 0, 0, 0} |
| 1 | x0 ^= 64'h38 (label length in bits) |
| 2 | x0 ^= label bytes 0-6, with 0x01 in byte 7 |
| 3-6 | x0 ^= K lanes 0-3 |
| 7-14 | x0 ^= X lanes 0-7 |
| 15 | x0 ^= 64'h01 (padding) |
| 16, 17, 18 | Read x0 as output lane 0, 1, 2 |
| 19 | Read x0 as output lane 3; no permutation |

### Key hierarchy and calls

`info0` = {dctr, actr, epoch, lc}, 16 bits each, with lc in bits [15:0].

| Command | Call c=0 | Call c=1 | Call c=2 |
|---|---|---|---|
| PROV | KA = F("QED1KA0", RK, 0) | KS = F("QED1KS0", RK, 0) | out = F("QED1KCV", RK, 0) |
| ATTEST | W = F("QED1VID", KA, vid \|\| 0) | W = F("QED1AOP", W, info0 \|\| 0) | out = F("QED1TAG", W, PCR \|\| challenge) |
| DERIVE | W = F("QED1CTX", KS, context \|\| 0) | W = F("QED1DIN", W, info \|\| 0) | out = F("QED1DRV", W, PCR \|\| 0) |
| RATCHET | dummy | dummy | KA = F("QED1RAT", KA, 0) |
| EXTEND | dummy | dummy | PCR = out = F("QED1PCR", 0, PCR \|\| measurement) |
| STATUS, KILL, refused, bad | dummy | dummy | dummy |

A dummy call is F("QED1NUL", 0, 0) with the result discarded. RK sits in register W during PROV. Every `|| 0` pads X to 64 bytes.

---

## 5. External interface

### Pins

| Pin | Dir | Meaning |
|---|---|---|
| clk, rst_n | in | 40 MHz target; reset active low |
| spi_sck_i, spi_csn_i, spi_mosi_i | in | SPI mode 0, MSB of each byte first |
| spi_miso_o, spi_miso_oe_o | out | Data; output enable = chip selected |
| rdy_o | out | 1 = a transaction may start |
| rsp_o | out | 1 = the next transaction reads a response |
| alert_p_o, alert_n_o | out | 0/1 = normal; 1/0 = DEAD; equal levels also mean alarm |

**Timing:** SCK at most clk/8, high and low at least 4 clk each. CSn low to first SCK rise at least 4 clk; CSn high at least 4 clk. Running at clk/4 returned responses shifted by one bit in simulation, so this is a hard limit.

### Request: exactly 86 bytes (688 bits)

| Bytes | Field |
|---|---|
| 0-1 | opcode |
| 2-17 | salt, goes only to the RNG |
| 18-81 | payload, 64 bytes |
| 82-85 | CRC-32 of bytes 0-81 |

### Response: exactly 70 bytes (560 bits)

| Bytes | Field |
|---|---|
| 0-1 | status |
| 2-65 | payload, 64 bytes; all zero unless status is OK |
| 66-69 | CRC-32 of bytes 0-65 |

**CRC-32:** polynomial 0x04C11DB7, initial value 0xFFFFFFFF, MSB first, no reflection, no final XOR. The check value of "123456789" is 0x0376E6E7. Running it over data plus CRC gives 0. It detects line errors only and is not a security check. **Do not replace the polynomial:** a CRC with a factor (x+1), such as CRC-16-CCITT, exposes a parity bit of the root key.

### Payloads

| Command | Request payload | Response payload bytes 0-31 |
|---|---|---|
| STATUS | ignored | PCR |
| PROV | bytes 0-31 = K0; bytes 32-63 = K1 rotated (below) | KCV |
| EXTEND | 0-31 measurement; rest ignored | new PCR |
| ATTEST | 0-15 verifier ID; 16-47 challenge; rest ignored | tag |
| DERIVE | 0-15 context; 16-47 info; rest ignored | derived secret |
| RATCHET, KILL | ignored | zero |

For every OK response:
- Bytes 32-39 = lc, epoch, actr, dctr, each 16 bits, low byte first.
- Bytes 40-43 = "QED1". Byte 44 = 1 if the RNG was ready. Bytes 45-47 = 0.
- Bytes 48-63 = 128 raw entropy bits if lc is EMPTY (STATUS only in practice), else 0.

**K1 rotation (mandatory).** RK = K0 xor K1. On the wire, `payload[32 + 8j + b] = K1[8j + ((b+1) mod 8)]` for j = 0..3, b = 0..7. The chip undoes it with wiring. It ensures that no lane mux bit sees both shares of one root bit.

### Command rules

| Command | Allowed when | State change at acceptance |
|---|---|---|
| STATUS | lc is not DEAD | none |
| PROV | EMPTY, rng_ok | lc = OPER |
| EXTEND | OPER, rng_ok | none |
| ATTEST | OPER, rng_ok, actr < 256 | actr + 1 (the new value is used and shown) |
| DERIVE | OPER, rng_ok, dctr < 4096 | dctr + 1 |
| RATCHET | OPER, rng_ok, epoch != 0xFFFF | epoch + 1, actr = 0 |
| KILL | lc is not DEAD | lc = DEAD |

**Status priority:** DEAD, then BADFRAME (wrong length or CRC), then REFUSED (unknown or not allowed), then OK. KILL answers DEAD with a zero payload. All outcomes take the same time.

**Host rules**
1. After a request, wait for `rsp_o = 1`, then read. Any transaction in that state, even a short one, consumes the response.
2. The provisioner must compare KCV with its own model.
3. The provisioner gives each verifier `Kv = F("QED1VID", KA_epoch, vid || 0)`.

---

## 6. Block structure

```
 SPI pins -> spi_frame --go,opcode,frame_ok,payload--> [skew 0] -> qed_copy A (INV=0) --+
                 | salt                                                                 v
                 +------> rng_top --z,rng_ok,rng_fail-> [skew 3] -> qed_copy B (INV=1) -> qed_merge -> spi_frame -> pins
                                                                        ^      alarm        |
                                                                        +-------------------+
 qed_copy = qed_ctl (no data input) + qed_dp (ascon_dom, key registers, PCR, output registers)
```

**Skew.** Copy B gets `go`, `rng_ok`, `rng_fail` and `z` through 3-stage delay lines. `opcode`, `frame_ok`, `payload` and `raw` are static while busy and go to both copies directly. `alarm` is not delayed.

### Fixed timeline

Position `(c, p, s)`: c = 0..2, p = 0..19, s = 0..24, counting s fastest. One command is 3 x 20 x 25 = **1500 cycles**. `spi_frame` holds `rdy_o` low for exactly **1536 cycles** using its own timer, whatever the copies do.

In each step: s = 0 absorbs; odd s captures the DOM gadgets; even s from 2 to 24 updates the state (12 rounds of 2 cycles).

---

## 7. Module specifications

### 7.1 Primitives (`rtl/prims.sv`)

```
module prim_reg #(int W=1, bit INV=0, logic [W-1:0] RST='0)
  (input clk, rst_n, input [W-1:0] d, output [W-1:0] q);
  // r resets to RST ^ {W{INV}}, loads d ^ {W{INV}}; q = r ^ {W{INV}}
module prim_dom_and (input clk, rst_n, en, a0, a1, b0, b1, z, output q0, q1);
  // when en: i0<=a0&b0; c0<=(a0&b1)^z; i1<=a1&b1; c1<=(a1&b0)^z;  q0=i0^c0; q1=i1^c1. Holds otherwise.
module prim_xor #(int W=64) (input [W-1:0] a, b, output [W-1:0] y);
module prim_dly #(int W=1, int N=3) (input clk, rst_n, input [W-1:0] d, output [W-1:0] q); // N flops
module prim_sync2 #(bit RST=0) (input clk, rst_n, d, output q);
module prim_rst_sync (input clk, rst_n_i, output rst_n_o); // async assert; 2 flops to release
```

The internal reset comes from a flop, so a runt pulse on the pin gives a full-cycle internal reset (ARGUED).

### 7.2 `ascon_lin #(bit D0=1)`

```
(input [319:0] t, input [7:0] rc, output [319:0] y)
```

Combinational, one share. State words are packed {x4,x3,x2,x1,x0}. `ror` is rotate right.

1. a0=t0^t4, a1=t1^t0, a2=t2 (inverted if D0), a3=t3^t2, a4=t4
2. b0=a0^ror(a0,19)^ror(a0,28); b1=a1^ror(a1,61)^ror(a1,39); b2=a2^ror(a2,1)^ror(a2,6), then ^rc if D0; b3=a3^ror(a3,10)^ror(a3,17); b4=a4^ror(a4,7)^ror(a4,41)
3. y = {b4^b3, b3, b2^b1, b1, b0^b4}

The output already includes the next round's input affine layer and constant. This **y-form** state register is the glitch barrier. Do not move it.

### 7.3 `ascon_dom #(bit INV=0)`

```
(input clk, rst_n, clr0_i, clr1_i, init_i, absorb_i, dom_en_i, round_en_i,
 input [7:0] rc_i, input [63:0] d0_i, d1_i, input [159:0] z_i, output [63:0] f0_o, f1_o)
```

- State shares `u_sec_s0`, `u_sec_s1`: 320 bits each, y-form.
- **s0 next, in priority order:** clr0 -> 0; init -> y0 = ASCON_IV, y2 = rc_i, others 0; absorb -> s0 with y0 ^= d0_i and y2 ^= rc_i; round_en -> ascon_lin #(1)(t0, rc_i); else hold.
- **s1 next:** clr1 -> 0; init -> 0; absorb -> y0 ^= d1_i; round_en -> ascon_lin #(0)(t1, 0); else hold.
- **Gadgets:** for word i and bit j, X=64i+j, A=64((i+1) mod 5)+j, B=64((i+2) mod 5)+j: `prim_dom_and` with a0 = ~s0[A], a1 = s1[A], b0 = s0[B], b1 = s1[B], z = zbuf[X], en = dom_en_i. Then t0[X] = s0[X]^q0 and t1[X] = s1[X]^q1.
- **Mask buffer:** zbuf = {zhi, zlo}, 160 bits each. Each clock: if dom_en_i then zlo <= z_i, else zhi <= z_i. Every capture therefore uses 320 bits that no earlier capture used.
- **Output x0, per share:** f0_o = y0^y4^y3 of s0; f1_o is the same for s1.

### 7.4 `qed_ctl #(bit INV=0)`

```
(input clk, rst_n, go_i, input [15:0] opcode_i, input frame_ok_i, rng_ok_i, rng_fail_i, alarm_i,
 output init_o, absorb_o, dom_en_o, round_en_o, output [7:0] rc_o, output aclr0_o, aclr1_o,
 output [63:0] pconst_o, output [1:0] x_sel_o, output [2:0] x_idx_o,
 output k_ka_o, k_ks_o, k_w_o, ka_in_o, ks_in_o, w_in_o, rk_load_o,
 output w_clr0_o, w_clr1_o, wipe0_o, wipe1_o, pcr_rot_o, pcr_in_o, o_load_o, o_clr_o, output [2:0] o_sel_o,
 output [63:0] info0_o, info1_o, output rel_stb_o, output [2:0] rel_idx_o,
 output [15:0] status_o, output dead_o, rx_clr_o)
```

It has no data input. That is a theorem, so never add one.

**Registers (all `prim_reg`; reset in brackets):** lc [EMPTY], epoch, actr, dctr, cmd [0], status [ST_DEAD], and a 15-bit bundle {rok, dead_q, busy, c, p, s} [0].

**Next state**
- `dead = !(lc==EMPTY || lc==OPER)`, so every illegal code is dead. `dead_q` <= dead.
- Accept when `go_i && !busy`: busy=1, position (0,0,0), rok=rng_ok_i. Apply the section 5 rules. cmd = opcode if allowed, else 0. Counters and lc change in this same cycle.
- `go_i` while busy is ignored.
- While busy, the position advances by one each cycle. After (2,19,24), busy=0 and cmd=0.
- If dead, alarm_i, rng_fail_i, s>24, p>19 or c==3: lc <= DEAD.
- If dead, or the next lc is DEAD: cmd <= 0 and status <= ST_DEAD. The position counter keeps running, so timing never changes.

**Combinational outputs.** All require busy unless noted. "last" means c=2, p=19.

| Output | Value |
|---|---|
| init | s=0, p=0 |
| absorb | s=0, p=1..18 |
| dom_en | dead (busy or not), or s odd and (p<=18 or s=3) |
| round_en | s even, s!=0, p<=18 |
| rc | s=0: F0; 2: E1; 4: D2; 6: C3; 8: B4; 10: A5; 12: 96; 14: 87; 16: 78; 18: 69; 20: 5A; 22: 4B; else 00 (hex) |
| wipe0 / wipe1 | dead / dead_q (busy or not) |
| aclr0 / aclr1 | wipe0 or (p=19, s=1) / wipe1 or (p=19, s=2) |
| pconst | p=1: 0x38; p=2: label lane; p=15: 0x01; else 0 |
| k_ka, k_ks, k_w | s=0, p=3..6, when the call's key is KA, KS or W |
| x_sel, x_idx | p=7..14, lane xi = p-7; see next table |
| ka_in, ks_in, w_in | s=0, p=16..19, when the call's destination is KA, KS or W |
| rk_load | PROV, position (0,0,0) |
| w_clr0 / w_clr1 | wipe0 or (last, s=8) / wipe1 or (last, s=9) |
| o_load | s=0, c=2, p=12..19 |
| o_sel | 0 if cmd=0 or dead. p=12: INFO0; 13: INFO1; 14: RAW0 and 15: RAW1 if lc is EMPTY, else ZERO; p=16..19: F for PROV, EXTEND, ATTEST, DERIVE; PCR for STATUS; else ZERO |
| o_clr | wipe0 or (last, s=8) |
| pcr_rot | s=0 and (x_sel=PCR, or STATUS with c=2 and p=16..19) |
| pcr_in | EXTEND, c=2, p=16..19, s=1 |
| rel_stb, rel_idx | s=1, c=2, p=12..19; rel_idx = p[2:0], giving lanes 4,5,6,7,0,1,2,3 |
| rx_clr | (last, s=8), or PROV at (0,0,8) |
| info0 / info1 | {dctr, actr, epoch, lc} / {31'b0, rok, VERSION} |

Encodings: x_sel 0 ZERO, 1 RX, 2 PCR, 3 INFO0. o_sel 0 ZERO, 1 F, 2 PCR, 3 INFO0, 4 INFO1, 5 RAW0, 6 RAW1.

| Call | X lanes 0-7 |
|---|---|
| ATTEST c=0, DERIVE c=0 | RX0, RX1, then zero |
| ATTEST c=1 | INFO0, then zero |
| ATTEST c=2 | PCR (4 lanes), RX2-RX5 |
| DERIVE c=1 | RX2-RX5, then zero |
| DERIVE c=2 | PCR (4 lanes), then zero |
| EXTEND c=2 | PCR (4 lanes), RX0-RX3 |
| all others | zero |

### 7.5 `qed_dp #(bit INV=0)`

Its inputs are the control outputs of 7.4 with suffix `_i` (not `rel_*`, `status`, `dead`, `rx_clr`), plus `clk, rst_n, payload_i[511:0], raw_i[127:0], z_i[159:0]`. Its only output is `lane_o[63:0]`.

- **Registers (`prim_reg`):** u_sec_ka0/ka1, ks0/ks1, w0/w1 (256 bits each), pcr (256), o0/o1 (64 each).
- **KA, KS share n next:** wipe_n -> 0; k_* -> rotate {r[63:0], r[255:64]}; *_in -> {f_n, r[255:64]}; else hold.
- **W share n next:** w_clr_n -> 0; k_w -> rotate; w_in -> {f_n, r[255:64]}; rk_load -> w0 = payload[255:0], or w1 lane j = {P[55:0], P[63:56]} with P = payload lane 4+j; else hold.
- **PCR next:** wipe0 -> 0; pcr_rot -> rotate; pcr_in -> {lane_o, pcr[255:64]}; else hold.
- **o0, o1 next:** o_clr -> 0; o_load -> F: o0=f0, o1=f1; any other source: o0=value, o1=0; else hold.
- **RX lane mux:** x_idx 0-5 selects payload lanes 0-5; 6 and 7 give 0.
- **Absorb inputs:** d0 = pconst ^ X ^ selected key lane, share 0. d1 = selected key lane, share 1.
- `lane_o` = `prim_xor u_sec_declass(o0, o1)`. **This is the only place in a copy where shares meet.**
- Write share 0 and share 1 logic in separate `always_comb` blocks. No signal may use both, except the declass XOR.

### 7.6 `qed_copy #(bit INV=0)` (keep_hierarchy)

```
(input clk, rst_n, go_i, input [15:0] opcode_i, input frame_ok_i, rng_ok_i, rng_fail_i, alarm_i,
 input [511:0] payload_i, input [127:0] raw_i, input [159:0] z_i,
 output rel_stb_o, output [2:0] rel_idx_o, output [63:0] lane_o, output [15:0] status_o, output dead_o, rx_clr_o)
```

Wiring only: `u_ctl`, `u_dp`, `u_dp.u_ascon`.

### 7.7 `qed_merge`

```
(input clk, rst_n, a_stb_i, input [2:0] a_idx_i, input [63:0] a_lane_i, input [15:0] a_status_i, input a_dead_i,
 input b_stb_i, input [2:0] b_idx_i, input [63:0] b_lane_i, input [15:0] b_status_i, input b_dead_i,
 output we_o, output [2:0] idx_o, output [63:0] lane_o, output [15:0] status_o,
 output alarm_a_o, alarm_b_o, alarm_s_o, alert_p_o, alert_n_o)
```

1. Delay {a_stb, a_idx} by 3 cycles to get {ad_stb, ad_idx}.
2. **Stage 1:** v <= b_stb & ad_stb & (ad_idx==b_idx). mis <= (b_stb != ad_stb) | (b_stb & ad_idx!=b_idx). ra, rb <= lanes when b_stb, else 0. Also register both status words and b_idx. Copy A holds its lane for 25 cycles, so no lane delay is needed.
3. eq = (ra==rb) & (sa==sb). fail = mis | (v & !eq) | a_dead | b_dead. open = v & eq & !fail & !alarm_s.
4. **Stage 2:** we <= open; idx, lane and status <= (A and B, bitwise) masked with open, else 0.
5. Three alarm registers and alert_p are set by fail and cleared only by reset. alert_n is the inverse of alert_p.
6. Put each alarm and alert register in its own `prim_reg`, otherwise Yosys merges them.

KILL therefore also raises the alert: alert means DEAD.

### 7.8 `spi_frame`

```
(input clk, rst_n, sck_i, csn_i, mosi_i, output miso_o, miso_oe_o, rdy_o, rsp_o,
 output go_o, busy_o, output [15:0] opcode_o, output frame_ok_o, output [127:0] salt_o, output [511:0] payload_o,
 input rx_clr_i, tx_we_i, input [2:0] tx_idx_i, input [63:0] tx_lane_i, input [15:0] tx_status_i, input alarm_i)
```

- Each input passes a `prim_sync2` (csn resets to 1) and then edge detection.
- **Three separate receive shift registers**, each fed only by mosi: opcode (bits 0-15), salt (16-143), payload (144-655). **Never chain them.** Separate CRC registers for receive and transmit. Without both rules, key bytes gain a structural path to the RNG and control unit.
- States: WAIT=0, BUSY=1, RESP=2, and code 3 goes to BUSY.
- **CSn falling:** bit count = 0, both CRCs = all ones, `started` = (state != BUSY). A transaction begun while BUSY is ignored completely.
- **WAIT:** shift on each SCK rise; the count saturates at 689. On CSn rise with started and count>0: frame_ok = (count==688 && crc_rx==0), pulse go_o for one cycle, clear the timer, set the transmit buffer to {ST_DEAD, zeros}, go to BUSY. A count of 0 is ignored.
- **BUSY:** the timer counts 0..1535, then RESP. tx_we_i writes a lane and the status. alarm_i forces the buffer to {ST_DEAD, zeros} and overrides writes.
- **RESP:** miso shows buffer bits 0-527, then the CRC, then 0. Advance on SCK fall. CSn rise with started clears the buffer to {ST_DEAD, zeros} and returns to WAIT.
- In all states alarm_i takes priority. While asserted, an active response selects the corresponding bit of the fixed DEAD frame (status F00F, zero data, CRC AA20943D). The next edge clears the RX payload and frame validity, restores the default TX buffer and resets both CRCs. The busy timer and bit counter retain their normal schedule.
- rx_clr_i zeroes the payload register only. miso_o is 0 outside RESP.

The default content is DEAD, so OK must be written positively.

### 7.9 RNG

```
rng_top #(int SAMPLE_DIV=64) (input clk, rst_n, go_i, busy_i, input [127:0] salt_i,
   output [159:0] z_o, output ok_o, fail_o, output [127:0] raw_o)
rng_src     (input clk, rst_n, sample_i, output raw_o, raw_vld_o)
rng_health  (input clk, rst_n, raw_i, raw_vld_i, output started_o, fail_o)
rng_cond    (input clk, rst_n, raw_i, raw_vld_i, started_i, go_i, input [127:0] salt_i,
   output inj_o, output [2:0] inj_idx_o, output [63:0] inj_word_o, output ok_o)
rng_trivium (input clk, rst_n, inj_i, input [2:0] inj_idx_i, input [63:0] inj_word_i, output [159:0] z_o, output stuck_o)
```

- **rng_src:** one raw bit per sample. Default view: 31-bit LFSR model for simulation and formal. With `QED_RO` defined: eight `prim_ro #(N)`, N = 11, 13, 17, 19, 23, 29, 31, 37, each through `prim_sync2`, then XORed.
- **prim_ro #(int N) (input en, output y):** one sky130_fd_sc_hd__nand2_1 and N-1 sky130_fd_sc_hd__inv_2 in a loop. `en` is the internal reset.
- **rng_health:** always on, no enable. Repetition test fails at a run of 135. Proportion test: in each window of 1024, fail if either the first bit's value or its opposite occurs 915 times or more. (Assumed min-entropy 0.3 per bit, false alarm 2^-40.) started_o goes high after one clean window. fail_o is sticky.
- **rng_cond:** an unmasked Ascon-p[12] sponge, one round per cycle, rate 64, initial x0 = 64'h31474E5231444551 ("QED1RNG1"), other words 0. After started: absorb 20 blocks of 64 raw bits, run the squeeze program, then set ok_o. On each go_i: absorb salt[63:0], salt[127:64], then the squeeze program. In idle, keep absorbing full raw blocks.
  - Squeeze program: five times, output x0 as inj_word with idx 0..4, then permute.
- **rng_trivium:** 288-bit state, standard Trivium step, 160 steps per clock, z_o registered, z_o[0] = first bit. Injection XORs the word into the next state at [64*idx +: 64]; idx 4 uses the low 32 bits. The state resets to 0. stuck_o = new z equals old z.
- **rng_top:** fail_o = sticky(health fail, or stuck while ok). raw_o is a 128-bit shift register of raw bits that freezes while busy_i.

Startup takes (1024+1280) x 64 = 147,456 cycles, about 3.7 ms at 40 MHz. Simulations use SAMPLE_DIV=2.

The RNG affects masking only. No response depends on it, except the ready flag and the raw bits shown in EMPTY.

### 7.10 `qed_top #(int SAMPLE_DIV=64)`

Ports are the pins in section 5. Instances: `u_rs`, `u_ra`, `u_rb` (reset for shared logic, A and B), `u_spi`, `u_rng`, `u_dly` (prim_dly #(163,3) on {go, rng_ok, rng_fail, z}), `u_a`, `u_b`, `u_m`. The payload clear is `a_rx_clr | b_rx_clr`.

---

## 8. Error behaviour

| Event | Result |
|---|---|
| Bad length, CRC or opcode, or not allowed | Same 1536 cycles, zero payload, no state change |
| Copies disagree, or strobes misalign | Alarm; both copies DEAD; response is DEAD with zeros |
| Illegal lifecycle or counter code | That copy goes DEAD, then alarm |
| RNG health failure or stuck masks | Both copies DEAD |
| DEAD | Wipe held; every command answers DEAD; only reset leaves it |
| Reset | EMPTY; no keys, PCR or counters survive |

**Late alarm:** a response already in progress may contain a prefix sent before detection. The host must discard it. Check both alert pins independently of the CRC.

**Wipe timing after `alarm_i` rises:** edge 1: lc = DEAD. Edge 2: all share-0 registers, PCR and outputs are zero. Edge 3: all share-1 registers are zero. Edge 4: gadget registers hold only mask bits.

---

## 9. Test vectors

These come from the Python model. Its hash matches the SP 800-232 Table 12 state and the published CXOF128 vectors 1 and 35 (first 63 hex digits of each compared).

- F("QED1NUL", 0, 0) = `a141d926f5ee72fa6df210aa213b3ab80cec8265ac962ddaa3f945520a2ca98b`
- F("QED1TAG", 00..1f, 00..3f) = `ec6c54bd34c15eff66b763558643e5acb109864c2d080903b786d052d4c7d765`

Sequence with salt 0 and RK = 00 01 .. 1f:
- K1[i] = (7i+3) mod 256, K0 = RK xor K1.
- K1 on the wire = `0a11181f262d3403424950575e656c3b7a81888f969da473b2b9c0c7ced5dcab`; request CRC `ff642214`.

| Step | Response bytes 0-31 | Bytes 32-39 | CRC |
|---|---|---|---|
| PROV | `585f9d2184651b24ab53b90af1af6f11e0a797287a0cc282fc6d06bbe7c32aaa` | `c33c000000000000` | `3a96f883` |
| EXTEND, 32 x 11 | `a8bb8d61bd57f715ab021365e8a4d712d5f1861c2a535a3e806f13bb2a9be19e` | `c33c000000000000` | `9c986f21` |
| ATTEST, vid 40..4f, challenge 32 x 22 | `4078d9510193aaddbb285b08f94fd90e4e12a948c1d82d46136b6af96b4a8274` | `c33c000001000000` | `a6690875` |
| DERIVE, context 60..6f, info 32 x 33 | `990158e975c53c58120ddedff8393ba6e48b0bde88a09e107bd5df82f63795bc` | `c33c000001000100` | `b00cad15` |
| RATCHET | zeros | `c33c010000000100` | `580e5c27` |
| ATTEST, same inputs | `75604e5ec46e8306527c3b7f7b05417649478dbad8e132543fda6e4647485641` | `c33c010001000100` | `0454700c` |
| STATUS | PCR as after EXTEND | `c33c010001000100` | `34cd72bc` |
| KILL | zeros, status F00F | zeros | `aa20943d` |

---

## 10. Theorems

Each needs its assumptions, tool, netlist hash, reachability check and at least one mutant that fails. An UNKNOWN result is not a failing mutant: give the harness a start state (assume the invariants at step 0) so that the bug gives a real counterexample.

| ID | Statement | Method | Prototype status |
|---|---|---|---|
| T1 | No key, state, output or payload bit is in the fan-in of any control register, with the alarm bit cut | Graph | Holds on mapped netlist |
| T2 | rdy_o is low for exactly 1536 cycles after every go | Induction on spi_frame | Simulated only |
| T3 | Masked copy equals an unmasked reference for all shares, masks, inputs and commands | 1- to 3-step induction with the real control unit | Closed, about 50 s, both polarities |
| T4 | With the 2 x 64 declass outputs cut, no secret register reaches a pin | Graph | Holds |
| T5 | First-order glitch+transition side conditions S1-S5 below | Netlist script plus paper lemma | Conditions hold on RTL-mapped netlist |
| T6 | Copies share no logic; if either copy is arbitrary, a released lane equals the other copy's strobed lane, else zero | Graph plus induction | Merger closed; copies disjoint |
| T7 | Lifecycle only moves forward; budgets hold; (epoch, actr) never goes back; alarm gives DEAD next cycle | Induction | Closed, both polarities |
| T8 | Wipe timing in section 8 | Induction | To do; end state seen in fault runs |
| T9 | No secret or payload register reaches the RNG | Graph | Holds |
| T10 | No keyed command is accepted unless rng_ok | Induction | To do |
| T11 | Any command after any other gives the model's result | Corollary of T3 and full rewrite of W and state | To do |
| T12 | Post-route netlist equals RTL, block by block | Combinational equivalence with name-matched flops | To do |
| T13 | Final netlist has no scan flops and every expected `u_sec_` flop | Audit | To do |
| T14 | CRC register plus incoming bit is independent of RK at every step of key load | GF(2) rank | Holds (rank 33 during load, 32 at the end) |

**S1-S5**
- **S1:** each net's register-bounded cone is one of: single domain; one gadget {a0, b1, z} with different bit indices; payload bits with disjoint key indices; the declass XOR and its public users.
- **S2:** each mask bit serves one gadget per capture and is never used in a later capture.
- **S3:** each cross-domain register feeds one domain.
- **S4:** the linear layer has rank 320.
- **S5:** for every gadget g with operands a, b, the vectors {row_a, row_b, row_g, e_g} are independent.

**Unverified fault hypothesis for review only:** "Any number of faults confined to one copy, or confined to the shared logic, cannot make the pins depend on keys beyond the outputs of F. They can corrupt or suppress a response, and each fault attempt reveals whether it was detected." T3, T4 and T9 alone do not demonstrate this hypothesis for arbitrary physical faults.

---

## 11. Leakage and fault evidence

1. **Exhaustive** glitch-extended check of one S-box (all secrets, shares and masks).
2. **Netlist cone audit** (S1-S5) after synthesis and again after routing. Negative control: remove the K1 rotation; the prototype then reports 420 bad nets.
3. **Delay-annotated t-test** on the `ascon_dom` netlist over 3 rounds, at least 50,000 traces per class, with a masks-off control that must exceed |t| = 4.5. Zero-delay toggle counts are a regression test only and must not be shown as leakage evidence.
4. **PROLEAD** on `ascon_dom`: attempt it in the arm64 container. If it does not build, say so and claim nothing from it.
5. **Fault campaign** on the final netlist: at least 10,000 random single flips in copy A or B. Allowed outcomes: the correct response, or DEAD with all key registers zero.

---

## 12. Physical implementation

| Item | Value |
|---|---|
| Measured mapped area | 607,201 um2, 11,712 flops, about 66,000 cells (tt library, behavioural RNG source, no layout) |
| Library, flow | sky130A, sky130_fd_sc_hd, LibreLane 3.1.1 pinned by digest |
| Clock | 25 ns |
| Core utilization | 40%, about 1.25 x 1.25 mm |
| SRAM, scan, pads, met5 shield | none |

- SYNTH_ABC_DFF false. PL_RESIZER_SETUP_BUFFER_REMOVAL and PL_RESIZER_SETUP_GATE_CLONING false.
- RSZ_DONT_TOUCH_RX matches only the ring oscillators. Buffering and sizing do not change register-bounded cones, and the cone audit is rerun after routing.
- All `*_VIOLATION_CORNERS` = `*`. A script fails the build on any nonzero DRC, LVS, antenna, XOR, setup, hold, slew or cap metric.
- False paths: the three SPI inputs, rst_n, and ring outputs to their first synchroniser flop.

**The GDS claim is limited to:** "passes the open signoff checks in the published metrics file".

---

## 13. Build order and gates

1. **Prims, ascon_lin, ascon_dom, Python model.** Gate: vectors, T3 for one round, exhaustive S-box. In parallel, put one ring oscillator and one duplicated `prim_reg` pair through LibreLane. Gate: both survive.
2. **qed_ctl, qed_dp, qed_copy.** Gate: T3, T7, T8, T10 and cone audit.
3. **spi_frame, qed_merge, rng_*, qed_top.** Gate: section 9 vectors, random sequences, T1, T2, T4, T6, T9.
4. **First full layout** with the behavioural source replaced by the rings. Gate: clean metrics.
5. **Post-route checks:** T1, T4, T5, T6, T9, T12, T13, fault campaign, t-test.
6. **Claims document** listing every theorem, bound and gap.

**If time runs out**, cut in this order: PROLEAD, post-route t-test, ring oscillators (then state that the layout has no entropy source and must not be fabricated as is). Never cut the second copy, masking, T3, T4, T5, T6 or T12.

---

## 14. Limits to state on the front page

- **No secret survives power-off.** The open sky130 PDK has no known OTP, eFuse or flash macro. A trusted host must provision after every reset.
- Nothing was measured on silicon. Entropy, power/EM leakage, glitch and laser resistance are unproven.
- Masking is first order. The step from S1-S5 to security over all rounds is a paper lemma that needs independent review.
- Matching faults in both copies are not covered. Skew and inverted storage only make them harder (ARGUED).
- Symmetric only: a verifier can forge tags for itself. No public-key identity.
- Root key and DERIVE results cross SPI in clear.
- An attacker can provision an EMPTY chip with a known key and use it for profiling.
- A false alarm, brown-out or hostile KILL destroys the keys.
- No patching, scan or debug. A comparator defect from manufacturing could go unnoticed.
- "Unhackable" is false for this chip and for every chip.
