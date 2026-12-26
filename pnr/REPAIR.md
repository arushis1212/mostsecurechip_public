# Experimental interconnect repair

This experiment follows the first routed core's failed extracted timing
checks. It keeps the 25 ns period and 0.75 ns maximum transition. The
[global-route results](../evidence/audit/experiment.json) are estimates
for two individual corners. The critical tests are the nine post-route
analyses, geometry checks and equivalence for this particular layout.

## Checkpoint sequence

Use the same PDK and LibreLane image as the [base flow](README.md).
The experiment used one thread for initial changes and three for detailed
routing. Paths in the state records are relative to the container mount
at `/work/pnr/core`. The run directories and physical databases are local
build products. A checkout alone does not contain these large files.

1. Start from the global routing state before antenna repair. In a new run
   named `corner_repair`, supply its nl, json_h, odb, def, sdc, pnl and vh
   views using LibreLane's initial-state overrides. Start at
   `OpenROAD.RepairDesignPostGRT` and stop after
   `OpenROAD.ResizerTimingPostGRT`. Apply these overrides to the base config.

       RUN_POST_GRT_DESIGN_REPAIR=true
       GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH=110
       GRT_DESIGN_REPAIR_MAX_SLEW_PCT=45
       GRT_DESIGN_REPAIR_MAX_CAP_PCT=35
       RUN_POST_GRT_RESIZER_TIMING=true
       GRT_RESIZER_SETUP_SLACK_MARGIN=3.0
       RSZ_CORNERS=max_ss_100C_1v60 min_ff_n40C_1v95
       PNR_CORNERS=max_ss_100C_1v60 min_ff_n40C_1v95 nom_tt_025C_1v80
       OPENROAD_THREADS=1

2. Run the following in pnr/core on the matching saved checkpoint. The
   generator requires the exact DEF and database hashes. Placement, cell
   names and individual pin loads must be reviewed again for any other
   input. The first two buffers split the clock input path. Another 16
   divide the eight long clock branches. Each of the 164 A222OI drivers
   gets a buffer and 16,269 low-drive wire repeaters are upsized.

       mkdir -p build/eco3
       python3 ../branch_buffers.py > build/eco3/changes.tcl
       openroad -threads 1 -no_init -no_splash -exit build/eco3/changes.tcl
       python3 ../compare.py build/qed_top.nl.v build/eco3/qed_top.nl.v

3. In a fresh run named `line_repair`, supply the new odb, def and nl from
   build/eco3 plus the original json_h, sdc and vh from the resized state.
   Use `OpenROAD.GlobalRouting` through `OpenROAD.STAMidPNR-3`, with
   RUN_POST_GRT_DESIGN_REPAIR=false, OPENROAD_THREADS=1 and
   PNR_CORNERS=max_ss_100C_1v60. Repeat only the STA step on that same run
   with PNR_CORNERS=min_ff_n40C_1v95. The installed estimator requires
   separate invocations for these corners. Check the two individual
   results from pnr/core with the following command.

       python3 ../check_experiment.py build/qed_top.nl.v runs/line_repair

4. Resume from `OpenROAD.DetailedRouting` through `OpenROAD.STAPostPNR`.
   The split runs used DIE_AREA="0 0 1253.325 1264.045" from the routed DEF.
   Confirm any replacement database has the same bounding box before use.
   Check all extracted corners with `report_routed.py`. Results from
   another layout, including the first GDS, do not count toward signoff.

The comparator treats the verified HD library delay cells as buffers
only for logical connectivity. For A2111OI and O2111AI it accepts exchange
of B1, C1 and D1. Those three inputs are symmetric in the library equations.
Exchanging a B input with an A input is a failing control.

## Extracted results for line_repair

The [post-route report](../evidence/audit/line_repair.json) shows positive
setup and hold slack across all nine corners at the original 25 ns period.
The smallest hold margin is 0.041 ns. Every corner passed fanout and
capacitance, with zero filtered annotation gaps. **Signoff failed.**
The router reported no detailed routing errors, but one antenna violation
remained on met1 at net13275. Slow transitions also remained at the three
slow process corners.

| RC at 100 °C and 1.60 V | Worst setup slack (ns) | Slew violations |
|---|---:|---:|
| Minimum | 1.762 | 8 |
| Nominal | 1.310 | 95 |
| Maximum | 0.865 | 245 |

The [direct comparison](../evidence/audit/line_repair_cec.json) and
[isolation checks](../evidence/audit/line_repair_isolation.json) passed
on the same netlist. These checks use ideal digital cells. Netgen matched
the schematic with no unmatched pins, devices, nets or property errors.
Magic and KLayout each reported zero design-rule errors. The stream-out
comparison found zero differences. The combined checker rejected this
layout because of the remaining antenna and slew violations.

## Incremental repair of 68 nets

At maximum RC the 245 failing pins map to 68 nets. The worst transition
is 0.896 ns against the 0.75 ns limit. Starting from the post-antenna
database before filler insertion, the next trial upsizes 64 drivers,
buffers four more and divides the met1 segment. Its three diodes stay
with the input of register _097427_. Run the following from pnr/core
on the exact saved checkpoint. Use an empty build/eco4 directory.

    mkdir -p build/eco4
    python3 ../slew_repair.py > build/eco4/change.tcl
    openroad -exit -threads 1 -no_init -no_splash build/eco4/change.tcl
    python3 ../compare.py build/qed_top.nl.v build/eco4/qed_top.nl.v

Use the generated odb, def and nl for the initial state of a new
slew_repair run, with the original json_h and vh and the post-antenna
sdc. Start at OpenROAD.DetailedRouting with two threads and retain the
same DIE_AREA override. Repeat extraction, both comparisons and physical
checks. The earlier layout's results apply only to its recorded hashes.

## Third layout with incremental changes

The [extracted result](../evidence/audit/slew_repair.json) passes the nine
configured corners. At the original 40 MHz target the minimum setup slack
is 0.865 ns and the minimum hold slack is 0.044 ns. No slew, capacitance,
fanout, detailed routing or antenna violation was reported. The [direct
comparison](../evidence/audit/slew_repair_cec.json) and [structural
checks](../evidence/audit/slew_repair_isolation.json) refer to the same
post-filler netlist. This is core-level evidence. The flow does not include
a pad ring, package or physical supply and clock monitors.

The [combined core check](../evidence/audit/core_check.json) passed on
the final GDS. Magic and KLayout each reported zero design-rule errors
and the stream-out comparison reported zero differences. Netgen found
no device, net, pin or property mismatches. The public and private
checkouts produced identical results on the same local build products.
The GDS SHA-256 is
`4249d0594f2ef02c36459e04c9c88bd32a798e494214f54a62fc4cdaee56c40b`.
The binary layout and tool databases remain local build products.

Resume the named run at OpenROAD.IRDropReport after the timing step.
Use the same die dimensions and two OpenROAD threads. Run the following
from the repository root after the flow completes, with the hash-matched
synthesis snapshots available as build/cec.

    python3 pnr/report_routed.py --include-final build/cec/qed_top.nl.v pnr/core/runs/slew_repair
    python3 pnr/check_core.py build/cec pnr/core/runs/slew_repair/final
    python3 pnr/isolation.py build/cec pnr/core/runs/slew_repair/final/nl/qed_top.nl.v

The router inserted one additional diode during the incremental run.
OpenROAD warned of unsupported LEF58 enclosure syntax. The flow also skips
the optional wire-length threshold check because no limit is configured.
The IR estimate lacks package supply locations. Treat the results as checks
under the recorded tool and library assumptions.
