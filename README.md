# QED-1

An open-source security chip that is designed around what can be proven about it.

> **Status: in development, not ready for use.** The design is complete in RTL and matches its software model in simulation. Three core properties are proven. The security audits, fault and leakage tests, independent review and chip layout have not been done. The repository name is the goal, not a claim: no chip is unhackable, and this one has never been manufactured.

## The idea

Most broken security chips failed in one of a few places: a firmware bug, a glitched "is this signature valid?" check, a reused nonce, or a forgotten debug port. QED-1 removes those places instead of guarding them.

| Usual weak point | What QED-1 does |
|---|---|
| Firmware bugs | No CPU and no firmware. Seven fixed commands in hardware |
| Glitching an accept/reject check | No such check on secret data. A device in the wrong state derives a *different key*, not a refusal |
| Nonce or one-time-key reuse | Uses neither |
| Timing leaks | Every command, legal or not, takes the same number of cycles |
| Fault injection | Two separate copies compute everything; a result leaves only if both agree, and a mismatch wipes the keys |
| Power analysis | Every secret is split into two random shares that meet only at the output |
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

The full threat model, interface, module contracts and theorem list are in [docs/SPEC.md](docs/SPEC.md).

## What has been checked

| Check | Result |
|---|---|
| Ascon-CXOF128 model against the official vectors | All 1,089 match |
| Full chip against the software model, over SPI | All 230 commands match, each answered in exactly 1,536 cycles |
| Masked data path equals an unmasked reference, for all shares, masks, inputs and commands | Proven (k-induction, one solver) |
| Lifecycle and use counters only move forward; an alarm kills the chip on the next cycle | Proven (k-induction, one solver) |
| The merger releases a value only when both copies agree | Proven (k-induction, one solver) |
| One planted bug for each proof | All three caught |

**Not done yet:** proof that no gate sees both halves of a secret, isolation of keys from the pins and random number generator in the final netlist, fault injection, leakage simulation, coverage, chip layout, and independent review. The simulation uses a stand-in for the ring-oscillator noise source.

The proofs describe the source code, not a manufactured chip.

## Run it

The reference model needs only Python 3:

    cd model && python3 test_ascon.py

Simulation and proofs need [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) (2026-12-24 was used), installed in a path without spaces:

    export OSS_CAD=/path/to/oss-cad-suite
    . scripts/env.sh
    scripts/lint.sh
    python3 scripts/regress.py

| Path | Contents |
|---|---|
| `rtl/` | Chip source (SystemVerilog) |
| `dv/`, `model/` | Simulation and software models |
| `formal/` | Proofs; `formal/mutants/` holds the planted bugs |
| `docs/SPEC.md` | Specification, threat model and theorem list |

In the specification, the "prototype status" column describes an earlier prototype. The table above is the status of this code.

## Licence

Apache-2.0. The Ascon test vectors are CC0 from [ascon/ascon-c](https://github.com/ascon/ascon-c).
