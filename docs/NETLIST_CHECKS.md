# QED-1 structural checks before layout

These checks cover both the LFSR and QED_RO builds with SAMPLE_DIV=64. They use
the sky130 high-density typical library. The recorded result is in
[evidence/audit/sky130_pre_layout.json](../evidence/audit/sky130_pre_layout.json).

Run from the repository root with OSS CAD Suite on PATH.

    export SKY130_LIB=/path/to/sky130_fd_sc_hd__tt_025C_1v80.lib
    scripts/synth.sh
    python3 scripts/audit/netlist.py

The synthesis script snapshots register widths after elaboration. It restores
the original hierarchy, maps the cells, then flattens a copy for inspection.
The checker reads the mapped JSON, including the library's port directions.
It follows every input of each mapped cell, including clocks, resets and
sequential feedback. A path means structural dependence is possible. This
method cannot show whether a particular sequence can exercise that path.

| Check | What the checker requires |
|---|---|
| T1 | No path from the 512 payload or 7,680 datapath register bits to the 222 controller register bits when traversal stops at the three merger alarm registers. |
| T4 | No path from those sources to any of the six output pins when traversal stops at the two 64-bit release lanes. Without these stops, all datapath bits and both lanes must be reachable. |
| T6, structural part | Each copy has exactly its specified 823 incoming bits. Neither copy depends on cells in the other when traversal stops at all three alarms and both payload-clear signals. The separate merger proof checks the release rule. |
| T9 | No path from the same sources to any cell in the RNG. No traversal stops. |
| T13 | All 7,907 expected security register bits, including the four storage bits in each of 640 masked AND instances, map to distinct flip-flops. Only the two ordinary asynchronous flip-flop families are accepted. |

Every run adds four incorrect dependencies to the graph, one at a time, and
aliases two alarm register names. The checker must reject each change for the
intended reason. These are tests of the checker. They do not simulate faults
in the chip.

The checker relies on the names and cell families of this synthesis flow.
Changes to the register inventory or supported cells need review. Routing,
physical separation, real entropy, masking conditions,
timing closure and equivalence after layout require separate checks.

## Oscillator build and checksum checks

    scripts/synth.sh build/ro --ro
    python3 scripts/audit/netlist.py --ro build/ro
    python3 scripts/audit/crc.py build/ro
    python3 scripts/regress.py -j 2 spi_crc

The [oscillator build](../evidence/audit/sky130_ro.json) requires eight distinct
loops of 11, 13, 17, 19, 23, 29, 31 and 37 stages wired to the synchronizers.
The graph checks run before tie-cell and buffer insertion. No memory macro is
accepted. The default build must contain the LFSR.

The shared SPI alarm now clears frame validity and RX data. It therefore
feeds both controllers. T1 and T6 stop at the three individual registered
merger alarms, after checking the sources and endpoints. The older two-alarm
cut no longer isolates the controllers. T4 and T9 have no alarm cut.

T14 checks each position of a correctly encoded PROV payload separately.
The receive checksum and incoming bit are affine functions of the key and
the independent uniformly random provisioning mask. At each position the
mask columns span the same image as all columns together. A fixed key only
translates the uniform distribution inside that image. This says nothing
about the joint distribution of a whole trace. The checksum after the
payload determines the transmitted CRC. Both the actual mapped byte order
and the RTL one-step recurrence are checked. Negative controls cover a
fixed mask, incorrect byte order and a changed polynomial tap. Byte rotation
is checked separately because rank alone can accept other permutations.

## Masking checks

    python3 scripts/audit/dom.py build/ro
    python3 scripts/audit/cones.py build/ro
    python3 scripts/regress.py mask_schedule

The [mapped checks](../evidence/audit/dom.json) give the same results with
both sources. Each of 640 mask inputs connects to its own expected buffer
bit. Each registered cross product reaches state registers in its own share
only, apart from self-feedback. Tracing the mapped XOR and XNOR gates yields
four identical binary matrices of rank 320. All 1,280 specified sets of four
rows and unit vectors have rank four. Controls duplicate a mask, add a
cross-share load, duplicate a row and replace a matrix by the identity.

