# Physical verification

The probe is a separate test layout. It has one 11-stage oscillator, a
two-flop sampler and two independently stored copies of the same bit. It
contains no keys. It was routed with LibreLane 3.1.1 and the sky130A PDK at
revision `18519922fbe66f4bb44388c662ab9bb1daa19f53`. The
[probe metrics](../evidence/audit/ring_probe.json) and connectivity checks
apply to that test structure only. Timing analysis cut the intentional
combinational loop. It cannot predict entropy.

## Reproduction

Run at the repository root. Use OSS CAD Suite on PATH for mapping. The
following commands assume a local installation of LibreLane with PDK_ROOT
pointing to the directory containing sky130A. For a container mount the repo
at /work and the PDK parent read-only at /pdk. The local verification used
the arm64 image ghcr.io/librelane/librelane:3.1.1 with networking disabled.

    librelane --manual-pdk --pdk-root "$PDK_ROOT" -p sky130A -j 3 pnr/probe/config.json
    python3 pnr/check_layout.py --probe pnr/probe/runs/<run>/final

For the full core, map the oscillator view separately to preserve independent
registers and flatten only after mapping. The nominal Liberty file comes from
the same PDK. The core entry point consumes the mapped netlist and elaborated
module header. Leave the inputs in place throughout the run.

    export SKY130_LIB="$PDK_ROOT/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib"
    scripts/synth.sh pnr/core/build --ro
    python3 scripts/audit/netlist.py pnr/core/build --ro
    python3 scripts/audit/crc.py pnr/core/build
    librelane --manual-pdk --pdk-root "$PDK_ROOT" -p sky130A -j 3 \
      --from Checker.NetlistAssignStatements \
      -e nl="$PWD/pnr/core/build/qed_top.nl.v" \
      -e json_h="$PWD/pnr/core/build/elaborated.json" pnr/core/config.json
    python3 pnr/check_layout.py pnr/core/runs/<run>/final

OpenROAD must be able to buffer the shared reset. Protecting the enable NAND
as well as the inverter chain blocked repair of that net. The current core
configuration protects the inverter chain. The layout checker follows each
NAND output through its expected inverter chain and back to the feedback pin.

No core signoff is claimed. A successful run still requires post-route
equivalence, security register and isolation checks after physical
optimization, reviewed clock and reset constraints, analog and board-level
verification and independent review. These layouts lack production pads,
a package, supply monitoring and a verified entropy source.

## Checking the netlist after clock-tree synthesis

    python3 -m unittest discover -s pnr
    python3 pnr/compare.py pnr/core/build/qed_top.nl.v pnr/core/runs/<run>/<step>/qed_top.nl.v

The [clock-tree checkpoint](../evidence/audit/cts.json) matches the scalar
input netlist at all 68,530 logic and storage cells and all six output pins.
The comparison traces through ordinary buffers, clock buffers and delay
buffers, resolves tie values and compares named drivers on every remaining
cell. It accepts equivalent drive strengths, clock and ordinary inverters,
and input permutations on symmetric gates. It ignores unconnected physical
cells, diode loads and dummy clock loads. Data, clock and asynchronous reset
substitutions must each fail. This assumes the specified cell functions and
ideal digital signals. It does not check electrical effects or path delay.

Repeat on the final unpowered netlist under final/nl. The intermediate
result cannot establish what subsequent timing repair and routing preserve.

The [post-repair checkpoint](../evidence/audit/post_cts_repair.json)
also matched after inserting 7,171 hold buffers. The HD typical library
defines the added dlygate4sd3_1 cell's X output as A. The comparator treats
this cell as a buffer for connectivity only. Physical timing must include
its delay.

    python3 pnr/reset_tree.py pnr/core/runs/<run>/<step>/qed_top.nl.v

The [reset-tree audit](../evidence/audit/reset_tree.json) used the same
post-repair file. Every flip-flop clock traces to the top clock through
only recognized buffers. The external reset directly clears six flops
in three separate two-stage chains. The three second stages supply the
asynchronous controls of 3,150, 4,271 and 4,271 flops respectively. The
comparison to the original netlist checks the individual destinations.
This is connectivity evidence. Pulse width, recovery, removal, reset
skew and brownout behavior require separate timing and physical checks.

## Checking a complete run

    python3 scripts/audit/mapping.py pnr/core/build
    python3 scripts/audit/elaboration.py pnr/core/build
    python3 scripts/audit/elaboration.py pnr/core/build --routed pnr/core/runs/<run>/final/nl/qed_top.nl.v > pnr/core/build/cec.json
    python3 pnr/check_core.py pnr/core/build pnr/core/runs/<run>/final --cec pnr/core/build/cec.json

