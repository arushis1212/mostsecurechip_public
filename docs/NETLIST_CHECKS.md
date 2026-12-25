# QED-1 structural checks before layout

These checks apply to the default RTL with the LFSR and SAMPLE_DIV=64. They use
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
| T1 | No path from the 512 payload or 7,680 datapath register bits to the 222 controller register bits when traversal stops at the two controller alarm inputs. |
| T4 | No path from those sources to any of the six output pins when traversal stops at the two 64-bit release lanes. Without these stops, all datapath bits and both lanes must be reachable. |
| T6, structural part | Each copy has exactly its specified 823 incoming bits. Neither copy depends on cells in the other when traversal stops at the two alarms and both payload-clear signals. The separate merger proof checks the release rule. |
| T9 | No path from the same sources to any cell in the RNG. No traversal stops. |
| T13 | All 7,907 expected security register bits, including the four storage bits in each of 640 masked AND instances, map to distinct flip-flops. Only the two ordinary asynchronous flip-flop families are accepted. |

Every run adds four incorrect dependencies to the graph, one at a time, and
aliases two alarm register names. The checker must reject each change for the
intended reason. These are tests of the checker. They do not simulate faults
in the chip.

The checker relies on the names and cell families of this synthesis flow.
Changes to the register inventory or supported cells need review. Routing,
physical separation, real entropy, masking conditions, CRC independence,
timing closure and equivalence after layout require separate checks.
