#!/usr/bin/env python3
"""Report post-route connectivity and extracted timing, retaining all failures."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import check_layout
import compare
import reset_tree


def report(mapped, run):
    (sta,) = run.glob("*-openroad-stapostpnr/state_out.json")
    state = json.loads(sta.read_text())
    metrics = state["metrics"]
    path = Path(state["nl"])
    compare.check(path.parent.parent.name == run.name, "unexpected netlist origin")
    nl = run / path.parent.name / path.name
    result = compare.audit(mapped, nl)
    resets = reset_tree.audit(nl)
    loops = check_layout.rings(nl.read_text(), False)
    keys = ["timing__setup__ws", "timing__hold__ws"]
    keys.extend(k for k in check_layout.ZERO if k.startswith(("timing__", "design__max_")))
    corners = {}
    failures = []
    for key in keys:
        check_layout.corner_values(metrics, key)
    for corner in sorted(check_layout.CORNERS):
        row = {key: metrics[f"{key}__corner:{corner}"] for key in keys}
        corners[corner] = row
        for key, value in row.items():
            if (value < 0 if key.endswith("__ws") else value != 0):
                failures.append(f"{corner} {key}")
    routing = {k: metrics[k] for k in check_layout.ZERO if k.startswith(("route__", "antenna__"))}
    failures.extend(k for k, v in routing.items() if v != 0)
    return dict(scope="routed, extracted timing and digital connectivity only",
                mapped_sha256=sha256(mapped.read_bytes()).hexdigest(),
                routing=routing, timing=corners, failing_checks=failures,
                ring_lengths=loops, comparison=result, reset=resets)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapped", type=Path)
    parser.add_argument("run", type=Path)
    args = parser.parse_args()
    record = report(args.mapped, args.run)
    print(json.dumps(record, indent=2, allow_nan=False))
    if record["failing_checks"]:
        raise SystemExit("Routed checkpoint has failing checks. See failing_checks in the report.")