The one-step RTL proof checks the buffer update equations and excludes
back-to-back captures when the current copy is live and reset stays
deasserted. DEAD deliberately captures repeatedly during wipe. The low
half starts at reset values before its first update. This proof does not
establish fresh independent randomness, or prove the entire S2 condition.

The [cone screen](../evidence/audit/cones.json) labels 4,416 register outputs
per copy including the shared payload. It traces back from each combinational
cell in that copy to the first registers. It rejects unclassified cones,
including controls with matching payload or state indices across shares.
It leaves 254 paths in A and 318 in B for review where payload and other
data mix. Counts refer to gate outputs, so one cone can occur many times.
The screen excludes shared logic outside the copies and ignores unlabeled
sources. S1, the multi-round argument and physical leakage remain open.

## Technology mapping

    scripts/synth.sh build/ro --ro
    python3 scripts/audit/mapping.py build/ro

The [mapping comparison](../evidence/audit/mapping.json) starts after generic
logic optimization. It matches 11,698 storage cells by instance name, checks
reset polarity and value and makes every stored bit an independent input.
It cuts each oscillator at its enable NAND output and compares both NAND
inputs. Four undefined bits in the generic SPI multiplexers are independent
free inputs as well. Yosys reads the Liberty functions. ABC compares the
two resulting combinational networks, including the next data, clock and
asynchronous control of every register and all output pins. The script checks
the order of every boundary bit before accepting an explicit equivalence
result. A control connects the clock to one data input and must fail.

This does not check the RTL front end, optimizations before the generic
snapshot or Verilog serialization for physical design. The [physical
comparison](../pnr/README.md) starts with that serialized input. See the
separate direct routed comparison below.

## Elaborated RTL through physical input

    python3 scripts/audit/elaboration.py build/ro

This [second comparison](../evidence/audit/elaboration.json) covers the
optimizations and serialization skipped by the first. It reads the
elaborated RTL snapshot, removes unused logic, lowers memories and operators
and matches all 11,698 register bits by signal name and index to the
re-read scalar Verilog. It requires an exact one-to-one correspondence
and matching clock edge, asynchronous control polarity and reset values.
The same oscillator cuts and failure control apply. All 23,228 undefined
multiplexer inputs on the reference side vary independently. ABC must
return an explicit equivalence result across the registered boundary.

The elaboration, cell functions and verification tools remain trusted.
The scalar input hash links this result to the physical comparison.

## Direct routed comparison

    python3 scripts/audit/elaboration.py build/ro --routed pnr/core/runs/<run>/final/nl/qed_top.nl.v

The [first routed result](../evidence/audit/short_wires_cec.json) compares
the elaborated RTL directly against the final digital logic after filler
insertion. The serialized input supplies the mapping from register instance
names to RTL signals. The checker drops only pinless fill and substrate tap
instances before reading the netlist. It accepts the reviewed reset and
preset flip-flop drive strengths from the recorded Liberty file. OpenROAD
sorts ports alphabetically, so the checker matches each name, direction
and width before restoring reference order and comparing AIG symbols.

ABC matched all 35,116 output bits of the combinational comparison, including
register data, clocks and asynchronous controls, the two inputs to each
oscillator NAND and the six pins. Replacing one data input with the clock
failed. This is a whole-design digital check under the same register and
oscillator cuts as above. It establishes neither physical timing nor
analog behavior.

## Carrying structural checks through routing

    python3 pnr/isolation.py build/ro pnr/core/runs/<run>/final/nl/qed_top.nl.v

The [first routed isolation result](../evidence/audit/short_wires_isolation.json)
links the named synthesis graph to the final unpowered netlist. The checker
reruns T1, T4, structural T6, T9 and T13 and requires the recorded hashes and
all five failing controls. It then walks backward from the six outputs through
all logic, including register data, clock, reset and feedback. It matches
pin names before serialization and verifies a one-to-one correspondence with
all 68,530 nonbuffer logic and storage cells. This accounts for synthesis
renaming and six original buffers. The physical comparator then checks those
drivers against the routed netlist with the documented pin symmetries.

The counts are for logical dependencies after collapsing transparent
buffers. A shared wire or buffer can still carry a common physical fault.
This check does not establish physical distance, separate supplies or the
masking conditions in T5.
