#!/usr/bin/env python3
"""Report the non-final global-routing checkpoint and its netlist comparison."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import check_layout
import compare
import reset_tree


def report(mapped, run):
    (sta,) = run.glob("*-openroad-stamidpnr-3/state_out.json")
    state = json.loads(sta.read_text())
    metrics = state["metrics"]
    # A container may have used a different absolute prefix.
    def local(key):
        path = Path(state[key])
        compare.check(path.parent.parent.name == run.name, f"unexpected {key} origin")
        return run / path.parent.name / path.name

    nl = local("nl")
    result = compare.audit(mapped, nl)
    resets = reset_tree.audit(nl)
    loops = check_layout.rings(nl.read_text(), False)
    names = ("design__max_slew_violation__count", "design__max_cap_violation__count",
             "design__max_fanout_violation__count", "timing__setup_vio__count",
             "timing__hold_vio__count", "antenna__violating__pins", "antenna__violating__nets")
    for key in names:
        compare.check(metrics[key] == 0, f"global routing failed {key}")
    slack = {}
    for kind in ("setup", "hold"):
        key = f"timing__{kind}__ws__corner:nom_tt_025C_1v80"
        slack[kind] = metrics[key]
        compare.check(0 <= slack[kind] < float("inf"), key)
    odb = Path(state["odb"])
    compare.check(odb.parents[2].name == run.name, "unexpected database origin")
    database = run.joinpath(*odb.parts[-3:])
    return dict(scope="global routing only, nominal RC and TT 25C 1.80V, estimated parasitics",
                database_sha256=sha256(database.read_bytes()).hexdigest(),
                metrics={k: metrics[k] for k in names}, slack_ns=slack,
                ring_lengths=loops, pre_antenna_connectivity=result, pre_antenna_resets=resets)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapped", type=Path)
    parser.add_argument("run", type=Path)
    args = parser.parse_args()
    print(json.dumps(report(args.mapped, args.run), indent=2))
