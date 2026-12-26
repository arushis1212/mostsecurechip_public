# QED-1 wipe verification

Run `python3 scripts/regress.py -j 2 copy_t8` with OSS CAD Suite on PATH.
The unit under test is a full `qed_copy`, including its real controller,
datapath and 320 masked AND instances. The trigger is an alarm or RNG failure
sampled by **that copy**. The delayed inputs to copy B can arrive later.

| Rising edge | Required state after that edge |
|---|---|
| 1 | Lifecycle code 0x6996, dead asserted and status 0xF00F. |
| 2 | KA0, KS0, W0, state share 0, PCR, both output registers and the release lane are logically zero. The delayed clear is asserted. |
| 3 | KA1, KS1, W1 and state share 1 are logically zero as well. |
| 4 | Each gadget's two inner products are zero. Its two cross products equal the corresponding bit of the mask buffer sampled on that edge. |

Bitwuzla and Yices checked both storage polarities. The check starts from
arbitrary state with initial values disabled. It covers five states (four
clock transitions). The one-step assertions are universal over the starting
state. DEAD persists and the clear sequence repeats while reset stays high.
Reset supersedes the sequence and clears the logical datapath. Inverted
registers store the complement of the logical value.

Two negative controls retain a key share or compute an incorrect product.
Both must return explicit FAIL. The first attempted product mutant held a
reset-zero register at zero, which synthesis removed. That mutation did not
test residual data. The current mutation produces an incorrect nonzero value
under the wipe condition.

This is a bounded, digital guarantee. It assumes functioning clocks, power and
registers. It does not measure physical erasure, remanence, leakage, randomness
or detection latency. The SPI interface and merger sit outside the copy.

## Shared interface

Run `python3 scripts/regress.py -j 2 spi_wipe`. The original interface only
overrode transmit writes during BUSY. Both solvers found a counterexample
to the stronger pin rule in that implementation. The current check proves
the pin rule in any frame position and checks the next-edge state of the RX
payload, TX buffer, frame validity and both CRC registers. The pin and RX
mutants must both fail. The shared alarm is sticky at the merger until reset.

This response starts at the shared alarm input. It does not bound how long
it takes to detect a physical event. The proof does not retract data that
left the interface earlier. It does not assert that arbitrary internal
storage, such as a previously received public salt, is erased.
