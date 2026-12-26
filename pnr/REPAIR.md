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
