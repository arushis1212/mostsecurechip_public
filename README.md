# QED-1

An open-source security chip that is designed around what can be proven about it.

> **In development.** QED-1 has passed RTL simulation, formal checks of fourteen core properties and initial wiring checks. A separate board interlock has also passed digital tests. **The third routed core passed extracted timing at 40 MHz, electrical limits and antenna checks.** Physical testing and independent review are still ahead. The chip has never been manufactured and is not ready for use.

## The idea

QED-1 uses fixed-function logic to limit the number of security decisions the chip makes. Its design goals are listed below.

| Usual weak point | What QED-1 does |
|---|---|
| Firmware bugs | No CPU and no firmware. Seven fixed commands in hardware |
| Glitching an accept/reject check | No such check on secret data. A device in the wrong state derives a *different key*, not a refusal |
| Nonce or one-time-key reuse | Uses neither |
| Timing leaks | Every command, legal or not, takes the same number of cycles |
| Fault injection | Two separate copies compute everything; a result leaves only if both agree, and a mismatch wipes the keys |
| Power analysis | Two-share masking with registered nonlinear operations. Leakage resistance remains unverified |
| Debug and scan access | None exists |

```mermaid
flowchart LR
  H[Host] <-->|SPI| F[Framing]
  F --> A[Copy A]
  F -->|3 cycles later| B[Copy B, inverted storage]
  R[Random masks + health tests] --> A
  R --> B
  A --> M{Both agree?}
  B --> M
  M -->|yes| F
  M -->|no| W[Wipe keys, dead until reset]
```

It can measure boot state, attest it with symmetric tags, derive secrets bound to that state, ratchet its attestation key forward, and destroy its keys. The only cryptographic primitive is Ascon (NIST SP 800-232), used in a custom keyed mode that NIST has not approved.

## What it cannot do

- **Keep a secret without power.** The open sky130 process kit has no known secure non-volatile memory, so a trusted host must load the key after every reset.
- **Show anything about real silicon.** Entropy, power and EM leakage, and resistance to glitching and lasers all need a manufactured chip and a lab.
- **Resist identical faults in both copies**, second-order power analysis, or microprobing.
- **Sign with a public key.** Verifiers share a symmetric key with the device.
- **Be patched.** A logic flaw is permanent.

Read the [threat assessment](docs/THREATS.md) for DRAM disturbance, supply faults and system assumptions. The [specification](docs/SPEC.md) contains the interface, module contracts and theorem targets.

## What has been checked

The [full public regression](evidence/regress_full.json) passed 36 of 36
jobs at the recorded commit. The suite includes five simulation jobs, fifteen
formal checks and sixteen groups of planted errors. Each of the twenty
planted errors had to cause an explicit assertion failure.

| Check | Result |
|---|---|
| Ascon-CXOF128 model against the official vectors | All 1,089 match |
| Full chip against the software model, over SPI | All 1,404 commands matched across 18 sessions, including the 256-use attestation limit and recovery after a ratchet. Raw entropy bytes were excluded from model comparison. All frame CRCs were checked |
| SPI busy interval from go until ready, unless reset | Exactly 1,536 cycles by induction |
| Keyed commands require RNG readiness at acceptance | Proven by induction for both register polarities |
| RNG health test | 20,138 simulated cycles covering the repetition and proportion cutoffs, invalid samples, startup and sticky failure |
| Masked data path equals an unmasked reference, for all shares, masks, inputs and commands | Proven (k-induction, two solvers) |
| Lifecycle and use counters only move forward; an alarm kills the chip on the next cycle | Proven (k-induction, two solvers) |
| The merger releases a value only when both copies agree | Proven (k-induction, two solvers) |
| [Core wipe after alarm or RNG failure](docs/WIPE.md) | Four clock edges, arbitrary initial state, both polarities, two solvers |
| Shared buffer wipe | Late alarm overrides MISO immediately in RTL and clears both payload buffers and CRCs on the next edge |
| Counter boundaries | Exact acceptance, refusal and updates checked at all 16-bit counter values for ATTEST, DERIVE and RATCHET in OPER |
| RX checksum | One-step RTL recurrence and [single-position independence](docs/NETLIST_CHECKS.md) checked for valid provisioning |
| Idle state between commands | Induction verifies that live idle copies have cleared both working-key, permutation and output shares |
| Controller limits | 69,637 commands on both polarities, including refusal after 4,096 derivations and after epoch 65,535 |
| Mask scheduling | One-step proof checks half-buffer updates and spacing of live captures. [Mapped checks](docs/NETLIST_CHECKS.md) cover mask wiring, share destinations and linear layer ranks |
| [System alarm propagation](docs/WIPE.md) | Both copies DEAD and SPI storage cleared within three edges of sampled RNG failure. The composed bound to mask-only gadget storage is six edges |
| [Asynchronous reset](docs/WIPE.md) | Checked reset values and control sources for 9,430 selected bits in the oscillator mapping, including copy B’s inverted storage |
| [Optional external interlock](board/README.md) | Simulated monitor trips inhibited output and reset both copies with the core clock stopped. A fresh restart was required. External sensors and hardware remain unverified |
| Command schedule | Induction checks command selection, status, the 1,500-cycle internal schedule, data selections, release and clearing against an independent countdown and call table for both polarities |
| Request alignment | Both controllers follow the SPI timer by induction. Copy A starts at timer 0 and copy B at 3. The frame stays stable through both provisioning loads unless reset or alarm interrupts it |
| Planted errors | All 20 formal negative controls caught |

