# QED-1

An open-source security chip that is designed around what can be proven about it.

> **Status: in development.** The specification and reference model are published here. RTL, proofs, tests and layout will be added once they pass their checks. The repository name is the goal, not a claim: no chip is unhackable, and this one has never been manufactured.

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

## Try the reference model

    cd model && python3 test_ascon.py

This checks the Ascon-CXOF128 model against all 1,089 official test vectors. It needs only Python 3.

## Licence

Apache-2.0. The Ascon test vectors are CC0 from [ascon/ascon-c](https://github.com/ascon/ascon-c).
