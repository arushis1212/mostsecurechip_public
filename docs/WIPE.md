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

## From detection to both copies

    python3 scripts/regress.py -j 2 top_response

The full digital top with the simulated RNG was checked over three clock
edges, from arbitrary initial state with all three synchronized resets
released throughout. The trigger is an asserted signal at the sampling edge.
The proof does not bound the time from a physical disturbance to detection.

| Trigger | First edge | Second edge | Third edge |
|---|---|---|---|
| RNG failure output | A is DEAD | All alarms asserted, complementary alerts active, merger write disabled and lane zero | Both copies DEAD, SPI payloads and CRCs cleared, frame invalid |
| Merger failure signal or either copy already DEAD | All alarms asserted, complementary alerts active, merger write disabled and lane zero | Both copies DEAD and SPI storage cleared as above | Same response retained |

The separate SPI rule applies as soon as its alarm is asserted. Combining
these results with the copy check gives a bound of six edges from sampled
RNG failure to the mask-only gadget state in both copies. A is triggered
directly. B receives its alarm after two edges, then has four edges to
complete its wipe. A sampled merger failure takes at most five edges by
the same reasoning. These are composed bounds. They require continuing
clock edges, working storage and no intervening reset.

## External reset with the core clock stopped

    python3 scripts/audit/reset_values.py build/ro
    python3 scripts/regress.py interlock

The [reset-value check](../evidence/audit/reset_values.json) traces the
asynchronous control and reset polarity of 9,430 selected storage bits in
the oscillator mapping. The 7,680 datapath bits include both shares and
all gadget registers. Inverted storage in copy B requires a physical one
for a logical zero. The checker verifies the corresponding inverter at
each visible output. It also checks 640 buffered mask bits, 1,104 SPI
payload and CRC bits and the six reset synchronizer flops. Deliberately
changing a key bit's reset value or source must be detected.

The [reset-tree audit](../pnr/README.md) separately checks all clock loads
and both stages of the three reset chains after timing repair. These are
ideal cell properties. A valid external reset can be asserted without a
core clock. Without an independent detector, a stopped clock need not cause
a reset. The [board example](../board/README.md) models the detector outputs
as inputs. It makes no guarantee under invalid supply or actual clock faults.
