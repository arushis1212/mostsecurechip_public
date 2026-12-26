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