The combined checker requires the recorded hashes of the Liberty file,
elaborated and generic snapshots, mapped JSON and serialized Verilog.
It requires a direct routed equivalence result and its failing control,
bound to the final netlist. Without an explicit --cec file it looks for
evidence/audit/<run>_cec.json. Different inputs require a fresh evidence
review. The checker inspects the final
metrics and oscillator loops, compares the netlists and audits the resets
against the same final file. The gate requires zero reported fanout,
slew, capacitance, hold, setup and filtered annotation violations overall
and separately for every combination of minimum, nominal and maximum RC
with the three specified process, voltage and temperature corners.
Missing corners and renamed substitutes fail the check.

The checker verifies the recorded digital evidence. It trusts the tools,
their reports, the selected constraints and the mapping input records.
It cannot establish physical fault resistance or production readiness.

## Global-routing checkpoint

    python3 pnr/check_global.py pnr/core/build/qed_top.nl.v pnr/core/runs/<run>

The [recorded checkpoint](../evidence/audit/global_route.json) is an
intermediate estimate at nominal RC, 25 °C, 1.80 V. Checks of the serialized
netlist cover the repair step before antenna insertion. The recorded database
hash and antenna counts cover the subsequent antenna repair. Check the final
netlist separately. The flow logged missing routes during intermediate
estimation, so these results cannot stand in for extracted timing.

| Trial at nominal conditions | Slew violations | Fanout violations | Nets with antenna violations |
|---|---:|---:|---:|
| Original global route | 3 | 20 | 0 |
| Standard repair after global routing | 4 | 28 | 0 |
| Only jumpers for antenna repair | 3 | 0 | 159 |
| 180 µm wire target, 25% repair margins | 0 | 0 | 0 |

All trials started with the same global routing database. The last
configuration inserted 8,059 buffers and resized 834 cells. It left
11.8348 ns of estimated setup slack and 0.200234 ns of hold slack. It was
selected for detailed routing. No timing constraint was relaxed. The
repair trial used one OpenROAD thread, with three for detailed routing.
The configuration now enables this repair for new runs. Rerouting can
produce different placements, delays and database hashes.

## Extracted results for the 180 µm candidate

**This layout fails the 25 ns timing target.** The [routed report](../evidence/audit/post_route.json)
retains the failures. This command prints the full record and exits nonzero
if any checked corner or routing metric fails.

    python3 pnr/report_routed.py --include-final pnr/core/build/qed_top.nl.v pnr/core/runs/<run>

Both Magic and KLayout reported zero design-rule errors. Their stream-out
comparison reported zero XOR differences. Netgen reported zero unmatched
pins, nets or devices and no property errors. The recorded GDS hashes refer
to the first core only. The final directory was written even though the flow
exited with status 2 and the combined checker rejects the design. The
reported counts include 1,571 setup violations across three corners.
The router reported zero remaining design-rule errors and antenna violations.
The comparison after filler insertion matched all 68,530 logic and storage
cells, including 11,698 flip-flops and the six output drivers. All eight
oscillator chains and all three reset synchronizers were retained. The hashes
link this file to the serialized input used by the elaborated RTL comparison.
These are digital connectivity checks. Delay and physical performance require
a separate result.

| RC at slow process, 100 °C, 1.60 V | Worst setup slack (ns) | Setup violations | Slew violations | Capacitance violations |
|---|---:|---:|---:|---:|
| Minimum | −3.748 | 325 | 10,362 | 2 |
| Nominal | −4.993 | 508 | 14,150 | 6 |
| Maximum | −6.259 | 738 | 19,101 | 13 |

The nine corners had positive hold slack, no fanout violations and no
filtered annotation gaps. Several typical and fast corners also failed slew
or capacitance checks. The table counts reported violations by corner. A
single path or pin can occur in more than one corner. Reducing clock speed
alone cannot resolve the electrical violations. The physical flow lacks
package-specific supply source locations, so its IR drop estimate cannot
establish a power integrity guarantee.

See the [second layout experiment](REPAIR.md) for the clock and data buffer
changes and their separate slow and fast estimates.

## Verifying timing inputs

The three layout runs share the [reviewed constraints](reviewed.sdc).
The checker requires the exact constraint commands in all nine resolved
SDC files, ignoring comment lines. This includes the 25 ns clock, 5 ns
input and output delays, 0.25 ns clock uncertainty, 5% timing derates and
0.75 ns maximum transition. The board must meet the interface assumptions.

The checker also verifies the extraction file read by each STA job against
the run state. The combined gate compares all three SPEF hashes to the
final files. Keep the STA and extraction directories alongside final/.
The raw timing reports list 663 unannotated outputs per corner on the
third layout. Inspection of the unpowered netlist found 387 open pins and
276 outputs without sinks. An exclusion that reaches any input pin or
external output fails the check. The checker trusts the reports and does
not independently extract resistance or capacitance from the GDS.

The eight oscillator loops are intentional. Static timing cannot establish
their entropy, immunity to interference, or metastability behavior.
