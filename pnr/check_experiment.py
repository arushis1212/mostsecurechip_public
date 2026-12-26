#!/usr/bin/env python3
"""Verify the two global-route reports for the experimental repair candidate."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import check_layout
import compare
import reset_tree


def audit(mapped, run):
    reports = {}
    files = sorted(run.glob("*-openroad-stamidpnr-3/state_out.json"))
    compare.check(len(files) == 2, "expected individual slow and fast reports")
    database = None
    for file, corner in zip(files, ("max_ss_100C_1v60", "min_ff_n40C_1v95")):
        state = json.loads(file.read_text())
        views = tuple(state[k] for k in ("odb", "nl", "sdc"))
        if database is None:
            database = views
        compare.check(database == views, "different physical inputs")
        m = state["metrics"]
        row = {}
        for key in ("timing__setup__ws", "timing__hold__ws"):
            row[key] = m[f"{key}__corner:{corner}"]
            compare.check(0 <= row[key] < float("inf"), f"{corner} {key}")
        for key in ("timing__hold_vio__count", "timing__setup_vio__count",
                    "design__max_fanout_violation__count", "design__max_slew_violation__count",
                    "design__max_cap_violation__count"):
            row[key] = m[f"{key}__corner:{corner}"]
            compare.check(row[key] == 0, f"{corner} {key}")
        for key in ("antenna__violating__nets", "antenna__violating__pins"):
            row[key] = m[key]
            compare.check(row[key] == 0, f"{corner} {key}")
        reports[corner] = row

    def local(view):
        path = Path(view)
        suffix = path.relative_to("/work/pnr/core")
        compare.check(".." not in suffix.parts, "unexpected view path")
        return run.parent.parent / suffix

    odb, nl, sdc = map(local, database)
    return dict(scope="two estimated corners before detailed routing, not signoff",
                sha256={p.name: sha256(p.read_bytes()).hexdigest() for p in [odb, nl, sdc]},
                estimates=reports, comparison=compare.audit(mapped, nl), reset=reset_tree.audit(nl),
                rings=check_layout.rings(nl.read_text(), False))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapped", type=Path)
    parser.add_argument("run", type=Path)
    args = parser.parse_args()
    print(json.dumps(audit(args.mapped, args.run), indent=2, allow_nan=False))