The [pre-layout wiring checks](docs/NETLIST_CHECKS.md) passed on both the simulated-source and eight-oscillator sky130 mappings. They checked paths to the controllers, output pins and RNG, the inputs to both copies, and the survival of 7,907 security register bits. All five negative controls were detected. The [routed wiring check](docs/NETLIST_CHECKS.md#carrying-structural-checks-through-routing) confirmed that those logical dependencies survived physical optimization of the first layout.

ABC matched the [elaborated RTL and the serialized layout input](docs/NETLIST_CHECKS.md) at 11,698 flip-flops. The [clock-tree checkpoint](pnr/README.md) retained the mapped connectivity after buffer insertion. The same comparison passed after routing and filler insertion. A [direct comparison](docs/NETLIST_CHECKS.md#direct-routed-comparison) matched the first routed layout to the elaborated RTL. It assumes ideal digital cells and the recorded toolchain.

The [first extracted timing report](pnr/README.md) supersedes the nominal global-routing estimate. Worst setup slack was −6.259 ns at the slowest checked corner. Hold and fanout passed all nine corners. Slew and capacitance violations remain. Magic and KLayout reported zero design-rule errors and zero XOR differences. Netgen reported a layout-versus-schematic match. The router reported zero antenna errors. The combined signoff check failed.

The [second layout](pnr/REPAIR.md) passed setup and hold across nine extracted corners with minimum margins of 0.865 ns and 0.041 ns. Capacitance and fanout passed. The slowest corner had 245 transition violations across 68 nets. One antenna violation remained. Direct RTL equivalence, logical isolation, geometry and schematic comparison checks passed.

The [third layout](pnr/REPAIR.md#third-layout-with-incremental-changes) passed setup, hold, slew, capacitance and fanout across the nine checked corners. Its minimum setup and hold margins were 0.865 ns and 0.044 ns. Routing and antenna checks, direct equivalence and logical isolation passed. See the [timing assumptions](pnr/README.md#verifying-timing-inputs).

A [separate test layout](pnr/README.md) retained one 11-stage oscillator and two duplicate registers through routing. It passed the reported design-rule and layout-versus-schematic checks. This does not validate entropy or the full core.

**Still open** are the full masking checks, command composition, physical isolation, fault injection, leakage simulation, coverage, layout and independent review. The default design uses a simulated noise source.

The formal results apply to the RTL. Each of the fifteen formal checks ran with two solvers. The counter boundary check starts from arbitrary values, so it does not need to run 65,535 consecutive epochs.

## Run it

The reference model needs only Python 3:

    cd model && python3 test_ascon.py

Simulation and proofs need [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) (2026-12-24 was used), installed in a path without spaces:

    export OSS_CAD=/path/to/oss-cad-suite
    . scripts/env.sh
    scripts/lint.sh
    python3 scripts/regress.py -j 3

| Path | Contents |
|---|---|
| `rtl/` | Chip source (SystemVerilog) |
| `dv/`, `model/` | Simulation and software models |
| `formal/` | Proofs; `formal/mutants/` holds the planted bugs |
| `docs/SPEC.md` | Specification, threat model and theorem list |

In the specification, the "prototype status" column describes an earlier prototype. The table above is the status of this code.

## Licence

Apache-2.0. The Ascon test vectors are CC0 from [ascon/ascon-c](https://github.com/ascon/ascon-c).
